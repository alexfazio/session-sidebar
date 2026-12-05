local M = {}

local VALID_REX_ICONS = {
	document = true, folder = true, branch = true, terminal = true, code = true,
	server = true, database = true, package = true, globe = true, link = true,
	person = true, tag = true, clock = true, star = true, gear = true, plus = true,
}

function M.run(T)
	local model = require("session_sidebar.lib.model")

	T.test("model", "builds Switcher items with pins first, urgency order, offline pin retention, and valid Rex icons only", function()
		local now = 10000
		local snapshot = {
			hosts = {
				{ label = "This Mac", is_local = true, online = true },
				{ label = "build-box", is_local = false, online = true },
				{ label = "dev-server", is_local = false, online = false },
			},
			tabs = {
				{
					host = "This Mac", is_local = true, online = true,
					session_id = "s:pin", session_label = "★ Pinned", is_pinned_session = true,
					window_id = "w:scratch", label = "Scratch shell", cwd = "~/platform", app = "zsh",
					status = { state = "idle", msg = "Idle at prompt", updated_at_epoch = now - 2520 },
				},
				{
					host = "This Mac", is_local = true, online = true,
					session_id = "s:plat", session_label = "platform", is_pinned_session = false,
					window_id = "w:api", label = "API fix", cwd = "~/platform", app = "claude",
					status = { state = "blocked", msg = "Keep old endpoint?", updated_at_epoch = now - 120 },
				},
				{
					host = "build-box", is_local = false, online = true,
					session_id = "s:ci", session_label = "platform", is_pinned_session = false,
					window_id = "w:ci", label = "CI migration", cwd = "~/platform", app = "claude",
					status = { state = "error", msg = "3 tests failed", updated_at_epoch = now - 480 },
				},
			},
		}
		local persisted = {
			remote_pins = {
				{ host = "dev-server", session_id = "s:sb", session_label = "sandbox", window_id = "w:cache", label = "Cache cleanup", cwd = "~/sandbox", msg = "freed 3.1 GB" },
			},
			filters = { hosts = {}, statuses = {} },
		}

		local items = model.build_switcher_items(snapshot, persisted, now)
		T.assert_eq(#items, 4, "3 live tabs + 1 offline pinned tab retained")
		-- Pinned items come first (local pin + offline remote pin)
		T.assert_true(items[1].title:find("Scratch shell", 1, true) ~= nil, "local pin first")
		T.assert_true(items[2].title:find("Cache cleanup", 1, true) ~= nil, "offline remote pin retained in pinned band")
		T.assert_true(items[2].subtitle:find("offline", 1, true) ~= nil, "offline cue shown in subtitle")
		-- Next come non-pinned in urgency order: blocked -> error
		T.assert_true(items[3].title:find("API fix", 1, true) ~= nil, "blocked before error")
		T.assert_true(items[4].title:find("CI migration", 1, true) ~= nil, "error after blocked")

		for _, it in ipairs(items) do
			T.assert_true(VALID_REX_ICONS[it.icon] == true, "icon must be valid Rex icon: " .. tostring(it.icon))
			T.assert_true(it.subtitle:find("\n", 1, true) == nil, "subtitle has no newlines")
		end
	end)

	T.test("model", "applies Host and Status filters cleanly to Switcher items", function()
		local now = 10000
		local snapshot = {
			hosts = {
				{ label = "This Mac", is_local = true, online = true },
				{ label = "build-box", is_local = false, online = true },
			},
			tabs = {
				{ host = "This Mac", session_id = "s1", session_label = "api", window_id = "w1", label = "API", status = { state = "blocked", updated_at_epoch = now - 60 } },
				{ host = "build-box", session_id = "s2", session_label = "ci", window_id = "w2", label = "CI", status = { state = "error", updated_at_epoch = now - 60 } },
				{ host = "build-box", session_id = "s3", session_label = "rel", window_id = "w3", label = "Nightly", status = { state = "done", updated_at_epoch = now - 60 } },
			},
		}
		local items = model.build_switcher_items(snapshot, {
			remote_pins = {},
			filters = { hosts = { "build-box" }, statuses = { "error" } },
		}, now)
		T.assert_eq(#items, 1)
		T.assert_true(items[1].title:find("CI", 1, true) ~= nil)
	end)

	T.test("model", "plans minimal session.move and session.move_window reorder steps preserving Pinned at index 1", function()
		local sessions = {
			{ session_id = "s:docs", label = "docs" },
			{ session_id = "s:pin", label = "★ Pinned" },
			{ session_id = "s:api", label = "api" },
		}
		local tabs_by_sess = {
			["s:docs"] = { { status = { state = "idle" } } },
			["s:pin"]  = { { status = { state = "idle" } } },
			["s:api"]  = { { status = { state = "blocked" } } },
		}
		local desired_wait, moves_wait = model.plan_session_sort(sessions, tabs_by_sess, "waiting_first", "s:pin")
		T.assert_table_eq(desired_wait, { "s:pin", "s:api", "s:docs" })
		T.assert_true(#moves_wait > 0, "emits session.move calls when out of order")

		local desired_az = model.plan_session_sort(sessions, tabs_by_sess, "name", "s:pin")
		T.assert_table_eq(desired_az, { "s:pin", "s:api", "s:docs" })

		-- Window sort by urgency and name
		local wins = {
			{ window_id = "w:z", label = "Zsh", status = { state = "idle", updated_at_epoch = 10 } },
			{ window_id = "w:a", label = "Alpha", status = { state = "done", updated_at_epoch = 20 } },
			{ window_id = "w:m", label = "Migration", status = { state = "blocked", updated_at_epoch = 30 } },
		}
		local urg_order = model.plan_window_sort(wins, "urgency")
		T.assert_table_eq(urg_order, { "w:m", "w:a", "w:z" })
		local az_order = model.plan_window_sort(wins, "name")
		T.assert_table_eq(az_order, { "w:a", "w:m", "w:z" })
	end)

	T.test("model", "classifies blocked and working sibling tabs as risky for guarded close_other_tabs", function()
		local wins = {
			{ window_id = "w:cur", label = "Current", status = { state = "idle" } },
			{ window_id = "w:wait", label = "API", status = { state = "blocked" } },
			{ window_id = "w:work", label = "Tests", status = { state = "working" } },
			{ window_id = "w:idle", label = "Shell", status = { state = "idle" } },
		}
		local siblings, risky = model.classify_close_others(wins, "w:cur")
		T.assert_eq(#siblings, 3)
		T.assert_eq(#risky, 2)
	end)
end

return M
