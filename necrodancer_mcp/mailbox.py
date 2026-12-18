"""Host-side file mailbox transport for the NecroDancer Lua bridge.

This is the Python side of docs/mailbox-protocol.md, protocol version 1. It is
not MCP itself: it only publishes one request and waits for its matching answer.
"""

from __future__ import annotations

import json
import os
import sys
import time
import uuid
from pathlib import Path
from typing import Any, Callable

PROTOCOL_VERSION = 1
DEFAULT_TIMEOUT_MS = 1000
REQUEST_FILE = "request.json"
RESPONSE_FILE = "response.json"
REQUEST_TMP = "request.json.tmp"
RESPONSE_TMP = "response.json.tmp"
STALE_FILES = (REQUEST_FILE, RESPONSE_FILE, REQUEST_TMP, RESPONSE_TMP)


class MailboxError(Exception):
    """Base class for mailbox failures visible to the MCP tool layer."""


class MailboxTimeout(MailboxError):
    """No matching response arrived before the client deadline."""


class MailboxProtocolError(MailboxError):
    """A matching response did not have the protocol-1 response shape."""


class MailboxResponseError(MailboxError):
    """The bridge returned a valid protocol error with the matching id."""

    def __init__(self, code: str, message: str):
        self.code = code
        self.message = message
        super().__init__(f"{code}: {message}")


def default_mailbox_dir() -> Path:
    """Return the location matching Storage prefix NecroMCP in USER_DATA_TRANSIENT."""
    local_appdata = os.environ.get("LOCALAPPDATA")
    if local_appdata:
        return Path(local_appdata) / "NecroDancer" / "NecroMCP"
    return Path.home() / "AppData" / "Local" / "NecroDancer" / "NecroMCP"


def _stderr_log(line: str) -> None:
    print(f"[necrodancer-mcp] {line}", file=sys.stderr, flush=True)


def _is_protocol_version(value: Any) -> bool:
    # bool is an int subclass in Python; JSON true must not count as 1.
    return type(value) is int and value == PROTOCOL_VERSION


def _read_json(path: Path) -> Any:
    with path.open("r", encoding="utf-8") as handle:
        return json.load(handle)


class MailboxClient:
    """Synchronous, one-request-at-a-time mailbox client.

    Only one server/client may own a mailbox directory. Startup cleanup is an
    explicit operation so callers can log it before serving their stdio loop.
    """

    def __init__(self, mailbox_dir: str | os.PathLike[str], timeout_ms: int = DEFAULT_TIMEOUT_MS):
        if isinstance(timeout_ms, bool) or not isinstance(timeout_ms, int) or timeout_ms <= 0:
            raise ValueError("timeout_ms must be a positive integer")
        self.mailbox_dir = Path(mailbox_dir)
        self.timeout_ms = timeout_ms
        self.request_path = self.mailbox_dir / REQUEST_FILE
        self.response_path = self.mailbox_dir / RESPONSE_FILE
        self.request_tmp = self.mailbox_dir / REQUEST_TMP
        self.response_tmp = self.mailbox_dir / RESPONSE_TMP
        self._in_flight = False

    def cleanup_stale(self, log: Callable[[str], None] | None = None) -> list[Path]:
        """Remove the four protocol files left by a previous server.

        Nothing is parsed or replayed. Other files are left alone.
        """
        if log is None:
            log = _stderr_log
        self.mailbox_dir.mkdir(parents=True, exist_ok=True)
        removed: list[Path] = []
        for name in STALE_FILES:
            path = self.mailbox_dir / name
            try:
                path.unlink()
            except FileNotFoundError:
                continue
            log(f"removed stale mailbox file: {path}")
            removed.append(path)
        return removed

    def request(self, method: str, params: dict[str, Any]) -> dict[str, Any]:
        """Publish one request and wait for its matching protocol-v1 response."""
        if self._in_flight:
            raise MailboxError("a mailbox request is already in flight")
        if not isinstance(params, dict):
            raise ValueError("params must be an object")

        self._in_flight = True
        request_id = uuid.uuid4().hex
        request = {
            "protocol_version": PROTOCOL_VERSION,
            "id": request_id,
            "method": method,
            "params": params,
        }
        try:
            self._unlink_if_present(self.response_path)
            self._unlink_if_present(self.request_tmp)
            if self.request_path.exists():
                raise MailboxError(
                    "request.json already exists before publication; another request may be "
                    "in flight (restart the server to clear stale files)"
                )

            payload = json.dumps(request, ensure_ascii=False, separators=(",", ":")).encode("utf-8") + b"\n"
            with self.request_tmp.open("wb") as handle:
                handle.write(payload)
                handle.flush()
                os.fsync(handle.fileno())
            os.replace(self.request_tmp, self.request_path)  # atomic publish, same directory
            deadline = time.monotonic() + self.timeout_ms / 1000.0

            while True:
                raw = self._read_response_bytes()
                if raw is not None:
                    response = self._parse_response(raw)
                    if response is not None:
                        accepted = self._accept_response(response, request_id)
                        if accepted is not None:
                            return accepted

                now = time.monotonic()
                if now >= deadline:
                    raise MailboxTimeout(
                        f"no game response within {self.timeout_ms} ms "
                        f"for {method} (request {request_id})"
                    )
                time.sleep(min(0.02, max(0.0, deadline - now)))
        finally:
            try:
                self._remove_request_if_ours(request_id)
            finally:
                self._in_flight = False

    def _read_response_bytes(self) -> bytes | None:
        try:
            return self.response_path.read_bytes()
        except FileNotFoundError:
            return None
        except OSError:
            # Windows may briefly deny a read during a rename. The deadline still bounds the wait.
            return None

    @staticmethod
    def _parse_response(raw: bytes) -> dict[str, Any] | None:
        try:
            message = json.loads(raw.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError):
            # A malformed or stale unrelated response is ignored until the deadline.
            return None
        return message if isinstance(message, dict) else None

    def _accept_response(self, message: dict[str, Any], request_id: str) -> dict[str, Any] | None:
        # A stale or unrelated answer is ignored until the deadline.
        if message.get("id") != request_id or not _is_protocol_version(message.get("protocol_version")):
            return None
        ok = message.get("ok")
        if ok is True:
            result = message.get("result")
            if not isinstance(result, dict):
                raise MailboxProtocolError("matching response has no result object")
            return result
        if ok is False:
            error = message.get("error")
            if (
                isinstance(error, dict)
                and isinstance(error.get("code"), str)
                and isinstance(error.get("message"), str)
            ):
                raise MailboxResponseError(error["code"], error["message"])
            raise MailboxProtocolError("matching error response has a malformed error object")
        raise MailboxProtocolError("matching response has no boolean ok field")

    def _remove_request_if_ours(self, request_id: str, attempts: int = 25) -> None:
        for attempt in range(attempts):
            try:
                request = _read_json(self.request_path)
            except FileNotFoundError:
                return
            except (OSError, UnicodeDecodeError, json.JSONDecodeError) as exc:
                if attempt + 1 < attempts:
                    time.sleep(0.02)
                    continue
                _stderr_log(f"warning: could not inspect own request {request_id}: {exc}")
                return
            if not (isinstance(request, dict) and request.get("id") == request_id):
                return
            try:
                self.request_path.unlink()
                return
            except FileNotFoundError:
                return
            except OSError as exc:
                if attempt + 1 < attempts:
                    time.sleep(0.02)
                    continue
                _stderr_log(f"warning: could not remove own request {request_id}: {exc}")

    @staticmethod
    def _unlink_if_present(path: Path) -> None:
        try:
            path.unlink()
        except FileNotFoundError:
            pass
