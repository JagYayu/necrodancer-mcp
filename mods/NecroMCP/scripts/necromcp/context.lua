local M = {}

function M.load()
	local okStorage, Storage = pcall(require, "system.file.Storage")
	if not okStorage then
		return nil, "require_storage", Storage
	end
	if type(Storage) ~= "table" or type(Storage.Location) ~= "table" then
		return nil, "storage_contract", "Storage module or Location table missing"
	end
	local location = Storage.Location.USER_DATA_TRANSIENT
	if type(location) ~= "number" then
		return nil, "storage_contract", "Storage.Location.USER_DATA_TRANSIENT missing"
	end

	local okNew, store = pcall(Storage.new, "NecroMCP", location, false)
	if not okNew then
		return nil, "storage_new", store
	end
	if type(store) ~= "table" then
		return nil, "storage_new", "Storage.new returned " .. type(store)
	end

	local okJson, json = pcall(require, "system.utils.serial.JSON")
	if not okJson then
		return nil, "require_json", json
	end
	if type(json) ~= "table" or type(json.decode) ~= "function" or type(json.encode) ~= "function" then
		return nil, "json_contract", "JSON module missing decode/encode"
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
		return nil, "require_necro", modules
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
		return nil, "input_contract", "required Input or Action.Direction member missing"
	end

	if type(gameState.isPaused) ~= "function"
		or type(stateControl.pause) ~= "function" or type(stateControl.unpause) ~= "function"
		or type(stateControl.isCooldownActive) ~= "function"
		or type(stateControl.isPauseAllowed) ~= "function"
		or type(clientActionBuffer.getLatestTurnID) ~= "function"
		or type(timer.getGlobalTime) ~= "function"
		or type(beatmap) ~= "table" or type(beatmap.get) ~= "function" then
		return nil, "control_contract", "required StateControl, ClientActionBuffer, timer or beatmap member missing"
	end

	if type(action.Special) ~= "table" or type(action.Special.IDLE) ~= "number" or type(action.Special.BOMB) ~= "number" then
		return nil, "view_contract", "Action.Special.IDLE missing"
	end
	if type(tile) ~= "table" or type(tile.getInfo) ~= "function" or type(tile.isInBounds) ~= "function" then
		return nil, "view_contract", "required Tile accessor missing"
	end
	if type(vision) ~= "table" or type(vision.isVisible) ~= "function" or type(vision.isVisuallyRevealed) ~= "function" then
		return nil, "view_contract", "required Vision accessor missing"
	end
	if type(collision) ~= "table" or type(collision.Type) ~= "table" or type(collision.Type.check) ~= "function" or collision.Type.HAZARD == nil then
		return nil, "view_contract", "required Collision.Type.CHECK/HAZARD missing"
	end
	if type(settingsStorage) ~= "table" or type(settingsStorage.get) ~= "function" or type(settingsStorage.set) ~= "function"
		or type(settingsStorage.saveToFile) ~= "function" or type(settingsStorage.isValid) ~= "function"
		or type(settingsStorage.getType) ~= "function" or type(settingsStorage.getScope) ~= "function"
		or type(settingsStorage.getChoice) ~= "function" or type(settingsStorage.getChoiceCount) ~= "function" then
		return nil, "settings_contract", "required SettingsStorage function missing"
	end
	if type(settings) ~= "table" or type(settings.Layer) ~= "table" or settings.Layer.LOCAL == nil
		or type(settings.Type) ~= "table" or settings.Type.NUMBER == nil or settings.Type.CHOICE == nil
		or type(settings.Scope) ~= "table" or settings.Scope.USER == nil then
		return nil, "settings_contract", "required Settings enum missing"
	end

	return {
		gameState = gameState,
		playerList = playerList,
		player = player,
		currentLevel = currentLevel,
		turn = turn,
		ecs = ecs,
		singlePlayer = singlePlayer,
		gameInput = gameInput,
		action = action,
		stateControl = stateControl,
		clientActionBuffer = clientActionBuffer,
		timer = timer,
		beatmap = beatmap,
		settingsStorage = settingsStorage,
		settings = settings,
		tile = tile,
		vision = vision,
		collision = collision,
		store = store,
		json = json,
	}
end

return M
