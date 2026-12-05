--!strict
-- Seam 2 black-box tests for filters, sorting, and visual-order stepping:
-- Unified View/Filter & Status cx:pick menus, uniform Host/Status filtering (with multi-pane any-pane matching),
-- 3-option Sort leaving Pinned untouched, Reset to defaults preserving folds, per-window vs tern.kv persistence,
-- contextual focused/new-tab exemption & golden-master sidebar-shape CSS, sorted move_tab refusal,
-- #widgetbar active-filter indicator, and visual-order tab stepping.

local fs = require("@lune/fs")
local harness = require("./harness")
local core = require("../tern/lib/core")
local types = require("../tern/lib/types")

type Snapshot = types.Snapshot
type HostSnapshot = types.HostSnapshot
type SessionSnapshot = types.SessionSnapshot
type TabSnapshot = types.TabSnapshot
type PaneSnapshot = types.PaneSnapshot
type AgentSnapshot = types.AgentSnapshot
type PickChoiceProjection = types.PickChoiceProjection
type PickRequestProjection = types.PickRequestProjection

local function find_pick_request(effects: { types.Effect }, expected_kind: string): PickRequestProjection
	for _, eff in effects do
		if eff.kind == "pick" and eff.request.kind == expected_kind then
			return eff.request
		end
	end
	error("Expected pick effect with kind=" .. expected_kind)
end

local function find_pick_item(items: { PickChoiceProjection }, id: string): PickChoiceProjection?
	for _, item in items do
		if item.id == id then
			return item
		end
	end
	return nil
end

local function make_multi_host_workspace(now_ms: number?): Snapshot
	return {
		now_ms = now_ms or 1700000000000,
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
				panes = { 8589934593, 8589934594 },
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
			{ id = 11, name = "Beta", host = 1, current = false, locked = false, tabs = 1 },
			{ id = 20, name = "Train", host = 2, current = false, locked = false, tabs = 2 },
			{ id = 30, name = "Archive", host = 3, current = false, locked = false, tabs = 1 },
		},
		tabs = {
			-- Tab 1 (local/Alpha): focused plain shell -> status "other"
			{ id = 1, session = 10, position = 1, pane = 101, name = "Zeta-Shell", cwd = "/repo", program = "zsh", title = "zsh", panes = 1, busy = false },
			-- Tab 2 (local/Alpha): multi-pane tab: pane 102 (waiting_input -> needs) + pane 103 (working)
			{ id = 2, session = 10, position = 2, pane = 102, name = "Alpha-Split", cwd = "/repo", program = "omp", title = "omp", panes = 2, busy = true },
			-- Tab 3 (local/Alpha): idle agent
			{ id = 3, session = 10, position = 3, pane = 104, name = "Mid-Idle", cwd = "/repo", program = "omp", title = "omp", panes = 1, busy = false },
			-- Tab 4 (local/Beta): working agent
			{ id = 4, session = 11, position = 1, pane = 105, name = "Beta-Work", cwd = "/repo", program = "omp", title = "omp", panes = 1, busy = true },
			-- Tab 5 (gpu-box/Train): failed agent (pinned in tests)
			{ id = 5, session = 20, position = 1, pane = 8589934593, name = "GPU-Fail", cwd = "/srv", program = "omp", title = "omp", panes = 1, busy = false },
			-- Tab 6 (gpu-box/Train): idle agent
			{ id = 6, session = 20, position = 2, pane = 8589934594, name = "GPU-Idle", cwd = "/srv", program = "omp", title = "omp", panes = 1, busy = false },
			-- Tab 7 (offline-box/Archive): plain shell on stalled remote host
			{ id = 7, session = 30, position = 1, pane = 12884901889, name = "Stalled-Tab", cwd = "/old", program = "zsh", title = "zsh", panes = 1, busy = false },
		},
		panes = {
			{ pane = 101, tab = 1, title = "zsh", cwd = "/repo", program = "zsh", busy = false, kind = "terminal", focused = true, alert = false },
			{ pane = 102, tab = 2, title = "omp", cwd = "/repo", program = "omp", busy = false, kind = "agent", focused = false, alert = false },
			{ pane = 103, tab = 2, title = "omp-worker", cwd = "/repo", program = "omp", busy = true, kind = "agent", focused = false, alert = false },
			{ pane = 104, tab = 3, title = "omp", cwd = "/repo", program = "omp", busy = false, kind = "agent", focused = false, alert = false },
			{ pane = 105, tab = 4, title = "omp", cwd = "/repo", program = "omp", busy = true, kind = "agent", focused = false, alert = false },
			{ pane = 8589934593, tab = 5, title = "omp", cwd = "/srv", program = "omp", busy = false, kind = "agent", focused = false, alert = false, error = "OOM" },
			{ pane = 8589934594, tab = 6, title = "omp", cwd = "/srv", program = "omp", busy = false, kind = "agent", focused = false, alert = false },
			{ pane = 12884901889, tab = 7, title = "zsh", cwd = "/old", program = "zsh", busy = false, kind = "terminal", focused = false, alert = false },
		},
		agents = {
			{ pane = 102, command = "omp", cwd = "/repo", state = "waiting_input", last_message = "Approve?" },
			{ pane = 103, command = "omp", cwd = "/repo", state = "working" },
			{ pane = 104, command = "omp", cwd = "/repo", state = "idle" },
			{ pane = 105, command = "omp", cwd = "/repo", state = "working" },
			{ pane = 8589934593, command = "omp", cwd = "/srv", state = "idle", delivery_error = "OOM" },
			{ pane = 8589934594, command = "omp", cwd = "/srv", state = "idle" },
		},
		focused_pane = 101,
	}
end

local cases: { harness.TestCase } = {
	{
		-- Catches user-visible bug: unified View/Filter menu or Status picker omits required controls,
		-- adds forbidden Date created / Asc-Desc / Pinned status items, or fails to invoke native session actions.
		name = "view_filter_menu and status_filter pickers expose exact spec controls with zero forbidden items",
		fn = function()
			local snap = make_multi_host_workspace()
			local instance = core.new({ schema = 1, onboarding_shown = true })
			instance:handle(snap, { kind = "window_start" })

			-- Open unified View/Filter menu
			local out_menu = instance:handle(snap, { kind = "command", id = "view_filter_menu" })
			harness.assert_eq(out_menu.action_handled, true, "view_filter_menu command handled")
			local menu = find_pick_request(out_menu.effects, "view_filter_menu")

			-- Group by: Host, Group, Status
			harness.assert_true(find_pick_item(menu.items, "group:host") ~= nil, "has Group by Host")
			harness.assert_true(find_pick_item(menu.items, "group:group") ~= nil, "has Group by Group")
			harness.assert_true(find_pick_item(menu.items, "group:status") ~= nil, "has Group by Status")

			-- Sort by: strictly 3 options (Manual, Recent state age, Name A-Z)
			local sort_items = {}
			for _, item in menu.items do
				if item.group == "Sort by" then
					table.insert(sort_items, item.id)
				end
			end
			harness.assert_deep_eq(
				sort_items,
				{ "sort:manual", "sort:state_age", "sort:name" },
				"Sort by has strictly 3 options without Date created or Asc/Desc"
			)

			-- Hosts: All hosts, Online only, and per-host items
			harness.assert_true(find_pick_item(menu.items, "hosts:all") ~= nil, "has All hosts")
			harness.assert_true(find_pick_item(menu.items, "hosts:online") ~= nil, "has Online only")
			harness.assert_true(find_pick_item(menu.items, "host:local") ~= nil, "has local host toggle")
			harness.assert_true(find_pick_item(menu.items, "host:gpu-box") ~= nil, "has gpu-box host toggle")
			harness.assert_true(find_pick_item(menu.items, "host:offline-box") ~= nil, "has offline-box host toggle")

			-- Status: All statuses + 5 statuses + No status, strictly NO Pinned toggle
			local status_ids = {}
			for _, item in menu.items do
				if item.group == "Status" then
					table.insert(status_ids, item.id)
					harness.assert_true(
						string.find(string.lower(item.label), "pinned", 1, true) == nil,
						"Status group must never include a Pinned toggle: " .. item.label
					)
				end
			end
			harness.assert_deep_eq(
				status_ids,
				{ "status:all", "status:needs", "status:failed", "status:done", "status:working", "status:idle", "status:other" },
				"Status section has All statuses + 5 statuses + No status"
			)

			-- Native session actions & Reset to defaults
			harness.assert_true(find_pick_item(menu.items, "act:collapse_all") ~= nil, "has Collapse all sessions")
			harness.assert_true(find_pick_item(menu.items, "act:expand_all") ~= nil, "has Expand all sessions")
			harness.assert_true(find_pick_item(menu.items, "act:new_group") ~= nil, "has New group")
			harness.assert_true(find_pick_item(menu.items, "act:reset_defaults") ~= nil, "has Reset to defaults")

			-- Selecting native session commands emits exact built-in Tern commands
			local col_out = instance:handle(snap, { kind = "pick_result", pick_kind = "view_filter_menu", choice_id = "act:collapse_all" })
			harness.assert_deep_eq(col_out.effects, { { kind = "command", command = "collapse_all_sessions" } }, "Collapse all delegates to native collapse_all_sessions")

			local exp_out = instance:handle(snap, { kind = "pick_result", pick_kind = "view_filter_menu", choice_id = "act:expand_all" })
			harness.assert_deep_eq(exp_out.effects, { { kind = "command", command = "expand_all_sessions" } }, "Expand all delegates to native expand_all_sessions")

			local new_out = instance:handle(snap, { kind = "pick_result", pick_kind = "view_filter_menu", choice_id = "act:new_group" })
			harness.assert_deep_eq(new_out.effects, { { kind = "command", command = "new_session" } }, "New group delegates to native new_session")

			-- Dedicated status_filter shortcut opens focused Status picker without Pinned
			local st_out = instance:handle(snap, { kind = "command", id = "status_filter" })
			local st_pick = find_pick_request(st_out.effects, "status_filter")
			local st_ids = {}
			for _, item in st_pick.items do
				table.insert(st_ids, item.id)
				harness.assert_true(string.find(string.lower(item.label), "pinned", 1, true) == nil, "status_filter must omit Pinned")
			end
			harness.assert_deep_eq(
				st_ids,
				{ "status:all", "status:needs", "status:failed", "status:done", "status:working", "status:idle", "status:other" },
				"status_filter lists All statuses + 5 statuses + No status"
			)
		end,
	},
	{
		-- Catches user-visible bug: Host or Status filter fails to hide Pinned rows uniformly,
		-- or multi-pane tab fails any-pane Status matching (e.g., Needs you + Working tab disappears when filtering Working).
		name = "applies Host and Status filters uniformly across ordinary tabs and Pinned with multi-pane any-pane matching",
		fn = function()
			local snap = make_multi_host_workspace()
			-- Pin tab 5 (GPU-Fail on gpu-box) and tab 7 (Stalled-Tab on offline-box)
			local instance = core.new({
				schema = 1,
				onboarding_shown = true,
				pins = {
					{
						id = "pin-gpu",
						key = { host_name = "gpu-box", session_name = "Train", tab_name = "GPU-Fail", fallback_title = "omp", fallback_cwd = "/srv", fallback_program = "omp" },
					},
					{
						id = "pin-off",
						key = { host_name = "offline-box", session_name = "Archive", tab_name = "Stalled-Tab", fallback_title = "zsh", fallback_cwd = "/old", fallback_program = "zsh" },
					},
				},
			})
			instance:handle(snap, { kind = "window_start" })

			-- 1. Hosts: Online only -> hides offline-box pinned tab (pane 12884901889) uniformly while keeping gpu-box pin visible
			local online_out = instance:handle(snap, { kind = "pick_result", pick_kind = "view_filter_menu", choice_id = "hosts:online" })
			harness.assert_eq(online_out.persisted_dirty, true, "hosts:online updates defaults")
			harness.assert_eq(instance:get_window_view().hosts_mode, "online", "hosts_mode is online")
			harness.assert_true(
				string.find(online_out.sidebar_shape_css, 'data%-pane="8589934593"[^}]+order: %-9000;') ~= nil,
				"online pin GPU-Fail remains lifted"
			)
			harness.assert_true(
				string.find(online_out.sidebar_shape_css, 'data%-pane="12884901889"[^}]+display: none;') ~= nil,
				"offline pinned tab Stalled-Tab hidden uniformly by Online only host filter"
			)
			-- Filter widget pill shows active-filter indicator while Eye widget pill preserves live waiting counts
			harness.assert_true(
				string.find(online_out.filter_widget.text, "Filtered", 1, true) ~= nil,
				"Filter pill shows active-filter indicator: " .. online_out.filter_widget.text
			)
			harness.assert_true(
				string.find(online_out.activity_widget.text, "1", 1, true) ~= nil,
				"Eye pill preserves live waiting count: " .. online_out.activity_widget.text
			)

			-- 2. Custom host filter: toggle off gpu-box from all -> hides BOTH gpu-box ordinary AND pinned tabs
			instance:handle(snap, { kind = "pick_result", pick_kind = "view_filter_menu", choice_id = "hosts:all" })
			local custom_out = instance:handle(snap, { kind = "pick_result", pick_kind = "view_filter_menu", choice_id = "host:gpu-box" })
			harness.assert_eq(instance:get_window_view().hosts_mode, "custom", "unchecking gpu-box enters custom hosts mode")
			harness.assert_true(
				string.find(custom_out.sidebar_shape_css, 'data%-pane="8589934593"[^}]+display: none;') ~= nil,
				"gpu-box pinned tab hidden by custom host filter"
			)
			harness.assert_true(
				string.find(custom_out.sidebar_shape_css, 'data%-pane="8589934594"[^}]+display: none;') ~= nil,
				"gpu-box ordinary tab hidden by custom host filter"
			)

			-- 3. Status filter: isolate ONLY "working" -> multi-pane Alpha-Split (pane 102: needs + pane 103: working) MUST MATCH!
			instance:handle(snap, { kind = "pick_result", pick_kind = "view_filter_menu", choice_id = "act:reset_defaults" })
			instance:handle(snap, { kind = "pick_result", pick_kind = "status_filter", choice_id = "status:all" }) -- clear all 6
			local work_out = instance:handle(snap, { kind = "pick_result", pick_kind = "status_filter", choice_id = "status:working" })
			harness.assert_deep_eq(instance:get_window_view().statuses, { "working" }, "only working status active")

			-- Tab 2 (Alpha-Split, primary pane 102) has highest status "needs" BUT pane 103 is "working" -> MUST NOT be hidden!
			harness.assert_true(
				string.find(work_out.sidebar_shape_css, 'data%-pane="102"[^}]+display: none;') == nil,
				"multi-pane tab Alpha-Split matches Status=working via second pane: " .. work_out.sidebar_shape_css
			)
			-- Tab 4 (Beta-Work, pane 105) is working -> NOT hidden
			harness.assert_true(
				string.find(work_out.sidebar_shape_css, 'data%-pane="105"[^}]+display: none;') == nil,
				"working tab Beta-Work stays visible"
			)
			-- Tab 3 (Mid-Idle, pane 104) is idle -> HIDDEN
			harness.assert_true(
				string.find(work_out.sidebar_shape_css, 'data%-pane="104"[^}]+display: none;') ~= nil,
				"idle tab Mid-Idle hidden by Status=working filter"
			)
			-- Pinned Tab 5 (GPU-Fail, pane 8589934593) is failed -> HIDDEN uniformly from Pinned!
			harness.assert_true(
				string.find(work_out.sidebar_shape_css, 'data%-pane="8589934593"[^}]+display: none;') ~= nil,
				"failed pinned tab GPU-Fail hidden uniformly by Status=working filter"
			)
			-- Focused Tab 1 (Zeta-Shell, pane 101) is "other" (outside filter) -> contextually EXEMPT (NOT display: none!)
			harness.assert_true(
				string.find(work_out.sidebar_shape_css, 'data%-pane="101"[^}]+display: none;') == nil,
				"focused outside-filter tab Zeta-Shell stays contextually visible"
			)
			-- Live waiting/failed counts in Eye widget remain visible while Filter widget shows Filtered indicator
			harness.assert_true(string.find(work_out.activity_widget.text, "1", 1, true) ~= nil, "waiting count preserved on Eye pill")
			harness.assert_true(string.find(work_out.activity_widget.text, "1 failed", 1, true) ~= nil, "failed count preserved on Eye pill")
			harness.assert_true(string.find(work_out.filter_widget.text, "Filtered", 1, true) ~= nil, "Filtered indicator shown on Filter pill")
		end,
	},
	{
		-- Catches user-visible bug: Reset to defaults fails to restore all view/filter/sort/search fields,
		-- alters Tern's saved session folds or pinned_collapsed, or leaks search text / mixes per-window memory.
		name = "Reset to defaults preserves folds, and view/filter/sort stays per-window while saving defaults to tern.kv without search",
		fn = function()
			local tjson = harness.new_tern_json()
			local snap = make_multi_host_workspace()

			-- Window A and Window B boot from clean defaults
			local win_a = core.new({ schema = 1, onboarding_shown = true, pinned_collapsed = true })
			local win_b = core.new({ schema = 1, onboarding_shown = true, pinned_collapsed = false })
			win_a:handle(snap, { kind = "window_start" })
			win_b:handle(snap, { kind = "window_start" })

			-- Mutate Window A: Group=group, Sort=name, Hosts=online, remove "idle" from statuses, set in-memory search_query
			win_a:handle(snap, { kind = "pick_result", pick_kind = "view_filter_menu", choice_id = "group:group" })
			win_a:handle(snap, { kind = "pick_result", pick_kind = "view_filter_menu", choice_id = "sort:name" })
			win_a:handle(snap, { kind = "pick_result", pick_kind = "view_filter_menu", choice_id = "hosts:online" })
			win_a:handle(snap, { kind = "pick_result", pick_kind = "status_filter", choice_id = "status:idle" })
			win_a:get_window_view().search_query = "hetzner"

			-- Window B's active in-memory view stays completely unaffected
			local view_b = win_b:get_window_view()
			harness.assert_eq(view_b.group_by, "host", "Window B group_by untouched")
			harness.assert_eq(view_b.sort_by, "manual", "Window B sort_by untouched")
			harness.assert_eq(view_b.hosts_mode, "all", "Window B hosts_mode untouched")
			harness.assert_eq(#view_b.statuses, 6, "Window B statuses untouched")

			-- Serialize Window A to tern.kv JSON -> fresh Window C inherits Window A's last-changed defaults, NEVER search_query
			local encoded = tjson.encode(win_a:get_persisted_state(tjson.array_tag))
			harness.assert_true(string.find(encoded, "hetzner", 1, true) == nil, "search_query must NEVER persist in tern.kv: " .. encoded)
			harness.assert_true(string.find(encoded, '"selected_hosts":%[%]') ~= nil, "empty selected_hosts persists as []")

			local win_c = core.new(tjson.decode(encoded))
			local view_c = win_c:get_window_view()
			harness.assert_eq(view_c.group_by, "group", "fresh Window C inherits saved group_by=group")
			harness.assert_eq(view_c.sort_by, "name", "fresh Window C inherits saved sort_by=name")
			harness.assert_eq(view_c.hosts_mode, "online", "fresh Window C inherits saved hosts_mode=online")
			harness.assert_eq(#view_c.statuses, 5, "fresh Window C inherits 5 saved statuses")
			harness.assert_eq(view_c.search_query, "", "fresh Window C starts with empty search_query")

			-- Reset to defaults on Window A: restores defaults + clears search_query WITHOUT touching folds or pinned_collapsed
			local reset_out = win_a:handle(snap, { kind = "pick_result", pick_kind = "view_filter_menu", choice_id = "act:reset_defaults" })
			harness.assert_eq(reset_out.persisted_dirty, true, "Reset persists restored defaults")
			local view_a = win_a:get_window_view()
			harness.assert_eq(view_a.group_by, "host", "Reset restores group_by=host")
			harness.assert_eq(view_a.sort_by, "manual", "Reset restores sort_by=manual")
			harness.assert_eq(view_a.hosts_mode, "all", "Reset restores hosts_mode=all")
			harness.assert_deep_eq(view_a.selected_hosts, {}, "Reset clears selected_hosts")
			harness.assert_deep_eq(view_a.statuses, { "needs", "failed", "done", "working", "idle", "other" }, "Reset restores all 6 statuses")
			harness.assert_eq(view_a.search_query, "", "Reset clears plugin search_query")
			harness.assert_eq(win_a:get_persisted_state().pinned_collapsed, true, "Reset preserves pinned_collapsed")

			-- Must NOT emit collapse_all_sessions or expand_all_sessions (Tern's saved session folds untouched!)
			for _, eff in reset_out.effects do
				if eff.kind == "command" then
					harness.assert_true(
						eff.command ~= "collapse_all_sessions" and eff.command ~= "expand_all_sessions",
						"Reset to defaults must never touch Tern's saved session folds"
					)
				end
			end
		end,
	},
	{
		-- Catches user-visible bug: Recent state age sorts oldest-first or puts unknown first,
		-- Name (A-Z) misorders ordinary tabs, Sort mutates Pinned order, or move_tab_left/right fails to guard sorted unpinned tabs.
		name = "sorts ordinary tabs by Recent state age (newest first, unknown last) and Name (A-Z) without touching Pinned, and guards move_tab while sorted",
		fn = function()
			local t0 = 1700000000000
			local snap: Snapshot = {
				now_ms = t0,
				hosts = {
					{ id = 1, name = "local", kind = "local", state = "connected", current = true, sessions = { 10 }, panes = { 101, 102, 103, 104, 105 } },
				},
				sessions = {
					{ id = 10, name = "Work", host = 1, current = true, locked = false, tabs = 5 },
				},
				tabs = {
					-- Pinned #1 (Z-Pin) and Pinned #2 (A-Pin) — manual pin order is Z-Pin BEFORE A-Pin even under Name (A-Z)!
					{ id = 1, session = 10, position = 1, pane = 101, name = "Z-Pin", cwd = "/repo", program = "omp", title = "Z-Pin", panes = 1, busy = false },
					{ id = 2, session = 10, position = 2, pane = 102, name = "A-Pin", cwd = "/repo", program = "omp", title = "A-Pin", panes = 1, busy = false },
					-- Ordinary tabs: Zeta (no observed timestamp -> unknown last), Beta (older change), Alpha (newest change)
					{ id = 3, session = 10, position = 3, pane = 103, name = "Zeta", cwd = "/repo", program = "zsh", title = "Zeta", panes = 1, busy = false },
					{ id = 4, session = 10, position = 4, pane = 104, name = "Beta", cwd = "/repo", program = "omp", title = "Beta", panes = 1, busy = false },
					{ id = 5, session = 10, position = 5, pane = 105, name = "Alpha", cwd = "/repo", program = "omp", title = "Alpha", panes = 1, busy = false },
				},
				panes = {
					{ pane = 101, tab = 1, title = "Z-Pin", cwd = "/repo", program = "omp", busy = false, kind = "agent", focused = false },
					{ pane = 102, tab = 2, title = "A-Pin", cwd = "/repo", program = "omp", busy = false, kind = "agent", focused = false },
					{ pane = 103, tab = 3, title = "Zeta", cwd = "/repo", program = "zsh", busy = false, kind = "terminal", focused = true },
					{ pane = 104, tab = 4, title = "Beta", cwd = "/repo", program = "omp", busy = false, kind = "agent", focused = false },
					{ pane = 105, tab = 5, title = "Alpha", cwd = "/repo", program = "omp", busy = false, kind = "agent", focused = false },
				},
				agents = {
					{ pane = 101, command = "omp", cwd = "/repo", state = "idle" },
					{ pane = 102, command = "omp", cwd = "/repo", state = "idle" },
					{ pane = 104, command = "omp", cwd = "/repo", state = "idle" },
					{ pane = 105, command = "omp", cwd = "/repo", state = "idle" },
				},
				focused_pane = 103,
			}

			local instance = core.new({
				schema = 1,
				onboarding_shown = true,
				pins = {
					{ id = "pin-z", key = { host_name = "local", session_name = "Work", tab_name = "Z-Pin", fallback_title = "Z-Pin", fallback_cwd = "/repo", fallback_program = "omp" } },
					{ id = "pin-a", key = { host_name = "local", session_name = "Work", tab_name = "A-Pin", fallback_title = "A-Pin", fallback_cwd = "/repo", fallback_program = "omp" } },
				},
			})
			instance:handle(snap, { kind = "window_start" })

			-- Record observed transitions: Beta changes at +10s (older), Alpha changes at +30s (newest); Zeta stays unknown (nil)
			snap.now_ms = t0 + 10000
			snap.agents[3].state = "working"
			instance:handle(snap, { kind = "agent_state", pane = 104, old = "idle", new = "working" })
			snap.now_ms = t0 + 30000
			snap.agents[4].state = "working"
			instance:handle(snap, { kind = "agent_state", pane = 105, old = "idle", new = "working" })

			-- 1. Sort by Recent state age: Alpha (newest +30s) -> Beta (+10s) -> Zeta (unknown nil last); Pinned stays Z-Pin (-9000) before A-Pin (-8999)
			local age_out = instance:handle(snap, { kind = "pick_result", pick_kind = "view_filter_menu", choice_id = "sort:state_age" })
			local age_css = age_out.sidebar_shape_css
			harness.assert_true(string.find(age_css, 'data%-pane="101"[^}]+order: %-9000;') ~= nil, "Z-Pin keeps pin order -9000")
			harness.assert_true(string.find(age_css, 'data%-pane="102"[^}]+order: %-8999;') ~= nil, "A-Pin keeps pin order -8999")
			local ord_alpha = tonumber(string.match(age_css, 'data%-pane="105"[^}]+order: (%-?%d+);'))
			local ord_beta = tonumber(string.match(age_css, 'data%-pane="104"[^}]+order: (%-?%d+);'))
			local ord_zeta = tonumber(string.match(age_css, 'data%-pane="103"[^}]+order: (%-?%d+);'))
			harness.assert_true(
				ord_alpha ~= nil and ord_beta ~= nil and ord_zeta ~= nil and ord_alpha < ord_beta and ord_beta < ord_zeta,
				string.format("Recent state age orders Alpha (%s) < Beta (%s) < unknown Zeta (%s)", tostring(ord_alpha), tostring(ord_beta), tostring(ord_zeta))
			)

			-- 2. Sort by Name (A-Z): Alpha < Beta < Zeta; Pinned STILL stays Z-Pin (-9000) before A-Pin (-8999)
			local name_out = instance:handle(snap, { kind = "pick_result", pick_kind = "view_filter_menu", choice_id = "sort:name" })
			local name_css = name_out.sidebar_shape_css
			harness.assert_true(string.find(name_css, 'data%-pane="101"[^}]+order: %-9000;') ~= nil, "Name sort never touches Z-Pin order")
			harness.assert_true(string.find(name_css, 'data%-pane="102"[^}]+order: %-8999;') ~= nil, "Name sort never touches A-Pin order")
			local n_alpha = tonumber(string.match(name_css, 'data%-pane="105"[^}]+order: (%-?%d+);'))
			local n_beta = tonumber(string.match(name_css, 'data%-pane="104"[^}]+order: (%-?%d+);'))
			local n_zeta = tonumber(string.match(name_css, 'data%-pane="103"[^}]+order: (%-?%d+);'))
			harness.assert_true(
				n_alpha ~= nil and n_beta ~= nil and n_zeta ~= nil and n_alpha < n_beta and n_beta < n_zeta,
				string.format("Name (A-Z) orders Alpha (%s) < Beta (%s) < Zeta (%s)", tostring(n_alpha), tostring(n_beta), tostring(n_zeta))
			)

			-- 3. While sorted (Name A-Z), move_tab_left/right on UNPINNED focused tab (pane 103) MUST refuse with explanatory toast
			local ref_left = instance:handle(snap, { kind = "override", id = "move_tab_left" })
			harness.assert_eq(ref_left.override_handled, true, "move_tab_left refused while sorted")
			harness.assert_eq(#ref_left.effects, 1, "sorted move refusal emits one toast")
			harness.assert_eq(ref_left.effects[1].kind, "toast", "sorted move refusal effect is toast")
			if ref_left.effects[1].kind == "toast" then
				harness.assert_true(
					string.find(string.lower(ref_left.effects[1].text .. " " .. (ref_left.effects[1].sub or "")), "manual", 1, true) ~= nil,
					"refusal toast explains switching Sort by to Manual"
				)
			end
			local ref_right = instance:handle(snap, { kind = "override", id = "move_tab_right" })
			harness.assert_eq(ref_right.override_handled, true, "move_tab_right refused while sorted")

			-- 4. While sorted, move_tab_left on PINNED focused tab (pane 102 = A-Pin) STILL reorders inside Pinned!
			snap.focused_pane = 102
			snap.panes[3].focused = false
			snap.panes[2].focused = true
			local pin_move = instance:handle(snap, { kind = "override", id = "move_tab_left" })
			harness.assert_eq(pin_move.override_handled, true, "pinned move_tab_left stays active while sorted")
			harness.assert_eq(pin_move.persisted_dirty, true, "pinned reorder persists while sorted")
			harness.assert_eq(instance:get_persisted_state().pins[1].key.tab_name, "A-Pin", "A-Pin moved above Z-Pin")

			-- 5. Return to Manual sort -> unpinned move_tab_left delegates directly to native Tern (override_handled = false)
			snap.focused_pane = 103
			snap.panes[2].focused = false
			snap.panes[3].focused = true
			instance:handle(snap, { kind = "pick_result", pick_kind = "view_filter_menu", choice_id = "sort:manual" })
			local native_move = instance:handle(snap, { kind = "override", id = "move_tab_left" })
			harness.assert_eq(native_move.override_handled, false, "unpinned move_tab_left delegates natively in Manual sort")
		end,
	},
	{
		-- Catches user-visible bug: newly created tab under active filter disappears immediately, clears active filters,
		-- stays stuck visible after focus moves away, or emits invalid/drifted sidebar-shape CSS.
		name = "exempts focused and newly-created outside-filter tabs until focus moves and matches golden sidebar-shape CSS",
		fn = function()
			local snap: Snapshot = {
				now_ms = 1700000000000,
				hosts = {
					{ id = 1, name = "local", kind = "local", state = "connected", current = true, sessions = { 10 }, panes = { 101, 102, 103 } },
				},
				sessions = {
					{ id = 10, name = "Work", host = 1, current = true, locked = false, tabs = 3 },
				},
				tabs = {
					{ id = 1, session = 10, position = 1, pane = 101, name = "Pinned-Work", cwd = "/repo", program = "omp", title = "omp", panes = 1, busy = true },
					{ id = 2, session = 10, position = 2, pane = 102, name = "Zeta-Work", cwd = "/repo", program = "omp", title = "omp", panes = 1, busy = true },
					{ id = 3, session = 10, position = 3, pane = 103, name = "Idle-Hidden", cwd = "/repo", program = "omp", title = "omp", panes = 1, busy = false },
				},
				panes = {
					{ pane = 101, tab = 1, title = "omp", cwd = "/repo", program = "omp", busy = true, kind = "agent", focused = false },
					{ pane = 102, tab = 2, title = "omp", cwd = "/repo", program = "omp", busy = true, kind = "agent", focused = true },
					{ pane = 103, tab = 3, title = "omp", cwd = "/repo", program = "omp", busy = false, kind = "agent", focused = false },
				},
				agents = {
					{ pane = 101, command = "omp", cwd = "/repo", state = "working" },
					{ pane = 102, command = "omp", cwd = "/repo", state = "working" },
					{ pane = 103, command = "omp", cwd = "/repo", state = "idle" },
				},
				focused_pane = 102,
			}

			local instance = core.new({
				schema = 1,
				onboarding_shown = true,
				pins = {
					{ id = "pin-1", key = { host_name = "local", session_name = "Work", tab_name = "Pinned-Work", fallback_title = "omp", fallback_cwd = "/repo", fallback_program = "omp" } },
				},
				defaults = {
					group_by = "host",
					sort_by = "name",
					hosts_mode = "all",
					selected_hosts = {},
					statuses = { "working" },
				},
			})
			instance:handle(snap, { kind = "window_start" })

			-- Simulate native new_tab creating plain-shell tab 4 ("Alpha-New", status "other", outside "working" filter)
			table.insert(snap.tabs, {
				id = 4,
				session = 10,
				position = 4,
				pane = 104,
				name = "Alpha-New",
				cwd = "/repo",
				program = "zsh",
				title = "zsh",
				panes = 1,
				busy = false,
			})
			table.insert(snap.panes, {
				pane = 104,
				tab = 4,
				title = "zsh",
				cwd = "/repo",
				program = "zsh",
				busy = false,
				kind = "terminal",
				focused = false,
			})
			-- tab_created arrives BEFORE focus moves -> active filter stays intact AND Alpha-New (104) is already exempt!
			local created_out = instance:handle(snap, { kind = "tab_created", tab = 4 })
			harness.assert_deep_eq(instance:get_window_view().statuses, { "working" }, "tab_created never clears active Status filter")
			harness.assert_true(
				string.find(created_out.sidebar_shape_css, 'data%-pane="104"[^}]+display: none;') == nil,
				"newly created tab stays contextually visible before focus lands"
			)

			-- Focus moves to the newly created tab 4 (pane 104) -> golden-master CSS matches reviewed snapshot!
			snap.focused_pane = 104
			snap.panes[2].focused = false
			snap.panes[4].focused = true
			local focused_new_out = instance:handle(snap, { kind = "focus", pane = 104, tab = 4 })
			local golden = fs.readFile("tests/golden/sidebar_shape_filtered_sorted.css")
			harness.assert_eq(focused_new_out.sidebar_shape_css, golden, "filtered + sorted + exempt sidebar-shape CSS matches golden file")

			-- Theme & scope invariants on golden CSS
			local without_id = string.gsub(focused_new_out.sidebar_shape_css, "aside#sidebar", "")
			harness.assert_true(string.find(without_id, "#[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]") == nil, "zero hardcoded hex colors")
			harness.assert_true(string.find(focused_new_out.sidebar_shape_css, "nav%-head") == nil, "zero .nav-head hacks")
			harness.assert_true(string.find(focused_new_out.sidebar_shape_css, "Filtered", 1, true) == nil, "zero inline Filtered banner in sidebar CSS")

			-- Focus moves away to matching tab 2 (pane 102) -> Alpha-New (104) loses exemption and becomes display: none!
			snap.focused_pane = 102
			snap.panes[4].focused = false
			snap.panes[2].focused = true
			local moved_out = instance:handle(snap, { kind = "focus", pane = 102, tab = 2 })
			harness.assert_true(
				string.find(moved_out.sidebar_shape_css, 'data%-pane="104"[^}]+display: none;') ~= nil,
				"newly created outside-filter tab hides as soon as focus moves elsewhere: " .. moved_out.sidebar_shape_css
			)

			-- Layer 2 kill-switch immediately emits "" while Layer 1 Filter widget keeps active-filter indicator
			local off_out = instance:handle(snap, { kind = "command", id = "toggle_layer2" })
			harness.assert_eq(off_out.sidebar_shape_css, "", "toggle_layer2 clears filtered/sorted CSS immediately")
			harness.assert_true(string.find(off_out.filter_widget.text, "Filtered", 1, true) ~= nil, "Layer 1 Filter widget keeps Filtered indicator")
		end,
	},
	{
		-- Catches user-visible bug: next_tab/previous_tab/*_across_sessions steps into filtered-out or collapsed rows,
		-- ignores Pinned or active Sort order, or intercepts native Tern stepping in default view.
		name = "steps next_tab, previous_tab, and *_across_sessions in visible shaped order and delegates natively in default view",
		fn = function()
			local snap: Snapshot = {
				now_ms = 1700000000000,
				hosts = {
					{ id = 1, name = "local", kind = "local", state = "connected", current = true, sessions = { 10, 20 }, panes = { 101, 102, 103, 104, 201, 202, 203 } },
				},
				sessions = {
					{ id = 10, name = "Alpha", host = 1, current = true, locked = false, tabs = 4 },
					{ id = 20, name = "Beta", host = 1, current = false, locked = false, tabs = 3 },
				},
				tabs = {
					{ id = 1, session = 10, position = 1, pane = 101, name = "Zeta-Work", cwd = "/repo", program = "omp", title = "omp", panes = 1, busy = true },
					{ id = 2, session = 10, position = 2, pane = 102, name = "Mid-Idle", cwd = "/repo", program = "omp", title = "omp", panes = 1, busy = false },
					{ id = 3, session = 10, position = 3, pane = 103, name = "Alpha-Work", cwd = "/repo", program = "omp", title = "omp", panes = 1, busy = true },
					{ id = 4, session = 10, position = 4, pane = 104, name = "Alpha-Pin", cwd = "/repo", program = "omp", title = "omp", panes = 1, busy = true },
					{ id = 5, session = 20, position = 1, pane = 201, name = "Beta-Pin", cwd = "/repo", program = "omp", title = "omp", panes = 1, busy = true },
					{ id = 6, session = 20, position = 2, pane = 202, name = "Beta-Z", cwd = "/repo", program = "omp", title = "omp", panes = 1, busy = true },
					{ id = 7, session = 20, position = 3, pane = 203, name = "Beta-A", cwd = "/repo", program = "omp", title = "omp", panes = 1, busy = true },
				},
				panes = {
					{ pane = 101, tab = 1, title = "omp", cwd = "/repo", program = "omp", busy = true, kind = "agent", focused = true },
					{ pane = 102, tab = 2, title = "omp", cwd = "/repo", program = "omp", busy = false, kind = "agent", focused = false },
					{ pane = 103, tab = 3, title = "omp", cwd = "/repo", program = "omp", busy = true, kind = "agent", focused = false },
					{ pane = 104, tab = 4, title = "omp", cwd = "/repo", program = "omp", busy = true, kind = "agent", focused = false },
					{ pane = 201, tab = 5, title = "omp", cwd = "/repo", program = "omp", busy = true, kind = "agent", focused = false },
					{ pane = 202, tab = 6, title = "omp", cwd = "/repo", program = "omp", busy = true, kind = "agent", focused = false },
					{ pane = 203, tab = 7, title = "omp", cwd = "/repo", program = "omp", busy = true, kind = "agent", focused = false },
				},
				agents = {
					{ pane = 101, command = "omp", cwd = "/repo", state = "working" },
					{ pane = 102, command = "omp", cwd = "/repo", state = "idle" },
					{ pane = 103, command = "omp", cwd = "/repo", state = "working" },
					{ pane = 104, command = "omp", cwd = "/repo", state = "working" },
					{ pane = 201, command = "omp", cwd = "/repo", state = "working" },
					{ pane = 202, command = "omp", cwd = "/repo", state = "working" },
					{ pane = 203, command = "omp", cwd = "/repo", state = "working" },
				},
				focused_pane = 101,
			}

			local function focus_pane(pane_id: number, session_id: number)
				snap.focused_pane = pane_id
				for _, p in snap.panes do
					p.focused = (p.pane == pane_id)
				end
				for _, s in snap.sessions do
					s.current = (s.id == session_id)
				end
			end

			-- 1. Default view (0 pins, all hosts, all statuses, Manual sort) -> ALL 4 overrides return false directly to native Tern
			local default_core = core.new({ schema = 1, onboarding_shown = true })
			default_core:handle(snap, { kind = "window_start" })
			for _, ov in { "next_tab", "previous_tab", "next_tab_across_sessions", "previous_tab_across_sessions" } do
				local out = default_core:handle(snap, { kind = "override", id = ov })
				harness.assert_eq(out.override_handled, false, ov .. " delegates to native Tern in default view")
				harness.assert_eq(#out.effects, 0, ov .. " emits zero effects in default view")
			end

			-- 2. Shaped view: pins [Beta-Pin (201), Alpha-Pin (104)], Sort=Name (A-Z), Status={working} (hides Mid-Idle 102!)
			local shaped = core.new({
				schema = 1,
				onboarding_shown = true,
				pins = {
					{ id = "pin-b", key = { host_name = "local", session_name = "Beta", tab_name = "Beta-Pin", fallback_title = "omp", fallback_cwd = "/repo", fallback_program = "omp" } },
					{ id = "pin-a", key = { host_name = "local", session_name = "Alpha", tab_name = "Alpha-Pin", fallback_title = "omp", fallback_cwd = "/repo", fallback_program = "omp" } },
				},
				defaults = {
					group_by = "host",
					sort_by = "name",
					hosts_mode = "all",
					selected_hosts = {},
					statuses = { "working" },
				},
			})
			shaped:handle(snap, { kind = "window_start" })

			-- Full cross-session visual sequence:
			--   Beta-Pin (201, s20) -> Alpha-Pin (104, s10) -> Alpha-Work (103, s10) -> Zeta-Work (101, s10) -> Beta-A (203, s20) -> Beta-Z (202, s20) -> wrap to Beta-Pin (201, s20)
			focus_pane(201, 20)
			local expected_next = {
				{ pane = 104, sess = 10, switch = true },
				{ pane = 103, sess = 10, switch = false },
				{ pane = 101, sess = 10, switch = false },
				{ pane = 203, sess = 20, switch = true },
				{ pane = 202, sess = 20, switch = false },
				{ pane = 201, sess = 20, switch = false },
			}
			for step_i, exp in expected_next do
				local out = shaped:handle(snap, { kind = "override", id = "next_tab_across_sessions" })
				harness.assert_eq(out.override_handled, true, "next_tab_across_sessions handled at step " .. tostring(step_i))
				if exp.switch then
					harness.assert_deep_eq(
						out.effects,
						{ { kind = "switch_session", session_id = exp.sess }, { kind = "focus_pane", pane_id = exp.pane } },
						"cross-session step " .. tostring(step_i) .. " switches session and focuses pane " .. tostring(exp.pane)
					)
				else
					harness.assert_deep_eq(
						out.effects,
						{ { kind = "focus_pane", pane_id = exp.pane } },
						"same-session step " .. tostring(step_i) .. " focuses pane " .. tostring(exp.pane)
					)
				end
				focus_pane(exp.pane, exp.sess)
			end

			-- previous_tab_across_sessions from Beta-Pin (201) wraps backward to Beta-Z (202)
			local prev_x = shaped:handle(snap, { kind = "override", id = "previous_tab_across_sessions" })
			harness.assert_eq(prev_x.override_handled, true, "previous_tab_across_sessions handled")
			harness.assert_deep_eq(prev_x.effects, { { kind = "focus_pane", pane_id = 202 } }, "previous_tab_across_sessions wraps to Beta-Z (202)")

			-- Within-session next_tab / previous_tab in Alpha: [Alpha-Pin (104), Alpha-Work (103), Zeta-Work (101)] (skips hidden Mid-Idle 102)
			focus_pane(104, 10)
			local n1 = shaped:handle(snap, { kind = "override", id = "next_tab" })
			harness.assert_eq(n1.override_handled, true, "next_tab handled")
			harness.assert_deep_eq(n1.effects, { { kind = "focus_pane", pane_id = 103 } }, "Alpha-Pin -> Alpha-Work (sorted first)")
			focus_pane(103, 10)

			local n2 = shaped:handle(snap, { kind = "override", id = "next_tab" })
			harness.assert_deep_eq(n2.effects, { { kind = "focus_pane", pane_id = 101 } }, "Alpha-Work -> Zeta-Work (skips hidden Mid-Idle 102)")
			focus_pane(101, 10)

			local n3 = shaped:handle(snap, { kind = "override", id = "next_tab" })
			harness.assert_deep_eq(n3.effects, { { kind = "focus_pane", pane_id = 104 } }, "Zeta-Work wraps to Alpha-Pin within Alpha")

			local p1 = shaped:handle(snap, { kind = "override", id = "previous_tab" })
			harness.assert_deep_eq(p1.effects, { { kind = "focus_pane", pane_id = 103 } }, "previous_tab from Zeta-Work steps back to Alpha-Work")

			-- Collapsing Pinned skips collapsed pinned rows cleanly!
			shaped:handle(snap, { kind = "command", id = "toggle_pinned_collapsed" })
			focus_pane(101, 10)
			local n_col = shaped:handle(snap, { kind = "override", id = "next_tab" })
			harness.assert_deep_eq(n_col.effects, { { kind = "focus_pane", pane_id = 103 } }, "collapsed Pinned skips Alpha-Pin and wraps to Alpha-Work")

			-- #widgetbar widget_action buttons open view_filter_menu, status_filter, and run reset_defaults
			local wg_menu = shaped:handle(snap, { kind = "widget_action", row = "summary", act = "view_filter_menu" })
			harness.assert_eq(wg_menu.action_handled, true, "widgetbar View / Filter… button handled")
			harness.assert_eq(find_pick_request(wg_menu.effects, "view_filter_menu").kind, "view_filter_menu", "widgetbar opens view_filter_menu picker")

			local wg_st = shaped:handle(snap, { kind = "widget_action", row = "view-filter", act = "status_filter" })
			harness.assert_eq(wg_st.action_handled, true, "widgetbar Status… button handled")
			harness.assert_eq(find_pick_request(wg_st.effects, "status_filter").kind, "status_filter", "widgetbar opens status_filter picker")

			local wg_reset = shaped:handle(snap, { kind = "widget_action", row = "view-filter", act = "reset_defaults" })
			harness.assert_eq(wg_reset.action_handled, true, "widgetbar Reset button handled")
			harness.assert_eq(wg_reset.persisted_dirty, true, "widgetbar Reset persists restored defaults")
			harness.assert_eq(shaped:get_window_view().sort_by, "manual", "widgetbar Reset restores Manual sort")
			harness.assert_eq(#shaped:get_window_view().statuses, 6, "widgetbar Reset restores all 6 statuses")
		end,
	},
	{
		-- Catches user-visible bug: visual-order stepping still hijacks next_tab / previous_tab
		-- when Layer 2 CSS shaping kill-switch is OFF and the sidebar is back in native order.
		name = "visual-order stepping delegates natively when Layer 2 kill-switch is off even with active pins, filters, and sort",
		fn = function()
			local snap = make_multi_host_workspace()
			local instance = core.new({
				schema = 1,
				onboarding_shown = true,
				layer2_enabled = false,
				pins = {
					{
						id = "pin-gpu",
						key = { host_name = "gpu-box", session_name = "Train", tab_name = "GPU-Fail", fallback_title = "omp", fallback_cwd = "/srv", fallback_program = "omp" },
					},
				},
				defaults = {
					group_by = "host",
					sort_by = "name",
					hosts_mode = "online",
					selected_hosts = {},
					statuses = { "working", "needs" },
				},
			})
			instance:handle(snap, { kind = "window_start" })

			for _, cmd in { "next_tab", "previous_tab", "next_tab_across_sessions", "previous_tab_across_sessions" } do
				local out = instance:handle(snap, { kind = "override", id = cmd })
				harness.assert_eq(out.override_handled, false, cmd .. " must delegate natively when Layer 2 is off")
				harness.assert_eq(#out.effects, 0, cmd .. " emits zero effects when Layer 2 is off")
			end

			-- Turning Layer 2 back ON re-enables visual-order stepping.
			instance:handle(snap, { kind = "command", id = "toggle_layer2" })
			local resumed = instance:handle(snap, { kind = "override", id = "next_tab_across_sessions" })
			harness.assert_eq(resumed.override_handled, true, "next_tab_across_sessions resumes once Layer 2 is toggled back on")
		end,
	},
}

return cases
