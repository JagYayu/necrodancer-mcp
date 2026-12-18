# NecroMCP

《Crypt of the NecroDancer》/ Synchrony 的本地单人 stdio MCP 桥。

[English README](README.md) · [Agent 操作清单](docs/agent-playbook.md) · [Mailbox 协议](docs/mailbox-protocol.md)

NecroMCP 是一个实验性的游戏内模组加本地 MCP 服务器。它通过普通玩家输入管线，让 AI 读取本地单人局的受限视野、暂停/恢复、逐步行动、在短距离内规划并移动到目标、查看背包，或使用唯一的具名炸弹动作；还提供四项只读设置和三项可写设置。

已在 Windows 的 Crypt of the NecroDancer v4.2.1-b5713 + Synchrony 4.2.1 上测试。仅限本地单人，不是通用 modding API，也不保证多人或回放的兼容性。

## 环境要求

- Windows；已测试 Crypt of the NecroDancer v4.2.1-b5713 / Synchrony 4.2.1。
- Python 3.11+ 与 [uv](https://docs.astral.sh/uv/)（服务器只使用标准库）。
- 安装并启用 NecroMCP 模组。
- 用户必须在游戏的模组脚本白名单里显式允许 `system.file.Storage`（见下）。

## 快速开始

### 1. 安装并启用模组

把 `deliverable/NecroMCP` 文件夹复制到 `%LOCALAPPDATA%\NecroDancer\mods\NecroMCP`。启动游戏，在游戏内模组菜单（自定义 → 模组）启用 NecroMCP。如有旧的 NecroStorageProbe，请先禁用：它每次加载都会写入自己的探测文件。

### 2. 允许 system.file.Storage

桥需要游戏的内部存储模块。在游戏可执行文件旁的 `Necrodancer64/config.json` 中，把 `wos.game.mods.scriptWhitelist` 设为包含 `system.file.Storage`，并且不要把它列入 `scriptBlacklist`。优先写精确的模块名，而不是 `"*"`。默认安装不一定允许它。本仓库不会修改你的游戏配置。

### 3. 通过 stdio 运行 MCP 服务器

用 uv 临时运行，无需持久安装：

```sh
uvx --from git+https://github.com/JagYayu/necrodancer-mcp.git@v0.2.0 necrodancer-mcp
```

或者安装：

```sh
pip install git+https://github.com/JagYayu/necrodancer-mcp.git@v0.2.0
necrodancer-mcp
```

服务器在 stdin/stdout 上使用换行分隔的 JSON-RPC；诊断输出到 stderr。每台机器只能有一个服务器使用同一个 mailbox；有请求未完成时不要启动第二个。操作清单见 docs/agent-playbook.md，协议细节见 docs/mailbox-protocol.md。

### 4. 手动进入单人局并暂停

从单人游戏大厅的默认出生点出发，测试过的路线是依次按 Down、Down、Left，再等约 1.5 秒；角色会踩上全区域模式的楼梯并开始一局。反复调用 necrodancer_get_state 直到 in_run 为 true，然后调用 necrodancer_pause。暂停时阅读和思考是安全状态。

没有 start_run 工具，也没有菜单自动化。未对其他角色、模式或界面语言作认证；当时记录的界面文本是中文。

### 5. 正常循环

1. 读取 necrodancer_get_view：以玩家为中心的 9×9、半径 4 的网格。+x 向右，+y 向下。格子类型为 floor、wall_or_obstacle、hazard、item、unknown、out_of_bounds；unknown 不等于已揭示的地图。
2. 选一个可见的 floor 格（不是玩家当前格），调用 necrodancer_plan_path。它是确定性的四邻域、仅走 floor 的 BFS。
3. necrodancer_move_to 会用新的视野重新规划，拒绝超过 8 步的路径，通过 run_steps 只提交一次计划，并且只有在实际最终坐标到达目标时才报告 reached:true。它不会自动重新规划。
4. 更底层：necrodancer_step 或 necrodancer_run_steps（1–16 个 up/down/left/right/wait token）。每个被接受的步骤会解除暂停、等待合法节拍窗口、发送恰好一次普通输入、观察回合并再次暂停。
5. 可选：necrodancer_get_inventory、necrodancer_get_known_map（仅由通过验证的 get_view 在内存中合并得到，不是权威地图）、necrodancer_use_bomb。
6. 设置：necrodancer_get_settings；necrodancer_set_setting 只接受在 0.05 网格上的 [0,1] 有限数字 music_volume/sound_volume，或布尔值 vsync。改完请读回，并恢复之前的值。

超时后重新读取状态，不要自动重发。accepted:true / paused:true 只表示输入被接受——是否生效要重新读状态确认。

## 14 个工具

| 工具 | 类型 | 作用 |
|---|---|---|
| necrodancer_get_state | 读 | 快照：in_run 与该局的常见字段（玩家/实体 id、Cadence 名字、hp/max_hp、x/y、level_number/floor/zone、current_turn_id）；不在局内时恰好是 {"in_run":false}。 |
| necrodancer_act | 输入 | 旧的仅方向输入，经普通 Input.add 发送（只接受 up/down/left/right；不是 pause-safe）。优先用 step 路径。 |
| necrodancer_pause | 控制 | 暂停已加载的本地单人局；幂等。 |
| necrodancer_resume | 控制 | 用 stateControl.unpause(0) 恢复；一般 pause/step/move_to 就够用。 |
| necrodancer_step | 输入 | 一个 pause-safe 步骤 token：up/down/left/right/wait。解除暂停 → 节拍窗口 → 一次 Input.add → 观察 → 再次暂停。 |
| necrodancer_get_view | 读 | 状态、半径 4 的 9×9 分类网格、附近可见实体、资源与截断标记。 |
| necrodancer_run_steps | 输入 | 1–16 个步骤 token 顺序执行，走 pause-safe 循环；返回逐步骤结果，遇第一次拒绝就 stopped_at，不重试。 |
| necrodancer_get_settings | 读 | 白名单设置及可写字段名；在大厅也可用。 |
| necrodancer_set_setting | 配置 | 三个允许的设置之一，经 settingsStorage 校验、读回、保存并在出错时恢复。 |
| necrodancer_plan_path | 读/本地 | 新视野 → 到整数坐标 x,y 的确定性四邻域 floor-only 最短路；返回 reachable/start/target/path/directions/steps，不发输入。 |
| necrodancer_move_to | 输入/本地 | 新视野 → 规划 → 上限 8 步 → 通过 run_steps 只提交一次；reached 仅由实际最终坐标决定，不自动重规划。 |
| necrodancer_get_inventory | 读 | 受限的背包/装备观察记录、槽位内容与数量、可选金币/钻石、截断标记。 |
| necrodancer_use_bomb | 输入 | 唯一具名特殊动作：经 pause-safe 路径执行正常的 Action.Special.BOMB，不接受动作 id 整数。 |
| necrodancer_get_known_map | 读/本地 | 非权威的有界内存记录，只由合法的 get_view 响应写入；离开局或身份/回合回溯时重置。 |

## 已知边界与不作承诺

- **仅本地单人。** 不保证多人或回放安全；不直接赋值当前位置、生命、敌人、世界或回合状态。写入只来自普通玩家输入或用户显式修改设置。
- **手动开局。** 没有 start_run 工具，支持的方式是大厅的全区域模式楼梯。只在 Windows 的 v4.2.1-b5713 / Synchrony 4.2.1 测试过。
- **Storage 是内部且受白名单限制的 API。** 只有白名单允许时才能运行。其他安装必须显式修改；游戏更新后要重新测试。
- **规划不是安全保证。** get_view 只显示已揭示的格子；floor-only BFS 不考虑实体占位、隐藏地图或未来变化。move_to 的 reached:false 保留现场证据、不重新规划。不保证战斗安全。
- **超时含义不明。** act/use_bomb/move_to 可能已经排队。必须重新读状态，绝不自动重发。current_turn_id 是高频全局快照计数，不是行动次数。
- **未实机覆盖的分支：** out_of_bounds 格、stopped:true 的 run_steps 拒绝外壳、以及 >8 步时 move_to 的拒绝，只有源码/单元测试覆盖。截断由 bounded/returned 标记表达。
- 不要让两个服务器同时使用同一个 mailbox。

## 开发

- 单元测试（只用标准库）：`python -m unittest discover -s tests -v` —— 68 个测试。
- `scripts/smoke_client.py` 是独立的 stdio 冒烟客户端。
- 桥的源码是 `necrodancer_mcp/`，模组文件在 `deliverable/NecroMCP/`。Steam 用户数据 mailbox 是 `%LOCALAPPDATA%\NecroDancer\NecroMCP`，通过 `Storage.new("NecroMCP", Storage.Location.USER_DATA_TRANSIENT, false)` 访问。
- 详细设计：[mailbox-protocol.md](docs/mailbox-protocol.md)；简明 agent 清单：[agent-playbook.md](docs/agent-playbook.md)。
- 配套 modding 技能与检索文档：https://github.com/JagYayu/necrodancer-modding-skill

## 许可证

WTFPL v2 — 见 [LICENSE](LICENSE)。
