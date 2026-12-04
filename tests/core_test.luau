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

			local act_out = instance:handle(snap, { kind = "widget_action", row = "footer", act = "setup_widget" })
			harness.assert_eq(#act_out.effects, 1, "setup_widget widget_action emits one effect")
			harness.assert_deep_eq(
				act_out.effects[1],
				{ kind = "command", command = "edit_widgets" },
				"setup_widget widget_action triggers edit_widgets"
			)
		end,
	},
	{
		-- Catches user-visible bug: 250 ms reconcile timer triggers unnecessary widget refreshes when nothing changed,
		-- or fails to refresh when workspace tab/attention state changes.
		name = "widget projection updates only when projected state changes and caches O(1) view",
		fn = function()
			local instance = core.new({ schema = 1, onboarding_shown = true })
			local snap1 = make_snapshot({ now_ms = 1000 })

			local out1 = instance:handle(snap1, { kind = "window_start" })
			harness.assert_eq(out1.widget_changed, true, "initial snapshot updates widget projection")
			local cached_ref = instance:get_widget_view()
			harness.assert_eq(out1.widget, cached_ref, "get_widget_view returns cached projection table")
			harness.assert_true(string.find(cached_ref.text, "1") ~= nil, "pill reflects 1 tab/session: " .. cached_ref.text)

			-- Identical workspace at later timestamp must not mark widget_changed
			local snap_same = make_snapshot({ now_ms = 1250 })
			local out2 = instance:handle(snap_same, { kind = "reconcile" })
			harness.assert_eq(out2.widget_changed, false, "unchanged reconcile tick does not refresh widget")
			harness.assert_eq(instance:get_widget_view(), cached_ref, "cached table reference stays identical")

			-- Workspace gains a second tab and a waiting agent -> widget MUST change and elevate tone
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
			harness.assert_eq(out3.widget_changed, true, "waiting agent change triggers widget refresh")
			harness.assert_eq(out3.widget.tone, "warn", "waiting agent elevates widget pill tone to warn")
			harness.assert_true(
				string.find(out3.widget.text, "1") ~= nil,
				"widget pill text shows waiting count: " .. out3.widget.text
			)

			-- Repeat identical waiting snapshot -> stable again
			local out4 = instance:handle(snap_changed, { kind = "reconcile" })
			harness.assert_eq(out4.widget_changed, false, "steady waiting snapshot stops refreshing")
		end,
	},
	{
		-- Catches user-visible bug: Tern silently drops hover-card rows that violate 32-row, 200-char, or 3-action bounds.
		name = "projected widget hover card respects Tern WidgetCardRow limits and includes Setup widget action",
		fn = function()
			local instance = core.new({ schema = 1, onboarding_shown = true })
			local out = instance:handle(make_snapshot(), { kind = "window_start" })
			local card = out.widget.card
			harness.assert_true(card ~= nil and #card > 0, "widget projection includes a hover card")
			if card ~= nil then
				harness.assert_true(#card <= 32, "card row count must not exceed 32")
				local saw_setup_action = false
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
							if btn.id == "setup_widget" then
								saw_setup_action = true
							end
						end
					end
				end
				harness.assert_true(saw_setup_action, "card exposes a Setup widget button action")
			end
		end,
	},
}

return cases
