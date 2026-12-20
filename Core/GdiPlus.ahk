; ============================================================
; Core/GdiPlus.ahk — GDI+ 生命周期、绘制辅助、分层窗口
; V0.28 变更：
;   1. 把 V0.27 散落在 Globals.ahk 里的 Gp* 绘制函数与文字资源缓存合并到这里
;      （原先存在两套完全重复的文字资源缓存）
;   2. UpdateLayeredWindowEx 增加空位图保护
;   3. PNG 编码器 CLSID 只保留一份正确实现（V0.27 有两份，其中一份偏移错误）
; ============================================================

class GdiPlusManager {
    static Token := 0
    static Initialized := false

    static Ensure() {
        if GdiPlusManager.Initialized
            return true
        ; GdiplusStartupInput: UINT32 GdiplusVersion + 4 字节对齐 + 3 个指针
        ; x64 = 32 字节，x86 = 16 字节。缓冲必须给够，否则 GDI+ 会读到栈上的垃圾数据而启动失败。
        si := Buffer(A_PtrSize = 8 ? 32 : 16, 0)
        NumPut("UInt", 1, si, 0)                                  ; GdiplusVersion = 1
        token := 0
        result := DllCall("gdiplus\GdiplusStartup", "Ptr*", &token, "Ptr", si, "Ptr", 0, "UInt")
        if (result != 0 || !token)
            return false
        GdiPlusManager.Token := token
        GdiPlusManager.Initialized := true
        return true
    }

    static Stop() {
        if !GdiPlusManager.Initialized
            return
        token := GdiPlusManager.Token
        if token
            DllCall("gdiplus\GdiplusShutdown", "Ptr", token)
        GdiPlusManager.Token := 0
        GdiPlusManager.Initialized := false
    }
}

; GDI+ 初始化入口（保留 V0.27 名称，配置/功能代码仍在调用）
InitGDIPlus() {
    return GdiPlusManager.Ensure()
}

; ------------------------------------------------------------
; 颜色与数学
; ------------------------------------------------------------
RGBToARGB(rgb, alpha := 255) {
    return (alpha << 24) | (rgb & 0xFFFFFF)
}

ATan2(y, x) {
    if (x > 0)
        return ATan(y / x)
    if (x < 0) {
        if (y >= 0)
            return ATan(y / x) + 3.141592653589793
        else
            return ATan(y / x) - 3.141592653589793
    }
    if (y > 0)
        return 1.5707963267948966
    if (y < 0)
        return -1.5707963267948966
    return 0
}

; ------------------------------------------------------------
; 位图与 Graphics
; ------------------------------------------------------------
; 创建 32 位 ARGB 位图与 Graphics，返回 [gpBitmap, gpGraphics]
CreateGpBitmapAndGraphics(width, height) {
    if (width < 1 || height < 1)
        return [0, 0]
    gpBitmap := 0
    DllCall("gdiplus\GdipCreateBitmapFromScan0", "Int", width, "Int", height, "Int", 0,
        "Int", 0x26200A, "Ptr", 0, "Ptr*", &gpBitmap)
    gpGraphics := 0
    if !gpBitmap
        return [0, 0]
    DllCall("gdiplus\GdipGetImageGraphicsContext", "Ptr", gpBitmap, "Ptr*", &gpGraphics)
    if gpGraphics {
        DllCall("gdiplus\GdipSetSmoothingMode", "Ptr", gpGraphics, "Int", 4)      ; AntiAlias
        DllCall("gdiplus\GdipSetTextRenderingHint", "Ptr", gpGraphics, "Int", 4)   ; ClearTypeGridFit
        DllCall("gdiplus\GdipSetInterpolationMode", "Ptr", gpGraphics, "Int", 7)   ; HighQualityBicubic
        DllCall("gdiplus\GdipSetPixelOffsetMode", "Ptr", gpGraphics, "Int", 2)
        DllCall("gdiplus\GdipSetCompositingQuality", "Ptr", gpGraphics, "Int", 2)
    }
    return [gpBitmap, gpGraphics]
}

; 释放 [gpBitmap, gpGraphics]
DisposeGpBitmapGraphics(info) {
    if !IsObject(info)
        return
    if (info.Length >= 2 && info[2])
        try DllCall("gdiplus\GdipDeleteGraphics", "Ptr", info[2])
    if (info.Length >= 1 && info[1])
        try DllCall("gdiplus\GdipDisposeImage", "Ptr", info[1])
}

GpBitmapToHBITMAP(gpBitmap) {
    if !gpBitmap
        return 0
    hBitmap := 0
    DllCall("gdiplus\GdipCreateHBITMAPFromBitmap", "Ptr", gpBitmap, "Ptr*", &hBitmap, "UInt", 0)
    return hBitmap
}

; ------------------------------------------------------------
; 基本图形绘制
; ------------------------------------------------------------
GpCreatePen(argbColor, width) {
    pen := 0
    DllCall("gdiplus\GdipCreatePen1", "UInt", argbColor, "Float", width, "Int", 0, "Ptr*", &pen)
    return pen
}

GpDrawEllipse(gfx, argbColor, width, x1, y1, x2, y2) {
    pen := GpCreatePen(argbColor, width)
    if !pen
        return
    DllCall("gdiplus\GdipDrawEllipse", "Ptr", gfx, "Ptr", pen,
        "Float", x1, "Float", y1, "Float", x2 - x1, "Float", y2 - y1)
    DllCall("gdiplus\GdipDeletePen", "Ptr", pen)
}

GpDrawLine(gfx, argbColor, width, x1, y1, x2, y2) {
    pen := GpCreatePen(argbColor, width)
    if !pen
        return
    DllCall("gdiplus\GdipDrawLine", "Ptr", gfx, "Ptr", pen,
        "Float", x1, "Float", y1, "Float", x2, "Float", y2)
    DllCall("gdiplus\GdipDeletePen", "Ptr", pen)
}

GpFillCircle(gfx, argbColor, cx, cy, radius) {
    brush := 0
    DllCall("gdiplus\GdipCreateSolidFill", "UInt", argbColor, "Ptr*", &brush)
    if !brush
        return
    DllCall("gdiplus\GdipFillEllipse", "Ptr", gfx, "Ptr", brush,
        "Float", cx - radius, "Float", cy - radius,
        "Float", radius * 2, "Float", radius * 2)
    DllCall("gdiplus\GdipDeleteBrush", "Ptr", brush)
}

; 扇形（弧度，0 = 右，顺时针）
GpFillSector(gfx, argbColor, cx, cy, rInner, rOuter, startAngle, sweepAngle) {
    path := 0
    DllCall("gdiplus\GdipCreatePath", "Int", 0, "Ptr*", &path)
    if !path
        return
    degStart := startAngle * 180 / 3.141592653589793
    degSweep := sweepAngle * 180 / 3.141592653589793
    DllCall("gdiplus\GdipAddPathArc", "Ptr", path,
        "Float", cx - rOuter, "Float", cy - rOuter,
        "Float", rOuter * 2, "Float", rOuter * 2,
        "Float", degStart, "Float", degSweep)
    endAngle := startAngle + sweepAngle
    DllCall("gdiplus\GdipAddPathLine", "Ptr", path,
        "Float", cx + rOuter * Cos(endAngle), "Float", cy + rOuter * Sin(endAngle),
        "Float", cx + rInner * Cos(endAngle), "Float", cy + rInner * Sin(endAngle))
    DllCall("gdiplus\GdipAddPathArc", "Ptr", path,
        "Float", cx - rInner, "Float", cy - rInner,
        "Float", rInner * 2, "Float", rInner * 2,
        "Float", degStart + degSweep, "Float", -degSweep)
    DllCall("gdiplus\GdipClosePathFigure", "Ptr", path)
    brush := 0
    DllCall("gdiplus\GdipCreateSolidFill", "UInt", argbColor, "Ptr*", &brush)
    if brush {
        DllCall("gdiplus\GdipFillPath", "Ptr", gfx, "Ptr", brush, "Ptr", path)
        DllCall("gdiplus\GdipDeleteBrush", "Ptr", brush)
    }
    DllCall("gdiplus\GdipDeletePath", "Ptr", path)
}

; 圆角矩形（填充 + 可选 1px 边框）。argbFill/argbBorder 都是 0xAARRGGBB
GpFillRoundRect(gfx, argbFill, x, y, w, h, radius, argbBorder := 0) {
    if (w < 1 || h < 1)
        return
    r := Min(radius, Min(w, h) / 2)
    d := r * 2
    path := 0
    DllCall("gdiplus\GdipCreatePath", "Int", 0, "Ptr*", &path)
    if !path
        return
    DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", x, "Float", y, "Float", d, "Float", d, "Float", 180, "Float", 90)
    DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", x + w - d, "Float", y, "Float", d, "Float", d, "Float", 270, "Float", 90)
    DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", x + w - d, "Float", y + h - d, "Float", d, "Float", d, "Float", 0, "Float", 90)
    DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", x, "Float", y + h - d, "Float", d, "Float", d, "Float", 90, "Float", 90)
    DllCall("gdiplus\GdipClosePathFigure", "Ptr", path)
    brush := 0
    DllCall("gdiplus\GdipCreateSolidFill", "UInt", argbFill, "Ptr*", &brush)
    if brush {
        DllCall("gdiplus\GdipFillPath", "Ptr", gfx, "Ptr", brush, "Ptr", path)
        DllCall("gdiplus\GdipDeleteBrush", "Ptr", brush)
    }
    if (argbBorder) {
        pen := GpCreatePen(argbBorder, 1)
        if pen {
            DllCall("gdiplus\GdipDrawPath", "Ptr", gfx, "Ptr", pen, "Ptr", path)
            DllCall("gdiplus\GdipDeletePen", "Ptr", pen)
        }
    }
    DllCall("gdiplus\GdipDeletePath", "Ptr", path)
}

; ------------------------------------------------------------
; 文本渲染资源（整次重绘只创建一次）
; 返回 [family, font, brush, format]
; ------------------------------------------------------------
GpCreateTextResources(fontSize, fontWeight, argbColor, fontName := "微软雅黑") {
    family := 0
    font := 0
    brush := 0
    format := 0
    DllCall("gdiplus\GdipCreateFontFamilyFromName", "WStr", fontName, "Ptr", 0, "Ptr*", &family)
    if !family
        DllCall("gdiplus\GdipCreateFontFamilyFromName", "WStr", "Arial", "Ptr", 0, "Ptr*", &family)
    if !family
        return [0, 0, 0, 0]

    fontStyle := (fontWeight >= 700) ? 1 : 0
    DllCall("gdiplus\GdipCreateFont", "Ptr", family, "Float", fontSize, "Int", fontStyle,
        "Int", 2, "Ptr*", &font)
    if !font {
        DllCall("gdiplus\GdipDeleteFontFamily", "Ptr", family)
        return [0, 0, 0, 0]
    }
    DllCall("gdiplus\GdipCreateSolidFill", "UInt", argbColor, "Ptr*", &brush)
    if !brush {
        DllCall("gdiplus\GdipDeleteFont", "Ptr", font)
        DllCall("gdiplus\GdipDeleteFontFamily", "Ptr", family)
        return [0, 0, 0, 0]
    }
    DllCall("gdiplus\GdipCreateStringFormat", "Int", 0, "Int", 0, "Ptr*", &format)
    if !format {
        DllCall("gdiplus\GdipDeleteBrush", "Ptr", brush)
        DllCall("gdiplus\GdipDeleteFont", "Ptr", font)
        DllCall("gdiplus\GdipDeleteFontFamily", "Ptr", family)
        return [0, 0, 0, 0]
    }
    DllCall("gdiplus\GdipSetStringFormatAlign", "Ptr", format, "Int", 1)      ; Center
    DllCall("gdiplus\GdipSetStringFormatLineAlign", "Ptr", format, "Int", 1)  ; Center
    DllCall("gdiplus\GdipSetStringFormatTrimming", "Ptr", format, "Int", 1)   ; EllipsisChar
    ; 只加 NoClip(0x4000)：允许按框宽自动折行（多行名不再被压成一行后裁掉），
    ; 同时禁止"裁掉溢出行"导致笔画缺失。行数由调用方测量后决定框高。
    try DllCall("gdiplus\GdipSetStringFormatFlags", "Ptr", format, "Int", 0x4000)
    return [family, font, brush, format]
}

; 量出单行文字的像素宽度（用于判断字号是否放得下）
GpMeasureTextWidth(gfx, text, res) {
    if !IsObject(res) || !res[2] || !res[4]
        return 0

    layout := Buffer(16, 0)
    NumPut("Float", 0, "Float", 0, "Float", 4000, "Float", 4000, layout)
    bounds := Buffer(16, 0)
    cpFitted := 0, linesFilled := 0
    DllCall("gdiplus\GdipMeasureString", "Ptr", gfx, "WStr", text, "Int", -1,
        "Ptr", res[2], "Ptr", layout, "Ptr", res[4], "Ptr", bounds,
        "Int*", &cpFitted, "Int*", &linesFilled)
    return NumGet(bounds, 8, "Float")
}

; 在给定宽度内测量折行后的整块尺寸，返回 [宽, 高]。
; 宽度给 availW，高度给一个足够大的值，GDI+ 会按宽度自动折行。
GpMeasureTextBlock(gfx, text, res, availW) {
    out := [0, 0]
    if !IsObject(res) || !res[2] || !res[4]
        return out

    layout := Buffer(16, 0)
    NumPut("Float", 0, "Float", 0, "Float", Max(8, availW), "Float", 4000, layout)
    bounds := Buffer(16, 0)
    cpFitted := 0, linesFilled := 0
    DllCall("gdiplus\GdipMeasureString", "Ptr", gfx, "WStr", text, "Int", -1,
        "Ptr", res[2], "Ptr", layout, "Ptr", res[4], "Ptr", bounds,
        "Int*", &cpFitted, "Int*", &linesFilled)
    out[1] := NumGet(bounds, 0, "Float")
    out[2] := NumGet(bounds, 8, "Float")
    return out
}

GpDeleteTextResources(res) {
    if !IsObject(res)
        return
    if (res[2])
        try DllCall("gdiplus\GdipDeleteFont", "Ptr", res[2])
    if (res[1])
        try DllCall("gdiplus\GdipDeleteFontFamily", "Ptr", res[1])
    if (res[3])
        try DllCall("gdiplus\GdipDeleteBrush", "Ptr", res[3])
    if (res[4])
        try DllCall("gdiplus\GdipDeleteStringFormat", "Ptr", res[4])
}

; 在 (cx, cy) 居中的文本框内绘制文本。
; boxW / boxH 由调用方按扇区几何计算，保证长名称不会被硬编码的 120 像素裁掉。
GpDrawTextInBox(gfx, text, res, cx, cy, boxW, boxH) {
    if !IsObject(res) || !res[2] || !res[3] || !res[4]
        return
    rectF := Buffer(16, 0)
    NumPut("Float", cx - boxW / 2, "Float", cy - boxH / 2, "Float", boxW, "Float", boxH, rectF)
    DllCall("gdiplus\GdipDrawString", "Ptr", gfx, "WStr", text, "Int", -1,
        "Ptr", res[2], "Ptr", rectF, "Ptr", res[4], "Ptr", res[3])
}

; ------------------------------------------------------------
; 分层窗口位图提交
; destX/destY = -1 表示保持窗口当前位置
; ------------------------------------------------------------
UpdateLayeredWindowEx(hwnd, hBmp, width, height, alpha := 255, usePerPixelAlpha := true, destX := -1, destY := -1) {
    if !hwnd || !hBmp || width < 1 || height < 1
        return false

    hdcScreen := DllCall("GetDC", "Ptr", 0, "Ptr")
    hdcMem := DllCall("CreateCompatibleDC", "Ptr", hdcScreen, "Ptr")
    hOldBmp := DllCall("SelectObject", "Ptr", hdcMem, "Ptr", hBmp)

    bf := Buffer(4, 0)
    NumPut("UChar", 0, bf, 0)                                  ; AC_SRC_OVER
    NumPut("UChar", 0, bf, 1)
    NumPut("UChar", alpha, bf, 2)
    NumPut("UChar", usePerPixelAlpha ? 1 : 0, bf, 3)           ; AC_SRC_ALPHA

    size := Buffer(8, 0)
    NumPut("Int", width, size, 0)
    NumPut("Int", height, size, 4)

    ptSrc := Buffer(8, 0)

    ptDst := Buffer(8, 0)
    if (destX = -1 || destY = -1) {
        rect := Buffer(16, 0)
        DllCall("GetWindowRect", "Ptr", hwnd, "Ptr", rect)
        NumPut("Int", NumGet(rect, 0, "Int"), ptDst, 0)
        NumPut("Int", NumGet(rect, 4, "Int"), ptDst, 4)
    } else {
        NumPut("Int", destX, ptDst, 0)
        NumPut("Int", destY, ptDst, 4)
    }

    ok := DllCall("UpdateLayeredWindow", "Ptr", hwnd, "Ptr", hdcScreen,
        "Ptr", ptDst, "Ptr", size, "Ptr", hdcMem, "Ptr", ptSrc,
        "UInt", 0, "Ptr", bf, "UInt", 2)

    DllCall("SelectObject", "Ptr", hdcMem, "Ptr", hOldBmp)
    DllCall("DeleteDC", "Ptr", hdcMem)
    DllCall("ReleaseDC", "Ptr", 0, "Ptr", hdcScreen)
    return ok
}

; ------------------------------------------------------------
; PNG 编码器 CLSID（ImageCodecInfo 在 x86/x64 均为 104 字节）
; 返回值：Buffer(16) 或 0
; ------------------------------------------------------------
GpGetPngEncoderClsid() {
    static cached := 0
    if cached
        return cached

    num := 0, size := 0
    DllCall("gdiplus\GdipGetImageEncodersSize", "UInt*", &num, "UInt*", &size)
    if (num = 0 || size = 0)
        return 0

    buf := Buffer(size, 0)
    DllCall("gdiplus\GdipGetImageEncoders", "UInt", num, "UInt", size, "Ptr", buf)

    ; CLSID(16) + FormatID(16) + 5 个指针 + 4 个 DWORD(16) + 2 个指针
    stride := 16 + 16 + (A_PtrSize * 5) + 16 + (A_PtrSize * 2)
    loop num {
        offset := (A_Index - 1) * stride
        if (offset + stride > size)
            break
        mimePtr := NumGet(buf, offset + 16 + 16 + A_PtrSize * 4, "Ptr")
        if !mimePtr
            continue
        if (StrGet(mimePtr, "UTF-16") = "image/png") {
            clsid := Buffer(16, 0)
            DllCall("RtlMoveMemory", "Ptr", clsid, "Ptr", buf.Ptr + offset, "UPtr", 16)
            cached := clsid
            return cached
        }
    }
    ; 兜底：PNG 编码器固定 CLSID {557CF406-1A04-11D3-9A73-0000F81EF32E}
    clsid := Buffer(16, 0)
    NumPut("UInt", 0x557CF406, "UShort", 0x1A04, "UShort", 0x11D3, clsid, 0)
    NumPut("UChar", 0x9A, "UChar", 0x73, "UChar", 0x00, "UChar", 0x00,
        "UChar", 0xF8, "UChar", 0x1E, "UChar", 0xF3, "UChar", 0x2E, clsid, 8)
    cached := clsid
    return cached
}

; ============================================================
; 颜色：规范化 / COLORREF 互转 / 系统取色对话框
;
; 这里最容易出错的地方：Windows 的 COLORREF 是 0x00BBGGRR（蓝在高位、
; 红在低位），而配置文件里写的是 RRGGBB。直接把 COLORREF 当 RRGGBB
; 用，就会出现"选的是红色、显示出来是蓝色"。
; ============================================================

; "F0F0F0" / "0xF0F0F0" / "#F0F0F0" → "F0F0F0"；非法返回 ""
NormalizeHexColor(value) {
    s := Trim(String(value))
    if (s = "")
        return ""
    if (SubStr(s, 1, 2) = "0x" || SubStr(s, 1, 2) = "0X")
        s := Trim(SubStr(s, 3))
    if (SubStr(s, 1, 1) = "#")
        s := SubStr(s, 2)
    if (StrLen(s) != 6 || !RegExMatch(s, "^[0-9A-Fa-f]{6}$"))
        return ""
    return StrUpper(s)
}

; "RRGGBB" → COLORREF（0x00BBGGRR）
HexToColorRef(hex) {
    hex := NormalizeHexColor(hex)
    if (hex = "")
        return 0
    r := Integer("0x" SubStr(hex, 1, 2))
    g := Integer("0x" SubStr(hex, 3, 2))
    b := Integer("0x" SubStr(hex, 5, 2))
    return (b << 16) | (g << 8) | r
}

; COLORREF（0x00BBGGRR）→ "RRGGBB"
ColorRefToHex(ref) {
    r := ref & 0xFF
    g := (ref >> 8) & 0xFF
    b := (ref >> 16) & 0xFF
    return Format("{:02X}{:02X}{:02X}", r, g, b)
}

; 弹出系统取色对话框（默认展开自定义颜色面板）。
; 返回 "RRGGBB"；用户取消返回 ""。
PickColorHex(ownerHwnd, initialHex) {
    static custColors := 0

    if !IsObject(custColors) {
        custColors := Buffer(64, 0)
        ; 预置一列常用色（COLORREF 顺序），避免第一次打开全是白色
        preset := [0xFFFFFF, 0x000000, 0xF0F0F0, 0xFFFFFF, 0xE8E8E8, 0xD0D0D0,
            0xFF9933, 0x3399FF, 0xA3A68A, 0x1E1E8B, 0x4A6F1F, 0x003E7A,
            0xFFFFFF, 0xFFFFFF, 0xFFFFFF, 0xFFFFFF]
        for i, c in preset
            NumPut("UInt", c, custColors, (i - 1) * 4)
    }

    hex := NormalizeHexColor(initialHex)
    if (hex = "")
        hex := "FFFFFF"

    ptr64 := (A_PtrSize = 8)
    cc := Buffer(ptr64 ? 72 : 36, 0)
    NumPut("UInt", cc.Size, cc, 0)
    NumPut("Ptr", ownerHwnd, cc, ptr64 ? 8 : 4)
    NumPut("UInt", HexToColorRef(hex), cc, ptr64 ? 24 : 12)
    NumPut("Ptr", custColors.Ptr, cc, ptr64 ? 32 : 16)
    ; CC_RGBINIT(0x1) | CC_FULLOPEN(0x2) | CC_ANYCOLOR(0x100)
    NumPut("UInt", 0x103, cc, ptr64 ? 40 : 20)

    ok := DllCall("comdlg32\ChooseColorW", "Ptr", cc, "Int")
    if !ok
        return ""
    return ColorRefToHex(NumGet(cc, ptr64 ? 24 : 12, "UInt"))
}
