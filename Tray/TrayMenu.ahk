; ============================================================
; Tray/TrayMenu.ahk — 托盘菜单、启动流程、退出
;
; 托盘菜单包含：扇区速览（默认项，Win+Shift+A）、系统功能、场景方案、
; 定时任务、关机/锁屏、帮助/关于/退出；Tooltip 汇总版本、状态与已开启功能。
; ============================================================

BuildTrayMenu() {
    global AppName, AppVersion, ProfileMenu, PowerMenu, QuickLaunchMenu

    m := A_TrayMenu
    m.Delete()

    ; ---- 扇区菜单：同时作为托盘默认项，双击托盘图标即弹出 ----
    SectorMenuLabel := "扇区菜单`tWin+Shift+A"
    m.Add(SectorMenuLabel, ShowSectorMenu)
    try m.SetIcon(SectorMenuLabel, "shell32.dll", 322)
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

    m.Add("编辑脚本", (*) => Run("notepad.exe " Chr(34) A_ScriptFullPath Chr(34)))
    try m.SetIcon("编辑脚本", "imageres.dll", 243)

    m.Add("重载脚本", ReloadScript)
    try m.SetIcon("重载脚本", "shell32.dll", 239)

    m.Add("刷新UI`tWin+Alt+F5", ForceRefreshTRunner)
    try m.SetIcon("刷新UI`tWin+Alt+F5", "shell32.dll", 47)

    m.Add("开机启动", ToggleStartup)
    try m.SetIcon("开机启动", "shell32.dll", 138)
    try UpdateStartupMenuCheck()

    ; ---- 一键启动：单项带子菜单（点击项本体只展开子菜单；子菜单内可勾选待启动程序、管理列表）----
    QuickLaunchMenu := BuildQuickLaunchMenu()
    m.Add("一键启动", QuickLaunchMenu)
    try m.SetIcon("一键启动", "imageres.dll", 281)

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
    ; 定时关机 / 重启 / 锁屏 全部并入「定时任务」，这里只保留
    ; 「立即执行」与「取消系统待执行」；要定时就去定时任务里建一条。
    mShutDown.Add("取消系统关机/重启", CancelScheduledPowerTasks)
    try mShutDown.SetIcon("取消系统关机/重启", "shell32.dll", 132)
    m.Add("关机", mShutDown)
    try m.SetIcon("关机", "shell32.dll", 113)

    ; ---- 定时任务（提示 / 关机 / 重启 / 锁屏 / 打开程序 / 关闭进程）----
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
; V0.41：每个方案是一个「启用」勾选（可同时启用多个，按前台窗口命中哪个用哪套）；
; 顶部显示按当前前台窗口实时算出的生效方案，菜单状态与实际弹出的扇区始终一致。
; ------------------------------------------------------------
RefreshProfileMenu() {
    global ProfileMenu, Profiles, CurrentProfile

    if !IsObject(ProfileMenu)
        return
    ; 先按当前前台窗口重算生效方案，保证菜单显示与实际使用一致
    try GetCurrentProfileSectors()

    try ProfileMenu.Delete()

    stateLabel := "当前生效：" (CurrentProfile = "" ? "默认扇区" : CurrentProfile)
    ProfileMenu.Add(stateLabel, (*) => 0)
    try ProfileMenu.Disable(stateLabel)
    hintLabel := "勾选要启用的方案（可多选，命中哪个用哪套）"
    ProfileMenu.Add(hintLabel, (*) => 0)
    try ProfileMenu.Disable(hintLabel)
    ProfileMenu.Add()

    for name, pd in Profiles {
        ProfileMenu.Add(name, ToggleProfileEnabled.Bind(name))
        enabled := !(pd.Has("enabled") && !pd["enabled"])
        try {
            if enabled
                ProfileMenu.Check(name)
            else
                ProfileMenu.Uncheck(name)
        }
    }
    if MapCount(Profiles) = 0 {
        ProfileMenu.Add()
        ProfileMenu.Add("（未配置 profiles，仅默认扇区）", (*) => 0)
        try ProfileMenu.Disable("（未配置 profiles，仅默认扇区）")
    }
    if MapCount(Profiles) > 0 {
        ProfileMenu.Add()
        ProfileMenu.Add("全部启用", (*) => SetAllProfilesEnabled(true))
        ProfileMenu.Add("全部停用（使用默认扇区）", (*) => SetAllProfilesEnabled(false))
    }

    ; 图形化管理入口：编辑场景方案的名称 / 匹配条件 / 扇区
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
; 托盘勾选状态 + 多行 Tooltip
; ------------------------------------------------------------
UpdateTrayStatus() {
    global MouseMonitorPaused, PreventSleep, PowerMenu, CurrentProfile
    global AlertData, PowerTaskType, PowerTaskDisplay
    global AlertNextFireAt, AlertNextTaskName

    scriptPaused := A_IsSuspended
    MenuSetCheck(A_TrayMenu, "暂停脚本", scriptPaused)
    MenuSetCheck(A_TrayMenu, "暂停鼠标监控", MouseMonitorPaused)
    try UpdateStartupMenuCheck()
    try RefreshQuickLaunchMenu()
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
    LogInfo("APP", "suspend_toggle suspended=" (A_IsSuspended ? 1 : 0))
    UpdateTrayStatus()
    ShowAppNotify(AppName, A_IsSuspended ? "脚本已暂停，热键暂时无效" : "脚本已恢复", "info")
}

ToggleMouseMonitor(*) {
    global MouseMonitorPaused
    MouseMonitorPaused := !MouseMonitorPaused
    LogInfo("APP", "mouse_monitor_toggle paused=" (MouseMonitorPaused ? 1 : 0))
    try ResetMouseInteractionState(true, "toggle_mouse_monitor")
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
; 开机启动（启动文件夹快捷方式）
; ============================================================
GetStartupShortcutPath() {
    return A_Startup "\TRunner.lnk"
}

; 历史版本曾把「开机启动」写在 HKCU\...\Run 的 TRunner 值里（直接指向旧版 .ahk）。
; 旧值不会随版本升级自动清掉，可能与启动文件夹快捷方式同时触发/抢占热键，
; 也可能指向已不使用的旧目录。每次切换开机启动时顺手清理。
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

    ; 清理历史遗留的 HKCU Run 启动项，避免与新快捷方式并存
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
            ; 快捷方式直接用 AutoHotkey64.exe 加载本脚本，不依赖 .ahk 文件关联 +
            ; AutoHotkeyUX Launcher 中转。开机登录早期 Shell 关联链可能未就绪或启动器静默退出，
            ; 直接指向解释器并传入脚本路径最稳。图标取脚本自身，显示为 TRunner + 脚本图标。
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

    tStart := A_TickCount
    SetWorkingDir(A_ScriptDir)
    A_IconTip := AppName " " AppVersion

    ; 启动留痕（兼容旧行为：下次开机后看 TRunner\startup.log 即可确认是否真的被拉起）
    try FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") "  启动 pid=" DllCall("GetCurrentProcessId", "UInt")
        . " 解释器=" A_AhkPath " 参数=" (A_Args.Length ? String(A_Args[1]) : "无") "`n",
        TRStatePath("startup.log"), "UTF-8")

    ; 结构化运行日志 + 未捕获异常记录（尽早初始化，后面每一步都有时间戳）
    Log.Init("info")
    OnError(TROnError)
    LogInfo("APP", "startup_begin version=" AppVersion " args=" A_Args.Length
        . " mode=" (TRModeArg() = "" ? "normal" : TRModeArg()))

    if !InitGDIPlus() {
        LogError("APP", "gdiplus_init_failed abort")
        Log.Shutdown("gdiplus_init_failed")
        MsgBox("GDI+ 初始化失败，程序无法绘制圆形菜单。", AppName " " AppVersion, "IconX")
        ExitApp()
    }
    LogDebug("APP", "gdiplus_ready elapsed=" (A_TickCount - tStart) "ms")

    if !LoadConfig(false) {
        ; LoadConfig 非重载模式已自行弹窗并 ExitApp，这里只是兜底
        LogError("APP", "config_load_failed abort")
        Log.Shutdown("config_load_failed")
        return
    }

    RegisterAllFeatures()
    LogDebug("APP", "features_registered elapsed=" (A_TickCount - tStart) "ms")
    GetCurrentProfileSectors()
    LogInfo("CFG", "profile_initial name=" (CurrentProfile = "" ? "默认" : CurrentProfile)
        . " sectors=" TotalSectors)

    if !BuildMenuGUI(true, true) {
        LogError("APP", "menu_gui_build_failed abort")
        Log.Shutdown("menu_gui_build_failed")
        MsgBox("圆形菜单视觉层初始化失败。`n请检查 Settings.json 的 appearance 配置。",
            AppName " " AppVersion, "IconX")
        ExitApp()
    }
    LogDebug("APP", "menu_gui_built elapsed=" (A_TickCount - tStart) "ms")

    ; 托盘初始化失败也必须继续，否则 StartupComplete 不会置位，
    ; #HotIf 会永久关掉右键拖动。失败时写日志，便于排查。
    try BuildTrayMenu()
    catch as e {
        LogErrorExc("APP", "tray_build_failed", e)
    }

    OnExit(CleanupMainResources)
    RegisterRuntimeTimer()

    ; 定时任务：只有存在启用项时才会注册定时器
    InitializeTimedAlertFeature()
    AlertRebuild()
    AlertReschedule()
    LogDebug("APP", "alerts_ready elapsed=" (A_TickCount - tStart) "ms")

    try ResetMouseInteractionState(true, "startup")

    StartupComplete := true
    ; 输入看门狗：监控事件循环卡顿 / 右键抬起丢失 / 残留分层窗口
    Watchdog.Start()
    LogInfo("APP", "startup_complete total=" (A_TickCount - tStart) "ms"
        . " loglevel=" Log.LevelName() " watchdog=" (Watchdog.Running ? 1 : 0))
    try UpdateTrayStatus()

    ShowAppNotify(AppName " 已启动",
        "按住右键拖动即可呼出圆形菜单。`nWin+Alt+空格 鼠标处弹出，双击托盘图标为扇区速览。", "ok", 3600)
}

ExitTRunner(*) {
    ExitApp()
}
