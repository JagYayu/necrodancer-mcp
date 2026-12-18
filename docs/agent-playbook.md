# Agent playbook — necrodancer-mcp v0.2.0

**English** · [简体中文](agent-playbook.zh-CN.md) · [README](../README.md) · [Mailbox protocol](mailbox-protocol.md)

This is the short operating checklist for an agent using the delivered README and protocol. Read README.md first for setup, whitelist precondition and the 14-tool table.

## Boundaries

- Local single-player only; never claim multiplayer or replay safety.
- Allowed: read state/view/settings/inventory/known map; pause/resume; ordinary normal-pipeline player actions (directions, wait, the named Bomb); explicit allowlisted user settings.
- Never assign live game fields (position, HP, enemies, world, turn) or read hidden memory. Do not invent an action id, seed, start-run call or arbitrary settings key.
- One server/owner for the real mailbox. In this DSH workspace use the existing custom-necrodancer-mcp connector tools; do not start a second server or duplicate connector.
- Pause before thinking. Never auto-retry after a timeout or ambiguous outcome.

## Happy path (once the game is in the lobby)

1. Call necrodancer_get_state {}. If it is {"in_run":false}, start a local run manually: reach the lobby floor (Escape closes overlays), then from the default spawn send window-directed keys Down, Down, Left and wait about 1.5 s for the All Zones stair. Call get_state again until in_run:true. There is deliberately no start_run tool.
2. Call necrodancer_pause {}; expect {"paused":true}. Call get_state to confirm the paused snapshot. A short wait and repeat should give identical state including current_turn_id.
3. Call necrodancer_get_view {}. Coordinates: +x right, +y down (up = y−1). A 9×9 radius-4 grid is row-major; only kind floor is a movement candidate. Read tiles and any entity names; entities are informational only. In lobby/out-of-run it returns {"in_run":false}.
4. Pick a floor target from that view, for example (0,−1) only if the returned tile is floor. Call necrodancer_plan_path {"x":...,"y":...}. Expect reachable:true with path/directions; zero steps is valid for the current tile. Wall/unknown/outside/bad integer gives structured refusal; never override it.
5. Call necrodancer_move_to with the same x,y. It takes a fresh view and plan first, refuses before input if invalid or path>8, else makes exactly one run_steps call. Success requires reached:true, which comes from actual final x/y. Call necrodancer_get_view {} again. If reached:false, read state/view and plan anew only from a fresh observation. There is no automatic retry.
6. For one action use necrodancer_step {"direction":"up"|"down"|"left"|"right"|"wait"}; for 1–16 queued steps use necrodancer_run_steps {"actions":[...]} with the same tokens. A result accepted:true,paused:true only says the normal Input.add was accepted and the bridge re-paused. Re-read state/view; it may be a blocked move. act is the old non-paced four-direction tool.
7. Optional: necrodancer_get_inventory {} and necrodancer_get_known_map {}. The ledger is bounded, in-memory, non-authoritative, fed only by validated get_view observations (unknown never stored), resets outside a run or on identity/turn rewind, and must never be used for pathfinding. necrodancer_use_bomb {} is the only special named action (normal BOMB path); re-read state/view/inventory and never assume combat safety.
8. Settings: necrodancer_get_settings {} returns four fixed entries; writable are music_volume, sound_volume (finite [0,1], 0.05 grid) and vsync (JSON boolean). Call necrodancer_set_setting with exactly {"name":"music_volume","value":0.25} etc. Record the previous value, read back, and restore the original before finishing. framerate_limit stays read-only. No raw config edits.

## Guards and recovery

- not_in_run: the run ended. Do not keep calling controls; go back to the lobby stairs (or stop). get_inventory/get_state/get_view return in_run:false; plan_path returns reachable:false/reason not_in_run; move_to/use_bomb/run_steps/step give safe tool errors.
- not_paused: only necrodancer_step/run_steps/use_bomb need a paused state. Call necrodancer_pause {} and re-read. Do not hand-edit turn fields.
- input_rejected or accepted:false: the bridge is still paused (step/act etc. say so where applicable). Read state; choose a fresh view/plan. Do not assume a move.
- No game response within ...: the mailbox timed out; for an action it may already be queued. Read necrodancer_get_state first; do not resend the request. Check the game/mod/connector before retrying. The server already cleans only its four protocol files.
- state_transition_timeout / state_control_rejected: the pause-safe machine could not confirm the requested paused state. Re-read state; do not send further actions blindly.
- invalid_target / invalid_params / invalid_arguments: local validation rejected the call before mailbox/input. Fix only the arguments from the documented schema. A cap refusal from move_to sends no input; re-plan from fresh state.
- No path/move target: plan_path follows only floor tiles. Unknown, wall_or_obstacle, hazard, item and out_of_bounds are forbidden. Floor entities are not a collision guarantee; if the actual result is blocked, stop and re-read.
- Plan was valid earlier but world changed: never reuse stale path coordinates. Fresh get_view → think → plan_path → move_to again.

## Stop and hand off

- In a run: pause via necrodancer_pause {}. To leave by the game's normal menu, from the pause menu with "继续游戏" selected press Down six times, Enter on "退出至大厅", then Enter to confirm "是". Confirm get_state returns {"in_run":false}.
- Restore changed settings and read them back; final known state should be music_volume 0, sound_volume 0.4, framerate_limit 120, vsync false on this machine unless a user explicitly chooses otherwise.
- Leave old NecroStorageProbe disabled; do not delete evidence. End your own standalone server with stdin EOF/Ctrl+C only with no request in flight. Do not delete request.json while a request is pending.
- Keep whitelist/config untouched; the Storage permission is a user prerequisite. Report only observed results and clearly mark unverified branches: out_of_bounds, stopped:true run_steps rejection and >8-step cap refusal are unit/source-only, not live.

---

Next: [Mailbox protocol](mailbox-protocol.md) · [Chinese playbook](agent-playbook.zh-CN.md) · [README](../README.md)
