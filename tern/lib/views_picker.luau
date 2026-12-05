--!strict
-- Pure Layer 1 Group view (F14) and shared view-picker helpers (host-pill visibility,
-- 2-line tab detail formatting, bottom Offline hosts grouping, and cross-session open handling).
-- Zero tern.* or cx.* calls.

local filters = require("./filters")
local pins = require("./pins")
local pins_ui = require("./pins_ui")
local status_model = require("./status_model")
local status_ui = require("./status_ui")
local types = require("./types")

type StatusKey = types.StatusKey
type WindowViewState = types.WindowViewState
type Snapshot = types.Snapshot
type HostSnapshot = types.HostSnapshot
type Effect = types.Effect
type DerivedTabStatus = types.DerivedTabStatus
type StatusSummary = types.StatusSummary
type PickChoiceProjection = types.PickChoiceProjection
type PickRequestProjection = types.PickRequestProjection
type PinResolution = pins.PinResolution
type ResolvedPin = pins.ResolvedPin
type FilterEvaluation = filters.FilterEvaluation
type FilteredTab = filters.FilteredTab
type FilteredPin = filters.FilteredPin

local M = {}

function M.normalize_inline(text: string): string
	local cleaned = string.gsub(text, "[\r\n\t]+", " ")
	cleaned = string.gsub(cleaned, "%s+", " ")
	cleaned = string.gsub(cleaned, "^%s+", "")
	cleaned = string.gsub(cleaned, "%s+$", "")
	return cleaned
end

function M.clamp_text(text: string, max_len: number): string
	if #text <= max_len then
		return text
	end
	if max_len <= 3 then
		return string.sub(text, 1, max_len)
	end
	return string.sub(text, 1, max_len - 3) .. "..."
end

function M.status_icon(st: StatusKey): string
	if st == "needs" then
		return "warn"
	elseif st == "failed" then
		return "x-circle"
	elseif st == "done" then
		return "check"
	elseif st == "working" then
		return "eye"
	elseif st == "idle" then
		return "sidebar"
	end
	return "terminal"
end

function M.visible_online_host_count(snapshot: Snapshot, view: WindowViewState): number
	local seen: { [string]: boolean } = {}
	local count = 0
	for _, h in snapshot.hosts do
		if h.state == "connected" and filters.host_matches(view, h.name, true) and not seen[h.name] then
			seen[h.name] = true
			count += 1
		end
	end
	return count
end

function M.matching_pins(eval: FilterEvaluation): { FilteredPin }
	local out: { FilteredPin } = {}
	for _, fp in eval.visible_pinned do
		if not fp.exempt then
			table.insert(out, fp)
		end
	end
	return out
end

function M.format_tab_detail(
	derived: DerivedTabStatus,
	now_ms: number,
	include_location: boolean,
	show_host: boolean,
	include_status: boolean
): string?
	local parts: { string } = {}
	if include_status then
		local st_label = filters.STATUS_FILTER_LABEL[derived.status] or status_model.STATUS_LABEL[derived.status] or derived.status
		table.insert(parts, st_label)
	end
	if derived.detail ~= nil and derived.detail ~= "" then
		local clean = M.clamp_text(M.normalize_inline(derived.detail), 90)
		if clean ~= "" then
			table.insert(parts, clean)
		end
	end
	if include_location then
		local loc = if show_host then derived.host_name .. "/" .. derived.session_name else derived.session_name
		table.insert(parts, loc)
	end
	local age = status_model.format_age(derived.state_changed_epoch_ms, now_ms)
	if age ~= nil then
		table.insert(parts, age)
	end
	if #parts == 0 then
		return nil
	end
	return table.concat(parts, " · ")
end

function M.make_pin_pick_item(
	pin: ResolvedPin,
	summary: StatusSummary,
	now_ms: number,
	show_host: boolean,
	group_name: string
): PickChoiceProjection
	local detail: string?
	local item_id: string
	if pin.tab ~= nil and not pin.is_offline then
		item_id = "open_tab:" .. status_model.format_id(pin.tab.id)
		local derived = summary.by_tab_id[pin.tab.id]
		if derived ~= nil then
			detail = M.format_tab_detail(derived, now_ms, true, show_host, true)
		else
			detail = pins_ui.format_pin_context(pin, show_host)
		end
	else
		item_id = "open_pin:" .. pin.pin_id
		detail = pins_ui.format_pin_context(pin, true)
	end
	return {
		id = item_id,
		label = pin.display_label,
		detail = detail,
		group = group_name,
		icon = if pin.is_offline then "slash-circle" else "pin",
		current = pin.is_focused,
	}
end

function M.append_offline_hosts_section(
	items: { PickChoiceProjection },
	snapshot: Snapshot,
	view: WindowViewState,
	eval: FilterEvaluation
)
	local include_empty_offline = (not eval.status_filter_active) or filters.status_matches(view, { other = true })
	local hosts_by_name: { [string]: HostSnapshot } = {}
	for _, h in snapshot.hosts do
		hosts_by_name[h.name] = h
	end
	local covered_hosts: { [string]: boolean } = {}

	for _, sp in eval.sessions do
		if not sp.host_excluded and not sp.host_online then
			covered_hosts[sp.host_name] = true
			local host = hosts_by_name[sp.host_name]
			local host_state = if host ~= nil then tostring(host.state) else "offline"
			local matching_tabs: { FilteredTab } = {}
			for _, ft in sp.visible_ordinary_tabs do
				if not ft.exempt then
					table.insert(matching_tabs, ft)
				end
			end
			if #matching_tabs > 0 then
				for _, ft in matching_tabs do
					table.insert(items, {
						id = "offline_host:" .. sp.host_name,
						label = ft.derived.display_name,
						detail = string.format("%s [%s] · offline (%s)", sp.session.name, sp.host_name, host_state),
						group = "Offline hosts",
						icon = "slash-circle",
					})
				end
			elseif include_empty_offline then
				table.insert(items, {
					id = "offline_host:" .. sp.host_name,
					label = sp.session.name .. " [" .. sp.host_name .. "]",
					detail = string.format("offline (%s)", host_state),
					group = "Offline hosts",
					icon = "slash-circle",
				})
			end
		end
	end

	if include_empty_offline then
		for _, h in snapshot.hosts do
			if h.state ~= "connected" and filters.host_matches(view, h.name, false) and not covered_hosts[h.name] then
				covered_hosts[h.name] = true
				table.insert(items, {
					id = "offline_host:" .. h.name,
					label = h.name,
					detail = string.format("offline (%s) · retry from sidebar", tostring(h.state)),
					group = "Offline hosts",
					icon = "slash-circle",
				})
			end
		end
	end
end

function M.build_group_view(
	snapshot: Snapshot,
	view: WindowViewState,
	summary: StatusSummary,
	resolution: PinResolution,
	eval: FilterEvaluation
): PickRequestProjection
	local items: { PickChoiceProjection } = {}
	local show_host_pill = M.visible_online_host_count(snapshot, view) > 1

	local pins_to_show = M.matching_pins(eval)
	if #pins_to_show > 0 then
		local pin_group = string.format("Pinned (%d)", #pins_to_show)
		for _, fp in pins_to_show do
			table.insert(items, M.make_pin_pick_item(fp.pin, summary, snapshot.now_ms, show_host_pill, pin_group))
		end
	end

	for _, sp in eval.sessions do
		if not sp.host_excluded and sp.host_online then
			local ordinary: { FilteredTab } = {}
			for _, ft in sp.visible_ordinary_tabs do
				if not ft.exempt then
					table.insert(ordinary, ft)
				end
			end

			local pinned_in_group = 0
			for _, tab in sp.all_tabs do
				if resolution.pin_index_by_tab[tab.id] ~= nil then
					pinned_in_group += 1
				end
			end
			local unpinned_total = #sp.all_tabs - pinned_in_group

			local header = if show_host_pill
				then string.format("%s [%s] (%d)", sp.session.name, sp.host_name, #ordinary)
				else string.format("%s (%d)", sp.session.name, #ordinary)

			if #ordinary > 0 then
				for _, ft in ordinary do
					table.insert(items, {
						id = "open_tab:" .. status_model.format_id(ft.tab.id),
						label = ft.derived.display_name,
						detail = M.format_tab_detail(ft.derived, snapshot.now_ms, false, false, true),
						group = header,
						icon = M.status_icon(ft.derived.status),
						current = ft.derived.is_focused,
					})
				end
			elseif #sp.all_tabs > 0 and unpinned_total == 0 then
				table.insert(items, {
					id = "cue:all_pinned:" .. status_model.format_id(sp.session.id),
					label = "All tabs pinned",
					detail = string.format("%d pinned in Pinned above", pinned_in_group),
					group = header,
					icon = "pin",
				})
			elseif #sp.all_tabs > 0 then
				table.insert(items, {
					id = "cue:no_matching:" .. status_model.format_id(sp.session.id),
					label = "No matching tabs",
					detail = string.format("%d hidden by active filter", unpinned_total),
					group = header,
					icon = "eye-off",
				})
			else
				table.insert(items, {
					id = "cue:empty:" .. status_model.format_id(sp.session.id),
					label = "No matching tabs",
					detail = "Empty group · 0 tabs",
					group = header,
					icon = "sidebar",
				})
			end
		end
	end

	M.append_offline_hosts_section(items, snapshot, view, eval)

	if #items == 0 then
		table.insert(items, {
			id = "noop:empty",
			label = "No sessions to show",
			detail = if eval.has_active_filters
				then "Adjust active Host or Status filters, or run Reset to defaults"
				else "No open sessions",
			group = "Group view",
			icon = "layers",
		})
	end

	return {
		kind = "group_view",
		placeholder = "Group view — jump to a tab…",
		icon = "layers",
		action = "open",
		items = items,
	}
end

function M.handle_open_choice(
	choice_id: string,
	snapshot: Snapshot,
	summary: StatusSummary,
	resolution: PinResolution,
	effects: { Effect }
): boolean
	local tab_digits = string.match(choice_id, "^open_tab:(%d+)$")
	if tab_digits ~= nil then
		local tab_id = tonumber(tab_digits)
		local target = if tab_id ~= nil then summary.by_tab_id[tab_id] else nil
		if target ~= nil then
			status_ui.emit_tab_jump(effects, snapshot, target, nil)
			return true
		end
		return false
	end

	if string.sub(choice_id, 1, 9) == "open_pin:" then
		local pin_id = string.sub(choice_id, 10)
		for _, item in resolution.resolved do
			if item.pin_id == pin_id then
				pins_ui.emit_jump_effects(effects, item, resolution.current_session_id)
				return true
			end
		end
		return false
	end

	if string.sub(choice_id, 1, 13) == "offline_host:" then
		local host_name = string.sub(choice_id, 14)
		table.insert(effects, {
			kind = "toast",
			level = "info",
			text = string.format('Host "%s" is offline', host_name),
			sub = "Use the sidebar retry button to reconnect.",
		})
		return true
	end

	if string.sub(choice_id, 1, 4) == "cue:" or string.sub(choice_id, 1, 5) == "noop:" then
		return true
	end

	return false
end

return M
