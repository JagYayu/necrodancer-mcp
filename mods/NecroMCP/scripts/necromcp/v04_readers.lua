-- NecroMCP v0.4 read-only diagnostics.
-- Inert factory module: no event registration. Every entry is a bounded scalar view
-- of a getter-backed API. No debug command, evaluator, profiler control, window
-- control, setting, network or gameplay state is changed.

local M = {}

function M.new(ctx)
	local moduleCache = {}
	local function module(name)
		local cached = moduleCache[name]
		if cached ~= nil then
			if cached == false then return nil end
			return cached
		end
		local ok, result = pcall(require, name)
		if ok and type(result) == "table" then
			moduleCache[name] = result
			return result
		end
		moduleCache[name] = false
		return nil
	end

	local function isFinite(value)
		return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
	end

	local function clip(text, limit)
		if type(text) ~= "string" then return nil end
		if #text <= limit then return text end
		local cut = text:sub(1, limit)
		local i = #cut
		while i > 0 do
			local byte = cut:byte(i)
			if byte < 0x80 then break end
			if byte >= 0xC0 then
				local need = 2
				if byte >= 0xF0 then need = 4 elseif byte >= 0xE0 then need = 3 end
				if #cut - i + 1 < need then cut = cut:sub(1, i - 1) end
				break
			end
			i = i - 1
		end
		return cut
	end

	local function onlyKeys(params, allowed)
		for key in pairs(params) do
			if type(key) ~= "string" or allowed[key] == nil then return false end
		end
		return true
	end

	local function boundedLimit(params, default, maximum)
		if not onlyKeys(params, { limit = true }) then
			return nil, "invalid_params", "only limit is accepted"
		end
		local limit = params.limit
		if limit == nil then limit = default end
		if type(limit) ~= "number" or not isFinite(limit) or math.floor(limit) ~= limit or limit < 1 or limit > maximum then
			return nil, "invalid_params", "limit must be an integer in [1," .. tostring(maximum) .. "]"
		end
		return limit
	end

	local function readBool(mod, name, ...)
		if type(mod) ~= "table" or type(mod[name]) ~= "function" then return nil end
		local ok, value = pcall(mod[name], ...)
		if ok then return value == true end
		return nil
	end

	local function readNumber(mod, name, ...)
		if type(mod) ~= "table" or type(mod[name]) ~= "function" then return nil end
		local ok, value = pcall(mod[name], ...)
		if ok and isFinite(value) then return value end
		return nil
	end

	local function readRaw(mod, name, ...)
		if type(mod) ~= "table" or type(mod[name]) ~= "function" then return nil end
		local ok, value = pcall(mod[name], ...)
		if ok then return value end
		return nil
	end

	local function putBool(out, key, value)
		if value ~= nil then out[key] = value end
	end

	local function putNumber(out, key, value)
		if value ~= nil then out[key] = value end
	end

	local function scalarTree(value, depth)
		if type(value) == "number" then
			if isFinite(value) then return value end
			return nil
		elseif type(value) == "boolean" then
			return value
		elseif type(value) == "string" then
			return clip(value, 240)
		elseif type(value) == "table" and (depth or 0) > 0 then
			local out, count = {}, 0
			for key, item in pairs(value) do
				local keyType = type(key)
				if (keyType == "string" or keyType == "number") and count < 48 then
					local scalar = scalarTree(item, (depth or 0) - 1)
					if scalar ~= nil then
						out[tostring(key)] = scalar
						count = count + 1
					end
				end
			end
			return out
		end
		return nil
	end

	local function stringList(raw, maximum)
		if type(raw) ~= "table" then return nil end
		local out = {}
		for _, value in ipairs(raw) do
			if #out >= maximum then break end
			local text = nil
			if type(value) == "string" then text = clip(value, 80)
			elseif type(value) == "number" and isFinite(value) then text = tostring(value) end
			if text ~= nil then out[#out + 1] = text end
		end
		return out
	end

	local function getDebugState(params)
		if next(params) ~= nil then return nil, "invalid_params", "get_debug_state takes no arguments" end
		local out = {}
		local eval = module("necro.debug.DebugEval")
		local evaluator = module("system.debug.Evaluator")
		local overlay = module("necro.debug.DebugOverlay")
		local perf = module("system.debug.Performance")
		local profiler = module("system.debug.Profiler")
		local errors = module("system.debug.Errors")
		local errorHandler = module("necro.debug.ErrorHandler")
		local evalMode = readBool(eval, "isEnabled")
		out.debug_console = { enabled = evalMode, evaluator_enabled = readBool(evaluator, "isEnabled") }
		out.overlay = {
			enabled = readBool(overlay, "isOverlayEnabled"),
			mode = readNumber(overlay, "getOverlayMode"),
			count = readNumber(overlay, "getOverlayCount"),
		}
		out.performance = {
			enabled = readBool(perf, "isEnabled"),
			lua_jit_profiler_running = readBool(perf, "isLuaJITProfilerRunning"),
		}
		out.profiler = {
			active = readBool(profiler, "isActive"),
			log_limit_reached = readBool(profiler, "isLogLimitReached"),
		}
		local e = {}
		putBool(e, "has_error", readBool(errors, "hasError"))
		putBool(e, "has_load_time_errors", readBool(errors, "hasLoadTimeErrors"))
		putBool(e, "has_only_execution_errors", readBool(errors, "hasOnlyExecutionErrors"))
		putBool(e, "has_blocking_error", readBool(errorHandler, "hasBlockingError"))
		local errorMods = readRaw(errors, "getErrorMods")
		local list = {}
		if type(errorMods) == "table" then
			for _, name in ipairs(errorMods) do
				if type(name) == "string" and #list < 30 then list[#list + 1] = clip(name, 120) end
			end
			table.sort(list)
		end
		e.error_mods = list
		out.errors = e
		return out
	end

	local function getPerformance(params)
		if next(params) ~= nil then return nil, "invalid_params", "get_performance takes no arguments" end
		local perf = module("system.debug.Performance")
		if perf == nil then return nil, "api_unavailable", "system.debug.Performance is not available" end
		local out = {}
		putBool(out, "enabled", readBool(perf, "isEnabled"))
		putBool(out, "lua_jit_profiler_running", readBool(perf, "isLuaJITProfilerRunning"))
		for outKey, fnName in pairs({
			framerate = "getFramerate", total_frame_time = "getTotalFrameTime",
			tick_time = "getTickTime", render_time = "getRenderTime", target_time = "getTargetTime",
		}) do putNumber(out, outKey, readNumber(perf, fnName)) end
		local memory = scalarTree(readRaw(perf, "getMemoryUsage"), 2)
		if type(memory) == "table" then out.memory_usage = memory end
		local ram = scalarTree(readRaw(perf, "getSystemRAM"), 2)
		if type(ram) == "table" then out.system_ram = ram end
		local rawRender = readRaw(perf, "getRenderPerformance")
		if type(rawRender) == "table" then
			-- Live shape: an array of alternating label/value pairs consumed with
			-- for i = 1, #gpu, 2 in DebugOverlay.drawGpuPerf. Do not scalarTree the numeric indices.
			local render, count = {}, 0
			for i = 1, #rawRender, 2 do
				local label, rawValue = rawRender[i], rawRender[i + 1]
				if type(label) == "string" and count < 48 then
					local value = scalarTree(rawValue, 0)
					if value ~= nil then
						render[clip(label, 80)] = value
						count = count + 1
					end
				end
			end
			out.render_performance = render
		end
		return out
	end

	local function getProfiler(params)
		local limit, code, message = boundedLimit(params, 5, 20)
		if limit == nil then return nil, code, message end
		local profiler = module("system.debug.Profiler")
		if profiler == nil then return nil, "api_unavailable", "system.debug.Profiler is not available" end
		local log = readRaw(profiler, "getLog")
		if type(log) ~= "table" then return nil, "api_unavailable", "Profiler.getLog did not return a table" end
		local out = {
			active = readBool(profiler, "isActive"),
			log_limit_reached = readBool(profiler, "isLogLimitReached"),
			log_count = #log,
			recent = {},
		}
		local sampleCount, numberCount = 0, 0
		for i = 1, #log do
			local value = log[i]
			if type(value) == "number" then numberCount = numberCount + 1
			elseif type(value) == "table" then sampleCount = sampleCount + 1 end
		end
		out.sample_count = sampleCount
		out.number_count = numberCount
		local startIndex = math.max(1, #log - limit + 1)
		for i = startIndex, #log do
			local value = log[i]
			local rec = {}
			if type(value) == "number" and isFinite(value) then
				rec.kind = "frame_time"
				rec.value = value
			elseif type(value) == "table" then
				rec.kind = "sample"
				if type(value.times) == "table" then
					local times = {}
					for _, field in ipairs({ "tick", "sleep", "render", "total" }) do
						if isFinite(value.times[field]) then times[field] = value.times[field] end
					end
					rec.times = times
				end
				if type(value.vm) == "string" then rec.vm_preview = clip(value.vm, 240) end
				if isFinite(value.index) then rec.index = value.index end
			else
				rec.kind = "other"
			end
			out.recent[#out.recent + 1] = rec
		end
		out.truncated = #log > limit
		return out
	end

	local function getStateControl(params)
		if next(params) ~= nil then return nil, "invalid_params", "get_state_control takes no arguments" end
		local control = ctx.stateControl
		local out = {}
		for outKey, fnName in pairs({
			start_allowed = "isStartAllowed", pause_allowed = "isPauseAllowed",
			seek_allowed = "isSeekAllowed", restart_allowed = "isRestartAllowed",
			enter_lobby_allowed = "isEnterLobbyAllowed", change_level_allowed = "isChangeLevelAllowed",
			cooldown_active = "isCooldownActive",
		}) do out[outKey] = readBool(control, fnName) end
		return out
	end

	local function getWindowState(params)
		if next(params) ~= nil then return nil, "invalid_params", "get_window_state takes no arguments" end
		local window = module("system.game.Window")
		if window == nil then return nil, "api_unavailable", "system.game.Window is not available" end
		local out = {}
		for outKey, fnName in pairs({
			focused = "isFocused", minimized = "isMinimized", maximized = "isMaximized",
			fullscreen = "isFullscreen", system_ui_visible = "isSystemUIVisible",
		}) do out[outKey] = readBool(window, fnName) end
		for outKey, fnName in pairs({
			width = "getWidth", height = "getHeight", view_width = "getViewWidth",
			view_height = "getViewHeight", framerate_limit = "getFramerateLimit",
		}) do putNumber(out, outKey, readNumber(window, fnName)) end
		return out
	end

	local function getInputState(params)
		if next(params) ~= nil then return nil, "invalid_params", "get_input_state takes no arguments" end
		local input = module("system.game.Input")
		if input == nil then return nil, "api_unavailable", "system.game.Input is not available" end
		local out = {}
		local held = stringList(readRaw(input, "getHeldKeys"), 32)
		local pressed = stringList(readRaw(input, "getPressedKeys"), 32)
		if held then table.sort(held); out.held_keys = held end
		if pressed then table.sort(pressed); out.pressed_keys = pressed end
		putNumber(out, "frame_index", readNumber(input, "getFrameIndex"))
		local anyPressed = readRaw(input, "anyKeyPressed")
		-- Live: input.anyKeyPressed() reads inputCurrentFrame.anyKeyPressed, which is
		-- nil when the flag was not set this frame. Fall back to the pressed list.
		if type(anyPressed) == "boolean" and anyPressed then out.any_key_pressed = true
		elseif pressed ~= nil then out.any_key_pressed = #pressed > 0
		elseif type(anyPressed) == "boolean" then out.any_key_pressed = anyPressed end
		local keyboardVisible = readBool(input, "isOnScreenKeyboardVisible")
		if keyboardVisible ~= nil then out.on_screen_keyboard_visible = keyboardVisible end
		return out
	end

	local function getSyncState(params)
		if next(params) ~= nil then return nil, "invalid_params", "get_sync_state takes no arguments" end
		local cab = ctx.clientActionBuffer
		local out = { action_buffer = {}, rollback = {}, synchronizer = {} }
		local a = out.action_buffer
		local localID = readRaw(ctx.playerList, "getLocalPlayerID")
		if isFinite(localID) then putNumber(a, "latest_turn_id", readNumber(cab, "getLatestTurnID", localID)) end
		putNumber(a, "target_turn_id", readNumber(cab, "getTargetTurnID"))
		putNumber(a, "next_buffer_id", readNumber(cab, "getNextBufferID"))
		putNumber(a, "current_buffer_id", readNumber(cab, "getCurrentBufferID"))
		putBool(a, "rollback_pending", readBool(cab, "isRollbackPending"))
		putBool(a, "sequence_sync_active", readBool(cab, "isSequenceSyncActive"))
		putBool(a, "sequence_sync_complete", readBool(cab, "isSequenceSyncComplete"))
		local ids = readRaw(cab, "getParticipantPlayerIDs")
		if type(ids) == "table" then
			local clean = {}
			for _, id in ipairs(ids) do if isFinite(id) and #clean < 16 then clean[#clean + 1] = id end end
			a.participant_player_ids = clean
		end
		local rollback = module("necro.client.Rollback")
		putNumber(out.rollback, "oldest_stored_turn_id", readNumber(rollback, "getOldestStoredTurnID"))
		putNumber(out.rollback, "minimum_turn_id", readNumber(rollback, "getMinimumTurnID"))
		local synchronizer = module("necro.client.Synchronizer")
		putBool(out.synchronizer, "game_state_synced", readBool(synchronizer, "isGameStateSynced"))
		putBool(out.synchronizer, "deferred_resync_pending", readBool(synchronizer, "isDeferredResynchronizationPending"))
		local note = readRaw(synchronizer, "getDesyncNotification")
		if note ~= nil then out.synchronizer.desync_notification = scalarTree(note, 2) end
		return out
	end

	local function getReplayState(params)
		if next(params) ~= nil then return nil, "invalid_params", "get_replay_state takes no arguments" end
		local rp = module("necro.client.replay.ReplayPlayer")
		if rp == nil then return nil, "api_unavailable", "ReplayPlayer is not available" end
		local out = {}
		for outKey, fnName in pairs({
			ready = "isReady", active = "isActive", lingering = "isLingering",
			level_transition_pending = "isLevelTransitionPending",
			auto_start_pending = "isAutoStartPending", target_level_reached = "isTargetLevelReached",
			auto_skip = "hasAutoSkip",
		}) do putBool(out, outKey, readBool(rp, fnName)) end
		for outKey, fnName in pairs({ level_count = "getLevelCount", player_count = "getPlayerCount",
			auto_skip_target_level = "getAutoSkipTargetLevel", next_level = "getNextLevel" }) do
			putNumber(out, outKey, readNumber(rp, fnName))
		end
		return out
	end

	local function readLogTail(params)
		local limit, code, message = boundedLimit(params, 20, 100)
		if limit == nil then return nil, code, message end
		local debugUtils = module("system.debug.DebugUtilities")
		local text = readRaw(debugUtils, "getLogFileContent")
		if type(text) ~= "string" then return nil, "api_unavailable", "DebugUtilities.getLogFileContent did not return a string" end
		local all = {}
		for line in (text .. "\n"):gmatch("(.-)\n") do
			if line:sub(-1) == "\r" then line = line:sub(1, -2) end
			all[#all + 1] = line
		end
		if #text == 0 then all = {}
		elseif all[#all] == "" then all[#all] = nil end -- an ending newline is not an extra line
		local total = #all
		local first = math.max(1, total - limit + 1)
		local out = { line_count = total, lines = {}, truncated = first > 1, clipped = false }
		for i = first, total do
			local value = all[i]
			local clipped = #value > 500
			if clipped then out.clipped = true end
			out.lines[#out.lines + 1] = { number = i, text = clip(value, 500), clipped = clipped }
		end
		out.returned = #out.lines
		return out
	end

	local functions = {
		get_debug_state = getDebugState,
		get_performance = getPerformance,
		get_profiler = getProfiler,
		get_state_control = getStateControl,
		get_window_state = getWindowState,
		get_input_state = getInputState,
		get_sync_state = getSyncState,
		get_replay_state = getReplayState,
		read_log_tail = readLogTail,
	}
	local handlers = {}
	for method, fn in pairs(functions) do
		handlers[method] = function(id, params, state)
			local result, code, message = fn(params or {})
			if result ~= nil then return result end
			if code ~= nil then return nil, code, message end
			return nil, "internal_error", "reader returned no result"
		end
	end
	return { handlers = handlers }
end

return M
