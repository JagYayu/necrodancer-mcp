# NecroMCP documentation


This is the map for the current **NecroMCP** — a local single-player stdio MCP bridge for Crypt of the NecroDancer + Synchrony.
Choose a language, then choose the depth you need. You do not need to read every document.

## Start here

| Step | English | 简体中文 | Use it when |
|---|---|---|---|
| 1 — Project overview, install and tool reference | [README.md](../README.md) | [README.zh-CN.md](../README.zh-CN.md) | First visit; deciding whether the bridge fits your task. |
| 2 — Operating checklist | [agent-playbook.md](agent-playbook.md) | [agent-playbook.zh-CN.md](agent-playbook.zh-CN.md) | You are an agent about to call a tool in a live run. |
| 3 — Wire reference | [mailbox-protocol.md](mailbox-protocol.md) | [mailbox-protocol.zh-CN.md](mailbox-protocol.zh-CN.md) | You are implementing a client, debugging a request or checking an error code. |
| 4 — API-family reference | [v03-tool-families.md](v03-tool-families.md) | [v03-tool-families.zh-CN.md](v03-tool-families.zh-CN.md) | You need arguments, return fields or guards for one of the 27 read-mostly tools. |
| 5 — Read-only diagnostics | [v04-tool-families.md](v04-tool-families.md) | [v04-tool-families.zh-CN.md](v04-tool-families.zh-CN.md) | You need the nine getter-only diagnostic tools, exact fields, caps or their live-fix history. |
| 6 — View, named actions and DebugCommand | [v05-tool-families.md](v05-tool-families.md) | [v05-tool-families.zh-CN.md](v05-tool-families.zh-CN.md) | You need view radius/include, the 11 action tokens behind `nd_act`, or the gated DebugCommand tools. |

## Reading paths

- **I want to use it now.** → [README](../README.md) § Quick start → [agent playbook](agent-playbook.md) → start with `nd_get_state`.
- **I need one of the 27 API-family tools.** → [API families](v03-tool-families.md); if it is one of the two controls, read that guard before calling. These tools are not live game-tested.
- **I need a debug, performance, window, input, sync or replay diagnostic.** → [read-only diagnostics](v04-tool-families.md); all nine are getter-only and live-called after two fix rounds.
- **I need to shrink a view, use an item/spell action, or run a debug command.** → [view, actions and DebugCommand tools](v05-tool-families.md). `nd_act` uses named normal-action tokens; `nd_run_debug_command` is state-changing and only works with the debug-console gate enabled.
- **I want to judge its safety.** → [README](../README.md) § Safety model → § Known limits and non-claims → [agent playbook](agent-playbook.md) § Guards and recovery.
- **I want to understand the internals.** → [README](../README.md) § How it works → [mailbox protocol](mailbox-protocol.md) → the source-of-truth files below.
- **Something failed.** → first re-read state; then [agent playbook](agent-playbook.md) § Guards and recovery; only after that search the protocol errors.

## Mailbox protocol — where to look

The protocol keeps its original v1 sections and appends the Phase 5–7, Phase 23 and Phase 24 extensions additively. Links below go to the English text; the Chinese edition mirrors its structure.

| Topic | Section |
|---|---|
| Scope and non-goals | [Scope](mailbox-protocol.md#scope) |
| Files, directory, atomic publication, one-request rule | [Transport, directory and files](mailbox-protocol.md#transport-directory-and-files) |
| Request / success / error envelopes | [Message schema](mailbox-protocol.md#message-schema) and [Validation and error codes](mailbox-protocol.md#validation-and-error-codes) |
| Original v1 methods (`get_state`, `act`) | [Methods](mailbox-protocol.md#methods) |
| Pause / resume / step | [Phase 5 addendum](mailbox-protocol.md#phase-5-addendum--pause-resume-step) |
| Timeouts, stale files, cleanup and diagnostics | [Timeout, stale files and cleanup](mailbox-protocol.md#timeout-stale-files-and-cleanup) · [Diagnostics](mailbox-protocol.md#diagnostics) |
| View, wait, short sequences, allowlisted settings | [Phase 6 addendum](mailbox-protocol.md#phase-6-addendum--local-view-wait-bounded-sequence-allowlisted-settings-protocol-v1) |
| Path planning, move_to, inventory, bomb, known map | [Phase 7 addendum](mailbox-protocol.md#phase-7-addendum--guided-actions-inventory-named-bomb-known-map-protocol-v1-additive) |
| v0.3.0 API-family surface | [Phase 23 addendum](mailbox-protocol.md#phase-23-addendum--v030-api-family-surface-protocol-v1-additive) |
| Read-only diagnostics | [Phase 24 addendum](mailbox-protocol.md#phase-24-addendum--v040-read-only-diagnostics-protocol-v1-additive) |
| View radius, named actions, DebugCommand | [Phase 25 addendum](mailbox-protocol.md#phase-25-addendum--view-radius-named-actions-and-debugcommand-tools-protocol-v1-additive) |
| Acceptance notes | Implementation notes and the Phase 5–7 verification blocks inside that file |

## Source of truth

| Area | Files |
|---|---|
| MCP tool definitions, validation and JSON-RPC server | [`necrodancer_mcp/server.py`](../necrodancer_mcp/server.py) |
| v0.3.0 API-family definitions, descriptions and local validation | [`necrodancer_mcp/v03_tools.py`](../necrodancer_mcp/v03_tools.py) |
| Diagnostic definitions and local validation | [`necrodancer_mcp/v04_tools.py`](../necrodancer_mcp/v04_tools.py) |
| DebugCommand definitions and local validation | [`necrodancer_mcp/v05_tools.py`](../necrodancer_mcp/v05_tools.py) |
| File-mailbox client and protocol types | [`necrodancer_mcp/mailbox.py`](../necrodancer_mcp/mailbox.py) |
| Local path planning and bounded movement helpers | [`necrodancer_mcp/planning.py`](../necrodancer_mcp/planning.py) |
| In-game Lua bridge | [`deliverable/NecroMCP/scripts/main.lua`](../deliverable/NecroMCP/scripts/main.lua) (42-line boot glue) |
| Lua bridge modules (inert factories, required from main) | [`deliverable/NecroMCP/scripts/necromcp/`](../deliverable/NecroMCP/scripts/necromcp) |
| Mod manifest | [`deliverable/NecroMCP/mod.json`](../deliverable/NecroMCP/mod.json) |
| Executable contract checks (91 unit tests) | [`tests/`](../tests) |
| Independent stdio smoke client | [`scripts/smoke_client.py`](../scripts/smoke_client.py) |
| Acceptance samples | [`research/phase5-pause-safe-step/`](../research/phase5-pause-safe-step) |
| Package metadata and console entry | [`pyproject.toml`](../pyproject.toml) |

The protocol file records additions by phase rather than rewriting the v1 paragraphs; all extensions are additive. The README and playbook describe the **current** surface: 51 tools (13 core + 27 API-family + 9 read-only diagnostics + 2 DebugCommand tools), three writable settings, 11 named normal-action tokens, and two narrowly guarded controls. The 27 API-family tools are source-reviewed but **not live game-tested**; all nine read-only diagnostics were called live after two fix rounds (with the profiler-inactive/replay-inactive evidence limits noted in that page). See [CHANGELOGS.md](../CHANGELOGS.md) for release history.

## Documentation conventions

- **English** is the reference language for code and protocol text; the Chinese pages are full companion translations.
- Tool names, paths, JSON keys and error codes stay literal in code formatting.
- "Verified" means the stated area was observed in a local single-player run or covered by the named unit test; see the compatibility table in the README for boundaries. API-family tools are unit/synthetic-fixture only, not live-observed; diagnostics were live-called in the paused local run, with the boundaries in their reference page; DebugCommand tools have their own gate and boundary on the v05 page.
- **NecroMCP does not accept pull requests.** Use the repository issue tracker for reproducible reports.
