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
    g.Add("Text", "xm y+10 w420 c666666", "V0.40.4：修复托盘「一键启动」勾选待启动项后菜单不消失（改为就地翻转勾选、托盘刷新延迟到菜单关闭后）")
    g.Add("Text", "xm y+3 w420 c666666", "V0.40.3：修复定时任务配置损坏（tmp 残留）与待启动程序名称识别 · 倒计时/高亮/JSON 三处性能优化 · error.log 轮转 · 「配置即命令」安全警示写入文档")
    g.Add("Text", "xm y+3 w420 c666666", "V0.40.2：修正目标/命令改变时图标不跟随——编辑框原有图标内容不再视为手工自定义图标，改为新 EXE 即自动替换；仅本次编辑中手工填写或「浏览...」选过的图标受保护")
    g.Add("Text", "xm y+3 w420 c666666", "V0.40.1：托盘「开机启动」下新增「一键启动」子菜单与待启动程序管理 · 菜单项编辑器「编辑子菜单」移至「编辑」后")
    g.Add("Text", "xm y+3 w420 c666666", "V0.40.0：版本升级至 V0.40（入口更名 TRunnerV0.40.ahk）· 结构化运行日志（TRunner\logs\trunner.log）与 500ms 输入看门狗 · 修复 JSON 布尔字面量解析")
    g.Add("Text", "xm y+3 w420 c666666", "V0.31：扇区图标大小三档 · 定时任务（提示 / 关机 / 重启 / 锁屏 / 打开程序 / 关闭进程）")
    g.Add("Text", "xm y+3 w420 c666666", "定时任务倒计时浮窗（九宫格定位）· 保存配置即时轻提示")
    g.Add("Text", "xm y+3 w420 c666666", "V0.31.1：开机启动直接指向脚本 · 倒计时可选任务/自适应宽度/背景透明度 · 修复一次性任务保存报错")
    g.Add("Text", "xm y+3 w420 c666666", "V0.31.2：修复开机启动（改为直启解释器加载脚本、清理旧版 HKCU Run 遗留项、新增 startup.log 启动留痕）")
    g.Add("Text", "xm y+3 w420 c666666", "V0.31.3：修复呼出圆菜单瞬间上方闪现旧辅助线（辅助线层等新位图就绪后再显示）")
    g.Add("Text", "xm y+3 w420 c666666", "V0.31.4：新增结构化运行日志（TRunner\logs\trunner.log，--log=debug/trace）· 输入看门狗自动复位卡死的右键状态")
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