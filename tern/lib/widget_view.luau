--!strict
-- Pure #widgetbar WidgetView projection builder enforcing Tern's WidgetCardRow limits
-- (<= 32 rows, <= 200 chars label/text, 1..64 char ids/action labels, <= 3 actions/row).
-- Zero tern.* or cx.* calls.

local status = require("./status")
local types = require("./types")

type Snapshot = types.Snapshot
type PersistedStateV1 = types.PersistedStateV1
type StatusSummary = types.StatusSummary
type DerivedTabStatus = types.DerivedTabStatus
type WidgetCardButtonView = types.WidgetCardButtonView
type WidgetCardRowView = types.WidgetCardRowView
type WidgetViewProjection = types.WidgetViewProjection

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

-- UTF-8 safe byte-length clamping so Tern never drops rows over its hard bounds.
local function clamp_bytes(text: string, max_bytes: number): string
	if #text <= max_bytes then
		return text
	end
	if max_bytes <= 3 then
		return string.sub(text, 1, max_bytes)
	end
	local cutoff = max_bytes - 3
	-- Back up past any UTF-8 continuation bytes (10xxxxxx: 128..191) or incomplete leading byte.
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
	local status_label = status.STATUS_LABEL[tab.status] or "Status"
	local age = status.format_age(tab.state_changed_epoch_ms, now_ms)
	local row_label = if age ~= nil then status_label .. " · " .. age else status_label

	local location = if multi_host then tab.host_name .. "/" .. tab.session_name else tab.session_name
	local text_parts: { string } = { tab.display_name, location }
	if tab.detail ~= nil and tab.detail ~= "" then
		local short_detail = clamp_bytes(normalize_inline_text(tab.detail), 80)
		if short_detail ~= "" then
			table.insert(text_parts, short_detail)
		end
	end

	local tone = if tab.status == "needs"
		then "warn"
		elseif tab.status == "failed" then "error"
		else "ok"

	return sanitize_row({
		id = prefix .. status.format_id(tab.tab_id),
		label = row_label,
		text = table.concat(text_parts, " · "),
		tone = tone,
		actions = {
			{ id = "jump", label = "Jump" },
			{ id = "mark_seen", label = "Mark seen" },
		},
	})
end

local function build_fingerprint(view: WidgetViewProjection, persisted: PersistedStateV1): string
	local parts: { string } = {
		view.text,
		view.tone or "",
		view.title or "",
		tostring(persisted.layer2_enabled),
		tostring(persisted.pinned_collapsed),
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

-- Builds a filter-independent live attention widget view and deterministic change fingerprint.
function M.build(snapshot: Snapshot, persisted: PersistedStateV1, summary: StatusSummary): (WidgetViewProjection, string)
	local counts = summary.counts
	local pinned_count = #persisted.pins
	local multi_host = #snapshot.hosts > 1

	local pill_tone: string
	if counts.needs > 0 then
		pill_tone = "warn"
	elseif counts.failed > 0 then
		pill_tone = "error"
	elseif counts.done > 0 then
		pill_tone = "ok"
	elseif pinned_count > 0 then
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

	local summary_text = string.format(
		"%d needs you · %d failed · %d done · %s · %s",
		counts.needs,
		counts.failed,
		counts.done,
		plural(#snapshot.sessions, "session", "sessions"),
		plural(counts.total_tabs, "tab", "tabs")
	)

	local card: { WidgetCardRowView } = {
		sanitize_row({
			id = "summary",
			label = "Attention",
			text = summary_text,
			tone = pill_tone,
		}),
	}

	if #summary.waiting_queue > 0 or #summary.markable_tabs > 0 then
		local triage_actions: { WidgetCardButtonView } = {}
		if #summary.waiting_queue > 0 then
			table.insert(triage_actions, { id = "next_waiting", label = "Next waiting" })
			table.insert(triage_actions, { id = "previous_waiting", label = "Prev waiting" })
		end
		if #summary.markable_tabs > 0 then
			table.insert(triage_actions, { id = "mark_seen", label = "Mark seen" })
		end
		table.insert(
			card,
			sanitize_row({
				id = "triage",
				label = "Triage",
				text = "Jump oldest waiting or mark seen",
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

	-- Reserve 1 row for the footer.
	local available_slots = MAX_CARD_ROWS - #card - 1
	if #attention_tabs <= available_slots then
		for _, tab in attention_tabs do
			table.insert(card, format_attention_row(tab, snapshot.now_ms, multi_host))
		end
	else
		local show_count = math.max(0, available_slots - 1)
		for i = 1, show_count do
			table.insert(card, format_attention_row(attention_tabs[i], snapshot.now_ms, multi_host))
		end
		local omitted = #attention_tabs - show_count
		table.insert(
			card,
			sanitize_row({
				id = "overflow",
				label = "More",
				text = string.format("... %d more attention tabs", omitted),
				tone = "muted",
			})
		)
	end

	table.insert(
		card,
		sanitize_row({
			id = "footer",
			label = "Widget",
			text = "Place or remove this card in Tern's widget bar",
			actions = {
				{ id = "setup_widget", label = "Setup widget" },
			},
		})
	)

	local view: WidgetViewProjection = {
		text = pill_text,
		icon = "sidebar",
		tone = pill_tone,
		title = "Session Sidebar: " .. summary_text,
		card = card,
	}

	return view, build_fingerprint(view, persisted)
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
