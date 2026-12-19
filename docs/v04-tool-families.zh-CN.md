# NecroMCP v0.4.0 — 只读诊断参考

> **历史快照（v0.4.0）。** 下方数量和诊断描述的是该版本。当前 v0.5.0 有 51 个工具、91 个测试；见 [视图、动作与 DebugCommand 工具](v05-tool-families.zh-CN.md) 和 [CHANGELOGS.zh-CN.md](../CHANGELOGS.zh-CN.md)。

**简体中文** · [English](v04-tool-families.md) · [README](../README.zh-CN.md) · [Agent 操作手册](agent-playbook.zh-CN.md) · [邮箱协议](mailbox-protocol.zh-CN.md) · [文档索引](README.md)

本页记录 **NecroMCP v0.4.0 新增的 9 个只读诊断工具**。它们加上 14 个核心运行控制工具与 27 个 v0.3.0 API 家族工具，总计 **50 个 nd_* MCP 工具**。外部工具名是 nd_ 加邮箱裸方法名（例如 nd_get_debug_state → get_debug_state）。邮件箱协议仍是 version 1，JSON-RPC、信封与超时规则不变。

> **证据边界。** 2026-12-19，在暂停的、从自动存档恢复的本地单人运行中（游戏 v4.2.1-b5713），九个桥接方法都通过真实邮箱调用。两轮 live-test → fix 修正了三处形状缺陷（见下表）。87 个标准库测试通过。性能日志关闭时 profiler 日志为空；replay state 只在未激活时观测到；不常见可用性分支仍是源码/单元测试证据。本页不承诺多人、联机、反作弊或回放安全。

## 一览

| 数量 | 含义 |
|---|---|
| 50 | v0.4.0 的 MCP 工具总数（14 核心 + 27 API 家族 + 9 诊断） |
| 40 | 标注 readOnlyHint:true 的工具（九个新工具全部只读） |
| 9 | 新增诊断方法；除两个有界尾部读取外都不接参数 |
| 0 | 新增状态修改控制、请求类型或 wire 文件 |

## 共同契约与安全边界

- **只调用 getter。** 每个处理函数只读取下面列出的公开 getter。没有 debug 命令执行、Lua 求值、聊天控制台开关、debug overlay setter、profiler 启停/清空、窗口聚焦切换、输入注入、rollback/resync 请求、replay 加载或日志修改。
- **只报告，不修改配置。** nd_get_debug_state 说 debug_console.enabled:true 只是在说明这个门为真；不代表某个控制台已经打开。
- **输出有界。** 文本有长度截断，计数明确。profiler 的 recent 是日志的最后 limit 条；lines 是日志文件的最后 limit 行。getter 不可用或返回 nil 的字段会省略；字段不存在不等于某个功能不存在。
- **快照不是锁。** window、input、sync 与 state-control 标志在两次调用之间都可能改变。
- **先做本地校验。** 每个 schema 都是 additionalProperties:false。未知参数或错误类型会在发邮箱请求之前失败。超时后先重新读状态，不要盲目重发。
- **能读但未必便宜。** read_log_tail 调用游戏助手读整个日志文本，再只回传尾部；日志很大时成本与整个文件成正比。

## 1 · debug、错误、debug overlay 与性能开关 — nd_get_debug_state

无参数。返回五组嵌套标志：

- debug_console: enabled（DebugEval.isEnabled）、evaluator_enabled（system.debug.Evaluator.isEnabled）。两者分别报告，因为控制台受二者门控。
- overlay: enabled（isOverlayEnabled）、mode（getOverlayMode）、count（getOverlayCount）。
- performance: enabled（system.debug.Performance.isEnabled）、lua_jit_profiler_running（isLuaJITProfilerRunning）。
- profiler: active（isActive）、log_limit_reached（isLogLimitReached）。
- errors: has_error（Errors.hasError）、has_load_time_errors、has_only_execution_errors、has_blocking_error（ErrorHandler.hasBlockingError），以及 error_mods——最多 30 个排好序的名字，每个截到 120 字符；getter 没有表时是 []，这不等于“没有错误”的证明。

暂停的恢复对局中的实机观测：debug_console {enabled:true, evaluator_enabled:true}，overlay {enabled:false, mode:1, count:12}，performance {enabled:false, lua_jit_profiler_running:false}，profiler {active:false, log_limit_reached:false}，errors 全 false，error_mods:[]。

不会调用 DebugCommands、evaluator.runScript、overlay setter、Errors.collectErrors 或任何 mutator。

## 2 · 性能与 profiler 日志

### nd_get_performance — 无参数

- enabled、lua_jit_profiler_running
- framerate、total_frame_time、tick_time、render_time、target_time（都是数字；时间值为秒）
- memory_usage：有界的标量对象（实机是 {Lua: 字节数}；该 getter 用 collectgarbage(count) 做测量）
- system_ram：有界的标量对象（实机键：totalRAM、freeRAM、bufferRAM、sharedRAM、totalSwap、freeSwap）
- render_performance：从引擎的“alternating label/value 数组”配对得到的命名对象。实机有 23 个名字：cpuTimeFrame、cpuTime、gpuTime、waitRender、waitSubmit、numDraw、maxGpuLatency、gpuFrameNum、numDynamicIndexBuffers、numDynamicVertexBuffers、numFrameBuffers、numIndexBuffers、numTextures、numVertexBuffers、textureMemoryUsed、rtMemoryUsed、numTriangles、gpuMemoryMax、gpuMemoryUsed、maxEncoders、encTime、height、width。

render_performance 用 rawRender[i]（标签）配 rawRender[i+1]（值），最多 48 对。它不是 numeric-keyed 对象数组。原表不存在时省略该字段。

### nd_get_profiler — 可选 limit 1–20，默认 5

返回 active、log_limit_reached、log_count、sample_count、number_count、truncated、recent。

- recent 是日志最后 limit 条且保持原顺序。数字记录 → {kind:"frame_time", value:<有限数字>}。表记录 → {kind:"sample", times?:{tick,sleep,render,total}, vm_preview?:≤240 字符字符串, index?:数字}。其他 → {kind:"other"}。
- log_count > limit 时 truncated 为 true。sample_count、number_count 统计整个日志，不只是尾部。
- 不启动、不停止、不清空、不改 profiler。性能记录关闭时会得到 log_count:0、recent:[]（实机如此）；这是有效的“未激活”回答，不是已读取真实记录的证明。激活记录的解析逻辑仍只有源码/单元审阅。

## 3 · 状态控制权限布尔 — nd_get_state_control

无参数。从游戏 state-control 对象复制：start_allowed（isStartAllowed）、pause_allowed（isPauseAllowed）、seek_allowed（isSeekAllowed）、restart_allowed（isRestartAllowed）、enter_lobby_allowed（isEnterLobbyAllowed）、change_level_allowed（isChangeLevelAllowed）、cooldown_active（isCooldownActive）。

它们是权限谓词（源码里部分带 host 判断），不是命令，也不承诺状态切换一定成功。实机暂停对局：六个权限全 true，cooldown_active:false。这个工具从不开始、停止、seek、重启或改变任何状态。

## 4 · 窗口与输入状态

### nd_get_window_state — 无参数

布尔 focused、minimized、maximized、fullscreen、system_ui_visible；数字 width、height、view_width、view_height、framerate_limit。实机：窗口 1280×720，view 1137.777…×640，limit 120。调用 CUA 的 window.show 之前 minimized:true、focused:false，与真正最小化一致；show 后 focused:true、minimized:false。view_width 可以是小数。不移动、不缩放、不最小化/最大化、不聚焦，也不改 framerate_limit。

### nd_get_input_state — 无参数

- held_keys、pressed_keys：当前 input frame 的键名，排序，各自最多 32 个，文本截断。pressed_keys 是这一帧的瞬时按下集合；调用发生在按下几帧之后可能为空。
- frame_index：input frame 编号。
- any_key_pressed：游戏 anyKeyPressed() 为 true 时为 true；否则按 pressed_keys 是否非空来推导。该 getter 在实机中多数帧返回 nil，所以这是有意推导。
- on_screen_keyboard_visible：getter 返回布尔时出现。

实机验证：按住 Up 120ms 时 held_keys:["up"]、pressed_keys:[]、any_key_pressed:false；松开后 [],[],false。另外按住 Shift 时 held_keys 没出现它；请把结果当作游戏输入帧快照，而不是完整键盘状态。不注入任何输入。

## 5 · 同步、回滚与 replay 状态

### nd_get_sync_state — 无参数

- action_buffer：latest_turn_id（仅本地 playerList.getLocalPlayerID() 是有限数字时）、target_turn_id（实机 −1）、next_buffer_id、current_buffer_id、rollback_pending、sequence_sync_active、sequence_sync_complete、participant_player_ids（数字 id，最多 16 个）。
- rollback：oldest_stored_turn_id、minimum_turn_id。
- synchronizer：game_state_synced、deferred_resync_pending，以及可选 desync_notification（有界标量树；getter 为 nil 时省略）。

实机：current_buffer_id 3、next_buffer_id 4、latest_turn_id 249、target_turn_id −1、participant [1]、rollback 三项 false；oldest_stored_turn_id 1、minimum_turn_id 0；game_state_synced true、deferred_resync_pending false。全是读取调用；不提供 rollback、resync 或任何状态修改。

### nd_get_replay_state — 无参数

布尔 ready、active、lingering、level_transition_pending、auto_start_pending、target_level_reached、auto_skip；数字 player_count；getter 返回有限数字时才有的 level_count、next_level、auto_skip_target_level。实机未激活 replay：player_count 0、所有标志 false；得到 nil 的 level 字段被省略。不启动、不 seek、不加载、不结束 replay。

## 6 · 有界的游戏日志尾部 — nd_read_log_tail

可选 limit 1–100，默认 20。读取与 system.debug.DebugUtilities.getLogFileContent() 相同的日志文本，去掉换行前的 CR，返回：

- line_count — 总行数（结尾换行不算额外一行）；
- returned — lines 的实际条数；
- truncated — 返回的第一行是否在文件第 1 行之后；
- clipped — 返回的任意行是否被截到 500 字符；
- lines — [{number: 从 1 开始的行号, text: 最多 500 字符, clipped: 本行是否被截}].

修正后的实机结果：limit 3 → line_count 81、returned 3、truncated true，行号 79–81；limit 10 → line_count 92、returned 10，最后一行号 92。不新增清空、写入、打开或过滤日志的工具；返回的尾部仍只反映游戏当前启用的日志级别。

## 两轮 live-test → fix 改了什么

| 轮次 | 实机观察 | 修正 |
|---|---|---|
| 1 | nd_get_performance.render_performance 返回数字键对象，因为原 getter 是交替的标签/值数组。 | 每两项配成一个命名值，最多 48 个字段。修正后实机得到 23 个命名值。 |
| 1 | nd_get_input_state 遗漏 any_key_pressed，因为 input.anyKeyPressed() 在普通帧返回 nil。 | getter true 时保留 true；否则由 #pressed_keys>0 推导；pressed_keys 存在时总是给出该字段。 |
| 2 | nd_read_log_tail 缺少文档中的 returned，并把结尾换行算成空行。 | 增加 returned=#lines，并在编号与截断前去掉最后一项空串。 |

修正后，九个方法在实机本地对局全部再次 status ok。其余六个方法（debug state、profiler、state control、window state、sync state、replay state）第二轮没有改动。

## 参数与错误

get_debug_state、get_performance、get_state_control、get_window_state、get_input_state、get_sync_state、get_replay_state 不接受任何参数；给任何属性都会返回 invalid_arguments:。get_profiler 只接 limit（整数 1–20，默认 5）。read_log_tail 只接 limit（整数 1–100，默认 20）。Python 校验器会拒绝非整数、把布尔当数字、额外属性等。邮箱层面，模块不可用是 api_unavailable；非法参数是 invalid_params。看结构化错误码并重新读取状态，不要循环重试。

## 事实来源

- [../necrodancer_mcp/v04_tools.py](../necrodancer_mcp/v04_tools.py) — 工具名、说明、参数 schema、上限与 annotation。
- [../deliverable/NecroMCP/scripts/necromcp/v04_readers.lua](../deliverable/NecroMCP/scripts/necromcp/v04_readers.lua) — 九个 getter-only handler，以及实机修正后的形状/上限规则。
- [../deliverable/NecroMCP/scripts/main.lua](../deliverable/NecroMCP/scripts/main.lua) — 模块合并（v03.handlers 加 v04.handlers）与唯一 tick 注册。
- [../tests/test_phase24_v04_contract.py](../tests/test_phase24_v04_contract.py) — 契约、校验、只读 annotation 与形状断言。
- [mailbox-protocol.zh-CN.md](mailbox-protocol.zh-CN.md) — Phase 24 附录（wire 层摘要）。本地研究证据属于私有维护材料，不随仓库发布。
