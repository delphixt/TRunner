; ============================================================
; Core/TimerManager.ahk — 定时器集中管理
; V0.28：所有 SetTimer 统一登记，退出/重载/刷新时可一次性停止，
;        避免 V0.27 中「TimerManager 与裸 SetTimer 混用」造成的漏停。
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
        return true
    }

    ; 一次性定时器（毫秒后执行一次）
    static After(name, callback, delay) {
        TimerManager.Stop(name)
        TimerManager.Items[name] := callback
        TimerManager.Periods[name] := -Abs(delay)
        SetTimer(callback, -Abs(delay))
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
        return true
    }

    static StopAll() {
        for _, callback in TimerManager.Items {
            try SetTimer(callback, 0)
        }
        TimerManager.Items.Clear()
        TimerManager.Periods.Clear()
    }
}
