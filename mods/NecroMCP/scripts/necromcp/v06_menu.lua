-- NecroMCP v0.6 vision-free menu control.
-- Calls only the same entry actions/selectors the open menu would use in its UI.
-- Inert factory: no event registration and no extra tick.
local M = {}

function M.new(ctx)
	local moduleCache = {}
	local function module(name)
		local cached = moduleCache[name]
		if cached ~= nil then
			if cached == false then return nil end
			return cached
		end
		local ok, result = pcall(require, name)
		if ok and type(result) == "table" then moduleCache[name] = result; return result end
		moduleCache[name] = false
		return nil
	end

	local function condition(fn, default)
		if fn == nil then return default end
		if type(fn) == "function" then
			local ok, value = pcall(fn)
			if ok then return value end
			return false
		end
		return fn
	end

	local function validEntry(entry)
		if type(entry) ~= "table" then return false end
		return entry.action ~= nil or entry.textEntry ~= nil
	end

	local function menuAction(params)
		local action = params.action
		if type(action) ~= "string" then return nil, "invalid_params", "action is required and must be a string" end
		for key in pairs(params) do
			if key ~= "action" and key ~= "id" and key ~= "index" then return nil, "invalid_params", "menu_action accepts only action plus id or index for select" end
		end
		local menu = module("necro.menu.Menu")
		if menu == nil then return nil, "api_unavailable", "Menu is not available" end
		local okOpen, isOpen = pcall(menu.isOpen)
		if not okOpen or isOpen ~= true then return nil, "menu_closed", "no menu is open" end
		local current = menu.getCurrent()
		if type(current) ~= "table" then return nil, "menu_closed", "no current menu" end

		if action == "select" then
			local hasID, hasIndex = params.id ~= nil, params.index ~= nil
			if hasID == hasIndex then return nil, "invalid_params", "select requires exactly one of id or index" end
			local index = nil
			if hasIndex then
				index = params.index
				if type(index) ~= "number" or index ~= math.floor(index) or index < 1 or index > #(current.entries or {}) then
					return nil, "invalid_params", "index must be an integer within the current menu entries"
				end
			else
				local wanted = params.id
				for i, entry in ipairs(current.entries or {}) do
					if entry.id == wanted or (entry.id ~= nil and tostring(entry.id) == tostring(wanted)) then index = i; break end
				end
				if index == nil then return nil, "not_found", "no menu entry has that id" end
			end
			local entry = current.entries[index]
			if not validEntry(entry) then return nil, "not_selectable", "menu entry has no action" end
			if condition(entry.selectableIf, true) == false then return nil, "not_selectable", "menu entry is not selectable" end
			menu.setSelection(index, current)
			if type(menu.scrollToTarget) == "function" then pcall(menu.scrollToTarget, current) end
			return { performed = true, action = "select", selection = index, selected_id = entry.id }
		end

		if action == "back" then
			local textActive = menu.isTextEntryActive(current) == true
			if textActive and not current.autoEdit then
				menu.setTextEntryActive(current, false, false)
			else
				local escape = current.escapeAction or menu.close
				local ok, err = pcall(escape)
				if not ok then return nil, "action_failed", tostring(err) end
			end
			return { performed = true, action = "back", menu_open = menu.isOpen() == true, name = menu.getName(menu.getCurrent()) }
		end

		if action ~= "activate" and action ~= "left" and action ~= "right" and action ~= "special" then
			return nil, "invalid_params", "action must be select, activate, left, right, special or back"
		end
		local entry = menu.getSelectedEntry(current)
		if type(entry) ~= "table" then return nil, "not_found", "no selected menu entry" end
		if action == "activate" then
			if not validEntry(entry) then return nil, "not_available", "selected menu entry has no primary action" end
		end
		if condition(entry.enableIf, true) == false then return nil, "entry_disabled", "selected menu entry is disabled" end
		local fn
		if action == "activate" then fn = entry.action
		elseif action == "left" then fn = entry.leftAction
		elseif action == "right" then fn = entry.rightAction
		else fn = entry.specialAction end
		if fn == nil and action == "activate" and entry.textEntry ~= nil then
			menu.toggleTextEntry(current)
			return { performed = true, action = action, menu_open = menu.isOpen() == true, name = menu.getName(menu.getCurrent()) }
		end
		if type(fn) ~= "function" then return nil, "not_available", "selected menu entry has no " .. action .. " action" end
		local ok, err
		if action == "left" or action == "right" then ok, err = pcall(fn, false) else ok, err = pcall(fn) end
		if not ok then return nil, "action_failed", tostring(err) end
		return { performed = true, action = action, menu_open = menu.isOpen() == true, name = menu.getName(menu.getCurrent()) }
	end

	return { handlers = { menu_action = menuAction } }
end

return M
