--!strict
-- Pure StatusTracker: event transitions, active-tab Done suppression, focus clear,
-- Mark seen / Dismiss, observed state-age recording, and waiting-session cycling.
-- Zero tern.* or cx.* calls.

local model = require("./status_model")
local types = require("./types")

type StatusKey = types.StatusKey
type UnseenStatus = types.UnseenStatus
type PersistedStateV1 = types.PersistedStateV1
type PaneSnapshot = types.PaneSnapshot
type Snapshot = types.Snapshot
type CoreEvent = types.CoreEvent
type DerivedTabStatus = types.DerivedTabStatus
type StatusCounts = types.StatusCounts
type StatusSummary = types.StatusSummary
type SnapshotIndex = model.SnapshotIndex
type SortMeta = model.SortMeta

export type StatusTracker = {
	apply_event: (self: StatusTracker, snapshot: Snapshot, event: CoreEvent, persisted: PersistedStateV1) -> boolean,
	mark_tab_seen: (self: StatusTracker, snapshot: Snapshot, tab_id: number, persisted: PersistedStateV1) -> (boolean, boolean, string?),
	compute_summary: (self: StatusTracker, snapshot: Snapshot, persisted: PersistedStateV1) -> (StatusSummary, boolean),
	pick_waiting_target: (self: StatusTracker, summary: StatusSummary, focused_tab_id: number?, direction: "next" | "previous") -> DerivedTabStatus?,
}

type InternalTracker = StatusTracker & {
	_initialized: boolean,
	_pane_unseen: { [number]: UnseenStatus },
	_known_agent_panes: { [number]: boolean },
	_dismissed_alert_panes: { [number]: boolean },
	_dismissed_waiting_panes: { [number]: boolean },
	_pane_to_tab: { [number]: number },
	_tab_to_key: { [number]: string },
	_tab_to_host: { [number]: number },
	_tab_last_status: { [string]: StatusKey },
}

local M = {}

M.URGENCY_ORDER = model.URGENCY_ORDER
M.URGENCY_RANK = model.URGENCY_RANK
M.STATUS_LABEL = model.STATUS_LABEL
M.format_id = model.format_id
M.format_age = model.format_age
M.urgency_rank = model.urgency_rank
M.build_composite_key = model.build_composite_key
M.storage_key_for_composite = model.storage_key_for_composite
M.tab_display_name = model.tab_display_name

local function as_unseen(v: any): UnseenStatus?
	return if v == "failed" then "failed" elseif v == "done" then "done" else nil
end

local function set_unseen<K>(map: { [K]: UnseenStatus }, key: K, value: UnseenStatus?)
	if value == "failed" then
		map[key] = "failed"
	elseif value == "done" then
		map[key] = "done"
	else
		map[key] = nil
	end
end

local function forget_pane(self: InternalTracker, pane_id: number)
	set_unseen(self._pane_unseen, pane_id, nil)
	self._known_agent_panes[pane_id] = nil
	self._dismissed_alert_panes[pane_id] = nil
	self._dismissed_waiting_panes[pane_id] = nil
	self._pane_to_tab[pane_id] = nil
end

local function resolve_known_tab_key(self: InternalTracker, index: SnapshotIndex, tab_id: number): string?
	local tab = index.tab_by_id[tab_id]
	if tab ~= nil then
		local _, k = model.resolve_tab_key(index, tab)
		return k
	end
	return self._tab_to_key[tab_id]
end

local function sync_tab_persisted_unseen(
	self: InternalTracker,
	index: SnapshotIndex,
	tab_id: number,
	tab_key: string,
	persisted: PersistedStateV1
): boolean
	local best: UnseenStatus? = nil
	local panes = index.panes_by_tab[tab_id]
	if panes ~= nil then
		for _, p in panes do
			local u: UnseenStatus? = as_unseen(self._pane_unseen[p.pane])
			if u == "failed" then
				best = "failed"
				break
			elseif u == "done" then
				best = "done"
			end
		end
	else
		local tab = index.tab_by_id[tab_id]
		if tab ~= nil then
			best = as_unseen(self._pane_unseen[tab.pane])
		end
	end
	if as_unseen(persisted.unseen_status[tab_key]) ~= best then
		set_unseen(persisted.unseen_status, tab_key, best)
		return true
	end
	return false
end

local function clear_tab_unseen(
	self: InternalTracker,
	index: SnapshotIndex,
	tab_id: number,
	persisted: PersistedStateV1,
	now_ms: number
): (boolean, boolean)
	local cleared_any = false
	local dirty = false
	local panes = index.panes_by_tab[tab_id]
	if panes ~= nil then
		for _, p in panes do
			if self._pane_unseen[p.pane] ~= nil then
				self._pane_unseen[p.pane] = nil
				cleared_any = true
			end
		end
	end
	for pane_id, mapped_tab in self._pane_to_tab do
		if mapped_tab == tab_id and self._pane_unseen[pane_id] ~= nil then
			self._pane_unseen[pane_id] = nil
			cleared_any = true
		end
	end
	local tab_key = resolve_known_tab_key(self, index, tab_id)
	if tab_key ~= nil then
		if as_unseen(persisted.unseen_status[tab_key]) ~= nil then
			set_unseen(persisted.unseen_status, tab_key, nil)
			cleared_any = true
			dirty = true
		end
		if cleared_any then
			persisted.state_changed_epoch_ms[tab_key] = now_ms
			dirty = true
		end
	end
	return cleared_any, dirty
end

local function migrate_tab_key(
	self: InternalTracker,
	tab_id: number,
	new_key: string,
	persisted: PersistedStateV1
): boolean
	local prev_key = self._tab_to_key[tab_id]
	self._tab_to_key[tab_id] = new_key
	if prev_key == nil or prev_key == new_key then
		return false
	end
	local dirty = false
	local prev_unseen: UnseenStatus? = as_unseen(persisted.unseen_status[prev_key])
	if prev_unseen ~= nil and as_unseen(persisted.unseen_status[new_key]) == nil then
		set_unseen(persisted.unseen_status, new_key, prev_unseen)
		set_unseen(persisted.unseen_status, prev_key, nil)
		dirty = true
	end
	if persisted.state_changed_epoch_ms[prev_key] ~= nil and persisted.state_changed_epoch_ms[new_key] == nil then
		persisted.state_changed_epoch_ms[new_key] = persisted.state_changed_epoch_ms[prev_key]
		persisted.state_changed_epoch_ms[prev_key] = nil
		dirty = true
	end
	if self._tab_last_status[prev_key] ~= nil and self._tab_last_status[new_key] == nil then
		self._tab_last_status[new_key] = self._tab_last_status[prev_key]
		self._tab_last_status[prev_key] = nil
	end
	return dirty
end

local function hydrate_persisted_unseen(
	self: InternalTracker,
	index: SnapshotIndex,
	tab_panes: { PaneSnapshot },
	storage_key: string,
	persisted: PersistedStateV1
)
	local persisted_unseen: UnseenStatus? = as_unseen(persisted.unseen_status[storage_key])
	if persisted_unseen == nil then
		return
	end
	for _, p in tab_panes do
		if self._pane_unseen[p.pane] ~= nil then
			return
		end
	end
	for _, p in tab_panes do
		local agent = index.agent_by_pane[p.pane]
		if agent ~= nil and (agent.state == "idle" or agent.state == "exited") then
			set_unseen(self._pane_unseen, p.pane, persisted_unseen)
			return
		end
	end
end

local TrackerMeta = {}
TrackerMeta.__index = TrackerMeta

function TrackerMeta.apply_event(
	self: InternalTracker,
	snapshot: Snapshot,
	event: CoreEvent,
	persisted: PersistedStateV1
): boolean
	local index = model.index_snapshot(snapshot)
	local dirty = false

	if event.kind == "agent_finished" then
		local pane_id = event.pane
		local tab_id = index.pane_to_tab[pane_id] or self._pane_to_tab[pane_id]
		if tab_id == nil then
			return false
		end
		local tab_key = resolve_known_tab_key(self, index, tab_id)
		if event.result == "done" or event.result == "failed" then
			self._known_agent_panes[pane_id] = true
			local is_focused = index.focused_tab_id ~= nil and tab_id == index.focused_tab_id
			local mark: UnseenStatus? = if event.result == "failed"
				then "failed"
				elseif is_focused then nil
				else "done"
			set_unseen(self._pane_unseen, pane_id, mark)
			if tab_key ~= nil then
				sync_tab_persisted_unseen(self, index, tab_id, tab_key, persisted)
				persisted.state_changed_epoch_ms[tab_key] = snapshot.now_ms
				dirty = true
			end
		elseif event.result == "closed" then
			forget_pane(self, pane_id)
			dirty = tab_key ~= nil and sync_tab_persisted_unseen(self, index, tab_id, tab_key, persisted)
		elseif event.result == "exited" then
			self._known_agent_panes[pane_id] = true
			if as_unseen(self._pane_unseen[pane_id]) == "done" then
				set_unseen(self._pane_unseen, pane_id, nil)
			end
			dirty = tab_key ~= nil and sync_tab_persisted_unseen(self, index, tab_id, tab_key, persisted)
		end
	elseif event.kind == "agent_state" then
		local pane_id = event.pane
		self._known_agent_panes[pane_id] = true
		if event.new ~= "waiting_input" then
			self._dismissed_waiting_panes[pane_id] = nil
		end
		local tab_id = index.pane_to_tab[pane_id] or self._pane_to_tab[pane_id]
		if tab_id ~= nil then
			local tab_key = resolve_known_tab_key(self, index, tab_id)
			if (event.new == "working" or event.new == "waiting_input") and self._pane_unseen[pane_id] ~= nil then
				set_unseen(self._pane_unseen, pane_id, nil)
				if tab_key ~= nil and sync_tab_persisted_unseen(self, index, tab_id, tab_key, persisted) then
					dirty = true
				end
			end
			if tab_key ~= nil and event.old ~= nil and event.old ~= event.new then
				persisted.state_changed_epoch_ms[tab_key] = snapshot.now_ms
				dirty = true
			end
		end
	elseif event.kind == "focus" then
		local _, focus_dirty = clear_tab_unseen(self, index, event.tab, persisted, snapshot.now_ms)
		dirty = focus_dirty
	elseif event.kind == "pane_closed" then
		local tab_id = self._pane_to_tab[event.pane]
		forget_pane(self, event.pane)
		if tab_id ~= nil and index.tab_by_id[tab_id] ~= nil then
			local _, tab_key = model.resolve_tab_key(index, index.tab_by_id[tab_id])
			dirty = sync_tab_persisted_unseen(self, index, tab_id, tab_key, persisted)
		end
	elseif event.kind == "tab_closed" then
		local host_id = self._tab_to_host[event.tab]
		local host = if host_id ~= nil then index.host_by_id[host_id] else nil
		if host ~= nil and host.state ~= "connected" then
			return false
		end
		local closed_key = self._tab_to_key[event.tab]
		self._tab_to_key[event.tab] = nil
		self._tab_to_host[event.tab] = nil
		for pane_id, mapped_tab in self._pane_to_tab do
			if mapped_tab == event.tab then
				forget_pane(self, pane_id)
			end
		end
		if closed_key ~= nil then
			self._tab_last_status[closed_key] = nil
			if persisted.unseen_status[closed_key] ~= nil then
				set_unseen(persisted.unseen_status, closed_key, nil)
				dirty = true
			end
			if persisted.state_changed_epoch_ms[closed_key] ~= nil then
				persisted.state_changed_epoch_ms[closed_key] = nil
				dirty = true
			end
		end
	end

	return dirty
end

function TrackerMeta.mark_tab_seen(
	self: InternalTracker,
	snapshot: Snapshot,
	tab_id: number,
	persisted: PersistedStateV1
): (boolean, boolean, string?)
	local index = model.index_snapshot(snapshot)
	local tab = index.tab_by_id[tab_id]
	if tab == nil then
		return false, false, nil
	end
	local changed, dirty = clear_tab_unseen(self, index, tab_id, persisted, snapshot.now_ms)
	for _, p in model.tab_panes_or_fallback(index, tab, snapshot.focused_pane) do
		local agent = index.agent_by_pane[p.pane]
		if agent ~= nil and agent.state == "waiting_input" and not self._dismissed_waiting_panes[p.pane] then
			self._dismissed_waiting_panes[p.pane] = true
			changed = true
		elseif agent == nil and p.alert == true and not self._dismissed_alert_panes[p.pane] then
			self._dismissed_alert_panes[p.pane] = true
			changed = true
		end
	end
	return changed, dirty, model.tab_display_name(tab)
end

function TrackerMeta.compute_summary(
	self: InternalTracker,
	snapshot: Snapshot,
	persisted: PersistedStateV1
): (StatusSummary, boolean)
	local index = model.index_snapshot(snapshot)
	local dirty = false

	for _, p in snapshot.panes do
		if p.alert ~= true then
			self._dismissed_alert_panes[p.pane] = nil
		end
		if p.tab ~= nil then
			self._pane_to_tab[p.pane] = p.tab
		end
	end
	for _, a in snapshot.agents do
		self._known_agent_panes[a.pane] = true
		if a.state ~= "waiting_input" then
			self._dismissed_waiting_panes[a.pane] = nil
		end
		if a.state == "working" or a.state == "waiting_input" then
			set_unseen(self._pane_unseen, a.pane, nil)
		end
	end

	local derived_tabs: { DerivedTabStatus } = {}
	local by_tab_id: { [number]: DerivedTabStatus } = {}
	local counts: StatusCounts = { needs = 0, failed = 0, done = 0, working = 0, idle = 0, other = 0, total_tabs = #snapshot.tabs }
	local all_unseen_done_panes: { number } = {}
	local seen_done_pane: { [number]: boolean } = {}
	local waiting_queue: { DerivedTabStatus } = {}
	local markable_tabs: { DerivedTabStatus } = {}
	local sort_meta: { [number]: SortMeta } = {}

	for _, tab in snapshot.tabs do
		local composite, storage_key, session_name, host_name, host_online = model.resolve_tab_key(index, tab)
		if migrate_tab_key(self, tab.id, storage_key, persisted) then
			dirty = true
		end

		local tab_panes = model.tab_panes_or_fallback(index, tab, snapshot.focused_pane)

		hydrate_persisted_unseen(self, index, tab_panes, storage_key, persisted)
		if sync_tab_persisted_unseen(self, index, tab.id, storage_key, persisted) then
			dirty = true
		end

		local agg = model.aggregate_tab_panes(
			tab,
			tab_panes,
			index.agent_by_pane,
			self._pane_unseen,
			self._known_agent_panes,
			self._dismissed_alert_panes,
			self._dismissed_waiting_panes
		)
		for _, dp in agg.unseen_done_panes do
			if not seen_done_pane[dp] then
				seen_done_pane[dp] = true
				table.insert(all_unseen_done_panes, dp)
			end
		end

		local prev_status = self._tab_last_status[storage_key]
		if prev_status ~= nil and prev_status ~= agg.status then
			persisted.state_changed_epoch_ms[storage_key] = snapshot.now_ms
			dirty = true
		elseif prev_status == nil and self._initialized and agg.status ~= "other" and persisted.state_changed_epoch_ms[storage_key] == nil then
			persisted.state_changed_epoch_ms[storage_key] = snapshot.now_ms
			dirty = true
		end
		self._tab_last_status[storage_key] = agg.status

		local unseen_kind: UnseenStatus? = as_unseen(persisted.unseen_status[storage_key])
		local session = index.session_by_id[tab.session]
		local host_id = if session ~= nil then session.host else 0
		self._tab_to_host[tab.id] = host_id
		local derived: DerivedTabStatus = {
			tab_id = tab.id,
			session_id = tab.session,
			session_name = session_name,
			host_id = host_id,
			host_name = host_name,
			host_online = host_online,
			storage_key = storage_key,
			composite_key = composite,
			display_name = model.tab_display_name(tab),
			primary_pane_id = tab.pane,
			target_pane_id = agg.target_pane_id,
			status = agg.status,
			matching_statuses = agg.matching_statuses,
			pane_statuses = agg.pane_statuses,
			unseen_done_panes = agg.unseen_done_panes,
			has_unseen = (unseen_kind ~= nil),
			unseen_kind = unseen_kind,
			has_dismissible_alert = agg.has_dismissible_alert,
			state_changed_epoch_ms = persisted.state_changed_epoch_ms[storage_key],
			detail = agg.detail,
			is_focused = (index.focused_tab_id ~= nil and tab.id == index.focused_tab_id),
		}

		table.insert(derived_tabs, derived)
		by_tab_id[tab.id] = derived
		sort_meta[tab.id] = {
			host_idx = index.host_order[host_id] or 999999,
			session_idx = index.session_order[tab.session] or 999999,
			pos = tab.position,
		}

		model.bump_count(counts, agg.status)

		if host_online and ((agg.status == "needs" and agg.has_active_undismissed_waiting) or agg.status == "failed") then
			table.insert(waiting_queue, derived)
		end
		if unseen_kind ~= nil or agg.has_dismissible_alert then
			table.insert(markable_tabs, derived)
		end
	end

	self._initialized = true
	model.sort_oldest_first(waiting_queue, sort_meta)
	model.sort_oldest_first(markable_tabs, sort_meta)
	table.sort(all_unseen_done_panes)

	return {
		tabs = derived_tabs,
		by_tab_id = by_tab_id,
		counts = counts,
		waiting_queue = waiting_queue,
		markable_tabs = markable_tabs,
		unseen_done_panes = all_unseen_done_panes,
	}, dirty
end

function TrackerMeta.pick_waiting_target(_self: InternalTracker, summary: StatusSummary, focused_tab_id: number?, direction: "next" | "previous"): DerivedTabStatus?
	return model.pick_waiting_target(summary, focused_tab_id, direction)
end

function M.new(): StatusTracker
	local instance: InternalTracker = setmetatable({
		_initialized = false,
		_pane_unseen = {},
		_known_agent_panes = {},
		_dismissed_alert_panes = {},
		_dismissed_waiting_panes = {},
		_pane_to_tab = {},
		_tab_to_key = {},
		_tab_to_host = {},
		_tab_last_status = {},
	}, TrackerMeta) :: any
	return instance :: StatusTracker
end

return M
