; ============================================================
; Editor/ProfileEditor.ahk — 场景方案（profiles）图形化管理
; ------------------------------------------------------------
; 配置文件（Settings.json）里的 profiles 是一个数组，每项：
;   { "name": "方案名",
;     "ahkHandles": "ahk_exe Code.exe|ahk_class Notepad",
;     "sectors": { "1": {...}, "2": {...} } }
; 运行时按 ahkHandles 匹配前台窗口（| 分隔，任一命中即可），
; 命中就换成这一套扇区；都不命中则用顶层数字键那套默认扇区。
;
; 本窗口负责：新建 / 复制 / 删除 / 上下移动 / 改匹配条件 /
; 把某个方案交给主编辑器去改它自己的扇区。
; ============================================================

ProfileMgrState := Map(
    "Gui", 0,
    "LV", "",
    "Items", [],
    "Parent", 0,
    "Name", "",
    "Match", "",
    "Info", "",
    "Sel", 0)

; JSON 往返做深拷贝：sectors 里是嵌套 Map / Array，浅拷贝会串改
DeepCopyObject(obj) {
    try
        return Json.Parse(Json.Stringify(obj, false))
    catch
        return Map()
}

; 配置文件里的 profiles 数组 → 内部可编辑列表
LoadProfilesIntoItems() {
    global EditorState
    items := []
    data := EditorState.ConfigData
    if (IsObject(data) && data.Has("profiles") && Type(data["profiles"]) = "Array") {
        for p in data["profiles"] {
            if (Type(p) != "Map")
                continue
            name := p.Has("name") ? Trim(String(p["name"])) : ""
            if (name = "")
                continue
            secs := (p.Has("sectors") && Type(p["sectors"]) = "Map") ? DeepCopyObject(p["sectors"]) : Map()
            items.Push(Map(
                "name", name,
                "match", p.Has("ahkHandles") ? String(p["ahkHandles"]) : "",
                "enabled", p.Has("enabled") ? (p["enabled"] ? true : false) : true,
                "sectors", secs))
        }
    }
    return items
}

; 把当前正在编辑的方案，把主编辑器里的扇区写回它的内存副本
SyncSectorsToProfileMemory() {
    global EditorState, ProfileMgrState
    if (EditorState.EditingProfile = "")
        return
    target := EditorState.EditingProfile
    for it in ProfileMgrState["Items"] {
        if (it["name"] = target) {
            it["sectors"] := DeepCopyObject(EditorState.Sectors)
            return
        }
    }
}

; 把内存 Items 写回 EditorState.ConfigData["profiles"]（不做校验，供
; 关闭窗口自动保存与 ProfileSaveAll 复用），使配置与界面内容始终一致
SyncItemsToConfigData() {
    global EditorState, ProfileMgrState
    arr := []
    for it in ProfileMgrState["Items"] {
        en := it.Has("enabled") ? (it["enabled"] ? true : false) : true
        arr.Push(Map("name", it["name"], "ahkHandles", it["match"], "enabled", en, "sectors", it["sectors"]))
    }
    EditorState.ConfigData["profiles"] := arr
    EditorState.Modified := true
}

; ------------------------------------------------------------
; 内置场景方案：Chrome 浏览器 / WPS 办公 / Word/Excel。
; 这三个场景是程序自带、开箱即用的，不再叫「案例」也不需要「插入」：
;   · 配置里没有 profiles 时，运行时（Core/Config.ahk）直接启用它们；
;   · 编辑器打开「场景方案」时列表为空也直接给出；
; 运行路径按本机实际安装位置解析（注册表 App Paths / 常见安装目录），
; 旧版保存过的「案例：…」方案在读取时自动改名并修复失效路径。
; ------------------------------------------------------------
; 从注册表 App Paths（HKLM/HKCU，含 32 位视图）解析 exe 的真实安装路径
ResolveExePath(exeName) {
    for root in ["HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\" exeName,
        "HKLM\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\App Paths\" exeName,
        "HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\" exeName] {
        try {
            p := Trim(RegRead(root))
            p := StrReplace(p, '"', '')
            if (p != "" && FileExist(p))
                return p
        }
    }
    return ""
}

; 返回第一个真实存在的路径；都找不到返回 ""
FirstExisting(paths*) {
    for p in paths {
        if (p != "" && FileExist(p))
            return p
    }
    return ""
}

; 解析 WPS 的 office6 目录。新版布局是 "...\WPS Office\<版本号>\office6"，
; 旧版直接在 "...\WPS Office\office6"；找不到返回 ""
ResolveWpsOffice6Dir() {
    roots := ["C:\Program Files\WPS Office", "D:\Program Files\WPS Office",
        "C:\Program Files (x86)\WPS Office", "D:\Program Files (x86)\WPS Office",
        "C:\Program Files\Kingsoft\WPS Office", "D:\Program Files\Kingsoft\WPS Office"]
    localApp := ""
    try localApp := EnvGet("LOCALAPPDATA")
    if (localApp != "")
        roots.Push(localApp "\Kingsoft\WPS Office")

    for root in roots {
        if FileExist(root "\office6\et.exe")
            return root "\office6"
        loop files, root "\*\office6\et.exe" {
            SplitPath(A_LoopFileFullPath, , &o6)
            return o6
        }
    }
    ; WPS 常把 WINWORD.EXE / EXCEL.EXE 的 App Paths 指向自己的 office6\wps.exe
    for exeName in ["wps.exe", "et.exe", "WINWORD.EXE", "EXCEL.EXE"] {
        p := ResolveExePath(exeName)
        if (p = "")
            continue
        SplitPath(p, , &d)
        if (FileExist(d "\wps.exe") && FileExist(d "\et.exe"))
            return d
    }
    return ""
}

; WPS 主启动器 ksolaunch.exe：优先 office6 的上级 / 同级目录里的
ResolveWpsLaunchExe(office6Dir := "") {
    if (office6Dir != "") {
        SplitPath(office6Dir, , &o6)        ; ...\<版本号>\office6（或 ...\office6）
        SplitPath(o6, , &verDir)            ; ...\<版本号>（或 ...\WPS Office）
        SplitPath(verDir, , &rootDir)       ; ...\WPS Office（旧版布局时是上上级）
        for d in [rootDir, verDir, o6] {
            if (d != "" && FileExist(d "\ksolaunch.exe"))
                return d "\ksolaunch.exe"
        }
    }
    return FirstExisting(ResolveExePath("ksolaunch.exe"),
        "D:\Program Files\WPS Office\ksolaunch.exe",
        "C:\Program Files\WPS Office\ksolaunch.exe",
        "C:\Program Files (x86)\WPS Office\ksolaunch.exe")
}

; 微软 Office 的 WINWORD.EXE / EXCEL.EXE。App Paths 可能被 WPS 抢占
; （指向 office6\wps.exe），所以解析结果必须文件名对得上才算数。
ResolveMsOfficeExe(exeName) {
    p := ResolveExePath(exeName)
    if (p != "") {
        SplitPath(p, &fn)
        if (StrLower(fn) = StrLower(exeName))
            return p
    }
    for base in ["C:\Program Files\Microsoft Office\root\Office16",
        "C:\Program Files (x86)\Microsoft Office\root\Office16",
        "C:\Program Files\Microsoft Office\Office16",
        "C:\Program Files (x86)\Microsoft Office\Office16"] {
        if FileExist(base "\" exeName)
            return base "\" exeName
    }
    return ""
}

ProfileExRun(name, target) {
    return Map("name", name, "type", "run", "target", target, "icon", "")
}

ProfileExMenu(name, items) {
    return Map("name", name, "type", "menu", "items", items, "sub", Map(), "icon", "")
}

ProfileExItem(text, cmd) {
    return Map("text", text, "cmd", cmd, "icon", "")
}

; 三个内置场景（每次调用都按本机当前安装位置重新解析路径）
BuildBuiltinScenarios() {
    chromeExe := FirstExisting(
        ResolveExePath("chrome.exe"),
        "C:\Program Files\Google\Chrome\Application\chrome.exe",
        "C:\Program Files (x86)\Google\Chrome\Application\chrome.exe")
    if (chromeExe = "")
        chromeExe := "C:\Program Files\Google\Chrome\Application\chrome.exe"

    office6 := ResolveWpsOffice6Dir()
    wpsText := (office6 != "") ? office6 "\wps.exe" : "D:\Program Files\WPS Office\office6\wps.exe"
    wpsSheet := (office6 != "") ? office6 "\et.exe" : "D:\Program Files\WPS Office\office6\et.exe"
    wpsSlide := (office6 != "") ? office6 "\wpp.exe" : "D:\Program Files\WPS Office\office6\wpp.exe"
    wpsLaunch := ResolveWpsLaunchExe(office6)
    if (wpsLaunch = "")
        wpsLaunch := "D:\Program Files\WPS Office\ksolaunch.exe"

    msWord := ResolveMsOfficeExe("WINWORD.EXE")
    msExcel := ResolveMsOfficeExe("EXCEL.EXE")
    wordExe := (msWord != "") ? msWord : wpsText      ; 没装微软 Office 时用 WPS 文字
    excelExe := (msExcel != "") ? msExcel : wpsSheet  ; 没装微软 Office 时用 WPS 表格

    chrome := Map(
        "name", "Chrome 浏览器",
        "match", "ahk_exe chrome.exe",
        "sectors", Map(
            "1", ProfileExRun("打开浏览器", chromeExe),
            "2", ProfileExRun("恢复上次会话", chromeExe " --restore-last-session"),
            "3", ProfileExMenu("常用网站", [
                ProfileExItem("知乎", "https://www.zhihu.com"),
                ProfileExItem("哔哩哔哩", "https://www.bilibili.com"),
                ProfileExItem("必应搜索", "https://www.bing.com"),
                ProfileExItem("---", "---"),
                ProfileExItem("GitHub", "https://github.com")
            ])))

    wps := Map(
        "name", "WPS 办公",
        "match", "ahk_exe ksolaunch.exe|ahk_exe wpp.exe",
        "sectors", Map(
            "1", ProfileExRun("WPS 主程序", wpsLaunch),
            "2", ProfileExMenu("新建办公文档", [
                ProfileExItem("文字 (Word)", wpsText),
                ProfileExItem("表格 (Excel)", wpsSheet),
                ProfileExItem("演示 (PPT)", wpsSlide)
            ]),
            "3", Map("name", "切换窗口置顶", "type", "function", "function", "ToggleWindowAlwaysOnTop", "icon", "")))

    office := Map(
        "name", "Word/Excel",
        "match", "ahk_exe winword.exe|ahk_exe excel.exe|ahk_exe wps.exe|ahk_exe et.exe",
        "sectors", Map(
            "1", ProfileExRun("打开 Word", wordExe),
            "2", ProfileExRun("打开 Excel", excelExe),
            "3", ProfileExMenu("办公常用", [
                ProfileExItem("任务管理器", "function:OpenTaskManager"),
                ProfileExItem("记事本", "%SystemRoot%\System32\notepad.exe"),
                ProfileExItem("计算器", "%SystemRoot%\System32\calc.exe")
            ])))

    return [chrome, wps, office]
}

; 内置场景 → 编辑器列表项（Item 结构：name / match / enabled / sectors）
BuiltinScenarioItems() {
    items := []
    for b in BuildBuiltinScenarios()
        items.Push(Map("name", b["name"], "match", b["match"], "enabled", true
            , "sectors", DeepCopyObject(b["sectors"])))
    return items
}

; 旧版内置案例的匹配条件（用于识别并迁移，避免覆盖用户自己改过的条件）
BuiltinLegacyMatch(name) {
    if (name = "WPS 办公")
        return "ahk_exe wps.exe|ahk_exe et.exe|ahk_exe wpp.exe|ahk_exe ksolaunch.exe"
    if (name = "Word/Excel")
        return "ahk_exe winword.exe|ahk_exe excel.exe"
    return ""
}

BuiltinMatchNeedsAlign(name, curMatch, wasLegacy) {
    if wasLegacy
        return true
    m := Trim(String(curMatch))
    if (m = "")
        return true
    legacy := BuiltinLegacyMatch(name)
    return (legacy != "" && StrLower(m) = StrLower(legacy))
}

; 本地命令的目标是否存在（URL / function: / 分隔线视为有效）
CmdTargetExists(cmd) {
    c := Trim(String(cmd))
    if (c = "" || c = "---")
        return true
    if RegExMatch(c, "i)^(https?://|function:|fn:|ql:|quicklaunch:)")
        return true
    p := RegExMatch(c, 'i)^(.+?\.(?:exe|lnk|bat|cmd|msc|ps1))(?:\s|$)', &m) ? m[1] : c
    return FileExist(ExpandEnvPath(p)) ? true : false
}

; 用内置场景扇区修复 rawSectors 中失效的运行目标与菜单项命令；
; 本机已存在 / 用户改好的有效目标一律保留。不新增或删除扇区。
RefreshSectorsAgainstBuiltin(rawSectors, builtinSectors) {
    if (Type(rawSectors) != "Map" || Type(builtinSectors) != "Map")
        return rawSectors
    for key, bSec in builtinSectors {
        if !rawSectors.Has(key)
            continue
        sec := rawSectors[key]
        if (Type(sec) != "Map" || Type(bSec) != "Map")
            continue
        if !sec.Has("type")
            sec["type"] := bSec.Has("type") ? bSec["type"] : "run"
        if (sec["type"] = "run" && bSec.Has("type") && bSec["type"] = "run") {
            tgt := sec.Has("target") ? Trim(String(sec["target"])) : ""
            if (tgt = "" || !CmdTargetExists(tgt))
                sec["target"] := bSec["target"]
        } else if (sec["type"] = "menu" && bSec.Has("type") && bSec["type"] = "menu"
            && sec.Has("items") && Type(sec["items"]) = "Array") {
            for i, bItem in bSec["items"] {
                if (i > sec["items"].Length)
                    break
                it := sec["items"][i]
                if (Type(it) != "Map" || !it.Has("cmd"))
                    continue
                if !CmdTargetExists(it["cmd"]) {
                    it["cmd"] := bItem["cmd"]
                    if (!it.Has("text") || Trim(String(it["text"])) = "" || it["text"] = "---")
                        it["text"] := bItem["text"]
                }
            }
        }
    }
    return rawSectors
}

; 整理配置里的 profiles 原始数组（name / ahkHandles / sectors，运行时 LoadConfig 用）：
; 旧名去「案例：」前缀；内置三场景对齐匹配条件；修复失效路径。
RefreshBuiltinProfileRaw(profileArr) {
    if (Type(profileArr) != "Array")
        return profileArr
    builtins := Map()
    for b in BuildBuiltinScenarios()
        builtins[b["name"]] := b

    for p in profileArr {
        if (Type(p) != "Map" || !p.Has("name"))
            continue
        rawName := Trim(String(p["name"]))
        wasLegacy := (StrLen(rawName) > 3 && SubStr(rawName, 1, 3) = "案例：")
        name := wasLegacy ? Trim(SubStr(rawName, 4)) : rawName
        if wasLegacy
            p["name"] := name
        if !builtins.Has(name)
            continue
        b := builtins[name]
        curMatch := p.Has("ahkHandles") ? String(p["ahkHandles"]) : ""
        if BuiltinMatchNeedsAlign(name, curMatch, wasLegacy)
            p["ahkHandles"] := b["match"]
        if (!p.Has("sectors") || Type(p["sectors"]) != "Map")
            p["sectors"] := DeepCopyObject(b["sectors"])
        else
            p["sectors"] := RefreshSectorsAgainstBuiltin(p["sectors"], b["sectors"])
        if !p.Has("enabled")
            p["enabled"] := true
    }
    return profileArr
}

; 编辑器列表项版本的同一套整理（Item：name / match / sectors）
ProfileRefreshBuiltinPaths(items) {
    builtins := Map()
    for b in BuildBuiltinScenarios()
        builtins[b["name"]] := b
    for it in items {
        if (Type(it) != "Map")
            continue
        rawName := Trim(String(it["name"]))
        wasLegacy := (StrLen(rawName) > 3 && SubStr(rawName, 1, 3) = "案例：")
        name := wasLegacy ? Trim(SubStr(rawName, 4)) : rawName
        if wasLegacy
            it["name"] := name
        if !builtins.Has(name)
            continue
        b := builtins[name]
        if BuiltinMatchNeedsAlign(name, it["match"], wasLegacy)
            it["match"] := b["match"]
        if (Type(it["sectors"]) != "Map")
            it["sectors"] := DeepCopyObject(b["sectors"])
        else
            it["sectors"] := RefreshSectorsAgainstBuiltin(it["sectors"], b["sectors"])
        if !it.Has("enabled")
            it["enabled"] := true
    }
}

; 运行时（Core/Config.ahk LoadConfig）在配置里没有任何 profiles 时调用：
; 直接把三个内置场景装进运行时 Profiles，开箱即用
SeedBuiltinProfilesRuntime() {
    global Profiles
    for b in BuildBuiltinScenarios() {
        name := b["name"]
        if Profiles.Has(name)
            continue
        Profiles[name] := Map("ahkHandles", b["match"], "enabled", true
            , "sectors", LoadSectorsFromObj(b["sectors"]))
    }
}

; 展开 %VAR% 环境变量（FileExist 不认识 %ProgramFiles% 这类写法）。
; 注意：AHK v2 的 RegExReplace 第 3 参只接受字符串，不支持函数回调，
; 所以这里用 RegExMatch + SubStr 循环逐个替换。
ExpandEnvPath(p) {
    out := String(p)
    pos := 1
    while (pos := RegExMatch(out, "%(\w+)%", &m, pos)) {
        v := ""
        try v := EnvGet(m[1])
        if (v = "") {
            pos += m.Len[0]      ; 无对应环境变量，跳过该处避免死循环
        } else {
            out := SubStr(out, 1, pos - 1) v SubStr(out, pos + m.Len[0])
            pos += StrLen(v)
        }
    }
    return out
}

; ------------------------------------------------------------
; 主窗口
; ------------------------------------------------------------
OpenProfileManager(*) {
    global EditorState, ProfileMgrState

    if !IsObject(EditorState.MainGui) {
        ShowInlineToast(0, "请先打开「配置设置」窗口，再从里面进入场景方案。")
        return
    }
    if IsObject(ProfileMgrState["Gui"]) && ProfileMgrState["Gui"] {
        try {
            if WinExist("ahk_id " ProfileMgrState["Gui"].Hwnd) {
                WinActivate("ahk_id " ProfileMgrState["Gui"].Hwnd)
                return
            }
        } catch {
        }
        ProfileMgrState["Gui"] := 0
    }

    ; 从配置载入方案列表；若主编辑器正编辑某个方案，把它的工作副本
    ; （可能尚未保存到配置文件）合并进新列表，避免反复打开丢内容
    ProfileMgrState["Items"] := LoadProfilesIntoItems()
    ; 三个内置场景（Chrome 浏览器 / WPS 办公 / Word/Excel）：
    ; 列表为空直接给出；已存在的（含旧版「案例：…」命名）自动改名并修复失效路径
    builtinSeeded := false
    if (ProfileMgrState["Items"].Length = 0) {
        ProfileMgrState["Items"] := BuiltinScenarioItems()
        builtinSeeded := true
    } else {
        ProfileRefreshBuiltinPaths(ProfileMgrState["Items"])
    }
    if (EditorState.EditingProfile != "") {
        loop ProfileMgrState["Items"].Length {
            if (ProfileMgrState["Items"][A_Index]["name"] = EditorState.EditingProfile) {
                ProfileMgrState["Items"][A_Index]["sectors"] := DeepCopyObject(EditorState.Sectors)
                break
            }
        }
    }

    parent := EditorState.MainGui
    parent.Opt("+Disabled")
    ProfileMgrState["Parent"] := parent

    g := Gui("+Resize", AppName " " AppVersion " - 场景方案")
    g.SetFont("s10", "微软雅黑")
    g.MarginX := 16
    g.MarginY := 12
    ProfileMgrState["Gui"] := g

    g.Add("Text", "x16 y12 w860 c444444",
        "一个「场景方案」= 一套扇区 + 一个匹配条件。前台窗口命中条件时圆盘换用这套扇区，都不命中就用默认扇区。")

    ; V0.43：启用状态改成本机 ListView 原生复选框（勾选列在最左「方案名」列内），
    ; 只在点击状态图标时读取勾选态写回内存项；与一键启动管理窗口同一套做法。
    lv := g.Add("ListView", "x16 y40 w452 h392 Grid -Multi Checked", ["方案名", "匹配条件", "扇区数"])
    ; 注意：本机 AHK 2.0.19 的 ListView 不支持 ItemSelect / ItemCheck 事件
    ; （会抛 "Invalid callback function"），实测可用的是 Click / DoubleClick / ItemEdit。
    lv.OnEvent("Click", ProfileLVClick)
    lv.OnEvent("DoubleClick", (*) => ProfileEditSectors())
    ProfileMgrState["LV"] := lv

    g.Add("Text", "x486 y40 w400", "方案名:")
    edtName := g.Add("Edit", "x486 y62 w390")
    ProfileMgrState["Name"] := edtName

    g.Add("Text", "x486 y96 w400", "匹配条件（多个用 | 分隔，任一命中即生效）:")
    edtMatch := g.Add("Edit", "x486 y118 w390 h80 Multi VScroll")
    ProfileMgrState["Match"] := edtMatch

    hintMatch := g.Add("Text", "x486 y204 w400 h48 c666666",
        "写法：ahk_exe 进程名 / ahk_class 窗口类名 / ahk_title 标题片段，多项用 | 分隔。" . "`n"
        . "例：ahk_exe Code.exe|ahk_class CabinetWClass（进程名见任务管理器「详细信息」）")
    hintMatch.SetFont("s9", "微软雅黑")
    hintMatch.Move(486, 204, 400, 48)

    info := g.Add("Text", "x486 y258 w400 h22 c666666", "")
    ProfileMgrState["Info"] := info

    bSectors := g.Add("Button", "x486 y286 w190 h30", "编辑此方案扇区 →")
    bDefault := g.Add("Button", "x686 y286 w190 h30", "切回默认扇区")

    ; 按钮说明：固定宽高 + s9 字号，四行足够不截断（V0.43 用户反馈最下一行被切）
    hintButtons := g.Add("Text", "x486 y326 w400 h92 c666666",
        "「编辑此方案扇区 →」：进入本方案的扇区编辑（主配置窗口标题会写明正在编辑哪个方案，改完点「保存配置」只写回本方案）。`n"
        . "「切回默认扇区」：退出方案编辑，列表切回默认扇区；本方案不会被删除，扇区原样保留，随时可再点「编辑此方案扇区 →」回来改。")
    hintButtons.SetFont("s9", "微软雅黑")
    hintButtons.Move(486, 326, 400, 92)

    bNew := g.Add("Button", "x16 y446 w78", "新建")
    bCopy := g.Add("Button", "x+6 w78", "复制")
    bDel := g.Add("Button", "x+6 w78", "删除")
    bUp := g.Add("Button", "x+16 w78", "上移")
    bDown := g.Add("Button", "x+6 w78", "下移")
    bSave := g.Add("Button", "x+16 w96 Default", "保存")
    bClose := g.Add("Button", "x+6 w78", "关闭")

    bNew.OnEvent("Click", (*) => ProfileNew())
    bCopy.OnEvent("Click", (*) => ProfileCopy())
    bDel.OnEvent("Click", (*) => ProfileDelete())
    bUp.OnEvent("Click", (*) => ProfileMoveUp())
    bDown.OnEvent("Click", (*) => ProfileMoveDown())
    bSectors.OnEvent("Click", (*) => ProfileEditSectors())
    bDefault.OnEvent("Click", (*) => ProfileEditDefault())
    bSave.OnEvent("Click", (*) => ProfileSaveAll())
    bClose.OnEvent("Click", (*) => CloseProfileManager())

    g.OnEvent("Close", (*) => CloseProfileManager())
    g.OnEvent("Escape", (*) => CloseProfileManager())

    RefreshProfileList()
    g.Show("w900 h500")

    if (ProfileMgrState["Items"].Length > 0) {
        lv.Modify(1, "Select Focus Vis")
        OnProfileSelChange(lv, 1)
        if builtinSeeded
            ShowInlineToast(g, "已直接给出三个内置场景：Chrome 浏览器 / WPS 办公 / Word/Excel（路径指向本机真实程序）。"
                . "勾选「方案名」列的复选框可同时启用多个；点「保存」立即写入配置并生效，无需重载脚本。", 3800)
    } else {
        ShowInlineToast(g, "还没有场景方案。点「新建」用当前扇区建一套（例如给 VS Code 单独一套）。", 3000)
    }
}

RefreshProfileList() {
    global ProfileMgrState
    lv := ProfileMgrState["LV"]
    if !IsObject(lv)
        return
    lv.Delete()
    for it in ProfileMgrState["Items"] {
        secs := it["sectors"]
        cnt := IsObject(secs) ? MapCount(secs) : 0
        en := it.Has("enabled") ? (it["enabled"] ? true : false) : true
        lv.Add(en ? "Check" : "-Check", it["name"], it["match"], cnt)
    }
    lv.ModifyCol(1, 150)
    lv.ModifyCol(2, 230)
    lv.ModifyCol(3, 60)
}

; 列表点击：
;   原生复选框点击后勾选态立即变化 → 与 Items[row]["enabled"] 比对即可知道这次
;   点击是否切换了启用，不依赖鼠标坐标命中检测（非交互会话 / 高 DPI 都稳）；
;   其它位置点击则提交右侧表单并把右侧切到选中行。
ProfileLVClick(lv, row, *) {
    global ProfileMgrState
    items := ProfileMgrState["Items"]
    if (row < 1 || row > items.Length)
        return
    CommitProfileForm()          ; 先把右侧表单写回之前选中的行
    it := items[row]
    checked := LVRowChecked(lv, row)
    wasEn := it.Has("enabled") ? (it["enabled"] ? true : false) : true
    if (checked != wasEn) {
        it["enabled"] := checked
        ShowInlineToast(ProfileMgrState["Gui"],
            "已" (checked ? "启用" : "停用") "方案「" it["name"] "」（点「保存」写回配置并立即生效）。", 2400)
    }
    sel := lv.GetNext()
    if (sel >= 1 && sel <= items.Length)
        OnProfileSelChange(lv, sel)
}

OnProfileSelChange(lv, row) {
    global ProfileMgrState
    if !row
        return
    ProfileMgrState["Sel"] := row
    it := ProfileMgrState["Items"][row]
    ProfileMgrState["Name"].Value := it["name"]
    ProfileMgrState["Match"].Value := it["match"]
    cnt := IsObject(it["sectors"]) ? MapCount(it["sectors"]) : 0
    ProfileMgrState["Info"].Text := "这套方案包含 " cnt " 个扇区"
        . (cnt = 0 ? "（空方案，圆盘会是空白，建议先「新建」而不是清空）" : "")
}

; 把右侧表单写回当前选中项（内存）
CommitProfileForm() {
    global ProfileMgrState
    row := ProfileMgrState["Sel"]
    if (row < 1 || row > ProfileMgrState["Items"].Length)
        return
    it := ProfileMgrState["Items"][row]
    it["name"] := Trim(ProfileMgrState["Name"].Value)
    it["match"] := Trim(ProfileMgrState["Match"].Value)
}

ValidateProfiles() {
    global ProfileMgrState
    seen := Map()
    idx := 0
    for it in ProfileMgrState["Items"] {
        idx += 1
        name := Trim(it["name"])
        if (name = "")
            return "第 " idx " 个方案的名称是空的。"
        low := StrLower(name)
        if seen.Has(low)
            return "方案名「" name "」重复了，请改一个。"
        seen[low] := true

        match := Trim(it["match"])
        if (match = "")
            return "方案「" name "」没有匹配条件，永远命中不了，请填一个。"
        for crit in StrSplit(match, "|") {
            crit := Trim(crit)
            if (crit = "")
                continue
            if !RegExMatch(crit, "i)^(ahk_exe|ahk_class|ahk_title)\s+\S")
                return "方案「" name "」的匹配条件「" crit "」写法不对，应以 ahk_exe / ahk_class / ahk_title 开头。"
        }
        if !IsObject(it["sectors"]) || MapCount(it["sectors"]) = 0
            return "方案「" name "」没有扇区，圆盘会是空白。请用它下面的「编辑此方案的扇区」补上。"
    }
    return ""
}

ProfileNew(*) {
    global ProfileMgrState, EditorState
    CommitProfileForm()
    ; 以当前主编辑器的扇区为模板
    tpl := DeepCopyObject(EditorState.Sectors)
    ProfileMgrState["Items"].Push(Map("name", "新方案", "match", "ahk_exe ", "enabled", true, "sectors", tpl))
    ProfileMgrState["Sel"] := ProfileMgrState["Items"].Length
    RefreshProfileList()
    ProfileMgrState["LV"].Modify(ProfileMgrState["Sel"], "Select Focus Vis")
    OnProfileSelChange(ProfileMgrState["LV"], ProfileMgrState["Sel"])
    try ProfileMgrState["Name"].Focus()
    ShowInlineToast(ProfileMgrState["Gui"], "已新建方案，请改名称、填匹配条件。", 2400)
}

ProfileCopy(*) {
    global ProfileMgrState
    row := ProfileMgrState["Sel"]
    if (row < 1 || row > ProfileMgrState["Items"].Length) {
        ShowInlineToast(ProfileMgrState["Gui"], "请先选中一个方案。")
        return
    }
    CommitProfileForm()
    src := ProfileMgrState["Items"][row]
    dup := Map("name", src["name"] " 副本", "match", src["match"]
        , "enabled", src.Has("enabled") ? (src["enabled"] ? true : false) : true
        , "sectors", DeepCopyObject(src["sectors"]))
    ProfileMgrState["Items"].InsertAt(row + 1, dup)
    ProfileMgrState["Sel"] := row + 1
    RefreshProfileList()
    ProfileMgrState["LV"].Modify(row + 1, "Select Focus Vis")
    OnProfileSelChange(ProfileMgrState["LV"], row + 1)
    ShowInlineToast(ProfileMgrState["Gui"], "已复制为「" dup["name"] "」，可继续修改名称与匹配条件。", 2400)
}

ProfileDelete(*) {
    global ProfileMgrState
    row := ProfileMgrState["Sel"]
    if (row < 1 || row > ProfileMgrState["Items"].Length) {
        ShowInlineToast(ProfileMgrState["Gui"], "请先选中一个方案。")
        return
    }
    name := ProfileMgrState["Items"][row]["name"]
    ProfileMgrState["Items"].RemoveAt(row)
    ProfileMgrState["Sel"] := Min(row, ProfileMgrState["Items"].Length)
    RefreshProfileList()
    ProfileMgrState["Name"].Value := ""
    ProfileMgrState["Match"].Value := ""
    ProfileMgrState["Info"].Text := ""
    if (ProfileMgrState["Sel"] >= 1)
        OnProfileSelChange(ProfileMgrState["LV"], ProfileMgrState["Sel"])
    ShowInlineToast(ProfileMgrState["Gui"], "已删除方案「" name "」（记得点「保存」写回配置文件）。", 2600)
}

ProfileMoveUp(*) {
    ProfileMoveInList(-1)
}

ProfileMoveDown(*) {
    ProfileMoveInList(1)
}

ProfileMoveInList(delta) {
    global ProfileMgrState
    row := ProfileMgrState["Sel"]
    n := ProfileMgrState["Items"].Length
    if (row < 1 || row > n)
        return
    target := row + delta
    if (target < 1 || target > n)
        return
    CommitProfileForm()
    tmp := ProfileMgrState["Items"][row]
    ProfileMgrState["Items"][row] := ProfileMgrState["Items"][target]
    ProfileMgrState["Items"][target] := tmp
    ProfileMgrState["Sel"] := target
    RefreshProfileList()
    ProfileMgrState["LV"].Modify(target, "Select Focus Vis")
}

; 把选中方案的扇区交给主编辑器改（主界面列表会换成这套扇区）
ProfileEditSectors(*) {
    global ProfileMgrState, EditorState
    row := ProfileMgrState["Sel"]
    if (row < 1 || row > ProfileMgrState["Items"].Length) {
        ShowInlineToast(ProfileMgrState["Gui"], "请先选中一个方案。")
        return
    }
    CommitProfileForm()
    it := ProfileMgrState["Items"][row]
    if !IsObject(it["sectors"]) || MapCount(it["sectors"]) = 0 {
        ShowInlineToast(ProfileMgrState["Gui"], "这套方案还没有扇区，先点「新建」生成一份再改。")
        return
    }

    ; 先把当前正在编辑的方案同步回它自己的内存副本
    SyncSectorsToProfileMemory()

    ; 若当前正在编辑默认扇区且未保存，先暂存工作副本，「切回默认扇区」时恢复
    if (EditorState.EditingProfile = "")
        EditorState.DefaultSectorsBackup := DeepCopyObject(EditorState.Sectors)

    EditorState.Sectors := DeepCopyObject(it["sectors"])
    EditorState.EditingProfile := it["name"]
    RefreshListView()
    UpdateConfigEditorTitle()
    EditorState.Modified := true
    CloseProfileManager()
    ShowInlineToast(EditorState.MainGui, "已切换到方案「" it["name"] "」的扇区。标题栏会显示正在编辑哪个方案的扇区；改完点「保存配置」，切回默认请再进「场景方案」点「切回默认扇区」。", 3600)
}

; 主界面「场景方案」按钮的副入口：退出方案编辑，回到默认扇区
ProfileEditDefault(*) {
    global EditorState, ProfileMgrState
    SyncSectorsToProfileMemory()
    ; 优先恢复进入方案编辑前暂存的默认扇区工作副本（含未保存的改动）
    if IsObject(EditorState.DefaultSectorsBackup) && MapCount(EditorState.DefaultSectorsBackup) > 0 {
        EditorState.Sectors := EditorState.DefaultSectorsBackup
    } else {
        EditorState.Sectors := ExtractSectors(EditorState.ConfigData)
    }
    EditorState.DefaultSectorsBackup := ""
    EditorState.EditingProfile := ""
    RefreshListView()
    UpdateConfigEditorTitle()
    ShowInlineToast(IsObject(ProfileMgrState["Gui"]) ? ProfileMgrState["Gui"] : EditorState.MainGui,
        "已切回默认扇区，列表现在编辑的是顶层扇区。", 2800)
}

; 托盘菜单入口：先拉起配置设置窗口，再进场景方案管理
OpenProfileManagerFromTray(*) {
    ShowConfigEditor()
    if IsObject(EditorState.MainGui)
        OpenProfileManager()
}

ProfileSaveAll(*) {
    global ProfileMgrState, EditorState
    ; 记住当前正被主编辑器编辑的方案所在行（表单改名后按名字就找不到了）
    prevRow := 0
    if (EditorState.EditingProfile != "") {
        loop ProfileMgrState["Items"].Length {
            if (ProfileMgrState["Items"][A_Index]["name"] = EditorState.EditingProfile) {
                prevRow := A_Index
                break
            }
        }
    }
    CommitProfileForm()

    err := ValidateProfiles()
    if (err != "") {
        OwnedMsgBox(ProfileMgrState["Gui"], "场景方案校验未通过：`n`n" err,
            AppName " " AppVersion " - 场景方案", "Icon!")
        return
    }

    SyncItemsToConfigData()

    ; 当前正编辑的方案被改名时，同步更新 EditingProfile；若该方案已被删除则清空
    if (prevRow >= 1 && prevRow <= ProfileMgrState["Items"].Length
        && ProfileMgrState["Items"][prevRow]["name"] != "")
        EditorState.EditingProfile := ProfileMgrState["Items"][prevRow]["name"]
    else if (prevRow = 0 && EditorState.EditingProfile != "")
        EditorState.EditingProfile := ""
    ; 方案改名后标题栏里的方案名也要跟着变
    UpdateConfigEditorTitle()

    ; 直接写入 Settings.json 并当场应用：不再需要回「配置设置」点保存，
    ; 也不需要重载脚本（ApplyConfigChangesInPlace 会重新加载配置、切换场景并刷新托盘菜单）
    if !SaveProfilesToDisk() {
        OwnedMsgBox(ProfileMgrState["Gui"],
            "场景方案写入配置文件失败（详情见 TRunner\error.log）。`n`n请检查 Settings.json 是否被占用后重试。",
            AppName " " AppVersion " - 场景方案", "IconX")
        return
    }

    enCount := 0
    for it in ProfileMgrState["Items"]
        if (it.Has("enabled") ? it["enabled"] : true)
            enCount += 1
    ShowInlineToast(ProfileMgrState["Gui"],
        "场景方案已保存并立即生效：共 " ProfileMgrState["Items"].Length " 个方案，其中 "
        . enCount " 个已启用（无需重载脚本）。", 3200)
}

; 把场景方案直接写入 Settings.json（备份 + 临时文件校验 + 原子覆盖），
; 并立即在当前进程应用（重新加载配置 → 切换场景 → 刷新托盘「场景方案」菜单）
SaveProfilesToDisk() {
    global ProfileMgrState, EditorState, jsonFile

    path := (EditorState.ConfigPath != "") ? EditorState.ConfigPath
        : ((jsonFile != "") ? jsonFile : A_ScriptDir "\Settings.json")
    temp := path ".tmp"

    try {
        ; 从磁盘重读最新配置，只替换 profiles 键，避免覆盖其他途径写盘的改动
        data := Json.Parse(FileRead(path, "UTF-8"))
        if (Type(data) != "Map")
            throw Error("配置文件顶层不是对象")

        arr := []
        for it in ProfileMgrState["Items"] {
            en := it.Has("enabled") ? (it["enabled"] ? true : false) : true
            arr.Push(Map("name", it["name"], "ahkHandles", it["match"], "enabled", en
                , "sectors", DeepCopyObject(it["sectors"])))
        }
        data["profiles"] := arr

        text := Json.Stringify(data, true, 2)
        if FileExist(temp)
            FileDelete(temp)
        FileAppend(text, temp, "UTF-8")

        check := Json.Parse(FileRead(temp, "UTF-8"))
        if (Type(check) != "Map")
            throw Error("临时配置校验失败")

        try EditorBackupFile(path)
        FileMove(temp, path, true)

        ; 同步配置编辑器内存副本，避免之后主窗口「保存配置」把旧 profiles 覆盖回去
        try EditorState.ConfigData["profiles"] := arr

        if !ApplyConfigChangesInPlace(true)
            return false
        return true
    } catch as e {
        try {
            if FileExist(temp)
                FileDelete(temp)
        }
        LogErrorExc("PROFILE", "save_failed", e)
        return false
    }
}

CloseProfileManager(*) {
    global ProfileMgrState
    g := ProfileMgrState["Gui"]
    parent := ProfileMgrState["Parent"]
    if !IsObject(g)
        return
    ; 关闭前自动提交：表单内容与方案列表写回内存配置，避免没点「保存」
    ; 就关闭导致刚才填的内容在下一次打开时丢失
    try {
        CommitProfileForm()
        SyncItemsToConfigData()
    }
    ProfileMgrState["Gui"] := 0
    try g.Destroy()
    if IsObject(parent) {
        try parent.Opt("-Disabled")
        ; 关闭后把主配置窗口带回前台（之前只解除禁用，窗口可能被压在别的窗口后面，看起来像"窗口消失"）
        try {
            if WinExist("ahk_id " parent.Hwnd) {
                parent.Show()
                WinActivate("ahk_id " parent.Hwnd)
            }
        }
    }
}