--!strict
-- Pure stateless five-status urgency model, composite key helpers, snapshot indexing,
-- multi-pane aggregation, and oldest-first waiting queue sorting (zero tern.* or cx.* calls).

local types = require("./types")

type StatusKey = types.StatusKey
type UnseenStatus = types.UnseenStatus
type CompositeTabKey = types.CompositeTabKey
type HostSnapshot = types.HostSnapshot
type SessionSnapshot = types.SessionSnapshot
type TabSnapshot = types.TabSnapshot
type PaneSnapshot = types.PaneSnapshot
type AgentSnapshot = types.AgentSnapshot
type Snapshot = types.Snapshot
type DerivedTabStatus = types.DerivedTabStatus
type StatusCounts = types.StatusCounts
type StatusSummary = types.StatusSummary

export type SnapshotIndex = {
	host_by_id: { [number]: HostSnapshot },
	host_order: { [number]: number },
	session_by_id: { [number]: SessionSnapshot },
	session_order: { [number]: number },
	tab_by_id: { [number]: TabSnapshot },
	panes_by_tab: { [number]: { PaneSnapshot } },
	pane_to_tab: { [number]: number },
	agent_by_pane: { [number]: AgentSnapshot },
	focused_tab_id: number?,
}

export type TabAggregation = {
	status: StatusKey,
	target_pane_id: number,
	matching_statuses: { [StatusKey]: boolean },
	pane_statuses: { [number]: StatusKey },
	unseen_done_panes: { number },
	detail: string?,
	has_dismissible_alert: boolean,
	has_active_undismissed_waiting: boolean,
}

export type SortMeta = {
	host_idx: number,
	session_idx: number,
	pos: number,
}

local M = {}

M.URGENCY_ORDER = {
	"needs",
	"failed",
	"done",
	"working",
	"idle",
	"other",
} :: { StatusKey }

M.URGENCY_RANK = {
	needs = 1,
	failed = 2,
	done = 3,
	working = 4,
	idle = 5,
	other = 6,
} :: { [StatusKey]: number }

M.STATUS_LABEL = {
	needs = "Needs you",
	failed = "Failed",
	done = "Done",
	working = "Working",
	idle = "Idle",
	other = "Other",
} :: { [StatusKey]: string }

local function escape_key_part(part: string): string
	local escaped = string.gsub(part, "%%", "%%25")
	escaped = string.gsub(escaped, "|", "%%7C")
	return escaped
end

function M.format_id(id: number): string
	return string.format("%.0f", id)
end

function M.format_age(changed_epoch_ms: number?, now_ms: number): string?
	if changed_epoch_ms == nil then
		return nil
	end
	local elapsed_ms = now_ms - changed_epoch_ms
	if elapsed_ms < 0 then
		elapsed_ms = 0
	end
	local elapsed_s = math.floor(elapsed_ms / 1000)
	if elapsed_s < 60 then
		return string.format("%ds", elapsed_s)
	end
	local elapsed_m = math.floor(elapsed_s / 60)
	if elapsed_m < 60 then
		return string.format("%dm", elapsed_m)
	end
	local elapsed_h = math.floor(elapsed_m / 60)
	if elapsed_h < 24 then
		return string.format("%dh", elapsed_h)
	end
	return string.format("%dd", math.floor(elapsed_h / 24))
end

function M.urgency_rank(status_key: StatusKey): number
	return M.URGENCY_RANK[status_key] or 6
end

function M.build_composite_key(tab: TabSnapshot, session_name: string, host_name: string): CompositeTabKey
	local tab_name: string? = nil
	if type(tab.name) == "string" and tab.name ~= "" then
		tab_name = tab.name
	end
	return {
		host_name = host_name,
		session_name = session_name,
		tab_name = tab_name,
		fallback_title = tab.title,
		fallback_cwd = tab.cwd or "",
		fallback_program = tab.program,
	}
end

function M.storage_key_for_composite(key: CompositeTabKey): string
	local host_part = escape_key_part(key.host_name)
	local session_part = escape_key_part(key.session_name)
	if key.tab_name ~= nil and key.tab_name ~= "" then
		return host_part .. "|" .. session_part .. "|n:" .. escape_key_part(key.tab_name)
	end
	return host_part
		.. "|"
		.. session_part
		.. "|f:"
		.. escape_key_part(key.fallback_title)
		.. "|"
		.. escape_key_part(key.fallback_cwd)
		.. "|"
		.. escape_key_part(key.fallback_program)
end

function M.tab_display_name(tab: TabSnapshot): string
	if type(tab.name) == "string" and tab.name ~= "" then
		return tab.name
	end
	if type(tab.title) == "string" and tab.title ~= "" then
		return tab.title
	end
	if type(tab.program) == "string" and tab.program ~= "" then
		return tab.program
	end
	return "Untitled"
end

function M.index_snapshot(snapshot: Snapshot): SnapshotIndex
	local host_by_id: { [number]: HostSnapshot } = {}
	local host_order: { [number]: number } = {}
	for idx, h in snapshot.hosts do
		host_by_id[h.id] = h
		host_order[h.id] = idx
	end

	local session_by_id: { [number]: SessionSnapshot } = {}
	local session_order: { [number]: number } = {}
	for idx, s in snapshot.sessions do
		session_by_id[s.id] = s
		session_order[s.id] = idx
	end

	local tab_by_id: { [number]: TabSnapshot } = {}
	local pane_to_tab: { [number]: number } = {}
	for _, t in snapshot.tabs do
		tab_by_id[t.id] = t
		pane_to_tab[t.pane] = t.id
	end

	local panes_by_tab: { [number]: { PaneSnapshot } } = {}
	local focused_tab_id: number? = nil
	for _, p in snapshot.panes do
		if p.tab ~= nil then
			pane_to_tab[p.pane] = p.tab
			local list = panes_by_tab[p.tab]
			if list == nil then
				list = {}
				panes_by_tab[p.tab] = list
			end
			table.insert(list, p)
			if snapshot.focused_pane ~= nil and p.pane == snapshot.focused_pane then
				focused_tab_id = p.tab
			elseif focused_tab_id == nil and p.focused == true then
				focused_tab_id = p.tab
			end
		end
	end

	if focused_tab_id == nil and snapshot.focused_pane ~= nil then
		focused_tab_id = pane_to_tab[snapshot.focused_pane]
	end

	local agent_by_pane: { [number]: AgentSnapshot } = {}
	for _, a in snapshot.agents do
		agent_by_pane[a.pane] = a
	end

	return {
		host_by_id = host_by_id,
		host_order = host_order,
		session_by_id = session_by_id,
		session_order = session_order,
		tab_by_id = tab_by_id,
		panes_by_tab = panes_by_tab,
		pane_to_tab = pane_to_tab,
		agent_by_pane = agent_by_pane,
		focused_tab_id = focused_tab_id,
	}
end

function M.resolve_tab_key(index: SnapshotIndex, tab: TabSnapshot): (CompositeTabKey, string, string, string, boolean)
	local session = index.session_by_id[tab.session]
	local session_name = if session ~= nil then session.name else "Session"
	local host_id = if session ~= nil then session.host else 0
	local host = index.host_by_id[host_id]
	local host_name = if host ~= nil then host.name else "local"
	local host_online = (host == nil) or (host.state == "connected")
	local composite = M.build_composite_key(tab, session_name, host_name)
	return composite, M.storage_key_for_composite(composite), session_name, host_name, host_online
end

function M.derive_pane_status(
	pane: PaneSnapshot,
	agent: AgentSnapshot?,
	pane_unseen: UnseenStatus?,
	alert_dismissed: boolean
): StatusKey
	if agent ~= nil then
		if agent.state == "waiting_input" then
			return "needs"
		end
		if
			(agent.delivery_error ~= nil and agent.delivery_error ~= "")
			or (pane.error ~= nil and pane.error ~= "")
			or pane_unseen == "failed"
			or (agent.state == "exited" and pane.exited ~= nil and pane.exited ~= 0)
		then
			return "failed"
		end
		if pane_unseen == "done" then
			return "done"
		end
		if agent.state == "working" then
			return "working"
		end
		return "idle"
	end

	if pane.alert == true and not alert_dismissed then
		return "needs"
	end
	if (pane.error ~= nil and pane.error ~= "") or (pane.exited ~= nil and pane.exited ~= 0) then
		return "failed"
	end
	if pane.busy == true then
		return "working"
	end
	return "other"
end

function M.aggregate_tab_panes(
	tab: TabSnapshot,
	tab_panes: { PaneSnapshot },
	agent_by_pane: { [number]: AgentSnapshot },
	pane_unseen_map: { [number]: UnseenStatus },
	known_agent_panes: { [number]: boolean },
	dismissed_alert_panes: { [number]: boolean },
	dismissed_waiting_panes: { [number]: boolean }
): TabAggregation
	local best_status: StatusKey = "other"
	local best_rank = 7
	local target_pane_id = tab.pane
	local target_pane_rank = 7
	local matching_statuses: { [StatusKey]: boolean } = {}
	local pane_statuses: { [number]: StatusKey } = {}
	local unseen_done_panes: { number } = {}
	local detail: string? = nil
	local detail_rank = 7
	local has_dismissible_alert = false
	local has_active_undismissed_waiting = false

	for _, p in tab_panes do
		local agent = agent_by_pane[p.pane]
		local alert_dismissed = dismissed_alert_panes[p.pane] == true
		local raw_unseen = pane_unseen_map[p.pane]
		local p_unseen: UnseenStatus? = if raw_unseen == "failed"
			then "failed"
			elseif raw_unseen == "done" then "done"
			else nil
		local p_status: StatusKey = M.derive_pane_status(p, agent, p_unseen, alert_dismissed)
		local p_rank = M.urgency_rank(p_status)

		pane_statuses[p.pane] = p_status
		matching_statuses[p_status] = true

		if p_status == "done" and (agent ~= nil or known_agent_panes[p.pane] == true) then
			table.insert(unseen_done_panes, p.pane)
		end

		if agent == nil and p.alert == true and not alert_dismissed then
			has_dismissible_alert = true
			has_active_undismissed_waiting = true
		elseif agent ~= nil and agent.state == "waiting_input" and not dismissed_waiting_panes[p.pane] then
			has_active_undismissed_waiting = true
		end

		if p_rank < best_rank then
			best_rank = p_rank
			best_status = p_status
		end

		if
			p_rank < target_pane_rank
			or (p_rank == target_pane_rank and p.pane == tab.pane and target_pane_id ~= tab.pane)
			or (p_rank == target_pane_rank and target_pane_id ~= tab.pane and p.pane < target_pane_id)
		then
			target_pane_rank = p_rank
			target_pane_id = p.pane
		end

		local candidate_detail: string? = nil
		if agent ~= nil then
			if agent.delivery_error ~= nil and agent.delivery_error ~= "" then
				candidate_detail = agent.delivery_error
			elseif agent.last_message ~= nil and agent.last_message ~= "" then
				candidate_detail = agent.last_message
			end
		elseif p.error ~= nil and p.error ~= "" then
			candidate_detail = p.error
		end
		if candidate_detail ~= nil and p_rank < detail_rank then
			detail = candidate_detail
			detail_rank = p_rank
		end
	end

	table.sort(unseen_done_panes)

	return {
		status = best_status,
		target_pane_id = target_pane_id,
		matching_statuses = matching_statuses,
		pane_statuses = pane_statuses,
		unseen_done_panes = unseen_done_panes,
		detail = detail,
		has_dismissible_alert = has_dismissible_alert,
		has_active_undismissed_waiting = has_active_undismissed_waiting,
	}
end

function M.sort_oldest_first(list: { DerivedTabStatus }, sort_meta: { [number]: SortMeta })
	table.sort(list, function(a: DerivedTabStatus, b: DerivedTabStatus): boolean
		local ra = M.urgency_rank(a.status)
		local rb = M.urgency_rank(b.status)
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

function M.tab_panes_or_fallback(index: SnapshotIndex, tab: TabSnapshot, focused_pane: number?): { PaneSnapshot }
	local tab_panes = index.panes_by_tab[tab.id]
	if tab_panes ~= nil and #tab_panes > 0 then
		return tab_panes
	end
	return {
		{
			pane = tab.pane,
			tab = tab.id,
			title = tab.title,
			cwd = tab.cwd,
			program = tab.program,
			busy = tab.busy,
			kind = if index.agent_by_pane[tab.pane] ~= nil then "agent" else "terminal",
			focused = (focused_pane == tab.pane),
			alert = false,
		},
	}
end

function M.bump_count(counts: StatusCounts, st: StatusKey)
	if st == "needs" then
		counts.needs += 1
	elseif st == "failed" then
		counts.failed += 1
	elseif st == "done" then
		counts.done += 1
	elseif st == "working" then
		counts.working += 1
	elseif st == "idle" then
		counts.idle += 1
	else
		counts.other += 1
	end
end

return M
