-- NecroMCP v0.7 bounded in-memory event trace.
-- Inert factory module: no event registration and no extra tick.
-- start wraps the fire function only for selected events; stop restores it.
local M = {}

function M.new(ctx, readers)
	local std = require("core.StandardLibrary")
	local events = require("system.events.Events")
	local clock = (std.os and std.os.clock) or os.clock
	local state = { active = false, names = {}, wrappers = {}, entries = {}, seq = 0, dropped = 0, max_events = 200, scope = "none" }
	local function isFinite(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end
	local function isInt(v) return isFinite(v) and math.floor(v) == v end
	local function clip(text, limit)
		if #text <= limit then return text end
		return text:sub(1, limit) .. "…"
	end
	local function allowed(params, names)
		for k in pairs(params) do if type(k) ~= "string" or not names[k] then return false end end
		return true
	end

	local function summarize(value, depth, seen)
		local tv = type(value)
		if tv == "nil" or tv == "boolean" then return value end
		if tv == "number" then
			if not isFinite(value) then return tostring(value) end
			return value
		end
		if tv == "string" then return clip(value, 300) end
		if tv ~= "table" then return "<" .. tv .. ">" end
		if seen[value] then return "<cycle>" end
		if depth <= 0 then return "<table>" end
		seen[value] = true
		local out, keys, total = {}, {}, 0
		for k in pairs(value) do
			total = total + 1
			if #keys < 16 then keys[#keys + 1] = k end
		end
		table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
		for i = 1, #keys do
			local k = keys[i]
			local ok, item = pcall(summarize, value[k], depth - 1, seen)
			out[tostring(k)] = ok and item or "<unreadable>"
		end
		if total > #keys then out["__truncated_fields"] = total - #keys end
		seen[value] = nil
		return out
	end

	local function summarizeSafe(value, depth)
		local ok, result = pcall(summarize, value, depth, {})
		if ok then return result end
		return "<summary failed>"
	end

	local function record(name, arg, selectorArg)
		state.seq = state.seq + 1
		local rec = { seq = state.seq, event = name, args = summarizeSafe(arg, 2) }
		if selectorArg ~= nil then rec.selector_arg = summarizeSafe(selectorArg, 1) end
		if #state.entries >= state.max_events then
			table.remove(state.entries, 1)
			state.dropped = state.dropped + 1
		end
		state.entries[#state.entries + 1] = rec
		return rec
	end

	local function restoreAll()
		local restored, conflicts = 0, {}
		for name, wrapper in pairs(state.wrappers) do
			if wrapper.index.fire == wrapper.func then
				wrapper.index.fire = wrapper.original
				restored = restored + 1
			else
				conflicts[#conflicts + 1] = name
			end
		end
		table.sort(conflicts)
		state.wrappers = {}
		state.active = false
		return restored, conflicts
	end

	local function start(params)
		if not allowed(params, { events = true, max_events = true }) then return nil, "invalid_params", "start accepts only events and max_events" end
		if state.active then return nil, "already_active", "event trace is already active; read or stop it before starting another" end
		local maxEvents = params.max_events or 200
		if not isInt(maxEvents) or maxEvents < 1 or maxEvents > 1000 then return nil, "invalid_params", "max_events must be an integer from 1 to 1000" end
		local all = events.getEventTypes()
		local requested = params.events
		local names, seen = {}, {}
		if requested == nil then
			for i = 1, #all do names[#names + 1] = all[i] end
			table.sort(names)
		else
			if type(requested) ~= "table" then return nil, "invalid_params", "events must be an array of event names" end
			if #requested < 1 or #requested > 64 then return nil, "invalid_params", "events must contain 1 to 64 event names" end
			for i = 1, #requested do
				local n = requested[i]
				if type(n) ~= "string" or #n < 1 or #n > 120 then return nil, "invalid_params", "each event name must be a non-empty string (max 120 chars)" end
				if seen[n] then return nil, "invalid_params", "duplicate event name: " .. n end
				seen[n] = true
				names[#names + 1] = n
			end
		end
		for i = 1, #names do
			local name = names[i]
			if events.getSelector(name) == nil then return nil, "invalid_params", "event has no selector (unknown event?): " .. tostring(name) end
		end
		local ok, err = pcall(function()
			for i = 1, #names do
				local name = names[i]
				local selector = events.getSelector(name)
				local mt = std.getmetatable(selector)
				local index = mt and mt.__index
				if type(index) ~= "table" or type(index.fire) ~= "function" then error("selector has no writable __index.fire: " .. tostring(name)) end
				local original = index.fire
				local function wrapped(arg, selectorArg)
					if not state.active then return original(arg, selectorArg) end
					local rec = record(name, arg, selectorArg)
					local t0 = clock()
					local result = original(arg, selectorArg)
					rec.duration_ms = math.floor((clock() - t0) * 1000000 + 0.5) / 1000
					return result
				end
				state.wrappers[name] = { index = index, original = original, func = wrapped }
				index.fire = wrapped
			end
		end)
		if not ok then restoreAll(); return nil, "wrap_failed", tostring(err) end
		state.active = true
		state.names = names
		state.entries = {}
		state.seq = 0
		state.dropped = 0
		state.max_events = maxEvents
		state.scope = requested == nil and "all" or "selected"
		return { ok = true, active = true, scope = state.scope, event_count = #names, max_events = maxEvents, seq = 0, retained = 0, dropped = 0 }
	end

	local function read(params)
		if not allowed(params, { since_seq = true, limit = true }) then return nil, "invalid_params", "read accepts only since_seq and limit" end
		local since = params.since_seq or -1
		if not isInt(since) or since < -1 then return nil, "invalid_params", "since_seq must be an integer >= 0 (or omit it)" end
		local limit = params.limit or 200
		if not isInt(limit) or limit < 1 or limit > 1000 then return nil, "invalid_params", "limit must be an integer from 1 to 1000" end
		local matched = {}
		for i = 1, #state.entries do
			if state.entries[i].seq > since then matched[#matched + 1] = state.entries[i] end
		end
		local first = math.max(1, #matched - limit + 1)
		local out = {}
		for i = first, #matched do out[#out + 1] = matched[i] end
		return { ok = true, active = state.active, scope = state.scope, event_count = #state.names, max_events = state.max_events, seq = state.seq, retained = #state.entries, dropped = state.dropped, since_seq = since, limit = limit, returned = #out, truncated = #matched > limit, entries = out }
	end

	local function stop(params)
		if not allowed(params, {}) then return nil, "invalid_params", "stop accepts no fields" end
		local wasActive = state.active
		local restored, conflicts = 0, {}
		if wasActive then restored, conflicts = restoreAll() end
		return { ok = true, active = false, was_active = wasActive, restored_count = restored, restore_conflicts = conflicts, seq = state.seq, retained = #state.entries, dropped = state.dropped }
	end

	local function clear(params)
		if not allowed(params, {}) then return nil, "invalid_params", "clear accepts no fields" end
		state.entries = {}
		state.seq = 0
		state.dropped = 0
		return { ok = true, cleared = true, active = state.active, scope = state.scope, event_count = #state.names, max_events = state.max_events, seq = 0, retained = 0, dropped = 0 }
	end

	local actions = { start = start, read = read, stop = stop, clear = clear }
	local handlers = {}
	handlers.trace_events = function(id, params, st)
		local action = params.action
		local fn = type(action) == "string" and actions[action] or nil
		if fn == nil then return nil, "invalid_params", "action must be one of start, read, stop, clear" end
		local args = {}
		for key, value in pairs(params) do if key ~= "action" then args[key] = value end end
		return fn(args)
	end
	return { handlers = handlers, stopAll = function() if state.active then restoreAll() end end }
end

return M
