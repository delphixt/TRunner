; ============================================================
; Features/Windows/HiddenWindows.ahk — 窗口隐藏管理
;
; V0.28 修正：
;   1. "验证是否隐藏成功"原来用 WinExist 判断，但 DetectHiddenWindows 默认
;      关闭，WinExist 对已隐藏窗口永远返回 0，这个校验形同虚设。
;      改用 IsWindowVisible 直接判定。
;   2. 图标模式的 Gui 对象保存在局部变量里，函数返回后没有引用，
;      对象被回收后窗口可能直接消失。改为持有全局引用。
;   3. OnExit 里再挂一个恢复窗口的处理器，与主清理流程重复；
;      收敛到 ShutdownHiddenWindowManagerFeature 统一处理。
;   4. 同名窗口会互相覆盖列表项，改为自动加序号后缀。
;   5. 本文件里那份 CaptureScreenToFile / GetPngEncoderClsid 属于重复实现，
;      统一交给 Features/Screen/Capture.ahk 与 Core/GdiPlus.ahk。
; ============================================================

; ---------- 图标窗口的消息处理 ----------
OnMessage(0x0201, OnAnyLButtonDown)
OnMessage(0x0203, OnAnyDblClick)

OnAnyLButtonDown(wParam, lParam, msg, hwnd) {
    global HiddenMgrIconHwnd
    if (HiddenMgrIconHwnd != 0 && hwnd = HiddenMgrIconHwnd) {
        PostMessage(0xA1, 2, 0, , "ahk_id " hwnd)   ; 拖动图标窗口
        return 0
    }
}

OnAnyDblClick(wParam, lParam, msg, hwnd) {
    global HiddenMgrIconHwnd
    if (HiddenMgrIconHwnd != 0 && hwnd = HiddenMgrIconHwnd) {
        ToggleHiddenMgrExpand()
        return 0
    }
}

; ------------------------------------------------------------
; 隐藏鼠标下的窗口（供扇区调用）
; ------------------------------------------------------------
; 屏幕坐标处的顶层窗口（WindowFromPoint 拿到子窗口，再 GetAncestor 取根）
WindowRootAtPoint(x, y) {
    pt := Buffer(8, 0)
    NumPut("Int", x, pt, 0)
    NumPut("Int", y, pt, 4)
    hwnd := DllCall("WindowFromPoint", "Int64", NumGet(pt, 0, "Int64"), "Ptr")
    if !hwnd
        return 0
    hRoot := DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr")  ; GA_ROOT = 2
    return hRoot ? hRoot : hwnd
}

; 把 "Ctrl+Alt+H" 这类可读热键名规范化为 AHK 符号语法 "^!h"
NormalizeHotkeySyntax(raw) {
    s := Trim(String(raw))
    if (s = "")
        return ""
    ; 已经是符号语法（^ ! + # 组合）直接返回
    if RegExMatch(s, "i)^[#!+^]+[A-Za-z0-9]+$")
        return s
    if RegExMatch(s, "i)^(Ctrl|Alt|Shift|Win)(\+(Ctrl|Alt|Shift|Win))*\+[A-Za-z0-9]+$") {
        mods := "", key := ""
        for _, p in StrSplit(s, "+") {
            p := Trim(p)
            if RegExMatch(p, "i)^ctrl$")
                mods .= "^"
            else if RegExMatch(p, "i)^alt$")
                mods .= "!"
            else if RegExMatch(p, "i)^shift$")
                mods .= "+"
            else if RegExMatch(p, "i)^win$")
                mods .= "#"
            else
                key := p
        }
        return mods . key
    }
    return s
}

; 热键字符串是否合法（符号语法或 Ctrl+Alt+H 可读形式）
IsValidHotkeyString(raw) {
    s := NormalizeHotkeySyntax(raw)
    if (s = "" || StrLen(s) > 32)
        return false
    if RegExMatch(s, "i)^[#!+^]*[A-Za-z0-9]+$")
        return true
    if RegExMatch(s, "i)^[#!+^]*(Space|Enter|Esc|Tab|Delete|Insert|Home|End|PageUp|PageDown|Up|Down|Left|Right|CapsLock|NumLock|ScrollLock|PrintScreen|Pause|F([1-9]|1[0-9]|2[0-4]))$")
        return true
    return false
}

; 符号语法 -> Hotkey 控件显示用的可读形式（^!h -> Ctrl+Alt+H）
HotkeySyntaxToDisplay(hk) {
    out := ""
    for c in StrSplit(hk) {
        switch c {
            case "^": out .= "Ctrl+"
            case "!": out .= "Alt+"
            case "+": out .= "Shift+"
            case "#": out .= "Win+"
            default:  out .= c
        }
    }
    return RTrim(out, "+")
}

HideWindowUnderMouse(preferredHwnd := 0) {
    global MW_Windows, MW_MaxWindows
    global HiddenMgrGui, HiddenMgrIconHwnd, PressWindowHwnd

    ; 取目标窗口优先级：
    ; 1) 显式传入（预留）；2) 右键按下瞬间圆心处的窗口（拖动菜单执行时）；
    ; 3) 当前鼠标位置（全局快捷键、管理按钮等场景）。
    hRoot := 0
    if (preferredHwnd && DllCall("IsWindow", "Ptr", preferredHwnd))
        hRoot := preferredHwnd
    else if (PressWindowHwnd && DllCall("IsWindow", "Ptr", PressWindowHwnd))
        hRoot := PressWindowHwnd
    else {
        MouseGetPos(&px, &py)
        hRoot := WindowRootAtPoint(px, py)
    }

    if (!hRoot || hRoot = DllCall("GetDesktopWindow", "Ptr")) {
        QuickTip("没有找到可隐藏的窗口")
        return
    }

    ; 不允许隐藏自己的窗口
    if (IsObject(HiddenMgrGui) && hRoot = HiddenMgrGui.Hwnd) {
        QuickTip("不能隐藏管理窗口自身")
        return
    }
    if (HiddenMgrIconHwnd && hRoot = HiddenMgrIconHwnd) {
        QuickTip("不能隐藏管理窗口图标")
        return
    }

    clsBuf := Buffer(256, 0)
    if (DllCall("GetClassName", "Ptr", hRoot, "Ptr", clsBuf, "Int", 256) = 0) {
        QuickTip("获取类名失败")
        return
    }
    targetClass := StrGet(clsBuf)
    if (targetClass = "Progman" || targetClass = "WorkerW"
        || targetClass = "Shell_TrayWnd" || targetClass = "Shell_SecondaryTrayWnd"
        || targetClass = "tooltips_class32") {
        QuickTip("无法隐藏桌面、任务栏或提示条")
        return
    }
    if (MW_Windows.Count >= MW_MaxWindows) {
        QuickTip("最多只能同时隐藏 " MW_MaxWindows " 个窗口")
        return
    }

    winId := "ahk_id " hRoot
    title := ""
    try title := WinGetTitle(winId)
    if (title = "")
        title := "窗口 " hRoot

    try WinHide(winId)
    catch {
        QuickTip("隐藏窗口时出错")
        return
    }

    ; 用 IsWindowVisible 判定（WinExist 对隐藏窗口恒为假，判定无效）
    if DllCall("IsWindowVisible", "Ptr", hRoot) {
        QuickTip("窗口无法隐藏（可能是系统窗口）")
        return
    }

    MW_Windows[MakeUniqueWindowKey(title)] := hRoot

    if IsObject(HiddenMgrGui)
        RefreshHiddenManagerList()
    else
        ShowHiddenWindowManager()

    QuickTip("已隐藏：" title)
}

; 同名窗口加后缀，避免列表项互相覆盖
MakeUniqueWindowKey(title) {
    global MW_Windows
    if !MW_Windows.Has(title)
        return title
    n := 2
    while MW_Windows.Has(title " (" n ")")
        n++
    return title " (" n ")"
}

; ------------------------------------------------------------
; 管理窗口
; ------------------------------------------------------------
ShowHiddenWindowManager(*) {
    global MW_Windows, HiddenMgrGui, HiddenMgrIconHwnd, HiddenMgrCollapsed

    if HiddenMgrCollapsed {
        if (!HiddenMgrIconHwnd || !DllCall("IsWindow", "Ptr", HiddenMgrIconHwnd))
            CreateHiddenMgrIconGui()
        if HiddenMgrIconHwnd
            try WinShow("ahk_id " HiddenMgrIconHwnd)
        if IsObject(HiddenMgrGui)
            try HiddenMgrGui.Hide()
    } else {
        if !IsObject(HiddenMgrGui)
            CreateHiddenMgrGui()
        RefreshHiddenManagerList()
        try HiddenMgrGui.Show("AutoSize NoActivate")
        if HiddenMgrIconHwnd
            try WinHide("ahk_id " HiddenMgrIconHwnd)
    }
    FeatureManager.SetState("HiddenWindowManager", "running")
}

RestoreAllHiddenWindows(*) {
    global MW_Windows, HiddenMgrGui

    for _, id in MW_Windows {
        try {
            WinShow("ahk_id " id)
            WinActivate("ahk_id " id)
        }
    }
    MW_Windows.Clear()
    if IsObject(HiddenMgrGui)
        RefreshHiddenManagerList()
}

RestoreSelectedHiddenWindow() {
    global MW_Windows, HiddenMgrLV, MW_HiddenOrder

    if (MW_Windows.Count = 0 || !IsObject(HiddenMgrLV))
        return
    row := HiddenMgrLV.GetNext()
    if !row
        return
    if (row > MW_HiddenOrder.Length)
        return

    key := MW_HiddenOrder[row]
    if !MW_Windows.Has(key)
        return

    id := MW_Windows[key]
    try {
        WinShow("ahk_id " id)
        WinActivate("ahk_id " id)
    }
    MW_Windows.Delete(key)
    RefreshHiddenManagerList()
}

RefreshHiddenManagerList() {
    global MW_Windows, HiddenMgrLV, MW_HiddenOrder, HiddenMgrTitlesHidden

    if !IsObject(HiddenMgrLV)
        return

    MW_HiddenOrder := []
    for key in MW_Windows
        MW_HiddenOrder.Push(key)

    try {
        HiddenMgrLV.Delete()
        for idx, key in MW_HiddenOrder
            HiddenMgrLV.Add(, idx, HiddenMgrTitlesHidden ? "******" : key)
        HiddenMgrLV.ModifyCol(1, 40)
        HiddenMgrLV.ModifyCol(2, "AutoHdr")
    } catch {
    }
}

CreateHiddenMgrGui() {
    global HiddenMgrGui, HiddenMgrLV, HiddenMgrTitlesHidden

    g := Gui("+AlwaysOnTop +ToolWindow", "窗口管理")
    g.SetFont("s10", "微软雅黑")
    g.MarginX := 10, g.MarginY := 10

    lv := g.Add("ListView", "w460 h200 -Multi", ["序号", "窗口列表"])
    HiddenMgrLV := lv
    lv.OnEvent("DoubleClick", (*) => RestoreSelectedHiddenWindow())

    chkHideTitles := g.Add("Checkbox", "w90", "隐藏标题")
    chkHideTitles.Value := HiddenMgrTitlesHidden
    chkHideTitles.OnEvent("Click", ToggleHiddenTitlesFromCheckbox)

    g.Add("Button", "x+10 w80", "恢复选中").OnEvent("Click", (*) => RestoreSelectedHiddenWindow())
    g.Add("Button", "x+10 w80", "全部恢复").OnEvent("Click", RestoreAllHiddenWindows)
    g.Add("Button", "x+10 w80", "收成图标").OnEvent("Click", (*) => CollapseHiddenMgr())
    g.Add("Button", "x+10 w80", "退出管理").OnEvent("Click", (*) => ExitHiddenManager())
    g.Add("Button", "xm y+8 w460", "立即隐藏鼠标下的窗口（鼠标需在目标窗口上）").OnEvent("Click", (*) => HideWindowUnderMouse())

    ; 全局快捷键：鼠标移到目标窗口后直接按，无需先打开本管理窗
    g.Add("Text", "xm y+10 w64", "快捷键:")
    hkCtrl := g.Add("Hotkey", "x+4 w150", HotkeySyntaxToDisplay(App_HiddenWindowHotkey))
    g.Add("Button", "x+8 w96", "应用并保存").OnEvent("Click", (*) => ApplyHiddenHotkey(hkCtrl))
    g.Add("Text", "x+10 yp w220 c666666", "鼠标移到目标窗口后按此键")

    g.OnEvent("Close", (*) => CollapseHiddenMgr())
    g.OnEvent("Escape", (*) => CollapseHiddenMgr())

    HiddenMgrGui := g
}

; 已成功注册的隐藏窗口热键（用于改键时注销旧键）
HiddenHotkeyRegistered := ""

; 按当前 App_HiddenWindowHotkey 注册全局热键；配置非法时回退默认 ^!h
RegisterHiddenWindowHotkey(*) {
    global App_HiddenWindowHotkey, HiddenHotkeyRegistered

    hk := NormalizeHotkeySyntax(App_HiddenWindowHotkey)
    if !IsValidHotkeyString(hk)
        hk := "^!h"

    if (HiddenHotkeyRegistered != "" && HiddenHotkeyRegistered != hk) {
        try Hotkey(HiddenHotkeyRegistered, "Off")
    }
    try {
        Hotkey(hk, HiddenHotkeyCallback, "On")
        HiddenHotkeyRegistered := hk
        return true
    } catch as e {
        HiddenHotkeyRegistered := ""
        try FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") " 隐藏窗口热键注册失败: " e.Message "`n",
            TRStatePath("error.log"), "UTF-8")
        try QuickTip("隐藏窗口快捷键注册失败：" e.Message)
        return false
    }
}

; 热键回调（具名函数，异常落 error.log，避免静默失败）
HiddenHotkeyCallback(*) {
    try {
        HideWindowUnderMouse()
    } catch as e {
        try FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") " 隐藏窗口热键回调异常: " e.Message "`n" e.Stack "`n",
            TRStatePath("error.log"), "UTF-8")
    }
}

; 管理界面"应用并保存"：校验 → 立即注册 → 持久化
ApplyHiddenHotkey(hkCtrl, *) {
    global App_HiddenWindowHotkey, HiddenMgrGui, EditorState

    norm := NormalizeHotkeySyntax(hkCtrl.Value)
    if !IsValidHotkeyString(norm) {
        ShowInlineToast(HiddenMgrGui, "快捷键格式不正确，例如 Ctrl+Alt+H、Win+H 或 F8。", 2800)
        return
    }

    App_HiddenWindowHotkey := norm
    RegisterHiddenWindowHotkey()
    hkCtrl.Value := HotkeySyntaxToDisplay(norm)

    ; 配置编辑器正开着：只更新其内存数据并标记未保存，避免直接写盘覆盖
    ; 用户尚未保存的扇区修改；编辑器保存时会一并落盘。
    if IsObject(EditorState.ConfigData) {
        EditorState.ConfigData["hiddenWindowHotkey"] := norm
        EditorState.Modified := true
        ShowInlineToast(HiddenMgrGui, "快捷键已立即生效；请在配置编辑器点「保存」永久写入。", 2800)
        return
    }

    if PersistHiddenHotkey(norm) {
        ShowInlineToast(HiddenMgrGui, "快捷键已保存并生效：" HotkeySyntaxToDisplay(norm), 2200)
    } else {
        ShowInlineToast(HiddenMgrGui, "快捷键已在本次运行生效，但写入 Settings.json 失败。", 3000)
    }
}

; 直接读-改-写 Settings.json（带备份、临时文件原子替换）
PersistHiddenHotkey(hk) {
    global jsonFile

    path := (jsonFile != "" && FileExist(jsonFile)) ? jsonFile : A_ScriptDir "\Settings.json"
    if !FileExist(path)
        return false

    try {
        data := Json.Parse(FileRead(path, "UTF-8"))
        if Type(data) != "Map"
            throw Error("配置文件解析失败")
        data["hiddenWindowHotkey"] := hk

        try EditorBackupFile(path)

        tmp := path ".tmp"
        if FileExist(tmp)
            FileDelete(tmp)
        FileAppend(Json.Stringify(data, true, 2), tmp, "UTF-8")

        ; 回读校验后再替换
        check := Json.Parse(FileRead(tmp, "UTF-8"))
        if Type(check) != "Map"
            throw Error("临时配置文件验证失败")
        FileMove(tmp, path, true)
        return true
    } catch as e {
        try FileDelete(path ".tmp")
        return false
    }
}

CreateHiddenMgrIconGui() {
    global HiddenMgrIconHwnd, HiddenMgrIconGui

    g := Gui("-Caption +AlwaysOnTop +ToolWindow +Border")
    g.MarginX := 0, g.MarginY := 0
    g.BackColor := "EEEEEE"
    txt := g.Add("Text", "w34 h28 Center 0x200", "▣")   ; 0x200 = SS_CENTERIMAGE
    txt.SetFont("s13 bold", "Segoe UI Symbol")
    g.Show("w34 h28 NoActivate")

    HiddenMgrIconGui := g          ; 关键：保持引用，否则 Gui 被回收、窗口消失
    HiddenMgrIconHwnd := g.Hwnd
}

ExitHiddenManager() {
    global MW_Windows, HiddenMgrGui, HiddenMgrIconHwnd, HiddenMgrCollapsed, HiddenMgrIconGui

    RestoreAllHiddenWindows()

    if IsObject(HiddenMgrIconGui) {
        try HiddenMgrIconGui.Destroy()
    }
    HiddenMgrIconGui := ""
    HiddenMgrIconHwnd := 0

    if IsObject(HiddenMgrGui) {
        try HiddenMgrGui.Destroy()
    }
    HiddenMgrGui := ""
    HiddenMgrLV := ""

    HiddenMgrCollapsed := true
    FeatureManager.SetState("HiddenWindowManager", "unloaded")
}

CollapseHiddenMgr() {
    global HiddenMgrCollapsed
    HiddenMgrCollapsed := true
    ShowHiddenWindowManager()
}

ToggleHiddenMgrExpand() {
    global HiddenMgrCollapsed
    HiddenMgrCollapsed := false
    ShowHiddenWindowManager()
}

ToggleHiddenTitlesFromCheckbox(ctrl, *) {
    global HiddenMgrTitlesHidden
    HiddenMgrTitlesHidden := ctrl.Value
    RefreshHiddenManagerList()
}

ShutdownHiddenWindowManagerFeature(*) {
    global MW_Windows, HiddenMgrGui, HiddenMgrLV, HiddenMgrIconHwnd, HiddenMgrIconGui

    ; 退出时必须把隐藏的窗口还回去，否则用户会"丢窗口"
    for _, id in MW_Windows {
        try WinShow("ahk_id " id)
    }
    MW_Windows.Clear()

    if IsObject(HiddenMgrGui)
        try HiddenMgrGui.Destroy()
    if IsObject(HiddenMgrIconGui)
        try HiddenMgrIconGui.Destroy()

    HiddenMgrGui := ""
    HiddenMgrLV := ""
    HiddenMgrIconGui := ""
    HiddenMgrIconHwnd := 0

    FeatureManager.SetState("HiddenWindowManager", "unloaded")
}
