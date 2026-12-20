-- NecroMCP mailbox bridge, protocol v1.
-- Read-only snapshots, bounded settings/act and pause-safe control through documented APIs.

local protocolModule = require("NecroMCP.necromcp.protocol")
local contextModule = require("NecroMCP.necromcp.context")
local ctx, where, err = contextModule.load()
if ctx == nil then
	protocolModule.startupFail(where, err)
	return
end
local protocol = protocolModule.new(ctx)

local readers = require("NecroMCP.necromcp.readers").new(ctx)
local v03 = require("NecroMCP.necromcp.v03_readers").new(ctx)
local v04 = require("NecroMCP.necromcp.v04_readers").new(ctx)
local v05 = require("NecroMCP.necromcp.v05_debug").new(ctx, protocol)
local diagnosticHandlers = {}
for name, handler in pairs(v03.handlers) do diagnosticHandlers[name] = handler end
for name, handler in pairs(v04.handlers) do diagnosticHandlers[name] = handler end
for name, handler in pairs(v05.handlers) do diagnosticHandlers[name] = handler end
local v06schema = require("NecroMCP.necromcp.v06_schema").new(ctx)
local v06world = require("NecroMCP.necromcp.v06_world").new(ctx, readers)
local v06menu = require("NecroMCP.necromcp.v06_menu").new(ctx)
local v06script = require("NecroMCP.necromcp.v06_script").new(ctx)
local function addV06(handlers)
	for name, handler in pairs(handlers) do
		diagnosticHandlers[name] = function(id, params)
			local result, code, message = handler(params or {})
			if result ~= nil then return result end
			return nil, code or "internal_error", message or "handler returned no result"
		end
	end
end
addV06(v06schema.handlers)
addV06(v06world.handlers)
addV06(v06menu.handlers)
addV06(v06script.handlers)
local v07scenario = require("NecroMCP.necromcp.v07_scenario").new(ctx, readers, v05.run)
local v07reload = require("NecroMCP.necromcp.v07_reload").new(ctx, readers)
local v07trace = require("NecroMCP.necromcp.v07_trace").new(ctx, readers)
local v07handlerSets = { v07scenario.handlers, v07reload.handlers, v07trace.handlers }
for i = 1, #v07handlerSets do
	for name, handler in pairs(v07handlerSets[i]) do diagnosticHandlers[name] = handler end
end
addV06(require("NecroMCP.necromcp.v08_animation").new(ctx, readers).handlers)

local v09live = require("NecroMCP.necromcp.v09_live").new(ctx, readers)
addV06(v09live.handlers)
local settings = require("NecroMCP.necromcp.settings").new(ctx, protocol, readers)
local actions = require("NecroMCP.necromcp.actions").new(ctx, protocol)
local state = {
	lastRaw = nil,
	lastId = nil,
	handled = 0,
	pending = nil,
}
local control = require("NecroMCP.necromcp.control").new(ctx, protocol, readers, actions, state)
local requests = require("NecroMCP.necromcp.requests").new(ctx, protocol, readers, settings, actions, control, diagnosticHandlers)
local mailbox = require("NecroMCP.necromcp.mailbox").new(ctx, protocol, control, requests, state)

local okRegister, registerError = pcall(function()
	event.tick.add("necromcpMailboxPoll", { order = "config", sequence = 1000 }, mailbox.poll)
end)
if not okRegister then
	protocol.startupFail("register_tick", registerError)
	return
end

local okPath, realPath = pcall(ctx.store.getRealPath, "")
protocol.log("stage=startup result=ready protocol=1 prefix=NecroMCP path=" .. protocol.oneLine(okPath and realPath or "unknown", 300))
