# NecroMCP documentation

[![Version](https://img.shields.io/badge/version-v0.3.0-2563eb.svg)](https://github.com/JagYayu/necrodancer-mcp/releases/tag/v0.3.0)

This is the map for **NecroMCP v0.3.0** — a local single-player stdio MCP bridge for Crypt of the NecroDancer + Synchrony.
Choose a language, then choose the depth you need. You do not need to read every document.

## Start here

| Step | English | 简体中文 | Use it when |
|---|---|---|---|
| 1 — Project overview, install and tool reference | [README.md](../README.md) | [README.zh-CN.md](../README.zh-CN.md) | First visit; deciding whether the bridge fits your task. |
| 2 — Operating checklist | [agent-playbook.md](agent-playbook.md) | [agent-playbook.zh-CN.md](agent-playbook.zh-CN.md) | You are an agent about to call a tool in a live run. |
| 3 — Wire reference | [mailbox-protocol.md](mailbox-protocol.md) | [mailbox-protocol.zh-CN.md](mailbox-protocol.zh-CN.md) | You are implementing a client, debugging a request or checking an error code. |
| 4 — v0.3.0 API-family reference | [v03-tool-families.md](v03-tool-families.md) | [v03-tool-families.zh-CN.md](v03-tool-families.zh-CN.md) | You need arguments, return fields or guards for one of the 27 new read-mostly tools. |

## Reading paths

- **I want to use it now.** → [README](../README.md) § Quick start → [agent playbook](agent-playbook.md) → start with `nd_get_state`.
- **I need one of the 27 new tools.** → [v0.3.0 API families](v03-tool-families.md); if it is one of the two controls, read that guard before calling. The new tools are not live game-tested in this round.
- **I want to judge its safety.** → [README](../README.md) § Safety model → § Known limits and non-claims → [agent playbook](agent-playbook.md) § Guards and recovery.
- **I want to understand the internals.** → [README](../README.md) § How it works → [mailbox protocol](mailbox-protocol.md) → the source-of-truth files below.
- **Something failed.** → first re-read state; then [agent playbook](agent-playbook.md) § Guards and recovery; only after that search the protocol errors.

## Mailbox protocol — where to look

The protocol keeps its original v1 sections and appends the Phase 5–7 and Phase 23 extensions additively. Links below go to the English text; the Chinese edition mirrors its structure.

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
| Acceptance notes | Implementation notes and the Phase 5–7 verification blocks inside that file |

## Source of truth (v0.3.0)

| Area | Files |
|---|---|
| MCP tool definitions, validation and JSON-RPC server | [`necrodancer_mcp/server.py`](../necrodancer_mcp/server.py) |
| v0.3.0 API-family definitions, descriptions and local validation | [`necrodancer_mcp/v03_tools.py`](../necrodancer_mcp/v03_tools.py) |
| File-mailbox client and protocol types | [`necrodancer_mcp/mailbox.py`](../necrodancer_mcp/mailbox.py) |
| Local path planning and bounded movement helpers | [`necrodancer_mcp/planning.py`](../necrodancer_mcp/planning.py) |
| In-game Lua bridge | [`deliverable/NecroMCP/scripts/main.lua`](../deliverable/NecroMCP/scripts/main.lua) (36-line boot glue) |
| Lua bridge modules (inert factories, required from main) | [`deliverable/NecroMCP/scripts/necromcp/`](../deliverable/NecroMCP/scripts/necromcp) |
| Mod manifest | [`deliverable/NecroMCP/mod.json`](../deliverable/NecroMCP/mod.json) |
| Executable contract checks (83 unit tests) | [`tests/`](../tests) |
| Independent stdio smoke client | [`scripts/smoke_client.py`](../scripts/smoke_client.py) |
| Acceptance samples | [`research/phase5-pause-safe-step/`](../research/phase5-pause-safe-step) |
| Package metadata and console entry | [`pyproject.toml`](../pyproject.toml) |

The protocol file records additions by phase rather than rewriting the v1 paragraphs; all extensions are additive. The README and playbook describe the **current** v0.3.0 surface: 41 tools (14 core + 27 API-family), three writable settings, one named special action, and two narrowly guarded v0.3.0 controls. The v0.3.0 additions are source-reviewed but **not live game-tested** in this round.

## Documentation conventions

- **English** is the reference language for code and protocol text; the Chinese pages are full companion translations.
- Tool names, paths, JSON keys and error codes stay literal in code formatting.
- "Verified" means the stated area was observed in a local single-player run or covered by the named unit test; see the compatibility table in the README for boundaries. v0.3.0 API-family tools are unit/synthetic-fixture only, not live-observed.
- **NecroMCP does not accept pull requests.** Use the repository issue tracker for reproducible reports.
