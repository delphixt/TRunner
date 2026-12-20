; ============================================================
; Core/Paths.ahk — 路径集中管理
; 所有运行期数据统一放在脚本目录下的 TRunner\ 子目录，
; 便携、可整体迁移，不写注册表、不写 AppData。
; ============================================================

; 数据根目录
TRDataDir() {
    return A_ScriptDir "\TRunner"
}

; 确保数据目录存在
TREnsureDataDir() {
    dir := TRDataDir()
    if !DirExist(dir)
        try DirCreate(dir)
    return dir
}

; 数据文件路径，例如 TRStatePath("Alerts.json")
TRStatePath(name) {
    return TRDataDir() "\" name
}

; 截图统一目录（V0.27 存在 Screenshots 与 TRunner\Screens 两个目录，V0.28 合并）
TRShotsDir() {
    dir := TRDataDir() "\Screens"
    if !DirExist(dir)
        try DirCreate(dir)
    return dir
}

; 配置备份目录
TRBackupDir() {
    dir := TRStatePath("Backup")
    if !DirExist(dir)
        try DirCreate(dir)
    return dir
}
