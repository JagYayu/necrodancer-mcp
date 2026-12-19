local M = {}

function M.new(ctx)
	local gameState = ctx.gameState
	local playerList = ctx.playerList
	local player = ctx.player
	local currentLevel = ctx.currentLevel
	local turn = ctx.turn
	local ecs = ctx.ecs
	local tile = ctx.tile
	local vision = ctx.vision
	local collision = ctx.collision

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


	local VIEW_RADIUS = 4 -- default radius; an explicit 1..8 radius may be supplied by get_view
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
	local function readView(radius)
		if radius == nil then radius = VIEW_RADIUS end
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
				if eid ~= snapshot.entity_id and math.abs(dx) <= radius and math.abs(dy) <= radius then
					local shown = vision.isVisible(ex, ey)
					local vis = entity.visibility
					if shown and not (type(vis) == "table" and vis.visible == false) then
						local rec = { id = eid, name = "unknown", x = ex, y = ey }
						if type(entity.name) == "string" then
							rec.name = entity.name
						end
						if type(entity.item) == "table" and entity.item.dropped == true then
							rec.kind = "item"
							local itemsAtEx = itemAt[ex]
							if itemsAtEx == nil then
								itemsAtEx = {}
								itemAt[ex] = itemsAtEx
							end
							itemsAtEx[ey] = true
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
		local entityCount = math.min(#nearbyAll, MAX_NEARBY_ENTITIES)
		for i = 1, entityCount do
			local s = nearbyAll[i]
			s._distance2 = nil
			entities[i] = s
		end

		local tiles = {}
		for gy = py - radius, py + radius do
			for gx = px - radius, px + radius do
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
						local itemsAtGx = itemAt[gx]
						if itemsAtGx ~= nil and itemsAtGx[gy] then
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

		snapshot.view = {
			orientation = "+x right, +y down; up is y-1",
			radius = radius,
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
		return snapshot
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

	return {
		readState = readState,
		isFiniteNumber = isFiniteNumber,
		readView = readView,
		readInventory = readInventory,
	}
end

return M
