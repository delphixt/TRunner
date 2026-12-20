; ============================================================
; Core/PowerManager.ahk — 阻止熄屏 / 睡眠
; V0.28：合并 V0.27 中 PowerManager.SetEnabled 与 SetPowerProtection
;        两份完全重复的实现，只保留这一处。
; ============================================================

class PowerManager {
    static SetEnabled(enable := true) {
        global PreventSleep, ES_CONTINUOUS, ES_SYSTEM_REQUIRED, ES_DISPLAY_REQUIRED

        try {
            if enable {
                flags := ES_CONTINUOUS | ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED
                if !DllCall("Kernel32\SetThreadExecutionState", "UInt", flags, "UInt") {
                    PreventSleep := false
                    return false
                }
                PreventSleep := true
                return true
            }
            if !DllCall("Kernel32\SetThreadExecutionState", "UInt", ES_CONTINUOUS, "UInt")
                return false
            PreventSleep := false
            return true
        } catch {
            return false
        }
    }

    static Toggle() {
        global PreventSleep
        return PowerManager.SetEnabled(!PreventSleep)
    }

    static Cleanup() {
        global PreventSleep
        if PreventSleep
            PowerManager.SetEnabled(false)
    }
}
