# Agent 操作手册 — necrodancer-mcp v0.4.0

**简体中文** · [English](agent-playbook.md) · [README](../README.md) · [邮箱协议](mailbox-protocol.zh-CN.md)

这是给使用已交付 README 和协议的 agent 的简短操作清单。先读 [README](../README.zh-CN.md) 了解安装、白名单前提与 50 个工具的参考（14 核心 + 27 个 v0.3.0 API 家族工具 + 9 个 v0.4.0 只读诊断）。v0.3.0 的参数与护栏见 [v0.3.0 工具家族](v03-tool-families.zh-CN.md)；九个 getter 的字段、上限与实机证据见 [v0.4.0 只读诊断](v04-tool-families.zh-CN.md)；下面只是短规则。

## 边界

- 仅本地单人；绝不声称支持多人游戏或回放安全。
- 允许：读取 state/view/settings/inventory/known map；pause/resume；普通正常管线的玩家动作（方向、wait、具名的 Bomb）；明确允许的用户设置；27 个 v0.3.0 API 家族工具（含下面两个有护栏控制），以及 9 个 v0.4.0 getter-only 诊断。本轮没有实机测试 27 个 v0.3.0 家族工具：不要把它们的返回说成实机已验证。九个 v0.4.0 桥接方法经过两轮修正后全部实机调用过；但 profiler/replay 证据有下面写明的有限边界。
- 绝不给实时游戏字段赋值（位置、HP、敌人、世界、回合），也不要读隐藏内存。不要编造 action id、seed、start-run 调用或任意设置键。
- 真正的邮箱只能有一个服务器/所有者。在本 DSH 工作区中使用已有的 custom-necrodancer-mcp connector 工具；不要再启动第二个服务器或复制 connector。
- 思考前暂停。超时或结果不明后绝不自动重试。

## 正常路径（游戏已在大厅时）

1. 调用 `nd_get_state {}`。若为 `{"in_run":false}`，请手动开始本地一局：走到大厅地面（Escape 关闭覆盖层），再从默认出生点发送窗口定向按键 Down、Down、Left，等待约 1.5 秒让 All Zones 楼梯生效。反复调用 get_state 直到 in_run:true。刻意没有 start_run 工具。
2. 调用 `nd_pause {}`；预期 `{"paused":true}`。调用 get_state 确认暂停快照。稍等后重试，应得到相同状态，包括 current_turn_id。
3. 调用 `nd_get_view {}`。坐标：+x 向右，+y 向下（up = y−1）。半径 4 的 9×9 网格按 row-major 排列；只有 kind 为 floor 的格是 movement candidate。读取 tiles 和任意 entity names；entities 仅供参考。在大厅/非局内返回 `{"in_run":false}`。
4. 从该视图选一个地板目标，例如仅当返回的 tile 是 floor 才选 (0,−1)。调用 `nd_plan_path {"x":...,"y":...}`。预期得到 reachable:true 与 path/directions；当前位置的零步路径有效。墙/unknown/outside/坏整数会被结构化拒绝；绝不要绕过它。
5. 用相同的 x,y 调用 nd_move_to。它先获取新视图并规划；非法或路径超过 8 步时在任何输入前拒绝，否则恰好调用一次 run_steps。成功要求 reached:true，它来自实际最终 x/y。再调用 `nd_get_view {}`。若 reached:false，只根据新的观察重新读取 state/view 并重新规划。没有自动重试。
6. 单个动作使用 `nd_step {"direction":"up"|"down"|"left"|"right"|"wait"}`；1–16 个排队动作使用 `nd_run_steps {"actions":[...]}`，token 相同。结果为 accepted:true,paused:true 只表示普通 Input.add 被接受且桥接重新暂停。重新读 state/view；它可能是被挡住的移动。act 是旧的无节拍等待四方向工具。
7. 可选：`nd_get_inventory {}` 与 `nd_get_known_map {}`。该记录有界、在内存中、不具权威性，只由通过校验的 get_view 观察供养（unknown 绝不记录），离开对局或身份/回合回退时重置，绝不能用来寻路。`nd_use_bomb {}` 是唯一具名特殊动作（正常 BOMB 路径）；重新读 state/view/inventory，且不要假设战斗安全。
8. 设置：`nd_get_settings {}` 返回四个固定条目；可写的是 music_volume、sound_volume（有限 [0,1]，0.05 网格）与 vsync（JSON 布尔值）。用恰好 `{"name":"music_volume","value":0.25}` 之类调用 nd_set_setting。记录旧值，读回确认，并在结束前恢复。framerate_limit 始终只读。不要直接改配置文件。

## v0.3.0 API 家族工具 — 短规则

- **只读家族：** 音乐/节拍/时间缩放、自动存档/过场状态/角色选择、聊天/屏蔽名单、会话/玩家/实例、排行榜摘要/个人统计/回放/地牢/连胜、语言/翻译/菜单数据、Mod/DLC/关卡与对局总结。它们不发送输入、不调用 mutator。用它们了解上下文（例如音乐节拍或会话状态），不要当成编造菜单动作的许可。
- **nd_skip_cutscene {}** 是有护栏的控制，不是通用 skip。只有本地单人在运行、有活跃且未结束的过场且没有回放正在播放时才能成功。成功只返回 {requested:true}；轮询 nd_get_cutscene。错误为 not_local_single_player / no_active_cutscene。不接受场景参数。
- **nd_set_local_coop_count {count:1..4}** 是仅大厅的有护栏请求。拒绝在线、重复窗口、局内与 busy（not_local_single_player / not_in_lobby / busy）。数量已等于 before 时返回 already_at_count:true，否则是异步的：轮询 nd_get_session，不要重发或宣称 applied。
- 有界列表默认 20，并在支持处报告 truncated：get_chat 1–50、get_blocklist 1–200、list_replays 1–50、list_dungeons 1–50、get_menu 1–20、list_mods 1–50。使用默认值/limit 参数；不要用超过 schema 上限的 max 重试。
- 只读不保证数据存在：availability:false、failure、unavailable API 或 null 字段都代表不可用，不要补造。工具面没有发聊天、编辑屏蔽名单、提交榜分、加载回放、切换语言、激活菜单或加载 Mod 的操作。
## v0.4.0 只读诊断 — 短规则

- 九个工具全部只读：nd_get_debug_state、nd_get_performance、nd_get_profiler、nd_get_state_control、nd_get_window_state、nd_get_input_state、nd_get_sync_state、nd_get_replay_state、nd_read_log_tail。它们不打开控制台、不执行 Lua、不切换 overlay、不启停 profiler、不注入输入、不改变 sync/replay 状态。
- 输入似乎没反应时，先读 nd_get_window_state（focused/minimized）与 nd_get_input_state，再读 nd_get_debug_state 的 error 标志。一次快照里没键不等于按键从未送达。getter 返回 nil 时 any_key_pressed 由 pressed_keys 推导；held 与 pressed 是两个集合。实机按住 Shift 时 held_keys 没列出它——只报告字段实际显示的内容。
- nd_get_state_control 只是权限布尔：六个 true 加 cooldown_active:false 也不保证动作成功。nd_get_sync_state 报告 action-buffer/rollback/synchronizer 的值，绝不请求 rollback/resync。nd_get_replay_state 报告当前 replay player；未激活时一些可选字段会缺失。
- nd_get_performance.render_performance 是命名对象；实机快照有 23 个字段。nd_get_profiler 的 log_count:0 可能只是因为性能记录关闭。激活 profiler 记录与激活 replay 的路径没有实机覆盖。
- nd_get_profiler：limit 1–20，默认 5，只返回日志尾部。nd_read_log_tail：limit 1–100，默认 20；内部读整个日志但只返回有界尾部，报告 line_count/returned/truncated/clipped，结尾换行不算额外一行。
- 任何超时后都先重新读状态，不要循环重试。

## 护栏与恢复

- not_in_run：对局结束。不要继续调用控制。回到大厅楼梯（或停止）。get_inventory/get_state/get_view 返回 in_run:false；plan_path 返回 reachable:false/reason not_in_run；move_to/use_bomb/run_steps/step 给出安全的工具错误。
- not_paused：只有 nd_step/run_steps/use_bomb 需要暂停。调用 `nd_pause {}` 并重读。不要手改回合字段。
- input_rejected 或 accepted:false：桥接仍处于暂停（step/act 等会在适用处说明）。读取状态；用新视图/规划再选。不要假设移动成功。
- 在……内没有游戏响应：邮箱超时了；动作可能已入队。先读 nd_get_state；不要重发请求。检查游戏/Mod/connector 后再说该不该重试。服务器只清理自己的四个协议文件。
- state_transition_timeout / state_control_rejected：暂停安全状态机无法确认请求的暂停状态。重读状态；不要盲目发送更多动作。
- invalid_target / invalid_params / invalid_arguments：本地校验在邮箱/输入之前拒绝了调用。只按文档的 schema 修正参数。move_to 的上限拒绝不会发送输入；从新状态重新规划。
- 没有 path/move 目标：plan_path 只走地板格。unknown、wall_or_obstacle、hazard、item 与 out_of_bounds 都被禁止。地板上的实体不保证可通行；若实际结果被挡，停下并重读。
- 之前有效的计划但世界已变：绝不要复用过期路径坐标。重新 get_view → 思考 → plan_path → move_to。

## 停止与交接

- 在对局中：用 `nd_pause {}` 暂停。游戏正常菜单离局：暂停菜单选中「继续游戏」时按 Down 六次，Enter「退出至大厅」，然后 Enter 确认「是」。确认 get_state 返回 `{"in_run":false}`。
- 恢复已改动的设置并读回；除非用户明确另选，本机的最终已知状态是 music_volume 0、sound_volume 0.4、framerate_limit 120、vsync false。
- 让旧的 NecroStorageProbe 保持禁用；不要删证据。只在没有在途请求时用 stdin EOF/Ctrl+C 结束你自己的独立服务器。请求挂起时不要删 request.json。
- 不要动白名单/配置；Storage 权限是用户前提。只报告观察到的结果，并明确标记未验证分支：out_of_bounds、stopped:true 的 run_steps 拒绝，以及 >8 步的上限拒绝，只有单元/源码测试覆盖。27 个 v0.3.0 API 家族工具只有源码审阅与合成 fixture 测试，未实机测试。9 个 v0.4.0 诊断方法在两轮修正后于暂停本地对局全部实机调用；profiler 为空（记录关闭）、replay 未激活，因此这些更深分支仍只有源码/单元证据。

---

下一步：[邮箱协议](mailbox-protocol.zh-CN.md) · [v0.3.0 工具家族](v03-tool-families.zh-CN.md) · [v0.4.0 诊断](v04-tool-families.zh-CN.md) · [README](../README.zh-CN.md) · [English](agent-playbook.md)
