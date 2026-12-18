# Agent 操作手册 — necrodancer-mcp v0.2.0

**简体中文** · [English](agent-playbook.md) · [README](../README.md) · [邮箱协议](mailbox-protocol.zh-CN.md)

这是给使用已交付 README 和协议的 agent 的简短操作清单。先读 [README](../README.zh-CN.md) 了解安装、白名单前提和 14 个工具的表格。

## 边界

- 仅本地单人；绝不声称支持多人游戏或回放安全。
- 允许：读取 state/view/settings/inventory/known map；pause/resume；普通正常管线的玩家动作（方向、wait、具名的 Bomb）；明确允许的用户设置。
- 绝不给实时游戏字段赋值（位置、HP、敌人、世界、回合），也不要读隐藏内存。不要编造 action id、seed、start-run 调用或任意设置键。
- 真正的邮箱只能有一个服务器/所有者。在本 DSH 工作区中使用已有的 custom-necrodancer-mcp connector 工具；不要再启动第二个服务器或复制 connector。
- 思考前暂停。超时或结果不明后绝不自动重试。

## 正常路径（游戏已在大厅时）

1. 调用 `necrodancer_get_state {}`。若为 `{"in_run":false}`，请手动开始本地一局：走到大厅地面（Escape 关闭覆盖层），再从默认出生点发送窗口定向按键 Down、Down、Left，等待约 1.5 秒让 All Zones 楼梯生效。反复调用 get_state 直到 in_run:true。刻意没有 start_run 工具。
2. 调用 `necrodancer_pause {}`；预期 `{"paused":true}`。调用 get_state 确认暂停快照。稍等后重试，应得到相同状态，包括 current_turn_id。
3. 调用 `necrodancer_get_view {}`。坐标：+x 向右，+y 向下（up = y−1）。半径 4 的 9×9 网格按 row-major 排列；只有 kind 为 floor 的格是 movement candidate。读取 tiles 和任意 entity names；entities 仅供参考。在大厅/非局内返回 `{"in_run":false}`。
4. 从该视图选一个地板目标，例如仅当返回的 tile 是 floor 才选 (0,−1)。调用 `necrodancer_plan_path {"x":...,"y":...}`。预期得到 reachable:true 与 path/directions；当前位置的零步路径有效。墙/unknown/outside/坏整数会被结构化拒绝；绝不要绕过它。
5. 用相同的 x,y 调用 necrodancer_move_to。它先获取新视图并规划；非法或路径超过 8 步时在任何输入前拒绝，否则恰好调用一次 run_steps。成功要求 reached:true，它来自实际最终 x/y。再调用 `necrodancer_get_view {}`。若 reached:false，只根据新的观察重新读取 state/view 并重新规划。没有自动重试。
6. 单个动作使用 `necrodancer_step {"direction":"up"|"down"|"left"|"right"|"wait"}`；1–16 个排队动作使用 `necrodancer_run_steps {"actions":[...]}`，token 相同。结果为 accepted:true,paused:true 只表示普通 Input.add 被接受且桥接重新暂停。重新读 state/view；它可能是被挡住的移动。act 是旧的无节拍等待四方向工具。
7. 可选：`necrodancer_get_inventory {}` 与 `necrodancer_get_known_map {}`。该记录有界、在内存中、不具权威性，只由通过校验的 get_view 观察供养（unknown 绝不记录），离开对局或身份/回合回退时重置，绝不能用来寻路。`necrodancer_use_bomb {}` 是唯一具名特殊动作（正常 BOMB 路径）；重新读 state/view/inventory，且不要假设战斗安全。
8. 设置：`necrodancer_get_settings {}` 返回四个固定条目；可写的是 music_volume、sound_volume（有限 [0,1]，0.05 网格）与 vsync（JSON 布尔值）。用恰好 `{"name":"music_volume","value":0.25}` 之类调用 necrodancer_set_setting。记录旧值，读回确认，并在结束前恢复。framerate_limit 始终只读。不要直接改配置文件。

## 护栏与恢复

- not_in_run：对局结束。不要继续调用控制。回到大厅楼梯（或停止）。get_inventory/get_state/get_view 返回 in_run:false；plan_path 返回 reachable:false/reason not_in_run；move_to/use_bomb/run_steps/step 给出安全的工具错误。
- not_paused：只有 necrodancer_step/run_steps/use_bomb 需要暂停。调用 `necrodancer_pause {}` 并重读。不要手改回合字段。
- input_rejected 或 accepted:false：桥接仍处于暂停（step/act 等会在适用处说明）。读取状态；用新视图/规划再选。不要假设移动成功。
- 在……内没有游戏响应：邮箱超时了；动作可能已入队。先读 necrodancer_get_state；不要重发请求。检查游戏/Mod/connector 后再说该不该重试。服务器只清理自己的四个协议文件。
- state_transition_timeout / state_control_rejected：暂停安全状态机无法确认请求的暂停状态。重读状态；不要盲目发送更多动作。
- invalid_target / invalid_params / invalid_arguments：本地校验在邮箱/输入之前拒绝了调用。只按文档的 schema 修正参数。move_to 的上限拒绝不会发送输入；从新状态重新规划。
- 没有 path/move 目标：plan_path 只走地板格。unknown、wall_or_obstacle、hazard、item 与 out_of_bounds 都被禁止。地板上的实体不保证可通行；若实际结果被挡，停下并重读。
- 之前有效的计划但世界已变：绝不要复用过期路径坐标。重新 get_view → 思考 → plan_path → move_to。

## 停止与交接

- 在对局中：用 `necrodancer_pause {}` 暂停。游戏正常菜单离局：暂停菜单选中「继续游戏」时按 Down 六次，Enter「退出至大厅」，然后 Enter 确认「是」。确认 get_state 返回 `{"in_run":false}`。
- 恢复已改动的设置并读回；除非用户明确另选，本机的最终已知状态是 music_volume 0、sound_volume 0.4、framerate_limit 120、vsync false。
- 让旧的 NecroStorageProbe 保持禁用；不要删证据。只在没有在途请求时用 stdin EOF/Ctrl+C 结束你自己的独立服务器。请求挂起时不要删 request.json。
- 不要动白名单/配置；Storage 权限是用户前提。只报告观察到的结果，并明确标记未验证分支：out_of_bounds、stopped:true 的 run_steps 拒绝，以及 >8 步的上限拒绝，只有单元/源码测试覆盖。

---

下一步：[邮箱协议](mailbox-protocol.zh-CN.md) · [README](../README.zh-CN.md) · [English](agent-playbook.md)
