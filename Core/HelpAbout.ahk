; ============================================================
; Core/HelpAbout.ahk — 帮助（外部文档）与关于
;
; V0.30：取消程序内置的「帮助」窗口。原来那套把帮助文字塞进
;        只读 Edit 的做法，内容长了不好读、也不好检索/打印。
;        现在改为打开随包的独立文档 docs\TRunner使用手册.html。
;        「关于」仍保留窗口（信息量小，弹窗更顺手）。
; ============================================================

; 帮助文档相对路径（随包分发，见 docs 目录）
HelpDocumentRelPath := "docs\TRunner使用手册.html"

; 打开帮助文档：HTML 优先，找不到再退回 Markdown / 文本说明
ShowHelp(*) {
    global HelpDocumentRelPath

    candidates := [HelpDocumentRelPath, "docs\TRunner使用手册.md", "README.md", "README_V0.29.txt"]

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
                AppName " " AppVersion, "Icon!")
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
    g.Add("Text", "xm y+14 w420", "构建日期：" AppUpdateDate)
    g.Add("Text", "xm y+4 w420", "作者：" AppAuthor)
    g.Add("Text", "xm y+4 w420", "运行环境：AutoHotkey v2.0（64 位优先）")
    g.Add("Text", "xm y+4 w420", "GDI+ 绘制 · 四层分层窗口 · 无第三方依赖")
    g.SetFont("s9", "微软雅黑")
    g.Add("Text", "xm y+10 w420 c666666", "V0.31 新增：扇区图标大小三档 · 定时任务（提示 / 关机 / 重启 / 锁屏 / 打开程序 / 关闭进程）")
    g.Add("Text", "xm y+3 w420 c666666", "定时任务倒计时浮窗（九宫格定位）· 保存配置即时轻提示")
    g.Add("Text", "xm y+3 w420 c666666", "V0.31.1：开机启动直接指向脚本 · 倒计时可选任务/自适应宽度/背景透明度 · 修复一次性任务保存报错")
    g.Add("Text", "xm y+3 w420 c666666", "V0.31.2：修复开机启动（改为直启解释器加载脚本、清理旧版 HKCU Run 遗留项、新增 startup.log 启动留痕）")
    g.Add("Text", "xm y+3 w420 c666666", "V0.31.3：修复呼出圆菜单瞬间上方闪现旧辅助线（辅助线层等新位图就绪后再显示）")
    g.SetFont("s10", "微软雅黑")
    g.Add("Text", "xm y+10 w420 c555555", "帮助文档：docs\TRunner使用手册.html")
    g.Add("Text", "xm y+4 w420 c555555", AppCopyright)

    g.Add("Button", "xm y+18 w100 Default", "确定").OnEvent("Click", (*) => g.Destroy())
    g.Add("Button", "x+10 w100", "帮助文档").OnEvent("Click", (*) => (g.Destroy(), ShowHelp()))

    g.OnEvent("Close", (*) => g.Destroy())
    g.OnEvent("Escape", (*) => g.Destroy())

    AboutGui := g
    g.Show()
}