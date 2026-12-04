--!strict
-- Seam 2 black-box tests for Slice 6 (DEV-1537):
-- Lossless 1-pane Move tab to session (same-host filtering, pin & state-key migration,
-- multi-pane refusal toast) and safe Close other tabs in session (idle/other immediate close,
-- active/unseen 2-option cx:pick confirmation, cancellation, and closed-pin pruning).

local harness = require("./harness")
local core = require("../tern/lib/core")
local types = require("../tern/lib/types")

type Snapshot = types.Snapshot
type HostSnapshot = types.HostSnapshot
type SessionSnapshot = types.SessionSnapshot
type TabSnapshot = types.TabSnapshot
type PaneSnapshot = types.PaneSnapshot
type AgentSnapshot = types.AgentSnapshot
type Effect = types.Effect
type PickRequestProjection = types.PickRequestProjection

local function make_multi_host_workspace(overrides: {
	now_ms: number?,
	hosts: { HostSnapshot }?,
	sessions: { SessionSnapshot }?,
	tabs: { TabSnapshot }?,
	panes: { PaneSnapshot }?,
	agents: { AgentSnapshot }?,
	focused_pane: number?,
}?): Snapshot
	local o = overrides or {}
	return {
		now_ms = o.now_ms or 1700000000000,
		hosts = o.hosts or {
			{
				id = 1,
				name = "local",
				kind = "local",
				state = "connected",
				current = true,
				sessions = { 10, 20, 30 },
				panes = { 101, 102, 201, 301 },
			},
			{
				id = 2,
				name = "hetzner",
				kind = "remote",
				state = "connected",
				current = false,
				sessions = { 40 },
				panes = { 401 },
			},
		},
		sessions = o.sessions or {
			{ id = 10, name = "Alpha", host = 1, current = true, locked = false, tabs = 2 },
			{ id = 20, name = "Beta", host = 1, current = false, locked = false, tabs = 1 },
			{ id = 30, name = "Gamma", host = 1, current = false, locked = false, tabs = 1 },
			{ id = 40, name = "RemoteWork", host = 2, current = false, locked = false, tabs = 1 },
		},
		tabs = o.tabs or {
			{
				id = 1001,
				session = 10,
				position = 1,
				pane = 101,
				name = "Task-1",
				cwd = "/repo/alpha",
				program = "zsh",
				title = "Task-1",
				panes = 1,
				busy = false,
			},
			{
				id = 1002,
				session = 10,
				position = 2,
				pane = 102,
				name = "Task-2",
				cwd = "/repo/alpha",
				program = "zsh",
				title = "Task-2",
				panes = 1,
				busy = false,
			},
			{
				id = 2001,
				session = 20,
				position = 1,
				pane = 201,
				name = "Beta-1",
				cwd = "/repo/beta",
				program = "zsh",
				title = "Beta-1",
				panes = 1,
				busy = false,
			},
			{
				id = 3001,
				session = 30,
				position = 1,
				pane = 301,
				name = "Gamma-1",
				cwd = "/repo/gamma",
				program = "zsh",
				title = "Gamma-1",
				panes = 1,
				busy = false,
			},
			{
				id = 4001,
				session = 40,
				position = 1,
				pane = 401,
				name = "Remote-1",
				cwd = "/srv/app",
				program = "zsh",
				title = "Remote-1",
				panes = 1,
				busy = false,
			},
		},
		panes = o.panes or {
			{ pane = 101, tab = 1001, title = "Task-1", cwd = "/repo/alpha", program = "zsh", busy = false, kind = "terminal", focused = true },
			{ pane = 102, tab = 1002, title = "Task-2", cwd = "/repo/alpha", program = "zsh", busy = false, kind = "terminal", focused = false },
			{ pane = 201, tab = 2001, title = "Beta-1", cwd = "/repo/beta", program = "zsh", busy = false, kind = "terminal", focused = false },
			{ pane = 301, tab = 3001, title = "Gamma-1", cwd = "/repo/gamma", program = "zsh", busy = false, kind = "terminal", focused = false },
			{ pane = 401, tab = 4001, title = "Remote-1", cwd = "/srv/app", program = "zsh", busy = false, kind = "terminal", focused = false },
		},
		agents = o.agents or {},
		focused_pane = if o.focused_pane ~= nil then o.focused_pane else 101,
	}
end

local function find_pick_request(effects: { Effect }): PickRequestProjection?
	for _, eff in effects do
		if eff.kind == "pick" then
			return eff.request
		end
	end
	return nil
end

local function find_toast(effects: { Effect }): { level: string, text: string, sub: string? }?
	for _, eff in effects do
		if eff.kind == "toast" then
			return { level = eff.level, text = eff.text, sub = eff.sub }
		end
	end
	return nil
end

local cases: { harness.TestCase } = {
	{
		-- Catches user-visible bug: Move tab to session offers cross-host or current sessions,
		-- or fails to show a clear toast when no other session exists on the same host.
		name = "move_tab_to_session lists only other same-host sessions and toasts when none exist",
		fn = function()
			local instance = core.new({ schema = 1, onboarding_shown = true })
			local snap = make_multi_host_workspace()

			local out = instance:handle(snap, { kind = "command", id = "move_tab_to_session" })
			harness.assert_eq(out.action_handled, true, "move_tab_to_session command is handled")
			local req = find_pick_request(out.effects)
			harness.assert_true(req ~= nil, "emits cx:pick request for 1-pane tab with same-host targets")
			if req ~= nil then
				harness.assert_eq(req.kind, "move_tab_to_session", "pick kind is move_tab_to_session")
				harness.assert_eq(#req.items, 2, "lists only the 2 other local sessions (Beta, Gamma)")
				harness.assert_eq(req.items[1].label, "Beta", "first target is Beta")
				harness.assert_eq(req.items[2].label, "Gamma", "second target is Gamma")
				for _, item in req.items do
					harness.assert_true(item.label ~= "Alpha", "excludes current session Alpha")
					harness.assert_true(item.label ~= "RemoteWork", "excludes cross-host session RemoteWork")
				end
			end

			-- Now focus the sole session on remote host "hetzner" -> zero other same-host targets
			local remote_snap = make_multi_host_workspace({
				sessions = {
					{ id = 10, name = "Alpha", host = 1, current = false, locked = false, tabs = 2 },
					{ id = 20, name = "Beta", host = 1, current = false, locked = false, tabs = 1 },
					{ id = 40, name = "RemoteWork", host = 2, current = true, locked = false, tabs = 1 },
				},
				focused_pane = 401,
			})
			local out_none = instance:handle(remote_snap, { kind = "command", id = "move_tab_to_session" })
			harness.assert_eq(out_none.action_handled, true, "move_tab_to_session handled when no same-host target exists")
			harness.assert_eq(find_pick_request(out_none.effects), nil, "does not open empty picker when no same-host target exists")
			local toast = find_toast(out_none.effects)
			harness.assert_true(toast ~= nil, "emits info toast when no other same-host session exists")
			if toast ~= nil then
				harness.assert_eq(toast.level, "info", "no-target toast is info level")
			end
		end,
	},
	{
		-- Catches user-visible bug: confirming 1-pane Move tab to session fails to emit move_to_new_tab,
		-- drops or reorders a pinned tab across sessions, loses state-age/unseen keys, or mutates on cancel.
		name = "move_tab_to_session moves 1-pane tab, migrates pin order and state keys, and cancels cleanly",
		fn = function()
			local tjson = harness.new_tern_json()
			local t0 = 1700000000000
			local instance = core.new({ schema = 1, onboarding_shown = true })

			-- Include 64-bit style session/pane IDs (> 2^32) to guard against scientific notation formatting bugs.
			local sess_beta_id = 8589934593
			local pane_t1_id = 8589934601
			local pane_t2_id = 8589934602

			local base_snap = make_multi_host_workspace({
				now_ms = t0,
				hosts = {
					{
						id = 1,
						name = "local",
						kind = "local",
						state = "connected",
						current = true,
						sessions = { 10, sess_beta_id },
						panes = { pane_t1_id, pane_t2_id, 201 },
					},
				},
				sessions = {
					{ id = 10, name = "Alpha", host = 1, current = true, locked = false, tabs = 2 },
					{ id = sess_beta_id, name = "Beta", host = 1, current = false, locked = false, tabs = 1 },
				},
				tabs = {
					{
						id = 1001,
						session = 10,
						position = 1,
						pane = pane_t1_id,
						name = "Task-1",
						cwd = "/repo/alpha",
						program = "omp",
						title = "Task-1",
						panes = 1,
						busy = false,
					},
					{
						id = 1002,
						session = 10,
						position = 2,
						pane = pane_t2_id,
						name = "Task-2",
						cwd = "/repo/alpha",
						program = "zsh",
						title = "Task-2",
						panes = 1,
						busy = false,
					},
					{
						id = 2001,
						session = sess_beta_id,
						position = 1,
						pane = 201,
						name = "Beta-1",
						cwd = "/repo/beta",
						program = "zsh",
						title = "Beta-1",
						panes = 1,
						busy = false,
					},
				},
				panes = {
					{ pane = pane_t1_id, tab = 1001, title = "Task-1", cwd = "/repo/alpha", program = "omp", busy = false, kind = "agent", focused = false },
					{ pane = pane_t2_id, tab = 1002, title = "Task-2", cwd = "/repo/alpha", program = "zsh", busy = false, kind = "terminal", focused = true },
					{ pane = 201, tab = 2001, title = "Beta-1", cwd = "/repo/beta", program = "zsh", busy = false, kind = "terminal", focused = false },
				},
				agents = {
					{ pane = pane_t1_id, command = "omp", cwd = "/repo/alpha", state = "idle" },
				},
				focused_pane = pane_t2_id,
			})

			-- Pin Task-2 first, record an observed transition on Task-1, then focus and pin Task-1 second -> order: [Task-2, Task-1]
			instance:handle(base_snap, { kind = "window_start" })
			instance:handle(base_snap, { kind = "command", id = "toggle_pin" })
			instance:handle(base_snap, { kind = "agent_state", pane = pane_t1_id, old = "working", new = "idle" })

			local focus_t1_snap = make_multi_host_workspace({
				now_ms = t0 + 1000,
				hosts = base_snap.hosts,
				sessions = base_snap.sessions,
				tabs = base_snap.tabs,
				panes = {
					{ pane = pane_t1_id, tab = 1001, title = "Task-1", cwd = "/repo/alpha", program = "omp", busy = false, kind = "agent", focused = true },
					{ pane = pane_t2_id, tab = 1002, title = "Task-2", cwd = "/repo/alpha", program = "zsh", busy = false, kind = "terminal", focused = false },
					{ pane = 201, tab = 2001, title = "Beta-1", cwd = "/repo/beta", program = "zsh", busy = false, kind = "terminal", focused = false },
				},
				agents = base_snap.agents,
				focused_pane = pane_t1_id,
			})
			instance:handle(focus_t1_snap, { kind = "command", id = "toggle_pin" })

			local before_state = instance:get_persisted_state(tjson.array_tag)
			harness.assert_eq(#before_state.pins, 2, "two pins before move")
			local task1_pin_id = before_state.pins[2].id
			harness.assert_eq(before_state.pins[2].key.session_name, "Alpha", "Task-1 initially pinned in Alpha")
			harness.assert_eq(before_state.state_changed_epoch_ms["local|Alpha|n:Task-1"], t0, "Task-1 state age recorded under Alpha key")

			-- Open move picker
			local out_pick = instance:handle(focus_t1_snap, { kind = "command", id = "move_tab_to_session" })
			local req = find_pick_request(out_pick.effects)
			harness.assert_true(req ~= nil, "move picker opens")
			local beta_choice_id = if req ~= nil and req.items[1] ~= nil then req.items[1].id else ""

			-- Cancel picker first -> zero effects, zero mutations
			local out_cancel = instance:handle(focus_t1_snap, {
				kind = "pick_result",
				pick_kind = "move_tab_to_session",
				choice_id = nil,
			})
			harness.assert_eq(out_cancel.action_handled, true, "canceling move picker is handled")
			harness.assert_eq(#out_cancel.effects, 0, "canceling emits zero effects")
			harness.assert_eq(out_cancel.persisted_dirty, false, "canceling leaves persisted state clean")

			-- Confirm moving Task-1 to Beta
			local out_move = instance:handle(focus_t1_snap, {
				kind = "pick_result",
				pick_kind = "move_tab_to_session",
				choice_id = beta_choice_id,
			})
			harness.assert_eq(out_move.action_handled, true, "confirming move is handled")
			harness.assert_eq(out_move.persisted_dirty, true, "moving a pinned tab marks persisted state dirty")

			local move_eff: { kind: "move_to_new_tab", pane_id: number, session_id: number }? = nil
			for _, eff in out_move.effects do
				if eff.kind == "move_to_new_tab" then
					move_eff = eff
				end
			end
			harness.assert_true(move_eff ~= nil, "emits move_to_new_tab effect")
			if move_eff ~= nil then
				harness.assert_eq(move_eff.pane_id, pane_t1_id, "move_to_new_tab carries exact 64-bit pane_id")
				harness.assert_eq(move_eff.session_id, sess_beta_id, "move_to_new_tab carries exact 64-bit target session_id")
			end

			local after_state = instance:get_persisted_state(tjson.array_tag)
			harness.assert_eq(#after_state.pins, 2, "pin count preserved across move")
			harness.assert_eq(after_state.pins[1].key.tab_name, "Task-2", "first pin order unchanged")
			harness.assert_eq(after_state.pins[2].id, task1_pin_id, "moved pin preserves exact pin ID and order slot")
			harness.assert_eq(after_state.pins[2].key.session_name, "Beta", "moved pin session_name migrated to Beta")
			harness.assert_eq(after_state.pins[2].key.tab_name, "Task-1", "moved pin tab_name preserved")
			harness.assert_eq(after_state.state_changed_epoch_ms["local|Alpha|n:Task-1"], nil, "old Alpha state-age key removed")
			harness.assert_eq(after_state.state_changed_epoch_ms["local|Beta|n:Task-1"], t0, "state-age timestamp migrated to Beta key")

			-- Simulate post-move snapshot where Task-1 now lives in Beta (and remains focused)
			local post_move_snap = make_multi_host_workspace({
				now_ms = t0 + 1500,
				hosts = base_snap.hosts,
				sessions = {
					{ id = 10, name = "Alpha", host = 1, current = false, locked = false, tabs = 1 },
					{ id = sess_beta_id, name = "Beta", host = 1, current = true, locked = false, tabs = 2 },
				},
				tabs = {
					{
						id = 1002,
						session = 10,
						position = 1,
						pane = pane_t2_id,
						name = "Task-2",
						cwd = "/repo/alpha",
						program = "zsh",
						title = "Task-2",
						panes = 1,
						busy = false,
					},
					{
						id = 2001,
						session = sess_beta_id,
						position = 1,
						pane = 201,
						name = "Beta-1",
						cwd = "/repo/beta",
						program = "zsh",
						title = "Beta-1",
						panes = 1,
						busy = false,
					},
					{
						id = 1001,
						session = sess_beta_id,
						position = 2,
						pane = pane_t1_id,
						name = "Task-1",
						cwd = "/repo/alpha",
						program = "omp",
						title = "Task-1",
						panes = 1,
						busy = false,
					},
				},
				panes = focus_t1_snap.panes,
				agents = base_snap.agents,
				focused_pane = pane_t1_id,
			})
			local out_post = instance:handle(post_move_snap, { kind = "focus", pane = pane_t1_id, tab = 1001 })
			harness.assert_true(
				string.find(out_post.sidebar_shape_css, 'data-pane="8589934601"', 1, true) ~= nil,
				"moved pinned tab stays lifted in sidebar-shape CSS after arriving in Beta"
			)
		end,
	},
	{
		-- Catches user-visible bug: Move tab to session silently flattens or mutates a multi-pane split tab
		-- instead of refusing cleanly with an info toast pointing to Tern's native move_pane_to_session.
		name = "move_tab_to_session refuses multi-pane tabs with info toast and zero layout mutations",
		fn = function()
			local instance = core.new({ schema = 1, onboarding_shown = true })
			local snap = make_multi_host_workspace({
				tabs = {
					{
						id = 1001,
						session = 10,
						position = 1,
						pane = 101,
						name = "SplitTab",
						cwd = "/repo/alpha",
						program = "zsh",
						title = "SplitTab",
						panes = 2,
						busy = false,
					},
					{
						id = 2001,
						session = 20,
						position = 1,
						pane = 201,
						name = "Beta-1",
						cwd = "/repo/beta",
						program = "zsh",
						title = "Beta-1",
						panes = 1,
						busy = false,
					},
				},
				panes = {
					{ pane = 101, tab = 1001, title = "Left", cwd = "/repo/alpha", program = "zsh", busy = false, kind = "terminal", focused = true },
					{ pane = 105, tab = 1001, title = "Right", cwd = "/repo/alpha", program = "omp", busy = false, kind = "agent", focused = false },
					{ pane = 201, tab = 2001, title = "Beta-1", cwd = "/repo/beta", program = "zsh", busy = false, kind = "terminal", focused = false },
				},
				focused_pane = 101,
			})

			-- Command refuses before opening any picker
			local out = instance:handle(snap, { kind = "command", id = "move_tab_to_session" })
			harness.assert_eq(out.action_handled, true, "multi-pane refusal is handled")
			harness.assert_eq(out.persisted_dirty, false, "multi-pane refusal does not mutate persisted state")
			harness.assert_eq(find_pick_request(out.effects), nil, "multi-pane refusal opens no picker")
			for _, eff in out.effects do
				harness.assert_true(eff.kind ~= "move_to_new_tab", "emits no move_to_new_tab effect")
				harness.assert_true(eff.kind ~= "close_pane", "emits no close_pane effect")
			end
			local toast = find_toast(out.effects)
			harness.assert_true(toast ~= nil, "emits refusal toast for multi-pane tab")
			if toast ~= nil then
				harness.assert_eq(toast.level, "info", "refusal toast is info level")
				local combined = toast.text .. " " .. (toast.sub or "")
				harness.assert_true(
					string.find(combined, "move_pane_to_session", 1, true) ~= nil,
					"refusal toast points user to Tern's native move_pane_to_session"
				)
			end

			-- Defense in depth: if a tab became multi-pane before pick_result arrives, still refuse cleanly
			local out_race = instance:handle(snap, {
				kind = "pick_result",
				pick_kind = "move_tab_to_session",
				choice_id = "session:20",
			})
			harness.assert_eq(out_race.action_handled, true, "late multi-pane pick_result handled")
			for _, eff in out_race.effects do
				harness.assert_true(eff.kind ~= "move_to_new_tab", "late multi-pane pick_result emits zero layout mutations")
			end
			local race_toast = find_toast(out_race.effects)
			harness.assert_true(
				race_toast ~= nil and string.find((race_toast.text .. " " .. (race_toast.sub or "")), "move_pane_to_session", 1, true) ~= nil,
				"late multi-pane pick_result emits refusal toast pointing to move_pane_to_session"
			)
		end,
	},
	{
		-- Catches user-visible bug: Close other tabs fails to close idle/other siblings immediately,
		-- closes the active tab or another session's tabs, misses split sibling panes, or leaves ghost pins behind.
		name = "close_other_tabs closes idle/other siblings immediately, prunes closed pins, and toasts when alone",
		fn = function()
			local tjson = harness.new_tern_json()
			local instance = core.new({ schema = 1, onboarding_shown = true })

			-- First verify sole-tab session emits info toast and zero close effects
			local solo_snap = make_multi_host_workspace({
				sessions = {
					{ id = 10, name = "Alpha", host = 1, current = true, locked = false, tabs = 1 },
					{ id = 20, name = "Beta", host = 1, current = false, locked = false, tabs = 1 },
				},
				tabs = {
					{ id = 1001, session = 10, position = 1, pane = 101, name = "Solo", cwd = "/repo/alpha", program = "zsh", title = "Solo", panes = 1, busy = false },
					{ id = 2001, session = 20, position = 1, pane = 201, name = "Beta-1", cwd = "/repo/beta", program = "zsh", title = "Beta-1", panes = 1, busy = false },
				},
				panes = {
					{ pane = 101, tab = 1001, title = "Solo", cwd = "/repo/alpha", program = "zsh", busy = false, kind = "terminal", focused = true },
					{ pane = 201, tab = 2001, title = "Beta-1", cwd = "/repo/beta", program = "zsh", busy = false, kind = "terminal", focused = false },
				},
				focused_pane = 101,
			})
			local out_solo = instance:handle(solo_snap, { kind = "command", id = "close_other_tabs" })
			harness.assert_eq(out_solo.action_handled, true, "close_other_tabs handled on solo tab")
			harness.assert_eq(find_pick_request(out_solo.effects), nil, "solo tab opens no picker")
			local solo_toast = find_toast(out_solo.effects)
			harness.assert_true(solo_toast ~= nil and solo_toast.level == "info", "solo tab emits info toast")
			for _, eff in out_solo.effects do
				harness.assert_true(eff.kind ~= "close_pane", "solo tab emits zero close_pane effects")
			end

			-- Workspace with active tab + 2 idle/other siblings (1 idle agent pinned, 1 2-pane plain shell) + Beta tab pinned
			local multi_snap = make_multi_host_workspace({
				sessions = {
					{ id = 10, name = "Alpha", host = 1, current = true, locked = false, tabs = 3 },
					{ id = 20, name = "Beta", host = 1, current = false, locked = false, tabs = 1 },
				},
				tabs = {
					{ id = 1001, session = 10, position = 1, pane = 101, name = "KeepActive", cwd = "/repo/alpha", program = "zsh", title = "KeepActive", panes = 1, busy = false },
					{ id = 1002, session = 10, position = 2, pane = 102, name = "IdleAgent", cwd = "/repo/alpha", program = "omp", title = "IdleAgent", panes = 1, busy = false },
					{ id = 1003, session = 10, position = 3, pane = 103, name = "OtherSplit", cwd = "/repo/alpha", program = "zsh", title = "OtherSplit", panes = 2, busy = false },
					{ id = 2001, session = 20, position = 1, pane = 201, name = "BetaKeep", cwd = "/repo/beta", program = "zsh", title = "BetaKeep", panes = 1, busy = false },
				},
				panes = {
					{ pane = 101, tab = 1001, title = "KeepActive", cwd = "/repo/alpha", program = "zsh", busy = false, kind = "terminal", focused = true },
					{ pane = 102, tab = 1002, title = "IdleAgent", cwd = "/repo/alpha", program = "omp", busy = false, kind = "agent", focused = false },
					{ pane = 103, tab = 1003, title = "SplitL", cwd = "/repo/alpha", program = "zsh", busy = false, kind = "terminal", focused = false },
					{ pane = 104, tab = 1003, title = "SplitR", cwd = "/repo/alpha", program = "zsh", busy = false, kind = "terminal", focused = false },
					{ pane = 201, tab = 2001, title = "BetaKeep", cwd = "/repo/beta", program = "zsh", busy = false, kind = "terminal", focused = false },
				},
				agents = {
					{ pane = 102, command = "omp", cwd = "/repo/alpha", state = "idle" },
				},
				focused_pane = 101,
			})

			-- Seed pins on KeepActive, IdleAgent (will close), and BetaKeep (other session, must survive)
			local core_pins = core.new({
				schema = 1,
				onboarding_shown = true,
				pins = {
					{
						id = "pin-keep",
						key = { host_name = "local", session_name = "Alpha", tab_name = "KeepActive", fallback_title = "KeepActive", fallback_cwd = "/repo/alpha", fallback_program = "zsh" },
					},
					{
						id = "pin-idle-sib",
						key = { host_name = "local", session_name = "Alpha", tab_name = "IdleAgent", fallback_title = "IdleAgent", fallback_cwd = "/repo/alpha", fallback_program = "omp" },
					},
					{
						id = "pin-beta",
						key = { host_name = "local", session_name = "Beta", tab_name = "BetaKeep", fallback_title = "BetaKeep", fallback_cwd = "/repo/beta", fallback_program = "zsh" },
					},
				},
			})

			local out = core_pins:handle(multi_snap, { kind = "command", id = "close_other_tabs" })
			harness.assert_eq(out.action_handled, true, "close_other_tabs handled")
			harness.assert_eq(find_pick_request(out.effects), nil, "idle/other-only siblings close immediately without cx:pick")
			harness.assert_eq(out.persisted_dirty, true, "pruning closed sibling pin marks persisted state dirty")

			local closed_panes: { number } = {}
			for _, eff in out.effects do
				if eff.kind == "close_pane" then
					table.insert(closed_panes, eff.pane_id)
				end
			end
			harness.assert_deep_eq(closed_panes, { 102, 103, 104 }, "closes all panes of all sibling tabs in Alpha only (preserving active pane 101 and Beta pane 201)")

			local persisted = core_pins:get_persisted_state(tjson.array_tag)
			harness.assert_eq(#persisted.pins, 2, "closed sibling pin pruned, active and other-session pins retained")
			harness.assert_eq(persisted.pins[1].id, "pin-keep", "active tab pin preserved")
			harness.assert_eq(persisted.pins[2].id, "pin-beta", "other session pin preserved")
		end,
	},
	{
		-- Catches user-visible bug: Close other tabs destroys Working, Needs you, unseen Done, or Failed
		-- siblings without 2-option cx:pick confirmation, mutates pins on Cancel/Esc, or fails to close and prune on Confirm.
		name = "close_other_tabs requires 2-option cx:pick confirmation for needs/working/done/failed siblings and prunes on confirm",
		fn = function()
			local tjson = harness.new_tern_json()
			local t0 = 1700000000000

			local function assert_requires_confirm(
				label: string,
				setup_fn: (instance: core.SessionSidebarCore) -> Snapshot
			)
				local instance = core.new({
					schema = 1,
					onboarding_shown = true,
					pins = {
						{
							id = "pin-protected-sib",
							key = {
								host_name = "local",
								session_name = "Alpha",
								tab_name = "ProtectedSib",
								fallback_title = "ProtectedSib",
								fallback_cwd = "/repo/alpha",
								fallback_program = "omp",
							},
						},
					},
				})
				local snap = setup_fn(instance)
				local out = instance:handle(snap, { kind = "command", id = "close_other_tabs" })
				harness.assert_eq(out.action_handled, true, label .. ": command handled")
				harness.assert_eq(out.persisted_dirty, false, label .. ": must not prune pins before confirmation")
				for _, eff in out.effects do
					harness.assert_true(eff.kind ~= "close_pane", label .. ": must not close panes before confirmation")
				end
				local req = find_pick_request(out.effects)
				harness.assert_true(req ~= nil, label .. ": opens 2-option cx:pick confirmation")
				if req ~= nil then
					harness.assert_eq(req.kind, "close_other_tabs_confirm", label .. ": pick kind is close_other_tabs_confirm")
					harness.assert_eq(#req.items, 2, label .. ": confirmation picker has exactly 2 options")
					harness.assert_eq(req.items[1].label, "Close 2 other tabs", label .. ": option 1 names sibling count")
					harness.assert_eq(req.items[2].label, "Cancel", label .. ": option 2 is Cancel")
				end

				-- Cancel option leaves tabs and pins untouched
				local out_cancel = instance:handle(snap, {
					kind = "pick_result",
					pick_kind = "close_other_tabs_confirm",
					choice_id = if req ~= nil then req.items[2].id else "cancel",
				})
				harness.assert_eq(out_cancel.action_handled, true, label .. ": Cancel choice handled")
				harness.assert_eq(#out_cancel.effects, 0, label .. ": Cancel emits zero effects")
				harness.assert_eq(#instance:get_persisted_state(tjson.array_tag).pins, 1, label .. ": Cancel keeps pin intact")

				-- Escape (nil choice) leaves tabs and pins untouched
				local out_esc = instance:handle(snap, {
					kind = "pick_result",
					pick_kind = "close_other_tabs_confirm",
					choice_id = nil,
				})
				harness.assert_eq(out_esc.action_handled, true, label .. ": Escape dismiss handled")
				harness.assert_eq(#out_esc.effects, 0, label .. ": Escape emits zero effects")
				harness.assert_eq(#instance:get_persisted_state(tjson.array_tag).pins, 1, label .. ": Escape keeps pin intact")

				-- Explicit confirm closes all sibling panes and prunes closed sibling pin
				local out_confirm = instance:handle(snap, {
					kind = "pick_result",
					pick_kind = "close_other_tabs_confirm",
					choice_id = if req ~= nil then req.items[1].id else "confirm",
				})
				harness.assert_eq(out_confirm.action_handled, true, label .. ": Confirm handled")
				harness.assert_eq(out_confirm.persisted_dirty, true, label .. ": Confirm marks persisted dirty after pruning pin")
				local closed: { number } = {}
				for _, eff in out_confirm.effects do
					if eff.kind == "close_pane" then
						table.insert(closed, eff.pane_id)
					end
				end
				harness.assert_deep_eq(closed, { 102, 103 }, label .. ": Confirm closes both sibling panes without touching active pane 101")
				local persisted_after = instance:get_persisted_state(tjson.array_tag)
				harness.assert_eq(#persisted_after.pins, 0, label .. ": Confirm prunes closed sibling pin")
			end

			local function make_three_tab_snap(agent_state: types.AgentState, busy: boolean?): Snapshot
				return make_multi_host_workspace({
					now_ms = t0,
					sessions = {
						{ id = 10, name = "Alpha", host = 1, current = true, locked = false, tabs = 3 },
					},
					tabs = {
						{ id = 1001, session = 10, position = 1, pane = 101, name = "Active", cwd = "/repo/alpha", program = "zsh", title = "Active", panes = 1, busy = false },
						{ id = 1002, session = 10, position = 2, pane = 102, name = "ProtectedSib", cwd = "/repo/alpha", program = "omp", title = "ProtectedSib", panes = 1, busy = busy == true },
						{ id = 1003, session = 10, position = 3, pane = 103, name = "IdleSib", cwd = "/repo/alpha", program = "zsh", title = "IdleSib", panes = 1, busy = false },
					},
					panes = {
						{ pane = 101, tab = 1001, title = "Active", cwd = "/repo/alpha", program = "zsh", busy = false, kind = "terminal", focused = true },
						{ pane = 102, tab = 1002, title = "ProtectedSib", cwd = "/repo/alpha", program = "omp", busy = busy == true, kind = "agent", focused = false },
						{ pane = 103, tab = 1003, title = "IdleSib", cwd = "/repo/alpha", program = "zsh", busy = false, kind = "terminal", focused = false },
					},
					agents = {
						{ pane = 102, command = "omp", cwd = "/repo/alpha", state = agent_state },
					},
					focused_pane = 101,
				})
			end

			-- 1. Sibling is "needs" (waiting_input)
			assert_requires_confirm("needs", function(inst)
				local s = make_three_tab_snap("waiting_input", false)
				inst:handle(s, { kind = "window_start" })
				return s
			end)

			-- 2. Sibling is "working"
			assert_requires_confirm("working", function(inst)
				local s = make_three_tab_snap("working", true)
				inst:handle(s, { kind = "window_start" })
				return s
			end)

			-- 3. Sibling is unseen "done"
			assert_requires_confirm("done", function(inst)
				local s = make_three_tab_snap("idle", false)
				inst:handle(s, { kind = "window_start" })
				inst:handle(s, { kind = "agent_finished", pane = 102, result = "done" })
				return s
			end)

			-- 4. Sibling is unseen "failed"
			assert_requires_confirm("failed", function(inst)
				local s = make_three_tab_snap("idle", false)
				inst:handle(s, { kind = "window_start" })
				inst:handle(s, { kind = "agent_finished", pane = 102, result = "failed" })
				return s
			end)
		end,
	},
	{
		-- Catches user-visible bugs: (a) a working secondary pane inside a multi-pane sibling bypasses
		-- close confirmation or leaks an unclosed pane on confirm; (b) moving a failed 1-pane tab drops
		-- its persisted unseen_status key across sessions.
		name = "protects multi-pane siblings with active secondary pane and migrates unseen_status on 1-pane move",
		fn = function()
			local tjson = harness.new_tern_json()
			local t0 = 1700000000000
			local instance = core.new({ schema = 1, onboarding_shown = true })
			local snap = make_multi_host_workspace({
				now_ms = t0,
				sessions = {
					{ id = 10, name = "Alpha", host = 1, current = true, locked = false, tabs = 2 },
					{ id = 20, name = "Beta", host = 1, current = false, locked = false, tabs = 1 },
				},
				tabs = {
					{ id = 1001, session = 10, position = 1, pane = 101, name = "FailedTask", cwd = "/repo/alpha", program = "omp", title = "FailedTask", panes = 1, busy = false },
					{ id = 1002, session = 10, position = 2, pane = 102, name = "SplitWork", cwd = "/repo/alpha", program = "zsh", title = "SplitWork", panes = 2, busy = false },
					{ id = 2001, session = 20, position = 1, pane = 201, name = "Beta-1", cwd = "/repo/beta", program = "zsh", title = "Beta-1", panes = 1, busy = false },
				},
				panes = {
					{ pane = 101, tab = 1001, title = "FailedTask", cwd = "/repo/alpha", program = "omp", busy = false, kind = "agent", focused = true },
					{ pane = 102, tab = 1002, title = "Shell", cwd = "/repo/alpha", program = "zsh", busy = false, kind = "terminal", focused = false },
					{ pane = 104, tab = 1002, title = "Agent", cwd = "/repo/alpha", program = "omp", busy = true, kind = "agent", focused = false },
					{ pane = 201, tab = 2001, title = "Beta-1", cwd = "/repo/beta", program = "zsh", busy = false, kind = "terminal", focused = false },
				},
				agents = {
					{ pane = 101, command = "omp", cwd = "/repo/alpha", state = "idle" },
					{ pane = 104, command = "omp", cwd = "/repo/alpha", state = "working" },
				},
				focused_pane = 101,
			})

			instance:handle(snap, { kind = "window_start" })
			instance:handle(snap, { kind = "agent_finished", pane = 101, result = "failed" })

			-- Close other tabs must prompt because secondary pane 104 of SplitWork is working
			local out_prompt = instance:handle(snap, { kind = "command", id = "close_other_tabs" })
			local req = find_pick_request(out_prompt.effects)
			harness.assert_true(req ~= nil, "prompts when secondary pane of split sibling is working")
			if req ~= nil then
				harness.assert_eq(req.items[1].label, "Close 1 other tab", "singular label for 1 sibling tab")
			end
			local out_confirm = instance:handle(snap, {
				kind = "pick_result",
				pick_kind = "close_other_tabs_confirm",
				choice_id = "confirm",
			})
			local closed: { number } = {}
			for _, eff in out_confirm.effects do
				if eff.kind == "close_pane" then
					table.insert(closed, eff.pane_id)
				end
			end
			harness.assert_deep_eq(closed, { 102, 104 }, "closes both panes of split sibling tab on confirm")

			-- Move the failed 1-pane tab to Beta -> unseen_status migrates from Alpha to Beta
			local out_move = instance:handle(snap, {
				kind = "pick_result",
				pick_kind = "move_tab_to_session",
				choice_id = "session:20",
			})
			harness.assert_eq(out_move.persisted_dirty, true, "migrating unseen_status marks persisted dirty")
			local persisted = instance:get_persisted_state(tjson.array_tag)
			harness.assert_eq(persisted.unseen_status["local|Alpha|n:FailedTask"], nil, "old Alpha unseen_status removed")
			harness.assert_eq(persisted.unseen_status["local|Beta|n:FailedTask"], "failed", "unseen_status migrated to Beta")
		end,
	},
	{
		-- Catches user-visible bug observed in real Tern: moving a pinned tab (named or unnamed) into a
		-- session that already has a tab sharing the same fallback title/cwd/program hijacks that existing
		-- destination tab's name/pane before the move lands.
		name = "move_tab_to_session does not hijack existing destination tab sharing fallback title/cwd/program",
		fn = function()
			local tjson = harness.new_tern_json()
			local shared_cwd = "/tmp/shared-dir"
			local shared_title = "shared-dir"

			-- Case 1: Explicitly named tab MoveMe moved into Beta which already holds BetaHome with same title/cwd/program
			local named_core = core.new({ schema = 1, onboarding_shown = true })
			local snap1 = make_multi_host_workspace({
				sessions = {
					{ id = 10, name = "Alpha", host = 1, current = true, locked = false, tabs = 1 },
					{ id = 20, name = "Beta", host = 1, current = false, locked = false, tabs = 1 },
				},
				tabs = {
					{ id = 1001, session = 10, position = 1, pane = 101, name = "MoveMe", cwd = shared_cwd, program = "zsh", title = shared_title, panes = 1, busy = false },
					{ id = 2001, session = 20, position = 1, pane = 201, name = "BetaHome", cwd = shared_cwd, program = "zsh", title = shared_title, panes = 1, busy = false },
				},
				panes = {
					{ pane = 101, tab = 1001, title = shared_title, cwd = shared_cwd, program = "zsh", busy = false, kind = "terminal", focused = true },
					{ pane = 201, tab = 2001, title = shared_title, cwd = shared_cwd, program = "zsh", busy = false, kind = "terminal", focused = false },
				},
				focused_pane = 101,
			})
			named_core:handle(snap1, { kind = "command", id = "toggle_pin" })
			named_core:handle(snap1, {
				kind = "pick_result",
				pick_kind = "move_tab_to_session",
				choice_id = "session:20",
			})
			local st_pre = named_core:get_persisted_state(tjson.array_tag)
			harness.assert_eq(st_pre.pins[1].key.session_name, "Beta", "named pin migrated to Beta")
			harness.assert_eq(st_pre.pins[1].key.tab_name, "MoveMe", "named pin MUST keep tab_name MoveMe and not hijack BetaHome")

			-- Case 2: Unnamed tab moved into Beta which already holds another unnamed tab with identical title/cwd/program
			local unnamed_core = core.new({ schema = 1, onboarding_shown = true })
			local snap2 = make_multi_host_workspace({
				sessions = {
					{ id = 10, name = "Alpha", host = 1, current = true, locked = false, tabs = 1 },
					{ id = 20, name = "Beta", host = 1, current = false, locked = false, tabs = 1 },
				},
				tabs = {
					{ id = 1001, session = 10, position = 1, pane = 101, name = nil, cwd = shared_cwd, program = "zsh", title = shared_title, panes = 1, busy = false },
					{ id = 2001, session = 20, position = 1, pane = 201, name = nil, cwd = shared_cwd, program = "zsh", title = shared_title, panes = 1, busy = false },
				},
				panes = {
					{ pane = 101, tab = 1001, title = shared_title, cwd = shared_cwd, program = "zsh", busy = false, kind = "terminal", focused = true },
					{ pane = 201, tab = 2001, title = shared_title, cwd = shared_cwd, program = "zsh", busy = false, kind = "terminal", focused = false },
				},
				focused_pane = 101,
			})
			unnamed_core:handle(snap2, { kind = "command", id = "toggle_pin" })
			unnamed_core:handle(snap2, {
				kind = "pick_result",
				pick_kind = "move_tab_to_session",
				choice_id = "session:20",
			})
			local snap2_post = make_multi_host_workspace({
				now_ms = snap2.now_ms + 200,
				sessions = {
					{ id = 10, name = "Alpha", host = 1, current = false, locked = false, tabs = 0 },
					{ id = 20, name = "Beta", host = 1, current = true, locked = false, tabs = 2 },
				},
				tabs = {
					{ id = 2001, session = 20, position = 1, pane = 201, name = nil, cwd = shared_cwd, program = "zsh", title = shared_title, panes = 1, busy = false },
					{ id = 1001, session = 20, position = 2, pane = 101, name = nil, cwd = shared_cwd, program = "zsh", title = shared_title, panes = 1, busy = false },
				},
				panes = snap2.panes,
				focused_pane = 101,
			})
			local out_post = unnamed_core:handle(snap2_post, { kind = "focus", pane = 101, tab = 1001 })
			harness.assert_true(
				string.find(out_post.sidebar_shape_css, 'data-pane="101"', 1, true) ~= nil,
				"unnamed moved tab keeps pin bound to moved pane 101, not existing destination pane 201"
			)
			harness.assert_true(
				string.find(out_post.sidebar_shape_css, 'data-pane="201"', 1, true) == nil,
				"existing destination pane 201 is NOT hijacked by moved unnamed pin"
			)
		end,
	},
}

return cases
