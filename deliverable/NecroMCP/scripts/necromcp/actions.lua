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

	return {
		DIRECTIONS = DIRECTIONS,
		STEP_ACTIONS = STEP_ACTIONS,
		performAct = performAct,
	}
end

return M
