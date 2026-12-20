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
    if isForwardingRightButton
        return
    isForwardingRightButton := true
    try {
        SendInput("{RButton down}")
        SendInput("{RButton up}")
    } finally {
        isForwardingRightButton := false
    }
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
    if rightButtonForwarded
        ForwardRightButtonUp()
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
ResetMouseInteractionState(hideMenu := true) {
    global isMenuVisible, hasDragged, timerActive, menuWasOpen, rbuttonDown
    global isInteracting, RuntimeBusy, circleMenuOpen
    global ourRButtonDown, ateRightButtonDown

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
    ResetMouseInteractionState(true)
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

    if isForwardingRightButton
        return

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
    MouseGetPos(&startMouseX, &startMouseY)
    lastPollX := startMouseX
    lastPollY := startMouseY

    ; 记录按下瞬间圆心处的顶层窗口：拖动过程中鼠标可能移到别的窗口上，
    ; "隐藏当前窗口"必须隐藏按下时的那个，而不是松开时鼠标下的窗口。
    PressWindowHwnd := WindowRootAtPoint(startMouseX, startMouseY)

    TimerManager.Every("CheckMouseMove", CheckMouseMove, 30)
    timerActive := true
}
#HotIf

; 3) 右键松开：只处理我们自己拦下的 Down
#HotIf ourRButtonDown || ateRightButtonDown || rightButtonForwarded
$RButton Up:: {
    global isMenuVisible, hasDragged, timerActive, menuWasOpen, rbuttonDown, isInteracting
    global R3, R, RingRadiusArray, SectorsPerRing, SectorOffset
    global startMouseX, startMouseY, threshold, lastPollX, lastPollY
    global rightButtonForwarded, RuntimeBusy, isForwardingRightButton
    global ateRightButtonDown, ourRButtonDown

    if isForwardingRightButton
        return

    if rightButtonForwarded {
        ForwardRightButtonUp()
        rightButtonForwarded := false
        ourRButtonDown := false
        ateRightButtonDown := false
        return
    }

    if ateRightButtonDown {
        ateRightButtonDown := false
        ourRButtonDown := false
        return
    }

    if !ourRButtonDown
        return
    ourRButtonDown := false

    wasDown := rbuttonDown
    wasDragged := hasDragged
    wasMenuVisible := isMenuVisible

    ; 先停 Timer、清状态，再执行可能阻塞的 Menu.Show()
    try TimerManager.Stop("CheckMouseMove")
    timerActive := false
    rbuttonDown := false

    try {
        if !wasDown
            return

        ; 普通单击：交还系统右键菜单
        if !wasDragged {
            MouseGetPos(&mx, &my)
            if (Abs(mx - startMouseX) <= threshold && Abs(my - startMouseY) <= threshold)
                ForwardRightButtonClick()
            return
        }

        ; 拖动过，但菜单已被 ESC 等关闭
        if !wasMenuVisible
            return

        MouseGetPos(&mouseX, &mouseY)
        dx := mouseX - startMouseX
        dy := mouseY - startMouseY
        dist := Sqrt(dx * dx + dy * dy)

        try HideAllLayeredMenus()
        isMenuVisible := false

        if (dist <= R3 || dist > R + 12)
            return

        sectorNum := GetSectorNumAtPoint(dx, dy)
        if (sectorNum = "")
            return

        try ExecuteSectorAction(sectorNum, mouseX, mouseY)
        catch as e
            MsgBox("执行扇区失败：`n扇区：" sectorNum "`n`n" e.Message, AppName " 错误", "Icon!")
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
    }
}
#HotIf

; ESC 关闭圆形菜单
#HotIf isMenuVisible || circleMenuOpen
Esc:: {
    ResetMouseInteractionState(true)
}
#HotIf

; 热键菜单模式下的左键执行
#HotIf circleMenuOpen && isMenuVisible
LButton:: {
    global startMouseX, startMouseY
    MouseGetPos(&clickX, &clickY)
    sectorNum := GetSectorNumAtPoint(clickX - startMouseX, clickY - startMouseY)
    ResetMouseInteractionState(true)
    if (sectorNum = "")
        return
    try ExecuteSectorAction(sectorNum)
    catch as e
        MsgBox("执行扇区失败：`n扇区：" sectorNum "`n`n" e.Message, AppName " 错误", "Icon!")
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

    if (MouseMonitorPaused && !circleMenuOpen)
        return
    if (!rbuttonDown && !circleMenuOpen)
        return

    if !IsObject(MyGui) {
        if !BuildMenuGUI(true, true) {
            static warned := false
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

        ; 右键拖动模式：未超过阈值不弹菜单
        if (rbuttonDown && Abs(dx) <= threshold && Abs(dy) <= threshold)
            return

        ; 首次超过阈值：刷新 Profile 并按圆心定位显示
        if !hasDragged {
            hasDragged := true
            try GetCurrentProfileSectors()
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
                UpdateHighlightLayer()
            }
            return
        }

        newSector := GetSectorNumAtPoint(dx, dy)
        if (newSector != HighlightedSector) {
            HighlightedSector := newSector
            UpdateHighlightLayer()
        }
    }
    catch {
        ; 任何异常都不能留下 rbuttonDown = true 的死状态
        ResetMouseInteractionState(true)
    }
}

; ------------------------------------------------------------
; 热键模式：在鼠标位置弹出圆形菜单
; ------------------------------------------------------------
OpenCircleMenuFromHotkey(*) {
    global StartupComplete, startMouseX, startMouseY, lastPollX, lastPollY
    global timerActive, hasDragged, isInteracting, menuWasOpen, rbuttonDown
    global circleMenuOpen, isMenuVisible, MyGui, GuideGui, CX, CY

    if !StartupComplete
        return

    ResetMouseInteractionState(true)
    GetCurrentProfileSectors()

    if !IsObject(MyGui) {
        if !BuildMenuGUI(true, true)
            return
    }

    MouseGetPos(&popX, &popY)
    startMouseX := popX
    startMouseY := popY

    lastPollX := popX
    lastPollY := popY

    ResetHighlightState()
    hasDragged := true
    isInteracting := true
    rbuttonDown := false
    menuWasOpen := false
    circleMenuOpen := true
    isMenuVisible := true

    SetLayeredWindowPosition(popX - CX, popY - CY, true)
    if IsObject(GuideGui)
        RebuildGuideBitmap(0, 0)

    TimerManager.Every("CheckMouseMove", CheckMouseMove, 40)
    timerActive := true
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
    try mnu.Show()
    finally popupMenuOpen := false
}

; ------------------------------------------------------------
; 运行时监控：配置热重载 + Profile 自动切换
; V0.28：间隔 1s → 2s，且只在"窗口+标题"变化时才重新匹配 Profile
; ------------------------------------------------------------
RuntimeMonitor() {
    global isMenuVisible, isInteracting, RuntimeBusy
    global LastProfileHWND, LastProfileKey, CurrentProfile, LastConfigModTime
    global jsonFile

    if (RuntimeBusy || isMenuVisible || isInteracting)
        return
    RuntimeBusy := true
    try {
        configChanged := false

        ; --- Settings.json 变更 ---
        modTime := 0
        try modTime := FileGetTime(jsonFile, "M")
        if (modTime && modTime != LastConfigModTime) {
            if LoadConfig(true) {
                GetCurrentProfileSectors()
                configChanged := true
                LastConfigModTime := modTime
            } else {
                ; 配置有错：记录时间避免每秒重试刷屏
                LastConfigModTime := modTime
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
            if (CurrentProfile != oldProfile && !configChanged)
                RefreshMenuVisuals(false, true)
        }

        if configChanged
            RefreshMenuVisuals()
    } catch {
        ; 运行时监控不能影响主流程
    } finally {
        RuntimeBusy := false
    }
}

; ------------------------------------------------------------
; 生命周期
; ------------------------------------------------------------
StopRuntimeTimers() {
    TimerManager.StopAll()
    ResetMouseInteractionState(true)
    HideGuideLine()
}

CleanupMainResources(*) {
    global CleanupRunning, IsReloading

    if CleanupRunning
        return
    CleanupRunning := true

    try ReleaseCapturedRightButton()
    try TimerManager.StopAll()
    try ResetMouseInteractionState(true)
    try FeatureManager.ShutdownAll()
    try PowerManager.Cleanup()

    if IsReloading {
        try ReleaseMainVisualResources()
        return
    }

    try HideMainVisualsForExit()
    try ClearIconCache()
}

; 刷新视觉层与鼠标状态，不重启进程
ForceRefreshTRunner(*) {
    global IsReloading, RuntimeBusy, StartupComplete

    if IsReloading
        return
    IsReloading := true

    try {
        try ReleaseCapturedRightButton()
        try TimerManager.StopAll()
        try ResetMouseInteractionState(true)
        RuntimeBusy := false

        try ReleaseMainVisualResources()
        try ClearIconCache()

        if !LoadConfig(true)
            return

        GetCurrentProfileSectors()

        if !BuildMenuGUI(true, true) {
            ShowAppNotify("刷新UI", "视觉层重建失败，请检查 GDI+ 与配置后重试。", "error", 4000)
            return
        }

        try ResetMouseInteractionState(true)
        ShowAppNotify("刷新UI", "视觉层已重建，鼠标点击状态已复位。", "ok", 3000)
    } catch as e {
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

    try ReleaseCapturedRightButton()
    try TimerManager.StopAll()
    try ResetMouseInteractionState(true)
    try FeatureManager.ShutdownAll()
    try PowerManager.Cleanup()
    try ReleaseMainVisualResources()

    Reload()
}

; 配置保存后原地应用，避免整脚本重载
ApplyConfigChangesInPlace(showError := true) {
    global jsonFile, LastConfigModTime

    try {
        ResetMouseInteractionState(true)
        if !LoadConfig(true)
            return false
        GetCurrentProfileSectors()
        RefreshMenuVisuals(true, true)
        LastConfigModTime := FileGetTime(jsonFile, "M")
        UpdateTrayStatus()
        return true
    } catch as e {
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
