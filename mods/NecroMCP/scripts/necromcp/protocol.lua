local M = {}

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

local function validRequestId(id)
	return type(id) == "string" and #id >= 1 and #id <= 128 and id:match("^[%w_%-]+$") ~= nil
end

local function new(ctx)
	local json = ctx.json
	local prefix = '{"protocol_version":' .. tostring(PROTOCOL_VERSION) .. ',"id":'

	local function encodeId(id)
		if id == nil then
			return "null"
		end
		-- Every non-nil id reaching a responder has already passed validRequestId;
		-- those characters need no JSON escaping. Keep json.encode as a safe fallback.
		if validRequestId(id) then
			return '"' .. id .. '"'
		end
		return json.encode(id)
	end

	local function respondSuccess(id, result)
		return prefix .. encodeId(id) .. ',"ok":true,"result":' .. json.encode(result) .. '}'
	end

	local function respondError(id, code, message)
		return prefix .. encodeId(id) .. ',"ok":false,"error":{"code":' .. json.encode(code)
			.. ',"message":' .. json.encode(oneLine(message, 400)) .. '}}'
	end

	return {
		PREFIX = PREFIX,
		PROTOCOL_VERSION = PROTOCOL_VERSION,
		REQUEST_FILE = REQUEST_FILE,
		RESPONSE_FILE = RESPONSE_FILE,
		RESPONSE_TMP = RESPONSE_TMP,
		log = log,
		oneLine = oneLine,
		startupFail = startupFail,
		validRequestId = validRequestId,
		respondSuccess = respondSuccess,
		respondError = respondError,
	}
end

M.PREFIX = PREFIX
M.PROTOCOL_VERSION = PROTOCOL_VERSION
M.REQUEST_FILE = REQUEST_FILE
M.RESPONSE_FILE = RESPONSE_FILE
M.RESPONSE_TMP = RESPONSE_TMP
M.log = log
M.oneLine = oneLine
M.startupFail = startupFail
M.validRequestId = validRequestId
M.new = new

return M
