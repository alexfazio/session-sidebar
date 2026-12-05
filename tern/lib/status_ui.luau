--!strict
-- Pure status-triage command & cx:pick UI helpers extracted from core.luau.
-- Zero tern.* or cx.* calls.

local status = require("./status")
local types = require("./types")

type PersistedStateV1 = types.PersistedStateV1
type Snapshot = types.Snapshot
type Effect = types.Effect
type PickChoiceProjection = types.PickChoiceProjection
type DerivedTabStatus = types.DerivedTabStatus
type StatusSummary = types.StatusSummary
type StatusTracker = status.StatusTracker

local M = {}

function M.current_session_id(snapshot: Snapshot): number?
	for _, s in snapshot.sessions do
		if s.current then
			return s.id
		end
	end
	return nil
end

function M.focused_tab_from_summary(summary: StatusSummary): DerivedTabStatus?
	for _, tab in summary.tabs do
		if tab.is_focused then
			return tab
		end
	end
	return nil
end

function M.emit_tab_jump(effects: { Effect }, snapshot: Snapshot, target: DerivedTabStatus, pane_override: number?)
	local cur_session = M.current_session_id(snapshot)
	if cur_session == nil or target.session_id ~= cur_session then
		table.insert(effects, { kind = "switch_session", session_id = target.session_id })
	end
	table.insert(effects, { kind = "focus_pane", pane_id = pane_override or target.target_pane_id })
end

function M.parse_tab_id_from_key(key: string): number?
	local digits = string.match(key, "^[wd]:(%d+)$") or string.match(key, "^tab:(%d+)$")
	return if digits ~= nil then tonumber(digits) else nil
end

function M.build_mark_seen_pick_items(snapshot: Snapshot, summary: StatusSummary): { PickChoiceProjection }
	local items: { PickChoiceProjection } = {}
	local multi_host = #snapshot.hosts > 1
	for _, tab in summary.markable_tabs do
		local status_label = status.STATUS_LABEL[tab.status] or "Unseen"
		local location = if multi_host then tab.host_name .. "/" .. tab.session_name else tab.session_name
		local detail_parts: { string } = { status_label, location }
		local age = status.format_age(tab.state_changed_epoch_ms, snapshot.now_ms)
		if age ~= nil then
			table.insert(detail_parts, age)
		end
		local icon = if tab.status == "needs" then "warn" elseif tab.status == "failed" then "x-circle" else "check"
		table.insert(items, {
			id = "tab:" .. status.format_id(tab.tab_id),
			label = tab.display_name,
			detail = table.concat(detail_parts, " · "),
			group = status_label,
			icon = icon,
			current = tab.is_focused,
		})
	end
	return items
end

function M.handle_waiting_jump(
	tracker: StatusTracker,
	snapshot: Snapshot,
	summary: StatusSummary,
	direction: "next" | "previous",
	effects: { Effect }
)
	local focused = M.focused_tab_from_summary(summary)
	local focused_tab_id = if focused ~= nil then focused.tab_id else nil
	local target = tracker:pick_waiting_target(summary, focused_tab_id, direction)
	if target == nil then
		table.insert(effects, { kind = "toast", level = "info", text = "No waiting or failed sessions" })
		return
	end
	M.emit_tab_jump(effects, snapshot, target, nil)
end

function M.handle_mark_seen_command(
	tracker: StatusTracker,
	snapshot: Snapshot,
	summary: StatusSummary,
	persisted: PersistedStateV1,
	effects: { Effect }
): boolean
	local focused = M.focused_tab_from_summary(summary)
	if focused ~= nil and (focused.has_unseen or focused.has_dismissible_alert or focused.matching_statuses["failed" :: types.StatusKey] == true) then
		local changed, dirty, name = tracker:mark_tab_seen(snapshot, focused.tab_id, persisted)
		if changed then
			table.insert(effects, { kind = "toast", level = "info", text = "Marked " .. (name or focused.display_name) .. " seen" })
		end
		return dirty
	end

	local pick_items = M.build_mark_seen_pick_items(snapshot, summary)
	if #pick_items == 0 then
		table.insert(effects, { kind = "toast", level = "info", text = "No unseen Done or Failed tabs to mark seen" })
		return false
	end

	table.insert(effects, {
		kind = "pick",
		request = {
			kind = "mark_seen",
			placeholder = "Mark tab seen / dismiss…",
			icon = "check",
			action = "mark seen",
			items = pick_items,
		},
	})
	return false
end

return M
