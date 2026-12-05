--!strict
-- Seam 2 black-box tests for SessionSidebarCore public snapshot + event -> outputs boundary.

local harness = require("./harness")
local core = require("../tern/lib/core")
local types = require("../tern/lib/types")

type Snapshot = types.Snapshot

local function make_snapshot(overrides: { [string]: any }?): Snapshot
	local snap: Snapshot = {
		now_ms = 1000,
		hosts = {
			{
				id = 1,
				name = "local",
				kind = "local",
				state = "connected",
				current = true,
				sessions = { 10 },
				panes = { 100 },
			},
		},
		sessions = {
			{
				id = 10,
				name = "Main",
				host = 1,
				current = true,
				locked = false,
				tabs = 1,
			},
		},
		tabs = {
			{
				id = 1000,
				session = 10,
				position = 1,
				pane = 100,
				name = nil,
				cwd = "/repo",
				program = "zsh",
				title = "zsh",
				panes = 1,
				busy = false,
			},
		},
		panes = {
			{
				pane = 100,
				tab = 1000,
				title = "zsh",
				cwd = "/repo",
				program = "zsh",
				busy = false,
				kind = "terminal",
				focused = true,
				floating = false,
				parked = false,
				alert = false,
				exited = nil,
				error = nil,
			},
		},
		agents = {},
		focused_pane = 100,
	}
	if overrides ~= nil then
		for k, v in overrides do
			(snap :: any)[k] = v
		end
	end
	return snap
end

local cases: { harness.TestCase } = {
	{
		-- Catches user-visible bug: first-run onboarding toast fails to appear, fails to persist onboarding_shown, or repeats after reload.
		name = "first window_start emits one-shot onboarding info toast and reload does not repeat it",
		fn = function()
			local tjson = harness.new_tern_json()
			local snap = make_snapshot()

			-- Fresh install (nil persisted state)
			local instance = core.new(nil)
			local out1 = instance:handle(snap, { kind = "window_start" })

			harness.assert_eq(out1.persisted_dirty, true, "first window_start marks persisted state dirty")
			harness.assert_eq(#out1.effects, 1, "first window_start emits exactly one effect")
			local eff = out1.effects[1]
			harness.assert_eq(eff.kind, "toast", "onboarding effect is a toast")
			if eff.kind == "toast" then
				harness.assert_eq(eff.level, "info", "onboarding toast uses info level")
				harness.assert_true(
					string.find(eff.text .. " " .. (eff.sub or ""), "Setup widget") ~= nil,
					"onboarding toast points user to Setup widget command"
				)
			end

			-- Persisted JSON must record onboarding_shown = true with empty arrays as []
			local saved = instance:get_persisted_state(tjson.array_tag)
			local encoded = tjson.encode(saved)
			harness.assert_eq(saved.onboarding_shown, true, "onboarding_shown set to true")
			harness.assert_true(string.find(encoded, '"pins":%[%]') ~= nil, "persisted pins stays []")

			-- Second window_start in same instance does not repeat toast
			local out2 = instance:handle(snap, { kind = "window_start" })
			harness.assert_eq(out2.persisted_dirty, false, "second window_start does not dirty persisted state")
			harness.assert_eq(#out2.effects, 0, "second window_start emits no toast")

			-- Fresh instance after plugin reload hydrating saved JSON does not repeat toast
			local reloaded = core.new(tjson.decode(encoded))
			local out3 = reloaded:handle(snap, { kind = "window_start" })
			harness.assert_eq(out3.persisted_dirty, false, "reloaded window_start does not dirty persisted state")
			harness.assert_eq(#out3.effects, 0, "reloaded window_start does not repeat onboarding toast")
		end,
	},
	{
		-- Catches user-visible bug: invoking "Setup widget" from command palette or widget card fails to open Tern's widget editor.
		name = "setup_widget command and widget_action invoke native edit_widgets command",
		fn = function()
			local snap = make_snapshot()
			local instance = core.new({ schema = 1, onboarding_shown = true })

			local cmd_out = instance:handle(snap, { kind = "command", id = "setup_widget" })
			harness.assert_eq(#cmd_out.effects, 1, "setup_widget command emits one effect")
			harness.assert_deep_eq(
				cmd_out.effects[1],
				{ kind = "command", command = "edit_widgets" },
				"setup_widget command triggers edit_widgets"
			)

			-- Filter and Activity cards do not waste a button slot on Setup widget once placed
			local filter_card = cmd_out.filter_widget.card or {}
			local activity_card = cmd_out.activity_widget.card or {}
			for _, card in { filter_card, activity_card } do
				for _, row in card do
					if row.actions ~= nil then
						for _, btn in row.actions do
							harness.assert_true(btn.id ~= "setup_widget", "placed widget cards omit Setup widget clutter")
						end
					end
				end
			end
		end,
	},
	{
		-- Catches user-visible bug: 250 ms reconcile timer triggers unnecessary widget refreshes when nothing changed,
		-- or fails to refresh Filter + Activity widgets when workspace tab/attention state changes.
		name = "two-widget projection updates only on state change, caches O(1) views, and matches Filter + Eye mockup pills",
		fn = function()
			local instance = core.new({ schema = 1, onboarding_shown = true })
			local snap1 = make_snapshot({ now_ms = 1000 })

			local out1 = instance:handle(snap1, { kind = "window_start" })
			harness.assert_eq(out1.widgets_changed, true, "initial snapshot updates widget projections")
			local cached_filter = instance:get_filter_widget_view()
			local cached_activity = instance:get_activity_widget_view()
			harness.assert_eq(out1.filter_widget, cached_filter, "get_filter_widget_view returns cached table")
			harness.assert_eq(out1.activity_widget, cached_activity, "get_activity_widget_view returns cached table")
			harness.assert_eq(cached_filter.icon, "funnel", "Filter widget uses funnel icon")
			harness.assert_eq(cached_filter.text, "", "default Filter pill is compact icon-only")
			harness.assert_eq(cached_filter.command, "plugin.session-sidebar.view_filter_menu", "clicking Filter opens View/Filter menu")
			harness.assert_eq(cached_activity.icon, "eye", "Activity widget uses eye icon")
			harness.assert_eq(cached_activity.text, "", "calm Activity pill is compact icon-only")
			harness.assert_eq(cached_activity.command, "plugin.session-sidebar.toggle_activity", "clicking Eye toggles Activity view")

			-- Identical workspace at later timestamp must not mark widgets_changed
			local snap_same = make_snapshot({ now_ms = 1250 })
			local out2 = instance:handle(snap_same, { kind = "reconcile" })
			harness.assert_eq(out2.widgets_changed, false, "unchanged reconcile tick does not refresh widgets")
			harness.assert_eq(instance:get_filter_widget_view(), cached_filter, "cached filter reference stays identical")
			harness.assert_eq(instance:get_activity_widget_view(), cached_activity, "cached activity reference stays identical")

			-- Workspace gains a second tab and a waiting agent -> Activity Eye pill elevates to warn with waiting count
			local snap_changed = make_snapshot({
				now_ms = 1500,
				tabs = {
					{
						id = 1000,
						session = 10,
						position = 1,
						pane = 100,
						name = "Shell",
						cwd = "/repo",
						program = "zsh",
						title = "zsh",
						panes = 1,
						busy = false,
					},
					{
						id = 1001,
						session = 10,
						position = 2,
						pane = 101,
						name = "Agent",
						cwd = "/repo",
						program = "omp",
						title = "omp",
						panes = 1,
						busy = true,
					},
				},
				panes = {
					{
						pane = 100,
						tab = 1000,
						title = "zsh",
						cwd = "/repo",
						program = "zsh",
						busy = false,
						kind = "terminal",
						focused = true,
						alert = false,
					},
					{
						pane = 101,
						tab = 1001,
						title = "omp",
						cwd = "/repo",
						program = "omp",
						busy = true,
						kind = "agent",
						focused = false,
						alert = false,
					},
				},
				agents = {
					{
						pane = 101,
						command = "omp",
						cwd = "/repo",
						state = "waiting_input",
						last_message = "Need confirmation",
					},
				},
			})

			local out3 = instance:handle(snap_changed, { kind = "reconcile" })
			harness.assert_eq(out3.widgets_changed, true, "waiting agent change triggers widget refresh")
			harness.assert_eq(out3.activity_widget.tone, "warn", "waiting agent elevates Eye pill tone to warn")
			harness.assert_eq(out3.activity_widget.text, "1", "Eye pill shows compact waiting count")
			harness.assert_eq(out3.filter_widget.text, "", "Filter pill stays clean while unfiltered")

			-- Repeat identical waiting snapshot -> stable again
			local out4 = instance:handle(snap_changed, { kind = "reconcile" })
			harness.assert_eq(out4.widgets_changed, false, "steady waiting snapshot stops refreshing")
		end,
	},
	{
		-- Catches user-visible bug: Filter hover card diverges from mockup menu rows or violates Tern WidgetCardRow limits,
		-- or inline Filter buttons fail to mutate Group/Sort/Hosts/Status/Sessions directly in place.
		name = "Filter hover card mirrors mockup menu rows with 1-click inline actions and respects WidgetCardRow limits",
		fn = function()
			local instance = core.new({ schema = 1, onboarding_shown = true })
			local snap = make_snapshot()
			local out = instance:handle(snap, { kind = "window_start" })

			for _, view in { out.filter_widget, out.activity_widget } do
				local card = view.card
				harness.assert_true(card ~= nil and #card > 0, "widget projection includes a hover card")
				if card ~= nil then
					harness.assert_true(#card <= 32, "card row count must not exceed 32")
					for _, row in card do
						harness.assert_true(#row.text <= 200, "row.text <= 200 chars")
						if row.label ~= nil then
							harness.assert_true(#row.label <= 200, "row.label <= 200 chars")
						end
						if row.actions ~= nil then
							harness.assert_true(
								row.id ~= nil and #row.id >= 1 and #row.id <= 64,
								"row with actions must have id of 1..64 chars"
							)
							harness.assert_true(#row.actions <= 3, "row must have at most 3 actions")
							for _, btn in row.actions do
								harness.assert_true(#btn.id >= 1 and #btn.id <= 64, "button id 1..64 chars")
								harness.assert_true(#btn.label >= 1 and #btn.label <= 64, "button label 1..64 chars")
							end
						end
					end
				end
			end

			-- Verify mockup menu row order and active checkmarks in Filter card (zero duplicate value/button labels)
			local fcard = out.filter_widget.card
			harness.assert_true(fcard ~= nil and #fcard >= 6, "Filter card exposes all 6 mockup menu rows")
			if fcard ~= nil then
				harness.assert_eq(fcard[1].label, "Group by", "row 1 is Group by")
				harness.assert_eq(fcard[1].text, "", "row 1 avoids duplicate Host text beside button")
				harness.assert_true(fcard[1].actions ~= nil and fcard[1].actions[1].label == "✓ Host", "active Group by carries checkmark")
				harness.assert_eq(fcard[2].label, "Sort by", "row 2 is Sort by")
				harness.assert_true(fcard[2].actions ~= nil and fcard[2].actions[1].label == "✓ Manual", "active Sort by carries checkmark")
				harness.assert_eq(fcard[3].label, "Hosts", "row 3 is Hosts")
				harness.assert_true(fcard[3].actions ~= nil and fcard[3].actions[1].label == "✓ All", "active Hosts carries checkmark")
				harness.assert_eq(fcard[4].label, "Status", "row 4 is Status")
				harness.assert_eq(fcard[5].label, "Sessions", "row 5 is Sessions")
				harness.assert_eq(fcard[6].label, "Sidebar", "row 6 is Sidebar reset/CSS/search")
			end

			-- Inline 1-click actions mutate state directly without opening a modal picker
			local sort_out = instance:handle(snap, { kind = "widget_action", widget = "filter", row = "sort-by", act = "set_sort:name" })
			harness.assert_eq(sort_out.action_handled, true, "set_sort:name handled inline")
			harness.assert_eq(instance:get_window_view().sort_by, "name", "Sort by switched to name inline")
			harness.assert_eq(sort_out.filter_widget.text, "A–Z", "Filter pill reflects active non-Manual sort")
			harness.assert_eq(#sort_out.effects, 0, "inline sort update needs no modal picker or noisy toast")

			local host_out = instance:handle(snap, { kind = "widget_action", widget = "filter", row = "hosts", act = "hosts_online" })
			harness.assert_eq(host_out.action_handled, true, "hosts_online handled inline")
			harness.assert_eq(instance:get_window_view().hosts_mode, "online", "Hosts switched to online inline")
			harness.assert_eq(host_out.filter_widget.text, "Filtered", "Filter pill shows Filtered when host filter active")

			local col_out = instance:handle(snap, { kind = "widget_action", widget = "filter", row = "sessions", act = "collapse_all" })
			harness.assert_deep_eq(col_out.effects[1], { kind = "command", command = "collapse_all_sessions" }, "inline Collapse invokes native collapse_all_sessions")

			local exp_out = instance:handle(snap, { kind = "widget_action", widget = "filter", row = "sessions", act = "expand_all" })
			harness.assert_deep_eq(exp_out.effects[1], { kind = "command", command = "expand_all_sessions" }, "inline Expand invokes native expand_all_sessions")

			local grp_out = instance:handle(snap, { kind = "widget_action", widget = "filter", row = "sessions", act = "new_group" })
			harness.assert_deep_eq(grp_out.effects[1], { kind = "command", command = "new_session" }, "inline New group invokes native new_session")

			local rst_out = instance:handle(snap, { kind = "widget_action", widget = "filter", row = "defaults", act = "reset_defaults" })
			harness.assert_eq(instance:get_window_view().sort_by, "manual", "Reset restores manual sort")
			harness.assert_eq(instance:get_window_view().hosts_mode, "all", "Reset restores all hosts")
			harness.assert_eq(rst_out.filter_widget.text, "", "Filter pill returns to clean icon-only default")
		end,
	},
}

return cases
