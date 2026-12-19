-- NecroMCP v0.7 programmatic mod reload + load report.
-- Inert factory module: no event registration and no extra tick.
-- Reload uses the same ModLoader.loadMods path as the normal game cycle and
-- clears ModLoader reloadPending for the named unpacked mod before calling it.
local M = {}

function M.new(ctx, readers)
	local moduleCache = {}
	local function module(name)
		local cached = moduleCache[name]
		if cached ~= nil then
			if cached == false then return nil end
			return cached
		end
		local ok, result = pcall(require, name)
		if ok and type(result) == "table" then moduleCache[name] = result; return result end
		moduleCache[name] = false
		return nil
	end
	local std = module("core.StandardLibrary")
	local debugLib = std and std.debug or nil
	local function isFinite(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end
	local function isInt(v) return isFinite(v) and math.floor(v) == v end
	local function clip(text, limit)
		if type(text) ~= "string" then return nil end
		if #text <= limit then return text end
		return text:sub(1, limit)
	end
	local function allowed(params, names)
		for k in pairs(params) do if type(k) ~= "string" or not names[k] then return false end end
		return true
	end

	-- Locate local reloadPending through loadMods' local helper without changing it globally.
	local reloadPendingCache = nil
	local function getReloadPending(modLoader)
		if reloadPendingCache ~= nil then return reloadPendingCache end
		-- reloadPending is an assignment in ModLoader.lua without `local`: it lives in that module's function environment.
		if type(std) == "table" and type(std.getfenv) == "function" then
			local okEnv, modLoaderEnv = pcall(std.getfenv, modLoader.loadMods)
			if okEnv and type(modLoaderEnv) == "table" and type(modLoaderEnv.reloadPending) == "table" then
				reloadPendingCache = modLoaderEnv.reloadPending
				return reloadPendingCache
			end
		end
		if type(debugLib) ~= "table" or type(debugLib.getupvalue) ~= "function" then return nil end
		local queue = { { fn = modLoader.loadMods, depth = 0 } }
		local seen = {}
		local head = 1
		while head <= #queue do
			local item = queue[head]
			head = head + 1
			if type(item.fn) == "function" and not seen[item.fn] then
				seen[item.fn] = true
				for i = 1, 80 do
					local name, value = debugLib.getupvalue(item.fn, i)
					if name == nil then break end
					if name == "reloadPending" and type(value) == "table" then
						reloadPendingCache = value
						return value
					end
					if item.depth < 3 and type(value) == "function" and not seen[value] then
						queue[#queue + 1] = { fn = value, depth = item.depth + 1 }
					end
				end
			end
		end
		return nil
	end

	local function getLoadedScriptNames()
		local loader = module("core.ScriptLoader")
		if loader == nil or type(loader.loadAll) ~= "function" or type(debugLib) ~= "table" then return nil end
		for i = 1, 64 do
			local name, value = debugLib.getupvalue(loader.loadAll, i)
			if name == nil then break end
			if name == "loadedScripts" and type(value) == "table" then return value end
		end
		return nil
	end

	local function errorRecords(namespace, modName)
		local loader = module("core.ScriptLoader")
		if loader == nil or type(loader.getLoadErrors) ~= "function" then return nil end
		local ok, errors = pcall(loader.getLoadErrors)
		if not ok or type(errors) ~= "table" then return nil end
		local records, total = {}, 0
		for script, message in pairs(errors) do
			total = total + 1
			local s = tostring(script)
			if s == namespace or s:sub(1, #namespace + 1) == namespace .. "."
				or s == modName or s:sub(1, #modName + 1) == modName .. "." then
				if #records < 30 then records[#records + 1] = { script = clip(s, 300), error = clip(tostring(message), 2000) } end
			end
		end
		return records, total
	end

	local function loadReport(name)
		local modLoader = module("system.mod.ModLoader")
		local mods = module("necro.mod.Mods")
		if modLoader == nil or mods == nil then return nil, "api_unavailable", "ModLoader or Mods is not available" end
		local mounted = modLoader.isLoaded(name) == true
		local enabled = mods.isLoaded(name) == true
		local info = mounted and modLoader.getLoadedModInfo(name) or nil
		local namespace = mounted and info and info.namespace or name
		local scriptList = getLoadedScriptNames()
		local scriptCount = 0
		if type(scriptList) == "table" then
			for scriptName in pairs(scriptList) do
				if scriptName == namespace or scriptName:sub(1, #namespace + 1) == namespace .. "." then scriptCount = scriptCount + 1 end
			end
		end
		local errorList, allErrorCount = errorRecords(namespace, name)
		local errorCount = type(errorList) == "table" and #errorList or 0
		local okVersion, validVersion = pcall(mods.isValidVersionLoaded, name)
		local okPriority, priorityValue = pcall(modLoader.getModPriority, name)
		local out = {
			name = name, found = mounted or enabled, enabled = enabled, mounted = mounted,
			version = info and info.version or nil,
			namespace = mounted and namespace or nil,
			priority = (okPriority and isFinite(priorityValue)) and priorityValue or nil,
			package = mounted and modLoader.isLoadedAsPackage(name) == true or false,
			path = mounted and modLoader.getLoadedModPath(name) or nil,
			loaded_script_count = scriptCount,
			load_error_count = errorCount, load_errors = errorList or {},
			total_load_error_count = allErrorCount,
			valid_version_loaded = okVersion and validVersion == true or nil,
			pending_changes = mods.hasPendingChanges() == true,
			ok = mounted and errorCount == 0,
		}
		return out
	end

	local function getModLoadReport(params)
		if not allowed(params, { name = true }) then return nil, "invalid_params", "get_mod_load_report accepts only name" end
		if type(params.name) ~= "string" or #params.name < 1 or #params.name > 200 then
			return nil, "invalid_params", "name must be a non-empty mod name (max 200 chars)"
		end
		local report, code, message = loadReport(params.name)
		if report == nil then return nil, code, message end
		return report
	end

	local function reloadMod(params)
		if not allowed(params, { name = true }) then return nil, "invalid_params", "reload_mod accepts only name" end
		if type(params.name) ~= "string" or #params.name < 1 or #params.name > 200 then
			return nil, "invalid_params", "name must be a non-empty mod name (max 200 chars)"
		end
		local name = params.name
		local modLoader = module("system.mod.ModLoader")
		local mods = module("necro.mod.Mods")
		local approval = module("necro.mod.ModApproval")
		if modLoader == nil or mods == nil then return nil, "api_unavailable", "ModLoader or Mods is not available" end
		if modLoader.isLoaded(name) ~= true then return nil, "not_mounted", "mod is not currently mounted: " .. name end
		if modLoader.isLoadedAsPackage(name) == true then return nil, "packaged_mod", "only unpacked mods can be reloaded by this tool: " .. name end
		local state = readers.readState()
		if state.in_run then
			local okPaused, paused = pcall(ctx.gameState.isPaused)
			if not okPaused or paused ~= true then return nil, "not_paused", "pause the run first (nd_pause) before reloading a mod" end
		end
		local pending = getReloadPending(modLoader)
		if pending == nil then return nil, "api_unavailable", "could not locate ModLoader reloadPending table" end
		local before = assert(loadReport(name))
		pending[name] = true
		local success, loadErrors = pcall(function()
			local snapshot = mods.saveModListSnapshot()
			if approval ~= nil and type(approval.applySignatures) == "function" then snapshot = approval.applySignatures(snapshot) end
			return modLoader.loadMods(snapshot)
		end)
		if not success then
			pending[name] = nil
			return nil, "reload_failed", clip(tostring(loadErrors), 2000)
		end
		local after = assert(loadReport(name))
		local loaderErrors = {}
		if type(loadErrors) == "table" then
			for i = 1, math.min(#loadErrors, 20) do loaderErrors[#loaderErrors + 1] = clip(tostring(loadErrors[i]), 1000) end
		end
		local consumed = pending[name] == nil
		return {
			name = name, reload_attempted = true, reload_consumed = consumed,
			before = before, after = after,
			loader_error_count = type(loadErrors) == "table" and #loadErrors or 0,
			loader_errors = loaderErrors,
			ok = after.mounted == true and after.load_error_count == 0 and type(loadErrors) == "table" and #loadErrors == 0,
			note = "The reply was produced by the in-process reload call; call nd_get_mod_load_report to confirm the module is still mounted after the next tick.",
		}
	end

	local functions = { reload_mod = reloadMod, get_mod_load_report = getModLoadReport }
	local handlers = {}
	for method, fn in pairs(functions) do
		handlers[method] = function(id, params, state)
			local result, code, message = fn(params or {})
			if result ~= nil then return result end
			return nil, code or "internal_error", message or "reload handler returned no result"
		end
	end
	return { handlers = handlers }
end

return M
