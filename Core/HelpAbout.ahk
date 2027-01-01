; ============================================================
; Core/HelpAbout.ahk — 帮助（外部文档）与关于
;
; 帮助内容采用随包分发的独立 HTML 文档 docs\TRunner使用手册.html，
; 便于阅读、检索与打印；「关于」仍保留小窗口。
; ============================================================

; 帮助文档相对路径（随包分发，见 docs 目录）
HelpDocumentRelPath := "docs\TRunner使用手册.html"

; 打开帮助文档：优先 HTML 手册，找不到时退回 README.md
ShowHelp(*) {
    global HelpDocumentRelPath

    candidates := [HelpDocumentRelPath, "README.md"]

    for rel in candidates {
        path := A_ScriptDir "\" rel
        if !FileExist(path)
            continue
        try {
            ; 用系统默认程序打开；HTML 会进浏览器，md/txt 用关联的编辑器
            Run('"' path '"')
            return
        } catch as e {
            MsgBox("无法打开帮助文档：`n" path "`n`n" e.Message,
                AppName " " AppVersion, "IconX")
            return
        }
    }

    MsgBox("没有找到帮助文档。`n`n应放在：" A_ScriptDir "\" HelpDocumentRelPath,
        AppName " " AppVersion, "Icon!")
}

ShowAbout(*) {
    global AboutGui

    if IsObject(AboutGui) {
        try {
            if WinExist("ahk_id " AboutGui.Hwnd) {
                WinActivate("ahk_id " AboutGui.Hwnd)
                return
            }
        } catch {
            AboutGui := ""
        }
    }

    g := Gui("+AlwaysOnTop -MinimizeBox", "关于 " AppName)
    g.SetFont("s10", "微软雅黑")
    g.MarginX := 20
    g.MarginY := 16

    g.SetFont("s14 bold", "微软雅黑")
    g.Add("Text", "xm w420", AppName " " AppVersion)
    g.SetFont("s10", "微软雅黑")
    g.Add("Text", "xm y+4 w420 c555555", AppTagline)
    g.Add("Text", "xm y+14 w420", "作者：" AppAuthor)
    g.Add("Text", "xm y+4 w420", "运行环境：AutoHotkey v2.0（64 位优先）")
    g.Add("Text", "xm y+4 w420", "GDI+ 绘制 · 四层分层窗口 · 无第三方依赖")
    g.SetFont("s10", "微软雅黑")
    g.Add("Link", "xm y+12 w420", 'GitHub：<a href="https://github.com/delphixt/TRunner">https://github.com/delphixt/TRunner</a>')
    g.Add("Link", "xm y+4 w420", 'Gitee：<a href="https://gitee.com/delphixt/TRunner">https://gitee.com/delphixt/TRunner</a>')
    g.Add("Text", "xm y+12 w420 c555555", "帮助文档：docs\TRunner使用手册.html")
    g.Add("Text", "xm y+4 w420 c555555", AppCopyright)

    g.Add("Button", "xm y+18 w100 Default", "确定").OnEvent("Click", (*) => g.Destroy())
    g.Add("Button", "x+10 w100", "帮助文档").OnEvent("Click", (*) => (g.Destroy(), ShowHelp()))

    g.OnEvent("Close", (*) => g.Destroy())
    g.OnEvent("Escape", (*) => g.Destroy())

    AboutGui := g
    g.Show()
}