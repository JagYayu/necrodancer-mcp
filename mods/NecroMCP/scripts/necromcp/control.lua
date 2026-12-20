local M = {}

function M.new(ctx, protocol, readers, actions, state)
	local gameState = ctx.gameState
	local singlePlayer = ctx.singlePlayer
	local playerList = ctx.playerList
	local player = ctx.player
	local ecs = ctx.ecs
	local gameInput = ctx.gameInput
	local stateControl = ctx.stateControl
	local clientActionBuffer = ctx.clientActionBuffer
	local currentLevel = ctx.currentLevel
	local turn = ctx.turn
	local timer = ctx.timer
	local beatmap = ctx.beatmap
	local action = ctx.action
	local json = ctx.json
	local STEP_ACTIONS = actions.STEP_ACTIONS
	local readState = readers.readState
	local respondSuccess = protocol.respondSuccess
	local respondError = protocol.respondError
	local oneLine = protocol.oneLine
	local log = protocol.log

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

	local function beatNow(playerID)
		local ok, bm = pcall(beatmap.get, playerID)
		if not ok or type(bm) ~= "table" or type(bm.getCurrentBeat) ~= "function" then return nil end
		local okC, value = pcall(bm.getCurrentBeat)
		if okC and type(value) == "number" then return value end
		return nil
	end
	local function beginStep(id, params)
		for key in pairs(params) do
			if key ~= "direction" and key ~= "action" and key ~= "action_id" then
				return respondError(id, "invalid_params", "step accepts exactly one of direction, action or action_id"), id, "step", "invalid_params"
			end
		end
		local present = 0
		if params.direction ~= nil then present = present + 1 end
		if params.action ~= nil then present = present + 1 end
		if params.action_id ~= nil then present = present + 1 end
		if present ~= 1 then
			return respondError(id, "invalid_params", "step requires exactly one of direction, action or action_id"), id, "step", "invalid_params"
		end
		local actionID, actionName
		if params.direction ~= nil then
			if type(params.direction) ~= "string" or STEP_ACTIONS[params.direction] == nil then
				return respondError(id, "invalid_params", "direction must be one of the direction/wait tokens"), id, "step", "invalid_params"
			end
			actionName = params.direction; actionID = STEP_ACTIONS[params.direction]
		elseif params.action ~= nil then
			if type(params.action) ~= "string" or actions.ACT_TOKENS[params.action] == nil then
				return respondError(id, "invalid_params", "action must be one of the named Action tokens (including diagonals, wait, bomb, item_1, item_2, spell_1, spell_2, throw)"), id, "step", "invalid_params"
			end
			actionName = params.action; actionID = actions.ACT_TOKENS[params.action]
		else
			if not actions.isValidActionID(params.action_id) then
				return respondError(id, "invalid_params", "action_id must be a registered Action.Direction or Action.Special value"), id, "step", "invalid_params"
			end
			actionID = params.action_id; actionName = actions.actionNameForID(actionID)
		end
		local playerID, code, message = controlRunContext()
		if not playerID then return respondError(id, code, message), id, "step", code end
		if not gameState.isPaused() then
			return respondError(id, "not_paused", "step requires the game to be paused; call nd_pause first"), id, "step", "not_paused"
		end
		local okBefore, beforeState = pcall(readState)
		if not okBefore then beforeState = nil end
		return setControlPending({
			id = id, method = "step", phase = "step_wait_unpause_cooldown", playerID = playerID,
			directionName = actionName, direction = actionID,
			beforeLevel = currentLevel.getNumber(), beforeState = beforeState, beatBefore = beatNow(playerID),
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
			return respondError(id, "not_paused", "bomb requires the game to be paused; call nd_pause first"), id, "bomb", "not_paused"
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
			return respondError(id, "not_paused", "run_steps requires the game to be paused; call nd_pause first"), id, "run_steps", "not_paused"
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

	local function controlFinalResponse(p, structured)
		if p.final == nil then
			if structured then
				return { ok = false, code = "internal_error", message = "control state machine had no final result" }, "internal_error"
			end
			return respondError(p.id, "internal_error", "control state machine had no final result"), "internal_error"
		end
		if structured then
			return p.final, p.final.outcome
		end
		if p.final.ok then
			return respondSuccess(p.id, p.final.result), p.final.outcome
		end
		return respondError(p.id, p.final.code, p.final.message), p.final.outcome
	end

	local function beatWindowReady(playerBeatmap)
		if playerBeatmap.isRhythmEffectivelyIgnored() then
			return true
		end
		return not playerBeatmap.isBeatTooEarly()
	end

	local function advanceControlRequest(p, structured)
		if p.method == "run_steps" then
			if p.child == nil then
				local actionName = p.actions[p.index]
				local okBefore, beforeState = pcall(readState)
				p.child = {
					id = p.id,
					method = "step",
					phase = "step_wait_unpause_cooldown",
					playerID = p.playerID,
					directionName = actionName,
					direction = STEP_ACTIONS[actionName],
					beforeLevel = currentLevel.getNumber(),
					beforeState = okBefore and beforeState or nil,
					beatBefore = beatNow(p.playerID),
					deadline = timer.getGlobalTime() + CONTROL_TIMEOUT_SECONDS,
				}
			end
			local child = p.child
			local stepResponse = advanceControlRequest(child, true)
			if stepResponse == nil then
				return nil
			end
			local decoded
			if type(stepResponse) == "table" then
				if stepResponse.ok == true and type(stepResponse.result) == "table" then
					decoded = stepResponse
				else
					local code = "internal_error"
					local message = "reused step response had no error"
					if type(stepResponse.code) == "string" then code = stepResponse.code end
					if type(stepResponse.message) == "string" then message = stepResponse.message end
					decoded = { ok = false, error = { code = code, message = message } }
				end
			else
				local okDecode, decodedResponse = pcall(json.decode, stepResponse)
				if not okDecode or type(decodedResponse) ~= "table" then
					return respondError(p.id, "internal_error", "could not decode reused step result during run_steps"), "internal_error"
				end
				decoded = decodedResponse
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
				local okWindow, windowReady = pcall(beatWindowReady, playerBeatmap)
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
					local okAfter, afterState = pcall(readState)
					local outcome = { action = p.directionName, action_id = p.direction, accepted = true, scheduled_turn_id = p.scheduledTurnID, observed_turn_id = turn.getCurrentTurnID(), before_state = p.beforeState, after_state = okAfter and afterState or nil, beat_before = p.beatBefore, beat_after = beatNow(p.playerID) }
					if p.beforeState ~= nil and okAfter then
						outcome.delta = { x = afterState.x - p.beforeState.x, y = afterState.y - p.beforeState.y, hp = afterState.hp - p.beforeState.hp, max_hp = afterState.max_hp - p.beforeState.max_hp }
						outcome.position_changed = afterState.x ~= p.beforeState.x or afterState.y ~= p.beforeState.y or afterState.level_number ~= p.beforeState.level_number
						outcome.hp_changed = afterState.hp ~= p.beforeState.hp
					end
					p.final = { ok = true, result = { accepted = true, paused = true, outcome = outcome }, outcome = "accepted" }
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
					return controlFinalResponse(p, structured)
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
					return controlFinalResponse(p, structured)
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

	return {
		advanceControlRequest = advanceControlRequest,
		beginPause = beginPause,
		beginResume = beginResume,
		beginStep = beginStep,
		beginBomb = beginBomb,
		beginRunSteps = beginRunSteps,
		controlFinalResponse = controlFinalResponse,
	}
end

return M
