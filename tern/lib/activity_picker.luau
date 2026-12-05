--!strict
-- Pure Layer 1 Status (Activity) view cx:pick builder, collapsed Other (No status) toggle,
-- P10 Activity-view pin/unpin picker, and Toggle Activity memory (Host vs Group).
-- Zero tern.* or cx.* calls.

local filters = require("./filters")
local pins = require("./pins")
local pins_ui = require("./pins_ui")
local status_model = require("./status_model")
local types = require("./types")
local views_picker = require("./views_picker")

type GroupBy = types.GroupBy
type StatusKey = types.StatusKey
type PersistedStateV1 = types.PersistedStateV1
type WindowViewState = types.WindowViewState
type Snapshot = types.Snapshot
type Effect = types.Effect
type StatusSummary = types.StatusSummary
type PickChoiceProjection = types.PickChoiceProjection
type PickRequestProjection = types.PickRequestProjection
type PinResolution = pins.PinResolution
type FilterEvaluation = filters.FilterEvaluation
type FilteredTab = filters.FilteredTab

local M = {}

local ACTIVITY_SECTIONS: { { key: StatusKey, title: string } } = {
	{ key = "needs", title = "Needs you" },
	{ key = "failed", title = "Failed" },
	{ key = "done", title = "Done" },
	{ key = "working", title = "Working" },
	{ key = "idle", title = "Idle" },
}

local ALL_PIN_SECTIONS: { { key: StatusKey, title: string } } = {
	{ key = "needs", title = "Needs you" },
	{ key = "failed", title = "Failed" },
	{ key = "done", title = "Done" },
	{ key = "working", title = "Working" },
	{ key = "idle", title = "Idle" },
	{ key = "other", title = "Other (No status)" },
}

local function bucket_activity_tabs(view: WindowViewState, eval: FilterEvaluation): ({ [StatusKey]: { FilteredTab } }, number)
	local buckets: { [StatusKey]: { FilteredTab } } = {
		needs = {},
		failed = {},
		done = {},
		working = {},
		idle = {},
		other = {},
	}
	local total = 0
	for _, sp in eval.sessions do
		if not sp.host_excluded and sp.host_online then
			for _, ft in sp.visible_ordinary_tabs do
				if not ft.exempt then
					local list = buckets[ft.derived.status]
					if list ~= nil then
						table.insert(list, ft)
						total += 1
					end
				end
			end
		end
	end
	if view.sort_by ~= "manual" then
		for _, list in buckets do
			filters.sort_tabs(list, view.sort_by)
		end
	end
	return buckets, total
end

function M.build_activity_view(
	snapshot: Snapshot,
	view: WindowViewState,
	summary: StatusSummary,
	eval: FilterEvaluation,
	other_expanded: boolean
): PickRequestProjection
	local items: { PickChoiceProjection } = {}
	local show_host = views_picker.visible_online_host_count(snapshot, view) > 1

	-- 1. Pinned first when non-empty and matching active filters (one row only, never duplicated below).
	local pins_to_show = views_picker.matching_pins(eval)
	for _, fp in pins_to_show do
		table.insert(items, views_picker.make_pin_pick_item(fp.pin, summary, snapshot.now_ms, show_host, "Pinned"))
	end

	-- 2. Fixed urgency sections: Needs you -> Failed -> Done -> Working -> Idle (omitting empty sections).
	local buckets, total_ordinary = bucket_activity_tabs(view, eval)
	for _, sec in ACTIVITY_SECTIONS do
		local list = buckets[sec.key]
		for _, ft in list do
			table.insert(items, {
				id = "open_tab:" .. status_model.format_id(ft.tab.id),
				label = ft.derived.display_name,
				detail = views_picker.format_tab_detail(ft.derived, snapshot.now_ms, true, show_host, false),
				group = sec.title,
				icon = views_picker.status_icon(ft.derived.status),
				current = ft.derived.is_focused,
			})
		end
	end

	-- 3. Collapsed-by-default Other (No status) section (only when non-empty).
	local other_key: StatusKey = "other"
	local other_list = buckets[other_key]
	if #other_list > 0 then
		if other_expanded then
			table.insert(items, {
				id = "act:toggle_other",
				label = string.format("Hide Other (No status) (%d)", #other_list),
				detail = "Select to collapse",
				group = "Other (No status)",
				icon = "arrow-up",
			})
			for _, ft in other_list do
				table.insert(items, {
					id = "open_tab:" .. status_model.format_id(ft.tab.id),
					label = ft.derived.display_name,
					detail = views_picker.format_tab_detail(ft.derived, snapshot.now_ms, true, show_host, false),
					group = "Other (No status)",
					icon = views_picker.status_icon("other"),
					current = ft.derived.is_focused,
				})
			end
		else
			table.insert(items, {
				id = "act:toggle_other",
				label = string.format("Show Other (No status) (%d)", #other_list),
				detail = "Collapsed by default · select to expand",
				group = "Other (No status)",
				icon = "arrow-down",
			})
		end
	end

	-- 4. Offline hosts grouped cleanly at the bottom.
	views_picker.append_offline_hosts_section(items, snapshot, view, eval)

	-- 5. Explicit empty state when nothing matches.
	if #items == 0 then
		table.insert(items, {
			id = "noop:empty",
			label = if eval.has_active_filters then "No sessions match" else "No sessions to show",
			detail = if eval.has_active_filters
				then "Adjust Host or Status filters, or Reset to defaults"
				else "No open sessions",
			group = "Activity",
			icon = "eye",
		})
	end

	-- 6. P10 Pin/Unpin directly from Activity view & toggle-back action.
	if #pins_to_show > 0 or total_ordinary > 0 then
		table.insert(items, {
			id = "act:pin_unpin_menu",
			label = "Pin / Unpin tab…",
			detail = "Move a tab between Pinned and its status section",
			group = "Actions",
			icon = "pin",
		})
	end
	local prior_label = if view.prior_non_status_group_by == "group" then "Group" else "Host"
	table.insert(items, {
		id = "act:exit_activity",
		label = "Return to " .. prior_label .. " view",
		detail = "ctrl+alt+a",
		group = "Actions",
		icon = "sidebar",
	})

	return {
		kind = "activity_view",
		placeholder = "Activity view — jump to a session…",
		icon = "eye",
		action = "open",
		items = items,
	}
end

function M.build_activity_pin_toggle_picker(
	snapshot: Snapshot,
	view: WindowViewState,
	summary: StatusSummary,
	eval: FilterEvaluation
): PickRequestProjection
	local items: { PickChoiceProjection } = {}
	local show_host = views_picker.visible_online_host_count(snapshot, view) > 1

	for _, fp in views_picker.matching_pins(eval) do
		local detail = if fp.pin.tab ~= nil and summary.by_tab_id[fp.pin.tab.id] ~= nil
			then views_picker.format_tab_detail(summary.by_tab_id[fp.pin.tab.id], snapshot.now_ms, true, show_host, true)
			else pins_ui.format_pin_context(fp.pin, true)
		table.insert(items, {
			id = "unpin_pin:" .. fp.pin.pin_id,
			label = "Unpin: " .. fp.pin.display_label,
			detail = detail,
			group = "Pinned",
			icon = "x",
			current = fp.pin.is_focused,
		})
	end

	local buckets = bucket_activity_tabs(view, eval)
	for _, sec in ALL_PIN_SECTIONS do
		for _, ft in buckets[sec.key] do
			table.insert(items, {
				id = "pin_tab:" .. status_model.format_id(ft.tab.id),
				label = "Pin: " .. ft.derived.display_name,
				detail = views_picker.format_tab_detail(ft.derived, snapshot.now_ms, true, show_host, false),
				group = sec.title,
				icon = "pin",
				current = ft.derived.is_focused,
			})
		end
	end

	if #items == 0 then
		table.insert(items, {
			id = "noop:empty",
			label = "No sessions to pin or unpin",
			group = "Activity",
			icon = "pin",
		})
	end

	return {
		kind = "activity_pin_toggle",
		placeholder = "Pin or unpin a tab in Activity view…",
		icon = "pin",
		action = "toggle pin",
		items = items,
	}
end

function M.handle_toggle_activity(
	snapshot: Snapshot,
	view: WindowViewState,
	persisted: PersistedStateV1,
	summary: StatusSummary,
	resolution: PinResolution,
	eval: FilterEvaluation,
	other_expanded: boolean,
	effects: { Effect }
): boolean
	if view.group_by ~= "status" then
		filters.set_group_by(view, persisted, "status")
		table.insert(effects, {
			kind = "pick",
			request = M.build_activity_view(snapshot, view, summary, eval, other_expanded),
		})
		return true
	end

	local target: GroupBy = view.prior_non_status_group_by
	filters.set_group_by(view, persisted, target)
	if target == "group" then
		table.insert(effects, {
			kind = "pick",
			request = views_picker.build_group_view(snapshot, view, summary, resolution, eval),
		})
	else
		table.insert(effects, {
			kind = "toast",
			level = "info",
			text = "Returned to Host view",
		})
	end
	return true
end

function M.handle_pick_result(
	pick_kind: string,
	choice_id: string?,
	snapshot: Snapshot,
	view: WindowViewState,
	persisted: PersistedStateV1,
	summary: StatusSummary,
	resolution: PinResolution,
	eval: FilterEvaluation,
	other_expanded: boolean,
	effects: { Effect }
): (boolean, boolean, boolean, boolean)
	-- Returns: handled, persisted_dirty, pins_changed, next_other_expanded
	if pick_kind == "activity_view" then
		if choice_id == nil then
			return true, false, false, other_expanded
		elseif choice_id == "act:toggle_other" then
			local next_expanded = not other_expanded
			table.insert(effects, {
				kind = "pick",
				request = M.build_activity_view(snapshot, view, summary, eval, next_expanded),
			})
			return true, false, false, next_expanded
		elseif choice_id == "act:pin_unpin_menu" then
			table.insert(effects, {
				kind = "pick",
				request = M.build_activity_pin_toggle_picker(snapshot, view, summary, eval),
			})
			return true, false, false, other_expanded
		elseif choice_id == "act:exit_activity" then
			local dirty = M.handle_toggle_activity(snapshot, view, persisted, summary, resolution, eval, other_expanded, effects)
			return true, dirty, false, other_expanded
		end
		return views_picker.handle_open_choice(choice_id, snapshot, summary, resolution, effects), false, false, other_expanded
	elseif pick_kind == "activity_pin_toggle" then
		if choice_id == nil then
			return true, false, false, other_expanded
		elseif string.sub(choice_id, 1, 10) == "unpin_pin:" then
			local removed = pins.unpin_by_id(persisted.pins, string.sub(choice_id, 11))
			return true, removed, removed, other_expanded
		end
		local tab_digits = string.match(choice_id, "^pin_tab:(%d+)$")
		if tab_digits ~= nil then
			local tab_id = tonumber(tab_digits)
			if tab_id ~= nil and resolution.pin_index_by_tab[tab_id] == nil then
				local derived = summary.by_tab_id[tab_id]
				local tab_snap = nil
				for _, t in snapshot.tabs do
					if t.id == tab_id then
						tab_snap = t
						break
					end
				end
				if derived ~= nil and tab_snap ~= nil then
					pins.pin_tab(persisted.pins, derived.host_name, derived.session_name, tab_snap)
					return true, true, true, other_expanded
				end
			end
			return true, false, false, other_expanded
		end
	end
	return false, false, false, other_expanded
end

return M
