--!strict
-- Pure per-window view/filter/sort state predicates, formatting, and defaults-synced mutations.
-- Never persists `search_query`. Zero tern.* or cx.* references.

local persistence = require("./persistence")
local types = require("./types")

type GroupBy = types.GroupBy
type SortBy = types.SortBy
type HostsMode = types.HostsMode
type StatusKey = types.StatusKey
type PersistedStateV1 = types.PersistedStateV1
type WindowViewState = types.WindowViewState
type Snapshot = types.Snapshot

local M = {}

local ALL_STATUSES: { StatusKey } = {
	"needs",
	"failed",
	"done",
	"working",
	"idle",
	"other",
}

local STATUS_FILTER_LABEL: { [StatusKey]: string } = {
	needs = "Needs you",
	failed = "Failed",
	done = "Done",
	working = "Working",
	idle = "Idle",
	other = "No status",
}

local SORT_LABEL: { [SortBy]: string } = {
	manual = "Manual",
	state_age = "Recent state age",
	name = "Name (A–Z)",
}

local GROUP_LABEL: { [GroupBy]: string } = {
	host = "Host",
	group = "Group",
	status = "Status",
}

M.ALL_STATUSES = ALL_STATUSES
M.STATUS_FILTER_LABEL = STATUS_FILTER_LABEL
M.SORT_LABEL = SORT_LABEL
M.GROUP_LABEL = GROUP_LABEL

local function copy_strings(src: { string }): { string }
	local out: { string } = {}
	for _, s in src do
		table.insert(out, s)
	end
	return out
end

local function copy_statuses(src: { StatusKey }): { StatusKey }
	local out: { StatusKey } = {}
	for i = 1, #src do
		local st: StatusKey = src[i]
		table.insert(out, st)
	end
	return out
end

local function status_set(statuses: { StatusKey }): { [StatusKey]: boolean }
	local set: { [StatusKey]: boolean } = {}
	for i = 1, #statuses do
		local st: StatusKey = statuses[i]
		set[st] = true
	end
	return set
end

local function sync_view_to_defaults(view: WindowViewState, persisted: PersistedStateV1)
	persisted.defaults.group_by = view.group_by
	persisted.defaults.sort_by = view.sort_by
	persisted.defaults.hosts_mode = view.hosts_mode
	persisted.defaults.selected_hosts = copy_strings(view.selected_hosts)
	persisted.defaults.statuses = copy_statuses(view.statuses)
end

function M.is_all_statuses(statuses: { StatusKey }): boolean
	local set = status_set(statuses)
	for i = 1, #ALL_STATUSES do
		if not set[ALL_STATUSES[i]] then
			return false
		end
	end
	return true
end

function M.is_host_filter_active(view: WindowViewState): boolean
	return view.hosts_mode ~= "all"
end

function M.is_status_filter_active(view: WindowViewState): boolean
	return not M.is_all_statuses(view.statuses)
end

function M.has_active_filters(view: WindowViewState): boolean
	return M.is_host_filter_active(view) or M.is_status_filter_active(view)
end

function M.host_matches(view: WindowViewState, host_name: string, host_online: boolean): boolean
	if view.hosts_mode == "all" then
		return true
	elseif view.hosts_mode == "online" then
		return host_online
	end
	for _, name in view.selected_hosts do
		if name == host_name then
			return true
		end
	end
	return false
end

function M.status_matches(view: WindowViewState, matching_statuses: { [StatusKey]: boolean }): boolean
	if M.is_all_statuses(view.statuses) then
		return true
	end
	for i = 1, #view.statuses do
		if matching_statuses[view.statuses[i]] == true then
			return true
		end
	end
	return false
end

function M.format_filter_summary(view: WindowViewState): string?
	local parts: { string } = {}
	if view.hosts_mode == "online" then
		table.insert(parts, "Hosts: Online only")
	elseif view.hosts_mode == "custom" then
		if #view.selected_hosts == 0 then
			table.insert(parts, "Hosts: None")
		elseif #view.selected_hosts <= 2 then
			table.insert(parts, "Hosts: " .. table.concat(view.selected_hosts, ", "))
		else
			table.insert(parts, string.format("Hosts: %d selected", #view.selected_hosts))
		end
	end

	if M.is_status_filter_active(view) then
		if #view.statuses == 0 then
			table.insert(parts, "Status: None")
		elseif #view.statuses <= 3 then
			local labels: { string } = {}
			for i = 1, #view.statuses do
				local st: StatusKey = view.statuses[i]
				table.insert(labels, STATUS_FILTER_LABEL[st] or st)
			end
			table.insert(parts, "Status: " .. table.concat(labels, ", "))
		else
			table.insert(parts, string.format("Status: %d of %d", #view.statuses, #ALL_STATUSES))
		end
	end

	if #parts == 0 then
		return nil
	end
	return table.concat(parts, " · ")
end

function M.set_group_by(view: WindowViewState, persisted: PersistedStateV1, group_by: GroupBy): boolean
	view.group_by = group_by
	if group_by == "host" or group_by == "group" then
		view.prior_non_status_group_by = group_by
	end
	sync_view_to_defaults(view, persisted)
	return true
end

function M.set_sort_by(view: WindowViewState, persisted: PersistedStateV1, sort_by: SortBy): boolean
	view.sort_by = sort_by
	sync_view_to_defaults(view, persisted)
	return true
end

function M.set_hosts_mode(view: WindowViewState, persisted: PersistedStateV1, mode: "all" | "online"): boolean
	view.hosts_mode = mode
	view.selected_hosts = {}
	sync_view_to_defaults(view, persisted)
	return true
end

function M.toggle_host(
	view: WindowViewState,
	persisted: PersistedStateV1,
	snapshot: Snapshot,
	host_name: string
): boolean
	local known_names: { string } = {}
	local known_set: { [string]: boolean } = {}
	local online_by_name: { [string]: boolean } = {}

	for _, h in snapshot.hosts do
		if not known_set[h.name] then
			known_set[h.name] = true
			table.insert(known_names, h.name)
			online_by_name[h.name] = (h.state == "connected")
		end
	end
	for _, name in view.selected_hosts do
		if not known_set[name] then
			known_set[name] = true
			table.insert(known_names, name)
			online_by_name[name] = false
		end
	end
	if not known_set[host_name] then
		known_set[host_name] = true
		table.insert(known_names, host_name)
		online_by_name[host_name] = false
	end

	local selected: { [string]: boolean } = {}
	for _, name in known_names do
		selected[name] = M.host_matches(view, name, online_by_name[name] == true)
	end
	selected[host_name] = not selected[host_name]

	local all_checked = #known_names > 0
	local next_selected: { string } = {}
	for _, name in known_names do
		if selected[name] then
			table.insert(next_selected, name)
		else
			all_checked = false
		end
	end

	if all_checked then
		view.hosts_mode = "all"
		view.selected_hosts = {}
	else
		view.hosts_mode = "custom"
		view.selected_hosts = next_selected
	end
	sync_view_to_defaults(view, persisted)
	return true
end

function M.toggle_status(view: WindowViewState, persisted: PersistedStateV1, status_key: StatusKey): boolean
	local set = status_set(view.statuses)
	set[status_key] = not set[status_key]
	local next_statuses: { StatusKey } = {}
	for i = 1, #ALL_STATUSES do
		local st: StatusKey = ALL_STATUSES[i]
		if set[st] then
			table.insert(next_statuses, st)
		end
	end
	view.statuses = next_statuses
	sync_view_to_defaults(view, persisted)
	return true
end

function M.toggle_all_statuses(view: WindowViewState, persisted: PersistedStateV1): boolean
	if M.is_all_statuses(view.statuses) then
		view.statuses = {}
	else
		view.statuses = persistence.all_statuses()
	end
	sync_view_to_defaults(view, persisted)
	return true
end

-- Restores Host grouping, Manual sort, all hosts, all statuses, and clears plugin search_query
-- without touching Tern's saved session folds or pinned_collapsed.
function M.reset_to_defaults(view: WindowViewState, persisted: PersistedStateV1): boolean
	view.group_by = "host"
	view.prior_non_status_group_by = "host"
	view.sort_by = "manual"
	view.hosts_mode = "all"
	view.selected_hosts = {}
	view.statuses = persistence.all_statuses()
	view.search_query = ""
	sync_view_to_defaults(view, persisted)
	return true
end

return M
