# NecroMCP — 视图参数、具名动作与 DebugCommand 工具

本页描述当前 v0.5.0 的工具面（v0.4.0 之后）。现在共有 **51 个工具**：13 个核心（原来独立的炸弹工具并入了 `nd_act`）、27 个 API 家族工具、9 个只读诊断和 2 个 DebugCommand 工具。邮箱协议仍是版本 1，这些变化全部是增量的。

运行范围不变：**仅本地单人**，Windows 测试快照（游戏 v4.2.1-b5713、Synchrony 4.2.1）。所有参数会在发出邮箱请求前先本地校验。

## `nd_get_view` — 按需缩小视图

`nd_get_view` 现在支持两个可选字段：

| 字段 | 类型与规则 | 含义 |
|---|---|---|
| `radius` | 整数 1–8，默认 4 | 以玩家为中心、受可见性限制的正方形视野，边长 `2*radius+1`（半径 8 时 17×17 = 289 格）；每个地块仍受游戏可见性检查。 |
| `include` | `tiles`、`entities`、`resources` 的 1–3 个不重复字符串组成的非空数组 | 返回中只保留指定的大字段组；省略时返回既有的完整结果。 |

示例：

```json
{}
{"radius": 2}
{"include": ["entities"]}
{"radius": 6, "include": ["tiles", "resources"]}
```

带 `include` 时，顶层状态字段不变；`view` 对象始终保留 `orientation`、`radius`、`entity_count_total`、`truncated`，再加所选组。`entities` 是紧凑的附近实体列表；`resources` 包含金币、钻石、背包和装备的总计；`tiles` 是 row-major 分类网格。

校验采用 fail-closed：未知字段、布尔或非整数 radius、半径超出 1–8、空 include 数组、重复名称或未知 include 名都会在发邮件前返回工具错误。`include` 只在 **MCP 服务器**端投影；直接邮箱调用者发送 `get_view { "radius": N }`（默认 `{}`）。服务器仍会校验完整快照，并在投影前用完整快照更新 `nd_get_known_map` 探索账本；过滤不改变账本，也不会揭开隐藏格。

## `nd_act` — 11 个具名普通动作 token

`nd_act` 恰好接受 `action` 或旧版 `direction` 之一。`direction` 仍只接受 `up`、`down`、`left`、`right`。`action` 接受全部 11 个 token：

| Token | 正常游戏动作 |
|---|---|
| `up`、`down`、`left`、`right` | `Direction.UP`、`Direction.DOWN`、`Direction.LEFT`、`Direction.RIGHT` |
| `wait` | `Action.Special.IDLE` |
| `bomb` | `Action.Special.BOMB` |
| `item_1`、`item_2` | `Action.Special.ITEM_1`、`Action.Special.ITEM_2` |
| `spell_1`、`spell_2` | `Action.Special.SPELL_1`、`Action.Special.SPELL_2` |
| `throw` | `Action.Special.THROW` |

示例：`{"action":"spell_1"}`、`{"action":"bomb"}`、`{"direction":"left"}`。其他 token、同时给两个字段或两个都不给，都会在邮件前以 isError 拒绝。邮箱 v1 的 `act` 方法内部仍用 `direction` 参数携带 token，因此老客户端保持可用。`nd_act` 只提交一次 `gameInput.add` 调用，不是暂停安全路径；需要暂停观察时不要用它替代 `nd_step` / `nd_run_steps`。 之后要读 `nd_get_state` 与 `nd_get_view`；`accepted:true` 只表示输入被接受。这条原始单次输入路径仍遵守普通节拍窗口：实机中在拍点之间提交 right/bomb 返回 accepted:true 却不移动、不消耗；而在 nd_get_beat 报 beat_too_early:false 且未超过 late 阈值之后，同样走 act 路径：right 让 x 0→1（turn 1941），bomb 生成 BombLit 并消耗 Bomb（turn 1957）。需要游戏自己的等待节拍状态机时用 nd_step / nd_run_steps。

**`nd_use_bomb` 已移除。** 用 `nd_act {"action":"bomb"}` 替换 `nd_use_bomb {}`，返回的 `accepted` 字段不变。

## DebugCommand 工具

这两个工具暴露 `necro.debug.DebugCommands`——与游戏内 Lua 控制台相同的具名命令注册表。它们独立于九个只读诊断。**它们不是只读的，可能改变本地单人局。**

### `nd_list_debug_commands` — 无参数

返回 `command_count`、`commands`（排序后的 `[{name, params?}]`）和 `note`。它用 `pairs` 枚举 `necro.debug.DebugCommands.commands`，并合并快照固定的 48 个内置命令名；内置项经表的 `__index` 解析，因此 `pairs` 看不到也能列出（实机观测：48 条）。`DebugUtilities.getParameterNames` 不可用或提取失败时省略 `params`。参数名截断到 80 字符，每条命令最多 16 个。仅通过 `event.debugCommand` 注册的命令可按名调用，但不在本表枚举（响应里的 `note` 有说明）。本工具不执行任何命令，也不检查控制台门控。

### `nd_run_debug_command` — 名字加可选参数

Schema：`name`（字符串；要求 `^[A-Za-z_][A-Za-z0-9_]{0,95}$`）必填；`args` 是可选 JSON 数组，0–16 项，默认 `[]`。未知字段会被拒绝。

示例（命令名应与列表工具返回的一致）：

```json
{"name":"spawn","args":["Slime",1,0]}
{"name":"level","args":[2]}
```

检查顺序与效果：

1. 桥接先本地校验名字和参数，再检查与 `Shift+F4` 相同的 `necro.debug.DebugEval.isEnabled()` 门控。控制台禁用时返回 `debug_console_disabled`，不执行任何东西。
2. 它镜像控制台的会话标志：通过 `pcall` 调 `remoteSettings.setLocalOverrideValue("debugConsole.used", true)` 并尝试上传。和控制台一样，这会让本次会话的排行榜失效；成功时 `leaderboard_disabled:true`。它不写持久设置，也不显示控制台首次使用时的聊天警告。
3. 在 `pcall` 中调用 `commandsTable[name](unpack(args,1,#args))`。不接受也不求值任何 Lua 源码。命令不存在（分发器报 "No such command"）返回 `unknown_command`；其他命令错误返回 `debug_command_failed` 与截断的消息。注册表/门控 getter 缺失返回 `api_unavailable`；输入非法是 `invalid_params`。
4. 成功：`{"ok":true,"name":"...","args_count":N,"result_type":"...","leaderboard_disabled":true}`；仅当命令返回 number、boolean 或字符串时附带 `result`（字符串 ≤400 字符）。table/object 不复制。

返回 `ok:true` 只代表命令没有报错，不代表对局安全。之后要读 `nd_get_state`、`nd_get_view`、`nd_get_inventory` 和/或 `nd_read_log_tail`。命令列表不保证参数契约：用其 `params` 提示并查 `DebugCommands.lua` 源码。Debug 命令只用于本地单人调试；绝不要把它当作多人/回放安全的玩法功能。

## 测试与证据

- 91 个只用标准库的单元测试通过，包括新 view/action 契约、两个 DebugCommand 定义、校验、分发和 Lua 模块无事件副作用。`tests/test_phase25_v05_contract.py` 覆盖动态 radius 视图校验、include 投影/校验、11 个 action token、旧别名、非法输入以及 v05 不新增 tick。
- 实机游戏证据记录在维护者 research 工作区；只有在那里观察过的才引用为 game-observed。2026-12-19 本地单人 v4.2.1-b5713：`nd_get_view` radius 4 返回 81 格、radius 1 返回 9 格、radius 8 返回 289 格；`include:["entities"]` 只返回实体字段；radius 0 在本地被拒绝。在节拍窗口内发 `nd_act {"action":"right"}`，玩家 x=0→1（turn 1941）；节拍窗口内发 bomb 后 (1,0) 出现 `BombLit` 且 Bomb 被消耗（turn 1957）。不在拍点提交可以返回 accepted:true 但位置不变。修好列表后 `nd_list_debug_commands` 返回 48 个内置命令；`nd_run_debug_command print` 成功（`leaderboard_disabled:true`），`nd_get_chat` 能看到打印文本；未知命令返回 `unknown_command`。profiler 激活与 replay 激活路径仍只有源码/单元测试证据。

版本历史见 [CHANGELOGS.zh-CN.md](../CHANGELOGS.zh-CN.md)，总览见 [README](../README.zh-CN.md)，线协议见 [邮箱协议](mailbox-protocol.zh-CN.md)。
