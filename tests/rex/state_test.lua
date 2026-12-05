local M = {}

function M.run(T)
	local state_mod = require("session_sidebar.lib.state")

	T.test("state", "normalizes missing/corrupt persisted data into clean schema v1 defaults", function()
		local s = state_mod.normalize(nil)
		T.assert_eq(s.schema, 1)
		T.assert_table_eq(s.local_origins, {})
		T.assert_table_eq(s.remote_pins, {})
		T.assert_table_eq(s.filters.hosts, {})
		T.assert_table_eq(s.filters.statuses, {})

		local dirty = state_mod.normalize({
			schema = 1,
			pinned_session_id = "session:pin",
			local_origins = {
				["window:1"] = { session_id = "session:api", session_label = "api", pinned_at = 123 },
				["window:bad"] = "corrupt",
			},
			remote_pins = {
				{ host = "build-box", session_id = "session:ci", session_label = "ci", window_id = "window:9", label = "CI" },
				{ host = "" },
			},
			filters = { hosts = { "This Mac", 42 }, statuses = { "blocked", "bogus" } },
		})
		T.assert_eq(dirty.pinned_session_id, "session:pin")
		T.assert_eq(dirty.local_origins["window:1"].session_id, "session:api")
		T.assert_eq(dirty.local_origins["window:bad"], nil)
		T.assert_eq(#dirty.remote_pins, 1)
		T.assert_table_eq(dirty.filters.hosts, { "This Mac" })
		T.assert_table_eq(dirty.filters.statuses, { "blocked" })
	end)

	T.test("state", "saves and reloads state cleanly from disk", function()
		local path = "/tmp/rex-session-sidebar-state-test-" .. tostring(os.time()) .. "-" .. tostring(math.random(100000)) .. ".json"
		local data = state_mod.normalize({
			pinned_session_id = "session:pinned-1",
			local_origins = {
				["window:a"] = { session_id = "session:plat", session_label = "platform", pinned_at = 500 },
			},
			remote_pins = {
				{ host = "dev-server", session_id = "session:sb", session_label = "sandbox", window_id = "window:c", label = "Cache cleanup", cwd = "~/sandbox", msg = "freed 3.1 GB" },
			},
			filters = { hosts = { "This Mac", "build-box" }, statuses = { "blocked", "error" } },
		})

		local ok, err = state_mod.save(path, data)
		T.assert_true(ok, "save succeeds: " .. tostring(err))

		local loaded = state_mod.load(path)
		os.remove(path)

		T.assert_eq(loaded.pinned_session_id, "session:pinned-1")
		T.assert_eq(loaded.local_origins["window:a"].session_label, "platform")
		T.assert_eq(#loaded.remote_pins, 1)
		T.assert_eq(loaded.remote_pins[1].label, "Cache cleanup")
		T.assert_table_eq(loaded.filters.hosts, { "This Mac", "build-box" })
		T.assert_table_eq(loaded.filters.statuses, { "blocked", "error" })
	end)
end

return M
