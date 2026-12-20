"""Named MCP tool profiles: keep the default model-visible surface at or below 50 tools.

The stdio server still implements the full registry, but tools/list only advertises the
selected profile.  Use --profile full for the complete 84-tool surface.
"""

from __future__ import annotations

DEFAULT_PROFILE = "standard"
PROFILE_ENV = "NECRODANCER_MCP_PROFILE"
PROFILE_NAMES = ("minimal", "standard", "full")

# Essential state/action loop plus the smallest debugging set.
MINIMAL_TOOL_NAMES = (
    "nd_get_state",
    "nd_get_view",
    "nd_act",
    "nd_pause",
    "nd_resume",
    "nd_step",
    "nd_get_inventory",
    "nd_get_beat",
    "nd_get_time_scale",
    "nd_get_errors",
    "nd_read_log_tail",
    "nd_get_debug_state",
    "nd_get_state_control",
    "nd_get_snapshot",
    "nd_get_menu",
    "nd_list_enums",
    "nd_get_enum",
    "nd_get_settings",
    "nd_set_setting",
    "nd_run_steps",
    "nd_plan_path",
    "nd_move_to",
    "nd_get_known_map",
)

# Recommended default: core loop, evidence/diagnostics, schema discovery, snapshot,
# scenario, animation diagnostics, reload and trace. Exactly 50 definitions.
STANDARD_TOOL_NAMES = (
    "nd_get_state",
    "nd_act",
    "nd_pause",
    "nd_resume",
    "nd_step",
    "nd_get_view",
    "nd_run_steps",
    "nd_get_settings",
    "nd_set_setting",
    "nd_plan_path",
    "nd_move_to",
    "nd_get_inventory",
    "nd_get_known_map",
    "nd_get_snapshot",
    "nd_scenario_apply",
    "nd_scenario_reset_run",
    "nd_get_debug_state",
    "nd_get_state_control",
    "nd_get_window_state",
    "nd_get_input_state",
    "nd_get_errors",
    "nd_read_log_tail",
    "nd_get_beat",
    "nd_get_time_scale",
    "nd_get_session",
    "nd_get_menu",
    "nd_get_level_info",
    "nd_get_run_summary",
    "nd_list_mods",
    "nd_get_mod",
    "nd_get_content_availability",
    "nd_list_entity_types",
    "nd_get_entity_schema",
    "nd_list_components",
    "nd_get_component_schema",
    "nd_list_tiles",
    "nd_get_tile_schema",
    "nd_get_segments",
    "nd_list_enums",
    "nd_get_enum",
    "nd_list_custom_actions",
    "nd_query_entities",
    "nd_get_entity",
    "nd_get_tile_at",
    "nd_get_event_handlers",
    "nd_get_animation_contract",
    "nd_validate_sprite_atlas",
    "nd_reload_mod",
    "nd_get_mod_load_report",
    "nd_trace_events",
)

PROFILE_TOOL_NAMES = {"minimal": MINIMAL_TOOL_NAMES, "standard": STANDARD_TOOL_NAMES}

PROFILE_DESCRIPTIONS = {
    "minimal": "Essential state/action loop plus a compact debugging set (23 tools).",
    "standard": "Recommended default: core loop, schema, diagnostics, snapshot, scenario, animations, reload and trace (50 tools).",
    "full": "All 84 nd_* tools; opt in when you need niche API families or dangerous helpers.",
}


def resolve_profile(requested: str | None = None) -> str:
    """Return the canonical profile name or raise ValueError."""
    value = (requested or "").strip().lower()
    if not value:
        value = DEFAULT_PROFILE
    if value not in PROFILE_NAMES:
        raise ValueError("profile must be one of: " + ", ".join(PROFILE_NAMES))
    return value


def visible_tool_names(profile: str) -> tuple[str, ...] | None:
    """Return the allowed names; None means all definitions (the full profile)."""
    if profile not in PROFILE_NAMES:
        raise ValueError("unknown profile: " + profile)
    if profile == "full":
        return None
    return PROFILE_TOOL_NAMES[profile]


def profile_tool_count(profile: str, all_count: int) -> int:
    names = visible_tool_names(profile)
    return all_count if names is None else len(names)

