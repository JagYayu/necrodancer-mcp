local M = {}

function M.new(ctx, protocol, readers)
	local settingsStorage = ctx.settingsStorage
	local settings = ctx.settings
	local isFiniteNumber = readers.isFiniteNumber
	local oneLine = protocol.oneLine

	local SETTINGS_ALLOWLIST = {
		{ name = "music_volume", key = "audio.music.volume" },
		{ name = "sound_volume", key = "audio.sound.volume" },
		{ name = "framerate_limit", key = "display.framerate" },
		{ name = "vsync", key = "display.vsync" },
	}
	local SETTINGS_WRITABLE = { "music_volume", "sound_volume", "vsync" }
	local SETTING_WRITE_RULES = {
		music_volume = { key = "audio.music.volume", kind = "volume" },
		sound_volume = { key = "audio.sound.volume", kind = "volume" },
		vsync = { key = "display.vsync", kind = "bool_choice" },
	}
	local VOLUME_STEP_GRID = 0.05

	local function readAllowlistedSettings()
		local summary = { writable = {}, settings = {} }
		for _, name in ipairs(SETTINGS_WRITABLE) do
			summary.writable[#summary.writable + 1] = name
		end
		for _, entry in ipairs(SETTINGS_ALLOWLIST) do
			summary.settings[#summary.settings + 1] = {
				name = entry.name,
				key = entry.key,
				value = settingsStorage.get(entry.key),
			}
		end
		return summary
	end

	local function isOnVolumeGrid(value)
		local scaled = value / VOLUME_STEP_GRID
		return math.abs(scaled - math.floor(scaled + 0.5)) <= 1e-6
	end

	local function sameSettingValue(rule, a, b)
		if rule.kind == "volume" then
			return isFiniteNumber(a) and isFiniteNumber(b) and math.abs(a - b) <= 1e-9
		end
		return type(a) == type(b) and a == b
	end

	local function checkSettingWriteContract(name, rule)
		if not settingsStorage.isValid(rule.key) or settingsStorage.getScope(rule.key) ~= settings.Scope.USER then
			return nil, "settings_contract", name .. " is not a registered user setting"
		end
		if rule.kind == "volume" then
			if settingsStorage.getType(rule.key) ~= settings.Type.NUMBER then
				return nil, "settings_contract", name .. " is not a registered number setting"
			end
		elseif rule.kind == "bool_choice" then
			if settingsStorage.getType(rule.key) ~= settings.Type.CHOICE then
				return nil, "settings_contract", name .. " is not a registered choice setting"
			end
			local choiceCount = settingsStorage.getChoiceCount(rule.key)
			local hasFalse, hasTrue = false, false
			if type(choiceCount) == "number" then
				for i = 1, choiceCount do
					local choice = settingsStorage.getChoice(rule.key, i)
					local value = nil
					if type(choice) == "table" then value = choice.value end
					if value == false then hasFalse = true end
					if value == true then hasTrue = true end
				end
			end
			if not hasFalse or not hasTrue or choiceCount ~= 2 then
				return nil, "settings_contract", name .. " is not a two-value boolean choice setting"
			end
		else
			return nil, "settings_contract", "unsupported setting write rule"
		end
		return true
	end

	local function validateSettingValue(name, rule, value)
		if rule.kind == "volume" then
			if not isFiniteNumber(value) or value < 0 or value > 1 then
				return nil, "invalid_params", name .. " value must be a finite number in [0,1]"
			end
			if not isOnVolumeGrid(value) then
				return nil, "invalid_params", name .. " value must be on the 0.05 step grid"
			end
			return true
		elseif rule.kind == "bool_choice" then
			if type(value) ~= "boolean" then
				return nil, "invalid_params", name .. " value must be a boolean"
			end
			return true
		end
		return nil, "invalid_params", "unsupported setting write rule"
	end

	local function restoreAllowlistedSetting(rule, previous)
		pcall(settingsStorage.set, rule.key, previous, settings.Layer.LOCAL)
		pcall(settingsStorage.saveToFile)
	end

	local function writeAllowlistedSetting(name, value)
		local rule = SETTING_WRITE_RULES[name]
		if rule == nil then
			return nil, "invalid_params", "name must be exactly: music_volume, sound_volume, vsync"
		end
		local validValue, validateCode, validateMessage = validateSettingValue(name, rule, value)
		if not validValue then
			return nil, validateCode, validateMessage
		end
		local contractOk, contractCode, contractMessage = checkSettingWriteContract(name, rule)
		if not contractOk then
			return nil, contractCode, contractMessage
		end
		local previous = settingsStorage.get(rule.key)
		if not sameSettingValue(rule, previous, previous) then
			return nil, "internal_error", "could not read the previous " .. name .. " value"
		end
		local okSet, setError = pcall(settingsStorage.set, rule.key, value, settings.Layer.LOCAL)
		if not okSet then
			return nil, "internal_error", "settingsStorage.set failed: " .. oneLine(setError, 300)
		end
		local readback = settingsStorage.get(rule.key)
		if not sameSettingValue(rule, readback, value) then
			restoreAllowlistedSetting(rule, previous)
			return nil, "internal_error", name .. " readback did not equal the requested value; restored previous"
		end
		local okSave, saveError = pcall(settingsStorage.saveToFile)
		if not okSave then
			restoreAllowlistedSetting(rule, previous)
			return nil, "internal_error", "settingsStorage.saveToFile failed: " .. oneLine(saveError, 300)
		end
		local finalValue = settingsStorage.get(rule.key)
		if not sameSettingValue(rule, finalValue, value) then
			restoreAllowlistedSetting(rule, previous)
			return nil, "internal_error", name .. " readback after save did not match; restored previous"
		end
		return {
			name = name,
			key = rule.key,
			previous = previous,
			value = finalValue,
			saved = true,
		}
	end

	return {
		readAllowlistedSettings = readAllowlistedSettings,
		validateSettingValue = validateSettingValue,
		writeAllowlistedSetting = writeAllowlistedSetting,
		SETTING_WRITE_RULES = SETTING_WRITE_RULES,
	}
end

return M
