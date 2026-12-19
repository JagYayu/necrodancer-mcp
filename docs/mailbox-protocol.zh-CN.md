# NecroDancer MCP 文件邮箱协议 — 版本 1

**简体中文** · [English](mailbox-protocol.md)

**状态：** 2026-12-18 针对第 3 阶段本地单人切片在实现前冻结；同日已在真实游戏中实现并验证。版本 1 的增量协议扩展：第 5 阶段（pause / resume / step）、第 6 阶段（get_view / run_steps / get_settings / set_setting），以及第 7 阶段（plan_path / move_to / get_inventory / use_bomb / get_known_map 与扩展设置）。现有结果结构保持不变。附录“实现说明”只记录实现后的事实。

## 范围

邮箱是外部 stdio MCP 服务器（下称**客户端**）与游戏内 **NecroMCP** Lua 桥之间的专用文件系统通道。它不是游戏日志：`NecroDancer.log` 仅用于诊断。版本 1 最初有两个方法：`get_state`（始终可用）和 `act`（唯一的纯方向玩家输入方法，仅在 `get_state` 端到端成功后加入）。第 5 阶段增补加入了 `pause`、`resume` 和 `step`（单人、暂停安全的操作）；它复用同一信封，不改变 `get_state` 或 `act` 的结果结构。这里没有任意 Lua、任意动作 id、文件路径或脚本参数。第 6 阶段和第 7 阶段以增量方式扩展；当前完整接口面见后面的各增补以及 README 的 14 工具表。

这是一个本地单人实验。它不声明支持多人或回放安全。

## 传输、目录与文件

存储前缀：`NecroMCP`，位置为 `Storage.Location.USER_DATA_TRANSIENT`（7），即 `Storage.new("NecroMCP", 7, false)`。在这台机器上解析为：

~~~text
%LOCALAPPDATA%\NecroDancer\NecroMCP\
~~~

该目录顶层只有以下名称属于协议 v1：

| 文件 | 写入方 | 读取方 | 用途 |
| --- | --- | --- | --- |
| `request.json` | 外部客户端 | Lua 桥 | 唯一的在途请求 |
| `response.json` | Lua 桥 | 外部客户端 | `id` 与请求匹配的响应 |
| `request.json.tmp` | 外部客户端 | 仅由客户端重命名 | 宿主机临时文件；桥永不读取 |
| `response.json.tmp` | Lua 桥 | 仅由桥重命名 | 桥的临时文件；客户端永不读取 |

UTF-8 JSON，无 BOM。一条 JSON 消息是一行上的一个对象（允许末尾换行）；客户端也应接受格式化（pretty-printed）的 JSON。

### 发布与单请求规则

- 客户端完整写入 `request.json.tmp`，然后调用 Python `os.replace` 将其发布为 `request.json`（同一目录内，因此这是一次原子 NTFS 重命名）。桥只读取最终文件名。
- 桥写入 `response.json.tmp` 时使用 `Storage.writeFile`（写入标志 0），然后调用 `Storage.move("response.json.tmp", "response.json")`。客户端在发布新请求前会删除原有的 `response.json`，所以桥通常会把文件重命名为一个尚不存在的名称。桥绝不会把临时文件当作消息读取。
- 恰好只能有一个请求在途。MCP 服务器是单个同步 stdio 循环：它在开始下一个请求前等待匹配的响应或等待超时。它从不流水线化。
- 桥最多同时处理一个活动请求，并且每个已处理请求恰好写入一个响应。`get_state` 和 `act` 在读到它们的那个 tick 内应答。第 5 阶段的 `pause`、`resume` 和 `step` 方法可能在游戏状态转换或玩家动作完成期间跨多个游戏 tick 保持待处理，之后再写入各自的单个响应。延迟请求从开始时就按它被接受的精确字节记住，因此这些相同字节绝不会执行两次；在文件发生变化之前，桥在后续 tick 中仍会忽略这些字节。它还会记住上一个 id，并在变更后的请求复用该 id 时以 `duplicate_id` 拒绝。
- 日志仅用于诊断，不作为控制信号。

## 消息模式

请求：

~~~json
{"protocol_version":1,"id":"a-lowercase-uuid4-hex-string","method":"get_state","params":{}}
~~~

成功响应：

~~~json
{"protocol_version":1,"id":"a-lowercase-uuid4-hex-string","ok":true,"result":{}}
~~~

错误响应：

~~~json
{"protocol_version":1,"id":"a-lowercase-uuid4-hex-string","ok":false,"error":{"code":"invalid_params","message":"..."}}
~~~

必需请求字段：整数 `protocol_version` = 1、唯一字符串 `id`、字符串 `method`、对象 `params`。参考客户端为每个请求生成新的 `uuid.uuid4().hex`。id 为 1-128 个字符，取自 `[A-Za-z0-9_-]`。对每个语法有效的请求，其响应都携带相同 id。如果无法提取有效 id（例如 JSON 格式错误），错误响应为 `"id":null`，因为不可能回显 id。每个响应都携带 `protocol_version:1`。`ok` 是布尔值；`result` 和 `error` 中恰好出现一个。`error` 始终包含短字符串 `code` 和单行字符串 `message`。

### 校验与错误码

所有校验错误都是协议响应，而非 Lua 错误；桥必须保持存活并继续轮询。

| 情况 | `ok` | `error.code` |
| --- | --- | --- |
| 请求不是有效 JSON | false；id 为 null | `invalid_json` |
| JSON 有效但不是请求对象、缺少必需字段或字段类型错误，或 id 无效 | false；若可安全取得则回显 id，否则为 null | `invalid_request` |
| `protocol_version` 缺失或不是整数 1 | false；若可能则回显有效 id | `unsupported_protocol_version` |
| 变更后的请求复用了最后一个已处理的 id | false；相同 id | `duplicate_id` |
| 邮箱方法不是以下之一：`get_state`、`act`、`pause`、`resume`、`step`、`get_view`、`run_steps`、`get_settings`、`set_setting`、`get_inventory`、`bomb`（服务器本地的 plan_path、move_to 和 get_known_map 工具永远不会到达邮箱） | false；相同 id | `unknown_method` |
| params 不是对象、包含该方法不允许的字段，或 direction 无效 | false；相同 id | `invalid_params` |
| 在未加载对局/玩家时请求 `act`/`pause`/`resume`/`step`/`run_steps`/`get_inventory`/`bomb`（或该对局在控制转换期间结束）。`get_view` 返回 {"in_run":false}；`get_settings`/`set_setting` 在大厅中也可用 | false；相同 id | `not_in_run` |
| 非本地单人模式时请求控制方法，或不允许状态控制 | false；相同 id | `not_local_single_player` |
| 在该局未暂停时请求 `step` | false；相同 id | `not_paused` |
| 在未暂停的局中另有输入门/菜单阻挡时请求 `pause` | false；相同 id | `input_blocked` |
| stateControl 拒绝了经过显式门控检查的暂停/取消暂停调用 | false；相同 id | `state_control_rejected` |
| 在桥的控制预算内未观察到第 5 阶段的暂停、取消暂停、动作结算或重新暂停 | false；相同 id | `state_transition_timeout` |
| 桥处理程序本身失败 | false；相同 id | `internal_error`（简短消息，不带 Lua 堆栈转储） |

格式错误的请求会被应答一次，随后被忽略，直到 `request.json` 发生变化。请求信封中的未知字段会被忽略；`params` 按方法严格校验。消息不包含 Lua 堆栈跟踪。

客户端侧（邮箱之外）的 `no_game_response` 不是线上错误对象：当截止时间前没有收到匹配响应时，由 MCP 服务器抛出/返回它。不会执行自动重试。

## 方法

### `get_state` — 只读

请求的 `params` 必须恰好是空对象 `{}`。

当一局中加载了本地玩家时，成功结果恰好包含以下字段：

| 字段 | 类型 | 含义 / 来源 |
| --- | --- | --- |
| `in_run` | boolean | 仅对下面已加载一局的快照为 true |
| `player_id` | integer | `necro.client.PlayerList.getLocalPlayerID()` |
| `entity_id` | integer | `necro.game.character.Player.getPlayerEntityID(player_id)`（非零；通过 `ecs.getEntityByID` 查找实体） |
| `entity_name` | string | `entity.name`（ECS 实体类型名称） |
| `hp` | integer | `entity.health.health` |
| `max_hp` | integer | `entity.health.maxHealth` |
| `x`, `y` | integers | `entity.position.x`, `entity.position.y`（游戏格坐标） |
| `level_number` | integer | `currentLevel.getNumber()` — 整局中的逻辑关卡编号（从 1 开始；手动） |
| `floor` | integer | `currentLevel.getFloor()` — 区域内的楼层 |
| `zone` | integer | `currentLevel.getZone()` |
| `current_turn_id` | integer | `turn.getCurrentTurnID()` |

示例值仅作说明：

~~~json
{"protocol_version":1,"id":"example","ok":true,"result":{"in_run":true,"player_id":0,"entity_id":12,"entity_name":"cadence","hp":6,"max_hp":6,"x":5,"y":3,"level_number":1,"floor":1,"zone":1,"current_turn_id":49}}
~~~

当没有可用的对局/本地玩家时，调用仍会成功（`ok:true`），结果恰好为 `{"in_run":false}`。它绝不是错误，也绝不会崩溃；其余字段不存在。此读方法不写入游戏状态。`get_state` 是在单个游戏 tick 事件内取得的快照；它不是订阅。

### `act` — 仅限单个玩家方向

仅在观察到 `get_state` 端到端正常工作后才引入。`params` 必须恰好包含 `direction`（小写字符串）：`"up"`、`"down"`、`"left"` 或 `"right"`。不接受任何其他字段。

桥将方向映射到四个正交的 `Action.Direction` 枚举成员（`up=UP`、`down=DOWN`、`left=LEFT`、`right=RIGHT`），并在当前本地 `player_id` 上调用正常的本地玩家输入 API：

~~~lua
local input = require("necro.client.Input")
local action = require("necro.game.system.Action")
local accepted = input.add(action.Direction.UP, playerID) -- analogous for the other three
~~~

它不写入位置、生命、敌人或回合状态，不构造任意动作 id，也不直接调用动作缓冲区。在调用 `input.add` 前，它要求存在已加载的本地单人局（`gameState.isInGame()` 且非 `gameState.isInLobby()`，存在本地玩家实体，且 `singlePlayer.isActive()`），并同时检查 `input.isBlocked()` 和 `input.isPlayerInputBlocked()`。

单次尝试，不重试，MCP 服务器也不增加队列。成功仅表示 `Input.add` 已将该动作接入游戏的正常输入路径。响应为：

- 已接受：`{"accepted":true}`；
- 输入门受阻（未调用 Input.add）：`{"accepted":false,"reason":"input_blocked"}`；
- Input.add 返回假值：`{"accepted":false,"reason":"input_rejected"}`。

动作被接受并不保证会移动：玩家可能被挡住、可能错过节拍，或者动作可能被正常游戏规则丢弃。调用方必须再次调用 `get_state`，并比较状态和 `current_turn_id`。`act` 从不承诺结果位置，也没有等待、撤销或任意动作接口。

### 第 5 阶段增补 — `pause`、`resume`、`step`

这三个方法在协议版本 1 中是增量添加的。它们要求已加载的本地单人局（`gameState.isInGame()` 且非 `gameState.isInLobby()`、`singlePlayer.isActive()`、`stateControl.isPauseAllowed()`、数值型本地玩家 id，以及存活的本地玩家实体）。它们只使用游戏正常的状态控制和玩家输入设施：`stateControl.pause(0)`、`stateControl.unpause(0)` 和 `gameInput.add(direction, playerID)`。它们从不赋值位置、生命、敌人或回合状态；不增加任意动作 id、Lua 或参数。

`params` 必须是空对象 `{}`，适用于 `pause` 和 `resume`。它必须只包含小写 `direction`（`up`、`down`、`left`、`right`）以用于 `step`；无效值会在任何游戏调用或邮箱动作之前以 `invalid_params` 拒绝。（第 6 阶段后来增加了 `wait` 以供 `step` 使用；当前允许集合为 up/down/left/right/wait。`act` 仍仅限四个方向。）

| 方法 | 含义与成功结果 |
| --- | --- |
| `pause` | 如果已经暂停，则无操作地成功返回 `{"paused":true}`。否则要求当前输入门未被阻断，等待状态控制冷却结束，调用 `stateControl.pause(0)`，等待观察到 `gameState.isPaused()`，然后返回 `{"paused":true}`。在单人模式中，游戏的正常暂停事件会打开其暂停菜单。 |
| `resume` | 如果已经取消暂停且输入未受阻，则无操作地成功返回 `{"paused":false}`。否则等待冷却并调用 `stateControl.unpause(0)`，等待游戏取消暂停且两个输入门均畅通，然后返回 `{"paused":false}`。不会请求节拍预备拍。 |
| `step` | 要求该局已经暂停。等待冷却，调用一次 `stateControl.unpause(0)`，等待游戏取消暂停且两个输入门畅通。使用只读的 `beatmap.get(playerID)`，等待 `isRhythmEffectivelyIgnored()` 或不是 `isBeatTooEarly()`，以免这一次输入被当作错过节拍而消耗。随后恰好调用一次 `gameInput.add(direction, playerID)`。从 `clientActionBuffer.getLatestTurnID(playerID)` 捕获新排期的回合，并等待正常回合处理推进到它之后（或关卡发生变化）。然后按需等待冷却，调用 `stateControl.pause(0)`，再次等待暂停，只有此时才返回 `{"accepted":true,"paused":true}`。如果 `Input.add` 返回假值，先重新暂停，再返回 `{"accepted":false,"reason":"input_rejected","paused":true}`。 | （允许的 `direction` 集合已由第 6 阶段增补扩展；wait 也使用同一状态机，并映射到 Action.Special.IDLE。）

暂停状态不会提前解除：`step` 的所有成功结果都只在观察到再次暂停后才发送。如果在取消暂停步骤开始后发生故障或超时，桥会在发送最终错误（例如 `state_transition_timeout`）之前，做一次有界的重新暂停尝试。`ok:false` 的响应表示操作失败，并不保证回滚。调用方在重试前必须重新读取状态；绝不要自动重试已超时的 step，因为操作可能已经到达游戏。适用于 `act` 的同一超时注意事项同样适用。暂停菜单只是便利设施，不属于程序化状态：契约使用游戏的暂停标志和输入门。

## 超时、陈旧文件与清理

- **参考客户端超时：** 默认 1.0 秒，从发布 `request.json` 起计；可通过服务器 `--timeout-ms` 参数配置。超时后，MCP 服务器返回一个工具错误，其文本以 `no game response within ...` 开头。只有当 `request.json` 仍带有该请求 id 时，它才会删除该文件，清除其“在途”标志，并且不会自动重试。下一次调用必须使用新 id。旧 id 的迟到响应会被忽略。
- **桥侧：** `get_state` 和 `act` 在读到它们的 tick 内应答；桥不会按墙上时钟让它们过期。第 5 阶段控制请求是一个小型状态机，从接受时起使用本地 `timer.getGlobalTime()` 的 0.70 秒预算。如果它无法在该预算内稳定结束，就返回 `state_transition_timeout`（若它已经取消暂停，则在有界地尝试重新暂停之后）。宿主超时可能先到；桥从开始就把已接受的请求字节标为已处理，因此它绝不会重放该请求，只会在游戏内完成待处理的控制序列，不读取 `NecroDancer.log`，也不重试。
- **客户端启动（陈旧工作区）：** 在开始服务前，MCP 服务器会删除遗留的 `request.json`、`response.json`、`request.json.tmp` 和 `response.json.tmp`（记录到 stderr）。同一时间只能有一个 MCP 服务器/客户端使用一个邮箱。新服务器绝不能重放上一个服务器的请求。
- **每个新请求之前：** 客户端删除任何旧的 `response.json` 和任何遗留的请求临时文件，然后发布 `request.json`。它只接受 `protocol_version==1` 且 `id` 等于当前 id 的响应；不相关的响应 id 会被忽略，直到截止时间。
- **消费响应之后：** 如果 `request.json` 仍是同一个 id，客户端会删除它。`response.json` 保留下来用于诊断；下一个请求会删除它。超时或出错时，如果请求仍在，则删除它（并可能在下一次尝试时删除陈旧响应）。
- 崩溃可能留下临时文件；它永远不会被读取，下一次客户端启动时会删除它。如果游戏未运行，就没有响应方：超时之后，该请求被放弃。游戏稍后启动时无法拾取这个被放弃的请求，因为客户端已经删除了它。
- 不会尝试让旧响应匹配新 id：id 是唯一 UUID。重启 MCP 服务器会开始一个新会话；它会执行上述启动清理。

## 诊断

Lua 使用 `print`，并以前缀 `[NECROMCP]` 记录生命周期事件（启动失败、已处理请求的 id/方法、错误、恢复）。客户端只记录到 stderr。这些行不是协议输入，绝不能当作命令轮询。正常运行时不应为每个空闲 tick 追加日志行。

## 实现说明 — 实现后验证（2026-12-18）

**状态：** 本版本 1 文档在实现前冻结，随后在 Crypt of the NecroDancer v4.2.1-b5713 / Synchrony 4.2.1 的本地单人局中实现并实际运行。详细原始证据见 research/phase3-vertical-slice/evidence.md。

- 宿主侧：necrodancer_mcp/mailbox.py 通过 request.json.tmp + Python os.replace 发布一个请求，只等待匹配的 id 和 protocol_version 1，并实现上述超时与陈旧文件规则。necrodancer_mcp/server.py 是一个换行分隔的 JSON-RPC MCP 服务器。在第 3 阶段里程碑，它恰好暴露两个工具；在第 5 阶段里程碑，它恰好暴露五个工具（get_state、act、pause、resume、step）。最终的第 7 阶段接口面是下面第 7 阶段增补列出的 14 个工具；这里较早阶段的计数属于历史记录。
- 桥侧：deliverable/NecroMCP/scripts/main.lua 以 NecroMCP 为前缀、USER_DATA_TRANSIENT=7、readOnly=false 启动 Storage。它在 event.tick 上以 order=config 和顶层处理器轮询，校验信封，并通过 response.json.tmp + Storage.move，为每个发生变化的请求恰好写入一个响应。它不使用游戏日志作为传输通道。
- 局外的 get_state：观察到的结果恰好是 {"in_run":false}。菜单/大厅中的读取是成功调用，不是错误。
- 本地单人局中的 get_state：观察到必需字段集合 in_run, player_id, entity_id, entity_name, hp, max_hp, x, y, level_number, floor, zone, current_turn_id。JSON 对象键的顺序无关紧要。首个局内结果（当时 act 尚未存在）出现在 11:21:36Z，角色 Cadence，hp 6，max_hp 6，x 0，y 0，level 1，floor 1，zone 1，current_turn_id 282。
- 只有在读取路径通过且桥/服务器重新加载后，才加入 act。暂停菜单打开时，结果为 {"accepted":false,"reason":"input_blocked"}（未调用 Input.add）。direction "diagonal" 从未到达邮箱：MCP 服务器返回 isError 结果，其文本以 invalid_direction: 开头。在已加载本地单人局且菜单关闭时，direction "up" 返回 {"accepted":true}；下一次 get_state 返回 x=0,y=-1,hp=6,current_turn_id=861。坐标差为向上一个格子。来源：Action.Direction.UP=3 给出的 getMovementOffset 为 dy=-1,dx=0（Action.lua:101-109）。未加载对局时，一次有效的 act 返回工具错误（not_in_run），且没有崩溃。
- current_turn_id 在被接受的 act 之前观察到为 736，约 3.9 秒后的下一次 MCP 读取为 861；暂停并空闲一段时间后，在相同位置读到 1143。它是高频全局回合快照计数器，不是每个动作计数。不要声称它恰好 +1；调用方可将其与位置/HP 一起比较，作为回合推进的证据。这与 Turn.lua 源码一致（turnsPerSecond=30）。
- 观察到的超时：在没有游戏响应方且邮箱隔离时，一次 300 ms 的 MCP get_state 调用返回 isError 文本，开头为 no game response within 300 ms for get_state (request ...)，服务器保持存活。单元测试覆盖了邮箱层的匹配 id 过滤、超时清理以及格式错误/错误分支。
- 实现安全性：桥没有任意动作 id 或 Lua 参数。它唯一的存活玩家入口点是传给 necro.client.Input.add(actionID, playerID) 的四值方向映射；它不赋值位置、生命、敌人或回合组件。act 确认仅表示 Input.add 将该动作接受进正常队列；调用方必须重新读取状态（真实验收中已这样做）。
- 自动化检查：18 个 Python unittest 测试通过（python -m unittest discover -s tests -v）；严格模组预检 errors=0 warnings=0；已安装的与交付版 main.lua 的 SHA-256 一致（144AFCFE3E65B9822B7372F1ECA8E4CB18568E29C2662437982C2E93D88B4137）。
- 未声明：多人、回放安全、跨版本 Storage 兼容性、任意并发。实机测试覆盖了上述特定防护，而不是每一个可设想的错误分支。同一时间只有一个 MCP 服务器/客户端拥有一个邮箱目录。


## 第 5 阶段实现与验收说明（2026-12-18）

**状态：** 上述增量第 5 阶段方法已在游戏 v4.2.1-b5713 的真实本地单人暂停安全单步验收中通过。这仍是邮箱协议版本 1。证据：research/phase5-pause-safe-step/evidence.md。

- 接口面：在第 5 阶段验收里程碑，恰好有五个 MCP 工具（旧的 get_state/act 加上 pause/resume/step）；现有的 get_state/act 请求与结果结构未变。最终的第 7 阶段列表是 14 个工具（见下文）。`pause` 幂等地返回 {"paused":true}；`resume` 返回 {"paused":false}；`step` 等待节拍窗口并在返回 {"accepted":true,"paused":true} 前稳定暂停。它绝不会在观察到重新暂停之前返回。
- 实现：tick 轮询器中的一个多 tick 控制对象记住请求 id 和阶段，用 `timer.getGlobalTime()` 对照其内部 0.70 秒预算等待，并且只通过文档化的 API 读取状态。状态变更仅通过正常的 `stateControl.pause(0)`、`stateControl.unpause(0)`，以及在两个输入门都畅通后的一次 `gameInput.add(direction, playerID)` 发生。它不赋值位置/生命/敌人/回合状态，也不暴露任意动作 id、Lua、路径或参数。
- 节拍门：取消暂停后立即调用 Input.add 可能被接受，然后被当作错过节拍消耗（观察到 丢拍：accepted:true，坐标不变，回合推进）。桥现在使用只读的 `beatmap.get(playerID)`，并等到 `isRhythmEffectivelyIgnored()` 或非 `isBeatTooEarly()` 后再进行唯一一次 Input.add。它会记录 event=beat_window_ready。如果 0.70 秒控制截止时间在窗口出现前到期，它请求重新暂停并返回 state_transition_timeout（在重新暂停前绝不成功）。
- 使用 DSH 托管工具观察到暂停稳定性：读取 turn16，6109 ms 后所有字段相同，包括 turn16。最终停下并思考的序列：暂停 x0,y0,turn157 → step up 已接受 -> x0,y-1,turn173 -> 6 s 后相同；短暂截图后恢复并再次暂停，此时 turn204 -> 等待 6047 ms 相同 -> step down x0,y0,turn220 -> 6 s 后相同 -> step left x-1,y0,turn235 -> 6 s 后相同 -> step right x0,y0,turn251 -> 6036 ms 后相同。hp/max_hp/ids/level 未变。current_turn_id 增加 +16,+16,+15,+16，因为它是高频全局快照计数器（30/s），不是每个动作计数；只有坐标差恰好为一个格子。
- 无效方向 diagonal：MCP 结果为 isError true，开头为 invalid_direction:；独立的局内冒烟测试显示邮箱日志中只有其 get_state，没有 step 请求。退出到大厅后：get_state {"in_run":false}；DSH step 给出安全的工具错误 bridge error (not_in_run): control requires a loaded local run。五个工具时，无游戏 300 ms 超时返回 isError，开头为 no game response within 300 ms for get_state。
- 测试/检查：python -m unittest discover -s tests -v -> 31 OK（保留旧的 18 个，新增服务器控制结构/派发、邮箱清理重试、源码契约及已录制序列契约测试）。lua51.dll 语法检查 OK；严格预检 errors=0 warnings=0；交付版与实机版 main.lua 的 SHA-256 为 712CA7B6614EBD2BCDFE07058C716C22541C20494AD5F8BEBC297FBC52D7023B。
- 验收期间发现并修复了两个实现缺陷：（1）成功执行 step 后缺少 p.final 会产生 internal_error，尽管移动和重新暂停已经发生；现在会在重新暂停前设置它，并防止 nil。（2）MailboxClient 清理时吞掉了瞬态 OSError，导致其自身请求残留；`_remove_request_if_ours` 现在会重试清理自己的 id（25 × 20 ms），并配有回归测试，从不删除不属于自己的 id。重新连接 DSH 连接器以采用修补后的 Python；状态健康，有五个工具。这是第 5 阶段里程碑；最终第 7 阶段的连接器健康且有 14 个工具（见第 7 阶段验证说明）。
- 限制仍然存在：仅限本地单人；不声明多人或回放安全；超时不是回滚（绝不要自动重试已超时的 step；应重新读取状态）；current_turn_id 不是动作计数器；Input.add 被接受仍不保证发生了移动。


## 第 6 阶段增补 — 本地视图、wait、有界序列、白名单设置（协议 v1）

**实现前冻结（2026-12-18）。** 这仍是 protocol_version 1，并且是增量扩展：get_state、act、pause 和 resume 保持既有的请求与结果结构。step 保持其结构，并新增一个允许的 token：wait。新方法为 get_view、run_steps、get_settings 和 set_setting。任何方法都不接受任意 Lua、动作 ID、字段路径或文件路径。这仍然仅限本地单人；不声明多人或回放安全。

### get_view (params {})
- 在未加载本地对局时：恰好为 {"in_run":false}（成功，不是错误）。
- 在局内：恰好是当前的 get_state 字段（in_run true、player_id、entity_id、entity_name、hp、max_hp、x、y、level_number、floor、zone、current_turn_id）外加一个 view 对象。
- view.orientation 为 "+x 向右，+y 向下；up 为 y-1"。view.radius 为 4。view.tiles 有 81 条记录 {x,y,kind}，按行优先排序：y 升序，然后 x 升序，覆盖 px-4..px+4 与 py-4..py+4 的矩形范围。kind 为以下之一：floor、wall_or_obstacle、hazard、item、unknown、out_of_bounds。unknown 表示该格未被视觉揭示（不披露隐藏地图内容）；out_of_bounds 表示位于关卡边界之外。已揭示的 floor 上有可见的掉落物时，类别为 item；否则，hazard 表示该格的 HAZARD 碰撞位已置位，wall_or_obstacle 表示已揭示的非地板障碍物，floor 表示已揭示的普通地板。unknown 格绝不披露其底层类型。
 - view.entities 列出附近可见的实体，不包括主玩家实体（通过 vision.isVisible；visibility.visible == false 的实体会跳过），其数值坐标位于同一方形半径内，先按距离平方、再按 id 排序，最多 24 个。实机结果包含附属的 CadenceHead 精灵以及 LabelFadingIntroductory 之类的文本标签实体；它们作为普通可见条目披露，而不作为游戏角色过滤。每个条目为 {id,name,x,y}；掉落物可选带 kind:"item"，存在数值型生命组件时可选带 hp 和 max_hp。view.entity_count_total 是截断前的数量。
- view.resources 汇总本地玩家信息：可选的 gold 和 diamonds 来自 goldCounter.amount/diamondCounter.amount，另有按游戏既有顺序排列的 inventory 和 equipment 物品实体名称列表（各最多 16 个）。inventory_total 和 equipment_total 给出截断前计数。view.truncated 恰好为 {entities:boolean,inventory:boolean,equipment:boolean}，显式报告每个界限。固定的 9x9 格网从不截断（地图边缘可能出现越界格）。
- get_view 是只读的：它使用读访问器、tile.getInfo/isInBounds、vision 读取和 ECS 迭代；从不调用 stateControl 或 Input.add，也从不赋值任何游戏字段。在无状态变化时两次读取的暂停快照是同一个视图。负载上限为 81 个格子、24 个实体和 16+16 个物品名称。

### 带 wait 的 step
- step.direction 现在恰好接受：up、down、left、right、wait。act 仍只接受四个方向。wait 只映射到 Action.Special.IDLE（0），并经过同一条正常的 gameInput.add(actionID,playerID) 路径。它从不设置回合状态。wait 使用相同的 暂停 -> 取消暂停 -> 只读地等待节拍窗口 -> 一次 Input.add -> 观察正常回合 -> 重新暂停 状态机。结构不变：{accepted:true,paused:true}，或 {accepted:false,reason:"input_rejected",paused:true}。成功表示 Input.add 已接受；调用方重新读取状态。wait 预期不会移动；current_turn_id 应当推进。

### run_steps（params 恰好为 {actions:[...]}）
- actions 是包含 1..16 个字符串的 JSON 数组，每个字符串恰好是 up、down、left、right、wait 之一。额外字段、非数组、空数组、错误 token 或 >16 个均为 invalid_params，并且不会发出请求。要求与 step 相同的已加载本地单人局和暂停状态（标准错误 not_in_run / not_local_single_player / not_paused）。
- 它按顺序运行既有的单步各阶段。前一个动作重新暂停之前，下一个动作不会开始。成功时，它追加准确的 step 结果，外加 index 和 action，例如 {index:1,action:"wait",accepted:true,paused:true}。被拒绝的输入会作为 {index:2,action:"up",accepted:false,reason:"input_rejected",paused:true} 追加，并停止序列。协议式的单步错误会作为 {index:3,action:"left",ok:false,error:{code,message}} 追加，并停止序列。没有重试。外层唯一回复仍是 ok:true 结果，包含 requested、attempted、completed（accepted:true 计数）、stopped:false（全部已接受）或 stopped:true 加 stopped_at（从 1 开始）、results[...] 和 final_state（新的 readState 快照，通常 in_run:true）。所有步骤都被接受时省略 stopped_at。这种信封将部分进展显式呈现，而不是在错误中丢失；无效输入/前置条件仍使用普通协议错误响应。
- 每个动作的控制仍使用既有的 0.70 秒桥预算（每个动作各自到期）。宿主 MCP 服务器为 run_steps 允许更大但有界的邮箱等待：max(--timeout-ms, 1000 + 1000*len(actions)) ms；这不是重试。其他方法保持既有超时。超时的 run_steps 含义不明确：不要重发同一列表；先读取 get_state（且仅在返回/重新暂停之后）。current_turn_id 不是动作计数。

### get_settings (params {})
- 只读的白名单摘要，无论对局状态如何都可用。结果：{writable:[...],settings:[{name,key,value},...]}，固定顺序为：music_volume -> audio.music.volume（数字 0..1，步长 0.05）、sound_volume -> audio.sound.volume、framerate_limit -> display.framerate、vsync -> display.vsync。第 6 阶段开始时 writable 为 ["music_volume"]；**当前第 7 阶段的白名单是 writable ["music_volume","sound_volume","vsync"]**（见第 7 阶段增补）。值来自 settingsStorage.get；它绝不返回整个设置树或文件路径。不改变任何游戏/世界状态。

### set_setting（params 恰好为 {name,value}）
- 第 6 阶段最初只允许 name:"music_volume" 可写。**当前第 7 阶段规则：** name 恰好是 music_volume、sound_volume（value 为 [0,1] 上按 0.05 网格取值的有限 JSON 数字；布尔值会被拒绝）或 vsync（value 必须是 JSON 布尔值）之一。framerate_limit 保持只读。其他名称/字段/类型/范围会在写入邮箱之前返回 invalid_params。桥验证 settingsStorage.isValid/getType/getScope USER，通过 settingsStorage.get 读取先前值，调用 settingsStorage.set(key,value,settings.Layer.LOCAL)，读回，调用 settingsStorage.saveToFile()（正常游戏设置持久化），再次读回。没有直接编辑文件，没有任意 key/路径，也不涉及游戏玩法或实时局内状态的设置。成功：{name,key,previous:<readback>,value:<readback>,saved:true}。它供调用方成对执行写入/读取/恢复；不改变位置、HP、敌人或回合状态。如果读回/持久化失败，它会尝试恢复先前值并返回 internal_error。

### 第 6 阶段验证说明（已完成）
 - **真实游戏验证于 2026-12-18 完成（本地单人，v4.2.1-b5713）。** 证据索引：research/phase6-view-settings-sequence/evidence.md。下文所有新调用都经过 DSH 托管的九工具连接器；冒烟测试使用独立的 stdio 客户端。
 - get_view：在 x0,y0,turn282 暂停时，给出 12 个状态字段加 81 个格子（unknown 28 个、wall_or_obstacle 23 个、floor 30 个）、7 个附近可见条目，以及三个截断标志全为 false。间隔数秒后重复读取，结果相同。玩家周围从 floor 到 unknown 的布局在四个相邻方向上都与截图一致（四个方向全部为 floor）。实际执行路线的移动与预测坐标一致。五动作序列之后，x2,y0 的 get_view 展示了旋转后的局部地图和新坐标；在访问过的位置上，半径 4 内没有出现 out_of_bounds 格（tile.isInBounds 分支未在实机中触发）。在局外，它恰好返回 {in_run:false}。
 - wait：从暂停的 x2,y0,turn407 执行 DSH 托管的 step {direction:"wait"} 返回 {accepted:true,paused:true}；下一个状态为 x2,y0,turn423（hp/ids/level 相同），6 秒后仍为 turn423。日志显示 input_accepted scheduled_turn=422，随后 turn_observed turn=423，然后重新暂停。五动作序列也在索引 2 处包含 wait 及其已接受记录；最终的预测 x2,y0 相符。桥没有赋值任何回合字段。
 - run_steps：调用前根据 get_view 预测的路径为 up,wait,right,right,down，从 (0,0) → (0,-1) → wait → (1,-1) → (2,-1) → (2,0)。DSH 调用返回 requested=5、attempted=5、completed=5、stopped=false 和五条已接受记录，用时 2314 ms，final_state 为 x2,y0,Cadence,hp6,max_hp6,turn361。下一次 get_view 与截图一致。空数组、>16、无效 token 和额外字段的请求在本地以 invalid_actions/invalid_arguments 拒绝，没有邮箱条目或状态变化。遇到首个拒绝/错误就停止的信封已在复用的 step 状态机中实现，并由服务器结构/契约测试覆盖；成功运行中没有发生实机拒绝来触发它（超时后重新读取，绝不重发）。
 - 设置：get_settings 返回 music_volume=audio.music.volume 0、sound_volume=audio.sound.volume 0.4、framerate_limit=display.framerate 120、vsync=display.vsync false、writable=["music_volume"]。DSH 的 set_setting music_volume=0.25 返回 previous=0,value=0.25,saved=true；get_settings 读回 0.25，SynchronyOptions.lua 第 14 行也读到 0.25。无效名称、非网格值、范围/类型违规和额外字段在邮箱之前被拒绝。DSH 的 set_setting music_volume=0 恢复了 previous=0.25,value=0,saved=true；get_settings 和文件对应行再次显示 0。这些调用没有改变实机对局状态；写入/读取/恢复发生在大厅内。
 - DSH 集成：服务器修改后重新连接了连接器 custom-necrodancer-mcp；探测期间立即返回的响应可能处于降级状态，但 mcp_connector_status 报告健康，且 healthMessage 为 "Host 已注册 9 个工具"。下一次注入的结构定义将 get_view、run_steps、get_settings 和 set_setting 暴露为直接工具。没有编辑连接器设置，也没有创建重复的连接器。
 - 测试/验证：python -m unittest discover -s tests → 42 个测试通过（保留 31 个基线 + 11 个第 6 阶段服务器测试）；冒烟检查覆盖全部 9 个工具和 300 ms 无游戏超时；使用游戏的 lua51.dll 检查 Lua 语法；严格预检 errors=0 warnings=0。最终交付版/实机版 main.lua SHA-256 为 50419CA10D55CB3B7DA20C37CD90DD5F4A443A2F1BF50AE2FE79C5052FEF7DB4；server.py SHA-256 为 E8C4944807A32A5A31028C952BA8453E8E440D4F293B58721F60636F81745E3D。实机白名单仍为 ["*"]，黑名单为 []，未由本项目编辑。
 - 验收期间发现的缺陷：将 wait 加入结构定义/Lua 后，服务器本地的 _call_step 仍检查 ACT_DIRECTIONS，因此 DSH 的 wait 被以 invalid_direction 拒绝。修补 _call_step 改用 STEP_TOKENS（仅 step/run_steps 允许 wait；act 仍为四个方向），并加入回归测试；重新连接现有连接器后重试成功。响应清理期间，宿主在 isFile 与 readFile 之间移除了 request.json，产生了一条无害的瞬态日志行 stage=read result=fail；请求没有丢失，也没有重复任何动作。current_turn_id 仍是高频全局计数器（不是 step 计数）。仅限本地单人；不声明多人/回放安全。

## 第 7 阶段增补 — 引导动作、背包、具名炸弹、已知地图（协议 v1 增量）

**状态：** 已于 2026-12-18 在真实本地单人对局中实现并验证。这仍是协议版本 1。现有方法/结果保持其结构。外部 MCP 服务器现在暴露 14 个工具：nd_get_state、nd_act、nd_pause、nd_resume、nd_step、nd_get_view、nd_run_steps、nd_get_settings、nd_set_setting、nd_plan_path、nd_move_to、nd_get_inventory、nd_use_bomb、nd_get_known_map。证据：research/phase7-guided-actions/evidence.md。7G 可行性：research/phase7-lobby-start-feasibility.md。

### plan_path（服务器本地；params 恰好为 {x, y}）；MCP 工具 nd_plan_path
- 处理一份新的 get_view 快照；不使用账本。局外时返回 in_run:false, reachable:false, reason:'not_in_run', path:[], directions:[], steps:0（正常结果，不崩溃）。x/y 必须是 JSON 整数；否则在本地返回 invalid_target。缺失/额外字段为 invalid_arguments；拒绝时不发送输入。
- 从快照中的玩家出发进行确定性的四邻域 BFS，只穿越 kind 为 'floor' 的格子。wall_or_obstacle、hazard、item、unknown 和 out_of_bounds 从不用于规划；不使用对角线、传送或记忆。被实体占据的 floor 格仍为 floor：实体仅供参考，不是碰撞判定依据。邻居顺序：up,right,down,left。返回 in_run:true, reachable:true, start:{x,y}, target:{x,y}, path:[{x,y,direction}], directions:[token...], steps:<count>, observed_turn_id:<snapshot current_turn_id>。路径是最短的，不包含起点，包含目标。Target == start 时 reachable:true，路径为空且 steps 为 0。视野内的非 floor 目标：reachable:false, reason:'target_not_floor'，另加 target_kind。超出方形半径：reason:'target_outside_view'。observed_turn_id 只是快照的计数器，不是承诺（它是高频全局计数器，不是动作计数）。plan_path 是纯/只读的，从不执行任何操作。

### move_to（服务器本地；params 恰好为 {x, y}）；MCP 工具 nd_move_to
- 先取新视野并使用同一规划。若不可达、目标无效或规划步数超过固定上限 8：isError:true，附带结构化规划字段以及 cap:8、reached:false、input_sent:false、reason:<code>、error:{code,message}；不会发出邮箱 run_steps 请求，也不重试/重新规划。零步路径返回 reached:true、run_steps_called:false、results:[]、final_state（不含 view 的快照），不发送输入。
- 否则，把规划出的方向列表原样转换为恰好一次现有 run_steps 调用。返回规划字段以及 cap:8、run_steps_called:true、requested/attempted/completed/stopped、results、final_state 和 reached。只有当 run_steps 表明 stopped:false、final_state.in_run 为 true 且其 x/y 等于所请求目标时，reached 才为 true。它来自实际事后状态，而不是 Input.add 的接受。如果某一步被拒绝或最终状态不同，则 reached:false，reason 为 step_rejected/step_error/not_in_run/final_position_mismatch 等（或 run_steps_error），results 仍保留。不会自动重新规划、第二次发送或重试。调用方重新读取 state/view。view 是冻结的观测：不保证战斗安全，也不保证世界状态仍然最新。
- move_to 在这单次调用中继承 run_steps 有界的宿主等待 max(--timeout-ms, 1000 + 1000*len(actions)) ms；其他工具保持既有超时。超时含义不明确：绝不重发/重试 move_to；重新读取状态。零长度路径的 move_to 不发送输入。

### get_inventory（邮箱方法；params 恰好为 {}）；MCP 工具 nd_get_inventory
- 只读、有界；在大厅中恰好返回 {in_run:false}。局内结果包含 in_run、player_id、entity_id、inventory 记录、equipment 记录、inventory_total、equipment_total、slots（按槽位名称排序）、slot_count、truncated:{inventory,equipment,slots}，以及存在时的可选 gold/diamonds。记录只包含观察到的事实：id、name、可选 quantity、slot、equipped。每个槽位：{slot,count,item_ids}；计数来自权威槽位内容，而不是 UI 美术。限制：64 条 inventory 记录、64 条 equipment 记录、32 个槽位、每个槽位 64 个 id；标志说明列表是否被截断。不编造任何值。

### use_bomb（邮箱方法 'bomb'；params 恰好为 {}）；MCP 工具 nd_use_bomb
- 唯一具名的非移动普通动作。要求已加载本地单人局且已暂停（相同的结构化 not_in_run / not_local_single_player / not_paused 错误）。仅通过同一暂停安全状态机映射到 Action.Special.BOMB：等待冷却 -> 调用一次 stateControl.unpause(0) -> 以只读方式等待节拍窗口 -> 调用一次 gameInput.add(Action.Special.BOMB, playerID) -> 观察回合 -> stateControl.pause(0)。没有任意动作 id/int；额外字段为 invalid_arguments。
- 结果：{accepted:true,paused:true} 或 {accepted:false,reason:'input_rejected',paused:true}。accepted 表示 Input.add 已把普通动作排入队列；重新读取 state/view/inventory。源码：Bomb 设置 itemCastOnUse SpellcastBomb；registerBombSpell 在其节拍引信后生成 BombLit。实机观察：inventory 被消耗，效果前存在 hp1 的 BombLit，随后引信结束后 BombLit 消失且周围墙格变为 floor。桥不赋值任何游戏字段。

### get_known_map（服务器本地、只读；params {}）；MCP 工具 nd_get_known_map
- 有界的内存 ExplorationLedger，只由本 MCP 服务器进程中经过验证的 get_view 快照供给。明确不是权威数据（authoritative:false）；从不存储 unknown。在每个坐标合并最新的非 unknown kind（容量 2048）；返回 tiles、tile_count、counts、identity{level_number,floor,zone}、last_observed_turn_id、observations、last_reset_reason、reset_count、truncated、frontier_hints（有界 128、已排序）、frontier_count、frontier_truncated、note。plan_path/move_to 不会使用它，它也不能替代新视野。在首次观测、离开对局、level/floor/zone 身份变化或回合回退时重置；局外的 get_view/get_state 也会清空它。离开后：tile_count 0，last_reset_reason 'not_in_run'，reset_count 1。提示仅为可能的前沿坐标。

### 扩展后的 set_setting / get_settings 白名单
- get_settings 现在返回 writable:['music_volume','sound_volume','vsync']，以及同样固定顺序的四项设置：music_volume（audio.music.volume）、sound_volume（audio.sound.volume）、framerate_limit（display.framerate）、vsync（display.vsync）。framerate_limit 保持只读。sound_volume 接受 [0,1] 上按 0.05 网格取值的有限 JSON 数字，与 music_volume 相同；vsync 只接受 JSON 布尔值（不是 0/1/'true'）。相同流程：settingsStorage.get、用户作用域校验、set(LOCAL)、读回、saveToFile、读回、失败时恢复。只接受固定名称/语义键；绝不接受任意键/文件。无效 params 在邮箱之前失败。vsync 防护是在一次真实失败后修复的：合法的 false 选择曾被“取真值 or”的惯用法转成 nil；现在两种布尔选择都能识别。

### 第 7 阶段验证说明（已完成）
- 真实的 DSH 托管循环（最终游戏 v4.2.1-b5713，随机种子 2047203660）：在 (0,0) turn63 暂停，新视野有 81 个格子；只在 floor 上规划的路径 up,up,right,right,right,right 到达 (4,-2)；DSH move_to reached:true，用时 3087 ms，六个已接受步骤，最终 x4,y-2,turn157,hp6。炸弹之后，新视野和前往 (4,-3) 的规划穿过被爆炸打开的地板；DSH move_to reached:true，用时 1604 ms，四个已接受步骤，最终 x4,y-3,turn345,hp6。前后截图一致。（随后为截图而恢复/重新暂停的读取得到 turn376 等；current_turn_id 是高频全局计数器，不是动作计数。）
- 由 DSH 测试 plan_path：当前格给出 0 步；墙给出 target_not_floor+wall_or_obstacle；unknown 给出 target_not_floor+unknown；视野外给出 target_outside_view；浮点数给出 invalid_target。对这四种情况调用 move_to 都没有发送输入（前后 run_steps 请求计数均为 4），状态保持 x4,-3 turn376。在 9x9 视野中不存在需要 >8 步的实机目标：上限拒绝仅由单元测试覆盖，未在实机中触发。没有实机 out_of_bounds 格，也没有实机 stopped:true 的 run_steps；这些属于源码/单元测试覆盖，不声称在实机中观察到。
- 炸弹前的 get_inventory：Bomb/WeaponDagger/ShovelBasic；bomb 槽位 count1,item_ids[2]；总数为 3。DSH use_bomb -> accepted:true,paused:true，用时 150 ms，状态 turn204 x4,-2。之后的 view 显示 BombLit id102 位于 (4,-2)，hp1/max_hp1；inventory 总数 2，equipment_total 2，bomb 槽位 count0,item_ids[]。经过三次普通向左步骤后：BombLit 消失，hp6 未变，查看相同坐标显示 (3,-3),(4,-3),(5,-3),(5,-2),(3,-1) 处 wall_or_obstacle->floor，以及 (5,-4) 处 unknown->wall_or_obstacle。真实观察到的游戏效果；不声明战斗安全。
- 离开后：tile_count 0，observations 0，last_reset_reason not_in_run，reset_count 1。get_state/get_view/get_inventory 返回 {in_run:false}；plan_path 返回 reachable:false，reason 为 not_in_run；move_to/use_bomb/run_steps 返回安全的 not_in_run 工具错误。冒烟客户端预期全部 14 个名称和三个可写设置；300ms 无游戏超时通过。
- 设置实机测试：初始 music_volume0、sound_volume0.4、framerate_limit120、vsyncfalse。DSH 随后将 sound_volume 从 0.4->0.55->0.4，设置文件第 43 行与 get_settings 一致；设置 music 是第 6 阶段的事。修复后 vsync false->true->false，文件第 134 行与 get_settings 一致。无效名称/类型/范围返回本地错误；get_settings 未变。最终值已恢复；游戏留在大厅；本项目没有编辑原始配置。第一次 vsync 尝试因我们的 false-or-nil 缺陷而以 settings_contract 失败；重新加载后第一次 get_settings 超时，因为 readAllowlistedSettings 被意外移除；两个修复均已测试并重新加载。这些是桥缺陷，不是游戏限制。
- 最终验证：python -m unittest discover -s tests -> 68 个测试通过（42 基线 + 11 规划 + 15 第 7 阶段服务器）；py_compile OK；通过游戏 lua51.dll 的 Lua 语法 OK；严格预检 errors0 warnings0。最终交付版/实机版 main.lua SHA-256 7DF2C588B6C50A076C23B4BF9DC6594C670994D02CE5CA5DB07F6C2E0FCC70BC（两者相同）；server.py CD70399FC0B0F4978D1D3C097C225CFDFA7A11BD8F5CC86EB854AFA5D9581AED；planning.py 7486CB915CC9FC38ADD823CD557610EF1DAD0081E383360AF02C41E8063F8023。DSH 连接器健康：Host 已注册 14 个工具。游戏留在大厅，NecroMCP 已启用；旧 NecroStorageProbe 已禁用。仅本地单人；不声明多人/回放安全。

## 第 23 阶段增补 — v0.3.0 API 家族接口面（协议 v1 增量）

**状态：** 2026-12-19 完成源码审阅、单元/契约测试，并用合成 Lua fixture 跑过；**本轮没有在真实游戏中实机测试**。线协议仍是版本 1：没有新增文件、请求、传输或信封字段。外部 MCP 服务器现在暴露 41 个工具：第 7 阶段的 14 个，加 27 个新的 API 家族工具。每个工具名现在都以 nd_ 开头（破坏性重命名；旧别名全部移除）。邮箱裸方法名是去掉 nd_ 的 MCP 工具名，例如 nd_get_music → get_music。原有 14 个方法保留旧裸名与形状。

### 新方法（27 个，按家族）

| 家族 | 裸方法名（MCP 名 = nd_ + 方法） |
|---|---|
| 音乐 / 节拍 / 时间缩放 | get_music, get_beat, get_time_scale |
| 自动存档 / 过场 / 角色选择 | get_autosave, get_cutscene, skip_cutscene, get_character_select |
| 聊天 / 屏蔽名单 | get_chat, get_blocklist |
| 会话 / 玩家 / 实例 / 本地合作 | get_session, list_players, get_instance, set_local_coop_count |
| 排行榜 / 统计 / 回放 / 地牢 | get_leaderboard_summary, get_personal_stats, list_replays, list_dungeons, get_win_streak |
| 本地化 / 菜单 | list_languages, translate, get_menu |
| Mod / DLC / 关卡 | list_mods, get_mod, get_content_availability, get_level_info, get_level_plan |
| 对局总结 | get_run_summary |

所有参数的默认值、范围与上限在 necrodancer_mcp/v03_tools.py；带每个工具返回与限制的说明见 docs/v03-tool-families.zh-CN.md。每个新工具都是 additionalProperties:false。错误类型、额外键和越界整数在本地以 invalid_arguments 失败，不发出邮箱请求。成功时仍是同样的 success 信封，result 是 JSON 对象；可选缺失值可省略或为 null。缺少游戏模块报 api_unavailable；摘要/可用性检查无数据时，handler 返回文档写明的 available:false，不编造字段。结果一般不引入上述以外的线级错误码。

### 有护栏控制：skip_cutscene（MCP 工具 nd_skip_cutscene；params {}）

- 仅当 singlePlayer.isActive() 为 true、cutscene 模块报告 isActive() 为 true 且 isFinished() 不为 true、replayPlayer.isActive() 不为 true 时允许。否则返回结构化错误：not_local_single_player（非本地/回放状态）或 no_active_cutscene（没有未结束的活跃过场）。
- 在 pcall 中以无参形式调用 cutscene.skip()。其底层 PlayerList.setAttribute 即使已发出请求也返回 nil，所以成功返回 {requested:true}，而不是用真假返回值判定。轮询 get_cutscene 验证。没有场景参数、abort 标志或跳转位置。

### 有护栏控制：set_local_coop_count（MCP 工具 nd_set_local_coop_count；params {count:1..4}）

- 仅在本地单人大厅允许：singlePlayer.isActive() true、gameState.isInLobby() true、没有待处理的游戏状态转换、不是重复/在线会话。拒绝：not_local_single_player、not_in_lobby、busy（模块缺失时还有 api_unavailable）。
- 若 localCoop.getLocalPlayerCount() 已经等于 count：返回 {requested, before, dispatched:false, already_at_count:true}，不调用。否则在受保护调用 localCoop.setPlayerCount(count, nil) 后返回 {requested, before, dispatched:true}。操作是异步的；dispatched 不是 applied 确认。轮询 get_session（本地玩家/合作数量）。局内加人会只增加旁观者，因此不会允许。不要自动重试。

### 只读家族

- 其余 25 个新工具只读家族参考中列出的公开值：音乐状态与上限（layer count ≤32）、节拍快照（仅局内；绝不惰性创建 beatmap）、时间缩放（≤16 region）、自动存档谓词、过场状态、角色选择状态、聊天（limit 1–50，默认 20）、屏蔽名单（1–200，默认 50）、会话/玩家/实例上下文、排行榜上下文与已缓存分数（targets ≤32）、个人统计、回放头（≤50，默认 20）、地牢头（≤50，默认 20）、连胜状态、语言/翻译（keys 1–20，每个 ≤200 字符，text 上限 1000）、安全菜单条目（limit ≤20）、Mod（limit ≤50，query ≤100）、DLC 快照、当前关卡信息与关卡规划（limit ≤20）、对局总结。它们不发送输入、不调用 mutator。读取仍可能返回 available:false、failure 或 truncated:true 的对象。

### 证据边界

- 83 个 Python 标准库测试通过（原 68 个 + v0.3.0 契约/模块测试），全部 10 个 Lua 文件通过 Lua 5.1 语法编译。合成 fixture 触达全部 27 个 handler，并跑过两条护栏路径。本轮没有这 27 个工具的真实游戏、菜单、聊天、网络/平台存档或控制效果观察。请把数据当作源码审阅过的 API 快照，不是实机确认结果。细节见 docs/v03-tool-families.zh-CN.md。

## 第 24 阶段增补 — v0.4.0 只读诊断（协议 v1 增量）

**状态：** 已完成源码审阅与单元测试；九个方法也在 2026-12-19 的暂停、恢复本地单人运行中实机调用，并经过两轮 live-test → fix。线协议不变（版本 1）：没有新增文件、请求类型、传输、信封字段或状态修改方法。服务器现在暴露 50 个 nd_* 工具：14 个核心工具、27 个 v0.3.0 API 家族工具和 9 个 v0.4.0 诊断。MCP 工具名是 nd_ 加邮箱裸方法名。

### 新增裸方法

无参数：get_debug_state、get_performance、get_state_control、get_window_state、get_input_state、get_sync_state、get_replay_state。

仅可选 limit：get_profiler {limit: 整数 1–20，默认 5}；read_log_tail {limit: 整数 1–100，默认 20}。只允许这些字段；Python 校验会在发邮箱请求前以 invalid_arguments 拒绝额外键、把布尔当数字以及越界整数。邮箱层面，未知属性是 invalid_params，缺少模块是 api_unavailable。成功仍是相同的 success 信封与 result 对象。

### 契约

- 九个 handler 全部 getter-only。它们不执行 debug 命令或 Lua、不打开/关闭控制台、不切换 overlay、不启停/清空 profiler、不改变窗口焦点、不注入输入、不请求 rollback/resync、不加载 replay，也不修改日志。
- 源 getter 为 nil 或不可用时，可选字段会省略。两次调用之间的快照会变化。标志不是调用 mutator 的许可：没有新增 setter 或命令端点。
- 有界输出：get_profiler 返回日志最后 limit 条、全日志的 sample_count/number_count/log_count 与 truncated；read_log_tail 在内部读完整日志后返回 line_count/returned/truncated/clipped 与 lines [{number,text(≤500 字符),clipped}]。逐字段说明、上限与证据见 [v0.4.0 只读诊断](v04-tool-families.zh-CN.md)。

### 由实机证据修正的形状

- get_performance.render_performance 从 getter 的交替标签/值数组解码为命名对象（实机 23 个名字；最多配 48 项），不是整数键的原始数组。
- get_input_state.any_key_pressed 在 input.anyKeyPressed() true 时为 true，否则从 pressed_keys 是否非空推导（普通实机帧该 getter 返回 nil）。held_keys 与 pressed_keys 是不同的快照；pressed_keys 是瞬时的。实机检查中按住 Shift 时它不在 held_keys 里。
- read_log_tail 报告 returned = #lines，并不把结尾换行算成多出的空行。

### 证据边界

修正后九个方法在暂停的本地运行中全部返回成功。get_profiler 是在性能记录关闭时观测的（log_count:0）；get_replay_state 只在未激活时观测。激活 profiler 记录、激活 replay 分支与不常见可用性路径仍只有源码/单元测试证据。没有新增状态修改接口。完整结果与事实来源见 [v0.4.0 只读诊断](v04-tool-families.zh-CN.md)。

## 第 25 阶段增补 — 视图半径、具名动作与 DebugCommand（协议 v1 增量）

**状态：** 2026-12-19 已完成实现与单元测试；实机调用与边界记录在维护者 research 记录和下方摘要中。线协议仍为版本 1，旧结构保持有效。MCP 工具面现在共 51 个：13 个核心（独立炸弹工具已移除）、27 个 API 家族、9 个诊断和 2 个 DebugCommand 工具。

### 增量的视图与动作参数

- `get_view` 接受可选 `radius`：整数 1–8（默认 4）。视图是以玩家为中心的正方形，边长 `2*radius+1`（最多 17×17 = 289 格），仍受游戏可见性检查。返回的 `view.radius` 等于请求的半径。`include` 只属于 MCP：它是服务器端投影（`tiles`、`entities`、`resources` 的非空无重复子集）；直接邮箱调用只发 `radius` 或 `{}`。服务器先校验完整快照并更新已知地图账本，然后才投影。非法半径在邮箱层返回 `invalid_params`，在 Python 层返回 `invalid_arguments`，且不发送请求。
- `act` 在其原有 `direction` 参数中接受 11 个具名动作 token：`up`、`down`、`left`、`right`、`wait`、`bomb`、`item_1`、`item_2`、`spell_1`、`spell_2`、`throw`。对应四个 Direction 与 `Action.Special` 值 IDLE(0)、BOMB(11)、ITEM_1(9)、ITEM_2(10)、SPELL_1(13)、SPELL_2(14)、THROW(12)。MCP 的 `nd_act` 现在接受 `{"action": token}`，或仅对方向兼容旧 `{"direction": token}`。仍只是一次 `gameInput.add` 调用，不是暂停安全路径，也不接受任意 action-id 整数。
- 裸邮箱方法 `bomb` 与 MCP 工具 `nd_use_bomb` 已移除。用 `act {"direction":"bomb"}`（或 `nd_act {"action":"bomb"}`）替代。旧的暂停安全炸弹状态机源码仍在内部，但 MCP 工具面无法到达。

### 新的裸方法（均为增量，不求值任意 Lua）

| 裸方法 | MCP 工具 | 参数 |
|---|---|---|
| `list_debug_commands` | `nd_list_debug_commands` | 恰好 `{}` |
| `run_debug_command` | `nd_run_debug_command` | `{name: string, args?: array}`；name 满足 `^[A-Za-z_][A-Za-z0-9_]{0,95}$`；0–16 个 args；默认 `[]` |

`list_debug_commands` 返回 `{command_count, commands:[{name, params?}], note}`：`necro.debug.DebugCommands.commands` 的直接函数项（已排序），可用时附带来自 `DebugUtilities.getParameterNames` 的最多 16 个参数提示。仅通过 `event.debugCommand` 注册的命令可按名调用，但不能在此枚举。该调用只读。

`run_debug_command` 首先要求 `necro.debug.DebugEval.isEnabled()`——与 Shift+F4 相同的门控。控制台禁用时返回 `debug_console_disabled` 且不执行任何操作。门控开启时，它镜像控制台的会话标志：调用 `remoteSettings.setLocalOverrideValue("debugConsole.used", true)` 并尝试上传，因此本次会话的排行榜失效；然后在 `pcall` 内调用 `commandsTable[name](unpack(args,1,#args))`。成功返回 `{ok:true,name,args_count,result_type,leaderboard_disabled:true}`，并且只在 number/boolean 或截断到 400 字符以内的字符串时附带 `result`。错误：`invalid_params`、`api_unavailable`、`debug_console_disabled`、`unknown_command`、`debug_command_failed`、`internal_error`。不接受 Lua 源码字符串，这不是求值器。调用者必须用 state/view/inventory/log 读取验证效果，不得声称多人或回放安全。

### 证据边界

91 个 Python 标准库测试通过（含新 view/action 与 v0.5 契约）。Lua 模块通过 Lua 5.1 语法解析。细节见 [视图、动作与 DebugCommand 参考](v05-tool-families.zh-CN.md) 与 [CHANGELOGS.zh-CN.md](../CHANGELOGS.zh-CN.md)。API 家族工具仍只有源码/单元测试证据；九个诊断的证据边界见第 24 阶段，未改变。
