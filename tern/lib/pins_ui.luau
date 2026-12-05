--!strict
-- Pure Layer 1 UI projection helpers for Pinned sessions (#widgetbar rows, cx:pick Pinned manager,
-- and cross-session jump effects). Zero tern.* or cx.* references.

local pins = require("./pins")
local types = require("./types")

type PersistedStateV1 = types.PersistedStateV1
type Snapshot = types.Snapshot
type Effect = types.Effect
type WidgetCardButtonView = types.WidgetCardButtonView
type WidgetCardRowView = types.WidgetCardRowView
type PickChoiceProjection = types.PickChoiceProjection
type PickRequestProjection = types.PickRequestProjection
type PinResolution = pins.PinResolution
type ResolvedPin = pins.ResolvedPin

local M = {}

M.MAX_WIDGET_CARD_ROWS = 32
M.MAX_WIDGET_TEXT_LEN = 200
M.MAX_WIDGET_ID_LEN = 64
local MAX_PIN_CARD_ROWS = 24

function M.clamp_text(text: string, max_len: number): string
	if #text <= max_len then
		return text
	end
	if max_len <= 3 then
		return string.sub(text, 1, max_len)
	end
	return string.sub(text, 1, max_len - 3) .. "..."
end

function M.widget_pin_row_id(entry_id: string, index: number): string
	local direct = "pin:" .. entry_id
	if #direct <= M.MAX_WIDGET_ID_LEN then
		return direct
	end
	return "pin-i:" .. tostring(index)
end

function M.resolve_pin_from_row_id(resolved: { ResolvedPin }, row_id: string): ResolvedPin?
	if string.sub(row_id, 1, 4) == "pin:" then
		local target_id = string.sub(row_id, 5)
		for _, item in resolved do
			if item.pin_id == target_id then
				return item
			end
		end
	elseif string.sub(row_id, 1, 6) == "pin-i:" then
		local idx = tonumber(string.sub(row_id, 7))
		if idx ~= nil and resolved[idx] ~= nil then
			return resolved[idx]
		end
	end
	return nil
end

function M.format_pin_context(item: ResolvedPin, multi_host: boolean): string
	local parts: { string } = {}
	if multi_host then
		table.insert(parts, item.host_name)
	end
	if item.session_name ~= "" then
		table.insert(parts, item.session_name)
	end
	if item.is_offline then
		local reason = if item.offline_state ~= nil then tostring(item.offline_state) else "offline"
		table.insert(parts, "offline (" .. reason .. ")")
	elseif item.tab == nil then
		table.insert(parts, "not open")
	elseif item.is_focused then
		table.insert(parts, "active")
	end
	if #parts == 0 then
		return item.host_name
	end
	return table.concat(parts, " · ")
end

function M.append_pinned_card_rows(
	card: { WidgetCardRowView },
	fp_parts: { string },
	snapshot: Snapshot,
	persisted: PersistedStateV1,
	resolution: PinResolution,
	reserved_trailing_rows: number,
	visible_override: { ResolvedPin }?,
	hidden_pin_count: number?
)
	local total_pinned = #resolution.resolved
	if total_pinned == 0 then
		return
	end

	local display_pins: { ResolvedPin } = if visible_override ~= nil then visible_override else resolution.resolved
	local hidden_pins = hidden_pin_count or 0
	local visible_count = #display_pins
	local multi_host = #snapshot.hosts > 1
	local header_text: string
	if persisted.pinned_collapsed then
		header_text = string.format("Pinned (%d, folded)", total_pinned)
	elseif hidden_pins > 0 and visible_count == 0 then
		header_text = string.format("Pinned (%d hidden)", total_pinned)
	elseif hidden_pins > 0 then
		header_text = string.format("Pinned (%d/%d)", visible_count, total_pinned)
	else
		header_text = string.format("Pinned (%d)", total_pinned)
	end

	table.insert(card, {
		id = "pinned-header",
		text = M.clamp_text(header_text, M.MAX_WIDGET_TEXT_LEN),
		tone = if persisted.pinned_collapsed or visible_count == 0 then "muted" else "accent",
		actions = {
			{
				id = "toggle_pin",
				label = if resolution.focused_pin_index ~= nil then "Unpin tab" else "Pin tab",
			},
			{
				id = "toggle_pinned_collapsed",
				label = if persisted.pinned_collapsed then "Expand" else "Collapse",
			},
			{ id = "manage_pinned", label = "Manage" },
		},
	})

	if persisted.pinned_collapsed or visible_count == 0 then
		return
	end

	-- Reserve space for optional overflow row + trailing footer within Tern's 32-row card cap.
	local available = M.MAX_WIDGET_CARD_ROWS - #card - reserved_trailing_rows - 1
	local max_rows = math.max(0, math.min(MAX_PIN_CARD_ROWS, available))
	local shown = math.min(visible_count, max_rows)

	for i = 1, shown do
		local item = display_pins[i]
		local row_id = M.widget_pin_row_id(item.pin_id, item.index)
		local label_text = M.clamp_text(item.display_label, M.MAX_WIDGET_TEXT_LEN)
		local ctx_text: string
		if item.is_offline or item.tab == nil then
			ctx_text = M.clamp_text(M.format_pin_context(item, multi_host), M.MAX_WIDGET_TEXT_LEN)
		elseif multi_host then
			ctx_text = M.clamp_text(item.host_name, M.MAX_WIDGET_TEXT_LEN)
		else
			ctx_text = ""
		end
		local row_tone: string? = nil
		local row_actions: { WidgetCardButtonView } = {}

		if item.is_offline or item.tab == nil then
			row_tone = "muted"
			table.insert(row_actions, { id = "pin_unpin", label = "Unpin" })
		else
			if item.is_focused then
				row_tone = "accent"
			end
			table.insert(row_actions, { id = "pin_jump", label = "Jump" })
			if item.index > 1 then
				table.insert(row_actions, { id = "pin_up", label = "Up" })
			elseif total_pinned > 1 then
				table.insert(row_actions, { id = "pin_down", label = "Down" })
			end
			table.insert(row_actions, { id = "pin_unpin", label = "Unpin" })
		end

		table.insert(card, {
			id = row_id,
			label = label_text,
			text = ctx_text,
			tone = row_tone,
			actions = row_actions,
		})
		table.insert(
			fp_parts,
			table.concat({ row_id, label_text, ctx_text, row_tone or "", tostring(item.index) }, "\1")
		)
	end

	if visible_count > shown then
		local more_count = visible_count - shown
		table.insert(card, {
			id = "pinned-more",
			label = "Pinned",
			text = string.format("... %d more pinned", more_count),
			tone = "muted",
			actions = {
				{ id = "manage_pinned", label = "View all..." },
			},
		})
		table.insert(fp_parts, "more:" .. tostring(more_count))
	end
end

function M.build_pinned_picker(
	snapshot: Snapshot,
	persisted: PersistedStateV1,
	resolution: PinResolution
): PickRequestProjection
	local multi_host = #snapshot.hosts > 1
	local items: { PickChoiceProjection } = {}

	if #resolution.resolved == 0 then
		table.insert(items, {
			id = "noop:empty",
			label = "No pinned tabs",
			detail = "Use Pin current tab below or ctrl+alt+p to pin a tab",
			group = "Pinned",
			icon = "sidebar",
		})
	else
		for _, item in resolution.resolved do
			table.insert(items, {
				id = "jump:" .. item.pin_id,
				label = item.display_label,
				detail = M.format_pin_context(item, multi_host),
				group = "Pinned",
				icon = if item.is_offline then "slash-circle" else "pin",
				current = item.is_focused,
			})
		end
	end

	if resolution.focused_tab ~= nil then
		local focused_pinned = resolution.focused_pin_index ~= nil
		table.insert(items, {
			id = "act:toggle_pin",
			label = if focused_pinned then "Unpin current tab" else "Pin current tab",
			detail = "ctrl+alt+p",
			group = "Actions",
			icon = "pin",
		})
		if focused_pinned then
			if (resolution.focused_pin_index :: number) > 1 then
				table.insert(items, {
					id = "act:move_pinned_up",
					label = "Move current pinned tab up",
					detail = "ctrl+alt+k",
					group = "Actions",
					icon = "arrow-up",
				})
			end
			if (resolution.focused_pin_index :: number) < #resolution.resolved then
				table.insert(items, {
					id = "act:move_pinned_down",
					label = "Move current pinned tab down",
					detail = "ctrl+alt+j",
					group = "Actions",
					icon = "arrow-down",
				})
			end
		end
	end

	if #resolution.resolved > 0 then
		table.insert(items, {
			id = "act:toggle_pinned_collapsed",
			label = if persisted.pinned_collapsed then "Expand Pinned" else "Collapse Pinned",
			detail = "ctrl+alt+c",
			group = "Actions",
			icon = if persisted.pinned_collapsed then "eye" else "eye-off",
		})
		table.insert(items, {
			id = "act:unpin_all",
			label = string.format("Unpin all (%d)", #resolution.resolved),
			detail = "ctrl+alt+u",
			group = "Actions",
			icon = "x",
		})
	end

	table.insert(items, {
		id = "act:toggle_layer2",
		label = if persisted.layer2_enabled
			then "Disable sidebar CSS shaping (Layer 2)"
			else "Enable sidebar CSS shaping (Layer 2)",
		detail = "ctrl+alt+l",
		group = "Actions",
		icon = "layers",
	})

	for _, item in resolution.resolved do
		table.insert(items, {
			id = "unpin:" .. item.pin_id,
			label = "Unpin: " .. item.display_label,
			detail = M.format_pin_context(item, multi_host),
			group = "Unpin",
			icon = "x",
		})
	end

	return {
		kind = "manage_pinned",
		placeholder = "Jump to or manage pinned tabs...",
		icon = "sidebar",
		action = "select",
		items = items,
	}
end

function M.emit_jump_effects(effects: { Effect }, item: ResolvedPin, current_session_id: number?)
	if item.is_offline or item.pane_id == nil or item.session_id == nil then
		local status_word = if item.offline_state ~= nil then tostring(item.offline_state) else "offline"
		table.insert(effects, {
			kind = "toast",
			level = "info",
			text = string.format('Pinned tab "%s" is unavailable', item.display_label),
			sub = if item.is_offline
				then string.format("Host %s is %s; pin is retained until reconnect.", item.host_name, status_word)
				else "Tab is not currently open in this window.",
		})
		return
	end
	if current_session_id ~= nil and item.session_id ~= current_session_id then
		table.insert(effects, {
			kind = "switch_session",
			session_id = item.session_id,
		})
	end
	table.insert(effects, {
		kind = "focus_pane",
		pane_id = item.pane_id,
	})
end

function M.handle_pick_choice(
	choice_id: string,
	persisted: PersistedStateV1,
	resolution: PinResolution,
	effects: { Effect },
	run_action: (action_id: string, row_id: string?) -> ()
): (boolean, boolean)
	if string.sub(choice_id, 1, 5) == "jump:" then
		local pin_id = string.sub(choice_id, 6)
		for _, item in resolution.resolved do
			if item.pin_id == pin_id then
				M.emit_jump_effects(effects, item, resolution.current_session_id)
				return true, false
			end
		end
		return false, false
	elseif string.sub(choice_id, 1, 6) == "unpin:" then
		return true, pins.unpin_by_id(persisted.pins, string.sub(choice_id, 7))
	elseif string.sub(choice_id, 1, 4) == "act:" then
		run_action(string.sub(choice_id, 5), nil)
		return false, false
	end
	return false, false
end

function M.handle_widget_row_action(
	action_id: string,
	row_id: string,
	persisted: PersistedStateV1,
	resolution: PinResolution,
	effects: { Effect }
): (boolean, boolean)
	local target = M.resolve_pin_from_row_id(resolution.resolved, row_id)
	if target == nil then
		return false, false
	end
	if action_id == "pin_jump" then
		M.emit_jump_effects(effects, target, resolution.current_session_id)
		return true, false
	elseif action_id == "pin_unpin" then
		return true, pins.unpin_by_id(persisted.pins, target.pin_id)
	elseif action_id == "pin_up" then
		return true, pins.move_by_id(persisted.pins, target.pin_id, "up")
	elseif action_id == "pin_down" then
		return true, pins.move_by_id(persisted.pins, target.pin_id, "down")
	end
	return false, false
end

return M
