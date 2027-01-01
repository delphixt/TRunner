; ============================================================
; UI/Input.ahk — 鼠标右键状态机、热键、运行时监控、生命周期
;
; 右键 Down/Up 必须严格成对，这是本文件唯一需要小心的不变量：
;   ourRButtonDown       本次物理 Down 由脚本拦截 → Up 也必须拦截
;   ateRightButtonDown   热键吞掉了 Down（用于关闭圆形菜单）→ Up 一并吞掉
;   rightButtonForwarded 已把 Down 转发给系统 → Up 必须补发
; ============================================================

; ------------------------------------------------------------
; 右键转发（带重入保护，避免 SendInput 再次触发 $RButton）
; ------------------------------------------------------------
ForwardRightButtonClick() {
    global isForwardingRightButton
    if isForwardingRightButton {
        LogDebug("MOUSE", "rbutton_click_skip reason=forwarding_reentrant")
        return
    }
    isForwardingRightButton := true
    t0 := A_TickCount
    ok := true
    try {
        SendInput("{RButton down}")
        SendInput("{RButton up}")
    } catch as e {
        ok := false
        ; 半途失败时补一个 up，避免系统层面留下"右键按下未抬起"
        try SendInput("{RButton up}")
        LogError("MOUSE", "rbutton_click_forward_failed msg=" Log.Clean(e.Message)
            . " state=[" TRInputStateStr() "]")
    } finally {
        isForwardingRightButton := false
    }
    el := A_TickCount - t0
    if (el > 80)
        LogWarn("PERF", "slow_click_forward elapsed=" el "ms ok=" (ok ? 1 : 0) " state=[" TRInputStateStr() "]")
    else
        LogDebug("MOUSE", "rbutton_click_forwarded elapsed=" el "ms")
}

ForwardRightButtonUp() {
    global rightButtonForwarded, isForwardingRightButton
    if !rightButtonForwarded || isForwardingRightButton
        return
    rightButtonForwarded := false
    isForwardingRightButton := true
    try SendInput("{RButton up}")
    finally isForwardingRightButton := false
}

; 只在确实转发过 Down 时补 Up；否则会变成"无主 Up"，让系统右键状态紊乱
ReleaseCapturedRightButton() {
    global rbuttonDown, rightButtonForwarded
    if rightButtonForwarded {
        LogDebug("MOUSE", "captured_rbutton_release")
        ForwardRightButtonUp()
    }
    rightButtonForwarded := false
    rbuttonDown := false
}

; ------------------------------------------------------------
; 扫描系统菜单窗口（#32768）
; 结果做 300ms 缓存：该函数会在 #HotIf 表达式里被反复求值
; ------------------------------------------------------------
IsStandardMenuOpen() {
    static lastTick := 0
    static lastResult := false

    tick := A_TickCount
    if (lastTick && Abs(tick - lastTick) < 300)
        return lastResult
    lastTick := tick

    lastResult := false
    try {
        hwnd := 0
        loop {
            hwnd := DllCall("FindWindowEx", "Ptr", 0, "Ptr", hwnd, "WStr", "#32768", "Ptr", 0, "Ptr")
            if !hwnd
                break
            if DllCall("IsWindowVisible", "Ptr", hwnd) {
                lastResult := true
                break
            }
        }
    }
    return lastResult
}

; ------------------------------------------------------------
; 交互状态复位
; ------------------------------------------------------------
ResetMouseInteractionState(hideMenu := true, reason := "") {
    global isMenuVisible, hasDragged, timerActive, menuWasOpen, rbuttonDown
    global isInteracting, RuntimeBusy, circleMenuOpen
    global ourRButtonDown, ateRightButtonDown

    ; 只有确实有活动状态时才值得留一行 INFO；空闲复位记 DEBUG 即可
    wasActive := isMenuVisible || hasDragged || isInteracting || circleMenuOpen
        || rbuttonDown || timerActive || ourRButtonDown || ateRightButtonDown
    if (wasActive)
        LogInfo("STATE", "reset reason=" (reason = "" ? "未注明" : reason) " was=[" TRStateStr() "]")
    else
        LogDebug("STATE", "reset reason=" (reason = "" ? "未注明" : reason) " (idle)")

    try ReleaseCapturedRightButton()

    ; 注意：不清 ourRButtonDown / ateRightButtonDown，
    ; 它们要保留到对应的 Up 处理完，否则会吞错 Up。
    try TimerManager.Stop("CheckMouseMove")
    timerActive := false
    rbuttonDown := false
    hasDragged := false
    menuWasOpen := false
    isInteracting := false
    circleMenuOpen := false

    ResetHighlightState()
    if hideMenu
        HideAllLayeredMenus()
    isMenuVisible := false
    RuntimeBusy := false
}

; ------------------------------------------------------------
; 热键
; ------------------------------------------------------------
#^Space:: ShowInstalledApps()                   ; Win+Ctrl+空格 程序快速搜索
#!Space:: OpenCircleMenuFromHotkey()            ; Win+Alt+Space 鼠标位置弹出圆形菜单
#+a:: ShowSectorMenu()                          ; Win+Shift+A 扇区速览菜单
#!F5:: ForceRefreshTRunner()                    ; Win+Alt+F5 刷新视觉层与鼠标状态

; 1) 热键圆形菜单打开中：吞掉右键 Down
#HotIf circleMenuOpen
RButton:: {
    global isForwardingRightButton, ateRightButtonDown
    if isForwardingRightButton
        return
    LogInfo("HOTKEY", "hotkey_menu_rbutton_ate state=[" TRStateStr() "]")
    ResetMouseInteractionState(true, "hotkey_mode_rbutton_ate")
    ateRightButtonDown := true
}
#HotIf

; 2) 右键按下：仅当系统菜单与脚本菜单都未打开时拦截
#HotIf StartupComplete && !MouseMonitorPaused && !circleMenuOpen && !popupMenuOpen && !IsStandardMenuOpen()
$RButton:: {
    global startMouseX, startMouseY, lastPollX, lastPollY
    global timerActive, hasDragged, menuWasOpen, isInteracting
    global rbuttonDown, isMenuVisible, rightButtonForwarded
    global isForwardingRightButton, ourRButtonDown, PressWindowHwnd
    global ateRightButtonDown, CurrentProfile, TotalSectors, LastRButtonDownTick, LastPollTick

    tEntry := A_TickCount
    if isForwardingRightButton {
        LogDebug("MOUSE", "rbtn_down_skip reason=forwarding_reentrant")
        return
    }

    ; 上一轮若留下未复位标记，先告警留证（后面会照常清掉重来）
    leftover := TRStateLeftovers()
    if (leftover != "")
        LogWarn("STATE", "rbtn_down_leftover flags=" leftover " state=[" TRStateStr() "]")

    MouseGetPos(&downX, &downY)

    ; V0.42：鼠标在倒计时浮窗上右键 → 打开倒计时专用菜单（即使浮窗处于鼠标穿透也生效：
    ; 这里的 $RButton 热键在系统分发前拦截，不会漏到下面的窗口）
    try {
        if IsCountdownUnderMouse(downX, downY) {
            LogInfo("MOUSE", "countdown_menu_open pos=" downX "," downY)
            ateRightButtonDown := true
            ShowTaskCountdownMenu()
            ; 菜单打开期间若右键已松开，Up 事件可能没被 Up 热键处理；这里兜底复位，
            ; 避免 ateRightButtonDown 残留把下一次普通右键的 Up 吞掉
            if !GetKeyState("RButton", "P")
                ateRightButtonDown := false
            return
        }
    } catch as e {
        LogErrorExc("MOUSE", "countdown_menu_failed", e)
        ateRightButtonDown := false
    }

    LogInfo("MOUSE", "rbtn_down pos=" downX "," downY " phys=(" TRPhysStr() ")"
        . " prof=" (CurrentProfile = "" ? "默认" : CurrentProfile) " sectors=" TotalSectors
        . " prev=[" TRStateStr() "]")

    try TimerManager.Stop("CheckMouseMove")
    timerActive := false
    rbuttonDown := false
    hasDragged := false
    isMenuVisible := false
    menuWasOpen := false
    isInteracting := true
    rightButtonForwarded := false
    ResetHighlightState()
    try HideAllLayeredMenus()

    ourRButtonDown := true
    rbuttonDown := true
    startMouseX := downX
    startMouseY := downY
    lastPollX := startMouseX
    lastPollY := startMouseY
    LastRButtonDownTick := tEntry
    LastPollTick := tEntry

    ; 记录按下瞬间圆心处的顶层窗口：拖动过程中鼠标可能移到别的窗口上，
    ; "隐藏当前窗口"必须隐藏按下时的那个，而不是松开时鼠标下的窗口。
    PressWindowHwnd := WindowRootAtPoint(startMouseX, startMouseY)
    LogDebug("MOUSE", "rbtn_down_ctx pressHwnd=" PressWindowHwnd " " TRActiveWinStr())

    TimerManager.Every("CheckMouseMove", CheckMouseMove, 30)
    timerActive := true

    el := A_TickCount - tEntry
    if (el > 60)
        LogWarn("PERF", "slow_rbtn_down elapsed=" el "ms state=[" TRStateStr() "]")
}
#HotIf

; 3) 右键松开：只处理我们自己拦下的 Down
#HotIf ourRButtonDown || ateRightButtonDown || rightButtonForwarded
$RButton Up:: {
    global isMenuVisible, hasDragged, timerActive, menuWasOpen, rbuttonDown, isInteracting
    global R3, R, RingRadiusArray, SectorsPerRing, SectorOffset
    global startMouseX, startMouseY, threshold, lastPollX, lastPollY
    global rightButtonForwarded, RuntimeBusy, isForwardingRightButton
    global ateRightButtonDown, ourRButtonDown, PressWindowHwnd, LastRButtonDownTick

    tEntry := A_TickCount
    if isForwardingRightButton {
        LogDebug("MOUSE", "rbtn_up_skip reason=forwarding_reentrant")
        return
    }

    if rightButtonForwarded {
        LogInfo("MOUSE", "rbtn_up_forward_release")
        ForwardRightButtonUp()
        rightButtonForwarded := false
        ourRButtonDown := false
        ateRightButtonDown := false
        return
    }

    if ateRightButtonDown {
        holdMs := LastRButtonDownTick ? (tEntry - LastRButtonDownTick) : -1
        LogInfo("MOUSE", "rbtn_up_ate_consumed hold=" holdMs "ms state=[" TRStateStr() "]")
        ateRightButtonDown := false
        ourRButtonDown := false
        return
    }

    if !ourRButtonDown {
        LogDebug("MOUSE", "rbtn_up_unowned state=[" TRStateStr() "]")
        return
    }
    ourRButtonDown := false

    wasDown := rbuttonDown
    wasDragged := hasDragged
    wasMenuVisible := isMenuVisible

    ; 先停 Timer、清状态，再执行可能阻塞的 Menu.Show()
    try TimerManager.Stop("CheckMouseMove")
    timerActive := false
    rbuttonDown := false

    MouseGetPos(&upX, &upY)
    moveDist := Sqrt((upX - startMouseX) * (upX - startMouseX) + (upY - startMouseY) * (upY - startMouseY))
    holdMs := LastRButtonDownTick ? (tEntry - LastRButtonDownTick) : -1
    LogInfo("MOUSE", "rbtn_up pos=" upX "," upY " hold=" holdMs "ms move=" Round(moveDist) "px"
        . " wasDown=" (wasDown ? 1 : 0) " wasDragged=" (wasDragged ? 1 : 0)
        . " wasMenu=" (wasMenuVisible ? 1 : 0) " phys=(" TRPhysStr() ") state=[" TRStateStr() "]")

    result := "none"
    try {
        if !wasDown {
            result := "noop_already_reset"
            return
        }

        ; 普通单击：交还系统右键菜单
        if !wasDragged {
            MouseGetPos(&mx, &my)
            if (Abs(mx - startMouseX) <= threshold && Abs(my - startMouseY) <= threshold) {
                result := "click_forward"
                ForwardRightButtonClick()
            } else {
                result := "click_outside_threshold"
            }
            return
        }

        ; 拖动过，但菜单已被 ESC 等关闭
        if !wasMenuVisible {
            result := "cancel_menu_already_hidden"
            return
        }

        MouseGetPos(&mouseX, &mouseY)
        dx := mouseX - startMouseX
        dy := mouseY - startMouseY
        dist := Sqrt(dx * dx + dy * dy)

        try HideAllLayeredMenus()
        isMenuVisible := false

        if (dist <= R3 || dist > R + 12) {
            result := "cancel_out_of_range"
            return
        }

        sectorNum := GetSectorNumAtPoint(dx, dy)
        if (sectorNum = "") {
            result := "cancel_escape_zone"
            return
        }

        result := "exec_" sectorNum
        try ExecuteSectorAction(sectorNum, mouseX, mouseY)
        catch as e {
            LogErrorExc("ACTION", "sector_exec_failed sector=" sectorNum, e)
            MsgBox("执行扇区失败：`n扇区：" sectorNum "`n`n" e.Message, AppName " 错误", "Icon!")
        }
    } finally {
        try TimerManager.Stop("CheckMouseMove")
        timerActive := false
        rbuttonDown := false
        hasDragged := false
        isInteracting := false
        menuWasOpen := false
        PressWindowHwnd := 0
        try HideAllLayeredMenus()
        isMenuVisible := false
        RuntimeBusy := false

        el := A_TickCount - tEntry
        LogInfo("MOUSE", "rbtn_up_done result=" result " elapsed=" el "ms state=[" TRStateStr() "]")
        if (el > 150)
            LogWarn("PERF", "slow_rbtn_up result=" result " elapsed=" el "ms")
    }
}
#HotIf

; ESC 关闭圆形菜单
#HotIf isMenuVisible || circleMenuOpen
Esc:: {
    LogInfo("HOTKEY", "esc_close state=[" TRInputStateStr() "] layers=[" TRMenuVisStr() "]")
    ResetMouseInteractionState(true, "esc")
}
#HotIf

; 热键菜单模式下的左键执行
#HotIf circleMenuOpen && isMenuVisible
LButton:: {
    global startMouseX, startMouseY
    MouseGetPos(&clickX, &clickY)
    sectorNum := GetSectorNumAtPoint(clickX - startMouseX, clickY - startMouseY)
    LogInfo("HOTKEY", "lbutton_menu_click pos=" clickX "," clickY
        . " sector=" (sectorNum = "" ? "取消" : sectorNum) " state=[" TRStateStr() "]")
    ResetMouseInteractionState(true, "sector_click")
    if (sectorNum = "")
        return
    try ExecuteSectorAction(sectorNum)
    catch as e {
        LogErrorExc("ACTION", "sector_exec_failed sector=" sectorNum, e)
        MsgBox("执行扇区失败：`n扇区：" sectorNum "`n`n" e.Message, AppName " 错误", "Icon!")
    }
}
#HotIf

; ------------------------------------------------------------
; 由相对圆心的偏移量计算命中扇区；返回 "" 表示取消
; ------------------------------------------------------------
GetSectorNumAtPoint(dx, dy) {
    global R3, R, RingRadiusArray, SectorsPerRing, SectorOffset

    dist := Sqrt(dx * dx + dy * dy)
    if (dist <= R3 || dist > R + 12)
        return ""

    for ringIdx, ring in RingRadiusArray {
        if (dist >= ring.inner - 2 && dist <= ring.outer + 2) {
            count := SectorsPerRing[ringIdx]
            if (count <= 0)
                return ""
            angle := ATan2(dy, dx)
            if (angle < 0)
                angle += 6.283185307179586
            angleStep := 6.283185307179586 / count
            startAngle := GetClockStartAngle(count)
            rel := angle - startAngle
            while (rel < 0)
                rel += 6.283185307179586
            while (rel >= 6.283185307179586)
                rel -= 6.283185307179586
            idx := Floor(rel / angleStep)
            if (idx < 0 || idx >= count)
                idx := 0
            return String(SectorOffset[ringIdx] + idx)
        }
    }
    return ""
}

; ------------------------------------------------------------
; 鼠标跟踪：右键拖动模式 + 热键模式共用
; ------------------------------------------------------------
CheckMouseMove() {
    global startMouseX, startMouseY, isMenuVisible, hasDragged, rbuttonDown
    global CX, CY, MyGui, threshold, MouseMonitorPaused, GuideGui
    global RingRadiusArray, SectorsPerRing, SectorOffset, R, R3
    global HighlightedSector, circleMenuOpen, lastPollX, lastPollY
    global LastPollTick, LastRButtonDownTick, CurrentProfile, TotalSectors

    tEntry := A_TickCount
    if (MouseMonitorPaused && !circleMenuOpen) {
        LogTrace("MOUSE", "poll_skip reason=paused")
        return
    }
    if (!rbuttonDown && !circleMenuOpen) {
        LogTrace("MOUSE", "poll_skip reason=idle")
        return
    }

    ; 轮询间隔是否被系统卡顿拉长（名义 30/40ms，超过 250ms 说明主线程被饿死过）
    if (LastPollTick) {
        pollGap := tEntry - LastPollTick
        if (pollGap > 250)
            LogWarn("PERF", "poll_gap gap=" pollGap "ms state=[" TRStateStr() "]")
    }
    LastPollTick := tEntry

    if !IsObject(MyGui) {
        if !BuildMenuGUI(true, true) {
            static warned := false
            LogError("RENDER", "menu_gui_init_failed_in_poll state=[" TRStateStr() "]")
            if !warned {
                warned := true
                ShowAppNotify("圆形菜单不可用",
                    "视觉层初始化失败，右键拖动无法弹出。`n可用托盘「刷新UI」或 Win+Alt+F5 重试。", "error", 5000)
            }
            return
        }
    }

    try {
        MouseGetPos(&curX, &curY)
        lastPollX := curX
        lastPollY := curY

        dx := curX - startMouseX
        dy := curY - startMouseY
        LogTrace("MOUSE", "poll dx=" dx " dy=" dy " dragged=" (hasDragged ? 1 : 0))

        ; 右键拖动模式：未超过阈值不弹菜单
        if (rbuttonDown && Abs(dx) <= threshold && Abs(dy) <= threshold)
            return

        ; 首次超过阈值：先按此刻前台窗口刷新 Profile 并重建扇区图层，再按圆心定位显示
        ; （否则刚切窗口就拖动时，画面还是上一套扇区，执行却按新 Profile —— 表现为"失灵/不一致"）
        if !hasDragged {
            hasDragged := true
            sinceDown := LastRButtonDownTick ? (tEntry - LastRButtonDownTick) : -1
            try GetCurrentProfileSectors()
            try RefreshMenuVisuals(false, true)
            LogInfo("MOUSE", "menu_open mode=drag offset=" dx "," dy " since_down=" sinceDown
                . "ms prof=" (CurrentProfile = "" ? "默认" : CurrentProfile) " sectors=" TotalSectors)
            ResetHighlightState()
            SetLayeredWindowPosition(startMouseX - CX, startMouseY - CY, true)
            isMenuVisible := true
        }

        if IsObject(GuideGui)
            RebuildGuideBitmap(dx, dy)

        dist := Sqrt(dx * dx + dy * dy)
        if (dist <= R3 || dist > R + 12) {
            if (HighlightedSector != "") {
                HighlightedSector := ""
                LogDebug("MOUSE", "highlight sector=clear dist=" Round(dist) "px")
                UpdateHighlightLayer()
            }
            return
        }

        newSector := GetSectorNumAtPoint(dx, dy)
        if (newSector != HighlightedSector) {
            HighlightedSector := newSector
            LogDebug("MOUSE", "highlight sector=" (newSector = "" ? "无" : newSector)
                . " dist=" Round(dist) "px offset=" dx "," dy)
            UpdateHighlightLayer()
        }
    }
    catch as e {
        ; 任何异常都不能留下 rbuttonDown = true 的死状态
        LogErrorExc("MOUSE", "poll_exception", e)
        LogError("MOUSE", "poll_exception_ctx state=[" TRInputStateStr() "] layers=[" TRMenuVisStr() "] "
            . TRActiveWinStr() " start=" startMouseX "," startMouseY)
        ResetMouseInteractionState(true, "poll_exception")
    }
}

; ------------------------------------------------------------
; 热键模式：在鼠标位置弹出圆形菜单
; ------------------------------------------------------------
OpenCircleMenuFromHotkey(*) {
    global StartupComplete, startMouseX, startMouseY, lastPollX, lastPollY
    global timerActive, hasDragged, isInteracting, menuWasOpen, rbuttonDown
    global circleMenuOpen, isMenuVisible, MyGui, GuideGui, CX, CY
    global CurrentProfile, TotalSectors, LastPollTick

    if !StartupComplete {
        LogDebug("HOTKEY", "hotkey_menu_ignored reason=not_started")
        return
    }

    LogInfo("HOTKEY", "hotkey_menu_open state=[" TRStateStr() "]")
    ResetMouseInteractionState(true, "hotkey_open")
    GetCurrentProfileSectors()

    if !IsObject(MyGui) {
        if !BuildMenuGUI(true, true) {
            LogError("RENDER", "menu_gui_init_failed_in_hotkey")
            return
        }
    } else {
        ; 确保弹出的扇区与当前 Profile 一致
        try RefreshMenuVisuals(false, true)
    }

    MouseGetPos(&popX, &popY)
    startMouseX := popX
    startMouseY := popY

    lastPollX := popX
    lastPollY := popY
    LastPollTick := A_TickCount

    ResetHighlightState()
    hasDragged := true
    isInteracting := true
    rbuttonDown := false
    menuWasOpen := false
    circleMenuOpen := true
    isMenuVisible := true

    LogInfo("MOUSE", "menu_open mode=hotkey pos=" popX "," popY
        . " prof=" (CurrentProfile = "" ? "默认" : CurrentProfile) " sectors=" TotalSectors)

    t0 := A_TickCount
    SetLayeredWindowPosition(popX - CX, popY - CY, true)
    if IsObject(GuideGui)
        RebuildGuideBitmap(0, 0)

    TimerManager.Every("CheckMouseMove", CheckMouseMove, 40)
    timerActive := true
    LogDebug("MOUSE", "hotkey_menu_ready elapsed=" (A_TickCount - t0) "ms")
}

; ------------------------------------------------------------
; Win+Shift+A：扇区速览菜单（不弹圆形菜单，直接在鼠标处列出扇区）
; ------------------------------------------------------------
; 注意：Menu.Add 的回调必须至少接受 1 个参数，零参函数会被判为 Invalid callback function
ShowSectorMenu(*) {
    global ActionConfig, popupMenuOpen, ShowMenuIcon

    GetCurrentProfileSectors()

    keys := []
    for key in ActionConfig
        keys.Push(key)
    keys := SortKeysNumeric(keys)

    mnu := Menu()
    for _, key in keys {
        cfg := ActionConfig[key]
        displayName := cfg.Has("Name") ? cfg["Name"] : "扇区 " key
        iconStr := cfg.Has("Icon") ? cfg["Icon"] : ""

        if (cfg["Type"] = "run") {
            mnu.Add(displayName, MenuRun(ExpandEnvVars(cfg.Has("Target") ? cfg["Target"] : "")))
        } else if (cfg["Type"] = "function") {
            fn := cfg.Has("Function") ? cfg["Function"] : ""
            if (fn = "ShowTrayMenu")
                mnu.Add(displayName, A_TrayMenu)
            else
                mnu.Add(displayName, InvokeBuiltin.Bind(fn))
        } else if (cfg["Type"] = "menu") {
            subMenu := Menu()
            BuildMenuForSector(key, cfg.Has("Items") ? cfg["Items"] : [], subMenu,
                cfg.Has("Sub") ? cfg["Sub"] : "")
            mnu.Add(displayName, subMenu)
        }

        if (iconStr != "" && ShowMenuIcon)
            SetMenuIconSafe(mnu, displayName, iconStr)
    }

    if (keys.Length = 0)
        mnu.Add("（当前没有可用扇区）", (*) => 0)

    popupMenuOpen := true
    t0 := A_TickCount
    LogInfo("MENU", "sector_menu_open items=" keys.Length)
    try mnu.Show()
    finally {
        popupMenuOpen := false
        LogInfo("MENU", "sector_menu_close elapsed=" (A_TickCount - t0) "ms")
    }
}

; ------------------------------------------------------------
; 运行时监控：配置热重载 + Profile 自动切换
; 监控间隔 2s，且只在"窗口+标题"变化时才重新匹配场景方案（Profile）
; ------------------------------------------------------------
RuntimeMonitor() {
    global isMenuVisible, isInteracting, RuntimeBusy
    global LastProfileHWND, LastProfileKey, CurrentProfile, LastConfigModTime
    global jsonFile

    if (RuntimeBusy || isMenuVisible || isInteracting) {
        LogTrace("MONITOR", "skip busy=" (RuntimeBusy ? 1 : 0) " menu=" (isMenuVisible ? 1 : 0)
            . " int=" (isInteracting ? 1 : 0))
        return
    }
    tEntry := A_TickCount
    RuntimeBusy := true
    try {
        configChanged := false

        ; --- Settings.json 变更 ---
        modTime := 0
        try modTime := FileGetTime(jsonFile, "M")
        if (modTime && modTime != LastConfigModTime) {
            LogInfo("CFG", "config_change_detected modTime=" modTime " prev=" LastConfigModTime)
            tLoad := A_TickCount
            if LoadConfig(true) {
                GetCurrentProfileSectors()
                configChanged := true
                LastConfigModTime := modTime
                LogInfo("CFG", "config_hot_reloaded elapsed=" (A_TickCount - tLoad) "ms")
            } else {
                ; 配置有错：记录时间避免每次重试刷屏
                LastConfigModTime := modTime
                LogWarn("CFG", "config_hot_reload_failed keep_old elapsed=" (A_TickCount - tLoad) "ms")
            }
        }

        ; --- Profile 切换 ---
        hwnd := 0
        title := ""
        try {
            hwnd := WinGetID("A")
            if hwnd
                title := WinGetTitle("ahk_id " hwnd)
        }

        profileKey := hwnd "|" title
        if (hwnd && profileKey != LastProfileKey) {
            LastProfileKey := profileKey
            LastProfileHWND := hwnd
            oldProfile := CurrentProfile
            GetCurrentProfileSectors()
            if (CurrentProfile != oldProfile) {
                LogInfo("CFG", "profile_switch old=" (oldProfile = "" ? "默认" : oldProfile)
                    . " new=" (CurrentProfile = "" ? "默认" : CurrentProfile) " " TRActiveWinStr())
                if !configChanged {
                    RefreshMenuVisuals(false, true)
                    ; 托盘「场景方案」菜单与 Tooltip 跟着刷新，任何时刻状态与实际一致
                    try UpdateTrayStatus()
                }
            }
        }

        if configChanged {
            RefreshMenuVisuals()
            try UpdateTrayStatus()
        }

        el := A_TickCount - tEntry
        if (el > 400)
            LogWarn("PERF", "monitor_slow elapsed=" el "ms cfg=" (configChanged ? 1 : 0) " state=[" TRStateStr() "]")
    } catch as e {
        ; 运行时监控不能影响主流程，但异常必须留痕
        LogErrorExc("MONITOR", "monitor_exception", e)
    } finally {
        RuntimeBusy := false
    }
}

; ------------------------------------------------------------
; 生命周期
; ------------------------------------------------------------
StopRuntimeTimers() {
    LogDebug("APP", "stop_runtime_timers")
    TimerManager.StopAll()
    ResetMouseInteractionState(true, "stop_timers")
    HideGuideLine()
}

CleanupMainResources(ExitReason := "", ExitCode := 0) {
    global CleanupRunning, IsReloading

    if CleanupRunning
        return
    CleanupRunning := true

    ; 退出/重载原因：ExitApp / Reload / Logoff / Shutdown / Critical ...
    try LogInfo("APP", "cleanup_begin reason=" ExitReason " code=" ExitCode " reloading=" (IsReloading ? 1 : 0)
        . " state=[" TRInputStateStr() "] layers=[" TRMenuVisStr() "]")
    Watchdog.Stop()

    try ReleaseCapturedRightButton()
    try TimerManager.StopAll()
    try ResetMouseInteractionState(true, "exit_cleanup")
    try FeatureManager.ShutdownAll()
    try PowerManager.Cleanup()

    if IsReloading {
        try ReleaseMainVisualResources()
        Log.Shutdown("reload")
        return
    }

    try HideMainVisualsForExit()
    try ClearIconCache()
    Log.Shutdown("exit")
}

; ------------------------------------------------------------
; 刷新视觉层与鼠标状态，不重启进程
; 说明：用户遇到"菜单卡住/点击不灵"时，Win+Alt+F5 或托盘「刷新UI」走这里
; ------------------------------------------------------------
ForceRefreshTRunner(*) {
    global IsReloading, RuntimeBusy, StartupComplete

    if IsReloading {
        LogDebug("APP", "force_refresh_skip reason=reloading")
        return
    }
    IsReloading := true
    t0 := A_TickCount
    LogInfo("APP", "force_refresh_begin state=[" TRInputStateStr() "] layers=[" TRMenuVisStr() "]")

    try {
        try ReleaseCapturedRightButton()
        try TimerManager.StopAll()
        try ResetMouseInteractionState(true, "force_refresh")
        RuntimeBusy := false

        try ReleaseMainVisualResources()
        try ClearIconCache()

        if !LoadConfig(true) {
            LogWarn("APP", "force_refresh_abort reason=config_load_failed")
            return
        }

        GetCurrentProfileSectors()

        if !BuildMenuGUI(true, true) {
            LogError("APP", "force_refresh_failed reason=menu_gui_build")
            ShowAppNotify("刷新UI", "视觉层重建失败，请检查 GDI+ 与配置后重试。", "error", 4000)
            return
        }

        try ResetMouseInteractionState(true, "force_refresh")
        LogInfo("APP", "force_refresh_ok elapsed=" (A_TickCount - t0) "ms state=[" TRInputStateStr() "]")
        ShowAppNotify("刷新UI", "视觉层已重建，鼠标点击状态已复位。", "ok", 3000)
    } catch as e {
        LogErrorExc("APP", "force_refresh_failed", e)
        ShowAppNotify("刷新UI", "刷新失败：" e.Message, "error", 4000)
    } finally {
        RuntimeBusy := false
        RegisterRuntimeTimer()
        IsReloading := false
    }
}

ReloadScript(*) {
    global IsReloading
    if IsReloading
        return
    IsReloading := true
    LogInfo("APP", "reload_begin state=[" TRInputStateStr() "]")

    try ReleaseCapturedRightButton()
    try TimerManager.StopAll()
    try ResetMouseInteractionState(true, "reload")
    try FeatureManager.ShutdownAll()
    try PowerManager.Cleanup()
    try ReleaseMainVisualResources()

    Log.Shutdown("reload_script")
    Reload()
}

; 配置保存后原地应用，避免整脚本重载
ApplyConfigChangesInPlace(showError := true) {
    global jsonFile, LastConfigModTime

    t0 := A_TickCount
    try {
        ResetMouseInteractionState(true, "apply_config")
        if !LoadConfig(true) {
            LogWarn("CFG", "apply_failed reason=config_load")
            return false
        }
        GetCurrentProfileSectors()
        RefreshMenuVisuals(true, true)
        LastConfigModTime := FileGetTime(jsonFile, "M")
        UpdateTrayStatus()
        LogInfo("CFG", "apply_ok elapsed=" (A_TickCount - t0) "ms")
        return true
    } catch as e {
        LogErrorExc("CFG", "apply_failed", e)
        if showError
            MsgBox("配置已保存，但主程序刷新失败：`n`n" e.Message, AppName " " AppVersion, "Icon!")
        return false
    }
}

ClearIconCache() {
    IconManager.Clear()
}

RegisterRuntimeTimer() {
    TimerManager.Every("Runtime", RuntimeMonitor, 2000)
}

; ------------------------------------------------------------
; 看门狗触发的强制复位：只在物理左右键都已松开时调用（见 Core/Diagnostics.ahk）
;
; 为什么需要：卡顿会让"右键抬起"事件丢失，脚本就会一直认为还在拖动：
;   rbuttonDown / isInteracting / isMenuVisible 一直为真 → 圆菜单留在屏幕上，
;   鼠标一动高亮还跟着跑，而用户点什么都没有反应。
; 这里把状态清干净、隐藏残留窗口，并按需给系统补一个 RButton up，
; 保证下一次点击立刻恢复正常，不需要重启脚本或乱按 Win 键。
; ------------------------------------------------------------
RecoverStuckInput(reason := "") {
    global isMenuVisible, hasDragged, timerActive, menuWasOpen, rbuttonDown
    global isInteracting, RuntimeBusy, circleMenuOpen
    global ourRButtonDown, ateRightButtonDown, rightButtonForwarded
    global isForwardingRightButton, popupMenuOpen, LastPollTick, actionRunning

    before := TRStateStr()
    t0 := A_TickCount

    ; 先立起转发保护并清掉"由脚本拦截"标记，避免下面的合成 up 被自己的 RButton 热键再处理一遍
    isForwardingRightButton := true
    ourRButtonDown := false
    ateRightButtonDown := false
    rightButtonForwarded := false
    ; 系统层面若残留"右键按下未抬起"，补一个 up（物理键已松开时无害）
    try SendInput("{RButton up}")
    try SendInput("{LButton up}")
    isForwardingRightButton := false

    try ResetMouseInteractionState(true, "watchdog_recover")
    ; Reset 有意保留 our/ate 等真实 Up，但这里确认 Up 不会再来，必须一并清掉
    ourRButtonDown := false
    ateRightButtonDown := false
    rightButtonForwarded := false
    popupMenuOpen := false
    actionRunning := false
    menuWasOpen := false
    LastPollTick := 0
    try HideAllLayeredMenus()
    isMenuVisible := false

    LogWarn("WATCHDOG", "stuck_input_recovered reason=" (reason = "" ? "未注明" : reason)
        . " elapsed=" (A_TickCount - t0) "ms before=[" before "] after=[" TRStateStr() "]")

    try ShowAppNotify("输入状态已自动复位",
        "检测到鼠标状态残留（可能因系统卡顿导致右键抬起未被收到）。`n已自动复位，可直接继续操作。", "info", 3200)
}
