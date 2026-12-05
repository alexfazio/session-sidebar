--!strict
-- Pure domain and boundary types for Session Sidebar (zero tern.* or cx.* references).

export type GroupBy = "host" | "group" | "status"
export type SortBy = "manual" | "state_age" | "name"
export type HostsMode = "all" | "online" | "custom"
export type StatusKey = "needs" | "failed" | "done" | "working" | "idle" | "other"
export type UnseenStatus = "done" | "failed"

export type HostState = "connecting" | "connected" | "stalled" | "verify" | "reconnecting" | "failed"
export type AgentState = "idle" | "working" | "waiting_input" | "exited"
export type AgentFinishedResult = "done" | "failed" | "exited" | "closed"
export type ToastLevel = "success" | "info" | "error"

-- Cross-restart tab identity (never stores window-local packed slot numbers).
export type CompositeTabKey = {
	host_name: string,
	session_name: string,
	tab_name: string?,
	fallback_title: string,
	fallback_cwd: string,
	fallback_program: string,
}

export type PinEntry = {
	id: string,
	key: CompositeTabKey,
}

export type ViewDefaults = {
	group_by: GroupBy,
	sort_by: SortBy,
	hosts_mode: HostsMode,
	selected_hosts: { string },
	statuses: { StatusKey },
}

-- Versioned persisted state contract stored in tern.kv (schema v1).
export type PersistedStateV1 = {
	schema: number,
	pins: { PinEntry },
	pinned_collapsed: boolean,
	layer2_enabled: boolean,
	onboarding_shown: boolean,
	defaults: ViewDefaults,
	unseen_status: { [string]: UnseenStatus },
	state_changed_epoch_ms: { [string]: number },
}

-- Per-window in-memory view state (search_query is never persisted).
export type WindowViewState = {
	group_by: GroupBy,
	prior_non_status_group_by: "host" | "group",
	sort_by: SortBy,
	hosts_mode: HostsMode,
	selected_hosts: { string },
	statuses: { StatusKey },
	search_query: string,
}

-- Workspace snapshot types mirroring Tern 0.9.42+ WindowCx reads.
export type HostSnapshot = {
	id: number,
	name: string,
	kind: "local" | "remote",
	state: HostState,
	current: boolean,
	sessions: { number },
	panes: { number },
}

export type SessionSnapshot = {
	id: number,
	name: string,
	host: number,
	current: boolean,
	locked: boolean,
	tabs: number,
}

export type TabSnapshot = {
	id: number,
	session: number,
	position: number,
	pane: number,
	name: string?,
	cwd: string?,
	program: string,
	title: string,
	panes: number,
	busy: boolean,
}

export type PaneSnapshot = {
	pane: number,
	tab: number?,
	title: string,
	cwd: string?,
	program: string?,
	busy: boolean?,
	kind: string?,
	focused: boolean?,
	floating: boolean?,
	parked: boolean?,
	alert: boolean?,
	exited: number?,
	error: string?,
}

export type AgentSnapshot = {
	pane: number,
	command: string?,
	model: string?,
	cwd: string,
	state: AgentState,
	last_message: string?,
	delivery_error: string?,
}

export type Snapshot = {
	now_ms: number,
	hosts: { HostSnapshot },
	sessions: { SessionSnapshot },
	tabs: { TabSnapshot },
	panes: { PaneSnapshot },
	agents: { AgentSnapshot },
	focused_pane: number?,
}

-- Tagged core events dispatched from the thin Tern adapter.
export type CoreEvent =
	{ kind: "window_start" }
	| { kind: "reconcile" }
	| { kind: "focus", pane: number, tab: number }
	| { kind: "tab_created", tab: number }
	| { kind: "tab_closed", tab: number }
	| { kind: "pane_created", pane: number }
	| { kind: "pane_closed", pane: number }
	| { kind: "title", pane: number, title: string }
	| { kind: "cwd", pane: number, path: string }
	| { kind: "agent_state", pane: number, old: AgentState?, new: AgentState }
	| { kind: "agent_finished", pane: number, result: AgentFinishedResult }
	| { kind: "session_ended", session: number, name: string, shown: boolean }
	| { kind: "widget_action", widget: string?, row: string, act: string }
	| { kind: "command", id: string }
	| { kind: "override", id: string }
	| { kind: "pick_result", pick_kind: string, choice_id: string? }

-- Derived tab/workspace status projection shared across pure modules.
export type DerivedTabStatus = {
	tab_id: number,
	session_id: number,
	session_name: string,
	host_id: number,
	host_name: string,
	host_online: boolean,
	storage_key: string,
	composite_key: CompositeTabKey,
	display_name: string,
	primary_pane_id: number,
	target_pane_id: number,
	status: StatusKey,
	matching_statuses: { [StatusKey]: boolean },
	pane_statuses: { [number]: StatusKey },
	unseen_done_panes: { number },
	has_unseen: boolean,
	unseen_kind: UnseenStatus?,
	has_dismissible_alert: boolean,
	state_changed_epoch_ms: number?,
	detail: string?,
	is_focused: boolean,
}

export type StatusCounts = {
	needs: number,
	failed: number,
	done: number,
	working: number,
	idle: number,
	other: number,
	total_tabs: number,
}

export type StatusSummary = {
	tabs: { DerivedTabStatus },
	by_tab_id: { [number]: DerivedTabStatus },
	counts: StatusCounts,
	waiting_queue: { DerivedTabStatus },
	markable_tabs: { DerivedTabStatus },
	unseen_done_panes: { number },
}

-- Projected widget view matching Tern's WidgetView / WidgetCardRow limits.
export type WidgetCardButtonView = {
	id: string,
	label: string,
}

export type WidgetCardRowView = {
	id: string?,
	label: string?,
	text: string,
	href: string?,
	tone: string?,
	actions: { WidgetCardButtonView }?,
}

export type WidgetViewProjection = {
	text: string,
	icon: string?,
	tone: string?,
	title: string?,
	command: string?,
	card: { WidgetCardRowView }?,
}

-- Projected cx:pick item and request (executed asynchronously by the thin Tern adapter).
export type PickChoiceProjection = {
	id: string,
	label: string,
	detail: string?,
	group: string?,
	icon: string?,
	current: boolean?,
}

export type PickRequestProjection = {
	kind: string,
	placeholder: string,
	icon: string?,
	action: string?,
	items: { PickChoiceProjection },
}

-- High-level declarative effects executed by the thin Tern adapter.
export type Effect =
	{ kind: "toast", level: ToastLevel, text: string, sub: string? }
	| { kind: "command", command: string }
	| { kind: "switch_session", session_id: number }
	| { kind: "focus_pane", pane_id: number }
	| { kind: "close_pane", pane_id: number }
	| { kind: "move_to_new_tab", pane_id: number, session_id: number }
	| { kind: "pick", request: PickRequestProjection }

export type CoreOutputs = {
	filter_widget: WidgetViewProjection,
	activity_widget: WidgetViewProjection,
	widgets_changed: boolean,
	marks_css: string,
	marks_css_changed: boolean,
	sidebar_shape_css: string,
	sidebar_shape_css_changed: boolean,
	persisted_dirty: boolean,
	action_handled: boolean,
	override_handled: boolean,
	effects: { Effect },
}

-- Injectable array tagger (`tern.json.array` at runtime; test double in Seam 2).
export type ArrayTagger = (t: any) -> any

return {}
