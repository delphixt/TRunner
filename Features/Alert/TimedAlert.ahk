; ============================================================
; Features/Alert/TimedAlert.ahk — 定时任务（V0.31 合并版）
;
; V0.31 的三件事：
;   1. 「定时提示」+「定时关机/重启/锁屏」合并成一个模块，统一叫「定时任务」。
;      触发方式（整点 / 指定时刻 / 固定间隔 / 一次性）与动作类型（提示 /
;      关机 / 重启 / 锁屏 / 打开程序或文件 / 关闭进程或程序）正交组合，
;      一套调度器跑全部任务。
;   2. 新增「一次性」触发：到某个绝对时刻执行一次，执行完自动停用该条。
;   3. 新增可选的倒计时浮窗：九宫格定位，显示距下一个任务的剩余时分秒，
;      剩余不足 1 分钟变红；平时 1 秒刷新一次，没有待触发任务时自动隐藏。
;
; 资源占用：仍然只注册一个一次性定时器（AlertFire）睡到下一个触发点，
;          倒计时浮窗开启时才有 1 个 1Hz 的轻量刷新；空闲 CPU 为 0。
;
; 数据文件：<脚本目录>\TRunner\Alerts.json
; ============================================================

AlertMgrGui := ""
AlertMgrLV := ""
AlertMgrNextText := ""
AlertMgrScopeCtl := ""
AlertMgrPickBtn := ""
AlertMgrChkThrough := ""
AlertMgrChkDrag := ""
AlertMgrChkCount := ""
AlertMgrSoundChk := ""
AlertMgrStrongChk := ""
AlertFile := ""
AlertData := Map()          ; 原始配置（enabled/sound/strong/alerts/countdown）
AlertRuntime := Map()       ; id -> { due:[秒], ptr:1 }
AlertCurDate := ""          ; 当前计算所用的日期 yyyyMMdd
AlertNextFireAt := ""       ; 下一次触发时刻（HH:mm:ss / 明日，仅用于界面与日志）
AlertNextFireTicks := 0     ; 下一次触发在 A_TickCount 上的时间点（0 = 无任务）
AlertNextTaskName := ""     ; 下一次触发的任务名（倒计时浮窗用）
AlertPaused := false
AlertDueCache := Map()      ; BuildAlertDue 记忆化：id -> Map(isoDay -> due[])，编辑/重载时整体失效

; ------------------------------------------------------------
; 字段安全读取：诊断参数与旧配置文件可能缺字段，不能直接 a["x"]
; ------------------------------------------------------------
AlertField(a, key, def := "") {
    if IsObject(a) && a.Has(key) && a[key] != ""
        return a[key]
    return def
}

AlertKinds() {
    return ["tip", "shutdown", "restart", "lock", "run", "kill"]
}

AlertKindText(kind) {
    switch kind {
        case "shutdown": return "关机"
        case "restart": return "重启"
        case "lock": return "锁屏"
        case "run": return "打开程序"
        case "kill": return "关闭程序"
        default: return "提示"
    }
}

; ------------------------------------------------------------
; 初始化 / 载入
; ------------------------------------------------------------
InitializeTimedAlertFeature() {
    global AlertFile, AlertData

    if (AlertFile = "")
        AlertFile := TRStatePath("Alerts.json")

    if (AlertData.Count = 0)
        LoadAlertData()

    ; 启动时就要把规则算成触发数组并注册定时器。
    ; 只载入配置不调度的话，等于"只有打开过界面才会响"。
    try {
        AlertRebuild()
        AlertReschedule()
    }

    FeatureManager.SetState("TimedAlert", "loaded")
    return true
}

LoadAlertData() {
    global AlertFile, AlertData, AlertPaused, AlertDueCache

    AlertDueCache := Map()  ; 配置重载，触发点缓存整体失效
    AlertData := Map()
    AlertData["enabled"] := true
    AlertData["sound"] := true
    AlertData["strong"] := false
    AlertData["alerts"] := []
    AlertData["countdown"] := Map("enabled", false, "corner", "top-right", "scope", "next"
        , "ids", [], "clickthrough", true, "draggable", false)

    if !FileExist(AlertFile)
        return true

    try {
        raw := FileRead(AlertFile, "UTF-8")
        obj := Json.Parse(raw)
        if (Type(obj) != "Map")
            return true
    } catch as e {
        ShowAppNotify("定时任务", "Alerts.json 解析失败，已使用默认配置。`n" e.Message, "error", 4000)
        return false
    }

    if obj.Has("enabled")
        AlertData["enabled"] := obj["enabled"] ? true : false
    if obj.Has("sound")
        AlertData["sound"] := obj["sound"] ? true : false
    if obj.Has("strong")
        AlertData["strong"] := obj["strong"] ? true : false

    if obj.Has("countdown") && Type(obj["countdown"]) = "Map" {
        cd := obj["countdown"]
        cdMap := Map()
        cdMap["enabled"] := cd.Has("enabled") ? (cd["enabled"] ? true : false) : false
        cdMap["corner"] := cd.Has("corner") ? String(cd["corner"]) : "top-right"
        ; 显示范围与勾选的任务必须一起持久化，否则重启后「指定任务」会退化为「最近一条」
        cdMap["scope"] := "next"
        if cd.Has("scope") && Type(cd["scope"]) = "String" {
            sc := String(cd["scope"])
            if (sc = "next" || sc = "selected" || sc = "all")
                cdMap["scope"] := sc
        }
        ids := []
        if cd.Has("ids") && Type(cd["ids"]) = "Array" {
            for v in cd["ids"] {
                try ids.Push(Integer(v))
            }
        }
        cdMap["ids"] := ids
        cdMap["clickthrough"] := cd.Has("clickthrough") ? (cd["clickthrough"] ? true : false) : true
        cdMap["draggable"] := cd.Has("draggable") ? (cd["draggable"] ? true : false) : false
        if cd.Has("x") && cd["x"] != "" {
            try cdMap["x"] := Integer(cd["x"])
        }
        if cd.Has("y") && cd["y"] != "" {
            try cdMap["y"] := Integer(cd["y"])
        }
        AlertData["countdown"] := cdMap
    }

    list := []
    if obj.Has("alerts") && Type(obj["alerts"]) = "Array" {
        for it in obj["alerts"] {
            a := NormalizeAlert(it)
            if IsObject(a)
                list.Push(a)
        }
    }
    AlertData["alerts"] := list
    return true
}

NormalizeAlert(it) {
    if (Type(it) != "Map")
        return ""
    a := Map()
    a["id"] := it.Has("id") ? Integer(it["id"]) : 0
    a["name"] := it.Has("name") ? String(it["name"]) : "任务"
    a["message"] := it.Has("message") ? String(it["message"]) : ""
    a["enabled"] := (it.Has("enabled") && !it["enabled"]) ? false : true

    kind := it.Has("kind") ? String(it["kind"]) : "tip"
    if !(kind = "tip" || kind = "shutdown" || kind = "restart" || kind = "lock" || kind = "run" || kind = "kill")
        kind := "tip"
    a["kind"] := kind

    a["target"] := it.Has("target") ? String(it["target"]) : ""
    a["args"] := it.Has("args") ? String(it["args"]) : ""
    a["delay"] := it.Has("delay") ? Integer(it["delay"]) : 60
    a["at"] := it.Has("at") ? String(it["at"]) : ""

    a["mode"] := it.Has("mode") ? String(it["mode"]) : "hourly"
    a["start"] := it.Has("start") ? String(it["start"]) : "09:00"
    a["end"] := it.Has("end") ? String(it["end"]) : "18:00"
    a["minute"] := it.Has("minute") ? Integer(it["minute"]) : 0
    a["times"] := it.Has("times") ? String(it["times"]) : ""
    a["interval"] := it.Has("interval") ? Integer(it["interval"]) : 45
    a["unit"] := it.Has("unit") ? String(it["unit"]) : "min"
    a["weekdays"] := it.Has("weekdays") ? String(it["weekdays"]) : ""
    if (a["message"] = "")
        a["message"] := a["name"]
    return a
}

SaveAlertData() {
    global AlertFile, AlertData, AlertDueCache, AlertMgrGui

    AlertDueCache := Map()  ; 任何保存都意味着规则可能变了，缓存整体失效

    try {
        TREnsureDataDir()
        text := Json.Stringify(AlertData, true, 2)
        tmp := AlertFile ".tmp"
        ; 上次正常保存后 tmp 已被移走，FileDelete 找不到文件会抛（2）系统找不到指定的文件
        if FileExist(tmp)
            try FileDelete(tmp)
        FileAppend(text, tmp, "UTF-8")
        FileMove(tmp, AlertFile, true)
        return true
    } catch as e {
        LogErrorExc("ALERT", "save_failed", e)
        ; 管理窗口开着属于交互式保存：按程序约定用出错弹窗，避免用户以为已保存
        if IsObject(AlertMgrGui) {
            try {
                if WinExist("ahk_id " AlertMgrGui.Hwnd) {
                    OwnedMsgBox(AlertMgrGui, "定时任务保存失败：`n`n" e.Message "`n`n详情见 TRunner\error.log。",
                        AppName " " AppVersion " - 定时任务", "IconX")
                    return false
                }
            } catch {
            }
        }
        ShowAppNotify("定时任务", "保存失败：" e.Message, "error", 4200)
        return false
    }
}

; ------------------------------------------------------------
; 触发时刻计算
; ------------------------------------------------------------
ParseHM(text, &h, &m) {
    h := 0, m := 0
    if !RegExMatch(Trim(String(text)), "^(\d{1,2}):(\d{1,2})$", &mm)
        return false
    hh := Integer(mm[1])
    mi := Integer(mm[2])
    if (hh < 0 || hh > 23 || mi < 0 || mi > 59)
        return false
    h := hh, m := mi
    return true
}

; 支持 "yyyy-MM-dd HH:mm[:ss]"、"yyyy/MM/dd HH:mm" 与只写 "HH:mm"（= 今天）
ParseDateTimeText(text, &y, &mo, &d, &h, &mi, &s) {
    y := 0, mo := 0, d := 0, h := 0, mi := 0, s := 0
    t := Trim(String(text))

    if RegExMatch(t, "^(\d{1,2}):(\d{1,2})(?::(\d{1,2}))?$", &m1) {
        hh := Integer(m1[1]), mm := Integer(m1[2])
        ss := (m1[3] = "") ? 0 : Integer(m1[3])
        if (hh > 23 || mm > 59 || ss > 59)
            return false
        y := Integer(A_YYYY), mo := Integer(A_MM), d := Integer(A_DD)
        h := hh, mi := mm, s := ss
        return true
    }

    if !RegExMatch(t, "^(\d{4})[-/](\d{1,2})[-/](\d{1,2})[ T](\d{1,2}):(\d{1,2})(?::(\d{1,2}))?$", &m2)
        return false
    yy := Integer(m2[1]), mm := Integer(m2[2]), dd := Integer(m2[3])
    hh := Integer(m2[4]), mi2 := Integer(m2[5])
    ss := (m2[6] = "") ? 0 : Integer(m2[6])
    if (mm < 1 || mm > 12 || dd < 1 || dd > 31 || hh > 23 || mi2 > 59 || ss > 59)
        return false
    ; 校验真实日期（如 2026-02-30 不能通过）：转成时间戳后再格式化比对
    stamp := Format("{:04}{:02}{:02}{:02}{:02}{:02}", yy, mm, dd, hh, mi2, ss)
    try {
        if (FormatTime(stamp, "yyyyMMddHHmmss") != stamp)
            return false
    } catch {
        return false
    }
    y := yy, mo := mm, d := dd, h := hh, mi := mi2, s := ss
    return true
}

; 秒数 → "HH:mm:ss"
SecToText(sec) {
    sec := Mod(sec, 86400)
    return Format("{:02}:{:02}:{:02}", sec // 3600, Mod(sec // 60, 60), Mod(sec, 60))
}

; 今天（A_WDay）对应的 ISO 星期：1=周一 … 7=周日
TodayIsoWeekday() {
    return (A_WDay = 1) ? 7 : A_WDay - 1
}

; 现在 + N 分钟 → "yyyy-MM-dd HH:mm"（编辑器里的快捷按钮用）
NowPlusMinutesText(minutes) {
    return FormatTime(DateAdd(A_Now, minutes, "Minutes"), "yyyy-MM-dd HH:mm")
}

; 计算某个任务在指定星期几的触发时刻（秒数数组，升序去重）
; 记忆化：同一任务同一星期几只算一次；编辑/重载/跨天时 AlertDueCache 整体失效
BuildAlertDue(a, isoDay := 0) {
    global AlertDueCache

    due := []
    if !IsObject(a)
        return due
    if !(a.Has("enabled") ? a["enabled"] : true)
        return due

    mode := AlertField(a, "mode", "hourly")

    ; ---- 记忆化缓存（一次性模式依赖绝对日期"今天"，不走缓存）----
    cached := false
    if (mode != "once" && a.Has("id") && a["id"] != 0) {
        d := (isoDay = 0) ? TodayIsoWeekday() : isoDay
        if !AlertDueCache.Has(a["id"])
            AlertDueCache[a["id"]] := Map()
        perId := AlertDueCache[a["id"]]
        if perId.Has(d)
            return perId[d]
        cached := true
    }

    ; ---- 一次性：绝对时刻，只看今天 ----
    if (mode = "once") {
        at := Trim(AlertField(a, "at", ""))
        if (at = "")
            return due
        if !ParseDateTimeText(at, &yy, &mo, &dd, &hh, &mi, &ss)
            return due
        if !(yy = Integer(A_YYYY) && mo = Integer(A_MM) && dd = Integer(A_DD))
            return due
        due.Push(hh * 3600 + mi * 60 + ss)
        return due
    }

    if (isoDay = 0)
        isoDay := TodayIsoWeekday()
    wd := AlertField(a, "weekdays", "")
    if (wd != "" && !InStr("," wd ",", "," isoDay ","))
        return due

    startH := 0, startM := 0, endH := 0, endM := 0
    if !ParseHM(AlertField(a, "start", "09:00"), &startH, &startM)
        return due
    if !ParseHM(AlertField(a, "end", "18:00"), &endH, &endM)
        return due
    startSec := startH * 3600 + startM * 60
    endSec := endH * 3600 + endM * 60
    if (endSec <= startSec)
        return due

    switch mode {
        case "hourly":
            minutes := Integer(AlertField(a, "minute", 0))
            if (minutes < 0 || minutes > 59)
                minutes := 0
            loop 24 {
                t := (A_Index - 1) * 3600 + minutes * 60
                if (t >= startSec && t <= endSec)
                    due.Push(t)
            }

        case "times":
            for part in StrSplit(AlertField(a, "times", ""), ",") {
                if !ParseHM(part, &hh, &mi)
                    continue
                t := hh * 3600 + mi * 60
                if (t >= startSec && t <= endSec)
                    due.Push(t)
            }

        case "duration":
            step := Integer(AlertField(a, "interval", 45))
            if (AlertField(a, "unit", "min") = "sec")
                step := step
            else
                step := step * 60
            if (step < 1)
                return []
            t := startSec
            guard := 0
            while (t <= endSec && guard < 2000) {
                due.Push(t)
                t += step
                guard++
            }
    }

    ; 升序 + 去重：hourly/duration 生成即严格升序且无重复，直接跳过排序；
    ; 只有 times（用户手填顺序不定、可能有重复）才需要排序
    if (mode = "times" && due.Length > 1) {
        sorted := []
        for _, v in due {
            inserted := false
            for idx, sv in sorted {
                if (v < sv) {
                    sorted.InsertAt(idx, v)
                    inserted := true
                    break
                }
                if (v = sv) {
                    inserted := true
                    break
                }
            }
            if !inserted
                sorted.Push(v)
        }
        due := sorted
    }

    if cached
        AlertDueCache[a["id"]][isoDay] := due
    return due
}

; 重建当天全部任务的触发数组
AlertRebuild() {
    global AlertData, AlertRuntime, AlertCurDate, AlertDueCache

    AlertDueCache := Map()  ; 跨天/重建调度，缓存整体失效
    AlertCurDate := A_YYYY A_MM A_DD
    AlertRuntime := Map()
    for a in AlertData["alerts"] {
        AlertRuntime[a["id"]] := { due: BuildAlertDue(a), ptr: 1 }
    }
}

; ------------------------------------------------------------
; 调度：只注册一个一次性定时器，睡到下一个触发点
; ------------------------------------------------------------
AlertReschedule() {
    global AlertData, AlertRuntime, AlertCurDate, AlertNextFireAt, AlertPaused
    global AlertNextFireTicks, AlertNextTaskName

    AlertNextFireTicks := 0
    AlertNextTaskName := ""

    if AlertPaused || !AlertData["enabled"] {
        TimerManager.Stop("AlertFire")
        AlertNextFireAt := ""
        RefreshTaskCountdown()
        UpdateAlertNextText()
        return
    }
    if (AlertCurDate != A_YYYY A_MM A_DD)
        AlertRebuild()

    curSec := A_Hour * 3600 + A_Min * 60 + A_Sec
    best := -1
    bestText := ""

    for a in AlertData["alerts"] {
        if !a["enabled"]
            continue
        rt := AlertRuntime.Has(a["id"]) ? AlertRuntime[a["id"]] : 0
        if !IsObject(rt)
            continue
        while (rt.ptr <= rt.due.Length) {
            t := rt.due[rt.ptr]
            if (t > curSec) {
                cand := (t - curSec) * 1000 - A_MSec
                if (best < 0 || cand < best) {
                    best := cand
                    bestText := SecToText(t)
                    AlertNextTaskName := AlertField(a, "name", "")
                }
                break
            }
            rt.ptr++
        }
    }

    if (best < 0) {
        ; 今天没有了：明天 0 点后再算一次
        best := (86400 - curSec) * 1000 + 5000
        bestText := "明日 00:00"
        AlertNextTaskName := ""
    } else {
        AlertNextFireTicks := A_TickCount + best
    }

    if (best < 200)
        best := 200
    ; 最长睡 1 小时，兼容手动改系统时间 / 休眠恢复
    if (best > 3600000)
        best := 3600000

    if (AlertNextFireTicks > 0) {
        ; 被上面的 200ms / 1h 上限截断时，用实际睡眠时长修正
        remain := best
        AlertNextFireTicks := A_TickCount + remain
    }

    AlertNextFireAt := bestText
    TimerManager.After("AlertFire", AlertFire, best)

    RefreshTaskCountdown()
    UpdateAlertNextText()
}

AlertNextDayHint() {
    return "首个触发点"
}

AlertFire() {
    global AlertData, AlertRuntime, AlertCurDate, AlertPaused

    if AlertPaused || !AlertData["enabled"] {
        TimerManager.Stop("AlertFire")
        return
    }
    if (AlertCurDate != A_YYYY A_MM A_DD)
        AlertRebuild()

    curSec := A_Hour * 3600 + A_Min * 60 + A_Sec
    onceChanged := false

    for a in AlertData["alerts"] {
        if !a["enabled"]
            continue
        rt := AlertRuntime.Has(a["id"]) ? AlertRuntime[a["id"]] : 0
        if !IsObject(rt)
            continue

        if (rt.ptr <= rt.due.Length && rt.due[rt.ptr] <= curSec) {
            ExecuteAlertTask(a)
            ; 跳过所有已经错过的时刻，避免休眠唤醒后连续刷屏
            while (rt.ptr <= rt.due.Length && rt.due[rt.ptr] <= curSec)
                rt.ptr++

            ; 一次性任务执行完就收工，避免明天同一时刻再来一次
            if (AlertField(a, "mode", "hourly") = "once") {
                a["enabled"] := false
                onceChanged := true
            }
        }
    }

    if onceChanged {
        SaveAlertData()
        try RefreshAlertList()
    }

    AlertReschedule()
}

; ------------------------------------------------------------
; 任务动作分发
; ------------------------------------------------------------
ExecuteAlertTask(a) {
    global AlertData

    kind := AlertField(a, "kind", "tip")
    name := AlertField(a, "name", "定时任务")
    t0 := A_TickCount
    LogInfo("ALERT", "task_fire name=" Log.Clean(name) " kind=" kind " mode=" AlertField(a, "mode", "hourly"))

    if (A_Args.Length && String(A_Args[1]) = "--alertfire")
        try FileAppend("ExecuteAlertTask " FormatTime(, "HH:mm:ss") " 「" name "」 kind=" kind "`n",
            TRStatePath("alertfire.log"), "UTF-8")

    try {
    switch kind {
        case "tip":
            FireTipAlert(a)

        case "shutdown", "restart":
            delay := Integer(AlertField(a, "delay", 60))
            if (delay < 0)
                delay := 0
            ok := RunSystemShutdown(kind, delay)
            if ok
                ShowAppNotify("定时任务", name "：系统将在 " delay " 秒后" (kind = "restart" ? "重启" : "关机") "。", "ok", 6000)
            else
                ShowAppNotify("定时任务", name "：执行" (kind = "restart" ? "重启" : "关机") "命令失败，请查看 TRunner\error.log。", "error", 7000)

        case "lock":
            ShowAppNotify("定时任务", name "：正在锁屏。", "ok", 2500)
            Sleep 300
            try DllCall("LockWorkStation")

        case "run":
            target := ExpandEnvVars(Trim(AlertField(a, "target", "")))
            if (target = "") {
                ShowAppNotify("定时任务", name "：没有配置要打开的程序或文件。", "error", 6000)
            } else {
                cmd := '"' target '"'
                argsText := Trim(AlertField(a, "args", ""))
                if (argsText != "")
                    cmd .= " " argsText
                try {
                    Run(cmd, A_ScriptDir)
                    ShowAppNotify("定时任务", name "：已打开 " target, "ok", 4000)
                } catch as e {
                    LogErrorExc("ALERT", "run_failed name=" Log.Clean(name) " target=" Log.Clean(target), e)
                    ShowAppNotify("定时任务", name "：打开失败 " e.Message, "error", 6000)
                }
            }

        case "kill":
            target := Trim(AlertField(a, "target", ""))
            err := CloseTargetProcessOrWindow(target)
            if (err = "")
                ShowAppNotify("定时任务", name "：已关闭 " target, "ok", 4000)
            else
                ShowAppNotify("定时任务", name "：" err, "error", 6000)

        default:
            FireTipAlert(a)
    }
    } finally {
        LogDebug("ALERT", "task_done name=" Log.Clean(name) " kind=" kind " elapsed=" (A_TickCount - t0) "ms")
    }
}

FireTipAlert(a) {
    global AlertData
    text := AlertField(a, "message", "")
    if (text = "")
        text := AlertField(a, "name", "定时任务")
    if (A_Args.Length && String(A_Args[1]) = "--alertfire")
        try FileAppend("FireTipAlert " FormatTime(, "HH:mm:ss") " 「" AlertField(a, "name", "") "」`n",
            TRStatePath("alertfire.log"), "UTF-8")

    ; 强提示：居中大卡片，常驻到点「知道了」（自带双响提示音）
    if (AlertData.Has("strong") && AlertData["strong"]) {
        ShowStrongAlert("定时任务  " FormatTime(, "HH:mm"), text)
        return
    }
    ShowAlertNotification(text, AlertData["sound"])
}

RunSystemShutdown(action, delaySec) {
    flag := (action = "restart") ? "/r" : "/s"
    try {
        ; flag / delaySec 均为内部生成的受控值（delaySec 已 Integer 强转），直接调 shutdown.exe 免去一层 shell
        exitCode := RunWait('shutdown.exe ' flag ' /t ' delaySec, , "Hide")
        return (exitCode = 0)
    } catch as e {
        try FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") "  执行关机命令失败：" e.Message "`n",
            TRStatePath("error.log"), "UTF-8")
        return false
    }
}

; 关闭进程或窗口：空串表示成功，否则返回失败原因
CloseTargetProcessOrWindow(target) {
    t := Trim(String(target))
    if (t = "")
        return "没有配置要关闭的进程或窗口"

    ; 形如 xxx.exe：按进程名关
    if RegExMatch(t, "i)\.exe$") {
        try {
            if ProcessExist(t) {
                ProcessClose(t)
                return ""
            }
        } catch as e {
            return "关闭进程失败：" e.Message
        }
        return "未找到进程 " t
    }

    ; 先按窗口标题/类名关（发 WM_CLOSE，温和）
    try {
        if WinExist(t) {
            WinClose(t)
            return ""
        }
    } catch {
    }

    ; 再按进程名兜底
    try {
        if ProcessExist(t) {
            ProcessClose(t)
            return ""
        }
    } catch {
    }

    return "未找到窗口或进程 " t
}

; ------------------------------------------------------------
; 管理窗口
; ------------------------------------------------------------
; 兼容旧名字：老配置与旧托盘项不用改即可继续用
ShowReminderManager(*) {
    ShowTimedAlertManager()
}

ShowTimedAlertManager(*) {
    global AlertMgrGui, AlertMgrLV, AlertMgrNextText
    global AlertMgrScopeCtl, AlertMgrPickBtn, AlertMgrChkThrough, AlertMgrChkDrag, AlertMgrChkCount

    InitializeTimedAlertFeature()

    if IsObject(AlertMgrGui) {
        try {
            if WinExist("ahk_id " AlertMgrGui.Hwnd) {
                AlertMgrGui.Show()
                WinActivate("ahk_id " AlertMgrGui.Hwnd)
                RefreshAlertList()
                return
            }
        } catch {
            AlertMgrGui := ""
        }
    }

    ; 不用 +AlwaysOnTop：管理窗口置顶会把提示框压在后面看不到
    g := Gui("-MinimizeBox", "定时任务 - " AppName " " AppVersion)
    g.SetFont("s10", "微软雅黑")

    lv := g.Add("ListView", "xm ym w800 h300 Grid -Multi",
        ["编号", "名称", "动作", "模式", "规则", "周几", "状态"])
    AlertMgrLV := lv
    lv.OnEvent("DoubleClick", (*) => EditSelectedAlert())

    btnAdd := g.Add("Button", "xm y+10 w80 Default", "新增")
    btnEdit := g.Add("Button", "x+8 w80", "编辑")
    btnDel := g.Add("Button", "x+8 w80", "删除")
    btnToggle := g.Add("Button", "x+12 w90", "启用/停用")
    btnTest := g.Add("Button", "x+8 w80", "测试")
    btnAbort := g.Add("Button", "x+12 w150", "取消系统关机/重启")
    btnClose := g.Add("Button", "x+10 w90", "关闭窗口")

    chkAll := g.Add("Checkbox", "xm y+12 w80", "总开关")
    chkSound := g.Add("Checkbox", "x+8 yp w80", "提示音")
    chkStrong := g.Add("Checkbox", "x+8 yp w80", "强提示")

    chkCount := g.Add("Checkbox", "x+18 yp w100", "显示倒计时")
    chkThrough := g.Add("Checkbox", "x+6 yp w92", "鼠标穿透")
    chkDrag := g.Add("Checkbox", "x+6 yp w86", "可拖动")

    ; V0.31.1：倒计时可以显示最近一条 / 指定的若干条 / 全部任务
    g.Add("Text", "xm y+12 w90", "倒计时显示:")
    cbScope := g.Add("DropDownList", "x+2 yp-4 w150", ["最近触发的一条", "指定任务", "全部任务"])
    switch AlertCountdownCfg()["scope"] {
        case "selected": cbScope.Value := 2
        case "all": cbScope.Value := 3
        default: cbScope.Value := 1
    }
    btnPick := g.Add("Button", "x+8 yp w110", "选择任务…")
    g.Add("Text", "x+8 yp+4 w420 c666666", "「指定任务」可多选（未勾选的不显示）；勾选「可拖动」后按住浮窗可拖到任意位置")

    AlertMgrScopeCtl := cbScope
    AlertMgrPickBtn := btnPick
    AlertMgrChkThrough := chkThrough
    AlertMgrChkDrag := chkDrag
    AlertMgrChkCount := chkCount

    AlertMgrNextText := g.Add("Text", "xm y+12 w800 c666666", "下次触发：—")
    g.Add("Text", "xm y+4 w800 c666666",
        "动作与触发方式自由组合：整点 / 指定时刻 / 固定间隔 / 一次性。"
        . "周几留空=每天；一次性执行完会自动停用。")

    btnAdd.OnEvent("Click", AddAlert)
    btnEdit.OnEvent("Click", (*) => EditSelectedAlert())
    btnDel.OnEvent("Click", DeleteSelectedAlert)
    btnToggle.OnEvent("Click", ToggleSelectedAlert)
    btnTest.OnEvent("Click", TestAlertNotification)
    btnAbort.OnEvent("Click", (*) => CancelScheduledPowerTasks())
    btnClose.OnEvent("Click", ShutdownTimedAlertFeature)
    chkAll.OnEvent("Click", ToggleAlertGlobal)
    chkSound.OnEvent("Click", ToggleAlertSound)
    chkStrong.OnEvent("Click", ToggleAlertStrong)
    chkCount.OnEvent("Click", ToggleAlertCountdown)
    chkThrough.OnEvent("Click", ToggleAlertCountdownThrough)
    chkDrag.OnEvent("Click", ToggleAlertCountdownDraggable)
    cbScope.OnEvent("Change", ChangeAlertCountdownScope)
    btnPick.OnEvent("Click", PickCountdownTasks)
    g.OnEvent("Close", ShutdownTimedAlertFeature)
    g.OnEvent("Escape", ShutdownTimedAlertFeature)

    AlertMgrGui := g
    chkAll.Value := AlertData["enabled"]
    chkSound.Value := AlertData["sound"]
    chkStrong.Value := (AlertData.Has("strong") && AlertData["strong"]) ? true : false

    cd := AlertCountdownCfg()
    SyncCountdownMgrControls(cd)

    RefreshAlertList()
    g.Show("w830 h545")

    AlertRebuild()
    AlertReschedule()
    FeatureManager.SetState("TimedAlert", "running")
}

RefreshAlertList() {
    global AlertMgrLV, AlertData, AlertRuntime, AlertNextFireAt

    if !IsObject(AlertMgrLV)
        return

    try AlertMgrLV.Delete()
    for a in AlertData["alerts"] {
        try {
            AlertMgrLV.Add(,
                String(a["id"]),
                String(a["name"]),
                String(AlertKindText(AlertField(a, "kind", "tip"))),
                String(AlertModeText(AlertField(a, "mode", "hourly"))),
                String(AlertRuleText(a)),
                String((AlertField(a, "weekdays", "") = "") ? "每天" : AlertWeekdayText(a["weekdays"])),
                String(a["enabled"] ? "✔ 启用" : "✖ 停用"))
        } catch as e {
            try FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") "  列表写入失败："
                . e.Message "`n", TRStatePath("error.log"), "UTF-8")
        }
    }
    loop 7
        try AlertMgrLV.ModifyCol(A_Index, "AutoHdr")
    ; AutoHdr 在空列表上会按表头文字收到很窄，明确给宽度更稳
    widths := [52, 152, 80, 80, 250, 66, 62]
    for i, w in widths
        try AlertMgrLV.ModifyCol(i, w)

    UpdateAlertNextText()

    ; 托盘 Tooltip 里的「定时任务：N 条已启用」跟着刷新
    try UpdateTrayStatus()
}

UpdateAlertNextText() {
    global AlertMgrNextText, AlertNextFireAt, AlertNextTaskName, AlertNextFireTicks

    if !IsObject(AlertMgrNextText)
        return
    if (AlertNextFireAt = "")
        txt := "下次触发：—（总开关关闭或没有启用的任务）"
    else if (AlertNextTaskName = "")
        txt := "下次触发：" AlertNextFireAt
    else
        txt := "下次触发：" AlertNextFireAt "　" AlertNextTaskName
    try AlertMgrNextText.Value := txt
}

AlertModeText(mode) {
    switch mode {
        case "hourly": return "整点"
        case "times": return "指定时刻"
        case "duration": return "固定间隔"
        case "once": return "一次性"
        default: return mode
    }
}

AlertRuleText(a) {
    mode := AlertField(a, "mode", "hourly")
    if (mode = "once")
        return "在 " AlertField(a, "at", "（未设置）") " 执行一次"

    span := AlertField(a, "start", "09:00") " - " AlertField(a, "end", "18:00")
    switch mode {
        case "hourly":
            return span "　每个整点 +" AlertField(a, "minute", 0) " 分"
        case "times":
            t := AlertField(a, "times", "")
            return span "　" ((t = "") ? "（未设置）" : t)
        case "duration":
            return span "　每 " AlertField(a, "interval", 45) (AlertField(a, "unit", "min") = "sec" ? " 秒" : " 分钟")
        default:
            return span
    }
}

AlertWeekdayText(days) {
    static names := ["一", "二", "三", "四", "五", "六", "日"]
    out := ""
    for i, n in names {
        if InStr("," days ",", "," i ",")
            out .= n
    }
    return (out = "") ? "每天" : "周" out
}

AddAlert(*) {
    global AlertData
    nextId := 1
    for a in AlertData["alerts"] {
        if (a["id"] >= nextId)
            nextId := a["id"] + 1
    }
    a := Map(
        "id", nextId,
        "name", "新任务",
        "message", "该休息一下了",
        "enabled", true,
        "kind", "tip",
        "target", "",
        "args", "",
        "delay", 60,
        "at", "",
        "mode", "hourly",
        "start", "09:00",
        "end", "18:00",
        "minute", 0,
        "times", "09:30",
        "interval", 45,
        "unit", "min",
        "weekdays", ""
    )
    ShowAlertEditor(a, true)
}

SelectedAlert() {
    global AlertMgrLV, AlertData
    if !IsObject(AlertMgrLV)
        return ""
    row := AlertMgrLV.GetNext()
    if !row
        return ""
    id := Integer(AlertMgrLV.GetText(row, 1))
    for a in AlertData["alerts"] {
        if (a["id"] = id)
            return a
    }
    return ""
}

EditSelectedAlert(*) {
    global AlertMgrGui
    a := SelectedAlert()
    if !IsObject(a) {
        ShowInlineToast(AlertMgrGui, "请先在列表里选中一条任务，再点「编辑」。")
        return
    }
    ShowAlertEditor(a, false)
}

DeleteSelectedAlert(*) {
    global AlertData, AlertMgrGui
    a := SelectedAlert()
    if !IsObject(a) {
        ShowInlineToast(AlertMgrGui, "请先在列表里选中一条任务，再点「删除」。")
        return
    }
    if (OwnedMsgBox(AlertMgrGui, "确定删除任务「" a["name"] "」？", AppName, "YesNo Icon!") != "Yes")
        return
    newList := []
    for it in AlertData["alerts"] {
        if (it["id"] != a["id"])
            newList.Push(it)
    }
    AlertData["alerts"] := newList
    SaveAlertData()
    AlertRebuild()
    AlertReschedule()
    RefreshAlertList()
    ShowInlineToast(AlertMgrGui, "已删除「" a["name"] "」。", 2000)
}

ToggleSelectedAlert(*) {
    global AlertData, AlertMgrGui, AlertMgrLV
    a := SelectedAlert()
    if !IsObject(a) {
        ShowInlineToast(AlertMgrGui, "请先在列表里选中一条任务，再点「启用/停用」。")
        return
    }
    a["enabled"] := !a["enabled"]
    SaveAlertData()
    AlertRebuild()
    AlertReschedule()
    RefreshAlertList()

    ; 列表状态文字 + 窗口内轻提示双重反馈，状态一眼可辨
    try {
        row := AlertMgrLV.GetNext(0)
        while row {
            if (Integer(AlertMgrLV.GetText(row, 1)) = a["id"]) {
                AlertMgrLV.Modify(row, "Select Vis")
                break
            }
            row := AlertMgrLV.GetNext(row)
        }
    }
    ShowInlineToast(AlertMgrGui,
        "「" a["name"] "」已" (a["enabled"] ? "启用，将按规则执行。" : "停用，不再触发。"), 2400)
}

ToggleAlertGlobal(ctrl, *) {
    global AlertData, AlertMgrGui
    AlertData["enabled"] := ctrl.Value
    SaveAlertData()
    if AlertData["enabled"] {
        AlertRebuild()
        AlertReschedule()
    } else {
        TimerManager.Stop("AlertFire")
        RefreshTaskCountdown()
    }
    RefreshAlertList()
    ShowInlineToast(AlertMgrGui, AlertData["enabled"] ? "总开关已打开。" : "总开关已关闭，全部任务暂停。", 2200)
}

ToggleAlertSound(ctrl, *) {
    global AlertData
    AlertData["sound"] := ctrl.Value
    SaveAlertData()
}

; 强提示：到点弹出居中大卡片，需手动点「知道了」关闭
ToggleAlertStrong(ctrl, *) {
    global AlertData, AlertMgrGui
    AlertData["strong"] := ctrl.Value
    SaveAlertData()
    if ctrl.Value
        ShowInlineToast(AlertMgrGui, "已开启强提示：到点弹居中大卡片，需点「知道了」。", 3000)
    else
        ShowInlineToast(AlertMgrGui, "已关闭强提示：到点只显示右下角通知条。", 2400)
}

AlertCountdownCfg() {
    global AlertData
    cfg := Map("enabled", false, "corner", "top-right", "scope", "next", "ids", []
        , "clickthrough", true, "draggable", false, "x", "", "y", "")
    if AlertData.Has("countdown") && IsObject(AlertData["countdown"]) {
        cd := AlertData["countdown"]
        if cd.Has("enabled")
            cfg["enabled"] := cd["enabled"] ? true : false
        if cd.Has("corner")
            cfg["corner"] := String(cd["corner"])
        if cd.Has("scope") && Type(cd["scope"]) = "String" {
            sc := String(cd["scope"])
            if (sc = "next" || sc = "selected" || sc = "all")
                cfg["scope"] := sc
        }
        if cd.Has("ids") && Type(cd["ids"]) = "Array" {
            ids := []
            for v in cd["ids"] {
                try ids.Push(Integer(v))
            }
            cfg["ids"] := ids
        }
        if cd.Has("clickthrough")
            cfg["clickthrough"] := cd["clickthrough"] ? true : false
        if cd.Has("draggable")
            cfg["draggable"] := cd["draggable"] ? true : false
        if cd.Has("x") && cd["x"] != "" {
            try cfg["x"] := Integer(cd["x"])
        }
        if cd.Has("y") && cd["y"] != "" {
            try cfg["y"] := Integer(cd["y"])
        }
    }
    ; 可拖动时必须能收到鼠标消息：强制关闭鼠标穿透
    if cfg["draggable"]
        cfg["clickthrough"] := false
    return cfg
}

; 把倒计时窗口的鼠标穿透状态同步到窗口样式（可拖动 = 不穿透）
TaskCountdownApplyMouseMode(cd) {
    global TaskCountdownGui
    if !IsObject(TaskCountdownGui)
        return
    hwnd := TaskCountdownGui.Hwnd
    if !hwnd
        return
    longFunc := A_PtrSize = 8 ? "user32\GetWindowLongPtr" : "user32\GetWindowLong"
    setFunc := A_PtrSize = 8 ? "user32\SetWindowLongPtr" : "user32\SetWindowLong"
    ex := DllCall(longFunc, "Ptr", hwnd, "Int", -20, "Ptr")
    ex |= 0x80000      ; WS_EX_LAYERED
    ex |= 0x08000000   ; WS_EX_NOACTIVATE
    through := (cd["clickthrough"] && !cd["draggable"])
    if through
        ex |= 0x20     ; WS_EX_TRANSPARENT
    else
        ex &= ~0x20
    DllCall(setFunc, "Ptr", hwnd, "Int", -20, "Ptr", ex)
}

; 倒计时范围下拉：1=最近触发的一条 2=指定任务 3=全部任务
ChangeAlertCountdownScope(ctrl, *) {
    global AlertMgrGui
    scope := "next"
    switch ctrl.Value {
        case 2: scope := "selected"
        case 3: scope := "all"
    }
    cd := SetCountdownScope(scope)
    if (scope = "selected" && cd["ids"].Length = 0)
        ShowInlineToast(AlertMgrGui, "请再点「选择任务…」勾选要显示倒计时的任务。", 3200)
    else
        ShowInlineToast(AlertMgrGui, "倒计时显示范围已更新。", 2000)
}

; 多选对话框：勾选要显示倒计时的任务（可多选）；可重入，不阻塞主循环
; V0.42：管理窗口没开时（从倒计时右键菜单进入）也能用，owner 自适应
PickCountdownTasks(*) {
    global AlertData, AlertMgrGui

    alerts := AlertData["alerts"]
    owner := IsObject(AlertMgrGui) ? AlertMgrGui : 0
    if (alerts.Length = 0) {
        ShowInlineToast(owner, "还没有定时任务，先点「新增」添加一条。", 2800)
        return
    }
    cd := AlertCountdownCfg()
    sel := Map()
    for id in cd["ids"]
        sel[id] := true

    g := Gui((IsObject(owner) ? "+Owner" owner.Hwnd " " : "") "-MinimizeBox", "选择倒计时任务")
    g.SetFont("s10", "微软雅黑")
    lv := g.Add("ListView", "xm ym w420 h250 Grid -Multi Checked", ["编号", "名称", "动作", "模式"])
    row := 0
    for a in alerts {
        row++
        lv.Add(, String(a["id"]), String(a["name"]),
            String(AlertKindText(AlertField(a, "kind", "tip"))),
            String(AlertModeText(AlertField(a, "mode", "hourly"))))
        if sel.Has(a["id"])
            lv.Modify(row, "Check")
    }
    widths := [56, 190, 86, 80]
    for i, w in widths
        lv.ModifyCol(i, w)
    g.Add("Text", "xm y+8 w420 c666666", "勾选后点「确定」，倒计时浮窗将只显示这些任务的剩余时间。")

    Done(*) {
        ids := []
        r := 0
        loop lv.GetCount() {
            r := lv.GetNext(r, "C")
            if !r
                break
            ids.Push(Integer(lv.GetText(r, 1)))
        }
        if (ids.Length = 0) {
            ShowInlineToast(g, "请至少勾选一条任务；不想限定可把范围改为「全部任务」。", 3000)
            return
        }
        cd2 := AlertCountdownCfg()
        cd2["scope"] := "selected"
        cd2["ids"] := ids
        AlertData["countdown"] := cd2
        SaveAlertData()
        SyncCountdownMgrControls(cd2)
        try g.Destroy()
        RefreshTaskCountdown()
        ShowInlineToast(owner, "倒计时已限定为指定的 " ids.Length " 条任务。", 2400)
    }
    Cancel(*) {
        try g.Destroy()
    }
    btnOk := g.Add("Button", "xm y+12 w86 Default", "确定")
    btnCancel := g.Add("Button", "x+10 w86", "取消")
    btnOk.OnEvent("Click", Done)
    btnCancel.OnEvent("Click", Cancel)
    g.OnEvent("Close", Cancel)
    g.OnEvent("Escape", Cancel)
    g.Show("w460 h340")
}

ToggleAlertCountdown(ctrl, *) {
    global AlertData, AlertMgrGui
    cd := AlertCountdownCfg()
    cd["enabled"] := ctrl.Value
    AlertData["countdown"] := cd
    SaveAlertData()
    RefreshTaskCountdown()
    ShowInlineToast(AlertMgrGui, ctrl.Value ? "已显示倒计时浮窗。" : "已关闭倒计时浮窗。", 2200)
}

; 统一写回倒计时开关/穿透/拖动/范围，并同步管理窗口控件（若开着）
; V0.42：倒计时右键菜单与管理窗口共用这一组函数，避免两处状态不同步
SetCountdownThrough(through) {
    global AlertData
    cd := AlertCountdownCfg()
    through := through ? true : false
    cd["clickthrough"] := through
    if through
        cd["draggable"] := false
    AlertData["countdown"] := cd
    SaveAlertData()
    SyncCountdownMgrControls(cd)
    RefreshTaskCountdown()
}

SetCountdownDrag(drag) {
    global AlertData
    cd := AlertCountdownCfg()
    drag := drag ? true : false
    cd["draggable"] := drag
    if drag
        cd["clickthrough"] := false
    AlertData["countdown"] := cd
    SaveAlertData()
    SyncCountdownMgrControls(cd)
    RefreshTaskCountdown()
}

SetCountdownScope(scope) {
    global AlertData
    cd := AlertCountdownCfg()
    if !(scope = "next" || scope = "selected" || scope = "all")
        scope := "next"
    cd["scope"] := scope
    AlertData["countdown"] := cd
    SaveAlertData()
    SyncCountdownMgrControls(cd)
    RefreshTaskCountdown()
    return cd
}

SyncCountdownMgrControls(cd) {
    global AlertMgrChkThrough, AlertMgrChkDrag, AlertMgrScopeCtl, AlertMgrChkCount
    if IsObject(AlertMgrChkThrough)
        try AlertMgrChkThrough.Value := cd["clickthrough"] ? 1 : 0
    if IsObject(AlertMgrChkDrag)
        try AlertMgrChkDrag.Value := cd["draggable"] ? 1 : 0
    if IsObject(AlertMgrChkCount)
        try AlertMgrChkCount.Value := cd["enabled"] ? 1 : 0
    if IsObject(AlertMgrScopeCtl) {
        idx := 1
        if (cd["scope"] = "selected")
            idx := 2
        else if (cd["scope"] = "all")
            idx := 3
        try AlertMgrScopeCtl.Value := idx
    }
}

ToggleAlertCountdownThrough(ctrl, *) {
    global AlertMgrGui
    through := ctrl.Value ? true : false
    SetCountdownThrough(through)
    ShowInlineToast(AlertMgrGui, through
        ? "已开启鼠标穿透：点击会落到浮窗下面的窗口（右键浮窗仍可打开菜单）。"
        : "已关闭鼠标穿透：浮窗会挡住下面的点击。", 2600)
}

ToggleAlertCountdownDraggable(ctrl, *) {
    global AlertMgrGui
    drag := ctrl.Value ? true : false
    SetCountdownDrag(drag)
    ShowInlineToast(AlertMgrGui, drag
        ? "已开启拖动：按住倒计时浮窗拖到任意位置，松手即保存位置。"
        : "已关闭拖动：倒计时按已保存的位置显示（可再勾选「鼠标穿透」）。", 2800)
}

; ------------------------------------------------------------
; V0.42：倒计时浮窗右键菜单
; 鼠标在浮窗矩形内右键时由 Input.ahk 的 $RButton 捕获并调用，
; 即使开启「鼠标穿透」也能弹出（热键在系统分发前拦截）。
; ------------------------------------------------------------
IsCountdownUnderMouse(mx := "", my := "") {
    global TaskCountdownGui, TaskCountdownVisible, TaskCountdownW, TaskCountdownH
    if !IsObject(TaskCountdownGui) || !TaskCountdownVisible
        return false
    if (mx = "" || my = "")
        MouseGetPos(&mx, &my)
    wx := 0, wy := 0, ww := 0, wh := 0
    try {
        if !TaskCountdownGui.Hwnd || !WinExist("ahk_id " TaskCountdownGui.Hwnd)
            return false
        WinGetPos(&wx, &wy, &ww, &wh, "ahk_id " TaskCountdownGui.Hwnd)
    } catch {
        return false
    }
    if (ww <= 0)
        ww := TaskCountdownW
    if (wh <= 0)
        wh := TaskCountdownH
    return (mx >= wx && mx < wx + ww && my >= wy && my < wy + wh)
}

ToggleCountdownDragFromMenu(*) {
    cd := AlertCountdownCfg()
    SetCountdownDrag(!cd["draggable"])
}

ToggleCountdownThroughFromMenu(*) {
    cd := AlertCountdownCfg()
    SetCountdownThrough(!cd["clickthrough"])
}

ResetCountdownPositionFromMenu(*) {
    global AlertData
    cd := AlertCountdownCfg()
    cd.Delete("x")
    cd.Delete("y")
    AlertData["countdown"] := cd
    SaveAlertData()
    RefreshTaskCountdown()
    ShowInlineToast(0, "倒计时浮窗位置已重置为右上角。", 2000)
}

PickCountdownTasksFromMenu(*) {
    PickCountdownTasks()
}

DisableCountdownFromMenu(*) {
    global AlertData
    cd := AlertCountdownCfg()
    cd["enabled"] := false
    AlertData["countdown"] := cd
    SaveAlertData()
    SyncCountdownMgrControls(cd)
    RefreshTaskCountdown()
    ShowInlineToast(0, "倒计时浮窗已关闭；可在「定时任务」窗口重新勾选「显示倒计时」。", 2800)
}

ExitFromCountdownMenu(*) {
    res := OwnedMsgBox(0, "确定退出 TRunner？`n`n圆形菜单与定时任务都会停止。", AppName, "YesNo Icon!")
    if (res = "Yes")
        ExitApp()
}

; 构建并弹出倒计时右键菜单；返回菜单对象（便于诊断）
ShowTaskCountdownMenu(*) {
    cd := AlertCountdownCfg()
    m := Menu()

    m.Add("打开定时任务管理…", (*) => ShowTimedAlertManager())
    m.Add("打开配置设置…", (*) => ShowConfigEditor())
    m.Add()

    m.Add("显示：最近触发的一条", (*) => SetCountdownScope("next"))
    m.Add("显示：指定任务（选择…）", PickCountdownTasksFromMenu)
    m.Add("显示：全部任务", (*) => SetCountdownScope("all"))
    if (cd["scope"] = "next") {
        try m.Check("显示：最近触发的一条")
    } else if (cd["scope"] = "all") {
        try m.Check("显示：全部任务")
    } else {
        try m.Check("显示：指定任务（选择…）")
    }

    m.Add()
    m.Add("可拖动（按住浮窗移动）", ToggleCountdownDragFromMenu)
    if cd["draggable"]
        try m.Check("可拖动（按住浮窗移动）")
    m.Add("鼠标穿透（点击落到下面窗口）", ToggleCountdownThroughFromMenu)
    if cd["clickthrough"]
        try m.Check("鼠标穿透（点击落到下面窗口）")
    m.Add("重置位置到右上角", ResetCountdownPositionFromMenu)

    m.Add()
    m.Add("关闭倒计时浮窗", DisableCountdownFromMenu)
    m.Add("退出 TRunner…", ExitFromCountdownMenu)

    try m.Show()
    return m
}

TestAlertNotification(*) {
    global AlertData, AlertMgrGui
    a := SelectedAlert()
    kind := IsObject(a) ? AlertField(a, "kind", "tip") : "tip"
    if (kind != "tip") {
        ShowInlineToast(AlertMgrGui, "只有「提示」类任务可以测试；关机/重启/关闭程序类任务不提供测试，避免误操作。", 3600)
        return
    }
    msg := IsObject(a)
        ? "（测试）" AlertField(a, "message", "")
        : "（测试）定时任务已生效（未选中具体任务）"
    if (AlertData.Has("strong") && AlertData["strong"]) {
        ShowStrongAlert("定时任务  " FormatTime(, "HH:mm") "（测试）", msg)
        return
    }
    ShowAlertNotification(msg, AlertData["sound"])
}

; ------------------------------------------------------------
; 编辑对话框
; ------------------------------------------------------------

; 输入时就把非法字符剔掉：时间框只允许数字与冒号，
; 时刻列表只允许数字、冒号、逗号、空格。
AttachClockMask(ctrl) {
    Filter(*) {
        v := ctrl.Value
        clean := RegExReplace(v, "[^0-9:]")
        if (clean != v)
            ctrl.Value := clean
    }
    ctrl.OnEvent("Change", Filter)
}

AttachTimesMask(ctrl) {
    Filter(*) {
        v := ctrl.Value
        clean := RegExReplace(v, "[^0-9:, ]")
        if (clean != v)
            ctrl.Value := clean
    }
    ctrl.OnEvent("Change", Filter)
}

; 一次性时刻允许写日期：数字、- / : 与空格
AttachDateTimeMask(ctrl) {
    Filter(*) {
        v := ctrl.Value
        clean := RegExReplace(v, "[^0-9\-/: ]")
        if (clean != v)
            ctrl.Value := clean
    }
    ctrl.OnEvent("Change", Filter)
}

ShowAlertEditor(a, isNew) {
    global AlertData

    g := Gui("-MinimizeBox", isNew ? "新增定时任务" : "编辑定时任务")
    g.SetFont("s10", "微软雅黑")

    g.Add("Text", "x16 y16 w96", "名称：")
    edtName := g.Add("Edit", "x118 y12 w440", a["name"])

    g.Add("Text", "x16 y+12 w96", "动作：")
    cbKind := g.Add("DropDownList", "x118 yp-4 w200", ["提示", "关机", "重启", "锁屏", "打开程序或文件", "关闭进程或程序"])
    kindIdx := 1
    switch AlertField(a, "kind", "tip") {
        case "shutdown": kindIdx := 2
        case "restart": kindIdx := 3
        case "lock": kindIdx := 4
        case "run": kindIdx := 5
        case "kill": kindIdx := 6
    }
    cbKind.Value := kindIdx
    g.Add("Text", "x+10 yp+4 w220 c666666", "动作与下面的触发方式自由组合")

    g.Add("Text", "x16 y+12 w96", "提示内容：")
    edtMsg := g.Add("Edit", "x118 yp-4 w440 h64", a["message"])

    g.Add("Text", "x16 y+12 w96", "目标：")
    edtTarget := g.Add("Edit", "x118 yp-4 w440", AlertField(a, "target", ""))
    g.Add("Text", "x118 y+4 w440 c666666", "打开：程序/文件/网址全路径；关闭：进程名（如 chrome.exe）或窗口标题片段")

    g.Add("Text", "x16 y+10 w96", "启动参数：")
    edtArgs := g.Add("Edit", "x118 yp-4 w440", AlertField(a, "args", ""))

    g.Add("Text", "x16 y+12 w96", "关机倒计时:")
    edtDelay := g.Add("Edit", "x118 yp-4 w80 Number Limit5", String(AlertField(a, "delay", 60)))
    g.Add("Text", "x+8 yp+4 w320 c666666", "秒；关机/重启前留出的缓冲，0 = 立即")

    g.Add("Text", "x16 y+12 w96", "触发方式：")
    cbMode := g.Add("DropDownList", "x118 yp-4 w200", ["整点提示", "指定时刻", "固定间隔", "一次性（指定时刻）"])
    switch AlertField(a, "mode", "hourly") {
        case "times": cbMode.Value := 2
        case "duration": cbMode.Value := 3
        case "once": cbMode.Value := 4
        default: cbMode.Value := 1
    }

    g.Add("Text", "x16 y+12 w96", "一次性时刻：")
    edtAt := g.Add("Edit", "x118 yp-4 w200", AlertField(a, "at", ""))
    AttachDateTimeMask(edtAt)
    btn10 := g.Add("Button", "x+8 yp-2 w70", "+10分钟")
    btn30 := g.Add("Button", "x+4 yp w70", "+30分钟")
    btn60 := g.Add("Button", "x+4 yp w70", "+1小时")
    g.Add("Text", "x118 y+4 w440 c666666", "格式 YYYY-MM-DD HH:MM，也可只写 HH:MM 表示今天")

    g.Add("Text", "x16 y+12 w96", "时间段：")
    edtStart := g.Add("Edit", "x118 yp-4 w80 Limit5", AlertField(a, "start", "09:00"))
    g.Add("Text", "x+6 yp+4 w20", "至")
    edtEnd := g.Add("Edit", "x+6 yp-4 w80 Limit5", AlertField(a, "end", "18:00"))
    g.Add("Text", "x+8 yp+4 w240 c666666", "格式 HH:MM，结束需晚于开始")
    AttachClockMask(edtStart)
    AttachClockMask(edtEnd)

    g.Add("Text", "x16 y+12 w96", "整点偏移分：")
    edtMinute := g.Add("Edit", "x118 yp-4 w80 Number", String(AlertField(a, "minute", 0)))
    g.Add("Text", "x+8 yp+4 w260 c666666", "0 = 整点整；50 = 每小时第 50 分")

    g.Add("Text", "x16 y+12 w96", "指定时刻：")
    edtTimes := g.Add("Edit", "x118 yp-4 w440", AlertField(a, "times", ""))
    AttachTimesMask(edtTimes)

    g.Add("Text", "x16 y+12 w96", "间隔：")
    edtInterval := g.Add("Edit", "x118 yp-4 w80 Number", String(AlertField(a, "interval", 45)))
    cbUnit := g.Add("DropDownList", "x+8 yp w90", ["分钟", "秒"])
    cbUnit.Value := (AlertField(a, "unit", "min") = "sec") ? 2 : 1

    g.Add("Text", "x16 y+12 w96", "周几：")
    dayNames := ["一", "二", "三", "四", "五", "六", "日"]
    dayChecks := []
    wd := AlertField(a, "weekdays", "")
    for i, dn in dayNames {
        chk := g.Add("Checkbox", (i = 1 ? "x118 yp+4 w40" : "x+2 w40"), dn)
        if InStr("," wd ",", "," i ",")
            chk.Value := true
        dayChecks.Push(chk)
    }
    g.Add("Text", "x+8 yp+4 w150 c666666", "全不勾 = 每天")

    chkEnabled := g.Add("Checkbox", "x16 y+16 w140", "启用此任务")
    chkEnabled.Value := a["enabled"]

    btnOk := g.Add("Button", "x118 y+16 w90 Default", "确定")
    btnCancel := g.Add("Button", "x+12 w90", "取消")

    CurrentKind(*) {
        switch cbKind.Value {
            case 2: return "shutdown"
            case 3: return "restart"
            case 4: return "lock"
            case 5: return "run"
            case 6: return "kill"
            default: return "tip"
        }
    }

    UpdateFields(*) {
        kind := CurrentKind()
        isTip := (kind = "tip")
        isRun := (kind = "run")
        isKill := (kind = "kill")
        isPower := (kind = "shutdown" || kind = "restart")
        modeIdx := cbMode.Value

        edtMsg.Enabled := isTip
        edtTarget.Enabled := (isRun || isKill)
        edtArgs.Enabled := isRun
        edtDelay.Enabled := isPower

        isOnce := (modeIdx = 4)
        edtAt.Enabled := isOnce
        btn10.Enabled := isOnce
        btn30.Enabled := isOnce
        btn60.Enabled := isOnce

        edtStart.Enabled := !isOnce
        edtEnd.Enabled := !isOnce
        for chk in dayChecks
            chk.Enabled := !isOnce

        edtMinute.Enabled := (modeIdx = 1)
        edtTimes.Enabled := (modeIdx = 2)
        edtInterval.Enabled := (modeIdx = 3)
        cbUnit.Enabled := (modeIdx = 3)
    }

    cbKind.OnEvent("Change", UpdateFields)
    cbMode.OnEvent("Change", UpdateFields)
    UpdateFields()

    btn10.OnEvent("Click", (*) => edtAt.Value := NowPlusMinutesText(10))
    btn30.OnEvent("Click", (*) => edtAt.Value := NowPlusMinutesText(30))
    btn60.OnEvent("Click", (*) => edtAt.Value := NowPlusMinutesText(60))

    Close(*) {
        try g.Destroy()
    }

    Save(*) {
        name := Trim(edtName.Value)
        if (name = "") {
            ShowInlineToast(g, "请填写名称。")
            return
        }

        kind := CurrentKind()
        target := Trim(edtTarget.Value)
        argsText := Trim(edtArgs.Value)

        if (kind = "run") {
            if (target = "") {
                ShowInlineToast(g, "「打开程序或文件」需要填写目标路径。", 2600)
                return
            }
            chk := ExpandEnvVars(target)
            if !FileExist(chk) && !RegExMatch(chk, "i)^(https?|ftp)://") {
                ShowInlineToast(g, "目标不存在：" chk, 3200)
                return
            }
        }
        if (kind = "kill" && target = "") {
            ShowInlineToast(g, "「关闭进程或程序」需填进程名（如 app.exe）或窗口标题；标题按「包含」匹配，短词可能误关其他窗口，建议用完整标题或窗口类名。", 4200)
            return
        }

        delayV := 60
        if (kind = "shutdown" || kind = "restart") {
            try delayV := Integer(edtDelay.Value)
            catch
                delayV := 60
            if (delayV < 0 || delayV > 86400) {
                ShowInlineToast(g, "关机倒计时需在 0~86400 秒之间。", 2600)
                return
            }
        }

        modeIdx := cbMode.Value
        mode := (modeIdx = 2) ? "times" : ((modeIdx = 3) ? "duration" : ((modeIdx = 4) ? "once" : "hourly"))

        atText := ""
        if (mode = "once") {
            if !ParseDateTimeText(edtAt.Value, &ay, &amo, &ad, &ah, &ami, &asec) {
                ShowInlineToast(g, "一次性时刻格式不对，应为 YYYY-MM-DD HH:MM（也可只写 HH:MM）。", 3600)
                return
            }
            atText := Format("{:04}-{:02}-{:02} {:02}:{:02}:{:02}", ay, amo, ad, ah, ami, asec)
            ; 不能直接用 <= 比较带空格的日期串：AHK v2 会当数值比较并抛 Expected a Number
            if (StrCompare(atText, FormatTime(, "yyyy-MM-dd HH:mm:ss")) <= 0) {
                ShowInlineToast(g, "一次性时刻必须晚于当前时间。", 3000)
                return
            }
        }

        sh := 0, sm := 0, eh := 0, em := 0
        if (mode != "once") {
            if !ParseHM(edtStart.Value, &sh, &sm) {
                ShowInlineToast(g, "开始时间格式错误，应为 HH:MM。", 2800)
                return
            }
            if !ParseHM(edtEnd.Value, &eh, &em) {
                ShowInlineToast(g, "结束时间格式错误，应为 HH:MM。", 2800)
                return
            }
            if (eh * 3600 + em * 60 <= sh * 3600 + sm * 60) {
                ShowInlineToast(g, "结束时间必须晚于开始时间；跨天请拆成两条。", 3200)
                return
            }
        }

        if (mode = "times") {
            bad := ""
            good := 0
            for part in StrSplit(edtTimes.Value, ",") {
                if (Trim(part) = "")
                    continue
                if ParseHM(part, &th, &tm)
                    good++
                else
                    bad .= (bad = "" ? "" : "、") Trim(part)
            }
            if (good = 0) {
                ShowInlineToast(g, "请至少填写一个有效时间点，格式 HH:MM。", 2600)
                return
            }
            if (bad != "") {
                ; 不静默丢片段，明确告诉用户哪几个不合规
                ShowInlineToast(g, "这些时刻格式不对，无法保存：" bad "（应为 HH:MM）", 3200)
                return
            }
        }

        if (mode = "duration") {
            iv := 0
            try iv := Integer(edtInterval.Value)
            maxIv := (cbUnit.Value = 2) ? 86400 : 1440
            if (iv < 1 || iv > maxIv) {
                ShowInlineToast(g, (cbUnit.Value = 2)
                    ? "间隔需在 1~86400 秒之间。"
                    : "间隔需在 1~1440 分钟之间。", 2600)
                return
            }
        }
        if (mode = "hourly") {
            mv := 0
            try mv := Integer(edtMinute.Value)
            if (mv < 0 || mv > 59) {
                ShowInlineToast(g, "整点偏移分需在 0~59 之间（50 表示每小时第 50 分）。", 2600)
                return
            }
        }

        wdParts := []
        for i, chk in dayChecks {
            if chk.Value
                wdParts.Push(String(i))
        }

        a["name"] := name
        a["kind"] := kind
        a["target"] := target
        a["args"] := argsText
        a["delay"] := delayV
        a["at"] := atText
        a["message"] := (Trim(edtMsg.Value) = "") ? name : Trim(edtMsg.Value)
        a["mode"] := mode
        if (mode = "once") {
            a["start"] := "00:00"
            a["end"] := "23:59"
            a["weekdays"] := ""
        } else {
            a["start"] := Format("{:02}:{:02}", sh, sm)
            a["end"] := Format("{:02}:{:02}", eh, em)
            a["weekdays"] := JoinArray(wdParts, ",")
        }
        try a["minute"] := Integer(edtMinute.Value)
        catch
            a["minute"] := 0
        if (a["minute"] < 0 || a["minute"] > 59)
            a["minute"] := 0
        if (mode = "times") {
            parts := []
            for part in StrSplit(edtTimes.Value, ",") {
                if ParseHM(part, &th, &tm)
                    parts.Push(Format("{:02}:{:02}", th, tm))
            }
            a["times"] := JoinArray(parts, ",")
        } else {
            a["times"] := Trim(edtTimes.Value)
        }
        try a["interval"] := Integer(edtInterval.Value)
        catch
            a["interval"] := 45
        a["unit"] := (cbUnit.Value = 2) ? "sec" : "min"
        a["enabled"] := chkEnabled.Value

        if isNew
            AlertData["alerts"].Push(a)

        SaveAlertData()
        AlertRebuild()
        AlertReschedule()
        RefreshAlertList()
        try g.Destroy()
        ShowInlineToast(AlertMgrGui, "任务「" name "」已保存。", 2200)
    }

    btnOk.OnEvent("Click", Save)
    btnCancel.OnEvent("Click", Close)
    g.OnEvent("Close", Close)
    g.OnEvent("Escape", Close)

    g.Show("w580 h700")
}

; ------------------------------------------------------------
; 关闭管理窗口（注意：只关界面，不停止调度）
; 「定时任务」是常驻功能，关掉界面后照样按规则执行。
; 想真正停止，用界面上的「总开关」取消勾选。
; ------------------------------------------------------------
ShutdownTimedAlertFeature(*) {
    global AlertMgrGui, AlertMgrLV, AlertMgrNextText

    if IsObject(AlertMgrGui)
        try AlertMgrGui.Destroy()
    AlertMgrGui := ""
    AlertMgrLV := ""
    AlertMgrNextText := ""
    FeatureManager.SetState("TimedAlert", "loaded")

    ; 兜底：确保调度仍然在跑（总开关关闭时 AlertReschedule 会自己 Stop）
    try AlertReschedule()
}
; ============================================================
; 倒计时浮窗（V0.31.1 重写为 GDI+ 分层窗）
; - 宽度随文字自适应，内容在胶囊内水平居中（不再固定 w190）
; - 背景圆角底板透明度读全局设置 appearance.countdownBgAlpha，文字始终不透明
; - 配色：柔和深石板底 + 浅灰白字（浅色/深色程序界面都不突兀）
; - 显示范围：next（最近触发的一条）/ selected（指定任务，可多选）/ all（全部任务，最多 8 条）
; - 九宫格定位；点击穿透 + 不抢焦点；1Hz 刷新，内容不变只挪位置不重绘
; ============================================================
TaskCountdownGui := ""
TaskCountdownBmp := 0
TaskCountdownW := 0
TaskCountdownH := 0
TaskCountdownLastKey := ""
TaskCountdownVisible := false
; 拖动与当前位置（V0.41：可拖动 + 记忆位置）
TaskCountdownDragging := false
TaskCountdownCurX := 0
TaskCountdownCurY := 0
TaskDragMouseX := 0
TaskDragMouseY := 0
TaskDragWinX := 0
TaskDragWinY := 0
TaskCountdownMouseHooked := false

TaskCountdownCorners() {
    return ["top-left", "top-center", "top-right"
        , "middle-left", "center", "middle-right"
        , "bottom-left", "bottom-center", "bottom-right"]
}

TaskCountdownCornerLabels() {
    return ["左上", "中上", "右上", "左中", "正中", "右中", "左下", "中下", "右下"]
}

TaskCountdownCornerIndex(corner) {
    corners := TaskCountdownCorners()
    for i, c in corners {
        if (c = corner)
            return i
    }
    return 3
}

; 工作区（扣除任务栏），避免贴到任务栏下面看不见
GetWorkAreaRect(&wx, &wy, &ww, &wh) {
    rc := Buffer(16, 0)
    wx := 0, wy := 0, ww := A_ScreenWidth, wh := A_ScreenHeight
    try {
        if DllCall("SystemParametersInfoW", "UInt", 0x0030, "UInt", 0, "Ptr", rc, "UInt", 0) {
            wx := NumGet(rc, 0, "Int")
            wy := NumGet(rc, 4, "Int")
            ww := NumGet(rc, 8, "Int") - wx
            wh := NumGet(rc, 12, "Int") - wy
        }
    }
}

EnsureTaskCountdownGui() {
    global TaskCountdownGui, TaskCountdownVisible

    if IsObject(TaskCountdownGui)
        return
    g := Gui("-Caption +AlwaysOnTop +ToolWindow", "TRunnerCountdown")
    TaskCountdownGui := g
    TaskCountdownVisible := false
    TaskCountdownApplyMouseMode(AlertCountdownCfg())
    TaskCountdownHookMouse()
}

; 捕获倒计时浮窗的鼠标消息，实现「按住拖动、松手保存位置」
TaskCountdownHookMouse() {
    global TaskCountdownMouseHooked
    if TaskCountdownMouseHooked
        return
    TaskCountdownMouseHooked := true
    OnMessage(0x0201, TaskCountdownOnLButtonDown)   ; WM_LBUTTONDOWN
    OnMessage(0x0200, TaskCountdownOnMouseMove)     ; WM_MOUSEMOVE
    OnMessage(0x0202, TaskCountdownOnLButtonUp)     ; WM_LBUTTONUP
}

TaskCountdownOnLButtonDown(wParam, lParam, msg, hwnd) {
    global TaskCountdownGui, TaskCountdownDragging
    global TaskDragMouseX, TaskDragMouseY, TaskDragWinX, TaskDragWinY
    global TaskCountdownCurX, TaskCountdownCurY
    if !IsObject(TaskCountdownGui) || !hwnd || hwnd != TaskCountdownGui.Hwnd
        return
    cd := AlertCountdownCfg()
    if !cd["enabled"] || !cd["draggable"] || cd["clickthrough"]
        return
    ; 以窗口真实位置为拖动起点（首帧显示、DPI 缩放或外部挪动后 globals 可能还没同步）
    wx := 0, wy := 0
    try WinGetPos(&wx, &wy, , , "ahk_id " hwnd)
    TaskCountdownCurX := wx
    TaskCountdownCurY := wy
    MouseGetPos(&mx, &my)
    TaskDragMouseX := mx
    TaskDragMouseY := my
    TaskDragWinX := wx
    TaskDragWinY := wy
    TaskCountdownDragging := true
    DllCall("SetCapture", "Ptr", hwnd)
    return 0
}

TaskCountdownOnMouseMove(wParam, lParam, msg, hwnd) {
    global TaskCountdownGui, TaskCountdownDragging, TaskCountdownBmp
    global TaskCountdownW, TaskCountdownH, TaskCountdownCurX, TaskCountdownCurY
    global TaskDragMouseX, TaskDragMouseY, TaskDragWinX, TaskDragWinY
    if !TaskCountdownDragging || !IsObject(TaskCountdownGui) || hwnd != TaskCountdownGui.Hwnd || !TaskCountdownBmp
        return
    MouseGetPos(&mx, &my)
    nx := TaskDragWinX + (mx - TaskDragMouseX)
    ny := TaskDragWinY + (my - TaskDragMouseY)
    GetWorkAreaRect(&wx, &wy, &ww, &wh)
    minX := wx, minY := wy
    maxX := Max(wx, wx + ww - TaskCountdownW)
    maxY := Max(wy, wy + wh - TaskCountdownH)
    if (nx < minX)
        nx := minX
    if (ny < minY)
        ny := minY
    if (nx > maxX)
        nx := maxX
    if (ny > maxY)
        ny := maxY
    TaskCountdownCurX := nx
    TaskCountdownCurY := ny
    UpdateLayeredWindowEx(TaskCountdownGui.Hwnd, TaskCountdownBmp, TaskCountdownW, TaskCountdownH, 255, true, nx, ny)
    return 0
}

TaskCountdownOnLButtonUp(wParam, lParam, msg, hwnd) {
    global TaskCountdownGui, TaskCountdownDragging, TaskCountdownCurX, TaskCountdownCurY
    global AlertData
    if !TaskCountdownDragging || !IsObject(TaskCountdownGui) || hwnd != TaskCountdownGui.Hwnd
        return
    TaskCountdownDragging := false
    DllCall("ReleaseCapture")
    cd := AlertCountdownCfg()
    cd["x"] := TaskCountdownCurX
    cd["y"] := TaskCountdownCurY
    AlertData["countdown"] := cd
    SaveAlertData()
    return 0
}

TaskCountdownReleaseBmp() {
    global TaskCountdownBmp
    if (TaskCountdownBmp) {
        try DllCall("DeleteObject", "Ptr", TaskCountdownBmp)
        TaskCountdownBmp := 0
    }
}

TaskCountdownDestroy(*) {
    global TaskCountdownGui, TaskCountdownBmp, TaskCountdownW, TaskCountdownH
    global TaskCountdownLastKey, TaskCountdownVisible, TaskCountdownDragging

    if TaskCountdownDragging {
        TaskCountdownDragging := false
        try DllCall("ReleaseCapture")
    }
    TimerManager.Stop("TaskCountdownTick")
    TaskCountdownReleaseBmp()
    if IsObject(TaskCountdownGui)
        try TaskCountdownGui.Destroy()
    TaskCountdownGui := ""
    TaskCountdownW := 0, TaskCountdownH := 0
    TaskCountdownLastKey := ""
    TaskCountdownVisible := false
}

; 配置变化/重新调度时调用：决定开不开、立刻刷一次
RefreshTaskCountdown() {
    global AlertData

    cd := AlertCountdownCfg()
    if !cd["enabled"] {
        TaskCountdownDestroy()
        return
    }
    EnsureTaskCountdownGui()
    if !TimerManager.Has("TaskCountdownTick")
        TimerManager.Every("TaskCountdownTick", TaskCountdownTick, 1000)
    TaskCountdownTick()
}

; 某任务距离下一次触发还有多少秒；没有可触发时刻返回 -1
AlertTaskRemainSec(a, nowSec := -1) {
    if !IsObject(a)
        return -1
    if !(a.Has("enabled") ? a["enabled"] : true)
        return -1
    if (nowSec < 0)
        nowSec := A_Hour * 3600 + A_Min * 60 + A_Sec

    mode := AlertField(a, "mode", "hourly")
    if (mode = "once") {
        at := Trim(AlertField(a, "at", ""))
        if (at = "")
            return -1
        if !ParseDateTimeText(at, &yy, &mo, &dd, &hh, &mi, &ss)
            return -1
        stamp := Format("{:04}{:02}{:02}{:02}{:02}{:02}", yy, mo, dd, hh, mi, ss)
        try diff := DateDiff(stamp, A_Now, "Seconds")
        catch
            return -1
        return (diff > 0) ? diff : -1
    }

    base := TodayIsoWeekday()
    loop 7 {
        off := A_Index - 1
        iso := Mod(base - 1 + off, 7) + 1
        due := BuildAlertDue(a, iso)
        for t in due {
            if (off = 0 && t <= nowSec)
                continue
            return off * 86400 + (t - nowSec)
        }
    }
    return -1
}

; 按显示范围选出要展示的任务：[{id, name, remain}]，按剩余时间升序
TaskCountdownRows(cd) {
    global AlertData

    tasks := []
    for a in AlertData["alerts"] {
        r := AlertTaskRemainSec(a)
        if (r >= 0)
            tasks.Push({ id: a["id"], name: String(AlertField(a, "name", "未命名")), remain: r })
    }
    if (tasks.Length = 0)
        return []

    ; 升序（条数少，直接插入排序）
    sorted := []
    for it in tasks {
        pos := sorted.Length + 1
        for idx, sv in sorted {
            if (it.remain < sv.remain) {
                pos := idx
                break
            }
        }
        sorted.InsertAt(pos, it)
    }

    scope := cd.Has("scope") ? cd["scope"] : "next"
    if (scope = "selected") {
        sel := Map()
        if cd.Has("ids") && IsObject(cd["ids"]) {
            for id in cd["ids"]
                sel[id] := true
        }
        out := []
        for it in sorted {
            if sel.Has(it.id)
                out.Push(it)
        }
        return out
    }
    if (scope = "all")
        return sorted

    ; 默认：只显示最近触发的一条
    out := []
    out.Push(sorted[1])
    return out
}

TaskCountdownTimeText(sec) {
    if (sec < 0)
        sec := 0
    if (sec >= 86400) {
        d := sec // 86400
        rest := Mod(sec, 86400)
        return Format("{}天 {:02}:{:02}:{:02}", d, rest // 3600, Mod(rest // 60, 60), Mod(rest, 60))
    }
    return Format("{:02}:{:02}:{:02}", sec // 3600, Mod(sec // 60, 60), Mod(sec, 60))
}

; 在给定 graphics 上量单行文字尺寸，返回 [宽, 高]
TaskCountdownMeasure(gfx, text, res) {
    if !IsObject(res) || !res[2] || !res[4]
        return [0, 0]
    layout := Buffer(16, 0)
    NumPut("Float", 0, "Float", 0, "Float", 6000, "Float", 6000, layout)
    bounds := Buffer(16, 0)
    cp := 0, lf := 0
    DllCall("gdiplus\GdipMeasureString", "Ptr", gfx, "WStr", text, "Int", -1,
        "Ptr", res[2], "Ptr", layout, "Ptr", res[4], "Ptr", bounds, "Int*", &cp, "Int*", &lf)
    return [NumGet(bounds, 8, "Float"), NumGet(bounds, 12, "Float")]
}

; 生成倒计时胶囊位图：返回 [hBmp, W, H]；失败返回 ""
TaskCountdownBuildBitmap(rows, bgAlpha) {
    global TaskCountdownBmp

    if (bgAlpha < 0)
        bgAlpha := 0
    if (bgAlpha > 255)
        bgAlpha := 255

    BG_RGB := 0x262B33
    TEXT_MAIN := 0xF3F5F8
    TEXT_SUB := 0xC6CCD4
    TEXT_URGENT := 0xFF9B9B
    padX := 14, padY := 8, radius := 10
    gap := 12
    rowGap := 3
    maxRows := 8

    ; 先用 4x4 探针画布量尺寸
    probe := CreateGpBitmapAndGraphics(4, 4)
    if !probe[1]
        return ""
    pgfx := probe[2]

    single := (rows.Length = 1)

    if single {
        it := rows[1]
        timeTxt := TaskCountdownTimeText(it.remain)
        nameTxt := it.name
        if (StrLen(nameTxt) > 20)
            nameTxt := SubStr(nameTxt, 1, 19) "…"
        urgent := (it.remain <= 60)
        fTime := GpCreateTextResources(24, 700, 0xFF000000 | (urgent ? TEXT_URGENT : TEXT_MAIN), "Consolas")
        fName := GpCreateTextResources(13, 400, 0xFF000000 | TEXT_SUB, "微软雅黑")
        szT := TaskCountdownMeasure(pgfx, timeTxt, fTime)
        szN := TaskCountdownMeasure(pgfx, nameTxt, fName)
        ; GpMeasureString 给的是排版框高度，比实际字形（含下伸部/抗锯齿边）紧，这里按字号给下限，避免上下被吃
        tW := Ceil(szT[1]) + 2, tH := Max(Ceil(szT[2]), 34)
        nW := Ceil(szN[1]) + 2, nH := Max(Ceil(szN[2]), 20)
        DisposeGpBitmapGraphics(probe)

        W := Max(tW, nW) + padX * 2
        H := tH + 2 + nH + padY * 2
        W := Max(W, 40), H := Max(H, 28)

        bm := CreateGpBitmapAndGraphics(W, H)
        if !bm[1] {
            GpDeleteTextResources(fTime), GpDeleteTextResources(fName)
            return ""
        }
        gfx := bm[2]
        bgArgb := (bgAlpha << 24) | BG_RGB
        borderArgb := ((bgAlpha * 60 // 255) << 24) | 0xFFFFFF
        GpFillRoundRect(gfx, bgArgb, 0, 0, W, H, radius, borderArgb)

        ; 文字在胶囊内水平居中
        GpDrawTextInBox(gfx, timeTxt, fTime, W / 2, padY + tH / 2, W - padX * 2, tH)
        GpDrawTextInBox(gfx, nameTxt, fName, W / 2, padY + tH + 2 + nH / 2, W - padX * 2, nH)

        GpDeleteTextResources(fTime), GpDeleteTextResources(fName)
        hBmp := GpBitmapToHBITMAP(bm[1])
        DisposeGpBitmapGraphics(bm)
        if !hBmp
            return ""
        TaskCountdownReleaseBmp()
        TaskCountdownBmp := hBmp
        return [hBmp, W, H]
    }

    ; ---- 多条：每行「名称  时间」，整行居中 ----
    fNmN := GpCreateTextResources(13, 400, 0xFF000000 | TEXT_SUB, "微软雅黑")
    fTmN := GpCreateTextResources(14, 700, 0xFF000000 | TEXT_MAIN, "Consolas")
    fNmU := GpCreateTextResources(13, 400, 0xFF000000 | TEXT_URGENT, "微软雅黑")
    fTmU := GpCreateTextResources(14, 700, 0xFF000000 | TEXT_URGENT, "Consolas")

    info := []
    shown := 0
    maxRowW := 0, totalH := 0
    for it in rows {
        if (shown >= maxRows) {
            ; 超出上限只提示行数，不无限撑高胶囊
            extraTxt := "…另有 " (rows.Length - maxRows) " 条任务"
            sz := TaskCountdownMeasure(pgfx, extraTxt, fNmN)
            w := Ceil(sz[1]) + 2, h := Max(Ceil(sz[2]), 20)
            if (info.Length > 0)
                totalH += rowGap
            info.Push({ name: extraTxt, time: "", nw: w, nh: h, tw: 0, th: 0, urgent: false, rowH: h })
            totalH += h
            if (w > maxRowW)
                maxRowW := w
            break
        }
        nm := it.name
        if (StrLen(nm) > 12)
            nm := SubStr(nm, 1, 11) "…"
        tm := TaskCountdownTimeText(it.remain)
        urgent := (it.remain <= 60)
        szN := TaskCountdownMeasure(pgfx, nm, urgent ? fNmU : fNmN)
        szT := TaskCountdownMeasure(pgfx, tm, urgent ? fTmU : fTmN)
        nw := Ceil(szN[1]) + 2, nh := Max(Ceil(szN[2]), 19)
        tw := Ceil(szT[1]) + 2, th := Max(Ceil(szT[2]), 20)
        rowH := Max(nh, th)
        if (info.Length > 0)
            totalH += rowGap
        info.Push({ name: nm, time: tm, nw: nw, nh: nh, tw: tw, th: th, urgent: urgent, rowH: rowH })
        totalH += rowH
        rw := nw + gap + tw
        if (rw > maxRowW)
            maxRowW := rw
        shown++
    }
    DisposeGpBitmapGraphics(probe)

    W := maxRowW + padX * 2
    H := totalH + padY * 2
    W := Max(W, 40), H := Max(H, 28)

    bm := CreateGpBitmapAndGraphics(W, H)
    if !bm[1] {
        GpDeleteTextResources(fNmN), GpDeleteTextResources(fTmN)
        GpDeleteTextResources(fNmU), GpDeleteTextResources(fTmU)
        return ""
    }
    gfx := bm[2]
    bgArgb := (bgAlpha << 24) | BG_RGB
    borderArgb := ((bgAlpha * 60 // 255) << 24) | 0xFFFFFF
    GpFillRoundRect(gfx, bgArgb, 0, 0, W, H, radius, borderArgb)

    y := padY
    for r in info {
        if (r.time = "") {
            ; 溢出提示行：整行居中
            GpDrawTextInBox(gfx, r.name, fNmN, W / 2, y + r.rowH / 2, W - padX * 2, r.rowH)
        } else {
            contentW := r.nw + gap + r.tw
            x0 := (W - contentW) / 2
            resN := r.urgent ? fNmU : fNmN
            resT := r.urgent ? fTmU : fTmN
            GpDrawTextInBox(gfx, r.name, resN, x0 + r.nw / 2, y + r.rowH / 2, r.nw + 2, r.rowH)
            GpDrawTextInBox(gfx, r.time, resT, x0 + r.nw + gap + r.tw / 2, y + r.rowH / 2, r.tw + 2, r.rowH)
        }
        y += r.rowH + rowGap
    }

    GpDeleteTextResources(fNmN), GpDeleteTextResources(fTmN)
    GpDeleteTextResources(fNmU), GpDeleteTextResources(fTmU)
    hBmp := GpBitmapToHBITMAP(bm[1])
    DisposeGpBitmapGraphics(bm)
    if !hBmp
        return ""
    TaskCountdownReleaseBmp()
    TaskCountdownBmp := hBmp
    return [hBmp, W, H]
}

TaskCountdownTick(*) {
    global TaskCountdownGui, TaskCountdownBmp, TaskCountdownW, TaskCountdownH
    global TaskCountdownLastKey, TaskCountdownVisible, TaskCountdownDragging
    global TaskCountdownCurX, TaskCountdownCurY
    global AlertData, App_CountdownBgAlpha

    if !IsObject(TaskCountdownGui)
        return
    if TaskCountdownDragging
        return

    cd := AlertCountdownCfg()
    TaskCountdownApplyMouseMode(cd)
    rows := []
    if (AlertData.Has("enabled") && AlertData["enabled"]) && cd["enabled"]
        rows := TaskCountdownRows(cd)

    if (rows.Length = 0) {
        if (TaskCountdownVisible) {
            try TaskCountdownGui.Hide()
            TaskCountdownVisible := false
        }
        return
    }

    bgAlpha := 165
    try bgAlpha := Integer(App_CountdownBgAlpha)
    catch
        bgAlpha := 165

    ; 内容签名：文字/秒数/透明度变了才重绘位图
    key := "a" bgAlpha
    for it in rows
        key .= "|" it.name "=" it.remain

    if (key != TaskCountdownLastKey || !TaskCountdownBmp) {
        built := TaskCountdownBuildBitmap(rows, bgAlpha)
        if !IsObject(built)
            return
        TaskCountdownW := built[2]
        TaskCountdownH := built[3]
        TaskCountdownLastKey := key
    }

    cw := TaskCountdownW, ch := TaskCountdownH
    GetWorkAreaRect(&wx, &wy, &ww, &wh)
    m := 18
    corner := cd["corner"]
    customPos := (cd["x"] != "" && cd["y"] != "")
    if customPos {
        ; 用户拖动过的位置优先；窗口宽高变化或换分辨率后仍收进工作区，避免拖丢
        tx := Integer(cd["x"]), ty := Integer(cd["y"])
        maxX := Max(wx, wx + ww - cw)
        maxY := Max(wy, wy + wh - ch)
        tx := Max(wx, Min(tx, maxX))
        ty := Max(wy, Min(ty, maxY))
    } else {
        switch corner {
            case "top-left":
                tx := wx + m, ty := wy + m
            case "top-center":
                tx := wx + (ww - cw) // 2, ty := wy + m
            case "top-right":
                tx := wx + ww - cw - m, ty := wy + m
            case "middle-left":
                tx := wx + m, ty := wy + (wh - ch) // 2
            case "center":
                tx := wx + (ww - cw) // 2, ty := wy + (wh - ch) // 2
            case "middle-right":
                tx := wx + ww - cw - m, ty := wy + (wh - ch) // 2
            case "bottom-left":
                tx := wx + m, ty := wy + wh - ch - m
            case "bottom-center":
                tx := wx + (ww - cw) // 2, ty := wy + wh - ch - m
            case "bottom-right":
                tx := wx + ww - cw - m, ty := wy + wh - ch - m
            default:
                tx := wx + ww - cw - m, ty := wy + m
        }
        ; 右下角同时可能有通知条：几何上重叠就把倒计时往上让，别互相盖住
        try {
            nh := WinExist("TRunnerNotify")
            if nh {
                nx := 0, ny := 0, nw := 0, nhh := 0
                WinGetPos(&nx, &ny, &nw, &nhh, "ahk_id " nh)
                overlap := !(tx + cw < nx || tx > nx + nw || ty + ch < ny || ty > ny + nhh)
                if overlap
                    ty := (ny - ch - 8 > wy) ? (ny - ch - 8) : ty
            }
        }
    }

    TaskCountdownCurX := tx
    TaskCountdownCurY := ty
    if !TaskCountdownVisible {
        ; 先 Show 把窗口建到目标位置与尺寸，再提交分层位图（顺序反过来会先落默认位置/尺寸，首帧错位）
        try TaskCountdownGui.Show("x" tx " y" ty " w" cw " h" ch " NoActivate")
        TaskCountdownVisible := true
    }
    UpdateLayeredWindowEx(TaskCountdownGui.Hwnd, TaskCountdownBmp, cw, ch, 255, true, tx, ty)
}
