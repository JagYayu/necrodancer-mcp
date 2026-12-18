from __future__ import annotations

import json
import os
import re
import tempfile
import threading
import time
import unittest
from pathlib import Path

from necrodancer_mcp.mailbox import (
    MailboxClient,
    MailboxError,
    MailboxProtocolError,
    MailboxResponseError,
    MailboxTimeout,
)


def wait_for_json(path: Path, timeout: float = 1.0) -> dict:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        try:
            return json.loads(path.read_text(encoding="utf-8"))
        except (FileNotFoundError, json.JSONDecodeError):
            time.sleep(0.005)
    raise TimeoutError(f"request was not published at {path}")


def publish_response(client: MailboxClient, message: dict) -> None:
    tmp = client.mailbox_dir / "response.json.tmp"
    tmp.write_text(json.dumps(message, separators=(",", ":")), encoding="utf-8")
    os.replace(tmp, client.response_path)


class MailboxClientTests(unittest.TestCase):
    def setUp(self) -> None:
        self._temp = tempfile.TemporaryDirectory(prefix="necromcp-test-")
        self.box = Path(self._temp.name) / "mailbox"
        self.box.mkdir(parents=True)
        self.client = MailboxClient(self.box, timeout_ms=250)

    def tearDown(self) -> None:
        self._temp.cleanup()

    def start_responder(self, make_response):
        def responder():
            request = wait_for_json(self.client.request_path)
            publish_response(self.client, make_response(request))

        thread = threading.Thread(target=responder, daemon=True)
        thread.start()
        return thread

    def test_roundtrip_publishes_expected_fields_and_removes_only_own_request(self):
        observed = {}
        def response(request):
            observed.update(request)
            return {"protocol_version": 1, "id": request["id"], "ok": True,
                    "result": {"in_run": False}}
        thread = self.start_responder(response)
        result = self.client.request("get_state", {})
        thread.join(2)
        self.assertEqual(result, {"in_run": False})
        self.assertEqual(observed["protocol_version"], 1)
        self.assertEqual(observed["method"], "get_state")
        self.assertEqual(observed["params"], {})
        self.assertRegex(observed["id"], r"\A[0-9a-f]{32}\Z")
        self.assertFalse(self.client.request_path.exists())
        self.assertTrue(self.client.response_path.exists())

    def test_matching_error_response_raises_with_code(self):
        thread = self.start_responder(lambda request: {
            "protocol_version": 1, "id": request["id"], "ok": False,
            "error": {"code": "not_in_run", "message": "act requires a loaded local run"},
        })
        with self.assertRaises(MailboxResponseError) as caught:
            self.client.request("act", {"direction": "up"})
        thread.join(2)
        self.assertEqual(caught.exception.code, "not_in_run")
        self.assertIn("act requires a loaded local run", str(caught.exception))
        self.assertFalse(self.client.request_path.exists())

    def test_timeout_removes_own_request_and_says_no_game_response(self):
        client = MailboxClient(self.box, timeout_ms=40)
        started = time.monotonic()
        with self.assertRaises(MailboxTimeout) as caught:
            client.request("get_state", {})
        self.assertLess(time.monotonic() - started, 1.0)
        text = str(caught.exception)
        self.assertTrue(text.startswith("no game response within 40 ms for get_state (request "))
        self.assertFalse(client.request_path.exists())
        self.assertFalse(client.response_path.exists())

    def test_unrelated_response_id_is_ignored_until_timeout_and_left_in_place(self):
        def response(_request):
            return {"protocol_version": 1, "id": "someone-elses-id", "ok": True,
                    "result": {"in_run": True}}
        thread = self.start_responder(response)
        client = MailboxClient(self.box, timeout_ms=40)
        with self.assertRaises(MailboxTimeout):
            client.request("get_state", {})
        thread.join(2)
        survivor = json.loads(client.response_path.read_text(encoding="utf-8"))
        self.assertEqual(survivor["id"], "someone-elses-id")
        self.assertFalse(client.request_path.exists())

    def test_bool_protocol_version_is_not_accepted_as_one(self):
        thread = self.start_responder(lambda request: {
            "protocol_version": True, "id": request["id"], "ok": True,
            "result": {"in_run": False},
        })
        client = MailboxClient(self.box, timeout_ms=40)
        with self.assertRaises(MailboxTimeout):
            client.request("get_state", {})
        thread.join(2)

    def test_matching_malformed_response_is_a_protocol_error(self):
        thread = self.start_responder(lambda request: {
            "protocol_version": 1, "id": request["id"], "ok": True, "result": [],
        })
        with self.assertRaises(MailboxProtocolError):
            self.client.request("get_state", {})
        thread.join(2)

    def test_preexisting_foreign_request_is_not_overwritten_or_removed(self):
        foreign = {"protocol_version": 1, "id": "foreign-request", "method": "act", "params": {"direction": "up"}}
        data = json.dumps(foreign)
        self.client.request_path.write_text(data, encoding="utf-8")
        with self.assertRaises(MailboxError) as caught:
            self.client.request("get_state", {})
        self.assertIn("already exists before publication", str(caught.exception))
        self.assertEqual(self.client.request_path.read_text(encoding="utf-8"), data)
        self.assertFalse(self.client.response_tmp.exists())

    def test_cleanup_stale_removes_only_protocol_files_and_creates_directory(self):
        box = Path(self._temp.name) / "new" / "nested" / "mail"
        logs = []
        removed = MailboxClient(box).cleanup_stale(logs.append)
        self.assertEqual(removed, [])
        for name in ("request.json", "response.json", "request.json.tmp", "response.json.tmp"):
            (box / name).write_text("x", encoding="utf-8")
        keep = box / "unrelated.txt"
        keep.write_text("keep", encoding="utf-8")
        removed = MailboxClient(box).cleanup_stale(logs.append)
        self.assertEqual({p.name for p in removed},
                         {"request.json", "response.json", "request.json.tmp", "response.json.tmp"})
        self.assertEqual(keep.read_text(encoding="utf-8"), "keep")
        self.assertEqual(len(logs), 4)

    def test_cleanup_retries_transient_oserror_then_removes_own_request(self):
        import necrodancer_mcp.mailbox as mailbox_module
        from unittest import mock
        self.client.request_path.write_text(
            json.dumps({"protocol_version": 1, "id": "own-request", "method": "get_state", "params": {}}),
            encoding="utf-8",
        )
        original = mailbox_module._read_json
        calls = {"count": 0}
        def flaky(path):
            if calls["count"] < 2:
                calls["count"] += 1
                raise PermissionError(13, "sharing violation")
            return original(path)
        with mock.patch("necrodancer_mcp.mailbox._read_json", side_effect=flaky):
            self.client._remove_request_if_ours("own-request")
        self.assertEqual(calls["count"], 2)
        self.assertFalse(self.client.request_path.exists())


if __name__ == "__main__":
    unittest.main()
