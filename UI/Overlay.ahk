; ============================================================
; UI/Overlay.ahk — 应用内通知条
;
; 为什么不用系统 Toast：本机常见 ToastEnabled=0，TrayTip 完全不可见。
; 实现要点：
;   1. 通知窗口只创建一次并复用，避免频繁新建/销毁窗口
;   2. 不使用 ToolTip 兜底，避免覆盖用户或其它程序的 ToolTip
;   3. 支持 success / error / alert 三种配色，alert 用于定时任务提示
; ============================================================

ToastTitleCtl := ""
ToastTextCtl := ""
ToastCloseCtl := ""
ToastKind := ""
ToastHovering := false

; 强提示窗口/控件/计数：必须在这里先赋初值，否则全局未赋值读取会抛错
StrongAlertGui := ""
StrongAlertTitleCtl := ""
StrongAlertTextCtl := ""
StrongAlertCount := 0

; 通知窗口样式：不抢焦点；默认点击穿透（不挡下面窗口的操作）。
; 绝不加 WS_EX_LAYERED —— 加了又没 SetLayeredWindowAttributes，窗口 alpha
; 默认 0，整个通知条会完全不可见。
ApplyToastWindowStyles(hwnd) {
    SetToastClickable(hwnd, false)
}

; 控制通知条是否接收鼠标：只有鼠标悬停时才"变成可点"，好让右上角的叉能用，
; 其余时间保持穿透，避免挡住右下角本来就有的按钮。
SetToastClickable(hwnd, clickable) {
    global ToastHovering

    if !hwnd
        return
    ToastHovering := clickable

    longFunc := A_PtrSize = 8 ? "user32\GetWindowLongPtr" : "user32\GetWindowLong"
    setFunc := A_PtrSize = 8 ? "user32\SetWindowLongPtr" : "user32\SetWindowLong"
    exStyle := DllCall(longFunc, "Ptr", hwnd, "Int", -20, "Ptr")
    exStyle |= 0x08000000        ; WS_EX_NOACTIVATE：弹出/点击都不抢焦点
    exStyle &= ~0x80000          ; 去掉 WS_EX_LAYERED（否则全透明看不见）
    if clickable
        exStyle &= ~0x20         ; 去掉 WS_EX_TRANSPARENT：可以点叉
    else
        exStyle |= 0x20          ; 保持穿透
    DllCall(setFunc, "Ptr", hwnd, "Int", -20, "Ptr", exStyle)
}

EnsureToastGui() {
    global AppToastGui, ToastTitleCtl, ToastTextCtl, ToastCloseCtl

    if IsObject(AppToastGui) {
        try {
            if WinExist("ahk_id " AppToastGui.Hwnd)
                return AppToastGui
        } catch {
        }
    }

    g := Gui("+AlwaysOnTop -Caption +ToolWindow", "TRunnerNotify")
    g.MarginX := 0, g.MarginY := 0
    g.BackColor := "2B2B2B"
    g.SetFont("s11 bold", "微软雅黑")
    ToastTitleCtl := g.Add("Text", "x14 y10 w290 cWhite", "")
    g.SetFont("s10", "微软雅黑")
    ToastTextCtl := g.Add("Text", "x14 y40 w320 r2 cWhite", "")

    ; 右上角关闭叉：默认隐藏，鼠标移上来才出现。
    ; +0x100 是 SS_NOTIFY，静态文本不加它不会发 Click 通知。
    g.SetFont("s12 bold", "Segoe UI")
    ToastCloseCtl := g.Add("Text", "x332 y4 w20 h20 Center cFFD9D9 +0x100", "✕")
    ToastCloseCtl.Visible := false
    ToastCloseCtl.OnEvent("Click", (*) => HideAppToastGui())

    AppToastGui := g
    try ApplyToastWindowStyles(g.Hwnd)
    return g
}

; kind: "info" | "ok" | "error" | "alert"
ShowAppNotify(title, text, kind := "info", ms := 2800) {
    global ToastKind, ToastCloseCtl

    ; 系统托盘气泡：用户明确要求"托盘图标气泡里也要有消息"
    try TrayTip(text, title, "Iconi")

    g := EnsureToastGui()
    if !IsObject(g)
        return

    ToastKind := kind
    LogInfo("UI", "toast_show kind=" kind " ms=" ms " title=" Log.Clean(title))
    ToastTitleCtl.Value := TruncateToastTitle(title)
    ToastTextCtl.Value := text
    try ToastCloseCtl.Visible := false

    switch kind {
        case "error": g.BackColor := "8B1E1E"
        case "ok": g.BackColor := "1F6F4A"
        case "alert": g.BackColor := "8A5A00"
        default: g.BackColor := "2B2B2B"
    }

    ; 高度随正文行数走：固定 136 高会把三行以上的内容裁掉（文字上下被吃）
    lines := ToastTextLines(text)
    bodyH := lines * 18
    w := 360
    h := 40 + bodyH + 14
    try ToastTextCtl.Move(14, 40, 320, bodyH)
    sx := A_ScreenWidth - w - 16
    sy := A_ScreenHeight - h - 56
    g.Show("x" sx " y" sy " w" w " h" h " NoActivate")
    ; 再确认一次样式：新建和复用的窗口都保证不是 layered 透明窗
    try ApplyToastWindowStyles(g.Hwnd)

    ; 悬停检测：只在通知条显示期间跑，120ms 一次，隐藏后立刻停
    TimerManager.Every("ToastHover", ToastHoverTick, 120)
    TimerManager.After("ToastHide", HideAppToastGui, Max(800, ms))
}

; 标题过长会挤到右上角的叉，超过宽度就截断加省略号
TruncateToastTitle(title) {
    t := String(title)
    if (StrLen(t) <= 16)
        return t
    return SubStr(t, 1, 15) "…"
}

; 估算正文行数（w320、10pt，一个汉字约 14px，半角约 7px）。
; 只用于决定通知条高度，宁可多算一行也不让文字被裁。
ToastTextLines(text) {
    parts := StrSplit(String(text), "`n")
    cap := 44                       ; 每行可容纳的半角宽度
    total := 0
    for p in parts {
        wsum := 0
        for ch in StrSplit(p) {
            wsum += (Ord(ch) > 255 ? 2 : 1)
        }
        total += Max(1, Ceil(wsum / cap))
    }
    return Max(1, Min(total, 8))
}

; 鼠标进入通知条 → 变可点 + 显示叉；离开 → 恢复穿透 + 隐藏叉
ToastHoverTick(*) {
    global AppToastGui, ToastCloseCtl, ToastHovering

    if !IsObject(AppToastGui)
        return
    try {
        if !WinExist("ahk_id " AppToastGui.Hwnd) {
            TimerManager.Stop("ToastHover")
            return
        }
    }

    wx := 0, wy := 0, ww := 0, wh := 0
    try AppToastGui.GetPos(&wx, &wy, &ww, &wh)
    MouseGetPos(&mx, &my)
    inside := (mx >= wx && mx <= wx + ww && my >= wy && my <= wy + wh)

    if (inside = ToastHovering)
        return

    try SetToastClickable(AppToastGui.Hwnd, inside)
    try ToastCloseCtl.Visible := inside
}

HideAppToastGui(*) {
    global AppToastGui, ToastCloseCtl, ToastHovering

    TimerManager.Stop("ToastHover")
    ToastHovering := false
    try ToastCloseCtl.Visible := false
    if IsObject(AppToastGui) {
        try ApplyToastWindowStyles(AppToastGui.Hwnd)
        try AppToastGui.Hide()
    }
    LogDebug("UI", "toast_hide")
}

; 需要用户决策/真错误时才用的对话框：带上 owner，保证永远压在程序窗口之上，
; 不会出现"点一下界面就跑到后面去"的情况。
OwnedMsgBox(ownerGui, text, title, opts := "Icon!") {
    hwnd := 0
    if IsObject(ownerGui)
        try hwnd := ownerGui.Hwnd
    if hwnd {
        try return MsgBox(text, title, opts " Owner" hwnd)
        catch {
        }
    }
    return MsgBox(text, title, opts)
}

; 定时任务专用：更醒目、停留更久，可选提示音
ShowAlertNotification(text, beep := true) {
    ShowAppNotify("定时任务  " FormatTime(, "HH:mm:ss"), text, "alert", 9000)
    if beep
        try SoundBeep(880, 180)
}

; ------------------------------------------------------------
; 强提示：中央大卡片，常驻直到点「知道了」；期间每 20 秒重响一次
; （最多 repeatTimes 次），5 分钟后自动关闭，避免一直挡屏幕。
; 用于「定时任务」在强提示开关打开时取代右下角小通知条。
; 注意：不能套 Toast 的样式（那里有 WS_EX_TRANSPARENT，按钮点不到）。
; ------------------------------------------------------------
StrongAlertMaxRepeat := 3

ShowStrongAlert(title, text, repeatTimes := 3) {
    global StrongAlertGui, StrongAlertTitleCtl, StrongAlertTextCtl, StrongAlertCount
    global StrongAlertMaxRepeat

    HideStrongAlert()

    StrongAlertMaxRepeat := repeatTimes
    LogInfo("UI", "strong_alert_show repeat=" repeatTimes " title=" Log.Clean(title))

    g := Gui("+AlwaysOnTop -Caption +ToolWindow", "TRunnerStrongAlert")
    g.MarginX := 0, g.MarginY := 0
    g.BackColor := "7A3E00"

    g.SetFont("s13 bold", "微软雅黑")
    StrongAlertTitleCtl := g.Add("Text", "x24 y20 w552 cWhite", title)
    g.SetFont("s12", "微软雅黑")
    StrongAlertTextCtl := g.Add("Text", "x24 y52 w552 h96 cWhite", text)

    btn := g.Add("Button", "x24 y158 w552 h34", "知道了，关闭提示")
    btn.OnEvent("Click", (*) => HideStrongAlert())

    StrongAlertGui := g
    StrongAlertCount := 0

    g.Show("x" (A_ScreenWidth - 600) // 2 " y" Round(A_ScreenHeight * 0.22) " w600 h210 NoActivate")
    try ApplyStrongWindowStyles(g.Hwnd)

    try TrayTip(text, title, "Iconi")
    try {
        SoundBeep(880, 160)
        Sleep 120
        SoundBeep(880, 160)
    }

    ; 防忽略：每 20 秒把它重新提到最前并再响一次（不抢输入焦点）
    if (StrongAlertMaxRepeat > 0)
        TimerManager.After("StrongAlertRepeat", StrongAlertRepeat, 20000)
    ; 兜底：5 分钟后自动关闭
    TimerManager.After("StrongAlertAutoClose", HideStrongAlert, 300000)
}

; 强提示窗口样式：不抢焦点，但可点击（绝不加 WS_EX_TRANSPARENT / LAYERED）
ApplyStrongWindowStyles(hwnd) {
    if !hwnd
        return
    longFunc := A_PtrSize = 8 ? "user32\GetWindowLongPtr" : "user32\GetWindowLong"
    setFunc := A_PtrSize = 8 ? "user32\SetWindowLongPtr" : "user32\SetWindowLong"
    exStyle := DllCall(longFunc, "Ptr", hwnd, "Int", -20, "Ptr")
    exStyle |= 0x08000000      ; WS_EX_NOACTIVATE
    exStyle &= ~0x80000        ; 去掉 WS_EX_LAYERED（否则默认全透明）
    exStyle &= ~0x20           ; 去掉 WS_EX_TRANSPARENT（否则按钮点不到）
    DllCall(setFunc, "Ptr", hwnd, "Int", -20, "Ptr", exStyle)
}

StrongAlertRepeat(*) {
    global StrongAlertGui, StrongAlertCount, StrongAlertTextCtl, StrongAlertMaxRepeat

    if !IsObject(StrongAlertGui)
        return
    try {
        if !WinExist("ahk_id " StrongAlertGui.Hwnd)
            return
    }

    StrongAlertCount += 1
    if (StrongAlertCount > StrongAlertMaxRepeat)
        return

    try {
        WinSetAlwaysOnTop(1, "ahk_id " StrongAlertGui.Hwnd)
        SoundBeep(990, 140)
    }
    try TrayTip(StrongAlertTextCtl.Value, "定时任务（再次提醒）", "Iconi")

    if (StrongAlertCount < StrongAlertMaxRepeat)
        TimerManager.After("StrongAlertRepeat", StrongAlertRepeat, 20000)
}

HideStrongAlert(*) {
    global StrongAlertGui

    TimerManager.Stop("StrongAlertRepeat")
    TimerManager.Stop("StrongAlertAutoClose")
    if IsObject(StrongAlertGui) {
        try StrongAlertGui.Destroy()
        LogDebug("UI", "strong_alert_hide")
    }
    StrongAlertGui := ""
}

; ------------------------------------------------------------
; 界面内轻提示：显示在指定窗口正中，几秒后自动消失
;
; 用途：代替"请先选中一行""已切换状态"这类不痛不痒的 MsgBox。
; MsgBox 有两个毛病：会抢焦点，且被置顶窗口压住就看不见。
; 真正的错误/需要用户决策的提示仍用 MsgBox。
; ------------------------------------------------------------
InlineToastGui := ""

ShowInlineToast(ownerGui, text, ms := 2400) {
    global InlineToastGui

    HideInlineToast()

    g := Gui("+AlwaysOnTop -Caption +ToolWindow", "TRunnerInlineToast")
    g.BackColor := "2B2B2B"
    g.MarginX := 22, g.MarginY := 14
    g.SetFont("s10", "微软雅黑")
    g.Add("Text", "cWhite", text)

    g.Show("AutoSize Hide")
    g.GetPos(&gx, &gy, &w, &h)   ; 实际宽高由内容撑开

    if IsObject(ownerGui) {
        try {
            ownerGui.GetPos(&ox, &oy, &ow, &oh)
            x := ox + (ow - w) // 2
            y := oy + (oh - h) // 2
        }
    } else {
        x := (A_ScreenWidth - w) // 2
        y := Round(A_ScreenHeight * 0.35)
    }
    if (x < 0)
        x := 0
    if (y < 0)
        y := 0

    g.Show("x" x " y" y " NoActivate")
    try ApplyToastWindowStyles(g.Hwnd)
    ApplyToastRoundedCorner(g.Hwnd)

    InlineToastGui := g
    TimerManager.After("InlineToastHide", HideInlineToast, ms)
}

; 轻提示圆角：Win11 走 DWM 小圆角（半径约 8px，柔和但不过分），
; Win10 等旧系统 DwmSetWindowAttribute 不认识该属性，退回 GDI 圆角区域
ApplyToastRoundedCorner(hwnd) {
    if !hwnd
        return
    try {
        if (DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd,
            "UInt", 33, "Int*", 2, "UInt", 4) = 0)   ; DWMWA_WINDOW_CORNER_PREFERENCE = DWMWCP_ROUNDSMALL
            return
    }
    try {
        rect := Buffer(16, 0)
        DllCall("GetWindowRect", "Ptr", hwnd, "Ptr", rect)
        w := NumGet(rect, 8, "Int") - NumGet(rect, 0, "Int")
        h := NumGet(rect, 12, "Int") - NumGet(rect, 4, "Int")
        rgn := DllCall("gdi32\CreateRoundRectRgn", "Int", 0, "Int", 0,
            "Int", w + 1, "Int", h + 1, "Int", 8, "Int", 8, "Ptr")
        if (rgn)
            DllCall("SetWindowRgn", "Ptr", hwnd, "Ptr", rgn, "Int", true)
    }
}

HideInlineToast(*) {
    global InlineToastGui
    TimerManager.Stop("InlineToastHide")
    if IsObject(InlineToastGui)
        try InlineToastGui.Destroy()
    InlineToastGui := ""
}

; 轻量鼠标旁提示（统一替代散落的 ToolTip + SetTimer 组合）
QuickTip(text, ms := 1800) {
    if (Trim(String(text)) = "")
        return
    ToolTip(text)
    TimerManager.After("QuickTipClear", ClearQuickTip, ms)
}

ClearQuickTip(*) {
    ToolTip()
}
