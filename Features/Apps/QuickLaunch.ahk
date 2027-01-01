; ============================================================
; Features/Apps/QuickLaunch.ahk — 托盘「一键启动」子菜单与待启动程序管理
;
; 入口：托盘右键菜单 →「一键启动」子菜单
;   ▶ 立即启动全部      一次性启动所有已勾选（enabled=true）的待启动程序
;   （分隔线）
;   程序列表（带勾选）   点击即切换勾选状态：勾上的才会被「立即启动全部」启动
;   管理待启动程序…      打开管理窗口：添加 / 编辑 / 删除 / 上移下移 / 勾选 / 保存
;
; 配置保存在 Settings.json 顶层 quickLaunch 数组：
;   [ { "name": "显示名", "path": "exe/lnk/文件路径", "args": "启动参数", "enabled": 1 } ]
; 保存后调用 ApplyConfigChangesInPlace 立即生效并原地刷新托盘菜单。
; ============================================================

BuildQuickLaunchMenu() {
    global QuickLaunchMenu
    if !IsObject(QuickLaunchMenu)
        QuickLaunchMenu := Menu()
    RefreshQuickLaunchMenu()
    return QuickLaunchMenu
}

; 原地重建子菜单内容（保持托盘菜单项顺序不变）
RefreshQuickLaunchMenu() {
    global QuickLaunchMenu, QuickLaunchItems

    if !IsObject(QuickLaunchMenu)
        return
    try QuickLaunchMenu.Delete()

    QuickLaunchMenu.Add("▶ 立即启动全部", (*) => LaunchQuickLaunchAll())
    try QuickLaunchMenu.SetIcon("▶ 立即启动全部", "imageres.dll", 281)
    QuickLaunchMenu.Add()

    used := Map()
    any := false
    for idx, item in QuickLaunchItems {
        path := Trim(String(item["path"]))
        if (path = "")
            continue
        any := true
        label := Trim(String(item["name"]))
        if (label = "")
            label := path
        ; 同名项自动加序号，避免勾选状态串到别的项上
        base := label
        n := 2
        while used.Has(StrLower(label)) {
            label := base " (" n ")"
            n += 1
        }
        used[StrLower(label)] := 1

        QuickLaunchMenu.Add(label, ToggleQuickLaunchItem.Bind(idx))
        if (item["enabled"]) {
            try QuickLaunchMenu.Check(label)
        } else {
            try QuickLaunchMenu.Uncheck(label)
        }
    }

    if !any {
        emptyLabel := "（尚未添加待启动程序）"
        QuickLaunchMenu.Add(emptyLabel, (*) => 0)
        try QuickLaunchMenu.Disable(emptyLabel)
    }

    QuickLaunchMenu.Add()
    QuickLaunchMenu.Add("管理待启动程序…", (*) => ShowQuickLaunchManager())
}

; 子菜单点击程序项：切换是否参与「立即启动全部」，并立即写回配置。
; 说明：AHK 菜单项点击后菜单关闭是 Windows 系统行为，回调里无法保持打开；
; 需要连续调整勾选时，请用「管理待启动程序」窗口——列表每行左侧有复选框，
; 勾选状态与托盘子菜单一致，保存后立即生效。
ToggleQuickLaunchItem(idx, *) {
    global QuickLaunchItems
    if (idx < 1 || idx > QuickLaunchItems.Length)
        return
    QuickLaunchItems[idx]["enabled"] := !QuickLaunchItems[idx]["enabled"]
    if !SaveQuickLaunchConfig() {
        QuickLaunchItems[idx]["enabled"] := !QuickLaunchItems[idx]["enabled"]
        return
    }
    StatusOrRefresh()
}

StatusOrRefresh() {
    try UpdateTrayStatus()
    catch
        RefreshQuickLaunchMenu()
}

LaunchQuickLaunchAll(*) {
    global QuickLaunchItems

    targets := []
    for item in QuickLaunchItems {
        if (item["enabled"] && Trim(String(item["path"])) != "")
            targets.Push(item)
    }

    if (targets.Length = 0) {
        ShowAppNotify("一键启动",
            "没有已启用的待启动程序。`n在托盘「一键启动」子菜单里勾选，或点「管理待启动程序…」添加。",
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
    LogInfo("QUICKLAUNCH", "launch_all total=" targets.Length " ok=" okCount
        . " failed=" (targets.Length - okCount))

    if (failNames = "")
        ShowAppNotify("一键启动", "已启动 " okCount " 个程序。", "ok", 2600)
    else
        ShowAppNotify("一键启动", "已启动 " okCount " 个，失败 " (targets.Length - okCount) " 个：" failNames,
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

; 写回 Settings.json 的 quickLaunch 键（其它键原样保留），并立即生效
SaveQuickLaunchConfig(itemsOverride := "") {
    global jsonFile, QuickLaunchItems

    items := IsObject(itemsOverride) ? itemsOverride : QuickLaunchItems
    path := (jsonFile != "") ? jsonFile : A_ScriptDir "\Settings.json"
    temp := path ".tmp"

    try {
        data := Json.Parse(FileRead(path, "UTF-8"))
        if (Type(data) != "Map")
            throw Error("配置文件顶层不是对象")
        data["quickLaunch"] := QuickLaunchItemsToArray(items)

        text := Json.Stringify(data, true, 2)
        if FileExist(temp)
            FileDelete(temp)
        FileAppend(text, temp, "UTF-8")

        check := Json.Parse(FileRead(temp, "UTF-8"))
        if (Type(check) != "Map")
            throw Error("临时配置校验失败")

        try EditorBackupFile(path)
        FileMove(temp, path, true)

        ; 若配置编辑器正开着，同步它内存里的副本，避免之后保存时把 quickLaunch 覆盖掉
        try {
            if (Type(EditorState.ConfigData) = "Map")
                EditorState.ConfigData["quickLaunch"] := QuickLaunchItemsToArray(items)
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
        ShowAppNotify("一键启动", "保存失败：" e.Message, "error", 4200)
        return false
    }
}

; ============================================================
; 管理窗口
; ============================================================
ShowQuickLaunchManager(*) {
    global QuickLaunchMgrGui, QuickLaunchItems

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
    for it in QuickLaunchItems
        work.Push(Map("name", it["name"], "path", it["path"], "args", it["args"], "enabled", it["enabled"]))

    g := Gui("", "管理待启动程序 - " AppName " " AppVersion)
    g.SetFont("s10", "微软雅黑")
    QuickLaunchMgrGui := g

    ; 纯固定坐标布局 + AutoSize：先建提示文字再显式定高（换字体后文字换行
    ; 也不会撑出控件框压住列表），下方控件全部按固定 Y 排布，杜绝重叠遮挡
    hint := g.Add("Text", "x14 y12 w792 h44 c666666",
        "左侧复选框：勾选 = 参与「一键启动」，不勾选 = 不启动；与托盘「一键启动」子菜单勾选状态一致，点「保存」立即生效。`n"
        . "就地编辑：单击已选中行的单元格（或双击任意单元格）修改，回车确认，Esc 取消。")
    hint.SetFont("s9", "微软雅黑")
    hint.Move(14, 12, 792, 44)

    lv := g.Add("ListView", "x14 y62 w792 h320 Grid Checked", ["名称", "程序/路径", "启动参数"])
    PopulateQuickLaunchLV(lv, work)

    ; 就地编辑用的浮动输入框：平时隐藏，编辑时移到目标单元格上方
    cellEd := g.Add("Edit", "x0 y0 w0 h0 Hidden")
    editRow := 0
    editCol := 0
    prevSelRow := 0

    btnAdd := g.Add("Button", "x14 y392 w110 h28", "添加程序…")
    btnEdit := g.Add("Button", "x132 y392 w80 h28", "编辑…")
    btnDel := g.Add("Button", "x220 y392 w70 h28", "删除")
    btnUp := g.Add("Button", "x306 y392 w70 h28", "上移")
    btnDown := g.Add("Button", "x384 y392 w70 h28", "下移")

    btnSave := g.Add("Button", "x14 y432 w90 h28", "保存")
    btnCancel := g.Add("Button", "x112 y432 w90 h28", "取消")

    ; 隐藏的默认按钮：唯一用途是接住编辑框里按下的回车（提交编辑）；
    ; 「保存」不再设 Default，避免编辑时按回车误触发保存
    btnEnter := g.Add("Button", "x0 y0 w1 h1 Hidden Default", "确定")

    AddFromFile(*) {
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
        CommitCellEdit(false)
        items := ReadQuickLaunchLV(lv)
        if SaveQuickLaunchConfig(items) {
            try g.Destroy()
            QuickLaunchMgrGui := ""
            ShowAppNotify("一键启动", "待启动程序已保存（" items.Length " 个）。", "ok", 2600)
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
    lv.OnEvent("Click", OnQLCellClick)
    lv.OnEvent("DoubleClick", (ctrl, item) => StartCellEdit(item, 0))
    ; Edit 控件只有 Change / Focus / LoseFocus 三个事件（没有 Enter，也不是
    ; LostFocus）；回车提交由隐藏的默认按钮接住，失去焦点则自动提交
    cellEd.OnEvent("LoseFocus", (*) => CommitCellEdit(false))
    btnEnter.OnEvent("Click", (*) => SubmitEditFromEnter())
    btnAdd.OnEvent("Click", AddFromFile)
    btnEdit.OnEvent("Click", EditSelected)
    btnDel.OnEvent("Click", DelSelected)
    btnUp.OnEvent("Click", MoveUp)
    btnDown.OnEvent("Click", MoveDown)
    btnSave.OnEvent("Click", Save)
    btnCancel.OnEvent("Click", CloseMgr)

    g.Show("AutoSize")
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
    chkEnabled := g.Add("Checkbox", "xm y+16", "参与「立即启动全部」")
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
