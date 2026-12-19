-- NecroMCP v0.5 debug-command inspection and execution.
-- This is an inert factory: no event registration and no extra tick.
-- Commands are dispatched through necro.debug.DebugCommands.commands,
-- which is the same registry the in-game Lua console uses.
local M = {}

-- The exported commands table is an empty proxy whose __index reaches the real
-- built-ins; pairs(proxy) yields none. Keep the 4.2.1-b5713 built-in names as
-- a versioned catalogue and union them with any raw entries the proxy gained.
local BUILTIN_DEBUG_COMMAND_NAMES = {
    "artificialRollback",
    "assetDL",
    "assetStat",
    "ban",
    "bard",
    "cancelClientTransfer",
    "changePlayerID",
    "char",
    "compileMod",
    "credits",
    "desync",
    "dumpTextPoolKillerName",
    "forceStart",
    "joinBC",
    "joinGalaxy",
    "joinSteam",
    "joinUDP",
    "kick",
    "level",
    "listLeaderboards",
    "lockAchievement",
    "musicSeek",
    "netDebug",
    "overscan",
    "players",
    "print",
    "reconnect",
    "reloadRenderer",
    "reloadShaders",
    "removeLeaderboardEntry",
    "resync",
    "revive",
    "saveDungeon",
    "sendClientTransfer",
    "showLobbyID",
    "skip",
    "songEnd",
    "spawn",
    "spectate",
    "testAssets",
    "testCutscenes",
    "timeScale",
    "transferHost",
    "translateMods",
    "tutorial",
    "unbanAll",
    "unlockAll",
    "win",
}

function M.new(ctx, protocol)
	local oneLine = protocol.oneLine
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

	local function sortedNames()
		local commands = module("necro.debug.DebugCommands")
		local commandsTable = commands and commands.commands
		if type(commandsTable) ~= "table" then return nil end
		local names, seen = {}, {}
		local function add(name)
			if type(name) == "string" and not seen[name] then
				seen[name] = true
				names[#names + 1] = name
			end
		end
		for name in pairs(commandsTable) do add(name) end
		for _, name in ipairs(BUILTIN_DEBUG_COMMAND_NAMES) do add(name) end
		table.sort(names)
		return names, commandsTable
	end

	local function listDebugCommands(params)
		if next(params) ~= nil then return nil, "invalid_params", "list_debug_commands takes no arguments" end
		local names, commandsTable = sortedNames()
		if names == nil then return nil, "api_unavailable", "DebugCommands.commands is not available" end
		local debugUtilities = module("system.debug.DebugUtilities")
		local out = { command_count = #names, commands = {} }
		for _, name in ipairs(names) do
			local record = { name = name }
			if debugUtilities ~= nil and type(debugUtilities.getParameterNames) == "function" then
				local ok, parameterNames = pcall(debugUtilities.getParameterNames, commandsTable[name])
				if ok and type(parameterNames) == "table" then
					local list = {}
					for i = 1, math.min(#parameterNames, 16) do
						if type(parameterNames[i]) == "string" then list[#list + 1] = oneLine(parameterNames[i], 80) end
					end
					record.params = list
				end
			end
			out.commands[#out.commands + 1] = record
		end
		out.note = "DebugCommands.commands table entries (callable from the in-game Lua console). Commands added only via event.debugCommand are callable by name but not enumerable here."
		return out
	end

	local function validArgs(args)
		if args == nil then return {}, true end
		if type(args) ~= "table" then return nil, false end
		local n = 0
		for key in pairs(args) do
			if type(key) ~= "number" or key < 1 or math.floor(key) ~= key then return nil, false end
			if key > n then n = key end
		end
		if n > 16 then return nil, false end
		for i = 1, n do if args[i] == nil then return nil, false end end
		return args, true
	end

	local function runDebugCommand(params)
		if type(params.name) ~= "string" or #params.name == 0 or #params.name > 96 or not params.name:match("^[%a_][%w_]*$") then
			return nil, "invalid_params", "name must be a non-empty debug command name (letters, digits, underscore; max 96 chars)"
		end
		for key in pairs(params) do
			if key ~= "name" and key ~= "args" then return nil, "invalid_params", "run_debug_command accepts only name and optional args" end
		end
		local args, okArgs = validArgs(params.args)
		if not okArgs then return nil, "invalid_params", "args must be an array of 0-16 JSON values" end
		local debugEval = module("necro.debug.DebugEval")
		if debugEval == nil or type(debugEval.isEnabled) ~= "function" then
			return nil, "api_unavailable", "DebugEval.isEnabled is not available"
		end
		local okGate, enabled = pcall(debugEval.isEnabled)
		if not okGate then return nil, "api_unavailable", "DebugEval.isEnabled failed: " .. oneLine(enabled, 240) end
		if enabled ~= true then
			return nil, "debug_console_disabled", "debug console is disabled; enable it in the in-game options first (same gate as the Shift+F4 Lua console)"
		end
		local commands = module("necro.debug.DebugCommands")
		local commandsTable = commands and commands.commands
		if type(commandsTable) ~= "table" then return nil, "api_unavailable", "DebugCommands.commands is not available" end
		-- mirror DebugEval.runScriptInChat: a debug console use disables this
		-- session's leaderboard submissions. No persistent settings are changed.
		local remoteSettings = module("necro.config.RemoteSettings")
		if remoteSettings ~= nil then
			pcall(remoteSettings.setLocalOverrideValue, "debugConsole.used", true)
			pcall(remoteSettings.upload)
		end
		local okCall, result = pcall(commandsTable[params.name], unpack(args, 1, #args))
		if not okCall then
			local message = oneLine(result, 400) or "debug command failed"
			local code = "debug_command_failed"
			if type(message) == "string" and message:match("No such command") then code = "unknown_command" end
			return nil, code, message
		end
		local out = { ok = true, name = params.name, args_count = #args, result_type = type(result), leaderboard_disabled = true }
		if type(result) == "number" or type(result) == "boolean" then out.result = result
		elseif type(result) == "string" then out.result = oneLine(result, 400) end
		return out
	end

	local functions = { list_debug_commands = listDebugCommands, run_debug_command = runDebugCommand }
	local handlers = {}
	for method, fn in pairs(functions) do
		handlers[method] = function(id, params, state)
			local result, code, message = fn(params or {})
			if result ~= nil then return result end
			if code ~= nil then return nil, code, message end
			return nil, "internal_error", "debug command handler returned no result"
		end
	end
	return { handlers = handlers, run = runDebugCommand }
end

return M