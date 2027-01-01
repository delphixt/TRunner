; ============================================================
; Core/Config.ahk — 配置加载、场景方案（Profile）匹配、扇区解析
;
; 当前实现要点：
;   1. 场景方案匹配支持 ahk_title 等条件，不区分大小写的包含匹配
;   2. 场景方案匹配缓存 pid→进程名，避免每次切窗重复查询
;   3. 外观包含 guideColor / guideAlpha / guideWidth / countdownBgAlpha 等配置项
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
    global QuickLaunchSchemes

    tLoad := A_TickCount

    FailLoad(msg) {
        LogError("CFG", "load_failed reload=" (isReload ? 1 : 0) " msg=" Log.Clean(msg))
        if isReload {
            ShowAppNotify("配置重载失败", msg, "error", 5200)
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

    ; 日志配置（logging 段可选）：级别 / 文件上限 / 保留份数 / 看门狗开关
    Log.Configure(jsonObj)

    ; --- 图标索引基准迁移（一次性，视觉不变）---
    ; 旧版把配置里的索引当作 1 基（ExtractIconEx 前先 -1），写 233 实际取到
    ; 第 233 个图标；当前统一为 0 基（与 ExtractIconEx、资源查看器一致）。
    ; 为了保持图标外观不变，这里把旧值 1..N 换算成 0..N-1 并写回配置，
    ; 同时打上 iconIndexBase=0 标记。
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
    ; 三个内置场景（Chrome 浏览器 / WPS 办公 / Word/Excel）：
    ; 旧版「案例：…」自动改名、匹配条件对齐、失效路径修复（保留有效/自定义项）
    Profiles := Map()
    CurrentProfile := ""
    if jsonObj.Has("profiles") && Type(jsonObj["profiles"]) = "Array" {
        try RefreshBuiltinProfileRaw(jsonObj["profiles"])
        for profileObj in jsonObj["profiles"] {
            if (Type(profileObj) != "Map" || !profileObj.Has("name"))
                continue
            profileName := String(profileObj["name"])
            if (profileName = "")
                continue
            profileData := Map()
            profileData["ahkHandles"] := profileObj.Has("ahkHandles") ? String(profileObj["ahkHandles"]) : ""
            ; enabled 缺省=true（兼容旧配置）；tray 菜单可多选启用，命中的方案才参与自动切换
            profileData["enabled"] := profileObj.Has("enabled") ? (profileObj["enabled"] ? true : false) : true
            if profileObj.Has("sectors") && Type(profileObj["sectors"]) = "Map"
                profileData["sectors"] := LoadSectorsFromObj(profileObj["sectors"])
            else
                profileData["sectors"] := Map()
            Profiles[profileName] := profileData
        }
    }
    ; 配置里完全没有可用场景方案时，直接启用内置三场景（开箱即用）
    if (MapCount(Profiles) = 0) {
        try SeedBuiltinProfilesRuntime()
        if (MapCount(Profiles) > 0)
            LogInfo("CFG", "builtin_profiles_enabled count=" MapCount(Profiles))
    }

    ; --- 一键启动方案（顶层 quickLaunchSchemes；兼容旧版 quickLaunch 扁平数组）---
    QuickLaunchSchemes := LoadQuickLaunchSchemes(jsonObj)

    ActionConfig := DefaultConfig
    TotalSectors := MapCount(ActionConfig)

    if (TotalSectors = 0 && MapCount(Profiles) = 0)
        return FailLoad("未找到任何扇区定义（请在配置文件中添加数字键扇区或 profiles）")

    LastConfigModTime := FileGetTime(jsonFile, "M")

    ; 配置（重新）加载后同步隐藏窗口快捷键；函数在 Features 层，运行时已定义
    try RegisterHiddenWindowHotkey()

    LogInfo("CFG", "config_loaded reload=" (isReload ? 1 : 0) " sectors=" TotalSectors
        . " default=" MapCount(DefaultConfig) " profiles=" MapCount(Profiles)
        . " elapsed=" (A_TickCount - tLoad) "ms loglevel=" Log.LevelName())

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
            ; 窗口标题条件：不区分大小写的包含匹配
            target := Trim(m[1])
            title := (winTitle != "") ? winTitle : (WinGetTitle("ahk_id " hwnd))
            if (title != "" && InStr(title, target, false) > 0)
                return true
        }
    }
    return false
}

; 根据当前前台窗口切换 Profile（只换引用，不做深拷贝）
; targetHwnd 仅供诊断/自检传入指定窗口；正常调用不传，取当前前台窗口
GetCurrentProfileSectors(targetHwnd := 0) {
    global DefaultConfig, Profiles, CurrentProfile, ActionConfig, TotalSectors

    hwnd := targetHwnd
    title := ""
    try {
        if !hwnd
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
        if (profileData.Has("enabled") && !profileData["enabled"])
            continue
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

; 按名称手动切换 Profile（临时覆盖自动匹配，直到下一次窗口匹配重新计算）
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
; 场景方案启用开关（可同时启用多个，命中哪个用哪套；切换即写盘并立即生效）
; ------------------------------------------------------------
ToggleProfileEnabled(profileName, *) {
    global Profiles
    if !Profiles.Has(profileName)
        return false
    cur := Profiles[profileName].Has("enabled") ? (Profiles[profileName]["enabled"] ? true : false) : true
    Profiles[profileName]["enabled"] := !cur
    return CommitProfileEnabledChange(profileName " enabled=" (cur ? 0 : 1))
}

SetAllProfilesEnabled(flag, *) {
    global Profiles
    for name, pd in Profiles
        pd["enabled"] := flag ? true : false
    return CommitProfileEnabledChange("all enabled=" (flag ? 1 : 0))
}

CommitProfileEnabledChange(logWhat) {
    global CurrentProfile
    try PersistProfileEnabledFlags()
    catch as e
        LogErrorExc("CFG", "profile_enabled_save_failed", e)
    GetCurrentProfileSectors()
    try RefreshMenuVisuals(false, true)
    try UpdateTrayStatus()
    LogInfo("CFG", "profile_enabled " logWhat " active=" (CurrentProfile = "" ? "默认" : CurrentProfile))
    return true
}

; 把运行期 Profiles 的 enabled 开关写回 Settings.json（配置里没有 profiles 时补写内置三场景）
PersistProfileEnabledFlags() {
    global Profiles, jsonFile, LastConfigModTime

    path := (jsonFile != "") ? jsonFile : A_ScriptDir "\Settings.json"
    data := Map()
    try data := Json.Parse(FileRead(path, "UTF-8"))
    catch as e
        throw Error("读取配置失败：" e.Message)
    if (Type(data) != "Map")
        throw Error("配置顶层不是对象")

    arr := []
    if data.Has("profiles") && Type(data["profiles"]) = "Array" {
        for p in data["profiles"] {
            if (Type(p) != "Map")
                continue
            pn := p.Has("name") ? Trim(String(p["name"])) : ""
            ; 旧「案例：」前缀先与运行时对齐，避免写回两份
            if (StrLen(pn) > 3 && SubStr(pn, 1, 3) = "案例：" && !Profiles.Has(pn)) {
                fixed := Trim(SubStr(pn, 4))
                if Profiles.Has(fixed) {
                    p["name"] := fixed
                    pn := fixed
                }
            }
            if Profiles.Has(pn)
                p["enabled"] := Profiles[pn]["enabled"] ? true : false
            arr.Push(p)
        }
    }
    ; 运行时存在但配置文件里没有的方案（如无 profiles 时自动装填的内置场景）补进去
    ; 注意：运行期 sector 是首字母大写结构（Name/Target…），写盘必须用配置原始小写结构，
    ; 所以内置方案从 BuiltinScenarioItems() 取原始扇区，而不是直接写运行时 map。
    rawBuiltins := Map()
    for name, pd in Profiles {
        found := false
        for p in arr {
            if (p.Has("name") && Trim(String(p["name"])) = name) {
                found := true
                break
            }
        }
        if found
            continue
        if (rawBuiltins.Count = 0) {
            try {
                for bit in BuiltinScenarioItems()
                    rawBuiltins[bit["name"]] := bit["sectors"]
            } catch {
            }
        }
        if rawBuiltins.Has(name)
            arr.Push(Map("name", name, "ahkHandles", pd["ahkHandles"]
                , "enabled", pd["enabled"] ? true : false, "sectors", rawBuiltins[name]))
    }
    data["profiles"] := arr

    text := Json.Stringify(data, true, 2)
    tmp := path ".tmp"
    if FileExist(tmp)
        try FileDelete(tmp)
    FileAppend(text, tmp, "UTF-8")
    check := Json.Parse(FileRead(tmp, "UTF-8"))
    if (Type(check) != "Map")
        throw Error("临时配置校验失败")
    try EditorBackupFile(path)
    FileMove(tmp, path, true)
    LastConfigModTime := FileGetTime(path, "M")

    ; 同步配置编辑器的内存副本，防止随后在编辑器里点「保存配置」把 enabled 覆盖回旧值
    try {
        if Type(EditorState.ConfigData) = "Map"
            EditorState.ConfigData["profiles"] := arr
    }
}

; ------------------------------------------------------------
; 一键启动方案：
;   新结构（V0.43+）顶层 quickLaunchSchemes = [ { "name": "方案A", "items": [ ... ] } ]
;   旧结构（兼容读取）顶层 quickLaunch = [ {name,path,args,enabled} ]，视为「默认方案」
;   每项：{ "name": "显示名称", "path": "程序/快捷方式/文件路径", "args": "启动参数", "enabled": true }
;   兼容 enabled 写 1/0、true/false、字符串；路径为空的项直接忽略
;   返回 [{name, items:[{name,path,args,enabled}]}]
; ------------------------------------------------------------
LoadQuickLaunchSchemes(obj) {
    global QuickLaunchLegacySchemeName
    schemes := []
    if !(Type(obj) = "Map")
        return schemes

    if obj.Has("quickLaunchSchemes") && Type(obj["quickLaunchSchemes"]) = "Array" {
        seen := Map()
        idx := 0
        for sc in obj["quickLaunchSchemes"] {
            if (Type(sc) != "Map")
                continue
            idx += 1
            name := sc.Has("name") ? Trim(String(sc["name"])) : ""
            if (name = "")
                name := "方案" idx
            base := name
            n := 2
            while seen.Has(StrLower(name)) {
                name := base " " n
                n += 1
            }
            seen[StrLower(name)] := true
            items := (sc.Has("items") && Type(sc["items"]) = "Array") ? ParseQuickLaunchItems(sc["items"]) : []
            schemes.Push(Map("name", name, "items", items))
        }
        return schemes
    }

    ; 旧版扁平数组：当作单个「默认方案」
    if obj.Has("quickLaunch") && Type(obj["quickLaunch"]) = "Array" {
        items := ParseQuickLaunchItems(obj["quickLaunch"])
        if (items.Length > 0)
            return [Map("name", QuickLaunchLegacySchemeName, "items", items)]
    }
    return schemes
}

; 旧接口（仅兼容旧自检/调用方）：返回第一个方案的项
LoadQuickLaunchItems(obj) {
    schemes := LoadQuickLaunchSchemes(obj)
    return (schemes.Length > 0) ? schemes[1]["items"] : []
}

; 解析单个方案的待启动程序数组
ParseQuickLaunchItems(arr) {
    items := []
    if !(Type(arr) = "Array")
        return items
    for it in arr {
        if (Type(it) != "Map")
            continue
        path := it.Has("path") ? Trim(String(it["path"])) : ""
        if (path = "")
            continue
        name := it.Has("name") ? Trim(String(it["name"])) : ""
        if (name = "") {
            SplitPath(path, &fileName)
            name := fileName
        }
        args := it.Has("args") ? String(it["args"]) : ""
        enabled := true
        if it.Has("enabled") {
            v := it["enabled"]
            if (Type(v) = "Integer")
                enabled := v ? true : false
            else if (Type(v) = "String") {
                sv := StrLower(Trim(v))
                enabled := !(sv = "" || sv = "0" || sv = "false")
            }
        }
        items.Push(Map("name", name, "path", path, "args", args, "enabled", enabled))
    }
    return items
}

; ------------------------------------------------------------
; 图标索引基准迁移：旧 1 基 → 当前 0 基（与 ExtractIconEx 一致）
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
