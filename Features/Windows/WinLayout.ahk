; ============================================================
; Features/Windows/WinLayout.ahk — 窗口布局
;
; V0.27 的 WinMgrMedia.ahk 是一个混杂文件：窗口布局、截图、亮度、
; 阻止熄屏、Profile 菜单全部塞在一起，并且：
;   · TogglePreventSleep / BuildProfileMenu 与其它模块重复定义
;   · SetPowerProtection 与 PowerManager.SetEnabled 重复
;   · BrightnessUp 调用了 GetMonitorBrightness 却丢弃结果，只为弹提示
; V0.28 按职责拆分：本文件只管窗口布局，截图去 Features/Screen/Capture.ahk，
; 电源去 Core/PowerManager.ahk，Profile 菜单去 Tray/TrayMenu.ahk。
; ============================================================

; 窗口单例辅助：若窗口仍存在则激活并返回该 Gui，否则返回 ""
EnsureSingletonGui(&guiRef) {
    if IsObject(guiRef) {
        try {
            if WinExist("ahk_id " guiRef.Hwnd) {
                guiRef.Show()
                WinActivate("ahk_id " guiRef.Hwnd)
                return guiRef
            }
        } catch {
            guiRef := ""
        }
    }
    return ""
}

; 目标窗口：优先鼠标下的窗口，其次前台窗口
GetTargetHwnd() {
    try {
        MouseGetPos(, , &hwnd)
        if hwnd
            return hwnd
    }
    try return WinGetID("A")
    return 0
}

WindowCenter(*) {
    hwnd := GetTargetHwnd()
    if !hwnd
        return
    try {
        WinGetPos(, , &w, &h, "ahk_id " hwnd)
        WinRestore("ahk_id " hwnd)
        WinMove((A_ScreenWidth - w) // 2, (A_ScreenHeight - h) // 2, , , "ahk_id " hwnd)
    }
}

WindowHalfLeft(*) {
    hwnd := GetTargetHwnd()
    if !hwnd
        return
    try {
        WinRestore("ahk_id " hwnd)
        WinMove(0, 0, A_ScreenWidth // 2, A_ScreenHeight, "ahk_id " hwnd)
    }
}

WindowHalfRight(*) {
    hwnd := GetTargetHwnd()
    if !hwnd
        return
    try {
        WinRestore("ahk_id " hwnd)
        WinMove(A_ScreenWidth // 2, 0, A_ScreenWidth // 2, A_ScreenHeight, "ahk_id " hwnd)
    }
}

WindowMaximize(*) {
    hwnd := GetTargetHwnd()
    if hwnd
        try WinMaximize("ahk_id " hwnd)
}

WindowRestore(*) {
    hwnd := GetTargetHwnd()
    if hwnd
        try WinRestore("ahk_id " hwnd)
}

WindowMoveNextMonitor(*) {
    hwnd := GetTargetHwnd()
    if !hwnd
        return
    try {
        WinGetPos(&x, &y, &w, &h, "ahk_id " hwnd)
        monCount := MonitorGetCount()
        current := 1
        loop monCount {
            MonitorGet(A_Index, &l, &t, &r, &b)
            if (x >= l && x < r && y >= t && y < b) {
                current := A_Index
                break
            }
        }
        next := (current = monCount) ? 1 : current + 1
        MonitorGet(next, &l, &t, &r, &b)
        nx := l + ((r - l) - w) // 2
        ny := t + ((b - t) - h) // 2
        if (nx < l)
            nx := l
        if (ny < t)
            ny := t
        WinMove(nx, ny, , , "ahk_id " hwnd)
    }
}

ShutdownWindowManagerFeature(*) {
    ; 窗口布局操作没有常驻定时器或后台线程，无需额外回收
    FeatureManager.SetState("WindowManager", "unloaded")
}
