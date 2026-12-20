; ============================================================
; Tray/TrayMenu.ahk — 托盘菜单、启动流程、退出
;
; 本文件按 V0.27 的托盘结构原样恢复（菜单顺序、文案、图标、子菜单），
; 仅在此基础上做三处用户要求的变化：
;   1. 新增「定时提示…」（放在「配置设置」下方）
;   2. 新增「扇区速览」项，并设为托盘默认项 —— 双击托盘图标即弹出扇区菜单
;   3. 托盘图标 Tooltip 恢复 V0.27 的多行状态文本
; ============================================================

BuildTrayMenu() {
    global AppName, AppVersion, ProfileMenu, PowerMenu

    m := A_TrayMenu
    m.Delete()

    ; ---- 扇区菜单：同时作为托盘默认项，双击托盘图标即弹出 ----
    SectorMenuLabel := "扇区菜单`tWin+Shift+A"
    m.Add(SectorMenuLabel, ShowSectorMenu)
    try m.SetIcon(SectorMenuLabel, "shell32.dll", 21)
    m.Add()
    ; ---- 系统功能 ----
    m.Add("暂停脚本", ToggleSuspend)
    try m.SetIcon("暂停脚本", "autohotkey.exe", 5)

    m.Add("暂停鼠标监控", ToggleMouseMonitor)
    try m.SetIcon("暂停鼠标监控", "ddores.dll", 30)
    m.Add()

    m.Add("配置设置", ShowConfigEditor)
    try m.SetIcon("配置设置", "shell32.dll", 317)

    ProfileMenu := BuildProfileMenu()
    m.Add("场景方案", ProfileMenu)
    try m.SetIcon("场景方案", "shell32.dll", 69)

    m.Add("打开程序目录", (*) => Run(A_ScriptDir))
    try m.SetIcon("打开程序目录", "shell32.dll", 5)

    m.Add("编辑脚本", (*) => Run("notepad.exe " A_ScriptFullPath))
    try m.SetIcon("编辑脚本", "imageres.dll", 243)

    m.Add("重载脚本", ReloadScript)
    try m.SetIcon("重载脚本", "shell32.dll", 239)

    m.Add("刷新UI`tWin+Alt+F5", ForceRefreshTRunner)
    try m.SetIcon("刷新UI`tWin+Alt+F5", "shell32.dll", 47)

    m.Add("开机启动", ToggleStartup)
    try m.SetIcon("开机启动", "shell32.dll", 138)
    try UpdateStartupMenuCheck()

    m.Add()

    ; ---- 锁屏 ----
    m.Add("锁屏", (*) => DllCall("LockWorkStation"))
    try m.SetIcon("锁屏", "shell32.dll", 48)

    ; ---- 关机子菜单 ----
    PowerMenu := Menu()
    mShutDown := PowerMenu
    mShutDown.Add("注销", (*) => Shutdown(0))
    mShutDown.Add("重启", (*) => Shutdown(2))
    mShutDown.Add("关机", (*) => Shutdown(1))
    try mShutDown.SetIcon("注销", "shell32.dll", 112)
    try mShutDown.SetIcon("重启", "shell32.dll", 298)
    try mShutDown.SetIcon("关机", "shell32.dll", 216)
    mShutDown.Add()
    mShutDown.Add("阻止熄屏/睡眠", TogglePreventSleep)
    try mShutDown.SetIcon("阻止熄屏/睡眠", "shell32.dll", 43)
    mShutDown.Add()
    ; V0.31：定时关机 / 重启 / 锁屏 全部并入「定时任务」，这里只保留
    ; 「立即执行」与「取消系统待执行」；要定时就去定时任务里建一条。
    mShutDown.Add("取消系统关机/重启", CancelScheduledPowerTasks)
    try mShutDown.SetIcon("取消系统关机/重启", "shell32.dll", 132)
    m.Add("关机", mShutDown)
    try m.SetIcon("关机", "shell32.dll", 113)

    ; ---- 定时任务（V0.31：定时提示 + 定时关机/重启/锁屏 + 定时开关程序）----
    m.Add("定时任务…", (*) => ShowTimedAlertManager())
    try m.SetIcon("定时任务…", "shell32.dll", 266)

    m.Add()

    ; ---- 帮助和关于 ----
    m.Add("帮助", (*) => ShowHelp())
    try m.SetIcon("帮助", "shell32.dll", 155)
    m.Add("关于", (*) => ShowAbout())
    try m.SetIcon("关于", "shell32.dll", 278)

    m.Add()

    ; ---- 退出脚本（放最后） ----
    m.Add("退出脚本", ExitTRunner)
    try m.SetIcon("退出脚本", "shell32.dll", 27)

    ; Default 必须在所有菜单项添加完成后再设，名称要与实际菜单项完全一致，
    ; 否则会静默失败（双击托盘就没有反应）
    try m.Default := SectorMenuLabel

    try TraySetIcon("comres.dll", 1, true)

    if (A_Args.Length && String(A_Args[1]) = "--traytrace")
        try FileAppend("--- 托盘菜单 ---`n默认项=" m.Default "`n"
            . "ProfileMenu=" (IsObject(ProfileMenu) ? "已建立" : "空") "`n"
            . "开机启动快捷方式=" (IsStartupEnabled() ? "存在" : "无") "`n", TRStatePath("tray.log"), "UTF-8")

    UpdateTrayStatus()
}

; ------------------------------------------------------------
; Profile 子菜单（原地刷新，保持托盘菜单顺序不变）
; 勾选为互斥单选：始终只勾当前项
; ------------------------------------------------------------
RefreshProfileMenu() {
    global ProfileMenu, Profiles, CurrentProfile

    if !IsObject(ProfileMenu)
        return
    try ProfileMenu.Delete()

    ProfileMenu.Add("默认", (*) => SwitchProfileByName(""))
    for name, _ in Profiles
        ProfileMenu.Add(name, SwitchProfileByName.Bind(name))

    try ProfileMenu.Uncheck("默认")
    for name, _ in Profiles
        try ProfileMenu.Uncheck(name)
    if (CurrentProfile = "") {
        try ProfileMenu.Check("默认")
    } else {
        try ProfileMenu.Check(CurrentProfile)
    }

    if MapCount(Profiles) = 0 {
        ProfileMenu.Add()
        ProfileMenu.Add("（未配置 profiles，仅默认扇区）", (*) => 0)
        try ProfileMenu.Disable("（未配置 profiles，仅默认扇区）")
    }

    ; 图形化管理入口（V0.29.1）：编辑场景方案的名称 / 匹配条件 / 扇区
    ProfileMenu.Add()
    ProfileMenu.Add("管理场景方案…", (*) => OpenProfileManagerFromTray())
}

BuildProfileMenu() {
    global ProfileMenu
    if !IsObject(ProfileMenu)
        ProfileMenu := Menu()
    RefreshProfileMenu()
    return ProfileMenu
}

; ------------------------------------------------------------
; 托盘勾选状态 + 托盘图标 Tooltip（V0.27 多行格式）
; ------------------------------------------------------------
UpdateTrayStatus() {
    global MouseMonitorPaused, PreventSleep, PowerMenu, CurrentProfile
    global AlertData, PowerTaskType, PowerTaskDisplay
    global AlertNextFireAt, AlertNextTaskName

    scriptPaused := A_IsSuspended
    MenuSetCheck(A_TrayMenu, "暂停脚本", scriptPaused)
    MenuSetCheck(A_TrayMenu, "暂停鼠标监控", MouseMonitorPaused)
    try UpdateStartupMenuCheck()
    try RefreshProfileMenu()
    if IsObject(PowerMenu)
        MenuSetCheck(PowerMenu, "阻止熄屏/睡眠", PreventSleep)

    statusText := AppName " V " AppVersion "`n"
        . "基于AutoHotkey的快速启动工具"
    statusText .= "`n状态：" (scriptPaused ? "脚本已暂停" : "脚本运行中")
    statusText .= "`n鼠标监控：" (MouseMonitorPaused ? "已暂停" : "已启用")

    ; 以下只显示"已开启"的功能，未开启不占行
    if PreventSleep
        statusText .= "`n阻止熄屏：已启用"
    if IsStartupEnabled()
        statusText .= "`n开机启动：已启用"

    if IsObject(AlertData) && AlertData.Has("enabled") && AlertData["enabled"] {
        n := 0
        try {
            for a in AlertData["alerts"]
                if a["enabled"]
                    n += 1
        }
        if (n > 0) {
            statusText .= "`n定时任务：" n " 条已启用"
            if (AlertNextFireAt != "")
                statusText .= (AlertNextTaskName != "")
                    ? "`n下次：" AlertNextFireAt " " AlertNextTaskName
                    : "`n下次：" AlertNextFireAt
        }
    }

    if (PowerTaskType != "")
        statusText .= "`n定时" GetPowerTaskLabel(PowerTaskType) "：" (PowerTaskDisplay != "" ? PowerTaskDisplay : "已设置")

    statusText .= (CurrentProfile != "") ? "`n场景方案：" CurrentProfile : "`n场景方案：默认"

    A_IconTip := statusText
}

; ------------------------------------------------------------
; 暂停 / 鼠标监控
; ------------------------------------------------------------
ToggleSuspend(*) {
    Suspend(!A_IsSuspended)
    UpdateTrayStatus()
    ShowAppNotify(AppName, A_IsSuspended ? "脚本已暂停，热键暂时无效" : "脚本已恢复", "info")
}

ToggleMouseMonitor(*) {
    global MouseMonitorPaused
    MouseMonitorPaused := !MouseMonitorPaused
    try ResetMouseInteractionState(true)
    ShowAppNotify(AppName, MouseMonitorPaused ? "鼠标监控已暂停" : "鼠标监控已启用",
        MouseMonitorPaused ? "info" : "ok")
    UpdateTrayStatus()
}

; ------------------------------------------------------------
; 阻止熄屏（托盘子菜单勾选项）
; ------------------------------------------------------------
TogglePreventSleep(*) {
    global PreventSleep
    if PreventSleep
        PowerManager.SetEnabled(false)
    else
        PowerManager.SetEnabled(true)
    UpdateTrayStatus()
    ShowAppNotify("阻止熄屏", PreventSleep ? "已开启，屏幕与系统不会自动睡眠。" : "已关闭。",
        PreventSleep ? "ok" : "info", 2400)
}

; ------------------------------------------------------------
; 显示菜单图标 / 扇区图标（保留为函数，供扇区或菜单项绑定；
; 界面开关在「配置设置 → 全局设置」里）
; ------------------------------------------------------------
ToggleShowMenuIcon(*) {
    global ShowMenuIcon
    ShowMenuIcon := ShowMenuIcon ? 0 : 1
    SaveRuntimeOption("showMenuIcon", ShowMenuIcon)
    UpdateTrayStatus()
}

ToggleShowSectorIcon(*) {
    global ShowSectorIcon
    ShowSectorIcon := ShowSectorIcon ? 0 : 1
    SaveRuntimeOption("showSectorIcon", ShowSectorIcon)
    RefreshMenuVisuals(false, true)
    UpdateTrayStatus()
}

; 只改 Settings.json 里的单个开关，其它内容原样保留（写临时文件再覆盖）
SaveRuntimeOption(key, value) {
    global jsonFile

    try {
        if (jsonFile = "")
            return false
        obj := Json.Parse(FileRead(jsonFile, "UTF-8"))
        if (Type(obj) != "Map")
            return false
        obj[key] := value
        text := Json.Stringify(obj, true, 2)
        tmp := jsonFile ".tmp"
        if FileExist(tmp)
            FileDelete(tmp)
        FileAppend(text, tmp, "UTF-8")
        FileMove(tmp, jsonFile, true)
        return true
    } catch as e {
        ShowAppNotify("保存设置", "写入失败：" e.Message, "error", 3500)
        return false
    }
}

; ============================================================
; 开机启动（启动文件夹快捷方式，沿用 V0.27 方案）
; ============================================================
GetStartupShortcutPath() {
    return A_Startup "\TRunner.lnk"
}

; V0.26 及更早版本把「开机启动」写在 HKCU\...\Run 的 TRunner 值里（直接指向旧版 .ahk）。
; 旧值不会随版本升级自动清掉，开机时会和 V0.31 的启动文件夹快捷方式同时触发/抢占热键，
; 也可能指向已不使用的旧目录，属于遗留脏数据。每次切换开机启动时顺手清掉。
RemoveLegacyRunStartup() {
    try RegDelete("HKCU\Software\Microsoft\Windows\CurrentVersion\Run", "TRunner")
}

IsStartupEnabled() {
    try
        return FileExist(GetStartupShortcutPath()) ? true : false
    catch
        return false
}

UpdateStartupMenuCheck() {
    MenuSetCheck(A_TrayMenu, "开机启动", IsStartupEnabled())
}

; 统一勾选写法：AHK v2 的 Menu 只有 Check / Uncheck，没有 ToggleCheck。
; 之前用 ToggleCheck 被 try 静默吞掉，导致「开机启动」等项永远没有勾。
; 现在失败会写 error.log，便于下次一眼看出勾选是否真的生效。
MenuSetCheck(mnu, item, checked) {
    try {
        if checked
            mnu.Check(item)
        else
            mnu.Uncheck(item)
        return true
    } catch as e {
        try FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") "  菜单勾选失败「" item "」："
            . e.Message "`n", TRStatePath("error.log"), "UTF-8")
        return false
    }
}

ReportStartupStatus(title, detail, kind := "info") {
    ShowAppNotify(title, detail, kind, 3500)
    try UpdateTrayStatus()
}

ToggleStartup(*) {
    lns := GetStartupShortcutPath()
    scriptPath := A_ScriptFullPath
    workDir := A_ScriptDir
    ahkExe := A_AhkPath

    ; 清掉旧版遗留的 HKCU Run 启动项，避免与新快捷方式并存
    RemoveLegacyRunStartup()

    if IsStartupEnabled() {
        try FileDelete(lns)
        catch as e {
            ReportStartupStatus("开机启动", "取消失败：" e.Message "`n" lns, "error")
            return
        }
        if FileExist(lns) {
            ReportStartupStatus("开机启动", "取消失败：快捷方式仍存在`n" lns, "error")
            return
        }
        ReportStartupStatus("开机启动", "已取消开机启动。`n已删除启动文件夹快捷方式。", "ok")
    } else {
        try {
            ; V0.31.2：快捷方式直接用 AutoHotkey64.exe 打开本脚本，不再经由 .ahk 文件关联 +
            ; AutoHotkeyUX Launcher 中转。开机登录早期 Shell 关联链可能未就绪/启动器静默退出，
            ; 导致启动文件夹里的 .ahk 快捷方式不生效；直接指向解释器最稳。
            ; 图标仍取脚本自身，快捷方式在启动文件夹里显示为 TRunner + 脚本图标。
            FileCreateShortcut(ahkExe, lns, workDir, '"' scriptPath '"', AppName " " AppVersion, scriptPath, 0, 1)
        } catch as e {
            ReportStartupStatus("开机启动", "设置失败：" e.Message, "error")
            return
        }
        if !FileExist(lns) {
            ReportStartupStatus("开机启动", "设置失败：快捷方式未创建`n" lns, "error")
            return
        }
        detail := "已启用开机启动（启动文件夹）。`n快捷方式：" lns "`n启动：" ahkExe "`n脚本：" scriptPath
        ReportStartupStatus("开机启动", detail, "ok")
    }
}

; ------------------------------------------------------------
; 启动
; ------------------------------------------------------------
StartTRunner() {
    global StartupComplete, AppName, AppVersion

    SetWorkingDir(A_ScriptDir)
    A_IconTip := AppName " " AppVersion

    ; 启动留痕：下次开机后看 TRunner\startup.log 即可确认是否真的被拉起
    try FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") "  启动 pid=" DllCall("GetCurrentProcessId", "UInt")
        . " 解释器=" A_AhkPath " 参数=" (A_Args.Length ? String(A_Args[1]) : "无") "`n",
        TRStatePath("startup.log"), "UTF-8")

    if !InitGDIPlus() {
        MsgBox("GDI+ 初始化失败，程序无法绘制圆形菜单。", AppName " " AppVersion, "IconX")
        ExitApp()
    }

    if !LoadConfig(false)
        return

    RegisterAllFeatures()
    GetCurrentProfileSectors()

    if !BuildMenuGUI(true, true) {
        MsgBox("圆形菜单视觉层初始化失败。`n请检查 Settings.json 的 appearance 配置。",
            AppName " " AppVersion, "IconX")
        ExitApp()
    }

    ; 托盘初始化失败也必须继续，否则 StartupComplete 不会置位，
    ; #HotIf 会永久关掉右键拖动。失败时写日志，便于排查。
    try BuildTrayMenu()
    catch as e {
        try FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") " 托盘菜单构建失败："
            . e.Message "`n" e.Stack "`n", TRStatePath("error.log"), "UTF-8")
    }

    OnExit(CleanupMainResources)
    RegisterRuntimeTimer()

    ; 定时提示：只有存在启用项时才会注册定时器
    InitializeTimedAlertFeature()
    AlertRebuild()
    AlertReschedule()

    try ResetMouseInteractionState(true)

    StartupComplete := true
    try UpdateTrayStatus()

    ShowAppNotify(AppName " 已启动",
        "按住右键拖动即可呼出圆形菜单。`nWin+Alt+空格 鼠标处弹出，双击托盘图标为扇区速览。", "ok", 3600)
}

ExitTRunner(*) {
    ExitApp()
}
