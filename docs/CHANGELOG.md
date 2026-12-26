# 变更记录

## 0.40.0（2026-12-26）

> 版本号由 V0.31.4 升为 **V0.40.0**：目录更名 `TRunnerV0.40`、入口脚本更名 `TRunnerV0.40.ahk`，合并 0.31.4 的运行日志 / 输入看门狗与 JSON 解析修复，文档与注释整体同步。旧版 `TRunnerV0.31` 目录与 `TRunnerV0.31.zip`（0.31.3 原始备份）原样保留。

### 变更

| 项目 | 0.31.4 | 0.40.0 |
| --- | --- | --- |
| 版本号 | 0.31.4 | **0.40.0**（`Core\Version.ahk`：Minor 31 → 40、Patch 4 → 0） |
| 目录 / 入口 | `TRunnerV0.31\TRunnerV0.31.ahk` | `TRunnerV0.40\TRunnerV0.40.ahk` |
| 关于窗口 | 更新到 V0.31.4 | 增加 V0.40.0 变更行 |
| 使用手册 | 对应 V0.31.0 | 对应 V0.40.0；标题、页脚、快速开始、目录结构、版本变更同步 |
| README | V0.31 / 0.31.4 | 标题、版本表（0.40.0）、目录树、全部命令行示例改为 `TRunnerV0.40.ahk`，新增 2.4 与 8.7 节 |
| 代码注释 | 入口头部 V0.31.3 | 入口头部 V0.40.0，Core 目录说明补充日志与诊断模块，自检用法注释改名 |
| 自检 | 121 项 | **124 项**（新增 JSON 字面量 `true/false/null` 解析 3 项） |

### 包含（自 0.31.3 起）

- 结构化运行日志 `Core\Log.ahk`：`TRunner\logs\trunner.log`，五级、轮转、ERROR 镜像、`--log=LEVEL` 覆盖、`Settings.json` 可选 `logging` 段。
- 输入看门狗 `Core\Diagnostics.ahk`：500ms 巡检，右键状态卡死自动复位（`stuck_input_detected` → `stuck_input_recovered`）、孤立浮层 / 透明样式丢失 / 轮询定时器丢失兜底、`--watchdogtest` 自测。
- 全链路埋点与未捕获异常记录（`OnError` + 各处 `catch`）。
- 修复 `Core\Json.ahk` 无法解析 `true` / `false` / `null` 字面量导致整份配置加载失败的问题。

## 0.31.4（2026-12-26）

> 新增结构化运行日志与输入看门狗：偶发卡顿 / 圆菜单弹出后左右键与 ESC 全失灵，可以直接从日志还原现场，并由看门狗自动复位，不必再按 Win 键或重载脚本。

### 新增

| 功能 | 说明 |
| --- | --- |
| 结构化运行日志 | 新增 `Core\Log.ahk`：单行一条 `时间(含毫秒) @会话内毫秒 [级别] 分类 事件 key=value`，写 `TRunner\logs\trunner.log`；分级 `ERROR / WARN / INFO / DEBUG / TRACE`，默认 `INFO`（状态机迁移、热键收发、菜单开关都在 INFO，足够复盘）；默认 300ms 合并落盘，WARN/ERROR 立即落盘并同步镜像一行到 `TRunner\error.log`；文件超过上限自动轮转为 `trunner.1.log…`，默认 2 MB × 4 份 |
| 输入看门狗 | 新增 `Core\Diagnostics.ahk`：每 500ms 巡检一次（纯读状态）。① 事件循环卡顿（`loop_lag`，实测间隔 > 800ms）② 物理右键已松开但脚本仍认为在拖动/菜单可见（`stuck_input_detected`，持续 800ms）→ 写完整现场并自动复位（`stuck_input_recovered`）+ 通知条提示 ③ 状态已隐藏但分层窗口残留（`orphan_overlay_visible`）→ 隐藏 ④ 分层窗口丢了 `WS_EX_TRANSPARENT`（`overlay_style_lost`）→ 补回点击穿透 ⑤ 鼠标轮询定时器丢失（`poll_timer_missing`）→ 重启。热键模式（不按键）与动作/弹出菜单阻塞期间不参与判定 |
| 全链路埋点 | 右键 Down/Up 每个分支与结果（`rbtn_down` / `rbtn_up` / `rbtn_up_done result=…`）、ESC、左键点选、`CheckMouseMove` 首次越阈值（`menu_open mode=drag`）、慢操作告警（`slow_rbtn_down` / `poll_gap` / `slow_layers_show` / `slow_guide_layer` / `slow_visuals_refresh` / `slow_sector_action` / `slow_rbtn_up` / `loop_lag`）、状态复位原因（`reset reason=…`）、配置热重载与场景方案切换、启动各阶段耗时、退出原因、未捕获异常（`OnError` 记录调用栈 + 当时状态机快照）。`CheckMouseMove` 原来的静默 `catch {}` 改为写 `poll_exception`（含状态/图层/前台窗口） |
| 日志配置 | `Settings.json` 可选的 `logging` 段：`level`（off/error/warn/info/debug/trace）、`maxFileKB`、`keepFiles`、`watchdog`；命令行 `--log=debug` 可临时覆盖级别且不受配置覆盖（放在模式参数之后，如 `--diag --log=debug`） |
| 诊断参数 | `--watchdogtest`：人为摆出"右键抬起丢失"状态，验证看门狗能自动复位并写入 `TRunner\watchdog.log`；`--log=LEVEL` 临时切换日志级别 |

### 修复

- **JSON 解析器无法解析 `true` / `false` / `null` 字面量**：`Json._ParseValue` 原本用 `(ch >= "0" && ch <= "9")` 判断数字起始，AHK v2 对非数字字符串（如 `f`、`t`、`n`）做 `>=` 比较会抛 `Expected a Number but got a String`，导致手工编辑的 `Settings.json` 一旦出现布尔/空值字面量就整体加载失败。改为 `InStr("0123456789", ch)` 白名单，并补 3 条自检（`Json 字面量 true/false/null`）。

### 变更

- 版本号 0.31.3 → 0.31.4；自检从 114 项增至 124 项（新增日志级别解析、单行化、超长截断、JSON 字面量用例）。
- `ResetMouseInteractionState(hideMenu, reason)` 新增 `reason` 参数，全部调用点补上原因，日志里可直接看出是谁触发的复位。
- 启动失败提示改为指向 `TRunner\logs\trunner.log` 与 `TRunner\error.log`。

## 0.31.3（2026-12-17）

| 现象 | 原因 | 处理 |
| --- | --- | --- |
| 按住右键拖动呼出圆菜单的一瞬间，圆形界面上方闪一下辅助线 | 辅助线层 `GuideGui` 在上一次拖动后只 `Hide()`、未清空分层表面；下次拖过阈值时 `SetLayeredWindowPosition(..., true)` 先对 `GuideGui.Show("x… y…")`，把它以圆菜单左上角为位置、按旧的尺寸/内容显示一帧，随后 `RebuildGuideBitmap()` 才用新位图重绘 | `SetLayeredWindowPosition(showLayers=true)` 不再提前 Show `GuideGui`，只保持隐藏；等 `RebuildGuideBitmap()` 里 `UpdateLayeredWindowEx()` 写好新位图与位置后由它自己 `Show("NA")` |

## 0.31.2（2026-12-17）

> 修复开机启动不生效：启动文件夹快捷方式不再依赖 `.ahk` 文件关联（AutoHotkeyUX Launcher）中转，改为直接由 `AutoHotkey64.exe` 加载脚本；图标仍取脚本自身。

| 现象 | 原因 | 处理 |
| --- | --- | --- |
| 启动文件夹已有 `TRunner.lnk`、任务管理器也是启用状态，但开机后 TRunner 没运行（进程由资源管理器/Directory Opus 手动启动，启动时间为登录后 1 分钟） | ① 快捷方式目标为 `.ahk`，开机登录早期要走 Shell 文件关联 → `AutoHotkeyUX.exe` → `Launcher.ahk` → `AutoHotkey64.exe` 多层中转，任一环失败都静默无声；② `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` 还残留 V0.26 遗留项 `TRunner = ...\TRunnerV0.26.2\Main.ahk`，与新快捷方式并存 | ① `ToggleStartup()` 改为 `FileCreateShortcut(A_AhkPath, lns, workDir, '"' scriptPath '"', AppName " " AppVersion, scriptPath, 0, 1)`：目标是解释器、参数是脚本，图标/描述仍是 TRunner；② 每次切换开机启动时 `RegDelete` 清掉旧 `Run\TRunner`；③ `StartTRunner()` 写入 `TRunner\startup.log` 启动留痕，便于下次开机核对 |

## 0.31.1（2026-12-16）

> 在 V0.31 副本上继续修复与增强，目录仍为 `TRunnerV0.31`，入口 `TRunnerV0.31.ahk`。

### 修复

| 现象 | 原因 | 处理 |
| --- | --- | --- |
| 开机启动快捷方式指向 `AutoHotkey64.exe` | `ToggleStartup()` 非编译模式用 `FileCreateShortcut(A_AhkPath, lns, workDir, '"' scriptPath '"')` | 改为 `FileCreateShortcut(scriptPath, lns, workDir, "", AppName " " AppVersion, scriptPath, 0, 1)`：目标、图标都指向脚本本体，工作目录仍是脚本目录；依赖系统 `.ahk` 关联。已创建的旧快捷方式需取消再重新勾选一次（或删除后重开） |
| 一次性任务保存报 `Expected a Number but got a String` | AHK v2 的 `<=` 把带空格的日期串当数值比较 | `TimedAlert.ahk` 改用 `StrCompare(atText, FormatTime(, "yyyy-MM-dd HH:mm:ss")) <= 0`；`ParseDateTimeText()` 追加真实日期校验（`2026-02-30` 等会被拒绝） |
| 倒计时浮窗框比文字宽、文字靠左 | 普通 `Gui` 静态文本固定 `w190`，无法随文字自适应 | 整窗改为 GDI+ 逐像素 alpha 分层位图：先量文字宽高再算胶囊尺寸，按实际文字宽度自适应，文字/每行严格水平居中 |
| 倒计时只显示下一条、不可选 | `AlertReschedule()` 只算全局最近一条 | `Alerts.json` 的 `countdown` 新增 `scope: next｜selected｜all` 与 `ids: []`；管理窗新增「倒计时显示」下拉与「选择任务…」多选对话框；`TaskCountdownRows()` 按范围汇总并升序排序（全部最多 8 条） |
| 倒计时背景不透明、颜色太硬 | 普通窗口 `BackColor := "1F1F1F"` | 柔和深石板底 `#262B33` + 浅灰白字，圆角 10px 细边；背景 alpha 读全局设置 `appearance.countdownBgAlpha`（默认 165，0~255），文字固定 255 不透明 |

### 新增 / 文档

- 全局设置新增「倒计时背景透明度」→ `Settings.json` 的 `appearance.countdownBgAlpha`。
- 定时任务管理窗新增一行「倒计时显示：下拉 + 选择任务…」，窗口高 500 → 545。
- 帮助手册 `docs/TRunner使用手册.html`：9.3 倒计时重写、1.3 开机启动说明、新增 11.1「取消系统关机/重启」专节（`shutdown /a` 的作用与边界）、16 章版本变更、诊断参数补充 `--countmulti`。
- 新增诊断参数 `--countmulti`：三种倒计时范围依次截图到 `TRunner\Screens\countmulti_*.png`。

## 0.31.0（2026-12-15）

> 在 V0.29 的副本上做增量改造，V0.30 目录原样保留。入口文件 `TRunnerV0.31.ahk`。

### 新增

| 功能 | 说明 |
| --- | --- |
| 扇区图标大小三档 | 全局设置新增下拉「扇区图标大小」：小 / 中 / 大 = 16 / 22 / 28px 上限（`Render.ahk` 的 `SectorIconPixelCap()`）；配置键 `appearance.iconSize`，非法值回落 `medium`；上限只是天花板，实际仍按环宽与该扇区剩余径向空间取小值，所以调大不会顶出扇区、不会压文字。`GetContentVisualSignature()` 纳入 `App_IconSize`，改档立即重算缓存。只影响圆环，托盘速览菜单由系统绘制 |
| 定时任务（合并） | 「定时提示」+「定时关机 / 定时重启 / 定时锁屏」合并为一个模型：`kind`（动作，tip / shutdown / restart / lock / run / kill）× `mode`（触发，hourly / times / duration / **once**）。规则引擎、编辑器、列表、总开关、声音、强提示全部共用一套；托盘「定时提示…」改名「定时任务…」，关机子菜单只留「取消系统关机/重启」 |
| 一次性任务 | 新增 `once` 模式，绝对时刻 `yyyy-MM-dd HH:mm[:ss]`（`ParseDateTimeText()` 兼容 `yyyy/MM/dd`、只写 `HH:mm` 视为今天）；执行后自动 `enabled := false` 并落盘，不会第二天重复 |
| 定时打开程序/文件 | `kind := "run"`，`target` 填路径（支持 `%VAR%`，相对路径按脚本目录解析）+ `args` 参数；`Run('"path" args')` 不弹命令行窗口 |
| 定时关闭进程/程序 | `kind := "kill"`，`target` 写 `.exe` 走 `ProcessClose`；否则当窗口标题/类名，先 `WinClose` 友好关闭，超时再兜底结束进程；失败写 `error.log` |
| 倒计时浮窗 | 界面勾「显示倒计时」+ 九宫格位置（左上 / 中上 / 右上 / 左中 / 正中 / 右中 / 左下 / 中下 / 右下，默认右下），桌面胶囊显示「剩余 时:分:秒」+ 任务名。`WS_EX_TRANSPARENT`（点击穿透）+ `WS_EX_NOACTIVATE`（不抢焦点）+ `+AlwaysOnTop +ToolWindow`；1Hz 刷新只在值变化时改文本；剩余 ≤60 秒数字变 `FF6B6B`；无待触发任务自动隐藏；与右下角通知条矩形重叠时自动上移让位。配置键 `Alerts.json` 根下 `countdown:{enabled,corner}` |
| 保存 Toast | `SaveConfigFile()` 成功分支改为窗口内轻提示「配置已保存并立即应用。备份：<文件名>」（2.8 秒）；全局设置对话框保存后追加「全局设置已更新，点「保存配置」写入文件后生效。」；**失败仍走带 owner 的全局警告框**（`OwnedMsgBox(..., "IconX")`） |
| 诊断参数 | `--taskui`（打开管理窗 + 编辑器并截图，写 `taskui.log`）、`--counttest`（九宫格逐一定位 + 读扩展样式 + 截图，写 `count.log`） |

### 变更

- 托盘 Tooltip：`定时任务：N 条已启用` + `下次：HH:MM:SS 任务名`，替换原来的两行电源状态；规则不变 —— 没开启就整行不出现。
- 通知条 / 强提示标题由「定时提示」改为「定时任务」；配置编辑器函数白名单同步新增「定时任务」标签（保留「定时任务（旧名）」兼容）。
- `Features\Power\PowerTasks.ahk` 大幅精简：删掉自带状态机与 `PowerLockCheck` 定时器，旧三个入口 `ScheduleShutdownInput / RestartInput / LockInput` 统一改为 `NewTaskViaScheduler(kind)`（构造 +30 分钟的 `once` 任务并打开编辑器），`CancelScheduledPowerTasks()` 只做 `shutdown /a` + 清运行状态；`PowerTask.json` 不再读写。
- 旧 `Alerts.json` 兼容：缺 `kind` 按 `tip`，缺 `target / delay / at` 取默认值（`AlertField()` 统一兜底）。
- 管理窗标题「定时任务 - TRunner V0.31」，7 列（编号 / 名称 / 动作 / 模式 / 规则 / 周几 / 状态），新增「下次触发」提示行；「测试」只对 `tip` 生效，其它动作提示改用「提示」动作测试，避免误关机。

### 修复（本轮迭代中定位并修掉）

| 现象 | 原因 | 处理 |
| --- | --- | --- |
| 倒计时浮窗九个位置全都在同一处 | AHK v2 `Gui.Move()` 只有 4 个参数，传第 5 个选项串抛错被 `try` 吞掉，窗口原地不动 | 改为 `Move(tx, ty, cw, ch)`；`--counttest` 逐位置核对坐标（18 / 726 / 1434 × 18 / 478 / 939） |
| 倒计时浮窗任务名只剩一个字 | 静态文本创建时文本为空，宽度塌成 0，后续赋值不会自动撑开 | 名称控件给固定宽度 `w190`，超长截断到 20 字加省略号 |
| 倒计时浮窗被右下角通知条盖住 | 两者都贴右下角 | 每次定位后与 `TRunnerNotify` 矩形做相交判断，重叠则上移让位 |
| `switch` 的 `case` 里 `break` 报 "Break/Continue must be enclosed by a Loop" | AHK v2 语法限制 | 相关分支改 `if / else if` |
| 变量名 `as` 报 "Unexpected reserved word" | `as` 是 AHK v2 保留字 | 改名 `asec` |

### 其他

- 内置自检 94 → **114 项**：图标档位 4 条、动作文字与缺字段兼容 4 条、一次性触发 4 条、时刻解析 3 条、九宫格 5 条。
- README 新增「4.6 定时任务」「8.6 V0.31 的变化」，配置说明补充 `iconSize` 与 `Alerts.json` 完整结构，诊断参数表补两条。
- `docs\TRunner使用手册.html`、`Core\HelpAbout.ahk` 的关于/帮助同步到 V0.31。

## 0.30.0（2026-12-15）

### 精简与重做

| 项目 | 原来 | 现在 |
| --- | --- | --- |
| 程序快速搜索窗口 | `Gui("+AlwaysOnTop +ToolWindow")`，500×70，有标题栏与关闭按钮，四周 6px 留白；状态文字 `h16` 单行，长文案被截断 | `+AlwaysOnTop +ToolWindow -Caption +Border`，560 宽；**默认高度 36 = 只有输入框**，无标题栏、无关闭按钮、无周边空白；输入后展开 560×370（输入框 36 + 列表 300 + 状态 34），状态区两行、`s9`，文案完整显示；清空输入立刻缩回 36 |
| 关闭方式 | 点标题栏关闭按钮 | <kbd>Esc</kbd>；或失去焦点自动关闭（`WM_ACTIVATE` 的 `WA_INACTIVE`，距显示 250ms 内忽略，延迟 90ms 复查前台窗口，避免刚弹出就误关） |
| 窗口尺寸变化 | 反复 `Show()` 重建 | 统一走 `Move(x, y, w, h)`，不抢焦点、不闪动 |
| 扇区速览菜单热键 | `Win + Alt + T`（`#!t`） | **`Win + Shift + A`**（`#+a`）；托盘菜单项显示 `扇区菜单\tWin+Shift+A`，`m.Default` 同步（默认项文本必须与实际菜单项完全一致，含制表符） |
| 程序快速搜索热键 | `Win + Space`（`#Space`） | **`Win + Ctrl + Space`**（`#^Space`） |
| `Win + T` | 注册为速览菜单 | **彻底删除**，不再占用 |
| 帮助 | 程序内 `+Resize` 窗口 + 只读 `Edit` 显示约 290 行文字 | 删除内置帮助窗口，改为打开独立文档 `docs\TRunner使用手册.html`（依次回退 `.md`、`README.md`、`README_V0.29.txt`）；「关于」窗口保留并增加"帮助文档"入口 |

### 其他

- 内置自检 89 → **94 项**：新增默认窗口高度 36、状态区高度 ≥30、窗口宽度 ≥520、帮助文档相对路径、帮助文档随包存在 5 条断言。
- 新增 `docs\TRunner使用手册.html`：自包含单文件手册（内联样式、可打印、宽屏左侧目录），替代程序内帮助。
- 快速搜索状态文案缩短并改为 `N 个程序` 计法，避免中文长句在窄窗内换行溢出。
- README：热键表、目录结构、新增 4.7 快速搜索与 8.5 版本差异；已知限制中删除过时的「Win+Space 冲突时改用 Win+T」。

## 0.29.2（2026-12-14）

### 修复

| 报告问题 | 原因 | 处理 |
| --- | --- | --- |
| 「隐藏当前窗口」会隐藏错窗口：拖动菜单时鼠标移到了别的窗口，松开执行时按当前鼠标位置取窗 | 旧逻辑在右键松开、执行扇区动作时才用 `MouseGetPos` 取窗，此时鼠标可能已离开圆心起点 | 右键按下瞬间记录圆心处顶层窗口（`PressWindowHwnd`，`WindowFromPoint` + `GetAncestor(GA_ROOT)`），扇区执行时优先使用；本次交互结束（finally）清空，左键点选等无按下记录的路径仍按当前鼠标位置取窗 |
| 隐藏窗口管理里的「立即隐藏鼠标下的窗口」按钮点了没反应 | 点击按钮时鼠标下就是管理窗口自身，被"不能隐藏管理窗口自身"拦截 | 按钮文案改为「立即隐藏鼠标下的窗口（鼠标需在目标窗口上）」；并新增全局快捷键（见下），鼠标在目标窗口上直接按键即可，不必先打开管理窗 |

### 新增

| 功能 | 说明 |
| --- | --- |
| 隐藏窗口全局快捷键 | 默认 `Ctrl+Alt+H`（`^!h`），在「窗口隐藏管理」界面用 Hotkey 控件录入，支持 `Ctrl+Alt+H` / `Win+H` / `F8` 等写法；「应用并保存」后立即注册并写入 `Settings.json` 顶层字段 `hiddenWindowHotkey`。配置编辑器开着时先更新其内存数据并标记未保存，避免覆盖尚未保存的扇区修改；编辑器未打开时直接读-改-写（带备份、临时文件原子替换）。配置重载（含编辑器保存后热应用）会重新注册，改键时自动注销旧键 |
| 快捷键格式校验 | 新增 `NormalizeHotkeySyntax` / `IsValidHotkeyString` / `HotkeySyntaxToDisplay`，兼容 `Ctrl+Alt+H` 可读形式与 `^!h` 符号形式；非法组合不注册、不写盘，界面内 Toast 提示。注册/回调异常写 `TRunner\error.log` |
| 诊断参数 `--hiddenmgr` | 打开窗口隐藏管理界面、记录控件数与尺寸并截图，用于升级验收 |

### 其他

- 内置自检 81 → **89 项**（热键规范化、合法性校验、显示转换共 8 条）。
- 隐藏目标排除项补充提示条窗口类 `tooltips_class32`，避免右键按下时鼠标悬停在本程序 Tooltip 上误隐藏提示条。
- README 新增 8.4 节说明取窗时机与快捷键用法。

## 0.29.1（2026-12-14）

### 修复

| 报告问题 | 原因 | 处理 |
| --- | --- | --- |
| 11 号扇区文字与图标有一点重叠 | 图标与文字的径向间距是按"文字框高的一半"（`boxH/2`）算的。文字框是水平矩形，斜扇区（45°）里它在半径方向上的实际占位是 `宽/2*|cosθ| + 高/2*|sinθ|`，远大于 `boxH/2`，所以图标被"以为够宽"的间距压住 | 改用真实径向半投影 `pH` 计算间距；图标 + 文字作为一组在环内居中，组高超出时整体往内推 |
| 放大字号后 1/2 号扇区字压图标、字被圆边切掉，外侧却还有空白 | 1) 同上，间距算错；2) 文字中心用的是"框高一半"夹到外圈，没考虑角点，被切掉的恰好是矩形四角 | 新增**角点验收**：文字矩形四角都必须落在 `R-4` 以内，不满足就缩字号（下限 9）。外圈统一留 8px 内边距（原先 2px），字形上下 bearing 不再贴边 |
| 字号与图标二选一过于粗暴 | 旧逻辑"只要折行就不画图标" | 改为按剩余径向空间逐级收缩图标（22 → 18 → …，下限 10），实在放不下才让位给文字 |
| 同一圈文字半径不一致 | 每个扇区各自算半径 | 图标 + 文字成组居中后，文字中心在数学上恒定在环中线，同圈文字落在同一半径上 |

### 新增

| 功能 | 说明 |
| --- | --- |
| 场景方案图形化管理 | 配置设置窗口新增「场景方案」按钮，托盘「场景方案」子菜单新增「管理场景方案…」。一个窗口里完成：新建（以当前扇区为模板）、复制、删除、上移/下移、改名称、改匹配条件（`ahk_exe` / `ahk_class` / `ahk_title`，多个用 `|` 分隔）、保存到配置，以及把某个方案的扇区交给主编辑器修改（「编辑此方案扇区 →」，改完点「保存配置」写回该方案，不再覆盖默认扇区） |
| 命令行诊断 `--profileopen` | 打开编辑器与场景方案窗口、用当前扇区新建一套方案（不落盘）、截图并记录控件数/行数，用于升级后验收 |

### 其他

- 内置自检 76 → **81 项**（新增场景方案深拷贝保真、空/错前缀/纯分隔符匹配 5 条）。
- README 补 `--profileopen` 与 `--demo N dump` 用法，场景方案章节改写。

## 0.29.0（2026-12-14）

### 优化 / 修复

| 报告问题 | 原因 | 处理 |
| --- | --- | --- |
| 扇区文字不折行后同圈字号忽大忽小，与设置里的字体大小对不上 | V0.28 为了修"文字被裁"，把格式设成 `NoWrap`（禁止折行），再靠"超宽就逐号缩字号"硬塞。结果同一圈里 5 字名 12 号、6 字名 9 号，视觉上极不协调，也和设置值脱节 | 改回**折行优先**：字号固定为设置值，宽度不够先折行，两行仍放不下才缩字号。折行用 `SplitLabelBalanced` 按字数均分（含空格的按词断），避免"切换窗口置/顶"这种孤立单字。可用宽度从"扇区中线弦长"改为"偏外 1/4 环宽处弦长"（梯形扇区靠外更宽），内环 6 字名现在一行即可容纳 |
| 折 2 行以上时图标与文字互相挤 | 图标与文字共用一条环带厚度，多行时高度不够 | 需要多行时该扇区自动不画图标，把整条环带让给文字，保证文字完整、字号统一 |
| 取消半径生效后，原来最内的圆心小圆没了 | V0.28 把小圆画成 `R3`、又额外画一条灰色取消圆，两者重合时用 `Abs(R3-escape)>1` 抑制小圆，取消半径 = 40 时小圆正好被抑制掉 | 恢复圆心小圆并让它**就是**取消区边界：`R3 = Min(Max(10, escapeRadius), R*0.55)`，绘制时只画这一条（删掉灰色取消圆）；命中判定统一用 `R3`，所以圆心 10px 兜底取消永远有效。上限 55% 外径防止把内环挤成负厚度 |
| 配置项名称 | — | 「取消半径」→「取消半径(圆心区域)」，范围 10~300（默认 40；原版小圆观感约 30，想要原样可填 30） |
| Profile 叫法不专业、中英混杂 | 托盘菜单用 `Profile`、硬件信息用"配置档"、帮助里两种混用 | 统一改为**场景方案**：托盘菜单项与图标名、Tooltip（`场景方案：xxx`）、硬件信息、帮助文档第六章、README 全部同步；`Settings.json` 字段仍是 `profiles`，旧配置照旧可用 |

自检项数 74 → **76**（新增取消半径下限两条：0 值时 8px 取消、20px 命中）。

### 修复（2026-12-14 第五轮）

| 报告问题 | 原因 | 处理 |
| --- | --- | --- |
| 色块预览始终不变：点「选」后 HEX 变了、右侧色块无变化 | 两层原因。① 静态 Text 控件的背景色**创建后不能再改**，`Opt("+Background...")` 无效；② 上一轮改成"销毁后重建"，但 AHK v2 的 Gui 控件**没有 `Destroy()` 方法**，`ctl.Destroy()` 静默失败（外面还包着 `try`），旧色块一直压在新色块上 | `SetSwatchColor` 改用 `DestroyWindow` 销毁 → 按原 `x/y/w/h` 重建 `Background<hex>` → `InvalidateRect` 重绘。新增 `--colortest`：连续换红/绿/蓝并逐次读取屏上像素，实测 `0xFF0000` / `0x00FF00` / `0x0000FF` 完全对应 |
| 弹窗仍然跑到界面后面（未选中点编辑、编辑菜单项等） | 无 owner 的 `MsgBox` 属"无主窗口"，被程序自身的置顶窗口盖住就沉到后面 | 配置编辑器与定时提示界面里所有**校验类**提示（未选扇区/未选菜单项、编号非数字或重复、名称或命令为空、未选内部函数、子菜单名为空、时间格式错、结束早于开始）统一改为宿主窗口居中的 `ShowInlineToast`（2.4 秒、不抢焦点、穿透）；仅删除确认、读写配置失败、未保存关闭保留 `OwnedMsgBox`（带 `Owner hwnd`，必然压在窗口之上，关闭前不能操作）。电源定时里的输入校验与成功/取消提示也改为轻提示与通知条 |
| 右下角通知条紧急情况下无法关闭 | 窗口全程 `WS_EX_TRANSPARENT`（穿透），鼠标事件到不了，叉号既画不出也点不到 | 悬停检测：`ToastHoverTick` 120ms 判断鼠标是否在通知条内（仅在显示期间运行，隐藏即停表）；进入时去掉 `TRANSPARENT`、浮出右上角 ✕（`SS_NOTIFY`，否则静态文本不发 Click），离开恢复穿透并隐藏 ✕；点 ✕ 立即 `Hide`。实测悬停 `可点=1 叉号可见=1`，点击后窗口不再可见 |
| 通知条长文案被裁（三行以上） | 高度固定 136、正文 `r4` 固定行高 | 按正文半角宽度估算行数（上限 8 行），正文控件与窗口高度一起伸缩；标题超过 16 字截断加省略号，避免挤到 ✕ |
| 1、2 号扇区文字上下仍被吃；放大字体后 1/2/3/7/8 也被吃 | 上一轮加大框高只治了行高，**没治折行**：GDI+ 的 StringFormat 默认允许自动换行，长名字在框内折成 2~3 行，框高只够一行 → 上下各裁一截。字号越大折得越早，所以放大字体后受害扇区变多 | ① `GpCreateTextResources` 增加 `GdipSetStringFormatFlags(NoWrap|NoClip)`；② 新增 `GpMeasureTextWidth`，每个扇区先按实际弦宽（`Min(170, Round(chord×0.96))`）判断，超宽就 `size--` 直到放得下（下限 8 号）；③ `boxH = 真实行高 + 4`。`--demo 20` 放大到 20 号字实测 1/2/3/7/8 号扇区全部完整 |
| 取消半径调大没作用，圈内照样执行 | 命中判定写成 `dist <= R3 \|\| dist > R + escapeRadius` —— 把 `escapeRadius` 当成了"圆外容差"，中心取消区被写死为 `R//8`（R=250 时只有 31px），默认 40 的取消半径根本没参与判定 | `UI\Input.ahk` 三处命中判定统一为 `dist <= App_EscapeRadius \|\| dist > R + 12`；`Render` 的 `R3 := Max(12, App_EscapeRadius, R//8)`，中心圆与取消圈重合时只画一条；`GetLayoutSignature` 纳入 `App_EscapeRadius`，改完立即重算。自检新增 4 条回归用例（40px 时 30 取消/60 命中；80px 时 60 取消/100 命中） |

新增诊断开关：`--toastclose`（验证通知条悬停出叉、点叉即关）、`--colortest`（验证色块真的换色）、`--demo 20`（用指定字号渲染一次菜单，检查放大字号后的文字完整性）。
自检项数 70 → **74**，全通过。

### 修复（2026-12-14 第四轮）

| 报告问题 | 原因 | 处理 |
| --- | --- | --- |
| 1、2 号扇区文字上下被吃掉一点 | 文字框高度按"字号 × 1.7"估算（12 号字 → 20.4 像素），而微软雅黑 12 号实际行高约 22~24 像素，GDI+ 在矩形内裁剪，首尾笔画被切 | 改用 `GdipGetFontHeight` 取**真实行高**，`boxH = 行高 + 6`；实测顶部扇区文字完整 |
| 全局配置、定时提示输入框能输非法字符 | 数字框没加 `Number`、时间框没有输入过滤、时刻列表只校验"有一个合法"就放行，其余非法项被静默丢弃 | 数字框全部加 `Number`；时间框 `Limit5` + 实时剔除非法字符（只留数字与冒号）；时刻列表只留数字/冒号/逗号/空格，保存时逐个校验并明确指出哪几个不合规；整点偏移限定 0~59、间隔限定 1~1440 分 / 1~86400 秒，越界当场提示 |
| 颜色只能手输，且选了红色显示不是红色 | 颜色框是可自由输入的文本框；Windows `COLORREF` 是 `0x00BBGGRR`（红在低位），直接当 `RRGGBB` 用就会红蓝颠倒 | 颜色行改为「只读 HEX + 「选」按钮 + 色块预览」，按钮调系统取色面板（`ChooseColorW`，带自定义颜色区）；新增 `ColorRefToHex` / `HexToColorRef` 做 BGR↔RGB 转换，自检 8 项断言（`0x0000FF → FF0000`） |
| 未选中时的提示框被窗口压到后面 | `MsgBox` 会抢焦点，且程序窗口置顶就能盖住它 | 这类"请先选中"提示改用**窗口内轻提示**（`ShowInlineToast`）：显示在宿主窗口正中、不抢焦点、2.4 秒自动消失；真正的错误/需确认仍用 `MsgBox` |
| 定时提示"功能仍未实现"，整点/指定时刻不触发 | `InitializeTimedAlertFeature` 只载入配置**没有建调度**，只有打开管理界面时才 `AlertRebuild()`；关闭界面又 `TimerManager.Stop("AlertFire")`，规则从此永不触发 | 启动即 `AlertRebuild + AlertReschedule`；关闭界面只销毁窗口、不再停调度（"关闭窗口"按钮改名，真正停用走总开关）；实测 hourly 14:26:00→14:26:01、times 14:29:00→14:29:02 均真实弹出 |

新增诊断开关：`--alertmode hourly|times`（不打开界面，复现"启动即调度"链路并等真实触发）、`--toasttest`（验证界面内轻提示居中显示）。
全局配置窗口改为 `AutoSize`（内容多少就多高，去掉底部约 80 像素空白），颜色行加了定位锚点，行距恢复均匀。

### 修复（2026-12-14 第三轮）

| 报告问题 | 原因 | 处理 |
| --- | --- | --- |
| 图标索引与二进制文件索引差 1，是否回到原版 | Windows 两套 API 基准不同：`ExtractIconEx` 0 基、`Menu.SetIcon` 1 基。V0.27 为"填 1 取第 1 个"在取图处做 `-1` 换算 | V0.28 位置统一 0 基（与资源查看器一致），换算挪到菜单层 `index+1`。**看到的图标与 V0.27 完全一致**，只是数字小 1；旧配置已一次性换算 |
| 定时提示界面点"启用/停用"时，弹窗跑到窗口后面 | 管理窗与编辑窗都带 `+AlwaysOnTop`，`MsgBox` 被置顶窗压住 | 两个 Gui 去掉 `+AlwaysOnTop`（置顶并非必要），弹窗正常出现在前面 |
| 提示看不到、一会就消失，要"强提示" | 只有 9 秒通知条，没有需要确认的通道 | 新增「强提示」复选框：屏幕居中大卡片，点「知道了」才关；每 20 秒再响一次（最多 3 次），5 分钟兜底关闭；不抢键盘焦点 |
| 1、2 号扇区图标压住文字 | 图标与文字都按"内容框中心 ± 固定偏移"垂直排布，间隔仅约 4px，且不随扇区角度旋转 | `DrawContentGraphics` 改为**沿半径分层**：图标靠内、文字靠外，各自按环宽 clamp，图标尺寸随环宽自适应（`Min(24, 环宽×0.34)`，<10 不画），行高 1.7 倍字号 |
| 扇区中心小灰圈 / 原版最外圈灰弧是什么 | 中心灰圈 = **取消区**（`escapeRadius`，拖回圈内松手即取消操作）；原版"最外圈灰弧"是同一个圈画在 250+40=290 半径，超出 500×500 窗口被裁成四角弧段 | 圈的意义不变，只是本版画在窗口内，看起来是完整细圆；`escapeRadius` 可在全局设置里调 |
| 开启功能时 Tooltip 要有消息，没开不提示 | Tooltip 原来固定 7 行，未开启项也写"未启用" | `UpdateTrayStatus` 改为条件输出：只在已开启时显示 开机启动 / 阻止熄屏 / 定时提示（N 条已启用）/ 定时关机·重启·锁屏（带时间） |

另修：`TestAlertNotification` 缺 `global AlertData`，点「测试提示」取不到配置（无异常弹出，表现为完全没反应）。

新增诊断开关：`--strongtest`（弹强提示并记录窗口样式/截图）。

### 修复（2026-12-14 第二轮）

| 症状 | 原因 | 处理 |
| --- | --- | --- |
| 图标索引与文件内序号对不上 | V0.27 按 1 基取图标（`index-1`），写 1 取第 1 个 | 统一为 0 基（0=第一个），旧配置一次性换算并写 `iconIndexBase: 0`，备份原文件 |
| 扇区菜单图标与圆环图标不一样 | 圆环用 ExtractIconEx（0 基），`Menu.SetIcon` 是 1 基，直接传 0 基值错开一个 | `SetMenuIconSafe` 统一 `index + 1` |
| 开机启动等项没有勾选状态 | AHK v2 的 `Menu` 没有 `ToggleCheck`，调用被 `try` 静默吞掉 | 改用 `Check` / `Uncheck`（`MenuSetCheck`） |
| 定时提示"无效" | 通知条窗口套了 `WS_EX_LAYERED` 却没设 alpha，默认全透明 | 通知窗只保留 `NOACTIVATE + TRANSPARENT`，去掉 `LAYERED`；实测 11:21:00 准点触发且窗口可见 |
| 启用/停用看不出状态 | 状态列只写"启用/停用"，切换后无额外反馈；未选中行时静默返回 | 状态列改为 `✔ 启用`/`✖ 停用`，切换后弹通知说明，未选中时弹提示 |
| 测试提示没反应 | 同上，通知条不可见 | 通知双通道（托盘气泡 + 右下通知条）+ 提示音 |

另修：托盘默认项名字写成「扇区速览」而菜单项叫「扇区菜单」导致 `Default` 静默失败（双击托盘无反应），已统一为「扇区菜单」。

新增诊断开关：`--alertui`（列表状态与通知窗可见性）、`--alertfire`（1 分钟规则实测触发链路）。

## 0.28.0（2026-12-14）

版本号：0.27 → **0.28.0**
定位：结构重排 + 缺陷修复 + 两个新功能。配置格式向后兼容，可直接沿用 V0.27 的 `Settings.json`。

### 界面回归（2026-12-14）

首版交付时误把界面"重新设计"了一遍，破坏了原有使用习惯，本日按 V0.27 原样回滚：

- 托盘右键菜单整份恢复 V0.27 结构：项名、顺序、图标、分隔线、Profile 与关机子菜单全部照原样，只在「配置设置」下方新增「定时提示…」。
- 托盘 Tooltip 恢复 V0.27 多行格式（版本号 / 基于 AutoHotkey / 状态 / 鼠标监控 / 阻止熄屏 / 开机启动 / Profile）。
- 托盘新增「扇区速览」并设为默认项：**双击托盘图标即弹扇区速览**。
- 配置编辑器恢复 V0.27 布局（1080×490 列表 + 一整排按钮）与全部对话框：扇区编辑、菜单项编辑（含多层子菜单）、图标 400ms 自动填充、**全局设置**。
- 修复 `ConfigEditor.ahk` 中 `dirs := [...] names := Map()` 被挤到一行导致的运行时错误 `Expected a String but got an Array`。

### 新增功能

- **定时提示**（`Features\Alert\TimedAlert.ahk`）
  - 三种模式：`hourly` 整点（支持分钟偏移）、`times` 自定义时间点、`duration` 自定义间隔。
  - 按星期与时间段（HH:MM~HH:MM）过滤；支持逐条启用/停用与总开关。
  - 调度只用**一个一次性定时器**：`AlertRebuild()` 预计算当天触发秒数，`AlertReschedule()` 只登记下一次，单次等待上限 1 小时，当日无触发点时睡到次日 0 点后重算。空闲零轮询。
  - 托盘入口：`定时提示…`；兼容入口：`ShowReminderManager`（旧名）。
- **配置编辑器「置顶」「置底」**
  - 扇区列表：`MoveSectorToEdge(true/false)`，一次移到首位/末位，其余顺延，保存时编号重排为 1..N。
  - 菜单项列表：`MoveListViewRowToEdge(lv, true/false)`，按钮为「置顶」「置底」。
  - 与原有「上移」「下移」共存，移动后保持列表滚动位置与选中行。
- **拖动辅助线外观可配置**：新增 `guideColor`、`guideAlpha`、`guideWidth`、`guideCenterRadius`。

### 修复

| 级别 | 内容 |
| --- | --- |
| 数据安全 | 配置保存改为"写临时 → 回读校验 → 备份到 `TRunner\Backup\`（保留 5 份）→ 原子覆盖"，消除"先删后移"的丢配置窗口 |
| 功能失效 | 修正 10 处 `\\icons\\` 图标路径被误判为 UNC 导致图标丢失 |
| 功能失效 | 修正 PNG 编码器 CLSID 步进错误（76 → 按 `A_PtrSize` 计算，x64=104 / x86=88） |
| 功能失效 | 定时锁屏改存绝对截止时间，并在重载后恢复 `lock` 状态（原来重载即静默失效） |
| 功能失效 | 隐藏窗口校验改用 `DetectHiddenWindows` + `IsWindowVisible`，不再"永远成功" |
| 功能失效 | 补齐重构中遗漏的音量/媒体键 6 个函数（`Features\Audio\MediaKeys.ahk`） |
| 稳定性 | 隐藏管理器图标 Gui 改为全局持有，避免被回收 |
| 稳定性 | `ExpandEnvVars` 增加轮次上限与"无变化即退出"，消除潜在死循环 |
| 稳定性 | 全部 `SetTimer` 收归 `TimerManager`，退出时统一注销 |
| 正确性 | 实现帮助中宣称的 `ahk_title` 匹配 |
| 正确性 | 配置编辑器的内置函数列表改为扫描全部模块目录（原来只扫入口文件，永远为空） |
| 一致性 | 图标解析、文字资源、电源开关各统一为单点实现，删除重复实现 |
| 整洁性 | 删除 5 个文件末尾错位的 Region 注释头 |

### 性能

- 辅助线位图按"线段包围盒 + 边距"重建，位移 < 3px 不重绘（原来每帧重建整窗约 1MB）。
- 移除全局 `WM_NCHITTEST` 钩子，改用分层窗口扩展样式。
- 剪贴板历史改 `OnClipboardChange` 事件驱动（原来 1 秒轮询读剪贴板）。
- 置顶标记 200ms → 500ms，且仅在窗口实际移动时 `WinMove`。
- `IsStandardMenuOpen` 结果缓存 300ms，避免每次按键枚举窗口。
- 运行时监控 1 秒 → 2 秒。

### 结构

- 入口 `TRunnerV0.28.ahk` 只做 `#Include` 组装与启动调用。
- 目录重排为 `Core\`、`UI\`、`Tray\`、`Editor\`、`Features\{Apps,Windows,Screen,Clipboard,Hardware,Power,Audio,Alert}`。
- 全局运行状态集中到 `Core\Globals.ahk`（原分散在 `Features\InstalledApps\InstalledApps.ahk` 顶部）。
- 运行时数据统一到 `<脚本目录>\TRunner\`（`Core\Paths.ahk` 提供路径入口），可按需整体删除。

### 工具

- 新增 `--check`（加载校验）、`--selftest`（62 项内置自检）、`--demo`（渲染演示并截图）、`--diag`（抑制启动异常弹窗）。
- 新增 `docs\代码审查报告.md`：V0.27 问题清单、证据行号与处理对照。

## 0.27.0（历史）

- 结构化版本首发：Core 常驻、Feature 按需初始化与可完整关闭。
- 新增定时提醒（间隔/每日/倒计时）、托盘刷新、`Win+Alt+F5` 强制刷新。
- 剪贴板历史、已安装程序改为"关闭即释放"。
- 本版存在的问题与本版对照，见 `docs\代码审查报告.md`。
