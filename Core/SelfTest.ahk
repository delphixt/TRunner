; ============================================================
; Core/SelfTest.ahk — 内置自检
;
; 用法：TRunnerV0.43.ahk --selftest
; 结果写入 TRunner\selftest.log，同时输出到 stdout。
;
; 说明：这里只覆盖"纯函数"逻辑（解析、布局、命中判定、提醒触发时刻计算等），
; 不创建窗口、不注册热键，因此可以在不打扰日常使用的情况下随时跑一遍。
; ============================================================

class TRTest {
    static Log := []
    static Fails := 0
    static Passes := 0

    static Eq(name, actual, expected) {
        a := String(actual)
        e := String(expected)
        if (a = e) {
            TRTest.Passes++
            TRTest.Log.Push("PASS  " name)
        } else {
            TRTest.Fails++
            TRTest.Log.Push("FAIL  " name "    期望=[" e "]  实际=[" a "]")
        }
    }

    static Ok(name, cond, detail := "") {
        if cond {
            TRTest.Passes++
            TRTest.Log.Push("PASS  " name)
        } else {
            TRTest.Fails++
            TRTest.Log.Push("FAIL  " name (detail = "" ? "" : "    " detail))
        }
    }

    static Throws(name, fn) {
        try {
            fn()
        } catch {
            TRTest.Passes++
            TRTest.Log.Push("PASS  " name)
            return
        }
        TRTest.Fails++
        TRTest.Log.Push("FAIL  " name "    期望抛异常但没有")
    }
}

; ------------------------------------------------------------
; 渲染演示自检：TRunnerV0.43.ahk --demo
; 在屏幕中央强制弹出圆形菜单、点亮一个扇区、画出辅助线，
; 截图到 TRunner\Screens\demo.png 后退出。
; 用来快速确认四层分层窗口、GDI+ 绘制、图标与文字是否正常。
; ------------------------------------------------------------
ShowMenuDemoAndCapture() {
    global startMouseX, startMouseY, lastPollX, lastPollY
    global hasDragged, isInteracting, isMenuVisible, circleMenuOpen
    global HighlightedSector, CX, CY, RuntimeBusy

    if !StartupComplete
        return false

    ; 可选：临时字号（--demo 20），用来验证放大字号后长扇区名是否被裁
    global App_FontSize, App_FontWeight
    if (A_Args.Length >= 2 && RegExMatch(String(A_Args[2]), "^\d+$")) {
        App_FontSize := Integer(A_Args[2])
        RefreshMenuVisuals(false, true)
    }

    startMouseX := A_ScreenWidth // 2
    startMouseY := A_ScreenHeight // 2
    lastPollX := startMouseX
    lastPollY := startMouseY

    hasDragged := true
    isInteracting := true
    isMenuVisible := true
    circleMenuOpen := true
    RuntimeBusy := false

    GetCurrentProfileSectors()
    ResetHighlightState()
    SetLayeredWindowPosition(startMouseX - CX, startMouseY - CY, true)
    RebuildGuideBitmap(90, -70)

    if (TotalSectors >= 3) {
        HighlightedSector := "3"
        UpdateHighlightLayer()
    }
    ; 等一帧让 DWM 把分层窗口合成到屏幕上
    Sleep 400

    file := TRShotsDir() "\demo.png"
    ok := CaptureScreenToFile(file)

    return ok ? file : false
}

RunSelfTest() {
    global TotalSectors, App_WindowSize, App_OuterRadius, App_EscapeRadius
    global RingCount, SectorsPerRing, SectorOffset, RingRadiusArray
    global HelpDocumentRelPath, IA_WIN_W, IA_EDIT_H, IA_STATUS_H

    TRTest.Log := []
    TRTest.Fails := 0
    TRTest.Passes := 0

    ; ---------- Json ----------
    ; 注意：AHK v2 里双引号必须用 `" 转义，这里用 Q 拼接便于阅读
    Q := Chr(34)

    obj := Map("a", 1, "b", "中文", "c", [1, 2, 3], "d", Map("x", true))
    text := Json.Stringify(obj, false)
    back := Json.Parse(text)
    TRTest.Eq("Json 往返 a", back["a"], 1)
    TRTest.Eq("Json 往返 b", back["b"], "中文")
    TRTest.Eq("Json 往返 c2", back["c"][2], 2)
    TRTest.Eq("Json 布尔", back["d"]["x"], "1")
    _bl := Json.Parse("{" Q "t" Q ":true," Q "f" Q ":false," Q "n" Q ":null}")
    TRTest.Eq("Json 字面量 true", _bl["t"], 1)
    TRTest.Eq("Json 字面量 false", _bl["f"], 0)
    TRTest.Eq("Json 字面量 null", _bl["n"], "")

    n1 := Json.Parse(Json.Stringify(Map("k", "a" Q "b"), false))
    TRTest.Eq("Json 转义引号", n1["k"], "a" Q "b")
    n2 := Json.Parse(Json.Stringify(Map("k", "a`nb"), false))
    TRTest.Eq("Json 转义换行", n2["k"], "a`nb")
    TRTest.Eq("Json 控制字符转义", Json.Stringify(Map("k", Chr(7)), false),
        "{" Q "k" Q ":" Q "\u0007" Q "}")
    TRTest.Eq("Json unicode 转义解析", Json.Parse(Q "\u4e2d" Q), "中")
    TRTest.Throws("Json 非法内容报错", () => Json.Parse("{" Q "a" Q ":1} x"))
    TRTest.Throws("Json 未闭合报错", () => Json.Parse("{" Q "a" Q ":"))

    ; ---------- 颜色 / 钳制 ----------
    TRTest.Eq("HexToColor 0x 前缀", Format("{:06X}", HexToColor("0xFF8800")), "FF8800")
    TRTest.Eq("HexToColor # 前缀", Format("{:06X}", HexToColor("#10A2F3")), "10A2F3")
    TRTest.Eq("ClampInt 下限", ClampInt(-5, 10, 0, 100), 0)
    TRTest.Eq("ClampInt 上限", ClampInt(500, 10, 0, 100), 100)
    TRTest.Eq("ClampInt 兜底", ClampInt("abc", 10, 0, 100), 10)

    ; ---------- 时间解析 ----------
    ok := ParseHM("09:30", &hh, &mm)
    TRTest.Ok("ParseHM 有效", ok && hh = 9 && mm = 30)
    okBad := ParseHM("25:00", &h2, &m2)
    TRTest.Ok("ParseHM 无效小时", !okBad)
    TRTest.Eq("SecToText", SecToText(3661), "01:01:01")
    TRTest.Eq("SecToText 跨日", SecToText(86400 + 60), "00:01:00")
    TRTest.Ok("TodayIsoWeekday 范围", TodayIsoWeekday() >= 1 && TodayIsoWeekday() <= 7)

    ; ---------- 提醒触发时刻 ----------
    hourly := Map("enabled", true, "mode", "hourly", "start", "09:00", "end", "12:00",
        "minute", 0, "times", "", "interval", 30, "unit", "min", "weekdays", "")
    due := BuildAlertDue(hourly, 1)
    TRTest.Eq("整点数量", due.Length, 4)
    TRTest.Eq("整点首个", due.Length ? due[1] : -1, 32400)      ; 09:00
    TRTest.Eq("整点末个", due.Length ? due[due.Length] : -1, 43200) ; 12:00

    hourly50 := Map("enabled", true, "mode", "hourly", "start", "09:00", "end", "11:00",
        "minute", 50, "times", "", "interval", 30, "unit", "min", "weekdays", "")
    due50 := BuildAlertDue(hourly50, 1)
    TRTest.Eq("整点偏移首个", due50.Length ? due50[1] : -1, 9 * 3600 + 50 * 60)

    times := Map("enabled", true, "mode", "times", "start", "09:00", "end", "13:00",
        "minute", 0, "times", "09:15,12:30,14:00,abc", "interval", 30, "unit", "min", "weekdays", "")
    dueT := BuildAlertDue(times, 1)
    TRTest.Eq("指定时刻数量(越界与非法被丢弃)", dueT.Length, 2)
    TRTest.Eq("指定时刻首个", dueT.Length ? dueT[1] : -1, 9 * 3600 + 15 * 60)

    dur := Map("enabled", true, "mode", "duration", "start", "09:00", "end", "09:30",
        "minute", 0, "times", "", "interval", 10, "unit", "min", "weekdays", "")
    dueD := BuildAlertDue(dur, 1)
    TRTest.Eq("固定间隔数量", dueD.Length, 4)
    TRTest.Eq("固定间隔末个", dueD.Length ? dueD[dueD.Length] : -1, 9 * 3600 + 30 * 60)

    sec := Map("enabled", true, "mode", "duration", "start", "10:00", "end", "10:00", "minute", 0,
        "times", "", "interval", 10, "unit", "sec", "weekdays", "")
    TRTest.Eq("结束等于开始应无触发", BuildAlertDue(sec, 1).Length, 0)

    wd := Map("enabled", true, "mode", "hourly", "start", "09:00", "end", "10:00",
        "minute", 0, "times", "", "interval", 30, "unit", "min", "weekdays", "1,3,5")
    TRTest.Eq("周几命中", BuildAlertDue(wd, 3).Length, 2)
    TRTest.Eq("周几不命中", BuildAlertDue(wd, 2).Length, 0)

    off := Map("enabled", false, "mode", "hourly", "start", "09:00", "end", "10:00",
        "minute", 0, "times", "", "interval", 30, "unit", "min", "weekdays", "")
    TRTest.Eq("停用的提醒不触发", BuildAlertDue(off, 1).Length, 0)

    ; ---------- 环境变量展开 ----------
    TRTest.Eq("环境变量 AHK 内置", ExpandEnvVars("%A_ScriptDir%"), A_ScriptDir)
    TRTest.Eq("环境变量 US 风格", ExpandEnvVars("x%SystemRoot%y"), "x" A_WinDir "y")
    TRTest.Ok("自引用不死循环", ExpandEnvVars("%NOT_EXIST_VAR_9F%") != "")
    TRTest.Eq("无百分号原样返回", ExpandEnvVars("C:\a\b.txt"), "C:\a\b.txt")

    ; ---------- 图标解析 ----------
    i1 := IconManager.Parse("shell32.dll:5")
    TRTest.Ok("图标 系统DLL 路径", InStr(i1.file, "shell32.dll") > 0)
    TRTest.Eq("图标 索引", i1.index, 5)
    i2 := IconManager.Parse("shell32.dll,3")
    TRTest.Eq("图标 逗号写法索引", i2.index, 3)
    i3 := IconManager.Parse("\\icons\\52pojie.ico:0")
    TRTest.Ok("图标 双反斜杠被修正", !InStr(i3.file, "\\icons"), i3.file)
    TRTest.Ok("图标 相对路径落到脚本目录", InStr(i3.file, A_ScriptDir) = 1, i3.file)
    i4 := IconManager.Parse("")
    TRTest.Eq("图标 空值", i4.file, "")
    TRTest.Eq("图标 Compose", IconManager.Compose("imageres.dll", 7), IconManager.NormalizePath("imageres.dll") ":7")

    ; ---------- 布局与命中 ----------
    App_WindowSize := 500
    App_OuterRadius := 250

    TotalSectors := 8
    TRTest.Ok("8 扇区单环", RecalculateMenuLayout() && RingCount = 1)
    TRTest.Eq("8 扇区每环数量", SectorsPerRing[1], 8)
    TRTest.Eq("12点方向命中 1 号", GetSectorNumAtPoint(0, -120), "1")
    TRTest.Eq("3点方向命中 3 号", GetSectorNumAtPoint(120, 0), "3")
    TRTest.Eq("中心区域取消", GetSectorNumAtPoint(10, 10), "")
    TRTest.Eq("圆外取消", GetSectorNumAtPoint(0, -400), "")

    ; 取消半径（escapeRadius）语义：半径以内一律取消，以外才命中。
    ; escapeRadius 语义：半径以内一律取消，以外才命中；中心小圆半径与它同步。
    ; 这几条用例锁死该行为，防止取消半径再次失效。
    App_EscapeRadius := 40
    RecalculateMenuLayout()
    TRTest.Eq("取消半径内不命中(30px)", GetSectorNumAtPoint(0, -30), "")
    TRTest.Eq("取消半径外命中(60px)", GetSectorNumAtPoint(0, -60), "1")
    App_EscapeRadius := 80
    RecalculateMenuLayout()
    TRTest.Eq("调大取消半径后 60px 取消", GetSectorNumAtPoint(0, -60), "")
    TRTest.Eq("调大取消半径后 100px 命中", GetSectorNumAtPoint(0, -100), "1")
    ; 取消半径设 0 时圆心小圆仍有 10px 下限，避免误触直接执行
    App_EscapeRadius := 0
    RecalculateMenuLayout()
    TRTest.Eq("取消半径下限保护(8px)", GetSectorNumAtPoint(0, -8), "")
    TRTest.Eq("取消半径下限外命中(20px)", GetSectorNumAtPoint(0, -20), "1")
    App_EscapeRadius := 40
    RecalculateMenuLayout()

    TotalSectors := 12
    TRTest.Ok("12 扇区双环", RecalculateMenuLayout() && RingCount = 2)
    TRTest.Eq("双环扇区总数", SectorsPerRing[1] + SectorsPerRing[2], 12)
    TRTest.Eq("双环偏移连续", SectorOffset[2], SectorsPerRing[1] + 1)

    TotalSectors := 20
    TRTest.Ok("20 扇区三环", RecalculateMenuLayout() && RingCount = 3)
    TRTest.Eq("三环扇区总数", SectorsPerRing[1] + SectorsPerRing[2] + SectorsPerRing[3], 20)
    TRTest.Ok("三环无空环", SectorsPerRing[1] > 0 && SectorsPerRing[2] > 0 && SectorsPerRing[3] > 0)

    ; ---------- 颜色 ----------
    TRTest.Eq("颜色 规范化 0x 前缀", NormalizeHexColor("0xff0000"), "FF0000")
    TRTest.Eq("颜色 规范化 # 前缀", NormalizeHexColor("#00ff00"), "00FF00")
    TRTest.Eq("颜色 非法值返回空", NormalizeHexColor("红色"), "")
    TRTest.Eq("颜色 位数不足返回空", NormalizeHexColor("F00"), "")
    ; 关键：Windows COLORREF 是 BBGGRR，红色 0x0000FF 必须转出 FF0000
    TRTest.Eq("颜色 COLORREF→HEX 红", ColorRefToHex(0x0000FF), "FF0000")
    TRTest.Eq("颜色 COLORREF→HEX 蓝", ColorRefToHex(0xFF0000), "0000FF")
    TRTest.Eq("颜色 HEX→COLORREF 红", HexToColorRef("FF0000"), 0x0000FF)
    TRTest.Ok("颜色 往返一致", ColorRefToHex(HexToColorRef("3399FF")) = "3399FF")

    ; ---------- 杂项 ----------
    TRTest.Eq("MapCount", MapCount(Map("a", 1, "b", 2)), 2)
    TRTest.Eq("SortKeysNumeric", JoinArray(SortKeysNumeric(["10", "2", "1"]), ","), "1,2,10")
    TRTest.Eq("JoinArray", JoinArray(["a", "b", "c"], "-"), "a-b-c")
    TRTest.Eq("FormatShutdownDuration", FormatShutdownDuration(1, 30), "1 小时 30 分钟")
    TRTest.Eq("FormatShutdownDuration 仅分钟", FormatShutdownDuration(0, 5), "5 分钟")
    TRTest.Eq("GetPowerTaskLabel", GetPowerTaskLabel("lock"), "定时锁屏")
    TRTest.Eq("MakeUniqueWindowKey 无冲突", MakeUniqueWindowKey("标题A"), "标题A")

    ; ---------- 隐藏窗口快捷键 ----------
    TRTest.Eq("热键规范化 符号原样", NormalizeHotkeySyntax("^!h"), "^!h")
    TRTest.Eq("热键规范化 可读组合", NormalizeHotkeySyntax("Ctrl+Alt+H"), "^!h")
    TRTest.Eq("热键规范化 Win", NormalizeHotkeySyntax("Win+F8"), "#F8")
    TRTest.Eq("热键规范化 单键", NormalizeHotkeySyntax("F9"), "F9")
    TRTest.Eq("热键校验 合法组合", IsValidHotkeyString("Ctrl+Shift+H"), true)
    TRTest.Eq("热键校验 非法字符", IsValidHotkeyString("Ctrl+H;Remove"), false)
    TRTest.Eq("热键校验 空串", IsValidHotkeyString(""), false)
    TRTest.Eq("热键显示 转换", HotkeySyntaxToDisplay("^!h"), "Ctrl+Alt+H")

    ; ---------- 快速搜索 / 帮助文档 ----------
    ; 极简窗口：默认高度必须等于输入框高度（没有多余空白）
    TRTest.Eq("快速搜索 默认高度=输入框", IA_EDIT_H, 36)
    TRTest.Ok("快速搜索 状态行够两行", IA_STATUS_H >= 30)
    TRTest.Ok("快速搜索 宽度放得下状态", IA_WIN_W >= 520)
    TRTest.Eq("帮助文档 相对路径", HelpDocumentRelPath, "docs\TRunner使用手册.html")
    TRTest.Ok("帮助文档 已随包", FileExist(A_ScriptDir "\" HelpDocumentRelPath) ? true : false)

    ; ---------- 场景方案（profiles）----------
    ; GUI 里的增删改最终都靠这两件事：深拷贝不能串改、匹配语法要认三种前缀
    _p1 := Map("1", Map("name", "甲", "items", ["a", "b"]))
    _p2 := DeepCopyObject(_p1)
    _p2["1"]["name"] := "乙"
    TRTest.Eq("场景方案 深拷贝不串改", _p1["1"]["name"], "甲")
    TRTest.Eq("场景方案 深拷贝保留数组", _p2["1"]["items"].Length, 2)

    TRTest.Eq("场景方案 空条件不匹配", MatchAhkHandle(0, ""), false)
    TRTest.Eq("场景方案 错前缀不匹配", MatchAhkHandle(0, "exe notepad.exe"), false)
    TRTest.Eq("场景方案 只有分隔符不匹配", MatchAhkHandle(0, " | "), false)

    ; ---------- 扇区图标三档（V0.31）----------
    TRTest.Eq("图标档位 小=16", SectorIconPixelCap("small"), 16)
    TRTest.Eq("图标档位 中=22", SectorIconPixelCap("medium"), 22)
    TRTest.Eq("图标档位 大=28", SectorIconPixelCap("large"), 28)
    TRTest.Eq("图标档位 未知值回落中档", SectorIconPixelCap("huge"), 22)

    ; ---------- 定时任务：动作类型与字段兼容（V0.31）----------
    TRTest.Eq("定时任务 动作文字 关机", AlertKindText("shutdown"), "关机")
    TRTest.Eq("定时任务 动作文字 未知识别为提示", AlertKindText("nonsense"), "提示")
    TRTest.Eq("定时任务 缺字段取默认", AlertField(Map("name", "甲"), "kind", "tip"), "tip")
    TRTest.Eq("定时任务 空字段取默认", AlertField(Map("kind", ""), "kind", "tip"), "tip")

    ; ---------- 定时任务：一次性触发 ----------
    _today := A_YYYY "-" Format("{:02}", A_MM) "-" Format("{:02}", A_DD)
    _tomorrow := FormatTime(DateAdd(A_Now, 1, "Days"), "yyyy-MM-dd")
    onceToday := Map("enabled", true, "mode", "once", "at", _today " 23:59:00")
    TRTest.Eq("一次性 今天=1 个触发点", BuildAlertDue(onceToday, 1).Length, 1)
    onceTomorrow := Map("enabled", true, "mode", "once", "at", _tomorrow " 08:00:00")
    TRTest.Eq("一次性 明天今天不算", BuildAlertDue(onceTomorrow, 1).Length, 0)
    onceBad := Map("enabled", true, "mode", "once", "at", "2026-13-40 99:99")
    TRTest.Eq("一次性 非法时刻不触发", BuildAlertDue(onceBad, 1).Length, 0)
    onceEmpty := Map("enabled", true, "mode", "once", "at", "")
    TRTest.Eq("一次性 空时刻不触发", BuildAlertDue(onceEmpty, 1).Length, 0)

    ; 时刻解析：只写 HH:MM 视为今天；非法月日要拒绝
    okToday := ParseDateTimeText("08:30", &_py, &_pmo, &_pd, &_ph, &_pmi, &_ps)
    TRTest.Ok("时刻解析 HH:MM 视为今天", okToday && _py = Integer(A_YYYY) && _ph = 8 && _pmi = 30)
    okBadDate := ParseDateTimeText("2026-13-40 10:00", &_qy, &_qmo, &_qd, &_qh, &_qmi, &_qs)
    TRTest.Ok("时刻解析 拒绝非法月日", !okBadDate)
    okFull := ParseDateTimeText("2026-12-31 23:59:59", &_fy, &_fmo, &_fd, &_fh, &_fmi, &_fs)
    TRTest.Ok("时刻解析 完整格式", okFull && _fy = 2026 && _fmo = 12 && _fd = 31 && _fs = 59)

    ; ---------- 倒计时浮窗九宫格 ----------
    TRTest.Eq("倒计时 左上=1", TaskCountdownCornerIndex("top-left"), 1)
    TRTest.Eq("倒计时 右下=9", TaskCountdownCornerIndex("bottom-right"), 9)
    TRTest.Eq("倒计时 未知位置回落右上", TaskCountdownCornerIndex("nowhere"), 3)
    TRTest.Eq("倒计时 位置数量=9", TaskCountdownCorners().Length, 9)
    TRTest.Eq("倒计时 位置标签数量=9", TaskCountdownCornerLabels().Length, 9)

    ; ---------- 运行日志（V0.31.4）----------
    TRTest.Eq("日志级别 解析 debug", Log.ParseLevel("debug"), 4)
    TRTest.Eq("日志级别 解析 WARNING 别名", Log.ParseLevel("WARNING"), 2)
    TRTest.Eq("日志级别 非法返回 -1", Log.ParseLevel("nope"), -1)
    ; 只测纯函数，不改当前进程的日志级别
    _line := Log.FormatLine(2, "MOUSE", "a`nb", "2026-12-26 07:00:00.123", 42)
    TRTest.Ok("日志行 格式与单行化",
        InStr(_line, "2026-12-26 07:00:00.123 @00000042 [WARN ] MOUSE  a | b") = 1)
    TRTest.Ok("日志行 仅一个结尾换行", InStr(RTrim(_line, "`n"), "`n") = 0)
    TRTest.Eq("日志清理 制表符", Log.Clean("a`tb"), "a b")
    _long := ""
    loop 120
        _long .= "1234567890"
    TRTest.Eq("日志清理 超长截断", StrLen(Log.Clean(_long)), 901)

    ; ---------- 一键启动与图标自动跟随（V0.40.1）----------
    _ql := LoadQuickLaunchItems(Map("quickLaunch", [
        Map("name", "记事本", "path", "notepad.exe", "args", "/a", "enabled", 1),
        Map("name", "", "path", "C:\Demo\y.lnk", "enabled", 0),
        Map("path", "", "enabled", 1)
    ]))
    TRTest.Eq("一键启动 解析数量", _ql.Length, 2)
    TRTest.Eq("一键启动 名称缺省取文件名", _ql.Length >= 2 ? _ql[2]["name"] : "", "y.lnk")
    TRTest.Eq("一键启动 enabled=0 解析为否", _ql.Length >= 2 ? _ql[2]["enabled"] : "", false)
    TRTest.Eq("一键启动 缺省数组返回空", LoadQuickLaunchItems(Map()).Length, 0)

    ; ---------- 一键启动多方案（V0.43）----------
    _schemes := LoadQuickLaunchSchemes(Map("quickLaunchSchemes", [
        Map("name", "方案A", "items", [
            Map("name", "记事本", "path", "notepad.exe", "args", "", "enabled", 1),
            Map("name", "计算器", "path", "calc.exe", "args", "", "enabled", 0)
        ]),
        Map("name", "方案B", "items", [
            Map("name", "画图", "path", "mspaint.exe", "enabled", true)
        ])
    ]))
    TRTest.Eq("一键启动多方案 方案数", _schemes.Length, 2)
    _s1n := (_schemes.Length >= 1) ? _schemes[1]["name"] : ""
    _s1cnt := (_schemes.Length >= 1) ? _schemes[1]["items"].Length : 0
    _s1dis := (_schemes.Length >= 1 && _schemes[1]["items"].Length >= 2) ? _schemes[1]["items"][2]["enabled"] : ""
    _s2name := (_schemes.Length >= 2) ? _schemes[2]["name"] : ""
    TRTest.Eq("一键启动多方案 方案A名称", _s1n, "方案A")
    TRTest.Eq("一键启动多方案 方案A项数", _s1cnt, 2)
    TRTest.Eq("一键启动多方案 方案A第二项停用", _s1dis, false)
    TRTest.Eq("一键启动多方案 方案B名称", _s2name, "方案B")

    _legacy := LoadQuickLaunchSchemes(Map("quickLaunch", [
        Map("name", "记事本", "path", "notepad.exe", "enabled", 1)
    ]))
    TRTest.Eq("一键启动多方案 旧版数组→默认方案", _legacy.Length = 1 ? _legacy[1]["name"] : "", "默认方案")
    TRTest.Eq("一键启动多方案 旧版数组项数", _legacy.Length = 1 ? _legacy[1]["items"].Length : 0, 1)

    _both := LoadQuickLaunchSchemes(Map(
        "quickLaunch", [Map("name", "旧", "path", "old.exe", "enabled", 1)],
        "quickLaunchSchemes", [Map("name", "方案A", "items", [Map("name", "新", "path", "new.exe", "enabled", 1)])]))
    TRTest.Eq("一键启动多方案 新键优先", _both.Length = 1 ? _both[1]["items"][1]["path"] : "", "new.exe")

    TRTest.Eq("一键启动多方案 空旧数组返回空", LoadQuickLaunchSchemes(Map("quickLaunch", [])).Length, 0)
    _dup := LoadQuickLaunchSchemes(Map("quickLaunchSchemes", [
        Map("name", "方案A", "items", []), Map("name", "方案A", "items", [])
    ]))
    TRTest.Eq("一键启动多方案 重名自动加序号", _dup.Length = 2 ? _dup[2]["name"] : "", "方案A 2")

    ; ---------- 输出 ----------
    header := "TRunner " AppVersion " 自检    通过 " TRTest.Passes " / 失败 " TRTest.Fails
    TRTest.Log.InsertAt(1, header)
    output := JoinArray(TRTest.Log, "`n") "`n"

    path := ""
    try {
        TREnsureDataDir()
        path := TRStatePath("selftest.log")
    } catch {
        path := ""
    }
    if (path != "") {
        ; FileDelete 对不存在的文件会抛错，必须单独 try，否则会连累后面的写入
        try FileDelete(path)
        try FileAppend(output, path, "UTF-8")
    }
    try FileAppend(output, "*")

    return (TRTest.Fails = 0)
}
