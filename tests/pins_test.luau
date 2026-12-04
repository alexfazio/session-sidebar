--!strict
-- Seam 2 black-box tests for Pinned sessions lifecycle, composite-key restart matching,
-- offline-host retention, Layer 2 sidebar-shape CSS golden output, kill-switch, and Layer 1 fallback.

local fs = require("@lune/fs")
local harness = require("./harness")
local core = require("../tern/lib/core")
local types = require("../tern/lib/types")

type Snapshot = types.Snapshot
type HostState = types.HostState
type HostSnapshot = types.HostSnapshot
type SessionSnapshot = types.SessionSnapshot
type TabSnapshot = types.TabSnapshot
type PaneSnapshot = types.PaneSnapshot
type WidgetCardRowView = types.WidgetCardRowView

local function make_multi_session_snapshot(overrides: { [string]: any }?): Snapshot
	local snap: Snapshot = {
		now_ms = 2000,
		hosts = {
			{
				id = 1,
				name = "local",
				kind = "local",
				state = "connected",
				current = true,
				sessions = { 10, 20 },
				panes = { 100, 101, 200, 201 },
			},
		},
		sessions = {
			{
				id = 10,
				name = "Default",
				host = 1,
				current = false,
				locked = false,
				tabs = 2,
			},
			{
				id = 20,
				name = "Beta",
				host = 1,
				current = true,
				locked = false,
				tabs = 2,
			},
		},
		tabs = {
			{
				id = 1000,
				session = 10,
				position = 1,
				pane = 100,
				name = "Alpha-1",
				cwd = "/repo/alpha",
				program = "zsh",
				title = "Alpha-1",
				panes = 1,
				busy = false,
			},
			{
				id = 1001,
				session = 10,
				position = 2,
				pane = 101,
				name = "Alpha-2",
				cwd = "/repo/alpha",
				program = "omp",
				title = "Alpha-2",
				panes = 1,
				busy = false,
			},
			{
				id = 2000,
				session = 20,
				position = 1,
				pane = 200,
				name = "Beta-1",
				cwd = "/repo/beta",
				program = "zsh",
				title = "Beta-1",
				panes = 1,
				busy = false,
			},
			{
				id = 2001,
				session = 20,
				position = 2,
				pane = 201,
				name = "Beta-2",
				cwd = "/repo/beta",
				program = "omp",
				title = "Beta-2",
				panes = 1,
				busy = false,
			},
		},
		panes = {
			{ pane = 100, tab = 1000, title = "Alpha-1", cwd = "/repo/alpha", program = "zsh", busy = false, kind = "terminal", focused = false },
			{ pane = 101, tab = 1001, title = "Alpha-2", cwd = "/repo/alpha", program = "omp", busy = false, kind = "agent", focused = false },
			{ pane = 200, tab = 2000, title = "Beta-1", cwd = "/repo/beta", program = "zsh", busy = false, kind = "terminal", focused = false },
			{ pane = 201, tab = 2001, title = "Beta-2", cwd = "/repo/beta", program = "omp", busy = false, kind = "agent", focused = true },
		},
		agents = {},
		focused_pane = 201,
	}
	if overrides ~= nil then
		for k, v in overrides do
			(snap :: any)[k] = v
		end
	end
	return snap
end

local function with_focus(snap: Snapshot, focused_pane: number): Snapshot
	local panes: { PaneSnapshot } = {}
	for _, p in snap.panes do
		table.insert(panes, {
			pane = p.pane,
			tab = p.tab,
			title = p.title,
			cwd = p.cwd,
			program = p.program,
			busy = p.busy,
			kind = p.kind,
			focused = p.pane == focused_pane,
			floating = p.floating,
			parked = p.parked,
			alert = p.alert,
			exited = p.exited,
			error = p.error,
		})
	end
	return {
		now_ms = snap.now_ms + 50,
		hosts = snap.hosts,
		sessions = snap.sessions,
		tabs = snap.tabs,
		panes = panes,
		agents = snap.agents,
		focused_pane = focused_pane,
	}
end

local cases: { harness.TestCase } = {
	{
		-- Catches user-visible bug: pinning tabs fails to append in manual order, unpinning fails,
		-- or packed window-local slot IDs leak into tern.kv.
		name = "toggle_pin appends new pins at end, unpins cleanly, and persists composite keys without slot IDs",
		fn = function()
			local tjson = harness.new_tern_json()
			local instance = core.new({ schema = 1, onboarding_shown = true })
			local snap = make_multi_session_snapshot()

			-- Pin Beta-2 first
			local out1 = instance:handle(snap, { kind = "command", id = "toggle_pin" })
			harness.assert_eq(out1.persisted_dirty, true, "pinning marks persisted state dirty")
			harness.assert_eq(out1.sidebar_shape_css_changed, true, "pinning updates sidebar-shape CSS")
			harness.assert_true(string.find(out1.sidebar_shape_css, 'data%-pane="201"') ~= nil, "CSS lifts Beta-2 pane 201")

			-- Focus Alpha-2 and pin second -> must append after Beta-2
			local snap_a2 = with_focus(snap, 101)
			local out2 = instance:handle(snap_a2, { kind = "command", id = "toggle_pin" })
			harness.assert_eq(out2.persisted_dirty, true, "second pin marks persisted state dirty")

			local saved = instance:get_persisted_state(tjson.array_tag)
			harness.assert_eq(#saved.pins, 2, "two tabs pinned")
			harness.assert_eq(saved.pins[1].key.tab_name, "Beta-2", "first pin stays Beta-2")
			harness.assert_eq(saved.pins[2].key.tab_name, "Alpha-2", "new pin appends at end as Alpha-2")

			-- Serialized JSON must contain zero packed slot numbers or slot field names
			local encoded = tjson.encode(saved)
			harness.assert_true(string.find(encoded, "2001") == nil, "tab id 2001 must not appear in kv JSON: " .. encoded)
			harness.assert_true(string.find(encoded, "1001") == nil, "tab id 1001 must not appear in kv JSON: " .. encoded)
			harness.assert_true(string.find(encoded, '"pane"') == nil, "pane field must not appear in kv JSON: " .. encoded)
			harness.assert_true(string.find(encoded, '"tab_id"') == nil, "tab_id field must not appear in kv JSON: " .. encoded)

			-- CSS order places Beta-2 (-9000) before Alpha-2 (-8999)
			local pos_b2 = string.find(out2.sidebar_shape_css, 'data%-pane="201"')
			local pos_a2 = string.find(out2.sidebar_shape_css, 'data%-pane="101"')
			harness.assert_true(pos_b2 ~= nil and pos_a2 ~= nil, "both pinned panes present in CSS")
			harness.assert_true(string.find(out2.sidebar_shape_css, "order: %-9000;") ~= nil, "first pin gets order -9000")
			harness.assert_true(string.find(out2.sidebar_shape_css, "order: %-8999;") ~= nil, "second pin gets order -8999")

			-- Toggle pin again on Alpha-2 -> unpins it, leaving only Beta-2
			local out3 = instance:handle(snap_a2, { kind = "command", id = "toggle_pin" })
			harness.assert_eq(out3.persisted_dirty, true, "unpinning marks persisted state dirty")
			local saved3 = instance:get_persisted_state(tjson.array_tag)
			harness.assert_eq(#saved3.pins, 1, "one pin remains after unpin")
			harness.assert_eq(saved3.pins[1].key.tab_name, "Beta-2", "Beta-2 remains pinned")
			harness.assert_true(string.find(out3.sidebar_shape_css, 'data%-pane="101"') == nil, "unpinned pane removed from CSS")
		end,
	},
	{
		-- Catches user-visible bug: move_pinned_up/down or move_tab_left/right override fails to reorder pinned tabs
		-- or swallows native tab movement when the focused tab is unpinned.
		name = "move_pinned_up/down and move_tab_left/right override reorder pinned tabs and delegate for unpinned",
		fn = function()
			local instance = core.new({ schema = 1, onboarding_shown = true })
			local snap = make_multi_session_snapshot()

			-- Pin Beta-2 (#1), Alpha-2 (#2), Alpha-1 (#3)
			instance:handle(snap, { kind = "command", id = "toggle_pin" })
			instance:handle(with_focus(snap, 101), { kind = "command", id = "toggle_pin" })
			instance:handle(with_focus(snap, 100), { kind = "command", id = "toggle_pin" })

			-- Move Alpha-1 (#3) up via command -> order becomes Beta-2, Alpha-1, Alpha-2
			local out_up = instance:handle(with_focus(snap, 100), { kind = "command", id = "move_pinned_up" })
			harness.assert_eq(out_up.persisted_dirty, true, "move_pinned_up persists new order")
			local pins1 = instance:get_persisted_state().pins
			harness.assert_eq(pins1[1].key.tab_name, "Beta-2", "pin #1 unchanged")
			harness.assert_eq(pins1[2].key.tab_name, "Alpha-1", "Alpha-1 moved up to #2")
			harness.assert_eq(pins1[3].key.tab_name, "Alpha-2", "Alpha-2 shifted down to #3")

			-- Move Alpha-1 (#2) down via command -> order returns to Beta-2, Alpha-2, Alpha-1
			local out_down = instance:handle(with_focus(snap, 100), { kind = "command", id = "move_pinned_down" })
			harness.assert_eq(out_down.persisted_dirty, true, "move_pinned_down persists new order")
			local pins2 = instance:get_persisted_state().pins
			harness.assert_eq(pins2[2].key.tab_name, "Alpha-2", "Alpha-2 back at #2")
			harness.assert_eq(pins2[3].key.tab_name, "Alpha-1", "Alpha-1 back at #3")

			-- Override move_tab_left while focused on pinned Alpha-1 (#3) -> handles & moves to #2
			local ov_left = instance:handle(with_focus(snap, 100), { kind = "override", id = "move_tab_left" })
			harness.assert_eq(ov_left.override_handled, true, "move_tab_left override handles pinned tab")
			harness.assert_eq(instance:get_persisted_state().pins[2].key.tab_name, "Alpha-1", "Alpha-1 moved to #2")

			-- Override move_tab_right while focused on pinned Alpha-1 (#2) -> handles & moves to #3
			local ov_right = instance:handle(with_focus(snap, 100), { kind = "override", id = "move_tab_right" })
			harness.assert_eq(ov_right.override_handled, true, "move_tab_right override handles pinned tab")
			harness.assert_eq(instance:get_persisted_state().pins[3].key.tab_name, "Alpha-1", "Alpha-1 moved back to #3")

			-- Override move_tab_left/right on UNPINNED Beta-1 (pane 200) -> returns override_handled = false
			local ov_unpinned_l = instance:handle(with_focus(snap, 200), { kind = "override", id = "move_tab_left" })
			local ov_unpinned_r = instance:handle(with_focus(snap, 200), { kind = "override", id = "move_tab_right" })
			harness.assert_eq(ov_unpinned_l.override_handled, false, "move_tab_left delegates to native Tern for unpinned tab")
			harness.assert_eq(ov_unpinned_r.override_handled, false, "move_tab_right delegates to native Tern for unpinned tab")
		end,
	},
	{
		-- Catches user-visible bug: collapsing Pinned loses pins or leaves them visible, or Unpin all fails to clear CSS and KV.
		name = "toggle_pinned_collapsed hides and restores pinned rows without losing them, and unpin_all clears everything",
		fn = function()
			local tjson = harness.new_tern_json()
			local instance = core.new({ schema = 1, onboarding_shown = true })
			local snap = make_multi_session_snapshot()

			instance:handle(snap, { kind = "command", id = "toggle_pin" })
			instance:handle(with_focus(snap, 101), { kind = "command", id = "toggle_pin" })

			-- Collapse Pinned
			local out_col = instance:handle(snap, { kind = "command", id = "toggle_pinned_collapsed" })
			harness.assert_eq(out_col.persisted_dirty, true, "collapse persists pinned_collapsed=true")
			harness.assert_eq(instance:get_persisted_state().pinned_collapsed, true, "pinned_collapsed is true")
			harness.assert_eq(#instance:get_persisted_state().pins, 2, "collapsing keeps both pins")
			harness.assert_true(string.find(out_col.sidebar_shape_css, "display: none;") ~= nil, "collapsed CSS hides pinned rows")
			harness.assert_true(string.find(out_col.sidebar_shape_css, 'content: "PINNED"') == nil, "collapsed CSS hides PINNED heading")

			-- Widget card hides individual pin rows while collapsed, showing Expand action
			local card_col = out_col.widget.card
			harness.assert_true(card_col ~= nil, "card present when collapsed")
			if card_col ~= nil then
				local has_pin_item_row = false
				local has_expand_btn = false
				for _, r in card_col do
					if r.id ~= nil and string.sub(r.id, 1, 4) == "pin:" then
						has_pin_item_row = true
					end
					if r.actions ~= nil then
						for _, a in r.actions do
							if a.id == "toggle_pinned_collapsed" and a.label == "Expand" then
								has_expand_btn = true
							end
						end
					end
				end
				harness.assert_eq(has_pin_item_row, false, "collapsed card omits individual pinned rows")
				harness.assert_eq(has_expand_btn, true, "collapsed card offers Expand button")
			end

			-- Expand Pinned again
			local out_exp = instance:handle(snap, { kind = "command", id = "toggle_pinned_collapsed" })
			harness.assert_eq(instance:get_persisted_state().pinned_collapsed, false, "pinned_collapsed restored to false")
			harness.assert_true(string.find(out_exp.sidebar_shape_css, "order: %-9000;") ~= nil, "expanded CSS lifts pinned rows again")

			-- Unpin all
			local out_clear = instance:handle(snap, { kind = "command", id = "unpin_all" })
			harness.assert_eq(out_clear.persisted_dirty, true, "unpin_all dirties persisted state")
			harness.assert_eq(out_clear.sidebar_shape_css, "", "unpin_all clears sidebar-shape CSS to empty string")
			local encoded = tjson.encode(instance:get_persisted_state(tjson.array_tag))
			harness.assert_true(string.find(encoded, '"pins":%[%]') ~= nil, "unpin_all serializes pins as []")
		end,
	},
	{
		-- Catches user-visible bug: closing a pinned tab on a connected host leaves a stale ghost pin in tern.kv.
		name = "tab_closed on connected host automatically prunes closed tab pin from tern.kv",
		fn = function()
			local tjson = harness.new_tern_json()
			local instance = core.new({ schema = 1, onboarding_shown = true })
			local snap = make_multi_session_snapshot()

			-- Pin Beta-2 (tab 2001) and Alpha-2 (tab 1001)
			instance:handle(snap, { kind = "command", id = "toggle_pin" })
			instance:handle(with_focus(snap, 101), { kind = "command", id = "toggle_pin" })
			harness.assert_eq(#instance:get_persisted_state().pins, 2, "two pins active before close")

			-- Close tab 2001 (Beta-2) on connected local host: tab 2001 is already removed from snapshot.tabs
			local tabs_after: { TabSnapshot } = {}
			for _, t in snap.tabs do
				if t.id ~= 2001 then
					table.insert(tabs_after, t)
				end
			end
			local panes_after: { PaneSnapshot } = {}
			for _, p in snap.panes do
				if p.tab ~= 2001 then
					table.insert(panes_after, p)
				end
			end
			local snap_after = make_multi_session_snapshot({
				now_ms = 2300,
				tabs = tabs_after,
				panes = panes_after,
				focused_pane = 200,
			})

			local out_close = instance:handle(snap_after, { kind = "tab_closed", tab = 2001 })
			harness.assert_eq(out_close.persisted_dirty, true, "tab_closed on connected host marks persisted dirty")
			harness.assert_eq(out_close.sidebar_shape_css_changed, true, "CSS removes pruned pin")
			harness.assert_true(string.find(out_close.sidebar_shape_css, 'data%-pane="201"') == nil, "closed pane absent from CSS")

			local saved = instance:get_persisted_state(tjson.array_tag)
			harness.assert_eq(#saved.pins, 1, "closed tab pin pruned cleanly")
			harness.assert_eq(saved.pins[1].key.tab_name, "Alpha-2", "surviving pin stays Alpha-2")
		end,
	},
	{
		-- Catches user-visible bug: transient network drops (failed, stalled, reconnecting, connecting)
		-- erase remote pins or stop rendering them dimmed until reconnect.
		name = "offline hosts (failed, stalled, reconnecting, connecting) retain pins dimmed without pruning and re-match on reconnect",
		fn = function()
			local function make_remote_snap(remote_state: HostState, include_remote_tabs: boolean, remote_tab_id: number, remote_pane_id: number): Snapshot
				local tabs: { TabSnapshot } = {
					{
						id = 1000,
						session = 10,
						position = 1,
						pane = 100,
						name = "Local-1",
						cwd = "/repo",
						program = "zsh",
						title = "Local-1",
						panes = 1,
						busy = false,
					},
				}
				local panes: { PaneSnapshot } = {
					{ pane = 100, tab = 1000, title = "Local-1", cwd = "/repo", program = "zsh", busy = false, kind = "terminal", focused = not include_remote_tabs },
				}
				local sessions: { SessionSnapshot } = {
					{ id = 10, name = "Main", host = 1, current = not include_remote_tabs, locked = false, tabs = 1 },
					{ id = 20, name = "Infra", host = 2, current = include_remote_tabs, locked = false, tabs = if include_remote_tabs then 1 else 0 },
				}
				if include_remote_tabs then
					table.insert(tabs, {
						id = remote_tab_id,
						session = 20,
						position = 1,
						pane = remote_pane_id,
						name = "Deploy",
						cwd = "/srv/infra",
						program = "omp",
						title = "Deploy",
						panes = 1,
						busy = false,
					})
					table.insert(panes, {
						pane = remote_pane_id,
						tab = remote_tab_id,
						title = "Deploy",
						cwd = "/srv/infra",
						program = "omp",
						busy = false,
						kind = "agent",
						focused = true,
					})
				end
				return {
					now_ms = 3000,
					hosts = {
						{ id = 1, name = "local", kind = "local", state = "connected", current = not include_remote_tabs, sessions = { 10 }, panes = { 100 } },
						{
							id = 2,
							name = "build-box",
							kind = "remote",
							state = remote_state,
							current = include_remote_tabs,
							sessions = { 20 },
							panes = if include_remote_tabs then { remote_pane_id } else {},
						},
					},
					sessions = sessions,
					tabs = tabs,
					panes = panes,
					agents = {},
					focused_pane = if include_remote_tabs then remote_pane_id else 100,
				}
			end

			local instance = core.new({ schema = 1, onboarding_shown = true })
			local online_snap = make_remote_snap("connected", true, 8589934593, 8589934601)
			instance:handle(online_snap, { kind = "command", id = "toggle_pin" })
			harness.assert_eq(#instance:get_persisted_state().pins, 1, "remote tab pinned")

			-- Every non-connected host state retains the pin without pruning (even on tab_closed) and dims it in widget card
			local offline_states: { HostState } = { "failed", "stalled", "reconnecting", "connecting" }
			for _, st in offline_states do
				local offline_snap = make_remote_snap(st, false, 8589934593, 8589934601)
				local out_reconcile = instance:handle(offline_snap, { kind = "reconcile" })
				local out_closed = instance:handle(offline_snap, { kind = "tab_closed", tab = 8589934593 })
				harness.assert_eq(#instance:get_persisted_state().pins, 1, "pin retained during host state " .. st)
				harness.assert_eq(out_closed.persisted_dirty, false, "tab_closed during " .. st .. " must not prune pin")

				-- Widget card still displays the offline pin dimmed (tone = "muted") with offline state label
				local found_dimmed = false
				if out_reconcile.widget.card ~= nil then
					for _, row in out_reconcile.widget.card do
						if row.label == "Deploy" and row.tone == "muted" and string.find(row.text, st) ~= nil then
							found_dimmed = true
						end
					end
				end
				harness.assert_eq(found_dimmed, true, "widget card renders offline pin dimmed for state " .. st)
			end

			-- Host reconnects with brand-new 64-bit packed slot IDs -> pin automatically re-matches and lifts again
			local reconnected_snap = make_remote_snap("connected", true, 17179869185, 17179869199)
			local out_back = instance:handle(reconnected_snap, { kind = "reconcile" })
			harness.assert_eq(#instance:get_persisted_state().pins, 1, "pin preserved after reconnect")
			harness.assert_true(
				string.find(out_back.sidebar_shape_css, 'data%-pane="17179869199"') ~= nil,
				"reconnected pin lifts using new 64-bit pane id: " .. out_back.sidebar_shape_css
			)
		end,
	},
	{
		-- Catches user-visible bug: pins fail to survive Tern restart when window-local packed TabInfo.id changes,
		-- or match in wrong priority order / misbind ambiguous tabs.
		name = "cross-restart composite-key re-matching honors 3-tier priority order with changed packed slot IDs",
		fn = function()
			local tjson = harness.new_tern_json()
			local initial_snap: Snapshot = {
				now_ms = 1000,
				hosts = {
					{ id = 1, name = "local", kind = "local", state = "connected", current = true, sessions = { 10 }, panes = { 101, 102, 103, 104 } },
				},
				sessions = {
					{ id = 10, name = "Work", host = 1, current = true, locked = false, tabs = 4 },
				},
				tabs = {
					-- Tier 1 target: explicitly named tab
					{ id = 4294967297, session = 10, position = 1, pane = 4294967301, name = "API", cwd = "/repo/api", program = "omp", title = "API - old", panes = 1, busy = false },
					-- Tier 2 target: unnamed tab sharing (cwd, program) with another tab, distinguished by title
					{ id = 4294967298, session = 10, position = 2, pane = 4294967302, name = nil, cwd = "/repo/shared", program = "zsh", title = "zsh - server", panes = 1, busy = false },
					{ id = 4294967299, session = 10, position = 3, pane = 4294967303, name = nil, cwd = "/repo/shared", program = "zsh", title = "zsh - logs", panes = 1, busy = false },
					-- Tier 3 target: unique (cwd, program) in session whose title will change across restart
					{ id = 4294967300, session = 10, position = 4, pane = 4294967304, name = nil, cwd = "/repo/unique", program = "nvim", title = "init.lua", panes = 1, busy = false },
				},
				panes = {
					{ pane = 4294967301, tab = 4294967297, title = "API - old", cwd = "/repo/api", program = "omp", busy = false, focused = true },
					{ pane = 4294967302, tab = 4294967298, title = "zsh - server", cwd = "/repo/shared", program = "zsh", busy = false, focused = false },
					{ pane = 4294967303, tab = 4294967299, title = "zsh - logs", cwd = "/repo/shared", program = "zsh", busy = false, focused = false },
					{ pane = 4294967304, tab = 4294967300, title = "init.lua", cwd = "/repo/unique", program = "nvim", busy = false, focused = false },
				},
				agents = {},
				focused_pane = 4294967301,
			}

			local before = core.new({ schema = 1, onboarding_shown = true })
			before:handle(with_focus(initial_snap, 4294967301), { kind = "command", id = "toggle_pin" })
			before:handle(with_focus(initial_snap, 4294967302), { kind = "command", id = "toggle_pin" })
			before:handle(with_focus(initial_snap, 4294967304), { kind = "command", id = "toggle_pin" })

			-- Persist via JSON (simulating full process restart) and verify ZERO packed slot numbers serialized
			local encoded = tjson.encode(before:get_persisted_state(tjson.array_tag))
			for _, forbidden_id in { "4294967297", "4294967298", "4294967300", "4294967301", "4294967302", "4294967304" } do
				harness.assert_true(string.find(encoded, forbidden_id) == nil, "slot id leaked to kv.json: " .. forbidden_id)
			end

			-- After restart: completely new 64-bit packed slot IDs, changed title/cwd on Tier 1 tab, changed title on Tier 3 tab
			local restarted_snap: Snapshot = {
				now_ms = 5000,
				hosts = {
					{ id = 9, name = "local", kind = "local", state = "connected", current = true, sessions = { 90 }, panes = { 8589934610, 8589934611, 8589934612, 8589934613 } },
				},
				sessions = {
					{ id = 90, name = "Work", host = 9, current = true, locked = false, tabs = 4 },
				},
				tabs = {
					-- Tier 2 sibling placed FIRST in tab list to prove Tier 2 uses exact title, not position
					{ id = 8589934600, session = 90, position = 1, pane = 8589934610, name = nil, cwd = "/repo/shared", program = "zsh", title = "zsh - logs", panes = 1, busy = false },
					-- Tier 2 exact title+cwd+program match
					{ id = 8589934601, session = 90, position = 2, pane = 8589934611, name = nil, cwd = "/repo/shared", program = "zsh", title = "zsh - server", panes = 1, busy = false },
					-- Tier 3 unique cwd+program match with brand-new title
					{ id = 8589934602, session = 90, position = 3, pane = 8589934612, name = nil, cwd = "/repo/unique", program = "nvim", title = "core.luau", panes = 1, busy = false },
					-- Tier 1 exact tab_name match even though cwd & title changed
					{ id = 8589934603, session = 90, position = 4, pane = 8589934613, name = "API", cwd = "/repo/api/v2", program = "omp", title = "API - running", panes = 1, busy = false },
				},
				panes = {
					{ pane = 8589934610, tab = 8589934600, title = "zsh - logs", cwd = "/repo/shared", program = "zsh", busy = false, focused = true },
					{ pane = 8589934611, tab = 8589934601, title = "zsh - server", cwd = "/repo/shared", program = "zsh", busy = false, focused = false },
					{ pane = 8589934612, tab = 8589934602, title = "core.luau", cwd = "/repo/unique", program = "nvim", busy = false, focused = false },
					{ pane = 8589934613, tab = 8589934603, title = "API - running", cwd = "/repo/api/v2", program = "omp", busy = false, focused = false },
				},
				agents = {},
				focused_pane = 8589934610,
			}

			local after = core.new(tjson.decode(encoded))
			local out_restart = after:handle(restarted_snap, { kind = "window_start" })

			-- All 3 pins must re-match their exact new 64-bit panes in preserved manual pin order (-9000, -8999, -8998)
			local css = out_restart.sidebar_shape_css
			harness.assert_true(
				string.find(css, 'data%-pane="8589934613"[^}]+order: %-9000;') ~= nil,
				"Tier 1 (tab_name) pin re-matched pane 8589934613 at order -9000: " .. css
			)
			harness.assert_true(
				string.find(css, 'data%-pane="8589934611"[^}]+order: %-8999;') ~= nil,
				"Tier 2 (title+cwd+program) pin re-matched pane 8589934611 at order -8999: " .. css
			)
			harness.assert_true(
				string.find(css, 'data%-pane="8589934612"[^}]+order: %-8998;') ~= nil,
				"Tier 3 (unique cwd+program) pin re-matched pane 8589934612 at order -8998: " .. css
			)
			harness.assert_true(
				string.find(css, 'data%-pane="8589934610"') == nil,
				"unpinned sibling tab pane 8589934610 must not be matched"
			)

			-- Ambiguity guard: when 2 unnamed tabs share (cwd, program) and neither matches fallback_title, Tier 3 refuses to guess
			local ambiguous_core = core.new({
				schema = 1,
				onboarding_shown = true,
				pins = {
					{
						id = "pin-ambig",
						key = {
							host_name = "local",
							session_name = "Work",
							tab_name = nil,
							fallback_title = "zsh - disappeared",
							fallback_cwd = "/repo/shared",
							fallback_program = "zsh",
						},
					},
				},
			})
			local out_ambig = ambiguous_core:handle(restarted_snap, { kind = "window_start" })
			harness.assert_eq(out_ambig.sidebar_shape_css, "", "Tier 3 refuses to guess among 2 matching (cwd, program) tabs")
		end,
	},
	{
		-- Catches user-visible bug: sidebar-shape CSS drifts from reviewed golden output, leaks hardcoded hex colors,
		-- emits forbidden lifted Needs you / .nav-head hacks, or fails to clear immediately when kill-switch toggles off.
		name = "sidebar-shape CSS matches reviewed golden masters, obeys theme-var invariants, and clears immediately on toggle_layer2",
		fn = function()
			local snap: Snapshot = {
				now_ms = 4000,
				hosts = {
					{ id = 1, name = "local", kind = "local", state = "connected", current = true, sessions = { 20 }, panes = { 201 } },
					{ id = 2, name = "build-box", kind = "remote", state = "stalled", current = false, sessions = { 30 }, panes = { 8589934593 } },
				},
				sessions = {
					{ id = 20, name = "Beta", host = 1, current = true, locked = false, tabs = 1 },
					{ id = 30, name = "Infra", host = 2, current = false, locked = false, tabs = 1 },
				},
				tabs = {
					{ id = 2001, session = 20, position = 1, pane = 201, name = "Beta-2", cwd = "/repo/beta", program = "omp", title = "Beta-2", panes = 1, busy = false },
					{ id = 3001, session = 30, position = 1, pane = 8589934593, name = "Deploy", cwd = "/srv/infra", program = "omp", title = "Deploy", panes = 1, busy = false },
				},
				panes = {
					{ pane = 201, tab = 2001, title = "Beta-2", cwd = "/repo/beta", program = "omp", busy = false, focused = true },
					{ pane = 8589934593, tab = 3001, title = "Deploy", cwd = "/srv/infra", program = "omp", busy = false, focused = false },
				},
				agents = {},
				focused_pane = 201,
			}

			local instance = core.new({
				schema = 1,
				onboarding_shown = true,
				layer2_enabled = true,
				pins = {
					{
						id = "pin-1",
						key = { host_name = "local", session_name = "Beta", tab_name = "Beta-2", fallback_title = "Beta-2", fallback_cwd = "/repo/beta", fallback_program = "omp" },
					},
					{
						id = "pin-2",
						key = { host_name = "build-box", session_name = "Infra", tab_name = "Deploy", fallback_title = "Deploy", fallback_cwd = "/srv/infra", fallback_program = "omp" },
					},
				},
			})

			local out_expanded = instance:handle(snap, { kind = "window_start" })
			local expected_expanded = fs.readFile("tests/golden/sidebar_shape_pinned.css")
			harness.assert_eq(out_expanded.sidebar_shape_css, expected_expanded, "expanded sidebar-shape CSS matches golden file")

			-- Theme safety and scope invariants on expanded CSS
			-- Strip ID selector `#sidebar` before checking for hex color literals.
			local without_id = string.gsub(out_expanded.sidebar_shape_css, "aside#sidebar", "")
			harness.assert_true(string.find(without_id, "#[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]") == nil, "CSS contains zero hardcoded hex colors")
			harness.assert_true(string.find(out_expanded.sidebar_shape_css, "waiting") == nil, "CSS contains zero lifted Needs you rules")
			harness.assert_true(string.find(out_expanded.sidebar_shape_css, "nav%-head") == nil, "CSS contains zero .nav-head hacks")

			-- Collapsed golden master
			local out_collapsed = instance:handle(snap, { kind = "command", id = "toggle_pinned_collapsed" })
			local expected_collapsed = fs.readFile("tests/golden/sidebar_shape_collapsed.css")
			harness.assert_eq(out_collapsed.sidebar_shape_css, expected_collapsed, "collapsed sidebar-shape CSS matches golden file")

			-- Re-expand, then flip Layer 2 kill-switch OFF -> empties sheet immediately while Layer 1 keeps working
			instance:handle(snap, { kind = "command", id = "toggle_pinned_collapsed" })
			local out_off = instance:handle(snap, { kind = "command", id = "toggle_layer2" })
			harness.assert_eq(out_off.persisted_dirty, true, "toggle_layer2 persists layer2_enabled=false")
			harness.assert_eq(instance:get_persisted_state().layer2_enabled, false, "layer2_enabled stored as false")
			harness.assert_eq(out_off.sidebar_shape_css_changed, true, "toggle_layer2 off marks CSS changed")
			harness.assert_eq(out_off.sidebar_shape_css, "", "toggle_layer2 off emits empty CSS string")

			-- While Layer 2 is off, Layer 1 #widgetbar still exposes Pinned rows and actions
			harness.assert_true(out_off.widget.card ~= nil, "widget card remains available when Layer 2 is off")
			local saw_beta_row = false
			if out_off.widget.card ~= nil then
				for _, row in out_off.widget.card do
					if row.label == "Beta-2" then
						saw_beta_row = true
					end
				end
			end
			harness.assert_eq(saw_beta_row, true, "widget card still renders pinned rows when Layer 2 is off")

			-- Re-enabling Layer 2 restores golden CSS immediately
			local out_on = instance:handle(snap, { kind = "command", id = "toggle_layer2" })
			harness.assert_eq(out_on.sidebar_shape_css_changed, true, "toggle_layer2 on marks CSS changed")
			harness.assert_eq(out_on.sidebar_shape_css, expected_expanded, "toggle_layer2 on restores golden CSS")
		end,
	},
	{
		-- Catches user-visible bug: Layer 1 #widgetbar exceeds Tern's 32-row/200-char/3-action limits with many pins,
		-- or cx:pick Pinned manager fails to jump cross-session / unpin offline pins when Layer 2 is disabled.
		name = "widgetbar respects Tern row/text/action caps with 40 pins and cx:pick manages pins fully with Layer 2 off",
		fn = function()
			-- 1. Stress test 40 pinned tabs with >220-char names in #widgetbar
			local tabs: { TabSnapshot } = {}
			local panes: { PaneSnapshot } = {}
			local long_prefix = string.rep("VeryLongSessionTabTitle", 12) -- 276 chars
			for i = 1, 40 do
				table.insert(tabs, {
					id = 1000 + i,
					session = 10,
					position = i,
					pane = 2000 + i,
					name = long_prefix .. "-" .. tostring(i),
					cwd = "/repo",
					program = "zsh",
					title = long_prefix,
					panes = 1,
					busy = false,
				})
				table.insert(panes, {
					pane = 2000 + i,
					tab = 1000 + i,
					title = long_prefix,
					cwd = "/repo",
					program = "zsh",
					busy = false,
					focused = i == 1,
				})
			end
			local big_snap: Snapshot = {
				now_ms = 6000,
				hosts = { { id = 1, name = "local", kind = "local", state = "connected", current = true, sessions = { 10 }, panes = {} } },
				sessions = { { id = 10, name = "Huge", host = 1, current = true, locked = false, tabs = 40 } },
				tabs = tabs,
				panes = panes,
				agents = {},
				focused_pane = 2001,
			}

			local big_pins: { types.PinEntry } = {}
			for i = 1, 40 do
				table.insert(big_pins, {
					id = "pin-" .. tostring(i),
					key = {
						host_name = "local",
						session_name = "Huge",
						tab_name = long_prefix .. "-" .. tostring(i),
						fallback_title = long_prefix,
						fallback_cwd = "/repo",
						fallback_program = "zsh",
					},
				})
			end
			local stress_core = core.new({ schema = 1, onboarding_shown = true, layer2_enabled = false, pins = big_pins })
			local out_big = stress_core:handle(big_snap, { kind = "window_start" })
			local card = out_big.widget.card
			harness.assert_true(card ~= nil, "card rendered for 40 pins")
			if card ~= nil then
				harness.assert_true(#card <= 32, "card rows capped at <= 32 (got " .. tostring(#card) .. ")")
				local saw_overflow = false
				for _, row: WidgetCardRowView in card do
					harness.assert_true(#row.text <= 200, "row.text <= 200 chars")
					if row.label ~= nil then
						harness.assert_true(#row.label <= 200, "row.label <= 200 chars")
					end
					if row.actions ~= nil then
						harness.assert_true(row.id ~= nil and #row.id >= 1 and #row.id <= 64, "row id 1..64 chars")
						harness.assert_true(#row.actions <= 3, "row actions <= 3")
						for _, btn in row.actions do
							harness.assert_true(#btn.id >= 1 and #btn.id <= 64, "btn id 1..64")
							harness.assert_true(#btn.label >= 1 and #btn.label <= 64, "btn label 1..64")
							if btn.id == "manage_pinned" and btn.label == "View all..." then
								saw_overflow = true
							end
						end
					end
				end
				harness.assert_eq(saw_overflow, true, "overflow row exposes View all... into cx:pick")
			end

			-- 2. Layer 1 cx:pick Pinned manager works end-to-end with Layer 2 OFF
			local snap = make_multi_session_snapshot()
			local l1_core = core.new({
				schema = 1,
				onboarding_shown = true,
				layer2_enabled = false,
				pins = {
					{
						id = "pin-alpha",
						key = { host_name = "local", session_name = "Default", tab_name = "Alpha-2", fallback_title = "Alpha-2", fallback_cwd = "/repo/alpha", fallback_program = "omp" },
					},
					{
						id = "pin-off",
						key = { host_name = "dead-host", session_name = "Ops", tab_name = "Prod", fallback_title = "Prod", fallback_cwd = "/srv", fallback_program = "zsh" },
					},
				},
			})

			-- Open cx:pick via widget_action manage_pinned
			local out_pick = l1_core:handle(snap, { kind = "widget_action", row = "summary", act = "manage_pinned" })
			harness.assert_eq(out_pick.sidebar_shape_css, "", "Layer 2 stays off")
			harness.assert_eq(#out_pick.effects, 1, "emits one pick effect")
			harness.assert_eq(out_pick.effects[1].kind, "pick", "effect is a cx:pick request")
			if out_pick.effects[1].kind == "pick" then
				local req = out_pick.effects[1].request
				harness.assert_eq(req.kind, "manage_pinned", "pick kind is manage_pinned")
				harness.assert_true(#req.items >= 4, "picker lists pinned tabs, actions, and unpin entries")
				harness.assert_eq(req.items[1].id, "jump:pin-alpha", "first item jumps to pin-alpha in manual order")
				harness.assert_eq(req.items[2].id, "jump:pin-off", "second item represents offline pin-off")
			end

			-- Picking cross-session live pin emits switch_session (10) followed by focus_pane (101)
			local out_jump = l1_core:handle(snap, { kind = "pick_result", pick_kind = "manage_pinned", choice_id = "jump:pin-alpha" })
			harness.assert_eq(#out_jump.effects, 2, "cross-session jump emits switch_session + focus_pane")
			harness.assert_deep_eq(out_jump.effects[1], { kind = "switch_session", session_id = 10 }, "switches to session Default (10)")
			harness.assert_deep_eq(out_jump.effects[2], { kind = "focus_pane", pane_id = 101 }, "focuses Alpha-2 pane (101)")

			-- Picking offline pin emits info toast explaining host is offline
			local out_off_jump = l1_core:handle(snap, { kind = "pick_result", pick_kind = "manage_pinned", choice_id = "jump:pin-off" })
			harness.assert_eq(#out_off_jump.effects, 1, "offline jump emits info toast")
			harness.assert_eq(out_off_jump.effects[1].kind, "toast", "offline jump effect is toast")

			-- Unpinning offline pin via cx:pick removes it cleanly from tern.kv
			local out_unpin_off = l1_core:handle(snap, { kind = "pick_result", pick_kind = "manage_pinned", choice_id = "unpin:pin-off" })
			harness.assert_eq(out_unpin_off.persisted_dirty, true, "unpinning offline pin marks persisted dirty")
			harness.assert_eq(#l1_core:get_persisted_state().pins, 1, "offline pin removed cleanly")

			-- Widget pin_jump on remaining cross-session pin also switches session and focuses pane
			local out_wg_jump = l1_core:handle(snap, { kind = "widget_action", row = "pin:pin-alpha", act = "pin_jump" })
			harness.assert_eq(#out_wg_jump.effects, 2, "widget pin_jump emits switch_session + focus_pane")
			harness.assert_deep_eq(out_wg_jump.effects[1], { kind = "switch_session", session_id = 10 }, "widget switches session")
			harness.assert_deep_eq(out_wg_jump.effects[2], { kind = "focus_pane", pane_id = 101 }, "widget focuses pane")
		end,
	},
}

return cases
