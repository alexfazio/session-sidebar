--!strict
-- Pure #widgetbar projection builder for Session Sidebar's two mockup-matched widgets:
--   1. `session-sidebar/filter` (Filter & View menu card via filter_widget.luau)
--   2. `session-sidebar/activity` (Eye toggle pill + live attention triage & Pinned rows)
-- Strictly enforces Tern's WidgetCardRow limits (<= 32 rows, <= 200 bytes UTF-8, <= 3 actions).
-- Zero tern.* or cx.* calls.

local filter_widget = require("./filter_widget")
local filters = require("./filters")
local pins = require("./pins")
local pins_ui = require("./pins_ui")
local status = require("./status")
local types = require("./types")

type Snapshot = types.Snapshot
type PersistedStateV1 = types.PersistedStateV1
type WindowViewState = types.WindowViewState
type StatusSummary = types.StatusSummary
type DerivedTabStatus = types.DerivedTabStatus
type WidgetCardButtonView = types.WidgetCardButtonView
type WidgetCardRowView = types.WidgetCardRowView
type WidgetViewProjection = types.WidgetViewProjection
type PinResolution = pins.PinResolution
type ResolvedPin = pins.ResolvedPin
type FilterEvaluation = filters.FilterEvaluation

local M = {}

local MAX_CARD_ROWS = 32
local MAX_ROW_TEXT_BYTES = 200
local MAX_ID_BYTES = 64
local MAX_ACTIONS_PER_ROW = 3

local function plural(n: number, singular: string, plural_form: string): string
	if n == 1 then
		return string.format("1 %s", singular)
	end
	return string.format("%d %s", n, plural_form)
end

local function normalize_inline_text(text: string): string
	local cleaned = string.gsub(text, "[\r\n\t]+", " ")
	cleaned = string.gsub(cleaned, "%s+", " ")
	cleaned = string.gsub(cleaned, "^%s+", "")
	cleaned = string.gsub(cleaned, "%s+$", "")
	return cleaned
end

local function clamp_bytes(text: string, max_bytes: number): string
	if #text <= max_bytes then
		return text
	end
	if max_bytes <= 3 then
		return string.sub(text, 1, max_bytes)
	end
	local cutoff = max_bytes - 3
	while cutoff > 0 do
		local b = string.byte(text, cutoff + 1)
		if b ~= nil and b >= 128 and b < 192 then
			cutoff -= 1
		else
			break
		end
	end
	if cutoff <= 0 then
		return "..."
	end
	return string.sub(text, 1, cutoff) .. "..."
end

function M.sanitize_row(row: WidgetCardRowView): WidgetCardRowView
	local safe_id: string? = nil
	if row.id ~= nil and row.id ~= "" then
		safe_id = clamp_bytes(row.id, MAX_ID_BYTES)
	end
	local safe_label: string? = nil
	if row.label ~= nil then
		safe_label = clamp_bytes(normalize_inline_text(row.label), MAX_ROW_TEXT_BYTES)
	end
	local safe_text = clamp_bytes(normalize_inline_text(row.text), MAX_ROW_TEXT_BYTES)
	local safe_actions: { WidgetCardButtonView }? = nil
	if row.actions ~= nil and #row.actions > 0 then
		local btns: { WidgetCardButtonView } = {}
		local limit = math.min(#row.actions, MAX_ACTIONS_PER_ROW)
		for i = 1, limit do
			local btn = row.actions[i]
			if btn.id ~= "" and btn.label ~= "" then
				table.insert(btns, {
					id = clamp_bytes(btn.id, MAX_ID_BYTES),
					label = clamp_bytes(normalize_inline_text(btn.label), MAX_ID_BYTES),
				})
			end
		end
		if #btns > 0 then
			safe_actions = btns
			if safe_id == nil then
				safe_id = "row"
			end
		end
	end
	return {
		id = safe_id,
		label = safe_label,
		text = safe_text,
		href = row.href,
		tone = row.tone,
		actions = safe_actions,
	}
end

local function format_attention_row(tab: DerivedTabStatus, now_ms: number, multi_host: boolean): WidgetCardRowView
	local prefix = if tab.status == "done" then "d:" else "w:"
	local short_label = if tab.status == "needs"
		then "Needs"
		elseif tab.status == "failed" then "Failed"
		else "Done"
	local age = status.format_age(tab.state_changed_epoch_ms, now_ms)

	local text_parts: { string } = { short_label, tab.display_name }
	if multi_host then
		table.insert(text_parts, tab.host_name)
	end
	if age ~= nil then
		table.insert(text_parts, age)
	end

	local tone = if tab.status == "needs"
		then "warn"
		elseif tab.status == "failed" then "error"
		else "ok"

	return M.sanitize_row({
		id = prefix .. status.format_id(tab.tab_id),
		text = table.concat(text_parts, " · "),
		tone = tone,
		actions = {
			{ id = "jump", label = "Jump" },
			{ id = "mark_seen", label = "Mark seen" },
		},
	})
end

local function append_view_fingerprint(parts: { string }, view: WidgetViewProjection)
	table.insert(parts, view.text)
	table.insert(parts, view.icon or "")
	table.insert(parts, view.tone or "")
	table.insert(parts, view.title or "")
	table.insert(parts, view.command or "")
	if view.card ~= nil then
		for _, row in view.card do
			table.insert(parts, row.id or "")
			table.insert(parts, row.label or "")
			table.insert(parts, row.text)
			table.insert(parts, row.tone or "")
			if row.actions ~= nil then
				for _, btn in row.actions do
					table.insert(parts, btn.id .. "=" .. btn.label)
				end
			end
		end
	end
end

local function build_activity_widget(
	snapshot: Snapshot,
	persisted: PersistedStateV1,
	win_view: WindowViewState,
	summary: StatusSummary,
	resolution: PinResolution,
	eval: FilterEvaluation
): WidgetViewProjection
	local counts = summary.counts
	local pinned_count = #resolution.resolved
	local focused_is_pinned = resolution.focused_pin_index ~= nil
	local multi_host = #snapshot.hosts > 1

	local pill_tone: string
	if counts.needs > 0 then
		pill_tone = "warn"
	elseif counts.failed > 0 then
		pill_tone = "error"
	elseif counts.done > 0 then
		pill_tone = "ok"
	elseif win_view.group_by == "status" then
		pill_tone = "accent"
	else
		pill_tone = "muted"
	end

	-- Mirror the mockup's Eye icon + compact waiting/attention badge (quiet icon-only when calm).
	local pill_parts: { string } = {}
	if counts.needs > 0 then
		table.insert(pill_parts, tostring(counts.needs))
	end
	if counts.failed > 0 then
		table.insert(pill_parts, string.format("%d failed", counts.failed))
	end
	if counts.done > 0 then
		table.insert(pill_parts, string.format("%d done", counts.done))
	end
	local pill_text = table.concat(pill_parts, " · ")

	local compact_counts = string.format(
		"%d waiting · %d failed · %d done · %d pinned · %s",
		counts.needs,
		counts.failed,
		counts.done,
		pinned_count,
		plural(counts.total_tabs, "tab", "tabs")
	)

	local card: { WidgetCardRowView } = {
		M.sanitize_row({
			id = "activity-head",
			label = "Activity",
			text = "",
			tone = pill_tone,
			actions = {
				{
					id = "toggle_activity",
					label = if win_view.group_by == "status" then "Exit" else "Open",
				},
				{
					id = "toggle_pin",
					label = if focused_is_pinned then "Unpin" else "Pin tab",
				},
				{ id = "search_sessions", label = "Search" },
			},
		}),
		M.sanitize_row({
			id = "counts",
			text = compact_counts,
			tone = pill_tone,
		}),
	}

	if #summary.waiting_queue > 0 or #summary.markable_tabs > 0 then
		local triage_actions: { WidgetCardButtonView } = {}
		if #summary.waiting_queue > 0 then
			table.insert(triage_actions, { id = "next_waiting", label = "Next" })
			table.insert(triage_actions, { id = "previous_waiting", label = "Prev" })
		end
		if #summary.markable_tabs > 0 then
			table.insert(triage_actions, { id = "mark_seen", label = "Mark seen" })
		end
		table.insert(
			card,
			M.sanitize_row({
				id = "triage",
				label = "Triage",
				text = "",
				tone = pill_tone,
				actions = triage_actions,
			})
		)
	end

	-- Attention rows: oldest-first Waiting / Failed, then oldest-first unseen Done.
	local attention_tabs: { DerivedTabStatus } = {}
	local seen_tab: { [number]: boolean } = {}
	for _, tab in summary.waiting_queue do
		seen_tab[tab.tab_id] = true
		table.insert(attention_tabs, tab)
	end
	for _, tab in summary.markable_tabs do
		if tab.status == "done" and not seen_tab[tab.tab_id] then
			seen_tab[tab.tab_id] = true
			table.insert(attention_tabs, tab)
		end
	end

	local visible_pin_items: { ResolvedPin } = {}
	for _, fp in eval.visible_pinned do
		table.insert(visible_pin_items, fp.pin)
	end
	local trailing_reserve = if persisted.layer2_enabled then 0 else 1
	local pinned_reserve = 0
	if pinned_count > 0 then
		pinned_reserve = if persisted.pinned_collapsed or #visible_pin_items == 0
			then 1
			else math.min(#visible_pin_items + 1, 10)
	end
	local attention_slots = math.max(0, MAX_CARD_ROWS - #card - trailing_reserve - pinned_reserve)
	if #attention_tabs <= attention_slots then
		for _, tab in attention_tabs do
			table.insert(card, format_attention_row(tab, snapshot.now_ms, multi_host))
		end
	elseif attention_slots > 0 then
		local show_count = math.max(0, attention_slots - 1)
		for i = 1, show_count do
			table.insert(card, format_attention_row(attention_tabs[i], snapshot.now_ms, multi_host))
		end
		table.insert(
			card,
			M.sanitize_row({
				id = "overflow",
				label = "More",
				text = string.format("... %d more attention tabs", #attention_tabs - show_count),
				tone = "muted",
				actions = {
					{ id = "toggle_activity", label = "View all…" },
				},
			})
		)
	end

	pins_ui.append_pinned_card_rows(
		card,
		snapshot,
		persisted,
		resolution,
		trailing_reserve,
		visible_pin_items,
		eval.hidden_pinned_count
	)

	if not persisted.layer2_enabled then
		table.insert(
			card,
			M.sanitize_row({
				id = "layer2-status",
				label = "Layer 2",
				text = "CSS shaping off (Layer 1 active)",
				tone = "warn",
			})
		)
	end

	for i, row in card do
		card[i] = M.sanitize_row(row)
	end

	return {
		text = pill_text,
		icon = "eye",
		tone = pill_tone,
		title = "Sidebar Activity · " .. compact_counts,
		command = "plugin.session-sidebar.toggle_activity",
		card = card,
	}
end

function M.build(
	snapshot: Snapshot,
	persisted: PersistedStateV1,
	win_view: WindowViewState,
	summary: StatusSummary,
	resolution: PinResolution,
	eval: FilterEvaluation
): (WidgetViewProjection, WidgetViewProjection, string)
	local filter_view = filter_widget.build(snapshot, persisted, win_view, eval, M.sanitize_row)
	local activity_view = build_activity_widget(snapshot, persisted, win_view, summary, resolution, eval)

	local fp_parts: { string } = {
		tostring(resolution.focused_pin_index ~= nil),
		tostring(persisted.layer2_enabled),
		tostring(persisted.pinned_collapsed),
		win_view.group_by,
		win_view.sort_by,
		win_view.hosts_mode,
		eval.filter_summary or "",
		tostring(eval.hidden_tab_count),
	}
	append_view_fingerprint(fp_parts, filter_view)
	table.insert(fp_parts, "\1")
	append_view_fingerprint(fp_parts, activity_view)

	return filter_view, activity_view, table.concat(fp_parts, "\0")
end

function M.initial_filter(): WidgetViewProjection
	return filter_widget.initial()
end

function M.initial_activity(): WidgetViewProjection
	return {
		text = "",
		icon = "eye",
		tone = "muted",
		title = "Sidebar: Activity",
		command = "plugin.session-sidebar.toggle_activity",
	}
end

return M
