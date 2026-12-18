"""Read-only planning and in-memory observation memory for necrodancer-mcp.

Nothing here talks to the game. The planner receives one validated get_view snapshot
and computes a deterministic BFS over `floor` tiles only. The ledger stores only
tiles that were actually returned as known (not `unknown`) by get_view; it is a
stale observation cache, not an authoritative map.
"""
from __future__ import annotations

from collections import deque
from dataclasses import dataclass, field
from typing import Any, Mapping

DIRECTION_ORDER = ("up", "right", "down", "left")
DIRECTION_DELTAS = {
    "up": (0, -1),
    "right": (1, 0),
    "down": (0, 1),
    "left": (-1, 0),
}
MAX_PLAN_STEPS = 81
MAX_KNOWN_TILES = 2048
MAX_FRONTIER_HINTS = 128
LEDGER_NOTE = ("Observation cache from get_view only; not an authoritative map. "
               "Use a fresh get_view for decisions; unknown tiles are never stored.")


def _point(x: int, y: int) -> dict[str, int]:
    return {"x": x, "y": y}


def _unreachable(snapshot: Mapping[str, Any] | None, target: tuple[int, int], reason: str, **extra: Any) -> dict[str, Any]:
    if snapshot is None:
        result: dict[str, Any] = {
            "in_run": False, "reachable": False, "reason": reason,
            "start": None, "target": _point(*target), "path": [], "directions": [], "steps": 0,
        }
        result.update(extra)
        return result
    result = {
        "in_run": True, "reachable": False, "reason": reason,
        "start": _point(int(snapshot["x"]), int(snapshot["y"])),
        "target": _point(*target), "path": [], "directions": [], "steps": 0,
        "observed_turn_id": int(snapshot["current_turn_id"]),
    }
    result.update(extra)
    return result


def plan_path(snapshot: Mapping[str, Any] | None, target_x: int, target_y: int) -> dict[str, Any]:
    """Shortest deterministic orthogonal path using only kind == 'floor' tiles.

    A path record is the destination of a step plus that step's direction; the
    starting tile is in `start`, not in `path`. Neighbor iteration order is
    DIRECTION_ORDER (up, right, down, left), making ties deterministic.
    """
    if isinstance(target_x, bool) or isinstance(target_y, bool) or not isinstance(target_x, int) or not isinstance(target_y, int):
        raise ValueError("target coordinates must be integers")
    target = (target_x, target_y)
    if snapshot is None or snapshot.get("in_run") is False:
        return _unreachable(None, target, "not_in_run")
    sx, sy = snapshot["x"], snapshot["y"]
    if not isinstance(sx, int) or isinstance(sx, bool) or not isinstance(sy, int) or isinstance(sy, bool):
        raise ValueError("snapshot start coordinates must be integers")
    view = snapshot.get("view")
    if not isinstance(view, Mapping) or not isinstance(view.get("tiles"), list):
        raise ValueError("snapshot has no view.tiles")
    kinds: dict[tuple[int, int], str] = {}
    for tile in view["tiles"]:
        if not isinstance(tile, Mapping) or not isinstance(tile.get("x"), int) or not isinstance(tile.get("y"), int) or not isinstance(tile.get("kind"), str):
            raise ValueError("malformed view tile")
        kinds[(tile["x"], tile["y"])] = tile["kind"]
    if (sx, sy) not in kinds:
        return _unreachable(snapshot, target, "start_outside_view")
    if target not in kinds:
        return _unreachable(snapshot, target, "target_outside_view")
    start_kind, target_kind = kinds[(sx, sy)], kinds[target]
    if start_kind != "floor":
        return _unreachable(snapshot, target, "start_not_floor", start_kind=start_kind)
    if target_kind != "floor":
        return _unreachable(snapshot, target, "target_not_floor", target_kind=target_kind)
    if target == (sx, sy):
        return {
            "in_run": True, "reachable": True, "start": _point(sx, sy),
            "target": _point(*target), "path": [], "directions": [], "steps": 0,
            "observed_turn_id": int(snapshot["current_turn_id"]),
        }
    queue: deque[tuple[int, int]] = deque([(sx, sy)])
    visited = {(sx, sy)}
    came_from: dict[tuple[int, int], tuple[tuple[int, int], str]] = {}
    while queue:
        cx, cy = queue.popleft()
        for name in DIRECTION_ORDER:
            dx, dy = DIRECTION_DELTAS[name]
            nxt = (cx + dx, cy + dy)
            if nxt in visited or kinds.get(nxt) != "floor":
                continue
            visited.add(nxt)
            came_from[nxt] = ((cx, cy), name)
            if nxt == target:
                queue.clear()
                break
            queue.append(nxt)
        else:
            continue
        if target in came_from:
            break
    if target not in came_from:
        return _unreachable(snapshot, target, "no_floor_path")
    reverse_path: list[dict[str, Any]] = []
    cur = target
    while cur != (sx, sy):
        prev, direction = came_from[cur]
        reverse_path.append({"x": cur[0], "y": cur[1], "direction": direction})
        cur = prev
    path = list(reversed(reverse_path))
    if len(path) > MAX_PLAN_STEPS:
        raise ValueError("path exceeded bounded 81-tile view")
    return {
        "in_run": True, "reachable": True, "start": _point(sx, sy),
        "target": _point(*target), "path": path,
        "directions": [step["direction"] for step in path],
        "steps": len(path),
        "observed_turn_id": int(snapshot["current_turn_id"]),
    }


@dataclass
class ExplorationLedger:
    """Bounded, process-local memory of tiles known from validated get_view results.

    Identity uses only fields exposed by get_view (level_number, floor, zone) plus
    current_turn_id monotonicity as a heuristic to notice a restarted run. A true
    run UUID is not exposed by the current get_view, so two runs at the same
    level/zone/floor with a higher turn and no out-of-run observation between
    them could be merged. The server normally sees an out-of-run view between
    runs and resets there. This cache is never read by plan_path.
    """
    capacity: int = MAX_KNOWN_TILES
    max_frontier_hints: int = MAX_FRONTIER_HINTS
    active: bool = field(default=False, init=False)
    identity: tuple[int, int, int] | None = field(default=None, init=False)
    last_turn: int | None = field(default=None, init=False)
    observations: int = field(default=0, init=False)
    last_reset_reason: str = field(default="never_observed", init=False)
    reset_count: int = field(default=0, init=False)
    truncated: bool = field(default=False, init=False)
    _tiles: dict[tuple[int, int], str] = field(default_factory=dict, init=False)

    def reset(self, reason: str) -> None:
        was_active = self.active or bool(self._tiles)
        self.active = False
        self.identity = None
        self.last_turn = None
        self.observations = 0
        self._tiles = {}
        self.truncated = False
        self.last_reset_reason = reason
        if was_active:
            self.reset_count += 1

    def observe(self, snapshot: Mapping[str, Any]) -> None:
        if snapshot.get("in_run") is not True:
            self.reset("not_in_run")
            return
        identity = (snapshot["level_number"], snapshot["floor"], snapshot["zone"])
        turn = snapshot["current_turn_id"]
        if not self.active:
            self.reset("first_observation")
            self.active = True
            self.identity = identity
            self.last_turn = turn
        elif identity != self.identity or (self.last_turn is not None and turn < self.last_turn):
            self.reset("turn_rewound_or_level_changed")
            self.active = True
            self.identity = identity
            self.last_turn = turn
        self.observations += 1
        for tile in snapshot["view"]["tiles"]:
            kind = tile["kind"]
            if kind == "unknown":
                continue
            key = (tile["x"], tile["y"])
            if key not in self._tiles and len(self._tiles) >= self.capacity:
                self.truncated = True
                continue
            self._tiles[key] = kind
        self.last_turn = turn

    def as_dict(self) -> dict[str, Any]:
        if not self.active:
            return {
                "in_run": False, "authoritative": False, "tiles": [],
                "tile_count": 0, "counts": {}, "capacity": self.capacity,
                "observations": 0, "truncated": False,
                "frontier_hints": [], "frontier_count": 0,
                "frontier_truncated": False,
                "last_reset_reason": self.last_reset_reason, "reset_count": self.reset_count,
                "note": LEDGER_NOTE,
            }
        tiles = [{"x": x, "y": y, "kind": kind} for (x, y), kind in sorted(self._tiles.items(), key=lambda item: (item[0][1], item[0][0]))]
        counts: dict[str, int] = {}
        for kind in self._tiles.values():
            counts[kind] = counts.get(kind, 0) + 1
        frontier: set[tuple[int, int]] = set()
        for (x, y), kind in self._tiles.items():
            if kind != "floor":
                continue
            for dx, dy in DIRECTION_DELTAS.values():
                nxt = (x + dx, y + dy)
                if nxt not in self._tiles:
                    frontier.add(nxt)
        frontier_sorted = sorted(frontier, key=lambda p: (p[1], p[0]))
        identity = self.identity or (0, 0, 0)
        return {
            "in_run": True, "authoritative": False, "tiles": tiles,
            "tile_count": len(tiles), "counts": counts, "capacity": self.capacity,
            "observations": self.observations, "truncated": self.truncated,
            "identity": {"level_number": identity[0], "floor": identity[1], "zone": identity[2]},
            "last_observed_turn_id": self.last_turn,
            "frontier_hints": [{"x": x, "y": y} for x, y in frontier_sorted[: self.max_frontier_hints]],
            "frontier_count": len(frontier_sorted),
            "frontier_truncated": len(frontier_sorted) > self.max_frontier_hints,
            "last_reset_reason": self.last_reset_reason, "reset_count": self.reset_count,
            "note": LEDGER_NOTE,
        }
