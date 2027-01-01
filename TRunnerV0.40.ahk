; ============================================================
; TRunner V0.40.2 — 圆形快捷菜单
; 入口文件：只做 #Include 组装与启动调用，不含业务逻辑
;
; 目录结构
;   Core\       版本、路径、JSON、GDI+、定时器、电源、图标、配置、命令、菜单构建、帮助、运行日志、诊断看门狗
;   UI\         通知条、渲染（四层分层窗口）、输入（右键状态机与热键）
;   Tray\       托盘菜单与启动流程
;   Editor\     配置编辑器
;   Features\   各功能模块（按领域分子目录）
;
; 自检：TRunnerV0.40.ahk --check  仅加载并做语法校验后立即退出
; ============================================================

#Requires AutoHotkey v2.0
#SingleInstance Force
Persistent
ListLines false
CoordMode "Mouse", "Screen"
CoordMode "ToolTip", "Screen"
CoordMode "Pixel", "Screen"

; ---- 语法/加载自检入口（--check 只验证能否正确加载） ----
; 说明：实际使用时由文件末尾的 --check / --selftest 分支处理，
;       这里保留注释占位，避免有人误以为需要在这里加代码。

; ---------------- Core ----------------
#Include Core\Version.ahk
#Include Core\Paths.ahk
#Include Core\Log.ahk
#Include Core\Json.ahk
#Include Core\GdiPlus.ahk
#Include Core\TimerManager.ahk
#Include Core\PowerManager.ahk
#Include Core\IconManager.ahk
#Include Core\FeatureManager.ahk
#Include Core\Globals.ahk
#Include Core\Diagnostics.ahk
#Include Core\Command.ahk
#Include Core\Config.ahk
#Include Core\MenuBuild.ahk

; ---------------- UI ----------------
#Include UI\Overlay.ahk
#Include UI\Render.ahk
#Include UI\Input.ahk

; ---------------- Tray / Editor ----------------
#Include Tray\TrayMenu.ahk
#Include Core\HelpAbout.ahk
#Include Editor\ConfigEditor.ahk
#Include Editor\ProfileEditor.ahk

; ---------------- Features ----------------
#Include Features\Apps\InstalledApps.ahk
#Include Features\Apps\QuickLaunch.ahk
#Include Features\Windows\WinLayout.ahk
#Include Features\Windows\TopMost.ahk
#Include Features\Windows\HiddenWindows.ahk
#Include Features\Screen\Capture.ahk
#Include Features\Clipboard\ClipboardHistory.ahk
#Include Features\Hardware\HardwareInfo.ahk
#Include Features\Power\PowerTasks.ahk
#Include Features\Audio\MediaKeys.ahk
#Include Features\Alert\TimedAlert.ahk

; ---------------- 自检 ----------------
#Include Core\SelfTest.ahk

; ---- 自检入口放最后：需要先完成全局初始化 ----
if (A_Args.Length && String(A_Args[1]) = "--check") {
    ExitApp(0)
}
if (A_Args.Length && String(A_Args[1]) = "--selftest") {
    ExitApp(RunSelfTest() ? 0 : 1)
}

; ---- 隐藏窗口管理窗诊断：打开并截图，验证快捷键控件 ----
if (A_Args.Length && String(A_Args[1]) = "--hiddenmgr") {
    try {
        TREnsureDataDir()
        CreateHiddenMgrGui()
        HiddenMgrGui.Show("AutoSize NoActivate")
        Sleep 700
        hwnd := HiddenMgrGui.Hwnd
        HiddenMgrGui.GetPos(&mx, &my, &mw, &mh)
        ctrls := WinGetControls("ahk_id " hwnd)
        CaptureScreenToFile(TRShotsDir() "\hiddenmgr.png")
        FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") " 管理窗 hwnd=" hwnd
            . " 尺寸=" mw "x" mh " 控件数=" ctrls.Length "`n",
            TRStatePath("hiddenmgr.log"), "UTF-8")
        Sleep 1200
        ExitApp(0)
    } catch as e {
        try FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") " 管理窗打开失败：`n" e.Message "`n" e.Stack "`n",
            TRStatePath("hiddenmgr.log"), "UTF-8")
        ExitApp(2)
    }
}

; ---- 程序快速搜索界面自检（诊断用）：默认高度、无标题栏、展开/收起 ----
; 用法：TRunnerV0.40.ahk --quicksearch   结果写 TRunner\quicksearch.log
if (A_Args.Length && String(A_Args[1]) = "--quicksearch") {
    try {
        global InstalledAppsGui, InstalledAppsEdit, QuickSearchShownAt
        TREnsureDataDir()
        ShowInstalledApps()
        ; 诊断期间屏蔽"失焦自动关闭"，否则无人操作时窗口会自己关掉
        QuickSearchShownAt := A_TickCount + 600000
        hwnd := InstalledAppsGui.Hwnd
        Sleep 300
        style := DllCall("GetWindowLongPtr", "Ptr", hwnd, "Int", -16, "Ptr")
        InstalledAppsGui.GetPos(&qx, &qy, &qw, &qh)
        FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") " 默认态 尺寸=" qw "x" qh
            . " 标题栏=" ((style & 0x00C00000) = 0x00C00000 ? "有" : "无")
            . " 控件数=" WinGetControls("ahk_id " hwnd).Length "`n",
            TRStatePath("quicksearch.log"), "UTF-8")
        InstalledAppsEdit.Value := "w"
        ScheduleInstalledAppsFilter()
        Sleep 700
        InstalledAppsGui.GetPos(&qx, &qy, &qw, &qh)
        FileAppend("展开态 尺寸=" qw "x" qh " 结果数=" InstalledAppsFiltered.Length "`n",
            TRStatePath("quicksearch.log"), "UTF-8")
        InstalledAppsEdit.Value := ""
        ScheduleInstalledAppsFilter()
        Sleep 700
        InstalledAppsGui.GetPos(&qx, &qy, &qw, &qh)
        FileAppend("收起态 尺寸=" qw "x" qh "`n", TRStatePath("quicksearch.log"), "UTF-8")
        ShutdownInstalledApps()
        Sleep 200
        FileAppend("关闭后窗口存在=" (WinExist("ahk_id " hwnd) ? "是" : "否") "`n",
            TRStatePath("quicksearch.log"), "UTF-8")
        Sleep 400
        ExitApp(0)
    } catch as e {
        try FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") " 快速搜索自检失败：`n" e.Message "`n" e.Stack "`n",
            TRStatePath("quicksearch.log"), "UTF-8")
        ExitApp(2)
    }
}

; ---------------- 启动 ----------------
; 启动异常统一记录到 TRunner\error.log，便于用户反馈问题
try {
    StartTRunner()
} catch as e {
    try {
        TREnsureDataDir()
        LogErrorExc("APP", "startup_failed", e)
        LogError("APP", "startup_failed_state state=[" TRInputStateStr() "]")
        Log.Shutdown("startup_failed")
    }
    if !(A_Args.Length && String(A_Args[1]) = "--diag")
        MsgBox("启动失败：`n" e.Message "`n`n详细信息已写入 TRunner\logs\trunner.log 与 TRunner\error.log", AppName " " AppVersion, "IconX")
    ExitApp(1)
}

; ---- 托盘自检（诊断用）：构建完成后写 TRunner\tray.log 并退出 ----
if (A_Args.Length && String(A_Args[1]) = "--traytrace") {
    Sleep 1200
    try FileAppend("--- 托盘 Tooltip ---`n" A_IconTip "`n", TRStatePath("tray.log"), "UTF-8")
    ExitApp(0)
}

; ---- 看门狗自愈自检（诊断用）：模拟"右键抬起丢失"留下的卡死状态，看门狗应自动复位 ----
; 用法：TRunnerV0.40.ahk --watchdogtest   结果写 TRunner\watchdog.log
if (TRModeArg() = "--watchdogtest") {
    Sleep 700
    lg := TRStatePath("watchdog.log")
    healed := false
    took := 0
    try {
        LogInfo("TEST", "watchdogtest_begin state=[" TRInputStateStr() "]")
        ; 人为摆出"右键已松开但脚本不知道"的状态：不再真正按住鼠标，也不 Show 分层窗口
        ourRButtonDown := true
        rbuttonDown := true
        isInteracting := true
        isMenuVisible := true
        hasDragged := true
        startMouseX := A_ScreenWidth // 2
        startMouseY := A_ScreenHeight // 2
        t0 := A_TickCount
        deadline := t0 + 6000
        loop {
            Sleep 150
            if (!ourRButtonDown && !rbuttonDown && !isInteracting && !isMenuVisible) {
                healed := true
                break
            }
            if (A_TickCount > deadline)
                break
        }
        took := A_TickCount - t0
        rec := 0
        try rec := InStr(FileRead(Log.File, "UTF-8"), "stuck_input_recovered") ? 1 : 0
        LogInfo("TEST", "watchdogtest_end healed=" (healed ? 1 : 0) " took=" took "ms recovered_logged=" rec)
        FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") "  healed=" (healed ? 1 : 0)
            . " 耗时=" took "ms 日志含恢复记录=" rec " 状态=[" TRInputStateStr() "]`n", lg, "UTF-8")
    } catch as e {
        try FileAppend("失败：" e.Message "`n" e.Stack "`n", lg, "UTF-8")
        ExitApp(2)
    }
    Sleep 250
    ExitApp(healed ? 0 : 3)
}

; ---- 定时提示界面自检（诊断用）----
; 用法：TRunnerV0.40.ahk --alertui   结果写 TRunner\alert.log
if (A_Args.Length && String(A_Args[1]) = "--alertui") {
    Sleep 300
    lg := TRStatePath("alert.log")
    try {
        ShowTimedAlertManager()
        Sleep 800
        cnt := AlertMgrLV.GetCount()
        row1 := cnt ? AlertMgrLV.GetText(1, 1) "|" AlertMgrLV.GetText(1, 2) "|" AlertMgrLV.GetText(1, 6) "|" AlertMgrLV.GetText(1, 7) : ""
        FileAppend("列表行数=" cnt "  第一行=" row1 "`n", lg, "UTF-8")

        if (cnt > 0) {
            AlertMgrLV.Modify(1, "Select Focus")
            Sleep 200
            ToggleSelectedAlert()
            Sleep 400
            s1 := AlertMgrLV.GetCount() ? AlertMgrLV.GetText(1, 7) : "（空）"
            FileAppend("第一次切换后 状态列=" s1 "`n", lg, "UTF-8")
            AlertMgrLV.Modify(1, "Select Focus")
            Sleep 200
            ToggleSelectedAlert()
            Sleep 400
            s2 := AlertMgrLV.GetCount() ? AlertMgrLV.GetText(1, 7) : "（空）"
            FileAppend("第二次切换后 状态列=" s2 "`n", lg, "UTF-8")
        }

        TestAlertNotification()
        Sleep 500
        hw := WinExist("TRunnerNotify")
        ex := hw ? DllCall(A_PtrSize = 8 ? "user32\GetWindowLongPtr" : "user32\GetWindowLong", "Ptr", hw, "Int", -20, "Ptr") : 0
        vis := hw ? DllCall("IsWindowVisible", "Ptr", hw) : 0
        wx := 0, wy := 0, ww := 0, wh := 0
        if (hw)
            WinGetPos(&wx, &wy, &ww, &wh, "ahk_id " hw)
        FileAppend("通知窗口=" hw " 可见=" vis " layered=" ((ex & 0x80000) ? 1 : 0)
            . " 位置=" wx "," wy " 尺寸=" ww "x" wh "`n", lg, "UTF-8")
    } catch as e {
        try FileAppend("失败：" e.Message "`n" e.Stack "`n", lg, "UTF-8")
    }
    ExitApp(0)
}

; ---- 倒计时浮窗自检（V0.31 诊断用）：九宫格定位 + 内容 + 截图 ----
; 用法：TRunnerV0.40.ahk --counttest   结果写 TRunner\count.log
if (A_Args.Length && String(A_Args[1]) = "--counttest") {
    Sleep 300
    lg := TRStatePath("count.log")
    try {
        TREnsureDataDir()
        a := Map("id", 997, "name", "倒计时自检", "message", "占位", "enabled", true,
            "kind", "tip", "mode", "hourly", "start", "00:00", "end", "23:59",
            "minute", 0, "times", "", "interval", 30, "unit", "min", "weekdays", "")
        AlertData["alerts"] := [a]
        AlertData["enabled"] := true
        AlertData["countdown"] := Map("enabled", true, "corner", "top-right")
        AlertRebuild()
        AlertReschedule()
        Sleep 600
        hw := WinExist("TRunnerCountdown")
        vis := hw ? DllCall("IsWindowVisible", "Ptr", hw) : 0
        ex := hw ? DllCall(A_PtrSize = 8 ? "user32\GetWindowLongPtr" : "user32\GetWindowLong", "Ptr", hw, "Int", -20, "Ptr") : 0
        FileAppend("倒计时窗口=" hw " 可见=" vis
            . " TRANSPARENT=" ((ex & 0x20) ? 1 : 0)
            . " NOACTIVATE=" ((ex & 0x08000000) ? 1 : 0)
            . " 尺寸=" TaskCountdownW "x" TaskCountdownH
            . " 签名=" TaskCountdownLastKey "`n", lg, "UTF-8")

        corners := TaskCountdownCorners()
        for c in corners {
            AlertData["countdown"] := Map("enabled", true, "corner", c)
            RefreshTaskCountdown()
            Sleep 150
            x := 0, y := 0, w := 0, h := 0
            try WinGetPos(&x, &y, &w, &h, "ahk_id " hw)
            FileAppend(Format("{:-22}", c) " 位置=" x "," y " 尺寸=" w "x" h "`n", lg, "UTF-8")
        }
        AlertData["countdown"] := Map("enabled", true, "corner", "bottom-right")
        RefreshTaskCountdown()
        Sleep 300
        try CaptureScreenToFile(TRShotsDir() "\counttest.png")
        Sleep 300
    } catch as e {
        try FileAppend("失败：" e.Message "`n" e.Stack "`n", lg, "UTF-8")
    }
    ExitApp(0)
}

; ---- 倒计时多任务自检（V0.31.1 诊断用）：全部任务 / 指定任务两种范围截图 ----
; 用法：TRunnerV0.40.ahk --countmulti   结果写 TRunner\countmulti.log
if (A_Args.Length && String(A_Args[1]) = "--countmulti") {
    Sleep 300
    lg := TRStatePath("countmulti.log")
    try {
        TREnsureDataDir()
        mk := (id, nm, md, st, en, mi) => Map("id", id, "name", nm, "message", "占位", "enabled", true,
            "kind", "tip", "mode", md, "start", st, "end", en, "minute", mi, "times", "",
            "interval", 30, "unit", "min", "weekdays", "", "at", "", "target", "", "args", "", "delay", 60)
        AlertData["alerts"] := [mk(991, "喝水提醒", "hourly", "00:00", "23:59", 0)
            , mk(992, "站起来活动一下颈椎", "hourly", "00:00", "23:59", 30)
            , mk(993, "送孩子放学", "times", "00:00", "23:59", 0)]
        AlertData["enabled"] := true
        AlertData["countdown"] := Map("enabled", true, "corner", "top-right", "scope", "all")
        AlertRebuild()
        AlertReschedule()
        Sleep 600
        RefreshTaskCountdown()
        Sleep 300
        FileAppend("全部任务 尺寸=" TaskCountdownW "x" TaskCountdownH "`n", lg, "UTF-8")
        try CaptureScreenToFile(TRShotsDir() "\countmulti_all.png")
        AlertData["countdown"] := Map("enabled", true, "corner", "bottom-right", "scope", "selected", "ids", [992, 993])
        RefreshTaskCountdown()
        Sleep 300
        FileAppend("指定任务 尺寸=" TaskCountdownW "x" TaskCountdownH "`n", lg, "UTF-8")
        try CaptureScreenToFile(TRShotsDir() "\countmulti_sel.png")
        AlertData["countdown"] := Map("enabled", true, "corner", "top-left", "scope", "next")
        RefreshTaskCountdown()
        Sleep 300
        FileAppend("最近一条 尺寸=" TaskCountdownW "x" TaskCountdownH "`n", lg, "UTF-8")
        try CaptureScreenToFile(TRShotsDir() "\countmulti_next.png")
        Sleep 200
    } catch as e {
        try FileAppend("失败：" e.Message "`n" e.Stack "`n", lg, "UTF-8")
    }
    ExitApp(0)
}

; ---- 定时任务界面自检（V0.31 诊断用）：管理窗口 + 编辑器截图 ----
; 用法：TRunnerV0.40.ahk --taskui   截图与信息写 TRunner\taskui.log / Screens
if (A_Args.Length && String(A_Args[1]) = "--taskui") {
    Sleep 300
    lg := TRStatePath("taskui.log")
    try {
        TREnsureDataDir()
        ShowTimedAlertManager()
        Sleep 900
        try WinActivate("定时任务 - " AppName " " AppVersion)
        mgrHwnd := WinExist("定时任务 - " AppName " " AppVersion)
        mw := 0, mh := 0, mx := 0, my := 0
        if mgrHwnd
            WinGetPos(&mx, &my, &mw, &mh, "ahk_id " mgrHwnd)
        FileAppend("管理窗=" mgrHwnd " 尺寸=" mw "x" mh " 控件数="
            . (mgrHwnd ? WinGetControls("ahk_id " mgrHwnd).Length : 0) "`n", lg, "UTF-8")
        try CaptureScreenToFile(TRShotsDir() "\taskui_manager.png")

        a := Map("id", 9901, "name", "自检任务", "message", "自检用", "enabled", true,
            "kind", "run", "target", "notepad.exe", "args", "", "delay", 60,
            "at", NowPlusMinutesText(30), "mode", "once", "start", "00:00", "end", "23:59",
            "minute", 0, "times", "", "interval", 45, "unit", "min", "weekdays", "")
        ShowAlertEditor(a, true)
        Sleep 900
        edHwnd := WinExist("新增定时任务")
        ew := 0, eh := 0, ex := 0, ey := 0
        if edHwnd
            WinGetPos(&ex, &ey, &ew, &eh, "ahk_id " edHwnd)
        FileAppend("编辑器=" edHwnd " 尺寸=" ew "x" eh " 控件数="
            . (edHwnd ? WinGetControls("ahk_id " edHwnd).Length : 0) "`n", lg, "UTF-8")
        try CaptureScreenToFile(TRShotsDir() "\taskui_editor.png")
        Sleep 400
    } catch as e {
        try FileAppend("失败：" e.Message "`n" e.Stack "`n", lg, "UTF-8")
    }
    ExitApp(0)
}

; ---- 定时提示调度自检（诊断用）：造一条 1 分钟后触发的内存规则，等它真的响 ----
; 用法：TRunnerV0.40.ahk --alertfire   结果写 TRunner\alertfire.log（约 90 秒）
if (A_Args.Length && String(A_Args[1]) = "--alertfire") {
    Sleep 300
    lg := TRStatePath("alertfire.log")
    try {
        nowSec := A_Hour * 3600 + A_Min * 60 + A_Sec
        startSec := Floor(nowSec / 60) * 60
        endSec := startSec + 180
        startT := Format("{:02}", Mod(Floor(startSec / 3600), 24)) ":" Format("{:02}", Floor(Mod(startSec, 3600) / 60))
        endT := Format("{:02}", Mod(Floor(endSec / 3600), 24)) ":" Format("{:02}", Floor(Mod(endSec, 3600) / 60))

        a := Map("id", 999, "name", "调度自检", "message", "自检：定时提示触发成功",
            "enabled", true, "mode", "duration", "start", startT, "end", endT,
            "minute", 0, "times", "", "interval", 1, "unit", "min", "weekdays", "")
        AlertData["alerts"] := [a]
        AlertData["enabled"] := true
        AlertRebuild()
        AlertReschedule()
        FileAppend("临时规则 " startT "~" endT " 每 1 分钟，下一分钟应触发；等待中…`n", lg, "UTF-8")
    } catch as e {
        try FileAppend("准备失败：" e.Message "`n" e.Stack "`n", lg, "UTF-8")
        ExitApp(2)
    }
    ; 先等启动通知条消失，避免把它误判成「触发成功」
    Sleep 6000
    deadline := A_TickCount + 84000
    loop {
        Sleep 3000
        if WinExist("TRunnerNotify") {
            try FileAppend("通知窗口出现 " FormatTime(, "HH:mm:ss") "`n", lg, "UTF-8")
            break
        }
        if (A_TickCount > deadline) {
            try FileAppend("超时：84 秒内没有触发`n", lg, "UTF-8")
            break
        }
    }
    Sleep 1500
    ExitApp(0)
}

; ---- 强提示自检（诊断用）：弹出中央大卡片，记录窗口状态后关闭 ----
; 用法：TRunnerV0.40.ahk --strongtest   结果写 TRunner\strong.log
if (A_Args.Length && String(A_Args[1]) = "--strongtest") {
    Sleep 300
    lg := TRStatePath("strong.log")
    try {
        ShowStrongAlert("定时提示  12:00（自检）", "强提示自检：能看到这张卡片、并且按钮可以点击，说明强提示生效。")
        Sleep 1000
        hw := WinExist("TRunnerStrongAlert")
        ex := hw ? DllCall(A_PtrSize = 8 ? "user32\GetWindowLongPtr" : "user32\GetWindowLong", "Ptr", hw, "Int", -20, "Ptr") : 0
        vis := hw ? DllCall("IsWindowVisible", "Ptr", hw) : 0
        wx := 0, wy := 0, ww := 0, wh := 0
        if (hw)
            WinGetPos(&wx, &wy, &ww, &wh, "ahk_id " hw)
        FileAppend("强提示窗口=" hw " 可见=" vis
            . " NOACTIVATE=" ((ex & 0x08000000) ? 1 : 0)
            . " LAYERED=" ((ex & 0x80000) ? 1 : 0)
            . " TRANSPARENT=" ((ex & 0x20) ? 1 : 0)
            . " 位置=" wx "," wy " 尺寸=" ww "x" wh "`n", lg, "UTF-8")
        try CaptureScreenToFile(TRShotsDir() "\strongtest.png")
        HideStrongAlert()
    } catch as e {
        try FileAppend("失败：" e.Message "`n" e.Stack "`n", lg, "UTF-8")
        ExitApp(2)
    }
    ExitApp(0)
}

; ---- 定时提示「整点/指定时刻」链路自检（诊断用）----
; 用法：TRunnerV0.40.ahk --alertmode hourly   或   --alertmode times
; 说明：不打开管理界面，直接依赖启动时的调度（复现"设置完关掉界面就不响"的场景）
; 结果写 TRunner\alertmode.log
if (A_Args.Length && String(A_Args[1]) = "--alertmode") {
    Sleep 300
    lg := TRStatePath("alertmode.log")
    mode := (A_Args.Length > 1) ? String(A_Args[2]) : "hourly"
    try {
        nextMin := Mod(A_Min + 1, 60)
        nextHour := (A_Min = 59) ? Mod(A_Hour + 1, 24) : A_Hour
        whenText := ""
        if (mode = "times")
            whenText := Format("{:02}:{:02}", nextHour, nextMin)
        a := Map("id", 998, "name", "定点自检", "message", "自检：定点提示触发成功",
            "enabled", true, "mode", mode, "start", "00:00", "end", "23:59",
            "minute", nextMin, "times", whenText, "interval", 1, "unit", "min",
            "weekdays", "")
        AlertData["alerts"] := [a]
        AlertData["enabled"] := true
        AlertRebuild()
        AlertReschedule()
        cnt := IsObject(AlertRuntime) && AlertRuntime.Has(998) ? AlertRuntime[998].due.Length : -1
        FileAppend("模式=" mode " 期望触发=" FormatTime(, "HH:mm") "→" Format("{:02}:{:02}", nextHour, nextMin)
            " 当天触发点=" cnt " 下次=" AlertNextFireAt "`n", lg, "UTF-8")
    } catch as e {
        try FileAppend("准备失败：" e.Message "`n" e.Stack "`n", lg, "UTF-8")
        ExitApp(2)
    }
    ; 启动通知条先消失，避免误判
    Sleep 6000
    deadline := A_TickCount + 120000
    fired := false
    loop {
        Sleep 3000
        if WinExist("TRunnerNotify") || WinExist("TRunnerStrongAlert") {
            fired := true
            try FileAppend("触发成功 " FormatTime(, "HH:mm:ss") "`n", lg, "UTF-8")
            break
        }
        if (A_TickCount > deadline) {
            try FileAppend("超时：120 秒内没有触发（下次=" AlertNextFireAt "）`n", lg, "UTF-8")
            break
        }
    }
    Sleep 1200
    ExitApp(fired ? 0 : 3)
}

; ---- 界面内轻提示自检（诊断用）：造一个宿主窗口，验证 Toast 居中且可见 ----
; 用法：TRunnerV0.40.ahk --toasttest   结果写 TRunner\toast.log 并截图
if (A_Args.Length && String(A_Args[1]) = "--toasttest") {
    Sleep 300
    lg := TRStatePath("toast.log")
    try {
        owner := Gui("+AlwaysOnTop", "Toast 宿主窗口")
        owner.Add("Text", "x20 y20 w420", "模拟一个管理窗口：下面这条轻提示应出现在本窗口正中。")
        owner.Show("w500 h300 Center")
        Sleep 500
        ShowInlineToast(owner, "请先在列表里选中一条定时提示，再点「启用/停用」。", 2600)
        Sleep 900
        hw := WinExist("TRunnerInlineToast")
        vis := hw ? DllCall("IsWindowVisible", "Ptr", hw) : 0
        ox := 0, oy := 0, ow := 0, oh := 0
        tx := 0, ty := 0, tw := 0, th := 0
        owner.GetPos(&ox, &oy, &ow, &oh)
        if hw
            WinGetPos(&tx, &ty, &tw, &th, "ahk_id " hw)
        FileAppend("宿主=" ox "," oy " " ow "x" oh "  轻提示=" hw " 可见=" vis
            . " 位置=" tx "," ty " 尺寸=" tw "x" th "`n", lg, "UTF-8")
        try CaptureScreenToFile(TRShotsDir() "\toast.png")
    } catch as e {
        try FileAppend("失败：" e.Message "`n" e.Stack "`n", lg, "UTF-8")
        ExitApp(2)
    }
    ExitApp(0)
}

; ---- 色块刷新自检（诊断用）：验证换色后色块像素真的变了 ----
; 用法：TRunnerV0.40.ahk --colortest   结果写 TRunner\color.log 并截图
if (A_Args.Length && String(A_Args[1]) = "--colortest") {
    Sleep 300
    lg := TRStatePath("color.log")
    try {
        CoordMode("Pixel", "Screen")
        g := Gui("+AlwaysOnTop", "色块自检")
        g.Show("x200 y200 w260 h140")
        sw := g.Add("Text", "x30 y30 w60 h40 Border", "")
        holder := Map("gui", g, "ctl", sw, "hex", "")
        SetSwatchColor(holder, "FF0000")
        Sleep 500
        ReadSwatchCenter := (ctl) => (
            (ctl.GetPos(&cx, &cy, &cw, &ch)),
            (pt := Buffer(8, 0)),
            (NumPut("Int", cx + cw // 2, "Int", cy + ch // 2, pt)),
            (DllCall("user32\ClientToScreen", "Ptr", g.Hwnd, "Ptr", pt)),
            PixelGetColor(NumGet(pt, 0, "Int"), NumGet(pt, 4, "Int"))
        )
        c1 := ReadSwatchCenter(holder["ctl"])
        try CaptureScreenToFile(TRShotsDir() "\color1.png")
        SetSwatchColor(holder, "00FF00")
        Sleep 500
        c2 := ReadSwatchCenter(holder["ctl"])
        try CaptureScreenToFile(TRShotsDir() "\color2.png")
        SetSwatchColor(holder, "0000FF")
        Sleep 500
        c3 := ReadSwatchCenter(holder["ctl"])
        try CaptureScreenToFile(TRShotsDir() "\color3.png")
        FileAppend("色块像素 红=" c1 " 绿=" c2 " 蓝=" c3
            . "  变化=" ((c1 != c2 && c2 != c3) ? "是" : "否") "`n", lg, "UTF-8")
    } catch as e {
        try FileAppend("失败：" e.Message "`n" e.Stack "`n", lg, "UTF-8")
        ExitApp(2)
    }
    ExitApp(0)
}

; ---- 通知条关闭按钮自检（诊断用）：鼠标移上去应出现叉号且可点 ----
; 用法：TRunnerV0.40.ahk --toastclose   结果写 TRunner\toastclose.log 并截图
if (A_Args.Length && String(A_Args[1]) = "--toastclose") {
    Sleep 300
    lg := TRStatePath("toastclose.log")
    try {
        MouseGetPos(&ox, &oy)
        ShowAppNotify("测试通知", "把鼠标移到这条通知上，右上角应出现叉号；点叉可立即关闭。", "info", 20000)
        Sleep 800
        wx := 0, wy := 0, ww := 0, wh := 0
        AppToastGui.GetPos(&wx, &wy, &ww, &wh)
        MouseMove(wx + ww // 2, wy + wh // 2, 0)
        Sleep 600
        ex := DllCall(A_PtrSize = 8 ? "user32\GetWindowLongPtr" : "user32\GetWindowLong",
            "Ptr", AppToastGui.Hwnd, "Int", -20, "Ptr")
        hoverLog := "悬停=" (ToastHovering ? 1 : 0)
            . " 可点(无TRANSPARENT)=" ((ex & 0x20) ? 0 : 1)
            . " 叉号可见=" (ToastCloseCtl.Visible ? 1 : 0)
            . " 窗口=" wx "," wy " " ww "x" wh
        try CaptureScreenToFile(TRShotsDir() "\toastclose.png")

        ; 真的把鼠标移到叉上点一下，验证"点叉能立刻关闭"
        ToastCloseCtl.GetPos(&cx, &cy, &cw, &ch)
        MouseMove(wx + cx + cw // 2, wy + cy + ch // 2, 0)
        Sleep 250
        Click("Left")
        Sleep 500
        stillVisible := WinExist("ahk_id " AppToastGui.Hwnd)
        FileAppend(hoverLog "`n点击叉后仍可见=" (stillVisible ? 1 : 0) "`n", lg, "UTF-8")
        MouseMove(ox, oy, 0)
        HideAppToastGui()
    } catch as e {
        try FileAppend("失败：" e.Message "`n" e.Stack "`n", lg, "UTF-8")
        ExitApp(2)
    }
    ExitApp(0)
}

; ---- 渲染演示（自检用）：弹一次圆形菜单并截图 ----
if (A_Args.Length && String(A_Args[1]) = "--demo") {
    Sleep 500
    try {
        ok := ShowMenuDemoAndCapture()
        FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") "  demo ok=" ok "`n", TRStatePath("demo.log"), "UTF-8")
    } catch as e {
        try FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") "  demo 失败：`n" e.Message "`n" e.Stack "`n`n", TRStatePath("demo.log"), "UTF-8")
        ExitApp(2)
    }
    ExitApp(0)
}

; ---- 场景方案窗口自检：打开编辑器 → 场景方案管理 → 新建一个方案（不保存）并截图 ----
; 用法：TRunnerV0.40.ahk --profileopen   结果写 TRunner\profile.log
if (A_Args.Length && String(A_Args[1]) = "--profileopen") {
    Sleep 400
    lg := TRStatePath("profile.log")
    try {
        ShowConfigEditor()
        Sleep 600
        OpenProfileManager()
        Sleep 700
        pg := ProfileMgrState["Gui"]
        hwnd := IsObject(pg) ? pg.Hwnd : 0
        c1 := hwnd ? WinGetControls("ahk_id " hwnd).Length : 0
        rows0 := IsObject(ProfileMgrState["LV"]) ? ProfileMgrState["LV"].GetCount() : -1

        ; 用当前扇区新建一套（只在内存里，不点保存就不会写文件）
        ProfileNew()
        Sleep 700
        rows1 := IsObject(ProfileMgrState["LV"]) ? ProfileMgrState["LV"].GetCount() : -1
        secCnt := IsObject(EditorState.Sectors) ? EditorState.Sectors.Count : -1
        try CaptureScreenToFile(TRShotsDir() "\profile.png")

        FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss")
            . "  场景方案窗口 hwnd=" hwnd " 控件数=" c1 " 原有行数=" rows0
            . " 新建后行数=" rows1 " 模板扇区数=" secCnt "`n", lg, "UTF-8")
    } catch as e {
        try FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") "  场景方案窗口失败：`n" e.Message "`n" e.Stack "`n`n", lg, "UTF-8")
        ExitApp(2)
    }
    ExitApp(0)
}

; ---- 配置编辑器自检（诊断用）：打开主窗口与全局设置，记录控件数与尺寸 ----
; 用法：TRunnerV0.40.ahk --editoropen   结果写 TRunner\editor.log
if (A_Args.Length && String(A_Args[1]) = "--editoropen") {
    Sleep 400
    lg := TRStatePath("editor.log")
    try {
        ShowConfigEditor()
        Sleep 700
        hwnd := EditorState.MainGui.Hwnd
        EditorState.MainGui.GetPos(&ex, &ey, &ew, &eh)
        c1 := hwnd ? WinGetControls("ahk_id " hwnd).Length : 0
        rows := EditorState.LV ? EditorState.LV.GetCount() : -1

        ; 扇区编辑对话框（上一版就是这里报 Expected a String but got an Array）
        EditSectorDialog("1", false)
        Sleep 600
        secHwnd := WinExist("编辑扇区 1")
        c3 := secHwnd ? WinGetControls("ahk_id " secHwnd).Length : 0
        if (secHwnd)
            PostMessage(0x0010, 0, 0, , "ahk_id " secHwnd)
        Sleep 400

        OpenGlobalSettings()
        Sleep 700
        gsHwnd := WinExist("全局配置")
        c2 := gsHwnd ? WinGetControls("ahk_id " gsHwnd).Length : 0
        gw := 0, gh := 0
        if (gsHwnd)
            WinGetPos(&gx, &gy, &gw, &gh, "ahk_id " gsHwnd)
        try CaptureScreenToFile(TRShotsDir() "\editor.png")
        FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss")
            . "  主窗口 hwnd=" hwnd " 尺寸=" ew "x" eh " 控件数=" c1 " 列表行数=" rows
            . "；扇区对话框 hwnd=" secHwnd " 控件数=" c3
            . "；全局设置 hwnd=" gsHwnd " 控件数=" c2 " 尺寸=" gw "x" gh "`n", lg, "UTF-8")
    } catch as e {
        try FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") "  编辑器打开失败：`n" e.Message "`n" e.Stack "`n`n", lg, "UTF-8")
        ExitApp(2)
    }
    ExitApp(0)
}
