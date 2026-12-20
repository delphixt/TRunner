; ============================================================
; Features/Power/PowerTasks.ahk — 电源类任务（V0.31 已并入定时任务）
;
; V0.31 之前这里有独立的一套"定时关机/重启/锁屏"，自带倒计时输入框、
; 自带 PowerTask.json 状态文件、自带 PowerLockCheck 定时器，和「定时提示」
; 是两套并行调度。现在统一到 Features\Alert\TimedAlert.ahk 的「定时任务」：
;   - 时间规则、启停、星期、一次性触发都由那边管；
;   - 本文件只保留三件事：
;       1. 旧的三个入口（扇区/旧菜单可能还绑着）改成"打开定时任务编辑器"；
;       2. 取消系统待执行的关机/重启（shutdown /a）；
;       3. 模块卸载钩子。
; ============================================================

GetPowerTaskLabel(action) {
    switch action {
        case "shutdown": return "定时关机"
        case "restart": return "定时重启"
        case "lock": return "定时锁屏"
        default: return "定时任务"
    }
}

FormatShutdownDuration(hours, minutes) {
    out := ""
    if (hours > 0)
        out .= hours " 小时"
    if (minutes > 0)
        out .= (out = "" ? "" : " ") minutes " 分钟"
    return (out = "") ? "0 分钟" : out
}

; ------------------------------------------------------------
; 旧入口：转成「定时任务」里的一条一次性任务
; ------------------------------------------------------------
ScheduleShutdownInput(*) {
    NewTaskViaScheduler("shutdown")
}

ScheduleRestartInput(*) {
    NewTaskViaScheduler("restart")
}

ScheduleLockInput(*) {
    NewTaskViaScheduler("lock")
}

NewTaskViaScheduler(kind) {
    global AlertData

    try {
        if (AlertData.Count = 0)
            LoadAlertData()
    } catch {
    }

    nextId := 1
    try {
        for it in AlertData["alerts"] {
            if (it["id"] >= nextId)
                nextId := it["id"] + 1
        }
    } catch {
    }

    a := Map(
        "id", nextId,
        "name", GetPowerTaskLabel(kind),
        "message", "",
        "enabled", true,
        "kind", kind,
        "target", "",
        "args", "",
        "delay", 60,
        "at", NowPlusMinutesText(30),
        "mode", "once",
        "start", "00:00",
        "end", "23:59",
        "minute", 0,
        "times", "",
        "interval", 45,
        "unit", "min",
        "weekdays", ""
    )
    ShowAlertEditor(a, true)
}

; ------------------------------------------------------------
; 取消系统里已经排上的关机/重启（shutdown /a）
; ------------------------------------------------------------
CancelScheduledPowerTasks(*) {
    aborted := false
    try {
        aborted := (RunWait(A_ComSpec ' /c shutdown /a', , "Hide") = 0)
    } catch {
        aborted := false
    }

    ; 清理旧版遗留状态，Tooltip 不再显示独立的"定时关机：xx"
    ClearPowerRuntimeState()

    if aborted
        ShowAppNotify("电源任务", "已中止系统待执行的关机/重启。", "ok", 4000)
    else
        ShowAppNotify("电源任务", "当前没有系统待执行的关机/重启。`n（定时任务里的规则请在「定时任务」窗口停用）", "info", 4000)
}

; 兼容旧函数名
CancelScheduledShutdown(*) {
    CancelScheduledPowerTasks()
}

ClearPowerRuntimeState() {
    global PowerTaskType, PowerTaskDisplay, PowerTaskUntil, PowerTaskDeadline

    PowerTaskType := ""
    PowerTaskDisplay := ""
    PowerTaskUntil := ""
    PowerTaskDeadline := 0
    try UpdateTrayStatus()
}

ShutdownPowerFeature(*) {
    TimerManager.Stop("PowerLockCheck")
}