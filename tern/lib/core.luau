--!strict
-- Pure SessionSidebarCore (zero tern.* or cx.* references).
-- Consumes workspace snapshots + events and emits projected views, CSS sheets,
-- persistence dirty flags, and high-level declarative effects.

local persistence = require("./persistence")
local types = require("./types")

type PersistedStateV1 = types.PersistedStateV1
type WindowViewState = types.WindowViewState
type Snapshot = types.Snapshot
type CoreEvent = types.CoreEvent
type CoreOutputs = types.CoreOutputs
type Effect = types.Effect
type WidgetCardRowView = types.WidgetCardRowView
type WidgetViewProjection = types.WidgetViewProjection
type ArrayTagger = types.ArrayTagger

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

local function build_widget_projection(snapshot: Snapshot, persisted: PersistedStateV1): (WidgetViewProjection, string)
	local tab_count = #snapshot.tabs
	local session_count = #snapshot.sessions
	local pinned_count = #persisted.pins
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

	local card: { WidgetCardRowView } = {
		{
			id = "summary",
			label = "Sessions",
			text = summary_text,
			tone = if waiting_count > 0 then "warn" else "muted",
		},
		{
			id = "footer",
			label = "Widget",
			text = "Place or remove this card in Tern's widget bar",
			actions = {
				{ id = "setup_widget", label = "Setup widget" },
			},
		},
	}

	local view: WidgetViewProjection = {
		text = text,
		icon = "sidebar",
		tone = tone,
		title = "Session Sidebar: " .. summary_text,
		card = card,
	}

	local fingerprint = table.concat({
		text,
		tone,
		summary_text,
		tostring(persisted.layer2_enabled),
		tostring(persisted.pinned_collapsed),
	}, "\0")

	return view, fingerprint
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
			table.insert(effects, {
				kind = "command",
				command = "edit_widgets",
			})
		end
	elseif event.kind == "widget_action" then
		if event.act == "setup_widget" then
			table.insert(effects, {
				kind = "command",
				command = "edit_widgets",
			})
		end
	end

	local next_widget, next_fingerprint = build_widget_projection(snapshot, self._persisted)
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
		sidebar_shape_css_changed = false,
		persisted_dirty = persisted_dirty,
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
	}, CoreMeta) :: any
	return instance :: SessionSidebarCore
end

return Core
