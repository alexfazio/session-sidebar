--!strict
-- Pure filter evaluation, 3-option Sort (Manual, Recent state age, Name A-Z), contextual
-- focused/newly-created tab exemption (F29/X16), and Layer 2 shape-options projection.
-- Zero tern.* or cx.* references.

local css_shape = require("./css_shape")
local pins = require("./pins")
local types = require("./types")
local view_state = require("./view_state")

type SortBy = types.SortBy
type PersistedStateV1 = types.PersistedStateV1
type WindowViewState = types.WindowViewState
type Snapshot = types.Snapshot
type HostSnapshot = types.HostSnapshot
type SessionSnapshot = types.SessionSnapshot
type TabSnapshot = types.TabSnapshot
type CoreEvent = types.CoreEvent
type DerivedTabStatus = types.DerivedTabStatus
type StatusSummary = types.StatusSummary
type PinResolution = pins.PinResolution
type ResolvedPin = pins.ResolvedPin
type PinnedCssRow = css_shape.PinnedCssRow
type SessionSortGroup = css_shape.SessionSortGroup

export type FilterTracker = {
	newly_created_tab_id: number?,
	newly_created_had_focus: boolean,
}

export type FilteredPin = {
	pin: ResolvedPin,
	exempt: boolean,
}

export type FilteredTab = {
	tab: TabSnapshot,
	derived: DerivedTabStatus,
	exempt: boolean,
}

export type SessionProjection = {
	session: SessionSnapshot,
	host_id: number,
	host_name: string,
	host_online: boolean,
	host_excluded: boolean,
	child_slot: number,
	visible_ordinary_tabs: { FilteredTab },
	all_tabs: { TabSnapshot },
	has_visible_pin: boolean,
	hide_group_in_css: boolean,
}

export type FilterEvaluation = {
	has_active_filters: boolean,
	host_filter_active: boolean,
	status_filter_active: boolean,
	filter_summary: string?,
	visible_pinned: { FilteredPin },
	hidden_pinned_count: number,
	sessions: { SessionProjection },
	host_header_slots: { number },
	hidden_pane_ids: { number },
	hidden_group_pane_ids: { number },
	exempt_pane_ids: { number },
	hidden_tab_count: number,
	tab_is_visible: { [number]: boolean },
	tab_is_exempt: { [number]: boolean },
}

local M = {}

M.ALL_STATUSES = view_state.ALL_STATUSES
M.STATUS_FILTER_LABEL = view_state.STATUS_FILTER_LABEL
M.SORT_LABEL = view_state.SORT_LABEL
M.GROUP_LABEL = view_state.GROUP_LABEL
M.is_all_statuses = view_state.is_all_statuses
M.has_active_filters = view_state.has_active_filters
M.host_matches = view_state.host_matches
M.status_matches = view_state.status_matches
M.set_group_by = view_state.set_group_by
M.set_sort_by = view_state.set_sort_by
M.set_hosts_mode = view_state.set_hosts_mode
M.toggle_host = view_state.toggle_host
M.toggle_status = view_state.toggle_status
M.toggle_all_statuses = view_state.toggle_all_statuses
M.reset_to_defaults = view_state.reset_to_defaults

local function focused_tab_id_from_snapshot(snapshot: Snapshot): number?
	local fp = snapshot.focused_pane
	if fp ~= nil then
		for _, p in snapshot.panes do
			if p.pane == fp and p.tab ~= nil then
				return p.tab
			end
		end
		for _, t in snapshot.tabs do
			if t.pane == fp then
				return t.id
			end
		end
	end
	for _, p in snapshot.panes do
		if p.focused == true and p.tab ~= nil then
			return p.tab
		end
	end
	return nil
end

function M.new_tracker(): FilterTracker
	return {
		newly_created_tab_id = nil,
		newly_created_had_focus = false,
	}
end

function M.apply_event(tracker: FilterTracker, snapshot: Snapshot, event: CoreEvent)
	local focused_tab_id = focused_tab_id_from_snapshot(snapshot)
	if event.kind == "tab_created" then
		tracker.newly_created_tab_id = event.tab
		tracker.newly_created_had_focus = (focused_tab_id == event.tab)
		return
	elseif event.kind == "tab_closed" then
		if tracker.newly_created_tab_id == event.tab then
			tracker.newly_created_tab_id = nil
			tracker.newly_created_had_focus = false
		end
		return
	elseif event.kind == "focus" then
		if tracker.newly_created_tab_id ~= nil then
			if event.tab == tracker.newly_created_tab_id then
				tracker.newly_created_had_focus = true
			else
				tracker.newly_created_tab_id = nil
				tracker.newly_created_had_focus = false
			end
		end
		return
	end

	if tracker.newly_created_tab_id ~= nil then
		local exists = false
		for _, t in snapshot.tabs do
			if t.id == tracker.newly_created_tab_id then
				exists = true
				break
			end
		end
		if not exists then
			tracker.newly_created_tab_id = nil
			tracker.newly_created_had_focus = false
		elseif focused_tab_id == tracker.newly_created_tab_id then
			tracker.newly_created_had_focus = true
		elseif tracker.newly_created_had_focus and focused_tab_id ~= nil then
			tracker.newly_created_tab_id = nil
			tracker.newly_created_had_focus = false
		end
	end
end

function M.tab_matches(view: WindowViewState, derived: DerivedTabStatus): boolean
	if not view_state.host_matches(view, derived.host_name, derived.host_online) then
		return false
	end
	return view_state.status_matches(view, derived.matching_statuses)
end

function M.pin_matches(view: WindowViewState, pin: ResolvedPin, summary: StatusSummary): boolean
	if not view_state.host_matches(view, pin.host_name, not pin.is_offline) then
		return false
	end
	if pin.tab ~= nil then
		local derived = summary.by_tab_id[pin.tab.id]
		if derived ~= nil then
			return view_state.status_matches(view, derived.matching_statuses)
		end
	end
	return view_state.status_matches(view, { other = true })
end

local function sort_filtered_tabs(list: { FilteredTab }, sort_by: SortBy)
	if sort_by == "manual" then
		table.sort(list, function(a: FilteredTab, b: FilteredTab): boolean
			if a.tab.position ~= b.tab.position then
				return a.tab.position < b.tab.position
			end
			return a.tab.id < b.tab.id
		end)
	elseif sort_by == "state_age" then
		table.sort(list, function(a: FilteredTab, b: FilteredTab): boolean
			local ta = a.derived.state_changed_epoch_ms
			local tb = b.derived.state_changed_epoch_ms
			if ta ~= nil and tb ~= nil and ta ~= tb then
				return ta > tb
			elseif ta ~= nil and tb == nil then
				return true
			elseif ta == nil and tb ~= nil then
				return false
			end
			if a.tab.position ~= b.tab.position then
				return a.tab.position < b.tab.position
			end
			return a.tab.id < b.tab.id
		end)
	elseif sort_by == "name" then
		table.sort(list, function(a: FilteredTab, b: FilteredTab): boolean
			local la = string.lower(a.derived.display_name)
			local lb = string.lower(b.derived.display_name)
			if la ~= lb then
				return la < lb
			end
			if a.derived.display_name ~= b.derived.display_name then
				return a.derived.display_name < b.derived.display_name
			end
			if a.tab.position ~= b.tab.position then
				return a.tab.position < b.tab.position
			end
			return a.tab.id < b.tab.id
		end)
	end
end

M.sort_tabs = sort_filtered_tabs

function M.evaluate(
	snapshot: Snapshot,
	view: WindowViewState,
	summary: StatusSummary,
	resolution: PinResolution,
	tracker: FilterTracker
): FilterEvaluation
	local host_filter_active = view_state.is_host_filter_active(view)
	local status_filter_active = view_state.is_status_filter_active(view)
	local has_active = host_filter_active or status_filter_active
	local focused_tab_id = if resolution.focused_tab ~= nil
		then resolution.focused_tab.id
		else focused_tab_id_from_snapshot(snapshot)
	local new_tab_id = tracker.newly_created_tab_id

	local function is_contextual_exempt(tab_id: number): boolean
		if not has_active then
			return false
		end
		return (focused_tab_id ~= nil and tab_id == focused_tab_id)
			or (new_tab_id ~= nil and tab_id == new_tab_id)
	end

	local visible_pinned: { FilteredPin } = {}
	local hidden_pinned_count = 0
	local hidden_pane_ids: { number } = {}
	local hidden_group_pane_ids: { number } = {}
	local exempt_pane_ids: { number } = {}
	local hidden_tab_count = 0
	local tab_is_visible: { [number]: boolean } = {}
	local tab_is_exempt: { [number]: boolean } = {}
	local visible_pin_session_ids: { [number]: boolean } = {}

	for _, pin in resolution.resolved do
		local matches = M.pin_matches(view, pin, summary)
		local exempt = (not matches) and pin.tab ~= nil and is_contextual_exempt(pin.tab.id)
		if matches or exempt then
			table.insert(visible_pinned, { pin = pin, exempt = exempt })
			if pin.tab ~= nil then
				tab_is_visible[pin.tab.id] = true
				if pin.session_id ~= nil then
					visible_pin_session_ids[pin.session_id] = true
				end
				if exempt then
					tab_is_exempt[pin.tab.id] = true
					if pin.pane_id ~= nil then
						table.insert(exempt_pane_ids, pin.pane_id)
					end
				end
			end
		else
			hidden_pinned_count += 1
			hidden_tab_count += 1
			if pin.pane_id ~= nil then
				table.insert(hidden_pane_ids, pin.pane_id)
			end
		end
	end

	local host_by_id: { [number]: HostSnapshot } = {}
	for _, h in snapshot.hosts do
		host_by_id[h.id] = h
	end

	local tabs_by_session: { [number]: { TabSnapshot } } = {}
	for _, t in snapshot.tabs do
		local list = tabs_by_session[t.session]
		if list == nil then
			list = {}
			tabs_by_session[t.session] = list
		end
		table.insert(list, t)
	end

	local ordered_sessions: { { session: SessionSnapshot, slot: number } } = {}
	local host_header_slots: { number } = {}
	local multi_host = #snapshot.hosts > 1
	local slot = 0
	local placed_session: { [number]: boolean } = {}

	for _, h in snapshot.hosts do
		if multi_host then
			slot += 1
			table.insert(host_header_slots, slot)
		end
		for _, s in snapshot.sessions do
			if s.host == h.id then
				slot += 1
				placed_session[s.id] = true
				table.insert(ordered_sessions, { session = s, slot = slot })
			end
		end
	end
	for _, s in snapshot.sessions do
		if not placed_session[s.id] then
			slot += 1
			table.insert(ordered_sessions, { session = s, slot = slot })
		end
	end

	local session_projections: { SessionProjection } = {}
	for _, item in ordered_sessions do
		local sess = item.session
		local host = host_by_id[sess.host]
		local host_name = if host ~= nil then host.name else "local"
		local host_online = (host == nil) or (host.state == "connected")
		local host_excluded = not view_state.host_matches(view, host_name, host_online)
		local sess_tabs: { TabSnapshot } = if tabs_by_session[sess.id] ~= nil then tabs_by_session[sess.id] else {}
		local visible_ordinary: { FilteredTab } = {}

		for _, tab in sess_tabs do
			if resolution.pin_index_by_tab[tab.id] == nil then
				local derived = summary.by_tab_id[tab.id]
				if derived ~= nil then
					local matches = M.tab_matches(view, derived)
					local exempt = (not matches) and is_contextual_exempt(tab.id)
					if matches or exempt then
						table.insert(visible_ordinary, { tab = tab, derived = derived, exempt = exempt })
						tab_is_visible[tab.id] = true
						if exempt then
							tab_is_exempt[tab.id] = true
							table.insert(exempt_pane_ids, tab.pane)
						end
					else
						hidden_tab_count += 1
						table.insert(hidden_pane_ids, tab.pane)
					end
				end
			end
		end

		sort_filtered_tabs(visible_ordinary, view.sort_by)

		local has_vis_pin = visible_pin_session_ids[sess.id] == true
		local hide_group = host_excluded and #visible_ordinary == 0 and (not has_vis_pin) and #sess_tabs > 0
		if hide_group then
			table.insert(hidden_group_pane_ids, sess_tabs[1].pane)
		end

		table.insert(session_projections, {
			session = sess,
			host_id = sess.host,
			host_name = host_name,
			host_online = host_online,
			host_excluded = host_excluded,
			child_slot = item.slot,
			visible_ordinary_tabs = visible_ordinary,
			all_tabs = sess_tabs,
			has_visible_pin = has_vis_pin,
			hide_group_in_css = hide_group,
		})
	end

	table.sort(hidden_pane_ids)
	table.sort(hidden_group_pane_ids)
	table.sort(exempt_pane_ids)

	return {
		has_active_filters = has_active,
		host_filter_active = host_filter_active,
		status_filter_active = status_filter_active,
		filter_summary = view_state.format_filter_summary(view),
		visible_pinned = visible_pinned,
		hidden_pinned_count = hidden_pinned_count,
		sessions = session_projections,
		host_header_slots = host_header_slots,
		hidden_pane_ids = hidden_pane_ids,
		hidden_group_pane_ids = hidden_group_pane_ids,
		exempt_pane_ids = exempt_pane_ids,
		hidden_tab_count = hidden_tab_count,
		tab_is_visible = tab_is_visible,
		tab_is_exempt = tab_is_exempt,
	}
end

function M.to_shape_options(
	persisted: PersistedStateV1,
	view: WindowViewState,
	eval: FilterEvaluation
): css_shape.ShapeOptions
	local pinned_rows: { PinnedCssRow } = {}
	for _, fp in eval.visible_pinned do
		if fp.pin.pane_id ~= nil then
			table.insert(pinned_rows, { pane_id = fp.pin.pane_id, offline = fp.pin.is_offline, exempt = fp.exempt })
		end
	end
	local sort_groups: { SessionSortGroup } = {}
	if view.sort_by ~= "manual" then
		for _, sp in eval.sessions do
			if not sp.hide_group_in_css then
				local pane_ids: { number } = {}
				for _, ft in sp.visible_ordinary_tabs do
					table.insert(pane_ids, ft.tab.pane)
				end
				table.insert(sort_groups, { child_slot = sp.child_slot, pane_ids = pane_ids })
			end
		end
	end
	return {
		layer2_enabled = persisted.layer2_enabled,
		pinned_collapsed = persisted.pinned_collapsed,
		pinned_rows = pinned_rows,
		hidden_pane_ids = eval.hidden_pane_ids,
		hidden_group_pane_ids = eval.hidden_group_pane_ids,
		exempt_pane_ids = eval.exempt_pane_ids,
		sort_by = view.sort_by,
		session_sort_groups = sort_groups,
		host_header_slots = eval.host_header_slots,
	}
end

return M
