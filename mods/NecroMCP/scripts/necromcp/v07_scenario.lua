-- NecroMCP v0.7 typed scenario wrappers over built-in DebugCommands.
-- Inert factory module: no event registration and no extra tick.
-- Every wrapper goes through v05 runDebugCommand (DebugEval gate, leaderboard flag).
local M = {}

function M.new(ctx, readers, runDebugCommand)
	local function allowed(params, names)
		for k in pairs(params) do if type(k) ~= "string" or not names[k] then return false end end
		return true
	end
	local function isFinite(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end
	local function isInt(v) return isFinite(v) and math.floor(v) == v end

	local function spawn(params)
		if not allowed(params, { entity_type = true, dx = true, dy = true, attributes = true }) then
			return nil, "invalid_params", "scenario_spawn accepts only entity_type, dx, dy and attributes"
		end
		if type(params.entity_type) ~= "string" or #params.entity_type < 1 or #params.entity_type > 200 then
			return nil, "invalid_params", "entity_type must be a non-empty string (max 200 chars)"
		end
		local dx = params.dx or 0
		local dy = params.dy or 0
		if not isInt(dx) or dx < -64 or dx > 64 or not isInt(dy) or dy < -64 or dy > 64 then
			return nil, "invalid_params", "dx and dy must be integers from -64 to 64"
		end
		if params.attributes ~= nil and type(params.attributes) ~= "table" then
			return nil, "invalid_params", "attributes must be an object when provided"
		end
		local args = { params.entity_type, dx, dy }
		if params.attributes ~= nil then args[4] = params.attributes end
		return runDebugCommand({ name = "spawn", args = args })
	end

	local function gotoLevel(params)
		if not allowed(params, { level_number = true }) then return nil, "invalid_params", "scenario_goto_level accepts only level_number" end
		local n = params.level_number
		if not isInt(n) or n < 1 or n > 999 then return nil, "invalid_params", "level_number must be an integer from 1 to 999" end
		return runDebugCommand({ name = "level", args = { n } })
	end

	local function selectCharacter(params)
		if not allowed(params, { character = true }) then return nil, "invalid_params", "scenario_select_character accepts only character" end
		if type(params.character) ~= "string" or #params.character < 1 or #params.character > 200 then
			return nil, "invalid_params", "character must be a non-empty string (max 200 chars)"
		end
		return runDebugCommand({ name = "char", args = { params.character } })
	end

	local function setTimeScale(params)
		if not allowed(params, { factor = true }) then return nil, "invalid_params", "scenario_set_time_scale accepts only factor" end
		local f = params.factor
		if not isFinite(f) or f < 0.05 or f > 20 then return nil, "invalid_params", "factor must be a finite number from 0.05 to 20" end
		return runDebugCommand({ name = "timeScale", args = { f } })
	end

	local functions = {
		scenario_spawn = spawn,
		scenario_goto_level = gotoLevel,
		scenario_select_character = selectCharacter,
		scenario_set_time_scale = setTimeScale,
	}
	local handlers = {}
	for method, fn in pairs(functions) do
		handlers[method] = function(id, params, state)
			local result, code, message = fn(params or {})
			if result ~= nil then return result end
			return nil, code or "internal_error", message or "scenario handler returned no result"
		end
	end
	return { handlers = handlers }
end

return M
