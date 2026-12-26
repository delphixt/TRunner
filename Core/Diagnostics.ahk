; ============================================================
; Core/Diagnostics.ahk — 运行诊断：状态快照、输入看门狗、未捕获异常记录
;
; 看门狗每 500ms 检查一次（纯读状态，开销可忽略），专门针对"圆菜单弹出后
; 左右键 / ESC 全部失灵，按几次 Win 键才恢复"这类偶发卡死：
;   1. loop_lag           事件循环被卡住（系统资源被抢占，或脚本内有慢操作）
;   2. stuck_input        物理右键已松开，但脚本仍认为在拖动/菜单可见
;                         → 右键抬起事件丢失（卡顿导致），写完整现场并自动复位
;   3. orphan_overlay     状态已复位，分层窗口却还留在屏幕上 → 隐藏
;   4. overlay_style_lost 分层窗口丢了 WS_EX_TRANSPARENT → 点击会被它吃掉，重新补上
;   5. poll_timer_missing 交互中鼠标轮询定时器丢失 → 重启
;
; 判定以"物理键状态"为准（GetKeyState(..., "P")），不会误伤正常的按住拖动；
; 热键模式（Win+Alt+空格 打开的菜单本来就不按键）不算卡死。
; ============================================================

; 取"模式参数"：跳过 --log=LEVEL，返回第一个普通参数（入口的 --check / --demo 等分支靠它判断）
TRModeArg() {
    if (A_Args.Length) {
        for a in A_Args {
            s := String(a)
            if (SubStr(s, 1, 6) = "--log=")
                continue
            return s
        }
    }
    return ""
}

; 当前是否跑在一次性诊断分支里（--demo / --editoropen …）。
; 这些分支会人为摆出中间状态，看门狗不该介入；--diag 属正常长期运行，--watchdogtest 需要看门狗。
TRInTestBranch() {
    m := TRModeArg()
    if (m = "" || SubStr(m, 1, 2) != "--")
        return false
    return (m != "--diag" && m != "--watchdogtest")
}

; ------------------------------------------------------------
; 状态快照
; ------------------------------------------------------------
; 核心状态机标记（全 0/1，便于日志里 grep 对比）
TRStateStr() {
    global isMenuVisible, hasDragged, rbuttonDown, rightButtonForwarded, isForwardingRightButton
    global ateRightButtonDown, ourRButtonDown, popupMenuOpen, circleMenuOpen, actionRunning
    global MouseMonitorPaused, isInteracting, timerActive, menuWasOpen, RuntimeBusy

    tmrActual := 0
    try tmrActual := TimerManager.Has("CheckMouseMove") ? 1 : 0

    return "dn=" (rbuttonDown ? 1 : 0)
        . " our=" (ourRButtonDown ? 1 : 0)
        . " ate=" (ateRightButtonDown ? 1 : 0)
        . " fwd=" (rightButtonForwarded ? 1 : 0)
        . " fwdg=" (isForwardingRightButton ? 1 : 0)
        . " drag=" (hasDragged ? 1 : 0)
        . " menu=" (isMenuVisible ? 1 : 0)
        . " hot=" (circleMenuOpen ? 1 : 0)
        . " int=" (isInteracting ? 1 : 0)
        . " tmr=" tmrActual
        . " tfl=" (timerActive ? 1 : 0)
        . " pop=" (popupMenuOpen ? 1 : 0)
        . " act=" (actionRunning ? 1 : 0)
        . " pse=" (MouseMonitorPaused ? 1 : 0)
        . " busy=" (RuntimeBusy ? 1 : 0)
        . " mwo=" (menuWasOpen ? 1 : 0)
}

; 新一轮右键按下时，上一轮本应已清空的标记；非空说明上一轮漏了复位，值得告警
TRStateLeftovers() {
    global isMenuVisible, hasDragged, rbuttonDown, rightButtonForwarded, isForwardingRightButton
    global ateRightButtonDown, ourRButtonDown, circleMenuOpen, isInteracting, popupMenuOpen

    out := ""
    if rbuttonDown
        out .= "dn,"
    if ourRButtonDown
        out .= "our,"
    if ateRightButtonDown
        out .= "ate,"
    if rightButtonForwarded
        out .= "fwd,"
    if isForwardingRightButton
        out .= "fwdg,"
    if hasDragged
        out .= "drag,"
    if isMenuVisible
        out .= "menu,"
    if circleMenuOpen
        out .= "hot,"
    if isInteracting
        out .= "int,"
    if popupMenuOpen
        out .= "pop,"
    return RTrim(out, ",")
}

; 物理键状态（"P" 模式，不受脚本拦截影响，鼠标键按系统左右键交换设置换算）
TRPhysStr() {
    out := ""
    try out .= "R=" (GetKeyState("RButton", "P") ? 1 : 0)
    try out .= ",L=" (GetKeyState("LButton", "P") ? 1 : 0)
    try out .= ",Esc=" (GetKeyState("Esc", "P") ? 1 : 0)
    try out .= ",Win=" (GetKeyState("LWin", "P") ? 1 : 0)
    return out
}

TRInputStateStr() {
    return TRStateStr() " phys=(" TRPhysStr() ")"
}

; 四层菜单窗口可见性：my=1 content=1 guide=0 hl=0
TRMenuVisStr() {
    global MyGui, ContentGui, GuideGui, HighlightGui
    out := ""
    for name, g in Map("my", MyGui, "content", ContentGui, "guide", GuideGui, "hl", HighlightGui) {
        if !IsObject(g) {
            out .= name "=- "
            continue
        }
        vis := 0
        try vis := DllCall("IsWindowVisible", "Ptr", g.Hwnd) ? 1 : 0
        out .= name "=" vis " "
    }
    return Trim(out)
}

; 可见分层窗口数量（0 表示没有残留）
TRMenuVisCount() {
    global MyGui, ContentGui, GuideGui, HighlightGui
    n := 0
    for _, g in [MyGui, ContentGui, GuideGui, HighlightGui] {
        if !IsObject(g)
            continue
        try {
            if DllCall("IsWindowVisible", "Ptr", g.Hwnd)
                n += 1
        }
    }
    return n
}

; 可见的分层窗口是否丢了"点击穿透 / 分层"扩展样式（丢了就会吃掉鼠标点击）
TRLayerStyleIssues() {
    global MyGui, ContentGui, GuideGui, HighlightGui
    issues := ""
    for name, g in Map("my", MyGui, "content", ContentGui, "guide", GuideGui, "hl", HighlightGui) {
        if !IsObject(g)
            continue
        try {
            hwnd := g.Hwnd
            if !DllCall("IsWindowVisible", "Ptr", hwnd)
                continue
            ex := DllCall(A_PtrSize = 8 ? "user32\GetWindowLongPtr" : "user32\GetWindowLong",
                "Ptr", hwnd, "Int", -20, "Ptr")
            miss := ""
            if !(ex & 0x20)
                miss .= "TRANSPARENT,"
            if !(ex & 0x80000)
                miss .= "LAYERED,"
            if (miss != "")
                issues .= name ":" RTrim(miss, ",") " "
        }
    }
    return Trim(issues)
}

; 前台窗口：hwnd:进程名:类名:标题（标题截断，避免超长）
TRActiveWinStr() {
    hwnd := 0, cls := "", title := "", exe := "", pid := 0
    try hwnd := WinGetID("A")
    if !hwnd
        return "fg=0"
    try cls := WinGetClass("ahk_id " hwnd)
    try title := WinGetTitle("ahk_id " hwnd)
    try pid := WinGetPID("ahk_id " hwnd)
    if (pid)
        try exe := ProcessGetName(pid)
    if (StrLen(title) > 48)
        title := SubStr(title, 1, 48) "…"
    return "fg=" hwnd ":" exe ":" cls ":" Log.Clean(title)
}

; ------------------------------------------------------------
; 未捕获异常：先写日志（含调用栈与当时状态），再交还 AHK 默认处理
; ------------------------------------------------------------
TROnError(err, mode) {
    try {
        LogErrorExc("ERROR", "unhandled mode=" mode, err)
        LogError("ERROR", "at_error state=[" TRInputStateStr() "] layers=[" TRMenuVisStr() "] " TRActiveWinStr())
    }
    return 0
}

; ------------------------------------------------------------
; 看门狗
; ------------------------------------------------------------
class Watchdog {
    static Running := false
    static Period := 500            ; 检查周期 ms
    static LagWarnMs := 800         ; 实际间隔超过此值记 loop_lag（名义 500ms，晚了 300ms 以上）
    static StuckGrace := 800        ; 物理键已松开但状态未复位，持续这么久才判卡死

    static LastTick := 0
    static StuckSince := 0
    static OrphanCount := 0
    static MissingPollCount := 0

    static Start() {
        global StartupComplete
        if Watchdog.Running
            return
        if !Log.Watchdog {
            Log.Info("WATCHDOG", "watchdog_disabled_by_config")
            return
        }
        if TRInTestBranch() {
            Log.Info("WATCHDOG", "watchdog_skipped reason=test_branch arg=" TRModeArg())
            return
        }
        Watchdog.LastTick := A_TickCount
        Watchdog.StuckSince := 0
        Watchdog.OrphanCount := 0
        Watchdog.MissingPollCount := 0
        Watchdog.Running := true
        SetTimer(TRWatchdogTick, Watchdog.Period)
        Log.Info("WATCHDOG", "watchdog_started period=" Watchdog.Period "ms lagWarn=" Watchdog.LagWarnMs
            . "ms stuckGrace=" Watchdog.StuckGrace "ms")
    }

    static Stop() {
        if Watchdog.Running
            try SetTimer(TRWatchdogTick, 0)
        Watchdog.Running := false
    }

    static Tick() {
        global StartupComplete, isMenuVisible, rbuttonDown, isInteracting, circleMenuOpen
        global ourRButtonDown, ateRightButtonDown, rightButtonForwarded, isForwardingRightButton
        global LastPollTick, MyGui, ContentGui, GuideGui, HighlightGui, timerActive
        global popupMenuOpen, actionRunning

        if !Watchdog.Running
            return
        try {
            now := A_TickCount
            gap := now - Watchdog.LastTick
            Watchdog.LastTick := now

            ; 1) 事件循环是否被卡住
            if (gap > Watchdog.LagWarnMs)
                LogWarn("PERF", "loop_lag gap=" gap "ms nominal=" Watchdog.Period "ms state=[" TRInputStateStr() "]")

            ; 启动完成前状态本来就在变，不做判定
            if !StartupComplete
                return

            physR := GetKeyState("RButton", "P") ? 1 : 0
            physL := GetKeyState("LButton", "P") ? 1 : 0

            ; 2) 右键抬起丢失 → 状态卡死（热键模式本来就不按右键，排除在外）
            ;    动作执行 / 弹出菜单阻塞期间（动作内部可能弹 MsgBox 让定时器跑起来）不参与判定
            phaseBusy := popupMenuOpen || actionRunning
            rightDragFlags := rbuttonDown || ourRButtonDown || ateRightButtonDown
                || rightButtonForwarded || isForwardingRightButton
                || ((isInteracting || isMenuVisible) && !circleMenuOpen)
            candidate := !phaseBusy && rightDragFlags && !physR && !physL

            if candidate {
                if !Watchdog.StuckSince
                    Watchdog.StuckSince := now
                else if (now - Watchdog.StuckSince >= Watchdog.StuckGrace) {
                    pollAge := LastPollTick ? (now - LastPollTick) : -1
                    LogWarn("WATCHDOG", "stuck_input_detected held=" (now - Watchdog.StuckSince)
                        . "ms state=[" TRInputStateStr() "] poll_age=" pollAge "ms layers=[" TRMenuVisStr() "] "
                        . TRActiveWinStr())
                    RecoverStuckInput("watchdog_stuck")
                    Watchdog.StuckSince := 0
                    Watchdog.OrphanCount := 0
                    Watchdog.MissingPollCount := 0
                    return
                }
            } else {
                Watchdog.StuckSince := 0
            }

            ; 3) 状态已隐藏，分层窗口却还可见（残留遮挡）
            hasLayers := IsObject(MyGui) || IsObject(ContentGui) || IsObject(GuideGui) || IsObject(HighlightGui)
            if (hasLayers && !isMenuVisible && !circleMenuOpen && TRMenuVisCount() > 0) {
                Watchdog.OrphanCount += 1
                if (Watchdog.OrphanCount >= 2) {
                    LogWarn("WATCHDOG", "orphan_overlay_visible layers=[" TRMenuVisStr() "] state=[" TRInputStateStr() "]")
                    try HideAllLayeredMenus()
                    LogWarn("WATCHDOG", "orphan_overlay_hidden layers=[" TRMenuVisStr() "]")
                    Watchdog.OrphanCount := 0
                }
            } else {
                Watchdog.OrphanCount := 0
            }

            ; 4) 菜单可见时检查点击穿透样式，丢了就补回去（否则 500x500 窗口会吃掉点击）
            if (isMenuVisible) {
                issues := TRLayerStyleIssues()
                if (issues != "") {
                    LogWarn("WATCHDOG", "overlay_style_lost issues=" issues " -> reapply")
                    for _, g in [MyGui, ContentGui, GuideGui, HighlightGui] {
                        if IsObject(g)
                            try ApplyLayeredClickThroughStyles(g.Hwnd)
                    }
                }
            }

            ; 5) 交互中鼠标轮询定时器丢失 → 重启（连续 3 拍确认，避开状态切换瞬间）
            activePoll := rbuttonDown || circleMenuOpen || isInteracting
            if (activePoll && !TimerManager.Has("CheckMouseMove")) {
                Watchdog.MissingPollCount += 1
                if (Watchdog.MissingPollCount >= 3) {
                    LogWarn("WATCHDOG", "poll_timer_missing state=[" TRInputStateStr() "] -> restart")
                    TimerManager.Every("CheckMouseMove", CheckMouseMove, circleMenuOpen ? 40 : 30)
                    timerActive := true
                    LastPollTick := now
                    Watchdog.MissingPollCount := 0
                }
            } else {
                Watchdog.MissingPollCount := 0
            }
        } catch as e {
            ; 看门狗自身绝不能把主流程带崩
        }
    }
}

TRWatchdogTick() {
    Watchdog.Tick()
}
