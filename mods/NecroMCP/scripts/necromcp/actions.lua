local M = {}

function M.new(ctx, protocol)
	local gameState = ctx.gameState
	local singlePlayer = ctx.singlePlayer
	local playerList = ctx.playerList
	local player = ctx.player
	local ecs = ctx.ecs
	local gameInput = ctx.gameInput
	local action = ctx.action
	local oneLine = protocol.oneLine

	local DIRECTIONS = {
		up = action.Direction.UP,
		down = action.Direction.DOWN,
		left = action.Direction.LEFT,
		right = action.Direction.RIGHT,
		up_right = action.Direction.UP_RIGHT,
		up_left = action.Direction.UP_LEFT,
		down_left = action.Direction.DOWN_LEFT,
		down_right = action.Direction.DOWN_RIGHT,
	}

	local STEP_ACTIONS = {
		up = DIRECTIONS.up,
		down = DIRECTIONS.down,
		left = DIRECTIONS.left,
		right = DIRECTIONS.right,
		up_right = DIRECTIONS.up_right,
		up_left = DIRECTIONS.up_left,
		down_left = DIRECTIONS.down_left,
		down_right = DIRECTIONS.down_right,
		wait = action.Special.IDLE,
	}

	local SPECIAL_ACTIONS = {
		wait = action.Special.IDLE,
		bomb = action.Special.BOMB,
		item_1 = action.Special.ITEM_1,
		item_2 = action.Special.ITEM_2,
		spell_1 = action.Special.SPELL_1,
		spell_2 = action.Special.SPELL_2,
		throw = action.Special.THROW,
	}

	local ACT_TOKENS = {
		up = DIRECTIONS.up, down = DIRECTIONS.down, left = DIRECTIONS.left, right = DIRECTIONS.right,
		up_right = DIRECTIONS.up_right, up_left = DIRECTIONS.up_left, down_left = DIRECTIONS.down_left, down_right = DIRECTIONS.down_right,
		wait = SPECIAL_ACTIONS.wait, bomb = SPECIAL_ACTIONS.bomb, item_1 = SPECIAL_ACTIONS.item_1,
		item_2 = SPECIAL_ACTIONS.item_2, spell_1 = SPECIAL_ACTIONS.spell_1, spell_2 = SPECIAL_ACTIONS.spell_2,
		throw = SPECIAL_ACTIONS.throw,
	}

	local function isValidActionID(actionID)
		if type(actionID) ~= "number" or actionID ~= math.floor(actionID) then return false end
		local lists = { action.Direction.valueList or {}, action.Special.valueList or {} }
		for li = 1, #lists do for i = 1, #lists[li] do if lists[li][i] == actionID then return true end end end
		return false
	end
	local function actionNameForID(actionID)
		for name, id in pairs(ACT_TOKENS) do if id == actionID then return name end end
		return tostring(actionID)
	end
	local function performAct(actionName, explicitActionID)
		local actionID
		if actionName ~= nil then
			actionID = ACT_TOKENS[actionName]
			if actionID == nil then
				return nil, "invalid_params", "action must be exactly one of: up, down, left, right, up_right, up_left, down_left, down_right, wait, bomb, item_1, item_2, spell_1, spell_2, throw"
			end
		else
			actionID = explicitActionID
			if not isValidActionID(actionID) then
				return nil, "invalid_params", "action_id must be a registered Action.Direction or Action.Special value from nd_list_custom_actions"
			end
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

		local okCall, accepted = pcall(gameInput.add, actionID, playerID)
		if not okCall then
			return nil, "internal_error", "Input.add failed: " .. oneLine(accepted, 300)
		end
		if accepted then
			return { accepted = true }
		end
		return { accepted = false, reason = "input_rejected" }
	end

	return {
		DIRECTIONS = DIRECTIONS,
		STEP_ACTIONS = STEP_ACTIONS,
		ACT_TOKENS = ACT_TOKENS,
		isValidActionID = isValidActionID,
		actionNameForID = actionNameForID,
		performAct = performAct,
	}
end

return M
