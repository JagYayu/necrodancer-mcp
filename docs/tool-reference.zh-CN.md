# NecroMCP 工具参考（中文）

这是当前 **72 个 `nd_*` 工具**的唯一中文工具参考。完整参数表、每个参数的逐字英文说明与注解由当前 `necrodancer_mcp` 注册表生成，见 [English tool reference](tool-reference.md)；本文给出完整分类、中文用途和 v0.6 方法的要点。发布历史只放在 [CHANGELOGS.zh-CN.md](../CHANGELOGS.zh-CN.md)。

范围：本地单人；已测 Windows + game v4.2.1-b5713 / Synchrony 4.2.1。`readOnlyHint` 不等于“无副作用”的许可保证；⚠ 工具要特别小心。

## 13 个核心运行控制/观察/规划工具

| 工具 | 用途 |
|---|---|
| `nd_get_state` | 当前对局快照：玩家、血量、坐标、层数、turn；未开始对局时返回 in_run:false |
| `nd_act` | 发出一个普通动作；用 action（up/down/left/right/wait/bomb/item_1/item_2/spell_1/spell_2/throw）或 legacy direction，或 action_id 整数（Action.Special.valueList 校验） |
| `nd_pause` | 暂停本地单人运行（幂等） |
| `nd_resume` | 恢复运行 |
| `nd_step` | 暂停安全单步：up/down/left/right/wait；等节拍窗口后发一次 gameInput.add |
| `nd_get_view` | 可见边界视图；radius 1–8（默认4），include 可为 tiles/entities/resources 子集 |
| `nd_run_steps` | 1–16 个暂停安全 token 的序列；首个拒绝即 stopped_at，无重试 |
| `nd_get_settings` | 读取四项白名单设置：music_volume、sound_volume、framerate_limit、vsync |
| `nd_set_setting` | 写 music_volume/sound_volume（0–1 的0.05网格）或 vsync 布尔；framerate_limit 只读 |
| `nd_plan_path` | 基于最新 get_view 的确定性地板 BFS；纯计算，不发输入 |
| `nd_move_to` | 新鲜视图→BFS→最多8步→一次性 run_steps；reached 来自实际最终坐标 |
| `nd_get_inventory` | 有界背包/装备、槽位、金币/钻石、截断标志 |
| `nd_get_known_map` | 只由已验证 get_view 喂入的内存探索账本；非权威地图 |

## 27 个 API 家族工具

- `nd_get_music` — 读取当前音乐与曲目信息
- `nd_get_beat` — 读取节拍时序/是否 early/late
- `nd_get_time_scale` — 读取时间缩放
- `nd_get_autosave` — 读取自动存档元数据
- `nd_get_cutscene` — 读取过场状态
- `nd_skip_cutscene` — 跳过当前过场（有护栏）
- `nd_get_character_select` — 读取角色选择界面状态
- `nd_get_chat` — 读取聊天历史与 chatbox 状态
- `nd_get_blocklist` — 读取客户端黑名单
- `nd_get_session` — 读取会话/大厅/模式元数据
- `nd_list_players` — 列出玩家
- `nd_get_instance` — 读取实例/多实例信息
- `nd_set_local_coop_count` — 设置本地合作玩家数（有护栏）
- `nd_get_leaderboard_summary` — 读取排行榜摘要
- `nd_get_personal_stats` — 读取个人统计
- `nd_list_replays` — 列出本地回放
- `nd_list_dungeons` — 列出本地地牢
- `nd_get_win_streak` — 读取连胜信息
- `nd_list_languages` — 列出语言
- `nd_translate` — 翻译本地化键
- `nd_get_menu` — 读取当前菜单：name、selected_id、entries、text_entry_active 等
- `nd_list_mods` — 列出 Mod
- `nd_get_mod` — 读取单个 Mod 信息
- `nd_get_content_availability` — 读取内容可用性
- `nd_get_level_info` — 读取关卡信息
- `nd_get_level_plan` — 读取关卡计划
- `nd_get_run_summary` — 读取对局摘要

## 9 个只读诊断工具

| 工具 | 用途 |
|---|---|
| `nd_get_debug_state` | 调试门控/错误/overlay/perf 状态 |
| `nd_get_performance` | 性能与渲染数值 |
| `nd_get_profiler` | profiler 最近记录（limit 1–20，默认5） |
| `nd_get_state_control` | stateControl 许可布尔量 |
| `nd_get_window_state` | 窗口/焦点/尺寸状态 |
| `nd_get_input_state` | held_keys、pressed_keys、frame_index 等输入状态 |
| `nd_get_sync_state` | action buffer / rollback / 同步状态 |
| `nd_get_replay_state` | ReplayPlayer 状态 |
| `nd_read_log_tail` | 日志尾部（limit 1–100，默认20） |

## 2 个带门控的 DebugCommand 工具

- `nd_list_debug_commands`：列出游戏内 DebugCommand（实机修复后 48 个）；无参数。
- `nd_run_debug_command`：name + args(0–16) 调用；与 Shift+F4 控制台同一 `eval.isEnabled()` 门控，成功会设置本次会话排行榜失效；不是通用 Lua 求值器。

## 21 个 v0.6 新增工具（schema / 世界 / 菜单 / 枚举 / 声音 / Lua）

- nd_list_entity_types | query, component, offset, limit → total/returned/entities；1074 个原型。
- nd_get_entity_schema | type_name, component, include_fields → 组件列表：field name/type/default/mutability。
- nd_list_components | query → total/components{name, field_count, marker}。
- nd_get_component_schema | component → field_count/fields。
- nd_list_tiles | query, offset, limit；tile_id 最大 563。
- nd_get_tile_schema | tile_id → 完整 info。
- nd_get_segments | 无参数 → segments[] 与 level_bounds。
- nd_list_enums | query, include_values, offset, limit → 235 个枚举，动态来自 ScriptLoader.loadedScripts。
- nd_get_enum | name 可用全名或唯一后缀如 Action.Special → pretty/data/key/value。
- nd_list_custom_actions | include_builtin → 18个值，built_in_max14；包含 PING_NEARBY=15 与 mod 注册的16..25。
- nd_list_soundtracks | 20 个角色；artists 1..14；active_artist_id/default_artist_id；artist_id 0/null 清除覆盖。
- nd_set_character_soundtrack | character, artist_id；成功返回 changed/previous_artist_id。
- nd_get_attack_flags | flags + flag_group（SPELL=13 等），读取实时枚举以包含 mod 注册值。
- nd_get_descent_types | 实时 Descent.Type 值。
- nd_query_entities | 当前 87 个实体（暂停时）；返回 id/type_name/x/y/hp/max_hp 等。
- nd_get_entity | id 必填；默认只列组件名（274 个，~0.25s）；component 指定组件时返回字段；include_fields:true 全读（可极慢）。
- nd_get_tile_at | x,y → in_bounds/tile_id/name/solid/info。
- nd_get_errors | has_*、error_mods、error_lines、execution_errors、load_errors 等；不清空错误。
- nd_get_event_handlers | event 或 query/offset/limit；例如 tick 有82个 handler，turn 有124个。
- nd_menu_action | action=select/activate/left/right/special/back；select 用 id 或 index 二选一。选择条目并调用其真实 action 回调；⚠ destructive 非幂等。
- nd_run_lua | code(≤64000), args(作为 ... varargs), max_steps(1000..50000000，默认2e6)；返回 results[{type,value}]、stage/error/budget_exceeded/elapsed_ms。⚠ 沙箱逃逸：能读写客户端文件。

### 字段与错误边界

- 非法参数返回 MCP `invalid_arguments`，不发 mailbox 请求；运行时用 `{code,message}` 错误并保留下一操作的输入空间。
- 结构查询不保证每个平台字段都存在；不存在的 getter 会被省略而不是假装成功。
- `nd_set_character_soundtrack` 是唯一会改持久设置的新工具：改完要读 `nd_list_soundtracks` 并恢复原值。
- `nd_menu_action` 不是“任意 UI 点击器”，只对当前菜单的实际条目执行 select/activate/back 等并复用真实 action 回调。
- `nd_run_lua` 是 ⚠ 内部 API：通过 `core.StandardLibrary.loadstring` 动态执行；它不是安全沙箱。它会用 `debug.sethook` 限步数，调用参数用 Lua varargs `...`。

## 实机证据边界

v0.6 的 21 个新工具都在本地单人游戏里至少调用过一次；最后重载后，`nd_get_entity` 默认简化响应从超时 >15s 降到 ~0.25s（仍须先指定 `component` 读取字段），`nd_run_lua` 验证了标准库、varargs、多返回、预算中止与语法错误，`nd_act {action_id:11}` 在节拍窗口生成了 BombLit 并消耗 Bomb。profiler-active、active-replay、异常平台数据仍是源码/单元测试范围。

见 [Agent 操作手册](agent-playbook.zh-CN.md) 与 [Mailbox 协议](mailbox-protocol.zh-CN.md)。
