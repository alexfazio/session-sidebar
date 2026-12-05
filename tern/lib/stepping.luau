--!strict
-- Pure Tern command override handlers for visual-order tab stepping (`next_tab`, `previous_tab`,
-- `next_tab_across_sessions`, `previous_tab_across_sessions`) and pinned/sorted tab move guards
-- (`move_tab_left`, `move_tab_right`). Zero tern.* or cx.* references.

local filters = require("./filters")
local pins = require("./pins")
local types = require("./types")

type PersistedStateV1 = types.PersistedStateV1
type WindowViewState = types.WindowViewState
type Snapshot = types.Snapshot
type Effect = types.Effect
type PinResolution = pins.PinResolution
type FilterEvaluation = filters.FilterEvaluation

type StepTarget = {
	tab_id: number,
	session_id: number,
	pane_id: number,
}

local M = {}

local function has_live_pins(resolution: PinResolution): boolean
	for _, item in resolution.resolved do
		if item.tab ~= nil and item.pane_id ~= nil then
			return true
		end
	end
	return false
end

function M.should_override_stepping(
	persisted: PersistedStateV1,
	view: WindowViewState,
	resolution: PinResolution,
	eval: FilterEvaluation
): boolean
	if not persisted.layer2_enabled then
		return false
	end
	return has_live_pins(resolution) or eval.has_active_filters or (view.sort_by ~= "manual")
end

local function build_visible_sequence(
	persisted: PersistedStateV1,
	resolution: PinResolution,
	eval: FilterEvaluation,
	across_sessions: boolean
): { StepTarget }
	local list: { StepTarget } = {}
	local seen: { [number]: boolean } = {}

	local function push(tab_id: number, session_id: number, pane_id: number)
		if seen[tab_id] then
			return
		end
		seen[tab_id] = true
		table.insert(list, {
			tab_id = tab_id,
			session_id = session_id,
			pane_id = pane_id,
		})
	end

	local cur_session_id = resolution.current_session_id
	if cur_session_id == nil and resolution.focused_tab ~= nil then
		cur_session_id = resolution.focused_tab.session
	end

	if across_sessions then
		if not persisted.pinned_collapsed then
			for _, fp in eval.visible_pinned do
				local pin = fp.pin
				if pin.tab ~= nil and pin.session_id ~= nil and pin.pane_id ~= nil then
					push(pin.tab.id, pin.session_id, pin.pane_id)
				end
			end
		end
		for _, sp in eval.sessions do
			for _, ft in sp.visible_ordinary_tabs do
				push(ft.tab.id, sp.session.id, ft.tab.pane)
			end
		end
		return list
	end

	if cur_session_id == nil then
		return list
	end

	if not persisted.pinned_collapsed then
		for _, fp in eval.visible_pinned do
			local pin = fp.pin
			local sid = pin.session_id
			local pid = pin.pane_id
			if pin.tab ~= nil and sid ~= nil and sid == cur_session_id and pid ~= nil then
				push(pin.tab.id, sid, pid)
			end
		end
	end
	for _, sp in eval.sessions do
		if sp.session.id == cur_session_id then
			for _, ft in sp.visible_ordinary_tabs do
				push(ft.tab.id, sp.session.id, ft.tab.pane)
			end
			break
		end
	end

	return list
end

local function step_tabs(
	persisted: PersistedStateV1,
	view: WindowViewState,
	resolution: PinResolution,
	eval: FilterEvaluation,
	direction: "next" | "previous",
	across_sessions: boolean,
	effects: { Effect }
): boolean
	if not M.should_override_stepping(persisted, view, resolution, eval) then
		return false
	end

	local list = build_visible_sequence(persisted, resolution, eval, across_sessions)
	local count = #list
	if count == 0 then
		return true
	end

	local focused_tab_id: number? = if resolution.focused_tab ~= nil then resolution.focused_tab.id else nil
	local current_idx: number? = nil
	if focused_tab_id ~= nil then
		for i, target in list do
			if target.tab_id == focused_tab_id then
				current_idx = i
				break
			end
		end
	end

	local chosen: StepTarget
	if direction == "next" then
		if current_idx == nil then
			chosen = list[1]
		else
			chosen = list[(current_idx % count) + 1]
		end
	else
		if current_idx == nil then
			chosen = list[count]
		else
			chosen = list[((current_idx - 2) % count) + 1]
		end
	end

	if focused_tab_id ~= nil and chosen.tab_id == focused_tab_id then
		return true
	end

	local cur_session_id = resolution.current_session_id
	if cur_session_id == nil or chosen.session_id ~= cur_session_id then
		table.insert(effects, { kind = "switch_session", session_id = chosen.session_id })
	end
	table.insert(effects, { kind = "focus_pane", pane_id = chosen.pane_id })
	return true
end

function M.handle_override(
	override_id: string,
	_snapshot: Snapshot,
	persisted: PersistedStateV1,
	view: WindowViewState,
	resolution: PinResolution,
	eval: FilterEvaluation,
	effects: { Effect }
): (boolean, boolean, boolean)
	if override_id == "move_tab_left" or override_id == "move_tab_right" then
		local dir: "up" | "down" = if override_id == "move_tab_left" then "up" else "down"
		local is_pinned, changed = pins.move_focused(persisted.pins, resolution, dir)
		if is_pinned then
			return true, changed, changed
		end
		if view.sort_by ~= "manual" then
			local sort_label = filters.SORT_LABEL[view.sort_by] or view.sort_by
			table.insert(effects, {
				kind = "toast",
				level = "info",
				text = "Tab reorder unavailable while sorted (" .. sort_label .. ")",
				sub = "Switch Sort by to Manual in View / Filter to reorder tabs.",
			})
			return true, false, false
		end
		return false, false, false
	elseif override_id == "next_tab" then
		return step_tabs(persisted, view, resolution, eval, "next", false, effects), false, false
	elseif override_id == "previous_tab" then
		return step_tabs(persisted, view, resolution, eval, "previous", false, effects), false, false
	elseif override_id == "next_tab_across_sessions" then
		return step_tabs(persisted, view, resolution, eval, "next", true, effects), false, false
	elseif override_id == "previous_tab_across_sessions" then
		return step_tabs(persisted, view, resolution, eval, "previous", true, effects), false, false
	end

	return false, false, false
end

return M
