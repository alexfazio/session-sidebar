-- Example ~/.config/rex/init.lua snippet for Session Sidebar.
-- 1. Link or copy rex/session_sidebar into ~/.config/rex/session_sidebar
-- 2. Add the require() call below to ~/.config/rex/init.lua
-- 3. Run: rex config check && rex config reload

require("session_sidebar").setup({
	-- Optional overrides (defaults shown):
	-- local_host_label = "This Mac",
	-- pinned_label = "★ Pinned",
	-- include_remote_hosts = true,
	-- bind_defaults = true,
	-- enable_mode = true,
	-- keys = {
	--   switcher     = "ctrl+alt+k",
	--   next_waiting = "ctrl+alt+n",
	--   prev_waiting = "ctrl+alt+b",
	--   toggle_pin   = "ctrl+alt+p",
	--   sort         = "ctrl+alt+s",
	--   filter       = "ctrl+alt+f",
	--   move_tab     = "ctrl+alt+m",
	--   close_others = "ctrl+alt+w",
	--   rename_tab   = "ctrl+alt+r",
	--   new_session  = "ctrl+alt+g",
	--   key_mode     = "ctrl+alt+space",
	-- },
})
