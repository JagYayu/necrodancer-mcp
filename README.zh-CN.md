<div align="center">

<img src="docs/assets/necromcp-banner.svg" alt="NecroMCP — Crypt of the NecroDancer 本地单人桥" width="100%" />

[![游戏快照](https://img.shields.io/badge/game-v4.2.1--b5713-8b5cf6.svg)](#兼容性与验证) [![传输](https://img.shields.io/badge/MCP-stdio-2d79c7.svg)](#工作原理) [![测试](https://img.shields.io/badge/tests-123%20passing-22c55e.svg)](#开发) [![范围](https://img.shields.io/badge/scope-local%20single--player%20only-d97706.svg)](#安全模型) [![许可证](https://img.shields.io/badge/license-WTFPL-16a34a.svg)](LICENSE)

[English](README.md) · **简体中文** · [Agent 操作手册](docs/agent-playbook.zh-CN.md) · [工具参考](docs/tool-reference.zh-CN.md) · [Mailbox 协议](docs/mailbox-protocol.zh-CN.md) · [文档索引](docs/README.md) · [版本变更](CHANGELOGS.zh-CN.md)

</div>

---

NecroMCP 是一个小型游戏内 Mod 加本地 stdio [Model Context Protocol](https://modelcontextprotocol.io/) 服务器，面向 **Crypt of the NecroDancer + Synchrony**。AI 可以查看本地单人局的受限可见视图，通过游戏自己的输入管线发送普通输入，并使用不依赖截图的诊断、schema 与实体查询、菜单动作、枚举、原声带和动态 Lua 来调试 Mod。服务器实现 **84 个 nd_* 工具**：13 个核心工具、27 个 API 家族工具、9 个只读诊断、2 个带门控的 DebugCommand 工具，以及 21 个 schema/世界/菜单/原声带/Lua 工具、7 个场景/重载/事件追踪工具、2 个动画契约诊断工具与 3 个快照/场景/步进结果工具。CLI 默认配置档 `standard` 在 `tools/list` 中列出 **50** 个；`minimal` 显示 23 个，`full` 显示全部 84 个。唯一维护中的工具参考是 [docs/tool-reference.zh-CN.md](docs/tool-reference.zh-CN.md)。版本变更只记录在 [CHANGELOGS.zh-CN.md](CHANGELOGS.zh-CN.md)。

> **范围：** 仅本地单人。已在 Windows、游戏 v4.2.1-b5713 与 Synchrony 4.2.1 上测试。它不是通用 modding API，不承诺多人游戏或回放安全。

## 能做什么、不声称什么

| 提供 | 不声称 |
|---|---|
| 受限可见视图，格点分类为 floor、wall_or_obstacle、hazard、item、unknown、out_of_bounds；支持 radius 1–8 与 include=tiles/entities/resources | 读取隐藏地图内存或揭开未探索区域 |
| nd_get_state、背包、设置、有界的内存已知地图 | 直接赋值实时位置、HP、世界或回合字段 |
| 暂停安全 nd_step / nd_run_steps，以及 nd_plan_path → nd_move_to（最多 8 个可见地板步） | 战斗安全或自动重新规划 |
| 通过 gameInput.add 的普通动作：nd_act 接受 15 个具名 token（八方向，加 wait、bomb、item_1、item_2、spell_1、spell_2 与 throw）或按 Action.Direction / Action.Special 校验的整数 action_id | 发送任意按键/点击或未校验的 action id |
| DebugCommand 列表与带门控的执行，使用和游戏内控制台相同的 eval.isEnabled() 门控 | 在控制台禁用时运行 debug 命令 |
| 只读的 schema/世界/地块/区段/枚举/flag/descent 查询，实时错误与事件处理器数据 | 直接修改这些数据结构 |
| 通过当前菜单条目真实回调执行 select/activate/left/right/special/back | 通用屏幕点击器或保证存在的 start-run 工具 |
| 可恢复的单角色原声带覆盖，以及带指令预算的 varargs Lua 执行器 | 替你更新全部客户端文件，或把 run_lua 说成安全沙箱 |
| 场景命令（spawn、跳层、选角色、时间缩放）、未打包 Mod 自热重载、加载报告与有界事件追踪 | 绕过控制台门控、事务性回滚或永久的事件历史 |

核心原则不变：观察只读；普通移动与行动仍经 gameInput.add。几个刻意开放的强接口会明确标注：nd_menu_action、nd_set_character_soundtrack、nd_run_debug_command、⚠ nd_run_lua、场景命令（含 nd_scenario_apply 与 nd_scenario_reset_run）和 nd_reload_mod。返回 accepted/paused 只是确认接收，必须重读状态才知道结果。

v1.2 新增只读 nd_get_snapshot（schema_version necromcp.snapshot.v1；include=run/player/actors/tiles/vision；actor_query；actor_components；offset/limit），返回有界的完整对局快照。nd_step 接受 direction、action 或 action_id，并返回 outcome 状态差值。nd_scenario_apply 在修改前校验全部 1–128 个 operation（dry_run=true 只校验；运行期错误可能留下部分修改，不承诺回滚）；nd_scenario_reset_run 用当前选项调度 GameSession.restart(0)。字段与边界以工具参考为准。

## 工作原理

1. **Python MCP 服务器**：necrodancer_mcp/server.py 通过 stdio 的逐行 JSON-RPC 提供 84 个 nd_* 工具。任何 mailbox 请求前先校验参数；planning.py 在本地执行确定性的 BFS。同步单请求：每个 mailbox 只开一个服务器。
2. **文件 mailbox**：%LOCALAPPDATA%\NecroDancer\NecroMCP，使用 Storage.new("NecroMCP", Storage.Location.USER_DATA_TRANSIENT, false)。request.json 与 response.json 以原子重命名发布。它是协议通道，不是游戏日志。
3. **游戏内 Lua Mod**：mods/NecroMCP/scripts/main.lua 是 70 行启动胶水，下面有 20 个惰性工厂模块（necromcp/）。只有 main 注册唯一一次 event.tick 的 mailbox 轮询；没有给模块加额外计时器。

## 快速开始

**环境要求：** Windows；游戏 v4.2.1-b5713 + Synchrony 4.2.1；Python 3.11+ 和 uv（或 pip）；已启用的 NecroMCP Mod；并明确将 NecroMCP 依赖的特权模块加入白名单（mailbox 需要 system.file.Storage；完整工具面还需要 core.StandardLibrary 等，见下方“运行权限”）。

1. **安装 Mod。** 把 mods/NecroMCP 复制到 %LOCALAPPDATA%\NecroDancer\mods\NecroMCP，在游戏 **自定义 → 模组** 启用 NecroMCP。若还启用了旧 NecroStorageProbe，请先停用。
2. **允许这些特权模块。** 编辑 `Necrodancer64/config.json` → `wos.game.mods`，见下方“运行权限”。默认白名单不够，而且其中的 `necro.mod.*` 黑名单会否决四个必需模块；本机实测用的是 `scriptWhitelist:["*"]`、`scriptBlacklist:[]`。本仓库不会改你的配置。
3. **运行服务器。** 一个 MCP host 只启动一个：无持久安装用 uvx --from git+https://github.com/JagYayu/necrodancer-mcp.git necrodancer-mcp；或 pip install git+https://github.com/JagYayu/necrodancer-mcp.git 后 command 为 necrodancer-mcp。通用配置：{"mcpServers":{"necrodancer-mcp":{"command":"uvx","args":["--from","git+https://github.com/JagYayu/necrodancer-mcp.git","necrodancer-mcp"]}}。诊断输出走 stderr；不要让两个服务器共用同一个 mailbox。
4. **手动开一局，再暂停。** 单人大厅默认出生后，测试路径是 下、下、左，然后在全区域楼梯上等约 1.5 秒；轮询 nd_get_state 直到 in_run 为 true 后立刻 nd_pause。可以用 nd_menu_action 操作当前菜单的真实条目（例如暂停 → 自定义 → 模组）；目前仍然没有专门 start-run 工具，开始一局要走到大厅楼梯。
5. **遵循安全循环。**
   1. 读 nd_get_view（默认半径 4；+x 向右，+y 向下）。unknown 不是已揭晓地图。
   2. 用 nd_plan_path 选一个可见地板目标；不发送任何输入。
   3. 用 nd_move_to：新视图 → BFS → 最多 8 步 → 一次 run_steps；reached 来自实际最终位置，绝不自动重新规划。
   4. 或用 nd_step（direction、action 或 action_id） / nd_run_steps（1–16 个方向/wait token，含斜向）：解除暂停 → 等合法节拍窗口 → 一次普通输入 → 观察 → 再暂停。nd_step 额外返回 outcome 状态差值（前后 state、scheduled/observed turn、前后 beat、hp/x/y delta）。
   5. 用 nd_get_inventory 检查；nd_get_known_map 只是由 get_view 喂入的非权威内存账本。nd_act 接受动作 token 或来自 nd_list_custom_actions 的 action_id；它不是暂停安全路径。
   6. 用 nd_get_settings / nd_set_setting 读写白名单设置：music_volume、sound_volume（0–1，步长 0.05）、vsync（布尔）可写；framerate_limit 只读。改完读回并恢复。
   7. **不靠截图调试。** nd_get_debug_state 看门控，nd_get_errors 看实时错误。控制台门控开启时，nd_list_debug_commands / nd_run_debug_command 可运行已注册 DebugCommand（如 spawn ["Slime",1,0]），并设置本次会话排行榜失效。要执行代码用 ⚠ nd_run_lua：它用 core.StandardLibrary.loadstring + debug 指令预算，是沙箱逃逸。不靠截图改变状态可用 nd_scenario_*（同一 DebugCommand 门控、排行榜失效），暂停时用 ⚠ nd_reload_mod；用 nd_trace_events 做有界事件观测；nd_list_enums/nd_get_enum 提供 accepted_names；nd_get_event_handlers 支持 mod 过滤。

超时后先重读状态，绝不自动重发。完整检查表与恢复表在 [Agent 操作手册](docs/agent-playbook.zh-CN.md)；所有 84 个工具的参数、默认值、警告在 [工具参考](docs/tool-reference.zh-CN.md)。

### 工具配置档 — 默认只列 50 个工具

服务器用命名配置档筛选模型能看到的工具定义。**CLI 默认使用 standard，恰好在 tools/list 中列出 50 个工具**，把上下文预算压在常见的 50 工具上限内，同时保留完整注册表。minimal 暴露 23 个必备工具，full 才暴露全部 84 个。

- 在服务器命令后追加 `--profile minimal`、`--profile standard` 或 `--profile full`；未给 `--profile` 时可设置 `NECRODANCER_MCP_PROFILE`。
- 运行 `necrodancer-mcp --list-profiles` 可打印每个配置档的当前工具数。
- 被当前配置档隐藏的工具会让 `tools/call` 返回拒绝。切换配置档并重启服务器后才会列出它。
- standard 包含核心状态/动作循环、快照/场景工具、schema/枚举查询、实时错误/日志诊断、动画诊断、重载与事件追踪；冷门的 API 家族工具、DebugCommand、menu_action、run_lua 与旧场景命令只在 full 中。
- 配置档只是上下文预算选择，不是安全边界。

## 卸载

1. **停用 Mod，退出游戏。** 在 **自定义 → 模组** 中关闭 NecroMCP，然后完全退出游戏。不要在运行中的对局仍加载它时直接删目录。
2. **移除 MCP host 里的服务器条目**（例如 DSH 的连接器设置），并停止启动它的 host 或独立服务器。
3. **先预览磁盘清理，再确认删除。** Python 包提供标准库卸载入口：
   - 已安装包：`necrodancer-mcp-uninstall`（等同于 `python -m necrodancer_mcp.uninstall`）
   - 临时 uvx：`uvx --from git+https://github.com/JagYayu/necrodancer-mcp.git necrodancer-mcp-uninstall`

   默认只预览。确认列出的目标后加 `--yes` 才删除。它只会移除它拥有的两个目录：`%LOCALAPPDATA%\NecroDancer\mods\NecroMCP`（检查 mod.json 的 namespace/name 为 `NecroMCP` 且有 `scripts/main.lua`）和 `%LOCALAPPDATA%\NecroDancer\NecroMCP`（mailbox；只允许 request.json、response.json、response.json.tmp）。目录里有多余文件就拒绝，不会删任何东西。`--keep-mod` / `--keep-mailbox` 可跳过一侧；只有检查过异常目录后才用 `--force`。`--json` 输出机器可读报告；可用 `--mods-root`、`--mailbox-dir` 或环境变量 `NECRODANCER_MODS` / `NECRODANCER_MAILBOX` 改路径。
4. **卸载 Python 包**（如果做过持久安装）：`pip uninstall necrodancer-mcp`；用 uv tool 安装的则 `uv tool uninstall necrodancer-mcp`。uvx 用的是临时环境，无需另卸。卸载器不会改 MCP host 配置、游戏配置、存档、Steam 文件或其他 Mod。

### 运行权限（先读，否则很多工具会不可用）

NecroMCP 是内部 API 桥，不是普通权限 mod。4.2.1 的 `dump/config.json` 中，`wos.game.mods.scriptWhitelist` 允许 `necro.*` 与少数 `system.*`，`scriptBlacklist` 包含 `necro.mod.*`。NecroMCP 还直接 require 了 **15 个不在该白名单里的模块**：

```text
core.ScriptLoader
core.StandardLibrary
necro.mod.AssetMod
necro.mod.ModApproval
necro.mod.ModDependency
necro.mod.Mods
system.debug.DebugUtilities
system.debug.Errors
system.debug.Evaluator
system.debug.Performance
system.debug.Profiler
system.file.Storage
system.game.Session
system.game.Window
system.mod.ModLoader
```

`scriptBlacklist` 优先于 `scriptWhitelist`（`ModScriptProvider.lua:68-93`）；用精确白名单时，还要把 `necro.mod.*` 从黑名单删掉。本机实测用的 `Necrodancer64/config.json` 是 `scriptWhitelist:["*"]`、`scriptBlacklist:[]` —— 所以全部实机通过，不能用它证明默认配置也通过。mod 不会改配置：请自行设置（白名单或通配符）并重启。只加 `system.file.Storage` 能启动 mailbox，但后续工具会 `api_unavailable`。

`getfenv` 不是普通 mod 的全局函数（`ScriptLoader.lua:60-72,306-310`）。reload/错误读取调用的是 `require("core.StandardLibrary")` 返回表中的 `std.getfenv`（`StandardLibrary.lua:31`），同样受这个白名单约束。

## 安全模型

- 普通观察只读。桥从不直接赋值位置、HP、敌人、世界或回合字段；移动和普通行动用 gameInput.add；设置仅限白名单。
- **先暂停再思考。** 暂停时的状态与视图稳定。只有暂停安全的 step/move 循环会解除暂停，并在观察后再次暂停。
- **强接口是明确例外。** nd_run_debug_command 有控制台门控并让本次会话排行榜失效；nd_menu_action 调用真实菜单条目回调，可能改变导航/状态；nd_set_character_soundtrack 会写持久偏好，记得恢复；⚠ nd_run_lua 可读改客户端文件，不是沙箱。
- **视图不是地图。** unknown 只表示未揭晓，并非安全；路径只是当前可见地板上的路线，不预测敌人或危险。
- **失败就关闭。** 非法目标、超过上限或参数不匹配会在任何 mailbox 请求前被拒；超时语义不明确，先重读状态。
- **白名单由你决定。** NecroMCP 需要 15 个特权模块（见“运行权限”），包括 system.file.Storage 与 core.StandardLibrary。本仓库不改你的 config.json。本机实测用了通配符白名单，不能据此认为默认配置也通过。

## 已知限制

- 仅本地单人；不承诺多人或回放安全；不直接赋值实时游戏状态。
- 没有专门 start-run 工具；已验证路径是走到大厅全区域楼梯。只测 Windows、游戏 v4.2.1-b5713、Synchrony 4.2.1。
- 27 个 API 家族工具经源码审阅、单元/合成 fixture 测试，不是全部实机调用；字段与懒加载平台数据可能不同。
- 9 个只读诊断都在暂停的本地对局实机调用过（两轮修复）。profiler 日志为空（性能记录关闭）；replay 只在未激活时观察过。
- 21 个新工具都实机至少调用一次；本轮实机发现并修复了 3 个缺陷：Lua runner 缺少标准库全局；ScriptLoader 不使用 package.loaded 导致枚举为 0；全组件 get_entity 超过 15 秒。最终重载后默认 nd_get_entity 约 0.25 秒；指定 component 读字段，include_fields:true 需要显式选择，因为很慢。
- 激活中的 profiler、激活的 replay 分支、罕见可用性路径、out_of_bounds/stopped:true/超过 8 步拒绝、profiler 修改操作仍只有源码/单元证据。
- 7 个 v0.7 新工具都在暂停的本地单人局中实机调用过。nd_scenario_select_character 只改大厅的下一局选择（当前角色不会变）。nd_reload_mod 不是事务，成功后请用 nd_get_mod_load_report 确认。nd_trace_events 有界且仅存内存，用完要 stop；省略 events 的全事件追踪仍只有源码/单元证据。
- 计划不是安全保证；get_view 只含已揭晓格，BFS 不考虑隐藏地图与未来敌人移动。
- 不声称 nd_menu_action 能处理所有菜单，也不声称 nd_run_lua 能 require 任意模块——部分未加载模块会报 metatableCache 错误，std 字段可用；参数以 Lua varargs ... 传入（没有全局 args）。指令预算用完就是失败。
- 不要对同一 mailbox 开两个服务器。

## 文档

| 文档 | 用途 |
|---|---|
| [Agent 操作手册](docs/agent-playbook.zh-CN.md) · [English](docs/agent-playbook.md) | 安全流程、护栏、恢复与交接 |
| [工具参考](docs/tool-reference.zh-CN.md) · [English](docs/tool-reference.md) | 84 个工具的完整唯一参考：参数、注解、警告 |
| [Mailbox 协议](docs/mailbox-protocol.zh-CN.md) · [English](docs/mailbox-protocol.md) | protocol v1 线协议与原始方法 |
| [文档索引](docs/README.md) | 文档之间的关系 |
| [版本变更](CHANGELOGS.zh-CN.md) · [English](CHANGELOGS.md) | 只记录发布历史 |
| [NecroDancer Modding Skill](https://github.com/JagYayu/necrodancer-modding-skill) | 源码为依据的 modding 知识与 bridge 用法笔记 |

## 开发

python -m unittest discover -s tests -v

- 123 个标准库单元测试覆盖协议、暂停安全步进、全部工具契约与 Lua 模块不变量。
- 事实来源：necrodancer_mcp/（服务器、mailbox、规划与工具注册表）、mods/NecroMCP/scripts/necromcp/（20 个 Lua 模块；main.lua 是 70 行启动胶水，只有一次 event.tick 注册）。
- scripts/smoke_client.py 是独立的 stdio 冒烟客户端。
- 贡献规则见 [CONTRIBUTING.md](CONTRIBUTING.md)：欢迎 issue；本仓库不接受 Pull Request。

## 兼容性与验证

| 范围 | 已验证 | 边界 |
|---|---|---|
| 核心桥、暂停安全步进、视图、设置、规划、背包、炸弹 | Windows 本地单人对局实机 | 单快照；未测多人/回放 |
| 协议错误与边界 | 123 个单元测试与源码审阅 | 部分分支只有源码/单元证据 |
| API 家族工具（27） | 源码、契约测试、合成 Lua fixture | 不是全部实机 |
| 只读诊断（9） | 九个都在暂停本地局实机调用；两轮修复 | profiler 空、replay 未激活，分支只有源码/单元证据 |
| v0.6 工具（21） | 每个都实机调用；最终重载修复直接缺陷 | 罕见可用性、激活的 profiler/replay 仍只有源码/单元证据 |
| 场景/重载/事件追踪工具（7） | 都在暂停的本地对局实机调用；重载与追踪修复后复测 | 省略 events 的全追踪、激活的 profiler/replay 仍只有源码/单元证据 |
| 开始一局 | 手动走到大厅楼梯；可用菜单动作 | 没有专用 start-run 工具 |
| 未列版本/角色/模式/语言 | 未认证 | 游戏更新后需重测 |

## 许可证

WTFPL v2 — 见 [LICENSE](LICENSE)。
