--!strict
-- Seam 2 black-box tests for five-status triage:
-- Five-status urgency derivation, multi-pane aggregation, active-tab Done suppression,
-- automatic focus clear, Mark seen / Dismiss, oldest-first Next/Previous waiting cycling,
-- state-age formatting, WidgetCardRow limits, and golden-master marks CSS.

local fs = require("@lune/fs")
local harness = require("./harness")
local core = require("../tern/lib/core")
local css_marks = require("../tern/lib/css_marks")
local status = require("../tern/lib/status")
local types = require("../tern/lib/types")

type Snapshot = types.Snapshot
type HostSnapshot = types.HostSnapshot
type SessionSnapshot = types.SessionSnapshot
type TabSnapshot = types.TabSnapshot
type PaneSnapshot = types.PaneSnapshot
type AgentSnapshot = types.AgentSnapshot

local function make_workspace(opts: {
	now_ms: number?,
	hosts: { HostSnapshot }?,
	sessions: { SessionSnapshot }?,
	tabs: { TabSnapshot }?,
	panes: { PaneSnapshot }?,
	agents: { AgentSnapshot }?,
	focused_pane: number?,
}?): Snapshot
	local o = opts or {}
	return {
		now_ms = o.now_ms or 1700000000000,
		hosts = o.hosts or {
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
		sessions = o.sessions or {
			{
				id = 10,
				name = "Main",
				host = 1,
				current = true,
				locked = false,
				tabs = 1,
			},
		},
		tabs = o.tabs or {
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
		},
		panes = o.panes or {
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
		},
		agents = o.agents or {},
		focused_pane = if o.focused_pane ~= nil then o.focused_pane else 100,
	}
end

local cases: { harness.TestCase } = {
	{
		-- Catches user-visible bug: five-status urgency order or multi-pane aggregation misranks tabs
		-- (e.g., idle shell hides waiting agent, or plain shell shows guessed Idle instead of Other).
		name = "derives five statuses in fixed urgency order and aggregates multi-pane tabs by highest urgency",
		fn = function()
			local t0 = 1700000000000
			local snap = make_workspace({
				now_ms = t0,
				sessions = {
					{ id = 10, name = "Work", host = 1, current = true, locked = false, tabs = 6 },
				},
				tabs = {
					-- Tab 1: focused plain shell -> Other (No status)
					{ id = 1, session = 10, position = 1, pane = 101, name = "Shell", cwd = "/repo", program = "zsh", title = "zsh", panes = 1, busy = false },
					-- Tab 2: idle agent -> Idle
					{ id = 2, session = 10, position = 2, pane = 102, name = "IdleAgent", cwd = "/repo", program = "omp", title = "omp", panes = 1, busy = false },
					-- Tab 3: working agent + idle shell split -> Working wins over Other
					{ id = 3, session = 10, position = 3, pane = 103, name = "WorkSplit", cwd = "/repo", program = "omp", title = "omp", panes = 2, busy = true },
					-- Tab 4: background agent that finishes Done + working sibling split -> Done wins over Working
					{ id = 4, session = 10, position = 4, pane = 105, name = "DoneSplit", cwd = "/repo", program = "omp", title = "omp", panes = 2, busy = true },
					-- Tab 5: failed agent + unseen done agent split -> Failed wins over Done
					{ id = 5, session = 10, position = 5, pane = 107, name = "FailSplit", cwd = "/repo", program = "omp", title = "omp", panes = 2, busy = false },
					-- Tab 6: waiting_input agent + failed pane split -> Needs you wins over Failed
					{ id = 6, session = 10, position = 6, pane = 109, name = "NeedsSplit", cwd = "/repo", program = "omp", title = "omp", panes = 2, busy = false },
				},
				panes = {
					{ pane = 101, tab = 1, title = "zsh", cwd = "/repo", program = "zsh", busy = false, kind = "terminal", focused = true, alert = false },
					{ pane = 102, tab = 2, title = "omp", cwd = "/repo", program = "omp", busy = false, kind = "agent", focused = false, alert = false },
					{ pane = 103, tab = 3, title = "omp", cwd = "/repo", program = "omp", busy = true, kind = "agent", focused = false, alert = false },
					{ pane = 104, tab = 3, title = "zsh", cwd = "/repo", program = "zsh", busy = false, kind = "terminal", focused = false, alert = false },
					{ pane = 105, tab = 4, title = "omp", cwd = "/repo", program = "omp", busy = false, kind = "agent", focused = false, alert = false },
					{ pane = 106, tab = 4, title = "omp", cwd = "/repo", program = "omp", busy = true, kind = "agent", focused = false, alert = false },
					{ pane = 107, tab = 5, title = "omp", cwd = "/repo", program = "omp", busy = false, kind = "agent", focused = false, alert = false },
					{ pane = 108, tab = 5, title = "omp", cwd = "/repo", program = "omp", busy = false, kind = "agent", focused = false, alert = false },
					{ pane = 109, tab = 6, title = "omp", cwd = "/repo", program = "omp", busy = false, kind = "agent", focused = false, alert = false },
					{ pane = 110, tab = 6, title = "omp", cwd = "/repo", program = "omp", busy = false, kind = "agent", focused = false, alert = false, error = "crash" },
				},
				agents = {
					{ pane = 102, command = "omp", cwd = "/repo", state = "idle" },
					{ pane = 103, command = "omp", cwd = "/repo", state = "working" },
					{ pane = 105, command = "omp", cwd = "/repo", state = "idle" },
					{ pane = 106, command = "omp", cwd = "/repo", state = "working" },
					{ pane = 107, command = "omp", cwd = "/repo", state = "idle" },
					{ pane = 108, command = "omp", cwd = "/repo", state = "idle" },
					{ pane = 109, command = "omp", cwd = "/repo", state = "waiting_input", last_message = "Approve deploy?" },
					{ pane = 110, command = "omp", cwd = "/repo", state = "idle" },
				},
				focused_pane = 101,
			})

			local instance = core.new({ schema = 1, onboarding_shown = true })
			instance:handle(snap, { kind = "window_start" })
			-- Background completions for tabs 4 and 5
			instance:handle(snap, { kind = "agent_finished", pane = 105, result = "done" })
			instance:handle(snap, { kind = "agent_finished", pane = 108, result = "done" })
			instance:handle(snap, { kind = "agent_finished", pane = 107, result = "failed" })

			local summary = instance:get_status_summary()
			harness.assert_eq(summary.by_tab_id[1].status, "other", "plain idle shell is Other")
			harness.assert_eq(summary.by_tab_id[2].status, "idle", "idle agent is Idle")
			harness.assert_eq(summary.by_tab_id[3].status, "working", "Working beats Other in multi-pane tab")
			harness.assert_eq(summary.by_tab_id[4].status, "done", "Done beats Working in multi-pane tab")
			harness.assert_eq(summary.by_tab_id[5].status, "failed", "Failed beats Done in multi-pane tab")
			harness.assert_eq(summary.by_tab_id[6].status, "needs", "Needs you beats Failed in multi-pane tab")

			-- Multi-pane matching_statuses preserves all pane statuses for filtering
			harness.assert_eq(summary.by_tab_id[4].matching_statuses["done"], true, "tab 4 matches done")
			harness.assert_eq(summary.by_tab_id[4].matching_statuses["working"], true, "tab 4 also matches working pane")
			harness.assert_eq(summary.by_tab_id[6].target_pane_id, 109, "tab 6 target pane is the waiting_input pane")

			-- Aggregate counts match exact tab statuses
			harness.assert_eq(summary.counts.needs, 1, "1 needs tab")
			harness.assert_eq(summary.counts.failed, 1, "1 failed tab")
			harness.assert_eq(summary.counts.done, 1, "1 done tab")
			harness.assert_eq(summary.counts.working, 1, "1 working tab")
			harness.assert_eq(summary.counts.idle, 1, "1 idle tab")
			harness.assert_eq(summary.counts.other, 1, "1 other tab")
		end,
	},
	{
		-- Catches user-visible bug: finishing a turn inside the already-focused tab paints a spurious unseen Done badge,
		-- or focusing / restarting a background Done or Failed tab fails to clear its unseen mark and marks CSS.
		name = "suppresses active-tab Done, paints marks CSS for background Done, and clears on focus or new working turn",
		fn = function()
			local t0 = 1700000000000
			local snap = make_workspace({
				now_ms = t0,
				sessions = {
					{ id = 10, name = "Work", host = 1, current = true, locked = false, tabs = 3 },
				},
				tabs = {
					{ id = 1, session = 10, position = 1, pane = 101, name = "ActiveAgent", cwd = "/repo", program = "omp", title = "omp", panes = 1, busy = false },
					{ id = 2, session = 10, position = 2, pane = 105, name = "BgDone", cwd = "/repo", program = "omp", title = "omp", panes = 2, busy = false },
					{ id = 3, session = 10, position = 3, pane = 8589934593, name = "RemoteDone", cwd = "/srv", program = "omp", title = "omp", panes = 1, busy = false },
				},
				panes = {
					{ pane = 101, tab = 1, title = "omp", cwd = "/repo", program = "omp", busy = false, kind = "agent", focused = true, alert = false },
					{ pane = 105, tab = 2, title = "omp", cwd = "/repo", program = "omp", busy = false, kind = "agent", focused = false, alert = false },
					{ pane = 106, tab = 2, title = "zsh", cwd = "/repo", program = "zsh", busy = false, kind = "terminal", focused = false, alert = false },
					{ pane = 8589934593, tab = 3, title = "omp", cwd = "/srv", program = "omp", busy = false, kind = "agent", focused = false, alert = false },
				},
				agents = {
					{ pane = 101, command = "omp", cwd = "/repo", state = "idle" },
					{ pane = 105, command = "omp", cwd = "/repo", state = "idle" },
					{ pane = 8589934593, command = "omp", cwd = "/srv", state = "idle" },
				},
				focused_pane = 101,
			})

			local instance = core.new({ schema = 1, onboarding_shown = true })
			local start_out = instance:handle(snap, { kind = "window_start" })
			harness.assert_eq(start_out.marks_css_changed, true, "initial render emits marks sheet once")
			harness.assert_true(
				string.find(start_out.marks_css, "data-pane", 1, true) == nil,
				"no data-pane marks before any unseen Done completion"
			)

			-- Active tab finishes Done -> suppressed straight to Idle, zero marks_css rules
			local active_done_out = instance:handle(snap, { kind = "agent_finished", pane = 101, result = "done" })
			harness.assert_eq(instance:get_status_summary().by_tab_id[1].status, "idle", "active tab Done transitions directly to Idle")
			harness.assert_eq(active_done_out.marks_css_changed, false, "suppressed active Done does not rewrite marks CSS")

			-- Two background agent panes finish Done (including 64-bit packed remote pane ID)
			snap.now_ms = t0 + 5000
			local bg1_out = instance:handle(snap, { kind = "agent_finished", pane = 105, result = "done" })
			harness.assert_eq(bg1_out.marks_css_changed, true, "background Done updates marks CSS")
			snap.now_ms = t0 + 8000
			local bg2_out = instance:handle(snap, { kind = "agent_finished", pane = 8589934593, result = "done" })
			harness.assert_eq(bg2_out.marks_css_changed, true, "second background Done updates marks CSS")

			-- Golden-master verification of emitted marks CSS (and zero hardcoded hex colors)
			local golden = fs.readFile("tests/golden/marks.css")
			-- Normalize trailing newline for deterministic comparison
			local actual_css = bg2_out.marks_css
			if string.sub(golden, -1) == "\n" and string.sub(actual_css, -1) ~= "\n" then
				actual_css = actual_css .. "\n"
			end
			harness.assert_eq(actual_css, golden, "marks CSS matches reviewed golden master")
			harness.assert_true(
				string.match(bg2_out.marks_css, "#%x%x%x") == nil,
				"marks CSS must contain zero hardcoded hex colors"
			)

			-- Steady reconcile tick does not rewrite unchanged marks CSS
			local steady_out = instance:handle(snap, { kind = "reconcile" })
			harness.assert_eq(steady_out.marks_css_changed, false, "unchanged marks CSS does not trigger tern.css rewrite")

			-- Focus lands on sibling shell pane 106 inside tab 2 -> clears tab 2 unseen Done automatically
			snap.focused_pane = 106
			snap.now_ms = t0 + 12000
			local focus_out = instance:handle(snap, { kind = "focus", pane = 106, tab = 2 })
			harness.assert_eq(instance:get_status_summary().by_tab_id[2].status, "idle", "focusing any pane in tab clears Done to Idle")
			harness.assert_eq(focus_out.marks_css_changed, true, "clearing unseen Done updates marks CSS")
			harness.assert_true(
				string.find(focus_out.marks_css, "data-pane='105'", 1, true) == nil,
				"cleared pane 105 removed from marks CSS"
			)
			harness.assert_true(
				string.find(focus_out.marks_css, "data-pane='8589934593'", 1, true) ~= nil,
				"still-unseen pane 8589934593 remains in marks CSS"
			)

			-- Tab 3 starts a new working turn -> clears unseen Done automatically
			snap.agents[3].state = "working"
			snap.now_ms = t0 + 15000
			local work_out = instance:handle(snap, { kind = "agent_state", pane = 8589934593, old = "idle", new = "working" })
			harness.assert_eq(instance:get_status_summary().by_tab_id[3].status, "working", "new working turn replaces unseen Done")
			harness.assert_eq(work_out.marks_css_changed, true, "starting new turn removes Done mark from marks CSS")
			harness.assert_true(
				string.find(work_out.marks_css, "data-pane", 1, true) == nil,
				"no remaining data-pane rules once all unseen Done cleared"
			)
			harness.assert_eq(css_marks.render({}), "/* session-sidebar:marks */\n", "empty marks CSS is clean comment header")
		end,
	},
	{
		-- Catches user-visible bug: state age invents bogus pre-startup history or misformats second/minute/hour/day ranges.
		name = "tracks observed state_changed_epoch_ms without pre-startup fabrication and formats compact ages",
		fn = function()
			harness.assert_eq(status.format_age(nil, 10000), nil, "nil timestamp formats as nil")
			harness.assert_eq(status.format_age(10000, 9000), "0s", "negative skew clamps to 0s")
			harness.assert_eq(status.format_age(1000, 1000), "0s", "zero elapsed formats as 0s")
			harness.assert_eq(status.format_age(1000, 46000), "45s", "sub-minute formats in seconds")
			harness.assert_eq(status.format_age(1000, 1000 + 60 * 1000), "1m", "60s rolls over to 1m")
			harness.assert_eq(status.format_age(1000, 1000 + 59 * 60 * 1000 + 50000), "59m", "sub-hour formats in minutes")
			harness.assert_eq(status.format_age(1000, 1000 + 3 * 3600 * 1000), "3h", "hours format cleanly")
			harness.assert_eq(status.format_age(1000, 1000 + 2 * 86400 * 1000), "2d", "days format cleanly")

			local t0 = 1700000000000
			local snap = make_workspace({
				now_ms = t0,
				tabs = {
					{ id = 1, session = 10, position = 1, pane = 101, name = "AgentA", cwd = "/repo", program = "omp", title = "omp", panes = 1, busy = false },
				},
				panes = {
					{ pane = 101, tab = 1, title = "omp", cwd = "/repo", program = "omp", busy = false, kind = "agent", focused = true, alert = false },
				},
				agents = {
					{ pane = 101, command = "omp", cwd = "/repo", state = "idle" },
				},
				focused_pane = 101,
			})

			local instance = core.new({ schema = 1, onboarding_shown = true })
			instance:handle(snap, { kind = "window_start" })
			harness.assert_eq(
				instance:get_status_summary().by_tab_id[1].state_changed_epoch_ms,
				nil,
				"initial pre-existing tab does not fabricate a pre-startup timestamp"
			)

			-- Observed state transition records epoch timestamp and persists it in kv without slot IDs
			snap.now_ms = t0 + 120000
			snap.agents[1].state = "working"
			local out = instance:handle(snap, { kind = "agent_state", pane = 101, old = "idle", new = "working" })
			harness.assert_eq(out.persisted_dirty, true, "observed transition marks persisted state dirty")
			local tab_state = instance:get_status_summary().by_tab_id[1]
			harness.assert_eq(tab_state.state_changed_epoch_ms, t0 + 120000, "timestamp recorded at observed transition")
			local saved = instance:get_persisted_state()
			harness.assert_eq(saved.state_changed_epoch_ms[tab_state.storage_key], t0 + 120000, "timestamp stored under composite key")
		end,
	},
	{
		-- Catches user-visible bug: Next/Previous waiting session fails to order Needs you oldest-first then Failed oldest-first
		-- across multiple hosts/sessions, omits best-effort pane.alert tabs, or fails to switch sessions before focusing pane.
		name = "cycles Next and Previous waiting sessions oldest-first (Needs you then Failed) across hosts and sessions",
		fn = function()
			local t0 = 1700000000000
			local snap = make_workspace({
				now_ms = t0,
				hosts = {
					{ id = 1, name = "local", kind = "local", state = "connected", current = true, sessions = { 10, 11 }, panes = { 101, 102, 103 } },
					{ id = 2, name = "gpu-box", kind = "remote", state = "connected", current = false, sessions = { 20 }, panes = { 8589934593, 8589934594 } },
				},
				sessions = {
					{ id = 10, name = "Alpha", host = 1, current = true, locked = false, tabs = 2 },
					{ id = 11, name = "Beta", host = 1, current = false, locked = false, tabs = 1 },
					{ id = 20, name = "Train", host = 2, current = false, locked = false, tabs = 2 },
				},
				tabs = {
					-- Tab 1 (current): plain shell
					{ id = 1, session = 10, position = 1, pane = 101, name = "Home", cwd = "/repo", program = "zsh", title = "zsh", panes = 1, busy = false },
					-- Tab 2 (local/Alpha): newer Needs you agent (t0 + 4000)
					{ id = 2, session = 10, position = 2, pane = 102, name = "NewerNeeds", cwd = "/repo", program = "omp", title = "omp", panes = 1, busy = false },
					-- Tab 3 (local/Beta): oldest Failed agent (t0 + 1000) -> still after Needs you!
					{ id = 3, session = 11, position = 1, pane = 103, name = "OlderFailed", cwd = "/repo", program = "omp", title = "omp", panes = 1, busy = false },
					-- Tab 4 (gpu-box/Train): oldest Needs you via pane.alert (t0 + 2000) -> FIRST in queue!
					{ id = 4, session = 20, position = 1, pane = 8589934593, name = "AlertRemote", cwd = "/srv", program = "zsh", title = "claude", panes = 1, busy = false },
					-- Tab 5 (gpu-box/Train): newer Failed agent (t0 + 5000) -> LAST in queue!
					{ id = 5, session = 20, position = 2, pane = 8589934594, name = "NewerFailed", cwd = "/srv", program = "omp", title = "omp", panes = 1, busy = false },
				},
				panes = {
					{ pane = 101, tab = 1, title = "zsh", cwd = "/repo", program = "zsh", busy = false, kind = "terminal", focused = true, alert = false },
					{ pane = 102, tab = 2, title = "omp", cwd = "/repo", program = "omp", busy = false, kind = "agent", focused = false, alert = false },
					{ pane = 103, tab = 3, title = "omp", cwd = "/repo", program = "omp", busy = false, kind = "agent", focused = false, alert = false },
					{ pane = 8589934593, tab = 4, title = "claude", cwd = "/srv", program = "zsh", busy = false, kind = "terminal", focused = false, alert = false },
					{ pane = 8589934594, tab = 5, title = "omp", cwd = "/srv", program = "omp", busy = false, kind = "agent", focused = false, alert = false },
				},
				agents = {
					{ pane = 102, command = "omp", cwd = "/repo", state = "idle" },
					{ pane = 103, command = "omp", cwd = "/repo", state = "idle" },
					{ pane = 8589934594, command = "omp", cwd = "/srv", state = "idle" },
				},
				focused_pane = 101,
			})

			local instance = core.new({ schema = 1, onboarding_shown = true })
			instance:handle(snap, { kind = "window_start" })

			-- Transition order: Tab 3 fails at +1s, Tab 4 alerts at +2s, Tab 2 needs input at +4s, Tab 5 fails at +5s
			snap.now_ms = t0 + 1000
			instance:handle(snap, { kind = "agent_finished", pane = 103, result = "failed" })

			snap.now_ms = t0 + 2000
			snap.panes[4].alert = true
			instance:handle(snap, { kind = "reconcile" })

			snap.now_ms = t0 + 4000
			snap.agents[1].state = "waiting_input"
			instance:handle(snap, { kind = "agent_state", pane = 102, old = "idle", new = "waiting_input" })

			snap.now_ms = t0 + 5000
			instance:handle(snap, { kind = "agent_finished", pane = 8589934594, result = "failed" })

			-- Expected queue order: Tab 4 (needs, +2s) -> Tab 2 (needs, +4s) -> Tab 3 (failed, +1s) -> Tab 5 (failed, +5s)
			local q = instance:get_status_summary().waiting_queue
			harness.assert_eq(#q, 4, "4 tabs in waiting queue")
			harness.assert_eq(q[1].tab_id, 4, "oldest Needs you (remote alert) is 1st")
			harness.assert_eq(q[2].tab_id, 2, "newer Needs you (local agent) is 2nd")
			harness.assert_eq(q[3].tab_id, 3, "oldest Failed is 3rd (after all Needs you)")
			harness.assert_eq(q[4].tab_id, 5, "newer Failed is 4th")

			-- From Home (session 10, not waiting) -> next_waiting jumps across host/session to Tab 4 (session 20)
			local jump1 = instance:handle(snap, { kind = "command", id = "next_waiting" })
			harness.assert_deep_eq(
				jump1.effects,
				{
					{ kind = "switch_session", session_id = 20 },
					{ kind = "focus_pane", pane_id = 8589934593 },
				},
				"next_waiting switches to remote session 20 and focuses remote alert pane"
			)

			-- Now focused on Tab 4 (session 20) -> next_waiting moves to Tab 2 (session 10)
			snap.sessions[1].current = false
			snap.sessions[3].current = true
			snap.focused_pane = 8589934593
			local jump2 = instance:handle(snap, { kind = "command", id = "next_waiting" })
			harness.assert_deep_eq(
				jump2.effects,
				{
					{ kind = "switch_session", session_id = 10 },
					{ kind = "focus_pane", pane_id = 102 },
				},
				"next_waiting advances from 1st to 2nd waiting tab across sessions"
			)

			-- From Tab 4 (1st in queue) -> previous_waiting wraps to Tab 5 (4th in queue, same session 20 -> no switch_session)
			local jump_prev = instance:handle(snap, { kind = "command", id = "previous_waiting" })
			harness.assert_deep_eq(
				jump_prev.effects,
				{
					{ kind = "focus_pane", pane_id = 8589934594 },
				},
				"previous_waiting wraps from 1st to last item without redundant switch_session on same session"
			)
		end,
	},
	{
		-- Catches user-visible bug: Mark seen / Dismiss fails from widgetbar action, fails to open cx:pick when
		-- focused tab has no unseen mark, or mutates focus when dismissing a background item.
		name = "supports Mark seen / Dismiss via widget_action, direct focused command, and cx:pick without moving focus",
		fn = function()
			local t0 = 1700000000000
			local snap = make_workspace({
				now_ms = t0,
				sessions = {
					{ id = 10, name = "Work", host = 1, current = true, locked = false, tabs = 3 },
				},
				tabs = {
					{ id = 1, session = 10, position = 1, pane = 101, name = "Shell", cwd = "/repo", program = "zsh", title = "zsh", panes = 1, busy = false },
					{ id = 2, session = 10, position = 2, pane = 102, name = "DoneBg", cwd = "/repo", program = "omp", title = "omp", panes = 1, busy = false },
					{ id = 3, session = 10, position = 3, pane = 103, name = "FailBg", cwd = "/repo", program = "omp", title = "omp", panes = 1, busy = false },
				},
				panes = {
					{ pane = 101, tab = 1, title = "zsh", cwd = "/repo", program = "zsh", busy = false, kind = "terminal", focused = true, alert = false },
					{ pane = 102, tab = 2, title = "omp", cwd = "/repo", program = "omp", busy = false, kind = "agent", focused = false, alert = false },
					{ pane = 103, tab = 3, title = "omp", cwd = "/repo", program = "omp", busy = false, kind = "agent", focused = false, alert = false },
				},
				agents = {
					{ pane = 102, command = "omp", cwd = "/repo", state = "idle" },
					{ pane = 103, command = "omp", cwd = "/repo", state = "idle" },
				},
				focused_pane = 101,
			})

			local instance = core.new({ schema = 1, onboarding_shown = true })
			instance:handle(snap, { kind = "window_start" })

			snap.now_ms = t0 + 3000
			instance:handle(snap, { kind = "agent_finished", pane = 102, result = "done" })
			snap.now_ms = t0 + 5000
			instance:handle(snap, { kind = "agent_finished", pane = 103, result = "failed" })

			-- Focused tab 1 has no unseen mark -> mark_seen command opens cx:pick of unseen tabs (Failed then Done)
			local pick_out = instance:handle(snap, { kind = "command", id = "mark_seen" })
			harness.assert_eq(#pick_out.effects, 1, "mark_seen opens picker when focused tab has no unseen mark")
			local pick_eff = pick_out.effects[1]
			harness.assert_eq(pick_eff.kind, "pick", "effect is pick")
			if pick_eff.kind == "pick" then
				harness.assert_eq(pick_eff.request.kind, "mark_seen", "picker kind is mark_seen")
				harness.assert_eq(#pick_eff.request.items, 2, "picker lists both Failed and Done unseen tabs")
				harness.assert_eq(pick_eff.request.items[1].label, "FailBg", "Failed listed before Done")
				harness.assert_eq(pick_eff.request.items[2].label, "DoneBg", "Done listed second")

				-- Picking DoneBg marks it seen without changing focus and clears its marks CSS
				local picked = instance:handle(snap, {
					kind = "pick_result",
					pick_kind = "mark_seen",
					choice_id = pick_eff.request.items[2].id,
				})
				harness.assert_eq(instance:get_status_summary().by_tab_id[2].status, "idle", "DoneBg cleared to Idle")
				harness.assert_eq(picked.marks_css_changed, true, "marks CSS cleared when DoneBg marked seen")
				harness.assert_true(
					string.find(picked.marks_css, "data-pane='102'", 1, true) == nil,
					"pane 102 removed from marks CSS"
				)
				for _, eff in picked.effects do
					harness.assert_true(eff.kind ~= "focus_pane", "mark_seen must not steal focus")
				end
			end

			-- Now dismiss FailBg via Activity #widgetbar row Mark seen button
			local card = instance:get_activity_widget_view().card
			harness.assert_true(card ~= nil, "activity widget card present")
			local fail_row_id: string? = nil
			if card ~= nil then
				for _, row in card do
					if string.find(row.text, "FailBg", 1, true) ~= nil then
						fail_row_id = row.id
					end
				end
			end
			harness.assert_true(fail_row_id ~= nil, "activity widget card renders FailBg row")
			if fail_row_id ~= nil then
				local act_out = instance:handle(snap, { kind = "widget_action", widget = "activity", row = fail_row_id, act = "mark_seen" })
				harness.assert_eq(act_out.action_handled, true, "widget_action mark_seen returns handled=true")
				harness.assert_eq(act_out.widgets_changed, true, "widgets refresh in place after mark_seen")
				harness.assert_eq(instance:get_status_summary().by_tab_id[3].status, "idle", "FailBg cleared to Idle")
			end
		end,
	},
	{
		-- Catches user-visible bug: active filters hide live waiting/failed/done counts in #widgetbar,
		-- or large workspaces overflow Tern's 32-row / 200-char / 3-action WidgetCardRow limits.
		name = "widgetbar shows filter-independent live counts and strictly enforces WidgetCardRow 32-row, 200-char, 3-action caps",
		fn = function()
			local t0 = 1700000000000
			local long_name = string.rep("VeryLongAgentTabTitleSegment_", 12) -- > 300 chars
			local long_msg = string.rep("Approval needed for production rollout step ", 8) -- > 300 chars
			local tabs: { TabSnapshot } = {}
			local panes: { PaneSnapshot } = {}
			local agents: { AgentSnapshot } = {}

			for i = 1, 40 do
				table.insert(tabs, {
					id = i,
					session = 10,
					position = i,
					pane = 1000 + i,
					name = string.format("%s%d", long_name, i),
					cwd = "/repo",
					program = "omp",
					title = "omp",
					panes = 1,
					busy = false,
				})
				table.insert(panes, {
					pane = 1000 + i,
					tab = i,
					title = "omp",
					cwd = "/repo",
					program = "omp",
					busy = false,
					kind = "agent",
					focused = (i == 1),
					alert = false,
				})
				table.insert(agents, {
					pane = 1000 + i,
					command = "omp",
					cwd = "/repo",
					state = if i <= 35 then "waiting_input" else "idle",
					last_message = long_msg,
				})
			end

			local snap = make_workspace({
				now_ms = t0,
				sessions = { { id = 10, name = "Huge", host = 1, current = true, locked = false, tabs = 40 } },
				tabs = tabs,
				panes = panes,
				agents = agents,
				focused_pane = 1001,
			})

			-- Configure narrow active filters in persisted defaults to prove widgetbar counts stay filter-independent
			local instance = core.new({
				schema = 1,
				onboarding_shown = true,
				defaults = {
					group_by = "host",
					sort_by = "manual",
					hosts_mode = "custom",
					selected_hosts = { "some-other-host" },
					statuses = { "idle" },
				},
			})

			instance:handle(snap, { kind = "window_start" })
			snap.now_ms = t0 + 1000
			instance:handle(snap, { kind = "agent_finished", pane = 1036, result = "failed" })
			snap.now_ms = t0 + 2000
			local out = instance:handle(snap, { kind = "agent_finished", pane = 1037, result = "done" })

			-- Live counts reflect 35 waiting, 1 failed, 1 done regardless of restrictive filter settings
			local pill = out.activity_widget.text
			harness.assert_true(string.find(pill, "35", 1, true) ~= nil, "Eye pill shows live 35 waiting count: " .. pill)
			harness.assert_true(string.find(pill, "1 failed", 1, true) ~= nil, "Eye pill shows live 1 failed count: " .. pill)
			harness.assert_true(string.find(pill, "1 done", 1, true) ~= nil, "Eye pill shows live 1 done count: " .. pill)
			harness.assert_eq(out.activity_widget.tone, "warn", "waiting count sets warn tone on Eye pill")
			harness.assert_true(string.find(out.filter_widget.text, "Filtered", 1, true) ~= nil, "Filter pill shows Filtered")

			local card = out.activity_widget.card
			harness.assert_true(card ~= nil, "hover card exists")
			if card ~= nil then
				harness.assert_true(#card <= 32, "card capped at 32 rows, got " .. tostring(#card))
				local saw_overflow = false
				for _, row in card do
					harness.assert_true(#row.text <= 200, "row.text <= 200 bytes, got " .. tostring(#row.text))
					if row.label ~= nil then
						harness.assert_true(#row.label <= 200, "row.label <= 200 bytes, got " .. tostring(#row.label))
					end
					if row.id == "overflow" then
						saw_overflow = true
					end
					if row.actions ~= nil then
						harness.assert_true(
							row.id ~= nil and #row.id >= 1 and #row.id <= 64,
							"action row has 1..64 char id"
						)
						harness.assert_true(#row.actions <= 3, "at most 3 actions per row")
						for _, btn in row.actions do
							harness.assert_true(#btn.id >= 1 and #btn.id <= 64, "btn.id 1..64 chars")
							harness.assert_true(#btn.label >= 1 and #btn.label <= 64, "btn.label 1..64 chars")
						end
					end
				end
				harness.assert_true(saw_overflow, "overflow row indicates truncated waiting items")
			end
		end,
	},
	{
		-- Catches user-visible bug: direct mark_seen on a focused tab with an alert/failure opens an unnecessary picker,
		-- widget_action Jump fails to switch sessions, or empty waiting queue crashes instead of toasting.
		name = "handles focused direct mark_seen, widget_action Jump across sessions, and empty waiting queue toast",
		fn = function()
			local t0 = 1700000000000
			local snap = make_workspace({
				now_ms = t0,
				sessions = {
					{ id = 10, name = "Alpha", host = 1, current = true, locked = false, tabs = 1 },
					{ id = 11, name = "Beta", host = 1, current = false, locked = false, tabs = 1 },
				},
				tabs = {
					{ id = 1, session = 10, position = 1, pane = 101, name = "AlertFocused", cwd = "/repo", program = "zsh", title = "zsh", panes = 1, busy = false },
					{ id = 2, session = 11, position = 1, pane = 202, name = "RemoteWait", cwd = "/repo", program = "omp", title = "omp", panes = 1, busy = false },
				},
				panes = {
					{ pane = 101, tab = 1, title = "zsh", cwd = "/repo", program = "zsh", busy = false, kind = "terminal", focused = true, alert = true },
					{ pane = 202, tab = 2, title = "omp", cwd = "/repo", program = "omp", busy = false, kind = "agent", focused = false, alert = false },
				},
				agents = {
					{ pane = 202, command = "omp", cwd = "/repo", state = "waiting_input", last_message = "Ready?" },
				},
				focused_pane = 101,
			})

			local instance = core.new({ schema = 1, onboarding_shown = true })
			instance:handle(snap, { kind = "window_start" })

			-- Focused tab 1 has dismissible pane.alert -> mark_seen clears directly without opening a picker
			local direct_out = instance:handle(snap, { kind = "command", id = "mark_seen" })
			harness.assert_eq(instance:get_status_summary().by_tab_id[1].status, "other", "focused alert cleared directly")
			for _, eff in direct_out.effects do
				harness.assert_true(eff.kind ~= "pick", "focused mark_seen must not open picker")
			end

			-- Widget Jump on RemoteWait (session 11) switches session and focuses pane 202
			local card = instance:get_activity_widget_view().card
			local wait_row_id: string? = nil
			if card ~= nil then
				for _, row in card do
					if string.find(row.text, "RemoteWait", 1, true) ~= nil then
						wait_row_id = row.id
					end
				end
			end
			harness.assert_true(wait_row_id ~= nil, "RemoteWait row present in widget card")
			if wait_row_id ~= nil then
				local jump_out = instance:handle(snap, { kind = "widget_action", row = wait_row_id, act = "jump" })
				harness.assert_eq(jump_out.action_handled, true, "widget Jump handled")
				harness.assert_deep_eq(
					jump_out.effects,
					{
						{ kind = "switch_session", session_id = 11 },
						{ kind = "focus_pane", pane_id = 202 },
					},
					"widget Jump switches to session 11 and focuses pane 202"
				)
			end

			-- Clear waiting agent and verify empty next_waiting emits info toast cleanly
			snap.agents[1].state = "idle"
			instance:handle(snap, { kind = "agent_state", pane = 202, old = "waiting_input", new = "idle" })
			local empty_out = instance:handle(snap, { kind = "command", id = "next_waiting" })
			harness.assert_eq(#empty_out.effects, 1, "empty waiting queue emits one info toast")
			harness.assert_eq(empty_out.effects[1].kind, "toast", "empty waiting queue effect is toast")
		end,
	},
	{
		-- Catches user-visible bug: unseen Done marks vanish across plugin reload/restart when window-local
		-- slot IDs change, or closed tabs/panes leak stale marks CSS and kv entries.
		name = "preserves unseen Done across restart with new slot IDs and cleans up on pane_closed and tab_closed",
		fn = function()
			local tjson = harness.new_tern_json()
			local t0 = 1700000000000
			local snap1 = make_workspace({
				now_ms = t0,
				sessions = { { id = 10, name = "Backend", host = 1, current = true, locked = false, tabs = 2 } },
				tabs = {
					{ id = 1, session = 10, position = 1, pane = 101, name = "Shell", cwd = "/repo", program = "zsh", title = "zsh", panes = 1, busy = false },
					{ id = 2, session = 10, position = 2, pane = 102, name = "Migration", cwd = "/repo", program = "omp", title = "omp", panes = 2, busy = false },
				},
				panes = {
					{ pane = 101, tab = 1, title = "zsh", cwd = "/repo", program = "zsh", busy = false, kind = "terminal", focused = true, alert = false },
					{ pane = 102, tab = 2, title = "omp", cwd = "/repo", program = "omp", busy = false, kind = "agent", focused = false, alert = false },
					{ pane = 103, tab = 2, title = "zsh", cwd = "/repo", program = "zsh", busy = false, kind = "terminal", focused = false, alert = false },
				},
				agents = {
					{ pane = 102, command = "omp", cwd = "/repo", state = "idle" },
				},
				focused_pane = 101,
			})

			local instance = core.new({ schema = 1, onboarding_shown = true })
			instance:handle(snap1, { kind = "window_start" })
			snap1.now_ms = t0 + 30000
			instance:handle(snap1, { kind = "agent_finished", pane = 102, result = "done" })

			-- Persist to JSON and verify zero window-local slot IDs leaked
			local encoded = tjson.encode(instance:get_persisted_state(tjson.array_tag))
			harness.assert_true(string.find(encoded, "102", 1, true) == nil, "pane slot id must not persist in kv: " .. encoded)

			-- Restart with completely new window-local slot IDs (tab 99, pane 9902)
			local snap2 = make_workspace({
				now_ms = t0 + 90000,
				sessions = { { id = 50, name = "Backend", host = 1, current = true, locked = false, tabs = 2 } },
				tabs = {
					{ id = 98, session = 50, position = 1, pane = 9901, name = "Shell", cwd = "/repo", program = "zsh", title = "zsh", panes = 1, busy = false },
					{ id = 99, session = 50, position = 2, pane = 9902, name = "Migration", cwd = "/repo", program = "omp", title = "omp", panes = 2, busy = false },
				},
				panes = {
					{ pane = 9901, tab = 98, title = "zsh", cwd = "/repo", program = "zsh", busy = false, kind = "terminal", focused = true, alert = false },
					{ pane = 9902, tab = 99, title = "omp", cwd = "/repo", program = "omp", busy = false, kind = "agent", focused = false, alert = false },
					{ pane = 9903, tab = 99, title = "zsh", cwd = "/repo", program = "zsh", busy = false, kind = "terminal", focused = false, alert = false },
				},
				agents = {
					{ pane = 9902, command = "omp", cwd = "/repo", state = "idle" },
				},
				focused_pane = 9901,
			})

			local reloaded = core.new(tjson.decode(encoded))
			local reload_out = reloaded:handle(snap2, { kind = "reconcile" })
			harness.assert_eq(reloaded:get_status_summary().by_tab_id[99].status, "done", "unseen Done restored after restart")
			harness.assert_true(
				string.find(reload_out.marks_css, "data-pane='9902'", 1, true) ~= nil,
				"reloaded marks CSS targets new pane slot ID 9902"
			)

			-- Closing the agent pane 9902 inside tab 99 clears its unseen Done mark while tab 99 survives as Other
			snap2.panes = { snap2.panes[1], snap2.panes[3] }
			snap2.agents = {}
			snap2.tabs[2].pane = 9903
			snap2.tabs[2].panes = 1
			local pane_close_out = reloaded:handle(snap2, { kind = "pane_closed", pane = 9902 })
			harness.assert_eq(reloaded:get_status_summary().by_tab_id[99].status, "other", "tab falls back to Other after agent pane closed")
			harness.assert_true(
				string.find(pane_close_out.marks_css, "data-pane", 1, true) == nil,
				"closed pane removed from marks CSS"
			)

			-- Closing tab 99 cleans up its persisted state_changed_epoch_ms entry
			snap2.tabs = { snap2.tabs[1] }
			snap2.panes = { snap2.panes[1] }
			local tab_close_out = reloaded:handle(snap2, { kind = "tab_closed", tab = 99 })
			harness.assert_eq(tab_close_out.persisted_dirty, true, "tab_closed prunes persisted status/timestamp")
			local final_saved = reloaded:get_persisted_state()
			harness.assert_eq(next(final_saved.unseen_status), nil, "no stale unseen_status left")
			harness.assert_eq(next(final_saved.state_changed_epoch_ms), nil, "no stale state_changed_epoch_ms left")
		end,
	},
	{
		-- Catches user-visible bug: transient remote host disconnects wipe persisted unseen marks,
		-- or a failed background agent that exited before restart loses its unseen Failed status.
		name = "preserves persisted unseen_status on offline hosts and hydrates exited-agent failed marks without polluting marks CSS",
		fn = function()
			local tjson = harness.new_tern_json()
			local t0 = 1700000000000
			local online_snap = make_workspace({
				now_ms = t0,
				hosts = {
					{ id = 1, name = "local", kind = "local", state = "connected", current = true, sessions = { 10 }, panes = { 101 } },
					{ id = 2, name = "gpu-box", kind = "remote", state = "connected", current = false, sessions = { 20 }, panes = { 8589934593 } },
				},
				sessions = {
					{ id = 10, name = "Main", host = 1, current = true, locked = false, tabs = 1 },
					{ id = 20, name = "Train", host = 2, current = false, locked = false, tabs = 1 },
				},
				tabs = {
					{ id = 1, session = 10, position = 1, pane = 101, name = "LocalShell", cwd = "/repo", program = "zsh", title = "zsh", panes = 1, busy = false },
					{ id = 2, session = 20, position = 1, pane = 8589934593, name = "RemoteAgent", cwd = "/srv", program = "omp", title = "omp", panes = 1, busy = false },
				},
				panes = {
					{ pane = 101, tab = 1, title = "zsh", cwd = "/repo", program = "zsh", busy = false, kind = "terminal", focused = true, alert = false },
					{ pane = 8589934593, tab = 2, title = "omp", cwd = "/srv", program = "omp", busy = false, kind = "agent", focused = false, alert = false },
				},
				agents = {
					{ pane = 8589934593, command = "omp", cwd = "/srv", state = "idle" },
				},
				focused_pane = 101,
			})

			local instance = core.new({ schema = 1, onboarding_shown = true })
			instance:handle(online_snap, { kind = "window_start" })
			online_snap.now_ms = t0 + 10000
			instance:handle(online_snap, { kind = "agent_finished", pane = 8589934593, result = "done" })
			local key_remote = instance:get_status_summary().by_tab_id[2].storage_key
			harness.assert_eq(instance:get_persisted_state().unseen_status[key_remote], "done", "remote unseen Done persisted")

			-- Simulate restart while gpu-box is disconnected (stalled, agent absent from snapshot.agents)
			local saved_json = tjson.encode(instance:get_persisted_state(tjson.array_tag))
			local offline_snap = make_workspace({
				now_ms = t0 + 20000,
				hosts = {
					{ id = 1, name = "local", kind = "local", state = "connected", current = true, sessions = { 10 }, panes = { 101 } },
					{ id = 2, name = "gpu-box", kind = "remote", state = "stalled", current = false, sessions = { 20 }, panes = { 8589934599 } },
				},
				sessions = {
					{ id = 10, name = "Main", host = 1, current = true, locked = false, tabs = 1 },
					{ id = 20, name = "Train", host = 2, current = false, locked = false, tabs = 1 },
				},
				tabs = {
					{ id = 1, session = 10, position = 1, pane = 101, name = "LocalShell", cwd = "/repo", program = "zsh", title = "zsh", panes = 1, busy = false },
					{ id = 2, session = 20, position = 1, pane = 8589934599, name = "RemoteAgent", cwd = "/srv", program = "omp", title = "omp", panes = 1, busy = false },
				},
				panes = {
					{ pane = 101, tab = 1, title = "zsh", cwd = "/repo", program = "zsh", busy = false, kind = "terminal", focused = true, alert = false },
					{ pane = 8589934599, tab = 2, title = "omp", cwd = "/srv", program = "omp", busy = false, kind = "terminal", focused = false, alert = false },
				},
				agents = {},
				focused_pane = 101,
			})

			local reloaded = core.new(tjson.decode(saved_json))
			reloaded:handle(offline_snap, { kind = "window_start" })
			reloaded:handle(offline_snap, { kind = "reconcile" })
			harness.assert_eq(
				reloaded:get_persisted_state().unseen_status[key_remote],
				"done",
				"disconnected host must NOT wipe persisted unseen_status"
			)

			-- Reconnect gpu-box with its agent restored -> Done status and marks CSS return!
			offline_snap.hosts[2].state = "connected"
			offline_snap.panes[2].kind = "agent"
			offline_snap.agents = { { pane = 8589934599, command = "omp", cwd = "/srv", state = "idle" } }
			offline_snap.now_ms = t0 + 30000
			local reconn_out = reloaded:handle(offline_snap, { kind = "reconcile" })
			harness.assert_eq(reloaded:get_status_summary().by_tab_id[2].status, "done", "reconnected remote tab restores unseen Done")
			harness.assert_true(
				string.find(reconn_out.marks_css, "data-pane='8589934599'", 1, true) ~= nil,
				"reconnected remote tab repaints marks CSS"
			)

			-- Part 2: persisted unseen "failed" whose agent exited (no AgentBlock in snapshot.agents)
			-- hydrates onto tab.pane so Failed stays visible and persisted, while marks CSS stays clean.
			local exited_snap = make_workspace({
				now_ms = t0 + 40000,
				sessions = { { id = 10, name = "Main", host = 1, current = true, locked = false, tabs = 2 } },
				tabs = {
					{ id = 1, session = 10, position = 1, pane = 101, name = "LocalShell", cwd = "/repo", program = "zsh", title = "zsh", panes = 1, busy = false },
					{ id = 2, session = 10, position = 2, pane = 202, name = "CrashedAgent", cwd = "/repo", program = "omp", title = "omp", panes = 1, busy = false },
				},
				panes = {
					{ pane = 101, tab = 1, title = "zsh", cwd = "/repo", program = "zsh", busy = false, kind = "terminal", focused = true, alert = false },
					{ pane = 202, tab = 2, title = "omp", cwd = "/repo", program = "omp", busy = false, kind = "terminal", focused = false, alert = false },
				},
				agents = {},
				focused_pane = 101,
			})
			local crashed_key = status.storage_key_for_composite(status.build_composite_key(exited_snap.tabs[2], "Main", "local"))
			local crashed_core = core.new({
				schema = 1,
				onboarding_shown = true,
				unseen_status = { [crashed_key] = "failed" },
			})
			local crashed_out = crashed_core:handle(exited_snap, { kind = "window_start" })
			harness.assert_eq(
				crashed_core:get_status_summary().by_tab_id[2].status,
				"failed",
				"exited-agent persisted unseen failed hydrates onto tab.pane"
			)
			harness.assert_eq(
				crashed_core:get_persisted_state().unseen_status[crashed_key],
				"failed",
				"exited-agent persisted unseen failed is not wiped"
			)
			harness.assert_true(
				string.find(crashed_out.marks_css, "data-pane", 1, true) == nil,
				"marks CSS stays restricted to recognized agent Done panes"
			)
		end,
	},
	{
		-- Catches user-visible bug: Mark seen / Dismiss and focus-clear are no-ops for Failed tabs backed by
		-- agent.delivery_error, pane.error, or non-zero pane.exited, or dismissing permanently suppresses new errors.
		name = "clears delivery_error, pane.error, and non-zero exited Failed tabs via focus and Mark seen, and re-triggers on new errors",
		fn = function()
			local t0 = 1700000000000
			local snap = make_workspace({
				now_ms = t0,
				sessions = { { id = 10, name = "Ops", host = 1, current = true, locked = false, tabs = 4 } },
				tabs = {
					{ id = 1, session = 10, position = 1, pane = 101, name = "Shell", cwd = "/repo", program = "zsh", title = "zsh", panes = 1, busy = false },
					{ id = 2, session = 10, position = 2, pane = 102, name = "AgentErr", cwd = "/repo", program = "omp", title = "omp", panes = 1, busy = false },
					{ id = 3, session = 10, position = 3, pane = 103, name = "PaneErr", cwd = "/repo", program = "zsh", title = "zsh", panes = 1, busy = false },
					{ id = 4, session = 10, position = 4, pane = 104, name = "ExitErr", cwd = "/repo", program = "zsh", title = "zsh", panes = 1, busy = false },
				},
				panes = {
					{ pane = 101, tab = 1, title = "zsh", cwd = "/repo", program = "zsh", busy = false, kind = "terminal", focused = true, alert = false },
					{ pane = 102, tab = 2, title = "omp", cwd = "/repo", program = "omp", busy = false, kind = "agent", focused = false, alert = false },
					{ pane = 103, tab = 3, title = "zsh", cwd = "/repo", program = "zsh", busy = false, kind = "terminal", focused = false, alert = false, error = "OOM killed" },
					{ pane = 104, tab = 4, title = "zsh", cwd = "/repo", program = "zsh", busy = false, kind = "terminal", focused = false, alert = false, exited = 137 },
				},
				agents = {
					{ pane = 102, command = "omp", cwd = "/repo", state = "idle", delivery_error = "Rate limit exceeded" },
				},
				focused_pane = 101,
			})

			local instance = core.new({ schema = 1, onboarding_shown = true })
			instance:handle(snap, { kind = "window_start" })

			local sum0 = instance:get_status_summary()
			harness.assert_eq(sum0.counts.failed, 3, "all 3 error-backed tabs start Failed")
			harness.assert_eq(#sum0.markable_tabs, 3, "all 3 error-backed Failed tabs appear in markable_tabs")

			-- 1. Mark seen via widget_action clears AgentErr (delivery_error) without moving focus
			snap.now_ms = t0 + 5000
			local ms_out = instance:handle(snap, { kind = "widget_action", row = "w:2", act = "mark_seen" })
			harness.assert_eq(ms_out.action_handled, true, "widget mark_seen handled for delivery_error tab")
			for _, eff in ms_out.effects do
				harness.assert_true(eff.kind ~= "focus_pane", "mark_seen does not steal focus")
			end
			local sum1 = instance:get_status_summary()
			harness.assert_eq(sum1.by_tab_id[2].status, "idle", "AgentErr clears from Failed to Idle via Mark seen")
			harness.assert_eq(sum1.counts.failed, 2, "failed count drops to 2")
			harness.assert_eq(#sum1.markable_tabs, 2, "markable_tabs drops dismissed delivery_error tab")

			-- 2. Mark seen via cx:pick clears ExitErr (non-zero exited) without moving focus
			snap.now_ms = t0 + 10000
			local pick_out = instance:handle(snap, { kind = "command", id = "mark_seen" })
			harness.assert_eq(#pick_out.effects, 1, "mark_seen command opens picker for remaining background failed tabs")
			harness.assert_eq(pick_out.effects[1].kind, "pick", "effect is pick")
			instance:handle(snap, { kind = "pick_result", pick_kind = "mark_seen", choice_id = "tab:4" })
			local sum2 = instance:get_status_summary()
			harness.assert_eq(sum2.by_tab_id[4].status, "other", "ExitErr clears from Failed to Other via Mark seen picker")
			harness.assert_eq(sum2.counts.failed, 1, "failed count drops to 1")

			-- 3. Focusing PaneErr (pane.error) clears it automatically to Other
			snap.now_ms = t0 + 15000
			snap.focused_pane = 103
			snap.panes[1].focused = false
			snap.panes[3].focused = true
			instance:handle(snap, { kind = "focus", pane = 103, tab = 3 })
			local sum3 = instance:get_status_summary()
			harness.assert_eq(sum3.by_tab_id[3].status, "other", "PaneErr clears from Failed to Other on focus")
			harness.assert_eq(sum3.counts.failed, 0, "all 3 Failed tabs cleared")
			harness.assert_eq(#sum3.waiting_queue, 0, "waiting_queue empty after all 3 cleared")
			harness.assert_eq(#sum3.markable_tabs, 0, "markable_tabs empty after all 3 cleared")

			-- 4. Reconciling while the exact same errors remain keeps them dismissed
			snap.now_ms = t0 + 20000
			instance:handle(snap, { kind = "reconcile" })
			harness.assert_eq(instance:get_status_summary().counts.failed, 0, "dismissed error signatures stay cleared on reconcile")

			-- 5. A NEW delivery_error on AgentErr re-triggers Failed
			snap.now_ms = t0 + 25000
			snap.agents[1].delivery_error = "Auth token expired"
			instance:handle(snap, { kind = "reconcile" })
			local sum4 = instance:get_status_summary()
			harness.assert_eq(sum4.by_tab_id[2].status, "failed", "new delivery_error re-triggers Failed")
			harness.assert_eq(#sum4.markable_tabs, 1, "re-triggered Failed tab rejoins markable_tabs")

			-- 6. Clearing pane.error on PaneErr and later receiving the same error again re-triggers Failed,
			--    and direct focused Mark seen clears it without opening a picker.
			snap.now_ms = t0 + 30000
			snap.panes[3].error = nil
			instance:handle(snap, { kind = "reconcile" })
			snap.now_ms = t0 + 35000
			snap.panes[3].error = "OOM killed"
			instance:handle(snap, { kind = "reconcile" })
			harness.assert_eq(instance:get_status_summary().by_tab_id[3].status, "failed", "recurring pane.error after clear re-triggers Failed")

			local direct_out = instance:handle(snap, { kind = "command", id = "mark_seen" })
			for _, eff in direct_out.effects do
				harness.assert_true(eff.kind ~= "pick", "focused direct Mark seen on error-backed Failed tab clears without picker")
			end
			harness.assert_eq(instance:get_status_summary().by_tab_id[3].status, "other", "focused direct Mark seen clears pane.error Failed tab")
		end,
	},
}

return cases
