; ============================================================
; Features/Clipboard/ClipboardHistory.ahk — 剪贴板历史
;
; V0.28 关键优化：
;   V0.27 用 1 秒定时器反复读取 A_Clipboard。剪贴板上是几 MB 的文本、
;   大图片或文件列表时，每秒一次的全量读取既费 CPU 又可能造成卡顿。
;   V0.28 改用 AHK 内置的 OnClipboardChange 事件回调：零轮询，
;   系统剪贴板变化时才触发；并给单条内容加长度上限，避免内存膨胀。
;
; 生命周期：窗口关闭即注销回调、清空内存历史。
; ============================================================

ClipHistory := []
ClipHistoryGui := ""
ClipHistoryLV := ""
ClipHistoryMax := 30
ClipHistoryItemMax := 4000       ; 单条最多保存 4000 字符
ClipWatcherActive := false

InitializeClipboardHistory() {
    global ClipHistoryGui, ClipHistoryLV

    if IsObject(ClipHistoryGui) || IsObject(ClipHistoryLV)
        return true
    return true
}

ShowClipboardHistory(*) {
    global ClipHistoryGui, ClipHistoryLV

    InitializeClipboardHistory()

    if IsObject(ClipHistoryGui) {
        try {
            if WinExist("ahk_id " ClipHistoryGui.Hwnd) {
                ClipHistoryGui.Show()
                WinActivate("ahk_id " ClipHistoryGui.Hwnd)
                RefreshClipHistoryList()
                StartClipboardWatcher()
                return
            }
        } catch {
            ClipHistoryGui := ""
            ClipHistoryLV := ""
        }
    }

    g := Gui("+AlwaysOnTop -MinimizeBox", "剪贴板历史 - " AppName)
    g.SetFont("s10", "微软雅黑")

    lv := g.Add("ListView", "xm ym w520 h360", ["#", "内容预览"])
    ClipHistoryLV := lv
    lv.OnEvent("DoubleClick", CopySelectedClip)

    g.Add("Button", "xm y+10 w100", "复制选中").OnEvent("Click", CopySelectedClip)
    g.Add("Button", "x+10 w100", "清空").OnEvent("Click", ClearClipboardHistory)
    g.Add("Button", "x+10 w110", "关闭功能").OnEvent("Click", ShutdownClipboardHistory)

    g.OnEvent("Close", ShutdownClipboardHistory)
    g.OnEvent("Escape", ShutdownClipboardHistory)

    ClipHistoryGui := g
    RefreshClipHistoryList()
    g.Show("w540 h430")

    StartClipboardWatcher()
    FeatureManager.SetState("ClipboardHistory", "running")
}

; 事件驱动，无定时器
StartClipboardWatcher() {
    global ClipWatcherActive
    if ClipWatcherActive
        return
    try OnClipboardChange(OnClipboardChanged)
    ClipWatcherActive := true
}

StopClipboardWatcher() {
    global ClipWatcherActive
    if !ClipWatcherActive
        return
    try OnClipboardChange(OnClipboardChanged, 0)
    ClipWatcherActive := false
}

; dataType: 1 = 文本，其它（图片/文件等）不记录
OnClipboardChanged(dataType) {
    global ClipHistory, ClipHistoryMax, ClipHistoryItemMax

    if (dataType != 1)
        return

    cur := ""
    try cur := A_Clipboard
    catch
        return

    if (cur = "")
        return
    if (StrLen(cur) > ClipHistoryItemMax)
        cur := SubStr(cur, 1, ClipHistoryItemMax)

    ; 去重：已存在则提到最前面
    for i, item in ClipHistory {
        if (item = cur) {
            ClipHistory.RemoveAt(i)
            break
        }
    }
    ClipHistory.InsertAt(1, cur)
    if (ClipHistory.Length > ClipHistoryMax)
        ClipHistory.Length := ClipHistoryMax

    RefreshClipHistoryList()
}

RefreshClipHistoryList() {
    global ClipHistoryLV, ClipHistory

    if !IsObject(ClipHistoryLV)
        return

    try {
        ClipHistoryLV.Delete()
        for i, item in ClipHistory {
            preview := StrReplace(StrReplace(item, "`r", " "), "`n", " ")
            if (StrLen(preview) > 90)
                preview := SubStr(preview, 1, 90) "…"
            ClipHistoryLV.Add(, i, preview)
        }
        ClipHistoryLV.ModifyCol(1, 40)
        ClipHistoryLV.ModifyCol(2, "AutoHdr")
    } catch {
    }
}

CopySelectedClip(*) {
    global ClipHistoryLV, ClipHistory

    if !IsObject(ClipHistoryLV)
        return
    row := ClipHistoryLV.GetNext()
    if !row
        return

    idx := Integer(ClipHistoryLV.GetText(row, 1))
    if (idx >= 1 && idx <= ClipHistory.Length) {
        A_Clipboard := ClipHistory[idx]
        QuickTip("已复制到剪贴板")
    }
}

ClearClipboardHistory(*) {
    global ClipHistory
    ClipHistory := []
    RefreshClipHistoryList()
}

ShutdownClipboardHistory(*) {
    global ClipHistoryGui, ClipHistoryLV, ClipHistory

    StopClipboardWatcher()

    if IsObject(ClipHistoryGui)
        try ClipHistoryGui.Destroy()

    ClipHistoryGui := ""
    ClipHistoryLV := ""
    ClipHistory := []

    FeatureManager.SetState("ClipboardHistory", "unloaded")
}
