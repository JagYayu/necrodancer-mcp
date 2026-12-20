-- NecroMCP v1.2 live snapshot and scenario helpers (inert factory; no extra tick).
local M = {}

function M.new(ctx, readers)
	local ecs = ctx.ecs
	local tile = ctx.tile
	local vision = ctx.vision
	local timeControl = ctx.stateControl
	local gameState = ctx.gameState
	local singlePlayer = ctx.singlePlayer
	local playerList = ctx.playerList
	local player = ctx.player
	local beatmap = ctx.beatmap
	local currentLevel = ctx.currentLevel
	local turn = ctx.turn
	local gameSession = nil
	local gameSessionOk = pcall(function() gameSession = require("necro.client.GameSession") end)
	local object = nil
	local objectOk = pcall(function() object = require("necro.game.object.Object") end)
	local tileTypes = nil
	local tileTypesOk = pcall(function() tileTypes = require("necro.game.tile.TileTypes") end)
	local std = nil
	pcall(function() std = require("core.StandardLibrary") end)
	local debugLib = std and std.debug or nil
	local function isFinite(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end
	local function isInt(v) return isFinite(v) and math.floor(v) == v end
	local function clip(text, limit)
		if type(text) ~= "string" then return nil end
		if #text <= limit then return text end
		return text:sub(1, limit)
	end
	local function componentTypes()
		if not debugLib or type(ecs.getComponentDefault) ~= "function" then return nil end
		for i = 1, 24 do
			local name, value = debugLib.getupvalue(ecs.getComponentDefault, i)
			if name == nil then break end
			if name == "componentTypes" and type(value) == "table" then return value end
		end
		return nil
	end
	local function sortedKeys(set)
		local keys = {}; for k in pairs(set) do keys[#keys + 1] = k end
		table.sort(keys)
		return keys
	end
	local DEFAULT_COMPONENTS = {"ai","aggro","actionDelay","autoCast","charge","grab","apparition","stun","visibility","hasMoved"}
	local DEFAULT_SECTIONS = {"run","player","actors","tiles","vision"}
	local function componentFields(entity, compName, ct)
		if ct == nil or ct[compName] == nil then return nil end
		if not ecs.typeHasComponent(entity.name, compName) then return nil end
		local ok, wrapper = pcall(function() return entity[compName] end)
		if not ok or wrapper == nil or wrapper == false then return nil end
		local fields = {}
		local names = ct[compName]._allNames or {}
		for i = 1, #names do
			local field = names[i]
			local okValue, value = pcall(function() return wrapper[field] end)
			if okValue then
				local t = type(value)
				if t == "number" and isFinite(value) then fields[field] = value
				elseif t == "boolean" or t == "string" then fields[field] = value end
			end
		end
		return fields
	end
	local function componentSummary(entity, requested, ct)
		local result = {}
		for i = 1, #requested do
			local name = requested[i]
			local fields = componentFields(entity, name, ct)
			if fields ~= nil then result[name] = fields end
		end
		return result
	end
	local function actorRecord(entity, requested, ct)
		local rec = { id = entity.id, type_name = entity.name }
		local pos = entity.position
		if type(pos) == "table" then if isFinite(pos.x) then rec.x = pos.x end; if isFinite(pos.y) then rec.y = pos.y end end
		local health = entity.health
		if type(health) == "table" then
			if isFinite(health.health) then rec.hp = health.health end
			if isFinite(health.maxHealth) then rec.max_hp = health.maxHealth end
		end
		local fd = entity.facingDirection
		if type(fd) == "table" and isFinite(fd.direction) then rec.facing = fd.direction end
		local pp = entity.previousPosition
		if type(pp) == "table" and isFinite(pp.x) and isFinite(pp.y) then rec.previous = { x = pp.x, y = pp.y } end
		local bc = entity.beatCounter
		if type(bc) == "table" and isFinite(bc.counter) then rec.beat_counter = bc.counter end
		local bd = entity.beatDelay
		if type(bd) == "table" then
			if isFinite(bd.counter) then rec.beat_delay = bd.counter end
			if isFinite(bd.interval) then rec.beat_interval = bd.interval end
		end
		rec.components = componentSummary(entity, requested, ct)
		return rec
	end
	local function readActorState(entity, fields)
		local t = type(entity)
		if t ~= "table" then return nil end
		return nil
	end
	local function countPositioned()
		local n = 0
		for _ in ecs.entitiesWithComponents({ "position" }) do n = n + 1 end
		return n
	end
	local function pagination(offset, limit, total, returned)
		local nextOffset = nil
		if offset + returned < total then nextOffset = offset + returned end
		return { offset = offset, limit = limit, total = total, returned = returned, truncated = nextOffset ~= nil, next_offset = nextOffset }
	end
	local function snapshot(params)
		local allowed = { include = true, actor_limit = true, actor_offset = true, tile_limit = true, tile_offset = true, actor_query = true, actor_components = true }
		for k in pairs(params) do if type(k) ~= "string" or not allowed[k] then return nil, "invalid_params", "unknown snapshot parameter" end end
		local include = {}
		if params.include == nil then for _, name in ipairs(DEFAULT_SECTIONS) do include[name] = true end
		else
			if type(params.include) ~= "table" then return nil, "invalid_params", "include must be an array of section names" end
			for i = 1, #params.include do local name = params.include[i]; if type(name) ~= "string" then return nil, "invalid_params", "include entries must be strings" end; include[name] = true end
			for name in pairs(include) do if name ~= "run" and name ~= "player" and name ~= "actors" and name ~= "tiles" and name ~= "vision" then return nil, "invalid_params", "unknown snapshot section: " .. tostring(name) end end
		end
		local actorOffset = params.actor_offset or 0
		local actorLimit = params.actor_limit or 200
		local tileOffset = params.tile_offset or 0
		local tileLimit = params.tile_limit or 300
		if not isInt(actorOffset) or actorOffset < 0 then return nil, "invalid_params", "actor_offset must be an integer >= 0" end
		if not isInt(actorLimit) or actorLimit < 0 or actorLimit > 500 then return nil, "invalid_params", "actor_limit must be an integer 0..500" end
		if not isInt(tileOffset) or tileOffset < 0 then return nil, "invalid_params", "tile_offset must be an integer >= 0" end
		if not isInt(tileLimit) or tileLimit < 0 or tileLimit > 1200 then return nil, "invalid_params", "tile_limit must be an integer 0..1200" end
		if params.actor_query ~= nil and (type(params.actor_query) ~= "string" or #params.actor_query > 120) then return nil, "invalid_params", "actor_query must be a string of at most 120 characters" end
		local ct = componentTypes()
		if ct == nil then return nil, "api_unavailable", "component metadata is not available" end
		local requested = params.actor_components or DEFAULT_COMPONENTS
		if type(requested) ~= "table" then return nil, "invalid_params", "actor_components must be an array of component names" end
		for i = 1, #requested do if type(requested[i]) ~= "string" or ct[requested[i]] == nil then return nil, "invalid_params", "unknown actor component name: " .. tostring(requested[i]) end end
		local state = readers.readState()
		if not state.in_run then return { schema_version = "necromcp.snapshot.v1", in_run = false } end
		local out = { schema_version = "necromcp.snapshot.v1", in_run = true }
		for k, v in pairs(state) do out[k] = v end
		if include.run then
			local run = { level_number = state.level_number, floor = state.floor, zone = state.zone, current_turn_id = state.current_turn_id }
			if gameSessionOk and gameSession then
				local ok, v = pcall(gameSession.getRunID); if ok and isFinite(v) then run.run_id = v end
				local ok2, opts = pcall(gameSession.getDungeonOptions)
				if ok2 and type(opts) == "table" then
					if isFinite(opts.seed) then run.seed = opts.seed end
					if type(opts.modeID) == "string" or isFinite(opts.modeID) then run.mode_id = opts.modeID end
				end
				local ok3, mid = pcall(gameSession.getCurrentModeID); if ok3 and (type(mid) == "string" or isFinite(mid)) then run.mode_id = mid end
			end
			if run.mode_id == nil then local ok, mid = pcall(function() return currentLevel.getMode and currentLevel.getMode() end); if ok and (type(mid) == "string" or isFinite(mid)) then run.mode_id = mid end end
			local okSeed, s = pcall(currentLevel.getSeed); if okSeed and isFinite(s) then run.level_seed = s; if run.seed == nil then run.seed = s end end
			local okPaused, paused = pcall(gameState.isPaused); if okPaused then run.paused = paused == true end
			local okBeat, bm = pcall(beatmap.get, state.player_id); if okBeat and type(bm) == "table" then local okC, bc = pcall(function() return bm.getCurrentBeat() end); if okC and isFinite(bc) then run.beat_counter = bc end end
			out.run = run
		end
		local actorRecords = nil
		local totalActors, totalMatching = countPositioned(), 0
		if include.actors or include.player then
			actorRecords = {}
			local needle = params.actor_query and params.actor_query:lower() or ""
			for entity in ecs.entitiesWithComponents({ "position" }) do
				local name = entity.name
				if type(name) == "string" and (needle == "" or name:lower():find(needle, 1, true) ~= nil) then totalMatching = totalMatching + 1 end
			end
			for entity in ecs.entitiesWithComponents({ "position" }) do
				local name = entity.name
				if type(name) == "string" and (needle == "" or name:lower():find(needle, 1, true) ~= nil) then actorRecords[#actorRecords + 1] = entity end
			end
			table.sort(actorRecords, function(a, b) return (a.id or 0) < (b.id or 0) end)
		end
		if include.actors then
			local actors = {}
			local endIndex = math.min(#actorRecords, actorOffset + actorLimit)
			for i = actorOffset + 1, endIndex do actors[#actors + 1] = actorRecord(actorRecords[i], requested, ct) end
			out.actor_count = totalActors
			out.actors = actors
			out.actors_pagination = pagination(actorOffset, actorLimit, totalMatching, #actors)
		end
		if include.player then
			for i = 1, #actorRecords do if actorRecords[i].id == state.entity_id then local r = actorRecord(actorRecords[i], requested, ct); r.player_id = state.player_id; out.player = r; break end end
		end
		local bx, by, bw, bh
		if include.tiles or include.vision then
			local okB = pcall(function() bx, by, bw, bh = tile.getLevelBounds() end)
			if not okB or not isFinite(bx) or not isFinite(by) or not isFinite(bw) or not isFinite(bh) then return nil, "api_unavailable", "tile.getLevelBounds() is not available" end
			out.bounds = { x = bx, y = by, width = bw, height = bh, tile_count = bw * bh }
		end
		if include.tiles then
			local tiles = {}; local total = bw * bh
			local stop = math.min(total, tileOffset + tileLimit)
			for idx = tileOffset + 1, stop do
				local x = bx + ((idx - 1) % bw); local y = by + math.floor((idx - 1) / bw)
				local info = tile.getInfo(x, y) or {}
				local rec = { index = idx - 1, x = x, y = y, tile_id = info.id, name = info.name, tileset = info.tileset, zone_id = info.zoneID, is_floor = info.isFloor == true, opaque = info.opaque == true, collision = info.collision, dance = info.dance == true, unique = info.unique == true }
				tiles[#tiles + 1] = rec
			end
			out.tiles = tiles
			out.tiles_pagination = pagination(tileOffset, tileLimit, total, #tiles)
		end
		if include.vision then
			local vv, ll, vl = {}, {}, {}
			for y = by, by + bh - 1 do for x = bx, bx + bw - 1 do
				local okVis, isV = pcall(vision.isVisible, x, y); local okLit, isL = pcall(vision.isLit, x, y)
				if okVis and isV then vv[#vv + 1] = { x, y } end
				if okLit and isL then ll[#ll + 1] = { x, y } end
				if okVis and okLit and isV and isL then vl[#vl + 1] = { x, y } end
			end end
			out.vision = { visible_count = #vv, lit_count = #ll, visible_and_lit_count = #vl, visible = vv, lit = ll, visible_and_lit = vl }
		end
		return out
	end

	local function summarize()
		local st = readers.readState()
		return { state = st, actor_count = countPositioned() }
	end
	local function validateOps(operations)
		local ct = componentTypes()
		if ct == nil then return nil, "api_unavailable", "component metadata is not available" end
		local state = readers.readState(); if not state.in_run then return nil, "not_in_run", "scenario_apply requires an active local run" end
		local plan = {}
		for i = 1, #operations do
			local op = operations[i]; local tag = "operations[" .. i .. "]"
			if type(op) ~= "table" then return nil, "invalid_params", tag .. " must be an object" end
			local kind = op.op; if type(kind) ~= "string" then return nil, "invalid_params", tag .. ".op must be a string" end
			if kind == "delete_entity" then
				if not isInt(op.id) then return nil, "invalid_params", tag .. ".id must be an integer" end
				if op.id == state.entity_id then return nil, "invalid_params", tag .. " cannot delete the local player entity" end
				local entity = ecs.getEntityByID(op.id); if type(entity) ~= "table" then return nil, "not_found", tag .. " entity does not exist" end
				plan[#plan + 1] = { kind = kind, id = op.id }
			elseif kind == "clear_ai" then
				for k in pairs(op) do if k ~= "op" and k ~= "type_name" then return nil, "invalid_params", tag .. " supports only op and type_name" end end
				if op.type_name ~= nil and type(op.type_name) ~= "string" then return nil, "invalid_params", tag .. ".type_name must be a string" end
				local ids = {}
				for entity in ecs.entitiesWithComponents({ "position" }) do
					if entity.id ~= state.entity_id and ecs.typeHasComponent(entity.name, "ai") and (op.type_name == nil or entity.name == op.type_name) then ids[#ids + 1] = entity.id end
				end
				table.sort(ids); plan[#plan + 1] = { kind = kind, ids = ids, type_name = op.type_name }
			elseif kind == "spawn_entity" then
				if type(op.type_name) ~= "string" or op.type_name == "" then return nil, "invalid_params", tag .. ".type_name must be a non-empty string" end
				if not isInt(op.x) or not isInt(op.y) then return nil, "invalid_params", tag .. ".x and .y must be integers" end
				local okProto, proto = pcall(ecs.getEntityPrototype, op.type_name); if not okProto or proto == nil then return nil, "not_found", tag .. " unknown entity type: " .. op.type_name end
				if not tile.isInBounds(op.x, op.y) then return nil, "invalid_params", tag .. " spawn position is outside the level bounds" end
				plan[#plan + 1] = { kind = kind, type_name = op.type_name, x = op.x, y = op.y }
			elseif kind == "set_actor" then
				if not isInt(op.id) then return nil, "invalid_params", tag .. ".id must be an integer" end
				local entity = ecs.getEntityByID(op.id); if type(entity) ~= "table" then return nil, "not_found", tag .. " entity does not exist" end
				local fields = {}; local n = 0
				if op.hp ~= nil then if not isFinite(op.hp) or op.hp < 0 then return nil, "invalid_params", tag .. ".hp must be a non-negative number" end; if entity.health == nil then return nil, "invalid_params", tag .. " actor has no health component" end; fields.health = op.hp; n = n + 1 end
				if op.max_hp ~= nil then if not isFinite(op.max_hp) or op.max_hp <= 0 then return nil, "invalid_params", tag .. ".max_hp must be positive" end; if entity.health == nil then return nil, "invalid_params", tag .. " actor has no health component" end; fields.maxHealth = op.max_hp; n = n + 1 end
				if op.facing ~= nil then if not isInt(op.facing) or op.facing < 0 or op.facing > 8 then return nil, "invalid_params", tag .. ".facing must be an integer 0..8" end; if entity.facingDirection == nil then return nil, "invalid_params", tag .. " actor has no facingDirection component" end; fields.facing = op.facing; n = n + 1 end
				if op.aggro ~= nil then if type(op.aggro) ~= "boolean" then return nil, "invalid_params", tag .. ".aggro must be a boolean" end; if entity.aggro == nil then return nil, "invalid_params", tag .. " actor has no aggro component" end; fields.aggro = op.aggro; n = n + 1 end
				if op.revealed ~= nil then if type(op.revealed) ~= "boolean" then return nil, "invalid_params", tag .. ".revealed must be a boolean" end; if entity.visibility == nil then return nil, "invalid_params", tag .. " actor has no visibility component" end; fields.revealed = op.revealed; n = n + 1 end
				if n == 0 then return nil, "invalid_params", tag .. " needs at least one of hp, max_hp, facing, aggro, revealed" end
				plan[#plan + 1] = { kind = kind, id = op.id, fields = fields }
			elseif kind == "set_component" then
				if not isInt(op.id) then return nil, "invalid_params", tag .. ".id must be an integer" end
				if type(op.component) ~= "string" or ct[op.component] == nil then return nil, "invalid_params", tag .. ".component must be a known component name" end
				if type(op.field) ~= "string" then return nil, "invalid_params", tag .. ".field must be a string" end
				local entity = ecs.getEntityByID(op.id); if type(entity) ~= "table" then return nil, "not_found", tag .. " entity does not exist" end
				if not ecs.typeHasComponent(entity.name, op.component) then return nil, "invalid_params", tag .. " actor has no " .. op.component .. " component" end
				local fieldKnown = false; for _, f in ipairs(ct[op.component]._allNames or {}) do if f == op.field then fieldKnown = true; break end end
				if not fieldKnown then return nil, "invalid_params", tag .. ".field is not in the component schema" end
				local vt = type(op.value); if not (isFinite(op.value) or vt == "boolean" or vt == "string") then return nil, "invalid_params", tag .. ".value must be a finite number, boolean or string" end
				plan[#plan + 1] = { kind = kind, id = op.id, component = op.component, field = op.field, value = op.value }
			elseif kind == "set_tile" then
				if not isInt(op.x) or not isInt(op.y) then return nil, "invalid_params", tag .. ".x and .y must be integers" end
				if type(op.tile_name) ~= "string" or op.tile_name == "" then return nil, "invalid_params", tag .. ".tile_name must be a non-empty string" end
				if not tile.isInBounds(op.x, op.y) then return nil, "invalid_params", tag .. " tile position is outside level bounds" end
				local info = tile.getInfo(op.x, op.y) or {}
				local okID, tileID = pcall(tileTypes.lookUpTileID, op.tile_name, info.zoneID or 0)
				if not okID or tileID == nil then return nil, "invalid_params", tag .. " unknown tile name for this zone: " .. op.tile_name end
				plan[#plan + 1] = { kind = kind, x = op.x, y = op.y, tile_name = op.tile_name }
			else
				return nil, "invalid_params", tag .. " unknown op: " .. kind
			end
		end
		return plan
	end

	local function scenarioApply(params)
		for k in pairs(params) do if k ~= "operations" and k ~= "dry_run" then return nil, "invalid_params", "scenario_apply accepts only operations and dry_run" end end
		if type(params.operations) ~= "table" then return nil, "invalid_params", "operations must be an array" end
		local opCount = #params.operations
		if opCount < 1 or opCount > 128 then return nil, "invalid_params", "operations must contain 1-128 operations" end
		for k in pairs(params.operations) do if type(k) ~= "number" or k < 1 or k > opCount or k % 1 ~= 0 then return nil, "invalid_params", "operations must be a JSON array" end end
		if params.dry_run ~= nil and type(params.dry_run) ~= "boolean" then return nil, "invalid_params", "dry_run must be a boolean" end
		local plan, code, message = validateOps(params.operations)
		if plan == nil then return nil, code, message end
		local before = summarize()
		if params.dry_run == true then return { ok = true, dry_run = true, validated = #plan, before = before } end
		local applied = {}
		for i = 1, #plan do
			local p = plan[i]
			if p.kind == "delete_entity" then
				local e = ecs.getEntityByID(p.id); if e then local ok, err = pcall(object.delete, e); if not ok then return nil, "internal_error", "apply op " .. i .. " failed: " .. tostring(err) .. " (partial: " .. tostring(i - 1) .. " applied)" end end
				applied[#applied + 1] = { index = i, op = p.kind, id = p.id }
			elseif p.kind == "clear_ai" then
				local deleted = 0
				for j = 1, #p.ids do local e = ecs.getEntityByID(p.ids[j]); if e then local ok, err = pcall(object.delete, e); if not ok then return nil, "internal_error", "apply op " .. i .. " failed: " .. tostring(err) .. " (partial)" end; deleted = deleted + 1 end end
				applied[#applied + 1] = { index = i, op = p.kind, deleted = deleted }
			elseif p.kind == "spawn_entity" then
				local ok, e = pcall(object.spawn, p.type_name, p.x, p.y)
				if not ok then return nil, "internal_error", "apply op " .. i .. " failed: " .. tostring(e) .. " (partial: " .. tostring(i - 1) .. " applied)" end
				local nid = type(e) == "table" and e.id or nil
				applied[#applied + 1] = { index = i, op = p.kind, entity_id = nid, type_name = p.type_name, x = p.x, y = p.y }
			elseif p.kind == "set_actor" then
				local e = ecs.getEntityByID(p.id); if e == nil then return nil, "internal_error", "apply op " .. i .. " failed: entity disappeared" end
				local ok, err = pcall(function() if p.fields.health ~= nil then e.health.health = p.fields.health end; if p.fields.maxHealth ~= nil then e.health.maxHealth = p.fields.maxHealth end; if p.fields.facing ~= nil then e.facingDirection.direction = p.fields.facing end; if p.fields.aggro ~= nil then e.aggro.active = p.fields.aggro end; if p.fields.revealed ~= nil then e.visibility.revealed = p.fields.revealed end end)
				if not ok then return nil, "internal_error", "apply op " .. i .. " failed: " .. tostring(err) .. " (partial: " .. tostring(i - 1) .. " applied)" end
				applied[#applied + 1] = { index = i, op = p.kind, id = p.id }
			elseif p.kind == "set_component" then
				local e = ecs.getEntityByID(p.id); if e == nil then return nil, "internal_error", "apply op " .. i .. " failed: entity disappeared" end
				local ok, err = pcall(function() e[p.component][p.field] = p.value end)
				if not ok then return nil, "internal_error", "apply op " .. i .. " failed: " .. tostring(err) .. " (partial: " .. tostring(i - 1) .. " applied)" end
				applied[#applied + 1] = { index = i, op = p.kind, id = p.id, component = p.component, field = p.field }
			elseif p.kind == "set_tile" then
				local old = tile.getInfo(p.x, p.y) or {}
				local ok, err = pcall(tile.setType, p.x, p.y, p.tile_name)
				if not ok then return nil, "internal_error", "apply op " .. i .. " failed: " .. tostring(err) .. " (partial: " .. tostring(i - 1) .. " applied)" end
				local newInfo = tile.getInfo(p.x, p.y) or {}
				applied[#applied + 1] = { index = i, op = p.kind, x = p.x, y = p.y, tile_name = p.tile_name, previous_name = old.name, new_name = newInfo.name, new_tile_id = newInfo.id }
			end
		end
		return { ok = true, dry_run = false, applied = #applied, before = before, after = summarize(), details = applied }
	end

	local function scenarioResetRun(params)
		if next(params) ~= nil then return nil, "invalid_params", "scenario_reset_run takes no arguments" end
		if not gameState.isInGame() or gameState.isInLobby() then return nil, "not_in_run", "scenario_reset_run requires a loaded local run" end
		if not gameState.isPaused() then return nil, "not_paused", "scenario_reset_run requires the game to be paused; call nd_pause first" end
		if not singlePlayer.isActive() then return nil, "not_local_single_player", "scenario_reset_run supports only local single-player" end
		if not gameSessionOk or type(gameSession) ~= "table" or type(gameSession.restart) ~= "function" then return nil, "api_unavailable", "GameSession.restart is not available" end
		local allowed = nil; if type(timeControl.isRestartAllowed) == "function" then local ok, v = pcall(timeControl.isRestartAllowed); allowed = ok and v or nil end
		if allowed == false then return nil, "not_available", "StateControl.isRestartAllowed() is false" end
		local before = readers.readState()
		local ok, err = pcall(gameSession.restart, 0)
		if not ok then return nil, "internal_error", "GameSession.restart failed: " .. tostring(err) end
		return { ok = true, requested = true, outcome = "restart_scheduled", before_state = before, note = "Restart transition scheduled; poll nd_get_state until in_run is true and current_turn_id is low. Uses the current run options; no seed change." }
	end

	return { handlers = { get_snapshot = snapshot, scenario_apply = scenarioApply, scenario_reset_run = scenarioResetRun } }
end

return M
