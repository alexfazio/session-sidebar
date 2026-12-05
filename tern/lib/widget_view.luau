--!strict
-- Pure #widgetbar WidgetView projection builder combining Slice 2 live attention counts
-- & Waiting/Failed/Done triage rows with Slice 3 Pinned rows and Layer 2 controls,
-- strictly enforcing Tern's WidgetCardRow limits (<= 32 rows, <= 200 chars, <= 3 actions).
-- Zero tern.* or cx.* calls.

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

local function sanitize_row(row: WidgetCardRowView): WidgetCardRowView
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

	return sanitize_row({
		id = prefix .. status.format_id(tab.tab_id),
		text = table.concat(text_parts, " · "),
		tone = tone,
		actions = {
			{ id = "jump", label = "Jump" },
			{ id = "mark_seen", label = "Mark seen" },
		},
	})
end

local function build_fingerprint(
	view: WidgetViewProjection,
	persisted: PersistedStateV1,
	win_view: WindowViewState,
	eval: FilterEvaluation,
	focused_is_pinned: boolean
): string
	local parts: { string } = {
		view.text,
		view.tone or "",
		view.title or "",
		tostring(focused_is_pinned),
		tostring(persisted.layer2_enabled),
		tostring(persisted.pinned_collapsed),
		win_view.group_by,
		win_view.sort_by,
		win_view.hosts_mode,
		eval.filter_summary or "",
		tostring(eval.hidden_tab_count),
	}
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
	return table.concat(parts, "\0")
end

function M.build(
	snapshot: Snapshot,
	persisted: PersistedStateV1,
	win_view: WindowViewState,
	summary: StatusSummary,
	resolution: PinResolution,
	eval: FilterEvaluation
): (WidgetViewProjection, string)
	local counts = summary.counts
	local pinned_count = #resolution.resolved
	local focused_is_pinned = resolution.focused_pin_index ~= nil
	local multi_host = #snapshot.hosts > 1
	local filtered = eval.has_active_filters

	local pill_tone: string
	if counts.needs > 0 then
		pill_tone = "warn"
	elseif counts.failed > 0 then
		pill_tone = "error"
	elseif counts.done > 0 then
		pill_tone = "ok"
	elseif filtered or pinned_count > 0 then
		pill_tone = "accent"
	else
		pill_tone = "muted"
	end

	local pill_parts: { string } = {}
	if counts.needs > 0 then
		table.insert(pill_parts, string.format("%d waiting", counts.needs))
	end
	if counts.failed > 0 then
		table.insert(pill_parts, string.format("%d failed", counts.failed))
	end
	if counts.done > 0 then
		table.insert(pill_parts, string.format("%d done", counts.done))
	end
	if pinned_count > 0 then
		table.insert(pill_parts, string.format("%d pinned", pinned_count))
	end

	local pill_text: string
	if #pill_parts == 0 then
		pill_text = plural(counts.total_tabs, "tab", "tabs")
	elseif #pill_parts == 1 then
		pill_text = pill_parts[1] .. " · " .. plural(counts.total_tabs, "tab", "tabs")
	else
		pill_text = table.concat(pill_parts, " · ")
	end
	if filtered then
		pill_text = pill_text .. " · Filtered"
	end

	local summary_text = string.format(
		"%d needs you · %d failed · %d done · %d pinned · %s · %s",
		counts.needs,
		counts.failed,
		counts.done,
		pinned_count,
		plural(#snapshot.sessions, "session", "sessions"),
		plural(counts.total_tabs, "tab", "tabs")
	)

	local compact_counts = string.format(
		"%d waiting · %d failed · %d done · %d pinned · %s",
		counts.needs,
		counts.failed,
		counts.done,
		pinned_count,
		plural(counts.total_tabs, "tab", "tabs")
	)

	-- Keep top action buttons on card[1] with minimal text so Tern's narrow .wgc popover never
	-- crushes labels or counts, then display full counts on a dedicated button-free row.
	local card: { WidgetCardRowView } = {
		sanitize_row({
			id = "summary",
			text = "",
			tone = pill_tone,
			actions = {
				{ id = "view_filter_menu", label = "View / Filter…" },
				{ id = "toggle_activity", label = "Activity" },
				{ id = "search_sessions", label = "Search" },
			},
		}),
		sanitize_row({
			id = "counts",
			text = compact_counts,
			tone = pill_tone,
		}),
	}

	local has_custom_sort = win_view.sort_by ~= "manual"
	local has_custom_group = win_view.group_by ~= "host"
	if filtered or has_custom_sort or has_custom_group then
		local desc_parts: { string } = {}
		if filtered then
			table.insert(desc_parts, "Filtered")
		end
		if eval.filter_summary ~= nil then
			local concise = string.gsub(eval.filter_summary, "^Status: ", "")
			table.insert(desc_parts, concise)
		end
		if eval.hidden_tab_count > 0 then
			table.insert(desc_parts, string.format("%d hidden", eval.hidden_tab_count))
		end
		if has_custom_sort then
			table.insert(desc_parts, filters.SORT_LABEL[win_view.sort_by] or win_view.sort_by)
		end
		if has_custom_group then
			table.insert(desc_parts, "Group: " .. (filters.GROUP_LABEL[win_view.group_by] or win_view.group_by))
		end
		table.insert(
			card,
			sanitize_row({
				id = "view-filter-info",
				text = table.concat(desc_parts, " · "),
				tone = if filtered then "accent" else "muted",
			})
		)
		table.insert(
			card,
			sanitize_row({
				id = "view-filter",
				text = "Filter",
				tone = "muted",
				actions = {
					{ id = "status_filter", label = "Status…" },
					{ id = "reset_defaults", label = "Reset" },
				},
			})
		)
	end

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
			sanitize_row({
				id = "triage",
				text = "Triage",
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

	-- Reserve footer rows plus room for visible Pinned rows when both attention and pins are non-empty.
	local visible_pin_items: { ResolvedPin } = {}
	for _, fp in eval.visible_pinned do
		table.insert(visible_pin_items, fp.pin)
	end
	local footer_reserve = if persisted.layer2_enabled then 1 else 2
	local pinned_reserve = 0
	if pinned_count > 0 then
		pinned_reserve = if persisted.pinned_collapsed or #visible_pin_items == 0
			then 1
			else math.min(#visible_pin_items + 1, 10)
	end
	local attention_slots = math.max(0, MAX_CARD_ROWS - #card - footer_reserve - pinned_reserve)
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
			sanitize_row({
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

	-- Append Pinned rows respecting active filters & card capacity (trailing footer rows reserved).
	pins_ui.append_pinned_card_rows(
		card,
		snapshot,
		persisted,
		resolution,
		footer_reserve,
		visible_pin_items,
		eval.hidden_pinned_count
	)

	local footer_actions: { WidgetCardButtonView } = {}
	if pinned_count > 0 then
		table.insert(footer_actions, { id = "unpin_all", label = "Unpin all" })
	else
		table.insert(footer_actions, { id = "toggle_pin", label = "Pin tab" })
	end
	table.insert(footer_actions, {
		id = "toggle_layer2",
		label = if persisted.layer2_enabled then "CSS: On" else "CSS: Off",
	})
	table.insert(footer_actions, { id = "setup_widget", label = "Setup widget" })

	if not persisted.layer2_enabled then
		table.insert(
			card,
			sanitize_row({
				id = "layer2-status",
				label = "Layer 2",
				text = "CSS shaping off (Layer 1 active)",
				tone = "warn",
			})
		)
	end

	table.insert(
		card,
		sanitize_row({
			id = "footer",
			text = "",
			tone = if persisted.layer2_enabled then "muted" else "warn",
			actions = footer_actions,
		})
	)

	for i, row in card do
		card[i] = sanitize_row(row)
	end

	local view_title = "Session Sidebar: " .. summary_text
	if eval.filter_summary ~= nil then
		view_title = view_title .. " · " .. eval.filter_summary
	end

	local view: WidgetViewProjection = {
		text = pill_text,
		icon = "sidebar",
		tone = pill_tone,
		title = view_title,
		card = card,
	}

	return view, build_fingerprint(view, persisted, win_view, eval, focused_is_pinned)
end

function M.initial(): WidgetViewProjection
	return {
		text = "Sessions",
		icon = "sidebar",
		tone = "muted",
		title = "Session Sidebar",
	}
end

return M
