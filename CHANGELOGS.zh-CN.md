# NecroMCP 版本变更

所有版本历史集中在这里，最新版本在前。根 README 只描述当前能力，不放版本徽章或版本固定的安装串。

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
