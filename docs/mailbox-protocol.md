# NecroDancer MCP file mailbox protocol — version 1

**English** · [简体中文](mailbox-protocol.zh-CN.md)

**Status:** frozen before implementation for the Phase 3 local single-player slice, 2026-12-18; implemented and validated in the real game the same day. Version-1 additive protocol extensions: Phase 5 (pause / resume / step), Phase 6 (get_view / run_steps / get_settings / set_setting), and Phase 7 (plan_path / move_to / get_inventory / use_bomb / get_known_map and expanded settings). Existing result shapes remain unchanged. Appendix "Implementation notes" records only post-implementation facts.

## Scope

The mailbox is a dedicated filesystem channel between an external stdio MCP server (the **client** below) and the in-game **NecroMCP** Lua bridge. It is not the game log: `NecroDancer.log` is diagnostics only. Version 1 began with two methods: `get_state` (always available) and `act` (the one direction-only player input method, added only after `get_state` succeeded end to end). The Phase 5 addendum adds `pause`, `resume`, and `step` (single-player pause-safe operation); it reuses the same envelope and does not change the `get_state` or `act` result shapes. There is no arbitrary Lua, arbitrary action id, file path, or script parameter. Phase 6 and Phase 7 extend this additively; the complete current surface is in the later addenda and the 14-tool README table.

This is a local single-player experiment. It does not claim multiplayer or replay safety.

## Transport, directory and files

Storage prefix: `NecroMCP`, location `Storage.Location.USER_DATA_TRANSIENT` (7), `Storage.new("NecroMCP", 7, false)`. On this machine that resolves to:

~~~text
%LOCALAPPDATA%\NecroDancer\NecroMCP\
~~~

Only these names at the top of that directory are part of protocol v1:

| File | Writer | Reader | Purpose |
| --- | --- | --- | --- |
| `request.json` | external client | Lua bridge | the one in-flight request |
| `response.json` | Lua bridge | external client | the response whose `id` matches the request |
| `request.json.tmp` | external client | only the client rename | host temporary file; never read by bridge |
| `response.json.tmp` | Lua bridge | only the bridge rename | bridge temporary file; never read by client |

UTF-8 JSON, no BOM. A JSON message is one object on one line (a trailing newline is allowed); clients should also accept pretty-printed JSON.

### Publication and one-request rule

- The client writes `request.json.tmp` completely, then calls Python `os.replace` to publish it as `request.json` (same directory, so this is an atomic NTFS rename). The bridge reads only the final name.
- The bridge writes `response.json.tmp` with `Storage.writeFile` (write flags 0), then calls `Storage.move("response.json.tmp", "response.json")`. The client deletes the previous `response.json` before publishing a new request, so the bridge normally renames to a name that does not exist. It never reads a temp file as a message.
- Exactly one request may be in flight. The MCP server is a single synchronous stdio loop: it waits for the matching response or times out before starting the next request. It never pipelines.
- The bridge handles at most one live request at a time and writes exactly one response per handled request. `get_state` and `act` answer in the tick they are read. The Phase 5 `pause`, `resume`, and `step` methods may stay pending across several game ticks while the game-state transition or player action completes, then write their single response. A deferred request is remembered by its exact accepted bytes at the start, so those same bytes never execute twice; the bridge still ignores those bytes on later ticks until the file changes. It also remembers the last id and rejects a changed request that reuses that id with `duplicate_id`.
- Logging is diagnostic only and is not used as a control signal.

## Message schema

Request:

~~~json
{"protocol_version":1,"id":"a-lowercase-uuid4-hex-string","method":"get_state","params":{}}
~~~

Success response:

~~~json
{"protocol_version":1,"id":"a-lowercase-uuid4-hex-string","ok":true,"result":{}}
~~~

Error response:

~~~json
{"protocol_version":1,"id":"a-lowercase-uuid4-hex-string","ok":false,"error":{"code":"invalid_params","message":"..."}}
~~~

Required request fields: integer `protocol_version` = 1, unique string `id`, string `method`, object `params`. The reference client generates a new `uuid.uuid4().hex` for every request. An id is 1-128 characters from `[A-Za-z0-9_-]`. Every response to a syntactically valid request carries the same id. If no valid id can be extracted (for example malformed JSON), the error response has `"id":null` because it is impossible to echo one. Every response carries `protocol_version:1`. `ok` is a boolean; exactly one of `result` and `error` is present. `error` always has a short string `code` and a single-line string `message`.

### Validation and error codes

All validation errors are protocol responses, not Lua errors; the bridge must stay alive and continue polling.

| Situation | `ok` | `error.code` |
| --- | --- | --- |
| request is not valid JSON | false; id null | `invalid_json` |
| valid JSON but not a request object, missing/ill-typed required field, or bad id | false; id if safely available, else null | `invalid_request` |
| `protocol_version` is absent or not the integer 1 | false; echo valid id if possible | `unsupported_protocol_version` |
| a changed request reuses the last handled id | false; same id | `duplicate_id` |
| mailbox method is not one of `get_state`, `act`, `pause`, `resume`, `step`, `get_view`, `run_steps`, `get_settings`, `set_setting`, `get_inventory`, `bomb` (the server-local plan_path, move_to and get_known_map tools never reach the mailbox) | false; same id | `unknown_method` |
| params is not an object, has a field the method does not allow, or an invalid direction | false; same id | `invalid_params` |
| `act`/`pause`/`resume`/`step`/`run_steps`/`get_inventory`/`bomb` requested while no run/player is loaded (or the run ends during a control transition). `get_view` returns {"in_run":false}; `get_settings`/`set_setting` work in the lobby too | false; same id | `not_in_run` |
| control method requested while not local single-player, or state control is not allowed | false; same id | `not_local_single_player` |
| `step` requested while the run is not paused | false; same id | `not_paused` |
| `pause` requested while an unpaused run has another input gate/menu blocking it | false; same id | `input_blocked` |
| stateControl refused an explicitly gated pause/unpause call | false; same id | `state_control_rejected` |
| a Phase 5 pause, unpause, action settlement, or repause was not observed inside the bridge control budget | false; same id | `state_transition_timeout` |
| bridge handler itself fails | false; same id | `internal_error` (short message, no Lua stack dump) |

A malformed request is answered once and then ignored until `request.json` changes. Unknown fields in the request envelope are ignored; `params` is validated strictly per method. Messages contain no Lua stack traces.

Client-side (outside the mailbox) `no_game_response` is not a wire error object: it is raised/returned by the MCP server when no matching response arrives before the deadline. No automatic retry is performed.

## Methods

### `get_state` — read-only

Request `params` must be exactly an empty object `{}`.

When a local player is loaded in a run, the success result has exactly these fields:

| Field | Type | Meaning / source |
| --- | --- | --- |
| `in_run` | boolean | true only for the loaded-run snapshot below |
| `player_id` | integer | `necro.client.PlayerList.getLocalPlayerID()` |
| `entity_id` | integer | `necro.game.character.Player.getPlayerEntityID(player_id)` (nonzero; entity is looked up by `ecs.getEntityByID`) |
| `entity_name` | string | `entity.name` (the ECS entity type name) |
| `hp` | integer | `entity.health.health` |
| `max_hp` | integer | `entity.health.maxHealth` |
| `x`, `y` | integers | `entity.position.x`, `entity.position.y` (game tile coordinates) |
| `level_number` | integer | `currentLevel.getNumber()` — logical level number within the whole run (1-indexed; manual) |
| `floor` | integer | `currentLevel.getFloor()` — floor within the zone |
| `zone` | integer | `currentLevel.getZone()` |
| `current_turn_id` | integer | `turn.getCurrentTurnID()` |

Example values are illustrative only:

~~~json
{"protocol_version":1,"id":"example","ok":true,"result":{"in_run":true,"player_id":0,"entity_id":12,"entity_name":"cadence","hp":6,"max_hp":6,"x":5,"y":3,"level_number":1,"floor":1,"zone":1,"current_turn_id":49}}
~~~

When no run/local player is available the call still succeeds (`ok:true`) and the result is exactly `{"in_run":false}`. It is never an error and never crashes; the remaining fields are absent. This read method does not write game state. `get_state` is a snapshot taken inside one game tick event; it is not a subscription.

### `act` — one player direction only

Introduced only after `get_state` was observed working end to end. `params` must contain exactly `direction` (lowercase string): `"up"`, `"down"`, `"left"`, or `"right"`. No other fields are accepted.

The bridge maps the direction to the four orthogonal `Action.Direction` enum members (`up=UP`, `down=DOWN`, `left=LEFT`, `right=RIGHT`) and calls the normal local player input API at the current local `player_id`:

~~~lua
local input = require("necro.client.Input")
local action = require("necro.game.system.Action")
local accepted = input.add(action.Direction.UP, playerID) -- analogous for the other three
~~~

It does not write position, health, enemies, or turn state, does not construct arbitrary action ids, and does not call the action buffer directly. Before calling `input.add` it requires a loaded local single-player run (`gameState.isInGame()` and not `gameState.isInLobby()`, an entity for the local player, and `singlePlayer.isActive()`) and checks both `input.isBlocked()` and `input.isPlayerInputBlocked()`.

Single attempt, no retries or queues added by the MCP server. Success means only that `Input.add` accepted the action into the game's normal input path. The response is:

- accepted: `{"accepted":true}`;
- input gate was blocked (Input.add was not called): `{"accepted":false,"reason":"input_blocked"}`;
- Input.add returned a falsy value: `{"accepted":false,"reason":"input_rejected"}`.

An accepted action is not a guarantee of movement: the player can be blocked, a beat can be missed, or the action can be dropped by normal game rules. The caller must call `get_state` again and compare state and `current_turn_id`. `act` never promises a result position and has no wait/undo/arbitrary action surface.

### Phase 5 addendum — `pause`, `resume`, `step`

These three methods are additive in protocol version 1. They require a loaded local single-player run (`gameState.isInGame()` and not `gameState.isInLobby()`, `singlePlayer.isActive()`, `stateControl.isPauseAllowed()`, a numeric local player id and a live local player entity). They use only the game's normal state-control and player-input facilities: `stateControl.pause(0)`, `stateControl.unpause(0)` and `gameInput.add(direction, playerID)`. They never assign position, health, enemies, or turn state; they add no arbitrary action id, Lua, or params.

`params` must be an empty object `{}` for `pause` and `resume`. It must contain only lowercase `direction` (`up`, `down`, `left`, `right`) for `step`; invalid values are rejected as `invalid_params` before any game call or mailbox action. (Phase 6 later adds `wait` to `step`; the current allowed set is up/down/left/right/wait. `act` stays the four directions only.)

| Method | Meaning and success result |
| --- | --- |
| `pause` | If already paused, a no-op success `{"paused":true}`. Otherwise require the current input gates not to be blocked, wait out the state-control cooldown, call `stateControl.pause(0)`, wait until `gameState.isPaused()` is observed, then return `{"paused":true}`. In single-player the game's normal pause event opens its pause menu. |
| `resume` | If already unpaused and input is not blocked, a no-op success `{"paused":false}`. Otherwise wait the cooldown and call `stateControl.unpause(0)`, wait until the game is unpaused and both input gates are clear, then return `{"paused":false}`. No beat count-in is requested. |
| `step` | Requires an already paused run. Wait the cooldown, call `stateControl.unpause(0)` once, wait until unpaused and both input gates clear. Using read-only `beatmap.get(playerID)`, wait until `isRhythmEffectivelyIgnored()` or not `isBeatTooEarly()` so the single input is not consumed as a missed beat. Then call `gameInput.add(direction, playerID)` exactly once. Capture the newly scheduled turn from `clientActionBuffer.getLatestTurnID(playerID)` and wait until the normal turn processing advances beyond it (or the level changes). Then wait the cooldown if needed, call `stateControl.pause(0)`, wait until paused again, and only then return `{"accepted":true,"paused":true}`. If `Input.add` returned falsy, re-pause first and return `{"accepted":false,"reason":"input_rejected","paused":true}`. | (The allowed `direction` set was expanded by the Phase 6 addendum; wait also uses this same state machine and maps to Action.Special.IDLE.)

A paused state is not released early: all success results of `step` are sent only after the re-pause has been observed. If a fault or timeout happens after the unpause step has started, the bridge makes a bounded attempt to re-pause before sending its final error (for example `state_transition_timeout`). A response with `ok:false` is an operation failure, not a guaranteed rollback. The caller must re-read state before retrying; never auto-retry a timed-out step because the operation may already have reached the game. The same timeout caution as for `act` applies. The pause menu is a convenience, not part of the programmatic state: the contract uses the game's paused flag and the input gates.

## Timeout, stale files and cleanup

- **Reference-client timeout:** default 1.0 second, measured from publication of `request.json`; configurable with the server `--timeout-ms` argument. On expiry the MCP server returns a tool error whose text starts `no game response within ...`. It removes `request.json` only if that file still carries its request id, clears its in-flight flag, and does not retry automatically. The next call must use a new id. A late response with an old id is ignored.
- **Bridge side:** `get_state` and `act` answer in the tick they are read; the bridge does not expire them by wall time. A Phase 5 control request is a small state machine with a local `timer.getGlobalTime()` budget of 0.70 seconds from acceptance. If it cannot settle inside that budget, it returns `state_transition_timeout` (after a bounded re-pause attempt when it has already unpaused). A host timeout can arrive first; the bridge marks the accepted request bytes as handled at the start, so it never replays that request and will finish a pending control sequence only in the game, without reading `NecroDancer.log` or retrying it.
- **Client startup (stale workspace):** before serving, the MCP server deletes leftover `request.json`, `response.json`, `request.json.tmp` and `response.json.tmp` (logging to stderr). Only one MCP server/client may use a mailbox at a time. A fresh server must not replay a previous server's request.
- **Before each new request:** the client deletes any old `response.json` and any leftover request temp file, then publishes `request.json`. It accepts only a response with `protocol_version==1` and `id` equal to the current id; unrelated response ids are ignored until the deadline.
- **After consuming a response:** the client deletes its `request.json` if it is still the same id. `response.json` is left for diagnosis; the next request deletes it. On timeout or error it deletes its request if still present (and may delete stale response on the next attempt).
- A crash can leave a temp file; it is never read, and the next client startup removes it. If the game is not running, there is no responder: after the timeout the request is abandoned. When the game starts later it cannot pick up that abandoned request because the client removed it.
- There is no attempt to make an old response match new ids: ids are unique UUIDs. Restarting the MCP server starts a new session; it performs the startup cleanup above.

## Diagnostics

Lua uses `print` with the prefix `[NECROMCP]` for lifecycle events (startup failure, handled request id/method, errors, recovery). The client logs to stderr only. These lines are not inputs to the protocol and must never be polled as commands. Normal operation should not append a log line for every idle tick.

## Implementation notes — post-implementation validation (2026-12-18)

**Status:** this version-1 document was frozen before implementation, then implemented and exercised on Crypt of the NecroDancer v4.2.1-b5713 / Synchrony 4.2.1 in a local single-player run. Detailed raw evidence is in research/phase3-vertical-slice/evidence.md.

- Host side: necrodancer_mcp/mailbox.py publishes one request via request.json.tmp + Python os.replace, waits only for the matching id and protocol_version 1, and implements the timeout and stale-file rules above. necrodancer_mcp/server.py is a newline-delimited JSON-RPC MCP server. At the Phase 3 milestone it exposed exactly two tools; at the Phase 5 milestone it exposed exactly five (get_state, act, pause, resume, step). The final Phase 7 surface is 14 tools as listed in the Phase 7 addendum below; earlier stage counts here are historical.
- Bridge side: deliverable/NecroMCP/scripts/main.lua starts Storage with prefix NecroMCP at USER_DATA_TRANSIENT=7, readOnly=false. It polls on event.tick with order=config and a top-level handler, validates the envelope, and writes exactly one response per changed request via response.json.tmp + Storage.move. It does not use the game log as transport.
- get_state outside a run: observed result exactly {"in_run":false}. A menu/lobby read is a successful call, not an error.
- get_state in the local single-player run: observed required field set in_run, player_id, entity_id, entity_name, hp, max_hp, x, y, level_number, floor, zone, current_turn_id. JSON object key order is not significant. The first in-run result (before act existed) was at 11:21:36Z with Cadence, hp 6, max_hp 6, x 0, y 0, level 1, floor 1, zone 1, current_turn_id 282.
- act was added only after that read path passed and the bridge/server were reloaded. With the pause menu open the result was {"accepted":false,"reason":"input_blocked"} (Input.add was not called). direction "diagonal" never reached the mailbox: the MCP server returned an isError result whose text starts invalid_direction:. With a loaded local single-player run and menu closed, direction "up" returned {"accepted":true}; the next get_state returned x=0,y=-1,hp=6,current_turn_id=861. The coordinate delta is one tile up. Source: Action.Direction.UP=3 gives getMovementOffset dy=-1,dx=0 (Action.lua:101-109). With no run loaded, a valid act returned a tool error (not_in_run) and no crash.
- current_turn_id observed 736 before the accepted act and 861 on the next MCP read about 3.9 s later; after pausing and idle time it read 1143 at the same position. It is a high-rate global turn snapshot counter, not a per-action count. Do not claim an exact +1; the caller can compare it as evidence of turn progression along with position/HP. This matches the Turn.lua source (turnsPerSecond=30).
- Timeout observed: with no game responder and an isolated mailbox, an MCP get_state call at 300 ms returned isError text beginning no game response within 300 ms for get_state (request ...), and the server stayed alive. Unit tests cover matching-id filtering, timeout cleanup and the malformed/error branches at the mailbox layer.
- Implementation safety: the bridge has no arbitrary action-id or Lua parameter. Its only live-player entry point is the four-value direction mapping passed to necro.client.Input.add(actionID, playerID); it does not assign position, health, enemy or turn components. act confirmation means only that Input.add accepted the action into the normal queue; the caller must re-read state (done in the real acceptance).
- Automated checks: 18 Python unittest tests passed (python -m unittest discover -s tests -v); strict mod preflight errors=0 warnings=0; installed and deliverable main.lua SHA-256 matched (144AFCFE3E65B9822B7372F1ECA8E4CB18568E29C2662437982C2E93D88B4137).
- Not claimed: multiplayer, replay safety, cross-version Storage compatibility, arbitrary concurrency. Live tests covered the specific guards above, not every conceivable error branch. One MCP server/client owns a mailbox directory at a time.


## Phase 5 implementation & acceptance notes (2026-12-18)

**Status:** the additive Phase 5 methods above passed the real-game local single-player pause-safe single-step acceptance in game v4.2.1-b5713. This is still mailbox protocol version 1. Evidence: research/phase5-pause-safe-step/evidence.md.

- Surface: at the Phase 5 acceptance milestone there were exactly five MCP tools (old get_state/act plus pause/resume/step); the existing get_state/act request and result shapes were unchanged. The final Phase 7 list is 14 tools (see below). `pause` idempotently returns {"paused":true}; `resume` returns {"paused":false}; `step` waits for the beat window and settles paused before returning {"accepted":true,"paused":true}. It never returns before the observed re-pause.
- Implementation: a multi-tick control object in the tick poller remembers the request id and phase, waits with `timer.getGlobalTime()` against its internal 0.70 s budget, and only reads state via the documented APIs. State changes go only through normal `stateControl.pause(0)`, `stateControl.unpause(0)` and one `gameInput.add(direction, playerID)` after both gates are clear. It does not assign position/health/enemies/turn state and exposes no arbitrary action id, Lua, path or parameter.
- Beat gate: an immediate post-unpause Input.add can be accepted then be consumed as a missed beat (observed 丢拍: accepted:true, same coordinate, turn advanced). The bridge now uses read-only `beatmap.get(playerID)` and waits until `isRhythmEffectivelyIgnored()` or not `isBeatTooEarly()` before the single Input.add. It logs event=beat_window_ready. If the 0.70 s control deadline expires before the window, it requests re-pause and returns state_transition_timeout (never success before re-pause).
- Paused stability observed with DSH-hosted tools: turn16 read, 6109 ms later same all fields including turn16. Final stop-and-think sequence: paused x0,y0,turn157 → step up accepted -> x0,y-1,turn173 -> 6 s identical; after a brief screenshot resume and re-pause at turn204 -> 6047 ms wait identical -> step down x0,y0,turn220 -> 6 s identical -> step left x-1,y0,turn235 -> 6 s identical -> step right x0,y0,turn251 -> 6036 ms identical. hp/max_hp/ids/level unchanged. current_turn_id increased +16,+16,+15,+16 because it is a high-rate global snapshot counter (30/s), not a per-action count; only coordinate deltas are exactly one tile.
- Invalid direction diagonal: MCP result isError true starting invalid_direction:; independent in-run smoke showed only its get_state in the mailbox log, no step request. After quitting to the lobby: get_state {"in_run":false}; DSH step gave the safe tool error bridge error (not_in_run): control requires a loaded local run. No-game timeout with five tools at 300 ms returned isError beginning no game response within 300 ms for get_state.
- Tests/checks: python -m unittest discover -s tests -v -> 31 OK (old 18 preserved, new server control schema/dispatch, mailbox cleanup retry, source-contract and recorded sequence contract). lua51.dll syntax check OK; strict preflight errors=0 warnings=0; deliverable and live main.lua SHA-256 712CA7B6614EBD2BCDFE07058C716C22541C20494AD5F8BEBC297FBC52D7023B.
- Two implementation bugs found and fixed during acceptance: (1) missing p.final after a successful step produced internal_error although the move and repause happened; now set before repause and guarded against nil. (2) MailboxClient cleanup swallowed a transient OSError leaving its own request; `_remove_request_if_ours` now retries own-id cleanup (25 × 20 ms) with a regression test, never deletes a foreign id. Reconnected DSH connector to adopt patched Python; status healthy with five tools. This was the Phase 5 milestone; the final Phase 7 connector is healthy with 14 tools (see the Phase 7 verification notes).
- Limits remain: local single-player only; no multiplayer or replay-safety claim; timeout is not rollback (never auto-retry a timed-out step; read fresh state); current_turn_id is not an action counter; accepted Input.add still is not a guarantee a move occurred.


## Phase 6 addendum — local view, wait, bounded sequence, allowlisted settings (protocol v1)

**Frozen before implementation (2026-12-18).** This is still protocol_version 1 and an additive extension: get_state, act, pause and resume keep their existing request and result shapes. step keeps its shape and gains one allowed token, wait. New methods are get_view, run_steps, get_settings and set_setting. No method accepts arbitrary Lua, action IDs, field paths or file paths. This remains local single-player only; no multiplayer or replay-safety claim is made.

### get_view (params {})
- Outside a loaded local run: exactly {"in_run":false} (success, not an error).
- In a run: the exact current get_state fields (in_run true, player_id, entity_id, entity_name, hp, max_hp, x, y, level_number, floor, zone, current_turn_id) plus a view object.
- view.orientation is "+x right, +y down; up is y-1". view.radius is 4. view.tiles has 81 records {x,y,kind}, ordered row-major: y ascending, then x ascending, covering px-4..px+4 by py-4..py+4. kind is one of: floor, wall_or_obstacle, hazard, item, unknown, out_of_bounds. unknown means the tile is not visually revealed (no hidden-map contents are disclosed); out_of_bounds means outside the level bounds. Revealed floor with a visible dropped item is item; otherwise hazard means the tile's HAZARD collision bit is set, wall_or_obstacle is a revealed non-floor obstacle, and floor is revealed ordinary floor. Unknown cells never disclose their underlying type.
 - view.entities lists nearby visible entities other than the primary player entity (vision.isVisible; an entity with visibility.visible == false is skipped), with numeric position inside the same square radius, sorted by squared distance then id and capped at 24. The live result includes the attached CadenceHead sprite and text-label entities such as LabelFadingIntroductory; they are disclosed as ordinary visible entries, not filtered as game actors. Each entry is {id,name,x,y}; optional kind:"item" for a dropped item, optional hp and max_hp when a numeric health component exists. view.entity_count_total is the count before truncation.
- view.resources summarises the local player: optional gold and diamonds from goldCounter.amount/diamondCounter.amount, plus inventory and equipment lists of item entity names in the game's existing order (at most 16 each). inventory_total and equipment_total give the pre-truncation counts. view.truncated is exactly {entities:boolean,inventory:boolean,equipment:boolean} and reports each bound explicitly. The fixed 9x9 tile grid is never truncated (out-of-bounds cells can occur at map edges).
- get_view is read-only: it uses read accessors, tile.getInfo/isInBounds, vision reads and ECS iteration; it never calls stateControl or Input.add and never assigns a game field. A paused snapshot read twice without state changes is the same view. Payload is bounded to 81 cells, 24 entities and 16+16 item names.

### step with wait
- step.direction now accepts exactly: up, down, left, right, wait. act still accepts only the four directions. wait maps only to Action.Special.IDLE (0) and goes through the same normal gameInput.add(actionID,playerID) path. It never sets turn state. wait uses the same paused -> unpause -> read-only beat-window wait -> one Input.add -> observe normal turn -> repause state machine. Shape is unchanged: {accepted:true,paused:true}, or {accepted:false,reason:"input_rejected",paused:true}. Success means Input.add accepted; the caller re-reads state. No movement is expected for wait; current_turn_id should advance.

### run_steps (params exactly {actions:[...]})
- actions is a JSON array of 1..16 strings, each exactly one of up, down, left, right, wait. Extra fields, a non-array, empty array, bad token or >16 are invalid_params and do not issue a request. Requires the same loaded local single-player run and paused state as step (standard errors not_in_run / not_local_single_player / not_paused).
- It runs the existing single-step phases sequentially. The next action does not begin until the previous action has been repaused. On success it appends the exact step result plus index and action, e.g. {index:1,action:"wait",accepted:true,paused:true}. A rejected input is appended as {index:2,action:"up",accepted:false,reason:"input_rejected",paused:true} and stops the sequence. A protocol-style per-step error is appended as {index:3,action:"left",ok:false,error:{code,message}} and stops the sequence. There is no retry. The single outer reply is still an ok:true result with requested, attempted, completed (accepted:true count), stopped:false (all accepted) or stopped:true plus stopped_at (1-based), results[...] and final_state (a fresh readState snapshot, normally in_run:true). stopped_at is omitted when all steps were accepted. This envelope makes partial progress explicit rather than losing it in an error; invalid input/preconditions still use the normal protocol error response.
- Per-action control still uses the existing 0.70 s bridge budget (deadline per action). The host MCP server allows run_steps a larger, bounded mailbox wait: max(--timeout-ms, 1000 + 1000*len(actions)) ms; this is not a retry. Other methods keep their existing timeout. A timed-out run_steps is ambiguous: do not resend the same list; first read get_state (and only after returning/repaused). current_turn_id is not an action count.

### get_settings (params {})
- Read-only allowlisted summary, available regardless of run state. Result: {writable:[...],settings:[{name,key,value},...]} in this fixed order: music_volume -> audio.music.volume (number 0..1, step 0.05), sound_volume -> audio.sound.volume, framerate_limit -> display.framerate, vsync -> display.vsync. Phase 6 started with writable ["music_volume"]; **the current Phase 7 allowlist is writable ["music_volume","sound_volume","vsync"]** (see Phase 7 addendum). Values come from settingsStorage.get; it never returns the whole settings tree or file paths. No game/world state is changed.

### set_setting (params exactly {name,value})
- Phase 6 initially made only name:"music_volume" writable. **Current Phase 7 rule:** name is exactly one of music_volume, sound_volume (value is a JSON number finite in [0,1] on the 0.05 grid; booleans rejected) or vsync (value must be a JSON boolean). framerate_limit remains read-only. Other names/fields/types/ranges return invalid_params before the mailbox write. The bridge verifies settingsStorage.isValid/getType/getScope USER, reads previous via settingsStorage.get, calls settingsStorage.set(key,value,settings.Layer.LOCAL), reads it back, calls settingsStorage.saveToFile() (normal game settings persistence), and reads back again. No direct file edit, no arbitrary key/path, no gameplay or live-run setting. Success: {name,key,previous:<readback>,value:<readback>,saved:true}. It is intended for paired write/read/restore by the caller; it does not change position, HP, enemies or turn state. If readback/persist fails, it tries to restore previous and returns internal_error.

### Phase 6 verification notes (completed)
 - **Real-game validation completed 2026-12-18 (local single-player, v4.2.1-b5713).** Evidence index: research/phase6-view-settings-sequence/evidence.md. All new calls below went through the DSH-hosted nine-tool connector; smoke tests were independent stdio clients.
 - get_view: paused at x0,y0,turn282 gave the 12 state fields plus 81 tiles (unknown 28, wall_or_obstacle 23, floor 30), 7 visible nearby entries, and all three truncated flags false. A repeat after a multi-second gap was identical. The floor-to-unknown layout around the player matched the screenshot for all four adjacent directions (all four were floor). The executed route's moves matched the predicted coordinates. After the five-action sequence, get_view at x2,y0 showed a rotated local map and new coordinates; no out_of_bounds tile occurred within radius 4 at the positions visited (the tile.isInBounds branch was not exercised live). Outside a run it returns exactly {in_run:false}.
 - wait: DSH-hosted step {direction:"wait"} from paused x2,y0,turn407 returned {accepted:true,paused:true}; the next state was x2,y0,turn423 (same hp/ids/level) and remained turn423 after 6 s. Log shows input_accepted scheduled_turn=422 then turn_observed turn=423, then repaused. The five-action sequence also had wait at index 2 and its accepted record; the final prediction x2,y0 matched. No turn field was assigned by the bridge.
 - run_steps: a path predicted before the call from get_view: up,wait,right,right,down from (0,0) → (0,-1) → wait → (1,-1) → (2,-1) → (2,0). The DSH call returned requested=5, attempted=5, completed=5, stopped=false and five accepted records in 2314 ms, final_state x2,y0,Cadence,hp6,max_hp6,turn361. The next get_view matched the screenshot. Empty, >16, invalid token and extra-field requests were rejected locally as invalid_actions/invalid_arguments without mailbox entries or state change. The stop-at-first rejection/error envelope is implemented in the reused step state machine and covered by server-shape/contract tests; no live rejection occurred in the successful run to trigger it (read after a timeout, never resend).
 - Settings: get_settings returned music_volume=audio.music.volume 0, sound_volume=audio.sound.volume 0.4, framerate_limit=display.framerate 120, vsync=display.vsync false, writable=["music_volume"]. DSH set_setting music_volume=0.25 returned previous=0,value=0.25,saved=true; get_settings read back 0.25 and SynchronyOptions.lua line 14 read 0.25. Invalid names, non-grid values, range/type violations and extra fields were rejected before the mailbox. DSH set_setting music_volume=0 restored previous=0.25,value=0,saved=true; get_settings and the file line show 0 again. No live-run state changed by these calls; the write/read/restore happened while in the lobby.
 - DSH integration: connector custom-necrodancer-mcp was reconnected after the server edit; the immediate response could be degraded while probing, but mcp_connector_status reports healthy and healthMessage "Host 已注册 9 个工具". The next injected schema exposed get_view, run_steps, get_settings and set_setting as direct tools. No connector settings were edited and no duplicate connector was created.
 - Tests/verification: python -m unittest discover -s tests → 42 tests OK (31 baseline preserved + 11 Phase 6 server tests); smoke checks all 9 tools and a 300 ms no-game timeout; Lua syntax checked with the game's lua51.dll; strict preflight errors=0 warnings=0. Final deliverable/live main.lua SHA-256 50419CA10D55CB3B7DA20C37CD90DD5F4A443A2F1BF50AE2FE79C5052FEF7DB4; server.py SHA-256 E8C4944807A32A5A31028C952BA8453E8E440D4F293B58721F60636F81745E3D. The live whitelist remains ["*"] and blacklist [], not edited by this project.
 - Bug found during acceptance: after adding wait to the schema/Lua, the server's local _call_step still checked ACT_DIRECTIONS, so DSH wait was rejected as invalid_direction. Patched _call_step to use STEP_TOKENS (wait allowed for step/run_steps only; act remains the four directions) with a regression test; reconnected the existing connector and retried successfully. One harmless transient log line stage=read result=fail occurred when the host removed request.json between isFile and readFile during a response cleanup; the request was not lost and no action was repeated. current_turn_id remains a high-rate global counter (not a step count). Local single-player only; no multiplayer/replay-safety claim.

## Phase 7 addendum — guided actions, inventory, named bomb, known map (protocol v1 additive)

**Status:** implemented and validated in the real local single-player game on 2026-12-18. This is still protocol version 1. Existing methods/results keep their shapes. The external MCP server now exposes 14 tools: nd_get_state, nd_act, nd_pause, nd_resume, nd_step, nd_get_view, nd_run_steps, nd_get_settings, nd_set_setting, nd_plan_path, nd_move_to, nd_get_inventory, nd_use_bomb, nd_get_known_map. Evidence: research/phase7-guided-actions/evidence.md. 7G feasibility: research/phase7-lobby-start-feasibility.md.

### plan_path (server-local; params exactly {x, y}); MCP tool nd_plan_path
- Handles a fresh get_view snapshot; does not use the ledger. Outside a run it returns in_run:false, reachable:false, reason:'not_in_run', path:[], directions:[], steps:0 (normal result, no crash). x/y must be JSON integers; invalid_target is returned locally otherwise. Missing/extra fields are invalid_arguments; no input on refusals.
- Deterministic four-neighbour BFS from the snapshot player, traversing ONLY tile kind 'floor'. wall_or_obstacle, hazard, item, unknown and out_of_bounds are never used for a plan; no diagonal, teleport or memory. A floor tile occupied by an entity stays floor: entities are informational, not a collision oracle. Neighbour order: up,right,down,left. Returns in_run:true, reachable:true, start:{x,y}, target:{x,y}, path:[{x,y,direction}], directions:[token...], steps:<count>, observed_turn_id:<snapshot current_turn_id>. Path is shortest, excludes start, includes target. Target == start is reachable:true with empty path and steps 0. In-view non-floor target: reachable:false, reason:'target_not_floor' plus target_kind. Beyond the square radius: reason:'target_outside_view'. observed_turn_id is only the snapshot's counter, not a promise (it is a high-rate global counter, not an action count). plan_path is pure/read-only and never executes anything.

### move_to (server-local; params exactly {x, y}); MCP tool nd_move_to
- Fresh view + same plan first. If unreachable, invalid target or planned steps exceed the fixed cap of 8: isError:true with structured plan fields plus cap:8, reached:false, input_sent:false, reason:<code>, error:{code,message}; no mailbox run_steps request, no retry/replan. A zero-step path returns reached:true with run_steps_called:false, results:[], final_state (snapshot without view), no input.
- Otherwise converts EXACTLY the planned direction list into ONE existing run_steps call. Returns plan fields plus cap:8, run_steps_called:true, requested/attempted/completed/stopped, results, final_state and reached. reached is true only if run_steps says stopped:false, final_state.in_run is true and its x/y equal the requested target. It comes from actual post-state, not from Input.add acceptance. If a step is rejected or final state differs, reached:false with reason such as step_rejected/step_error/not_in_run/final_position_mismatch (or run_steps_error) and the results remain. No automatic replan, second send or retry. The caller re-reads state/view. The view is a frozen observation: not a combat-safety or fresh-world guarantee.
- move_to inherits the bounded run_steps host wait max(--timeout-ms, 1000 + 1000*len(actions)) ms for that one call; other tools keep their existing timeouts. A timeout is ambiguous: never resend/retry move_to; re-read state. A move_to with a zero-length path sends no input.

### get_inventory (mailbox method; params exactly {}); MCP tool nd_get_inventory
- Read-only, bounded; in the lobby it returns exactly {in_run:false}. In-run result includes in_run, player_id, entity_id, inventory records, equipment records, inventory_total, equipment_total, slots (sorted by slot name), slot_count, truncated:{inventory,equipment,slots} and optional gold/diamonds when present. Records only observed facts: id, name, optional quantity, slot, equipped. Each slot: {slot,count,item_ids}; counts come from authoritative slot content, not UI art. Limits: 64 inventory records, 64 equipment records, 32 slots, 64 ids per slot; flags say whether a list was cut. No invented values.

### use_bomb (mailbox method 'bomb'; params exactly {}); MCP tool nd_use_bomb
- The one named non-movement ordinary action. Requires loaded local single-player run and paused (same structured not_in_run / not_local_single_player / not_paused errors). Maps only to Action.Special.BOMB via the same pause-safe machine: wait cooldown -> stateControl.unpause(0) once -> read-only beat window wait -> one gameInput.add(Action.Special.BOMB, playerID) -> observe the turn -> stateControl.pause(0). No arbitrary action id/int; extra fields invalid_arguments.
- Result: {accepted:true,paused:true} or {accepted:false,reason:'input_rejected',paused:true}. accepted means Input.add queued the ordinary action; re-read state/view/inventory. Source: Bomb sets itemCastOnUse SpellcastBomb; registerBombSpell spawns BombLit after its beat fuse. Observed live: inventory consumption, BombLit hp1 present before the effect, then after the fuse BombLit gone and surrounding wall tiles became floor. The bridge assigns no game field.

### get_known_map (server-local, read-only; params {}); MCP tool nd_get_known_map
- Bounded in-memory ExplorationLedger fed only by validated get_view snapshots of this MCP server process. Explicitly not authoritative (authoritative:false); unknown never stored. Merges latest non-unknown kind at each coordinate (capacity 2048); returns tiles, tile_count, counts, identity{level_number,floor,zone}, last_observed_turn_id, observations, last_reset_reason, reset_count, truncated, frontier_hints (bounded 128, sorted), frontier_count, frontier_truncated, note. NOT used by plan_path/move_to and not a substitute for a fresh view. Resets on first observation, out-of-run, level/floor/zone identity change, or turn rewind; get_view/get_state out-of-run also clear it. After leave: tile_count 0, last_reset_reason 'not_in_run', reset_count 1. Hints are only possible frontier coordinates.

### Expanded set_setting / get_settings allowlist
- get_settings now returns writable:['music_volume','sound_volume','vsync'] and the same fixed ordered four settings: music_volume (audio.music.volume), sound_volume (audio.sound.volume), framerate_limit (display.framerate), vsync (display.vsync). framerate_limit stays read-only. sound_volume accepts a finite JSON number in [0,1] on the 0.05 grid, like music_volume; vsync accepts only JSON boolean (not 0/1/'true'). Same flows: settingsStorage.get, user-scope validation, set(LOCAL), readback, saveToFile, readback, restore-on-failure. Fixed names/semantic keys only; never arbitrary keys/files. Invalid params fail before the mailbox. The vsync guard was repaired after a real failure: a legitimate false choice had been converted to nil by a truthy or-idiom; both boolean choices are now recognized.

### Phase 7 verification notes (completed)
- Real DSH-hosted loop (final game v4.2.1-b5713, seed 2047203660): pause at (0,0) turn63, fresh view had 81 tiles; floor-only plan up,up,right,right,right,right to (4,-2); DSH move_to reached:true in 3087 ms, six accepted steps, final x4,y-2,turn157,hp6. After bomb, new view and plan to (4,-3) crossed blast-opened floor; DSH move_to reached:true in 1604 ms, four accepted steps, final x4,y-3,turn345,hp6. Screenshots before/after agree. (Subsequent resume-for-screenshot/re-pause reads gave turn376 etc.; current_turn_id is a high-rate global counter, not action count.)
- plan_path tested by DSH: current tile gives 0 steps; wall gives target_not_floor+wall_or_obstacle; unknown gives target_not_floor+unknown; outside view gives target_outside_view; float gives invalid_target. move_to on those four made no input (run_steps request count 4 before and after) and state stayed x4,-3 turn376. No live target needing >8 steps existed in the 9x9 view: cap refusal is unit-tested only, not live. No live out_of_bounds cell and no live stopped:true run_steps; these are source/unit coverage, not claimed live.
- get_inventory before bomb: Bomb/WeaponDagger/ShovelBasic; bomb slot count1,item_ids[2]; totals 3. DSH use_bomb -> accepted:true,paused:true in 150 ms, state turn204 x4,-2. After view had BombLit id102 at (4,-2),hp1/max_hp1; inventory total2,equipment_total2,bomb slot count0,item_ids[]. After three normal left steps: BombLit gone, hp6 unchanged, viewing same coordinates showed wall_or_obstacle->floor at (3,-3),(4,-3),(5,-3),(5,-2),(3,-1) and unknown->wall_or_obstacle at (5,-4). Real observed game effect; no combat-safety claim.
- After leaving: tile_count 0, observations0,last_reset_reason not_in_run,reset_count1. get_state/get_view/get_inventory return {in_run:false}; plan_path reachablefalse reason not_in_run; move_to/use_bomb/run_steps return safe not_in_run tool errors. Smoke client expects all 14 names and three writable settings; 300ms no-game timeout passed.
- Settings live: initial music_volume0, sound_volume0.4, framerate_limit120, vsyncfalse. DSH then sound_volume 0.4->0.55->0.4 with settings file line43 and get_settings matching; set_setting music was Phase 6. vsync false->true->false after fix, file line134 and get_settings matching. Invalid names/types/ranges returned local errors; get_settings unchanged. Final values restored; game left lobby; no raw config edit by this project. First vsync attempt failed settings_contract because of our false-or-nil bug; first get_settings after reload had timed out because readAllowlistedSettings had been accidentally removed; both fixes tested and reloaded. These were bridge bugs, not game limits.
- Final verification: python -m unittest discover -s tests -> 68 tests OK (42 baseline + 11 planning + 15 Phase 7 server); py_compile OK; Lua syntax via game lua51.dll OK; strict preflight errors0 warnings0. Final deliverable/live main.lua SHA-256 7DF2C588B6C50A076C23B4BF9DC6594C670994D02CE5CA5DB07F6C2E0FCC70BC (both); server.py CD70399FC0B0F4978D1D3C097C225CFDFA7A11BD8F5CC86EB854AFA5D9581AED; planning.py 7486CB915CC9FC38ADD823CD557610EF1DAD0081E383360AF02C41E8063F8023. DSH connector healthy: Host 已注册 14 个工具. Game left in lobby with NecroMCP enabled; old NecroStorageProbe disabled. Local single-player only; no multiplayer/replay-safety claim.

## Phase 23 addendum — v0.3.0 API-family surface (protocol v1 additive)

**Status:** source-reviewed, unit/contract-tested and exercised with synthetic Lua fixtures on 2026-12-19; **not live game-tested in this round**. The wire protocol is still version 1. No new files, requests, transports or envelope fields were added. The external MCP server now exposes 41 tools: the 14 from Phase 7 and 27 new API-family tools. Every tool name now starts with nd_ (breaking rename; no old aliases remain). The bare mailbox method is the MCP tool name with nd_ removed: for example nd_get_music → get_music. The 14 existing methods keep their old bare names and shapes.

### New methods (27; grouped)

| Family | Bare methods (MCP name = nd_ + method) |
|---|---|
| Music / beat / time scale | get_music, get_beat, get_time_scale |
| Autosave / cutscene / character select | get_autosave, get_cutscene, skip_cutscene, get_character_select |
| Chat / blocklist | get_chat, get_blocklist |
| Session / players / instance / co-op | get_session, list_players, get_instance, set_local_coop_count |
| Leaderboards / stats / replays / dungeons | get_leaderboard_summary, get_personal_stats, list_replays, list_dungeons, get_win_streak |
| Localization / menu | list_languages, translate, get_menu |
| Mods / DLC / levels | list_mods, get_mod, get_content_availability, get_level_info, get_level_plan |
| Run summary | get_run_summary |

All argument defaults, allowed ranges and caps are in necrodancer_mcp/v03_tools.py; the prose reference with per-tool returns and limits is docs/v03-tool-families.md. Every new tool has additionalProperties:false. Invalid types, extra keys and out-of-range integers fail locally with invalid_arguments and no mailbox request. Results are sent as the same success envelope containing a JSON object; optional absent values may be omitted or null. A missing game module is reported as api_unavailable; where a summary/availability check has no data, the handler returns the documented available:false instead of inventing fields. The result generally does not define new wire-level error codes beyond these.

### Guarded control: skip_cutscene (MCP nd_skip_cutscene; params {})

- Allowed only when singlePlayer.isActive() is true, the cutscene module reports isActive() true and isFinished() is not true, and replayPlayer.isActive() is not true. Otherwise returns structured errors: not_local_single_player (non-local/replay state) or no_active_cutscene (nothing unfinished active).
- Calls cutscene.skip() with no arguments inside pcall. Its underlying PlayerList.setAttribute returns nil even after a request, so success is reported as {requested:true}, not as a truthy return. Poll get_cutscene to verify. No scene argument, abort flag or seek exists.

### Guarded control: set_local_coop_count (MCP nd_set_local_coop_count; params {count:1..4})

- Allowed only in a local single-player lobby: singlePlayer.isActive() true, gameState.isInLobby() true, no pending game-state transition, and not a duplicate/online session. Rejections: not_local_single_player, not_in_lobby, busy (plus api_unavailable when the module is absent).
- If localCoop.getLocalPlayerCount() equals count: {requested, before, dispatched:false, already_at_count:true} (no call). Otherwise returns {requested, before, dispatched:true} after a protected call to localCoop.setPlayerCount(count, nil). The operation is asynchronous; once dispatched it is not an applied confirmation. Poll get_session (local player/co-op count). A mid-run increase would add only a spectator, so it is not accepted. Do not automatically retry the request.

### Read-only families

- The remaining 25 new tools only read the public values named in the family reference: music state and limits (layer count ≤32), beat snapshot (in-run only; never lazily creates a beatmap), time scale (≤16 regions), autosave predicates, cutscene state, character selection state, chat (limit 1–50, default 20), blocklist (1–200, default 50), session/player/instance context, leaderboard context and cached scores (targets ≤32), personal stats, replay headers (≤50, default 20), dungeon headers (≤50, default 20), win streak state, languages/translation (keys 1–20, each ≤200 chars, text cap 1000), safe menu entries (limit ≤20), mods (limit ≤50, query ≤100), DLC snapshot, current-level info and level plan (limit ≤20), and run summary. They do not send input or call mutators. A read can still return an object with available:false, failure or truncated:true.

### Evidence boundary

- 83 Python standard-library tests pass (68 previous plus v0.3.0 contract/module tests), and Lua 5.1 syntax compile passes for all 10 files. Synthetic fixtures reached all 27 handlers and exercised the two guard paths. No live game, menu, chat, network/platform-save or control-effect observation exists for these 27 tools in this round. Treat their data as source-reviewed API snapshots, not field-confirmed game results. See docs/v03-tool-families.md for details.

## Phase 24 addendum — v0.4.0 read-only diagnostics (protocol v1 additive)

**Status:** source-reviewed and unit-tested; all nine methods were also called live on 2026-12-19 in a paused, restored local single-player run after two live-test → fix rounds. The wire protocol is unchanged (version 1): no new files, request types, transports, envelope fields or state-changing methods. The server now exposes 50 nd_* tools: the 14 core tools, 27 v0.3.0 API-family tools and nine v0.4.0 diagnostics. The MCP name is nd_ + the bare mailbox method name.

### New bare methods

No arguments: get_debug_state, get_performance, get_state_control, get_window_state, get_input_state, get_sync_state, get_replay_state.

Optional limit only: get_profiler {limit: integer 1–20, default 5}; read_log_tail {limit: integer 1–100, default 20}. Pass only those keys; Python validation rejects extras, booleans used as numbers and out-of-range integers with invalid_arguments before a mailbox request. At mailbox level, unknown properties are invalid_params and a missing module is api_unavailable. Success uses the same success envelope and result object as other methods.

### Contract

- All nine handlers are getter-only. They do not execute debug commands or Lua, open/close a console, toggle an overlay, start/stop/clear the profiler, change window focus, inject input, request rollback/resync, load a replay or modify the log.
- Optional fields are omitted when the source getter is nil or unavailable. Snapshots change between calls. A flag is not a permission to call a mutator: no setter or command endpoint is added.
- Bounded outputs: get_profiler returns the last limit log entries and whole-log sample_count/number_count/log_count plus truncated; read_log_tail returns line_count/returned/truncated/clipped and lines [{number,text(≤500 chars),clipped}] after reading the whole log internally. See [v0.4.0 read-only diagnostics](v04-tool-families.md) for every field and cap.

### Shapes corrected from live evidence

- get_performance.render_performance is decoded from the getter's alternating label/value array into a named map (live: 23 names; pair up to 48). It is not the integer-keyed raw array.
- get_input_state.any_key_pressed is true when input.anyKeyPressed() is true, otherwise derived from whether pressed_keys is non-empty (the getter returned nil in ordinary live frames). held_keys and pressed_keys are distinct snapshots; pressed_keys is momentary. A held Shift was not in held_keys in the live check.
- read_log_tail reports returned = #lines and does not count a trailing newline as an extra blank line.

### Evidence boundary

All nine methods returned success in the paused local run after the fixes. get_profiler was observed with log_count:0 because performance logging was off; get_replay_state was observed only while inactive. Active profiler records, active replay branches, and uncommon availability paths are source/unit-checked only. No new state-changing surface exists. Full results and the source of truth are in [v0.4.0 read-only diagnostics](v04-tool-families.md).

## Phase 25 addendum — view radius, named actions and DebugCommand tools (protocol v1 additive)

**Status:** implemented and unit-tested on 2026-12-19; live calls and their boundaries are logged in the maintainer research notes and summarized below. The wire protocol is still version 1; existing shapes remain valid. The MCP surface is now 51 tools: 13 core (the separate bomb tool is gone), 27 API-family, nine diagnostics and two DebugCommand tools.

### Additive view and action parameters

- `get_view` accepts optional `radius`: an integer 1–8 (default 4). The view is a square centred on the player with side `2*radius+1` (at most 17×17 = 289 tiles), still gated by the game's visibility checks. The returned `view.radius` equals the requested radius. The MCP-only `include` field (non-empty unique subset of `tiles`, `entities`, `resources`) is a server-side projection: direct mailbox callers send only `radius` (or `{}`). The server validates the full snapshot and updates the known-map ledger before projecting. Invalid radii return `invalid_params` at the mailbox level or `invalid_arguments` in Python, before any request.
- `act` accepts exactly the 11 named action tokens in its existing `direction` parameter: `up`, `down`, `left`, `right`, `wait`, `bomb`, `item_1`, `item_2`, `spell_1`, `spell_2`, `throw`. They map to the four Directions and `Action.Special` values IDLE (0), BOMB (11), ITEM_1 (9), ITEM_2 (10), SPELL_1 (13), SPELL_2 (14), THROW (12). The MCP `nd_act` tool now accepts `{"action": token}`, or the legacy `{"direction": token}` for directions only. The call still uses one `gameInput.add` call and is not pause-safe. No arbitrary action-id integer is accepted.
- The bare mailbox `bomb` request and the MCP `nd_use_bomb` tool were removed. Use `act` with `{"direction":"bomb"}` (or `nd_act {"action":"bomb"}`). The old pause-safe bomb state machine source remains internal, unreachable from the MCP surface.

### New bare methods (both additive, no arbitrary Lua)

| Bare method | MCP tool | Params |
|---|---|---|
| `list_debug_commands` | `nd_list_debug_commands` | exactly `{}` |
| `run_debug_command` | `nd_run_debug_command` | `{name: string, args?: array}`; name regex `^[A-Za-z_][A-Za-z0-9_]{0,95}$`; 0–16 args; defaults `[]` |

`list_debug_commands` returns `{command_count, commands:[{name, params?}], note}`: direct function entries of `necro.debug.DebugCommands.commands` (sorted), with up-to-16 parameter hints from `DebugUtilities.getParameterNames` when available. Commands registered only through `event.debugCommand` are callable by name but not enumerable. The call is read-only.

`run_debug_command` first requires `necro.debug.DebugEval.isEnabled()` — the same gate as Shift+F4. With the console disabled it returns `debug_console_disabled` and performs no action. With the gate enabled it mirrors the console's session flag by calling `remoteSettings.setLocalOverrideValue("debugConsole.used", true)` and an attempted upload, so the session's leaderboard is disqualified. It then calls `commandsTable[name](unpack(args,1,#args))` inside `pcall`. Success returns `{ok:true,name,args_count,result_type,leaderboard_disabled:true}` plus `result` only for number/boolean or a clipped string (≤400 chars). Errors: `invalid_params`, `api_unavailable`, `debug_console_disabled`, `unknown_command`, `debug_command_failed`, `internal_error`. No Lua source string is accepted; this is not an evaluator. Callers must verify effects with state/view/inventory/log reads and must not claim multiplayer or replay safety.

### Evidence boundary

91 Python standard-library tests pass (including the new view/action and v0.5 contracts). Lua modules pass Lua 5.1 syntax parsing. See [view, actions and DebugCommand reference](v05-tool-families.md) and [CHANGELOGS.md](../CHANGELOGS.md) for detail. API-family tools remain source/unit-only; the nine diagnostics' evidence boundary is unchanged from Phase 24.
