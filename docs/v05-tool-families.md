# NecroMCP — view options, named actions and DebugCommand tools

This page describes the current v0.5.0 tool surface after v0.4.0. The count is now **51 tools**: 13 core (the old separate bomb tool is folded into `nd_act`), 27 API-family tools, 9 read-only diagnostics and 2 DebugCommand tools. The mailbox protocol is still version 1; all changes are additive.

Runtime scope is unchanged: **local single-player only**, Windows test snapshot (game v4.2.1-b5713, Synchrony 4.2.1). Tool arguments are validated before any mailbox request is sent.

## `nd_get_view` — smaller views on demand

`nd_get_view` now takes two optional fields:

| Field | Type and rule | Meaning |
|---|---|---|
| `radius` | integer 1–8, default 4 | Visibility-limited square centred on the player. Side length is `2*radius+1` (17×17 = 289 tiles at radius 8); each tile still passes the game's visibility checks. |
| `include` | non-empty array of 1–3 distinct strings from `tiles`, `entities`, `resources` | Keep only the named large groups in the reply. Omit to get the original full result. |

Examples:

```json
{}
{"radius": 2}
{"include": ["entities"]}
{"radius": 6, "include": ["tiles", "resources"]}
```

With `include`, the top-level state fields are unchanged. The `view` object always keeps `orientation`, `radius`, `entity_count_total` and `truncated` plus only the selected groups. `entities` is the compact nearby-entity list; `resources` holds gold, diamonds, inventory and equipment totals; `tiles` is the row-major classified grid.

Validation is fail-closed: unknown fields, a boolean/non-integer radius, radius outside 1–8, an empty include list, duplicates or an unknown include name return a tool error without mailing the game. `include` is projected only by the **MCP server**; direct mailbox callers send `get_view { "radius": N }` (or `{}` for the default). The server still validates the full returned snapshot and feeds the complete `nd_get_known_map` ledger before projecting; filtering never changes the ledger or reveals hidden cells.

## `nd_act` — 11 named normal-action tokens

`nd_act` accepts exactly one of `action` or the legacy `direction` field. `direction` still accepts only `up`, `down`, `left`, `right`. `action` accepts all 11 tokens:

| Token | Normal game action |
|---|---|
| `up`, `down`, `left`, `right` | `Direction.UP`, `Direction.DOWN`, `Direction.LEFT`, `Direction.RIGHT` |
| `wait` | `Action.Special.IDLE` |
| `bomb` | `Action.Special.BOMB` |
| `item_1`, `item_2` | `Action.Special.ITEM_1`, `Action.Special.ITEM_2` |
| `spell_1`, `spell_2` | `Action.Special.SPELL_1`, `Action.Special.SPELL_2` |
| `throw` | `Action.Special.THROW` |

Examples: `{"action":"spell_1"}`, `{"action":"bomb"}`, `{"direction":"left"}`. Any other token, both fields at once, or neither field is rejected (isError) before the mailbox. Internally the v1 `act` mailbox method still carries the token in its `direction` parameter, so existing clients keep working. `nd_act` submits one `gameInput.add` call and is not pause-safe; it is not a substitute for `nd_step` / `nd_run_steps` when you need a paused observation.  Read `nd_get_state` and `nd_get_view` afterwards; `accepted:true` only means the input was accepted. The normal beat-window rule still applies to this raw single-input path: live, right and bomb submitted between beats returned accepted:true but did not move/consume, whereas after nd_get_beat reported beat_too_early:false and before the late threshold the same act path moved x 0→1 (turn 1941) and spawned BombLit while consuming the Bomb (turn 1957). Use nd_step / nd_run_steps when the game's wait-for-beat state machine is required.

`nd_use_bomb` has been removed. Replace `nd_use_bomb {}` with `nd_act {"action":"bomb"}`. The output `accepted` field is unchanged.

## DebugCommand tools

These tools expose `necro.debug.DebugCommands` — the same named-command registry used by the in-game Lua console. They are separate from the nine getter-only diagnostics. **They are not read-only and can change the local single-player run.**

### `nd_list_debug_commands` — no arguments

Returns `command_count`, `commands` (sorted `[{name, params?}]`) and a `note`. It enumerates `necro.debug.DebugCommands.commands` with `pairs` and also merges a snapshot-fixed list of 48 built-in command names; the built-ins resolve through the table's `__index` although `pairs` does not expose them (live observation: 48 entries). `params` is omitted when `DebugUtilities.getParameterNames` is unavailable. Returned param names are clipped to 80 characters and at most 16 per command. Commands registered only through `event.debugCommand` are callable by name but not enumerable here (the response's `note` says so). This tool does not execute anything and does not check the console gate.

### `nd_run_debug_command` — name plus optional args

Schema: `name` (string; `^[A-Za-z_][A-Za-z0-9_]{0,95}$`, required) and `args` (optional JSON array, 0–16 items; defaults to `[]`). Unknown fields are rejected.

Examples (replace with command names returned by the list tool):

```json
{"name":"spawn","args":["Slime",1,0]}
{"name":"level","args":[2]}
```

Order of checks and effects:

1. The bridge validates the name and arguments locally, then evaluates the same `necro.debug.DebugEval.isEnabled()` gate as `Shift+F4`. If the console is disabled, it returns the tool error `debug_console_disabled` without running anything.
2. It mirrors the console's session flag: `remoteSettings.setLocalOverrideValue("debugConsole.used", true)` plus an attempted upload, via `pcall`. Like the console, this disqualifies leaderboards for this session; success returns `leaderboard_disabled:true`. It writes no persistent setting and does not add the console's one-time warning chat message.
3. It calls `commandsTable[name](unpack(args,1,#args))` inside `pcall`. No arbitrary Lua source is accepted or evaluated. A unknown name raises `unknown_command` (the dispatcher's "No such command" message); another command failure returns `debug_command_failed` with a clipped message. Missing registries/gate getters give `api_unavailable`. Invalid input is `invalid_params`.
4. On success: `{"ok":true,"name":"...","args_count":N,"result_type":"...","leaderboard_disabled":true}`, plus `result` only for a number, boolean or clipped string (≤400 characters) returned by the command. Tables/objects are not copied.

A returned `ok:true` means the command did not error — not that the run is safe. Read `nd_get_state`, `nd_get_view`, `nd_get_inventory` and/or `nd_read_log_tail` afterwards. The command list is not a contract for a command's arguments: use its `params` hint and `DebugCommands.lua` source. Debug commands are for local single-player debugging only; never present them as multiplayer/replay-safe gameplay.

## Tests and evidence

- 91 standard-library unit tests pass, including the new view/action contracts, the two DebugCommand definitions, validation, dispatch and Lua-module inertness. `tests/test_phase25_v05_contract.py` verifies dynamic radius view validation, include projection/validation, all 11 action tokens, the legacy alias, invalid calls, and the v05 no-extra-tick rule.
- Live game evidence is recorded in the maintainer research workspace; only claims observed there should be quoted as game-observed. On 2026-12-19 local single-player v4.2.1-b5713: `nd_get_view` returned 81 tiles at radius 4, 9 at radius 1 and 289 at radius 8; `include:["entities"]` returned only entity fields; radius 0 was rejected locally. After a beat-windowed `nd_act {"action":"right"}` the player moved from x=0 to x=1 (turn 1941); a beat-windowed bomb spawned `BombLit` at (1,0) and consumed the Bomb (turn 1957). Off-beat submissions can return accepted:true without changing position. After the list fix, `nd_list_debug_commands` returned 48 built-ins; `nd_run_debug_command print` succeeded (`leaderboard_disabled:true`) and `nd_get_chat` contained the printed text; an unknown name returned `unknown_command`. Profiler-active and active-replay lanes remain source/unit-only.

See [CHANGELOGS.md](../CHANGELOGS.md) for release history, [README](../README.md) for the overview, and [mailbox protocol](mailbox-protocol.md) for the wire contract.
