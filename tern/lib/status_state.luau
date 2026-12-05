--!strict
-- Pure status tracker persistence, hydration, key-migration, and oldest-first waiting-queue helpers
-- extracted from status.luau / status_model.luau so every module stays focused and < 500 lines.
-- Zero tern.* or cx.* calls.

local model = require("./status_model")
local types = require("./types")

type StatusKey = types.StatusKey
type UnseenStatus = types.UnseenStatus
type PersistedStateV1 = types.PersistedStateV1
type TabSnapshot = types.TabSnapshot
type PaneSnapshot = types.PaneSnapshot
type DerivedTabStatus = types.DerivedTabStatus
type StatusSummary = types.StatusSummary
type SnapshotIndex = model.SnapshotIndex
type SortMeta = model.SortMeta

export type TrackerMaps = {
	_pane_unseen: { [number]: UnseenStatus },
	_known_agent_panes: { [number]: boolean },
	_dismissed_alert_panes: { [number]: boolean },
	_dismissed_waiting_panes: { [number]: boolean },
	_dismissed_failed_sig: { [number]: string },
	_pane_to_tab: { [number]: number },
	_tab_to_key: { [number]: string },
	_tab_to_host: { [number]: number },
	_tab_last_status: { [string]: StatusKey },
}

local M = {}

function M.as_unseen(v: any): UnseenStatus?
	return if v == "failed" then "failed" elseif v == "done" then "done" else nil
end

function M.set_unseen<K>(map: { [K]: UnseenStatus }, key: K, value: UnseenStatus?)
	if value == "failed" then
		map[key] = "failed"
	elseif value == "done" then
		map[key] = "done"
	else
		map[key] = nil
	end
end

function M.forget_pane(st: TrackerMaps, pane_id: number)
	M.set_unseen(st._pane_unseen, pane_id, nil)
	st._known_agent_panes[pane_id] = nil
	st._dismissed_alert_panes[pane_id] = nil
	st._dismissed_waiting_panes[pane_id] = nil
	st._dismissed_failed_sig[pane_id] = nil
	st._pane_to_tab[pane_id] = nil
end

function M.resolve_known_tab_key(st: TrackerMaps, index: SnapshotIndex, tab_id: number): string?
	local tab = index.tab_by_id[tab_id]
	if tab ~= nil then
		local _, k = model.resolve_tab_key(index, tab)
		return k
	end
	return st._tab_to_key[tab_id]
end

function M.sync_tab_persisted_unseen(
	st: TrackerMaps,
	index: SnapshotIndex,
	tab_id: number,
	tab_key: string,
	persisted: PersistedStateV1
): boolean
	local best: UnseenStatus? = nil
	local panes = index.panes_by_tab[tab_id]
	if panes ~= nil then
		for _, p in panes do
			local u: UnseenStatus? = M.as_unseen(st._pane_unseen[p.pane])
			if u == "failed" then
				best = "failed"
				break
			elseif u == "done" then
				best = "done"
			end
		end
	end
	if best ~= "failed" then
		local tab = index.tab_by_id[tab_id]
		if tab ~= nil then
			local u: UnseenStatus? = M.as_unseen(st._pane_unseen[tab.pane])
			if u == "failed" then
				best = "failed"
			elseif u == "done" and best == nil then
				best = "done"
			end
		end
	end
	if M.as_unseen(persisted.unseen_status[tab_key]) ~= best then
		M.set_unseen(persisted.unseen_status, tab_key, best)
		return true
	end
	return false
end

function M.clear_tab_unseen(
	st: TrackerMaps,
	index: SnapshotIndex,
	tab_id: number,
	persisted: PersistedStateV1,
	now_ms: number
): (boolean, boolean)
	local cleared_any = false
	local dirty = false
	local tab = index.tab_by_id[tab_id]
	local panes: { PaneSnapshot }? = if tab ~= nil
		then model.tab_panes_or_fallback(index, tab, nil)
		else index.panes_by_tab[tab_id]
	if panes ~= nil then
		for _, p in panes do
			if st._pane_unseen[p.pane] ~= nil then
				st._pane_unseen[p.pane] = nil
				cleared_any = true
			end
			local sig = model.pane_failure_signature(p, index.agent_by_pane[p.pane])
			if sig ~= nil and st._dismissed_failed_sig[p.pane] ~= sig then
				st._dismissed_failed_sig[p.pane] = sig
				cleared_any = true
			end
		end
	end
	for pane_id, mapped_tab in st._pane_to_tab do
		if mapped_tab == tab_id and st._pane_unseen[pane_id] ~= nil then
			st._pane_unseen[pane_id] = nil
			cleared_any = true
		end
	end
	local tab_key = M.resolve_known_tab_key(st, index, tab_id)
	if tab_key ~= nil then
		if M.as_unseen(persisted.unseen_status[tab_key]) ~= nil then
			M.set_unseen(persisted.unseen_status, tab_key, nil)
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

function M.migrate_tab_key(
	st: TrackerMaps,
	tab_id: number,
	new_key: string,
	persisted: PersistedStateV1
): boolean
	local prev_key = st._tab_to_key[tab_id]
	st._tab_to_key[tab_id] = new_key
	if prev_key == nil or prev_key == new_key then
		return false
	end
	local dirty = false
	local prev_unseen: UnseenStatus? = M.as_unseen(persisted.unseen_status[prev_key])
	if prev_unseen ~= nil and M.as_unseen(persisted.unseen_status[new_key]) == nil then
		M.set_unseen(persisted.unseen_status, new_key, prev_unseen)
		M.set_unseen(persisted.unseen_status, prev_key, nil)
		dirty = true
	end
	if persisted.state_changed_epoch_ms[prev_key] ~= nil and persisted.state_changed_epoch_ms[new_key] == nil then
		persisted.state_changed_epoch_ms[new_key] = persisted.state_changed_epoch_ms[prev_key]
		persisted.state_changed_epoch_ms[prev_key] = nil
		dirty = true
	end
	if st._tab_last_status[prev_key] ~= nil and st._tab_last_status[new_key] == nil then
		st._tab_last_status[new_key] = st._tab_last_status[prev_key]
		st._tab_last_status[prev_key] = nil
	end
	return dirty
end

function M.hydrate_persisted_unseen(
	st: TrackerMaps,
	index: SnapshotIndex,
	tab: TabSnapshot,
	tab_panes: { PaneSnapshot },
	storage_key: string,
	persisted: PersistedStateV1
)
	local persisted_unseen: UnseenStatus? = M.as_unseen(persisted.unseen_status[storage_key])
	if persisted_unseen == nil then
		return
	end
	if st._pane_unseen[tab.pane] ~= nil then
		return
	end
	for _, p in tab_panes do
		if st._pane_unseen[p.pane] ~= nil then
			return
		end
	end
	for _, p in tab_panes do
		local agent = index.agent_by_pane[p.pane]
		if agent ~= nil and (agent.state == "idle" or agent.state == "exited") then
			M.set_unseen(st._pane_unseen, p.pane, persisted_unseen)
			return
		end
	end
	-- Keep failed unseen marks alive when an agent exited before restart (marks CSS stays
	-- restricted to recognized agent Done panes inside status_model.aggregate_tab_panes).
	if persisted_unseen == "failed" then
		M.set_unseen(st._pane_unseen, tab.pane, "failed")
	end
end

function M.sort_oldest_first(list: { DerivedTabStatus }, sort_meta: { [number]: SortMeta })
	table.sort(list, function(a: DerivedTabStatus, b: DerivedTabStatus): boolean
		local ra = model.urgency_rank(a.status)
		local rb = model.urgency_rank(b.status)
		if ra ~= rb then
			return ra < rb
		end
		local ta = a.state_changed_epoch_ms
		local tb = b.state_changed_epoch_ms
		if ta ~= nil and tb ~= nil and ta ~= tb then
			return ta < tb
		elseif ta ~= nil and tb == nil then
			return true
		elseif ta == nil and tb ~= nil then
			return false
		end
		local ma = sort_meta[a.tab_id]
		local mb = sort_meta[b.tab_id]
		if ma.host_idx ~= mb.host_idx then
			return ma.host_idx < mb.host_idx
		end
		if ma.session_idx ~= mb.session_idx then
			return ma.session_idx < mb.session_idx
		end
		if ma.pos ~= mb.pos then
			return ma.pos < mb.pos
		end
		return a.tab_id < b.tab_id
	end)
end

function M.pick_waiting_target(
	summary: StatusSummary,
	focused_tab_id: number?,
	direction: "next" | "previous"
): DerivedTabStatus?
	local queue = summary.waiting_queue
	local count = #queue
	if count == 0 then
		return nil
	end

	local current_idx: number? = nil
	if focused_tab_id ~= nil then
		for idx, item in queue do
			if item.tab_id == focused_tab_id then
				current_idx = idx
				break
			end
		end
	end

	if direction == "next" then
		if current_idx == nil then
			return queue[1]
		end
		return queue[(current_idx % count) + 1]
	else
		if current_idx == nil then
			return queue[count]
		end
		return queue[((current_idx - 2) % count) + 1]
	end
end

return M
