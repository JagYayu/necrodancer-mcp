# NecroMCP v0.3.0 — API 家族工具参考

> **历史快照（v0.3.0）。** 下面的数量与“未实机测试”的证据说明描述的是该版本。后续 v0.5.0 有 51 个工具、91 个测试；见 [视图、动作与 DebugCommand 工具](v05-tool-families.zh-CN.md) 和 [README](../README.zh-CN.md)。

**简体中文** · [English](v03-tool-families.md) · [README](../README.zh-CN.md) · [Agent 操作手册](agent-playbook.zh-CN.md) · [邮箱协议](mailbox-protocol.zh-CN.md) · [文档索引](README.md)

本页记录 **NecroMCP v0.3.0 新增的 27 个 API 家族工具**。它们与 14 个核心运行控制工具一起，构成 **41 个 `nd_*` MCP 工具**。外部工具名是 `nd_` 加邮箱裸方法名（例如 `nd_get_music` → `get_music`）。协议仍是邮箱版本 1，沿用相同的 JSON-RPC、响应信封与超时规则。

> **证据边界。** v0.3.0 的增补在游戏 v4.2.1-b5713 快照上做过源码审阅、单元/契约测试，并用合成 Lua fixture 跑通。**本轮没有在真实游戏里实机测试这些新工具。** 字段是否存在会随对局状态、Mod 与平台存档变化；`available:false` 不是成功，可用性标志也不是承诺。

## 一览

| 数量 | 含义 |
|---|---|
| 41 | v0.3.0 的 MCP 工具总数（14 核心 + 27 API 家族） |
| 31 | 标注只读的工具；读取调用从不发送玩家输入 |
| 27 | 新 API 家族工具：**25 只读 + 2 个有护栏控制** |
| 2 | 新控制：`nd_skip_cutscene`、`nd_set_local_coop_count` |
| 1 | 邮箱协议版本；没有新 wire 文件或请求类型 |

## 共同约定

- **仅本地单人。** 本页任何工具都不声明多人或回放安全。部分读取工具会报告当前客户端或网络上下文，但这不代表桥接变成网络/远程控制服务。
- **参数在本地校验。** 每个 schema 都有 `additionalProperties:false`；额外键、错误 JSON 类型和越界数字都会在发出邮箱请求前返回以 `invalid_arguments:` 开头的工具错误。省略的可选字段有下文写明的默认值。
- **只读意味着不调用改变状态的方法。** 读取器只读下面列出的公开值；不调用菜单回调或 mutator。数组与文本有硬上限，来源有提供时报告截断。可选项在 nil 时可能省略或为 `null`。
- **两个新控制范围很窄。** `nd_skip_cutscene` 只对进行中且未结束的过场发出是/否请求；`nd_set_local_coop_count` 只是大厅中的异步人数请求。二者都不接受场景参数、命令字符串、任意 action id 或任意状态字段。控制调用后请重新读状态；`requested`/`dispatched` 不是已完成的证据。
- **缺数据不编造。** 缺少游戏模块会返回 `api_unavailable` 工具错误；缺少结果/摘要的地方会按文档返回 `available:false`。部分平台存档延迟加载的值在就绪前可能确实不可用。
- **超时后先重读状态，不要盲重发**，与所有 NecroMCP 工具一致。

## 1 · 音乐、节拍与时间缩放（3）

| 工具 | 参数 | 返回 / 说明 |
|---|---|---|
| `nd_get_music` | 无 | 在菜单或对局中均可。返回 active、白名单的标量曲目参数、layer count 与最多 32 个 layer（类型 mask/name、volume、time offset、file basename）、当前与原始音乐时间、长度、循环、音高、音量与淡入淡出标志。绝不返回音频 handle、filter、beatmap 或原始表，也绝不调用 `soundtrack.getTrack`（它是 selector）。没有活跃曲目时 `{in_run, active:false}`。 |
| `nd_get_beat` | 无 | 仅局内；局外直接返回 `{in_run:false}`，不惰性创建 beatmap。读取现存本地 Beatmap 实例：current/music beat、fraction、阈值/时间、early/late/overdue 标志、rhythm 标志、公开计数、audio latency/drift。快照不是“下次输入必落在节拍窗口”的保证。 |
| `nd_get_time_scale` | 无 | 仅局内。返回 `getTimeAndScale(music.getRawTime())` 的当前 scale、房间 tempo 倍率、最多 16 个复制的标量 region 与 scale point 数量。无限时长的 region 返回 `duration_s:null`、`infinite:true`。不返回 live region table，不调用任何 scale mutator。 |

## 2 · 自动存档、过场与角色选择（4）

| 工具 | 参数 | 返回 / 说明 |
|---|---|---|
| `nd_get_autosave` | 无 | 只读谓词：mode name、`saved_session_available`（仅云检查）、`restore_pending`、`suspend_pending`、`loading`、`current_session_savable`、`current_session_corrupted`。绝不读取/写入/备份/删除存档。 |
| `nd_get_cutscene` | 无 | 菜单或对局皆可的安全快照：active、name、playing、pending、finished、duration、playback time、fade factor。nil 字段报为 null。不会触发所选过场。 |
| `nd_skip_cutscene` | 无 | **有护栏控制。** 需要本地单人在运行、有活跃且未结束的过场、且没有活跃的回放播放。在受保护调用里执行无参 `cutscene.skip()` 并返回 `requested:true`；用 `nd_get_cutscene` 轮询确认。否则返回结构化错误：`not_local_single_player` 或 `no_active_cutscene`。不接受场景参数、跳转位置或任意 skip 目标。 |
| `nd_get_character_select` | 无 | 只读：open、selected_character、preferred_character（可空字符串）与 spectating（bool）。绝不开/关选择器，也不写入 preferred character。 |

## 3 · 聊天与屏蔽名单（2）

| 工具 | 参数 | 返回 / 说明 |
|---|---|---|
| `nd_get_chat` | `limit` 整数 1–50，默认 20 | 聊天框标志，加上 count、最多 limit 条 history、truncated。每条记录只含 name、text（有上限）、player_id、turn_id、badge name。本地单人的聊天历史通常隐藏/为空。绝不开聊天框或发消息。 |
| `nd_get_blocklist` | `limit` 整数 1–200，默认 50 | count、被屏蔽记录（platform_id、name、timestamp、native_id）、truncated。只读：没有添加/移除屏蔽名单的工具。 |

## 4 · 会话、玩家、实例与本地合作（4）

| 工具 | 参数 | 返回 / 说明 |
|---|---|---|
| `nd_get_session` | 无 | 菜单、大厅、对局皆可的统一白名单快照：游戏阶段标志、session mode/run id/level count、client 连接标志/socket type、server socket 状态、本地单人标志、本地 player id 与 co-op 数量、session metadata（仅公开同步字段）、标量 room attribute 与可选季节信息。不含 secret 或原始 attribute dump。 |
| `nd_list_players` | `include_disconnected` 布尔，默认 false | `local_player_id`、`host_player_id` 与有界 player 记录：player_id、name、connected、logged_in、is_host、is_local、is_ready、is_spectating、character、local_coop_parent_id、local_coop_number、controller_id、latency_ms（不可用时 null）。无原始玩家 attribute。 |
| `nd_get_instance` | 无 | 本窗口的多实例身份：multi_window_supported、is_duplicate、duplicate_index、is_embedded、parent_player_id、session_uid、single_player_active、client/server socket type name。多实例是离线本地多人测试特性（Shift+F5 debug）；本工具**不会**创建或关闭窗口。 |
| `nd_set_local_coop_count` | `count` 整数 1–4（必填） | **有护栏控制，仅大厅。** 拒绝在线、重复窗口与局内状态；护栏错误含 `not_local_single_player`、`not_in_lobby`、`busy`。数量相同返回 requested、before、dispatched:false、already_at_count:true。否则发出异步请求并返回 dispatched:true；这表示尚未 applied。用 `nd_get_session` 的 local player/co-op 数量轮询；不要盲重试。局内增加只会变成旁观者，因此这里拒绝。 |

## 5 · 排行榜、统计、回放与地牢（5）

| 工具 | 参数 | 返回 / 说明 |
|---|---|---|
| `nd_get_leaderboard_summary` | `character` 可选字符串 1–64 字符 | 只读，最多 32 个 target：available、character、targets（id、name、ranking mode、flags、cached score、可选解码的 speedrun time 或 deathless streak）、truncated、failure。省略 character 保留默认 mode context。提供时须精确匹配可玩角色类型名。绝不提交、更新或写入榜分。 |
| `nd_get_personal_stats` | 无 | 每个可玩角色的 name，加上 `PersonalStats.get` 的原始 D/T/W 值：depth_clear、speedrun_time、deathless_wins（缺失为 null）。T/W 是原始存储键，不承诺是秒数或当前连胜。不调用 setter 或在线 updateMode。 |
| `nd_list_replays` | `limit` 1–50 默认 20；`category` 可选 ≤100 字符 | 返回 categories、total_files、truncated 与回放头部元数据：filename、index、timestamp、version、context 白名单（game_mode、characters、victory、zone、floor、duration、score）。绝不加载、收藏或删除回放，也绝不读 `.data` 负载。 |
| `nd_list_dungeons` | `limit` 1–50 默认 20 | 仅本地自定义地牢头部：name、title、has_custom_rules、multiplayer、白名单 workshop metadata。损坏项标为 `unreadable`。绝不写入、删除、上传或截图。 |
| `nd_get_win_streak` | 无 | 从公开 getter 返回 active、leaderboard_id、is_local、streak、valid、warning、lobby_grace；延迟加载的平台存档未就绪时返回 `available:false`。绝不写平台数据或触发事件。 |

## 6 · 本地化与菜单数据（3）

| 工具 | 参数 | 返回 / 说明 |
|---|---|---|
| `nd_list_languages` | `include_metadata` 布尔，默认 true | `selected`（raw session translation id，可空）、已加载语言 id 和有界语言列表：id、builtin、name、iso、author、current。包装 `Translation.list()` 并补上合成的内置 `en_US`。绝不换语言或重载资源。 |
| `nd_translate` | `keys` 数组，1–20 个非空字符串，每个 ≤200 字符（必填） | 在已加载语言中调用 `Localization.get(key,nil)`：返回 loaded 与逐 key 结果及 text（缺失 null，最多 1000 字符并带 truncated 标志）。不格式化占位符，不接受语言参数。 |
| `nd_get_menu` | `include_entries` 布尔默认 true；`offset` ≥0 默认 0；`limit` 1–20 默认 20 | 无菜单打开时返回 `open:false`。否则 current/non_popup/popup 名、selection、selected_id、标量 selected_label、text_entry_active、mouse_control_active、system_ui_pending、count 与一页安全 entries。label 仅标量字符串才返回；disabled/selectable 仅在显式为 false 时出现。绝不调用 entry callback 或改变菜单状态：这是数据，不是菜单自动化。 |

## 7 · Mod、DLC 与关卡数据（5）

| 工具 | 参数 | 返回 / 说明 |
|---|---|---|
| `nd_list_mods` | `scope` loaded\|all\|unloaded（默认 loaded）；`query` 可选 ≤100 字符；`offset` ≥0；`limit` 1–50 默认 20 | scope、分页前 total、loaded_count、pending_changes，以及 name、display_name、version、package、priority、activated；可选 asset_mods 名称。query 不区分大小写匹配 name/display_name。无加载/卸载/更新/优先级操作。 |
| `nd_get_mod` | `name` 字符串 1–128（必填） | 未知名称 `found:false`；否则 loaded、activated、priority、version、package、display_name、namespace、author、description（有上限）、synchrony_version、tags、dependency/dependee 名称。无路径或任意 info 表。 |
| `nd_get_content_availability` | 无 | 从 `GameDLC` getter 缓存的快照：固定 ids Amplified、Coldsteel、Goldman、Rift、Synchrony，字段 id、title、installed、owned、purchasable、loaded；并附派生 amplified/synchrony availability 与 texture flags。它只是会话快照，不是实时商店检查；无网络调用。 |
| `nd_get_level_info` | 无 | 仅局内；局外 `in_run:false`。白名单 CurrentLevel 标量：number、zone、depth、floor、loop_id、name、music、boss_type、seed、sequential_number 与布尔谓词（is_regular_floor、is_boss、is_final、is_run_final、is_loop_final、is_safe、is_procedural）。不返回 mode 对象或玩家选项。 |
| `nd_get_level_plan` | `offset` ≥0 默认 0；`limit` 1–20 默认 20 | 需要局内 level sequence；返回 available、loop_id、total、offset、limit、truncated 与一页白名单 planned level（number、type、zone、depth、floor、boss、loop_id、is_final、is_loop_final、seed、mode_id）。不暴露 runState 或玩家选项。规划进行中快照可能增长。 |

## 8 · 对局总结（1）

| 工具 | 参数 | 返回 / 说明 |
|---|---|---|
| `nd_get_run_summary` | `scope`：pending\|decisive\|final（默认 pending） | 没有 summary → `available:false` 和所请求的 scope。否则返回白名单标量：scope、level、turn_id、victory、duration_seconds、score、可选 killer_name/killer_type、player_id。绝不关闭、显示或改变界面。确切生命周期时机仅源码审阅。 |

## 与旧 14 工具文字的关系

历史 Phase 5–7 协议附录仍描述它们记录的里程碑（Phase 7 末尾 14 个工具，当时 68 个测试）。那是历史，不是现况。v0.3.0 在两份协议文中都加了增量附录；本页是 27 个新工具的详细参考。不再保留旧 `necrodancer_*` 工具别名；所有旧工具现在也以 `nd_` 开头。

## 已做的验证

- Python：**83** 个标准库测试通过。覆盖原有契约、41 个名称的工具面、本地参数校验、默认值/上限、read/write 标注、分发到裸方法以及 Lua 模块无顶层副作用的不变量。
- Lua：10 个文件全部通过 Lua 5.1 语法编译。每个新 handler 都在自动 stub fixture 中可达（27/27），并在覆盖全部家族的富 happy-path fixture 与两个护栏路径中跑过。这些是**合成**测试，不是实机测试。
- Python 性能：已优化 `docs.py`、`source.py`、`wiki.py`、`sectiontext.py` 热路径并做输出等价检查；skill 侧细节不在本仓库。
- 未实机验证：getter 返回的真实数据、可用性标志、平台存档值、护栏、两个控制对游戏状态的实际效果。游戏更新后需重测。

## 事实来源

- [`necrodancer_mcp/v03_tools.py`](../necrodancer_mcp/v03_tools.py)：工具名、title、描述、参数 schema、上限与 annotations 的规范。
- [`deliverable/NecroMCP/scripts/necromcp/v03_readers.lua`](../deliverable/NecroMCP/scripts/necromcp/v03_readers.lua)：27 个 handler 与护栏。
- [`necrodancer_mcp/server.py`](../necrodancer_mcp/server.py)：注册定义并把 `nd_*` 分发到邮箱。
- [`docs/mailbox-protocol.zh-CN.md`](mailbox-protocol.zh-CN.md) § 第 23 阶段增补：线协议摘要；`research/necromcp-v03/`（维护者私有调研笔记，不随仓库发布）：调研与合成 fixture。