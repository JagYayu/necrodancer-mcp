# NecroMCP 工具参考（中文）

这是当前 **81 个 `nd_*` 工具**的唯一中文工具参考。完整参数表、每个参数的逐字英文说明与注解由当前 `necrodancer_mcp` 注册表生成，见 [English tool reference](tool-reference.md)；本文给出完整分类、中文用途和 v0.6/v0.7 方法的要点。发布历史只放在 [CHANGELOGS.zh-CN.md](../CHANGELOGS.zh-CN.md)。

范围：本地单人；已测 Windows + game v4.2.1-b5713 / Synchrony 4.2.1。`readOnlyHint` 不等于“无副作用”的许可保证；⚠ 工具要特别小心。 完整工具面需要 [README](../README.zh-CN.md) 的“运行权限”中列出的 15 个特权模块；全部实机证据采集时使用通配符白名单，不是默认配置。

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


## 7 个 v0.7 新工具（场景命令 / 重载 / 事件追踪）

- `nd_scenario_spawn` | entity_type, dx, dy, attributes → 调用内置 DebugCommands.spawn；需 DebugEval 门控与单人局，使用后本会话排行榜失效。改用 query_entities / get_entity 验证。
- `nd_scenario_goto_level` | level_number(1–999) → 内置 DebugCommands.level；实机 1→2→1 成功（turn 归零）。
- `nd_scenario_select_character` | character 实体类型名 → 内置 DebugCommands.char。只改大厅的下一局选择，不会把当前 run 的角色变成另一个人；用 nd_get_character_select 确认。
- `nd_scenario_set_time_scale` | factor 0.05–20 → 内置 DebugCommands.timeScale；写 room TEMPO_MULTIPLIER。用 nd_get_time_scale 读回，1 恢复。
- `nd_reload_mod` | name → 重载已挂载的未打包 Mod（modLoader.loadMods 路径）；在 run 中必须先暂停。不是事务：返回 before/after/loader_errors；之后调用 nd_get_mod_load_report 确认仍挂载。若 nd_trace_events 激活，先 stop。实机执行 NECROMCP 自卸载→重挂成功。
- `nd_get_mod_load_report` | name → mounted/enabled/version/namespace/priority/package/path/loaded_script_count、load_errors、pending_changes、valid_version_loaded 等；只读。
- `nd_trace_events` | action=start/read/stop/clear。start 可给 events（最多64个名字）和 max_events（1–1000，默认200，保留最新环形缓冲）；read 可用 since_seq、limit；stop 恢复 selector.__index.fire。返回 seq/retained/dropped 和每条 seq/event/args/duration_ms。

另：`nd_list_enums` / `nd_get_enum` 的枚举记录增加 `accepted_names` 和 `preview_values`（前5项，include_values 时全量）；`nd_get_event_handlers` 的 handler 行新增 `mod`，可按 mod 过滤。

## 2 个 v1.1.0 动画/图层契约诊断工具（只读）

- `nd_get_animation_contract` — entity_type 必填，include_clips 默认 true。从实时合并 ECS 原型读取 sprite、spriteSheet 与动画的 1-based frameX/frameY 最大值，比较 `gfx.getImageSize(texture)` 算出的可用列/行；返回 validation_status(pass/fail/unknown/not_applicable)、violations、required_width/height、sources、clips。它是保守的静态原型扫描，不证明时序、方向行或渲染效果。
- `nd_validate_sprite_atlas` — entity_type 或 query 二选一；query 按实体类型名子串匹配 sprite-bearing 类型，limit 1–100 默认20。返回 valid_count、invalid_count、all_valid 和逐类型结果（同上但不含 clips）；unknown 不算通过。
- 实机 Skeleton：tellAnimation 的 frames 5–8 → max_frame_x 8、required_width 192，384×56 贴图通过（16×2 可用）；27 个 Skeleton 家族里 26 pass、1 个保守候选失败 Skeleton4（192×50 只够 8×2，扫描认为要 12×2 / 288×50，是否可达的正常动画未确认，不能直接说成原版 bug）。初版把 `_ids/_defaults` 元数据当帧号（虚高138），修成按 schema 字段读取并跳过下划线键后实测。
- 另外 `nd_get_errors` 现在以 has_error 为准：只有 has_error=true 才把 error_lines/execution_errors 当作当前错误；旧残留放 stale_error_lines / stale_execution_errors / stale_error_mods 与 error_lines_stale 标志。

## 实机证据边界

v0.6 的 21 个新工具都在本地单人游戏里至少调用过一次；最后重载后，`nd_get_entity` 默认简化响应从超时 >15s 降到 ~0.25s（仍须先指定 `component` 读取字段），`nd_run_lua` 验证了标准库、varargs、多返回、预算中止与语法错误，`nd_act {action_id:11}` 在节拍窗口生成了 BombLit 并消耗 Bomb。
v0.8 两个动画诊断工具已实机调用成功并修复了字段范围误扫；v0.7 的新增能力在暂停的本地单人局中实测：枚举 accepted_names/preview_values、事件过滤、timeScale 1→2→1、spawn Bat 87→88、goto level 2→1、select_character 仅改大厅选择、trace 的 start/read/since_seq/limit/clear/stop（20 条环形缓冲、dropped 增长、stop 后 seq 不变、恢复1个 wrapper）以及 nd_reload_mod 自卸载→重挂成功。事件名省略=全部事件及活跃 profiler/replay 等分支仍是源码/单元测试范围。v0.8 的接口是静态元数据检查；动画渲染、时序仍须实际观察。

见 [Agent 操作手册](agent-playbook.zh-CN.md) 与 [Mailbox 协议](mailbox-protocol.zh-CN.md)。
