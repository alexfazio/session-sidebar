--!strict
-- Pure SessionSidebarCore (zero tern.* or cx.* references).
-- Consumes workspace snapshots + events and emits projected views, CSS sheets,
-- persistence dirty flags, and high-level declarative effects.

local css_shape = require("./css_shape")
local persistence = require("./persistence")
local pins = require("./pins")
local pins_ui = require("./pins_ui")
local types = require("./types")

type PersistedStateV1 = types.PersistedStateV1
type WindowViewState = types.WindowViewState
type Snapshot = types.Snapshot
type CoreEvent = types.CoreEvent
type CoreOutputs = types.CoreOutputs
type Effect = types.Effect
type WidgetCardButtonView = types.WidgetCardButtonView
type WidgetCardRowView = types.WidgetCardRowView
type WidgetViewProjection = types.WidgetViewProjection
type ArrayTagger = types.ArrayTagger
type PinResolution = pins.PinResolution
type TabPinBinding = pins.TabPinBinding
type PinnedCssRow = css_shape.PinnedCssRow

export type SessionSidebarCore = {
	handle: (self: SessionSidebarCore, snapshot: Snapshot, event: CoreEvent) -> CoreOutputs,
	get_widget_view: (self: SessionSidebarCore) -> WidgetViewProjection,
	get_persisted_state: (self: SessionSidebarCore, array_tag: ArrayTagger?) -> PersistedStateV1,
	get_window_view: (self: SessionSidebarCore) -> WindowViewState,
}

type InternalCore = {
	_persisted: PersistedStateV1,
	_view: WindowViewState,
	_widget: WidgetViewProjection,
	_widget_fingerprint: string,
	_marks_css: string,
	_sidebar_shape_css: string,
	_tab_pin_bindings: { [number]: TabPinBinding },
	handle: (self: InternalCore, snapshot: Snapshot, event: CoreEvent) -> CoreOutputs,
	get_widget_view: (self: InternalCore) -> WidgetViewProjection,
	get_persisted_state: (self: InternalCore, array_tag: ArrayTagger?) -> PersistedStateV1,
	get_window_view: (self: InternalCore) -> WindowViewState,
}

local Core = {}
local CoreMeta = {}
CoreMeta.__index = CoreMeta

local function plural(n: number, singular: string, plural_form: string): string
	if n == 1 then
		return string.format("1 %s", singular)
	end
	return string.format("%d %s", n, plural_form)
end

local function count_waiting_tabs(snapshot: Snapshot): number
	local pane_to_tab: { [number]: number } = {}
	for _, pane in snapshot.panes do
		if pane.tab ~= nil then
			pane_to_tab[pane.pane] = pane.tab
		end
	end

	local waiting_tabs: { [number]: boolean } = {}
	for _, agent in snapshot.agents do
		if agent.state == "waiting_input" then
			local tab_id = pane_to_tab[agent.pane] or agent.pane
			waiting_tabs[tab_id] = true
		end
	end
	for _, pane in snapshot.panes do
		if pane.alert == true then
			local tab_id = pane.tab or pane.pane
			waiting_tabs[tab_id] = true
		end
	end

	local count = 0
	for _ in waiting_tabs do
		count += 1
	end
	return count
end

local function build_pinned_css_rows(resolution: PinResolution): { PinnedCssRow }
	local rows: { PinnedCssRow } = {}
	for _, item in resolution.resolved do
		if item.pane_id ~= nil then
			table.insert(rows, {
				pane_id = item.pane_id,
				offline = item.is_offline,
			})
		end
	end
	return rows
end

local function build_widget_projection(
	snapshot: Snapshot,
	persisted: PersistedStateV1,
	resolution: PinResolution
): (WidgetViewProjection, string)
	local tab_count = #snapshot.tabs
	local session_count = #snapshot.sessions
	local pinned_count = #resolution.resolved
	local waiting_count = count_waiting_tabs(snapshot)

	local text: string
	local tone: string
	if waiting_count > 0 then
		text = string.format("%d waiting · %s", waiting_count, plural(tab_count, "tab", "tabs"))
		tone = "warn"
	elseif pinned_count > 0 then
		text = string.format("%d pinned · %s", pinned_count, plural(tab_count, "tab", "tabs"))
		tone = "accent"
	else
		text = plural(tab_count, "tab", "tabs")
		tone = "muted"
	end

	local summary_text = string.format(
		"%s · %s · %d waiting · %d pinned",
		plural(session_count, "session", "sessions"),
		plural(tab_count, "tab", "tabs"),
		waiting_count,
		pinned_count
	)

	local focused_is_pinned = resolution.focused_pin_index ~= nil
	local card: { WidgetCardRowView } = {
		{
			id = "summary",
			label = "Sessions",
			text = pins_ui.clamp_text(summary_text, pins_ui.MAX_WIDGET_TEXT_LEN),
			tone = if waiting_count > 0 then "warn" else "muted",
			actions = {
				{ id = "toggle_pin", label = if focused_is_pinned then "Unpin tab" else "Pin tab" },
				{ id = "manage_pinned", label = "Pinned..." },
			},
		},
	}

	local fp_parts: { string } = {
		text,
		tone,
		summary_text,
		tostring(focused_is_pinned),
		tostring(persisted.layer2_enabled),
		tostring(persisted.pinned_collapsed),
	}

	pins_ui.append_pinned_card_rows(card, fp_parts, snapshot, persisted, resolution, 1)

	local footer_actions: { WidgetCardButtonView } = {}
	if pinned_count > 0 then
		table.insert(footer_actions, { id = "unpin_all", label = "Unpin all" })
	end
	table.insert(footer_actions, {
		id = "toggle_layer2",
		label = if persisted.layer2_enabled then "CSS: On" else "CSS: Off",
	})
	table.insert(footer_actions, { id = "setup_widget", label = "Setup widget" })

	local footer_text = if persisted.layer2_enabled
		then "CSS shaping: On"
		else "CSS shaping: Off (Layer 1 active)"

	table.insert(card, {
		id = "footer",
		label = "Controls",
		text = pins_ui.clamp_text(footer_text, pins_ui.MAX_WIDGET_TEXT_LEN),
		tone = if persisted.layer2_enabled then "muted" else "warn",
		actions = footer_actions,
	})

	local view: WidgetViewProjection = {
		text = text,
		icon = "sidebar",
		tone = tone,
		title = "Session Sidebar: " .. summary_text,
		card = card,
	}

	return view, table.concat(fp_parts, "\0")
end

local function initial_widget_view(): WidgetViewProjection
	return {
		text = "Sessions",
		icon = "sidebar",
		tone = "muted",
		title = "Session Sidebar",
	}
end

function CoreMeta.handle(self: InternalCore, snapshot: Snapshot, event: CoreEvent): CoreOutputs
	local effects: { Effect } = {}
	local persisted_dirty = false
	local override_handled = false

	if event.kind == "tab_closed" then
		if pins.prune_closed_tab(self._persisted.pins, snapshot, self._tab_pin_bindings, event.tab) then
			persisted_dirty = true
		end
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

	local function run_action(action_id: string, row_id: string?)
		if action_id == "setup_widget" then
			table.insert(effects, { kind = "command", command = "edit_widgets" })
		elseif action_id == "toggle_pin" then
			local changed = pins.toggle_focused(self._persisted.pins, resolution)
			if changed then
				persisted_dirty = true
				refresh_resolution()
			end
		elseif action_id == "move_pinned_up" then
			local _is_pinned, changed = pins.move_focused(self._persisted.pins, resolution, "up")
			if changed then
				persisted_dirty = true
				refresh_resolution()
			end
		elseif action_id == "move_pinned_down" then
			local _is_pinned, changed = pins.move_focused(self._persisted.pins, resolution, "down")
			if changed then
				persisted_dirty = true
				refresh_resolution()
			end
		elseif action_id == "toggle_pinned_collapsed" then
			self._persisted.pinned_collapsed = not self._persisted.pinned_collapsed
			persisted_dirty = true
		elseif action_id == "unpin_all" then
			if pins.unpin_all(self._persisted.pins) > 0 then
				persisted_dirty = true
				refresh_resolution()
			end
		elseif action_id == "toggle_layer2" then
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
			table.insert(effects, {
				kind = "pick",
				request = pins_ui.build_pinned_picker(snapshot, self._persisted, resolution),
			})
		elseif row_id ~= nil then
			local target = pins_ui.resolve_pin_from_row_id(resolution.resolved, row_id)
			if target ~= nil then
				if action_id == "pin_jump" then
					pins_ui.emit_jump_effects(effects, target, resolution.current_session_id)
				elseif action_id == "pin_unpin" then
					local changed = pins.unpin_by_id(self._persisted.pins, target.pin_id)
					if changed then
						persisted_dirty = true
						refresh_resolution()
					end
				elseif action_id == "pin_up" then
					if pins.move_by_id(self._persisted.pins, target.pin_id, "up") then
						persisted_dirty = true
						refresh_resolution()
					end
				elseif action_id == "pin_down" then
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
		if event.id == "move_tab_left" or event.id == "move_tab_right" then
			local dir: "up" | "down" = if event.id == "move_tab_left" then "up" else "down"
			local is_pinned, changed = pins.move_focused(self._persisted.pins, resolution, dir)
			if is_pinned then
				override_handled = true
				if changed then
					persisted_dirty = true
					refresh_resolution()
				end
			end
		end
	elseif event.kind == "pick_result" then
		if event.pick_kind == "manage_pinned" and event.choice_id ~= nil then
			local cid = event.choice_id
			if string.sub(cid, 1, 5) == "jump:" then
				local pin_id = string.sub(cid, 6)
				for _, item in resolution.resolved do
					if item.pin_id == pin_id then
						pins_ui.emit_jump_effects(effects, item, resolution.current_session_id)
						break
					end
				end
			elseif string.sub(cid, 1, 6) == "unpin:" then
				local changed = pins.unpin_by_id(self._persisted.pins, string.sub(cid, 7))
				if changed then
					persisted_dirty = true
					refresh_resolution()
				end
			elseif string.sub(cid, 1, 4) == "act:" then
				run_action(string.sub(cid, 5), nil)
			end
		end
	end

	self._tab_pin_bindings = resolution.tab_bindings

	local next_shape_css = css_shape.generate({
		layer2_enabled = self._persisted.layer2_enabled,
		pinned_collapsed = self._persisted.pinned_collapsed,
		pinned_rows = build_pinned_css_rows(resolution),
	})
	local sidebar_shape_css_changed = next_shape_css ~= self._sidebar_shape_css
	if sidebar_shape_css_changed then
		self._sidebar_shape_css = next_shape_css
	end

	local next_widget, next_fingerprint = build_widget_projection(snapshot, self._persisted, resolution)
	local widget_changed = next_fingerprint ~= self._widget_fingerprint
	if widget_changed then
		self._widget = next_widget
		self._widget_fingerprint = next_fingerprint
	end

	return {
		widget = self._widget,
		widget_changed = widget_changed,
		marks_css = self._marks_css,
		marks_css_changed = false,
		sidebar_shape_css = self._sidebar_shape_css,
		sidebar_shape_css_changed = sidebar_shape_css_changed,
		persisted_dirty = persisted_dirty,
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

function Core.new(raw_persisted: any?): SessionSidebarCore
	local persisted = persistence.load(raw_persisted)
	local instance: InternalCore = setmetatable({
		_persisted = persisted,
		_view = persistence.default_window_view(persisted),
		_widget = initial_widget_view(),
		_widget_fingerprint = "",
		_marks_css = "",
		_sidebar_shape_css = "",
		_tab_pin_bindings = {},
	}, CoreMeta) :: any
	return instance :: SessionSidebarCore
end

return Core
