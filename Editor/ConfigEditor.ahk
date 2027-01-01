; ============================================================
; Editor/ConfigEditor.ahk — 配置设置（配置编辑器）
;
; 主窗口 = 扇区列表 + 一排操作按钮
; （新增/编辑/编辑菜单项/删除/上移/下移/置顶/置底/保存配置/场景方案/全局设置/关闭）。
; 扇区对话框、菜单项编辑器（含子菜单）、场景方案管理与全局设置窗口均在此实现。
;
; 关键行为：
;   1. 主列表与菜单项列表支持「置顶」「置底」（移到首/末位，其余顺延）
;   2. 保存采用「备份到 TRunner\Backup（保留 5 份）→ 写临时 → 校验 → 覆盖」，
;      写入失败不破坏原配置
;   3. 内置函数列表扫描全部模块目录（Core / UI / Tray / Editor / Features）
;   4. 图标路径规范化统一走 IconManager（多反斜杠路径不会被误判为 UNC）
; ============================================================

; ============================================================
;  5.1 图标解析（仅编辑器用：从命令里找出可执行文件）
; ============================================================
class IconResolver {
    static FindExecutable(command) {
        command := Trim(command)
        if (command = "")
            return ""
        if FileExist(command)
            return IconResolver.ValidateExe(command)

        token := ""
        if (SubStr(command, 1, 1) = '"') {
            p := InStr(command, '"', , 2)
            if p > 2
                token := SubStr(command, 2, p - 2)
        } else {
            test := command
            loop {
                if FileExist(test) {
                    token := test
                    break
                }
                p := InStr(test, " ", , -1)
                if p <= 0
                    break
                test := RTrim(SubStr(test, 1, p - 1))
            }
            if (token = "") {
                p := InStr(command, " ")
                token := p > 1 ? SubStr(command, 1, p - 1) : command
            }
        }
        token := Trim(token, ' "')
        if (token = "")
            return ""

        result := IconResolver.ValidateExe(token)
        if result != ""
            return result

        if !RegExMatch(token, "i)\.[A-Za-z0-9]+$")
            token .= ".exe"
        result := IconResolver.ValidateExe(token)
        if result != ""
            return result

        pathText := EnvGet("PATH")
        if pathText != "" {
            for dir in StrSplit(pathText, ";") {
                dir := Trim(dir, ' "')
                if dir = ""
                    continue
                result := IconResolver.ValidateExe(dir "\" token)
                if result != ""
                    return result
            }
        }
        for dir in [A_WinDir "\System32", A_WinDir, A_WinDir "\SysWOW64"] {
            result := IconResolver.ValidateExe(dir "\" token)
            if result != ""
                return result
        }
        return ""
    }

    static ValidateExe(path) {
        if !FileExist(path)
            return ""
        SplitPath(path, , , &ext)
        return StrLower(ext) = "exe" ? path : ""
    }
}

; ============================================================
;  5.2 图标编辑（文件 + 索引分离编辑）
; ============================================================
class IconEditor {
    static Parse(spec) {
        return IconManager.Parse(spec)
    }

    static Normalize(file) {
        return IconManager.NormalizePath(file)
    }

    static Compose(file, index := 0) {
        return IconManager.Compose(file, index)
    }

    static Init(spec, command, fileCtrl, indexCtrl) {
        info := IconEditor.Parse(spec)
        fileCtrl.Value := info.file
        indexCtrl.Value := info.index
        if Trim(fileCtrl.Value) = "" {
            exe := IconResolver.FindExecutable(command)
            if exe != "" {
                fileCtrl.Value := exe
                indexCtrl.Value := 0
            }
        }
    }

    static Browse(owner, fileCtrl, indexCtrl) {
        try {
            file := FileSelect(1, , "选择图标文件", "图标文件 (*.ico;*.exe;*.dll;*.icl)")
            if file = ""
                return
            fileCtrl.Value := file
            indexCtrl.Value := 0
        } catch as e {
            OwnedMsgBox(owner, "选择图标文件失败：`n" e.Message, AppName " " AppVersion " - 配置设置", "Icon!")
        }
    }

    static Read(fileCtrl, indexCtrl) {
        if Trim(fileCtrl.Value) = ""
            return ""
        return IconEditor.Compose(fileCtrl.Value, indexCtrl.Value)
    }

}

; 目标/命令框自动跟随图标：
;   - 目标改变并识别到 EXE 时，图标文件框与索引自动改为新 EXE（索引重置为 0）；
;   - 打开编辑窗口时图标框里原有的内容不算手工修改，只要目标改成新的 EXE 就会跟随覆盖；
;   - 仅当用户在这次编辑过程中手工改过图标文件或用「浏览...」选过图标（manual=true），
;     才不再自动覆盖，避免刚选好的自定义图标被随后调整目标时冲掉；
;   - 自动填充写入自身不算手工修改（filling 标志 + 值与最近一次自动填充一致双重判断）。
class IconAutoFillDebouncer {
    __New(cmdCtrl, fileCtrl, indexCtrl, delay := 400, force := false, manual := false) {
        this.cmdCtrl := cmdCtrl
        this.fileCtrl := fileCtrl
        this.indexCtrl := indexCtrl
        this.delay := delay
        this.force := force
        this.manual := manual
        this.autoFile := ""
        this.autoIndex := ""
        this.filling := false
        this.enabled := true
        this.timer := ObjBindMethod(this, "Execute")
        this.changeHandler := ObjBindMethod(this, "Change")
        this.loseFocusHandler := ObjBindMethod(this, "LoseFocus")
        this.iconChangeHandler := ObjBindMethod(this, "IconChanged")
        try this.fileCtrl.OnEvent("Change", this.iconChangeHandler)
        try this.indexCtrl.OnEvent("Change", this.iconChangeHandler)
    }
    Change(*) {
        if !this.enabled
            return
        SetTimer(this.timer, 0)
        SetTimer(this.timer, -this.delay)
    }
    LoseFocus(*) {
        if !this.enabled
            return
        SetTimer(this.timer, 0)
        this.Execute()
    }
    IconChanged(*) {
        if this.filling
            return
        try file := Trim(this.fileCtrl.Value)
        catch
            return
        try idx := Trim(String(this.indexCtrl.Value))
        catch
            idx := ""
        if (file != "" && StrLower(file) = StrLower(this.autoFile) && idx = this.autoIndex)
            return
        this.manual := (file != "")
    }
    Execute(*) {
        if !this.enabled
            return
        command := Trim(this.cmdCtrl.Value)
        if command = ""
            return
        exe := IconResolver.FindExecutable(command)
        if exe = ""
            return
        if this.manual && !this.force
            return
        curFile := ""
        curIdx := ""
        try curFile := Trim(this.fileCtrl.Value)
        try curIdx := Trim(String(this.indexCtrl.Value))
        if (StrLower(curFile) = StrLower(exe) && curIdx = "0")
            return
        this.filling := true
        this.autoFile := exe
        this.autoIndex := "0"
        try {
            this.fileCtrl.Value := exe
            this.indexCtrl.Value := 0
        } finally {
            this.filling := false
        }
    }
    Stop() {
        try SetTimer(this.timer, 0)
    }
    Enable() {
        this.enabled := true
    }
    Disable() {
        this.Stop()
        this.enabled := false
    }
}

; ============================================================
;  5.3 编辑器状态与数据
; ============================================================
class EditorState {
    static ConfigPath := ""
    static ConfigData := Map()
    static Sectors := Map()
    static Modified := false
    static Closing := false
    static MainGui := ""
    static LV := ""
    static FunctionList := Map()
    ; 非空 = 主列表当前编辑的是该「场景方案」的扇区，空 = 顶层默认扇区
    static EditingProfile := ""
    ; 进入方案编辑前对默认扇区工作副本的暂存；「切回默认扇区」时恢复，避免未保存的默认扇区改动丢失
    static DefaultSectorsBackup := ""
}

; V0.42：标题栏常驻显示当前正在编辑的扇区属于「哪个场景方案」还是默认扇区
; （切方案、切回默认、方案改名、重新打开配置窗口后都统一走这里刷新）
UpdateConfigEditorTitle() {
    global EditorState
    if !IsObject(EditorState.MainGui)
        return
    prof := Trim(String(EditorState.EditingProfile))
    if (prof != "")
        title := AppName " " AppVersion " - 配置设置【正在编辑场景方案：" prof " 的扇区】"
    else
        title := AppName " " AppVersion " - 配置设置【正在编辑：默认扇区】"
    try EditorState.MainGui.Title := title
}

; 诊断跟踪：仅 --editoropen 模式下写 editor.log，正常运行不产生任何 IO
EditorTrace(msg) {
    if (A_Args.Length && String(A_Args[1]) = "--editoropen")
        try FileAppend(FormatTime(, "HH:mm:ss") "  " msg "`n", TRStatePath("editor.log"), "UTF-8")
}

ShowConfigEditor(*) {
    EditorTrace("ShowConfigEditor 进入")
    if IsObject(EditorState.MainGui) {
        try {
            if WinExist("ahk_id " EditorState.MainGui.Hwnd) {
                EditorState.MainGui.Show()
                WinActivate("ahk_id " EditorState.MainGui.Hwnd)
                return
            }
        } catch {
            EditorState.MainGui := ""
        }
    }

    global jsonFile
    EditorState.ConfigPath := (jsonFile != "") ? jsonFile : A_ScriptDir "\Settings.json"
    EditorTrace("配置路径=" EditorState.ConfigPath)

    if !LoadConfigFile()
        return

    EditorTrace("配置读取完成，扇区数=" EditorState.Sectors.Count)
    LoadFunctionsFromFile()
    EditorTrace("函数列表=" EditorState.FunctionList.Count)
    BuildMainGui()
    EditorTrace("主窗口已创建 hwnd=" EditorState.MainGui.Hwnd)
}

LoadConfigFile() {
    path := EditorState.ConfigPath

    if !FileExist(path) {
        OwnedMsgBox(EditorState.MainGui, "配置文件不存在：`n" path, AppName " " AppVersion " - 配置设置", "IconX")
        return false
    }

    try {
        raw := FileRead(path, "UTF-8")
        data := Json.Parse(raw)
    } catch as e {
        OwnedMsgBox(EditorState.MainGui, "读取配置失败：`n`n" e.Message, AppName " " AppVersion " - 配置设置", "IconX")
        return false
    }

    if (Type(data) != "Map") {
        OwnedMsgBox(EditorState.MainGui, "Settings.json 顶层必须是对象。", AppName " " AppVersion " - 配置设置", "IconX")
        return false
    }

    EditorState.ConfigData := data
    EditorState.Sectors := ExtractSectors(data)
    EditorState.Modified := false
    EditorState.Closing := false
    ; 重新加载配置 = 回到默认扇区编辑；防止上次编辑方案的状态残留导致标题与内容不一致
    EditorState.EditingProfile := ""
    EditorState.DefaultSectorsBackup := ""
    return true
}

ExtractSectors(data) {
    sectors := Map()
    for key, value in data {
        if !RegExMatch(String(key), "^\d+$")
            continue
        if (Type(value) != "Map")
            continue
        NormalizeSector(value, key)
        sectors[String(key)] := value
    }
    return sectors
}

NormalizeSector(sec, key := "") {
    if !sec.Has("name")
        sec["name"] := "扇区 " key
    if !sec.Has("type")
        sec["type"] := "run"
    if !sec.Has("target")
        sec["target"] := ""
    if !sec.Has("function")
        sec["function"] := ""
    if !sec.Has("icon")
        sec["icon"] := ""
    if !sec.Has("items") || Type(sec["items"]) != "Array"
        sec["items"] := []
    if !sec.Has("sub") || Type(sec["sub"]) != "Map"
        sec["sub"] := Map()
}

SafeIntegerValue(ctrl, defaultValue, minValue := "", maxValue := "") {
    try {
        raw := Trim(String(ctrl.Value))
    } catch {
        raw := ""
    }
    if (raw = "" || !RegExMatch(raw, "^-?\d+$"))
        return defaultValue
    value := Integer(raw)
    if (minValue != "" && value < minValue)
        value := minValue
    if (maxValue != "" && value > maxValue)
        value := maxValue
    return value
}

; ------------------------------------------------------------
; 保存：备份 → 写临时 → 回读校验 → 原子覆盖
; ------------------------------------------------------------
SaveConfigFile(showSuccess := true) {
    global jsonFile

    data := EditorState.ConfigData

    ; 当前是在编辑"某个场景方案的扇区"还是"默认（顶层数字键）扇区"
    editingProfile := EditorState.EditingProfile

    if (editingProfile != "") {
        ; ---- 写回场景方案 ----
        keys := []
        for key in EditorState.Sectors
            keys.Push(key)
        keys := SortNumeric(keys)
        seqSectors := Map()
        seq := 0
        for _, key in keys {
            seq += 1
            seqSectors[String(seq)] := EditorState.Sectors[key]
        }

        wrote := false
        if (data.Has("profiles") && Type(data["profiles"]) = "Array") {
            for p in data["profiles"] {
                if (Type(p) = "Map" && p.Has("name") && String(p["name"]) = editingProfile) {
                    p["sectors"] := seqSectors
                    wrote := true
                    break
                }
            }
        }
        if !wrote {
            OwnedMsgBox(EditorState.MainGui,
                "配置文件里找不到场景方案「" editingProfile "」，可能已被改名或删除。`n`n请重新打开「场景方案」选择要编辑的方案。",
                AppName " " AppVersion " - 配置设置", "Icon!")
            return false
        }
    } else {
        ; ---- 写回顶层默认扇区 ----
        oldKeys := []
        for key in data {
            if RegExMatch(String(key), "^\d+$")
                oldKeys.Push(key)
        }
        for key in oldKeys
            data.Delete(key)

        ; 编号重排：按扇区编号顺序写回，保持 1..N 连续
        keys := []
        for key in EditorState.Sectors
            keys.Push(key)
        keys := SortNumeric(keys)
        seq := 0
        for _, key in keys {
            seq += 1
            data[String(seq)] := EditorState.Sectors[key]
        }
    }

    jsonText := Json.Stringify(data, true, 2)
    path := EditorState.ConfigPath
    temp := path ".tmp"

    try {
        if FileExist(temp)
            FileDelete(temp)

        FileAppend(jsonText, temp, "UTF-8")

        check := Json.Parse(FileRead(temp, "UTF-8"))
        if (Type(check) != "Map")
            throw Error("临时配置文件验证失败")

        bak := EditorBackupFile(path)

        FileMove(temp, path, true)
        EditorState.Modified := false

        ; 保存成功后立即让当前 TRunner 进程应用新配置
        ApplyConfigChangesInPlace(true)

        if showSuccess {
            ; V0.31：保存成功改在编辑器窗口内弹轻提示（不再用右下角通知条），
            ; 既不抢焦点，也不会被主窗口挡住
            ; V0.42：提示里明确写出这次保存的是「哪个场景方案的扇区」还是默认扇区，
            ; 与标题栏一致；不再额外弹模态确认框打断连续保存
            SplitPath(bak, &bakName)
            if (editingProfile != "")
                ShowInlineToast(EditorState.MainGui,
                    "已保存【场景方案：" editingProfile "】的扇区（" MapCount(EditorState.Sectors) " 个）并立即应用。备份：" bakName, 3200)
            else
                ShowInlineToast(EditorState.MainGui,
                    "已保存【默认扇区】（" MapCount(EditorState.Sectors) " 个）并立即应用。备份：" bakName, 3200)
        }
        return true
    } catch as e {
        try {
            if FileExist(temp)
                FileDelete(temp)
        }
        OwnedMsgBox(EditorState.MainGui, "保存失败：`n`n" e.Message, AppName " " AppVersion " - 配置设置", "IconX")
        return false
    }
}

; 备份到 TRunner\Backup\Settings_yyyyMMdd_HHmmss.json，只保留最近 5 份
EditorBackupFile(path) {
    dir := TRBackupDir()
    name := "Settings_" FormatTime(, "yyyyMMdd_HHmmss") ".json"
    bak := dir "\" name
    FileCopy(path, bak, true)

    ; 清理旧备份
    list := []
    loop files, dir "\Settings_*.json" {
        list.Push({ path: A_LoopFilePath, time: A_LoopFileTimeModified })
    }
    if (list.Length <= 5)
        return bak
    ; 按时间升序，删最旧的
    loop list.Length - 1 {
        i := A_Index + 1
        j := i - 1
        cur := list[i]
        while (j >= 1 && list[j].time > cur.time) {
            list[j + 1] := list[j]
            j--
        }
        list[j + 1] := cur
    }
    loop list.Length - 5
        try FileDelete(list[A_Index].path)
    return bak
}

MarkConfigModified(*) {
    EditorState.Modified := true
}

; ------------------------------------------------------------
; 内置函数列表：扫描全部模块目录（含 Features\Audio、Features\Alert）
; ------------------------------------------------------------
LoadFunctionsFromFile() {
    EditorState.FunctionList := Map(
        "ShowTrayMenu", "显示托盘菜单",
        "ShowHelp", "使用帮助",
        "ShowAbout", "关于",
        "ToggleSuspend", "暂停/恢复脚本",
        "CloseWindowUnderMouse", "关闭当前窗口",
        "CopySelectedText", "复制选中内容",
        "CutSelectedText", "剪切选中内容",
        "PasteText", "粘贴",
        "CaptureScreen", "截取屏幕并保存",
        "OpenScreenshotsFolder", "打开截图文件夹",
        "ToggleDesktop", "显示/隐藏桌面",
        "OpenTaskManager", "打开任务管理器",
        "EmptyRecycleBin", "清空回收站",
        "ToggleWindowAlwaysOnTop", "切换窗口置顶",
        "ShowInstalledApps", "程序列表",
        "ShowHardwareInfo", "系统硬件信息",
        "ShowSystemInfo", "系统信息",
        "ShowClipboardHistory", "剪贴板历史",
        "ShowReminderManager", "定时任务（兼容旧配置名）",
        "ShowTimedAlertManager", "定时任务",
        "CaptureScreenRegion", "区域截图",
        "CaptureActiveWindow", "活动窗口截图",
        "ShowScreenshotMenu", "截图菜单",
        "WindowCenter", "窗口居中",
        "WindowHalfLeft", "窗口靠左半屏",
        "WindowHalfRight", "窗口靠右半屏",
        "WindowMaximize", "最大化窗口",
        "WindowRestore", "还原窗口",
        "WindowMoveNextMonitor", "窗口移到下一显示器",
        "VolumeUp", "音量增加",
        "VolumeDown", "音量减少",
        "VolumeMute", "切换静音",
        "MediaPlayPause", "播放/暂停",
        "MediaNext", "下一曲",
        "MediaPrev", "上一曲",
        "HideWindowUnderMouse", "隐藏当前窗口",
        "ShowHiddenWindowManager", "窗口隐藏管理",
        "RestoreAllHiddenWindows", "恢复所有隐藏窗口",
        "ShowConfigEditor", "配置设置",
        "ShowSectorMenu", "扇区速览",
        "ScheduleShutdownInput", "定时关机",
        "ScheduleRestartInput", "定时重启",
        "ScheduleLockInput", "定时锁屏",
        "CancelScheduledPowerTasks", "取消定时电源任务",
        "TogglePreventSleep", "阻止熄屏",
        "ToggleShowMenuIcon", "显示菜单图标",
        "ToggleShowSectorIcon", "显示扇区图标",
        "ReloadScript", "重载脚本",
        "ForceRefreshTRunner", "刷新界面",
        "ExitTRunner", "退出",
        "LaunchQuickLaunchAll", "一键启动：启动所有方案里勾选的程序",
        "LaunchQuickLaunchScheme", "一键启动：启动指定方案（扇区/菜单命令 ql:方案名）",
        "ShowQuickLaunchManager", "一键启动：管理启动方案与待启动程序",
        "ToggleStartup", "切换开机启动",
        "CancelScheduledShutdown", "取消已排定的关机/重启",
        "CaptureScreenToFile", "截图并保存到文件",
        "OpenScreensFolder", "打开截图文件夹",
        "ClearClipboardHistory", "清空剪贴板历史",
        "TestAlertNotification", "测试提醒通知",
        "OpenCircleMenuFromHotkey", "呼出圆形菜单",
        "OpenGlobalSettings", "打开全局设置",
        "OpenProfileManager", "打开场景方案管理",
        "OpenProfileManagerFromTray", "打开场景方案（托盘入口）",
        "ExitHiddenManager", "退出窗口隐藏管理"
    )

    dirs := ["Core", "UI", "Tray", "Editor", "Features", "Features\Apps", "Features\Windows",
        "Features\Screen", "Features\Clipboard", "Features\Hardware", "Features\Power",
        "Features\Audio", "Features\Alert"]
    for d in dirs {
        loop files, A_ScriptDir "\" d "\*.ahk" {
            try text := FileRead(A_LoopFilePath, "UTF-8")
            catch
                continue
            pos := 1
            while RegExMatch(text, "m)^([A-Za-z_][A-Za-z0-9_]*)\s*\([^`r`n]*\)\s*\{", &m, pos) {
                name := m[1]
                if !EditorState.FunctionList.Has(name)
                    EditorState.FunctionList[name] := "内部函数：" name
                pos := m.Pos + m.Len
            }
        }
    }
}

GetFunctionDisplayName(fn) {
    if IsObject(EditorState.FunctionList) && EditorState.FunctionList.Has(fn) {
        cn := EditorState.FunctionList[fn]
        if (cn != "" && !RegExMatch(cn, "^内部函数："))
            return cn
    }
    return fn
}

FormatFunctionLabel(fn) {
    if !IsObject(EditorState.FunctionList) || !EditorState.FunctionList.Has(fn)
        return fn
    cn := EditorState.FunctionList[fn]
    if (cn = "" || cn = fn)
        return fn
    if RegExMatch(cn, "^内部函数：")
        return fn
    return fn "（" cn "）"
}

; "ShowHardwareInfo（系统硬件信息）" / "系统硬件信息（ShowHardwareInfo）" / "ShowHardwareInfo"
ParseFunctionNameFromLabel(label) {
    label := Trim(label)
    if (label = "")
        return ""
    if RegExMatch(label, "^([A-Za-z_][A-Za-z0-9_]*)（", &m)
        return m[1]
    if RegExMatch(label, "（([A-Za-z_][A-Za-z0-9_]*)）$", &m)
        return m[1]
    return label
}

FillFunctionCombo(cbo) {
    items := []
    labelMap := Map()
    if IsObject(EditorState.FunctionList) {
        for fn, cn in EditorState.FunctionList {
            ; 带「内部函数：」前缀的是需要参数或编辑器环境、无法从菜单/扇区直接调用的
            ; 辅助函数，不出现在下拉里（保留在映射中以便旧配置回填显示）
            if RegExMatch(cn, "^内部函数：")
                continue
            label := FormatFunctionLabel(fn)
            items.Push(label)
            labelMap[fn] := label
        }
    }
    if items.Length
        cbo.Add(items)
    return labelMap
}

SelectFunctionInCombo(cbo, fn, labelMap) {
    fn := Trim(fn)
    if (fn = "")
        return
    if IsObject(labelMap) && labelMap.Has(fn)
        cbo.Text := labelMap[fn]
    else
        cbo.Text := fn
}

; 背景模式：配置值 ↔ 中文显示（配置文件里仍存 default/transparent/comfortable）
BackgroundModeZh(en) {
    return en = "default" ? "标准" : en = "transparent" ? "全透明" : en = "comfortable" ? "宽松" : en
}

BackgroundModeEn(zh) {
    return zh = "标准" ? "default" : zh = "全透明" ? "transparent" : zh = "宽松" ? "comfortable" : zh
}

; 扇区类型的中文显示名 ↔ 配置值映射（配置文件里仍存 run/menu/function）
SectorTypeZh(en) {
    return en = "run" ? "启动程序" : en = "menu" ? "子菜单" : en = "function" ? "系统功能" : en
}

SectorTypeEn(zh) {
    return zh = "启动程序" ? "run" : zh = "子菜单" ? "menu" : zh = "系统功能" ? "function" : zh
}

SortNumeric(arr) {
    out := []
    for _, v in arr
        out.Push(v)
    loop out.Length - 1 {
        i := A_Index + 1
        j := i - 1
        key := out[i]
        while (j >= 1 && Integer(out[j]) > Integer(key)) {
            out[j + 1] := out[j]
            j--
        }
        out[j + 1] := key
    }
    return out
}

; ============================================================
;  5.4 主窗口
; ============================================================
BuildMainGui() {
    g := Gui("", AppName " " AppVersion " - 配置设置")
    EditorState.MainGui := g
    g.SetFont("s10", "微软雅黑")
    g.OnEvent("Close", ConfirmCloseEditor)

    lv := g.Add("ListView", "x10 y10 w1080 h490 Grid -Multi", ["编号", "名称", "类型", "目标/函数", "图标"])
    EditorState.LV := lv
    lv.OnEvent("DoubleClick", (*) => EditSector())

    bAdd := g.Add("Button", "x10 y+10 w70", "新增")
    bEdit := g.Add("Button", "x+8 w70", "编辑")
    bItems := g.Add("Button", "x+8 w100", "编辑菜单项")
    bDel := g.Add("Button", "x+8 w70", "删除")
    bUp := g.Add("Button", "x+15 w70", "上移")
    bDown := g.Add("Button", "x+8 w70", "下移")
    bTop := g.Add("Button", "x+8 w70", "置顶")
    bBottom := g.Add("Button", "x+8 w70", "置底")
    bSave := g.Add("Button", "x+18 w95 Default", "保存配置")
    bProfile := g.Add("Button", "x+8 w80", "场景方案")
    bGlobal := g.Add("Button", "x+8 w80", "全局设置")
    bClose := g.Add("Button", "x+10 w80", "关闭")

    bAdd.OnEvent("Click", AddSector)
    bEdit.OnEvent("Click", EditSector)
    bItems.OnEvent("Click", EditMenuItemsFromMain)
    bDel.OnEvent("Click", DeleteSector)
    bUp.OnEvent("Click", MoveSectorUp)
    bDown.OnEvent("Click", MoveSectorDown)
    bTop.OnEvent("Click", MoveSectorTop)
    bBottom.OnEvent("Click", MoveSectorBottom)
    bSave.OnEvent("Click", (*) => SaveConfigFile(true))
    bProfile.OnEvent("Click", OpenProfileManager)
    bGlobal.OnEvent("Click", OpenGlobalSettings)
    bClose.OnEvent("Click", ConfirmCloseEditor)

    RefreshListView()
    UpdateConfigEditorTitle()
    g.Show("w1100 h550")
}

RefreshListView() {
    lv := EditorState.LV
    if !IsObject(lv)
        return
    lv.Delete()
    keys := []
    for key in EditorState.Sectors
        keys.Push(key)
    for key in SortNumeric(keys) {
        sec := EditorState.Sectors[key]
        target := ""
        sectorType := sec.Has("type") ? sec["type"] : "run"
        if (sectorType = "run")
            target := sec.Has("target") ? sec["target"] : ""
        else if (sectorType = "function") {
            fn := sec.Has("function") ? sec["function"] : ""
            cn := GetFunctionDisplayName(fn)
            target := (cn != fn && cn != "") ? fn "（" cn "）" : fn
        }
        lv.Add(, key, sec.Has("name") ? sec["name"] : "", SectorTypeZh(sectorType), target, sec.Has("icon") ? sec["icon"] : "")
    }
    loop 5
        lv.ModifyCol(A_Index, "AutoHdr")
}

SelectedSectorKey() {
    lv := EditorState.LV
    row := lv.GetNext()
    if !row
        return ""
    return lv.GetText(row, 1)
}

AddSector(*) {
    max := 0
    for key in EditorState.Sectors {
        n := Integer(key)
        if n > max
            max := n
    }
    EditSectorDialog(String(max + 1), true)
}

EditSector(*) {
    key := SelectedSectorKey()
    if (key = "") {
        ShowInlineToast(EditorState.MainGui, "请先在列表里选中一个扇区，再点「编辑」。")
        return
    }
    EditSectorDialog(key, false)
}

EditSectorDialog(key, isNew := false) {
    if isNew {
        sec := Map("name", "新扇区", "type", "run", "target", "", "function", "", "icon", "", "items", [], "sub", Map())
    } else {
        sec := EditorState.Sectors[key]
        NormalizeSector(sec, key)
    }

    parent := EditorState.MainGui
    parent.Opt("+Disabled")
    g := Gui("", isNew ? "新增扇区" : "编辑扇区 " key)
    g.SetFont("s10", "微软雅黑")

    g.Add("Text", "x10 y10 w80", "编号:")
    txtKey := g.Add("Edit", "x+10 w90 Number", key)
    g.Add("Text", "x10 y+10 w80", "名称:")
    txtName := g.Add("Edit", "x+10 w320", sec["name"])
    g.Add("Text", "x10 y+10 w80", "类型:")
    typeIndex := sec["type"] = "run" ? 1 : sec["type"] = "menu" ? 2 : 3
    cbType := g.Add("DropDownList", "x+10 w140 Choose" typeIndex, ["启动程序", "子菜单", "系统功能"])
    g.Add("Text", "x10 y+10 w80", "目标:")
    txtTarget := g.Add("Edit", "x+10 w320", sec.Has("target") ? sec["target"] : "")
    g.Add("Text", "x10 y+10 w80", "函数名:")
    cboFunc := g.Add("ComboBox", "x+10 w320")
    current := sec.Has("function") ? sec["function"] : ""
    funcLabelMap := FillFunctionCombo(cboFunc)
    SelectFunctionInCombo(cboFunc, current, funcLabelMap)
    g.Add("Text", "x10 y+6 w470 c666666", "下拉里只列出可直接调用的功能函数（已给中文名）；需要参数的内部辅助函数不在列表中。")

    g.Add("Text", "x10 y+10 w80", "图标文件:")
    txtIconFile := g.Add("Edit", "x+10 w260")
    btnBrowse := g.Add("Button", "x+6 w70", "浏览...")
    g.Add("Text", "x10 y+10 w80", "图标索引:")
    txtIconIndex := g.Add("Edit", "x+10 w80 Number", "0")
    g.Add("UpDown", "Range0-9999", 0)
    oldIconSpec := sec.Has("icon") ? sec["icon"] : ""
    oldTarget := sec.Has("target") ? sec["target"] : ""
    IconEditor.Init(oldIconSpec, oldTarget, txtIconFile, txtIconIndex)
    ; 原有图标内容不算手工修改：目标改为新的 EXE 后照常自动跟随；只有本次编辑中手工改过/浏览选过才保护
    debouncer := IconAutoFillDebouncer(txtTarget, txtIconFile, txtIconIndex, 400, false, false)
    BrowseIcon(*) {
        IconEditor.Browse(g, txtIconFile, txtIconIndex)
        if (Trim(txtIconFile.Value) != "")
            debouncer.manual := true
    }
    btnBrowse.OnEvent("Click", BrowseIcon)
    txtTarget.OnEvent("Change", debouncer.changeHandler)
    txtTarget.OnEvent("LoseFocus", debouncer.loseFocusHandler)

    note := g.Add("Text", "x10 y+10 w470 c666666", "目标改为新的 EXE 后，图标文件与索引自动跟随（约 400ms 或离开目标框时检查），原有图标内容会被替换。`n仅本次编辑中手工填写或「浏览...」选过图标后才不再被自动覆盖。")
    note.SetFont("s9", "微软雅黑")

    btnMenu := g.Add("Button", "x10 y+15 w120", "编辑菜单项")
    btnMenu.OnEvent("Click", (*) => EditMenuItems(sec, g))
    btnSave := g.Add("Button", "x+15 w80 Default", "保存")
    btnCancel := g.Add("Button", "x+10 w80", "取消")

    UpdateFields(*) {
        t := SectorTypeEn(cbType.Text)
        txtTarget.Enabled := (t = "run")
        cboFunc.Enabled := (t = "function")
        btnMenu.Enabled := (t = "menu")
        if (t != "run")
            debouncer.Disable()
        else
            debouncer.Enable()
    }
    cbType.OnEvent("Change", UpdateFields)
    OnFunctionChange(*) {
        fn := ParseFunctionNameFromLabel(cboFunc.Text)
        if (fn = "")
            return
        txtName.Value := GetFunctionDisplayName(fn)
    }
    cboFunc.OnEvent("Change", OnFunctionChange)

    Close(*) {
        debouncer.Stop()
        SafeDestroy(g, parent)
    }
    Save(*) {
        newKey := Trim(txtKey.Value)
        if !RegExMatch(newKey, "^\d+$") {
            ShowInlineToast(g, "编号必须是数字。")
            return
        }
        if EditorState.Sectors.Has(newKey) && (!isNew && newKey != key) {
            ShowInlineToast(g, "编号 " newKey " 已存在，请换一个。")
            return
        }
        if (SectorTypeEn(cbType.Text) = "run") {
            debouncer.Stop()
            debouncer.Execute()
        }
        if (Trim(txtName.Value) = "" && SectorTypeEn(cbType.Text) != "function") {
            ShowInlineToast(g, "请填写扇区名称，否则圆环上会显示为空白。")
            return
        }
        sec["name"] := Trim(txtName.Value)
        sec["type"] := SectorTypeEn(cbType.Text)
        sec["target"] := Trim(txtTarget.Value)
        sec["function"] := ParseFunctionNameFromLabel(cboFunc.Text)
        sec["icon"] := IconEditor.Read(txtIconFile, txtIconIndex)
        if (sec["type"] != "menu") {
            sec["items"] := []
            sec["sub"] := Map()
        } else {
            if (Type(sec["items"]) != "Array")
                sec["items"] := []
            if (Type(sec["sub"]) != "Map")
                sec["sub"] := Map()
        }
        if !isNew && newKey != key
            EditorState.Sectors.Delete(key)
        EditorState.Sectors[newKey] := sec
        EditorState.Modified := true
        debouncer.Stop()
        SafeDestroy(g, parent)
        RefreshListView()
    }
    g.OnEvent("Close", Close)
    g.OnEvent("Escape", Close)
    btnSave.OnEvent("Click", Save)
    btnCancel.OnEvent("Click", Close)
    UpdateFields()
    g.Show("w500 h420")
}

EditMenuItemsFromMain(*) {
    key := SelectedSectorKey()
    if (key = "") {
        ShowInlineToast(EditorState.MainGui, "请先在列表里选中一个扇区，再点「编辑菜单项」。")
        return
    }
    sec := EditorState.Sectors[key]
    if (sec["type"] != "menu") {
        ShowInlineToast(EditorState.MainGui, "当前扇区不是 menu 类型，没有菜单项可编辑。")
        return
    }
    EditMenuItems(sec, EditorState.MainGui)
}

EditMenuItems(sec, parent) {
    if !sec.Has("items") || Type(sec["items"]) != "Array"
        sec["items"] := []
    if !sec.Has("sub") || Type(sec["sub"]) != "Map"
        sec["sub"] := Map()
    MenuEditorWindow(sec, "items", "编辑菜单项", parent, sec)
}

; ============================================================
;  5.5 菜单项编辑器（含子菜单）
; ============================================================
MenuEditorWindow(ownerMap, listKey, title, parent, rootSec := "") {
    if (rootSec = "")
        rootSec := ownerMap
    parent.Opt("+Disabled")
    g := Gui("", title)
    g.SetFont("s10", "微软雅黑")
    lv := g.Add("ListView", "x10 y10 w790 h290 Grid -Multi", ["文本", "命令", "图标"])
    list := ownerMap.Has(listKey) ? ownerMap[listKey] : []
    if (Type(list) != "Array")
        list := []
    PopulateItemLV(lv, list)

    btnAdd := g.Add("Button", "x10 y+10 w70", "添加")
    btnEdit := g.Add("Button", "x+8 w70", "编辑")
    btnSub := g.Add("Button", "x+8 w100", "编辑子菜单")
    btnDel := g.Add("Button", "x+8 w70", "删除")
    btnUp := g.Add("Button", "x+18 w70", "上移")
    btnDown := g.Add("Button", "x+8 w70", "下移")
    btnTop := g.Add("Button", "x+8 w70", "置顶")
    btnBottom := g.Add("Button", "x+8 w70", "置底")
    btnSave := g.Add("Button", "x+18 w100 Default", "保存并关闭")

    Close(*) => SafeDestroy(g, parent)
    Add(*) => OpenMenuItemEditor(g, lv, 0)
    Edit(*) {
        row := lv.GetNext()
        if row
            OpenMenuItemEditor(g, lv, row)
        else
            ShowInlineToast(g, "请先在列表里选中一个菜单项。")
    }
    Del(*) {
        row := lv.GetNext()
        if row
            lv.Delete(row)
    }
    Up(*) => MoveListViewRow(lv, -1)
    Down(*) => MoveListViewRow(lv, 1)
    Top(*) => MoveListViewRowToEdge(lv, true)
    Bottom(*) => MoveListViewRowToEdge(lv, false)
    Sub(*) {
        row := lv.GetNext()
        if !row {
            ShowInlineToast(g, "请先在列表里选中一个菜单项。")
            return
        }
        cmd := lv.GetText(row, 2)
        if SubStr(cmd, 1, 1) != ">" {
            ShowInlineToast(g, "当前项不是子菜单项，无法编辑子菜单。")
            return
        }
        name := SubStr(cmd, 2)
        if !rootSec.Has("sub") || Type(rootSec["sub"]) != "Map"
            rootSec["sub"] := Map()
        if !rootSec["sub"].Has(name)
            rootSec["sub"][name] := []
        MenuEditorWindow(rootSec["sub"], name, "编辑子菜单：" name, g, rootSec)
    }
    Save(*) {
        ownerMap[listKey] := ReadItemLV(lv)
        EditorState.Modified := true
        SafeDestroy(g, parent)
    }

    g.OnEvent("Close", Close)
    g.OnEvent("Escape", Close)
    lv.OnEvent("DoubleClick", Edit)
    btnAdd.OnEvent("Click", Add)
    btnEdit.OnEvent("Click", Edit)
    btnDel.OnEvent("Click", Del)
    btnUp.OnEvent("Click", Up)
    btnDown.OnEvent("Click", Down)
    btnTop.OnEvent("Click", Top)
    btnBottom.OnEvent("Click", Bottom)
    btnSub.OnEvent("Click", Sub)
    btnSave.OnEvent("Click", Save)
    g.Show("w820 h360")
}

PopulateItemLV(lv, items) {
    for item in items {
        if Type(item) != "Map"
            continue
        cmd := item.Has("cmd") ? item["cmd"] : ""
        dispText := (cmd = "---") ? "── 分隔线 ──" : (item.Has("text") ? item["text"] : "")
        lv.Add(, dispText, cmd, item.Has("icon") ? item["icon"] : "")
    }
    loop 3
        lv.ModifyCol(A_Index, "AutoHdr")
}

ReadItemLV(lv) {
    items := []
    loop lv.GetCount() {
        m := Map()
        cmd := lv.GetText(A_Index, 2)
        m["text"] := (cmd = "---") ? "" : lv.GetText(A_Index, 1)
        m["cmd"] := cmd
        m["icon"] := lv.GetText(A_Index, 3)
        items.Push(m)
    }
    return items
}

GetListViewTopIndex(lv) {
    if !IsObject(lv)
        return 0
    try
        return DllCall("SendMessageW", "Ptr", lv.Hwnd, "UInt", 0x1027, "Ptr", 0, "Ptr", 0, "Ptr")
    return 0
}

GetListViewRowHeight(lv) {
    if !IsObject(lv)
        return 20
    if (lv.GetCount() <= 0)
        return 20

    rect := Buffer(16, 0)
    NumPut("Int", 0, rect, 0)
    DllCall("SendMessageW", "Ptr", lv.Hwnd, "UInt", 0x100E, "Ptr", 0, "Ptr", rect.Ptr)

    top := NumGet(rect, 4, "Int")
    bottom := NumGet(rect, 12, "Int")
    height := bottom - top
    return height > 0 ? height : 20
}

RestoreListViewView(lv, oldTopIndex, selectedRow) {
    if !IsObject(lv)
        return
    count := lv.GetCount()
    if (count <= 0)
        return

    rowHeight := GetListViewRowHeight(lv)
    lv.GetPos(&x, &y, &w, &h)
    visibleRows := Max(1, Floor(h / rowHeight) - 1)

    if (selectedRow < oldTopIndex)
        newTop := selectedRow
    else if (selectedRow >= oldTopIndex + visibleRows)
        newTop := selectedRow - visibleRows + 1
    else
        newTop := oldTopIndex

    maxTop := Max(0, count - visibleRows)
    if (newTop > maxTop)
        newTop := maxTop
    if (newTop < 0)
        newTop := 0

    DllCall("SendMessageW", "Ptr", lv.Hwnd, "UInt", 0x1014, "Ptr", 0, "Ptr", newTop * rowHeight)
    lv.Modify(selectedRow + 1, "Select")
}

MoveListViewRow(lv, direction) {
    row := lv.GetNext()
    if !row
        return
    target := row + direction
    if target < 1 || target > lv.GetCount()
        return

    oldTop := GetListViewTopIndex(lv)
    arr := ReadItemLV(lv)
    tmp := arr[row]
    arr[row] := arr[target]
    arr[target] := tmp
    lv.Delete()
    PopulateItemLV(lv, arr)
    RestoreListViewView(lv, oldTop, target - 1)
}

; 「置顶」「置底」：把选中行直接移到首/末位，其余行顺延
MoveListViewRowToEdge(lv, toTop) {
    row := lv.GetNext()
    if !row
        return
    count := lv.GetCount()
    if (count <= 1)
        return
    target := toTop ? 1 : count
    if (row = target)
        return

    oldTop := GetListViewTopIndex(lv)
    arr := ReadItemLV(lv)
    item := arr[row]
    arr.RemoveAt(row)
    if toTop
        arr.InsertAt(1, item)
    else
        arr.Push(item)
    lv.Delete()
    PopulateItemLV(lv, arr)
    RestoreListViewView(lv, oldTop, target - 1)
}

OpenMenuItemEditor(parent, lv, row) {
    cmd := row ? lv.GetText(row, 2) : ""
    text := (row && cmd = "---") ? "" : (row ? lv.GetText(row, 1) : "")
    icon := row ? lv.GetText(row, 3) : ""
    parent.Opt("+Disabled")
    g := CreateMenuItemEditorGui(text, cmd, icon, row, parent, lv)
    g.Show("w500 h400")
}

CreateMenuItemEditorGui(defText, defCmd := "", defIcon := "", row := 0, parentGui := 0, lvCtrl := 0) {
    g := Gui("", row ? "编辑菜单项" : "新增菜单项")
    g.SetFont("s10", "微软雅黑")
    g.Add("Text", "x10 y10 w70", "文本:")
    txtText := g.Add("Edit", "x+10 w350", defText)
    g.Add("Text", "x10 y+12 w70", "类型:")
    cbType := g.Add("DropDownList", "x+10 w180 Choose1", ["运行命令", "内部函数", "子菜单", "分隔线"])
    g.Add("Text", "x10 y+12 w70", "函数:")
    cbo := g.Add("ComboBox", "x+10 w350")
    menuFuncLabelMap := FillFunctionCombo(cbo)
    g.Add("Text", "x10 y+12 w70", "命令:")
    txtCmd := g.Add("Edit", "x+10 w350", defCmd)
    g.Add("Text", "x10 y+12 w70", "图标文件:")
    txtIconFile := g.Add("Edit", "x+10 w270")
    btnBrowse := g.Add("Button", "x+8 w75", "浏览...")
    g.Add("Text", "x10 y+12 w70", "图标索引:")
    txtIconIndex := g.Add("Edit", "x+10 w80 Number", "0")
    g.Add("UpDown", "Range0-9999", 0)
    IconEditor.Init(defIcon, defCmd, txtIconFile, txtIconIndex)
    ; 原有图标内容不算手工修改；仅本次编辑中手工改过/浏览选过才保护
    debounce := IconAutoFillDebouncer(txtCmd, txtIconFile, txtIconIndex, 400, false, false)

    DetectType() {
        cmd := Trim(defCmd)
        if (cmd = "---") {
            cbType.Value := 4
        } else if SubStr(cmd, 1, 1) = ">" {
            cbType.Value := 3
        } else if RegExMatch(cmd, "i)^function:(.+)$", &m) {
            cbType.Value := 2
            SelectFunctionInCombo(cbo, Trim(m[1]), menuFuncLabelMap)
        } else {
            cbType.Value := 1
        }
    }
    Update(*) {
        t := cbType.Value
        txtText.Enabled := (t != 4)
        txtCmd.Enabled := (t = 1 || t = 3)
        cbo.Enabled := (t = 2)
        txtIconFile.Enabled := (t != 4)
        txtIconIndex.Enabled := (t != 4)
        btnBrowse.Enabled := (t != 4)
        if (t = 1)
            debounce.Enable()
        else
            debounce.Disable()
    }
    ; 命令框输入 --- 时实时识别为分隔线
    DetectSeparatorLive(*) {
        if (Trim(txtCmd.Value) = "---" && cbType.Value != 4) {
            cbType.Value := 4
            Update()
            ShowInlineToast(g, "已识别为分隔线：文本、函数、命令、图标均可留空。")
        }
    }
    DetectType()
    Update()
    cbType.OnEvent("Change", Update)
    OnMenuFunctionChange(*) {
        fn := ParseFunctionNameFromLabel(cbo.Text)
        if (fn = "")
            return
        cbType.Value := 2
        txtCmd.Value := "function:" fn
        txtText.Value := GetFunctionDisplayName(fn)
    }
    cbo.OnEvent("Change", OnMenuFunctionChange)
    txtCmd.OnEvent("Change", DetectSeparatorLive)
    txtCmd.OnEvent("Change", debounce.changeHandler)
    txtCmd.OnEvent("LoseFocus", debounce.loseFocusHandler)
    BrowseMenuIcon(*) {
        IconEditor.Browse(g, txtIconFile, txtIconIndex)
        if (Trim(txtIconFile.Value) != "")
            debounce.manual := true
    }
    btnBrowse.OnEvent("Click", BrowseMenuIcon)

    Close(*) {
        debounce.Stop()
        SafeDestroy(g, parentGui)
    }
    Save(*) {
        if (cbType.Value = 1) {
            debounce.Stop()
            debounce.Execute()
        }
        text := Trim(txtText.Value)
        cmd := Trim(txtCmd.Value)
        if (cbType.Value = 4) {
            ; 分隔线：所有字段均可留空，配置里 cmd 固定为 ---
            text := ""
            cmd := "---"
        } else if (text = "") {
            ShowInlineToast(g, "菜单项文本不能为空。")
            return
        }
        if (cbType.Value = 2) {
            fn := ParseFunctionNameFromLabel(cbo.Text)
            if (fn = "") {
                ShowInlineToast(g, "请先在函数下拉框里选择一个内部函数。")
                return
            }
            cmd := "function:" fn
        } else if (cbType.Value = 3) {
            if (cmd = "") {
                ShowInlineToast(g, "请输入子菜单名称。")
                return
            }
            if SubStr(cmd, 1, 1) != ">"
                cmd := ">" cmd
        } else if (cbType.Value = 1 && cmd = "") {
            ShowInlineToast(g, "请输入要运行的命令。")
            return
        }
        icon := (cbType.Value = 4) ? "" : IconEditor.Read(txtIconFile, txtIconIndex)
        if row
            lvCtrl.Modify(row, , text, cmd, icon)
        else
            lvCtrl.Add(, text, cmd, icon)
        debounce.Stop()
        SafeDestroy(g, parentGui)
    }
    g.OnEvent("Close", Close)
    g.OnEvent("Escape", Close)
    g.Add("Text", "x10 y+12 w470 c666666", "可空与必填：文本必填（分隔线可为空）；命令必填（类型=运行命令/子菜单时），输入 --- 自动识别为分隔线；函数必选（类型=内部函数时）；图标可空。运行命令改为新的 EXE 后图标自动跟随，仅本次手工改过图标才不再覆盖。")
    ok := g.Add("Button", "x10 y+18 w90 Default", "确定")
    cancel := g.Add("Button", "x+10 w90", "取消")
    ok.OnEvent("Click", Save)
    cancel.OnEvent("Click", Close)
    return g
}

SafeDestroy(childGui, parentGui) {
    try
        parentHwnd := parentGui.Hwnd
    catch
        parentHwnd := 0

    try childGui.Destroy()

    if (parentHwnd) {
        try parentGui.Opt("-Disabled")
        try parentGui.Show("NA")
        SetTimer(ForceActivateParent.Bind(parentHwnd), -30)
    }
}

ForceActivateParent(hwnd) {
    if !hwnd
        return
    try {
        if !DllCall("IsWindow", "Ptr", hwnd)
            return
        DllCall("EnableWindow", "Ptr", hwnd, "Int", 1)
        DllCall("BringWindowToTop", "Ptr", hwnd)
        DllCall("SetForegroundWindow", "Ptr", hwnd)
        try WinActivate("ahk_id " hwnd)
    }
}

DeleteSector(*) {
    key := SelectedSectorKey()
    if key = ""
        return
    ; 删除是不可撤销的破坏性操作 → 保持模态确认框，并绑定 owner 保证压在最前
    if (OwnedMsgBox(EditorState.MainGui, "确定删除扇区 " key "？`n`n删除后需保存配置才会写入文件。",
        AppName " " AppVersion " - 配置设置", "YesNo Icon!") != "Yes")
        return
    EditorState.Sectors.Delete(key)
    EditorState.Modified := true
    RefreshListView()
}

MoveSectorUp(*) => MoveSector(-1)
MoveSectorDown(*) => MoveSector(1)
MoveSectorTop(*) => MoveSectorToEdge(true)
MoveSectorBottom(*) => MoveSectorToEdge(false)

MoveSector(direction) {
    lv := EditorState.LV
    row := lv.GetNext()
    if !row
        return
    target := row + direction
    if target < 1 || target > lv.GetCount()
        return

    oldTop := GetListViewTopIndex(lv)
    key1 := lv.GetText(row, 1)
    key2 := lv.GetText(target, 1)
    sec1 := EditorState.Sectors.Delete(key1)
    sec2 := EditorState.Sectors.Delete(key2)
    EditorState.Sectors[key2] := sec1
    EditorState.Sectors[key1] := sec2
    EditorState.Modified := true
    RefreshListView()
    RestoreListViewView(EditorState.LV, oldTop, target - 1)
}

; 置顶 / 置底：把选中扇区移到首位 / 末位，其余扇区顺延并重排编号 1..N
MoveSectorToEdge(toTop) {
    lv := EditorState.LV
    row := lv.GetNext()
    if !row
        return
    count := lv.GetCount()
    if (count <= 1)
        return
    target := toTop ? 1 : count
    if (row = target)
        return

    oldTop := GetListViewTopIndex(lv)

    keys := []
    list := []
    loop count {
        k := lv.GetText(A_Index, 1)
        keys.Push(k)
        list.Push(EditorState.Sectors[k])
    }

    item := list[row]
    list.RemoveAt(row)
    if toTop
        list.InsertAt(1, item)
    else
        list.Push(item)

    EditorState.Sectors := Map()
    for i, sec in list
        EditorState.Sectors[String(i)] := sec

    EditorState.Modified := true
    RefreshListView()
    RestoreListViewView(EditorState.LV, oldTop, target - 1)
}

; ============================================================
;  5.6 全局设置（appearance 等，含辅助线与倒计时相关参数）
; ============================================================

; 颜色行：只读 HEX 框 + 「选」按钮 + 色块预览。
; 颜色不再靠手输，"选"按钮弹系统取色面板，回填的就是选中的颜色。
; （COLORREF 是 BBGGRR，转换在 Core\GdiPlus.ahk 的 ColorRefToHex 里做，
;   这样"选红色显示出来就是红色"，不会红蓝颠倒。）
ColorRow(g, labelText, initial) {
    g.Add("Text", "x20 y+10 w120", labelText)
    hex := NormalizeHexColor(initial)
    edt := g.Add("Edit", "x150 yp-4 w100 ReadOnly Uppercase Center", hex)
    btn := g.Add("Button", "x+6 yp-6 w44", "选")
    sw := g.Add("Text", "x+8 yp w28 h22 Border", "")

    ; 记录色块信息：静态文本控件的背景色创建后不能再改，只能整块重建
    holder := Map("gui", g, "ctl", sw, "hex", hex)
    SetSwatchColor(holder, hex)

    btn.OnEvent("Click", (*) => PickColorInto(g, edt, holder))
    ; 定位锚点：色块比输入框矮且位置上移，若让下一行直接从色块算 y+10，
    ; 行距会被压短、逐行错位。这个 1×1 隐藏控件把"行底"垫回正常位置。
    g.Add("Text", "x150 yp+28 w1 h1 Hidden", "")
    return edt
}

; 重建色块控件来应用新颜色。
; 两个坑都要绕开：
;  1) Opt("+BackgroundXXXXXX") 对已存在的静态文本不生效；
;  2) AHK v2 的 Gui 控件**没有** Destroy() 方法，写成 ctl.Destroy() 会静默失败，
;     旧色块还在原地压着新色块 —— 这就是"HEX 变了、色块不变"的真正原因。
;     必须用 DestroyWindow 销毁后按原位重建。
SetSwatchColor(holder, hex) {
    if !IsObject(holder)
        return
    g := holder["gui"]
    old := holder["ctl"]
    x := 0, y := 0, w := 28, h := 22
    if IsObject(old) {
        try old.GetPos(&x, &y, &w, &h)
        try DllCall("user32\DestroyWindow", "Ptr", old.Hwnd)
    }
    opt := "x" x " y" y " w" w " h" h " Border"
    if (hex != "")
        opt .= " Background" hex
    try holder["ctl"] := g.Add("Text", opt, "")
    holder["hex"] := hex
    try DllCall("user32\InvalidateRect", "Ptr", g.Hwnd, "Ptr", 0, "Int", 1)
}

PickColorInto(ownerGui, edt, holder) {
    hex := PickColorHex(ownerGui.Hwnd, edt.Value)
    if (hex = "")
        return
    edt.Value := hex
    SetSwatchColor(holder, hex)
}

SafeHexColor(value, fallback) {
    h := NormalizeHexColor(value)
    return (h = "") ? fallback : h
}

OpenGlobalSettings(*) {
    parent := EditorState.MainGui
    parent.Opt("+Disabled")
    g := Gui("", "全局配置")
    g.SetFont("s10", "微软雅黑")
    data := EditorState.ConfigData
    app := data.Has("appearance") && Type(data["appearance"]) = "Map" ? data["appearance"] : Map()

    chkMenu := g.Add("Checkbox", "x20 y20", "菜单项显示图标")
    chkSector := g.Add("Checkbox", "x20 y+8", "扇区显示图标")

    ; V0.31：扇区图标大小三档（只影响圆环画面；速览菜单由系统绘制，尺寸不可改）
    g.Add("Text", "x20 y+10 w120", "扇区图标大小:")
    cbIconSize := g.Add("DropDownList", "x150 yp-4 w100", ["小", "中", "大"])
    curIconSize := app.Has("iconSize") ? String(app["iconSize"]) : "medium"
    switch curIconSize {
        case "small": cbIconSize.Value := 1
        case "large": cbIconSize.Value := 3
        default: cbIconSize.Value := 2
    }
    g.Add("Text", "x+8 yp+4 w190 c666666", "仅圆环；速览菜单由系统绘制")

    g.Add("Text", "x20 y+16 w120", "窗口尺寸:")
    edtSize := g.Add("Edit", "x150 yp-4 w100 Number", app.Has("windowSize") ? app["windowSize"] : 500)
    g.Add("Text", "x20 y+10 w120", "外圈半径:")
    edtRadius := g.Add("Edit", "x150 yp-4 w100 Number", app.Has("outerRadius") ? app["outerRadius"] : 250)
    edtPen := ColorRow(g, "分割线颜色:", app.Has("penColor") ? app["penColor"] : "FFFFFF")
    g.Add("Text", "x20 y+10 w120", "分割线宽度:")
    edtPenW := g.Add("Edit", "x150 yp-4 w100 Number", app.Has("penWidth") ? app["penWidth"] : 2)
    edtBg := ColorRow(g, "背景颜色:", app.Has("bgColor") ? app["bgColor"] : "F0F0F0")
    edtText := ColorRow(g, "文字颜色:", app.Has("textColor") ? app["textColor"] : "000000")
    g.Add("Text", "x20 y+10 w120", "字体大小:")
    edtFont := g.Add("Edit", "x150 yp-4 w100 Number", app.Has("fontSize") ? app["fontSize"] : 14)
    g.Add("Text", "x20 y+10 w120", "字体粗细:")
    edtWeight := g.Add("Edit", "x150 yp-4 w100 Number", app.Has("fontWeight") ? app["fontWeight"] : 700)
    g.Add("Text", "x20 y+10 w130", "取消半径(圆心区域):")
    edtEscape := g.Add("Edit", "x150 yp-4 w100 Number", app.Has("escapeRadius") ? app["escapeRadius"] : 40)
    g.Add("Text", "x20 y+10 w120", "背景模式:")
    cbBg := g.Add("DropDownList", "x150 yp-4 w100", ["标准", "全透明", "宽松"])
    cbBg.Text := BackgroundModeZh(app.Has("background") ? app["background"] : "default")
    g.Add("Text", "x20 y+10 w120", "背景透明度:")
    edtAlpha := g.Add("Edit", "x150 yp-4 w100 Number", app.Has("backgroundAlpha") ? app["backgroundAlpha"] : 230)
    ; V0.31.1：倒计时浮窗背景透明度（只改底板，文字不透明）
    g.Add("Text", "x20 y+10 w130", "倒计时背景透明度:")
    edtCdAlpha := g.Add("Edit", "x150 yp-4 w100 Number", app.Has("countdownBgAlpha") ? app["countdownBgAlpha"] : 165)
    g.Add("Text", "x+8 yp+4 w190 c666666", "0~255；只影响倒计时底板")

    g.Add("Text", "x20 y+16 w120 c666666", "高亮 / 辅助线")
    edtHi := ColorRow(g, "高亮颜色:", app.Has("highlightColor") ? app["highlightColor"] : "3399FF")
    g.Add("Text", "x20 y+10 w120", "高亮透明度:")
    edtHiA := g.Add("Edit", "x150 yp-4 w100 Number", app.Has("highlightAlpha") ? app["highlightAlpha"] : 80)
    edtGuide := ColorRow(g, "辅助线颜色:", app.Has("guideColor") ? app["guideColor"] : "8AA6A3")
    g.Add("Text", "x20 y+10 w120", "辅助线透明度:")
    edtGuideA := g.Add("Edit", "x150 yp-4 w100 Number", app.Has("guideAlpha") ? app["guideAlpha"] : 175)
    g.Add("Text", "x20 y+10 w120", "辅助线宽度:")
    edtGuideW := g.Add("Edit", "x150 yp-4 w100 Number", app.Has("guideWidth") ? app["guideWidth"] : 3)
    g.Add("Text", "x20 y+10 w120", "辅助点半径:")
    edtGuideR := g.Add("Edit", "x150 yp-4 w100 Number", app.Has("guideCenterRadius") ? app["guideCenterRadius"] : 3)

    chkMenu.Value := data.Has("showMenuIcon") ? data["showMenuIcon"] : 1
    chkSector.Value := data.Has("showSectorIcon") ? data["showSectorIcon"] : 1

    Save(*) {
        data["showMenuIcon"] := chkMenu.Value
        data["showSectorIcon"] := chkSector.Value
        if !data.Has("appearance") || Type(data["appearance"]) != "Map"
            data["appearance"] := Map()
        appMap := data["appearance"]
        appMap["windowSize"] := SafeIntegerValue(edtSize, 500, 100, 2000)
        appMap["outerRadius"] := SafeIntegerValue(edtRadius, 250, 50, 1000)
        appMap["penColor"] := SafeHexColor(edtPen.Value, "FFFFFF")
        appMap["penWidth"] := SafeIntegerValue(edtPenW, 2, 1, 20)
        appMap["bgColor"] := SafeHexColor(edtBg.Value, "F0F0F0")
        appMap["textColor"] := SafeHexColor(edtText.Value, "000000")
        appMap["fontSize"] := SafeIntegerValue(edtFont, 14, 6, 72)
        appMap["fontWeight"] := SafeIntegerValue(edtWeight, 700, 100, 900)
        appMap["iconSize"] := (cbIconSize.Value = 1) ? "small" : ((cbIconSize.Value = 3) ? "large" : "medium")
        appMap["escapeRadius"] := SafeIntegerValue(edtEscape, 40, 10, 300)
        appMap["background"] := BackgroundModeEn(cbBg.Text)
        appMap["backgroundAlpha"] := SafeIntegerValue(edtAlpha, 230, 0, 255)
        appMap["countdownBgAlpha"] := SafeIntegerValue(edtCdAlpha, 165, 0, 255)
        appMap["highlightColor"] := SafeHexColor(edtHi.Value, "3399FF")
        appMap["highlightAlpha"] := SafeIntegerValue(edtHiA, 80, 0, 255)
        appMap["guideColor"] := SafeHexColor(edtGuide.Value, "8AA6A3")
        appMap["guideAlpha"] := SafeIntegerValue(edtGuideA, 175, 0, 255)
        appMap["guideWidth"] := SafeIntegerValue(edtGuideW, 3, 1, 12)
        appMap["guideCenterRadius"] := SafeIntegerValue(edtGuideR, 3, 0, 30)
        EditorState.Modified := true
        SafeDestroy(g, parent)
        ; V0.31：全局设置的改动只进内存，还要点主窗口「保存配置」才落盘；
        ; 这里给个轻提示说清楚，避免以为已经写盘
        ShowInlineToast(parent, "全局设置已更新，点「保存配置」写入文件后生效。", 3000)
    }

    g.OnEvent("Close", (*) => SafeDestroy(g, parent))
    g.OnEvent("Escape", (*) => SafeDestroy(g, parent))
    ok := g.Add("Button", "x60 y+20 w80 Default", "确定")
    cancel := g.Add("Button", "x+20 w80", "取消")
    ok.OnEvent("Click", Save)
    cancel.OnEvent("Click", (*) => SafeDestroy(g, parent))
    ; 高度交给 AutoSize：内容多少就多高，避免底部留一大块空白
    g.Show("w380 AutoSize")
}

ConfirmCloseEditor(*) {
    if EditorState.Closing
        return

    if EditorState.Modified {
        prof := Trim(String(EditorState.EditingProfile))
        targetDesc := (prof != "") ? "场景方案「" prof "」的扇区" : "默认扇区"
        result := OwnedMsgBox(EditorState.MainGui,
            "当前正在编辑" targetDesc "，配置已经修改但尚未保存。`n`n是否保存后再关闭配置窗口？",
            AppName " " AppVersion " - 配置设置",
            "YesNoCancel Icon!"
        )
        if (result = "Cancel")
            return
        if (result = "Yes" && !SaveConfigFile(false))
            return
    }

    EditorState.Closing := true
    if IsObject(EditorState.MainGui)
        try EditorState.MainGui.Destroy()
    EditorState.MainGui := ""
    EditorState.LV := ""
    EditorState.Modified := false
    EditorState.Closing := false
}
