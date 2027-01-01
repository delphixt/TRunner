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
    "Sel", 0,
    "Bar", "")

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
    for it in ProfileMgrState["Items"]
        arr.Push(Map("name", it["name"], "ahkHandles", it["match"], "sectors", it["sectors"]))
    EditorState.ConfigData["profiles"] := arr
    EditorState.Modified := true
}

; ------------------------------------------------------------
; 案例方案：Chrome / WPS / Word-Excel。
; 打开场景方案窗口时若列表为空会自动给出（无需任何按钮）；
; 运行路径通过注册表 App Paths 与常见安装位置解析为本机真实路径，
; 解析不到时才落到常见猜测路径，用户可自行修改。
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

; WPS 的 ksolaunch.exe 常不在 App Paths 里：先直接解析，
; 再借 wps.exe 的安装目录倒推（...\WPS Office\office6\wps.exe → ...\WPS Office\ksolaunch.exe）
ResolveWpsLaunchPath() {
    candidates := [
        ResolveExePath("ksolaunch.exe"),
        "D:\Program Files\WPS Office\ksolaunch.exe",
        "C:\Program Files\Kingsoft\WPS Office\ksolaunch.exe",
        "C:\Program Files (x86)\Kingsoft\WPS Office\ksolaunch.exe"]
    p := FirstExisting(candidates*)
    if (p != "")
        return p
    wps := ResolveExePath("wps.exe")
    if (wps != "") {
        SplitPath(wps, , &dir)          ; ...\WPS Office\office6
        SplitPath(dir, , &parent)       ; ...\WPS Office
        if FileExist(parent "\ksolaunch.exe")
            return parent "\ksolaunch.exe"
        return wps   ; 找不到 ksolaunch 就直接启动文字组件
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

ProfileBuildExamples() {
    chromeExe := FirstExisting(
        ResolveExePath("chrome.exe"),
        "C:\Program Files\Google\Chrome\Application\chrome.exe",
        "C:\Program Files (x86)\Google\Chrome\Application\chrome.exe")
    wpsExe := ResolveWpsLaunchPath()
    wpsDir := ""
    if (wpsExe != "")
        SplitPath(wpsExe, , &wpsDir)     ; ...\WPS Office（或 office6）
    wpsOffice6 := (wpsExe != "" && InStr(wpsExe, "office6", false))
        ? wpsDir : (wpsDir != "" ? wpsDir "\office6" : "")

    wordExe := FirstExisting(
        ResolveExePath("WINWORD.EXE"),
        "C:\Program Files\Microsoft Office\root\Office16\WINWORD.EXE",
        "C:\Program Files (x86)\Microsoft Office\root\Office16\WINWORD.EXE",
        "C:\Program Files\Microsoft Office\Office16\WINWORD.EXE")
    excelExe := FirstExisting(
        ResolveExePath("EXCEL.EXE"),
        "C:\Program Files\Microsoft Office\root\Office16\EXCEL.EXE",
        "C:\Program Files (x86)\Microsoft Office\root\Office16\EXCEL.EXE",
        "C:\Program Files\Microsoft Office\Office16\EXCEL.EXE")

    chrome := Map(
        "name", "案例：Chrome 浏览器",
        "match", "ahk_exe chrome.exe",
        "sectors", Map(
            "1", ProfileExRun("打开浏览器", chromeExe = "" ? "C:\Program Files\Google\Chrome\Application\chrome.exe" : chromeExe),
            "2", ProfileExRun("恢复上次会话", chromeExe = "" ? "C:\Program Files\Google\Chrome\Application\chrome.exe" : chromeExe " --restore-last-session"),
            "3", ProfileExMenu("常用网站", [
                ProfileExItem("知乎", "https://www.zhihu.com"),
                ProfileExItem("哔哩哔哩", "https://www.bilibili.com"),
                ProfileExItem("必应搜索", "https://www.bing.com"),
                ProfileExItem("---", "---"),
                ProfileExItem("GitHub", "https://github.com")
            ])))

    wpsMain := (wpsExe = "") ? "D:\Program Files\WPS Office\ksolaunch.exe" : wpsExe
    wpsText := (wpsOffice6 != "") ? wpsOffice6 "\wps.exe" : ""
    wpsSheet := (wpsOffice6 != "") ? wpsOffice6 "\et.exe" : ""
    wpsSlide := (wpsOffice6 != "") ? wpsOffice6 "\wpp.exe" : ""
    wps := Map(
        "name", "案例：WPS 办公",
        "match", "ahk_exe wps.exe|ahk_exe et.exe|ahk_exe wpp.exe|ahk_exe ksolaunch.exe",
        "sectors", Map(
            "1", ProfileExRun("WPS 主程序", wpsMain),
            "2", ProfileExMenu("新建办公文档", [
                ProfileExItem("文字 (Word)", wpsText),
                ProfileExItem("表格 (Excel)", wpsSheet),
                ProfileExItem("演示 (PPT)", wpsSlide)
            ]),
            "3", Map("name", "切换窗口置顶", "type", "function", "function", "ToggleWindowAlwaysOnTop", "icon", "")))

    office := Map(
        "name", "案例：Word/Excel",
        "match", "ahk_exe winword.exe|ahk_exe excel.exe",
        "sectors", Map(
            "1", ProfileExRun("打开 Word", wordExe = "" ? "C:\Program Files\Microsoft Office\root\Office16\WINWORD.EXE" : wordExe),
            "2", ProfileExRun("打开 Excel", excelExe = "" ? "C:\Program Files\Microsoft Office\root\Office16\EXCEL.EXE" : excelExe),
            "3", ProfileExMenu("办公常用", [
                ProfileExItem("任务管理器", "function:OpenTaskManager"),
                ProfileExItem("记事本", "%SystemRoot%\System32\notepad.exe"),
                ProfileExItem("计算器", "%SystemRoot%\System32\calc.exe")
            ])))

    return [chrome, wps, office]
}

; 用户之前保存过的案例方案，其中的运行目标若在本机已失效（文件不存在），
; 重新用解析出的真实路径修复；用户已改好的有效目标一律不动。
ProfileRefreshExamplePaths(items) {
    examples := Map()
    for e in ProfileBuildExamples()
        examples[e["name"]] := e
    for it in items {
        if (Type(it) != "Map" || !examples.Has(it["name"]))
            continue
        ex := examples[it["name"]]
        if (Type(it["sectors"]) != "Map")
            continue
        for key, sec in it["sectors"] {
            if (Type(sec) != "Map" || !sec.Has("type") || sec["type"] != "run"
                || !sec.Has("target") || !ex["sectors"].Has(key))
                continue
            tgt := Trim(String(sec["target"]))
            if (tgt != "" && FileExist(ExpandEnvPath(tgt)))
                continue    ; 本机有效，不动
            newTgt := Trim(String(ex["sectors"][key]["target"]))
            if (newTgt != "")
                sec["target"] := newTgt
        }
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
    ; 列表为空时自动给出三个案例方案（Chrome/WPS/Word-Excel），
    ; 路径已按本机注册表解析为真实路径；用户点「保存」才会写入配置
    examplesSeeded := false
    if (ProfileMgrState["Items"].Length = 0) {
        ProfileMgrState["Items"] := ProfileBuildExamples()
        examplesSeeded := true
    } else {
        ProfileRefreshExamplePaths(ProfileMgrState["Items"])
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

    lv := g.Add("ListView", "x16 y40 w452 h372 Grid -Multi", ["方案名", "匹配条件", "扇区数"])
    ; 注意：本机 AHK 2.0.19 的 ListView 不支持 ItemSelect / ItemCheck 事件
    ; （会抛 "Invalid callback function"），实测可用的是 Click / DoubleClick / ItemEdit。
    lv.OnEvent("Click", (*) => (CommitProfileForm(), OnProfileSelChange(lv, lv.GetNext())))
    lv.OnEvent("DoubleClick", (*) => ProfileEditSectors())
    ProfileMgrState["LV"] := lv

    g.Add("Text", "x486 y40 w400", "方案名:")
    edtName := g.Add("Edit", "x486 y62 w390")
    ProfileMgrState["Name"] := edtName

    g.Add("Text", "x486 y96 w400", "匹配条件（多个用 | 分隔，任一命中即生效）:")
    edtMatch := g.Add("Edit", "x486 y118 w390 h96 Multi VScroll")
    ProfileMgrState["Match"] := edtMatch

    g.Add("Text", "x486 y222 w400 c666666",
        "写法：ahk_exe 进程名 / ahk_class 窗口类名 / ahk_title 标题片段" . "`n"
        . "例：ahk_exe Code.exe|ahk_class CabinetWClass" . "`n"
        . "进程名可在任务管理器「详细信息」里看，不区分大小写。")

    info := g.Add("Text", "x486 y292 w400 h34 c666666", "")
    ProfileMgrState["Info"] := info

    bSectors := g.Add("Button", "x486 y330 w190 h30", "编辑此方案扇区 →")
    bDefault := g.Add("Button", "x686 y330 w190 h30", "切回默认扇区")

    bNew := g.Add("Button", "x16 y424 w78", "新建")
    bCopy := g.Add("Button", "x+6 w78", "复制")
    bDel := g.Add("Button", "x+6 w78", "删除")
    bUp := g.Add("Button", "x+16 w78", "上移")
    bDown := g.Add("Button", "x+6 w78", "下移")
    bSave := g.Add("Button", "x+16 w96 Default", "保存")
    bClose := g.Add("Button", "x+6 w78", "关闭")

    bar := g.Add("Text", "x16 y460 w860 h26 c666666", "")
    ProfileMgrState["Bar"] := bar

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
    g.Show("w900 h520")

    if (ProfileMgrState["Items"].Length > 0) {
        lv.Modify(1, "Select Focus Vis")
        OnProfileSelChange(lv, 1)
        if examplesSeeded
            bar.Text := "已自动给出 Chrome / WPS / Word-Excel 三个案例方案，运行路径按本机注册表解析为真实位置；点「保存」写入配置后即自动生效。"
    } else {
        bar.Text := "还没有场景方案。点「新建」用当前扇区建一套（例如给 VS Code 单独一套）。"
    }
}

RefreshProfileList() {
    global ProfileMgrState
    lv := ProfileMgrState["LV"]
    if !IsObject(lv)
        return
    lv.Delete()
    idx := 0
    for it in ProfileMgrState["Items"] {
        idx += 1
        secs := it["sectors"]
        cnt := IsObject(secs) ? MapCount(secs) : 0
        lv.Add(, it["name"], it["match"], cnt)
    }
    lv.ModifyCol(1, 140)
    lv.ModifyCol(2, 240)
    lv.ModifyCol(3, 60)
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
    ProfileMgrState["Bar"].Text := ""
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
    ProfileMgrState["Items"].Push(Map("name", "新方案", "match", "ahk_exe ", "sectors", tpl))
    ProfileMgrState["Sel"] := ProfileMgrState["Items"].Length
    RefreshProfileList()
    ProfileMgrState["LV"].Modify(ProfileMgrState["Sel"], "Select Focus Vis")
    OnProfileSelChange(ProfileMgrState["LV"], ProfileMgrState["Sel"])
    try ProfileMgrState["Name"].Focus()
    ProfileMgrState["Bar"].Text := "已新建方案，请改名称、填匹配条件。"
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
    dup := Map("name", src["name"] " 副本", "match", src["match"], "sectors", DeepCopyObject(src["sectors"]))
    ProfileMgrState["Items"].InsertAt(row + 1, dup)
    ProfileMgrState["Sel"] := row + 1
    RefreshProfileList()
    ProfileMgrState["LV"].Modify(row + 1, "Select Focus Vis")
    OnProfileSelChange(ProfileMgrState["LV"], row + 1)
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
    ProfileMgrState["Bar"].Text := "已删除方案「" name "」（记得点「保存」写回配置文件）。"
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
    try EditorState.MainGui.Title := AppName " " AppVersion " - 配置设置（场景方案：" it["name"] "）"
    EditorState.Modified := true
    CloseProfileManager()
    ShowInlineToast(EditorState.MainGui, "已切换到方案「" it["name"] "」的扇区。改完点「保存配置」，切回默认请点「场景方案」里的「用默认扇区」。")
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
    try EditorState.MainGui.Title := AppName " " AppVersion " - 配置设置"
    if IsObject(ProfileMgrState["Info"])
        ProfileMgrState["Info"].Text := "已切回默认扇区"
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
        ShowInlineToast(ProfileMgrState["Gui"], err, 3200)
        return
    }

    SyncItemsToConfigData()

    ; 当前正编辑的方案被改名时，同步更新 EditingProfile；若该方案已被删除则清空
    if (prevRow >= 1 && prevRow <= ProfileMgrState["Items"].Length
        && ProfileMgrState["Items"][prevRow]["name"] != "")
        EditorState.EditingProfile := ProfileMgrState["Items"][prevRow]["name"]
    else if (prevRow = 0 && EditorState.EditingProfile != "")
        EditorState.EditingProfile := ""

    ProfileMgrState["Bar"].Text := "已写入内存，共 " ProfileMgrState["Items"].Length " 个方案。回到「配置设置」点「保存配置」落盘后约 2 秒自动生效，无需重载脚本。"
    ShowInlineToast(ProfileMgrState["Gui"], "场景方案已更新，保存配置后约 2 秒自动生效，无需重载脚本。", 3000)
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
    if IsObject(parent)
        try parent.Opt("-Disabled")
}