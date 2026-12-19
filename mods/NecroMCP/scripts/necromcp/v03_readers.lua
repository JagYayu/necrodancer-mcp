-- NecroMCP v0.3 read-mostly API-family readers.
-- Inert factory module: all event registration stays in main.lua.
-- All returned tables are plain whitelisted DTOs. Optional modules are loaded lazily via pcall.

local M = {}

function M.new(ctx)
	local gameState = ctx.gameState
	local playerList = ctx.playerList
	local player = ctx.player
	local currentLevel = ctx.currentLevel
	local ecs = ctx.ecs
	local singlePlayer = ctx.singlePlayer

	local moduleCache = {}
	local function module(name)
		local cached = moduleCache[name]
		if cached ~= nil then
			if cached == false then return nil end
			return cached
		end
		local ok, result = pcall(require, name)
		if ok and type(result) == "table" then
			moduleCache[name] = result
			return result
		end
		moduleCache[name] = false
		return nil
	end
	local function unavailable(message)
		return nil, "api_unavailable", message
	end
	local function invalid(message)
		return nil, "invalid_params", message
	end

	local function isFinite(value)
		return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
	end
	local function isInt(value)
		return isFinite(value) and math.floor(value) == value
	end
	local function asBool(value)
		return value == true
	end
	local function clip(text, limit)
		if type(text) ~= "string" then return nil end
		if #text <= limit then return text end
		local cut = text:sub(1, limit)
		local i = #cut
		while i > 0 do
			local byte = cut:byte(i)
			if byte < 0x80 then break end
			if byte >= 0xC0 then
				local need = 2
				if byte >= 0xF0 then need = 4 elseif byte >= 0xE0 then need = 3 end
				if #cut - i + 1 < need then cut = cut:sub(1, i - 1) end
				break
			end
			i = i - 1
		end
		return cut
	end
	local function baseName(path)
		if type(path) ~= "string" then return nil end
		return path:match("([^/\\]+)$") or path
	end
	local function putScalar(out, key, value, limit)
		if type(value) == "string" then
			out[key] = clip(value, limit or 200)
		elseif type(value) == "number" and isFinite(value) then
			out[key] = value
		elseif type(value) == "boolean" then
			out[key] = value
		end
	end
	local function putNumber(out, key, value)
		if isFinite(value) then out[key] = value end
	end
	local function readBool(mod, name)
		if mod == nil or type(mod[name]) ~= "function" then return nil end
		local ok, value = pcall(mod[name])
		if ok then return value == true end
		return nil
	end
	local function readValue(mod, name)
		if mod == nil or type(mod[name]) ~= "function" then return nil end
		local ok, value = pcall(mod[name])
		if ok then return value end
		return nil
	end
	local function inRun()
		return gameState.isInGame() == true and gameState.isInLobby() ~= true
	end
	local function rejectArgs(params)
		for key in pairs(params) do
			if type(key) ~= "string" then return true end
		end
		return next(params) ~= nil
	end
	local function optionalInt(params, key, default, minimum, maximum)
		local value = params[key]
		if value == nil then return default end
		if not isInt(value) or value < minimum or value > maximum then return nil end
		return value
	end

	-- audio -----------------------------------------------------------------
	local function getMusic(params)
		if rejectArgs(params) then return invalid("get_music takes no arguments") end
		local music = module("necro.audio.Music")
		if music == nil then return unavailable("necro.audio.Music is not available") end
		local inRunNow = inRun()
		local okActive, active = pcall(music.isActive)
		if not okActive then return nil, "internal_error", "music.isActive failed: " .. clip(tostring(active), 200) end
		if active ~= true then return { in_run = inRunNow, active = false } end

		local out = { in_run = inRunNow, active = true }
		local okPaused, paused = pcall(music.isPaused)
		if okPaused then out.paused = paused == true end

		local okParams, paramsTable = pcall(music.getParameters)
		if okParams and type(paramsTable) == "table" then
			local track = {}
			local keys = {}
			for key, value in pairs(paramsTable) do
				if type(key) == "string" and #key <= 40 and (#key <= 40) then
					if type(value) == "string" or type(value) == "number" or type(value) == "boolean" then
						keys[#keys + 1] = key
					end
				end
			end
			table.sort(keys)
			local n = 0
			for _, key in ipairs(keys) do
				if n >= 24 then break end
				local value = paramsTable[key]
				if type(value) == "string" then
					track[key] = clip(value, 200)
				elseif type(value) == "number" and isFinite(value) then
					track[key] = value
				elseif type(value) == "boolean" then
					track[key] = value
				end
				n = n + 1
			end
			out.track = track
		end

		local okCount, count = pcall(music.getLayerCount)
		if okCount and isFinite(count) then
			out.layer_count = count
			local maxLayers = math.min(count, 32)
			local layers = {}
			local soundtrack = module("necro.game.data.Soundtrack")
			for i = 1, maxLayers do
				local layer = { index = i }
				local okType, mask = pcall(music.getLayerType, i)
				if okType and isFinite(mask) then
					layer.type_mask = mask
					if soundtrack and soundtrack.LayerType and type(soundtrack.LayerType.inspect) == "function" then
						local okInspect, names = pcall(soundtrack.LayerType.inspect, mask)
						if okInspect and names ~= nil then layer.type_names = clip(tostring(names), 200) end
					end
				end
				local okVol, volume = pcall(music.getLayerVolume, i)
				if okVol and isFinite(volume) then layer.volume = volume end
				local okOff, offset = pcall(music.getLayerTimeOffset, i)
				if okOff and isFinite(offset) then layer.time_offset = offset end
				local okData, data = pcall(music.getLayerData, i)
				if okData and type(data) == "table" and type(data.file) == "string" then
					layer.file = clip(baseName(data.file) or data.file, 200)
				end
				layers[i] = layer
			end
			out.layers = layers
			out.layers_truncated = count > 32
		end

		local function addNum(key, method)
			local ok, value = pcall(method)
			if ok and isFinite(value) then out[key] = value end
		end
		addNum("music_time_s", music.getMusicTime)
		addNum("raw_time_s", music.getRawTime)
		addNum("length_s", music.getMusicLength)
		addNum("loop_start_s", music.getMusicLoopStart)
		addNum("volume", music.getMusicVolume)
		addNum("effective_pitch", music.getEffectivePitch)
		addNum("clock_drift", music.getClockDrift)
		local okLoop, looping = pcall(music.isMusicLooping); if okLoop then out.looping = looping == true end
		local okEnd, songEnd = pcall(music.isSongEndReached); if okEnd then out.song_end_reached = songEnd == true end
		local okIn, fadingIn = pcall(music.isFadingIn); if okIn then out.fading_in = fadingIn == true end
		local okOut, fadingOut = pcall(music.isFadingOut); if okOut then out.fading_out = fadingOut == true end
		local okSkip, ignoreSkip = pcall(music.ignoreSkip); if okSkip then out.ignore_skip = ignoreSkip == true end
		return out
	end

	local function getBeat(params)
		if rejectArgs(params) then return invalid("get_beat takes no arguments") end
		if not inRun() then return { in_run = false } end
		local playerID = playerList.getLocalPlayerID()
		if not isFinite(playerID) then return { in_run = false } end
		local beatmap = module("necro.audio.Beatmap")
		if beatmap == nil then return unavailable("necro.audio.Beatmap is not available") end
		local okGet, bm = pcall(beatmap.get, playerID)
		if not okGet or type(bm) ~= "table" then
			return nil, "internal_error", "beatmap.get failed: " .. clip(tostring(bm), 200)
		end
		local required = {
			"getCurrentBeat", "getMusicBeat", "getMusicBeatFraction", "getNextBeatTime",
			"getEarlyThreshold", "getLateThreshold", "getCalibratedMusicTime", "getVisualMusicTime",
			"getBeatCount", "isLooping", "isEndReached", "isBeatTooEarly", "isBeatTooLate",
			"isBeatOverdue", "isRhythmIgnored", "isRhythmAutoPlaying", "isRhythmSuspended",
			"isRhythmEffectivelyIgnored", "isLockoutActive", "isWithinGracePeriod", "getSubdivision",
			"getSkipEveryNth", "getAutoLatency",
		}
		for _, name in ipairs(required) do
			if type(bm[name]) ~= "function" then
				return nil, "internal_error", "beatmap getter missing: " .. name
			end
		end
		local out = { in_run = true, player_id = playerID }
		local function num(key, name)
			local ok, value = pcall(bm[name], bm)
			if ok and isFinite(value) then out[key] = value end
		end
		local function bool(key, name)
			local ok, value = pcall(bm[name], bm)
			if ok then out[key] = value == true end
		end
		num("current_beat", "getCurrentBeat")
		num("music_beat", "getMusicBeat")
		num("music_beat_fraction", "getMusicBeatFraction")
		num("next_beat_time", "getNextBeatTime")
		num("early_threshold", "getEarlyThreshold")
		num("late_threshold", "getLateThreshold")
		num("calibrated_music_time", "getCalibratedMusicTime")
		num("visual_music_time", "getVisualMusicTime")
		num("beat_count", "getBeatCount")
		bool("looping", "isLooping")
		bool("end_reached", "isEndReached")
		bool("beat_too_early", "isBeatTooEarly")
		bool("beat_too_late", "isBeatTooLate")
		bool("beat_overdue", "isBeatOverdue")
		bool("rhythm_ignored", "isRhythmIgnored")
		bool("rhythm_auto_playing", "isRhythmAutoPlaying")
		bool("rhythm_suspended", "isRhythmSuspended")
		bool("rhythm_effectively_ignored", "isRhythmEffectivelyIgnored")
		bool("lockout_active", "isLockoutActive")
		bool("within_grace_period", "isWithinGracePeriod")
		num("subdivision", "getSubdivision")
		num("skip_every_nth", "getSkipEveryNth")
		num("auto_latency", "getAutoLatency")
		local okLat, lat = pcall(beatmap.getAudioLatency); if okLat and isFinite(lat) then out.audio_latency = lat end
		local okDrift, drift = pcall(beatmap.getClockDrift); if okDrift and isFinite(drift) then out.clock_drift = drift end
		return out
	end

	local function getTimeScale(params)
		if rejectArgs(params) then return invalid("get_time_scale takes no arguments") end
		if not inRun() then return { in_run = false } end
		local music = module("necro.audio.Music")
		local timeScale = module("necro.audio.TimeScale")
		local room = module("necro.client.Room")
		if music == nil or timeScale == nil then return unavailable("audio Music or TimeScale module is not available") end
		local okRaw, raw = pcall(music.getRawTime)
		if not okRaw or not isFinite(raw) then return nil, "internal_error", "music.getRawTime failed" end
		local okTS, scaled, scale = pcall(timeScale.getTimeAndScale, raw)
		if not okTS then return nil, "internal_error", "timeScale.getTimeAndScale failed: " .. clip(tostring(scaled), 200) end
		local out = { in_run = true, raw_time_s = raw }
		if isFinite(scale) then out.scale = scale end
		if isFinite(scaled) then out.scaled_time_s = scaled end
		if room and type(room.getTempoMultiplier) == "function" then
			local okTempo, tempo = pcall(room.getTempoMultiplier)
			if okTempo and isFinite(tempo) then out.room_tempo = tempo end
		end
		local okIDs, ids = pcall(timeScale.getRegionIDs)
		if okIDs and type(ids) == "table" then
			out.region_count = #ids
			out.regions = {}
			local n = math.min(#ids, 16)
			for i = 1, n do
				local id = ids[i]
				local okRegion, region = pcall(timeScale.getRegion, id)
				local rec = {}
				if isFinite(id) then rec.id = id end
				if okRegion and type(region) == "table" then
					if isFinite(region.startTime) then rec.start_time_s = region.startTime end
					local infinite = region.infinite == true or region.duration == math.huge
					rec.infinite = infinite
					if not infinite and isFinite(region.duration) then rec.duration_s = region.duration end
					if isFinite(region.scale) then rec.scale = region.scale end
					if isFinite(region.fadeInTime) then rec.fade_in_s = region.fadeInTime end
					if isFinite(region.fadeOutTime) then rec.fade_out_s = region.fadeOutTime end
				end
				out.regions[#out.regions + 1] = rec
			end
			out.regions_truncated = #ids > 16
		else
			out.region_count = 0
			out.regions = {}
			out.regions_truncated = false
		end
		local okPoints, points = pcall(timeScale.getScalePoints)
		if okPoints and type(points) == "table" then out.scale_point_count = #points end
		return out
	end

	local function getAutosave(params)
		if rejectArgs(params) then return invalid("get_autosave takes no arguments") end
		local autoSave = module("necro.client.AutoSave")
		if autoSave == nil then return unavailable("necro.client.AutoSave is not available") end
		local out = {}
		local okMode, mode = pcall(autoSave.getMode)
		if okMode then
			local modeTable = autoSave.Mode
			if type(modeTable) == "table" and type(modeTable.names) == "table" then
				local name = modeTable.names[mode]
				if type(name) == "string" then out.mode = name end
			end
		end
		if out.mode == nil and okMode and isFinite(mode) then
			out.mode = ({ [1] = "AUTOMATIC", [2] = "MANUAL", [3] = "OFF" })[mode]
		end
		local map = {
			saved_session_available = "isSavedSessionAvailable",
			restore_pending = "isRestorePending",
			suspend_pending = "isSuspendPending",
			loading = "isLoading",
			current_session_savable = "isCurrentSessionSavable",
			current_session_corrupted = "isCurrentSessionCorrupted",
		}
		for key, method in pairs(map) do out[key] = readBool(autoSave, method) == true end
		return out
	end

	local function getCutscene(params)
		if rejectArgs(params) then return invalid("get_cutscene takes no arguments") end
		local cutscene = module("necro.client.Cutscene")
		if cutscene == nil then return unavailable("necro.client.Cutscene is not available") end
		local out = {
			active = readBool(cutscene, "isActive") == true,
			playing = readBool(cutscene, "isPlaying") == true,
			pending = readBool(cutscene, "isPending") == true,
			finished = readBool(cutscene, "isFinished") == true,
		}
		local name = readValue(cutscene, "getName")
		if type(name) == "string" then out.name = clip(name, 200) end
		local duration = readValue(cutscene, "getDuration")
		if isFinite(duration) then out.duration = duration end
		local playback = readValue(cutscene, "getPlaybackTime")
		if isFinite(playback) then out.playback_time = playback end
		local fade = readValue(cutscene, "getFadeFactor")
		out.fade_factor = isFinite(fade) and fade or 1
		return out
	end

	local function skipCutscene(params)
		if rejectArgs(params) then return invalid("skip_cutscene takes no arguments") end
		local cutscene = module("necro.client.Cutscene")
		if cutscene == nil then return unavailable("necro.client.Cutscene is not available") end
		if singlePlayer.isActive() ~= true then
			return nil, "single_player_only", "cutscene skip is restricted to local single-player"
		end
		if cutscene.isActive() ~= true or cutscene.isFinished() == true then
			return nil, "no_active_cutscene", "no unfinished cutscene is active"
		end
		local replayPlayer = module("necro.client.replay.ReplayPlayer")
		if replayPlayer and type(replayPlayer.isActive) == "function" then
			local okActive, replayActive = pcall(replayPlayer.isActive)
			if okActive and replayActive == true then
				return nil, "not_local_single_player", "replay playback is not local single-player"
			end
		end
		local okSkip, skipResult = pcall(cutscene.skip)
		if not okSkip then
			return nil, "internal_error", "cutscene.skip failed: " .. clip(tostring(skipResult), 200)
		end
		return { requested = true }
	end

	local function getCharacterSelect(params)
		if rejectArgs(params) then return invalid("get_character_select takes no arguments") end
		local selector = module("necro.client.CharacterSelector")
		if selector == nil then return unavailable("necro.client.CharacterSelector is not available") end
		local out = { open = readBool(selector, "isOpen") == true, spectating = readBool(selector, "isSpectating") == true }
		local selected = readValue(selector, "getSelectedCharacter")
		if type(selected) == "string" then out.selected_character = clip(selected, 100) end
		local preferred
		if type(selector.getPreferredCharacter) == "function" then
			local ok, value = pcall(selector.getPreferredCharacter, 1)
			if ok then preferred = value end
		end
		if type(preferred) == "string" then out.preferred_character = clip(preferred, 100) end
		return out
	end

	local function getChat(params)
		local limit = optionalInt(params, "limit", 20, 1, 50)
		if limit == nil then return invalid("limit must be an integer in [1,50]") end
		for key in pairs(params) do
			if key ~= "limit" then return invalid("get_chat accepts only limit") end
		end
		local chat = module("necro.client.Chat")
		if chat == nil then return unavailable("necro.client.Chat is not available") end
		local out = {
			visible = readBool(chat, "isVisible") == true,
			chatbox_open = readBool(chat, "isChatboxOpen") == true,
			blocking_input = readBool(chat, "isBlockingInput") == true,
		}
		local history = {}
		local okHistory, rawHistory = pcall(chat.getMessageHistory)
		if okHistory and type(rawHistory) == "table" then history = rawHistory end
		out.count = #history
		out.history = {}
		local badgeModule = module("necro.client.ChatBadge")
		local function badgeName(value)
			if badgeModule and badgeModule.Type and badgeModule.Type.names then
				local name = badgeModule.Type.names[value]
				if type(name) == "string" then return name end
			end
			return nil
		end
		for i = 1, math.min(#history, limit) do
			local message = history[i]
			if type(message) == "table" then
				local record = {}
				if type(message.name) == "string" then record.name = clip(message.name, 100) end
				if type(message.text) == "string" then record.text = clip(message.text, 240) end
				if isFinite(message.playerID) then record.player_id = message.playerID end
				if isFinite(message.turnID) then record.turn_id = message.turnID end
				local badge = badgeName(message.badge)
				if badge then record.badge = badge end
				out.history[#out.history + 1] = record
			end
		end
		out.truncated = #history > limit
		return out
	end

	local function getBlocklist(params)
		local limit = optionalInt(params, "limit", 50, 1, 200)
		if limit == nil then return invalid("limit must be an integer in [1,200]") end
		for key in pairs(params) do
			if key ~= "limit" then return invalid("get_blocklist accepts only limit") end
		end
		local blockList = module("necro.client.BlockList")
		if blockList == nil then return unavailable("necro.client.BlockList is not available") end
		local okList, entries = pcall(blockList.listBlockedPlayers)
		if not okList then return nil, "internal_error", "blockList.listBlockedPlayers failed" end
		if type(entries) ~= "table" then entries = {} end
		local out = { count = #entries, blocked = {} }
		for i = 1, math.min(#entries, limit) do
			local entry = entries[i]
			if type(entry) == "table" then
				local rec = {}
				if type(entry.id) == "string" then rec.platform_id = clip(entry.id, 200) end
				if type(entry.name) == "string" then rec.name = clip(entry.name, 100) end
				if isFinite(entry.timestamp) then rec.timestamp = entry.timestamp end
				if type(entry.nativeID) == "string" then rec.native_id = clip(entry.nativeID, 200) end
				out.blocked[#out.blocked + 1] = rec
			end
		end
		out.truncated = #entries > limit
		return out
	end

	local function callOptional(mod, name, ...)
		if mod == nil or type(mod[name]) ~= "function" then return nil end
		local ok, value = pcall(mod[name], ...)
		if ok then return value end
		return nil
	end
	local function socketTypeName(value)
		if not isFinite(value) then return nil end
		local names = { [0] = "local", [1] = "udp", [2] = "steam", [3] = "steam_multi",
			[4] = "galaxy", [5] = "tcp", [6] = "braincloud" }
		return names[value] or tostring(value)
	end
	local function pageBounds(params, maxLimit, defaultLimit)
		local offset = params.offset
		if offset == nil then offset = 0 end
		if not isInt(offset) or offset < 0 then return nil, nil end
		local limit = params.limit
		if limit == nil then limit = defaultLimit end
		if not isInt(limit) or limit < 1 or limit > maxLimit then return nil, nil end
		return offset, limit
	end
	local function onlyKeys(params, allowed)
		for key in pairs(params) do
			if not allowed[key] then return false end
		end
		return true
	end

	-- session / players / instance ------------------------------------------
	local function getSession(params)
		if rejectArgs(params) then return invalid("get_session takes no arguments") end
		local out = { game = {}, session = {}, client = {}, server = {},
			local_single_player = {}, local_player = {}, session_metadata = {}, room = {} }
		local g = out.game
		g.in_game = gameState.isInGame() == true
		g.in_lobby = gameState.isInLobby() == true
		g.in_main_menu = gameState.isInMainMenu() == true
		g.paused = gameState.isPaused() == true
		g.playing = gameState.isPlaying() == true
		g.pending_transition = gameState.hasPendingTransition() == true
		local countdown = callOptional(gameState, "getCountdown")
		if isFinite(countdown) then g.countdown_seconds = countdown end

		local gameSession = module("necro.client.GameSession")
		if gameSession then
			local s = out.session
			s.mode_id = callOptional(gameSession, "getCurrentModeID")
			if type(s.mode_id) ~= "string" and not isFinite(s.mode_id) then s.mode_id = nil end
			if type(s.mode_id) == "string" then s.mode_id = clip(s.mode_id, 100) end
			s.run_id = callOptional(gameSession, "getRunID")
			if not isFinite(s.run_id) and type(s.run_id) ~= "string" then s.run_id = nil end
			s.level_count = callOptional(gameSession, "getLevelCount")
			if not isFinite(s.level_count) then s.level_count = nil end
			s.restart_allowed = callOptional(gameSession, "isRestartAllowed")
			if type(s.restart_allowed) ~= "boolean" then s.restart_allowed = nil end
		end

		local client = module("necro.client.GameClient")
		if client then
			local c = out.client
			c.connected = callOptional(client, "isConnected") == true
			c.connecting = callOptional(client, "isConnecting") == true
			c.logged_in = callOptional(client, "isLoggedIn") == true
			local code = callOptional(client, "getSocketType")
			c.socket_type = socketTypeName(code)
			if c.socket_type == nil and code ~= nil and type(code) == "string" then c.socket_type = clip(code, 100) end
			c.auto_join_pending = callOptional(client, "isAutoJoinPending") == true
		end
		local server = module("necro.server.GameServer")
		if server then
			local s = out.server
			s.open = callOptional(server, "isOpen") == true
			local code = callOptional(server, "getSocketType")
			s.socket_type = socketTypeName(code)
			if s.socket_type == nil and code ~= nil and type(code) == "string" then s.socket_type = clip(code, 100) end
			local port = callOptional(server, "getPort")
			if isFinite(port) then s.port = port end
		end

		out.local_single_player.active = singlePlayer.isActive() == true
		out.local_single_player.session_locked = singlePlayer.isSessionLocked() == true

		local localCoop = module("necro.client.LocalCoop")
		local lp = out.local_player
		lp.id = playerList.getLocalPlayerID()
		lp.host_player_id = playerList.getHostPlayerID()
		if isFinite(lp.id) == false then lp.id = nil end
		if isFinite(lp.host_player_id) == false then lp.host_player_id = nil end
		lp.is_host = callOptional(playerList, "isHost") == true
		lp.local_coop_active = callOptional(localCoop, "isActive") == true
		local coopCount = callOptional(localCoop, "getLocalPlayerCount")
		lp.local_player_count = isFinite(coopCount) and coopCount or 0

		local metadata = module("necro.client.SessionMetadata")
		local netplay = module("necro.network.Netplay")
		if metadata and netplay and netplay.ServerAttribute then
			local sa = netplay.ServerAttribute
			local meta = out.session_metadata
			meta.players = callOptional(metadata, "get", sa.PLAYERS)
			meta.max_players = callOptional(metadata, "get", sa.MAX_PLAYERS)
			meta.lobby_visibility = callOptional(metadata, "get", sa.LOBBY_VISIBILITY)
			meta.session_unique_id = callOptional(metadata, "get", sa.SESSION_UNIQUE_ID)
			meta.platform_lock = callOptional(metadata, "get", sa.PLATFORM_LOCK)
			for key, value in pairs(meta) do
				if value ~= nil and type(value) ~= "string" and not isFinite(value) and type(value) ~= "boolean" then
					meta[key] = nil
				end
			end
		end

		local room = module("necro.client.Room")
		if room and netplay and netplay.RoomAttribute then
			local ra = netplay.RoomAttribute
			local rr = out.room
			local tempo = callOptional(room, "getTempoMultiplier")
			rr.tempo_multiplier = isFinite(tempo) and tempo or 1
			local ro = callOptional(room, "getAttribute", ra.READ_ONLY_SETTINGS)
			rr.read_only_settings = ro == true
			local pr = callOptional(room, "getAttribute", ra.PLAYER_LIST_RETENTION)
			rr.player_list_retention = pr == true
			local rc = callOptional(room, "getAttribute", ra.RESUME_COUNT)
			if isFinite(rc) then rr.resume_count = rc else rr.resume_count = 0 end
			local iv = callOptional(room, "getAttribute", ra.INITIAL_VERSION)
			if type(iv) == "string" then rr.initial_version = clip(iv, 100)
			elseif isFinite(iv) then rr.initial_version = iv end
		end

		local seasonTheme = module("necro.client.SeasonTheme")
		if seasonTheme then
			local value = callOptional(seasonTheme, "getCurrentSeason")
			if isFinite(value) or type(value) == "string" then
				local season = { value = value }
				local typ = seasonTheme.Type
				if typ and typ.data then
					local okName, info = pcall(function() return typ.data[value] end)
					if okName and type(info) == "table" and type(info.name) == "string" then
						season.name = clip(info.name, 100)
					end
				end
				local none = typ and typ.NONE
				if none == nil or value ~= none then out.season = season end
			end
		end
		return out
	end

	local function getPlayers(params)
		if not onlyKeys(params, { include_disconnected = true }) then
			return invalid("list_players accepts only include_disconnected")
		end
		if params.include_disconnected ~= nil and type(params.include_disconnected) ~= "boolean" then
			return invalid("include_disconnected must be boolean")
		end
		local include = params.include_disconnected == true
		local raw = callOptional(playerList, "getPlayerList")
		if type(raw) ~= "table" then raw = {} end
		local localCoop = module("necro.client.LocalCoop")
		local netplay = module("necro.network.Netplay")
		local out = { players = {} }
		local localID = callOptional(playerList, "getLocalPlayerID")
		local hostID = callOptional(playerList, "getHostPlayerID")
		if isFinite(localID) then out.local_player_id = localID end
		if isFinite(hostID) then out.host_player_id = hostID end

		local function isLocal(pid)
			local v = callOptional(localCoop, "isLocal", pid)
			if v ~= nil then return v == true end
			return pid == localID
		end
		for _, pid in ipairs(raw) do
			if #out.players >= 32 then break end
			local connected = callOptional(playerList, "isConnected", pid) == true
			if include or connected then
				local rec = { player_id = pid, connected = connected }
				local nm = callOptional(playerList, "getName", pid)
				if type(nm) == "string" then rec.name = clip(nm, 100) end
				rec.is_host = callOptional(playerList, "isHost", pid) == true
				rec.is_local = isLocal(pid)
				if netplay and netplay.PlayerAttribute then
					local logged = callOptional(playerList, "getAttribute", pid, netplay.PlayerAttribute.LOGGED_IN)
					if logged ~= nil then rec.logged_in = logged == true end
					local spect = callOptional(playerList, "getAttribute", pid, netplay.PlayerAttribute.SPECTATING)
					if spect ~= nil then rec.is_spectating = spect == true end
				end
				local ready = callOptional(playerList, "isReady", pid)
				if ready ~= nil then rec.is_ready = ready == true end
				local ch = callOptional(playerList, "getCharacter", pid)
				if type(ch) == "string" then rec.character = clip(ch, 100) end
				if localCoop then
					local parent = callOptional(localCoop, "getParentPlayerID", pid)
					if isFinite(parent) then rec.local_coop_parent_id = parent end
					local number = callOptional(localCoop, "getCoopPlayerNumber", pid)
					if isFinite(number) then rec.local_coop_number = number end
					local controller = callOptional(localCoop, "getControllerID", pid)
					if isFinite(controller) then rec.controller_id = controller end
				end
				local latency = callOptional(playerList, "getLatency", pid)
				if isFinite(latency) then rec.latency_ms = latency end
				out.players[#out.players + 1] = rec
			end
		end
		return out
	end

	local function getInstance(params)
		if rejectArgs(params) then return invalid("get_instance takes no arguments") end
		local multi = module("necro.client.MultiInstance")
		local session = module("system.game.Session")
		local client = module("necro.client.GameClient")
		local server = module("necro.server.GameServer")
		local out = {
			multi_window_supported = callOptional(multi, "isMultiWindowSupported") == true,
			is_duplicate = callOptional(multi, "isDuplicate") == true,
			is_embedded = callOptional(multi, "isEmbedded") == true,
			single_player_active = singlePlayer.isActive() == true,
			server_open = callOptional(server, "isOpen") == true,
		}
		local idx = callOptional(session, "getDuplicateIndex")
		if isFinite(idx) then out.duplicate_index = idx end
		local parent = callOptional(multi, "getParentPlayerID")
		if isFinite(parent) then out.parent_player_id = parent end
		local uid = callOptional(multi, "getSessionUID")
		if type(uid) == "string" and #uid > 0 then out.session_uid = clip(uid, 200) end
		out.client_socket_type = socketTypeName(callOptional(client, "getSocketType"))
		out.server_socket_type = socketTypeName(callOptional(server, "getSocketType"))
		return out
	end

	local function setLocalCoopCount(params)
		local count = params.count
		if not isInt(count) or count < 1 or count > 4 then
			return invalid("count must be an integer in [1,4]")
		end
		for key in pairs(params) do
			if key ~= "count" then return invalid("set_local_coop_count accepts only count") end
		end
		if singlePlayer.isActive() ~= true then
			return nil, "not_local_single_player", "only the local single-player session may request local co-op"
		end
		if gameState.isInLobby() ~= true then
			return nil, "not_in_lobby", "local co-op player count can only change in the lobby"
		end
		if gameState.hasPendingTransition() == true then
			return nil, "busy", "a game-state transition is pending"
		end
		local multi = module("necro.client.MultiInstance")
		local session = module("system.game.Session")
		if callOptional(multi, "isDuplicate") == true or callOptional(session, "isDuplicate") == true then
			return nil, "not_local_single_player", "duplicate windows are not the local single-player session"
		end
		local localCoop = module("necro.client.LocalCoop")
		if localCoop == nil then return unavailable("necro.client.LocalCoop is not available") end
		local before = callOptional(localCoop, "getLocalPlayerCount")
		if not isFinite(before) then before = 0 end
		if before == count then
			return { requested = count, before = before, dispatched = false, already_at_count = true }
		end
		local ok, err = pcall(localCoop.setPlayerCount, count, nil)
		if not ok then
			return nil, "internal_error", "localCoop.setPlayerCount failed: " .. clip(tostring(err), 200)
		end
		return { requested = count, before = before, dispatched = true }
	end

	-- leaderboard / stats / replay / dungeons --------------------------------
	local RANKING_NAMES = {
		[0] = "UNKNOWN", [1] = "SPEED", [2] = "SCORE",
		[3] = "WIN_COUNT", [4] = "SURVIVED_ROUNDS", [5] = "WIN_STREAK",
	}
	local function getLeaderboardSummary(params)
		if not onlyKeys(params, { character = true }) then
			return invalid("get_leaderboard_summary accepts only character")
		end
		local character = params.character
		if character ~= nil and (type(character) ~= "string" or #character < 1 or #character > 64) then
			return invalid("character must be a string of 1-64 characters")
		end
		if character ~= nil then
			local playable = callOptional(player, "getPlayableCharacterTypes")
			local found = false
			if type(playable) == "table" then
				for _, name in ipairs(playable) do
					if name == character then found = true break end
				end
			end
			if not found then return invalid("character must exactly match a playable character type") end
		end
		local lc = module("necro.client.leaderboard.LeaderboardContext")
		if lc == nil then return unavailable("LeaderboardContext is not available") end
		local okCtx, context = pcall(lc.getModeContext)
		if not okCtx or type(context) ~= "table" then return nil, "internal_error", "LeaderboardContext.getModeContext failed" end
		if character ~= nil then context.characters = { character } end
		local okTargets, targets, failure = pcall(lc.getTargets, context)
		if not okTargets then return nil, "internal_error", "LeaderboardContext.getTargets failed: " .. clip(tostring(targets), 200) end
		if type(targets) ~= "table" then targets = {} end
		local availability = module("necro.client.leaderboard.LeaderboardAvailability")
		local cache = module("necro.client.leaderboard.LeaderboardCache")
		local metadata = module("necro.client.leaderboard.LeaderboardMetadata")
		local out = { available = callOptional(availability, "isAvailable") == true, targets = {} }
		if character ~= nil then out.character = character end
		if type(failure) == "string" then out.failure = clip(failure, 200) elseif isFinite(failure) then out.failure = failure end
		for i = 1, math.min(#targets, 32) do
			local target = targets[i]
			if type(target) == "table" then
				local rec = {}
				if type(target.id) == "string" then rec.id = clip(target.id, 200) end
				if type(target.name) == "string" then rec.name = clip(target.name, 200) end
				local modeValue = target.rankingMode
				local modeName = RANKING_NAMES[modeValue]
				if modeName then rec.ranking_mode = modeName end
				rec.read_only = target.readOnly == true
				rec.cross_platform = target.crossPlatform == true
				if isFinite(target.season) then rec.season = target.season end
				if isFinite(target.tagSet) then rec.tag_set = target.tagSet end
				if target.noPeeking ~= nil then rec.no_peeking = target.noPeeking == true end
				if rec.id ~= nil then
					local score = callOptional(cache, "getScore", rec.id)
					if isFinite(score) then
						rec.cached_score = score
						if modeName == "SPEED" and metadata then
							local okTime, seconds = pcall(metadata.resolveSpeedrunTime, score)
							if okTime and isFinite(seconds) then rec.decoded_seconds = seconds end
						elseif modeName == "WIN_STREAK" and metadata then
							local okStreak, wins, zone, floor = pcall(metadata.resolveDeathlessStreak, score)
							if okStreak and isFinite(wins) then
								local streak = { wins = wins }
								if isFinite(zone) then streak.zone = zone end
								if isFinite(floor) then streak.floor = floor end
								rec.decoded_streak = streak
							end
						end
					end
				end
				out.targets[#out.targets + 1] = rec
			end
		end
		out.truncated = #targets > 32
		return out
	end

	local function getPersonalStats(params)
		if rejectArgs(params) then return invalid("get_personal_stats takes no arguments") end
		local stats = module("necro.client.leaderboard.PersonalStats")
		if stats == nil then return unavailable("PersonalStats is not available") end
		local playable = callOptional(player, "getPlayableCharacterTypes")
		if type(playable) ~= "table" then return { characters = {} } end
		local out = { characters = {} }
		for i = 1, math.min(#playable, 64) do
			local name = playable[i]
			if type(name) == "string" then
				local rec = { name = clip(name, 100) }
				local depth = callOptional(stats, "get", "D", name)
				if isFinite(depth) then rec.depth_clear = depth end
				local time = callOptional(stats, "get", "T", name)
				if isFinite(time) then rec.speedrun_time = time end
				local wins = callOptional(stats, "get", "W", name)
				if isFinite(wins) then rec.deathless_wins = wins end
				out.characters[#out.characters + 1] = rec
			end
		end
		return out
	end

	local function listReplays(params)
		if not onlyKeys(params, { limit = true, category = true }) then
			return invalid("list_replays accepts only limit and category")
		end
		local limit = optionalInt(params, "limit", 20, 1, 50)
		if limit == nil then return invalid("limit must be an integer in [1,50]") end
		local category = params.category
		if category ~= nil and (type(category) ~= "string" or #category > 100) then
			return invalid("category must be a string of at most 100 characters")
		end
		local replay = module("necro.client.replay.Replay")
		if replay == nil then return unavailable("necro.client.replay.Replay is not available") end
		local okCats, rawCats = pcall(replay.listCategories)
		if not okCats then return nil, "internal_error", "Replay.listCategories failed" end
		if type(rawCats) ~= "table" then rawCats = {} end
		local categories = {}
		local categoryValid = category == nil
		for i = 1, math.min(#rawCats, 64) do
			local cat = rawCats[i]
			if type(cat) == "string" then
				if i <= 32 then categories[#categories + 1] = clip(cat, 100) end
				if category ~= nil and cat == category then categoryValid = true end
			end
		end
		if not categoryValid then return invalid("category must exactly match Replay.listCategories()") end
		local okList, files = pcall(function()
			if category == nil then return replay.list() end
			return replay.list(category)
		end)
		if not okList or type(files) ~= "table" then return nil, "internal_error", "Replay.list failed" end
		local out = { categories = categories, total_files = #files, replays = {} }

		local function addReplay(entry, filename)
			local rec = {}
			if type(entry.filename) == "string" then rec.filename = clip(entry.filename, 256)
			elseif type(filename) == "string" then rec.filename = clip(filename, 256) end
			if isFinite(entry._index) then rec.index = entry._index end
			if isFinite(entry.timestamp) then rec.timestamp = entry.timestamp end
			if type(entry.version) == "string" then rec.version = clip(entry.version, 64)
			elseif isFinite(entry.version) then rec.version = tostring(entry.version) end
			local context = entry.context
			if type(context) == "table" then
				local c = {}
				if type(context.gameMode) == "string" then c.game_mode = clip(context.gameMode, 100) end
				if type(context.characters) == "table" then
					c.characters = {}
					for i = 1, math.min(#context.characters, 8) do
						if type(context.characters[i]) == "string" then
							c.characters[#c.characters + 1] = clip(context.characters[i], 64)
						end
					end
				end
				local completion = context.completion
				if type(completion) == "table" then
					if completion.victory ~= nil then c.victory = completion.victory == true end
					for _, pair in ipairs({ {"zone", "zone"}, {"floor", "floor"}, {"duration", "duration"}, {"score", "score"} }) do
						local value = completion[pair[1]]
						if isFinite(value) then c[pair[2]] = value end
					end
				end
				rec.context = c
			end
			out.replays[#out.replays + 1] = rec
		end

		local moreReplays = false
		for _, file in ipairs(files) do
			if #out.replays >= limit then moreReplays = true; break end
			if type(file) == "string" then
				local okParse, entries = pcall(replay.parseFile, file)
				if okParse and type(entries) == "table" then
					for _, entry in ipairs(entries) do
						if #out.replays >= limit then moreReplays = true; break end
						if type(entry) == "table" then addReplay(entry, file) end
					end
				end
			end
		end
		out.truncated = moreReplays
		return out
	end
	local function listDungeons(params)
		if not onlyKeys(params, { limit = true }) then return invalid("list_dungeons accepts only limit") end
		local limit = optionalInt(params, "limit", 20, 1, 50)
		if limit == nil then return invalid("limit must be an integer in [1,50]") end
		local df = module("necro.client.custom.DungeonFile")
		if df == nil then return unavailable("DungeonFile is not available") end
		local okList, raw = pcall(df.list)
		if not okList then return nil, "internal_error", "DungeonFile.list failed" end
		if type(raw) ~= "table" then raw = {} end
		local seen, names = {}, {}
		for _, value in ipairs(raw) do
			if type(value) == "string" and #value > 0 and #value <= 256
				and not value:find("/", 1, true) and not value:find("\\", 1, true) and not value:find("..", 1, true) then
				if not seen[value] then seen[value] = true; names[#names + 1] = value end
			end
		end
		table.sort(names)
		local workshopModule = module("necro.client.custom.DungeonWorkshop")
		local out = { total = #names, dungeons = {} }
		for i = 1, math.min(#names, limit) do
			local name = names[i]
			local okLoad, header = pcall(df.loadFromStorage, name, false)
			if okLoad and type(header) == "table" then
				local rec = { name = clip(name, 128), has_custom_rules = header.customRules ~= nil, multiplayer = header.mp == true }
				if type(header.name) == "string" then rec.title = clip(header.name, 128) end
				if workshopModule then
					local okMeta, meta = pcall(workshopModule.readMetadata, name)
					if okMeta and type(meta) == "table" then
						local wm = {}
						local id = meta.fileID or meta.fileId or meta.file_id
						if isFinite(id) or type(id) == "string" then wm.file_id = type(id) == "string" and clip(id, 200) or id end
						local display = meta.displayName or meta.display_name or meta.name
						if type(display) == "string" then wm.display_name = clip(display, 200) end
						if meta.visibility ~= nil then
							if type(meta.visibility) == "string" then wm.visibility = clip(meta.visibility, 200)
							elseif isFinite(meta.visibility) or type(meta.visibility) == "boolean" then wm.visibility = meta.visibility end
						end
						local uid = meta.shortUID or meta.shortUid or meta.short_uid
						if type(uid) == "string" then wm.short_uid = clip(uid, 200) end
						if next(wm) ~= nil then rec.workshop = wm end
					end
				end
				out.dungeons[#out.dungeons + 1] = rec
			else
				out.dungeons[#out.dungeons + 1] = { name = clip(name, 128), unreadable = true }
			end
		end
		out.truncated = #names > limit
		return out
	end

	local function getWinStreak(params)
		if rejectArgs(params) then return invalid("get_win_streak takes no arguments") end
		local ws = module("necro.client.leaderboard.WinStreak")
		if ws == nil then return unavailable("WinStreak is not available") end
		local okActive, active = pcall(ws.isActive)
		if not okActive then return { available = false } end
		local leaderboardID = callOptional(ws, "getLeaderboardID")
		local okGet, streak = pcall(ws.get, leaderboardID)
		if not okGet or not isFinite(streak) then return { available = false } end
		local okLocal, isLocal = pcall(ws.isLocalLeaderboard, leaderboardID)
		local okValid, valid = pcall(ws.isValid, leaderboardID)
		local warning = callOptional(ws, "getWarning")
		local out = { available = true, active = active == true, is_local = okLocal and isLocal == true,
			streak = streak, valid = okValid and valid == true, lobby_grace = callOptional(ws, "isLobbyGraceActive") == true }
		if type(leaderboardID) == "string" or isFinite(leaderboardID) then out.leaderboard_id = leaderboardID end
		if isFinite(warning) then out.warning = warning end
		return out
	end

	-- localization / menu / mods / content / levels -------------------------
	local function listLanguages(params)
		if not onlyKeys(params, { include_metadata = true }) then
			return invalid("list_languages accepts only include_metadata")
		end
		if params.include_metadata ~= nil and type(params.include_metadata) ~= "boolean" then
			return invalid("include_metadata must be boolean")
		end
		local includeMetadata = params.include_metadata ~= false
		local tr = module("necro.config.i18n.Translation")
		local loc = module("system.i18n.Localization")
		if tr == nil then return unavailable("Translation is not available") end
		local okList, raw = pcall(tr.list)
		if not okList then return nil, "internal_error", "Translation.list failed" end
		if type(raw) ~= "table" then raw = {} end
		local loaded = callOptional(loc, "getLoadedLanguageID")
		local selected = callOptional(tr, "getSessionTranslation")
		local out = { languages = {} }
		if type(loaded) == "string" then out.loaded = clip(loaded, 100) end
		if type(selected) == "string" or isFinite(selected) then out.selected = selected end

		local seen = {}
		local function addLanguage(id, builtin)
			if #out.languages >= 100 then return end
			if type(id) ~= "string" or #id == 0 then return end
			if seen[id] then return end
			seen[id] = true
			local rec = { id = clip(id, 100), builtin = builtin == true, current = loaded == id }
			if includeMetadata then
				local display = callOptional(tr, "getDisplayName", id)
				local name = display
				if type(name) ~= "string" then name = callOptional(tr, "getLanguageName", id) end
				if type(name) == "string" then rec.name = clip(name, 200) end
				local iso = callOptional(tr, "getIsoCode", id)
				if type(iso) == "string" then rec.iso = clip(iso, 200) end
				local author = callOptional(tr, "getAuthor", id)
				if type(author) == "string" then rec.author = clip(author, 200) end
			end
			out.languages[#out.languages + 1] = rec
		end
		addLanguage("en_US", true)
		for _, id in ipairs(raw) do addLanguage(id, false) end
		return out
	end

	local function translateText(params)
		local keys = params.keys
		if type(keys) ~= "table" or #keys < 1 or #keys > 20 then
			return invalid("keys must be an array of 1-20 strings")
		end
		for key, value in pairs(keys) do
			if type(key) ~= "number" or type(value) ~= "string" or #value < 1 or #value > 200 then
				return invalid("each key must be a non-empty string of at most 200 characters")
			end
		end
		for key in pairs(params) do
			if key ~= "keys" then return invalid("translate accepts only keys") end
		end
		local loc = module("system.i18n.Localization")
		if loc == nil then return unavailable("Localization is not available") end
		local out = { results = {} }
		local loaded = callOptional(loc, "getLoadedLanguageID")
		if type(loaded) == "string" then out.loaded = clip(loaded, 100) end
		for i = 1, #keys do
			local key = keys[i]
			local ok, text = pcall(loc.get, key, nil)
			local rec = { key = clip(key, 200) }
			if ok and type(text) == "string" then
				rec.truncated = #text > 1000
				rec.text = clip(text, 1000)
			end
			out.results[i] = rec
		end
		return out
	end

	local function getMenu(params)
		if not onlyKeys(params, { include_entries = true, offset = true, limit = true }) then
			return invalid("get_menu accepts only include_entries, offset and limit")
		end
		if params.include_entries ~= nil and type(params.include_entries) ~= "boolean" then
			return invalid("include_entries must be boolean")
		end
		local offset, limit = pageBounds(params, 20, 20)
		if offset == nil then return invalid("offset must be >=0 and limit must be an integer in [1,20]") end
		local includeEntries = params.include_entries ~= false
		local menu = module("necro.menu.Menu")
		if menu == nil then return unavailable("necro.menu.Menu is not available") end
		if callOptional(menu, "isOpen") ~= true then return { open = false } end
		local current = callOptional(menu, "getCurrent")
		local out = { open = true }
		local function getName(cur)
			if type(cur) ~= "table" then return nil end
			local ok, name = pcall(menu.getName, cur)
			if ok and type(name) == "string" then return clip(name, 100) end
			return nil
		end
		out.name = getName(current)
		out.non_popup_name = getName(callOptional(menu, "getNonPopup"))
		out.popup_name = getName(callOptional(menu, "getPopup"))
		local selection = callOptional(menu, "getSelection", current)
		if isFinite(selection) then out.selection = selection end
		local selectedID = callOptional(menu, "getSelectedID", current)
		if type(selectedID) == "string" or isFinite(selectedID) then out.selected_id = selectedID end
		local selectedEntry = callOptional(menu, "getSelectedEntry", current)
		if type(selectedEntry) == "table" and type(selectedEntry.label) == "string" then
			out.selected_label = clip(selectedEntry.label, 200)
		end
		out.text_entry_active = callOptional(menu, "isTextEntryActive", current) == true
		out.mouse_control_active = callOptional(menu, "isMouseControlActive") == true
		out.system_ui_pending = callOptional(menu, "isSystemUIPending") == true
		local entriesArray = type(current) == "table" and current.entries or nil
		local count = type(entriesArray) == "table" and #entriesArray or 0
		out.count = count
		if includeEntries then
			out.entries = {}
			for i = 1, limit do
				local idx = offset + i
				if idx > count then break end
				local entry = entriesArray[idx]
				if type(entry) == "table" then
					local rec = { index = idx }
					if type(entry.id) == "string" or isFinite(entry.id) then rec.id = entry.id end
					if type(entry.label) == "string" then rec.label = clip(entry.label, 200) end
					if type(entry.enableIf) == "boolean" then rec.disabled = entry.enableIf == false end
					if type(entry.selectableIf) == "boolean" then rec.selectable = entry.selectableIf ~= false end
					out.entries[#out.entries + 1] = rec
				end
			end
			out.truncated = offset + #out.entries < count
		end
		return out
	end

	local function listMods(params)
		if not onlyKeys(params, { scope = true, query = true, offset = true, limit = true }) then
			return invalid("list_mods accepts only scope, query, offset and limit")
		end
		local scope = params.scope
		if scope == nil then scope = "loaded" end
		if scope ~= "loaded" and scope ~= "all" and scope ~= "unloaded" then
			return invalid("scope must be loaded, all or unloaded")
		end
		local query = params.query
		if query == nil then query = "" end
		if type(query) ~= "string" or #query > 100 then return invalid("query must be a string of at most 100 characters") end
		local offset, limit = pageBounds(params, 50, 20)
		if offset == nil then return invalid("offset must be >=0 and limit must be an integer in [1,50]") end
		local mods = module("necro.mod.Mods")
		if mods == nil then return unavailable("necro.mod.Mods is not available") end
		local okLists, loadedNames = pcall(mods.listLoadedMods)
		if not okLists then loadedNames = nil end
		if type(loadedNames) ~= "table" then loadedNames = {} end
		local okNames, sourceNames
		if scope == "loaded" then sourceNames = loadedNames
		elseif scope == "unloaded" then sourceNames = callOptional(mods, "listUnloadedMods")
		else sourceNames = callOptional(mods, "listAllMods") end
		if type(sourceNames) ~= "table" then sourceNames = {} end
		local loadedSet = {}
		for _, name in ipairs(loadedNames) do if type(name) == "string" then loadedSet[name] = true end end
		local filtered = {}
		local loweredQuery = query:lower()
		for _, name in ipairs(sourceNames) do
			if type(name) == "string" then
				local display = callOptional(mods, "getDisplayName", name)
				local matches = #loweredQuery == 0 or name:lower():find(loweredQuery, 1, true) ~= nil
				if not matches and type(display) == "string" then
					matches = display:lower():find(loweredQuery, 1, true) ~= nil
				end
				if matches then filtered[#filtered + 1] = name end
			end
		end
		local out = { scope = scope, total = #filtered, loaded_count = #loadedNames,
			pending_changes = callOptional(mods, "hasPendingChanges") == true, mods = {} }
		for i = offset + 1, math.min(#filtered, offset + limit) do
			local name = filtered[i]
			local rec = { name = clip(name, 200) }
			local display = callOptional(mods, "getDisplayName", name)
			if type(display) == "string" then rec.display_name = clip(display, 200) end
			local version = callOptional(mods, "getVersion", name)
			if type(version) == "table" then
				if version.version ~= nil then putScalar(rec, "version", version.version, 100) end
				if version.package ~= nil then putScalar(rec, "package", version.package, 100) end
			elseif version ~= nil then
				putScalar(rec, "version", version, 100)
			end
			if loadedSet[name] then
				rec.activated = callOptional(mods, "isActivated", name) == true
				local priority = callOptional(mods, "getPriority", name)
				if isFinite(priority) then rec.priority = priority end
			end
			out.mods[#out.mods + 1] = rec
		end
		out.truncated = offset + #out.mods < #filtered
		return out
	end

	local function getMod(params)
		if not onlyKeys(params, { name = true }) then return invalid("get_mod accepts only name") end
		local name = params.name
		if type(name) ~= "string" or #name < 1 or #name > 128 then
			return invalid("name must be a non-empty string of at most 128 characters")
		end
		local mods = module("necro.mod.Mods")
		if mods == nil then return unavailable("necro.mod.Mods is not available") end
		local all = callOptional(mods, "listAllMods")
		if type(all) ~= "table" then all = {} end
		local known = false
		for _, candidate in ipairs(all) do if candidate == name then known = true break end end
		if not known then
			local loaded = callOptional(mods, "listLoadedMods")
			local unloaded = callOptional(mods, "listUnloadedMods")
			for _, list in ipairs({ loaded or {}, unloaded or {} }) do
				for _, candidate in ipairs(list) do if candidate == name then known = true break end end
				if known then break end
			end
		end
		if not known then return { found = false, name = clip(name, 128) } end

		local rec = { found = true, name = name }
		rec.loaded = callOptional(mods, "isLoaded", name) == true
		rec.activated = callOptional(mods, "isActivated", name) == true
		local priority = callOptional(mods, "getPriority", name)
		if isFinite(priority) then rec.priority = priority end
		local version = callOptional(mods, "getVersion", name)
		if type(version) == "table" then
			if version.version ~= nil then putScalar(rec, "version", version.version, 100) end
			if version.package ~= nil then putScalar(rec, "package", version.package, 100) end
		elseif version ~= nil then putScalar(rec, "version", version, 100) end
		local display = callOptional(mods, "getDisplayName", name)
		if type(display) == "string" then rec.display_name = clip(display, 200) end
		local metadataFields = {
			{ metadata = "namespace", field = "namespace", max = 200 },
			{ metadata = "author", field = "author", max = 200 },
			{ metadata = "description", field = "description", max = 1000 },
			{ metadata = "synchronyVersion", field = "synchrony_version", max = 100 },
		}
		for _, item in ipairs(metadataFields) do
			local value = callOptional(mods, "getMetadata", name, item.metadata)
			if type(value) == "string" then rec[item.field] = clip(value, item.max) end
		end
		local tags = callOptional(mods, "getMetadata", name, "tags")
		rec.tags = {}
		if type(tags) == "table" then
			for i = 1, math.min(#tags, 20) do
				if type(tags[i]) == "string" then rec.tags[#rec.tags + 1] = clip(tags[i], 100) end
			end
		end
		local md = module("necro.mod.ModDependency")
		if md then
			local deps = callOptional(md, "getDependencies", name)
			rec.dependencies = {}
			if type(deps) == "table" then
				local keys = {}
				for key in pairs(deps) do if type(key) == "string" then keys[#keys + 1] = key end end
				table.sort(keys)
				for i = 1, math.min(#keys, 100) do
					local key = keys[i]
					local entry = { name = clip(key, 200) }
					local value = deps[key]
					if type(value) == "table" and value.version ~= nil then value = value.version end
					if type(value) == "string" or isFinite(value) then entry.version = tostring(value) end
					rec.dependencies[#rec.dependencies + 1] = entry
				end
			end
			local dependees = callOptional(md, "getDependees", name)
			rec.dependees = {}
			if type(dependees) == "table" then
				for i = 1, math.min(#dependees, 100) do
					if type(dependees[i]) == "string" then rec.dependees[#rec.dependees + 1] = clip(dependees[i], 200) end
				end
				 table.sort(rec.dependees)
			end
		end
		return rec
	end

	local function getContentAvailability(params)
		if rejectArgs(params) then return invalid("get_content_availability takes no arguments") end
		local dlc = module("necro.game.data.resource.GameDLC")
		if dlc == nil then return unavailable("GameDLC is not available") end
		local ids = { "Amplified", "Coldsteel", "Goldman", "Rift", "Synchrony" }
		local out = { items = {} }
		for i = 1, #ids do
			local id = ids[i]
			local rec = { id = id, installed = callOptional(dlc, "isInstalled", id) == true,
				owned = callOptional(dlc, "isOwned", id) == true,
				purchasable = callOptional(dlc, "isPurchasable", id) == true,
				loaded = callOptional(dlc, "isLoaded", id) == true }
			local title = callOptional(dlc, "getTitle", id)
			if type(title) == "string" then rec.title = clip(title, 100) end
			out.items[i] = rec
		end
		out.derived = {
			amplified_available = callOptional(dlc, "isAmplifiedAvailable") == true,
			amplified_loaded = callOptional(dlc, "isAmplifiedLoaded") == true,
			using_amplified_textures = callOptional(dlc, "isUsingAmplifiedTextures") == true,
			synchrony_available = callOptional(dlc, "isSynchronyAvailable") == true,
			synchrony_loaded = callOptional(dlc, "isSynchronyLoaded") == true,
		}
		return out
	end

	local function getLevelInfo(params)
		if rejectArgs(params) then return invalid("get_level_info takes no arguments") end
		if not inRun() or currentLevel == nil then return { in_run = false } end
		local out = { in_run = true }
		local numeric = { number = "getNumber", zone = "getZone", depth = "getDepth", floor = "getFloor",
			loop_id = "getLoopID", boss_type = "getBossType", sequential_number = "getSequentialNumber", seed = "getSeed" }
		for field, method in pairs(numeric) do
			local value = callOptional(currentLevel, method)
			if isFinite(value) then out[field] = value end
		end
		for _, field in ipairs({ "name", "music" }) do
			local value = callOptional(currentLevel, field == "name" and "getName" or "getMusic")
			if type(value) == "string" then out[field] = clip(value, 200) end
		end
		local predicates = { is_regular_floor = "isRegularFloor", is_boss = "isBoss", is_final = "isFinal",
			is_run_final = "isRunFinal", is_loop_final = "isLoopFinal", is_safe = "isSafe", is_procedural = "isProcedural" }
		for field, method in pairs(predicates) do
			local value = callOptional(currentLevel, method)
			if value ~= nil then out[field] = value == true end
		end
		return out
	end

	local function getLevelPlan(params)
		if not onlyKeys(params, { offset = true, limit = true }) then
			return invalid("get_level_plan accepts only offset and limit")
		end
		local offset, limit = pageBounds(params, 20, 20)
		if offset == nil then return invalid("offset must be >=0 and limit must be an integer in [1,20]") end
		if not inRun() then
			return { available = false, total = 0, offset = offset, limit = limit, entries = {}, truncated = false }
		end
		local sequence = module("necro.game.level.LevelSequence")
		if sequence == nil then return unavailable("LevelSequence is not available") end
		local total = callOptional(sequence, "getLength")
		if not isFinite(total) or total == 0 then
			return { available = false, total = 0, offset = offset, limit = limit, entries = {}, truncated = false }
		end
		local out = { available = true, total = total, offset = offset, limit = limit, entries = {} }
		local loopID = callOptional(sequence, "getLoopID")
		if isFinite(loopID) then out.loop_id = loopID end
		for i = offset + 1, math.min(total, offset + limit) do
			local entry = callOptional(sequence, "get", i)
			if type(entry) == "table" then
				local rec = {}
				if isFinite(entry.number) then rec.number = entry.number end
				if type(entry.type) == "string" then rec.type = clip(entry.type, 100) end
				for _, field in ipairs({ "zone", "depth", "floor", "boss", "seed" }) do
					if isFinite(entry[field]) then rec[field] = entry[field] end
				end
				if isFinite(entry.loopID) then rec.loop_id = entry.loopID end
				if entry.isFinal ~= nil then rec.is_final = entry.isFinal == true end
				if entry.isLoopFinal ~= nil then rec.is_loop_final = entry.isLoopFinal == true end
				if type(entry.modeID) == "string" then rec.mode_id = clip(entry.modeID, 100)
				elseif isFinite(entry.modeID) then rec.mode_id = entry.modeID end
				out.entries[#out.entries + 1] = rec
			end
		end
		out.truncated = offset + #out.entries < total
		return out
	end

	local function getRunSummary(params)
		if not onlyKeys(params, { scope = true }) then return invalid("get_run_summary accepts only scope") end
		local scope = params.scope
		if scope == nil then scope = "pending" end
		local methods = { pending = "getPendingSummary", decisive = "getDecisiveSummary", final = "getFinalSummary" }
		local method = methods[scope]
		if method == nil then return invalid("scope must be pending, decisive or final") end
		local rs = module("necro.client.RunSummary")
		if rs == nil then return unavailable("RunSummary is not available") end
		local okGet, summary = pcall(rs[method])
		if not okGet then return nil, "internal_error", "RunSummary." .. method .. " failed" end
		if type(summary) ~= "table" then return { available = false, scope = scope } end
		local out = { available = true, scope = scope }
		if isFinite(summary.playerID) then out.player_id = summary.playerID end
		if isFinite(summary.level) then out.level = summary.level end
		if isFinite(summary.turnID) then out.turn_id = summary.turnID end
		if summary.victory ~= nil then out.victory = summary.victory == true end
		if isFinite(summary.duration) then out.duration_seconds = summary.duration end
		if isFinite(summary.score) then out.score = summary.score end
		if type(summary.killerName) == "string" then out.killer_name = clip(summary.killerName, 100) end
		if type(summary.killerType) == "string" then out.killer_type = clip(summary.killerType, 100) end
		return out
	end

	-- dispatch -----------------------------------------------------------------
	local functions = {
		get_music = getMusic,
		get_beat = getBeat,
		get_time_scale = getTimeScale,
		get_autosave = getAutosave,
		get_cutscene = getCutscene,
		skip_cutscene = skipCutscene,
		get_character_select = getCharacterSelect,
		get_chat = getChat,
		get_blocklist = getBlocklist,
		get_session = getSession,
		list_players = getPlayers,
		get_instance = getInstance,
		set_local_coop_count = setLocalCoopCount,
		get_leaderboard_summary = getLeaderboardSummary,
		get_personal_stats = getPersonalStats,
		list_replays = listReplays,
		list_dungeons = listDungeons,
		get_win_streak = getWinStreak,
		list_languages = listLanguages,
		translate = translateText,
		get_menu = getMenu,
		list_mods = listMods,
		get_mod = getMod,
		get_content_availability = getContentAvailability,
		get_level_info = getLevelInfo,
		get_level_plan = getLevelPlan,
		get_run_summary = getRunSummary,
	}
	local handlers = {}
	for method, fn in pairs(functions) do
		handlers[method] = function(id, params, state)
			local result, code, message = fn(params or {})
			if result ~= nil then return result end
			if code ~= nil then return nil, code, message end
			return nil, "internal_error", "reader returned no result"
		end
	end
	return { handlers = handlers }
end

return M
