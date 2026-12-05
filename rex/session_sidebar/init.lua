-- Session Sidebar for Rex (pure ~/.config/rex/init.lua module, zero extra panes).
-- Usage in ~/.config/rex/init.lua:
--   require("session_sidebar").setup()

local pkg = ...
local base = (type(pkg) == "string" and pkg ~= "") and pkg or "session_sidebar"
local actions_mod = require(base .. ".lib.actions")

local M = {}

M.DEFAULT_KEYS = {
	switcher      = "ctrl+alt+k",
	next_waiting  = "ctrl+alt+n",
	prev_waiting  = "ctrl+alt+b",
	toggle_pin    = "ctrl+alt+p",
	sort          = "ctrl+alt+s",
	filter        = "ctrl+alt+f",
	move_tab      = "ctrl+alt+m",
	close_others  = "ctrl+alt+w",
	rename_tab    = "ctrl+alt+r",
	new_session   = "ctrl+alt+g",
	key_mode      = "ctrl+alt+space",
}

local function merge_keys(user_keys)
	local out = {}
	for k, v in pairs(M.DEFAULT_KEYS) do
		out[k] = v
	end
	if type(user_keys) == "table" then
		for k, v in pairs(user_keys) do
			out[k] = v
		end
	end
	return out
end

function M.setup(opts)
	opts = opts or {}
	local rex_api = opts.rex or _G.rex
	if type(rex_api) ~= "table" then
		error("session_sidebar.setup() must be called inside Rex init.lua or with opts.rex", 2)
	end

	local h = actions_mod.new(rex_api, opts)
	local cat = opts.category or "Session Sidebar"

	rex_api.action({
		name = "session_sidebar_switcher",
		title = "Session Sidebar: Switcher & 5-Field Search…",
		description = "Search and jump across all hosts with pinned tabs first and 2-line OSC 7501 status.",
		category = cat,
		keywords = "sidebar switcher search jump pins hosts status",
		args = { item_id = "string?" },
		run = function(ctx, args) return h.switcher(ctx, args) end,
	})

	rex_api.action({
		name = "session_sidebar_next_waiting",
		title = "Session Sidebar: Next Waiting Session",
		description = "Jump oldest-first to the next Blocked or Failed tab across all hosts.",
		category = cat,
		keywords = "sidebar waiting blocked failed next attention triage",
		run = function(ctx) return h.next_waiting(ctx) end,
	})

	rex_api.action({
		name = "session_sidebar_prev_waiting",
		title = "Session Sidebar: Previous Waiting Session",
		description = "Step backward through Blocked and Failed tabs across all hosts.",
		category = cat,
		keywords = "sidebar waiting blocked failed previous attention triage",
		run = function(ctx) return h.prev_waiting(ctx) end,
	})

	rex_api.action({
		name = "session_sidebar_toggle_pin",
		title = "Session Sidebar: Pin / Unpin Active Tab",
		description = "Move same-host tab into/out of top ★ Pinned session, or pin remote tabs in Switcher.",
		category = cat,
		keywords = "sidebar pin unpin star top",
		run = function(ctx) return h.toggle_pin(ctx) end,
	})

	rex_api.action({
		name = "session_sidebar_sort",
		title = "Session Sidebar: Sort Native Sidebar…",
		description = "Reorder real Rex sessions (session.move) or tabs (session.move_window).",
		category = cat,
		keywords = "sidebar sort order sessions tabs urgency name",
		args = { mode = "string?" },
		run = function(ctx, args) return h.sort(ctx, args) end,
	})

	rex_api.action({
		name = "session_sidebar_filter",
		title = "Session Sidebar: Filter Switcher (Hosts & Status)…",
		description = "Multi-select Hosts and Statuses for the Switcher picker.",
		category = cat,
		keywords = "sidebar filter hosts status picker",
		run = function(ctx) return h.filter(ctx) end,
	})

	rex_api.action({
		name = "session_sidebar_reset_filters",
		title = "Session Sidebar: Reset Switcher Filters",
		description = "Clear saved Host and Status filters for the Switcher picker.",
		category = cat,
		keywords = "sidebar reset clear filter",
		run = function() return h.reset_filters() end,
	})

	rex_api.action({
		name = "session_sidebar_move_tab",
		title = "Session Sidebar: Move Tab to Session…",
		description = "Transfer the active tab (with live panes and scrollback) to another same-host session.",
		category = cat,
		keywords = "sidebar move transfer tab session",
		args = { to_session_id = "string?" },
		run = function(ctx, args) return h.move_tab(ctx, args) end,
	})

	rex_api.action({
		name = "session_sidebar_close_others",
		title = "Session Sidebar: Close Other Tabs (Guarded)",
		description = "Close sibling tabs, asking for confirmation if any sibling is Blocked or Working.",
		category = cat,
		keywords = "sidebar close other tabs guard",
		args = { force = "boolean?" },
		run = function(ctx, args) return h.close_others(ctx, args) end,
	})

	rex_api.action({
		name = "session_sidebar_rename_tab",
		title = "Session Sidebar: Rename Active Tab…",
		description = "Rename the active Rex tab using rex.ui.input.",
		category = cat,
		keywords = "sidebar rename tab title",
		args = { label = "string?" },
		run = function(ctx, args) return h.rename_tab(ctx, args) end,
	})

	rex_api.action({
		name = "session_sidebar_new_session",
		title = "Session Sidebar: New Group / Session…",
		description = "Create a new Rex session and switch to it.",
		category = cat,
		keywords = "sidebar new session group create",
		args = { label = "string?" },
		run = function(ctx, args) return h.new_session(ctx, args) end,
	})

	if opts.bind_defaults ~= false and type(rex_api.bind) == "function" then
		local keys = merge_keys(opts.keys)
		local bind_map = {
			switcher     = "session_sidebar_switcher",
			next_waiting = "session_sidebar_next_waiting",
			prev_waiting = "session_sidebar_prev_waiting",
			toggle_pin   = "session_sidebar_toggle_pin",
			sort         = "session_sidebar_sort",
			filter       = "session_sidebar_filter",
			move_tab     = "session_sidebar_move_tab",
			close_others = "session_sidebar_close_others",
			rename_tab   = "session_sidebar_rename_tab",
			new_session  = "session_sidebar_new_session",
		}
		for slot, action_name in pairs(bind_map) do
			local k = keys[slot]
			if type(k) == "string" and k ~= "" then
				rex_api.bind(k, action_name)
			end
		end

		local mode_name = opts.mode_name or "sidebar"
		if opts.enable_mode ~= false and type(rex_api.mode) == "function" then
			rex_api.mode(mode_name, { exclusive = true })
			if type(keys.key_mode) == "string" and keys.key_mode ~= "" then
				rex_api.bind(keys.key_mode, "client.mode.enter", { name = mode_name, once = true })
			end
			rex_api.bind(mode_name .. "/k", "session_sidebar_switcher")
			rex_api.bind(mode_name .. "/n", "session_sidebar_next_waiting")
			rex_api.bind(mode_name .. "/b", "session_sidebar_prev_waiting")
			rex_api.bind(mode_name .. "/p", "session_sidebar_toggle_pin")
			rex_api.bind(mode_name .. "/s", "session_sidebar_sort")
			rex_api.bind(mode_name .. "/f", "session_sidebar_filter")
			rex_api.bind(mode_name .. "/m", "session_sidebar_move_tab")
			rex_api.bind(mode_name .. "/w", "session_sidebar_close_others")
			rex_api.bind(mode_name .. "/r", "session_sidebar_rename_tab")
			rex_api.bind(mode_name .. "/g", "session_sidebar_new_session")
			rex_api.bind(mode_name .. "/e", "client.sidebar.activity.toggle")
			rex_api.bind(mode_name .. "/1", "client.sidebar.activity.by_priority")
			rex_api.bind(mode_name .. "/2", "client.sidebar.activity.by_session")
			rex_api.bind(mode_name .. "/c", "session.collapse_others")
			rex_api.bind(mode_name .. "/u", "client.tab.unread")
			rex_api.bind(mode_name .. "/escape", "client.mode.exit")
		end
	end

	return h
end

return M
