-- NecroMCP v0.6 live world/entity and error/event inspection (read-only).
-- Inert factory module: no event registration and no extra tick.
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

	local function isFinite(v)
		return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
	end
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
	local function jsonSafe(value, depth, seen)
		local kind = type(value)
		if kind == "number" then return isFinite(value) and value or nil end
		if kind == "boolean" then return value end
		if kind == "string" then return clip(value, 500) end
		if kind ~= "table" then return nil end
		if (depth or 0) <= 0 then return "<table>" end
		if seen[value] then return "<cycle>" end
		seen[value] = true
		local out, count = {}, 0
		for key, item in pairs(value) do
			if count >= 32 then break end
			if type(key) == "string" or type(key) == "number" then
				local safe = jsonSafe(item, depth - 1, seen)
				if safe ~= nil then out[tostring(key)] = safe; count = count + 1 end
			end
		end
		seen[value] = nil
		return out
	end

	local function componentTypes()
		local ecs = module("system.game.Entities")
		if ecs == nil or type(ecs.getComponentDefault) ~= "function" or debugLib == nil then return nil, ecs end
		for i = 1, 24 do
			local name, value = debugLib.getupvalue(ecs.getComponentDefault, i)
			if name == nil then break end
			if name == "componentTypes" and type(value) == "table" then return value, ecs end
		end
		return nil, ecs
	end

	local function componentExists(ecs, name)
		for _, candidate in ipairs(ecs.listComponentNames()) do if candidate == name then return true end end
		return false
	end

	local function queryEntities(params)
		if not allowed(params, { type_name = true, component = true, query = true, offset = true, limit = true }) then
			return nil, "invalid_params", "query_entities accepts only type_name, component, query, offset and limit"
		end
		for _, key in ipairs({ "type_name", "component", "query" }) do
			local v = params[key]
			if v ~= nil and (type(v) ~= "string" or #v > 200) then return nil, "invalid_params", key .. " must be a string of at most 200 characters" end
		end
		local offset = params.offset or 0
		if not isInt(offset) or offset < 0 then return nil, "invalid_params", "offset must be an integer >= 0" end
		local limit = params.limit or 50
		if not isInt(limit) or limit < 1 or limit > 200 then return nil, "invalid_params", "limit must be an integer from 1 to 200" end
		local ecs = module("system.game.Entities")
		if ecs == nil then return nil, "api_unavailable", "Entities is not available" end
		if params.component ~= nil and not componentExists(ecs, params.component) then return nil, "invalid_params", "unknown component name" end
		local list = params.component and { params.component } or {}
		local needle = params.query and params.query:lower() or ""
		local matched = {}
		local total = 0
		for entity in ecs.entitiesWithComponents(list) do
			local id = entity.id
			local name = entity.name
			if type(id) == "number" and type(name) == "string"
				and (params.type_name == nil or name == params.type_name)
				and (needle == "" or name:lower():find(needle, 1, true) ~= nil) then
				total = total + 1
				if total > offset and #matched < limit then matched[#matched + 1] = entity end
			end
		end
		local records = {}
		for i = 1, #matched do
			local entity = matched[i]
			local rec = { id = entity.id, type_name = entity.name }
			local pos = entity.position
			if type(pos) == "table" then
				if isFinite(pos.x) then rec.x = pos.x end
				if isFinite(pos.y) then rec.y = pos.y end
			end
			local health = entity.health
			if type(health) == "table" then
				if isFinite(health.health) then rec.hp = health.health end
				if isFinite(health.maxHealth) then rec.max_hp = health.maxHealth end
			end
			records[#records + 1] = rec
		end
		table.sort(records, function(a, b) return a.id < b.id end)
		return { total = total, offset = offset, returned = #records, truncated = offset + #records < total, entities = records }
	end

	local function getEntity(params)
		if not allowed(params, { id = true, component = true, include_fields = true }) then return nil, "invalid_params", "get_entity accepts only id, component and include_fields" end
		local id = params.id
		if not isInt(id) or id < 1 then return nil, "invalid_params", "id must be a positive integer" end
		local ecs = module("system.game.Entities")
		if ecs == nil then return nil, "api_unavailable", "Entities is not available" end
		local entity = ecs.getEntityByID(id)
		if type(entity) ~= "table" then return nil, "not_found", "no live entity with id " .. tostring(id) end
		local typeName = entity.name
		if type(typeName) ~= "string" then return nil, "internal_error", "entity has no string name" end
		local ct = componentTypes()
		if ct == nil then return nil, "api_unavailable", "Entities component schema is not available" end
		local only = params.component
		if params.include_fields ~= nil and type(params.include_fields) ~= "boolean" then return nil, "invalid_params", "include_fields must be a boolean" end
		local includeFields = params.include_fields == true
		if only ~= nil then
			if type(only) ~= "string" or ct[only] == nil then return nil, "invalid_params", "unknown component name" end
			if not ecs.typeHasComponent(typeName, only) then return nil, "not_found", "entity " .. tostring(id) .. " has no component " .. only end
		end
		local components = {}
		for _, compName in ipairs(ecs.listComponentNames()) do
			if (only == nil or compName == only) and ecs.typeHasComponent(typeName, compName) then
				local data = ct[compName]
				local okWrap, wrapper = pcall(function() return entity[compName] end)
				if okWrap and wrapper ~= nil and wrapper ~= false then
					if only ~= nil or includeFields then
						local fields = {}
						for _, field in ipairs(data._allNames or {}) do
							local okValue, value = pcall(function() return wrapper[field] end)
							if okValue then
								local safe = jsonSafe(value, 4, {})
								if safe ~= nil then fields[field] = safe end
							end
						end
						components[#components + 1] = { name = compName, fields = fields }
					else
						components[#components + 1] = { name = compName }
					end
				end
			end
		end
		local out = { id = id, type_name = typeName, component_count = #components, components = components, fields_included = only ~= nil or includeFields }
		local pos = entity.position
		if type(pos) == "table" then
			if isFinite(pos.x) then out.x = pos.x end
			if isFinite(pos.y) then out.y = pos.y end
		end
		local health = entity.health
		if type(health) == "table" then
			if isFinite(health.health) then out.hp = health.health end
			if isFinite(health.maxHealth) then out.max_hp = health.maxHealth end
		end
		return out
	end

	local function getTileAt(params)
		if not allowed(params, { x = true, y = true }) then return nil, "invalid_params", "get_tile_at accepts only x and y" end
		if not isInt(params.x) or not isInt(params.y) then return nil, "invalid_params", "x and y must be integers" end
		local state = readers.readState()
		if not state.in_run then return { in_run = false } end
		local tile = module("necro.game.tile.Tile")
		if tile == nil then return nil, "api_unavailable", "Tile is not available" end
		local x, y = params.x, params.y
		if not tile.isInBounds(x, y) then return { in_run = true, x = x, y = y, in_bounds = false } end
		local tileID = tile.get(x, y)
		local info = tile.getInfo(x, y)
		local solid = tile.isSolid(x, y)
		local out = { in_run = true, x = x, y = y, in_bounds = true, tile_id = isFinite(tileID) and tileID or nil, solid = solid == true }
		if type(info) == "table" then
			out.info = jsonSafe(info, 3, {})
			if type(info.name) == "string" then out.name = clip(info.name, 200) end
		end
		return out
	end

	local function getErrors(params)
		if next(params) ~= nil then return nil, "invalid_params", "get_errors takes no arguments" end
		local errors = module("system.debug.Errors")
		if errors == nil then return nil, "api_unavailable", "Errors is not available" end
		local out = {}
		for outKey, name in pairs({ has_error = "hasError", has_load_time_errors = "hasLoadTimeErrors", has_only_execution_errors = "hasOnlyExecutionErrors" }) do
			local ok, value = pcall(errors[name])
			if ok then out[outKey] = value == true end
		end
		local okMods, mods = pcall(errors.getErrorMods)
		if okMods and type(mods) == "table" then
			local list = {}
			for _, name in ipairs(mods) do list[#list + 1] = tostring(name) end
			table.sort(list)
			out.error_mods = list
		end
		local env
		if std ~= nil and type(std.getfenv) == "function" then
			local okEnv, candidate = pcall(std.getfenv, errors.hasError)
			if okEnv and type(candidate) == "table" then env = candidate end
		end
		if env ~= nil then
			local lines = env.errorLines
			if type(lines) == "table" then
				local list = {}
				for i = 1, math.min(#lines, 50) do list[#list + 1] = clip(tostring(lines[i]), 2000) end
				out.error_line_count = #lines
				out.error_lines = list
			end
			local execution = env.executionErrors
			if type(execution) == "table" then
				local list = {}
				for i = 1, math.min(#execution, 50) do
					local e = execution[i]
					if type(e) == "table" then
						list[#list + 1] = { script = clip(tostring(e.scriptName), 300), function_name = clip(tostring(e.funcName), 200),
							event_type = clip(tostring(e.eventType), 200), error_text = clip(tostring(e.errorText), 2000) }
					end
				end
				out.execution_error_count = #execution
				out.execution_errors = list
			end
		end
		local loader = module("core.ScriptLoader")
		if loader ~= nil and type(loader.getLoadErrors) == "function" then
			local okLoad, loadErrors = pcall(loader.getLoadErrors)
			if okLoad and type(loadErrors) == "table" then
				local list = {}
				for script, message in pairs(loadErrors) do
					if #list >= 30 then break end
					list[#list + 1] = { script = clip(tostring(script), 300), error = clip(tostring(message), 2000) }
				end
				out.load_errors = list
			end
		end
		local events = module("system.events.Events")
		if events ~= nil then
			local okInv, invalid = pcall(events.getInvalidHandlers)
			if okInv and type(invalid) == "table" then out.invalid_handler_count = #invalid end
			local okDup, duplicates = pcall(events.getDuplicateHandlers)
			if okDup and type(duplicates) == "table" then out.duplicate_handler_count = #duplicates end
		end
		local hasAnyError = out.has_error == true
		local currentLines, currentExec = out.error_lines or {}, out.execution_errors or {}
		if not hasAnyError then
			out.stale_error_line_count = out.error_line_count or #currentLines
			out.stale_error_lines = currentLines
			out.stale_execution_error_count = out.execution_error_count or #currentExec
			out.stale_execution_errors = currentExec
			out.stale_error_mods = out.error_mods or {}
			out.error_lines, out.error_line_count = {}, 0
			out.execution_errors, out.execution_error_count = {}, 0
			out.error_mods = {}
		else
			out.stale_error_line_count, out.stale_error_lines = 0, {}
			out.stale_execution_error_count, out.stale_execution_errors = 0, {}
			out.stale_error_mods = {}
		end
		out.error_lines_stale = out.stale_error_line_count > 0 or out.stale_execution_error_count > 0 or #out.stale_error_mods > 0
		out.error_snapshot_source = "has_error is authoritative; stale arrays are leftover records, not current errors"
		return out
	end

	local function handlerModName(script)
		if type(script) ~= "string" then return nil end
		local dot = script:find(".", 1, true)
		return dot and script:sub(1, dot - 1) or script
	end

	local function getEventHandlers(params)
		if not allowed(params, { event = true, query = true, offset = true, limit = true, mod = true }) then
			return nil, "invalid_params", "get_event_handlers accepts only event, query, offset, limit and mod"
		end
		local modFilter = params.mod
		if modFilter ~= nil and (type(modFilter) ~= "string" or #modFilter < 1 or #modFilter > 200) then
			return nil, "invalid_params", "mod must be a non-empty mod name string of at most 200 characters"
		end
		local events = module("system.events.Events")
		if events == nil then return nil, "api_unavailable", "Events is not available" end
		local okTypes, types = pcall(events.getEventTypes)
		if not okTypes or type(types) ~= "table" then return nil, "api_unavailable", "Events.getEventTypes failed" end
		local all = {}
		for _, name in ipairs(types) do if type(name) == "string" then all[#all + 1] = name end end
		table.sort(all)
		local eventName = params.event
		if eventName ~= nil then
			if type(eventName) ~= "string" or #eventName < 1 or #eventName > 200 then return nil, "invalid_params", "event must be a non-empty string" end
			local exists = false
			for _, name in ipairs(all) do if name == eventName then exists = true; break end end
			if not exists then return nil, "not_found", "unknown event: " .. eventName end
			local ok, funcs = pcall(events.getRegisteredFunctions, eventName)
			if not ok or type(funcs) ~= "table" then return nil, "api_unavailable", "Events.getRegisteredFunctions failed" end
			local handlers, totalHandlers = {}, 0
			for name, info in pairs(funcs) do
				if type(info) == "table" then
					totalHandlers = totalHandlers + 1
					local owner = handlerModName(info.script)
					if modFilter == nil or owner == modFilter then
						local overrides = info.overrides
						handlers[#handlers + 1] = { name = tostring(name), key = jsonSafe(info.key, 2, {}), script = clip(tostring(info.script), 300), mod = owner,
							mod_priority = isFinite(info.modPriority) and info.modPriority or nil,
							override_count = type(overrides) == "table" and #overrides or 0 }
					end
				end
			end
			table.sort(handlers, function(a, b) return a.name < b.name end)
			local out = { event = eventName, modification_count = events.getModificationCount(eventName), handler_count = #handlers, total_handler_count = totalHandlers, handlers = handlers }
			if modFilter ~= nil then out.mod_filter = modFilter end
			return out
		end
		local query = params.query or ""
		if type(query) ~= "string" or #query > 200 then return nil, "invalid_params", "query must be a string of at most 200 characters" end
		local offset = params.offset or 0
		if not isInt(offset) or offset < 0 then return nil, "invalid_params", "offset must be an integer >= 0" end
		local limit = params.limit or 100
		if not isInt(limit) or limit < 1 or limit > 200 then return nil, "invalid_params", "limit must be an integer from 1 to 200" end
		local needle = query:lower()
		local candidates = {}
		for _, name in ipairs(all) do if needle == "" or name:lower():find(needle, 1, true) ~= nil then candidates[#candidates + 1] = name end end
		local matched = {}
		if modFilter == nil then
			matched = candidates
		else
			for _, name in ipairs(candidates) do
				local ok, funcs = pcall(events.getRegisteredFunctions, name)
				if ok and type(funcs) == "table" then
					for _, info in pairs(funcs) do
						if type(info) == "table" and handlerModName(info.script) == modFilter then matched[#matched + 1] = name; break end
					end
				end
			end
		end
		local page = {}
		for i = offset + 1, math.min(#matched, offset + limit) do
			local name = matched[i]
			local ok, funcs = pcall(events.getRegisteredFunctions, name)
			local count, totalCount = 0, 0
			if ok and type(funcs) == "table" then
				for _, info in pairs(funcs) do
					if type(info) == "table" then
						totalCount = totalCount + 1
						if modFilter == nil or handlerModName(info.script) == modFilter then count = count + 1 end
					end
				end
			end
			local entry = { event = name, handler_count = count, modification_count = events.getModificationCount(name) }
			if modFilter ~= nil then entry.total_handler_count = totalCount end
			page[#page + 1] = entry
		end
		local out = { total = #matched, offset = offset, returned = #page, truncated = offset + #page < #matched, events = page }
		if modFilter ~= nil then out.mod_filter = modFilter end
		return out
	end
	return { handlers = {
		query_entities = queryEntities,
		get_entity = getEntity,
		get_tile_at = getTileAt,
		get_errors = getErrors,
		get_event_handlers = getEventHandlers,
	} }
end

return M
