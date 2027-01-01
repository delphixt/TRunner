; ============================================================
; Core/Log.ahk — 结构化运行日志（分级 / 缓冲 / 轮转 / 错误镜像）
;
; 目标：偶发问题（系统卡顿、右键状态残留、热键失灵）发生后，只看日志就能还原现场。
;
; 设计要点
;   1. 单行一条记录：时间(含毫秒) + 会话内毫秒 + 级别 + 分类 + 事件 key=value
;   2. 分级：ERROR / WARN / INFO / DEBUG / TRACE；默认 INFO
;      （状态机迁移、热键收发、菜单开关、限时耗时都在 INFO / WARN，足够复盘一次卡死）
;   3. 缓冲写入：默认 300ms 合并一次 FileAppend；ERROR / WARN 立即落盘；
;      缓冲上限 MaxPending 条，写盘失败也不会拖慢主流程，更不会让脚本抛错
;   4. 轮转：TRunner\logs\trunner.log 超过 maxFileKB 后依次转 .1 .2 …，保留 keepFiles 份
;   5. 错误镜像：ERROR 同步追加一行到 TRunner\error.log，兼容旧排错习惯；超限轮转为 error.1.log
;   6. 配置：Settings.json 的 logging 段（level / maxFileKB / keepFiles / watchdog）
;      命令行 --log=debug 可临时覆盖级别（排查问题不用改配置）
;   7. 任何方法都不向外抛异常：日志系统自身故障不能影响主流程
; ============================================================

class Log {
    static Level := 3                 ; 0=OFF 1=ERROR 2=WARN 3=INFO 4=DEBUG 5=TRACE
    static Names := ["OFF", "ERROR", "WARN", "INFO", "DEBUG", "TRACE"]
    static Tags := ["ERROR", "WARN ", "INFO ", "DEBUG", "TRACE"]   ; 1 基：下标即级别 1..5
    static FileName := "trunner.log"

    static Inited := false
    static File := ""
    static Dir := ""
    static ErrFile := ""

    static MaxBytes := 2 * 1024 * 1024
    static Keep := 4
    static FlushDelay := 300
    static MaxPending := 3000
    static Watchdog := true

    static Lines := []
    static PendingBytes := 0
    static FlushArmed := false
    static FileOK := true
    static Dropped := 0
    static Seq := 0
    static SessionTick := 0
    static SessionAt := ""
    static CliLevelLocked := false

    ; ------------------------------------------------------------
    ; 级别解析：返回 0..5，无法识别返回 -1（纯函数，便于自检）
    ; ------------------------------------------------------------
    static ParseLevel(name) {
        s := StrUpper(Trim(String(name)))
        if (s = "WARNING")
            s := "WARN"
        if (s = "ERR")
            s := "ERROR"
        for i, n in Log.Names {
            if (n = s)
                return i - 1
        }
        return -1
    }

    static SetLevel(name) {
        lv := Log.ParseLevel(name)
        if (lv < 0)
            return false
        Log.Level := lv
        return true
    }

    static LevelName() {
        return Log.Names[Log.Level + 1]
    }

    ; 单行化：换行/制表符替换掉，过长截断，避免一条记录被拆成多行破坏 grep
    static Clean(s) {
        t := String(s)
        t := StrReplace(t, "`r`n", " | ")
        t := StrReplace(t, "`n", " | ")
        t := StrReplace(t, "`r", " | ")
        t := StrReplace(t, "`t", " ")
        if (StrLen(t) > 900)
            t := SubStr(t, 1, 900) "…"
        return t
    }

    ; 纯格式化函数（便于自检）：ts 为时间串，elapsedMs 为会话内毫秒
    static FormatLine(lvl, cat, msg, ts, elapsedMs) {
        tag := (lvl >= 1 && lvl <= 5) ? Log.Tags[lvl] : "?????"
        return ts " @" Format("{:08}", Max(0, elapsedMs)) " [" tag "] " cat "  " Log.Clean(msg) "`n"
    }

    ; ------------------------------------------------------------
    ; 初始化：建目录、解析级别、超限先轮转、写会话头
    ; ------------------------------------------------------------
    static Init(defaultLevel := "") {
        global AppName, AppVersion, AppUpdateDate

        if Log.Inited
            return true

        try {
            Log.SessionTick := A_TickCount
            Log.SessionAt := FormatTime(, "yyyy-MM-dd HH:mm:ss")
            Log.Dir := TRDataDir() "\logs"
            if !DirExist(Log.Dir)
                DirCreate(Log.Dir)
            Log.File := Log.Dir "\" Log.FileName
            Log.ErrFile := TRStatePath("error.log")

            if (defaultLevel != "")
                Log.SetLevel(defaultLevel)
            ; 命令行 --log=LEVEL 优先级最高（位置不限，但也不会干扰入口的 A_Args[1] 分支判断）
            if (A_Args.Length) {
                for a in A_Args {
                    s := String(a)
                    if (SubStr(s, 1, 6) = "--log=") {
                        if Log.SetLevel(SubStr(s, 7))
                            Log.CliLevelLocked := true
                    }
                }
            }

            Log.Inited := true
            Log.Lines := []
            Log.PendingBytes := 0
            Log.FlushArmed := false
            Log.FileOK := true
            Log.Dropped := 0
            Log.Seq := 0

            ; 上次会话留下的文件若已超限，先轮转，保证新会话从干净文件写起
            try {
                if FileExist(Log.File) {
                    if (FileGetSize(Log.File) > Log.MaxBytes)
                        Log.Rotate()
                }
            }

            pid := 0
            try pid := DllCall("GetCurrentProcessId", "UInt")
            hdr := "==================== " AppName " " AppVersion " 运行日志 会话 " Log.SessionAt
                . " pid=" pid " ===================="
            FileAppend("`n" hdr "`n", Log.File, "UTF-8")

            Log.Info("APP", "session_start version=" AppVersion " date=" AppUpdateDate " pid=" pid
                . " ahk=" A_AhkVersion " os=" A_OSVersion " bits=" (A_PtrSize * 8)
                . " admin=" (A_IsAdmin ? 1 : 0) " screen=" A_ScreenWidth "x" A_ScreenHeight
                . " level=" Log.LevelName() " log=" Log.File)
            Log.Info("APP", "session_env script=" A_ScriptFullPath " workdir=" A_WorkingDir
                . " args=" A_Args.Length)
        } catch {
            ; 初始化失败时仍标记为已初始化，后续写入走 FileOK=false 静默路径
            Log.Inited := true
            Log.FileOK := false
        }
        return true
    }

    ; ------------------------------------------------------------
    ; 写一条日志
    ; ------------------------------------------------------------
    static Write(lvl, cat, msg) {
        if (lvl < 1)
            return
        if !Log.Inited {
            ; 初始化之前的记录只保留 ERROR（会触发一次延迟初始化）
            if (lvl > 1)
                return
            try Log.Init()
            if !Log.Inited
                return
        }
        if (lvl > Log.Level)
            return

        try {
            Log.Seq += 1
            ts := FormatTime(, "yyyy-MM-dd HH:mm:ss") "." Format("{:03}", A_MSec)
            line := Log.FormatLine(lvl, cat, msg, ts, A_TickCount - Log.SessionTick)

            if (Log.Lines.Length >= Log.MaxPending) {
                Log.Dropped += 1
                return
            }
            Log.Lines.Push(line)
            Log.PendingBytes += StrLen(line) * 2

            ; ERROR 同步镜像到旧的 error.log，兼容既有排错习惯；超过单文件上限轮转为 error.1.log
            if (lvl = 1) {
                try {
                    if FileExist(Log.ErrFile) && (FileGetSize(Log.ErrFile) > Log.MaxBytes) {
                        SplitPath(Log.ErrFile, , &errDir)
                        try FileMove(Log.ErrFile, errDir "\error.1.log", true)
                    }
                    FileAppend(ts "  " Log.Clean(cat " " msg) "`n", Log.ErrFile, "UTF-8")
                }
            }

            if (lvl <= 2 || Log.PendingBytes >= 8192) {
                Log.Flush()
            } else if !Log.FlushArmed {
                Log.FlushArmed := true
                SetTimer(TRLogFlushTick, -Log.FlushDelay)
            }
        }
    }

    static Error(cat, msg) {
        Log.Write(1, cat, msg)
    }

    static Warn(cat, msg) {
        Log.Write(2, cat, msg)
    }

    static Info(cat, msg) {
        Log.Write(3, cat, msg)
    }

    static Debug(cat, msg) {
        Log.Write(4, cat, msg)
    }

    static Trace(cat, msg) {
        Log.Write(5, cat, msg)
    }

    ; ------------------------------------------------------------
    ; 落盘：合并缓冲、按需轮转
    ; ------------------------------------------------------------
    static Flush() {
        Log.FlushArmed := false
        try SetTimer(TRLogFlushTick, 0)
        if (Log.Lines.Length = 0)
            return

        text := ""
        for line in Log.Lines
            text .= line
        Log.Lines := []
        Log.PendingBytes := 0

        dropped := Log.Dropped
        Log.Dropped := 0
        if (dropped > 0)
            text .= "(" Log.Clean("缓冲上限丢弃 " dropped " 条日志") ")`n"

        if !Log.FileOK
            return

        try {
            rotated := false
            if FileExist(Log.File) {
                if (FileGetSize(Log.File) + StrLen(text) * 3 > Log.MaxBytes) {
                    Log.Rotate()
                    rotated := true
                }
            }
            if rotated
                text := "===== 日志已轮转（上一份顺延为 trunner.1.log，本文件为续写）=====`n" text
            FileAppend(text, Log.File, "UTF-8")
        } catch {
            Log.FileOK := false
        }
    }

    ; 轮转命名：trunner.log → trunner.1.log → … → trunner.(Keep-1).log
    static Rotate() {
        try {
            last := Log.Keep - 1
            if (last >= 1) {
                try FileDelete(Log.Dir "\trunner." last ".log")
                i := last - 1
                while (i >= 1) {
                    src := Log.Dir "\trunner." i ".log"
                    if FileExist(src)
                        try FileMove(src, Log.Dir "\trunner." (i + 1) ".log", true)
                    i -= 1
                }
                if FileExist(Log.File)
                    try FileMove(Log.File, Log.Dir "\trunner.1.log", true)
            } else {
                if FileExist(Log.File)
                    try FileDelete(Log.File)
            }
        }
    }

    static Shutdown(reason := "") {
        if !Log.Inited
            return
        try {
            Log.Info("APP", "session_end reason=" (reason = "" ? "exit" : Log.Clean(reason))
                . " seq=" Log.Seq)
            Log.Flush()
        }
    }

    ; ------------------------------------------------------------
    ; 应用配置：Settings.json → logging 段（可选段，缺省用内置默认）
    ; 注意：watchdog / maxFileKB / keepFiles 修改后需重载脚本才完全生效
    ; ------------------------------------------------------------
    static Configure(jsonObj) {
        if (Type(jsonObj) != "Map" || !jsonObj.Has("logging"))
            return
        cfg := jsonObj["logging"]
        if (Type(cfg) != "Map")
            return
        try {
            if cfg.Has("level") && !Log.CliLevelLocked {
                if Type(cfg["level"]) = "String"
                    Log.SetLevel(cfg["level"])
            }
            if cfg.Has("maxFileKB") {
                kb := Integer(cfg["maxFileKB"])
                if (kb >= 64 && kb <= 65536)
                    Log.MaxBytes := kb * 1024
            }
            if cfg.Has("keepFiles") {
                k := Integer(cfg["keepFiles"])
                if (k >= 1 && k <= 20)
                    Log.Keep := k
            }
            if cfg.Has("watchdog")
                Log.Watchdog := cfg["watchdog"] ? true : false
        }
    }
}

; ------------------------------------------------------------
; 全局简写：调用点写 LogInfo("MOUSE", "...") 即可
; ------------------------------------------------------------
LogError(cat, msg) {
    Log.Error(cat, msg)
}

LogWarn(cat, msg) {
    Log.Warn(cat, msg)
}

LogInfo(cat, msg) {
    Log.Info(cat, msg)
}

LogDebug(cat, msg) {
    Log.Debug(cat, msg)
}

LogTrace(cat, msg) {
    Log.Trace(cat, msg)
}

; 异常统一格式：msg / what / line / stack 压成单行
LogErrorExc(cat, event, e) {
    msg := event
    try msg .= " msg=" Log.Clean(e.Message)
    try msg .= " what=" Log.Clean(e.What) " line=" e.Line " file=" Log.Clean(e.File)
    try msg .= " stack=" Log.Clean(e.Stack)
    Log.Error(cat, msg)
}

; 0.5s 缓冲定时器回调（一次性定时器，仅在有缓冲时挂起）
TRLogFlushTick() {
    Log.Flush()
}
