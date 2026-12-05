--!strict
-- Thin Tern window-half runtime adapter for Session Sidebar (`id = "session-sidebar"`).
-- Keeps chrome formatters O(1) (<4 ms), reconciliation bounded (<50 ms), never captures `cx`
-- across timers/callbacks, and persists all state through `tern.kv`.

local core = require("./lib/core")
local persistence = require("./lib/persistence")
local types = require("./lib/types")

type Snapshot = types.Snapshot
type HostSnapshot = types.HostSnapshot
type SessionSnapshot = types.SessionSnapshot
type TabSnapshot = types.TabSnapshot
type PaneSnapshot = types.PaneSnapshot
type AgentSnapshot = types.AgentSnapshot
type CoreEvent = types.CoreEvent
type CoreOutputs = types.CoreOutputs
type WidgetViewProjection = types.WidgetViewProjection
type PickRequestProjection = types.PickRequestProjection

local FILTER_WIDGET_ID = "filter"
local ACTIVITY_WIDGET_ID = "activity"
local RECONCILE_INTERVAL_MS = 250

-- Anchor Unix epoch ms to Tern's monotonic clock so state_changed_epoch_ms survives
-- restarts while advancing smoothly with Tern's virtual/monotonic timer clock.
local boot_epoch_ms = os.time() * 1000
local boot_mono_ms = tern.now()

local function now_epoch_ms(): number
	return math.floor(boot_epoch_ms + (tern.now() - boot_mono_ms))
end

local function array_tag(t: any): any
	return tern.json.array(t)
end

local function to_tern_pick_options(req: PickRequestProjection): PickOptions
	local items: { PickItem } = {}
	for _, item in req.items do
		table.insert(items, {
			id = item.id,
			label = item.label,
			detail = item.detail,
			group = item.group,
			icon = item.icon,
			current = item.current,
		})
	end
	return {
		items = items,
		placeholder = req.placeholder,
		icon = req.icon,
		action = req.action,
	}
end

local function to_tern_widget_view(proj: WidgetViewProjection): WidgetView
	local card: { WidgetCardRow }? = nil
	if proj.card ~= nil then
		local rows: { WidgetCardRow } = {}
		for _, row in proj.card do
			local actions: { WidgetCardButton }? = nil
			if row.actions ~= nil then
				local btns: { WidgetCardButton } = {}
				for _, btn in row.actions do
					table.insert(btns, {
						id = btn.id,
						label = btn.label,
					})
				end
				actions = btns
			end
			table.insert(rows, {
				id = row.id,
				label = row.label,
				text = row.text,
				href = row.href,
				tone = row.tone,
				actions = actions,
			})
		end
		card = rows
	end
	return {
		text = proj.text,
		icon = proj.icon,
		tone = proj.tone,
		title = proj.title,
		command = proj.command,
		card = card,
	}
end

local function snapshot_from_cx(cx: WindowCx): Snapshot
	local hosts: { HostSnapshot } = {}
	for _, h in cx.hosts:list() do
		table.insert(hosts, {
			id = h.id,
			name = h.name,
			kind = h.kind,
			state = h.state,
			current = h.current,
			sessions = h.sessions,
			panes = h.panes,
		})
	end

	local sessions: { SessionSnapshot } = {}
	for _, s in cx.sessions:list() do
		table.insert(sessions, {
			id = s.id,
			name = s.name,
			host = s.host,
			current = s.current,
			locked = s.locked,
			tabs = s.tabs,
		})
	end

	local tabs: { TabSnapshot } = {}
	for _, t in cx.session:tabs() do
		table.insert(tabs, {
			id = t.id,
			session = t.session,
			position = t.position,
			pane = t.pane,
			name = t.name,
			cwd = t.cwd,
			program = t.program,
			title = t.title,
			panes = t.panes,
			busy = t.busy,
		})
	end

	local panes: { PaneSnapshot } = {}
	for _, p in cx.session:panes() do
		local pane_kind: string? = p.kind
		table.insert(panes, {
			pane = p.pane,
			tab = p.tab,
			title = p.title,
			cwd = p.cwd,
			program = p.program,
			busy = p.busy,
			kind = pane_kind,
			focused = p.focused,
			floating = p.floating,
			parked = p.parked,
			alert = p.alert,
			exited = p.exited,
			error = p.error,
		})
	end

	local agents: { AgentSnapshot } = {}
	for _, a in cx.agents:list() do
		table.insert(agents, {
			pane = a.pane,
			command = a.command,
			model = a.model,
			cwd = a.cwd,
			state = a.state,
			last_message = a.last_message,
			delivery_error = a.delivery_error,
		})
	end

	return {
		now_ms = now_epoch_ms(),
		hosts = hosts,
		sessions = sessions,
		tabs = tabs,
		panes = panes,
		agents = agents,
		focused_pane = cx.session:focused(),
	}
end

local sidebar_core = core.new(tern.kv.get(persistence.KV_STATE_KEY))
local cached_filter_widget: WidgetView = to_tern_widget_view(sidebar_core:get_filter_widget_view())
local cached_activity_widget: WidgetView = to_tern_widget_view(sidebar_core:get_activity_widget_view())
local reconcile_timer: TimerHandle? = nil
local unloaded = false

local dispatch: (cx: WindowCx, event: CoreEvent) -> CoreOutputs

local function apply_outputs(outputs: CoreOutputs, cx: WindowCx?)
	if outputs.persisted_dirty then
		tern.kv.set(persistence.KV_STATE_KEY, sidebar_core:get_persisted_state(array_tag))
	end

	if outputs.marks_css_changed then
		tern.css("marks", outputs.marks_css)
	end

	if outputs.sidebar_shape_css_changed then
		tern.css("sidebar-shape", outputs.sidebar_shape_css)
	end

	if outputs.widgets_changed then
		cached_filter_widget = to_tern_widget_view(outputs.filter_widget)
		cached_activity_widget = to_tern_widget_view(outputs.activity_widget)
		tern.chrome.refresh()
	end

	if cx ~= nil then
		for _, eff in outputs.effects do
			if eff.kind == "toast" then
				cx:toast(eff.level, eff.text, eff.sub)
			elseif eff.kind == "command" then
				cx:command(eff.command)
			elseif eff.kind == "switch_session" then
				cx.sessions:switch(eff.session_id)
			elseif eff.kind == "focus_pane" then
				cx.layout:focus(eff.pane_id)
			elseif eff.kind == "close_pane" then
				cx.layout:close(eff.pane_id)
			elseif eff.kind == "move_to_new_tab" then
				local _new_tab, move_err = cx.layout:move_to_new_tab(eff.pane_id, eff.session_id)
				if move_err ~= nil and move_err ~= "" then
					cx:toast("error", "Could not move tab to session", move_err)
				end
			elseif eff.kind == "pick" then
				local pick_kind = eff.request.kind
				local opts = to_tern_pick_options(eff.request)
				if #opts.items > 0 then
					cx:pick(opts):next(function(choice: PickItem?, _err: string?, fresh_cx: WindowCx?)
						if unloaded or fresh_cx == nil then
							return
						end
						local choice_id: string? = nil
						if choice ~= nil and type(choice.id) == "string" then
							choice_id = choice.id
						end
						dispatch(fresh_cx, {
							kind = "pick_result",
							pick_kind = pick_kind,
							choice_id = choice_id,
						})
					end)
				end
			end
		end
	end
end

dispatch = function(cx: WindowCx, event: CoreEvent): CoreOutputs
	local outputs = sidebar_core:handle(snapshot_from_cx(cx), event)
	apply_outputs(outputs, cx)
	return outputs
end

local function schedule_reconcile()
	if unloaded then
		return
	end
	if reconcile_timer ~= nil then
		reconcile_timer:cancel()
		reconcile_timer = nil
	end
	reconcile_timer = tern.timer(RECONCILE_INTERVAL_MS, function(fresh_cx: WindowCx?)
		reconcile_timer = nil
		if unloaded then
			return
		end
		if fresh_cx ~= nil then
			dispatch(fresh_cx, { kind = "reconcile" })
		end
		schedule_reconcile()
	end)
end

local WIDGET_STYLES: { WidgetStyle } = { "text" }

-- Two compact mockup-matched chrome widget formatters (O(1), <4 ms):
--   1. `session-sidebar/filter` (Filter & View menu matching the mockup's left filter button)
--   2. `session-sidebar/activity` (Eye toggle + waiting triage & Pinned rows matching the right eye button)
tern.chrome.widget(FILTER_WIDGET_ID, {
	name = "Sidebar: View & Filter",
	description = "Group by, Sort by, Host/Status filters, and session controls.",
	icon = "funnel",
	styles = WIDGET_STYLES,
	render = function(_pane: StatusPaneInfo?): WidgetView?
		return cached_filter_widget
	end,
})

tern.chrome.widget(ACTIVITY_WIDGET_ID, {
	name = "Sidebar: Activity",
	description = "Activity view toggle, live waiting triage, and pinned sessions.",
	icon = "eye",
	styles = WIDGET_STYLES,
	render = function(_pane: StatusPaneInfo?): WidgetView?
		return cached_activity_widget
	end,
})

local function register_command(id: string, title: string, icon: string, default_chord: string?)
	tern.command({
		id = id,
		title = title,
		icon = icon,
		group = "Session Sidebar",
		run = function(cx: WindowCx)
			dispatch(cx, { kind = "command", id = id })
		end,
	})
	if default_chord ~= nil then
		tern.bind(default_chord, "plugin.session-sidebar." .. id)
	end
end

register_command("setup_widget", "Session Sidebar: Setup widget", "sidebar", "ctrl+alt+e")

-- Five-status triage & Mark seen / Dismiss.
register_command("next_waiting", "Session Sidebar: Next waiting session", "arrow-down", "ctrl+alt+n")
register_command("previous_waiting", "Session Sidebar: Previous waiting session", "arrow-up", "ctrl+alt+b")
register_command("mark_seen", "Session Sidebar: Mark seen / Dismiss", "check", "ctrl+alt+m")

-- Pinned sessions, manual ordering, collapse, unpin all, Layer 2 kill-switch, and Layer 1 picker.
register_command("toggle_pin", "Session Sidebar: Pin / Unpin current tab", "pin", "ctrl+alt+p")
register_command("move_pinned_up", "Session Sidebar: Move pinned up", "arrow-up", "ctrl+alt+k")
register_command("move_pinned_down", "Session Sidebar: Move pinned down", "arrow-down", "ctrl+alt+j")
register_command("toggle_pinned_collapsed", "Session Sidebar: Toggle Pinned collapsed", "sidebar", "ctrl+alt+c")
register_command("unpin_all", "Session Sidebar: Unpin all", "x", "ctrl+alt+u")
register_command("toggle_layer2", "Session Sidebar: Toggle sidebar CSS shaping", "layers", "ctrl+alt+l")
register_command("manage_pinned", "Session Sidebar: Manage pinned tabs", "pin", "ctrl+alt+o")

-- Lossless 1-pane Move tab to session and safe Close other tabs in session.
register_command("move_tab_to_session", "Session Sidebar: Move tab to session…", "arrow-right", "ctrl+alt+r")
register_command("close_other_tabs", "Session Sidebar: Close other tabs in session", "x", "ctrl+alt+w")

-- Unified View/Filter menu & Status filter (collision-free default chords).
register_command("view_filter_menu", "Session Sidebar: Open View / Filter menu", "sidebar", "ctrl+alt+v")
register_command("status_filter", "Session Sidebar: Filter by status…", "eye", "ctrl+alt+s")

-- Activity view toggle & 5-field Search sessions.
register_command("toggle_activity", "Session Sidebar: Toggle Activity view", "eye", "ctrl+alt+a")
register_command("search_sessions", "Session Sidebar: Search sessions", "search", "ctrl+alt+q")

-- Minimal documented tern.override set (leaving native `inbox` and `new_tab` untouched).
tern.override("next_tab", function(cx: WindowCx): boolean?
	local outputs = dispatch(cx, { kind = "override", id = "next_tab" })
	return outputs.override_handled
end)

tern.override("previous_tab", function(cx: WindowCx): boolean?
	local outputs = dispatch(cx, { kind = "override", id = "previous_tab" })
	return outputs.override_handled
end)

tern.override("next_tab_across_sessions", function(cx: WindowCx): boolean?
	local outputs = dispatch(cx, { kind = "override", id = "next_tab_across_sessions" })
	return outputs.override_handled
end)

tern.override("previous_tab_across_sessions", function(cx: WindowCx): boolean?
	local outputs = dispatch(cx, { kind = "override", id = "previous_tab_across_sessions" })
	return outputs.override_handled
end)

tern.override("move_tab_left", function(cx: WindowCx): boolean?
	local outputs = dispatch(cx, { kind = "override", id = "move_tab_left" })
	return outputs.override_handled
end)

tern.override("move_tab_right", function(cx: WindowCx): boolean?
	local outputs = dispatch(cx, { kind = "override", id = "move_tab_right" })
	return outputs.override_handled
end)

tern.on("window_start", function(cx: WindowCx)
	dispatch(cx, { kind = "window_start" })
	schedule_reconcile()
end)

tern.on("widget_action", function(ev: WidgetActionEvent, cx: WindowCx): boolean?
	if ev.widget ~= FILTER_WIDGET_ID and ev.widget ~= ACTIVITY_WIDGET_ID then
		return false
	end
	dispatch(cx, {
		kind = "widget_action",
		widget = ev.widget,
		row = ev.row,
		act = ev.act,
	})
	return true
end)

tern.on("focus", function(ev: FocusEvent, cx: WindowCx)
	dispatch(cx, { kind = "focus", pane = ev.pane, tab = ev.tab })
end)

tern.on("tab_created", function(ev: TabEvent, cx: WindowCx)
	dispatch(cx, { kind = "tab_created", tab = ev.tab })
end)

tern.on("tab_closed", function(ev: TabEvent, cx: WindowCx)
	dispatch(cx, { kind = "tab_closed", tab = ev.tab })
end)

tern.on("pane_created", function(ev: PaneEvent, cx: WindowCx)
	dispatch(cx, { kind = "pane_created", pane = ev.pane })
end)

tern.on("pane_closed", function(ev: PaneEvent, cx: WindowCx)
	dispatch(cx, { kind = "pane_closed", pane = ev.pane })
end)

tern.on("title", function(ev: TitleEvent, cx: WindowCx)
	dispatch(cx, { kind = "title", pane = ev.pane, title = ev.title })
end)

tern.on("cwd", function(ev: CwdEvent, cx: WindowCx)
	dispatch(cx, { kind = "cwd", pane = ev.pane, path = ev.path })
end)

tern.on("agent_state", function(ev: AgentStateEvent, cx: WindowCx)
	dispatch(cx, { kind = "agent_state", pane = ev.pane, old = ev.old, new = ev.new })
end)

tern.on("agent_finished", function(ev: AgentFinishedEvent, cx: WindowCx)
	dispatch(cx, { kind = "agent_finished", pane = ev.pane, result = ev.result })
end)

tern.on("session_ended", function(ev: SessionEndedEvent, cx: WindowCx)
	dispatch(cx, { kind = "session_ended", session = ev.session, name = ev.name, shown = ev.shown })
end)

tern.on("unload", function(_cx: WindowCx?)
	unloaded = true
	if reconcile_timer ~= nil then
		reconcile_timer:cancel()
		reconcile_timer = nil
	end
end)

-- Arm the bounded 250 ms reconciliation loop on load so live `tern plugin reload`
-- into an already-open window reconciles immediately without waiting for `window_start`.
schedule_reconcile()
