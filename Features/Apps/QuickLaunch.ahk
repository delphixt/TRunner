; ============================================================
; Features/Apps/QuickLaunch.ahk — 托盘「一键启动」多方案子菜单与待启动程序管理
;
; 入口：托盘右键菜单 →「一键启动」子菜单
;   单方案：▶ 立即启动 + 各程序勾选 + 管理待启动程序…
;   多方案：每个方案一个子菜单（▶ 立即启动方案 + 各程序勾选），底部统一「管理待启动程序…」
;   扇区 / 菜单项命令：ql:方案名（别名 quicklaunch:方案名）启动该方案里已勾选的程序
;
; 配置保存在 Settings.json 顶层 quickLaunchSchemes 数组：
;   [ { "name": "方案A", "items": [ { "name": "显示名", "path": "exe/lnk/文件路径",
;       "args": "启动参数", "enabled": 1 } ] } ]
; 旧版顶层 quickLaunch 扁平数组（单个方案）仍可读取：自动视为「默认方案」；
; 保存时改写成 quickLaunchSchemes 并移除旧 quickLaunch 键。
; 保存后调用 ApplyConfigChangesInPlace 立即生效并原地刷新托盘菜单。
; ============================================================

QuickLaunchLegacySchemeName := "默认方案"

BuildQuickLaunchMenu() {
    global QuickLaunchMenu
    if !IsObject(QuickLaunchMenu)
        QuickLaunchMenu := Menu()
    RefreshQuickLaunchMenu()
    return QuickLaunchMenu
}

; 原地重建子菜单内容（保持托盘菜单项顺序不变）
RefreshQuickLaunchMenu() {
    global QuickLaunchMenu, QuickLaunchSchemes

    if !IsObject(QuickLaunchMenu)
        return
    try QuickLaunchMenu.Delete()

    if (QuickLaunchSchemes.Length = 0) {
        emptyLabel := "（尚未添加启动方案）"
        QuickLaunchMenu.Add(emptyLabel, (*) => 0)
        try QuickLaunchMenu.Disable(emptyLabel)
        QuickLaunchMenu.Add()
        QuickLaunchMenu.Add("管理待启动程序…", (*) => ShowQuickLaunchManager())
        return
    }

    ; 只有一个方案时保持旧版扁平外观，减少升级后的操作变化
    if (QuickLaunchSchemes.Length = 1) {
        sc := QuickLaunchSchemes[1]
        QuickLaunchMenu.Add("▶ 立即启动", LaunchQuickLaunchScheme.Bind(sc["name"]))
        try QuickLaunchMenu.SetIcon("▶ 立即启动", "imageres.dll", 281)
        QuickLaunchMenu.Add()
        AddQuickLaunchItemsToMenu(QuickLaunchMenu, sc, 1)
        QuickLaunchMenu.Add()
        QuickLaunchMenu.Add("管理待启动程序…", (*) => ShowQuickLaunchManager())
        return
    }

    ; 多个方案：每个方案一个子菜单（子菜单名 = 方案名，供 ql:方案名 对应）
    for sIdx, sc in QuickLaunchSchemes {
        sub := Menu()
        sub.Add("▶ 立即启动方案", LaunchQuickLaunchScheme.Bind(sc["name"]))
        try sub.SetIcon("▶ 立即启动方案", "imageres.dll", 281)
        sub.Add()
        AddQuickLaunchItemsToMenu(sub, sc, sIdx)
        QuickLaunchMenu.Add(sc["name"], sub)
    }
    QuickLaunchMenu.Add()
    QuickLaunchMenu.Add("管理待启动程序…", (*) => ShowQuickLaunchManager())
}

; 把一个方案里的程序项加进菜单（同名自动加序号，勾选状态与配置一致）
AddQuickLaunchItemsToMenu(menuObj, scheme, schemeIdx) {
    used := Map()
    any := false
    for idx, item in scheme["items"] {
        path := Trim(String(item["path"]))
        if (path = "")
            continue
        any := true
        label := Trim(String(item["name"]))
        if (label = "")
            label := path
        base := label
        n := 2
        while used.Has(StrLower(label)) {
            label := base " (" n ")"
            n += 1
        }
        used[StrLower(label)] := 1

        menuObj.Add(label, ToggleQuickLaunchItem.Bind(schemeIdx, idx))
        if (item["enabled"]) {
            try menuObj.Check(label)
        } else {
            try menuObj.Uncheck(label)
        }
    }
    if !any {
        emptyLabel := "（尚未添加待启动程序）"
        menuObj.Add(emptyLabel, (*) => 0)
        try menuObj.Disable(emptyLabel)
    }
}

; 子菜单点击程序项：切换是否参与该方案的「立即启动」，并立即写回配置。
; 说明：AHK 菜单项点击后菜单关闭是 Windows 系统行为，回调里无法保持打开；
; 需要连续调整勾选时，请用「管理待启动程序」窗口——列表每行左侧有复选框，
; 勾选状态与托盘子菜单一致，保存后立即生效。
ToggleQuickLaunchItem(schemeIdx, idx, *) {
    global QuickLaunchSchemes
    if (schemeIdx < 1 || schemeIdx > QuickLaunchSchemes.Length)
        return
    items := QuickLaunchSchemes[schemeIdx]["items"]
    if (idx < 1 || idx > items.Length)
        return
    items[idx]["enabled"] := !items[idx]["enabled"]
    if !SaveQuickLaunchConfig() {
        items[idx]["enabled"] := !items[idx]["enabled"]
        return
    }
    StatusOrRefresh()
}

StatusOrRefresh() {
    try UpdateTrayStatus()
    catch
        RefreshQuickLaunchMenu()
}

; 启动所有方案里已勾选的程序（兼容旧的内置函数 / 扇区 function:LaunchQuickLaunchAll）
LaunchQuickLaunchAll(*) {
    global QuickLaunchSchemes
    targets := []
    for sc in QuickLaunchSchemes {
        for item in sc["items"] {
            if (item["enabled"] && Trim(String(item["path"])) != "")
                targets.Push(item)
        }
    }
    LaunchQuickLaunchTargets(targets, "全部方案")
}

; 启动指定方案里已勾选的程序；供托盘菜单与 ql:方案名 命令调用
LaunchQuickLaunchScheme(schemeName, *) {
    global QuickLaunchSchemes

    want := Trim(String(schemeName))
    sc := ""
    if (want != "") {
        for s in QuickLaunchSchemes {
            if (StrLower(Trim(String(s["name"]))) = StrLower(want)) {
                sc := s
                break
            }
        }
    }
    if !IsObject(sc) {
        msg := (want = "")
            ? "没有指定启动方案名。请在扇区或菜单项里写成 ql:方案名（例如 ql:方案A）。"
            : "找不到启动方案「" want "」。请在「管理待启动程序」里确认方案名，或把扇区/菜单项命令改成 ql:方案名。"
        LogError("QUICKLAUNCH", "scheme_not_found name=" Log.Clean(want))
        ShowAppNotify("一键启动", msg, "error", 4600)
        return
    }

    targets := []
    for item in sc["items"] {
        if (item["enabled"] && Trim(String(item["path"])) != "")
            targets.Push(item)
    }
    LaunchQuickLaunchTargets(targets, "方案「" sc["name"] "」")
}

LaunchQuickLaunchTargets(targets, scopeLabel := "") {
    prefix := (scopeLabel = "") ? "" : scopeLabel "："

    if (targets.Length = 0) {
        ShowAppNotify("一键启动",
            prefix "没有已启用的待启动程序。`n在托盘「一键启动」里勾选，或打开「管理待启动程序…」添加。",
            "info", 3600)
        return
    }

    okCount := 0
    failNames := ""
    for item in targets {
        try {
            RunQuickLaunchItem(item)
            okCount += 1
        } catch as e {
            failNames .= (failNames = "" ? "" : "、") item["name"]
            LogErrorExc("QUICKLAUNCH", "launch_failed name=" Log.Clean(item["name"])
                . " path=" Log.Clean(item["path"]), e)
        }
    }
    LogInfo("QUICKLAUNCH", "launch scope=" Log.Clean(scopeLabel) " total=" targets.Length " ok=" okCount
        . " failed=" (targets.Length - okCount))

    if (failNames = "")
        ShowAppNotify("一键启动", prefix "已启动 " okCount " 个程序。", "ok", 2600)
    else
        ShowAppNotify("一键启动", prefix "已启动 " okCount " 个，失败 " (targets.Length - okCount) " 个：" failNames,
            "error", 4200)
}

RunQuickLaunchItem(item) {
    path := ExpandEnvVars(Trim(String(item["path"])))
    if (path = "")
        throw Error("程序路径为空")
    args := Trim(String(item["args"]))
    if FileExist(path) {
        cmd := '"' path '"'
        if (args != "")
            cmd .= " " args
        Run(cmd)
    } else {
        RunUserCommand(args = "" ? path : path " " args)
    }
}

QuickLaunchItemsToArray(items) {
    arr := []
    for item in items {
        arr.Push(Map(
            "name", Trim(String(item["name"])),
            "path", Trim(String(item["path"])),
            "args", String(item["args"]),
            "enabled", item["enabled"] ? 1 : 0
        ))
    }
    return arr
}

QuickLaunchSchemesToArray(schemes) {
    arr := []
    for sc in schemes {
        arr.Push(Map(
            "name", Trim(String(sc["name"])),
            "items", QuickLaunchItemsToArray(sc["items"])
        ))
    }
    return arr
}

; 写回 Settings.json（写 quickLaunchSchemes，并清掉旧版顶层 quickLaunch 键），并立即生效。
; ownerGui 非 0 时（管理窗口点保存）保存失败按约定弹出错弹窗；否则走右下角错误通知条。
SaveQuickLaunchConfig(schemesOverride := "", ownerGui := 0) {
    global jsonFile, QuickLaunchSchemes

    schemes := IsObject(schemesOverride) ? schemesOverride : QuickLaunchSchemes
    path := (jsonFile != "") ? jsonFile : A_ScriptDir "\Settings.json"
    temp := path ".tmp"

    try {
        data := Json.Parse(FileRead(path, "UTF-8"))
        if (Type(data) != "Map")
            throw Error("配置文件顶层不是对象")
        arr := QuickLaunchSchemesToArray(schemes)
        if (arr.Length > 0)
            data["quickLaunchSchemes"] := arr
        else
            try data.Delete("quickLaunchSchemes")
        try data.Delete("quickLaunch")      ; 已迁移为新结构，旧键不再保留

        text := Json.Stringify(data, true, 2)
        if FileExist(temp)
            FileDelete(temp)
        FileAppend(text, temp, "UTF-8")

        check := Json.Parse(FileRead(temp, "UTF-8"))
        if (Type(check) != "Map")
            throw Error("临时配置校验失败")

        try EditorBackupFile(path)
        FileMove(temp, path, true)

        ; 若配置编辑器正开着，同步它内存里的副本，避免之后保存时把一键启动覆盖掉
        try {
            if (Type(EditorState.ConfigData) = "Map") {
                if (arr.Length > 0)
                    EditorState.ConfigData["quickLaunchSchemes"] := arr
                else
                    try EditorState.ConfigData.Delete("quickLaunchSchemes")
                try EditorState.ConfigData.Delete("quickLaunch")
            }
        }

        if !ApplyConfigChangesInPlace(true)
            return false
        return true
    } catch as e {
        try {
            if FileExist(temp)
                FileDelete(temp)
        }
        LogErrorExc("QUICKLAUNCH", "save_failed", e)
        if IsObject(ownerGui) {
            OwnedMsgBox(ownerGui,
                "一键启动配置保存失败：`n`n" e.Message "`n`n详情见 TRunner\error.log，请检查 Settings.json 是否被占用后重试。",
                AppName " " AppVersion " - 管理待启动程序", "IconX")
        } else {
            ShowAppNotify("一键启动", "保存失败：" e.Message, "error", 4200)
        }
        return false
    }
}

; ============================================================
; 管理窗口（多方案）
; ============================================================
ShowQuickLaunchManager(*) {
    global QuickLaunchMgrGui, QuickLaunchSchemes

    if IsObject(QuickLaunchMgrGui) {
        try {
            if WinExist("ahk_id " QuickLaunchMgrGui.Hwnd) {
                WinActivate("ahk_id " QuickLaunchMgrGui.Hwnd)
                return
            }
        } catch
            QuickLaunchMgrGui := ""
    }

    ; 工作副本：只有点「保存」才写盘
    work := []
    for sc in QuickLaunchSchemes {
        itemsCopy := []
        for it in sc["items"]
            itemsCopy.Push(Map("name", it["name"], "path", it["path"], "args", it["args"]
                , "enabled", it["enabled"] ? true : false))
        work.Push(Map("name", sc["name"], "items", itemsCopy))
    }
    if (work.Length = 0)
        work.Push(Map("name", "方案A", "items", []))
    curScheme := 1

    g := Gui("", "管理待启动程序 - " AppName " " AppVersion)
    g.SetFont("s10", "微软雅黑")
    QuickLaunchMgrGui := g

    ; ---- 方案行 ----
    g.Add("Text", "x14 y17 w66", "启动方案:")
    cbScheme := g.Add("ComboBox", "x84 y14 w210 ReadOnly", [])
    btnSchemeNew := g.Add("Button", "x302 y13 w92 h26", "新建方案…")
    btnSchemeRen := g.Add("Button", "x400 y13 w92 h26", "重命名…")
    btnSchemeDel := g.Add("Button", "x498 y13 w92 h26", "删除方案")
    lblSchemeInfo := g.Add("Text", "x604 y18 w210 c666666", "")

    ; ---- 说明（静态说明文字，固定高度避让换行）----
    hint := g.Add("Text", "x14 y48 w792 h56 c666666",
        "左侧复选框：勾选 = 该程序参与本方案的「立即启动」；与托盘「一键启动」子菜单勾选状态一致，点「保存」立即生效。`n"
        . "就地编辑：单击已选中行的单元格（或双击任意单元格）修改，回车确认，Esc 取消。`n"
        . "在扇区或菜单项命令里填写 ql:方案名（例如 ql:方案A）即可一键启动对应方案里已勾选的程序。")
    hint.SetFont("s9", "微软雅黑")
    hint.Move(14, 48, 792, 56)

    lv := g.Add("ListView", "x14 y112 w792 h292 Grid Checked", ["名称", "程序/路径", "启动参数"])
    PopulateQuickLaunchLV(lv, work[curScheme]["items"])

    ; 就地编辑用的浮动输入框：平时隐藏，编辑时移到目标单元格上方
    cellEd := g.Add("Edit", "x0 y0 w0 h0 Hidden")
    editRow := 0
    editCol := 0
    prevSelRow := 0

    btnAdd := g.Add("Button", "x14 y416 w110 h28", "添加程序…")
    btnEdit := g.Add("Button", "x132 y416 w80 h28", "编辑…")
    btnDel := g.Add("Button", "x220 y416 w70 h28", "删除")
    btnUp := g.Add("Button", "x306 y416 w70 h28", "上移")
    btnDown := g.Add("Button", "x384 y416 w70 h28", "下移")

    btnSave := g.Add("Button", "x14 y456 w90 h28", "保存")
    btnCancel := g.Add("Button", "x112 y456 w90 h28", "取消")

    tip := g.Add("Text", "x14 y496 w792 h20 c666666",
        "提示：托盘子菜单按各方案分别勾选；扇区/菜单项写 ql:方案名 启动对应方案；重命名方案后请同步修改相关扇区命令。")
    tip.SetFont("s9", "微软雅黑")

    ; 隐藏的默认按钮：唯一用途是接住编辑框里按下的回车（提交编辑）；
    ; 「保存」不再设 Default，避免编辑时按回车误触发保存
    btnEnter := g.Add("Button", "x0 y0 w1 h1 Hidden Default", "确定")

    ; ---- 方案相关 ----
    SchemeNameExists(name, skipIdx := 0) {
        low := StrLower(Trim(name))
        for i, sc in work {
            if (i = skipIdx)
                continue
            if (StrLower(Trim(sc["name"])) = low)
                return true
        }
        return false
    }

    NextSchemeName() {
        loop 26 {
            candidate := "方案" Chr(64 + A_Index)
            if !SchemeNameExists(candidate)
                return candidate
        }
        n := 1
        loop {
            candidate := "方案" n
            if !SchemeNameExists(candidate)
                return candidate
            n += 1
        }
    }

    RefreshSchemeCombo(selIdx := 1) {
        names := []
        for sc in work
            names.Push(sc["name"])
        cbScheme.Delete()
        cbScheme.Add(names)
        if (selIdx < 1 || selIdx > names.Length)
            selIdx := 1
        cbScheme.Value := selIdx
    }

    UpdateSchemeInfo() {
        cnt := 0
        for it in work[curScheme]["items"]
            if (Trim(String(it["path"])) != "")
                cnt += 1
        try lblSchemeInfo.Text := "第 " curScheme " / " work.Length " 个方案 · " cnt " 个程序"
    }

    ; 把列表当前内容（含未提交的单元格编辑）写回当前方案的工作副本
    StoreCurrentLV() {
        CommitCellEdit(false)
        work[curScheme]["items"] := ReadQuickLaunchLV(lv)
    }

    SelectScheme(sIdx) {
        if (sIdx < 1 || sIdx > work.Length)
            return
        curScheme := sIdx
        cbScheme.Value := curScheme
        PopulateQuickLaunchLV(lv, work[curScheme]["items"])
        prevSelRow := 0
        UpdateSchemeInfo()
    }

    OnSchemeChange(*) {
        newIdx := cbScheme.Value
        if (newIdx < 1 || newIdx > work.Length)
            return
        if (newIdx = curScheme)
            return
        StoreCurrentLV()
        SelectScheme(newIdx)
    }

    SchemeNew(*) {
        StoreCurrentLV()
        PromptSchemeNameDialog(g, "新建启动方案", NextSchemeName(), (name, dlg) => AddScheme(name, dlg))
    }

    AddScheme(name, dlg) {
        if SchemeNameExists(name) {
            OwnedMsgBox(dlg, "方案名「" name "」已存在，请换一个。",
                AppName " " AppVersion " - 新建启动方案", "Icon!")
            return false
        }
        StoreCurrentLV()
        work.Push(Map("name", name, "items", []))
        RefreshSchemeCombo(work.Length)
        SelectScheme(work.Length)
        ShowInlineToast(g, "已新建方案「" name "」，接着用「添加程序…」添加要启动的程序。", 2600)
        return true
    }

    SchemeRename(*) {
        StoreCurrentLV()
        oldName := work[curScheme]["name"]
        PromptSchemeNameDialog(g, "重命名启动方案", oldName, (name, dlg) => ApplySchemeRename(name, dlg, oldName))
    }

    ApplySchemeRename(name, dlg, oldName) {
        if (SchemeNameExists(name, curScheme)) {
            OwnedMsgBox(dlg, "方案名「" name "」已存在，请换一个。",
                AppName " " AppVersion " - 重命名启动方案", "Icon!")
            return false
        }
        if (name = oldName)
            return true
        work[curScheme]["name"] := name
        RefreshSchemeCombo(curScheme)
        UpdateSchemeInfo()
        ShowInlineToast(g, "已改名为「" name "」（点「保存」立即生效；扇区/菜单里原来的 ql:" oldName
            . " 需相应改成 ql:" name "）。", 3800)
        return true
    }

    SchemeDelete(*) {
        StoreCurrentLV()
        if (work.Length <= 1) {
            ShowInlineToast(g, "至少要保留一个启动方案；想清空程序请删除方案里的程序。", 3000)
            return
        }
        name := work[curScheme]["name"]
        cnt := 0
        for it in work[curScheme]["items"]
            if (Trim(String(it["path"])) != "")
                cnt += 1
        if (OwnedMsgBox(g, "确定删除启动方案「" name "」？`n`n其中 " cnt " 个程序会一并移除（点「保存」后才会写入配置）。",
            AppName " " AppVersion " - 删除启动方案", "YesNo Icon!") != "Yes")
            return
        work.RemoveAt(curScheme)
        if (curScheme > work.Length)
            curScheme := work.Length
        RefreshSchemeCombo(curScheme)
        SelectScheme(curScheme)
        ShowInlineToast(g, "已删除方案「" name "」（点「保存」写回配置）。", 2600)
    }

    ; ---- 程序项操作（作用于当前方案）----
    AddFromFile(*) {
        CommitCellEdit(false)
        chosen := FileSelect(1, , "选择待启动程序", "程序 (*.exe;*.lnk;*.bat;*.cmd;*.ps1;*.msc)")
        if (chosen = "")
            return
        entry := MakeQuickLaunchEntryFromPath(chosen)
        EditQuickLaunchDialog(g, entry, true, (res) => AddQuickLaunchRowAndResize(lv, res))
    }
    EditSelected(*) {
        CommitCellEdit(false)
        row := lv.GetNext()
        if !row {
            ShowInlineToast(g, "请先在列表里选中一个待启动程序。")
            return
        }
        entry := Map("name", lv.GetText(row, 1), "path", lv.GetText(row, 2),
            "args", lv.GetText(row, 3), "enabled", LVRowChecked(lv, row))
        EditQuickLaunchDialog(g, entry, false, (res) => ApplyEditedQuickLaunchRow(lv, row, res))
    }
    DelSelected(*) {
        CommitCellEdit(false)
        row := lv.GetNext()
        if (row)
            lv.Delete(row)
        prevSelRow := 0
    }
    MoveUp(*) {
        CommitCellEdit(false)
        MoveQuickLaunchRow(lv, -1)
        prevSelRow := 0
    }
    MoveDown(*) {
        CommitCellEdit(false)
        MoveQuickLaunchRow(lv, 1)
        prevSelRow := 0
    }
    Save(*) {
        StoreCurrentLV()
        ; 校验：方案名非空且不重复（扇区里的 ql:方案名 依赖名称唯一）
        seen := Map()
        for sc in work {
            nm := Trim(String(sc["name"]))
            if (nm = "") {
                OwnedMsgBox(g, "存在空的方案名，请先重命名后再保存。",
                    AppName " " AppVersion " - 管理待启动程序", "Icon!")
                return
            }
            low := StrLower(nm)
            if seen.Has(low) {
                OwnedMsgBox(g, "方案名「" nm "」重复了，请改成唯一名称后再保存。",
                    AppName " " AppVersion " - 管理待启动程序", "Icon!")
                return
            }
            seen[low] := true
        }
        if SaveQuickLaunchConfig(work, g) {
            try g.Destroy()
            QuickLaunchMgrGui := ""
            ShowAppNotify("一键启动", "启动方案已保存（" work.Length " 个方案）。", "ok", 2600)
        }
    }
    CloseMgr(*) {
        if (editRow)
            CommitCellEdit(true)   ; 放弃未提交内容，避免销毁控件后再访问它
        try g.Destroy()
        QuickLaunchMgrGui := ""
    }

    ; ---- 单元格就地编辑 ----
    QLHitFlags(&hRow, &hCol) {
        pt := Buffer(8, 0)
        DllCall("GetCursorPos", "Ptr", pt)
        DllCall("ScreenToClient", "Ptr", lv.Hwnd, "Ptr", pt)
        info := Buffer(24, 0)
        NumPut("Int", NumGet(pt, 0, "Int"), info, 0)
        NumPut("Int", NumGet(pt, 4, "Int"), info, 4)
        DllCall("SendMessageW", "Ptr", lv.Hwnd, "UInt", 0x1015, "Ptr", 0, "Ptr", info.Ptr, "Ptr")  ; LVM_SUBITEMHITTEST
        hRow := NumGet(info, 12, "Int") + 1
        hCol := NumGet(info, 16, "Int") + 1
        return NumGet(info, 8, "Int")   ; flags：& 8 = LVHT_ONITEMSTATEICON（复选框）
    }

    StartCellEdit(row, col) {
        if (editRow)
            CommitCellEdit(false)
        flags := QLHitFlags(&hRow, &hCol)
        if (flags & 8)          ; 点在复选框上：只切换勾选，不进编辑
            return
        if (col < 1 && hCol >= 1)
            col := hCol
        if (row < 1 || row > lv.GetCount() || col < 1 || col > 3)
            return
        rect := Buffer(16, 0)
        NumPut("Int", 0, rect, 0)        ; LVIR_BOUNDS
        NumPut("Int", col - 1, rect, 4)  ; top = 子项索引
        if !DllCall("SendMessageW", "Ptr", lv.Hwnd, "UInt", 0x1012, "Ptr", row - 1, "Ptr", rect.Ptr, "Ptr")  ; LVM_GETSUBITEMRECT
            return
        l := NumGet(rect, 0, "Int"), t := NumGet(rect, 4, "Int")
        r := NumGet(rect, 8, "Int"), b := NumGet(rect, 12, "Int")
        if (r - l < 8)
            return
        lv.GetPos(&lx, &ly)
        lv.Modify(row, "Select Focus Vis")
        editRow := row
        editCol := col
        cellEd.Move(lx + l + 2, ly + t, r - l - 4, Max(b - t, 22))
        cellEd.Value := lv.GetText(row, col)
        cellEd.Visible := true
        cellEd.Focus()
    }

    CommitCellEdit(cancel) {
        if (!editRow)
            return
        row := editRow
        col := editCol
        editRow := 0
        editCol := 0
        cellEd.Visible := false
        if cancel
            return
        val := cellEd.Value
        c1 := lv.GetText(row, 1)
        c2 := lv.GetText(row, 2)
        c3 := lv.GetText(row, 3)
        if (col = 1)
            c1 := val
        else if (col = 2)
            c2 := val
        else
            c3 := val
        lv.Modify(row, "", c1, c2, c3)
    }

    ; 回车提交（由隐藏的默认按钮接住）：提交后焦点还给列表，方便继续操作
    SubmitEditFromEnter(*) {
        CommitCellEdit(false)
        try lv.Focus()
    }

    ; Esc：编辑中只取消本次编辑，否则才关闭窗口
    HandleEscape(*) {
        if (editRow) {
            CommitCellEdit(true)
            try lv.Focus()
            return
        }
        CloseMgr()
    }

    ; AHK 2.0.19 的 ListView "Click"/"DoubleClick" 事件只回传 2 个参数
    ; (ctrl, item)，回调带 3 个必选参数会在注册时抛 "Invalid callback function"；
    ; 列号改由 StartCellEdit 内部用 LVM_SUBITEMHITTEST 现场探测（传 0）
    OnQLCellClick(ctrl, item) {
        ; 单击已选中行的单元格 → 进入编辑；首击只负责选中
        if (item > 0 && item = prevSelRow && !editRow)
            StartCellEdit(item, 0)
        prevSelRow := item
    }

    g.OnEvent("Close", CloseMgr)
    g.OnEvent("Escape", HandleEscape)
    cbScheme.OnEvent("Change", OnSchemeChange)
    lv.OnEvent("Click", OnQLCellClick)
    lv.OnEvent("DoubleClick", (ctrl, item) => StartCellEdit(item, 0))
    ; Edit 控件只有 Change / Focus / LoseFocus 三个事件（没有 Enter，也不是
    ; LostFocus）；回车提交由隐藏的默认按钮接住，失去焦点则自动提交
    cellEd.OnEvent("LoseFocus", (*) => CommitCellEdit(false))
    btnEnter.OnEvent("Click", (*) => SubmitEditFromEnter())
    btnSchemeNew.OnEvent("Click", SchemeNew)
    btnSchemeRen.OnEvent("Click", SchemeRename)
    btnSchemeDel.OnEvent("Click", SchemeDelete)
    btnAdd.OnEvent("Click", AddFromFile)
    btnEdit.OnEvent("Click", EditSelected)
    btnDel.OnEvent("Click", DelSelected)
    btnUp.OnEvent("Click", MoveUp)
    btnDown.OnEvent("Click", MoveDown)
    btnSave.OnEvent("Click", Save)
    btnCancel.OnEvent("Click", CloseMgr)

    RefreshSchemeCombo(1)
    UpdateSchemeInfo()
    g.Show("w820 h528")
}

; 方案名称输入小对话框：onOk(name, dlg) 返回 true 表示接受并关闭
PromptSchemeNameDialog(ownerGui, title, initText, onOk) {
    dlg := Gui("", title)
    dlg.SetFont("s10", "微软雅黑")
    dlg.MarginX := 14
    dlg.MarginY := 12
    try dlg.Opt("+Owner" ownerGui.Hwnd)

    dlg.Add("Text", "xm y+4 w380", "方案名称（用于托盘「一键启动」与扇区/菜单命令 ql:方案名）：")
    ed := dlg.Add("Edit", "xm y+8 w380", initText)
    note := dlg.Add("Text", "xm y+8 w380 c666666", "名称不能为空，也不能与已有方案重名。")
    note.SetFont("s9", "微软雅黑")

    btnOk := dlg.Add("Button", "xm y+16 w88 Default", "确定")
    btnCancel := dlg.Add("Button", "x+8 w88", "取消")

    Ok(*) {
        name := Trim(ed.Value)
        if (name = "") {
            ShowInlineToast(dlg, "方案名称不能为空。")
            return
        }
        accepted := false
        try accepted := onOk(name, dlg)
        catch as e {
            LogErrorExc("QUICKLAUNCH", "scheme_name_failed", e)
            ShowInlineToast(dlg, "操作失败：" e.Message)
        }
        if accepted
            try dlg.Destroy()
    }
    Cancel(*) => dlg.Destroy()

    dlg.OnEvent("Close", (*) => dlg.Destroy())
    dlg.OnEvent("Escape", Cancel)
    btnOk.OnEvent("Click", Ok)
    btnCancel.OnEvent("Click", Cancel)
    try ed.Focus()
    dlg.Show("w412 h172")
}

MakeQuickLaunchEntryFromPath(path) {
    SplitPath(path, &fileName, , , &nameNoExt)  ; 第4参是扩展名，NameNoExt 是第5参
    name := (nameNoExt != "") ? nameNoExt : fileName
    return Map("name", name, "path", path, "args", "", "enabled", true)
}

PopulateQuickLaunchLV(lv, items) {
    lv.Delete()
    for it in items
        ListViewAddQuickLaunchRow(lv, it)
    AutoSizeQuickLaunchLV(lv)
}

AutoSizeQuickLaunchLV(lv) {
    ; 固定三列宽度（合计 770 < 列表宽 792），避免长路径把列撑得溢出窗口
    lv.ModifyCol(1, 170)
    lv.ModifyCol(2, 470)
    lv.ModifyCol(3, 130)
}

ListViewAddQuickLaunchRow(lv, it) {
    opts := it["enabled"] ? "Check" : "-Check"
    lv.Add(opts, String(it["name"]), String(it["path"]), String(it["args"]))
}

LVRowChecked(lv, row) {
    ; LVM_GETITEMSTATE(0x102C) + LVIS_STATEIMAGEMASK(0xF000)：2 = 勾选
    state := DllCall("SendMessageW", "Ptr", lv.Hwnd, "UInt", 0x102C,
        "Ptr", row - 1, "Ptr", 0xF000, "Ptr")
    return (((state >> 12) & 0xF) = 2)
}

ReadQuickLaunchLV(lv) {
    out := []
    loop lv.GetCount() {
        row := A_Index
        name := Trim(lv.GetText(row, 1))
        path := Trim(lv.GetText(row, 2))
        args := lv.GetText(row, 3)
        if (name = "" && path = "")
            continue
        if (path = "")
            continue
        if (name = "") {
            SplitPath(path, &fileName)
            name := fileName
        }
        out.Push(Map("name", name, "path", path, "args", args, "enabled", LVRowChecked(lv, row)))
    }
    return out
}

MoveQuickLaunchRow(lv, direction) {
    row := lv.GetNext()
    if !row
        return
    count := lv.GetCount()
    target := row + direction
    if (target < 1 || target > count)
        return

    rows := []
    loop count {
        r := A_Index
        rows.Push(Map(
            "name", lv.GetText(r, 1),
            "path", lv.GetText(r, 2),
            "args", lv.GetText(r, 3),
            "enabled", LVRowChecked(lv, r)
        ))
    }
    tmp := rows[row]
    rows[row] := rows[target]
    rows[target] := tmp

    PopulateQuickLaunchLV(lv, rows)
    lv.Modify(target, "Select Focus")
}

AddQuickLaunchRowAndResize(lv, res) {
    ListViewAddQuickLaunchRow(lv, res)
    AutoSizeQuickLaunchLV(lv)
}

ApplyEditedQuickLaunchRow(lv, row, res) {
    opts := res["enabled"] ? "Check" : "-Check"
    lv.Modify(row, opts, res["name"], res["path"], res["args"])
}

; 新增/编辑单个待启动程序的小对话框；点「确定」时回调 onOk(resultMap)
EditQuickLaunchDialog(ownerGui, entry, isNew, onOk) {
    g := Gui("", isNew ? "添加待启动程序" : "编辑待启动程序")
    g.SetFont("s10", "微软雅黑")
    g.MarginX := 12
    g.MarginY := 12
    try g.Opt("+Owner" ownerGui.Hwnd)

    g.Add("Text", "xm y+4 w80", "名称:")
    edName := g.Add("Edit", "x+8 yp-3 w400", entry["name"])
    g.Add("Text", "xm y+14 w80", "程序/路径:")
    edPath := g.Add("Edit", "x+8 yp-3 w350", entry["path"])
    btnBrowse := g.Add("Button", "x+6 yp-1 w70", "浏览...")
    g.Add("Text", "xm y+14 w80", "启动参数:")
    edArgs := g.Add("Edit", "x+8 yp-3 w400", entry["args"])
    chkEnabled := g.Add("Checkbox", "xm y+16", "参与本方案的「立即启动」")
    chkEnabled.Value := entry["enabled"] ? 1 : 0
    note := g.Add("Text", "xm y+12 w500 c666666",
        "路径可填 EXE、快捷方式（.lnk）、批处理或任意文件；启动参数可留空。")
    note.SetFont("s9", "微软雅黑")

    btnOk := g.Add("Button", "xm y+16 w90 Default", "确定")
    btnCancel := g.Add("Button", "x+10 w90", "取消")

    Browse(*) {
        chosen := FileSelect(1, , "选择待启动程序", "程序 (*.exe;*.lnk;*.bat;*.cmd;*.ps1;*.msc)")
        if (chosen = "")
            return
        edPath.Value := chosen
        if (Trim(edName.Value) = "") {
            SplitPath(chosen, &fileName, , , &noExt)
            edName.Value := (noExt != "") ? noExt : fileName
        }
    }
    Ok(*) {
        path := Trim(edPath.Value)
        if (path = "") {
            ShowInlineToast(g, "请填写或选择程序路径。")
            return
        }
        name := Trim(edName.Value)
        if (name = "") {
            SplitPath(path, &fileName, , , &noExt)
            name := (noExt != "") ? noExt : fileName
        }
        result := Map("name", name, "path", path,
            "args", RTrim(edArgs.Value), "enabled", chkEnabled.Value ? true : false)
        g.Destroy()
        try onOk(result)
    }
    Cancel(*) => g.Destroy()

    g.OnEvent("Close", (*) => g.Destroy())
    g.OnEvent("Escape", Cancel)
    btnBrowse.OnEvent("Click", Browse)
    btnOk.OnEvent("Click", Ok)
    btnCancel.OnEvent("Click", Cancel)

    g.Show("w520 h265")
}
