; ============================================================
; Core/Globals.ahk — 全局状态集中声明
;
; 全局运行状态统一在此声明并按职责分区，任何功能模块不得再自行声明同名全局。
; 早期版本曾把 MW_Windows / HiddenMgr* 等状态声明在功能模块顶部，
; 删除模块会连带破坏窗口隐藏功能；现已全部收敛到本文件。
; ============================================================

; ---------------- 启动与生命周期 ----------------
StartupComplete := false        ; 启动流程是否完成
IsReloading := false            ; 正在重载 / 强制刷新
CleanupRunning := false         ; OnExit 清理中（防止重入）
RuntimeBusy := false            ; 运行时监控重入保护

; ---------------- 右键 / 圆形菜单交互状态 ----------------
isMenuVisible := false          ; 圆形菜单是否可见
hasDragged := false             ; 本次右键是否已超过拖动阈值
startMouseX := 0                ; 右键按下的屏幕坐标 = 圆心
startMouseY := 0
PressWindowHwnd := 0            ; 右键按下瞬间圆心处的顶层窗口（"隐藏当前窗口"用）
threshold := 5                  ; 拖动判定阈值（像素）
rbuttonDown := false            ; 逻辑上右键是否处于按下
rightButtonForwarded := false   ; 已向系统转发 Down，Up 必须成对补上
isForwardingRightButton := false ; 正在 SendInput 转发，防止重入
ateRightButtonDown := false     ; 热键吞掉了 Down，Up 也要吞掉
ourRButtonDown := false         ; 本次物理 Down 是否由本脚本拦截
popupMenuOpen := false          ; 脚本自己弹出的菜单正在阻塞
actionRunning := false          ; 正在执行扇区动作（动作内部可能弹窗/阻塞，看门狗据此不判卡死）
circleMenuOpen := false         ; 热键模式（Win+Alt+空格）菜单是否打开
MouseMonitorPaused := false     ; 仅暂停右键拖动监控
isInteracting := false          ; 处于一次交互中
timerActive := false            ; CheckMouseMove 是否已启动
menuWasOpen := false
LastPollTick := 0               ; CheckMouseMove 最近一次进入时刻（看门狗判断轮询是否被饿死）
LastRButtonDownTick := 0        ; 最近一次右键按下时刻（日志里算按住时长 / 按下→菜单延迟）

; ---------------- 配置 ----------------
ActionConfig := Map()           ; 当前生效扇区（引用 DefaultConfig 或某 Profile）
DefaultConfig := Map()          ; 默认扇区
Profiles := Map()               ; Profile 列表
jsonFile := ""                  ; Settings.json 绝对路径
ShowMenuIcon := 1
ShowSectorIcon := 1
TotalSectors := 0
LastConfigModTime := 0
CurrentProfile := ""            ; 当前 Profile 名，空 = 默认
LastProfileHWND := 0            ; 上次前台窗口句柄
LastProfileKey := ""            ; 上次前台窗口 "hwnd|title"，用于按标题匹配
ProfilePidNameCache := Map()    ; pid -> 进程名（Profile 匹配加速）

; ---------------- 外观（Settings.json → appearance） ----------------
App_WindowSize := 500
App_OuterRadius := 250
App_PenColor := 0xFFFFFF
App_PenWidth := 2
App_BgColor := 0xF0F0F0
App_TextColor := 0x000000
App_FontSize := 14
App_FontWeight := 700
; 扇区图标大小档位：small / medium / large（映射到 16 / 22 / 28 像素上限）
App_IconSize := "medium"
App_EscapeRadius := 40
App_Background := "default"     ; default | transparent | comfortable
App_BackgroundAlpha := 230
; 倒计时浮窗背景透明度（0~255，只影响背景圆角底板，文字始终不透明）
App_CountdownBgAlpha := 165
App_HighlightColor := 0x3399FF
App_HighlightAlpha := 80
App_GuideColor := 0x8AA6A3
App_GuideWidth := 3
App_GuideCenterRadius := 3
App_GuideAlpha := 175

; ---------------- 布局（由 RecalculateMenuLayout 计算） ----------------
W := 500, H := 500
CX := 250, CY := 250
R := 250
R3 := 31
RingCount := 1
SectorsPerRing := []
RingRadiusArray := []
SectorOffset := []

; ---------------- 视觉层 ----------------
MyGui := ""                     ; 静态层（背景/圆环/分割线）
ContentGui := ""                ; 内容层（文字/图标）
GuideGui := ""                  ; 辅助线层
HighlightGui := ""              ; 高亮层
hBmpBase := 0
hBmpContent := 0
hBmpGuide := 0
hBmpHighlight := 0
HighlightedSector := ""
HighlightBmpCache := Map()      ; 扇区高亮位图懒加载缓存：sectorNum -> hBmp（菜单会话内复用）
HighlightCacheSig := ""         ; 高亮缓存签名：布局/配色变化时整体失效
MenuVisualReady := false
StaticVisualSignature := ""
ContentVisualSignature := ""
LayoutSignature := ""
LastGuideX := -9999              ; 辅助线上次绘制位置（变化过小时跳过重绘）
LastGuideY := -9999

; ---------------- 通知条 ----------------
AppToastGui := ""
ToastSeq := 0

; ---------------- 电源 / 定时任务 ----------------
PreventSleep := false
ES_CONTINUOUS := 0x80000000
ES_SYSTEM_REQUIRED := 0x00000001
ES_DISPLAY_REQUIRED := 0x00000002
PowerMenu := ""
ProfileMenu := ""
; ---------------- 一键启动（托盘「一键启动」子菜单） ----------------
QuickLaunchMenu := ""            ; 子菜单对象（随托盘菜单存在，原地刷新）
QuickLaunchSchemes := []         ; [{name, items:[{name,path,args,enabled}]}]，来自 quickLaunchSchemes（兼容旧 quickLaunch）
QuickLaunchMgrGui := ""          ; 管理窗口（单实例）
PowerTaskType := ""             ; "" | "shutdown" | "restart" | "lock"
PowerTaskDeadline := 0          ; 锁屏截止 A_TickCount
PowerTaskUntil := ""            ; 绝对截止时间 yyyyMMddHHmmss（可跨进程恢复）
PowerTaskDisplay := ""

; ---------------- 窗口隐藏管理 ----------------
MW_MaxWindows := 50
MW_Windows := Map()             ; 标题 -> hwnd
MW_HiddenOrder := []
App_HiddenWindowHotkey := "^!h" ; "立即隐藏鼠标下窗口"的全局快捷键（可在管理界面改）
HiddenMgrGui := ""
HiddenMgrLV := ""
HiddenMgrCollapsed := true
HiddenMgrTitlesHidden := false
HiddenMgrIconHwnd := 0
HiddenMgrIconGui := ""          ; 持有 Gui 对象，防止被 GC 回收导致窗口消失

; ---------------- 置顶标记 ----------------
TopMostMarkGui := ""
TopMostMarkTimer := ""
TopMostMarkHwnd := 0

; ---------------- 帮助（外部文档）/ 关于 ----------------
AboutGui := ""
