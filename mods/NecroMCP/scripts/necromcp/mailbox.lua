local M = {}

function M.new(ctx, protocol, control, requests, state)
	local store = ctx.store
	local REQUEST_FILE = protocol.REQUEST_FILE
	local RESPONSE_FILE = protocol.RESPONSE_FILE
	local RESPONSE_TMP = protocol.RESPONSE_TMP
	local log = protocol.log
	local oneLine = protocol.oneLine
	local respondError = protocol.respondError
	local advanceControlRequest = control.advanceControlRequest
	local handleRequest = requests.handleRequest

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

		local okHandle, response, reqId, methodLabel, outcome = pcall(handleRequest, state, raw)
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

	return {
		poll = poll,
		publishResponse = publishResponse,
	}
end

return M
