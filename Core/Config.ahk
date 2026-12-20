; ============================================================
; Core/Config.ahk — 配置加载、Profile 匹配、扇区解析
;
; V0.28 修正：
;   1. 帮助文档宣称支持 ahk_title，但 V0.27 代码里根本没有实现 → 已补上
;   2. Profile 匹配每次都 WinGetPID + ProcessGetName → 增加 pid→进程名 缓存
;   3. 外观新增 guideColor / guideAlpha / guideWidth 配置项
;   4. 配置项做范围钳制，避免 windowSize < outerRadius 之类的脏配置直接崩渲染
; ============================================================

; 12 点方向为 1 号扇区中心；返回"第一个扇区的起始边界角"（弧度）
GetClockStartAngle(sectorCount) {
    if (sectorCount <= 0)
        return 0
    step := 6.283185307179586 / sectorCount
    return (-90.0 * 3.141592653589793 / 180.0) - step / 2
}

; Map 键数量（AHK v2 Map 没有 Count() 方法）
MapCount(m) {
    count := 0
    for _ in m
        count++
    return count
}

; 十六进制颜色字符串 → 0xRRGGBB
HexToColor(hexStr) {
    if (Type(hexStr) != "String")
        return hexStr
    s := Trim(hexStr)
    if (SubStr(s, 1, 2) = "0x" || SubStr(s, 1, 2) = "0X")
        s := SubStr(s, 3)
    s := RegExReplace(s, "[^0-9A-Fa-f]", "")
    if (StrLen(s) < 6)
        return 0
    s := SubStr(s, 1, 6)
    return (Integer("0x" SubStr(s, 1, 2)) << 16)
         | (Integer("0x" SubStr(s, 3, 2)) << 8)
         | Integer("0x" SubStr(s, 5, 2))
}

; 整数范围钳制
ClampInt(value, defaultValue, minValue, maxValue) {
    try v := Integer(value)
    catch
        return defaultValue
    if (v < minValue)
        v := minValue
    if (v > maxValue)
        v := maxValue
    return v
}

; ------------------------------------------------------------
; 加载配置
; isReload = true 时失败只提示，保留旧配置（不退出进程）
; ------------------------------------------------------------
LoadConfig(isReload := false) {
    global ActionConfig, ShowMenuIcon, ShowSectorIcon, jsonFile, TotalSectors
    global App_WindowSize, App_OuterRadius, App_PenColor, App_PenWidth
    global App_BgColor, App_TextColor, App_FontSize, App_FontWeight, App_EscapeRadius
    global App_IconSize
    global App_Background, App_BackgroundAlpha, App_CountdownBgAlpha, App_HighlightColor, App_HighlightAlpha
    global App_GuideColor, App_GuideAlpha, App_GuideWidth, App_GuideCenterRadius
    global App_HiddenWindowHotkey
    global DefaultConfig, Profiles, CurrentProfile, LastConfigModTime

    FailLoad(msg) {
        if isReload {
            TrayTip("配置重载失败", msg, "Icon!")
            return false
        }
        MsgBox(msg, AppName " " AppVersion, "IconX")
        ExitApp()
    }

    jsonFile := A_ScriptDir "\Settings.json"
    if !FileExist(jsonFile)
        return FailLoad("配置文件未找到：`n" jsonFile)

    try rawText := FileRead(jsonFile, "UTF-8")
    catch as e
        return FailLoad("配置文件读取失败：`n" e.Message)

    try jsonObj := Json.Parse(rawText)
    catch as e
        return FailLoad("JSON 解析失败：`n" e.Message)

    if !(Type(jsonObj) = "Map")
        return FailLoad("JSON 顶层必须是对象")

    ; --- 图标索引基准迁移（一次性，视觉不变）---
    ; V0.27 把配置里的索引当 1 基用（ExtractIconEx 前先 -1），所以写 233
    ; 实际取的是文件里第 233 个图标；V0.28 统一成 0 基（与 ExtractIconEx、
    ; 资源查看器的序号一致）。为了"图标看起来一个都没变"，这里把旧值
    ; 1..N 换算成 0..N-1 并写回配置，同时打上 iconIndexBase=0 标记。
    MigrateIconIndexBase(jsonObj)

    if jsonObj.Has("showMenuIcon")
        ShowMenuIcon := Integer(jsonObj["showMenuIcon"]) ? 1 : 0
    if jsonObj.Has("showSectorIcon")
        ShowSectorIcon := Integer(jsonObj["showSectorIcon"]) ? 1 : 0

    ; --- 隐藏窗口快捷键（顶层字段，AHK 热键语法，如 ^!h / #h / F8）---
    if jsonObj.Has("hiddenWindowHotkey") && Type(jsonObj["hiddenWindowHotkey"]) = "String" {
        hk := Trim(jsonObj["hiddenWindowHotkey"])
        if (IsValidHotkeyString(hk))
            App_HiddenWindowHotkey := hk
    }

    ; --- 外观 ---
    if jsonObj.Has("appearance") && Type(jsonObj["appearance"]) = "Map" {
        app := jsonObj["appearance"]
        if app.Has("windowSize")
            App_WindowSize := ClampInt(app["windowSize"], 500, 200, 2000)
        if app.Has("outerRadius")
            App_OuterRadius := ClampInt(app["outerRadius"], 250, 60, 1000)
        if app.Has("penColor") {
            c := app["penColor"]
            App_PenColor := (Type(c) = "Integer") ? c : HexToColor(c)
        }
        if app.Has("penWidth")
            App_PenWidth := ClampInt(app["penWidth"], 2, 1, 20)
        if app.Has("bgColor") {
            c := app["bgColor"]
            App_BgColor := (Type(c) = "Integer") ? c : HexToColor(c)
        }
        if app.Has("textColor") {
            c := app["textColor"]
            App_TextColor := (Type(c) = "Integer") ? c : HexToColor(c)
        }
        if app.Has("fontSize")
            App_FontSize := ClampInt(app["fontSize"], 14, 6, 72)
        if app.Has("fontWeight")
            App_FontWeight := ClampInt(app["fontWeight"], 700, 100, 900)
        if app.Has("iconSize") && Type(app["iconSize"]) = "String" {
            isz := Trim(app["iconSize"])
            if (isz = "small" || isz = "medium" || isz = "large")
                App_IconSize := isz
        }
        if app.Has("escapeRadius")
            App_EscapeRadius := ClampInt(app["escapeRadius"], 40, 10, 300)
        if app.Has("background") && Type(app["background"]) = "String" {
            bg := app["background"]
            if (bg = "default" || bg = "transparent" || bg = "comfortable")
                App_Background := bg
        }
        if app.Has("backgroundAlpha")
            App_BackgroundAlpha := ClampInt(app["backgroundAlpha"], 230, 0, 255)
        if app.Has("countdownBgAlpha")
            App_CountdownBgAlpha := ClampInt(app["countdownBgAlpha"], 165, 0, 255)
        if app.Has("highlightColor") {
            c := app["highlightColor"]
            App_HighlightColor := (Type(c) = "Integer") ? c : HexToColor(c)
        }
        if app.Has("highlightAlpha")
            App_HighlightAlpha := ClampInt(app["highlightAlpha"], 80, 0, 255)
        if app.Has("guideColor") {
            c := app["guideColor"]
            App_GuideColor := (Type(c) = "Integer") ? c : HexToColor(c)
        }
        if app.Has("guideAlpha")
            App_GuideAlpha := ClampInt(app["guideAlpha"], 175, 0, 255)
        if app.Has("guideWidth")
            App_GuideWidth := ClampInt(app["guideWidth"], 3, 1, 6)
        if app.Has("guideCenterRadius")
            App_GuideCenterRadius := ClampInt(app["guideCenterRadius"], 3, 1, 10)
    }

    ; 半径不得超过窗口半径，否则圆环画出窗口外
    maxR := App_WindowSize // 2 - 2
    if (App_OuterRadius > maxR)
        App_OuterRadius := maxR

    ; --- 默认扇区（扁平数字键格式） ---
    DefaultConfig := LoadSectorsFromObj(jsonObj)

    ; --- Profile ---
    Profiles := Map()
    CurrentProfile := ""
    if jsonObj.Has("profiles") && Type(jsonObj["profiles"]) = "Array" {
        for profileObj in jsonObj["profiles"] {
            if (Type(profileObj) != "Map" || !profileObj.Has("name"))
                continue
            profileName := String(profileObj["name"])
            if (profileName = "")
                continue
            profileData := Map()
            profileData["ahkHandles"] := profileObj.Has("ahkHandles") ? String(profileObj["ahkHandles"]) : ""
            if profileObj.Has("sectors") && Type(profileObj["sectors"]) = "Map"
                profileData["sectors"] := LoadSectorsFromObj(profileObj["sectors"])
            else
                profileData["sectors"] := Map()
            Profiles[profileName] := profileData
        }
    }

    ActionConfig := DefaultConfig
    TotalSectors := MapCount(ActionConfig)

    if (TotalSectors = 0 && MapCount(Profiles) = 0)
        return FailLoad("未找到任何扇区定义（请在配置文件中添加数字键扇区或 profiles）")

    LastConfigModTime := FileGetTime(jsonFile, "M")

    ; 配置（重新）加载后同步隐藏窗口快捷键；函数在 Features 层，运行时已定义
    try RegisterHiddenWindowHotkey()

    return true
}

; ------------------------------------------------------------
; 从 {"1":{...},"2":{...}} 解析扇区
; ------------------------------------------------------------
LoadSectorsFromObj(obj) {
    sectors := Map()
    if (Type(obj) != "Map")
        return sectors

    maxKeyNum := 0
    for key in obj {
        k := String(key)
        if RegExMatch(k, "^\d+$") {
            n := Integer(k)
            if (n > maxKeyNum)
                maxKeyNum := n
        }
    }

    loop maxKeyNum {
        sec := String(A_Index)
        if !obj.Has(sec)
            continue
        secData := obj[sec]
        if !(Type(secData) = "Map")
            continue

        cfg := Map()
        cfg["Name"] := secData.Has("name") ? String(secData["name"]) : sec
        cfg["Type"] := secData.Has("type") ? String(secData["type"]) : ""
        cfg["Icon"] := secData.Has("icon") ? String(secData["icon"]) : ""

        if (cfg["Type"] = "run") {
            cfg["Target"] := secData.Has("target") ? String(secData["target"]) : ""
        } else if (cfg["Type"] = "menu") {
            cfg["Items"] := []
            if secData.Has("items") && Type(secData["items"]) = "Array" {
                for it in secData["items"] {
                    if (Type(it) != "Map" || !it.Has("text") || !it.Has("cmd"))
                        continue
                    entry := Map()
                    entry["text"] := String(it["text"])
                    entry["cmd"] := String(it["cmd"])
                    entry["icon"] := it.Has("icon") ? String(it["icon"]) : ""
                    cfg["Items"].Push(entry)
                }
            }
            if secData.Has("sub") && Type(secData["sub"]) = "Map"
                cfg["Sub"] := secData["sub"]
        } else if (cfg["Type"] = "function") {
            cfg["Function"] := secData.Has("function") ? String(secData["function"]) : ""
        }
        sectors[sec] := cfg
    }
    return sectors
}

; ------------------------------------------------------------
; Profile 匹配
; 支持 ahk_exe / ahk_class / ahk_title，多项用 | 分隔（OR），不区分大小写
; ------------------------------------------------------------
GetProcessNameByPid(pid) {
    global ProfilePidNameCache
    if (pid <= 0)
        return ""
    if ProfilePidNameCache.Has(pid)
        return ProfilePidNameCache[pid]
    name := ""
    try name := ProcessGetName(pid)
    catch
        name := ""
    if (ProfilePidNameCache.Count > 512)
        ProfilePidNameCache.Clear()
    ProfilePidNameCache[pid] := name
    return name
}

MatchAhkHandle(hwnd, ahkHandles, winTitle := "") {
    if (ahkHandles = "")
        return false

    for crit in StrSplit(ahkHandles, "|") {
        crit := Trim(crit)
        if (crit = "")
            continue

        if RegExMatch(crit, "i)^ahk_exe\s+(.+)$", &m) {
            target := Trim(m[1])
            try pid := WinGetPID("ahk_id " hwnd)
            catch
                continue
            name := GetProcessNameByPid(pid)
            if (name != "" && !StrCompare(name, target, 0))
                return true

        } else if RegExMatch(crit, "i)^ahk_class\s+(.+)$", &m) {
            target := Trim(m[1])
            try cls := WinGetClass("ahk_id " hwnd)
            catch
                continue
            if (!StrCompare(cls, target, 0))
                return true

        } else if RegExMatch(crit, "i)^ahk_title\s+(.+)$", &m) {
            ; V0.27 帮助里写了支持，实际未实现；V0.28 补齐为不区分大小写的包含匹配
            target := Trim(m[1])
            title := (winTitle != "") ? winTitle : (WinGetTitle("ahk_id " hwnd))
            if (title != "" && InStr(title, target, false) > 0)
                return true
        }
    }
    return false
}

; 根据当前前台窗口切换 Profile（只换引用，不做深拷贝）
GetCurrentProfileSectors() {
    global DefaultConfig, Profiles, CurrentProfile, ActionConfig, TotalSectors

    hwnd := 0
    title := ""
    try {
        hwnd := WinGetID("A")
        if hwnd
            title := WinGetTitle("ahk_id " hwnd)
    } catch {
        hwnd := 0
    }

    if (!hwnd) {
        ActionConfig := DefaultConfig
        TotalSectors := MapCount(ActionConfig)
        CurrentProfile := ""
        return
    }

    for profileName, profileData in Profiles {
        if MatchAhkHandle(hwnd, profileData["ahkHandles"], title) {
            ActionConfig := profileData["sectors"]
            TotalSectors := MapCount(ActionConfig)
            CurrentProfile := profileName
            return
        }
    }
    ActionConfig := DefaultConfig
    TotalSectors := MapCount(ActionConfig)
    CurrentProfile := ""
}

; 按名称手动切换 Profile
SwitchProfileByName(profileName, *) {
    global DefaultConfig, Profiles, CurrentProfile, ActionConfig, TotalSectors
    if (profileName = "" || profileName = "默认") {
        ActionConfig := DefaultConfig
        CurrentProfile := ""
    } else if Profiles.Has(profileName) {
        ActionConfig := Profiles[profileName]["sectors"]
        CurrentProfile := profileName
    } else {
        return false
    }
    TotalSectors := MapCount(ActionConfig)
    try RefreshMenuVisuals(false, true)
    try UpdateTrayStatus()
    return true
}

; ------------------------------------------------------------
; 图标索引基准迁移：1 基（V0.27）→ 0 基（V0.28，与 ExtractIconEx 一致）
; 只会执行一次：换算完成后在 Settings.json 写入 iconIndexBase: 0
; ------------------------------------------------------------
MigrateIconIndexBase(jsonObj) {
    global jsonFile

    if jsonObj.Has("iconIndexBase") && Integer(jsonObj["iconIndexBase"]) = 0
        return

    changed := 0
    for k, sec in jsonObj {
        if !RegExMatch(String(k), "^\d+$") || Type(sec) != "Map"
            continue

        if sec.Has("icon") {
            newSpec := ShiftIconSpec(sec["icon"], &shifted)
            if shifted {
                sec["icon"] := newSpec
                changed += 1
            }
        }
        if sec.Has("items") && Type(sec["items"]) = "Array" {
            for it in sec["items"] {
                if Type(it) != "Map" || !it.Has("icon")
                    continue
                newSpec := ShiftIconSpec(it["icon"], &shifted)
                if shifted {
                    it["icon"] := newSpec
                    changed += 1
                }
            }
        }
        if sec.Has("sub") && Type(sec["sub"]) = "Map" {
            for name, list in sec["sub"] {
                if Type(list) != "Array"
                    continue
                for it in list {
                    if Type(it) != "Map" || !it.Has("icon")
                        continue
                    newSpec := ShiftIconSpec(it["icon"], &shifted)
                    if shifted {
                        it["icon"] := newSpec
                        changed += 1
                    }
                }
            }
        }
    }

    jsonObj["iconIndexBase"] := 0

    try {
        text := Json.Stringify(jsonObj, true, 2)
        tmp := jsonFile ".tmp"
        if FileExist(tmp)
            FileDelete(tmp)
        FileAppend(text, tmp, "UTF-8")
        TREnsureDataDir()
        try FileCopy(jsonFile, TRBackupDir() "\Settings_迁移前备份.json", true)
        FileMove(tmp, jsonFile, true)

        if (changed > 0)
            ShowAppNotify("图标索引已换算", "已把 " changed " 处图标索引换算为 0 基"
                . "（0 = 文件中的第 1 个图标），图标外观保持不变。`n原配置已备份到 TRunner\Backup。",
                "info", 6000)
    } catch as e {
        try FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") "  图标索引迁移失败："
            . e.Message "`n", TRStatePath("error.log"), "UTF-8")
    }
}

; 换算单个 spec：完成时 shifted 为 true
ShiftIconSpec(spec, &shifted) {
    shifted := false
    s := Trim(String(spec))
    if (s = "")
        return spec

    norm := StrReplace(s, ",", ":")
    if RegExMatch(norm, "^(.+):(\d+)$", &m) {
        idx := Integer(m[2])
        if (idx > 0) {
            shifted := true
            return Trim(m[1]) ":" (idx - 1)
        }
    }
    return spec
}
