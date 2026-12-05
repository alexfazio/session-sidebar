--!strict
-- Pure unified View/Filter and dedicated Status-filter cx:pick menu builders and result handlers.
-- Zero tern.* or cx.* references.

local filters = require("./filters")
local types = require("./types")

type GroupBy = types.GroupBy
type SortBy = types.SortBy
type StatusKey = types.StatusKey
type PersistedStateV1 = types.PersistedStateV1
type WindowViewState = types.WindowViewState
type Snapshot = types.Snapshot
type StatusSummary = types.StatusSummary
type Effect = types.Effect
type PickChoiceProjection = types.PickChoiceProjection
type PickRequestProjection = types.PickRequestProjection

local M = {}

local ALL_STATUSES: { StatusKey } = {
	"needs",
	"failed",
	"done",
	"working",
	"idle",
	"other",
}

local function plural_tabs(count: number): string
	if count == 1 then
		return "1 tab"
	end
	return string.format("%d tabs", count)
end

local function count_for_status(summary: StatusSummary, st: StatusKey): number
	if st == "needs" then
		return summary.counts.needs
	elseif st == "failed" then
		return summary.counts.failed
	elseif st == "done" then
		return summary.counts.done
	elseif st == "working" then
		return summary.counts.working
	elseif st == "idle" then
		return summary.counts.idle
	end
	return summary.counts.other
end

local function append_status_items(
	items: { PickChoiceProjection },
	view: WindowViewState,
	summary: StatusSummary,
	group_name: string
)
	local active_set: { [StatusKey]: boolean } = {}
	for i = 1, #view.statuses do
		active_set[view.statuses[i]] = true
	end
	local all_selected = filters.is_all_statuses(view.statuses)

	table.insert(items, {
		id = "status:all",
		label = "All statuses",
		detail = if all_selected then "All 6 included · select to clear" else "Select all 6 statuses",
		group = group_name,
		icon = "check",
		current = all_selected,
	})

	for i = 1, #ALL_STATUSES do
		local st: StatusKey = ALL_STATUSES[i]
		local is_on = active_set[st] == true
		local label = filters.STATUS_FILTER_LABEL[st] or st
		local count = count_for_status(summary, st)
		local icon = if st == "needs"
			then "warn"
			elseif st == "failed" then "x-circle"
			elseif st == "done" then "check"
			else "sidebar"
		table.insert(items, {
			id = "status:" .. st,
			label = label,
			detail = (if is_on then "Included" else "Hidden") .. " · " .. plural_tabs(count),
			group = group_name,
			icon = icon,
			current = is_on,
		})
	end
end

function M.build_view_filter_menu(
	snapshot: Snapshot,
	view: WindowViewState,
	summary: StatusSummary
): PickRequestProjection
	local items: { PickChoiceProjection } = {}

	-- Group by (Host, Group, Status)
	table.insert(items, {
		id = "group:host",
		label = "Host",
		detail = "Group by machine and session",
		group = "Group by",
		icon = "sidebar",
		current = view.group_by == "host",
	})
	table.insert(items, {
		id = "group:group",
		label = "Group",
		detail = "Flat groups with host pills",
		group = "Group by",
		icon = "layers",
		current = view.group_by == "group",
	})
	table.insert(items, {
		id = "group:status",
		label = "Status (Activity)",
		detail = "Needs you -> Failed -> Done -> Working -> Idle",
		group = "Group by",
		icon = "eye",
		current = view.group_by == "status",
	})

	-- Sort by (strictly 3 options: Manual, Recent state age, Name A-Z)
	table.insert(items, {
		id = "sort:manual",
		label = "Manual",
		detail = "Native tab order",
		group = "Sort by",
		icon = "sidebar",
		current = view.sort_by == "manual",
	})
	table.insert(items, {
		id = "sort:state_age",
		label = "Recent state age",
		detail = "Most recent observed change first; unknown last",
		group = "Sort by",
		icon = "arrow-down",
		current = view.sort_by == "state_age",
	})
	table.insert(items, {
		id = "sort:name",
		label = "Name (A–Z)",
		detail = "Alphabetical within each ordinary session",
		group = "Sort by",
		icon = "arrow-down",
		current = view.sort_by == "name",
	})

	-- Hosts (All hosts, Online only, per-host toggles)
	table.insert(items, {
		id = "hosts:all",
		label = "All hosts",
		detail = "Include local and all remote hosts",
		group = "Hosts",
		icon = "check",
		current = view.hosts_mode == "all",
	})
	table.insert(items, {
		id = "hosts:online",
		label = "Online only",
		detail = "Hide disconnected remote hosts",
		group = "Hosts",
		icon = "eye",
		current = view.hosts_mode == "online",
	})

	local seen_hosts: { [string]: boolean } = {}
	for _, h in snapshot.hosts do
		seen_hosts[h.name] = true
		local online = h.state == "connected"
		local checked = filters.host_matches(view, h.name, online)
		table.insert(items, {
			id = "host:" .. h.name,
			label = h.name,
			detail = (if checked then "Included" else "Hidden") .. " · " .. h.state,
			group = "Hosts",
			icon = if online then "sidebar" else "slash-circle",
			current = checked,
		})
	end
	for _, name in view.selected_hosts do
		if not seen_hosts[name] then
			table.insert(items, {
				id = "host:" .. name,
				label = name,
				detail = "Included · offline",
				group = "Hosts",
				icon = "slash-circle",
				current = true,
			})
		end
	end

	-- Status (All statuses + 5 statuses + No status; NO Pinned toggle)
	append_status_items(items, view, summary, "Status")

	-- Native session commands
	table.insert(items, {
		id = "act:collapse_all",
		label = "Collapse all sessions",
		detail = "Fold every session in the sidebar",
		group = "Sessions",
		icon = "arrow-up",
	})
	table.insert(items, {
		id = "act:expand_all",
		label = "Expand all sessions",
		detail = "Unfold every session in the sidebar",
		group = "Sessions",
		icon = "arrow-down",
	})
	table.insert(items, {
		id = "act:new_group",
		label = "New group",
		detail = "Create a new session on the current host",
		group = "Sessions",
		icon = "sidebar",
	})
	if #snapshot.hosts > 1 then
		table.insert(items, {
			id = "act:new_group_on_host",
			label = "New group on host…",
			detail = "Choose a host and create a new session",
			group = "Sessions",
			icon = "sidebar",
		})
	end

	-- Reset to defaults
	table.insert(items, {
		id = "act:reset_defaults",
		label = "Reset to defaults",
		detail = "Host · Manual · All hosts · All statuses · Clear search",
		group = "Reset",
		icon = "x",
	})

	return {
		kind = "view_filter_menu",
		placeholder = "View, sort, filter hosts or status…",
		icon = "sidebar",
		action = "apply",
		items = items,
	}
end

function M.build_status_filter_menu(view: WindowViewState, summary: StatusSummary): PickRequestProjection
	local items: { PickChoiceProjection } = {}
	append_status_items(items, view, summary, "Status")
	return {
		kind = "status_filter",
		placeholder = "Filter sidebar by status…",
		icon = "eye",
		action = "toggle",
		items = items,
	}
end

function M.handle_pick_result(
	pick_kind: string,
	choice_id: string,
	snapshot: Snapshot,
	view: WindowViewState,
	persisted: PersistedStateV1,
	effects: { Effect }
): (boolean, boolean, ("group" | "status")?)
	if pick_kind ~= "view_filter_menu" and pick_kind ~= "status_filter" then
		return false, false, nil
	end

	local function apply_group(g: GroupBy): (boolean, boolean, ("group" | "status")?)
		filters.set_group_by(view, persisted, g)
		if g == "group" or g == "status" then
			return true, true, g
		end
		table.insert(effects, {
			kind = "toast",
			level = "info",
			text = "Group by: " .. (filters.GROUP_LABEL[g] or g),
		})
		return true, true, nil
	end

	local function apply_sort(s: SortBy): (boolean, boolean, ("group" | "status")?)
		filters.set_sort_by(view, persisted, s)
		table.insert(effects, {
			kind = "toast",
			level = "info",
			text = "Sort by: " .. (filters.SORT_LABEL[s] or s),
		})
		return true, true, nil
	end

	if choice_id == "group:host" then
		return apply_group("host")
	elseif choice_id == "group:group" then
		return apply_group("group")
	elseif choice_id == "group:status" then
		return apply_group("status")
	elseif choice_id == "sort:manual" then
		return apply_sort("manual")
	elseif choice_id == "sort:state_age" then
		return apply_sort("state_age")
	elseif choice_id == "sort:name" then
		return apply_sort("name")
	elseif choice_id == "hosts:all" then
		filters.set_hosts_mode(view, persisted, "all")
		return true, true
	elseif choice_id == "hosts:online" then
		filters.set_hosts_mode(view, persisted, "online")
		return true, true
	elseif string.sub(choice_id, 1, 5) == "host:" then
		local host_name = string.sub(choice_id, 6)
		if host_name ~= "" then
			filters.toggle_host(view, persisted, snapshot, host_name)
			return true, true
		end
	elseif choice_id == "status:all" then
		filters.toggle_all_statuses(view, persisted)
		return true, true
	elseif choice_id == "status:needs" then
		filters.toggle_status(view, persisted, "needs")
		return true, true
	elseif choice_id == "status:failed" then
		filters.toggle_status(view, persisted, "failed")
		return true, true
	elseif choice_id == "status:done" then
		filters.toggle_status(view, persisted, "done")
		return true, true
	elseif choice_id == "status:working" then
		filters.toggle_status(view, persisted, "working")
		return true, true
	elseif choice_id == "status:idle" then
		filters.toggle_status(view, persisted, "idle")
		return true, true
	elseif choice_id == "status:other" then
		filters.toggle_status(view, persisted, "other")
		return true, true
	elseif choice_id == "act:collapse_all" then
		table.insert(effects, { kind = "command", command = "collapse_all_sessions" })
		return true, false
	elseif choice_id == "act:expand_all" then
		table.insert(effects, { kind = "command", command = "expand_all_sessions" })
		return true, false
	elseif choice_id == "act:new_group" then
		table.insert(effects, { kind = "command", command = "new_session" })
		return true, false
	elseif choice_id == "act:new_group_on_host" then
		table.insert(effects, { kind = "command", command = "new_session_on_host" })
		return true, false
	elseif choice_id == "act:reset_defaults" then
		filters.reset_to_defaults(view, persisted)
		table.insert(effects, {
			kind = "toast",
			level = "info",
			text = "Reset sidebar view and filters to defaults",
		})
		return true, true
	end

	return false, false, nil
end

-- Handles 1-click inline actions emitted directly from the `session-sidebar/filter` hover card
-- without forcing a bounce through a modal picker or noisy toast.
function M.handle_inline_widget_action(
	action_id: string,
	view: WindowViewState,
	persisted: PersistedStateV1,
	effects: { Effect }
): (boolean, boolean, ("group" | "status")?)
	if action_id == "set_group:host" then
		return true, filters.set_group_by(view, persisted, "host"), nil
	elseif action_id == "set_group:group" then
		return true, filters.set_group_by(view, persisted, "group"), "group"
	elseif action_id == "set_group:status" then
		return true, filters.set_group_by(view, persisted, "status"), "status"
	elseif action_id == "set_sort:manual" then
		return true, filters.set_sort_by(view, persisted, "manual"), nil
	elseif action_id == "set_sort:state_age" then
		return true, filters.set_sort_by(view, persisted, "state_age"), nil
	elseif action_id == "set_sort:name" then
		return true, filters.set_sort_by(view, persisted, "name"), nil
	elseif action_id == "hosts_all" then
		return true, filters.set_hosts_mode(view, persisted, "all"), nil
	elseif action_id == "hosts_online" then
		return true, filters.set_hosts_mode(view, persisted, "online"), nil
	elseif action_id == "status_all" then
		if not filters.is_all_statuses(view.statuses) then
			return true, filters.toggle_all_statuses(view, persisted), nil
		end
		return true, false, nil
	elseif action_id == "collapse_all" then
		table.insert(effects, { kind = "command", command = "collapse_all_sessions" })
		return true, false, nil
	elseif action_id == "expand_all" then
		table.insert(effects, { kind = "command", command = "expand_all_sessions" })
		return true, false, nil
	elseif action_id == "new_group" then
		table.insert(effects, { kind = "command", command = "new_session" })
		return true, false, nil
	end
	return false, false, nil
end

return M
