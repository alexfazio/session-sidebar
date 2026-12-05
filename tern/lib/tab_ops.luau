--!strict
-- Pure tab operations:
--   1. Lossless 1-pane `Move tab to session...` (same-host target picker, multi-pane refusal toast,
--      `move_to_new_tab` effect + pin and status-storage key migration).
--   2. Safe `Close other tabs in session` (idle/other immediate close vs 2-option `cx:pick`
--      confirmation when any sibling is active or unseen, pruning closed pins from PersistedStateV1).
-- Zero tern.* or cx.* references.

local pins = require("./pins")
local status_model = require("./status_model")
local types = require("./types")

type Snapshot = types.Snapshot
type TabSnapshot = types.TabSnapshot
type PersistedStateV1 = types.PersistedStateV1
type StatusKey = types.StatusKey
type UnseenStatus = types.UnseenStatus
type StatusSummary = types.StatusSummary
type Effect = types.Effect
type PickChoiceProjection = types.PickChoiceProjection
type PinResolution = pins.PinResolution
type SnapshotIndex = status_model.SnapshotIndex

local M = {}

local function emit_info_toast(effects: { Effect }, text: string, sub: string?)
	table.insert(effects, {
		kind = "toast",
		level = "info",
		text = text,
		sub = sub,
	})
end

local function emit_multi_pane_refusal_toast(effects: { Effect })
	emit_info_toast(
		effects,
		"Cannot move multi-pane tab to another session",
		"Whole-tab cross-session move awaits Tern API support; use Tern's native move_pane_to_session to move individual panes."
	)
end

local function focused_tab_from_index(index: SnapshotIndex): TabSnapshot?
	if index.focused_tab_id == nil then
		return nil
	end
	return index.tab_by_id[index.focused_tab_id]
end

local function panes_for_tab(index: SnapshotIndex, tab: TabSnapshot): { number }
	local pane_ids: { number } = {}
	local list = index.panes_by_tab[tab.id]
	if list ~= nil then
		for _, p in list do
			if p.parked ~= true then
				table.insert(pane_ids, p.pane)
			end
		end
	end
	if #pane_ids == 0 then
		table.insert(pane_ids, tab.pane)
	else
		table.sort(pane_ids)
	end
	return pane_ids
end

local function is_multi_pane(index: SnapshotIndex, tab: TabSnapshot): boolean
	return tab.panes > 1 or #panes_for_tab(index, tab) > 1
end

local function migrate_storage_key_entry(persisted: PersistedStateV1, old_key: string, new_key: string): boolean
	if old_key == new_key then
		return false
	end
	local dirty = false
	local prev_unseen: UnseenStatus? = persisted.unseen_status[old_key]
	if prev_unseen ~= nil then
		if persisted.unseen_status[new_key] == nil then
			if prev_unseen == "failed" then
				persisted.unseen_status[new_key] = "failed"
			elseif prev_unseen == "done" then
				persisted.unseen_status[new_key] = "done"
			end
		end
		persisted.unseen_status[old_key] = nil
		dirty = true
	end
	local prev_ts = persisted.state_changed_epoch_ms[old_key]
	if prev_ts ~= nil then
		if persisted.state_changed_epoch_ms[new_key] == nil then
			persisted.state_changed_epoch_ms[new_key] = prev_ts
		end
		persisted.state_changed_epoch_ms[old_key] = nil
		dirty = true
	end
	return dirty
end

local function handle_move_tab_command(snapshot: Snapshot, effects: { Effect }): boolean
	local index = status_model.index_snapshot(snapshot)
	local focused_tab = focused_tab_from_index(index)
	if focused_tab == nil then
		emit_info_toast(effects, "No active tab to move", nil)
		return false
	end

	if is_multi_pane(index, focused_tab) then
		emit_multi_pane_refusal_toast(effects)
		return false
	end

	local source_session = index.session_by_id[focused_tab.session]
	if source_session == nil then
		emit_info_toast(effects, "Current tab session is unavailable", nil)
		return false
	end

	local source_host = index.host_by_id[source_session.host]
	local host_name = if source_host ~= nil then source_host.name else "local"
	local multi_host = #snapshot.hosts > 1

	local items: { PickChoiceProjection } = {}
	for _, sess in snapshot.sessions do
		if sess.id ~= source_session.id and sess.host == source_session.host then
			local tab_word = if sess.tabs == 1 then "tab" else "tabs"
			local detail = if multi_host
				then string.format("%s · %d %s", host_name, sess.tabs, tab_word)
				else string.format("%d %s", sess.tabs, tab_word)
			table.insert(items, {
				id = "session:" .. status_model.format_id(sess.id),
				label = sess.name,
				detail = detail,
				group = host_name,
				icon = "sidebar",
			})
		end
	end

	if #items == 0 then
		emit_info_toast(
			effects,
			"No other sessions on this host",
			string.format('Create another session on "%s" to move this tab.', host_name)
		)
		return false
	end

	table.insert(effects, {
		kind = "pick",
		request = {
			kind = "move_tab_to_session",
			placeholder = string.format('Move "%s" to session…', status_model.tab_display_name(focused_tab)),
			icon = "arrow-right",
			action = "move",
			items = items,
		},
	})
	return false
end

local function handle_move_tab_pick(
	choice_id: string?,
	snapshot: Snapshot,
	persisted: PersistedStateV1,
	summary: StatusSummary,
	resolution: PinResolution,
	effects: { Effect }
): (boolean, boolean)
	if choice_id == nil then
		return true, false
	end
	local raw_id = string.match(choice_id, "^session:(%d+)$")
	local target_session_id = if raw_id ~= nil then tonumber(raw_id) else nil
	if target_session_id == nil then
		return false, false
	end

	local index = status_model.index_snapshot(snapshot)
	local focused_tab = focused_tab_from_index(index)
	local source_session = if focused_tab ~= nil then index.session_by_id[focused_tab.session] else nil
	local target_session = index.session_by_id[target_session_id]

	if focused_tab == nil or source_session == nil or target_session == nil then
		emit_info_toast(effects, "Target session or active tab is no longer available", nil)
		return true, false
	end

	if target_session.host ~= source_session.host or target_session.id == source_session.id then
		emit_info_toast(effects, "Can only move a tab to another session on the same host", nil)
		return true, false
	end

	if is_multi_pane(index, focused_tab) then
		emit_multi_pane_refusal_toast(effects)
		return true, false
	end

	local pane_ids = panes_for_tab(index, focused_tab)
	table.insert(effects, {
		kind = "move_to_new_tab",
		pane_id = pane_ids[1],
		session_id = target_session.id,
	})

	local source_host = index.host_by_id[source_session.host]
	local host_name = if source_host ~= nil then source_host.name else "local"
	local dirty = false

	local pin_idx = resolution.pin_index_by_tab[focused_tab.id]
	if pin_idx ~= nil and persisted.pins[pin_idx] ~= nil then
		local entry = persisted.pins[pin_idx]
		entry.key = pins.build_composite_key(host_name, target_session.name, focused_tab)
		resolution.tab_bindings[focused_tab.id] = {
			pin_id = entry.id,
			host_name = host_name,
			session_name = target_session.name,
			session_id = target_session.id,
		}
		local resolved_item = resolution.resolved[pin_idx]
		if resolved_item ~= nil then
			resolved_item.session_name = target_session.name
			resolved_item.session_id = target_session.id
		end
		dirty = true
	end

	local derived = summary.by_tab_id[focused_tab.id]
	local old_storage_key = if derived ~= nil
		then derived.storage_key
		else status_model.storage_key_for_composite(
			status_model.build_composite_key(focused_tab, source_session.name, host_name)
		)
	local new_storage_key = status_model.storage_key_for_composite(
		status_model.build_composite_key(focused_tab, target_session.name, host_name)
	)
	if migrate_storage_key_entry(persisted, old_storage_key, new_storage_key) then
		dirty = true
	end

	return true, dirty
end

local function collect_sibling_tabs(snapshot: Snapshot, focused_tab: TabSnapshot): { TabSnapshot }
	local siblings: { TabSnapshot } = {}
	for _, tab in snapshot.tabs do
		if tab.session == focused_tab.session and tab.id ~= focused_tab.id then
			table.insert(siblings, tab)
		end
	end
	table.sort(siblings, function(a: TabSnapshot, b: TabSnapshot): boolean
		if a.position ~= b.position then
			return a.position < b.position
		end
		return a.id < b.id
	end)
	return siblings
end

local function close_sibling_tabs(
	index: SnapshotIndex,
	focused_tab: TabSnapshot,
	siblings: { TabSnapshot },
	persisted: PersistedStateV1,
	summary: StatusSummary,
	resolution: PinResolution,
	effects: { Effect }
): boolean
	local focused_panes: { [number]: boolean } = {}
	for _, pane_id in panes_for_tab(index, focused_tab) do
		focused_panes[pane_id] = true
	end

	local source_session = index.session_by_id[focused_tab.session]
	local source_host = if source_session ~= nil then index.host_by_id[source_session.host] else nil
	local host_connected = (source_host == nil) or (source_host.state == "connected")

	local dirty = false
	for _, sib in siblings do
		for _, pane_id in panes_for_tab(index, sib) do
			if not focused_panes[pane_id] then
				table.insert(effects, {
					kind = "close_pane",
					pane_id = pane_id,
				})
			end
		end

		if host_connected then
			local binding = resolution.tab_bindings[sib.id]
			if binding ~= nil and pins.unpin_by_id(persisted.pins, binding.pin_id) then
				dirty = true
			end
		end

		local derived = summary.by_tab_id[sib.id]
		if derived ~= nil then
			if persisted.unseen_status[derived.storage_key] ~= nil then
				persisted.unseen_status[derived.storage_key] = nil
				dirty = true
			end
			if persisted.state_changed_epoch_ms[derived.storage_key] ~= nil then
				persisted.state_changed_epoch_ms[derived.storage_key] = nil
				dirty = true
			end
		end
	end

	return dirty
end

local function summarize_protected_siblings(siblings: { TabSnapshot }, summary: StatusSummary): (number, string)
	local needs_count = 0
	local failed_count = 0
	local done_count = 0
	local working_count = 0
	local protected_tabs = 0

	for _, sib in siblings do
		local derived = summary.by_tab_id[sib.id]
		local st: string = if derived ~= nil then derived.status elseif sib.busy then "working" else "other"
		if st == "needs" then
			protected_tabs += 1
			needs_count += 1
		elseif st == "failed" then
			protected_tabs += 1
			failed_count += 1
		elseif st == "done" then
			protected_tabs += 1
			done_count += 1
		elseif st == "working" then
			protected_tabs += 1
			working_count += 1
		end
	end

	local parts: { string } = {}
	if needs_count > 0 then
		table.insert(parts, string.format("%d waiting", needs_count))
	end
	if failed_count > 0 then
		table.insert(parts, string.format("%d failed", failed_count))
	end
	if done_count > 0 then
		table.insert(parts, string.format("%d unseen done", done_count))
	end
	if working_count > 0 then
		table.insert(parts, string.format("%d working", working_count))
	end
	return protected_tabs, "Includes " .. table.concat(parts, ", ")
end

local function handle_close_other_tabs_command(
	snapshot: Snapshot,
	persisted: PersistedStateV1,
	summary: StatusSummary,
	resolution: PinResolution,
	effects: { Effect }
): boolean
	local index = status_model.index_snapshot(snapshot)
	local focused_tab = focused_tab_from_index(index)
	if focused_tab == nil then
		emit_info_toast(effects, "No active tab in session", nil)
		return false
	end

	local siblings = collect_sibling_tabs(snapshot, focused_tab)
	if #siblings == 0 then
		emit_info_toast(effects, "No other tabs to close in this session", nil)
		return false
	end

	local protected_count, detail = summarize_protected_siblings(siblings, summary)
	if protected_count == 0 then
		return close_sibling_tabs(index, focused_tab, siblings, persisted, summary, resolution, effects)
	end

	local source_session = index.session_by_id[focused_tab.session]
	local session_name = if source_session ~= nil then source_session.name else "session"
	local n = #siblings
	local tab_label = if n == 1 then "1 other tab" else string.format("%d other tabs", n)

	table.insert(effects, {
		kind = "pick",
		request = {
			kind = "close_other_tabs_confirm",
			placeholder = string.format("Confirm closing %s in %s…", tab_label, session_name),
			icon = "warn",
			action = "confirm",
			items = {
				{
					id = "confirm",
					label = "Close " .. tab_label,
					detail = detail,
					icon = "x",
				},
				{
					id = "cancel",
					label = "Cancel",
					detail = "Keep all tabs open",
					icon = "arrow-left",
				},
			},
		},
	})
	return false
end

local function handle_close_other_tabs_pick(
	choice_id: string?,
	snapshot: Snapshot,
	persisted: PersistedStateV1,
	summary: StatusSummary,
	resolution: PinResolution,
	effects: { Effect }
): (boolean, boolean)
	if choice_id ~= "confirm" then
		return true, false
	end
	local index = status_model.index_snapshot(snapshot)
	local focused_tab = focused_tab_from_index(index)
	if focused_tab == nil then
		return true, false
	end
	local siblings = collect_sibling_tabs(snapshot, focused_tab)
	if #siblings == 0 then
		return true, false
	end
	return true, close_sibling_tabs(index, focused_tab, siblings, persisted, summary, resolution, effects)
end

function M.handle_command(
	action_id: string,
	snapshot: Snapshot,
	persisted: PersistedStateV1,
	summary: StatusSummary,
	resolution: PinResolution,
	effects: { Effect }
): boolean
	if action_id == "move_tab_to_session" then
		return handle_move_tab_command(snapshot, effects)
	elseif action_id == "close_other_tabs" then
		return handle_close_other_tabs_command(snapshot, persisted, summary, resolution, effects)
	end
	return false
end

function M.handle_pick_result(
	pick_kind: string,
	choice_id: string?,
	snapshot: Snapshot,
	persisted: PersistedStateV1,
	summary: StatusSummary,
	resolution: PinResolution,
	effects: { Effect }
): (boolean, boolean, boolean)
	if pick_kind == "move_tab_to_session" then
		local handled, dirty = handle_move_tab_pick(choice_id, snapshot, persisted, summary, resolution, effects)
		-- Never re-resolve against the pre-move snapshot before Tern executes move_to_new_tab.
		return handled, dirty, false
	elseif pick_kind == "close_other_tabs_confirm" then
		local handled, dirty = handle_close_other_tabs_pick(choice_id, snapshot, persisted, summary, resolution, effects)
		return handled, dirty, dirty
	end
	return false, false, false
end

return M
