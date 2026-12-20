; ============================================================
; Features/Screen/Capture.ahk — 区域截图 / 窗口截图
;
; V0.28 修正：
;   1. PNG 编码器 CLSID 统一使用 GdiPlus.ahk 中唯一正确实现
;      （V0.27 的 SaveHBitmapAsPng 用 76/48 偏移，x64 上取不到 PNG 编码器，
;       只能靠兜底 CLSID；另一份实现用 104/64 才是对的）
;   2. 扩展名与实际格式统一为 .png（V0.27 文件写成 .bmp 实际却是 PNG）
;   3. 截图目录统一到 <脚本目录>\TRunner\Screens
;   4. 截完不再自动弹资源管理器（打断操作），改为通知 + 菜单里"打开截图目录"
; ============================================================

CaptureRegionGui := ""
CaptureStartX := 0, CaptureStartY := 0
CaptureDragging := false

ShowScreenshotMenu(*) {
    m := Menu()
    m.Add("区域截图", CaptureScreenRegion)
    m.Add("当前窗口截图", CaptureActiveWindow)
    m.Add()
    m.Add("打开截图目录", OpenScreensFolder)
    m.Show()
}

OpenScreensFolder(*) {
    dir := TRShotsDir()
    try Run('explorer "' dir '"')
}

; ------------------------------------------------------------
; 区域截图
; ------------------------------------------------------------
CaptureScreenRegion(*) {
    global CaptureRegionGui

    if EnsureSingletonGui(&CaptureRegionGui)
        return

    g := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x20")
    g.BackColor := "000000"
    WinSetTransparent(60, g)
    g.Show("x0 y0 w" A_ScreenWidth " h" A_ScreenHeight)
    CaptureRegionGui := g

    ; 动态注册热键，退出前务必全部关闭
    Hotkey("$*LButton", CaptureRegionDown, "On")
    Hotkey("$*LButton Up", CaptureRegionUp, "On")
    Hotkey("$*Escape", CaptureRegionCancel, "On")

    TrayTip("区域截图", "按住左键拖拽选择区域，ESC 取消", "Iconi")
    FeatureManager.SetState("Screenshot", "running")
}

CaptureRegionDown(*) {
    global CaptureStartX, CaptureStartY, CaptureDragging
    MouseGetPos(&x, &y)
    CaptureStartX := x
    CaptureStartY := y
    CaptureDragging := true
}

CaptureRegionUp(*) {
    global CaptureDragging
    if !CaptureDragging
        return
    CaptureDragging := false
    MouseGetPos(&x, &y)
    EndCaptureRegion(x, y)
}

EndCaptureRegion(x, y) {
    global CaptureStartX, CaptureStartY, CaptureRegionGui, CaptureDragging

    CaptureDragging := false
    StopCaptureHotkeys()

    if IsObject(CaptureRegionGui) {
        try CaptureRegionGui.Destroy()
        CaptureRegionGui := ""
    }

    x1 := Min(CaptureStartX, x)
    y1 := Min(CaptureStartY, y)
    w := Abs(x - CaptureStartX)
    h := Abs(y - CaptureStartY)
    if (w < 5 || h < 5)
        return

    SaveRegionToFile(x1, y1, w, h)
    FeatureManager.SetState("Screenshot", "loaded")
}

CaptureRegionCancel(*) {
    global CaptureRegionGui, CaptureDragging

    CaptureDragging := false
    StopCaptureHotkeys()
    if IsObject(CaptureRegionGui) {
        try CaptureRegionGui.Destroy()
        CaptureRegionGui := ""
    }
    FeatureManager.SetState("Screenshot", "loaded")
}

StopCaptureHotkeys() {
    try Hotkey("$*LButton", "Off")
    try Hotkey("$*LButton Up", "Off")
    try Hotkey("$*Escape", "Off")
}

CaptureActiveWindow(*) {
    hwnd := 0
    try hwnd := WinGetID("A")
    if !hwnd
        return
    try {
        WinGetPos(&x, &y, &w, &h, "ahk_id " hwnd)
        if (w > 0 && h > 0)
            SaveRegionToFile(x, y, w, h)
    }
}

; ------------------------------------------------------------
; 保存为 PNG
; ------------------------------------------------------------
SaveRegionToFile(x, y, w, h) {
    try {
        folder := TRShotsDir()
        file := folder "\Shot_" FormatTime(A_Now, "yyyyMMdd_HHmmss") ".png"

        hdc := DllCall("GetDC", "Ptr", 0, "Ptr")
        mdc := DllCall("CreateCompatibleDC", "Ptr", hdc, "Ptr")
        hbm := DllCall("CreateCompatibleBitmap", "Ptr", hdc, "Int", w, "Int", h, "Ptr")
        old := DllCall("SelectObject", "Ptr", mdc, "Ptr", hbm, "Ptr")
        DllCall("BitBlt", "Ptr", mdc, "Int", 0, "Int", 0, "Int", w, "Int", h,
            "Ptr", hdc, "Int", x, "Int", y, "UInt", 0x00CC0020)
        DllCall("SelectObject", "Ptr", mdc, "Ptr", old)
        DllCall("DeleteDC", "Ptr", mdc)
        DllCall("ReleaseDC", "Ptr", 0, "Ptr", hdc)

        ok := SaveHBitmapAsPng(hbm, file)
        DllCall("DeleteObject", "Ptr", hbm)

        if (ok && FileExist(file))
            ShowAppNotify("截图已保存", file, "ok", 3200)
        else
            ShowAppNotify("截图失败", "无法写入文件：" file, "error", 4000)
    } catch as e {
        ShowAppNotify("截图失败", e.Message, "error", 4000)
    }
}

SaveHBitmapAsPng(hbm, file) {
    if !hbm || !InitGDIPlus()
        return false

    gpBitmap := 0
    DllCall("gdiplus\GdipCreateBitmapFromHBITMAP", "Ptr", hbm, "Ptr", 0, "Ptr*", &gpBitmap)
    if !gpBitmap
        return false

    clsid := GpGetPngEncoderClsid()
    if !clsid {
        DllCall("gdiplus\GdipDisposeImage", "Ptr", gpBitmap)
        return false
    }

    status := DllCall("gdiplus\GdipSaveImageToFile", "Ptr", gpBitmap, "WStr", file,
        "Ptr", clsid, "Ptr", 0)
    DllCall("gdiplus\GdipDisposeImage", "Ptr", gpBitmap)
    return (status = 0)
}

ShutdownScreenshotFeature(*) {
    global CaptureRegionGui, CaptureDragging

    StopCaptureHotkeys()
    CaptureDragging := false
    if IsObject(CaptureRegionGui)
        try CaptureRegionGui.Destroy()
    CaptureRegionGui := ""
    FeatureManager.SetState("Screenshot", "unloaded")
}

; ------------------------------------------------------------
; 兼容旧名（V0.27 的这两组函数散落在 HiddenWindows.ahk 与 WinMgrMedia.ahk 里，
; 配置中可能还引用着，保留同名入口）
; ------------------------------------------------------------
GetPngEncoderClsid() {
    return GpGetPngEncoderClsid()
}

CaptureScreen(*) {
    SaveRegionToFile(0, 0, A_ScreenWidth, A_ScreenHeight)
}

CaptureScreenToFile(filePath := "") {
    if (Trim(filePath) = "")
        filePath := TRShotsDir() "\Screen_" FormatTime(A_Now, "yyyyMMdd_HHmmss") ".png"

    hdc := DllCall("GetDC", "Ptr", 0, "Ptr")
    mdc := DllCall("CreateCompatibleDC", "Ptr", hdc, "Ptr")
    hbm := DllCall("CreateCompatibleBitmap", "Ptr", hdc, "Int", A_ScreenWidth, "Int", A_ScreenHeight, "Ptr")
    old := DllCall("SelectObject", "Ptr", mdc, "Ptr", hbm, "Ptr")
    DllCall("BitBlt", "Ptr", mdc, "Int", 0, "Int", 0, "Int", A_ScreenWidth, "Int", A_ScreenHeight,
        "Ptr", hdc, "Int", 0, "Int", 0, "UInt", 0x00CC0020)
    DllCall("SelectObject", "Ptr", mdc, "Ptr", old)
    DllCall("DeleteDC", "Ptr", mdc)
    DllCall("ReleaseDC", "Ptr", 0, "Ptr", hdc)

    ok := SaveHBitmapAsPng(hbm, filePath)
    DllCall("DeleteObject", "Ptr", hbm)
    return ok
}
