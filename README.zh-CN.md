<div align="center">

<img src="docs/assets/necromcp-banner.svg" alt="NecroMCP — 面向 Crypt of the NecroDancer 的本地单人桥接" width="100%" />

[![Version](https://img.shields.io/badge/version-v0.4.0-2563eb.svg)](https://github.com/JagYayu/necrodancer-mcp/releases/tag/v0.4.0)
[![Game snapshot](https://img.shields.io/badge/game-v4.2.1--b5713-8b5cf6.svg)](#兼容性与验证)
[![Transport](https://img.shields.io/badge/MCP-stdio-2d79c7.svg)](#工作原理)
[![Tests](https://img.shields.io/badge/tests-87%20passing-22c55e.svg)](#开发)
[![Scope](https://img.shields.io/badge/scope-local%20single--player%20only-d97706.svg)](#安全模型)
[![License](https://img.shields.io/badge/license-WTFPL-16a34a.svg)](LICENSE)

[English](README.md) · **简体中文** · [Agent 操作手册](docs/agent-playbook.zh-CN.md) · [邮箱协议](docs/mailbox-protocol.zh-CN.md) · [文档索引](docs/README.md)

</div>

---

NecroMCP 是给 **Crypt of the NecroDancer + Synchrony** 用的一套小型游戏内 Mod 加本地 stdio [Model Context Protocol](https://modelcontextprotocol.io/) 服务器。它让 AI 读取本地单人局的**可见范围视图**、暂停、查看背包、规划一条短路线，并通过游戏自身的输入管线发送普通玩家输入——不修改实时内存或游戏字段。**v0.4.0** 新增 9 个只读诊断：debug/错误门控、性能、profiler 日志、状态控制权限、窗口与输入、同步、replay 状态，以及有界的游戏日志尾部。**50** 个工具都保留 `nd_` 前缀：14 个核心工具、27 个 v0.3 API 家族工具（25 个只读、2 个有护栏控制），再加上这 9 个 v0.4 诊断。

> **范围：** 仅本地单人。已在 Windows、游戏 **v4.2.1-b5713**、**Synchrony 4.2.1** 上测试。它不是通用 modding API，不承诺多人游戏或回放安全。

## 为什么是 NecroMCP

| 提供的能力 | 刻意不做的能力 |
|---|---|
| 以玩家为中心、半径 4 的 9×9 视图，格点分类为 `floor`、`wall_or_obstacle`、`hazard`、`item`、`unknown`、`out_of_bounds` | 读取隐藏地图内存或揭开未探索的地图 |
| `get_state`、`get_inventory`、`get_settings`，以及有界的内存 `get_known_map` | 直接赋值实时位置、HP、敌人、世界或回合字段 |
| 暂停安全的 `step` / `run_steps`，以及最多 8 步可见地板的 `plan_path` → `move_to` | 替你开始一局、自动化菜单，或承诺战斗安全 |
| 4 个白名单设置：3 个可写——`music_volume`、`sound_volume`、`vsync`；`framerate_limit` 只读 | 接受任意设置键、任意 action id 或任意 Lua |
| 一个具名特殊动作 `nd_use_bomb`（正常 `Action.Special.BOMB`） | 暴露任意 action-id 整数或作弊控制台 |
| 只读为主的家族数据：音乐/节拍/时间缩放、会话/玩家、聊天历史、语言/菜单、统计/回放/地牢、Mod/DLC/关卡与总结 | 发送聊天、加入屏蔽名单、提交榜分、加载回放数据、切换语言、打开菜单、加载/卸载 Mod |

**核心思路：** 观察是只读的；对局中的一切改变都走普通玩家输入或明确的白名单用户设置。返回的 `accepted` / `paused` 只说明输入被接受了——要读取状态，才知道实际发生了什么。

## 工作原理

```mermaid
flowchart LR
    A["MCP 宿主 / AI"] -->|"stdio · JSON-RPC"| B["necrodancer-mcp<br/>Python 服务器"]
    B -->|"原子写入 request.json"| C[("文件邮箱<br/>%LOCALAPPDATA%/NecroDancer/NecroMCP")]
    C -->|"response.json"| B
    C --> D["NecroMCP Lua Mod<br/>在 event.tick 轮询"]
    D -->|"普通游戏输入"| E["本地单人对局"]
    E -->|"可见游戏状态"| D
```

1. **Python MCP 服务器**——`necrodancer_mcp/server.py` 通过 stdio 上的逐行 JSON-RPC 提供 50 个 `nd_*` 工具（14 个核心控制/读取工具，`v03_tools.py` 中的 27 个 v0.3.0 API 家族工具，以及 `v04_tools.py` 中的 9 个 v0.4.0 只读诊断）。它校验参数，并执行本地的确定性 BFS（`planning.py`）。它是同步、单请求服务器：不流水线处理，同一个邮箱也不要启动第二个服务器。
2. **文件邮箱**——通过 `Storage.new("NecroMCP", Storage.Location.USER_DATA_TRANSIENT, false)` 位于 `%LOCALAPPDATA%\NecroDancer\NecroMCP`。客户端先写 `request.json.tmp`，再原子重命名为 `request.json`；桥接以同样方式发布 `response.json`。它是协议通道，不是游戏日志。
3. **游戏内 Lua Mod**——`deliverable/NecroMCP/scripts/main.lua` 是 40 行的启动胶水。实现拆在 `deliverable/NecroMCP/scripts/necromcp/` 下的无副作用工厂模块中（protocol、context、readers、settings、actions、control、requests、mailbox，以及 `v03_readers`、`v04_readers`）。只有启动文件注册唯一的 `event.tick` 邮箱轮询。暂停安全操作会等待可控制状态与合法节拍窗口，通过 `Input.add` 发送普通输入，观察回合，然后再次暂停。完整的 v1 协议见 [docs/mailbox-protocol.zh-CN.md](docs/mailbox-protocol.zh-CN.md)。

运行时只需要 Python 标准库。安装包提供 `necrodancer-mcp` 命令入口。

## 快速开始

### 环境要求

- **Windows**，游戏 **v4.2.1-b5713** 与 Synchrony **4.2.1**（已测试的快照）。
- **Python 3.11+** 与 [uv](https://docs.astral.sh/uv/)；也可以用 `pip` 做持久安装。
- 已安装并启用 **NecroMCP Mod**。
- 必须在游戏 Mod 脚本白名单中明确允许 `system.file.Storage`。

### 1 · 安装并启用 Mod

把 [`deliverable/NecroMCP`](deliverable/NecroMCP) 文件夹复制到：

```text
%LOCALAPPDATA%\NecroDancer\mods\NecroMCP
```

启动游戏，在游戏内 Mod 界面（**自定义 → 模组**）启用 **NecroMCP**。若旧的 `NecroStorageProbe` 仍启用，请先禁用它——它每次加载都会写自己的探针文件。

### 2 · 允许 `system.file.Storage`

桥接需要游戏内部的存储模块。在游戏可执行文件旁的 `Necrodancer64/config.json` 中，把 `system.file.Storage` 加入 `wos.game.mods.scriptWhitelist`，且不要把它列入 `scriptBlacklist`。请使用这个确切的模块名，不要用 `"*"`。默认安装不一定允许它。本仓库不会修改你的游戏配置。

### 3 · 通过 stdio 运行服务器

不用持久安装直接运行：

```sh
uvx --from git+https://github.com/JagYayu/necrodancer-mcp.git@v0.4.0 necrodancer-mcp
```

或者安装：

```sh
pip install git+https://github.com/JagYayu/necrodancer-mcp.git@v0.4.0
necrodancer-mcp
```

把你的 MCP 宿主配置为以 stdio 启动该命令。对于使用 `mcpServers` 写法的通用客户端：

```json
{
  "mcpServers": {
    "necrodancer-mcp": {
      "command": "uvx",
      "args": ["--from", "git+https://github.com/JagYayu/necrodancer-mcp.git@v0.4.0", "necrodancer-mcp"]
    }
  }
}
```

诊断信息写到 stderr。同一台机器的一个邮箱只保留**一个**服务器，有请求未完成时不要再启动另一个。

### 4 · 手动开始本地对局，然后暂停

在单人大厅地面，测试时使用的默认出生路线是 **下、下、左**（Down、Down、Left），然后等待约 **1.5 秒**，踩上全区域楼梯。调用 `nd_get_state` 直到 `in_run` 为 true，然后调用 `nd_pause`。暂停是观察和思考时的安全状态。

**没有 start-run 工具，也没有菜单自动化。** 其他角色、模式和界面语言未获认证。记录到的界面文本是中文。

### 5 · 遵循安全循环

1. **读取** `nd_get_view`：以玩家为中心的 9×9、半径 4 网格。+x 向右，+y 向下。`unknown` 不是已揭晓的地图。
2. **规划**：用 `nd_plan_path` 选择当前可见的地板格（不是玩家所在格）：确定性的四邻域、仅地板 BFS；不发送任何游戏输入。
3. **移动**：`nd_move_to` 会从新视图重新规划，拒绝超过 8 步的路径，用 `run_steps` 只提交一次计划，并且仅根据实际最终 x/y 报告 `reached:true`。它不会自动重新规划。
4. **或者直接步进**：`nd_step` / `nd_run_steps`（1–16 个 token：`up`、`down`、`left`、`right`、`wait`）。每次接受的步进会解除暂停、等待合法节拍窗口、发送恰好一次普通输入、观察回合，然后再次暂停。
5. **检查**：`nd_get_inventory`；`nd_get_known_map` 只是由 `get_view` 汇总的、非权威的有界内存记录；`nd_use_bomb` 是唯一具名特殊动作。
6. **设置：** `nd_get_settings`；`nd_set_setting` 接受 `music_volume` / `sound_volume`（有限小数，[0,1]，0.05 网格）与 `vsync`（JSON 布尔值）。修改的值要读回确认并恢复。

**超时**后请重新读取状态，不要自动重发。`accepted:true` 或 `paused:true` 只表示输入被接受；要重新读取状态才能看到结果。完整操作清单与恢复表在 [Agent 操作手册](docs/agent-playbook.zh-CN.md)。

## 工具（50 个）

### 核心运行控制工具（14 个）

### 观察

| 工具 | 返回什么 |
|---|---|
| `nd_get_state` | `in_run` 与本局字段快照：player/entity id、角色 Cadence 名、hp/max_hp、x/y、level_number/floor/zone、current_turn_id。不在局内时恰好为 `{"in_run":false}`。 |
| `nd_get_view` | 状态，加上半径 4 的 9×9 分类网格与附近可见实体；还包括资源和截断标志。 |
| `nd_get_inventory` | 有界的观察得到的背包/装备记录、槽位内容/数量/总计、可选的 gold/diamonds、截断标志。 |
| `nd_get_known_map` | 只由经过校验的 `get_view` 结果更新的非权威、有界内存记录；离开对局或身份/回合回退时重置。 |
| `nd_get_settings` | 白名单设置和可写名称；在大厅也可用。 |

### 移动与行动

| 工具 | 做什么 |
|---|---|
| `nd_plan_path` | 从新视图到整数 x,y 的确定性最短四邻域、仅地板 BFS。返回 start、target、path、directions、steps；**不发送游戏输入**。 |
| `nd_move_to` | 新视图 → 规划 → 上限 8 步 → 通过 `run_steps` 只提交一次计划；仅根据实际最终 x/y 宣布成功；不自动重规划。 |
| `nd_step` | 一个暂停安全 token：`up` / `down` / `left` / `right` / `wait`。解除暂停 → 节拍窗口 → 一次 `Input.add` → 观察 → 再次暂停。 |
| `nd_run_steps` | 通过暂停安全周期顺序执行 1–16 个 token；逐步结果；首次被拒时 `stopped_at`；不重试。 |
| `nd_act` | 旧版四方向输入，直接走普通 `Input.add`；不是暂停安全。优先用暂停安全的 step 路径。 |
| `nd_use_bomb` | 唯一具名特殊动作：通过暂停安全路径走正常的 `Action.Special.BOMB`；不接受 action-id 整数。 |

### 对局控制与配置

| 工具 | 做什么 |
|---|---|
| `nd_pause` | 暂停一个已加载的本地单人局；幂等。 |
| `nd_resume` | 用 `stateControl.unpause(0)` 解除暂停。通常 pause / step / move_to 已足够。 |
| `nd_set_setting` | 通过 `settingsStorage` 设置三个白名单可写设置之一，带校验、读回、保存和出错恢复。 |

### v0.3.0 API 家族工具（27 个）

这些工具补充了以只读为主的检查能力：音乐与节拍时间、自动存档/过场状态、聊天历史与屏蔽名单、会话/玩家/实例信息、统计与档案、本地化/菜单、Mod/DLC/关卡与对局总结。**本轮它们仅经过源码审阅、单元测试与合成 Lua fixture 测试，没有在本轮的实际游戏中实机测试。** 其中恰好两个是带护栏的控制工具：`nd_skip_cutscene` 和 `nd_set_local_coop_count`（仅大厅）；其余 25 个只读。参数、返回字段、上限与护栏错误见 [v0.3.0 工具家族](docs/v03-tool-families.zh-CN.md)。

| 家族 | 工具 |
|---|---|
| 音乐、节拍与时间缩放（3） | `nd_get_music`、`nd_get_beat`、`nd_get_time_scale` |
| 自动存档、过场与角色选择（4） | `nd_get_autosave`、`nd_get_cutscene`、`nd_skip_cutscene`、`nd_get_character_select` |
| 聊天与屏蔽名单（2） | `nd_get_chat`、`nd_get_blocklist` |
| 会话、玩家、实例与本地合作（4） | `nd_get_session`、`nd_list_players`、`nd_get_instance`、`nd_set_local_coop_count` |
| 排行榜、统计、回放与地牢（5） | `nd_get_leaderboard_summary`、`nd_get_personal_stats`、`nd_list_replays`、`nd_list_dungeons`、`nd_get_win_streak` |
| 本地化与菜单数据（3） | `nd_list_languages`、`nd_translate`、`nd_get_menu` |
| Mod、DLC 与关卡数据（5） | `nd_list_mods`、`nd_get_mod`、`nd_get_content_availability`、`nd_get_level_info`、`nd_get_level_plan` |
| 对局总结（1） | `nd_get_run_summary` |

### v0.4.0 只读诊断（9 个）

这九个工具只读取 getter。它们不执行 debug 命令或 Lua、不修改 overlay/性能开关、不启动或清空 profiler、不改变窗口焦点、不注入输入、不请求 rollback/resync、不加载 replay，也不改日志。getter 不可用的可选字段会省略。它们在 2026-12-19 的暂停本地单人运行中全部实机调用过，经过两轮 live-test → fix；准确字段、上限和修正见 [v0.4.0 诊断](docs/v04-tool-families.zh-CN.md)。

| 工具 | 返回 | 上限 |
|---|---|---|
| ~nd_get_debug_state~ | ~debug_console~、~overlay~、~performance~、~profiler~、~errors~ 的门/状态标志；~error_mods~（最多 30 个名字） | — |
| ~nd_get_performance~ | framerate 与 tick/render/frame 时间；memory_usage、system_ram、命名 render_performance 值 | — |
| ~nd_get_profiler~ | active / log-limit 标志、日志和 sample 计数、~truncated~、~recent~ 的 frame_time / sample 记录（~times~、~vm_preview~） | ~limit~ 1–20，默认 5 |
| ~nd_get_state_control~ | start / pause / seek / restart / enter-lobby / change-level 权限布尔，加 ~cooldown_active~ | — |
| ~nd_get_window_state~ | focused、minimized、maximized、fullscreen、system_ui_visible、窗口与视图尺寸、framerate_limit | — |
| ~nd_get_input_state~ | held_keys、pressed_keys（排序、各自最多 32 个）、frame_index、any_key_pressed、on_screen_keyboard_visible | — |
| ~nd_get_sync_state~ | action-buffer 回合/buffer id 与 pending 标志、participant ids、rollback 回合边界、sync/resync 标志和可选 desync_notification | — |
| ~nd_get_replay_state~ | ReplayPlayer 标志，以及 getter 返回值时才有 player_count 与 replay 关卡字段 | — |
| ~nd_read_log_tail~ | line_count、returned、truncated、clipped、lines：~{number, text（≤500 字符）, clipped}~ | ~limit~ 1–100，默认 20 |

## 安全模型

- **不直接改状态字段。** 桥接没有赋值位置、HP、敌人、世界或回合状态的接口。观察只读；移动和动作走普通玩家输入；配置走白名单设置 API。九个 v0.4.0 诊断全部是 getter-only 只读视图。v0.3.0 只在明确护栏后提供两个很窄的公开游戏方法控制：`nd_skip_cutscene`（本地单人、进行中且未结束的过场）与 `nd_set_local_coop_count`（仅本地单人大厅，异步请求）。
- **思考前先暂停。** 读取暂停时的视图与状态是稳定的。只有暂停安全动作会解除暂停，并在观察结果后再次暂停。
- **视图不是地图。** `unknown` 表示未揭晓，不是安全。路径只是当前返回地板上的路线，不是对敌人移动或危险的预测。
- **失败即停，不要盲重试。** 无效目标与超过 8 步的路径在输入前就被拒绝。超时含义不确定；先读 `nd_get_state`，绝不自动重发同一请求。
- **白名单由用户决定。** `system.file.Storage` 是内部、受白名单约束的 API。本仓库不会修改你的 `config.json`。

## 已知限制与非承诺

- **仅本地单人。** 不承诺多人游戏或回放安全；不直接赋值实时游戏状态。
- **只能手动开局。** 没有 `start_run` 工具；支持的路径是大厅的全区域楼梯。只在 Windows 的 v4.2.1-b5713 / Synchrony 4.2.1 上测试。
- **v0.4.0 的实机证据很窄。** 九个诊断桥接方法在暂停的本地对局中通过两轮修正后都返回了回答；但 profiler 日志因性能记录关闭而为空，replay state 仅在未激活时观测。激活 profiler 记录、激活 replay 分支及不常见可用性路径仍是源码/单元测试证据。v0.4 没有新增修改状态的工具。
- **v0.3.0 家族工具没有实机测试。** 它们的读取器、护栏与上限是在该快照上源码审阅，并由单元测试与合成 Lua fixture 覆盖。字段是否存在、懒加载的平台数据可能变化；可用性标志不是承诺。
- **Storage 是内部、受白名单约束的 API。** 别的安装需要用户明确修改；游戏更新后要重新测试。
- **路径不是安全保证。** `get_view` 只显示已揭晓的格；仅地板 BFS 不考虑实体占位、隐藏地图或未来变化。`move_to` 的 `reached:false` 会保留证据，绝不重规划。不承诺战斗安全。
- **超时含义不确定。** act / use_bomb / move_to 可能已经排队。重新读状态；不要自动重发。`current_turn_id` 是高频的全局快照计数器，不是动作计数。
- **没有实机测试的分支：** `out_of_bounds` 格、`stopped:true` 的 `run_steps` 拒绝响应包、以及超过 8 步时的 `move_to` 拒绝，只有源码/单元测试覆盖。截断使用有界/已返回标志。
- **不要对同一邮箱运行两个服务器。**

## 文档

| 文档 | 阅读用途 |
|---|---|
| [Agent 操作手册](docs/agent-playbook.zh-CN.md) · [English](docs/agent-playbook.md) | 简短操作清单：边界、正常路径、护栏与恢复、安全交接。 |
| [邮箱协议 v1](docs/mailbox-protocol.zh-CN.md) · [English](docs/mailbox-protocol.md) | 线协议契约：文件、schema、方法、错误码与附录。 |
| [v0.3.0 工具家族](docs/v03-tool-families.zh-CN.md) · [English](docs/v03-tool-families.md) | 27 个 v0.3.0 只读为主工具：参数、上限、逐项安全护栏与未实机测试的边界。 |
| [v0.4.0 只读诊断](docs/v04-tool-families.zh-CN.md) · [English](docs/v04-tool-families.md) | 9 个新的 getter-only 调试视图：字段、上限、安全边界和两轮 live-test → fix。 |
| [文档索引](docs/README.md) | 所有文档（含中文版与作为事实来源的代码路径）的导航。 |
| [研究记录](research/phase5-pause-safe-step) · [测试](tests) | 验收观察与可执行的契约测试。 |
| [NecroDancer Modding Skill](https://github.com/JagYayu/necrodancer-modding-skill) | 有来源的 NecroDancer modding 知识，以及本桥接的可选使用说明。 |

## 开发

```sh
python -m unittest discover -s tests -v
```

- **87 个只用标准库的单元测试**覆盖协议、暂停安全步进契约、Phase 6/7 工具、v0.3.0/v0.4.0 定义与 Lua 模块不变量。
- `scripts/smoke_client.py` 是独立的 stdio 冒烟客户端。
- 事实来源：`necrodancer_mcp/`（服务器、邮箱、规划、v0.3.0/v0.4.0 工具注册表）、`deliverable/NecroMCP/scripts/necromcp/` 的 Lua 模块及邮箱协议。邮箱是 `%LOCALAPPDATA%\NecroDancer\NecroMCP`。
- 包版本为 **0.3.0**。记录的环境为 Windows + 游戏 v4.2.1-b5713 + Synchrony 4.2.1。

## 兼容性与验证

| 范围 | 已验证 | 边界 |
|---|---|---|
| 核心桥接、暂停安全步进、视图、设置、规划、背包、炸弹 | Windows、游戏 v4.2.1-b5713 的真实本地单人运行 | 单一快照；没有多人/回放测试 |
| 协议错误与边缘情况 | 87 个单元测试与源码审查 | 部分分支只有源码/单元测试（见“已知限制”） |
| v0.3.0 API 家族工具（27） | 源码审阅、单元/契约测试与合成 Lua fixture | 未实机测试；以可用性标志与有界/省略字段为准 |
| v0.4.0 只读诊断（9） | 九个桥接方法在暂停的本地对局中实机调用；两轮修正；87 个单元测试 | profiler 日志为空（性能记录关闭），replay 未激活；不常见可用性仍只有源码/单元证据 |
| 开始一局 | 仅手动走到大厅楼梯 | 没有 start-run 工具，没有菜单自动化 |
| 未列出的版本、角色、模式、语言 | 未获认证 | 游戏更新后要重新测试 |

## 贡献

**NecroMCP 不接受 Pull Request。** 请通过 [issue tracker](https://github.com/JagYayu/necrodancer-mcp/issues) 提交可复现的 bug 报告与设计讨论。配套的 [necrodancer-modding-skill](https://github.com/JagYayu/necrodancer-modding-skill) 有独立的贡献政策，欢迎 issue、Pull Request 和新的 skill。

## 许可证

WTFPL v2 — 见 [LICENSE](LICENSE)。
