; ============================================================
; Core/MenuBuild.ahk — 扇区菜单构建与动作执行
; ============================================================

; 给菜单项设置图标（失败静默，例如 .msc 文件取不到图标）
;
; 两套索引语义必须在这里对齐：
;   IconManager / ExtractIconExW 用 0 基（0 = 文件里的第 1 个图标）
;   Menu.SetIcon 的 IconNumber 用 1 基（1 = 第 1 个图标）
; 直接把 0 基值丢给 SetIcon 会错开一个图标 —— 这正是"扇区菜单里的图标
; 和圆环上的图标不一样"的原因。所以这里统一 +1。
SetMenuIconSafe(menuObj, itemText, iconStr) {
    if (Trim(String(iconStr)) = "")
        return
    info := IconManager.Parse(iconStr)
    if (info.file = "" || !FileExist(info.file))
        return
    try menuObj.SetIcon(itemText, info.file, info.index + 1)
    catch {
        ; 图标不可用：忽略
    }
}

; 动态调用内置函数（统一错误提示）
InvokeBuiltin(funcName, *) {
    name := Trim(String(funcName))
    if (name = "")
        return false
    try {
        %name%()
        return true
    } catch as e {
        MsgBox("调用内置函数失败：`n" name "`n`n" e.Message, AppName " 错误", "Icon!")
        return false
    }
}

; 配置错误提示（用 Bind 固定当时的文本，避免闭包共享循环变量）
ShowMissingSubMenu(name, *) {
    MsgBox("子菜单「" name "」未在配置中定义。", AppName, "Icon!")
}

ShowEmptyFunction(itemText, *) {
    MsgBox("菜单项「" itemText "」没有指定函数。", AppName, "Icon!")
}

; ------------------------------------------------------------
; 构建 menu 类型扇区的菜单
; cmd 约定：
;   普通路径/命令   → 运行
;   >子菜单名       → 进入 sub 中的子菜单（可多层嵌套）
;   function:名称   → 调用内置函数（兼容 fn: 简写）
;   ---             → 分隔线
; ------------------------------------------------------------
BuildMenuForSector(sectorName, items, parentMenu, subData := "") {
    global ShowMenuIcon

    for entry in items {
        text := entry.Has("text") ? entry["text"] : ""
        cmd := entry.Has("cmd") ? entry["cmd"] : ""
        icon := entry.Has("icon") ? entry["icon"] : ""

        if (cmd = "---") {
            parentMenu.Add()
            continue
        }

        ; 子菜单
        if (SubStr(cmd, 1, 1) = ">") {
            subMenuName := SubStr(cmd, 2)
            subItems := ""
            if (IsObject(subData) && subData.Has(subMenuName))
                subItems := subData[subMenuName]

            if !IsObject(subItems) {
                parentMenu.Add(text "（子菜单未定义）", ShowMissingSubMenu.Bind(subMenuName))
                continue
            }

            converted := []
            for it in subItems {
                if (Type(it) != "Map" || !it.Has("text") || !it.Has("cmd"))
                    continue
                subEntry := Map()
                subEntry["text"] := String(it["text"])
                subEntry["cmd"] := String(it["cmd"])
                subEntry["icon"] := it.Has("icon") ? String(it["icon"]) : ""
                converted.Push(subEntry)
            }
            subObj := Menu()
            BuildMenuForSector(sectorName, converted, subObj, subData)
            parentMenu.Add(text, subObj)
            if ShowMenuIcon
                SetMenuIconSafe(parentMenu, text, icon)
            continue
        }

        ; 内置函数
        if RegExMatch(cmd, "i)^(?:function|fn):(.*)$", &fm) {
            funcName := Trim(fm[1])
            if (funcName = "")
                parentMenu.Add(text "（函数为空）", ShowEmptyFunction.Bind(text))
            else
                parentMenu.Add(text, InvokeBuiltin.Bind(funcName))
            if ShowMenuIcon
                SetMenuIconSafe(parentMenu, text, icon)
            continue
        }

        ; 普通命令
        parentMenu.Add(text, MenuRun(ExpandEnvVars(cmd)))
        if ShowMenuIcon
            SetMenuIconSafe(parentMenu, text, icon)
    }
}

; ------------------------------------------------------------
; 执行扇区动作
; showX / showY：松手（或点击）时的屏幕坐标，用于决定菜单弹出位置
; ------------------------------------------------------------
ExecuteSectorAction(sectorNum, showX := "", showY := "") {
    global ActionConfig, popupMenuOpen, actionRunning

    sectorNum := String(sectorNum)
    if !ActionConfig.Has(sectorNum) {
        LogWarn("ACTION", "sector_missing sector=" sectorNum " total=" MapCount(ActionConfig))
        return
    }

    cfg := ActionConfig[sectorNum]
    secName := cfg.Has("Name") ? String(cfg["Name"]) : sectorNum
    t0 := A_TickCount
    actionRunning := true
    LogInfo("ACTION", "sector_begin sector=" sectorNum " name=" Log.Clean(secName) " type=" cfg["Type"])

    try {
        if (cfg["Type"] = "function") {
            InvokeBuiltin(cfg.Has("Function") ? cfg["Function"] : "")
            return
        }

        if (cfg["Type"] = "run") {
            target := ExpandEnvVars(cfg.Has("Target") ? cfg["Target"] : "")
            if (Trim(target) = "") {
                LogWarn("ACTION", "sector_run_empty_target sector=" sectorNum)
                return
            }
            try RunUserCommand(target)
            catch as e {
                LogErrorExc("ACTION", "run_failed sector=" sectorNum " target=" Log.Clean(target), e)
                MsgBox("运行失败：`n" target "`n`n" e.Message, AppName " 错误", "Icon!")
            }
            return
        }

        if (cfg["Type"] = "menu") {
            mnu := Menu()
            BuildMenuForSector(sectorNum, cfg.Has("Items") ? cfg["Items"] : [], mnu,
                cfg.Has("Sub") ? cfg["Sub"] : "")

            if (showX = "" || showY = "") {
                MouseGetPos(&mx, &my)
            } else {
                mx := showX
                my := showY
            }

            ; Menu.Show() 阻塞期间放行右键，避免破坏系统菜单捕获
            popupMenuOpen := true
            tMenu := A_TickCount
            try mnu.Show(mx, my)
            finally {
                popupMenuOpen := false
                LogDebug("ACTION", "sector_menu_closed sector=" sectorNum " elapsed=" (A_TickCount - tMenu) "ms")
            }
        }
    } finally {
        actionRunning := false
        el := A_TickCount - t0
        if (el > 300)
            LogWarn("PERF", "slow_sector_action sector=" sectorNum " elapsed=" el "ms")
        LogDebug("ACTION", "sector_end sector=" sectorNum " elapsed=" el "ms")
    }
}
