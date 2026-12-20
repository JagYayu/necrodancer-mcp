## v1.3.0 — 2026-12-21

### 新增

- **命名 MCP 工具配置档。** CLI 默认的 `standard` 配置档在 `tools/list` 中恰好列出全部 84 个 `nd_*` 定义中的 50 个；`minimal` 暴露 23 个必备工具；`full` 是全部 84 个的显式选择。用 `--profile minimal|standard|full` 或 `NECRODANCER_MCP_PROFILE` 选择；`--list-profiles` 打印数量。不在当前配置档内的工具会被 `tools/call` 拒绝并提示 `--profile full`。配置档定义在 `necrodancer_mcp/profiles.py`。
- 恢复 stdio CLI 入口（`build_parser` / `main` 自 v0.6.0 起缺失）：`python -m necrodancer_mcp --help` 和 console script 恢复可用。本版本同时发布此前待发布的全部 v1.2.0 快照/场景/outcome 改动。

### 变更

- 测试 118 → 123（新增配置档、过滤、隐藏调用和 CLI 测试）；工具注册表仍为 84 个（63 个 readOnlyHint）；70 行 main.lua + 20 个惰性模块（21 个 Lua 文件）。
- README、Agent 操作手册与唯一工具参考写明默认 50 工具及 minimal/full 选择。

## v1.2.0 — 2026-12-21

### 新增

- **`nd_get_snapshot`**（只读，schema 版本 `necromcp.snapshot.v1`）：分段、分页的整局快照，可选 `run`、`player`、`actors`、`tiles`、`vision`；actor/tile 各自 offset/limit（上限 500/1200），可按类型名子串筛选 actor，并请求 ECS 组件。它刻意读取整张关卡（不受视野限制），与局部有界的 `nd_get_view` 不同。
- **`nd_scenario_apply`**（⚠ 会改状态）：先校验后应用的 1–128 条内存场景操作：`clear_ai`、`delete_entity`、`spawn_entity`、`set_actor`、`set_component`、`set_tile`；`dry_run:true` 只校验。校验失败不改状态；应用期间运行时错误会报告部分执行数，不承诺回滚。
- **`nd_scenario_reset_run`**：用游戏自己的重开路径和当前 run 选项安排新一局（不覆盖种子/角色）；返回 `restart_scheduled`，需要轮询。
- **`nd_step`** 除方向外还接受 `action` 记号或 `action_id`，并可带一份简短 `outcome`：前后状态、计划/观测回合 id、节拍计数、dx/dy/HP 增量及 position_changed/hp_changed。它只是前后观测，不暴露游戏内部的 Action.Result 枚举。
- **15 个具名 action 记号**：八个方向、wait、bomb、item_1、item_2、spell_1、spell_2、throw。`nd_act` 与 `nd_step` 也接受 Direction/Special 枚举里经过校验的数字 `action_id`（先用 `nd_list_enums`/`nd_list_custom_actions` 查）。
- **`nd_run_lua` 输出边界**（`max_output_chars`，默认 20000，范围 256–2000000）和如实标记的 `output_truncated`/`output_chars`/`output_chars_returned`/`output_clipped_strings`，chunk 环境新增 `get_module(name)` 与 `json_encode(value)`。
- 实机 2026-12-21（Bard，AllZones 第 1 层，种子 1495066460）：105 actor/1760 tile 快照分页、场景生成/删除与一次校验失败原子性、reset_run → turn 2、right/wait/action_id 的 step outcome、输出截断、get_module/json_encode。

### 变更

- **84 个 `nd_*` 工具（63 个 readOnlyHint）、118 个测试、70 行 main.lua + 20 个惰性模块（21 个 Lua 文件）。** v1.2 新增内容在发布前仍仅在本地。
- outcome 只是前后观测；wait_until、脚本 handler 清理、mailbox 队列、快照恢复和更完整的 action 结果契约仍暂缓。

## v1.1.0 — 2026-12-20

### 新增

- 两个只读诊断：`nd_get_animation_contract`（从实时合并 ECS 原型读取 entity 的 sprite/frame 契约、字段限定扫描的 1-based frameX/frameY 最大值、所需行列，并用 `gfx.getImageSize` 验证）与 `nd_validate_sprite_atlas`（entity_type 或名称子串查询，逐类型 pass/fail/unknown）。针对反馈中动画图集过小的漏检。
- 配套 Skill 发布流程（`references/release.md`、`scripts/release_check.py`）：R0 冻结、R1 显式 72×72 RGBA 图标 / 320×160 RGB banner、R2 AIGC 元数据与精确警告前缀、R3 README 分层、R4 证据矩阵、R5 原生 mod.io 上传/回执门槛。

### 变更

- `nd_get_errors` 以 `has_error` 为准：旧残留只放在 `stale_error_lines`、`stale_error_line_count`、`stale_execution_errors`、`stale_execution_error_count`、`stale_error_mods`，以及 `error_lines_stale` 和 `error_snapshot_source`；has_error 为 false 时当前数组为空。
- 81 个 `nd_*` 工具（62 个 readOnlyHint）、113 个测试、67 行 main.lua + 19 个惰性模块（20 个 Lua 文件）。文档继续只保留中英各一份当前工具参考。
- 实机 2026-12-20：字段限定扫描修复后 Skeleton 契约通过（首次实测误把 `_ids`/`_defaults` 元数据算成帧号，得到假最大值 138）；`validate_sprite_atlas` 查询 Skeleton 限 100 = 27 类型、26 通过、1 个候选 Skeleton4（未判定是否可达，不能说是确认的原版 bug）；Bat 契约经真实 MCP 调用通过。契约是静态元数据，时序/渲染尚未验证。

## v1.0.1 — 2026-12-19

### 新增

- `necrodancer-mcp-uninstall`（也等于 `python -m necrodancer_mcp.uninstall`）：默认预览，`--yes` 才删除；仅清理校验通过的 `%LOCALAPPDATA%\NecroDancer\mods\NecroMCP` 和 mailbox `%LOCALAPPDATA%\NecroDancer\NecroMCP`。识别 mod.json 的 namespace/name `NecroMCP` 与 `scripts/main.lua`，mailbox 只允许 request.json、response.json、response.json.tmp；发现其他条目就两侧都不删，除非明确 `--force`。支持 `--keep-mod`、`--keep-mailbox`、`--json`、`--mods-root`、`--mailbox-dir`。不会改游戏配置、存档、Steam 文件、其他 Mod、Python 包或 MCP host 配置。
- 中英 README 的卸载章节（先停用并退出游戏、移除 host 条目、预览后再删、持久安装时卸 Python 包）和 5 个卸载测试（测试总数 104 → 109）。

### 变更

- 元数据和 smoke client 报告 1.0.1。工具面不变：79 个 `nd_*` 工具、66 行 main.lua + 18 个惰性模块、一次 event.tick 注册。修正了 README 测试数和残留的 59 行 main.lua 说法。

## v1.0.0 — 2026-12-19

### 更正

- **运行权限审计。** 4.2.1 的默认 `wos.game.mods.scriptWhitelist` 允许 `necro.*` 与少数 `system.*`，`scriptBlacklist` 则含 `necro.mod.*`。NecroMCP 还直接 require 了 15 个不在白名单里的模块：`core.ScriptLoader`、`core.StandardLibrary`、`necro.mod.AssetMod`、`necro.mod.ModApproval`、`necro.mod.ModDependency`、`necro.mod.Mods`、`system.debug.DebugUtilities`、`system.debug.Errors`、`system.debug.Evaluator`、`system.debug.Performance`、`system.debug.Profiler`、`system.file.Storage`、`system.game.Session`、`system.game.Window`、`system.mod.ModLoader`。黑名单优先（`ModScriptProvider.lua:68-93`），所以用精确白名单时还必须删掉 `necro.mod.*`。此前全部实机证据都是用 64 位游戏配置的 `scriptWhitelist:["*"]` / `scriptBlacklist:[]` 采集的；默认配置未获证明，现在明确标出。本仓库从不改你的配置。
- `getfenv` 不是普通 mod 全局函数；reload/错误读取用的是 `require("core.StandardLibrary")` 返回的 `std.getfenv` 字段。该模块同样受白名单约束（`StandardLibrary.lua:31`、`ScriptLoader.lua:60-72,306-310`）。实现行为无需更改。
- README（中英）、两份 agent playbook、中英工具参考的范围说明、Skill 的 NecroMCP 参考/Lua 主题/故障排查表均已加入此次审计。**本版本未改工具定义或 Lua 代码。**

### 变更

- 版本元数据与 smoke client 报告 1.0.0。仍是 79 个 `nd_*` 工具、104 个测试、66 行 main.lua + 18 个惰性模块、一次 event.tick 注册。

# NecroMCP 版本变更

所有版本历史集中在这里，最新版本在前。根 README 只描述当前能力，不放版本徽章或版本固定的安装串。

## v0.7.0 — 2026-12-19

### 新增

- **7 个场景、重载与事件追踪工具**（共 79 个 nd_*）。四个场景助手调用内置 DebugCommands：nd_scenario_spawn、nd_scenario_goto_level、nd_scenario_select_character（只改大厅下一局选择）、nd_scenario_set_time_scale。nd_reload_mod 通过 ModLoader.loadMods 重载已挂载的未打包 Mod；nd_get_mod_load_report 读取挂载/启用/版本/脚本计数/加载错误；nd_trace_events 用 start/read/clear/stop 包装 selector fire，保留有界环形缓冲（max_events 1–1000，默认 200），带 seq/args/duration_ms 和 dropped 计数。
- 枚举记录新增 accepted_names 与 preview_values（前 5 个；include_values=true 时为全量）。事件处理器行新增 mod 字段，nd_get_event_handlers 可按 mod 过滤。
- 唯一工具参考覆盖全部 79 个工具，包括新增场景/重载/追踪组及实机证据边界。

### 实机修正

- nd_reload_mod 最初报 "could not locate ModLoader reloadPending table"：reloadPending 是文件作用域全局量，isExactModLoaded 使用它，并非 loadMods 的 upvalue。修复后用 std.getfenv(modLoader.loadMods).reloadPending 查找并调用 ModLoader.loadMods；NecroMCP 自热重载实机成功，下一份报告显示 mounted 0.7.0 且无加载错误。
- nd_trace_events 起初把 action 字段也传给动作参数校验。现在 handler 先剔除 action。实机：tick 追踪保留 20 条、dropped 增长，read(since_seq)/limit 正常，clear 重置 seq，stop 恢复 1 个 wrapper 且 seq 不再增长；未知事件名被拒绝。
- 修正 nd_scenario_select_character 描述：DebugCommands.char 改的是大厅的下一局选择，而不是当前 run 的 Cadence 实体。
- 实机还验证了 Action.Special 的 accepted_names/preview_values（18 个值）、事件 handler 的 mod 过滤、timeScale 1→2→1、spawn Bat（实体 87→88）和 goto level 2→1。

### 变更

- 104 个标准库单元测试；main.lua 66 行 + 18 个惰性模块（19 个 Lua 文件），仍只有一次 event.tick 注册。
- 新增 7 个 v0.7 工具的契约测试；枚举与事件处理器过滤均为增量，没有移除旧工具。

### 边界

- 仅本地单人。场景助手共享 DebugCommand 门控并使本会话排行榜失效；nd_reload_mod 不是事务，run 中要求暂停状态。省略 events（全部事件）的追踪、激活的 profiler/replay 及罕见错误分支仍只有源码/单元证据。

## v0.6.0 — 2026-12-19

### 新增

- **21 个 schema/世界/菜单/原声带/Lua 工具**（共 72 个 nd_*；新增中 18 个只读、3 个变更状态）：nd_list_entity_types、nd_get_entity_schema、nd_list_components、nd_get_component_schema、nd_list_tiles、nd_get_tile_schema、nd_get_segments、nd_list_enums、nd_get_enum、nd_list_custom_actions、nd_list_soundtracks、nd_set_character_soundtrack、nd_get_attack_flags、nd_get_descent_types、nd_query_entities、nd_get_entity、nd_get_tile_at、nd_get_errors、nd_get_event_handlers、nd_menu_action、nd_run_lua。
- **动态 action id。** nd_act 新增整数 action_id（按 Action.Special.valueList 校验），与 11 个具名 token / 旧 direction 别名并存；配合 nd_list_custom_actions。
- **唯一当前工具参考。** docs/tool-reference.md 与 docs/tool-reference.zh-CN.md 取代 v0.3/v0.4/v0.5 工具族旧文档。
- **仓库清理。** deliverable/NecroMCP 改名为 mods/NecroMCP；贡献说明移入独立 CONTRIBUTING.md（仅接受 issue，不接受 PR）；公开仓库删除维护者研究资料；根 README 不再固定项目版本。
- **警告。** ⚠ nd_run_lua 用 core.StandardLibrary.loadstring 与 debug 指令预算，是沙箱逃逸，可读写客户端文件；⚠ nd_menu_action 调用真实菜单回调；nd_set_character_soundtrack 可恢复（0/null 清除覆盖）。

### 实机修正

- run_lua 提供正确环境：std 表、通过 __index 访问标准库字段、缓存优先的 require。args 通过 Lua varargs (...) 传入，没有 args 全局。
- package.loaded 枚举发现为 0；改为读取 ScriptLoader.loadAll 的 loadedScripts[].exports 并回退 package.loaded：235 个枚举，可用唯一后缀（Action.Special）。
- 全组件 get_entity 曾耗时超过 15 秒（274 个组件）。现在默认只返回组件名；指定 component 返回字段；include_fields:true 才选择慢速全量。最终重载后默认约 0.25 秒。
- 至少各实机调用过一次：get_entity_schema/get_component_schema/get_tile_schema/get_segments/query_entities/get_tile_at/event handlers/errors/run_lua/menu_action/soundtrack/set + action_id。

### 变更

- 99 个标准库单元测试；Lua 方面 main.lua 为 59 行 + 15 个惰性模块。
- v0.6 实机：nd_act action_id:11 生成 BombLit 并消耗 Bomb；Cadence 原声带 1→7→1；run_lua 多返回值、varargs、预算中止与加载错误均验证。

### 边界

- profiler 激活记录、active replay 分支、罕见可用性路径仍只有源码/单元证据。仅本地单人；不承诺多人/回放安全。

## v0.5.0 — 2026-12-19

### 新增

- **可见视图参数。** `nd_get_view` 可带可选 `radius`（整数 1–8，默认 4）和 `include`（`tiles`、`entities`、`resources` 的非空无重复子集）。校验与探索账本仍使用完整快照，只在返回时裁剪。代理只需要实体或地块数据时可大幅减小大读包。
- **`nd_act` 的普通动作 token。** `action` 接受 `up`、`down`、`left`、`right`、`wait`、`bomb`、`item_1`、`item_2`、`spell_1`、`spell_2` 或 `throw`，对应方向与 `Action.Special` 项，仍经 `gameInput.add` 发送。旧的 `direction` 字段保留为四方向别名。
- **带门控的 DebugCommand 工具。** `nd_list_debug_commands` 列出内置 `necro.debug.DebugCommands.commands` 注册表（命令名以及可用的安全参数提示）。`nd_run_debug_command` 先检查与游戏内 Lua 控制台相同的 `DebugEval.isEnabled()` 门控，再用 `name` 与可选 `args` 数组（0–16 个值）调用一个命令。它和游戏内控制台一样设置本次会话的 `debugConsole.used` 排行榜失效标志，并只返回有界的标量结果预览。它不是通用 Lua 求值器。
- 中英双语 `docs/tool-reference.md` 与 `docs/tool-reference.zh-CN.md` 说明当前变化、门控、结果与安全边界。

### 变更

- MCP 工具面共 **51 个**：13 个核心、27 个 API 家族、9 个只读诊断和 2 个 DebugCommand 工具。全部保留 `nd_` 前缀。
- 新增无副作用模块 `mods/NecroMCP/scripts/necromcp/v05_debug.lua`；`main.lua` 是 42 行启动胶水，仍然只有一次 `event.tick` 注册。`readers.lua`、`actions.lua`、`requests.lua` 和 `server.py` 处理新视图与动作契约。
- 单元测试从 87 个增加到 91 个（新增 `tests/test_phase25_v05_contract.py`，并更新动作/视图预期）。

### 修复

- 实机验证时，`nd_list_debug_commands` 初始返回 0 个命令：`DebugCommands.commands` 是代理表，内置命令只在 `__index` 后，`pairs` 看不到。处理函数现在把代理表上能枚举的表项与 v4.2.1-b5713 快照固定的 48 个内置命令名合并；实机返回 command_count 48。这是 v0.5.0 唯一一轮实机修复；91 个测试通过。

### 移除

- **移除 `nd_use_bomb`。** 改用 `nd_act` 加 `{"action":"bomb"}`。旧的 bomb 邮箱/控制辅助函数只剩内部未使用的死代码，不再对外宣告。

## v0.4.0 — 2026-12-19

- 新增九个只读诊断：`nd_get_debug_state`、`nd_get_performance`、`nd_get_profiler`、`nd_get_state_control`、`nd_get_window_state`、`nd_get_input_state`、`nd_get_sync_state`、`nd_get_replay_state`、`nd_read_log_tail`。它们只读 getter，从不打开控制台、改 profiler 状态、注入输入、请求回滚/重同步或加载回放。
- 两轮实机测试→修复：修正 `render_performance` 的键值配对、补上派生的 `any_key_pressed` 字段、修正 `read_log_tail` 的 `returned` 字段与末尾换行计数。
- 工具 50 个；87 个单元测试。双语文档重写和 SVG。

## v0.3.0 — 2026-12-19

- 新增 27 个 API 家族工具：音乐/节拍/时间缩放、自动存档/过场/角色选择、聊天/黑名单、会话/玩家/实例/本地合作、排行榜/个人统计/回放/地牢/连胜、本地化/菜单、Mod/DLC/关卡数据与对局总结。两个有护栏的控制（`nd_skip_cutscene`、`nd_set_local_coop_count`），其余只读。
- `main.lua` 拆为小型启动文件与无副作用 Lua 工厂模块；工具统一 `nd_*` 前缀；仓库更名为 `necrodancer-mcp`；双语文档扩展。
- 工具 41 个；83 个单元测试。多数 API 家族工具仍只有源码审阅与单元/合成 fixture 测试证据。

## v0.2.0 — 2026-12-18

- 首个公开的本地单人桥接：`nd_*` 的状态/视图、暂停/恢复/步进、有界 `run_steps`、确定性 `plan_path`/`move_to`、背包、白名单设置、已知地图和具名炸弹动作；68 个单元测试。首个公开 GitHub release。
