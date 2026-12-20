# NecroMCP documentation

This is the map of the current documentation. Release history only lives in the root [CHANGELOGS.md](../CHANGELOGS.md).

## Start here

- [README](../README.md) · [简体中文](../README.zh-CN.md) — install, wire an MCP host, and the short safe loop.
- [Agent playbook](agent-playbook.md) · [中文](agent-playbook.zh-CN.md) — practical workflow, guards and recovery.
- [Tool reference](tool-reference.md) · [中文](tool-reference.zh-CN.md) — the single manual for all 84 current nd_* tools, their arguments and annotations.
- [Mailbox protocol](mailbox-protocol.md) · [中文](mailbox-protocol.zh-CN.md) — wire contract for protocol v1.

## Reading paths

| If you need… | Read… |
|---|---|
| Setup or a first safe read | [README](../README.md), then the [agent playbook](agent-playbook.md) |
| One tool's arguments, defaults or warning | [Tool reference](tool-reference.md) |
| What changed in a release | [CHANGELOGS.md](../CHANGELOGS.md) |
| Exact JSON file schema or raw method name | [Mailbox protocol](mailbox-protocol.md) |

## Source of truth

- Python MCP server and validation: [`necrodancer_mcp/server.py`](../necrodancer_mcp/server.py) and the `*_tools.py` registries.
- Game-side Lua: [`mods/NecroMCP/scripts/main.lua`](../mods/NecroMCP/scripts/main.lua) and [`mods/NecroMCP/scripts/necromcp/`](../mods/NecroMCP/scripts/necromcp/).
- Tests: [`tests/`](../tests/).
- Current full registry: 84 (13 core, 27 API-family, 9 read-only diagnostic, 2 DebugCommand, 21 schema/world/menu/soundtrack/Lua tools, 7 scenario/reload/event-trace tools, 2 animation-contract diagnostics, 3 snapshot/scenario/outcome tools). The CLI default `standard` profile lists 50 tools; `minimal` lists 23 and `full` lists all 84 (see README Tool profiles).

## Documentation conventions

`tool-reference.md` is the one current tool reference; do not create per-version tool-family pages. Put release notes in CHANGELOGS.md/CHANGELOGS.zh-CN.md. Contract-changing edits should update the tool registry, tests and this reference together.
