; ============================================================
; Core/TimerManager.ahk — 定时器集中管理
; 所有 SetTimer 统一登记，退出/重载/刷新时可一次性停止，
; 避免定时器与裸 SetTimer 混用造成漏停。
; ============================================================

class TimerManager {
    static Items := Map()      ; name -> callback
    static Periods := Map()    ; name -> 间隔（0 表示一次性）

    ; 周期性定时器
    static Every(name, callback, period) {
        TimerManager.Stop(name)
        TimerManager.Items[name] := callback
        TimerManager.Periods[name] := period
        SetTimer(callback, period)
        LogTrace("TIMER", "every name=" name " period=" period "ms")
        return true
    }

    ; 一次性定时器（毫秒后执行一次）
    static After(name, callback, delay) {
        TimerManager.Stop(name)
        TimerManager.Items[name] := callback
        TimerManager.Periods[name] := -Abs(delay)
        SetTimer(callback, -Abs(delay))
        LogTrace("TIMER", "after name=" name " delay=" Abs(delay) "ms")
        return true
    }

    static Has(name) {
        return TimerManager.Items.Has(name)
    }

    static Stop(name) {
        if !TimerManager.Items.Has(name)
            return false
        callback := TimerManager.Items[name]
        try SetTimer(callback, 0)
        TimerManager.Items.Delete(name)
        TimerManager.Periods.Delete(name)
        LogTrace("TIMER", "stop name=" name)
        return true
    }

    static StopAll() {
        if (TimerManager.Items.Count)
            LogTrace("TIMER", "stop_all count=" TimerManager.Items.Count)
        for _, callback in TimerManager.Items {
            try SetTimer(callback, 0)
        }
        TimerManager.Items.Clear()
        TimerManager.Periods.Clear()
    }
}
