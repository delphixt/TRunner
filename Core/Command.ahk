; ============================================================
; Core/Command.ahk — 命令展开与执行
;
; ExpandEnvVars 采用单趟 RegExReplace + 回调，从左到右扫描一次；
; 即使环境变量的值本身包含 %XXX%，也不会递归替换或陷入死循环。
; ============================================================

; 把 %VAR% 展开为环境变量或 AHK 内置变量
;
; 实现要点：单趟从左到右扫描，不递归、不反复 StrReplace，
; 因此无论变量值里是否又包含 %XXX% 都不可能死循环；
; 无法解析的占位符保持原样，方便用户排查拼写。
ExpandEnvVars(str) {
    str := String(str)
    if !InStr(str, "%")
        return str

    out := ""
    pos := 1
    len := StrLen(str)

    while (pos <= len) {
        p := InStr(str, "%", , pos)
        if !p {
            out .= SubStr(str, pos)
            break
        }
        q := InStr(str, "%", , p + 1)
        if !q {
            out .= SubStr(str, pos)
            break
        }

        name := SubStr(str, p + 1, q - p - 1)
        expanded := ""
        if RegExMatch(name, "^[A-Za-z_][A-Za-z0-9_]*$") {
            expanded := EnvGet(name)
            if (expanded = "")
                expanded := TRBuiltinVar(name)
        }

        if (expanded != "") {
            out .= SubStr(str, pos, p - pos) expanded
        } else {
            out .= SubStr(str, pos, q - pos + 1)   ; 保留 %XXX% 原样
        }
        pos := q + 1
    }
    return out
}

; 少量常用 AHK 内置变量，便于在配置里写 %A_ScriptDir%\Tools\x.exe
TRBuiltinVar(name) {
    static vars := 0
    if !IsObject(vars) {
        vars := Map(
            "A_ScriptDir", A_ScriptDir,
            "A_ScriptName", A_ScriptName,
            "A_ScriptFullPath", A_ScriptFullPath,
            "A_Desktop", A_Desktop,
            "A_MyDocuments", A_MyDocuments,
            "A_AppData", A_AppData,
            "A_Temp", A_Temp,
            "A_WinDir", A_WinDir,
            "A_Startup", A_Startup,
            "A_ComputerName", A_ComputerName,
            "A_UserName", A_UserName,
            "A_ProgramFiles", A_ProgramFiles,
            "A_LineBreak", "`n"
        )
    }
    return vars.Has(name) ? vars[name] : ""
}

; ------------------------------------------------------------
; 执行用户自定义命令
; 自动为含空格的程序/脚本路径加引号，避免 Run 按空格截断
; ------------------------------------------------------------
RunUserCommand(cmd) {
    cmd := Trim(cmd)
    if (cmd = "")
        return

    ; 一键启动方案命令：ql:方案名（别名 quicklaunch:方案名），扇区与菜单项通用
    if RegExMatch(cmd, "i)^(?:ql|quicklaunch)\s*[:：]\s*(.*)$", &qlm) {
        LaunchQuickLaunchScheme(Trim(qlm[1]))
        return
    }

    ; 整条命令就是一个已存在的文件/文件夹
    if FileExist(cmd) {
        Run('"' cmd '"')
        return
    }

    prog := ""
    args := ""

    if (SubStr(cmd, 1, 1) = '"') {
        p := InStr(cmd, '"', , 2)
        if (p >= 2) {
            prog := SubStr(cmd, 2, p - 2)
            args := Trim(SubStr(cmd, p + 1))
        }
    } else {
        ; 从右往左找"真实存在的文件"，兼容"程序路径 + 参数"
        test := cmd
        loop {
            if FileExist(test) {
                prog := test
                args := Trim(SubStr(cmd, StrLen(test) + 1))
                break
            }
            p := InStr(test, " ", , -1)
            if (p <= 0)
                break
            test := RTrim(SubStr(test, 1, p - 1))
        }
        if (prog = "") {
            p := InStr(cmd, " ")
            if (p > 1) {
                prog := SubStr(cmd, 1, p - 1)
                args := Trim(SubStr(cmd, p + 1))
            } else {
                prog := cmd
            }
        }
    }

    if (prog = "") {
        Run(cmd)
        return
    }

    progPart := FileExist(prog) ? ('"' prog '"') : prog

    if (args != "" && FileExist(args)) {
        Run(progPart ' "' args '"')
        return
    }
    if (args != "")
        Run(progPart " " args)
    else
        Run(progPart)
}

; 返回一个闭包：执行失败时弹提示，避免菜单项静默失败
MenuRun(cmd) {
    return RunWithErrorHandling.Bind(cmd)
}

RunWithErrorHandling(cmd, *) {
    try {
        RunUserCommand(cmd)
    } catch as e {
        MsgBox("运行失败：`n" cmd "`n`n" e.Message, AppName " 错误", "IconX")
    }
}

; 通用小工具：数组 → 分隔字符串
JoinArray(arr, sep) {
    out := ""
    for i, v in arr
        out .= (i = 1 ? "" : sep) String(v)
    return out
}
