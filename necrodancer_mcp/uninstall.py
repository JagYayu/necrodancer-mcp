"""Uninstall the NecroMCP in-game mod and its mod-created mailbox directory.

This intentionally does not uninstall the Python package, change MCP host
configuration, or touch save files / the game config. The game must be closed.
Preview is the default; pass --yes to delete.
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import sys
from pathlib import Path
from typing import Any

MOD_NAME = "NecroMCP"
MAILBOX_FILES = {"request.json", "response.json", "response.json.tmp"}


def _localappdata(environ: dict[str, str] | os._Environ[str]) -> Path:
    value = environ.get("LOCALAPPDATA")
    if value:
        return Path(value)
    return Path(environ.get("USERPROFILE") or str(Path.home())) / "AppData" / "Local"


def default_mods_root(environ: dict[str, str] | os._Environ[str] | None = None) -> Path:
    env = os.environ if environ is None else environ
    value = env.get("NECRODANCER_MODS")
    if value:
        return Path(value)
    return _localappdata(env) / "NecroDancer" / "mods"


def default_mailbox_dir(environ: dict[str, str] | os._Environ[str] | None = None) -> Path:
    env = os.environ if environ is None else environ
    value = env.get("NECRODANCER_MAILBOX")
    if value:
        return Path(value)
    return _localappdata(env) / "NecroDancer" / "NecroMCP"


def _recognize_mod(path: Path) -> tuple[bool, str]:
    if not path.is_dir():
        return False, "not a directory"
    try:
        info = json.loads((path / "mod.json").read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        return False, "mod.json is missing or unreadable: " + str(exc)
    if info.get("namespace") != MOD_NAME or info.get("name") != MOD_NAME:
        return False, "mod.json is not the NecroMCP namespace"
    if not (path / "scripts" / "main.lua").is_file():
        return False, "scripts/main.lua is missing"
    return True, "recognized NecroMCP mod directory"


def _recognize_mailbox(path: Path) -> tuple[bool, str, list[str]]:
    if not path.is_dir():
        return False, "not a directory", []
    names = sorted(p.name for p in path.iterdir())
    unexpected = [name for name in names if name not in MAILBOX_FILES]
    if unexpected:
        return False, "unexpected entries: " + ", ".join(unexpected[:8]), unexpected
    return True, "recognized NecroMCP mailbox directory", []


def _remove(path: Path) -> None:
    if path.is_symlink() or path.is_file():
        path.unlink()
    else:
        shutil.rmtree(path)


def _target(kind: str, path: Path, exists_expected: bool, env: dict[str, Any]) -> dict[str, Any]:
    item: dict[str, Any] = {"kind": kind, "path": str(path), "exists": path.exists()}
    if not path.exists():
        item["status"] = "not_found"
        return item
    if kind == "mod":
        ok, detail = _recognize_mod(path)
    else:
        ok, detail, unexpected = _recognize_mailbox(path)
        if unexpected:
            item["unexpected_entries"] = unexpected
    item["recognized"] = ok
    item["detail"] = detail
    item["status"] = "planned" if ok else "refused"
    return item


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(
        prog="necrodancer-mcp-uninstall",
        description="Remove the installed NecroMCP mod and the on-disk mailbox it created. Preview by default; use --yes to delete. The game must be closed.",
    )
    p.add_argument("--yes", "-y", action="store_true", help="Delete the recognized targets (otherwise only preview).")
    p.add_argument("--mods-root", type=Path, default=None, help="NecroDancer mods root (default: %%LOCALAPPDATA%%\\NecroDancer\\mods or NECRODANCER_MODS).")
    p.add_argument("--mailbox-dir", type=Path, default=None, help="Mailbox directory (default: %%LOCALAPPDATA%%\\NecroDancer\\NecroMCP or NECRODANCER_MAILBOX).")
    p.add_argument("--keep-mod", action="store_true", help="Do not touch the installed mod directory.")
    p.add_argument("--keep-mailbox", action="store_true", help="Do not touch the mailbox directory.")
    p.add_argument("--force", action="store_true", help="Remove the paths even when their contents are not recognized.")
    p.add_argument("--json", action="store_true", help="Print machine-readable output.")
    return p


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    mods_root = args.mods_root or default_mods_root()
    mailbox = args.mailbox_dir or default_mailbox_dir()
    targets: list[dict[str, Any]] = []
    if not args.keep_mod:
        targets.append(_target("mod", mods_root / "NecroMCP", True, {}))
    if not args.keep_mailbox:
        targets.append(_target("mailbox", mailbox, True, {}))

    blocked = [t for t in targets if t.get("status") == "refused" and not args.force]
    if args.force:
        for target in targets:
            if target.get("status") == "refused":
                target["status"] = "planned"
                target["forced"] = True
    will_remove = [t for t in targets if t.get("status") == "planned"]
    removed: list[dict[str, Any]] = []
    if args.yes and not blocked:
        for target in will_remove:
            path = Path(target["path"])
            try:
                _remove(path)
                target["status"] = "removed"
                removed.append(target)
            except OSError as exc:
                target["status"] = "failed"
                target["error"] = str(exc)
    ok = not blocked and not any(t.get("status") == "failed" for t in targets)
    result: dict[str, Any] = {
        "ok": ok,
        "dry_run": not args.yes,
        "targets": targets,
        "next_steps": [
            "Disable NecroMCP in the game before deleting it and fully quit the game.",
            "Remove the NecroMCP server entry from your MCP host configuration (for example DSH settings).",
            "Python package (if installed): pip uninstall necrodancer-mcp; or uv tool uninstall necrodancer-mcp. uvx uses an ephemeral environment only.",
        ],
    }
    if args.json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        print("NecroMCP uninstall " + ("preview" if not args.yes else "run"))
        for t in targets:
            label = t["kind"] + ": " + t["path"]
            detail = t.get("detail", "")
            print("  [" + t["status"] + "] " + label + ((" — " + detail) if detail else ""))
        if blocked:
            print("Refused: contents are not recognized. Re-run without a bad override, or use --force only if you are sure.")
        elif args.yes:
            print("Removed " + str(len(removed)) + " target(s).")
        elif will_remove:
            print("Preview only. Re-run with --yes to remove the targets above.")
        print("The Python package and MCP host configuration are not removed by this command.")
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
