; ============================================================
; Features/Windows/TopMost.ahk — 窗口置顶 + 常用窗口小工具
;
; V0.28 修正：
;   1. 置顶目标是"右键按下的那一点"（startMouseX/Y，即圆心），
;      用户拖动十几像素后松手，判定点已经偏了。改为以当前鼠标位置为准。
;   2. 置顶标记原来每 200ms 调一次 Gui.Show() 移动窗口（会反复触发
;      Show 的样式/激活流程），改为 500ms + WinMove 直接移动，开销显著下降。
;   3. 置顶标记的 Timer 改由 TimerManager 统一管理，退出时一定被停掉。
;   4. 去掉本文件里与 Features/Screen/Capture.ahk 重复的 CaptureScreen。
; ============================================================

; 屏幕坐标处的顶层窗口（三处重复的取样逻辑合并到此）
WindowAtPoint(x, y) {
    pt := Buffer(8, 0)
    NumPut("Int", x, pt, 0)
    NumPut("Int", y, pt, 4)
    hwnd := DllCall("WindowFromPoint", "Int64", NumGet(pt, 0, "Int64"), "Ptr")
    if !hwnd
        return 0
    root := DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr")
    return root ? root : hwnd
}

; 当前鼠标位置下的顶层窗口
WindowUnderMouse() {
    MouseGetPos(&x, &y)
    return WindowAtPoint(x, y)
}

; 系统窗口类，不做置顶/关闭等危险操作
IsSystemShellClass(cls) {
    static list := ["Progman", "WorkerW", "Shell_TrayWnd", "Shell_SecondaryTrayWnd",
        "DV2ControlHost", "Button", "NotifyIconOverflowWindow", "MultitaskingViewFrame"]
    for _, name in list {
        if (cls = name)
            return true
    }
    return false
}

GetClassOf(hwnd) {
    buf := Buffer(256, 0)
    if (DllCall("GetClassName", "Ptr", hwnd, "Ptr", buf, "Int", 256) = 0)
        return ""
    return StrGet(buf)
}

; ------------------------------------------------------------
; 切换置顶
; ------------------------------------------------------------
ToggleWindowAlwaysOnTop(*) {
    hwnd := WindowUnderMouse()
    if (!hwnd || hwnd = DllCall("GetDesktopWindow", "Ptr")) {
        QuickTip("没有找到可置顶的窗口")
        return
    }

    cls := GetClassOf(hwnd)
    if IsSystemShellClass(cls) {
        QuickTip("无法对桌面/任务栏执行置顶")
        return
    }

    winId := "ahk_id " hwnd
    try exStyle := WinGetExStyle(winId)
    catch {
        QuickTip("读取窗口样式失败")
        return
    }

    newState := ((exStyle & 0x8) = 0)
    try WinSetAlwaysOnTop(newState, winId)
    catch {
        QuickTip("设置置顶失败")
        return
    }

    QuickTip(newState ? "窗口已置顶" : "窗口已取消置顶")

    if newState
        CreateTopMostMark(hwnd)
    else
        ShutdownTopMostMark()
}

; ------------------------------------------------------------
; 置顶标记
; ------------------------------------------------------------
CreateTopMostMark(hwnd) {
    global TopMostMarkGui, TopMostMarkHwnd

    ShutdownTopMostMark()

    g := Gui("-Caption +ToolWindow +AlwaysOnTop +Disabled +E0x08000000", "TRunnerTopMost")
    g.BackColor := "FFD24D"
    g.SetFont("s8 bold", "微软雅黑")
    g.Add("Text", "x0 y0 w34 h16 Center 0x200", "置顶")
    g.Show("NoActivate w34 h16")

    TopMostMarkGui := g
    TopMostMarkHwnd := hwnd

    UpdateTopMostMarkPos(hwnd)
    TimerManager.Every("TopMostMark", UpdateTopMostMark, 500)
    FeatureManager.SetState("TopMostMark", "running")
}

UpdateTopMostMark(*) {
    global TopMostMarkGui, TopMostMarkHwnd
    UpdateTopMostMarkPos(TopMostMarkHwnd)
}

UpdateTopMostMarkPos(hwnd) {
    global TopMostMarkGui

    if !IsObject(TopMostMarkGui)
        return
    if (!hwnd || !DllCall("IsWindow", "Ptr", hwnd)) {
        ShutdownTopMostMark()
        return
    }
    if !DllCall("IsWindowVisible", "Ptr", hwnd) {
        try TopMostMarkGui.Hide()
        return
    }

    ; 目标窗口是否仍处于置顶状态（用户可能用其它方式取消了）
    try exStyle := WinGetExStyle("ahk_id " hwnd)
    catch
        return
    if ((exStyle & 0x8) = 0) {
        ShutdownTopMostMark()
        return
    }

    try {
        WinGetPos(&x, &y, &w, &h, "ahk_id " hwnd)
        markX := x + (w - 34) // 2
        markY := y + 3
        ; 用 Show 移动会重复走一遍显示流程，WinMove 更省
        TopMostMarkGui.Show("NoActivate")
        WinMove(markX, markY, , , "ahk_id " TopMostMarkGui.Hwnd)
        DllCall("SetWindowPos", "Ptr", TopMostMarkGui.Hwnd, "Ptr", -1,
            "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x0013)
    } catch {
        ShutdownTopMostMark()
    }
}

ShutdownTopMostMark(*) {
    global TopMostMarkGui, TopMostMarkHwnd

    TimerManager.Stop("TopMostMark")
    if IsObject(TopMostMarkGui) {
        try TopMostMarkGui.Destroy()
    }
    TopMostMarkGui := ""
    TopMostMarkHwnd := 0
    FeatureManager.SetState("TopMostMark", "unloaded")
}

; ------------------------------------------------------------
; 常用小工具（供扇区 function: 调用）
; ------------------------------------------------------------
ShowTrayMenu(*) {
    global popupMenuOpen
    MouseGetPos(&mx, &my)
    popupMenuOpen := true
    try A_TrayMenu.Show(mx, my)
    finally popupMenuOpen := false
}

CloseWindowUnderMouse(*) {
    hwnd := WindowUnderMouse()
    if (!hwnd || hwnd = DllCall("GetDesktopWindow", "Ptr")) {
        QuickTip("没有找到可关闭的窗口")
        return
    }
    if IsSystemShellClass(GetClassOf(hwnd)) {
        QuickTip("不能关闭桌面/任务栏")
        return
    }
    try WinClose("ahk_id " hwnd)
}

CopySelectedText(*) {
    Send("^c")
}

CutSelectedText(*) {
    Send("^x")
}

PasteText(*) {
    Send("^v")
}

ToggleDesktop(*) {
    Send("#d")
}

OpenTaskManager(*) {
    try Run("taskmgr.exe")
}

EmptyRecycleBin(*) {
    DllCall("Shell32\SHEmptyRecycleBin", "Ptr", 0, "Ptr", 0, "UInt", 1)
    QuickTip("回收站已清空")
}

OpenScreenshotsFolder(*) {
    OpenScreensFolder()
}
