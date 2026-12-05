--!strict
-- Pure Layer 1 5-field Search sessions cx:pick builder and matcher (F6, F30-F33, S14, S18).
-- Matches tab name, session/group name, host name, program/agent name, and all pane names/titles
-- case-insensitively across folded sessions without mutating Tern's saved fold state.
-- Zero tern.* or cx.* calls.

local filters = require("./filters")
local pins = require("./pins")
local pins_ui = require("./pins_ui")
local status_model = require("./status_model")
local types = require("./types")
local views_picker = require("./views_picker")

type WindowViewState = types.WindowViewState
type Snapshot = types.Snapshot
type TabSnapshot = types.TabSnapshot
type PaneSnapshot = types.PaneSnapshot
type StatusSummary = types.StatusSummary
type DerivedTabStatus = types.DerivedTabStatus
type PickChoiceProjection = types.PickChoiceProjection
type PickRequestProjection = types.PickRequestProjection
type PinResolution = pins.PinResolution
type ResolvedPin = pins.ResolvedPin
type FilterEvaluation = filters.FilterEvaluation
type SnapshotIndex = status_model.SnapshotIndex

export type SearchMatch = {
	tab_id: number?,
	session_id: number?,
	target_pane_id: number?,
	is_pinned: boolean,
	is_offline: boolean,
	item: PickChoiceProjection,
}

export type SearchFilterResult = {
	query: string,
	matches: { SearchMatch },
	items: { PickChoiceProjection },
	empty_state: ("No sessions match" | "No sessions to show")?,
}

type SearchCandidate = {
	tab_id: number?,
	session_id: number?,
	default_pane_id: number?,
	is_pinned: boolean,
	is_offline: boolean,
	tab_terms: { string },
	session_term: string,
	host_term: string,
	program_terms: { string },
	pane_entries: { { pane_id: number, terms: { string } } },
	item: PickChoiceProjection,
}

local M = {}

local function trim(text: string): string
	local s = string.gsub(text, "^%s+", "")
	s = string.gsub(s, "%s+$", "")
	return s
end

local function append_unique(list: { string }, seen: { [string]: boolean }, raw: string?)
	if raw == nil then
		return
	end
	local clean = views_picker.normalize_inline(raw)
	if clean == "" then
		return
	end
	local key = string.lower(clean)
	if not seen[key] then
		seen[key] = true
		table.insert(list, clean)
	end
end

local function build_live_candidate(
	index: SnapshotIndex,
	tab: TabSnapshot,
	derived: DerivedTabStatus,
	now_ms: number,
	is_pinned: boolean,
	is_offline: boolean,
	pin_item: ResolvedPin?,
	group_name: string,
	show_host: boolean
): SearchCandidate
	local tab_panes = status_model.tab_panes_or_fallback(index, tab, nil)
	local tab_terms: { string } = {}
	local tab_seen: { [string]: boolean } = {}
	append_unique(tab_terms, tab_seen, derived.display_name)
	append_unique(tab_terms, tab_seen, tab.name)
	append_unique(tab_terms, tab_seen, tab.title)

	local program_terms: { string } = {}
	local program_seen: { [string]: boolean } = {}
	append_unique(program_terms, program_seen, tab.program)

	local pane_titles: { string } = {}
	local pane_title_seen: { [string]: boolean } = {}
	local pane_entries: { { pane_id: number, terms: { string } } } = {}

	for _, p: PaneSnapshot in tab_panes do
		local p_terms: { string } = {}
		local p_seen: { [string]: boolean } = {}
		append_unique(program_terms, program_seen, p.program)
		append_unique(pane_titles, pane_title_seen, p.title)
		append_unique(p_terms, p_seen, p.title)
		append_unique(p_terms, p_seen, p.program)

		local agent = index.agent_by_pane[p.pane]
		if agent ~= nil then
			append_unique(program_terms, program_seen, agent.command)
			append_unique(program_terms, program_seen, agent.model)
			append_unique(p_terms, p_seen, agent.command)
			append_unique(p_terms, p_seen, agent.model)
		end
		table.insert(pane_entries, { pane_id = p.pane, terms = p_terms })
	end
	append_unique(pane_titles, pane_title_seen, tab.title)

	-- Compose PickItem.label embedding all 5 fields cleanly (deduplicated) so live Tern
	-- cx:pick filtering matches tab name, session, host, program/agent, or any pane title.
	local label_parts: { string } = {}
	local shown_in_label: { [string]: boolean } = {}
	local function add_label_token(tok: string)
		local lower = string.lower(tok)
		if tok ~= "" and not shown_in_label[lower] then
			shown_in_label[lower] = true
			table.insert(label_parts, tok)
		end
	end

	add_label_token(derived.display_name)
	add_label_token(derived.session_name)
	if show_host then
		add_label_token(derived.host_name)
	end

	local extra_programs: { string } = {}
	for _, tok in program_terms do
		local lower = string.lower(tok)
		if not shown_in_label[lower] then
			shown_in_label[lower] = true
			table.insert(extra_programs, tok)
		end
	end
	if #extra_programs > 0 then
		table.insert(label_parts, table.concat(extra_programs, ", "))
	end

	local extra_panes: { string } = {}
	for _, tok in pane_titles do
		local lower = string.lower(tok)
		if not shown_in_label[lower] then
			shown_in_label[lower] = true
			table.insert(extra_panes, tok)
		end
	end
	if #extra_panes > 0 then
		table.insert(label_parts, table.concat(extra_panes, ", "))
	end

	local item_id: string
	local detail: string?
	local icon: string
	if is_offline then
		if is_pinned and pin_item ~= nil then
			item_id = "open_pin:" .. pin_item.pin_id
			detail = pins_ui.format_pin_context(pin_item, true)
		else
			item_id = "offline_host:" .. derived.host_name
			detail = string.format("%s [%s] · offline", derived.session_name, derived.host_name)
		end
		icon = "slash-circle"
	else
		item_id = "open_tab:" .. status_model.format_id(tab.id)
		local base_detail = views_picker.format_tab_detail(derived, now_ms, false, false, true)
		if is_pinned then
			detail = if base_detail ~= nil then "Pinned · " .. base_detail else "Pinned"
		else
			detail = base_detail
		end
		icon = if is_pinned then "pin" else views_picker.status_icon(derived.status)
	end

	return {
		tab_id = tab.id,
		session_id = derived.session_id,
		default_pane_id = derived.target_pane_id,
		is_pinned = is_pinned,
		is_offline = is_offline,
		tab_terms = tab_terms,
		session_term = derived.session_name,
		host_term = derived.host_name,
		program_terms = program_terms,
		pane_entries = pane_entries,
		item = {
			id = item_id,
			label = table.concat(label_parts, " · "),
			detail = detail,
			group = group_name,
			icon = icon,
			current = derived.is_focused,
		},
	}
end

local function build_offline_pin_candidate(pin: ResolvedPin): SearchCandidate
	local key = pin.entry.key
	local tab_terms: { string } = {}
	local tab_seen: { [string]: boolean } = {}
	append_unique(tab_terms, tab_seen, pin.display_label)
	append_unique(tab_terms, tab_seen, key.tab_name)
	append_unique(tab_terms, tab_seen, key.fallback_title)

	local program_terms: { string } = {}
	local program_seen: { [string]: boolean } = {}
	append_unique(program_terms, program_seen, key.fallback_program)

	local label_parts: { string } = { pin.display_label }
	if pin.session_name ~= "" then
		table.insert(label_parts, pin.session_name)
	end
	if pin.host_name ~= "" then
		table.insert(label_parts, pin.host_name)
	end
	if key.fallback_program ~= "" and string.lower(key.fallback_program) ~= string.lower(pin.display_label) then
		table.insert(label_parts, key.fallback_program)
	end

	return {
		tab_id = nil,
		session_id = nil,
		default_pane_id = nil,
		is_pinned = true,
		is_offline = true,
		tab_terms = tab_terms,
		session_term = pin.session_name,
		host_term = pin.host_name,
		program_terms = program_terms,
		pane_entries = {},
		item = {
			id = "open_pin:" .. pin.pin_id,
			label = table.concat(label_parts, " · "),
			detail = pins_ui.format_pin_context(pin, true),
			group = "Pinned",
			icon = "slash-circle",
			current = false,
		},
	}
end

local function collect_candidates(
	snapshot: Snapshot,
	summary: StatusSummary,
	eval: FilterEvaluation
): { SearchCandidate }
	local index = status_model.index_snapshot(snapshot)
	local show_host = #snapshot.hosts > 1
	local candidates: { SearchCandidate } = {}

	-- 1. Matching Pinned rows first (one row only, obeying active Host/Status filters).
	for _, fp in views_picker.matching_pins(eval) do
		local pin = fp.pin
		if pin.tab ~= nil then
			local derived = summary.by_tab_id[pin.tab.id]
			if derived ~= nil then
				table.insert(
					candidates,
					build_live_candidate(index, pin.tab, derived, snapshot.now_ms, true, pin.is_offline, pin, "Pinned", show_host)
				)
			else
				table.insert(candidates, build_offline_pin_candidate(pin))
			end
		else
			table.insert(candidates, build_offline_pin_candidate(pin))
		end
	end

	-- 2. Matching ordinary online tabs (obeying active Host/Status/Sort filters).
	for _, sp in eval.sessions do
		if not sp.host_excluded and sp.host_online then
			for _, ft in sp.visible_ordinary_tabs do
				if not ft.exempt then
					table.insert(
						candidates,
						build_live_candidate(index, ft.tab, ft.derived, snapshot.now_ms, false, false, nil, "Sessions", show_host)
					)
				end
			end
		end
	end

	-- 3. Matching ordinary offline tabs grouped cleanly at the bottom.
	for _, sp in eval.sessions do
		if not sp.host_excluded and not sp.host_online then
			for _, ft in sp.visible_ordinary_tabs do
				if not ft.exempt then
					table.insert(
						candidates,
						build_live_candidate(index, ft.tab, ft.derived, snapshot.now_ms, false, true, nil, "Offline hosts", show_host)
					)
				end
			end
		end
	end

	return candidates
end

local function list_contains_token(terms: { string }, token_lower: string): boolean
	for _, t in terms do
		if string.find(string.lower(t), token_lower, 1, true) ~= nil then
			return true
		end
	end
	return false
end

local function match_candidate(cand: SearchCandidate, tokens: { string }): (boolean, number?)
	if #tokens == 0 then
		return true, cand.default_pane_id
	end

	local sess_lower = string.lower(cand.session_term)
	local host_lower = string.lower(cand.host_term)
	local matched_specific_pane: number? = nil

	for _, tok in tokens do
		local non_pane_hit = list_contains_token(cand.tab_terms, tok)
			or string.find(sess_lower, tok, 1, true) ~= nil
			or string.find(host_lower, tok, 1, true) ~= nil
			or list_contains_token(cand.program_terms, tok)

		local pane_hit_id: number? = nil
		for _, pe in cand.pane_entries do
			if list_contains_token(pe.terms, tok) then
				pane_hit_id = pe.pane_id
				break
			end
		end

		if not non_pane_hit and pane_hit_id == nil then
			return false, nil
		end
		if pane_hit_id ~= nil and pane_hit_id ~= cand.default_pane_id and not list_contains_token(cand.tab_terms, tok) then
			matched_specific_pane = pane_hit_id
		end
	end

	return true, matched_specific_pane or cand.default_pane_id
end

function M.filter_matches(
	snapshot: Snapshot,
	_view: WindowViewState,
	summary: StatusSummary,
	_resolution: PinResolution,
	eval: FilterEvaluation,
	query: string
): SearchFilterResult
	local trimmed = trim(query)
	local tokens: { string } = {}
	if trimmed ~= "" then
		for word in string.gmatch(string.lower(trimmed), "%S+") do
			table.insert(tokens, word)
		end
	end

	local candidates = collect_candidates(snapshot, summary, eval)
	local matches: { SearchMatch } = {}
	local items: { PickChoiceProjection } = {}

	for _, cand in candidates do
		local ok, target_pane = match_candidate(cand, tokens)
		if ok then
			table.insert(matches, {
				tab_id = cand.tab_id,
				session_id = cand.session_id,
				target_pane_id = target_pane,
				is_pinned = cand.is_pinned,
				is_offline = cand.is_offline,
				item = cand.item,
			})
			table.insert(items, cand.item)
		end
	end

	if #items == 0 then
		if trimmed ~= "" then
			local empty_item: PickChoiceProjection = {
				id = "noop:no_match",
				label = "No sessions match",
				detail = string.format('No visible sessions match "%s"', trimmed),
				group = "Search sessions",
				icon = "search",
			}
			return {
				query = trimmed,
				matches = {},
				items = { empty_item },
				empty_state = "No sessions match",
			}
		end
		local empty_item: PickChoiceProjection = {
			id = "noop:empty",
			label = "No sessions to show",
			detail = if eval.has_active_filters
				then "No tabs match the active Host or Status filters"
				else "Create a tab or session to search",
			group = "Search sessions",
			icon = "search",
		}
		return {
			query = "",
			matches = {},
			items = { empty_item },
			empty_state = "No sessions to show",
		}
	end

	return {
		query = trimmed,
		matches = matches,
		items = items,
		empty_state = nil,
	}
end

function M.build_search_picker(
	snapshot: Snapshot,
	view: WindowViewState,
	summary: StatusSummary,
	resolution: PinResolution,
	eval: FilterEvaluation
): PickRequestProjection
	local res = M.filter_matches(snapshot, view, summary, resolution, eval, view.search_query)
	return {
		kind = "search_sessions",
		placeholder = "Search tabs, groups, hosts, agents, panes…",
		icon = "search",
		action = "open",
		items = res.items,
	}
end

return M
