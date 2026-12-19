#!/usr/bin/env python3
"""Independent stdio smoke client for necrodancer-mcp.

It launches the server, speaks newline-delimited JSON-RPC 2.0 over pipes, and
checks the real MCP sequence: initialize -> notifications/initialized ->
tools/list -> tools/call. It does not import or call the server's mailbox code.
"""

from __future__ import annotations

import argparse
import json
import queue
import subprocess
import sys
import threading
import time
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
GET_STATE_FIELDS = {
    "in_run", "player_id", "entity_id", "entity_name", "hp", "max_hp",
    "x", "y", "level_number", "floor", "zone", "current_turn_id",
}


class SmokeFailure(RuntimeError):
    pass


class McpChild:
    def __init__(self, server_args: list[str], transcript: dict):
        self.transcript = transcript
        self.proc = subprocess.Popen(
            [sys.executable, "-m", "necrodancer_mcp.server", *server_args],
            cwd=str(ROOT),
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            encoding="utf-8",
            bufsize=1,
        )
        self._stdout_queue: queue.Queue[str | None] = queue.Queue()
        self._stderr_lines: list[str] = []
        threading.Thread(target=self._read_stdout, daemon=True).start()
        threading.Thread(target=self._read_stderr, daemon=True).start()
        self._next_id = 0

    def _read_stdout(self) -> None:
        assert self.proc.stdout is not None
        try:
            for line in self.proc.stdout:
                self._stdout_queue.put(line)
        finally:
            self._stdout_queue.put(None)

    def _read_stderr(self) -> None:
        assert self.proc.stderr is not None
        for line in self.proc.stderr:
            self._stderr_lines.append(line.rstrip("\n"))

    def _send(self, message: dict) -> None:
        assert self.proc.stdin is not None
        text = json.dumps(message, ensure_ascii=False, separators=(",", ":"))
        self.proc.stdin.write(text + "\n")
        self.proc.stdin.flush()
        self.transcript["messages"].append({"direction": "send", "message": message})

    def request(self, method: str, params: dict | None = None, wait_s: float = 10.0) -> dict:
        self._next_id += 1
        request_id = self._next_id
        message = {"jsonrpc": "2.0", "id": request_id, "method": method}
        if params is not None:
            message["params"] = params
        self._send(message)
        deadline = time.monotonic() + wait_s
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise SmokeFailure(f"timed out waiting for MCP response id={request_id} ({method})")
            try:
                line = self._stdout_queue.get(timeout=remaining)
            except queue.Empty:
                continue
            if line is None:
                raise SmokeFailure(
                    f"server stdout closed while waiting for id={request_id}; stderr={self.stderr_text()}"
                )
            try:
                response = json.loads(line)
            except json.JSONDecodeError as exc:
                raise SmokeFailure(f"server wrote non-JSON stdout line: {line!r}: {exc}")
            self.transcript["messages"].append({"direction": "recv", "message": response})
            if response.get("id") != request_id:
                raise SmokeFailure(f"unexpected server message id={response.get('id')!r}, expected {request_id}")
            if "error" in response:
                return {"__rpc_error__": response["error"]}
            if "result" not in response:
                raise SmokeFailure(f"response has neither result nor error: {response!r}")
            return response["result"]

    def notify(self, method: str, params: dict | None = None) -> None:
        message = {"jsonrpc": "2.0", "method": method}
        if params is not None:
            message["params"] = params
        self._send(message)

    def stderr_text(self) -> str:
        return "\n".join(self._stderr_lines)

    def close(self) -> None:
        try:
            if self.proc.stdin is not None:
                self.proc.stdin.close()
        except OSError:
            pass
        try:
            self.proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            self.proc.kill()
            self.proc.wait(timeout=5)


def _result_text(tool_result: dict) -> str:
    content = tool_result.get("content")
    if not isinstance(content, list) or not content or not isinstance(content[0], dict):
        raise SmokeFailure(f"tools/call result has no content text: {tool_result!r}")
    if content[0].get("type") != "text" or not isinstance(content[0].get("text"), str):
        raise SmokeFailure(f"tools/call content[0] is not text: {tool_result!r}")
    return content[0]["text"]


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Independent stdio MCP smoke client for necrodancer-mcp")
    parser.add_argument("--mailbox-dir", type=Path, default=None)
    parser.add_argument("--timeout-ms", type=int, default=1000, help="passed to the server")
    parser.add_argument(
        "--expect", choices=("any", "in-run", "not-in-run", "timeout"), default="any",
        help="assert an in-run snapshot, an out-of-run snapshot, or the no-game timeout error",
    )
    parser.add_argument(
        "--act-direction", default=None,
        help="after get_state succeeds, call nd_act with this direction (including invalid test values)",
    )
    parser.add_argument(
        "--expect-act",
        choices=("any", "accepted", "input_blocked", "input_rejected", "invalid_direction",
                 "not_in_run", "not_local_single_player", "timeout"),
        default="any",
        help="assert the act tool result; error expectations require isError=true",
    )
    parser.add_argument(
        "--pause", action="store_true",
        help="after get_state succeeds, call nd_pause and check its paused result",
    )
    parser.add_argument(
        "--resume", action="store_true",
        help="after get_state succeeds, call nd_resume and check its unpaused result",
    )
    parser.add_argument(
        "--step-direction", default=None,
        help="after get_state succeeds, call nd_step with this direction (including invalid values)",
    )
    parser.add_argument(
        "--expect-control",
        choices=("any", "paused", "resumed", "step_accepted", "step_rejected", "not_paused",
                 "not_in_run", "not_local_single_player", "input_blocked", "state_control_rejected",
                 "state_transition_timeout", "invalid_direction", "timeout"),
        default=None,
        help="assert the selected control tool result; errors require isError=true",
    )
    parser.add_argument("--get-view", action="store_true", help="after get_state, call nd_get_view")
    parser.add_argument("--expect-view", choices=("any", "in-run", "not-in-run"), default="any")
    parser.add_argument("--get-inventory", action="store_true", help="after get_state, call nd_get_inventory")
    parser.add_argument("--get-known-map", action="store_true", help="after get_state, call nd_get_known_map")
    parser.add_argument("--plan-path", default=None, metavar="X,Y", help="after get_state, call nd_plan_path")
    parser.add_argument("--get-settings", action="store_true", help="after get_state, call nd_get_settings")
    parser.add_argument("--set-setting", default=None, metavar="NAME=JSON_VALUE", help="after get_state, call nd_set_setting")
    parser.add_argument("--run-steps", default=None, metavar="TOKENS", help="after get_state, call nd_run_steps with comma-separated tokens")
    parser.add_argument("--expect-run-steps", choices=("any", "full", "stopped", "error"), default="any")
    parser.add_argument("--transcript", type=Path, default=None)
    parser.add_argument("--wait-s", type=float, default=None, help="outer wait per MCP request")
    args = parser.parse_args(argv)
    selected_operations = sum((bool(args.pause), bool(args.resume), args.step_direction is not None,
                               bool(args.get_view), bool(args.get_settings), args.set_setting is not None,
                               args.run_steps is not None, bool(args.get_inventory),
                               bool(args.get_known_map), args.plan_path is not None))
    if selected_operations > 1:
        parser.error("choose at most one state-changing/read operation")
    wait_s = args.wait_s if args.wait_s is not None else max(10.0, args.timeout_ms / 1000.0 + 5.0)

    server_args = ["--timeout-ms", str(args.timeout_ms)]
    if args.mailbox_dir is not None:
        server_args += ["--mailbox-dir", str(args.mailbox_dir)]

    transcript: dict = {
        "kind": "necrodancer-mcp-smoke-transcript",
        "started_at_utc": datetime.now(timezone.utc).isoformat(),
        "server_command": [sys.executable, "-m", "necrodancer_mcp.server", *server_args],
        "messages": [],
        "stderr": [],
    }
    child: McpChild | None = None
    summary: dict = {}
    failure: str | None = None
    try:
        child = McpChild(server_args, transcript)
        init = child.request(
            "initialize",
            {
                "protocolVersion": "2025-06-18",
                "capabilities": {},
                "clientInfo": {"name": "necrodancer-mcp-smoke", "version": "0.7.0"},
            },
            wait_s=wait_s,
        )
        if "__rpc_error__" in init:
            raise SmokeFailure(f"initialize failed: {init['__rpc_error__']}")
        if not isinstance(init.get("serverInfo"), dict) or not isinstance(init.get("capabilities"), dict):
            raise SmokeFailure(f"initialize result missing serverInfo/capabilities: {init!r}")
        child.notify("notifications/initialized")

        listed = child.request("tools/list", {}, wait_s=wait_s)
        if "__rpc_error__" in listed:
            raise SmokeFailure(f"tools/list failed: {listed['__rpc_error__']}")
        tools = listed.get("tools")
        if not isinstance(tools, list):
            raise SmokeFailure(f"tools/list has no tools array: {listed!r}")
        tool_names = [tool.get("name") for tool in tools if isinstance(tool, dict)]
        expected_tools = set(json.loads(r'''["nd_get_state","nd_act","nd_pause","nd_resume","nd_step","nd_get_view","nd_run_steps","nd_get_settings","nd_set_setting","nd_plan_path","nd_move_to","nd_get_inventory","nd_get_known_map","nd_get_music","nd_get_beat","nd_get_time_scale","nd_get_autosave","nd_get_cutscene","nd_skip_cutscene","nd_get_character_select","nd_get_chat","nd_get_blocklist","nd_get_session","nd_list_players","nd_get_instance","nd_set_local_coop_count","nd_get_leaderboard_summary","nd_get_personal_stats","nd_list_replays","nd_list_dungeons","nd_get_win_streak","nd_list_languages","nd_translate","nd_get_menu","nd_list_mods","nd_get_mod","nd_get_content_availability","nd_get_level_info","nd_get_level_plan","nd_get_run_summary","nd_get_debug_state","nd_get_performance","nd_get_profiler","nd_get_state_control","nd_get_window_state","nd_get_input_state","nd_get_sync_state","nd_get_replay_state","nd_read_log_tail","nd_list_debug_commands","nd_run_debug_command"]'''))
        if set(tool_names) != expected_tools:
            raise SmokeFailure(f"tools/list must expose exactly {sorted(expected_tools)}: {tool_names}")

        called = child.request(
            "tools/call",
            {"name": "nd_get_state", "arguments": {}},
            wait_s=wait_s,
        )
        if "__rpc_error__" in called:
            raise SmokeFailure(f"tools/call failed at JSON-RPC level: {called['__rpc_error__']}")
        text = _result_text(called)
        summary = {"tools": tool_names, "isError": bool(called.get("isError")), "text": text}

        if called.get("isError"):
            if args.expect != "timeout":
                raise SmokeFailure(f"nd_get_state returned a tool error: {text}")
            if not text.startswith("no game response within"):
                raise SmokeFailure(f"timeout error text has unexpected prefix: {text!r}")
            summary["expectation"] = "timeout"
        else:
            if args.expect == "timeout":
                raise SmokeFailure("expected a no-game timeout, but tools/call succeeded")
            payload = json.loads(text)
            summary["state"] = payload
            if args.expect == "in-run":
                if payload.get("in_run") is not True or set(payload) != GET_STATE_FIELDS:
                    raise SmokeFailure(f"expected a complete in-run snapshot, got: {payload!r}")
            elif args.expect == "not-in-run":
                if payload != {"in_run": False}:
                    raise SmokeFailure(f"expected exactly {{'in_run': False}}, got: {payload!r}")
            summary["expectation"] = args.expect

            if args.act_direction is not None:
                act_called = child.request(
                    "tools/call",
                    {"name": "nd_act", "arguments": {"direction": args.act_direction}},
                    wait_s=wait_s,
                )
                if "__rpc_error__" in act_called:
                    raise SmokeFailure(f"act tools/call failed at JSON-RPC level: {act_called['__rpc_error__']}")
                act_text = _result_text(act_called)
                act_is_error = bool(act_called.get("isError"))
                act_summary: dict = {
                    "direction": args.act_direction,
                    "isError": act_is_error,
                    "text": act_text,
                }
                summary["act"] = act_summary
                expectation = args.expect_act
                if expectation == "any":
                    pass
                elif expectation in ("accepted", "input_blocked", "input_rejected"):
                    if act_is_error:
                        raise SmokeFailure(f"act returned a tool error, not an acceptance result: {act_text}")
                    act_payload = json.loads(act_text)
                    act_summary["result"] = act_payload
                    if expectation == "accepted":
                        expected = {"accepted": True}
                    else:
                        expected = {"accepted": False, "reason": expectation}
                    if act_payload != expected:
                        raise SmokeFailure(f"act result mismatch: expected {expected!r}, got {act_payload!r}")
                else:
                    if not act_is_error:
                        raise SmokeFailure(f"expected an act tool error ({expectation}), got success: {act_text}")
                    if expectation == "invalid_direction":
                        good = act_text.startswith("invalid_direction:")
                    elif expectation == "timeout":
                        good = act_text.startswith("no game response within")
                    else:
                        good = f"({expectation})" in act_text
                    if not good:
                        raise SmokeFailure(f"act error text does not match {expectation}: {act_text!r}")
                summary["act_expectation"] = expectation

        control_kind = None
        if args.pause:
            control_kind = "pause"
        elif args.resume:
            control_kind = "resume"
        elif args.step_direction is not None:
            control_kind = "step"
        if control_kind is not None:
            if control_kind == "pause":
                tool_name, tool_arguments, default_expect = "nd_pause", {}, "paused"
            elif control_kind == "resume":
                tool_name, tool_arguments, default_expect = "nd_resume", {}, "resumed"
            else:
                tool_name = "nd_step"
                tool_arguments = {"direction": args.step_direction}
                default_expect = "any"
            control_called = child.request(
                "tools/call", {"name": tool_name, "arguments": tool_arguments}, wait_s=wait_s
            )
            if "__rpc_error__" in control_called:
                raise SmokeFailure(f"{tool_name} tools/call failed at JSON-RPC level: {control_called['__rpc_error__']}")
            control_text = _result_text(control_called)
            control_is_error = bool(control_called.get("isError"))
            control_summary: dict = {
                "tool": tool_name, "arguments": tool_arguments,
                "isError": control_is_error, "text": control_text,
            }
            summary["control"] = control_summary
            control_expectation = args.expect_control if args.expect_control is not None else default_expect
            if control_expectation == "any":
                pass
            elif control_expectation in ("paused", "resumed"):
                if control_is_error:
                    raise SmokeFailure(f"{tool_name} returned a tool error: {control_text}")
                control_payload = json.loads(control_text)
                expected = {"paused": True if control_expectation == "paused" else False}
                if control_payload != expected:
                    raise SmokeFailure(f"{tool_name} result mismatch: expected {expected!r}, got {control_payload!r}")
                control_summary["result"] = control_payload
            elif control_expectation in ("step_accepted", "step_rejected"):
                if control_is_error:
                    raise SmokeFailure(f"{tool_name} returned a tool error: {control_text}")
                control_payload = json.loads(control_text)
                if control_expectation == "step_accepted":
                    expected = {"accepted": True, "paused": True}
                else:
                    expected = {"accepted": False, "reason": "input_rejected", "paused": True}
                if control_payload != expected:
                    raise SmokeFailure(f"{tool_name} result mismatch: expected {expected!r}, got {control_payload!r}")
                control_summary["result"] = control_payload
            elif control_expectation in ("not_paused", "not_in_run", "not_local_single_player",
                                         "input_blocked", "state_control_rejected", "state_transition_timeout"):
                if not control_is_error:
                    raise SmokeFailure(f"expected {tool_name} tool error ({control_expectation}), got success: {control_text}")
                if f"({control_expectation})" not in control_text:
                    raise SmokeFailure(f"{tool_name} error text does not match {control_expectation}: {control_text!r}")
            elif control_expectation == "invalid_direction":
                if not control_is_error or not control_text.startswith("invalid_direction:"):
                    raise SmokeFailure(f"{tool_name} did not reject invalid_direction locally: {control_text!r}")
            elif control_expectation == "timeout":
                if not control_is_error or not control_text.startswith("no game response within"):
                    raise SmokeFailure(f"{tool_name} did not return the expected timeout error: {control_text!r}")
            else:
                raise SmokeFailure(f"unsupported control expectation: {control_expectation}")
            summary["control_expectation"] = control_expectation

        if (args.get_view or args.get_settings or args.set_setting is not None or args.run_steps is not None
                or args.get_inventory or args.get_known_map or args.plan_path is not None):
            if called.get("isError"):
                raise SmokeFailure("follow-up operation requested but nd_get_state returned an error")

        if args.get_view:
            view_called = child.request("tools/call", {"name": "nd_get_view", "arguments": {}}, wait_s=wait_s)
            if "__rpc_error__" in view_called:
                raise SmokeFailure(f"get_view tools/call failed at JSON-RPC level: {view_called['__rpc_error__']}")
            view_text = _result_text(view_called)
            if view_called.get("isError"):
                raise SmokeFailure(f"nd_get_view returned a tool error: {view_text}")
            view_payload = json.loads(view_text)
            if args.expect_view == "in-run":
                if view_payload.get("in_run") is not True or set(view_payload) != GET_STATE_FIELDS | {"view"}:
                    raise SmokeFailure("get_view did not return in-run state plus view")
            elif args.expect_view == "not-in-run":
                if view_payload != {"in_run": False}:
                    raise SmokeFailure(f"get_view outside run expected exactly {{'in_run': False}}, got {view_payload!r}")
            summary["get_view"] = {"isError": False, "text": view_text, "result": view_payload,
                                   "expectation": args.expect_view}

        if args.get_inventory:
            inventory_called = child.request("tools/call", {"name": "nd_get_inventory", "arguments": {}}, wait_s=wait_s)
            if "__rpc_error__" in inventory_called:
                raise SmokeFailure(f"get_inventory tools/call failed at JSON-RPC level: {inventory_called['__rpc_error__']}")
            inventory_text = _result_text(inventory_called)
            if inventory_called.get("isError"):
                raise SmokeFailure(f"nd_get_inventory returned a tool error: {inventory_text}")
            inventory_payload = json.loads(inventory_text)
            if inventory_payload.get("in_run") is True and not isinstance(inventory_payload.get("slots"), list):
                raise SmokeFailure("get_inventory in-run result has no slots list")
            summary["get_inventory"] = {"isError": False, "text": inventory_text, "result": inventory_payload}

        if args.get_known_map:
            known_called = child.request("tools/call", {"name": "nd_get_known_map", "arguments": {}}, wait_s=wait_s)
            if "__rpc_error__" in known_called:
                raise SmokeFailure(f"get_known_map tools/call failed at JSON-RPC level: {known_called['__rpc_error__']}")
            known_text = _result_text(known_called)
            if known_called.get("isError"):
                raise SmokeFailure(f"nd_get_known_map returned a tool error: {known_text}")
            known_payload = json.loads(known_text)
            if known_payload.get("authoritative") is not False:
                raise SmokeFailure("get_known_map must be marked non-authoritative")
            summary["get_known_map"] = {"isError": False, "text": known_text, "result": known_payload}

        if args.plan_path is not None:
            try:
                x_text, y_text = args.plan_path.split(",", 1)
                plan_arguments = {"x": int(x_text.strip()), "y": int(y_text.strip())}
            except ValueError as exc:
                raise SmokeFailure(f"--plan-path must be X,Y integers: {exc}")
            plan_called = child.request("tools/call", {"name": "nd_plan_path", "arguments": plan_arguments}, wait_s=wait_s)
            if "__rpc_error__" in plan_called:
                raise SmokeFailure(f"plan_path tools/call failed at JSON-RPC level: {plan_called['__rpc_error__']}")
            plan_text = _result_text(plan_called)
            if plan_called.get("isError"):
                raise SmokeFailure(f"nd_plan_path returned a tool error: {plan_text}")
            plan_payload = json.loads(plan_text)
            if not isinstance(plan_payload, dict) or "reachable" not in plan_payload:
                raise SmokeFailure("get_plan_path response has no reachable field")
            summary["plan_path"] = {"arguments": plan_arguments, "isError": False, "text": plan_text, "result": plan_payload}

        if args.get_settings:
            settings_called = child.request("tools/call", {"name": "nd_get_settings", "arguments": {}}, wait_s=wait_s)
            if "__rpc_error__" in settings_called:
                raise SmokeFailure(f"get_settings tools/call failed at JSON-RPC level: {settings_called['__rpc_error__']}")
            settings_text = _result_text(settings_called)
            if settings_called.get("isError"):
                raise SmokeFailure(f"nd_get_settings returned a tool error: {settings_text}")
            settings_payload = json.loads(settings_text)
            if settings_payload.get("writable") != ["music_volume", "sound_volume", "vsync"] or len(settings_payload.get("settings", [])) != 4:
                raise SmokeFailure("get_settings returned an unexpected allowlist shape")
            summary["get_settings"] = {"isError": False, "text": settings_text, "result": settings_payload}

        if args.set_setting is not None:
            if "=" not in args.set_setting:
                raise SmokeFailure("--set-setting must be NAME=JSON_VALUE")
            setting_name, setting_raw = args.set_setting.split("=", 1)
            try:
                setting_value = json.loads(setting_raw)
            except json.JSONDecodeError as exc:
                raise SmokeFailure(f"--set-setting value is not JSON: {exc}")
            setting_arguments = {"name": setting_name, "value": setting_value}
            setting_called = child.request("tools/call", {"name": "nd_set_setting", "arguments": setting_arguments}, wait_s=wait_s)
            if "__rpc_error__" in setting_called:
                raise SmokeFailure(f"set_setting tools/call failed at JSON-RPC level: {setting_called['__rpc_error__']}")
            setting_text = _result_text(setting_called)
            setting_summary = {"arguments": setting_arguments, "isError": bool(setting_called.get("isError")), "text": setting_text}
            if not setting_summary["isError"]:
                setting_summary["result"] = json.loads(setting_text)
            summary["set_setting"] = setting_summary

        if args.run_steps is not None:
            actions = [part.strip() for part in args.run_steps.split(",")]
            steps_wait_s = max(wait_s, 5 + args.timeout_ms / 1000.0 + len(actions))
            steps_called = child.request("tools/call", {"name": "nd_run_steps", "arguments": {"actions": actions}}, wait_s=steps_wait_s)
            if "__rpc_error__" in steps_called:
                raise SmokeFailure(f"run_steps tools/call failed at JSON-RPC level: {steps_called['__rpc_error__']}")
            steps_text = _result_text(steps_called)
            steps_is_error = bool(steps_called.get("isError"))
            steps_summary = {"arguments": {"actions": actions}, "isError": steps_is_error, "text": steps_text}
            if steps_is_error:
                if args.expect_run_steps in ("full", "stopped"):
                    raise SmokeFailure(f"run_steps returned a tool error: {steps_text}")
            else:
                if args.expect_run_steps == "error":
                    raise SmokeFailure(f"run_steps expected a tool error, got: {steps_text}")
                steps_payload = json.loads(steps_text)
                steps_summary["result"] = steps_payload
                if args.expect_run_steps == "full" and (steps_payload.get("stopped") is not False or steps_payload.get("completed") != len(actions)):
                    raise SmokeFailure("run_steps did not complete the requested sequence")
                if args.expect_run_steps == "stopped":
                    stopped_at = steps_payload.get("stopped_at")
                    if steps_payload.get("stopped") is not True or not isinstance(stopped_at, int) or not 1 <= stopped_at <= len(actions):
                        raise SmokeFailure("run_steps did not report a valid stopped_at")
            summary["run_steps"] = steps_summary

        if args.mailbox_dir is not None:
            summary["mailbox_dir"] = str(args.mailbox_dir)
        if args.transcript is not None:
            summary["transcript"] = str(args.transcript)
        print(json.dumps({"ok": True, **summary}, ensure_ascii=False))
    except Exception as exc:
        failure = f"{type(exc).__name__}: {exc}"
        print(f"smoke client failed: {failure}", file=sys.stderr)
    finally:
        if child is not None:
            child.close()
            transcript["stderr"] = child._stderr_lines
            transcript["returncode"] = child.proc.returncode
        transcript["finished_at_utc"] = datetime.now(timezone.utc).isoformat()
        transcript["outcome"] = "passed" if failure is None else "failed"
        if failure is not None:
            transcript["failure"] = failure
        if args.transcript is not None:
            args.transcript.parent.mkdir(parents=True, exist_ok=True)
            args.transcript.write_text(json.dumps(transcript, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    return 0 if failure is None else 1


if __name__ == "__main__":
    raise SystemExit(main())
