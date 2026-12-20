-- NecroMCP v0.8 animation/sprite contract diagnostics (read-only, conservative).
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
	local function safeGet(tbl, key)
		local ok, value = pcall(function() return tbl[key] end)
		if ok then return value end
		return nil
	end

	local function buildContract(typeName, includeClips)
		local ecs = module("system.game.Entities")
		local gfx = module("system.gfx.GFX")
		if ecs == nil then return nil, "api_unavailable", "Entities is not available" end
		if ecs.getEntityPrototype(typeName) == nil then return nil, "not_found", "unknown entity type: " .. typeName end
		local proto = ecs.getEntityPrototype(typeName)
		local sprite = safeGet(proto, "sprite")
		local out = { type_name = typeName }
		if type(sprite) ~= "table" then
			return { type_name = typeName, has_sprite = false, validation_status = "not_applicable", valid = false,
				violations = { "missing_sprite_component" }, notes = { "Entity type has no sprite component." } }
		end
		local texture = safeGet(sprite, "texture")
		local cellW = safeGet(sprite, "width")
		local cellH = safeGet(sprite, "height")
		out.has_sprite = true
		out.sprite = { texture = type(texture) == "string" and clip(texture, 500) or nil, width = isFinite(cellW) and cellW or nil, height = isFinite(cellH) and cellH or nil }
		if not isFinite(cellW) or cellW <= 0 or not isFinite(cellH) or cellH <= 0 then
			out.has_sprite = false
			out.validation_status = "unknown"
			out.valid = false
			out.violations = { "invalid_sprite_cell_size" }
			out.notes = { "sprite.width and sprite.height must be positive finite numbers." }
			return out
		end

		local state = { maxX = 0, maxY = 0, sourceCount = 0, sources = {}, clipped = false, nodes = 0 }
		local function addBound(axis, value, path)
			state.sourceCount = state.sourceCount + 1
			if type(value) ~= "number" or not isFinite(value) then return end
			local v = math.floor(value)
			if v < 0 or v > 100000 then return end
			if axis == "x" and v > state.maxX then state.maxX = v end
			if axis == "y" and v > state.maxY then state.maxY = v end
			if #state.sources < 32 then state.sources[#state.sources + 1] = { path = clip(path, 240), axis = axis, max = v } end
		end
		local function scanNumbers(value, path, axis, depth, seen)
			if type(value) == "number" then addBound(axis, value, path); return end
			if type(value) ~= "table" or depth > 6 then return end
			if seen[value] then return end
			seen[value] = true
			for k, v in pairs(value) do
				if type(k) == "string" and k:sub(1, 1) ~= "_" then
					state.nodes = state.nodes + 1
					if state.nodes > 12000 then state.clipped = true; break end
					scanNumbers(v, path .. "." .. tostring(k), axis, depth + 1, seen)
				end
			end
			seen[value] = nil
		end
		local function scanFrameKeys(value, path, depth, seen)
			if type(value) ~= "table" or depth > 5 then return end
			if seen[value] then return end
			seen[value] = true
			for k, v in pairs(value) do
				state.nodes = state.nodes + 1
				if state.nodes > 12000 then state.clipped = true; break end
				local key = type(k) == "string" and k or ""
				if key:sub(1, 1) == "_" then
					-- skip prototype metadata tables (_ids, _defaults, _allNames)
				else
				local lower = key:lower()
				if lower:find("framex", 1, true) then scanNumbers(v, path .. "." .. key, "x", 0, {}) end
				if lower:find("framey", 1, true) then scanNumbers(v, path .. "." .. key, "y", 0, {}) end
				if type(v) == "table" then scanFrameKeys(v, path .. "." .. tostring(k), depth + 1, seen) end
				end
			end
			seen[value] = nil
		end
		local function scanAnimation(value, path, depth, seen)
			if type(value) ~= "table" or depth > 5 then return end
			if seen[value] then return end
			seen[value] = true
			for k, v in pairs(value) do
				if type(k) ~= "string" or k:sub(1, 1) ~= "_" then
				state.nodes = state.nodes + 1
				if state.nodes > 12000 then state.clipped = true; break end
				if type(v) == "table" and type(k) == "string" and k:lower():find("frames", 1, true) then
					local frames = type(v.frames) == "table" and v.frames or v
					for i = 1, #frames do addBound("x", frames[i], path .. "." .. k .. "[" .. tostring(i) .. "]") end
				end
				if type(v) == "table" then scanAnimation(v, path .. "." .. tostring(k), depth + 1, seen) end
				end
			end
			seen[value] = nil
		end

		local function getComponentTypes(ecs)
			if debugLib == nil then return nil end
			for i = 1, 24 do
				local name, value = debugLib.getupvalue(ecs.getComponentDefault, i)
				if name == nil then break end
				if name == "componentTypes" and type(value) == "table" then return value end
			end
			return nil
		end
		local componentTypes = getComponentTypes(ecs)
		if componentTypes == nil then return nil, "api_unavailable", "Entities component schema is not available" end
		local anims, clips = {}, {}
		local allComp = ecs.listComponentNames()
		for _, comp in ipairs(allComp) do
			if ecs.typeHasComponent(typeName, comp) then
				local v = safeGet(proto, comp)
				local data = componentTypes[comp]
				if type(v) == "table" and type(data) == "table" and type(data._allNames) == "table" then
					local lower = tostring(comp):lower()
					local isAnim = lower:find("animation", 1, true) ~= nil
					if isAnim then anims[#anims + 1] = comp end
					local frameCount = nil
					for _, field in ipairs(data._allNames) do
						local fv = safeGet(v, field)
						if type(fv) == "number" or type(fv) == "table" then
							local path = comp .. "." .. tostring(field)
							local lf = tostring(field):lower()
							if lf:find("framex", 1, true) then
								scanNumbers(fv, path, "x", 0, {})
							elseif lf:find("framey", 1, true) then
								scanNumbers(fv, path, "y", 0, {})
							elseif lower:find("sprite", 1, true) or lower:find("frame", 1, true) or lower:find("rowwrap", 1, true) then
								scanFrameKeys(fv, path, 0, {})
							end
							if isAnim then
								if lf == "frames" and type(fv) == "table" then
									local arr = type(fv.frames) == "table" and fv.frames or fv
									if type(arr) == "table" then
										for i = 1, #arr do addBound("x", arr[i], path .. "[" .. tostring(i) .. "]") end
										frameCount = #arr
									end
								end
								scanAnimation(fv, path, 0, {})
							end
						end
					end
					if includeClips and isAnim and #clips < 48 then clips[#clips + 1] = { component = comp, frame_count = frameCount } end
				end
			end
		end
		local sheet = safeGet(proto, "spriteSheet")
		if type(sheet) == "table" then
			local fx, fy = safeGet(sheet, "frameX"), safeGet(sheet, "frameY")
			out.sprite_sheet = { frame_x = isFinite(fx) and fx or nil, frame_y = isFinite(fy) and fy or nil }
		end
		out.animation_count = #anims
		out.animation_components = anims
		if includeClips then out.clips = clips end
		out.max_frame_x = state.maxX
		out.max_frame_y = state.maxY
		out.source_count = state.sourceCount
		out.sources = state.sources
		out.scan_clipped = state.clipped
		local needCols = math.max(1, math.ceil(state.maxX))
		local needRows = math.max(1, math.ceil(state.maxY))
		out.required_columns = needCols
		out.required_rows = needRows
		out.required_width = needCols * cellW
		out.required_height = needRows * cellH
		local violations = {}
		local imageW, imageH
		if type(texture) ~= "string" or texture == "" then
			out.validation_status = "fail"
			violations[#violations + 1] = "missing_texture"
		elseif gfx ~= nil and type(gfx.getImageSize) == "function" then
			local okSize, w, h = pcall(gfx.getImageSize, texture)
			if okSize and isFinite(w) and isFinite(h) and w > 0 and h > 0 then imageW, imageH = w, h end
		end
		if imageW == nil then
			violations[#violations + 1] = "texture_size_unavailable"
			out.validation_status = "unknown"
		else
			out.texture_width = imageW
			out.texture_height = imageH
			out.available_columns = math.floor(imageW / cellW)
			out.available_rows = math.floor(imageH / cellH)
			local fits = imageW >= out.required_width and imageH >= out.required_height
			if not fits then
				local detail = "atlas_too_small: texture " .. tostring(imageW) .. "x" .. tostring(imageH)
					.. " cell " .. tostring(cellW) .. "x" .. tostring(cellH) .. " gives "
					.. tostring(out.available_columns) .. "x" .. tostring(out.available_rows) .. " cells; contract needs "
					.. tostring(out.required_columns) .. "x" .. tostring(out.required_rows) .. " cells, "
					.. tostring(out.required_width) .. "x" .. tostring(out.required_height) .. "px"
				violations[#violations + 1] = detail
			end
			out.validation_status = fits and "pass" or "fail"
		end
		out.valid = out.validation_status == "pass"
		out.violations = violations
		out.confidence = "static prototype metadata scan; not proof animation timing or rendering is correct"
		return out
	end

	local function getAnimationContract(params)
		if not allowed(params, { entity_type = true, include_clips = true }) then
			return nil, "invalid_params", "get_animation_contract accepts only entity_type and include_clips"
		end
		local typeName = params.entity_type
		if type(typeName) ~= "string" or #typeName < 1 or #typeName > 200 then
			return nil, "invalid_params", "entity_type must be a non-empty string of at most 200 characters"
		end
		local includeClips = params.include_clips
		if includeClips == nil then includeClips = true end
		if type(includeClips) ~= "boolean" then return nil, "invalid_params", "include_clips must be boolean" end
		local result, code, message = buildContract(typeName, includeClips)
		if result == nil then return nil, code, message end
		return result
	end

	local function validateSpriteAtlas(params)
		if not allowed(params, { entity_type = true, query = true, limit = true }) then
			return nil, "invalid_params", "validate_sprite_atlas accepts only entity_type, query and limit"
		end
		local typeName = params.entity_type
		local query = params.query
		if typeName ~= nil and query ~= nil then return nil, "invalid_params", "pass either entity_type or query, not both" end
		if typeName == nil and query == nil then return nil, "invalid_params", "entity_type or query is required" end
		if typeName ~= nil and (type(typeName) ~= "string" or #typeName < 1 or #typeName > 200) then
			return nil, "invalid_params", "entity_type must be a non-empty string of at most 200 characters"
		end
		if query ~= nil and (type(query) ~= "string" or #query < 1 or #query > 200) then
			return nil, "invalid_params", "query must be a non-empty string of at most 200 characters"
		end
		local limit = params.limit
		if limit == nil then limit = 20 end
		if not isInt(limit) or limit < 1 or limit > 100 then return nil, "invalid_params", "limit must be an integer from 1 to 100" end
		local ecs = module("system.game.Entities")
		if ecs == nil then return nil, "api_unavailable", "Entities is not available" end
		local names
		if typeName ~= nil then names = { typeName } else
			names = {}
			local all = ecs.getEntityTypesWithComponents({ "sprite" })
			local needle = query:lower()
			for i = 1, #all do
				local name = all[i]
				if type(name) == "string" and name:lower():find(needle, 1, true) ~= nil then names[#names + 1] = name end
			end
			table.sort(names)
		end
		local results, invalidCount, validCount = {}, 0, 0
		local max = math.min(#names, limit)
		for i = 1, max do
			local r = buildContract(names[i], false)
			if r ~= nil then
				results[#results + 1] = r
				if r.valid == true then validCount = validCount + 1 else invalidCount = invalidCount + 1 end
			end
		end
		return { scope = typeName ~= nil and "entity_type" or "query", entity_type = typeName, query = query,
			matched = #names, returned = #results, truncated = #results < #names, limit = limit,
			valid_count = validCount, invalid_count = invalidCount, all_valid = invalidCount == 0 and #results > 0,
			results = results }
	end

	return { handlers = {
		get_animation_contract = getAnimationContract,
		validate_sprite_atlas = validateSpriteAtlas,
	} }
end

return M
