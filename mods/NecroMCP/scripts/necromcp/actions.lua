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
	}

	local STEP_ACTIONS = {
		up = DIRECTIONS.up,
		down = DIRECTIONS.down,
		left = DIRECTIONS.left,
		right = DIRECTIONS.right,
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
		wait = SPECIAL_ACTIONS.wait, bomb = SPECIAL_ACTIONS.bomb, item_1 = SPECIAL_ACTIONS.item_1,
		item_2 = SPECIAL_ACTIONS.item_2, spell_1 = SPECIAL_ACTIONS.spell_1, spell_2 = SPECIAL_ACTIONS.spell_2,
		throw = SPECIAL_ACTIONS.throw,
	}

	local function performAct(actionName, explicitActionID)
		local actionID
		if actionName ~= nil then
			actionID = ACT_TOKENS[actionName]
			if actionID == nil then
				return nil, "invalid_params", "action must be exactly one of: up, down, left, right, wait, bomb, item_1, item_2, spell_1, spell_2, throw"
			end
		else
			actionID = explicitActionID
			if type(actionID) ~= "number" or actionID ~= math.floor(actionID) then
				return nil, "invalid_params", "action_id must be an integer from nd_list_custom_actions"
			end
			local registered = action.Special.valueList or {}
			local found = false
			for i = 1, #registered do
				if registered[i] == actionID then found = true; break end
			end
			if not found then
				return nil, "invalid_params", "action_id is not a registered Action.Special value"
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
		performAct = performAct,
	}
end

return M
