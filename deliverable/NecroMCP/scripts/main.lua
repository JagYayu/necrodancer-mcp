-- NecroMCP mailbox bridge, protocol v1.
-- Read-only get_state plus one-stationary-direction act through the normal input API.

local PREFIX = "[NECROMCP]"
local PROTOCOL_VERSION = 1
local REQUEST_FILE = "request.json"
local RESPONSE_FILE = "response.json"
local RESPONSE_TMP = "response.json.tmp"

local function log(line)
	print(PREFIX .. " " .. tostring(line))
end

local function oneLine(value, limit)
	local text = tostring(value or ""):gsub("[%c]+", " ")
	if limit and #text > limit then
		text = text:sub(1, limit) .. "..."
	end
	return text
end

local function startupFail(where, err)
	log("stage=startup result=fail where=" .. tostring(where) .. " error=" .. oneLine(err))
end

local okStorage, Storage = pcall(require, "system.file.Storage")
if not okStorage then
	startupFail("require_storage", Storage)
	return
end
if type(Storage) ~= "table" or type(Storage.Location) ~= "table" then
	startupFail("storage_contract", "Storage module or Location table missing")
	return
end
local location = Storage.Location.USER_DATA_TRANSIENT
if type(location) ~= "number" then
	startupFail("storage_contract", "Storage.Location.USER_DATA_TRANSIENT missing")
	return
end

local okNew, store = pcall(Storage.new, "NecroMCP", location, false)
if not okNew then
	startupFail("storage_new", store)
	return
end
if type(store) ~= "table" then
	startupFail("storage_new", "Storage.new returned " .. type(store))
	return
end

local okJson, json = pcall(require, "system.utils.serial.JSON")
if not okJson then
	startupFail("require_json", json)
	return
end
if type(json) ~= "table" or type(json.decode) ~= "function" or type(json.encode) ~= "function" then
	startupFail("json_contract", "JSON module missing decode/encode")
	return
end

local okModules, modules = pcall(function()
	return {
		gameState = require("necro.client.GameState"),
		singlePlayer = require("necro.client.SinglePlayer"),
		playerList = require("necro.client.PlayerList"),
		player = require("necro.game.character.Player"),
		gameInput = require("necro.client.Input"),
		action = require("necro.game.system.Action"),
		currentLevel = require("necro.game.level.CurrentLevel"),
		turn = require("necro.cycles.Turn"),
		ecs = require("system.game.Entities"),
		stateControl = require("necro.client.StateControl"),
		clientActionBuffer = require("necro.client.ClientActionBuffer"),
		timer = require("system.utils.Timer"),
		beatmap = require("necro.audio.Beatmap"),
		settingsStorage = require("necro.config.SettingsStorage"),
		settings = require("necro.config.Settings"),
		tile = require("necro.game.tile.Tile"),
		vision = require("necro.game.vision.Vision"),
		collision = require("necro.game.tile.Collision"),
	}
end)
if not okModules then
	startupFail("require_necro", modules)
	return
end

local gameState = modules.gameState
local playerList = modules.playerList
local player = modules.player
local currentLevel = modules.currentLevel
local turn = modules.turn
local ecs = modules.ecs
local singlePlayer = modules.singlePlayer
local gameInput = modules.gameInput
local action = modules.action
local stateControl = modules.stateControl
local clientActionBuffer = modules.clientActionBuffer
local timer = modules.timer
local beatmap = modules.beatmap
local settingsStorage = modules.settingsStorage
local settings = modules.settings
local tile = modules.tile
local vision = modules.vision
local collision = modules.collision

local DIRECTIONS = {
	up = action.Direction.UP,
	down = action.Direction.DOWN,
	left = action.Direction.LEFT,
	right = action.Direction.RIGHT,
}
if type(singlePlayer.isActive) ~= "function" or type(gameInput.isBlocked) ~= "function"
	or type(gameInput.isPlayerInputBlocked) ~= "function" or type(gameInput.add) ~= "function"
	or type(DIRECTIONS.up) ~= "number" or type(DIRECTIONS.down) ~= "number"
	or type(DIRECTIONS.left) ~= "number" or type(DIRECTIONS.right) ~= "number" then
	startupFail("input_contract", "required Input or Action.Direction member missing")
	return
end

if type(gameState.isPaused) ~= "function"
	or type(stateControl.pause) ~= "function" or type(stateControl.unpause) ~= "function"
	or type(stateControl.isCooldownActive) ~= "function"
	or type(stateControl.isPauseAllowed) ~= "function"
	or type(clientActionBuffer.getLatestTurnID) ~= "function"
	or type(timer.getGlobalTime) ~= "function"
	or type(beatmap) ~= "table" or type(beatmap.get) ~= "function" then
	startupFail("control_contract", "required StateControl, ClientActionBuffer, timer or beatmap member missing")
	return
end

if type(action.Special) ~= "table" or type(action.Special.IDLE) ~= "number" or type(action.Special.BOMB) ~= "number" then
	startupFail("view_contract", "Action.Special.IDLE missing")
	return
end
if type(tile) ~= "table" or type(tile.getInfo) ~= "function" or type(tile.isInBounds) ~= "function" then
	startupFail("view_contract", "required Tile accessor missing")
	return
end
if type(vision) ~= "table" or type(vision.isVisible) ~= "function" or type(vision.isVisuallyRevealed) ~= "function" then
	startupFail("view_contract", "required Vision accessor missing")
	return
end
if type(collision) ~= "table" or type(collision.Type) ~= "table" or type(collision.Type.check) ~= "function" or collision.Type.HAZARD == nil then
	startupFail("view_contract", "required Collision.Type.CHECK/HAZARD missing")
	return
end
if type(settingsStorage) ~= "table" or type(settingsStorage.get) ~= "function" or type(settingsStorage.set) ~= "function"
	or type(settingsStorage.saveToFile) ~= "function" or type(settingsStorage.isValid) ~= "function"
	or type(settingsStorage.getType) ~= "function" or type(settingsStorage.getScope) ~= "function"
	or type(settingsStorage.getChoice) ~= "function" or type(settingsStorage.getChoiceCount) ~= "function" then
	startupFail("settings_contract", "required SettingsStorage function missing")
	return
end
if type(settings) ~= "table" or type(settings.Layer) ~= "table" or settings.Layer.LOCAL == nil
	or type(settings.Type) ~= "table" or settings.Type.NUMBER == nil or settings.Type.CHOICE == nil
	or type(settings.Scope) ~= "table" or settings.Scope.USER == nil then
	startupFail("settings_contract", "required Settings enum missing")
	return
end


local STEP_ACTIONS = {
	up = DIRECTIONS.up,
	down = DIRECTIONS.down,
	left = DIRECTIONS.left,
	right = DIRECTIONS.right,
	wait = action.Special.IDLE,
}

-- A read-only snapshot. Only values fetched through documented read accessors are returned.
local function readState()
	if not gameState.isInGame() or gameState.isInLobby() then
		return { in_run = false }
	end

	local playerID = playerList.getLocalPlayerID()
	if type(playerID) ~= "number" then
		return { in_run = false }
	end

	local entityID = player.getPlayerEntityID(playerID)
	if type(entityID) ~= "number" or entityID == 0 then
		return { in_run = false }
	end

	local entity = ecs.getEntityByID(entityID)
	if type(entity) ~= "table" then
		return { in_run = false }
	end

	local health = entity.health
	local position = entity.position
	if type(health) ~= "table" or type(position) ~= "table" then
		return { in_run = false }
	end

	local hp = health.health
	local maxHp = health.maxHealth
	local x = position.x
	local y = position.y
	local entityName = entity.name
	local levelNumber = currentLevel.getNumber()
	local floor = currentLevel.getFloor()
	local zone = currentLevel.getZone()
	local currentTurnID = turn.getCurrentTurnID()

	if type(entityName) ~= "string"
		or type(hp) ~= "number" or type(maxHp) ~= "number"
		or type(x) ~= "number" or type(y) ~= "number"
		or type(levelNumber) ~= "number" or type(floor) ~= "number" or type(zone) ~= "number"
		or type(currentTurnID) ~= "number" then
		return { in_run = false }
	end

	return {
		in_run = true,
		player_id = playerID,
		entity_id = entityID,
		entity_name = entityName,
		hp = hp,
		max_hp = maxHp,
		x = x,
		y = y,
		level_number = levelNumber,
		floor = floor,
		zone = zone,
		current_turn_id = currentTurnID,
	}
end


local VIEW_RADIUS = 4
local MAX_NEARBY_ENTITIES = 24
local MAX_ITEM_NAMES = 16

local function isFiniteNumber(value)
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function collectItemNames(items, maxNames)
	local names = {}
	local total = 0
	if type(items) ~= "table" then
		return names, 0
	end
	for _, itemID in ipairs(items) do
		total = total + 1
		if total <= maxNames then
			local item = nil
			if type(itemID) == "number" then
				item = ecs.getEntityByID(itemID)
			end
			if type(item) == "table" and type(item.name) == "string" then
				names[#names + 1] = item.name
			else
				names[#names + 1] = "unknown"
			end
		end
	end
	return names, total
end

-- Read-only local view. Only revealed tiles and currently visible entities are reported.
local function readView()
	local snapshot = readState()
	if not snapshot.in_run then
		return { in_run = false }
	end
	local px, py = snapshot.x, snapshot.y
	local centerEntity = ecs.getEntityByID(snapshot.entity_id)
	if type(centerEntity) ~= "table" then
		error("local player entity disappeared while reading view")
	end

	local itemAt = {}
	local nearbyAll = {}
	for entity in ecs.entitiesWithComponents({ "position" }) do
		local eid = entity.id
		local pos = entity.position
		if type(eid) == "number" and type(pos) == "table" and isFiniteNumber(pos.x) and isFiniteNumber(pos.y) then
			local ex, ey = pos.x, pos.y
			local dx, dy = ex - px, ey - py
			if eid ~= snapshot.entity_id and math.abs(dx) <= VIEW_RADIUS and math.abs(dy) <= VIEW_RADIUS then
				local shown = vision.isVisible(ex, ey)
				local vis = entity.visibility
				if shown and not (type(vis) == "table" and vis.visible == false) then
					local rec = { id = eid, name = "unknown", x = ex, y = ey }
					if type(entity.name) == "string" then
						rec.name = entity.name
					end
					if type(entity.item) == "table" and entity.item.dropped == true then
						rec.kind = "item"
						itemAt[tostring(ex) .. "," .. tostring(ey)] = true
					end
					local health = entity.health
					if type(health) == "table" then
						if isFiniteNumber(health.health) then rec.hp = health.health end
						if isFiniteNumber(health.maxHealth) then rec.max_hp = health.maxHealth end
					end
					rec._distance2 = dx * dx + dy * dy
					nearbyAll[#nearbyAll + 1] = rec
				end
			end
		end
	end

	table.sort(nearbyAll, function(a, b)
		if a._distance2 == b._distance2 then
			return a.id < b.id
		end
		return a._distance2 < b._distance2
	end)
	local entities = {}
	for i = 1, math.min(#nearbyAll, MAX_NEARBY_ENTITIES) do
		local s = nearbyAll[i]
		entities[#entities + 1] = { id = s.id, name = s.name, x = s.x, y = s.y, kind = s.kind, hp = s.hp, max_hp = s.max_hp }
	end

	local tiles = {}
	for gy = py - VIEW_RADIUS, py + VIEW_RADIUS do
		for gx = px - VIEW_RADIUS, px + VIEW_RADIUS do
			local kind
			if not tile.isInBounds(gx, gy) then
				kind = "out_of_bounds"
			elseif not vision.isVisuallyRevealed(gx, gy) then
				kind = "unknown"
			else
				local info = tile.getInfo(gx, gy)
				if type(info) ~= "table" then
					kind = "unknown"
				elseif info.isWall then
					kind = "wall_or_obstacle"
				elseif type(info.collision) == "number" and collision.Type.check(info.collision, collision.Type.HAZARD) then
					kind = "hazard"
				elseif info.isFloor then
					if itemAt[tostring(gx) .. "," .. tostring(gy)] then
						kind = "item"
					else
						kind = "floor"
					end
				else
					kind = "wall_or_obstacle"
				end
			end
			tiles[#tiles + 1] = { x = gx, y = gy, kind = kind }
		end
	end

	local resources = {}
	local goldCounter = centerEntity.goldCounter
	if type(goldCounter) == "table" and isFiniteNumber(goldCounter.amount) then
		resources.gold = goldCounter.amount
	end
	local diamondCounter = centerEntity.diamondCounter
	if type(diamondCounter) == "table" and isFiniteNumber(diamondCounter.amount) then
		resources.diamonds = diamondCounter.amount
	end
	local inventoryItems = nil
	if type(centerEntity.inventory) == "table" then
		inventoryItems = centerEntity.inventory.items
	end
	local inventoryNames, inventoryTotal = collectItemNames(inventoryItems, MAX_ITEM_NAMES)
	resources.inventory = inventoryNames
	resources.inventory_total = inventoryTotal
	local equipmentItems = nil
	if type(centerEntity.equipment) == "table" then
		equipmentItems = centerEntity.equipment.items
	end
	local equipmentNames, equipmentTotal = collectItemNames(equipmentItems, MAX_ITEM_NAMES)
	resources.equipment = equipmentNames
	resources.equipment_total = equipmentTotal

	local result = {}
	for key, value in pairs(snapshot) do
		result[key] = value
	end
	result.view = {
		orientation = "+x right, +y down; up is y-1",
		radius = VIEW_RADIUS,
		tiles = tiles,
		entities = entities,
		entity_count_total = #nearbyAll,
		resources = resources,
		truncated = {
			entities = #nearbyAll > MAX_NEARBY_ENTITIES,
			inventory = inventoryTotal > MAX_ITEM_NAMES,
			equipment = equipmentTotal > MAX_ITEM_NAMES,
		},
	}
	return result
end

local INVENTORY_RECORD_LIMIT = 64
local INVENTORY_SLOT_LIMIT = 32
local INVENTORY_SLOT_ITEM_LIMIT = 64

local function readInventoryRecords(itemIDs, limit)
	local records = {}
	local total = 0
	if type(itemIDs) ~= "table" then
		return records, 0
	end
	for _, itemID in ipairs(itemIDs) do
		total = total + 1
		if #records < limit then
			local record = { id = itemID, name = "unknown" }
			if type(itemID) == "number" then
				local item = ecs.getEntityByID(itemID)
				if type(item) == "table" then
					if type(item.name) == "string" then record.name = item.name end
					local stack = item.itemStack
					if type(stack) == "table" and isFiniteNumber(stack.quantity) then record.quantity = stack.quantity end
					local itemSlot = item.itemSlot
					if type(itemSlot) == "table" and type(itemSlot.name) == "string" then record.slot = itemSlot.name end
					local itemComponent = item.item
					if type(itemComponent) == "table" and type(itemComponent.equipped) == "boolean" then record.equipped = itemComponent.equipped end
				end
			end
			records[#records + 1] = record
		end
	end
	return records, total
end

-- Read-only, bounded inventory detail for the local player entity. The order of
-- `slots` is alphabetical because itemSlots is a keyed table; `inventory` keeps
-- the game inventory array order. Stack quantity is included only when the game
-- exposes it; no value is inferred when an item entity is missing.
local function readInventory()
	local snapshot = readState()
	if not snapshot.in_run then
		return { in_run = false }
	end
	local entity = ecs.getEntityByID(snapshot.entity_id)
	if type(entity) ~= "table" then
		error("local player entity disappeared while reading inventory")
	end
	local inventoryTable = entity.inventory
	local equipmentTable = entity.equipment
	local inventoryItems, inventoryTotal = readInventoryRecords(type(inventoryTable) == "table" and inventoryTable.items or nil, INVENTORY_RECORD_LIMIT)
	local equipmentItems, equipmentTotal = readInventoryRecords(type(equipmentTable) == "table" and equipmentTable.items or nil, INVENTORY_RECORD_LIMIT)
	local slots = {}
	local slotCount = 0
	local slotItemsTruncated = false
	if type(inventoryTable) == "table" and type(inventoryTable.itemSlots) == "table" then
		local slotNames = {}
		for slotName in pairs(inventoryTable.itemSlots) do
			if type(slotName) == "string" then slotNames[#slotNames + 1] = slotName end
		end
		table.sort(slotNames)
		for _, slotName in ipairs(slotNames) do
			slotCount = slotCount + 1
			if slotCount <= INVENTORY_SLOT_LIMIT then
				local sourceIDs = inventoryTable.itemSlots[slotName]
				local ids = {}
				local count = 0
				if type(sourceIDs) == "table" then
					for _, itemID in ipairs(sourceIDs) do
						count = count + 1
						if count <= INVENTORY_SLOT_ITEM_LIMIT then ids[#ids + 1] = itemID end
					end
				end
				if count > INVENTORY_SLOT_ITEM_LIMIT then slotItemsTruncated = true end
				slots[#slots + 1] = { slot = slotName, count = count, item_ids = ids }
			else
				slotItemsTruncated = true
			end
		end
	end
	local result = {
		in_run = true,
		player_id = snapshot.player_id,
		entity_id = snapshot.entity_id,
		inventory = inventoryItems,
		inventory_total = inventoryTotal,
		equipment = equipmentItems,
		equipment_total = equipmentTotal,
		slots = slots,
		slot_count = slotCount,
		truncated = { inventory = inventoryTotal > INVENTORY_RECORD_LIMIT, equipment = equipmentTotal > INVENTORY_RECORD_LIMIT, slots = slotItemsTruncated },
	}
	local goldCounter = entity.goldCounter
	if type(goldCounter) == "table" and isFiniteNumber(goldCounter.amount) then result.gold = goldCounter.amount end
	local diamondCounter = entity.diamondCounter
	if type(diamondCounter) == "table" and isFiniteNumber(diamondCounter.amount) then result.diamonds = diamondCounter.amount end
	return result
end

local SETTINGS_ALLOWLIST = {
	{ name = "music_volume", key = "audio.music.volume" },
	{ name = "sound_volume", key = "audio.sound.volume" },
	{ name = "framerate_limit", key = "display.framerate" },
	{ name = "vsync", key = "display.vsync" },
}
local SETTINGS_WRITABLE = { "music_volume", "sound_volume", "vsync" }
local SETTING_WRITE_RULES = {
	music_volume = { key = "audio.music.volume", kind = "volume" },
	sound_volume = { key = "audio.sound.volume", kind = "volume" },
	vsync = { key = "display.vsync", kind = "bool_choice" },
}
local VOLUME_STEP_GRID = 0.05

local function readAllowlistedSettings()
	local summary = { writable = {}, settings = {} }
	for _, name in ipairs(SETTINGS_WRITABLE) do
		summary.writable[#summary.writable + 1] = name
	end
	for _, entry in ipairs(SETTINGS_ALLOWLIST) do
		summary.settings[#summary.settings + 1] = {
			name = entry.name,
			key = entry.key,
			value = settingsStorage.get(entry.key),
		}
	end
	return summary
end

local function isOnVolumeGrid(value)
	local scaled = value / VOLUME_STEP_GRID
	return math.abs(scaled - math.floor(scaled + 0.5)) <= 1e-6
end

local function sameSettingValue(rule, a, b)
	if rule.kind == "volume" then
		return isFiniteNumber(a) and isFiniteNumber(b) and math.abs(a - b) <= 1e-9
	end
	return type(a) == type(b) and a == b
end

local function checkSettingWriteContract(name, rule)
	if not settingsStorage.isValid(rule.key) or settingsStorage.getScope(rule.key) ~= settings.Scope.USER then
		return nil, "settings_contract", name .. " is not a registered user setting"
	end
	if rule.kind == "volume" then
		if settingsStorage.getType(rule.key) ~= settings.Type.NUMBER then
			return nil, "settings_contract", name .. " is not a registered number setting"
		end
	elseif rule.kind == "bool_choice" then
		if settingsStorage.getType(rule.key) ~= settings.Type.CHOICE then
			return nil, "settings_contract", name .. " is not a registered choice setting"
		end
		local choiceCount = settingsStorage.getChoiceCount(rule.key)
		local hasFalse, hasTrue = false, false
		if type(choiceCount) == "number" then
			for i = 1, choiceCount do
				local choice = settingsStorage.getChoice(rule.key, i)
				local value = nil
				if type(choice) == "table" then value = choice.value end
				if value == false then hasFalse = true end
				if value == true then hasTrue = true end
			end
		end
		if not hasFalse or not hasTrue or choiceCount ~= 2 then
			return nil, "settings_contract", name .. " is not a two-value boolean choice setting"
		end
	else
		return nil, "settings_contract", "unsupported setting write rule"
	end
	return true
end

local function validateSettingValue(name, rule, value)
	if rule.kind == "volume" then
		if not isFiniteNumber(value) or value < 0 or value > 1 then
			return nil, "invalid_params", name .. " value must be a finite number in [0,1]"
		end
		if not isOnVolumeGrid(value) then
			return nil, "invalid_params", name .. " value must be on the 0.05 step grid"
		end
		return true
	elseif rule.kind == "bool_choice" then
		if type(value) ~= "boolean" then
			return nil, "invalid_params", name .. " value must be a boolean"
		end
		return true
	end
	return nil, "invalid_params", "unsupported setting write rule"
end

local function restoreAllowlistedSetting(rule, previous)
	pcall(settingsStorage.set, rule.key, previous, settings.Layer.LOCAL)
	pcall(settingsStorage.saveToFile)
end

local function writeAllowlistedSetting(name, value)
	local rule = SETTING_WRITE_RULES[name]
	if rule == nil then
		return nil, "invalid_params", "name must be exactly: music_volume, sound_volume, vsync"
	end
	local validValue, validateCode, validateMessage = validateSettingValue(name, rule, value)
	if not validValue then
		return nil, validateCode, validateMessage
	end
	local contractOk, contractCode, contractMessage = checkSettingWriteContract(name, rule)
	if not contractOk then
		return nil, contractCode, contractMessage
	end
	local previous = settingsStorage.get(rule.key)
	if not sameSettingValue(rule, previous, previous) then
		return nil, "internal_error", "could not read the previous " .. name .. " value"
	end
	local okSet, setError = pcall(settingsStorage.set, rule.key, value, settings.Layer.LOCAL)
	if not okSet then
		return nil, "internal_error", "settingsStorage.set failed: " .. oneLine(setError, 300)
	end
	local readback = settingsStorage.get(rule.key)
	if not sameSettingValue(rule, readback, value) then
		restoreAllowlistedSetting(rule, previous)
		return nil, "internal_error", name .. " readback did not equal the requested value; restored previous"
	end
	local okSave, saveError = pcall(settingsStorage.saveToFile)
	if not okSave then
		restoreAllowlistedSetting(rule, previous)
		return nil, "internal_error", "settingsStorage.saveToFile failed: " .. oneLine(saveError, 300)
	end
	local finalValue = settingsStorage.get(rule.key)
	if not sameSettingValue(rule, finalValue, value) then
		restoreAllowlistedSetting(rule, previous)
		return nil, "internal_error", name .. " readback after save did not match; restored previous"
	end
	return {
		name = name,
		key = rule.key,
		previous = previous,
		value = finalValue,
		saved = true,
	}
end

-- Only four fixed enum values are reachable. The only game call that can change
-- anything is Input.add: the same entry point used by ordinary player input.
local function performAct(directionName)
	local direction = DIRECTIONS[directionName]
	if direction == nil then
		return nil, "invalid_params", "direction must be exactly one of: up, down, left, right"
	end
	if not gameState.isInGame() or gameState.isInLobby() then
		return nil, "not_in_run", "act requires a loaded local run"
	end
	if not singlePlayer.isActive() then
		return nil, "not_local_single_player", "act supports only a local single-player run"
	end

	local playerID = playerList.getLocalPlayerID()
	if type(playerID) ~= "number" then
		return nil, "not_in_run", "no local player loaded"
	end
	local entityID = player.getPlayerEntityID(playerID)
	if type(entityID) ~= "number" or entityID == 0 or ecs.getEntityByID(entityID) == nil then
		return nil, "not_in_run", "no local player entity loaded"
	end

	if gameInput.isBlocked() or gameInput.isPlayerInputBlocked() then
		return { accepted = false, reason = "input_blocked" }
	end

	local okCall, accepted = pcall(gameInput.add, direction, playerID)
	if not okCall then
		return nil, "internal_error", "Input.add failed: " .. oneLine(accepted, 300)
	end
	if accepted then
		return { accepted = true }
	end
	return { accepted = false, reason = "input_rejected" }
end

local function respondSuccess(id, result)
	return '{"protocol_version":' .. tostring(PROTOCOL_VERSION) .. ',"id":' .. json.encode(id)
		.. ',"ok":true,"result":' .. json.encode(result) .. '}'
end

local function respondError(id, code, message)
	return '{"protocol_version":' .. tostring(PROTOCOL_VERSION) .. ',"id":' .. json.encode(id)
		.. ',"ok":false,"error":{"code":' .. json.encode(code)
		.. ',"message":' .. json.encode(oneLine(message, 400)) .. '}}'
end

local state = {
	lastRaw = nil,
	lastId = nil,
	handled = 0,
	pending = nil,
}

local function validRequestId(id)
	return type(id) == "string" and #id >= 1 and #id <= 128 and id:match("^[%w_%-]+$") ~= nil
end

local CONTROL_TIMEOUT_SECONDS = 0.70

local function controlRunContext()
	if not gameState.isInGame() or gameState.isInLobby() then
		return nil, "not_in_run", "control requires a loaded local run"
	end
	if not singlePlayer.isActive() or not stateControl.isPauseAllowed() then
		return nil, "not_local_single_player", "control supports only a local single-player run"
	end
	local playerID = playerList.getLocalPlayerID()
	if type(playerID) ~= "number" then
		return nil, "not_in_run", "no local player loaded"
	end
	local entityID = player.getPlayerEntityID(playerID)
	if type(entityID) ~= "number" or entityID == 0 or ecs.getEntityByID(entityID) == nil then
		return nil, "not_in_run", "no local player entity loaded"
	end
	return playerID
end

local function setControlPending(p)
	state.pending = p
	p.deadline = timer.getGlobalTime() + CONTROL_TIMEOUT_SECONDS
	return nil, p.id, p.method, "pending"
end

local function beginPause(id, params)
	if next(params) ~= nil then
		return respondError(id, "invalid_params", "pause params must be an empty object"), id, "pause", "invalid_params"
	end
	local playerID, code, message = controlRunContext()
	if not playerID then
		return respondError(id, code, message), id, "pause", code
	end
	if gameState.isPaused() then
		return respondSuccess(id, { paused = true }), id, "pause", "paused_already"
	end
	if gameInput.isBlocked() or gameInput.isPlayerInputBlocked() then
		return respondError(id, "input_blocked", "pause requires an unobstructed active run"), id, "pause", "input_blocked"
	end
	return setControlPending({ id = id, method = "pause", phase = "pause_wait_cooldown", playerID = playerID })
end

local function beginResume(id, params)
	if next(params) ~= nil then
		return respondError(id, "invalid_params", "resume params must be an empty object"), id, "resume", "invalid_params"
	end
	local playerID, code, message = controlRunContext()
	if not playerID then
		return respondError(id, code, message), id, "resume", code
	end
	if not gameState.isPaused() then
		if gameInput.isBlocked() or gameInput.isPlayerInputBlocked() then
			return respondError(id, "input_blocked", "resume requires clear input gates"), id, "resume", "input_blocked"
		end
		return respondSuccess(id, { paused = false }), id, "resume", "resumed_already"
	end
	return setControlPending({ id = id, method = "resume", phase = "resume_wait_cooldown", playerID = playerID })
end

local function beginStep(id, params)
	if type(params.direction) ~= "string" or STEP_ACTIONS[params.direction] == nil then
		return respondError(id, "invalid_params", "direction must be exactly one of: up, down, left, right, wait"), id, "step", "invalid_params"
	end
	for key in pairs(params) do
		if key ~= "direction" then
			return respondError(id, "invalid_params", "step params accepts only direction"), id, "step", "invalid_params"
		end
	end
	local playerID, code, message = controlRunContext()
	if not playerID then
		return respondError(id, code, message), id, "step", code
	end
	if not gameState.isPaused() then
		return respondError(id, "not_paused", "step requires the game to be paused; call necrodancer_pause first"), id, "step", "not_paused"
	end
	return setControlPending({
		id = id,
		method = "step",
		phase = "step_wait_unpause_cooldown",
		playerID = playerID,
		directionName = params.direction,
		direction = STEP_ACTIONS[params.direction],
		beforeLevel = currentLevel.getNumber(),
	})
end

local function beginBomb(id, params)
	if next(params) ~= nil then
		return respondError(id, "invalid_params", "bomb params must be an empty object"), id, "bomb", "invalid_params"
	end
	local playerID, code, message = controlRunContext()
	if not playerID then
		return respondError(id, code, message), id, "bomb", code
	end
	if not gameState.isPaused() then
		return respondError(id, "not_paused", "bomb requires the game to be paused; call necrodancer_pause first"), id, "bomb", "not_paused"
	end
	return setControlPending({
		id = id,
		method = "bomb",
		phase = "step_wait_unpause_cooldown",
		playerID = playerID,
		directionName = "bomb",
		direction = action.Special.BOMB,
		beforeLevel = currentLevel.getNumber(),
	})
end

local function beginRunSteps(id, params)
	for key in pairs(params) do
		if key ~= "actions" then
			return respondError(id, "invalid_params", "run_steps params accepts only actions"), id, "run_steps", "invalid_params"
		end
	end
	local actions = params.actions
	if type(actions) ~= "table" then
		return respondError(id, "invalid_params", "actions must be a JSON array of 1-16 step tokens"), id, "run_steps", "invalid_params"
	end
	local count = #actions
	if count < 1 or count > 16 then
		return respondError(id, "invalid_params", "actions must contain 1-16 step tokens"), id, "run_steps", "invalid_params"
	end
	for key in pairs(actions) do
		if type(key) ~= "number" or key < 1 or key > count or key % 1 ~= 0 then
			return respondError(id, "invalid_params", "actions must be a JSON array without extra fields"), id, "run_steps", "invalid_params"
		end
	end
	local copied = {}
	for i = 1, count do
		local actionName = actions[i]
		if type(actionName) ~= "string" or STEP_ACTIONS[actionName] == nil then
			return respondError(id, "invalid_params", "each action must be exactly one of: up, down, left, right, wait"), id, "run_steps", "invalid_params"
		end
		copied[i] = actionName
	end
	local playerID, code, message = controlRunContext()
	if not playerID then
		return respondError(id, code, message), id, "run_steps", code
	end
	if not gameState.isPaused() then
		return respondError(id, "not_paused", "run_steps requires the game to be paused; call necrodancer_pause first"), id, "run_steps", "not_paused"
	end
	return setControlPending({
		id = id,
		method = "run_steps",
		phase = "run_steps_next",
		playerID = playerID,
		actions = copied,
		index = 1,
		results = {},
		acceptedCount = 0,
	})
end

local function controlFinalResponse(p)
	if p.final == nil then
		return respondError(p.id, "internal_error", "control state machine had no final result"), "internal_error"
	end
	if p.final.ok then
		return respondSuccess(p.id, p.final.result), p.final.outcome
	end
	return respondError(p.id, p.final.code, p.final.message), p.final.outcome
end

local function advanceControlRequest(p)
	if p.method == "run_steps" then
		if p.child == nil then
			local actionName = p.actions[p.index]
			p.child = {
				id = p.id,
				method = "step",
				phase = "step_wait_unpause_cooldown",
				playerID = p.playerID,
				directionName = actionName,
				direction = STEP_ACTIONS[actionName],
				beforeLevel = currentLevel.getNumber(),
				deadline = timer.getGlobalTime() + CONTROL_TIMEOUT_SECONDS,
			}
		end
		local child = p.child
		local stepResponse = advanceControlRequest(child)
		if stepResponse == nil then
			return nil
		end
		local okDecode, decoded = pcall(json.decode, stepResponse)
		if not okDecode or type(decoded) ~= "table" then
			return respondError(p.id, "internal_error", "could not decode reused step result during run_steps"), "internal_error"
		end
		local index = p.index
		local actionName = p.actions[index]
		local record = { index = index, action = actionName }
		if decoded.ok == true and type(decoded.result) == "table" then
			for key, value in pairs(decoded.result) do
				record[key] = value
			end
			p.results[#p.results + 1] = record
			if record.accepted == true and record.paused == true then
				p.acceptedCount = p.acceptedCount + 1
				log("stage=control method=run_steps id=" .. p.id .. " event=step_complete index=" .. tostring(index) .. " action=" .. tostring(actionName) .. " outcome=accepted")
				p.index = index + 1
				p.child = nil
				if p.index > #p.actions then
					local okFinal, finalState = pcall(readState)
					if not okFinal then
						return respondError(p.id, "internal_error", "could not read final state after run_steps: " .. oneLine(finalState, 300)), "internal_error"
					end
					return respondSuccess(p.id, {
						requested = #p.actions,
						attempted = #p.results,
						completed = p.acceptedCount,
						stopped = false,
						results = p.results,
						final_state = finalState,
					}), "completed"
				end
				return nil
			end
			p.child = nil
			log("stage=control method=run_steps id=" .. p.id .. " event=stopped index=" .. tostring(index) .. " action=" .. tostring(actionName) .. " outcome=" .. tostring(record.reason or "input_rejected"))
			local okFinal, finalState = pcall(readState)
			if not okFinal then
				return respondError(p.id, "internal_error", "could not read final state after run_steps: " .. oneLine(finalState, 300)), "internal_error"
			end
			return respondSuccess(p.id, {
				requested = #p.actions,
				attempted = #p.results,
				completed = p.acceptedCount,
				stopped = true,
				stopped_at = index,
				results = p.results,
				final_state = finalState,
			}), "stopped_rejected"
		end

		local errorCode = "internal_error"
		local errorMessage = "reused step response had no error"
		if type(decoded.error) == "table" then
			if type(decoded.error.code) == "string" then errorCode = decoded.error.code end
			if type(decoded.error.message) == "string" then errorMessage = decoded.error.message end
		end
		record.ok = false
		record.error = { code = errorCode, message = errorMessage }
		p.results[#p.results + 1] = record
		p.child = nil
		log("stage=control method=run_steps id=" .. p.id .. " event=stopped index=" .. tostring(index) .. " action=" .. tostring(actionName) .. " outcome=" .. tostring(errorCode))
		local okFinal, finalState = pcall(readState)
		if not okFinal then
			return respondError(p.id, "internal_error", "could not read final state after run_steps: " .. oneLine(finalState, 300)), "internal_error"
		end
		return respondSuccess(p.id, {
			requested = #p.actions,
			attempted = #p.results,
			completed = p.acceptedCount,
			stopped = true,
			stopped_at = index,
			results = p.results,
			final_state = finalState,
		}), "stopped_" .. tostring(errorCode)
	end

	local expired = timer.getGlobalTime() >= p.deadline

	if p.method == "pause" then
		if p.phase == "pause_wait_cooldown" then
			if gameState.isPaused() then
				return respondSuccess(p.id, { paused = true }), "paused"
			end
			if not gameState.isInGame() or gameState.isInLobby() then
				return respondError(p.id, "not_in_run", "run ended while pausing"), "not_in_run"
			end
			if expired then
				return respondError(p.id, "state_transition_timeout", "pause transition was not observed within the bridge timeout"), "state_transition_timeout"
			end
			if stateControl.isCooldownActive() then
				return nil
			end
			local okCall, sent = pcall(stateControl.pause, 0)
			if not okCall then
				return respondError(p.id, "internal_error", "StateControl.pause failed: " .. oneLine(sent, 300)), "internal_error"
			end
			if not sent then
				return respondError(p.id, "state_control_rejected", "StateControl.pause returned false"), "state_control_rejected"
			end
			p.phase = "pause_wait_paused"
			log("stage=control method=pause id=" .. p.id .. " event=pause_requested")
			return nil
		end
		if p.phase == "pause_wait_paused" then
			if gameState.isPaused() then
				return respondSuccess(p.id, { paused = true }), "paused"
			end
			if not gameState.isInGame() or gameState.isInLobby() then
				return respondError(p.id, "not_in_run", "run ended while pausing"), "not_in_run"
			end
			if expired then
				return respondError(p.id, "state_transition_timeout", "pause transition was not observed within the bridge timeout"), "state_transition_timeout"
			end
			return nil
		end
		return respondError(p.id, "internal_error", "unknown pause state machine phase"), "internal_error"
	end

	if p.method == "resume" then
		if p.phase == "resume_wait_cooldown" then
			if not gameState.isInGame() or gameState.isInLobby() then
				return respondError(p.id, "not_in_run", "run ended before resume"), "not_in_run"
			end
			if not gameState.isPaused() then
				if not gameInput.isBlocked() and not gameInput.isPlayerInputBlocked() then
					return respondSuccess(p.id, { paused = false }), "resumed"
				end
				if expired then
					return respondError(p.id, "state_transition_timeout", "unpaused state with blocked input was not observed in time"), "state_transition_timeout"
				end
				return nil
			end
			if expired then
				return respondError(p.id, "state_transition_timeout", "resume transition was not observed within the bridge timeout"), "state_transition_timeout"
			end
			if stateControl.isCooldownActive() then
				return nil
			end
			local okCall, sent = pcall(stateControl.unpause, 0)
			if not okCall then
				return respondError(p.id, "internal_error", "StateControl.unpause failed: " .. oneLine(sent, 300)), "internal_error"
			end
			if not sent then
				return respondError(p.id, "state_control_rejected", "StateControl.unpause returned false"), "state_control_rejected"
			end
			p.phase = "resume_wait_unpaused"
			log("stage=control method=resume id=" .. p.id .. " event=unpause_requested")
			return nil
		end
		if p.phase == "resume_wait_unpaused" then
			if not gameState.isInGame() or gameState.isInLobby() then
				return respondError(p.id, "not_in_run", "run ended while resuming"), "not_in_run"
			end
			if not gameState.isPaused() and not gameInput.isBlocked() and not gameInput.isPlayerInputBlocked() then
				return respondSuccess(p.id, { paused = false }), "resumed"
			end
			if expired then
				return respondError(p.id, "state_transition_timeout", "unpause was not observed with clear input gates within the bridge timeout"), "state_transition_timeout"
			end
			return nil
		end
		return respondError(p.id, "internal_error", "unknown resume state machine phase"), "internal_error"
	end

	if p.method == "step" or p.method == "bomb" then
		if p.phase == "step_wait_unpause_cooldown" then
			if not gameState.isInGame() or gameState.isInLobby() then
				return respondError(p.id, "not_in_run", "run ended before step"), "not_in_run"
			end
			if not gameState.isPaused() then
				return respondError(p.id, "not_paused", "run was not paused when step began"), "not_paused"
			end
			if expired then
				return respondError(p.id, "state_transition_timeout", "step could not start before the bridge timeout"), "state_transition_timeout"
			end
			if stateControl.isCooldownActive() then
				return nil
			end
			local okCall, sent = pcall(stateControl.unpause, 0)
			if not okCall then
				return respondError(p.id, "internal_error", "StateControl.unpause failed: " .. oneLine(sent, 300)), "internal_error"
			end
			if not sent then
				return respondError(p.id, "state_control_rejected", "StateControl.unpause returned false"), "state_control_rejected"
			end
			p.phase = "step_wait_unpaused"
			log("stage=control method=" .. p.method .. " id=" .. p.id .. " event=unpause_requested name=" .. p.directionName)
			return nil
		end

		if p.phase == "step_wait_unpaused" then
			if not gameState.isInGame() or gameState.isInLobby() then
				return respondError(p.id, "not_in_run", "run ended after unpause"), "not_in_run"
			end
			if gameState.isPaused() then
				if expired then
					return respondError(p.id, "state_transition_timeout", "unpause transition was not observed within the bridge timeout"), "state_transition_timeout"
				end
				return nil
			end
			if gameInput.isBlocked() or gameInput.isPlayerInputBlocked() then
				if expired then
					p.final = { ok = false, code = "state_transition_timeout", message = "input gates did not clear after unpause; repause requested", outcome = "state_transition_timeout" }
					p.phase = "step_wait_repause_cooldown"
				end
				return nil
			end
			-- Input.add only counts as an on-beat action inside a valid beat window. Just after an
			-- unpause, or just after a previous step, the beatmap may still be too early or in
			-- its missed-beat grace period. Wait using read-only getters, then submit exactly
			-- once. If the window does not arrive before the bridge deadline, repause.
			local okMap, playerBeatmap = pcall(beatmap.get, p.playerID)
			if not okMap or type(playerBeatmap) ~= "table"
				or type(playerBeatmap.isBeatTooEarly) ~= "function"
				or type(playerBeatmap.isRhythmEffectivelyIgnored) ~= "function" then
				p.final = { ok = false, code = "internal_error", message = "could not read the player beatmap input window", outcome = "internal_error" }
				p.phase = "step_wait_repause_cooldown"
				return nil
			end
			local okWindow, windowReady = pcall(function()
				if playerBeatmap.isRhythmEffectivelyIgnored() then
					return true
				end
				return not playerBeatmap.isBeatTooEarly()
			end)
			if not okWindow then
				p.final = { ok = false, code = "internal_error", message = "could not evaluate the player beatmap input window", outcome = "internal_error" }
				p.phase = "step_wait_repause_cooldown"
				return nil
			end
			if not windowReady then
				if expired then
					p.final = { ok = false, code = "state_transition_timeout", message = "no valid beat input window was observed before the bridge timeout; repause requested", outcome = "state_transition_timeout" }
					p.phase = "step_wait_repause_cooldown"
				end
				return nil
			end
			log("stage=control method=" .. p.method .. " id=" .. p.id .. " event=beat_window_ready name=" .. p.directionName)
			local okCall, accepted = pcall(gameInput.add, p.direction, p.playerID)
			if not okCall then
				p.final = { ok = false, code = "internal_error", message = "Input.add failed: " .. oneLine(accepted, 300), outcome = "internal_error" }
				p.phase = "step_wait_repause_cooldown"
				return nil
			end
			if not accepted then
				p.final = { ok = true, result = { accepted = false, reason = "input_rejected", paused = true }, outcome = "input_rejected" }
				p.phase = "step_wait_repause_cooldown"
				return nil
			end
			local scheduled = clientActionBuffer.getLatestTurnID(p.playerID)
			if type(scheduled) ~= "number" then
				p.final = { ok = false, code = "internal_error", message = "could not read the scheduled turn after accepted input", outcome = "internal_error" }
				p.phase = "step_wait_repause_cooldown"
				return nil
			end
			p.scheduledTurnID = scheduled
			p.phase = "step_wait_processed"
			log("stage=control method=" .. p.method .. " id=" .. p.id .. " event=input_accepted scheduled_turn=" .. tostring(scheduled))
			return nil
		end

		if p.phase == "step_wait_processed" then
			if not gameState.isInGame() or gameState.isInLobby() then
				return respondError(p.id, "not_in_run", "run ended while the step action was pending"), "not_in_run"
			end
			if turn.getCurrentTurnID() > p.scheduledTurnID or currentLevel.getNumber() ~= p.beforeLevel then
				p.final = { ok = true, result = { accepted = true, paused = true }, outcome = "accepted" }
				log("stage=control method=" .. p.method .. " id=" .. p.id .. " event=turn_observed turn=" .. tostring(turn.getCurrentTurnID()))
				p.phase = "step_wait_repause_cooldown"
				return nil
			end
			if expired then
				p.final = { ok = false, code = "state_transition_timeout", message = "action was accepted but its turn was not observed before the bridge timeout", outcome = "state_transition_timeout" }
				p.phase = "step_wait_repause_cooldown"
			end
			return nil
		end

		if p.phase == "step_wait_repause_cooldown" then
			if not gameState.isInGame() or gameState.isInLobby() then
				return respondError(p.id, "not_in_run", "run ended before repause"), "not_in_run"
			end
			if gameState.isPaused() then
				return controlFinalResponse(p)
			end
			if stateControl.isCooldownActive() then
				return nil
			end
			local okCall, sent = pcall(stateControl.pause, 0)
			if not okCall then
				return respondError(p.id, "internal_error", "StateControl.pause failed: " .. oneLine(sent, 300)), "internal_error"
			end
			if not sent then
				if expired then
					return respondError(p.id, "state_control_rejected", "StateControl.pause returned false during repause"), "state_control_rejected"
				end
				return nil
			end
			p.phase = "step_wait_repaused"
			log("stage=control method=" .. p.method .. " id=" .. p.id .. " event=repause_requested")
			return nil
		end

		if p.phase == "step_wait_repaused" then
			if gameState.isPaused() then
				return controlFinalResponse(p)
			end
			if not gameState.isInGame() or gameState.isInLobby() then
				return respondError(p.id, "not_in_run", "run ended before repause was confirmed"), "not_in_run"
			end
			if expired then
				return respondError(p.id, "state_transition_timeout", "repause was not observed within the bridge timeout"), "state_transition_timeout"
			end
			return nil
		end

		return respondError(p.id, "internal_error", "unknown step state machine phase"), "internal_error"
	end

	return respondError(p.id, "internal_error", "unknown control method"), "internal_error"
end

-- Returns: response JSON string, valid request id (or nil), safe method label, outcome label.
local function handleRequest(raw)
	local okDecode, req = pcall(json.decode, raw)
	if not okDecode then
		return respondError(nil, "invalid_json", req), nil, "-", "invalid_json"
	end
	if type(req) ~= "table" then
		return respondError(nil, "invalid_request", "request must be a JSON object"), nil, "-", "invalid_request"
	end

	local id = req.id
	if not validRequestId(id) then
		return respondError(nil, "invalid_request", "id must be a 1-128 character string of ASCII letters, digits, underscore or dash"), nil, "-", "invalid_request"
	end

	if state.lastId == id then
		return respondError(id, "duplicate_id", "request id was already handled; generate a fresh id"), id, "-", "duplicate_id"
	end

	if type(req.protocol_version) ~= "number" or req.protocol_version ~= PROTOCOL_VERSION then
		return respondError(id, "unsupported_protocol_version", "protocol_version must be integer 1"), id, "-", "unsupported_protocol_version"
	end

	if type(req.method) ~= "string" then
		return respondError(id, "invalid_request", "method must be a string"), id, "-", "invalid_request"
	end

	local methodLabel = oneLine(req.method, 64)
	if type(req.params) ~= "table" then
		return respondError(id, "invalid_params", "params must be a JSON object"), id, methodLabel, "invalid_params"
	end

	if req.method == "get_state" then
		if next(req.params) ~= nil then
			return respondError(id, "invalid_params", "get_state params must be an empty object"), id, "get_state", "invalid_params"
		end
		local okState, snapshot = pcall(readState)
		if not okState then
			return respondError(id, "internal_error", "get_state failed: " .. oneLine(snapshot, 300)), id, "get_state", "internal_error"
		end
		local okEncode, response = pcall(respondSuccess, id, snapshot)
		if not okEncode then
			return respondError(id, "internal_error", "could not encode get_state result: " .. oneLine(response, 300)), id, "get_state", "internal_error"
		end
		local outcome = snapshot.in_run and "ok_in_run" or "ok_not_in_run"
		return response, id, "get_state", outcome
	end

	if req.method == "get_view" then
		if next(req.params) ~= nil then
			return respondError(id, "invalid_params", "get_view params must be an empty object"), id, "get_view", "invalid_params"
		end
		local okView, snapshot = pcall(readView)
		if not okView then
			return respondError(id, "internal_error", "get_view failed: " .. oneLine(snapshot, 300)), id, "get_view", "internal_error"
		end
		local okEncodeView, viewResponse = pcall(respondSuccess, id, snapshot)
		if not okEncodeView then
			return respondError(id, "internal_error", "could not encode get_view result: " .. oneLine(viewResponse, 300)), id, "get_view", "internal_error"
		end
		return viewResponse, id, "get_view", (snapshot.in_run and "ok_in_run" or "ok_not_in_run")
	end

	if req.method == "get_inventory" then
		if next(req.params) ~= nil then
			return respondError(id, "invalid_params", "get_inventory params must be an empty object"), id, "get_inventory", "invalid_params"
		end
		local okInventory, inventory = pcall(readInventory)
		if not okInventory then
			return respondError(id, "internal_error", "get_inventory failed: " .. oneLine(inventory, 300)), id, "get_inventory", "internal_error"
		end
		local okEncodeInventory, inventoryResponse = pcall(respondSuccess, id, inventory)
		if not okEncodeInventory then
			return respondError(id, "internal_error", "could not encode get_inventory result: " .. oneLine(inventoryResponse, 300)), id, "get_inventory", "internal_error"
		end
		return inventoryResponse, id, "get_inventory", (inventory.in_run and "ok_in_run" or "ok_not_in_run")
	end

	if req.method == "get_settings" then
		if next(req.params) ~= nil then
			return respondError(id, "invalid_params", "get_settings params must be an empty object"), id, "get_settings", "invalid_params"
		end
		local okSettings, summary = pcall(readAllowlistedSettings)
		if not okSettings then
			return respondError(id, "internal_error", "get_settings failed: " .. oneLine(summary, 300)), id, "get_settings", "internal_error"
		end
		local okEncodeSettings, settingsResponse = pcall(respondSuccess, id, summary)
		if not okEncodeSettings then
			return respondError(id, "internal_error", "could not encode get_settings result: " .. oneLine(settingsResponse, 300)), id, "get_settings", "internal_error"
		end
		return settingsResponse, id, "get_settings", "ok"
	end

	if req.method == "set_setting" then
		for key in pairs(req.params) do
			if key ~= "name" and key ~= "value" then
				return respondError(id, "invalid_params", "set_setting params accepts only name and value"), id, "set_setting", "invalid_params"
			end
		end
		local name = req.params.name
		local rule = type(name) == "string" and SETTING_WRITE_RULES[name] or nil
		if rule == nil then
			return respondError(id, "invalid_params", "name must be exactly: music_volume, sound_volume, vsync"), id, "set_setting", "invalid_params"
		end
		local value = req.params.value
		local validValue, validateCode, validateMessage = validateSettingValue(name, rule, value)
		if not validValue then
			return respondError(id, validateCode or "invalid_params", validateMessage or "invalid setting value"), id, "set_setting", validateCode or "invalid_params"
		end
		local okWrite, writeResult, writeCode, writeMessage = pcall(writeAllowlistedSetting, name, value)
		if not okWrite then
			return respondError(id, "internal_error", "set_setting failed: " .. oneLine(writeResult, 300)), id, "set_setting", "internal_error"
		end
		if writeResult == nil then
			return respondError(id, writeCode or "internal_error", writeMessage or "set_setting failed"), id, "set_setting", writeCode or "internal_error"
		end
		local okEncodeWrite, writeResponse = pcall(respondSuccess, id, writeResult)
		if not okEncodeWrite then
			return respondError(id, "internal_error", "could not encode set_setting result: " .. oneLine(writeResponse, 300)), id, "set_setting", "internal_error"
		end
		return writeResponse, id, "set_setting", "updated"
	end

	if req.method == "act" then
		for key in pairs(req.params) do
			if key ~= "direction" then
				return respondError(id, "invalid_params", "act params accepts only direction"), id, "act", "invalid_params"
			end
		end
		local direction = req.params.direction
		if type(direction) ~= "string" or DIRECTIONS[direction] == nil then
			return respondError(id, "invalid_params", "direction must be exactly one of: up, down, left, right"), id, "act", "invalid_params"
		end
		local okAct, result, code, message = pcall(performAct, direction)
		if not okAct then
			return respondError(id, "internal_error", "act failed: " .. oneLine(result, 300)), id, "act", "internal_error"
		end
		if result == nil then
			return respondError(id, code or "internal_error", message or "act failed"), id, "act", code or "internal_error"
		end
		local okEncode, response = pcall(respondSuccess, id, result)
		if not okEncode then
			return respondError(id, "internal_error", "could not encode act result: " .. oneLine(response, 300)), id, "act", "internal_error"
		end
		local outcome = result.accepted and "accepted" or ("not_accepted_" .. tostring(result.reason))
		return response, id, "act", outcome
	end

	if req.method == "pause" then
		return beginPause(id, req.params)
	end
	if req.method == "resume" then
		return beginResume(id, req.params)
	end
	if req.method == "step" then
		return beginStep(id, req.params)
	end
	if req.method == "bomb" then
		return beginBomb(id, req.params)
	end
	if req.method == "run_steps" then
		return beginRunSteps(id, req.params)
	end

	return respondError(id, "unknown_method", "unknown method: " .. methodLabel), id, methodLabel, "unknown_method"
end

local function publishResponse(response, reqId, methodLabel, outcome)
	local okWrite, wrote = pcall(store.writeFile, RESPONSE_TMP, response, 0)
	if not okWrite or not wrote then
		log("stage=write result=fail target=response_tmp error=" .. oneLine(wrote, 200))
		return false
	end

	local okMove, moved = pcall(store.move, RESPONSE_TMP, RESPONSE_FILE)
	if not okMove or not moved then
		-- A leftover destination can make a rename fail on Windows. The host normally deletes old
		-- responses before sending, so this is only a recovery path, never the normal publish path.
		local okDelete, deleted = pcall(store.delete, RESPONSE_FILE, false)
		if okDelete and deleted then
			okMove, moved = pcall(store.move, RESPONSE_TMP, RESPONSE_FILE)
		end
	end
	if not okMove or not moved then
		log("stage=publish result=fail target=response error=" .. oneLine(moved, 200))
		return false
	end

	if reqId ~= nil then
		state.lastId = reqId
	end
	state.handled = state.handled + 1
	log("stage=request method=" .. methodLabel .. " id=" .. tostring(reqId or "-") .. " outcome=" .. outcome)
	return true
end

local function poll()
	if state.pending ~= nil then
		local p = state.pending
		local okAdvance, response, outcome = pcall(advanceControlRequest, p)
		if not okAdvance then
			response = respondError(p.id, "internal_error", "control state machine failed: " .. oneLine(response, 300))
			outcome = "internal_error"
		end
		if response == nil then
			return
		end
		if publishResponse(response, p.id, p.method, outcome) then
			state.pending = nil
		end
		return
	end

	local okFile, isFile = pcall(store.isFile, REQUEST_FILE)
	if not okFile then
		log("stage=read result=fail target=request_exists error=" .. oneLine(isFile, 200))
		return
	end
	if not isFile then
		state.lastRaw = nil
		return
	end

	local okRead, raw = pcall(store.readFile, REQUEST_FILE)
	if not okRead or type(raw) ~= "string" then
		log("stage=read result=fail target=request error=" .. oneLine(raw, 200))
		return
	end
	if state.lastRaw == raw then
		return
	end

	local okHandle, response, reqId, methodLabel, outcome = pcall(handleRequest, raw)
	if not okHandle then
		response = respondError(nil, "internal_error", "request dispatch failed: " .. oneLine(response, 300))
		reqId = nil
		methodLabel = "-"
		outcome = "internal_error"
		if state.pending ~= nil then
			state.pending = nil
		end
	end

	if response == nil then
		if state.pending ~= nil then
			state.lastRaw = raw
			if reqId ~= nil then
				state.lastId = reqId
			end
			log("stage=request_begin method=" .. tostring(methodLabel or "-") .. " id=" .. tostring(reqId or "-") .. " outcome=pending")
			return
		end
		response = respondError(nil, "internal_error", "request dispatch returned no response")
		reqId = nil
		methodLabel = "-"
		outcome = "internal_error"
	end

	if publishResponse(response, reqId, methodLabel, outcome) then
		state.lastRaw = raw
	end
end

local okRegister, registerError = pcall(function()
	event.tick.add("necromcpMailboxPoll", { order = "config", sequence = 1000 }, poll)
end)
if not okRegister then
	startupFail("register_tick", registerError)
	return
end

local okPath, realPath = pcall(store.getRealPath, "")
log("stage=startup result=ready protocol=1 prefix=NecroMCP path=" .. oneLine(okPath and realPath or "unknown", 300))
