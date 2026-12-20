; ============================================================
; Core/FeatureManager.ahk — 功能生命周期管理
; 功能"按需初始化 + 关闭即释放"，退出时统一 ShutdownAll
; ============================================================

class FeatureManager {
    static States := Map()
    static ShutdownCallbacks := Map()

    static Register(name, shutdownFunctionName := "") {
        if !FeatureManager.States.Has(name)
            FeatureManager.States[name] := "unloaded"
        if (shutdownFunctionName != "")
            FeatureManager.ShutdownCallbacks[name] := String(shutdownFunctionName)
    }

    static SetState(name, state) {
        FeatureManager.States[name] := state
    }

    static GetState(name) {
        return FeatureManager.States.Has(name) ? FeatureManager.States[name] : "unregistered"
    }

    static IsLoaded(name) {
        state := FeatureManager.GetState(name)
        return (state = "loaded" || state = "running")
    }

    static Shutdown(name) {
        if FeatureManager.ShutdownCallbacks.Has(name) {
            fnName := FeatureManager.ShutdownCallbacks[name]
            if (fnName != "") {
                try %fnName%()
            }
        }
        FeatureManager.States[name] := "unloaded"
    }

    static ShutdownAll() {
        names := []
        for name, _ in FeatureManager.ShutdownCallbacks
            names.Push(name)
        for _, name in names
            FeatureManager.Shutdown(name)
    }
}

RegisterAllFeatures() {
    FeatureManager.Register("ClipboardHistory", "ShutdownClipboardHistory")
    FeatureManager.Register("InstalledApps", "ShutdownInstalledApps")
    FeatureManager.Register("HardwareInfo", "ShutdownHardwareInfo")
    FeatureManager.Register("TimedAlert", "ShutdownTimedAlertFeature")
    FeatureManager.Register("Screenshot", "ShutdownScreenshotFeature")
    FeatureManager.Register("WindowManager", "ShutdownWindowManagerFeature")
    FeatureManager.Register("HiddenWindowManager", "ShutdownHiddenWindowManagerFeature")
    FeatureManager.Register("TopMostMark", "ShutdownTopMostMark")
}
