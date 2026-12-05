--!strict
-- Pure projection for the Filter & View #widgetbar widget (`session-sidebar/filter`).
-- Mirrors the mockup's top-left Filter button and inline menu rows directly inside Tern's
-- hover card (`Group by`, `Sort by`, `Hosts`, `Status`, `Sessions`, `Sidebar`). Zero tern.* or cx.* calls.

local filters = require("./filters")
local types = require("./types")

type Snapshot = types.Snapshot
type PersistedStateV1 = types.PersistedStateV1
type WindowViewState = types.WindowViewState
type WidgetCardRowView = types.WidgetCardRowView
type WidgetViewProjection = types.WidgetViewProjection
type FilterEvaluation = filters.FilterEvaluation

type SanitizeFn = (row: WidgetCardRowView) -> WidgetCardRowView

local M = {}

local SORT_SHORT_LABEL: { [types.SortBy]: string } = {
	manual = "Manual",
	state_age = "Age",
	name = "A–Z",
}

local function format_hosts_value(snapshot: Snapshot, win_view: WindowViewState): string
	if win_view.hosts_mode == "all" then
		return "All"
	elseif win_view.hosts_mode == "online" then
		return "Online"
	end
	local selected = #win_view.selected_hosts
	local total = #snapshot.hosts
	if selected == 0 then
		return "None"
	elseif total > 0 then
		return string.format("%d/%d", selected, total)
	end
	return string.format("%d", selected)
end

local function format_status_value(win_view: WindowViewState): string
	if filters.is_all_statuses(win_view.statuses) then
		return "All"
	end
	if #win_view.statuses == 0 then
		return "None"
	end
	if #win_view.statuses == 1 then
		local only: types.StatusKey = win_view.statuses[1]
		if only == "needs" then
			return "Needs"
		elseif only == "other" then
			return "No status"
		end
		return filters.STATUS_FILTER_LABEL[only] or (only :: string)
	end
	return string.format("%d active", #win_view.statuses)
end

local function mark_btn(label: string, active: boolean): string
	if active then
		return "✓ " .. label
	end
	return label
end

function M.build(
	snapshot: Snapshot,
	persisted: PersistedStateV1,
	win_view: WindowViewState,
	eval: FilterEvaluation,
	sanitize_row: SanitizeFn
): WidgetViewProjection
	local filtered = eval.has_active_filters
	local custom_sort = win_view.sort_by ~= "manual"
	local custom_group = win_view.group_by ~= "host"
	local all_statuses = filters.is_all_statuses(win_view.statuses)
	local sort_short = SORT_SHORT_LABEL[win_view.sort_by] or win_view.sort_by
	local group_label = filters.GROUP_LABEL[win_view.group_by] or win_view.group_by
	local hosts_value = format_hosts_value(snapshot, win_view)
	local status_value = format_status_value(win_view)

	local pill_parts: { string } = {}
	if filtered then
		table.insert(pill_parts, "Filtered")
	elseif custom_sort then
		table.insert(pill_parts, sort_short)
	end
	if not persisted.layer2_enabled then
		table.insert(pill_parts, "CSS off")
	end

	local pill_tone: string
	if not persisted.layer2_enabled then
		pill_tone = "warn"
	elseif filtered or custom_sort or custom_group then
		pill_tone = "accent"
	else
		pill_tone = "muted"
	end

	-- Put a clean checkmark directly on the active inline button (avoiding duplicate
	-- "Host  Host" text beside actions) and display text only for custom picker states.
	local card: { WidgetCardRowView } = {
		sanitize_row({
			id = "group-by",
			label = "Group by",
			text = "",
			tone = if custom_group then "accent" else nil,
			actions = {
				{ id = "set_group:host", label = mark_btn("Host", win_view.group_by == "host") },
				{ id = "set_group:group", label = mark_btn("Group", win_view.group_by == "group") },
				{ id = "set_group:status", label = mark_btn("Status", win_view.group_by == "status") },
			},
		}),
		sanitize_row({
			id = "sort-by",
			label = "Sort by",
			text = "",
			tone = if custom_sort then "accent" else nil,
			actions = {
				{ id = "set_sort:manual", label = mark_btn("Manual", win_view.sort_by == "manual") },
				{ id = "set_sort:state_age", label = mark_btn("Age", win_view.sort_by == "state_age") },
				{ id = "set_sort:name", label = mark_btn("A–Z", win_view.sort_by == "name") },
			},
		}),
		sanitize_row({
			id = "hosts",
			label = "Hosts",
			text = if win_view.hosts_mode == "custom" then hosts_value else "",
			tone = if win_view.hosts_mode ~= "all" then "accent" else nil,
			actions = {
				{ id = "hosts_all", label = mark_btn("All", win_view.hosts_mode == "all") },
				{ id = "hosts_online", label = mark_btn("Online", win_view.hosts_mode == "online") },
				{ id = "view_filter_menu", label = "Pick…" },
			},
		}),
		sanitize_row({
			id = "status",
			label = "Status",
			text = if all_statuses then "" else status_value,
			tone = if not all_statuses then "accent" else nil,
			actions = {
				{ id = "status_all", label = mark_btn("All", all_statuses) },
				{ id = "status_filter", label = "Pick…" },
			},
		}),
		sanitize_row({
			id = "sessions",
			label = "Sessions",
			text = "",
			actions = {
				{ id = "collapse_all", label = "Collapse" },
				{ id = "expand_all", label = "Expand" },
				{ id = "new_group", label = "New group" },
			},
		}),
		sanitize_row({
			id = "defaults",
			label = "Sidebar",
			text = if eval.hidden_tab_count > 0 then string.format("%d hidden", eval.hidden_tab_count) else "",
			tone = if eval.hidden_tab_count > 0 then "accent" else "muted",
			actions = {
				{ id = "reset_defaults", label = "Reset" },
				{
					id = "toggle_layer2",
					label = if persisted.layer2_enabled then "CSS: On" else "CSS: Off",
				},
				{ id = "search_sessions", label = "Search" },
			},
		}),
	}

	if not persisted.layer2_enabled then
		table.insert(
			card,
			sanitize_row({
				id = "layer2-status",
				label = "Layer 2",
				text = "CSS shaping off (Layer 1 active)",
				tone = "warn",
			})
		)
	end

	local title = string.format(
		"Sidebar View & Filter · Group: %s · Sort: %s · Hosts: %s · Status: %s",
		group_label,
		sort_short,
		hosts_value,
		status_value
	)

	return {
		text = table.concat(pill_parts, " · "),
		icon = "funnel",
		tone = pill_tone,
		title = title,
		command = "plugin.session-sidebar.view_filter_menu",
		card = card,
	}
end

function M.initial(): WidgetViewProjection
	return {
		text = "",
		icon = "funnel",
		tone = "muted",
		title = "Sidebar: View & Filter",
		command = "plugin.session-sidebar.view_filter_menu",
	}
end

return M
