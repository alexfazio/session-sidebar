--!strict
-- Pure SessionSidebarCore (zero tern.* or cx.* references).
-- Orchestrates Slice 2 status/marks/triage, Slice 3 pins/Layer 2 CSS, Slice 4 view/filters/sort/stepping, and Slice 6 tab ops.

local css_marks = require("./css_marks")
local css_shape = require("./css_shape")
local filters = require("./filters")
local persistence = require("./persistence")
local pins = require("./pins")
local pins_ui = require("./pins_ui")
local status = require("./status")
local stepping = require("./stepping")
local tab_ops = require("./tab_ops")
local types = require("./types")
local view_menu = require("./view_menu")
local widget_view = require("./widget_view")

type PersistedStateV1 = types.PersistedStateV1
type WindowViewState = types.WindowViewState
type Snapshot = types.Snapshot
type CoreEvent = types.CoreEvent
type CoreOutputs = types.CoreOutputs
type Effect = types.Effect
type PickChoiceProjection = types.PickChoiceProjection
type WidgetViewProjection = types.WidgetViewProjection
type ArrayTagger = types.ArrayTagger
type DerivedTabStatus = types.DerivedTabStatus
type StatusSummary = types.StatusSummary
type StatusTracker = status.StatusTracker
type FilterTracker = filters.FilterTracker
type TabPinBinding = pins.TabPinBinding

export type SessionSidebarCore = {
	handle: (self: SessionSidebarCore, snapshot: Snapshot, event: CoreEvent) -> CoreOutputs,
	get_widget_view: (self: SessionSidebarCore) -> WidgetViewProjection,
	get_persisted_state: (self: SessionSidebarCore, array_tag: ArrayTagger?) -> PersistedStateV1,
	get_window_view: (self: SessionSidebarCore) -> WindowViewState,
	get_status_summary: (self: SessionSidebarCore) -> StatusSummary,
}

type InternalCore = SessionSidebarCore & {
	_persisted: PersistedStateV1,
	_view: WindowViewState,
	_filter_tracker: FilterTracker,
	_status_tracker: StatusTracker,
	_status_summary: StatusSummary,
	_widget: WidgetViewProjection,
	_widget_fingerprint: string,
	_marks_css: string,
	_marks_css_applied: boolean,
	_sidebar_shape_css: string,
	_tab_pin_bindings: { [number]: TabPinBinding },
}

local Core = {}
local CoreMeta = {}
CoreMeta.__index = CoreMeta

local function initial_status_summary(): StatusSummary
	return {
		tabs = {},
		by_tab_id = {},
		counts = { needs = 0, failed = 0, done = 0, working = 0, idle = 0, other = 0, total_tabs = 0 },
		waiting_queue = {},
		markable_tabs = {},
		unseen_done_panes = {},
	}
end

local function current_session_id(snapshot: Snapshot): number?
	for _, s in snapshot.sessions do
		if s.current then
			return s.id
		end
	end
	return nil
end

local function focused_tab_from_summary(summary: StatusSummary): DerivedTabStatus?
	for _, tab in summary.tabs do
		if tab.is_focused then
			return tab
		end
	end
	return nil
end

local function emit_status_jump(effects: { Effect }, snapshot: Snapshot, target: DerivedTabStatus)
	local cur_session = current_session_id(snapshot)
	if cur_session == nil or target.session_id ~= cur_session then
		table.insert(effects, { kind = "switch_session", session_id = target.session_id })
	end
	table.insert(effects, { kind = "focus_pane", pane_id = target.target_pane_id })
end

local function parse_tab_id_from_key(key: string): number?
	local digits = string.match(key, "^[wd]:(%d+)$") or string.match(key, "^tab:(%d+)$")
	return if digits ~= nil then tonumber(digits) else nil
end

local function build_mark_seen_pick_items(snapshot: Snapshot, summary: StatusSummary): { PickChoiceProjection }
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

local function handle_waiting_jump(
	self: InternalCore,
	snapshot: Snapshot,
	summary: StatusSummary,
	direction: "next" | "previous",
	effects: { Effect }
)
	local focused = focused_tab_from_summary(summary)
	local focused_tab_id = if focused ~= nil then focused.tab_id else nil
	local target = self._status_tracker:pick_waiting_target(summary, focused_tab_id, direction)
	if target == nil then
		table.insert(effects, { kind = "toast", level = "info", text = "No waiting or failed sessions" })
		return
	end
	emit_status_jump(effects, snapshot, target)
end

local function handle_mark_seen_command(
	self: InternalCore,
	snapshot: Snapshot,
	summary: StatusSummary,
	effects: { Effect }
): boolean
	local focused = focused_tab_from_summary(summary)
	if focused ~= nil and (focused.has_unseen or focused.has_dismissible_alert) then
		local changed, dirty, name = self._status_tracker:mark_tab_seen(snapshot, focused.tab_id, self._persisted)
		if changed then
			table.insert(effects, { kind = "toast", level = "info", text = "Marked " .. (name or focused.display_name) .. " seen" })
		end
		return dirty
	end

	local pick_items = build_mark_seen_pick_items(snapshot, summary)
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

function CoreMeta.handle(self: InternalCore, snapshot: Snapshot, event: CoreEvent): CoreOutputs
	local effects: { Effect } = {}
	local persisted_dirty = false
	local action_handled = false
	local override_handled = false
	local needs_status_recompute = false

	filters.apply_event(self._filter_tracker, snapshot, event)

	if event.kind == "tab_closed" then
		if pins.prune_closed_tab(self._persisted.pins, snapshot, self._tab_pin_bindings, event.tab) then
			persisted_dirty = true
		end
	end

	if self._status_tracker:apply_event(snapshot, event, self._persisted) then
		persisted_dirty = true
	end

	local summary, pre_dirty = self._status_tracker:compute_summary(snapshot, self._persisted)
	if pre_dirty then
		persisted_dirty = true
	end

	local resolution = pins.resolve(self._persisted.pins, snapshot, self._tab_pin_bindings)
	if resolution.keys_updated then
		persisted_dirty = true
	end

	local function refresh_resolution()
		resolution = pins.resolve(self._persisted.pins, snapshot, self._tab_pin_bindings)
		if resolution.keys_updated then
			persisted_dirty = true
		end
	end

	local function mark_tab_by_id(tab_id: number)
		local changed, dirty, name = self._status_tracker:mark_tab_seen(snapshot, tab_id, self._persisted)
		if dirty then
			persisted_dirty = true
		end
		if changed then
			table.insert(effects, { kind = "toast", level = "info", text = "Marked " .. (name or "tab") .. " seen" })
			needs_status_recompute = true
		end
	end

	local function run_action(action_id: string, row_id: string?)
		if action_id == "setup_widget" then
			action_handled = true
			table.insert(effects, { kind = "command", command = "edit_widgets" })
		elseif action_id == "view_filter_menu" then
			action_handled = true
			table.insert(effects, { kind = "pick", request = view_menu.build_view_filter_menu(snapshot, self._view, summary) })
		elseif action_id == "status_filter" then
			action_handled = true
			table.insert(effects, { kind = "pick", request = view_menu.build_status_filter_menu(self._view, summary) })
		elseif action_id == "reset_defaults" then
			action_handled = true
			filters.reset_to_defaults(self._view, self._persisted)
			persisted_dirty = true
			table.insert(effects, { kind = "toast", level = "info", text = "Reset sidebar view and filters to defaults" })
		elseif action_id == "next_waiting" then
			action_handled = true
			handle_waiting_jump(self, snapshot, summary, "next", effects)
		elseif action_id == "previous_waiting" then
			action_handled = true
			handle_waiting_jump(self, snapshot, summary, "previous", effects)
		elseif action_id == "jump" and row_id ~= nil then
			local tab_id = parse_tab_id_from_key(row_id)
			local target = if tab_id ~= nil then summary.by_tab_id[tab_id] else nil
			if target ~= nil then
				action_handled = true
				emit_status_jump(effects, snapshot, target)
			end
		elseif action_id == "mark_seen" then
			action_handled = true
			local tab_id = if row_id ~= nil then parse_tab_id_from_key(row_id) else nil
			if tab_id ~= nil then
				mark_tab_by_id(tab_id)
			else
				if handle_mark_seen_command(self, snapshot, summary, effects) then
					persisted_dirty = true
				end
				needs_status_recompute = true
			end
		elseif action_id == "toggle_pin" then
			action_handled = true
			if pins.toggle_focused(self._persisted.pins, resolution) then
				persisted_dirty = true
				refresh_resolution()
			end
		elseif action_id == "move_pinned_up" then
			action_handled = true
			local _is_pinned, changed = pins.move_focused(self._persisted.pins, resolution, "up")
			if changed then
				persisted_dirty = true
				refresh_resolution()
			end
		elseif action_id == "move_pinned_down" then
			action_handled = true
			local _is_pinned, changed = pins.move_focused(self._persisted.pins, resolution, "down")
			if changed then
				persisted_dirty = true
				refresh_resolution()
			end
		elseif action_id == "toggle_pinned_collapsed" then
			action_handled = true
			self._persisted.pinned_collapsed = not self._persisted.pinned_collapsed
			persisted_dirty = true
		elseif action_id == "unpin_all" then
			action_handled = true
			if pins.unpin_all(self._persisted.pins) > 0 then
				persisted_dirty = true
				refresh_resolution()
			end
		elseif action_id == "toggle_layer2" then
			action_handled = true
			self._persisted.layer2_enabled = not self._persisted.layer2_enabled
			persisted_dirty = true
			table.insert(effects, {
				kind = "toast",
				level = "info",
				text = if self._persisted.layer2_enabled
					then "Sidebar CSS shaping enabled"
					else "Sidebar CSS shaping disabled",
				sub = if self._persisted.layer2_enabled
					then "Layer 2 sidebar lifting active."
					else "Layer 1 widget bar and pickers remain active.",
			})
		elseif action_id == "manage_pinned" then
			action_handled = true
			table.insert(effects, {
				kind = "pick",
				request = pins_ui.build_pinned_picker(snapshot, self._persisted, resolution),
			})
		elseif action_id == "move_tab_to_session" or action_id == "close_other_tabs" then
			action_handled = true
			if tab_ops.handle_command(action_id, snapshot, self._persisted, summary, resolution, effects) then
				persisted_dirty = true
				refresh_resolution()
			end
		elseif row_id ~= nil then
			local target = pins_ui.resolve_pin_from_row_id(resolution.resolved, row_id)
			if target ~= nil then
				if action_id == "pin_jump" then
					action_handled = true
					pins_ui.emit_jump_effects(effects, target, resolution.current_session_id)
				elseif action_id == "pin_unpin" then
					action_handled = true
					if pins.unpin_by_id(self._persisted.pins, target.pin_id) then
						persisted_dirty = true
						refresh_resolution()
					end
				elseif action_id == "pin_up" then
					action_handled = true
					if pins.move_by_id(self._persisted.pins, target.pin_id, "up") then
						persisted_dirty = true
						refresh_resolution()
					end
				elseif action_id == "pin_down" then
					action_handled = true
					if pins.move_by_id(self._persisted.pins, target.pin_id, "down") then
						persisted_dirty = true
						refresh_resolution()
					end
				end
			end
		end
	end

	if event.kind == "window_start" then
		if not self._persisted.onboarding_shown then
			self._persisted.onboarding_shown = true
			persisted_dirty = true
			table.insert(effects, {
				kind = "toast",
				level = "info",
				text = "Session Sidebar ready",
				sub = 'Run "Session Sidebar: Setup widget" to place it in the widget bar.',
			})
		end
	elseif event.kind == "command" then
		run_action(event.id, nil)
	elseif event.kind == "widget_action" then
		run_action(event.act, event.row)
	elseif event.kind == "override" then
		local pre_eval = filters.evaluate(snapshot, self._view, summary, resolution, self._filter_tracker)
		local handled, dirty, pins_changed =
			stepping.handle_override(event.id, snapshot, self._persisted, self._view, resolution, pre_eval, effects)
		if handled then
			override_handled = true
		end
		if dirty then
			persisted_dirty = true
		end
		if pins_changed then
			refresh_resolution()
		end
	elseif event.kind == "pick_result" then
		if event.pick_kind == "mark_seen" and event.choice_id ~= nil then
			local tab_id = parse_tab_id_from_key(event.choice_id)
			if tab_id ~= nil then
				action_handled = true
				mark_tab_by_id(tab_id)
			end
		elseif event.pick_kind == "view_filter_menu" or event.pick_kind == "status_filter" then
			if event.choice_id ~= nil then
				local handled, dirty = view_menu.handle_pick_result(event.pick_kind, event.choice_id, snapshot, self._view, self._persisted, effects)
				if handled then
					action_handled = true
				end
				if dirty then
					persisted_dirty = true
				end
			end
		elseif event.pick_kind == "manage_pinned" and event.choice_id ~= nil then
			local handled, dirty = pins_ui.handle_pick_choice(event.choice_id, self._persisted, resolution, effects, run_action)
			if handled then
				action_handled = true
			end
			if dirty then
				persisted_dirty = true
				refresh_resolution()
			end
		elseif event.pick_kind == "move_tab_to_session" or event.pick_kind == "close_other_tabs_confirm" then
			local handled, dirty, needs_refresh = tab_ops.handle_pick_result(event.pick_kind, event.choice_id, snapshot, self._persisted, summary, resolution, effects)
			if handled then
				action_handled = true
			end
			if dirty then
				persisted_dirty = true
			end
			if needs_refresh then
				refresh_resolution()
			end
		end
	end

	if needs_status_recompute then
		local updated_summary, post_dirty = self._status_tracker:compute_summary(snapshot, self._persisted)
		summary = updated_summary
		if post_dirty then
			persisted_dirty = true
		end
	end
	self._status_summary = summary
	self._tab_pin_bindings = resolution.tab_bindings

	local eval = filters.evaluate(snapshot, self._view, summary, resolution, self._filter_tracker)

	local next_marks_css = css_marks.render(summary.unseen_done_panes)
	local marks_css_changed = (not self._marks_css_applied) or (next_marks_css ~= self._marks_css)
	if marks_css_changed then
		self._marks_css = next_marks_css
		self._marks_css_applied = true
	end

	local next_shape_css = css_shape.generate(filters.to_shape_options(self._persisted, self._view, eval))
	local sidebar_shape_css_changed = next_shape_css ~= self._sidebar_shape_css
	if sidebar_shape_css_changed then
		self._sidebar_shape_css = next_shape_css
	end

	local next_widget, next_fingerprint = widget_view.build(snapshot, self._persisted, self._view, summary, resolution, eval)
	local widget_changed = next_fingerprint ~= self._widget_fingerprint
	if widget_changed then
		self._widget = next_widget
		self._widget_fingerprint = next_fingerprint
	end

	return {
		widget = self._widget,
		widget_changed = widget_changed,
		marks_css = self._marks_css,
		marks_css_changed = marks_css_changed,
		sidebar_shape_css = self._sidebar_shape_css,
		sidebar_shape_css_changed = sidebar_shape_css_changed,
		persisted_dirty = persisted_dirty,
		action_handled = action_handled,
		override_handled = override_handled,
		effects = effects,
	}
end

function CoreMeta.get_widget_view(self: InternalCore): WidgetViewProjection
	return self._widget
end

function CoreMeta.get_persisted_state(self: InternalCore, array_tag: ArrayTagger?): PersistedStateV1
	return persistence.serialize(self._persisted, array_tag)
end

function CoreMeta.get_window_view(self: InternalCore): WindowViewState
	return self._view
end

function CoreMeta.get_status_summary(self: InternalCore): StatusSummary
	return self._status_summary
end

function Core.new(raw_persisted: any?): SessionSidebarCore
	local persisted = persistence.load(raw_persisted)
	local instance: InternalCore = setmetatable({
		_persisted = persisted,
		_view = persistence.default_window_view(persisted),
		_filter_tracker = filters.new_tracker(),
		_status_tracker = status.new(),
		_status_summary = initial_status_summary(),
		_widget = widget_view.initial(),
		_widget_fingerprint = "",
		_marks_css = "",
		_marks_css_applied = false,
		_sidebar_shape_css = "",
		_tab_pin_bindings = {},
	}, CoreMeta) :: any
	return instance :: SessionSidebarCore
end

return Core
