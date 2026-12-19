from __future__ import annotations

import contextlib
import io
import json
import tempfile
import unittest
from pathlib import Path

from necrodancer_mcp.uninstall import main

def _make_tree(root: Path, namespace: str = "NecroMCP", mailbox_extra: str | None = None):
    mods = root / "Local" / "NecroDancer" / "mods"
    mod = mods / "NecroMCP"
    (mod / "scripts").mkdir(parents=True)
    (mod / "mod.json").write_text(json.dumps({"namespace": namespace, "name": "NecroMCP"}), encoding="utf-8")
    (mod / "scripts" / "main.lua").write_text("-- marker", encoding="utf-8")
    sibling = mods / "SomeOtherMod"
    sibling.mkdir()
    (sibling / "keep.txt").write_text("keep", encoding="utf-8")
    mailbox = root / "Local" / "NecroDancer" / "NecroMCP"
    mailbox.mkdir()
    (mailbox / "response.json").write_text("{}", encoding="utf-8")
    if mailbox_extra:
        (mailbox / mailbox_extra).write_text("x", encoding="utf-8")
    saves = root / "Local" / "NecroDancer" / "saves"
    saves.mkdir()
    (saves / "keep.sav").write_text("saves are not ours", encoding="utf-8")
    return mods, mod, mailbox, sibling

class UninstallTests(unittest.TestCase):
    def test_preview_yes_and_scoped_cleanup(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            mods, mod, mailbox, sibling = _make_tree(root)
            args = ["--mods-root", str(mods), "--mailbox-dir", str(mailbox)]
            with contextlib.redirect_stdout(io.StringIO()) as out:
                self.assertEqual(main(args), 0)
            self.assertIn("preview", out.getvalue().lower())
            self.assertTrue(mod.is_dir() and mailbox.is_dir())
            with contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(main(args + ["--yes"]), 0)
            self.assertFalse(mod.exists())
            self.assertFalse(mailbox.exists())
            self.assertTrue(sibling.is_dir() and (sibling / "keep.txt").read_text(encoding="utf-8") == "keep")
            self.assertTrue((root / "Local" / "NecroDancer" / "saves" / "keep.sav").is_file())

    def test_refuses_unrecognized_mod_and_changes_nothing(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            mods, mod, mailbox, _ = _make_tree(root, namespace="NotNecroMCP")
            with contextlib.redirect_stdout(io.StringIO()) as out:
                rc = main(["--mods-root", str(mods), "--mailbox-dir", str(mailbox), "--yes"])
            self.assertEqual(rc, 1)
            self.assertIn("refused", out.getvalue())
            self.assertTrue(mod.is_dir() and mailbox.is_dir())

    def test_keep_mailbox_only_removes_the_mod(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            mods, mod, mailbox, _ = _make_tree(root)
            with contextlib.redirect_stdout(io.StringIO()):
                rc = main(["--mods-root", str(mods), "--mailbox-dir", str(mailbox), "--yes", "--keep-mailbox"])
            self.assertEqual(rc, 0)
            self.assertFalse(mod.exists())
            self.assertTrue(mailbox.is_dir())

    def test_force_and_json_machine_output(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            mods, mod, mailbox, _ = _make_tree(root, namespace="NotNecroMCP", mailbox_extra="unexpected.txt")
            with contextlib.redirect_stdout(io.StringIO()) as out:
                rc = main(["--mods-root", str(mods), "--mailbox-dir", str(mailbox), "--yes", "--force", "--json"])
            self.assertEqual(rc, 0)
            payload = json.loads(out.getvalue())
            self.assertTrue(payload["ok"])
            self.assertEqual([t["status"] for t in payload["targets"]], ["removed", "removed"])
            self.assertFalse(mod.exists() or mailbox.exists())

    def test_missing_targets_are_ok(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            missing_mods = root / "none" / "mods"
            missing_mail = root / "none" / "mailbox"
            with contextlib.redirect_stdout(io.StringIO()) as out:
                rc = main(["--mods-root", str(missing_mods), "--mailbox-dir", str(missing_mail), "--yes", "--json"])
            self.assertEqual(rc, 0)
            payload = json.loads(out.getvalue())
            self.assertEqual([t["status"] for t in payload["targets"]], ["not_found", "not_found"])

if __name__ == "__main__":
    unittest.main()
