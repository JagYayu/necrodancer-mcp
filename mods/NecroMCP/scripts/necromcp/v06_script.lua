-- NecroMCP v0.6 arbitrary Lua execution via core.StandardLibrary.loadstring.
-- WARNING: this deliberately bypasses the normal mod sandbox. It is a development
-- escape hatch: code can read or modify client files. Guarded only by an instruction
-- budget, a pcall and JSON-safe result shaping. Inert factory: no event/tick.
local M = {}

function M.new(ctx)
	local stdModule = nil
	local okStd, candidate = pcall(require, "core.StandardLibrary")
	if okStd and type(candidate) == "table" then stdModule = candidate end

	local function clip(text, limit)
		if type(text) ~= "string" then return nil end
		if #text <= limit then return text end
		return text:sub(1, limit)
	end

	local outputStats = nil
	local function jsonSafe(value, depth, seen)
		local kind = type(value)
		if kind == "number" then
			if value == value and value ~= math.huge and value ~= -math.huge then return value end
			return tostring(value)
		end
		if kind == "boolean" or kind == "nil" then return value end
		if kind == "string" then
			local stat = outputStats
			if stat == nil then return clip(value, 4000) end
			stat.original_chars = stat.original_chars + #value
			local n = math.min(#value, stat.remaining)
			stat.remaining = stat.remaining - n
			stat.returned_chars = stat.returned_chars + n
			if n < #value then stat.truncated = true; stat.clipped_strings = stat.clipped_strings + 1 end
			return value:sub(1, n)
		end
		if kind ~= "table" then return nil end
		if (depth or 0) <= 0 then return "<table>" end
		if seen[value] then return "<cycle>" end
		seen[value] = true
		local out, count = {}, 0
		for key, item in pairs(value) do
			if count >= 64 then break end
			if type(key) == "string" or type(key) == "number" then
				local safe = jsonSafe(item, depth - 1, seen)
				if safe ~= nil then out[tostring(key)] = safe; count = count + 1 end
			end
		end
		seen[value] = nil
		return out
	end
	local function runLua(params)
		if stdModule == nil then return nil, "api_unavailable", "core.StandardLibrary is not available" end
		for key in pairs(params) do
			if key ~= "code" and key ~= "args" and key ~= "max_steps" and key ~= "max_output_chars" then
				return nil, "invalid_params", "run_lua accepts only code, optional args and optional max_steps"
			end
		end
		local code = params.code
		if type(code) ~= "string" or #code < 1 or #code > 64000 then
			return nil, "invalid_params", "code must be a non-empty string of at most 64000 characters"
		end
		local args = params.args
		if args == nil then args = {} end
		if type(args) ~= "table" then return nil, "invalid_params", "args must be an array" end
		local argCount = #args
		local maxSteps = params.max_steps
		if maxSteps == nil then maxSteps = 2000000 end
		if type(maxSteps) ~= "number" or maxSteps ~= math.floor(maxSteps) or maxSteps < 1000 or maxSteps > 50000000 then
			return nil, "invalid_params", "max_steps must be an integer from 1000 to 50000000"
		end
		local maxOutput = params.max_output_chars
		if maxOutput == nil then maxOutput = 64000 end
		if type(maxOutput) ~= "number" or maxOutput ~= math.floor(maxOutput) or maxOutput < 256 or maxOutput > 2000000 then
			return nil, "invalid_params", "max_output_chars must be an integer from 256 to 2000000"
		end
		local loader = stdModule.loadstring
		if type(loader) ~= "function" then return nil, "api_unavailable", "StandardLibrary.loadstring is not available" end
		local fn, loadError = loader(code, "=necromcp_run_lua")
		if type(fn) ~= "function" then return { ok = false, stage = "load", error = clip(tostring(loadError), 2000) } end
		-- A loadstring chunk has no script-local environment; expose std and its standard-library fields explicitly.
		local originalEnv
		if type(stdModule.getfenv) == "function" then
			local okEnv, envValue = pcall(stdModule.getfenv, fn)
			if okEnv and type(envValue) == "table" then originalEnv = envValue end
		end
		local loadedModuleExports = nil
		local function getLoadedModule(name)
			if type(name) ~= "string" or #name < 1 or #name > 200 then return nil end
			if loadedModuleExports == nil then
				loadedModuleExports = {}
				local okSL, scriptLoader = pcall(require, "core.ScriptLoader")
				if okSL and type(scriptLoader) == "table" and type(stdModule.debug) == "table" and type(stdModule.debug.getupvalue) == "function" and type(scriptLoader.loadAll) == "function" then
					for i = 1, 64 do
						local upname, loadedScripts = stdModule.debug.getupvalue(scriptLoader.loadAll, i)
						if upname == nil then break end
						if upname == "loadedScripts" and type(loadedScripts) == "table" then
							for scriptName, entry in pairs(loadedScripts) do
								if type(scriptName) == "string" and type(entry) == "table" and entry.exports ~= nil then loadedModuleExports[scriptName] = entry.exports end
							end
							break
						end
					end
				end
			end
			if loadedModuleExports[name] ~= nil then return loadedModuleExports[name] end
			local loaded = stdModule.package and stdModule.package.loaded
			if type(loaded) == "table" and type(loaded[name]) == "table" then return loaded[name] end
			return nil
		end
		if originalEnv ~= nil and type(stdModule.setfenv) == "function" then
			local env = {}
			setmetatable(env, { __index = function(_, key)
				local value = stdModule[key]
				if value ~= nil then return value end
				return originalEnv[key]
			end })
			env.std = stdModule
			env.get_module = getLoadedModule
			if ctx.json ~= nil then
				if type(ctx.json.encode) == "function" then env.json_encode = function(value) return ctx.json.encode(value) end end
				if type(ctx.json.decode) == "function" then env.json_decode = function(text) return ctx.json.decode(text) end end
			end
			if type(originalEnv.require) == "function" then
				env.require = function(name)
					local loaded = stdModule.package and stdModule.package.loaded
					if type(loaded) == "table" and loaded[name] ~= nil then return loaded[name] end
					return originalEnv.require(name)
				end
			end
			pcall(stdModule.setfenv, fn, env)
		end
		local debugLib = stdModule.debug
		local budgetExceeded = false
		local hookSet = false
		if type(debugLib) == "table" and type(debugLib.sethook) == "function" then
			local function hook()
				budgetExceeded = true
				error("run_lua instruction budget exceeded", 0)
			end
			hookSet = pcall(debugLib.sethook, hook, "", maxSteps)
		end
		local started = (stdModule.os and type(stdModule.os.clock) == "function") and stdModule.os.clock() or nil
		local pack = {}
		local okCall, callError = pcall(function()
			local values = { n = 0 }
			-- Calling through a small wrapper preserves nil and multiple return values.
			local function collect(...)
				values.n = select("#", ...)
				for i = 1, values.n do values[i] = select(i, ...) end
			end
			collect(fn(stdModule.unpack(args, 1, argCount)))
			pack = values
		end)
		if hookSet then pcall(debugLib.sethook) end
		local elapsed = started and (stdModule.os.clock() - started) * 1000 or nil
		if not okCall then
			return { ok = false, stage = "run", error = clip(tostring(callError), 4000), budget_exceeded = budgetExceeded, max_steps = maxSteps }
		end
		local results = {}
		local count = math.min(pack.n or 0, 16)
		outputStats = { max = maxOutput, remaining = maxOutput, original_chars = 0, returned_chars = 0, truncated = false, clipped_strings = 0 }
		for i = 1, count do
			results[i] = { type = type(pack[i]), value = jsonSafe(pack[i], 4, {}) }
		end
		local stats = outputStats; outputStats = nil
		return { ok = true, stage = "done", result_count = pack.n or 0, returned = count, omitted_result_count = math.max(0, (pack.n or 0) - count), results = results, budget_exceeded = budgetExceeded, max_steps = maxSteps, elapsed_ms = elapsed, max_output_chars = maxOutput, output_chars = stats.original_chars, output_chars_returned = stats.returned_chars, output_truncated = stats.truncated, output_clipped_strings = stats.clipped_strings }
	end

	return { handlers = { run_lua = runLua } }
end

return M
