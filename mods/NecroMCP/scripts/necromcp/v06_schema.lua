-- NecroMCP v0.6 schema and enum introspection (read-only).
-- Inert factory module: no event registration and no extra tick.
-- Exposes live-merged entity prototypes, components, enum values, tile metadata,
-- custom actions, attack flags, descent types and soundtracks.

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

	local std = module("core.StandardLibrary")
	local debugLib = std and std.debug or nil

	local function isFinite(value)
		return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
	end

	local function isInt(value)
		return isFinite(value) and math.floor(value) == value
	end

	local function clip(text, limit)
		if type(text) ~= "string" then return nil end
		if #text <= limit then return text end
		return text:sub(1, limit)
	end

	local function allowed(params, names)
		for key in pairs(params) do
			if type(key) ~= "string" or not names[key] then return false end
		end
		return true
	end

	local function jsonSafe(value, depth, seen)
		local kind = type(value)
		if kind == "number" then
			if isFinite(value) then return value end
			return nil
		elseif kind == "boolean" then
			return value
		elseif kind == "string" then
			return clip(value, 500)
		elseif kind ~= "table" then
			return nil
		end
		if (depth or 0) <= 0 then return "<table>" end
		if seen[value] then return "<cycle>" end
		seen[value] = true
		local out, count = {}, 0
		for key, item in pairs(value) do
			if count >= 32 then break end
			if type(key) == "string" or type(key) == "number" then
				local safe = jsonSafe(item, depth - 1, seen)
				if safe ~= nil then
					out[tostring(key)] = safe
					count = count + 1
				end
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

	local function normalizerType(normalizer)
		if type(normalizer) ~= "function" then return "unknown" end
		local ok, sample = pcall(normalizer, 0.5)
		if not ok then
			local okTable, tableSample = pcall(normalizer, true)
			if okTable and type(tableSample) == "table" then return "table" end
			return "unknown"
		end
		if type(sample) == "boolean" then return "bool" end
		if type(sample) == "string" then return "string" end
		if type(sample) == "table" then return "table" end
		if sample == 0.5 then
			local okEntity, entitySample = pcall(normalizer, { id = 7 })
			if okEntity and entitySample == 7 then return "entityID" end
			return "float"
		end
		if sample == 0 then return "int" end
		return "number"
	end

	local function fieldRecords(compData)
		local fields = {}
		local mutable = {}
		for _, name in ipairs(compData._fieldNames or {}) do mutable[name] = true end
		local enumMap = compData._enums or {}
		for _, name in ipairs(compData._allNames or {}) do
			local enumeration = enumMap[name]
			local kind = enumeration and "enum" or normalizerType(compData._normalizers and compData._normalizers[name])
			local rec = { name = name, type = kind, mutability = mutable[name] and "mutable" or "constant" }
			local default = compData._defaults and compData._defaults[name]
			if default ~= nil then rec.default = jsonSafe(default, 3, {}) end
			if enumeration and type(enumeration.valueList) == "table" then rec.enum_value_count = #enumeration.valueList end
			fields[#fields + 1] = rec
		end
		table.sort(fields, function(a, b) return a.name < b.name end)
		return fields
	end

	local function listEntityTypes(params)
		if not allowed(params, { query = true, component = true, offset = true, limit = true }) then
			return nil, "invalid_params", "list_entity_types accepts only query, component, offset and limit"
		end
		local query = params.query or ""
		if type(query) ~= "string" or #query > 100 then return nil, "invalid_params", "query must be a string of at most 100 characters" end
		local offset = params.offset or 0
		if not isInt(offset) or offset < 0 then return nil, "invalid_params", "offset must be an integer >= 0" end
		local limit = params.limit or 100
		if not isInt(limit) or limit < 1 or limit > 200 then return nil, "invalid_params", "limit must be an integer from 1 to 200" end
		local ct, ecs = componentTypes()
		if ct == nil or ecs == nil then return nil, "api_unavailable", "Entities component schema is not available" end
		local comp = params.component
		if comp ~= nil then
			if type(comp) ~= "string" or ct[comp] == nil then return nil, "invalid_params", "unknown component name" end
		end
		local all = comp and ecs.getEntityTypesWithComponents({ comp }) or ecs.getEntityTypesWithComponents({})
		local needle = query:lower()
		local matched = {}
		for i = 1, #all do
			local name = all[i]
			if type(name) == "string" and (needle == "" or name:lower():find(needle, 1, true) ~= nil) then
				matched[#matched + 1] = name
			end
		end
		local page = {}
		for i = offset + 1, math.min(#matched, offset + limit) do page[#page + 1] = matched[i] end
		return { total = #matched, offset = offset, returned = #page, truncated = offset + #page < #matched, entity_types = page }
	end

	local function getEntitySchema(params)
		if not allowed(params, { type_name = true, component = true, include_fields = true }) then
			return nil, "invalid_params", "get_entity_schema accepts only type_name, component and include_fields"
		end
		local typeName = params.type_name
		if type(typeName) ~= "string" or #typeName < 1 or #typeName > 200 then
			return nil, "invalid_params", "type_name must be a non-empty string of at most 200 characters"
		end
		local includeFields = params.include_fields
		if includeFields == nil then includeFields = true end
		if type(includeFields) ~= "boolean" then return nil, "invalid_params", "include_fields must be boolean" end
		local ct, ecs = componentTypes()
		if ct == nil or ecs == nil then return nil, "api_unavailable", "Entities component schema is not available" end
		if ecs.getEntityPrototype(typeName) == nil then return nil, "not_found", "unknown entity type: " .. typeName end
		local only = params.component
		if only ~= nil and (type(only) ~= "string" or ct[only] == nil) then
			return nil, "invalid_params", "unknown component name"
		end
		local components = {}
		for _, compName in ipairs(ecs.listComponentNames()) do
			if (only == nil or compName == only) and ecs.typeHasComponent(typeName, compName) then
				local rec = { name = compName, field_count = #(ct[compName]._allNames or {}) }
				if includeFields then rec.fields = fieldRecords(ct[compName]) end
				components[#components + 1] = rec
			end
		end
		if only ~= nil and #components == 0 then return nil, "not_found", "entity type " .. typeName .. " has no component " .. only end
		return { type_name = typeName, component_count = #components, components = components }
	end

	local function listComponents(params)
		if not allowed(params, { query = true }) then return nil, "invalid_params", "list_components accepts only query" end
		local query = params.query or ""
		if type(query) ~= "string" or #query > 100 then return nil, "invalid_params", "query must be a string of at most 100 characters" end
		local ct = componentTypes()
		if ct == nil then return nil, "api_unavailable", "Entities component schema is not available" end
		local names = {}
		for name in pairs(ct) do names[#names + 1] = name end
		table.sort(names)
		local needle = query:lower()
		local out = {}
		for _, name in ipairs(names) do
			if needle == "" or name:lower():find(needle, 1, true) ~= nil then
				local data = ct[name]
				out[#out + 1] = { name = name, field_count = #(data._allNames or {}), marker = data._empty == true }
			end
		end
		return { total = #out, components = out }
	end

	local function getComponentSchema(params)
		if not allowed(params, { component = true }) then return nil, "invalid_params", "get_component_schema accepts only component" end
		local name = params.component
		if type(name) ~= "string" then return nil, "invalid_params", "component must be a string" end
		local ct, ecs = componentTypes()
		if ct == nil then return nil, "api_unavailable", "Entities component schema is not available" end
		local data = ct[name]
		if data == nil then return nil, "not_found", "unknown component: " .. name end
		local fieldCount = #(data._allNames or {})
		return { component = name, field_count = fieldCount, fields = fieldRecords(data) }
	end

	local function listTiles(params)
		if not allowed(params, { query = true, offset = true, limit = true }) then
			return nil, "invalid_params", "list_tiles accepts only query, offset and limit"
		end
		local query = params.query or ""
		if type(query) ~= "string" or #query > 100 then return nil, "invalid_params", "query must be a string of at most 100 characters" end
		local offset = params.offset or 0
		if not isInt(offset) or offset < 0 then return nil, "invalid_params", "offset must be an integer >= 0" end
		local limit = params.limit or 100
		if not isInt(limit) or limit < 1 or limit > 200 then return nil, "invalid_params", "limit must be an integer from 1 to 200" end
		local tt = module("necro.game.tile.TileTypes")
		if tt == nil then return nil, "api_unavailable", "TileTypes is not available" end
		local maxID = tt.getMaximumTileID()
		local needle = query:lower()
		local matched = {}
		for i = 1, maxID do
			local info = tt.getTileInfo(i)
			if type(info) == "table" then
				local name = type(info.name) == "string" and info.name or ""
				if needle == "" or name:lower():find(needle, 1, true) ~= nil then
					matched[#matched + 1] = { tile_id = i, name = name }
				end
			end
		end
		local page = {}
		for i = offset + 1, math.min(#matched, offset + limit) do page[#page + 1] = matched[i] end
		return { max_tile_id = maxID, total = #matched, offset = offset, returned = #page, truncated = offset + #page < #matched, tiles = page }
	end

	local function getTileSchema(params)
		if not allowed(params, { tile_id = true }) then return nil, "invalid_params", "get_tile_schema accepts only tile_id" end
		local tileID = params.tile_id
		if not isInt(tileID) or tileID < 0 then return nil, "invalid_params", "tile_id must be an integer >= 0" end
		local tt = module("necro.game.tile.TileTypes")
		if tt == nil then return nil, "api_unavailable", "TileTypes is not available" end
		if tileID > tt.getMaximumTileID() then return nil, "not_found", "tile_id is above getMaximumTileID()" end
		local info = tt.getTileInfo(tileID)
		if type(info) ~= "table" then return nil, "not_found", "unknown tile_id: " .. tostring(tileID) end
		local out = { tile_id = tileID, info = jsonSafe(info, 3, {}) }
		if type(info.name) == "string" then out.name = clip(info.name, 200) end
		return out
	end

	local function getSegments(params)
		if next(params) ~= nil then return nil, "invalid_params", "get_segments takes no arguments" end
		local segment = module("necro.game.tile.Segment")
		if segment == nil then return nil, "api_unavailable", "Segment is not available" end
		local count = segment.getCount()
		local segments = {}
		for id = 1, count do
			local x, y, w, h = segment.getBounds(id)
			if isFinite(x) and isFinite(y) and isFinite(w) and isFinite(h) then
				segments[#segments + 1] = { id = id, x = x, y = y, width = w, height = h }
			end
		end
		local lx, ly, lw, lh = segment.getBounds(0)
		return { count = count, level_bounds = { x = lx, y = ly, width = lw, height = lh }, segments = segments }
	end

	local function enumKind(E)
		if type(E.mask) == "function" then return "bitmask" end
		local first = E.valueList and E.valueList[1]
		if type(first) == "number" then return "sequence" end
		if type(first) == "string" then return "string" end
		return "unknown"
	end

	local function enumEntries(E)
		local result = {}
		local values = E.valueList or {}
		local keys = E.keyList or {}
		for i = 1, #values do
			local value = values[i]
			local key = keys[i] or (E.names and E.names[value]) or tostring(value)
			result[#result + 1] = { key = key, value = value }
		end
		return result
	end

	local enumCache = nil
	local function discoverEnums()
		if enumCache ~= nil then return enumCache end
		local found = {}
		local roots = {}
		-- The engine's require does not use standard package.loaded. Enumerate the
		-- real script registry through ScriptLoader.loadAll's loadedScripts upvalue.
		local scriptLoader = module("core.ScriptLoader")
		if scriptLoader ~= nil and type(debugLib) == "table" and type(debugLib.getupvalue) == "function" then
			for i = 1, 64 do
				local upname, loadedScripts = debugLib.getupvalue(scriptLoader.loadAll, i)
				if upname == nil then break end
				if upname == "loadedScripts" and type(loadedScripts) == "table" then
					for scriptName, entry in pairs(loadedScripts) do
						if type(scriptName) == "string" and type(entry) == "table" and type(entry.exports) == "table" then
							roots[#roots + 1] = { name = scriptName, value = entry.exports }
						end
					end
					break
				end
			end
		end
		if #roots == 0 then
			local packageLib = std and std.package
			local loaded = packageLib and packageLib.loaded
			if type(loaded) == "table" then
				for name, value in pairs(loaded) do
					if type(name) == "string" and type(value) == "table" then roots[#roots + 1] = { name = name, value = value } end
				end
			end
		end
		local function looksLikeEnum(value)
			if type(value) ~= "table" then return false end
			local ok, result = pcall(function()
				return type(value.valueList) == "table" and type(value.keyList) == "table"
					and type(value.names) == "table" and type(value.data) == "table"
					and type(value.extend) == "function"
			end)
			return ok and result == true
		end
		local visited, budget = {}, 18000
		local function walk(value, name, depth)
			if budget <= 0 then return end
			if type(value) ~= "table" then return end
			budget = budget - 1
			if visited[value] then return end
			visited[value] = true
			if looksLikeEnum(value) then
				found[#found + 1] = { name = name, enum = value }
				return
			end
			if depth >= 3 then return end
			local keys = {}
			for key in pairs(value) do
				if type(key) == "string" then keys[#keys + 1] = key end
			end
			table.sort(keys)
			for _, key in ipairs(keys) do
				if budget <= 0 then break end
				local ok, child = pcall(function() return value[key] end)
				if ok and type(child) == "table" then walk(child, name .. "." .. key, depth + 1) end
			end
		end
		table.sort(roots, function(a, b)
			local ap = (a.name:sub(1, 6) == "necro." or a.name:sub(1, 7) == "system.") and 0 or 1
			local bp = (b.name:sub(1, 6) == "necro." or b.name:sub(1, 7) == "system.") and 0 or 1
			if ap ~= bp then return ap < bp end
			return a.name < b.name
		end)
		for _, root in ipairs(roots) do
			if budget <= 0 then break end
			walk(root.value, root.name, 0)
		end
		table.sort(found, function(a, b) return a.name < b.name end)
		enumCache = found
		return found
	end

	local function enumAcceptedNames(all, chosen)
		local accepted = { chosen.name }
		local suffixAt = 1
		while true do
			local dot = chosen.name:find(".", suffixAt, true)
			if dot == nil then break end
			suffixAt = dot + 1
			local suffix = chosen.name:sub(suffixAt)
			if #suffix > 0 then
				local matches = 0
				for i = 1, #all do
					local candidate = all[i].name
					if candidate == suffix or candidate:sub(-#suffix - 1) == "." .. suffix then
						matches = matches + 1
						if matches > 1 then break end
					end
				end
				if matches == 1 then accepted[#accepted + 1] = suffix end
			end
		end
		return accepted
	end

	local function enumPreview(enum, count)
		local entries = enumEntries(enum)
		local preview = {}
		for i = 1, math.min(#entries, count) do preview[i] = entries[i] end
		return preview
	end

	local function listEnums(params)
		if not allowed(params, { query = true, include_values = true, offset = true, limit = true }) then
			return nil, "invalid_params", "list_enums accepts only query, include_values, offset and limit"
		end
		local query = params.query or ""
		if type(query) ~= "string" or #query > 200 then return nil, "invalid_params", "query must be a string of at most 200 characters" end
		local includeValues = params.include_values
		if includeValues == nil then includeValues = false end
		if type(includeValues) ~= "boolean" then return nil, "invalid_params", "include_values must be boolean" end
		local offset = params.offset or 0
		if not isInt(offset) or offset < 0 then return nil, "invalid_params", "offset must be an integer >= 0" end
		local limit = params.limit or 100
		if not isInt(limit) or limit < 1 or limit > 200 then return nil, "invalid_params", "limit must be an integer from 1 to 200" end
		local all = discoverEnums()
		local needle = query:lower()
		local matched = {}
		for _, entry in ipairs(all) do
			if needle == "" or entry.name:lower():find(needle, 1, true) ~= nil then matched[#matched + 1] = entry end
		end
		local page = {}
		for i = offset + 1, math.min(#matched, offset + limit) do
			local entry = matched[i]
			local rec = { name = entry.name, kind = enumKind(entry.enum), value_count = #(entry.enum.valueList or {}), accepted_names = enumAcceptedNames(all, entry) }
			if includeValues then rec.values = enumEntries(entry.enum) else rec.preview_values = enumPreview(entry.enum, 5) end
			page[#page + 1] = rec
		end
		return { total = #matched, offset = offset, returned = #page, truncated = offset + #page < #matched, enums = page, scan_budget_exhausted = #all >= 15000 }
	end

	local function getEnum(params)
		if not allowed(params, { name = true }) then return nil, "invalid_params", "get_enum accepts only name" end
		local name = params.name
		if type(name) ~= "string" or #name < 1 or #name > 300 then return nil, "invalid_params", "name must be a non-empty string" end
		local all = discoverEnums()
		local exact = nil
		local suffix = {}
		for _, entry in ipairs(all) do
			if entry.name == name then exact = entry
			elseif entry.name:sub(-#name - 1) == "." .. name then suffix[#suffix + 1] = entry end
		end
		local chosen = exact
		if chosen == nil and #suffix == 1 then chosen = suffix[1] end
		if chosen == nil then
			local names = {}
			for i = 1, math.min(#suffix, 30) do names[i] = suffix[i].name end
			if exact == nil and #suffix > 1 then return nil, "ambiguous_enum", "enum name is ambiguous; candidates: " .. table.concat(names, ", ") end
			return nil, "not_found", "enum not found: " .. name
		end
		local out = { name = chosen.name, kind = enumKind(chosen.enum), value_count = #(chosen.enum.valueList or {}), accepted_names = enumAcceptedNames(all, chosen), values = enumEntries(chosen.enum) }
		local pretty = chosen.enum.prettyNames or {}
		local data = chosen.enum.data or {}
		for i = 1, #out.values do
			local value = out.values[i].value
			if type(pretty[value]) == "string" then out.values[i].pretty = pretty[value] end
			if data[value] ~= nil then out.values[i].data = jsonSafe(data[value], 3, {}) end
		end
		return out
	end

	local function listCustomActions(params)
		if not allowed(params, { include_builtin = true }) then return nil, "invalid_params", "list_custom_actions accepts only include_builtin" end
		local includeBuiltin = params.include_builtin
		if includeBuiltin == nil then includeBuiltin = true end
		if type(includeBuiltin) ~= "boolean" then return nil, "invalid_params", "include_builtin must be boolean" end
		local action = module("necro.game.system.Action")
		if action == nil or type(action.Special) ~= "table" then return nil, "api_unavailable", "Action.Special is not available" end
		local special = action.Special
		local builtinMax = special.builtInMax
		local out = {}
		for i = 1, #(special.valueList or {}) do
			local value = special.valueList[i]
			local data = special.data and special.data[value] or nil
			local isBuiltin = type(builtinMax) == "number" and value <= builtinMax
			if includeBuiltin or not isBuiltin then
				local key = special.keyList and special.keyList[i] or special.names[value] or tostring(value)
				local rec = { action_id = value, key = key, built_in = isBuiltin, is_custom = type(data) == "table" and data.custom == true }
				if type(data) == "table" then
					rec.category = type(data.category) == "string" and clip(data.category, 120) or nil
					rec.custom_action = type(data.custom) == "boolean" and data.custom or nil
					rec.ability_flags = isFinite(data.abilityFlags) and data.abilityFlags or nil
					rec.client_only = type(data.clientOnly) == "boolean" and data.clientOnly or nil
					rec.has_callback = type(data.callback) == "function" or nil
					rec.has_handler = type(data.handler) == "function" or nil
					rec.has_arg_supplier = type(data.argSupplier) == "function" or nil
				end
				out[#out + 1] = rec
			end
		end
		table.sort(out, function(a, b)
			if a.action_id == b.action_id then return tostring(a.key) < tostring(b.key) end
			return a.action_id < b.action_id
		end)
		local customCount = 0
		for _, rec in ipairs(out) do if rec.is_custom then customCount = customCount + 1 end end
		return { action_count = #out, custom_count = customCount, built_in_max = builtinMax, actions = out,
			note = "All entries come from the live Action.Special enum, including actions registered by mods. built_in compares against action.Special.builtInMax." }
	end

	local function listSoundtracks(params)
		if next(params) ~= nil then return nil, "invalid_params", "list_soundtracks takes no arguments" end
		local soundtrack = module("necro.game.data.Soundtrack")
		if soundtrack == nil then return nil, "api_unavailable", "Soundtrack is not available" end
		local artist = soundtrack.Artist
		if type(artist) ~= "table" then return nil, "api_unavailable", "Soundtrack.Artist is not available" end
		local artists = {}
		for i = 1, #(artist.valueList or {}) do
			local id = artist.valueList[i]
			local data = artist.data and artist.data[id] or {}
			local okAvailable, available = pcall(soundtrack.isArtistAvailable, id)
			artists[#artists + 1] = { artist_id = id, key = artist.keyList and artist.keyList[i] or artist.names and artist.names[id] or tostring(id),
				available = okAvailable and available == true or nil,
				exclude_from_options = data.excludeFromOptions == true or nil,
				exclude_from_default = data.excludeFromDefault == true or nil }
		end
		local characterRows = {}
		local player = module("necro.game.character.Player")
		if player ~= nil and type(player.getPlayableCharacterTypes) == "function" then
			local okChars, chars = pcall(player.getPlayableCharacterTypes)
			if okChars and type(chars) == "table" then
				for i = 1, #chars do
					local character = chars[i]
					local okArtist, chosen = pcall(soundtrack.getCharacterArtist, character)
					characterRows[#characterRows + 1] = { character = tostring(character), artist_id = okArtist and chosen or nil }
				end
			end
		end
		local okActive, active = pcall(soundtrack.getActiveArtist)
		local okDefault, defaultArtist = pcall(soundtrack.getDefaultArtist)
		local okVocal, vocalist = pcall(soundtrack.getVocalist)
		local okCustom, custom = pcall(soundtrack.isCustomMusicEnabled)
		return { artists = artists, characters = characterRows,
			active_artist_id = okActive and active or nil,
			default_artist_id = okDefault and defaultArtist or nil,
			vocalist = okVocal and vocalist or nil,
			custom_music_enabled = okCustom and custom or nil,
			note = "artist_id has a per-character override when non-null; a null per-character value inherits default_artist_id. artist_id can be passed to nd_set_character_soundtrack; 0 or null clears the override." }
	end

	local function setCharacterSoundtrack(params)
		if not allowed(params, { character = true, artist_id = true }) then
			return nil, "invalid_params", "set_character_soundtrack accepts exactly character and artist_id"
		end
		local character = params.character
		if type(character) ~= "string" or #character < 1 or #character > 200 then return nil, "invalid_params", "character must be a non-empty string" end
		local soundtrack = module("necro.game.data.Soundtrack")
		local player = module("necro.game.character.Player")
		if soundtrack == nil or player == nil then return nil, "api_unavailable", "Soundtrack/Player is not available" end
		local found = false
		local okChars, chars = pcall(player.getPlayableCharacterTypes)
		if okChars and type(chars) == "table" then
			for _, candidate in ipairs(chars) do if candidate == character then found = true; break end end
		end
		if not found then return nil, "invalid_params", "character must be one of " .. (okChars and type(chars) == "table" and table.concat(chars, ", ") or "the playable characters") end
		local artist = soundtrack.Artist
		local requested = params.artist_id
		if requested ~= nil then
			if not isInt(requested) then return nil, "invalid_params", "artist_id must be an integer or null" end
			if requested ~= 0 and (artist.data == nil or artist.data[requested] == nil) then return nil, "invalid_params", "artist_id is not a valid Soundtrack.Artist id" end
			if requested ~= 0 then
				local okAvailable, available = pcall(soundtrack.isArtistAvailable, requested)
				if okAvailable and available ~= true then return nil, "artist_unavailable", "Soundtrack.Artist id is not available" end
			end
		end
		local previous = soundtrack.getCharacterArtist(character)
		local newArtist = (requested ~= nil and requested ~= 0) and requested or nil
		local okSet, setError = pcall(soundtrack.setCharacterArtist, character, newArtist)
		if not okSet then return nil, "internal_error", "setCharacterArtist failed: " .. tostring(setError) end
		if soundtrack.isCustomMusicEnabled and soundtrack.isCustomMusicEnabled() == true then
			local customMusic = module("necro.game.data.resource.CustomMusic")
			if customMusic and type(customMusic.isAnyPlaylistLoaded) == "function" and customMusic.isAnyPlaylistLoaded() then
				pcall(customMusic.unloadAll)
				local assetMod = module("necro.mod.AssetMod")
				if assetMod and type(assetMod.applyChanges) == "function" then pcall(assetMod.applyChanges) end
			end
		end
		local after = soundtrack.getCharacterArtist(character)
		return { changed = previous ~= after, character = character, previous_artist_id = previous, artist_id = after }
	end

	local function listAttack(params)
		if next(params) ~= nil then return nil, "invalid_params", "get_attack_flags takes no arguments" end
		local attack = module("necro.game.character.Attack")
		if attack == nil or type(attack.Flag) ~= "table" then return nil, "api_unavailable", "attack.Flag is not available" end
		local flags = enumEntries(attack.Flag)
		local groupNames = {}
		for name in pairs(attack.FlagGroup or {}) do groupNames[#groupNames + 1] = name end
		table.sort(groupNames, function(a, b) return tostring(a) < tostring(b) end)
		local groups = {}
		for _, name in ipairs(groupNames) do
			local value = attack.FlagGroup[name]
			local members = {}
			if isFinite(value) then
				for _, f in ipairs(flags) do
					if f.value ~= 0 and attack.Flag.checkAll(value, f.value) then members[#members + 1] = f.key end
				end
			end
			groups[#groups + 1] = { name = name, value = isFinite(value) and value or nil, members = members }
		end
		return { flag_count = #flags, flags = flags, flag_groups = groups }
	end

	local function getDescentTypes(params)
		if next(params) ~= nil then return nil, "invalid_params", "get_descent_types takes no arguments" end
		local descent = module("necro.game.character.Descent")
		if descent == nil or type(descent.Type) ~= "table" then return nil, "api_unavailable", "descent.Type is not available" end
		local values = enumEntries(descent.Type)
		for i = 1, #values do
			local data = descent.Type.data and descent.Type.data[values[i].value] or nil
			if data ~= nil then values[i].data = jsonSafe(data, 3, {}) end
		end
		return { type_count = #values, types = values }
	end

	return { handlers = {
		list_entity_types = listEntityTypes,
		get_entity_schema = getEntitySchema,
		list_components = listComponents,
		get_component_schema = getComponentSchema,
		list_tiles = listTiles,
		get_tile_schema = getTileSchema,
		get_segments = getSegments,
		list_enums = listEnums,
		get_enum = getEnum,
		list_custom_actions = listCustomActions,
		list_soundtracks = listSoundtracks,
		set_character_soundtrack = setCharacterSoundtrack,
		get_attack_flags = listAttack,
		get_descent_types = getDescentTypes,
	} }
end

return M
