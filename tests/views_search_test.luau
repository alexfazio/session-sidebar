--!strict
-- Seam 2 black-box tests for Group view, Activity view, and 5-field Search:
-- Layer 1 Group view (F14), Status/Activity view with 2-line descriptions & P10 pin/unpin
-- (S4, F15, S12-S13, P10), Activity toggle memory, and 5-field Search sessions (F6, F30-F33, S14, S18).

local harness = require("./harness")
local core = require("../tern/lib/core")
local filters = require("../tern/lib/filters")
local pins = require("../tern/lib/pins")
local search_picker = require("../tern/lib/search_picker")
local types = require("../tern/lib/types")

type Snapshot = types.Snapshot
type Effect = types.Effect
type PickChoiceProjection = types.PickChoiceProjection
type PickRequestProjection = types.PickRequestProjection

local function find_pick_request(effects: { Effect }, expected_kind: string): PickRequestProjection
	for _, eff in effects do
		if eff.kind == "pick" and eff.request.kind == expected_kind then
			return eff.request
		end
	end
	local kinds: { string } = {}
	for _, eff in effects do
		if eff.kind == "pick" then
			table.insert(kinds, "pick:" .. eff.request.kind)
		else
			table.insert(kinds, eff.kind)
		end
	end
	error("Expected pick effect kind=" .. expected_kind .. ", got [" .. table.concat(kinds, ", ") .. "]")
end

local function make_multi_host_workspace(now_ms: number?): Snapshot
	return {
		now_ms = now_ms or 1700000100000,
		hosts = {
			{
				id = 1,
				name = "local",
				kind = "local",
				state = "connected",
				current = true,
				sessions = { 10, 11 },
				panes = { 101, 102, 103, 104, 105 },
			},
			{
				id = 2,
				name = "gpu-box",
				kind = "remote",
				state = "connected",
				current = false,
				sessions = { 20 },
				panes = { 8589934593, 8589934594, 8589934595 },
			},
			{
				id = 3,
				name = "offline-box",
				kind = "remote",
				state = "stalled",
				current = false,
				sessions = { 30 },
				panes = { 12884901889 },
			},
		},
		sessions = {
			{ id = 10, name = "Alpha", host = 1, current = true, locked = false, tabs = 3 },
			{ id = 11, name = "PinnedOnly", host = 1, current = false, locked = false, tabs = 1 },
			{ id = 20, name = "Train", host = 2, current = false, locked = false, tabs = 2 },
			{ id = 30, name = "Archive", host = 3, current = false, locked = false, tabs = 1 },
		},
		tabs = {
			-- Tab 1 (local/Alpha): plain shell (status "other"), focused
			{ id = 1, session = 10, position = 1, pane = 101, name = "Zeta-Shell", cwd = "/repo", program = "zsh", title = "zsh", panes = 1, busy = false },
			-- Tab 2 (local/Alpha): waiting agent + working split pane (highest status "needs")
			{ id = 2, session = 10, position = 2, pane = 102, name = "Alpha-Agent", cwd = "/repo", program = "omp", title = "omp", panes = 2, busy = true },
			-- Tab 3 (local/Alpha): idle agent
			{ id = 3, session = 10, position = 3, pane = 104, name = "Mid-Idle", cwd = "/repo", program = "omp", title = "omp", panes = 1, busy = false },
			-- Tab 4 (local/PinnedOnly): sole tab in PinnedOnly session (pinned in tests -> triggers "All tabs pinned")
			{ id = 4, session = 11, position = 1, pane = 105, name = "Solo-Pin", cwd = "/repo", program = "claude", title = "claude", panes = 1, busy = true },
			-- Tab 5 (gpu-box/Train): failed agent
			{ id = 5, session = 20, position = 1, pane = 8589934593, name = "GPU-Fail", cwd = "/srv", program = "omp", title = "omp", panes = 1, busy = false },
			-- Tab 6 (gpu-box/Train): working agent with 2nd split pane titled "pytest-runner"
			{ id = 6, session = 20, position = 2, pane = 8589934594, name = "GPU-Work", cwd = "/srv", program = "omp", title = "omp", panes = 2, busy = true },
			-- Tab 7 (offline-box/Archive): stalled host tab
			{ id = 7, session = 30, position = 1, pane = 12884901889, name = "Stalled-Logs", cwd = "/old", program = "zsh", title = "zsh", panes = 1, busy = false },
		},
		panes = {
			{ pane = 101, tab = 1, title = "zsh-local", cwd = "/repo", program = "zsh", busy = false, kind = "terminal", focused = true, alert = false },
			{ pane = 102, tab = 2, title = "plan-review", cwd = "/repo", program = "omp", busy = false, kind = "agent", focused = false, alert = false },
			{ pane = 103, tab = 2, title = "cargo-watch", cwd = "/repo", program = "cargo", busy = true, kind = "terminal", focused = false, alert = false },
			{ pane = 104, tab = 3, title = "idle-chat", cwd = "/repo", program = "omp", busy = false, kind = "agent", focused = false, alert = false },
			{ pane = 105, tab = 4, title = "release-checklist", cwd = "/repo", program = "claude", busy = true, kind = "agent", focused = false, alert = false },
			{ pane = 8589934593, tab = 5, title = "train-oom", cwd = "/srv", program = "omp", busy = false, kind = "agent", focused = false, alert = false, error = "CUDA OOM on rank 0" },
			{ pane = 8589934594, tab = 6, title = "eval-loop", cwd = "/srv", program = "omp", busy = true, kind = "agent", focused = false, alert = false },
			{ pane = 8589934595, tab = 6, title = "pytest-runner", cwd = "/srv", program = "pytest", busy = true, kind = "terminal", focused = false, alert = false },
			{ pane = 12884901889, tab = 7, title = "tail-syslog", cwd = "/old", program = "zsh", busy = false, kind = "terminal", focused = false, alert = false },
		},
		agents = {
			{ pane = 102, command = "omp", model = "claude-sonnet", cwd = "/repo", state = "waiting_input", last_message = "Approve schema migration?" },
			{ pane = 104, command = "omp", model = "claude-sonnet", cwd = "/repo", state = "idle", last_message = "Ready for next task" },
			{ pane = 105, command = "claude", model = "claude-opus", cwd = "/repo", state = "working", last_message = "Drafting release notes" },
			{ pane = 8589934593, command = "omp", model = "gpt-5", cwd = "/srv", state = "idle", delivery_error = "CUDA OOM on rank 0" },
			{ pane = 8589934594, command = "omp", model = "gpt-5", cwd = "/srv", state = "working", last_message = "Running checkpoint eval" },
		},
		focused_pane = 101,
	}
end

local cases: { harness.TestCase } = {
	{
		-- Catches user-visible bug: Group view omits [host] pills with >1 visible host, shows redundant [host] pills
		-- with 1 visible host, duplicates pinned rows, miscounts filtered/unpinned tabs, or omits "All tabs pinned" / "No matching tabs" cues.
		name = "Group view shows [host] pills only when >1 host visible, accurate counts, All tabs pinned / No matching tabs cues, and opens cross-session tabs",
		fn = function()
			local snap = make_multi_host_workspace()
			local instance = core.new({
				schema = 1,
				onboarding_shown = true,
				pins = {
					{
						id = "pin-solo",
						key = { host_name = "local", session_name = "PinnedOnly", tab_name = "Solo-Pin", fallback_title = "claude", fallback_cwd = "/repo", fallback_program = "claude" },
					},
				},
			})
			instance:handle(snap, { kind = "window_start" })

			-- Apply Sort by: Name (A-Z) first, then choose Group by: Group -> opens group_view picker directly
			instance:handle(snap, { kind = "pick_result", pick_kind = "view_filter_menu", choice_id = "sort:name" })
			local out_group = instance:handle(snap, { kind = "pick_result", pick_kind = "view_filter_menu", choice_id = "group:group" })
			harness.assert_eq(out_group.action_handled, true, "group:group handled")
			harness.assert_eq(out_group.persisted_dirty, true, "group:group persists default")
			harness.assert_eq(instance:get_window_view().group_by, "group", "window view group_by is group")
			local req = find_pick_request(out_group.effects, "group_view")

			-- 1. Pinned appears FIRST with Solo-Pin once only (never duplicated in PinnedOnly)
			harness.assert_true(
				req.items[1].group ~= nil and string.find(req.items[1].group :: string, "^Pinned") ~= nil,
				"first section is Pinned, got: " .. tostring(req.items[1].group)
			)
			harness.assert_eq(req.items[1].label, "Solo-Pin", "Solo-Pin appears in Pinned")
			local solo_occurrences = 0
			for _, item in req.items do
				if item.label == "Solo-Pin" then
					solo_occurrences += 1
				end
			end
			harness.assert_eq(solo_occurrences, 1, "pinned Solo-Pin appears once only in Group view")

			-- 2. >1 visible online host (local & gpu-box): every ordinary group header has explicit [host] pill & accurate unpinned count
			local alpha_labels: { string } = {}
			local saw_pinned_only_cue = false
			local saw_train_header = false
			local last_group = ""
			for _, item in req.items do
				local grp = item.group or ""
				last_group = grp
				if string.find(grp, "^Alpha ") ~= nil then
					harness.assert_true(string.find(grp, "[local]", 1, true) ~= nil, "Alpha header includes [local] pill: " .. grp)
					harness.assert_true(string.find(grp, "(3)", 1, true) ~= nil, "Alpha header shows 3 unpinned tabs: " .. grp)
					table.insert(alpha_labels, item.label)
				elseif string.find(grp, "^PinnedOnly ") ~= nil then
					harness.assert_true(string.find(grp, "[local]", 1, true) ~= nil, "PinnedOnly header includes [local] pill: " .. grp)
					harness.assert_true(string.find(grp, "(0)", 1, true) ~= nil, "PinnedOnly header shows 0 unpinned tabs: " .. grp)
					if item.label == "All tabs pinned" then
						saw_pinned_only_cue = true
					end
				elseif string.find(grp, "^Train ") ~= nil then
					harness.assert_true(string.find(grp, "[gpu-box]", 1, true) ~= nil, "Train header includes [gpu-box] pill: " .. grp)
					harness.assert_true(string.find(grp, "(2)", 1, true) ~= nil, "Train header shows 2 unpinned tabs: " .. grp)
					saw_train_header = true
				end
			end
			-- Sort by Name (A-Z) obeyed inside Alpha: Alpha-Agent < Mid-Idle < Zeta-Shell
			harness.assert_deep_eq(alpha_labels, { "Alpha-Agent", "Mid-Idle", "Zeta-Shell" }, "Alpha obeys active Name (A-Z) sort")
			harness.assert_eq(saw_pinned_only_cue, true, 'PinnedOnly shows explicit "All tabs pinned" cue')
			harness.assert_eq(saw_train_header, true, "Train [gpu-box] (2) rendered flat across hosts")
			-- Offline host grouped cleanly at the bottom
			harness.assert_eq(last_group, "Offline hosts", "offline-box grouped cleanly at bottom under Offline hosts")

			-- 3. Filter Status to ONLY "failed" -> Alpha has 0 matching tabs and shows "No matching tabs" cue; Solo-Pin (working) hidden from Pinned
			instance:handle(snap, { kind = "pick_result", pick_kind = "status_filter", choice_id = "status:all" })
			instance:handle(snap, { kind = "pick_result", pick_kind = "status_filter", choice_id = "status:failed" })
			local out_filt = instance:handle(snap, { kind = "pick_result", pick_kind = "view_filter_menu", choice_id = "group:group" })
			local req_filt = find_pick_request(out_filt.effects, "group_view")
			local saw_alpha_no_match = false
			local saw_any_pinned = false
			local saw_gpu_fail = false
			for _, item in req_filt.items do
				local grp = item.group or ""
				if grp == "Pinned" or string.find(grp, "^Pinned %(") ~= nil then
					saw_any_pinned = true
				end
				if string.find(grp, "^Alpha ") ~= nil then
					harness.assert_true(string.find(grp, "(0)", 1, true) ~= nil, "filtered Alpha count is 0: " .. grp)
					if item.label == "No matching tabs" then
						saw_alpha_no_match = true
					end
				end
				if item.label == "GPU-Fail" then
					harness.assert_true(string.find(grp, "(1)", 1, true) ~= nil, "filtered Train count is 1: " .. grp)
					saw_gpu_fail = true
				end
			end
			harness.assert_eq(saw_any_pinned, false, "Pinned section omitted when no pins match Status filter")
			harness.assert_eq(saw_alpha_no_match, true, 'Alpha shows explicit "No matching tabs" cue under Status filter')
			harness.assert_eq(saw_gpu_fail, true, "Train keeps matching GPU-Fail tab")

			-- 4. Filter Hosts down to ONLY local (1 visible online host) -> redundant [local] pill OMITTED from every group header!
			instance:handle(snap, { kind = "pick_result", pick_kind = "status_filter", choice_id = "status:all" }) -- all 6 back on
			instance:handle(snap, { kind = "pick_result", pick_kind = "view_filter_menu", choice_id = "host:gpu-box" })
			instance:handle(snap, { kind = "pick_result", pick_kind = "view_filter_menu", choice_id = "host:offline-box" })
			local out_single = instance:handle(snap, { kind = "pick_result", pick_kind = "view_filter_menu", choice_id = "group:group" })
			local req_single = find_pick_request(out_single.effects, "group_view")
			local saw_alpha_plain = false
			for _, item in req_single.items do
				local grp = item.group or ""
				harness.assert_true(
					string.find(grp, "[local]", 1, true) == nil,
					"redundant [local] pill omitted when only 1 host visible: " .. grp
				)
				harness.assert_true(
					string.find(grp, "gpu-box", 1, true) == nil,
					"excluded host gpu-box hidden from Group view: " .. grp
				)
				if grp == "Alpha (3)" then
					saw_alpha_plain = true
				end
			end
			harness.assert_eq(saw_alpha_plain, true, 'single-host Group view renders clean "Alpha (3)" without [local] pill')

			-- 5. Selecting a tab in another session emits switch_session + focus_pane without mutating saved folds
			local out_open = instance:handle(snap, { kind = "pick_result", pick_kind = "group_view", choice_id = "open_tab:6" })
			harness.assert_eq(out_open.action_handled, true, "group_view tab pick handled")
			harness.assert_deep_eq(
				out_open.effects,
				{
					{ kind = "switch_session", session_id = 20 },
					{ kind = "focus_pane", pane_id = 8589934594 },
				},
				"opening cross-session tab switches session and focuses target pane without mutating folds"
			)
		end,
	},
	{
		-- Catches user-visible bug: Activity view breaks fixed urgency order, duplicates pinned rows in status sections,
		-- renders empty status sections, expands Other (No status) by default, omits 2-line last_message / state age subtitles,
		-- or fails to group offline hosts at the bottom.
		name = "Activity view orders Pinned then urgency sections, omits empty sections, collapses Other by default, shows 2-line descriptions + ages, and groups offline hosts at bottom",
		fn = function()
			local t0 = 1700000000000
			local snap = make_multi_host_workspace(t0)
			local instance = core.new({
				schema = 1,
				onboarding_shown = true,
				pins = {
					{
						id = "pin-solo",
						key = { host_name = "local", session_name = "PinnedOnly", tab_name = "Solo-Pin", fallback_title = "claude", fallback_cwd = "/repo", fallback_program = "claude" },
					},
				},
			})
			instance:handle(snap, { kind = "window_start" })

			-- Record observed state ages:
			-- Alpha-Agent (pane 102, needs): 5m ago
			snap.now_ms = t0 + 60000
			instance:handle(snap, { kind = "agent_state", pane = 102, old = "working", new = "waiting_input" })
			-- Solo-Pin (pane 105, working, pinned): 4m ago
			snap.now_ms = t0 + 120000
			instance:handle(snap, { kind = "agent_state", pane = 105, old = "idle", new = "working" })
			-- GPU-Fail (pane 8589934593, failed): 3m ago
			snap.now_ms = t0 + 180000
			instance:handle(snap, { kind = "agent_finished", pane = 8589934593, result = "failed" })
			-- Mid-Idle (pane 104 -> unseen Done, leaving zero Idle tabs so Idle section must be omitted!): 2m ago
			snap.now_ms = t0 + 240000
			instance:handle(snap, { kind = "agent_finished", pane = 104, result = "done" })
			-- GPU-Work (pane 8589934594, working): 1m ago
			snap.now_ms = t0 + 300000
			instance:handle(snap, { kind = "agent_state", pane = 8589934594, old = "idle", new = "working" })

			-- Current wall time is t0 + 360000 (so ages are 5m, 4m, 3m, 2m, 1m)
			snap.now_ms = t0 + 360000

			-- Open Activity view via view_filter_menu group:status
			local out_act = instance:handle(snap, { kind = "pick_result", pick_kind = "view_filter_menu", choice_id = "group:status" })
			harness.assert_eq(out_act.action_handled, true, "group:status handled")
			harness.assert_eq(instance:get_window_view().group_by, "status", "group_by switched to status")
			local req = find_pick_request(out_act.effects, "activity_view")

			-- Collect ordered unique section headings (excluding trailing Actions group)
			local sections: { string } = {}
			local seen_sec: { [string]: boolean } = {}
			local by_label: { [string]: { PickChoiceProjection } } = {}
			for _, item in req.items do
				local grp = item.group or ""
				if grp ~= "Actions" and not seen_sec[grp] then
					seen_sec[grp] = true
					table.insert(sections, grp)
				end
				if by_label[item.label] == nil then
					by_label[item.label] = {}
				end
				table.insert(by_label[item.label], item)
			end

			harness.assert_deep_eq(
				sections,
				{ "Pinned", "Needs you", "Failed", "Done", "Working", "Other (No status)", "Offline hosts" },
				"Activity view uses exact urgency order with Pinned first, Idle omitted, Other collapsed, Offline hosts at bottom"
			)

			-- One-row-only deduplication for Pinned: Solo-Pin appears ONCE in Pinned and NEVER in Working
			harness.assert_eq(#(by_label["Solo-Pin"] or {}), 1, "Solo-Pin appears once only in Activity view")
			harness.assert_eq(by_label["Solo-Pin"][1].group, "Pinned", "Solo-Pin sits in Pinned")
			harness.assert_true(
				string.find(by_label["Solo-Pin"][1].detail or "", "Drafting release notes", 1, true) ~= nil
					and string.find(by_label["Solo-Pin"][1].detail or "", "4m", 1, true) ~= nil,
				"Pinned Activity row carries 2-line detail and 4m age: " .. tostring(by_label["Solo-Pin"][1].detail)
			)

			-- 2-line descriptions + observed state ages on status sections
			local needs_row = by_label["Alpha-Agent"][1]
			harness.assert_eq(needs_row.group, "Needs you", "Alpha-Agent in Needs you")
			harness.assert_true(
				string.find(needs_row.detail or "", "Approve schema migration?", 1, true) ~= nil
					and string.find(needs_row.detail or "", "5m", 1, true) ~= nil,
				"Needs you row shows last_message and 5m age: " .. tostring(needs_row.detail)
			)

			local fail_row = by_label["GPU-Fail"][1]
			harness.assert_eq(fail_row.group, "Failed", "GPU-Fail in Failed")
			harness.assert_true(
				string.find(fail_row.detail or "", "CUDA OOM on rank 0", 1, true) ~= nil
					and string.find(fail_row.detail or "", "3m", 1, true) ~= nil,
				"Failed row shows delivery_error and 3m age: " .. tostring(fail_row.detail)
			)

			local done_row = by_label["Mid-Idle"][1]
			harness.assert_eq(done_row.group, "Done", "Mid-Idle in Done")
			harness.assert_true(
				string.find(done_row.detail or "", "2m", 1, true) ~= nil,
				"Done row shows 2m age: " .. tostring(done_row.detail)
			)

			local work_row = by_label["GPU-Work"][1]
			harness.assert_eq(work_row.group, "Working", "GPU-Work in Working")
			harness.assert_true(
				string.find(work_row.detail or "", "Running checkpoint eval", 1, true) ~= nil
					and string.find(work_row.detail or "", "1m", 1, true) ~= nil,
				"Working row shows last_message and 1m age: " .. tostring(work_row.detail)
			)

			-- Other (No status) is collapsed by default: Zeta-Shell is NOT listed until toggled open!
			harness.assert_eq(by_label["Zeta-Shell"], nil, "Zeta-Shell hidden while Other (No status) is collapsed by default")
			local toggle_other_found = false
			for _, item in req.items do
				if item.id == "act:toggle_other" and item.group == "Other (No status)" then
					toggle_other_found = true
				end
			end
			harness.assert_eq(toggle_other_found, true, "collapsed Other (No status) offers act:toggle_other row")

			-- Expanding Other (No status) reveals Zeta-Shell cleanly inside re-opened Activity view
			local out_exp = instance:handle(snap, { kind = "pick_result", pick_kind = "activity_view", choice_id = "act:toggle_other" })
			local req_exp = find_pick_request(out_exp.effects, "activity_view")
			local saw_zeta = false
			for _, item in req_exp.items do
				if item.label == "Zeta-Shell" and item.group == "Other (No status)" then
					saw_zeta = true
				end
			end
			harness.assert_eq(saw_zeta, true, "expanding Other (No status) reveals Zeta-Shell")

			-- Collapsing Other (No status) hides Zeta-Shell again
			local out_col = instance:handle(snap, { kind = "pick_result", pick_kind = "activity_view", choice_id = "act:toggle_other" })
			local req_col = find_pick_request(out_col.effects, "activity_view")
			for _, item in req_col.items do
				harness.assert_true(item.label ~= "Zeta-Shell", "collapsing Other (No status) hides Zeta-Shell again")
			end
		end,
	},
	{
		-- Catches user-visible bug: Toggle Activity loses prior Host vs Group view, #widgetbar lacks Activity button,
		-- or P10 pin/unpin from Activity view fails to move a row cleanly between Pinned and its status section.
		name = "Toggle Activity returns to prior Host vs Group view and supports P10 pin/unpin directly from Activity view",
		fn = function()
			local snap = make_multi_host_workspace()
			local instance = core.new({ schema = 1, onboarding_shown = true })
			local start_out = instance:handle(snap, { kind = "window_start" })

			-- Verify Activity Eye widget exposes click command toggle_activity and top card actions Open, Pin tab, Search
			harness.assert_eq(start_out.activity_widget.command, "plugin.session-sidebar.toggle_activity", "clicking Eye toggles Activity")
			local card = start_out.activity_widget.card
			harness.assert_true(card ~= nil and #card > 0, "activity widget card present")
			if card ~= nil then
				local top_actions = card[1].actions
				harness.assert_true(top_actions ~= nil and #top_actions == 3, "activity top action row has 3 actions")
				if top_actions ~= nil then
					harness.assert_eq(top_actions[1].id, "toggle_activity", "top action 1 is toggle_activity")
					harness.assert_eq(top_actions[2].id, "toggle_pin", "top action 2 is toggle_pin")
					harness.assert_eq(top_actions[3].id, "search_sessions", "top action 3 is search_sessions (Search)")
					harness.assert_eq(top_actions[3].label, "Search", "top action 3 label is Search")
				end
			end

			-- 1. Toggle Activity from Host -> enters Status (opens activity_view), toggling again returns to Host
			harness.assert_eq(instance:get_window_view().group_by, "host", "starts in Host view")
			local enter1 = instance:handle(snap, { kind = "command", id = "toggle_activity" })
			harness.assert_eq(enter1.action_handled, true, "toggle_activity handled")
			harness.assert_eq(enter1.persisted_dirty, true, "toggle_activity persists group_by")
			harness.assert_eq(instance:get_window_view().group_by, "status", "entered Status (Activity) view")
			harness.assert_eq(instance:get_window_view().prior_non_status_group_by, "host", "remembers prior Host view")
			find_pick_request(enter1.effects, "activity_view")

			local exit1 = instance:handle(snap, { kind = "command", id = "toggle_activity" })
			harness.assert_eq(instance:get_window_view().group_by, "host", "toggle_activity returned to Host view")
			harness.assert_eq(#exit1.effects, 1, "returning to Host emits info toast")
			harness.assert_eq(exit1.effects[1].kind, "toast", "returning to Host toast")

			-- 2. Switch to Group view -> toggle Activity via #widgetbar -> returns to Group view (opening group_view!)
			instance:handle(snap, { kind = "pick_result", pick_kind = "view_filter_menu", choice_id = "group:group" })
			harness.assert_eq(instance:get_window_view().group_by, "group", "in Group view")
			local enter2 = instance:handle(snap, { kind = "widget_action", row = "summary", act = "toggle_activity" })
			harness.assert_eq(instance:get_window_view().group_by, "status", "widget Activity entered Status view")
			harness.assert_eq(instance:get_window_view().prior_non_status_group_by, "group", "remembers prior Group view")
			local act_req = find_pick_request(enter2.effects, "activity_view")

			-- 3. P10: Pin Alpha-Agent directly from Activity view -> moves from Needs you to Pinned (one row only)
			local saw_pin_action = false
			for _, item in act_req.items do
				if item.id == "act:pin_unpin_menu" then
					saw_pin_action = true
				end
			end
			harness.assert_eq(saw_pin_action, true, "Activity view exposes act:pin_unpin_menu for P10")

			local pin_menu_out = instance:handle(snap, { kind = "pick_result", pick_kind = "activity_view", choice_id = "act:pin_unpin_menu" })
			local pin_menu = find_pick_request(pin_menu_out.effects, "activity_pin_toggle")
			local alpha_pin_choice: string? = nil
			for _, item in pin_menu.items do
				if item.id == "pin_tab:2" then
					alpha_pin_choice = item.id
				end
			end
			harness.assert_eq(alpha_pin_choice, "pin_tab:2", "activity_pin_toggle lists Pin action for Alpha-Agent (tab 2)")

			local pinned_out = instance:handle(snap, { kind = "pick_result", pick_kind = "activity_pin_toggle", choice_id = "pin_tab:2" })
			harness.assert_eq(pinned_out.persisted_dirty, true, "P10 pin persists to tern.kv")
			local after_pin_req = find_pick_request(pinned_out.effects, "activity_view")
			local alpha_groups: { string } = {}
			local saw_needs_section = false
			for _, item in after_pin_req.items do
				if item.group == "Needs you" then
					saw_needs_section = true
				end
				if item.label == "Alpha-Agent" then
					table.insert(alpha_groups, item.group or "")
				end
			end
			harness.assert_deep_eq(alpha_groups, { "Pinned" }, "P10 moved Alpha-Agent to Pinned once only")
			harness.assert_eq(saw_needs_section, false, "now-empty Needs you section omitted after P10 pin")

			-- 4. P10: Unpin Alpha-Agent from Activity view -> returns cleanly to Needs you and hides empty Pinned
			local unpin_menu_out = instance:handle(snap, { kind = "pick_result", pick_kind = "activity_view", choice_id = "act:pin_unpin_menu" })
			local unpin_menu = find_pick_request(unpin_menu_out.effects, "activity_pin_toggle")
			local unpin_id: string? = nil
			for _, item in unpin_menu.items do
				if string.sub(item.id, 1, 10) == "unpin_pin:" and string.find(item.label, "Alpha-Agent", 1, true) ~= nil then
					unpin_id = item.id
				end
			end
			harness.assert_true(unpin_id ~= nil, "activity_pin_toggle lists Unpin action for pinned Alpha-Agent")

			local unpinned_out = instance:handle(snap, { kind = "pick_result", pick_kind = "activity_pin_toggle", choice_id = unpin_id })
			harness.assert_eq(unpinned_out.persisted_dirty, true, "P10 unpin persists to tern.kv")
			local after_unpin_req = find_pick_request(unpinned_out.effects, "activity_view")
			local back_groups: { string } = {}
			local saw_pinned_section = false
			for _, item in after_unpin_req.items do
				if item.group == "Pinned" then
					saw_pinned_section = true
				end
				if item.label == "Alpha-Agent" then
					table.insert(back_groups, item.group or "")
				end
			end
			harness.assert_eq(saw_pinned_section, false, "empty Pinned section omitted after P10 unpin")
			harness.assert_deep_eq(back_groups, { "Needs you" }, "P10 unpin returned Alpha-Agent to Needs you once only")

			-- 5. Toggle Activity off -> returns to prior Group view and opens group_view picker!
			local exit2 = instance:handle(snap, { kind = "widget_action", row = "summary", act = "toggle_activity" })
			harness.assert_eq(instance:get_window_view().group_by, "group", "toggle_activity returned to prior Group view")
			find_pick_request(exit2.effects, "group_view")
		end,
	},
	{
		-- Catches user-visible bug: 5-field Search misses tab/session/host/program/pane matches, breaks live cx:pick label filtering,
		-- leaks filtered-out tabs, mutates folds on Enter, persists search text on Escape, or omits explicit empty states.
		name = "5-field Search matches tab, session, host, program/agent, and pane titles across sessions, respects filters, handles Escape/Enter, and shows explicit empty states",
		fn = function()
			local tjson = harness.new_tern_json()
			local snap = make_multi_host_workspace()
			local instance = core.new({
				schema = 1,
				onboarding_shown = true,
				pins = {
					{
						id = "pin-solo",
						key = { host_name = "local", session_name = "PinnedOnly", tab_name = "Solo-Pin", fallback_title = "claude", fallback_cwd = "/repo", fallback_program = "claude" },
					},
				},
			})
			instance:handle(snap, { kind = "window_start" })

			-- 1. Command & #widgetbar Search button both open search_sessions cx:pick with 5-field searchable labels
			local cmd_out = instance:handle(snap, { kind = "command", id = "search_sessions" })
			harness.assert_eq(cmd_out.action_handled, true, "search_sessions command handled")
			local pick_req = find_pick_request(cmd_out.effects, "search_sessions")

			local wg_out = instance:handle(snap, { kind = "widget_action", row = "summary", act = "search_sessions" })
			harness.assert_eq(wg_out.action_handled, true, "widgetbar Search button handled")
			find_pick_request(wg_out.effects, "search_sessions")

			-- Verify GPU-Work row's PickItem.label embeds ALL 5 fields so live Tern cx:pick typing matches any field!
			local gpu_work_item: PickChoiceProjection? = nil
			local solo_count = 0
			for _, item in pick_req.items do
				if item.id == "open_tab:6" then
					gpu_work_item = item
				end
				if item.id == "open_tab:4" then
					solo_count += 1
				end
			end
			harness.assert_eq(solo_count, 1, "pinned Solo-Pin appears once only in Search picker")
			harness.assert_true(gpu_work_item ~= nil, "GPU-Work present in Search picker")
			if gpu_work_item ~= nil then
				local lbl = string.lower(gpu_work_item.label)
				harness.assert_true(string.find(lbl, "gpu-work", 1, true) ~= nil, "PickItem.label includes tab name: " .. gpu_work_item.label)
				harness.assert_true(string.find(lbl, "train", 1, true) ~= nil, "PickItem.label includes session/group name: " .. gpu_work_item.label)
				harness.assert_true(string.find(lbl, "gpu-box", 1, true) ~= nil, "PickItem.label includes host name: " .. gpu_work_item.label)
				harness.assert_true(string.find(lbl, "omp", 1, true) ~= nil and string.find(lbl, "pytest", 1, true) ~= nil, "PickItem.label includes program/agent names: " .. gpu_work_item.label)
				harness.assert_true(string.find(lbl, "pytest-runner", 1, true) ~= nil and string.find(lbl, "eval-loop", 1, true) ~= nil, "PickItem.label includes all pane titles: " .. gpu_work_item.label)
			end

			-- 2. Lower-level seam: live Tern cx:pick filters client-side on PickItem.label, so we call search_picker.filter_matches directly to cover the 5-field matcher edge cases.
			local summary = instance:get_status_summary()
			local view = instance:get_window_view()
			local resolution = pins.resolve(instance:get_persisted_state().pins, snap, nil)
			local eval = filters.evaluate(snap, view, summary, resolution, filters.new_tracker())

			local function matched_ids(query: string): ({ number }, string?, { PickChoiceProjection })
				local res = search_picker.filter_matches(snap, view, summary, resolution, eval, query)
				local ids: { number } = {}
				for _, m in res.matches do
					if m.tab_id ~= nil then
						table.insert(ids, m.tab_id)
					end
				end
				return ids, res.empty_state, res.items
			end

			-- Field 1: tab name
			local m_tab = matched_ids("mid-idle")
			harness.assert_deep_eq(m_tab, { 3 }, "field 1: matches tab name case-insensitively")

			-- Field 2: session/group name
			local m_sess = matched_ids("TRAIN")
			harness.assert_deep_eq(m_sess, { 5, 6 }, "field 2: matches session/group name case-insensitively")

			-- Field 3: host name
			local m_host = matched_ids("GPU-BOX")
			harness.assert_deep_eq(m_host, { 5, 6 }, "field 3: matches host name case-insensitively")

			-- Field 4: program / agent / model name
			local m_agent = matched_ids("CLAUDE-OPUS")
			harness.assert_deep_eq(m_agent, { 4 }, "field 4: matches agent model/program name on pinned tab once")
			local m_prog = matched_ids("cargo")
			harness.assert_deep_eq(m_prog, { 2 }, "field 4: matches split pane program name")

			-- Field 5: pane title inside multi-pane tab in non-current/folded session
			local res_pane = search_picker.filter_matches(snap, view, summary, resolution, eval, "PYTEST-RUNNER")
			harness.assert_eq(#res_pane.matches, 1, "field 5: matches split pane title case-insensitively")
			harness.assert_eq(res_pane.matches[1].tab_id, 6, "field 5: matched tab is GPU-Work (6)")
			harness.assert_eq(res_pane.matches[1].target_pane_id, 8589934595, "field 5: targets the matched split pane")

			-- Multi-token across host + pane title
			local m_multi = matched_ids("gpu-box pytest-runner")
			harness.assert_deep_eq(m_multi, { 6 }, "multi-token query matches across host + pane title")

			-- Unmatched query -> explicit "No sessions match" empty state
			local m_none, empty_none, items_none = matched_ids("zzz-does-not-exist")
			harness.assert_deep_eq(m_none, {}, "unmatched query returns 0 matches")
			harness.assert_eq(empty_none, "No sessions match", 'unmatched query sets empty_state = "No sessions match"')
			harness.assert_eq(items_none[1].label, "No sessions match", 'unmatched query item label is "No sessions match"')

			-- Clear query ("") restores all visible sessions
			local m_all, empty_all = matched_ids("")
			harness.assert_eq(empty_all, nil, "cleared query has no empty state")
			harness.assert_eq(#m_all, 7, "cleared query restores all 7 visible tabs (including offline-box under All hosts)")

			-- 3. Active Host filter strictly respected by Search (excluding gpu-box hides pytest-runner!)
			instance:handle(snap, { kind = "pick_result", pick_kind = "view_filter_menu", choice_id = "host:gpu-box" })
			local view_no_gpu = instance:get_window_view()
			local eval_no_gpu = filters.evaluate(snap, view_no_gpu, summary, resolution, filters.new_tracker())
			local res_filtered_out = search_picker.filter_matches(snap, view_no_gpu, summary, resolution, eval_no_gpu, "pytest-runner")
			harness.assert_eq(#res_filtered_out.matches, 0, "Host filter hides gpu-box tabs from Search")
			harness.assert_eq(res_filtered_out.empty_state, "No sessions match", "filtered-out query returns No sessions match")

			-- Active Status filter clearing all 6 statuses -> empty picker shows "No sessions to show"
			instance:handle(snap, { kind = "pick_result", pick_kind = "status_filter", choice_id = "status:all" }) -- clears all 6
			local out_zero_vis = instance:handle(snap, { kind = "command", id = "search_sessions" })
			local req_zero_vis = find_pick_request(out_zero_vis.effects, "search_sessions")
			harness.assert_eq(req_zero_vis.items[1].label, "No sessions to show", 'zero visible rows shows "No sessions to show"')

			-- Empty workspace with zero sessions/tabs -> "No sessions to show"
			local empty_snap: Snapshot = {
				now_ms = snap.now_ms,
				hosts = { { id = 1, name = "local", kind = "local", state = "connected", current = true, sessions = {}, panes = {} } },
				sessions = {},
				tabs = {},
				panes = {},
				agents = {},
				focused_pane = nil,
			}
			local empty_core = core.new({ schema = 1, onboarding_shown = true })
			empty_core:handle(empty_snap, { kind = "window_start" })
			local empty_search = empty_core:handle(empty_snap, { kind = "command", id = "search_sessions" })
			local empty_req = find_pick_request(empty_search.effects, "search_sessions")
			harness.assert_eq(empty_req.items[1].label, "No sessions to show", 'empty workspace shows "No sessions to show"')

			-- 4. Escape clears in-memory search_query without persisting to tern.kv; Enter opens cross-session match without mutating folds
			instance:handle(snap, { kind = "pick_result", pick_kind = "view_filter_menu", choice_id = "act:reset_defaults" })
			instance:get_window_view().search_query = "pytest"
			local esc_out = instance:handle(snap, { kind = "pick_result", pick_kind = "search_sessions", choice_id = nil })
			harness.assert_eq(esc_out.action_handled, true, "Search Escape handled")
			harness.assert_eq(esc_out.persisted_dirty, false, "Search Escape never marks persisted dirty")
			harness.assert_eq(instance:get_window_view().search_query, "", "Search Escape clears search_query")
			local encoded = tjson.encode(instance:get_persisted_state(tjson.array_tag))
			harness.assert_true(string.find(encoded, "pytest", 1, true) == nil, "search text never persisted in tern.kv")

			local enter_out = instance:handle(snap, { kind = "pick_result", pick_kind = "search_sessions", choice_id = "open_tab:6" })
			harness.assert_eq(enter_out.action_handled, true, "Search Enter handled")
			harness.assert_deep_eq(
				enter_out.effects,
				{
					{ kind = "switch_session", session_id = 20 },
					{ kind = "focus_pane", pane_id = 8589934594 },
				},
				"Search Enter switches session and focuses target pane without mutating Tern's saved folds"
			)
		end,
	},
	{
		-- Catches user-visible bug: single-host Search clutters every PickItem.label with the local machine hostname,
		-- or suppressing the redundant single-host label breaks multi-host Search labels / hostname matching.
		name = "single-host Search omits redundant local hostname from PickItem.label while multi-host Search keeps remote hostnames",
		fn = function()
			local single_snap: Snapshot = {
				now_ms = 1700000000000,
				hosts = {
					{
						id = 1,
						name = "workstation-local",
						kind = "local",
						state = "connected",
						current = true,
						sessions = { 10 },
						panes = { 101, 102 },
					},
				},
				sessions = {
					{ id = 10, name = "Platform", host = 1, current = true, locked = false, tabs = 2 },
				},
				tabs = {
					{ id = 1, session = 10, position = 1, pane = 101, name = "API-migration", cwd = "/repo", program = "omp", title = "omp", panes = 1, busy = false },
					{ id = 2, session = 10, position = 2, pane = 102, name = "Release-notes", cwd = "/repo", program = "zsh", title = "zsh", panes = 1, busy = false },
				},
				panes = {
					{ pane = 101, tab = 1, title = "omp", cwd = "/repo", program = "omp", busy = false, kind = "agent", focused = true, alert = false },
					{ pane = 102, tab = 2, title = "zsh", cwd = "/repo", program = "zsh", busy = false, kind = "terminal", focused = false, alert = false },
				},
				agents = {
					{ pane = 101, command = "omp", cwd = "/repo", state = "idle" },
				},
				focused_pane = 101,
			}

			local single_core = core.new({
				schema = 1,
				onboarding_shown = true,
				pins = {
					{
						id = "pin-api",
						key = {
							host_name = "workstation-local",
							session_name = "Platform",
							tab_name = "API-migration",
							fallback_title = "omp",
							fallback_cwd = "/repo",
							fallback_program = "omp",
						},
					},
				},
			})
			single_core:handle(single_snap, { kind = "window_start" })
			local single_out = single_core:handle(single_snap, { kind = "command", id = "search_sessions" })
			local single_req = find_pick_request(single_out.effects, "search_sessions")
			harness.assert_eq(#single_req.items, 2, "single-host search lists pinned + ordinary tab")
			for _, item in single_req.items do
				harness.assert_true(
					string.find(string.lower(item.label), "workstation-local", 1, true) == nil,
					"single-host PickItem.label must omit redundant local hostname: " .. item.label
				)
			end

			-- Lower-level seam: filter_matches still matches host_term even when single-host omits it from PickItem.label.
			local single_summary = single_core:get_status_summary()
			local single_view = single_core:get_window_view()
			local single_res = pins.resolve(single_core:get_persisted_state().pins, single_snap, nil)
			local single_eval = filters.evaluate(single_snap, single_view, single_summary, single_res, filters.new_tracker())
			local host_match = search_picker.filter_matches(single_snap, single_view, single_summary, single_res, single_eval, "workstation-local")
			harness.assert_eq(#host_match.matches, 2, "single-host filter_matches still matches host_term")

			-- Multi-host Search keeps remote hostname ("gpu-box") in PickItem.label.
			local multi_snap = make_multi_host_workspace()
			local multi_core = core.new({ schema = 1, onboarding_shown = true })
			multi_core:handle(multi_snap, { kind = "window_start" })
			local multi_out = multi_core:handle(multi_snap, { kind = "command", id = "search_sessions" })
			local multi_req = find_pick_request(multi_out.effects, "search_sessions")
			local gpu_item: PickChoiceProjection? = nil
			for _, item in multi_req.items do
				if item.id == "open_tab:6" then
					gpu_item = item
					break
				end
			end
			harness.assert_true(gpu_item ~= nil, "multi-host GPU-Work item present")
			if gpu_item ~= nil then
				harness.assert_true(
					string.find(string.lower(gpu_item.label), "gpu-box", 1, true) ~= nil,
					"multi-host PickItem.label keeps gpu-box hostname: " .. gpu_item.label
				)
			end
		end,
	},
}

return cases
