--!strict
-- Pure SessionSidebarCore (zero tern.* or cx.* references).
-- Consumes workspace snapshots + events and emits projected views, CSS sheets,
-- persistence dirty flags, and high-level declarative effects.

local css_marks = require("./css_marks")
local persistence = require("./persistence")
local status = require("./status")
local types = require("./types")
local widget_view = require("./widget_view")

type PersistedStateV1 = types.PersistedStateV1
type WindowViewState = types.WindowViewState
type Snapshot = types.Snapshot
type CoreEvent = types.CoreEvent
type CoreOutputs = types.CoreOutputs
type Effect = types.Effect
type PickItemView = types.PickItemView
type WidgetViewProjection = types.WidgetViewProjection
type ArrayTagger = types.ArrayTagger
type DerivedTabStatus = types.DerivedTabStatus
type StatusSummary = types.StatusSummary
type StatusTracker = status.StatusTracker

export type SessionSidebarCore = {
	handle: (self: SessionSidebarCore, snapshot: Snapshot, event: CoreEvent) -> CoreOutputs,
	get_widget_view: (self: SessionSidebarCore) -> WidgetViewProjection,
	get_persisted_state: (self: SessionSidebarCore, array_tag: ArrayTagger?) -> PersistedStateV1,
	get_window_view: (self: SessionSidebarCore) -> WindowViewState,
	get_status_summary: (self: SessionSidebarCore) -> StatusSummary,
}

type InternalCore = {
	_persisted: PersistedStateV1,
	_view: WindowViewState,
	_status_tracker: StatusTracker,
	_status_summary: StatusSummary,
	_widget: WidgetViewProjection,
	_widget_fingerprint: string,
	_marks_css: string,
	_marks_css_applied: boolean,
	_sidebar_shape_css: string,
	handle: (self: InternalCore, snapshot: Snapshot, event: CoreEvent) -> CoreOutputs,
	get_widget_view: (self: InternalCore) -> WidgetViewProjection,
	get_persisted_state: (self: InternalCore, array_tag: ArrayTagger?) -> PersistedStateV1,
	get_window_view: (self: InternalCore) -> WindowViewState,
	get_status_summary: (self: InternalCore) -> StatusSummary,
}

local Core = {}
local CoreMeta = {}
CoreMeta.__index = CoreMeta

local function initial_status_summary(): StatusSummary
	return {
		tabs = {},
		by_tab_id = {},
		counts = {
			needs = 0,
			failed = 0,
			done = 0,
			working = 0,
			idle = 0,
			other = 0,
			total_tabs = 0,
		},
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

local function emit_jump_effects(effects: { Effect }, snapshot: Snapshot, target: DerivedTabStatus)
	local cur_session = current_session_id(snapshot)
	if cur_session == nil or target.session_id ~= cur_session then
		table.insert(effects, {
			kind = "switch_session",
			session_id = target.session_id,
		})
	end
	table.insert(effects, {
		kind = "focus_pane",
		pane_id = target.target_pane_id,
	})
end

local function parse_tab_id_from_key(key: string): number?
	local digits = string.match(key, "^[wd]:(%d+)$") or string.match(key, "^tab:(%d+)$")
	if digits == nil then
		return nil
	end
	return tonumber(digits)
end

local function build_mark_seen_pick_items(snapshot: Snapshot, summary: StatusSummary): { PickItemView }
	local items: { PickItemView } = {}
	local multi_host = #snapshot.hosts > 1
	for _, tab in summary.markable_tabs do
		local status_label = status.STATUS_LABEL[tab.status] or "Unseen"
		local location = if multi_host then tab.host_name .. "/" .. tab.session_name else tab.session_name
		local detail_parts: { string } = { status_label, location }
		local age = status.format_age(tab.state_changed_epoch_ms, snapshot.now_ms)
		if age ~= nil then
			table.insert(detail_parts, age)
		end
		local icon = if tab.status == "needs"
			then "warn"
			elseif tab.status == "failed" then "x-circle"
			else "check"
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
		table.insert(effects, {
			kind = "toast",
			level = "info",
			text = "No waiting or failed sessions",
		})
		return
	end
	emit_jump_effects(effects, snapshot, target)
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
			table.insert(effects, {
				kind = "toast",
				level = "info",
				text = "Marked " .. (name or focused.display_name) .. " seen",
			})
		end
		return dirty
	end

	local pick_items = build_mark_seen_pick_items(snapshot, summary)
	if #pick_items == 0 then
		table.insert(effects, {
			kind = "toast",
			level = "info",
			text = "No unseen Done or Failed tabs to mark seen",
		})
		return false
	end

	table.insert(effects, {
		kind = "open_pick",
		pick = {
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

	if self._status_tracker:apply_event(snapshot, event, self._persisted) then
		persisted_dirty = true
	end

	local summary, pre_dirty = self._status_tracker:compute_summary(snapshot, self._persisted)
	if pre_dirty then
		persisted_dirty = true
	end
	local needs_recompute = false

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
		if event.id == "setup_widget" then
			action_handled = true
			table.insert(effects, {
				kind = "command",
				command = "edit_widgets",
			})
		elseif event.id == "next_waiting" then
			action_handled = true
			handle_waiting_jump(self, snapshot, summary, "next", effects)
		elseif event.id == "previous_waiting" then
			action_handled = true
			handle_waiting_jump(self, snapshot, summary, "previous", effects)
		elseif event.id == "mark_seen" then
			action_handled = true
			if handle_mark_seen_command(self, snapshot, summary, effects) then
				persisted_dirty = true
			end
			needs_recompute = true
		end
	elseif event.kind == "widget_action" then
		if event.act == "setup_widget" then
			action_handled = true
			table.insert(effects, {
				kind = "command",
				command = "edit_widgets",
			})
		elseif event.act == "next_waiting" then
			action_handled = true
			handle_waiting_jump(self, snapshot, summary, "next", effects)
		elseif event.act == "previous_waiting" then
			action_handled = true
			handle_waiting_jump(self, snapshot, summary, "previous", effects)
		elseif event.act == "jump" then
			local tab_id = parse_tab_id_from_key(event.row)
			local target = if tab_id ~= nil then summary.by_tab_id[tab_id] else nil
			if target ~= nil then
				action_handled = true
				emit_jump_effects(effects, snapshot, target)
			end
		elseif event.act == "mark_seen" then
			local tab_id = parse_tab_id_from_key(event.row)
			if tab_id ~= nil then
				action_handled = true
				local changed, dirty, name = self._status_tracker:mark_tab_seen(snapshot, tab_id, self._persisted)
				if dirty then
					persisted_dirty = true
				end
				if changed then
					table.insert(effects, {
						kind = "toast",
						level = "info",
						text = "Marked " .. (name or "tab") .. " seen",
					})
					needs_recompute = true
				end
			else
				action_handled = true
				if handle_mark_seen_command(self, snapshot, summary, effects) then
					persisted_dirty = true
				end
				needs_recompute = true
			end
		end
	elseif event.kind == "pick_result" then
		if event.pick_kind == "mark_seen" and event.item_id ~= nil then
			local tab_id = parse_tab_id_from_key(event.item_id)
			if tab_id ~= nil then
				action_handled = true
				local changed, dirty, name = self._status_tracker:mark_tab_seen(snapshot, tab_id, self._persisted)
				if dirty then
					persisted_dirty = true
				end
				if changed then
					table.insert(effects, {
						kind = "toast",
						level = "info",
						text = "Marked " .. (name or "tab") .. " seen",
					})
					needs_recompute = true
				end
			end
		end
	end

	if needs_recompute then
		local updated_summary, post_dirty = self._status_tracker:compute_summary(snapshot, self._persisted)
		summary = updated_summary
		if post_dirty then
			persisted_dirty = true
		end
	end
	self._status_summary = summary

	local next_marks_css = css_marks.render(summary.unseen_done_panes)
	local marks_css_changed = (not self._marks_css_applied) or (next_marks_css ~= self._marks_css)
	if marks_css_changed then
		self._marks_css = next_marks_css
		self._marks_css_applied = true
	end

	local next_widget, next_fingerprint = widget_view.build(snapshot, self._persisted, summary)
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
		sidebar_shape_css_changed = false,
		persisted_dirty = persisted_dirty,
		action_handled = action_handled,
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
		_status_tracker = status.new(),
		_status_summary = initial_status_summary(),
		_widget = widget_view.initial(),
		_widget_fingerprint = "",
		_marks_css = "",
		_marks_css_applied = false,
		_sidebar_shape_css = "",
	}, CoreMeta) :: any
	return instance :: SessionSidebarCore
end

return Core
