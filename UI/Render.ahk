; ============================================================
; UI/Render.ahk — 圆形菜单渲染（四层分层窗口）
;
; 四层：静态层（背景/圆环/分割线） → 内容层（文字/图标）
;       → 辅助线层 → 高亮层
;
; 关键优化（降低资源占用）：
;   1. 辅助线不再每帧重建整张 W×H（约 1 MB）位图，
;      只创建"线段包围盒"大小的位图（通常 40×40 左右，约 6 KB），
;      并加入 3 像素位移阈值，静止时完全不重绘。
;   2. 不使用全局 WM_NCHITTEST 消息钩子拦截系统鼠标命中测试；
;      四层窗口均设置 WS_EX_TRANSPARENT + 逐像素 Alpha，透明区域可直接点击穿透。
;   3. 图标使用 IconManager 的 GpImage 缓存，省去每次重绘
;      GdipCreateBitmapFromHICON / Dispose 的成对分配。
;   4. 文字框宽度按扇区弦长计算，不再硬编码 120 像素。
;   5. 取消区为居中圆形（半径 = escapeRadius），不会画到圆外。
; ============================================================

; ------------------------------------------------------------
; 布局计算
; ------------------------------------------------------------
RecalculateMenuLayout() {
    global W, H, CX, CY, R, R3
    global TotalSectors, RingCount, SectorsPerRing, RingRadiusArray, SectorOffset
    global App_WindowSize, App_OuterRadius, App_EscapeRadius

    W := App_WindowSize
    H := App_WindowSize
    CX := W // 2
    CY := H // 2
    R := App_OuterRadius
    ; 圆心小圆 = 取消半径（escapeRadius），小圆以内即取消区。
    ; 最小 10 像素（避免设成 0 后圆心没有缓冲），最大不超过外径的 55%
    ; （否则内环会被挤成负厚度）。
    R3 := Min(Max(10, App_EscapeRadius), Round(R * 0.55))

    if (TotalSectors <= 0)
        return false

    if (TotalSectors <= 8) {
        RingCount := 1
    } else if (TotalSectors <= 16) {
        RingCount := 2
    } else {
        RingCount := 3
    }

    SectorsPerRing := []
    RingRadiusArray := []

    if (RingCount = 1) {
        SectorsPerRing.Push(TotalSectors)
        RingRadiusArray.Push({ inner: R3, outer: R })
    } else if (RingCount = 2) {
        rMid := Round(R * 0.60)
        outerCount := Ceil(TotalSectors / 2)
        innerCount := TotalSectors - outerCount
        SectorsPerRing.Push(innerCount)
        SectorsPerRing.Push(outerCount)
        RingRadiusArray.Push({ inner: R3, outer: rMid })
        RingRadiusArray.Push({ inner: rMid, outer: R })
    } else {
        rMidIn := Round(R * 0.45)
        rOuterIn := Round(R * 0.75)
        outerCount := Min(8, TotalSectors - 2)
        midCount := Ceil((TotalSectors - outerCount) / 2)
        innerCount := TotalSectors - outerCount - midCount
        SectorsPerRing.Push(innerCount)
        SectorsPerRing.Push(midCount)
        SectorsPerRing.Push(outerCount)
        RingRadiusArray.Push({ inner: R3, outer: rMidIn })
        RingRadiusArray.Push({ inner: rMidIn, outer: rOuterIn })
        RingRadiusArray.Push({ inner: rOuterIn, outer: R })
    }

    SectorOffset := []
    offset := 1
    for _, count in SectorsPerRing {
        SectorOffset.Push(offset)
        offset += count
    }
    return true
}

GetLayoutSignature() {
    global App_WindowSize, App_OuterRadius, App_EscapeRadius, TotalSectors
    ; 取消半径会改变环的内边界（R3），必须计入签名，否则改大后布局不重算
    return App_WindowSize "|" App_OuterRadius "|" App_EscapeRadius "|" TotalSectors
}

GetStaticVisualSignature() {
    global App_WindowSize, App_OuterRadius, App_PenColor, App_PenWidth, App_BgColor
    global App_EscapeRadius, App_Background, App_BackgroundAlpha
    return App_WindowSize "|" App_OuterRadius "|" App_PenColor "|" App_PenWidth "|"
        . App_BgColor "|" App_EscapeRadius "|" App_Background "|" App_BackgroundAlpha
}

GetContentVisualSignature() {
    global ActionConfig, ShowSectorIcon
    global App_TextColor, App_FontSize, App_FontWeight, App_IconSize

    sig := App_TextColor "|" App_FontSize "|" App_FontWeight "|" ShowSectorIcon "|" App_IconSize "|"

    keys := []
    for key in ActionConfig
        keys.Push(key)
    for _, key in SortKeysNumeric(keys) {
        cfg := ActionConfig[key]
        sig .= key "=" (cfg.Has("Name") ? cfg["Name"] : "") "|" (cfg.Has("Icon") ? cfg["Icon"] : "") ";"
    }
    return sig
}

; 数字键排序（键数量很少，插入排序足够）
SortKeysNumeric(keys) {
    out := []
    for _, v in keys
        out.Push(v)
    loop Max(0, out.Length - 1) {
        i := A_Index + 1
        j := i - 1
        cur := out[i]
        while (j >= 1 && Integer(out[j]) > Integer(cur)) {
            out[j + 1] := out[j]
            j--
        }
        out[j + 1] := cur
    }
    return out
}

; ------------------------------------------------------------
; 静态层绘制
; ------------------------------------------------------------
DrawStaticGraphics(gfx, penArgb) {
    global CX, CY, R, R3, RingCount, SectorsPerRing, RingRadiusArray
    global App_PenWidth

    ; 圆心小圆：就是取消区边界（半径 = 取消半径）。
    ; 小圆以内判定为取消，所以不再额外画"取消圆"，少一条灰线更干净。
    GpDrawEllipse(gfx, penArgb, App_PenWidth, CX - R3, CY - R3, CX + R3, CY + R3)

    ; 圆环 + 分割线
    for ringIdx, ring in RingRadiusArray {
        rInner := ring.inner
        rOuter := ring.outer
        sectorCount := SectorsPerRing[ringIdx]
        GpDrawEllipse(gfx, penArgb, App_PenWidth, CX - rOuter, CY - rOuter, CX + rOuter, CY + rOuter)
        if (ringIdx < RingCount)
            GpDrawEllipse(gfx, penArgb, App_PenWidth, CX - rInner, CY - rInner, CX + rInner, CY + rInner)
        if (sectorCount <= 0)
            continue
        angleStep := 6.283185307179586 / sectorCount
        startAngle := GetClockStartAngle(sectorCount)
        loop sectorCount {
            angle := startAngle + (A_Index - 1) * angleStep
            GpDrawLine(gfx, penArgb, App_PenWidth,
                Round(CX + rInner * Cos(angle)), Round(CY + rInner * Sin(angle)),
                Round(CX + rOuter * Cos(angle)), Round(CY + rOuter * Sin(angle)))
        }
    }
}

; ------------------------------------------------------------
; 内容层绘制：文字 + 图标
;
; 早期实现把图标固定画在扇区中心上方 24px、文字中心放在中心下方 6px，
; 偏移方向不随扇区角度旋转，内环和上下方扇区里图标容易压住文字。
; 当前改为「沿半径方向分层」：
;   图标靠圆心一侧，文字靠外侧，中间留 4~5px 空隙；
;   图标尺寸随环宽自适应，环窄时自动缩小甚至不画图标，保证文字完整。
; ------------------------------------------------------------
; 按字号缓存文字资源：扇区多、字号不同时避免反复创建/销毁
GetSectorTextRes(cache, size, weight, argb) {
    if cache.Has(size)
        return cache[size]
    r := GpCreateTextResources(size, weight, argb)
    cache[size] := r
    return r
}

GetFontLineHeight(gfx, res, fallbackSize) {
    h := 0
    if IsObject(res) && res[2]
        try DllCall("gdiplus\GdipGetFontHeight", "Ptr", res[2], "Ptr", gfx, "Float*", &h)
    return (h > 1) ? Round(h) : Round(fallbackSize * 1.8)
}

; 把一段文字按"行数均分"切成多行。
; 为什么要自己切：GDI+ 自动折行是贪心算法，最后一行常常只剩一个字
; （"切换窗口置/顶"）。这里按字数平均分，除不尽的字补给前面几行，
; 例如 7 字 3 行 → 3/2/2，5 字 2 行 → 3/2，不会出现孤字。
; 含空格的（英文/短语）优先按空格断。
SplitLabelBalanced(label, parts) {
    if (parts <= 1)
        return label

    text := String(label)

    ; 有空格的先按词断
    words := StrSplit(text, " ")
    if (words.Length >= parts) {
        total := words.Length
        base := Floor(total / parts), extra := Mod(total, parts)
        out := "", idx := 1
        loop parts {
            take := base + (A_Index <= extra ? 1 : 0)
            seg := ""
            loop take {
                if (idx > total)
                    break
                seg .= (seg = "" ? "" : " ") words[idx]
                idx += 1
            }
            out .= seg (A_Index < parts ? "`n" : "")
        }
        return out
    }

    ; 中文（或其它无空格串）：按字数均分
    chars := StrSplit(text)
    n := chars.Length
    if (n <= parts)
        return text

    base := Floor(n / parts), extra := Mod(n, parts)
    out := "", idx := 1
    loop parts {
        take := base + (A_Index <= extra ? 1 : 0)
        seg := ""
        loop take {
            if (idx > n)
                break
            seg .= chars[idx]
            idx += 1
        }
        out .= seg (A_Index < parts ? "`n" : "")
    }
    return out
}

; 图标大小档位 → 像素上限。
; 「中」沿用 22px 上限，保持默认观感不变；
; 「大」只是把上限抬到 28，环宽不够时仍会被 Min() 压回去，不会压字。
SectorIconPixelCap(sizeName) {
    switch sizeName {
        case "small": return 16
        case "large": return 28
        default: return 22
    }
}

DrawContentGraphics(gfx, textArgb) {
    global CX, CY, SectorsPerRing, RingRadiusArray, SectorOffset
    global ActionConfig, ShowSectorIcon, App_FontSize, App_FontWeight, App_IconSize

    cache := Map()
    iconCap := SectorIconPixelCap(App_IconSize)

    for ringIdx, ring in RingRadiusArray {
        sectorCount := SectorsPerRing[ringIdx]
        if (sectorCount <= 0)
            continue

        ringOffset := SectorOffset[ringIdx]
        ringWidth := ring.outer - ring.inner

        ; 图标基准尺寸：取"档位上限"和"环宽的 28%"中较小者，
        ; 后面每个扇区还会按扣掉文字后的剩余径向空间再收紧
        wantIcon := Round(Min(iconCap, Max(0, ringWidth * 0.28)))
        if (wantIcon < 12)
            wantIcon := 0

        angleStep := 6.283185307179586 / sectorCount
        startAngle := GetClockStartAngle(sectorCount)

        ; 环内可用径向长度：内圈留 2px、外圈留 8px，
        ; 外圈留白是为了字形（含上下 bearing）不被圆边线切掉
        innerPad := 2
        outerPad := 8
        iconGap := 3
        minSize := 9
        availRad := (ring.outer - outerPad) - (ring.inner + innerPad)

        ; 文字可用宽度：按"贴到外圈留白处"的半径算弦长，再用 0.98 收缩
        chord := 2 * (ring.outer - outerPad - 10) * Sin(3.141592653589793 / sectorCount)
        availW := Min(200, Max(36, Round(chord * 0.98)))

        loop sectorCount {
            sec := String(ringOffset + A_Index - 1)
            midAngle := startAngle + (A_Index - 0.5) * angleStep

            cfg := ActionConfig.Has(sec) ? ActionConfig[sec] : ""
            if !IsObject(cfg)
                continue

            label := cfg.Has("Name") ? String(cfg["Name"]) : sec
            hasIconCfg := (wantIcon > 0) && ShowSectorIcon && cfg.Has("Icon") && cfg["Icon"] != ""

            ux := Cos(midAngle)
            uy := Sin(midAngle)

            size := App_FontSize
            drawText := label
            lines := 1
            boxW := 0
            boxH := 0
            pH := 0
            textR := 0
            iconR := 0
            iconSz := 0

            ; ---- 排一个扇区：字号优先用设置值 ----
            ; 放不下依次尝试：折行 → 缩字号（下限 9）→ 缩小图标 → 去掉图标。
            ; 每一步都用几何验收（见下），不再只按"宽度够不够"拍脑袋。
            loop {
                res := GetSectorTextRes(cache, size, App_FontWeight, textArgb)
                lineH := GetFontLineHeight(gfx, res, size)

                ; 行数上限按"可用径向 / 行高"算，比原来的 ringWidth-6 更准
                maxLines := Max(1, Floor(availRad / lineH))

                ; 必须用"不折行的整串宽度"判断，不能拿 GDI+ 折行后的
                ; bounds.Width（那永远 ≤ 框宽，会误判成一行放得下，
                ; 结果框高只给一行、第二行被垂直裁掉）
                totalW := GpMeasureTextWidth(gfx, label, res)
                if (totalW <= availW + 1) {
                    drawText := label
                } else {
                    need := Min(maxLines, Max(2, Ceil(totalW / availW)))
                    cand := SplitLabelBalanced(label, need)
                    over := false
                    for ln in StrSplit(cand, "`n") {
                        if (GpMeasureTextWidth(gfx, ln, res) > availW + 1)
                            over := true
                    }
                    if (over && size > minSize) {
                        size -= 1
                        continue
                    }
                    drawText := cand
                }

                ; 实际框尺寸：宽度取最长一行，而不是把整个可用宽度当框宽。
                ; 框宽虚胖会让"角点越界"的判定失真（字明明没到边却被判超界）。
                boxW := 0
                for ln in StrSplit(drawText, "`n")
                    boxW := Max(boxW, GpMeasureTextWidth(gfx, ln, res))
                lines := StrSplit(drawText, "`n").Length
                boxH := lines * lineH + 2

                ; 文字框在"扇区中线方向"上的径向半投影。
                ; 斜扇区里文字是水平排的，它在径向上的实际占位是
                ; hw*|cosθ| + hh*|sinθ|，远大于 boxH/2。
                ; 斜扇区需按文字框在径向上的真实投影排图标，不能直接用 boxH/2。
                hw := boxW / 2
                hh := boxH / 2
                pH := hw * Abs(ux) + hh * Abs(uy)

                ; 图标能分到的径向空间 = 总可用 - 文字占位 - 间隙
                iconSz := 0
                if hasIconCfg {
                    room := availRad - 2 * pH - iconGap
                    iconSz := Min(wantIcon, Floor(room))
                    ; 下限 10：再小就只剩一团像素，不如让位给文字
                    if (iconSz < 10)
                        iconSz := 0
                }

                ; 文字外边界不越过外圈留白
                maxTR := ring.outer - outerPad - pH
                if (maxTR < ring.inner + innerPad + pH) {
                    ; 径向根本塞不下：优先缩字号
                    if (size > minSize) {
                        size -= 1
                        continue
                    }
                    maxTR := ring.inner + innerPad + pH
                }

                if (iconSz > 0) {
                    ; 图标 + 文字作为一组，在环内径向上居中，视觉上不偏内也不偏外。
                    ; 组太高（斜扇区＋大字号）时整体往内推，先保外圈不被切。
                    grp := iconSz + iconGap + 2 * pH
                    startR := ring.inner + innerPad + Max(0, (availRad - grp) / 2)
                    iconR := startR + iconSz / 2
                    textR := startR + iconSz + iconGap + pH
                    if (textR > maxTR) {
                        shift := textR - maxTR
                        iconR := Max(ring.inner + innerPad + iconSz / 2, iconR - shift)
                        textR := maxTR
                    }
                } else {
                    ; 没有图标：文字在整个环内居中，但不超过外圈留白
                    textR := Min(maxTR, ring.inner + innerPad + availRad / 2)
                }

                ; 角点验收：矩形四角都要落在圆内（再留 4px 视觉余量）。
                ; 只检查中线上的两端是不够的——被圆边切掉的往往正是角。
                maxCorner := 0
                for sx in [-1, 1] {
                    for sy in [-1, 1] {
                        px := textR * ux + sx * hw
                        py := textR * uy + sy * hh
                        maxCorner := Max(maxCorner, Sqrt(px * px + py * py))
                    }
                }
                if (maxCorner > ring.outer - 4) {
                    if (size > minSize) {
                        size -= 1
                        continue
                    }
                    ; 已到最小字号：能缩图标就缩，再不行彻底不要图标
                    if (iconSz > 0) {
                        iconSz := 0
                        textR := Min(maxTR, ring.inner + innerPad + availRad / 2)
                        continue
                    }
                }
                break
            }

            hasIcon := (iconSz > 0)

            if (hasIcon) {
                iconCx := Round(CX + iconR * ux)
                iconCy := Round(CY + iconR * uy)
                gpIcon := IconManager.GetGpImage(cfg["Icon"])
                if gpIcon
                    DllCall("gdiplus\GdipDrawImageRectI", "Ptr", gfx, "Ptr", gpIcon,
                        "Int", iconCx - iconSz // 2, "Int", iconCy - iconSz // 2,
                        "Int", iconSz, "Int", iconSz)
            }

            tx := Round(CX + textR * ux)
            ty := Round(CY + textR * uy)
            ; 框宽给 +2 的呼吸量，避免最右一列像素被 GDI+ 的 side bearing 抹掉
            GpDrawTextInBox(gfx, drawText, res, tx, ty, Round(boxW) + 2, boxH)

            ; 诊断（--demo N dump）：把每个扇区的排版参数写进 layout.log
            if (A_Args.Length >= 3 && String(A_Args[3]) = "dump")
                try FileAppend("扇区" sec " 名=" label " size=" size " availW=" availW
                    . " lines=" lines " boxH=" Round(boxH) " 折行后=" StrReplace(drawText, "`n", "/")
                    . " 图标=" iconSz " 文字半径=" Round(textR) " 径向占用=" Round(2 * pH) "`n",
                    TRStatePath("layout.log"), "UTF-8")
        }
    }

    for _, r in cache
        GpDeleteTextResources(r)
}

; ------------------------------------------------------------
; 位图构建
; ------------------------------------------------------------
RebuildStaticBitmap() {
    global hBmpBase, W, H, CX, CY, R
    global App_Background, App_BackgroundAlpha, App_BgColor, App_PenColor

    if (hBmpBase) {
        try DllCall("DeleteObject", "Ptr", hBmpBase)
        hBmpBase := 0
    }
    info := CreateGpBitmapAndGraphics(W, H)
    if !info[1]
        return false

    bgAlpha := (App_Background = "comfortable") ? App_BackgroundAlpha
        : (App_Background = "transparent") ? 1 : 255
    if bgAlpha > 0
        GpFillCircle(info[2], RGBToARGB(App_BgColor, bgAlpha), CX, CY, R)
    DrawStaticGraphics(info[2], RGBToARGB(App_PenColor, 255))

    hBmpBase := GpBitmapToHBITMAP(info[1])
    DisposeGpBitmapGraphics(info)
    return (hBmpBase != 0)
}

RebuildContentBitmap() {
    global hBmpContent, W, H, App_TextColor

    if (hBmpContent) {
        try DllCall("DeleteObject", "Ptr", hBmpContent)
        hBmpContent := 0
    }
    info := CreateGpBitmapAndGraphics(W, H)
    if !info[1]
        return false

    DrawContentGraphics(info[2], RGBToARGB(App_TextColor, 255))
    hBmpContent := GpBitmapToHBITMAP(info[1])
    DisposeGpBitmapGraphics(info)
    return (hBmpContent != 0)
}

RebuildHighlightBitmap() {
    global hBmpHighlight, HighlightedSector, W, H, CX, CY
    global App_HighlightColor, App_HighlightAlpha
    global SectorsPerRing, RingRadiusArray, SectorOffset
    global HighlightBmpCache, HighlightCacheSig

    hBmpHighlight := 0
    if (HighlightedSector = "" || HighlightedSector = "0")
        return false

    ; 缓存签名：布局/配色任一变化即整体失效（扇区位图依赖这些量）
    sig := W "x" H "@" CX "," CY "|" App_HighlightColor "|" App_HighlightAlpha
    for ringIdx, ring in RingRadiusArray
        sig .= "|" ring.inner "-" ring.outer "-" SectorsPerRing[ringIdx] "-" SectorOffset[ringIdx]
    if (sig != HighlightCacheSig) {
        for _, hb in HighlightBmpCache
            try DllCall("DeleteObject", "Ptr", hb)
        HighlightBmpCache := Map()
        HighlightCacheSig := sig
    }

    sectorNum := Integer(HighlightedSector)
    targetRing := -1
    targetIdx := -1
    for ringIdx, _ in RingRadiusArray {
        offset := SectorOffset[ringIdx]
        count := SectorsPerRing[ringIdx]
        if (sectorNum >= offset && sectorNum < offset + count) {
            targetRing := ringIdx
            targetIdx := sectorNum - offset
            break
        }
    }
    if (targetRing < 0)
        return false

    ; 懒加载缓存：同一扇区只在首次进入时渲染一次，之后直接复用句柄
    if HighlightBmpCache.Has(sectorNum) {
        hBmpHighlight := HighlightBmpCache[sectorNum]
        return (hBmpHighlight != 0)
    }

    ring := RingRadiusArray[targetRing]
    sectorCount := SectorsPerRing[targetRing]
    angleStep := 6.283185307179586 / sectorCount
    startAngle := GetClockStartAngle(sectorCount) + targetIdx * angleStep

    info := CreateGpBitmapAndGraphics(W, H)
    if !info[1]
        return false
    GpFillSector(info[2], RGBToARGB(App_HighlightColor, App_HighlightAlpha),
        CX, CY, ring.inner, ring.outer, startAngle, angleStep)
    hb := GpBitmapToHBITMAP(info[1])
    DisposeGpBitmapGraphics(info)
    if (hb = 0)
        return false
    HighlightBmpCache[sectorNum] := hb
    hBmpHighlight := hb
    return true
}

; ------------------------------------------------------------
; 分层窗口
; ------------------------------------------------------------
CreateLayeredGui() {
    g := Gui("-Caption +ToolWindow")
    ApplyLayeredClickThroughStyles(g.Hwnd)
    return g
}

ApplyLayeredClickThroughStyles(hwnd) {
    if !hwnd
        return
    longFunc := A_PtrSize = 8 ? "user32\GetWindowLongPtr" : "user32\GetWindowLong"
    setFunc := A_PtrSize = 8 ? "user32\SetWindowLongPtr" : "user32\SetWindowLong"
    exStyle := DllCall(longFunc, "Ptr", hwnd, "Int", -20, "Ptr")
    exStyle |= 0x80000       ; WS_EX_LAYERED
    exStyle |= 0x08000000    ; WS_EX_NOACTIVATE
    exStyle |= 0x20          ; WS_EX_TRANSPARENT
    DllCall(setFunc, "Ptr", hwnd, "Int", -20, "Ptr", exStyle)
}

SetLayeredWindowsTopmost(enable := true) {
    global MyGui, ContentGui, GuideGui, HighlightGui
    insertAfter := enable ? -1 : -2
    for _, g in [MyGui, ContentGui, GuideGui, HighlightGui] {
        if IsObject(g)
            try DllCall("SetWindowPos", "Ptr", g.Hwnd, "Ptr", insertAfter,
                "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x0013)
    }
}

SetLayeredWindowPosition(x, y, showLayers := false) {
    global MyGui, ContentGui, GuideGui, HighlightGui, W, H

    if !IsObject(MyGui) {
        LogWarn("RENDER", "layers_position_skip reason=no_menugui show=" (showLayers ? 1 : 0))
        return
    }

    t0 := A_TickCount
    if showLayers {
        MyGui.Show("x" x " y" y " w" W " h" H " NoActivate")
        if IsObject(ContentGui)
            ContentGui.Show("x" x " y" y " w" W " h" H " NoActivate")
        ; 辅助线层不在这里 Show：GuideGui 里还残留上一次拖动的分层表面（位置/尺寸都是旧的），
        ; 先 Show 会让它在圆菜单左上角闪一帧旧辅助线；等 RebuildGuideBitmap 用
        ; UpdateLayeredWindow 更新好新位图与位置后再显示。
        if IsObject(GuideGui)
            try GuideGui.Hide()
        ; 高亮层的可见性完全交给 UpdateHighlightLayer 管理，先隐藏防残留
        if IsObject(HighlightGui)
            HighlightGui.Show("x" x " y" y " NoActivate Hide")
        SetLayeredWindowsTopmost(true)
    } else {
        if IsObject(MyGui)
            MyGui.Hide()
        if IsObject(ContentGui)
            ContentGui.Hide()
        if IsObject(GuideGui)
            GuideGui.Hide()
        if IsObject(HighlightGui)
            HighlightGui.Hide()
        SetLayeredWindowsTopmost(false)
    }

    ; Show 之后重新确保点击穿透，避免样式丢失挡住系统点击
    for _, g in [MyGui, ContentGui, GuideGui, HighlightGui] {
        if IsObject(g)
            ApplyLayeredClickThroughStyles(g.Hwnd)
    }

    el := A_TickCount - t0
    if showLayers {
        LogInfo("RENDER", "layers_show pos=" x "," y " size=" W "x" H " elapsed=" el "ms")
        if (el > 150)
            LogWarn("PERF", "slow_layers_show elapsed=" el "ms state=[" TRStateStr() "]")
    } else {
        LogDebug("RENDER", "layers_hide elapsed=" el "ms")
    }
}

ApplyMenuBitmaps() {
    global MyGui, ContentGui, HighlightGui, hBmpBase, hBmpContent, hBmpHighlight, W, H

    if !IsObject(MyGui)
        return false
    if (hBmpBase && W > 0 && H > 0)
        UpdateLayeredWindowEx(MyGui.Hwnd, hBmpBase, W, H, 255, true)
    if (IsObject(ContentGui) && hBmpContent)
        UpdateLayeredWindowEx(ContentGui.Hwnd, hBmpContent, W, H, 255, true)
    if (IsObject(HighlightGui) && hBmpHighlight)
        UpdateLayeredWindowEx(HighlightGui.Hwnd, hBmpHighlight, W, H, 255, true)
    return true
}

UpdateHighlightLayer() {
    global HighlightGui, hBmpHighlight, HighlightedSector, W, H

    if !IsObject(HighlightGui)
        return
    if (HighlightedSector = "") {
        ; 位图归缓存所有，这里只解除引用，不做 DeleteObject
        hBmpHighlight := 0
        try HighlightGui.Hide()
        return
    }
    t0 := A_TickCount
    if !RebuildHighlightBitmap()
        return
    UpdateLayeredWindowEx(HighlightGui.Hwnd, hBmpHighlight, W, H, 255, true)
    HighlightGui.Show("NA")
    ; 高亮层保持在内容层之上
    try DllCall("SetWindowPos", "Ptr", HighlightGui.Hwnd, "Ptr", -1,
        "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x0013)
    el := A_TickCount - t0
    if (el > 120)
        LogWarn("PERF", "slow_highlight_layer elapsed=" el "ms sector=" HighlightedSector
            . " state=[" TRStateStr() "]")
}

ResetHighlightState() {
    global HighlightedSector, hBmpHighlight, HighlightGui
    global HighlightBmpCache, HighlightCacheSig
    HighlightedSector := ""
    hBmpHighlight := 0
    ; 菜单会话结束，缓存位图统一释放（下次打开菜单重新懒加载）
    for _, hb in HighlightBmpCache
        try DllCall("DeleteObject", "Ptr", hb)
    HighlightBmpCache := Map()
    HighlightCacheSig := ""
    if IsObject(HighlightGui)
        try HighlightGui.Hide()
}

; ------------------------------------------------------------
; 辅助线：只绘制线段包围盒，避免每帧分配整屏位图
; dx / dy = 鼠标相对圆心（右键按下点）的偏移
; ------------------------------------------------------------
RebuildGuideBitmap(dx, dy) {
    global GuideGui, hBmpGuide
    global W, H, CX, CY
    global App_GuideColor, App_GuideAlpha, App_GuideWidth, App_GuideCenterRadius
    global startMouseX, startMouseY, LastGuideX, LastGuideY

    if !IsObject(GuideGui)
        return false

    ; 位移过小不重绘：拖动过程中的大部分帧都会被这里挡掉
    if (Abs(dx - LastGuideX) < 3 && Abs(dy - LastGuideY) < 3 && hBmpGuide)
        return true
    LastGuideX := dx
    LastGuideY := dy

    endX := CX + dx
    endY := CY + dy

    pad := App_GuideWidth + App_GuideCenterRadius + 2
    left := Max(0, Min(CX, endX) - pad)
    top := Max(0, Min(CY, endY) - pad)
    right := Min(W, Max(CX, endX) + pad)
    bottom := Min(H, Max(CY, endY) + pad)
    bw := right - left
    bh := bottom - top
    if (bw < 1 || bh < 1)
        return false

    tBuild := A_TickCount
    if hBmpGuide {
        try DllCall("DeleteObject", "Ptr", hBmpGuide)
        hBmpGuide := 0
    }

    info := CreateGpBitmapAndGraphics(bw, bh)
    if !info[1]
        return false

    lx := CX - left
    ly := CY - top
    GpDrawLine(info[2], RGBToARGB(App_GuideColor, App_GuideAlpha), App_GuideWidth,
        lx, ly, lx + dx, ly + dy)
    GpFillCircle(info[2], RGBToARGB(App_GuideColor, 210), lx, ly, App_GuideCenterRadius)

    hBmpGuide := GpBitmapToHBITMAP(info[1])
    DisposeGpBitmapGraphics(info)
    if !hBmpGuide
        return false

    UpdateLayeredWindowEx(GuideGui.Hwnd, hBmpGuide, bw, bh, 255, true,
        startMouseX - CX + left, startMouseY - CY + top)
    GuideGui.Show("NA")
    el := A_TickCount - tBuild
    if (el > 80)
        LogWarn("PERF", "slow_guide_layer elapsed=" el "ms bmp=" bw "x" bh " offset=" dx "," dy
            . " state=[" TRStateStr() "]")
    return true
}

HideGuideLine() {
    global GuideGui, hBmpGuide, LastGuideX, LastGuideY
    if IsObject(GuideGui)
        try GuideGui.Hide()
    if hBmpGuide {
        try DllCall("DeleteObject", "Ptr", hBmpGuide)
        hBmpGuide := 0
    }
    LastGuideX := -9999
    LastGuideY := -9999
}

; ------------------------------------------------------------
; 核心刷新：按签名决定重建哪一层
; ------------------------------------------------------------
RefreshMenuVisuals(forceStatic := false, forceContent := false) {
    global MenuVisualReady, StaticVisualSignature, ContentVisualSignature, LayoutSignature
    global MyGui, ContentGui, GuideGui, HighlightGui, W, H, isMenuVisible
    global hBmpBase, hBmpContent, TotalSectors

    t0 := A_TickCount
    if !InitGDIPlus() {
        LogError("RENDER", "visuals_refresh_failed reason=gdiplus_init")
        return false
    }

    layoutSig := GetLayoutSignature()
    staticSig := GetStaticVisualSignature()
    contentSig := GetContentVisualSignature()

    needLayout := (!MenuVisualReady || layoutSig != LayoutSignature)
    if needLayout {
        if !RecalculateMenuLayout() {
            LogError("RENDER", "visuals_refresh_failed reason=layout sectors=" TotalSectors)
            return false
        }
        layoutSig := GetLayoutSignature()
    }
    needStatic := forceStatic || needLayout || staticSig != StaticVisualSignature || !hBmpBase
    needContent := forceContent || needLayout || contentSig != ContentVisualSignature || !hBmpContent

    if !IsObject(MyGui) {
        MyGui := CreateLayeredGui()
        needStatic := true
    }
    if !IsObject(ContentGui) {
        ContentGui := CreateLayeredGui()
        needContent := true
    }
    if !IsObject(GuideGui)
        GuideGui := CreateLayeredGui()
    if !IsObject(HighlightGui)
        HighlightGui := CreateLayeredGui()

    if (needStatic && !RebuildStaticBitmap()) {
        LogError("RENDER", "visuals_refresh_failed reason=static_bitmap size=" W "x" H)
        return false
    }
    if (needContent && !RebuildContentBitmap()) {
        LogError("RENDER", "visuals_refresh_failed reason=content_bitmap size=" W "x" H)
        return false
    }

    if isMenuVisible {
        ApplyMenuBitmaps()
        try MyGui.Show("w" W " h" H " NoActivate")
        try ContentGui.Show("w" W " h" H " NoActivate")
    } else {
        MyGui.Hide()
        ContentGui.Hide()
        GuideGui.Hide()
        HighlightGui.Hide()
        ApplyMenuBitmaps()
    }

    LayoutSignature := layoutSig
    StaticVisualSignature := staticSig
    ContentVisualSignature := contentSig
    MenuVisualReady := true

    el := A_TickCount - t0
    LogDebug("RENDER", "visuals_refreshed layout=" (needLayout ? 1 : 0) " static=" (needStatic ? 1 : 0)
        . " content=" (needContent ? 1 : 0) " menuVisible=" (isMenuVisible ? 1 : 0) " elapsed=" el "ms")
    if (el > 200)
        LogWarn("PERF", "slow_visuals_refresh elapsed=" el "ms forceStatic=" (forceStatic ? 1 : 0)
            . " forceContent=" (forceContent ? 1 : 0) " state=[" TRStateStr() "]")
    return true
}

; 兼容旧调用名
BuildMenuGUI(forceStatic := false, forceContent := false) {
    return RefreshMenuVisuals(forceStatic, forceContent)
}

; ------------------------------------------------------------
; 资源释放
; ------------------------------------------------------------
ReleaseMainVisualResources(*) {
    global MyGui, ContentGui, GuideGui, HighlightGui
    global hBmpBase, hBmpContent, hBmpGuide, hBmpHighlight, MenuVisualReady
    global HighlightBmpCache, HighlightCacheSig
    global LastGuideX, LastGuideY

    try SetLayeredWindowsTopmost(false)

    if IsObject(GuideGui) {
        try GuideGui.Hide()
        try GuideGui.Destroy()
    }
    if IsObject(HighlightGui) {
        try HighlightGui.Hide()
        try HighlightGui.Destroy()
    }
    if IsObject(ContentGui) {
        try ContentGui.Hide()
        try ContentGui.Destroy()
    }
    if IsObject(MyGui) {
        try MyGui.Hide()
        try MyGui.Destroy()
    }
    GuideGui := ""
    HighlightGui := ""
    ContentGui := ""
    MyGui := ""

    if hBmpGuide
        try DllCall("DeleteObject", "Ptr", hBmpGuide)
    ; 高亮缓存位图统一释放（hBmpHighlight 只是缓存句柄的引用，不单独删）
    for _, hb in HighlightBmpCache
        try DllCall("DeleteObject", "Ptr", hb)
    HighlightBmpCache := Map()
    HighlightCacheSig := ""
    if hBmpContent
        try DllCall("DeleteObject", "Ptr", hBmpContent)
    if hBmpBase
        try DllCall("DeleteObject", "Ptr", hBmpBase)
    hBmpGuide := 0
    hBmpHighlight := 0
    hBmpContent := 0
    hBmpBase := 0

    LastGuideX := -9999
    LastGuideY := -9999
    MenuVisualReady := false
    return true
}

HideAllLayeredMenus() {
    global MyGui, ContentGui, GuideGui, HighlightGui
    for _, g in [MyGui, ContentGui, GuideGui, HighlightGui] {
        if IsObject(g)
            try g.Hide()
    }
    ResetHighlightState()
    HideGuideLine()
}

HideMainVisualsForExit() {
    HideAllLayeredMenus()
}
