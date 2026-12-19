local M = {}

function M.new(ctx, protocol, readers, settings, actions, control, extraHandlers)
	local json = ctx.json
	local PROTOCOL_VERSION = protocol.PROTOCOL_VERSION
	local oneLine = protocol.oneLine
	local validRequestId = protocol.validRequestId
	local respondSuccess = protocol.respondSuccess
	local respondError = protocol.respondError
	local readState = readers.readState
	local readView = readers.readView
	local readInventory = readers.readInventory
	local readAllowlistedSettings = settings.readAllowlistedSettings
	local validateSettingValue = settings.validateSettingValue
	local writeAllowlistedSetting = settings.writeAllowlistedSetting
	local SETTING_WRITE_RULES = settings.SETTING_WRITE_RULES
	local DIRECTIONS = actions.DIRECTIONS
	local ACT_TOKENS = actions.ACT_TOKENS
	local performAct = actions.performAct
	local beginPause = control.beginPause
	local beginResume = control.beginResume
	local beginStep = control.beginStep
	local beginBomb = control.beginBomb
	local beginRunSteps = control.beginRunSteps

	-- Returns: response JSON string, valid request id (or nil), safe method label, outcome label.
	local function handleRequest(state, raw)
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
			for key in pairs(req.params) do
				if key ~= "radius" then
					return respondError(id, "invalid_params", "get_view params accepts only optional radius"), id, "get_view", "invalid_params"
				end
			end
			local radius = req.params.radius
			if radius == nil then
				radius = 4
			elseif type(radius) ~= "number" or radius ~= math.floor(radius) or radius < 1 or radius > 8 then
				return respondError(id, "invalid_params", "radius must be an integer from 1 to 8"), id, "get_view", "invalid_params"
			end
			local okView, snapshot = pcall(readView, radius)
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
			local p = req.params
			for key in pairs(p) do
				if key ~= "direction" and key ~= "action_id" then
					return respondError(id, "invalid_params", "act params accepts only direction or action_id"), id, "act", "invalid_params"
				end
			end
			local actionName, actionID = p.direction, p.action_id
			if (actionName == nil) == (actionID == nil) then
				return respondError(id, "invalid_params", "act requires exactly one of direction (named token) or action_id (integer)"), id, "act", "invalid_params"
			end
			if actionName ~= nil then
				if type(actionName) ~= "string" or ACT_TOKENS[actionName] == nil then
					return respondError(id, "invalid_params", "direction must be exactly one of: up, down, left, right, wait, bomb, item_1, item_2, spell_1, spell_2, throw"), id, "act", "invalid_params"
				end
			elseif type(actionID) ~= "number" or actionID ~= math.floor(actionID) then
				return respondError(id, "invalid_params", "action_id must be an integer from nd_list_custom_actions"), id, "act", "invalid_params"
			end
			local okAct, result, code, message = pcall(performAct, actionName, actionID)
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
		if req.method == "run_steps" then
			return beginRunSteps(id, req.params)
		end

		-- Optional v0.3+ handler map. Core methods above always win, and all
		-- envelope validation has already run before this lookup. Each handler is
		-- handler(id, params, state) -> result table, or nil, code, message.
		local extraHandler = extraHandlers and extraHandlers[req.method]
		if extraHandler ~= nil then
			if type(extraHandler) ~= "function" then
				return respondError(id, "internal_error", "request handler is not callable: " .. methodLabel), id, methodLabel, "internal_error"
			end
			local okHandler, result, code, message = pcall(extraHandler, id, req.params, state)
			if not okHandler then
				return respondError(id, "internal_error", methodLabel .. " failed: " .. oneLine(result, 300)), id, methodLabel, "internal_error"
			end
			if result == nil then
				if type(code) ~= "string" or code == "" then code = "internal_error" end
				if message == nil then message = methodLabel .. " failed" end
				local okError, response = pcall(respondError, id, code, message)
				if not okError then
					return respondError(id, "internal_error", "could not encode " .. methodLabel .. " error: " .. oneLine(response, 300)), id, methodLabel, "internal_error"
				end
				return response, id, methodLabel, code
			end
			if type(result) ~= "table" then
				return respondError(id, "internal_error", methodLabel .. " returned a non-table result"), id, methodLabel, "internal_error"
			end
			local okEncode, response = pcall(respondSuccess, id, result)
			if not okEncode then
				return respondError(id, "internal_error", "could not encode " .. methodLabel .. " result: " .. oneLine(response, 300)), id, methodLabel, "internal_error"
			end
			return response, id, methodLabel, "ok"
		end

		return respondError(id, "unknown_method", "unknown method: " .. methodLabel), id, methodLabel, "unknown_method"
	end

	return { handleRequest = handleRequest }
end

return M
