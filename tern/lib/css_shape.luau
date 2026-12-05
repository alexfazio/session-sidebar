--!strict
-- Pure Layer 2 `tern.css("sidebar-shape", ...)` stylesheet generator.
-- Lifts visible pinned tabs once to the top of Tern's vertical tab list in exact manual pin order,
-- hides excluded hosts and filtered-out tabs uniformly across ordinary sessions and Pinned,
-- keeps focused/newly-created outside-filter tabs contextually visible with a subtle Tern-var cue,
-- and applies CSS flex `order` sorting (`state_age`, `name`) inside ordinary sessions without
-- touching Pinned order. Uses Tern theme CSS variables ONLY (zero hardcoded hex colors, zero
-- lifted `Needs you` rules, zero `.nav-head` hacks, instant `""` kill-switch).

local types = require("./types")

type SortBy = types.SortBy

export type PinnedCssRow = {
	pane_id: number,
	offline: boolean,
	exempt: boolean?,
}

export type SessionSortGroup = {
	child_slot: number,
	pane_ids: { number },
}

export type ShapeOptions = {
	layer2_enabled: boolean,
	pinned_collapsed: boolean,
	pinned_rows: { PinnedCssRow },
	hidden_pane_ids: { number }?,
	hidden_group_pane_ids: { number }?,
	exempt_pane_ids: { number }?,
	sort_by: SortBy?,
	session_sort_groups: { SessionSortGroup }?,
	host_header_slots: { number }?,
}

local M = {}

local PINNED_ORDER_BASE = -9000
local SESSION_BAND_STRIDE = 1000

local function format_pane_id(pane_id: number): string
	return string.format("%.0f", pane_id)
end

local function row_selector(pane_id: number): string
	return string.format(
		'aside#sidebar nav.tn-vt > div.nav-group > div.nav-items > div > button.nav-row:has(.tn-dk-c[data-pane="%s"])',
		format_pane_id(pane_id)
	)
end

local function append_exempt_cue(lines: { string })
	table.insert(lines, "  opacity: 0.78;")
	table.insert(lines, "  outline: 1px dashed var(--t4);")
	table.insert(lines, "  outline-offset: -1px;")
end

function M.generate(opts: ShapeOptions): string
	-- Instant live kill-switch: emit empty sheet when Layer 2 is disabled.
	if not opts.layer2_enabled then
		return ""
	end

	local pinned_count = #opts.pinned_rows
	local hidden_panes: { number } = if opts.hidden_pane_ids ~= nil then opts.hidden_pane_ids else {}
	local hidden_groups: { number } = if opts.hidden_group_pane_ids ~= nil then opts.hidden_group_pane_ids else {}
	local exempt_panes: { number } = if opts.exempt_pane_ids ~= nil then opts.exempt_pane_ids else {}
	local sort_groups: { SessionSortGroup } = if opts.session_sort_groups ~= nil then opts.session_sort_groups else {}
	local host_slots: { number } = if opts.host_header_slots ~= nil then opts.host_header_slots else {}
	local sort_active = (opts.sort_by ~= nil and opts.sort_by ~= "manual")

	local has_filters_or_sort = (#hidden_panes > 0)
		or (#hidden_groups > 0)
		or (#exempt_panes > 0)
		or sort_active

	if pinned_count == 0 and not has_filters_or_sort then
		return ""
	end

	local lines: { string } = {}

	-- Fast path preserving Slice 3 collapsed golden output byte-for-byte when no filters/sort are active.
	if opts.pinned_collapsed and pinned_count > 0 and not has_filters_or_sort then
		table.insert(lines, "/* Session Sidebar Layer 2 (sidebar-shape) — pinned collapsed */")
		for _, row in opts.pinned_rows do
			table.insert(lines, row_selector(row.pane_id) .. " {")
			table.insert(lines, "  display: none;")
			table.insert(lines, "}")
		end
		return table.concat(lines, "\n") .. "\n"
	end

	local has_lifted_pins = (not opts.pinned_collapsed) and pinned_count > 0
	table.insert(lines, "/* Session Sidebar Layer 2 (sidebar-shape) */")

	local emitted_exempt: { [number]: boolean } = {}
	local emitted_hidden: { [number]: boolean } = {}

	if has_lifted_pins then
		table.insert(lines, "aside#sidebar nav.tn-vt {")
		table.insert(lines, "  display: flex;")
		table.insert(lines, "  flex-direction: column;")
		table.insert(lines, "}")
		table.insert(lines, "aside#sidebar nav.tn-vt::before {")
		table.insert(lines, '  content: "PINNED";')
		table.insert(lines, "  order: -10000;")
		table.insert(lines, "  display: block;")
		table.insert(lines, "  padding: 4px 10px 2px 10px;")
		table.insert(lines, "  font-size: 10px;")
		table.insert(lines, "  font-weight: 600;")
		table.insert(lines, "  letter-spacing: 0.06em;")
		table.insert(lines, "  color: var(--t3);")
		table.insert(lines, "}")
		table.insert(lines, "aside#sidebar nav.tn-vt > div.nav-group,")
		table.insert(lines, "aside#sidebar nav.tn-vt > div.nav-group > div.nav-items,")
		table.insert(lines, "aside#sidebar nav.tn-vt > div.nav-group > div.nav-items > div {")
		table.insert(lines, "  display: contents;")
		table.insert(lines, "}")
		table.insert(lines, "aside#sidebar nav.tn-vt > div.nav-group.collapsed > div.nav-items > div > button.nav-row {")
		table.insert(lines, "  display: none;")
		table.insert(lines, "}")

		if sort_active then
			for _, h_slot in host_slots do
				table.insert(lines, string.format("aside#sidebar nav.tn-vt > :nth-child(%d) {", h_slot))
				table.insert(lines, string.format("  order: %d;", h_slot * SESSION_BAND_STRIDE))
				table.insert(lines, "}")
			end
			for _, grp in sort_groups do
				local band = grp.child_slot * SESSION_BAND_STRIDE
				table.insert(lines, string.format("aside#sidebar nav.tn-vt > :nth-child(%d),", grp.child_slot))
				table.insert(
					lines,
					string.format("aside#sidebar nav.tn-vt > :nth-child(%d) > button:first-child {", grp.child_slot)
				)
				table.insert(lines, string.format("  order: %d;", band))
				table.insert(lines, "}")
			end
		end

		for i, row in opts.pinned_rows do
			local order_val = PINNED_ORDER_BASE + (i - 1)
			table.insert(lines, row_selector(row.pane_id) .. " {")
			table.insert(lines, "  display: flex;")
			table.insert(lines, string.format("  order: %d;", order_val))
			if row.offline then
				table.insert(lines, "  box-shadow: inset 2px 0 0 var(--t4);")
				table.insert(lines, "  border-top-left-radius: 2px;")
				table.insert(lines, "  border-bottom-left-radius: 2px;")
				table.insert(lines, "  opacity: 0.55;")
				table.insert(lines, "  color: var(--t3);")
			else
				table.insert(lines, "  box-shadow: inset 2px 0 0 var(--accent);")
				table.insert(lines, "  border-top-left-radius: 2px;")
				table.insert(lines, "  border-bottom-left-radius: 2px;")
			end
			if row.exempt == true then
				emitted_exempt[row.pane_id] = true
				if not row.offline then
					table.insert(lines, "  opacity: 0.78;")
				end
				table.insert(lines, "  outline: 1px dashed var(--t4);")
				table.insert(lines, "  outline-offset: -1px;")
			end
			if i == pinned_count then
				table.insert(lines, "  margin-bottom: 6px;")
			end
			table.insert(lines, "}")
		end
	else
		if opts.pinned_collapsed and pinned_count > 0 then
			for _, row in opts.pinned_rows do
				if not emitted_hidden[row.pane_id] then
					emitted_hidden[row.pane_id] = true
					table.insert(lines, row_selector(row.pane_id) .. " {")
					table.insert(lines, "  display: none;")
					table.insert(lines, "}")
				end
			end
		end
		if sort_active then
			table.insert(lines, "aside#sidebar nav.tn-vt > div.nav-group > div.nav-items > div {")
			table.insert(lines, "  display: flex;")
			table.insert(lines, "  flex-direction: column;")
			table.insert(lines, "}")
		end
	end

	-- Hide whole session groups belonging to excluded hosts (only when group holds zero visible/exempt tabs).
	for _, pane_id in hidden_groups do
		table.insert(
			lines,
			string.format(
				'aside#sidebar nav.tn-vt > div.nav-group:has(.tn-dk-c[data-pane="%s"]) {',
				format_pane_id(pane_id)
			)
		)
		table.insert(lines, "  display: none;")
		table.insert(lines, "}")
	end

	-- Hide excluded tabs uniformly across ordinary groups and Pinned.
	for _, pane_id in hidden_panes do
		if not emitted_hidden[pane_id] then
			emitted_hidden[pane_id] = true
			table.insert(lines, row_selector(pane_id) .. " {")
			table.insert(lines, "  display: none;")
			table.insert(lines, "}")
		end
	end

	local exempt_set: { [number]: boolean } = {}
	for _, pane_id in exempt_panes do
		exempt_set[pane_id] = true
	end

	-- Sort ordinary tabs within each session (never touching Pinned order).
	if sort_active then
		for _, grp in sort_groups do
			local base = if has_lifted_pins then grp.child_slot * SESSION_BAND_STRIDE else 0
			for rank, pane_id in grp.pane_ids do
				table.insert(lines, row_selector(pane_id) .. " {")
				table.insert(lines, string.format("  order: %d;", base + rank))
				if exempt_set[pane_id] and not emitted_exempt[pane_id] then
					emitted_exempt[pane_id] = true
					append_exempt_cue(lines)
				end
				table.insert(lines, "}")
			end
		end
	end

	-- Contextual outside-filter cue for focused/newly-created ordinary tabs when Manual sort is active.
	for _, pane_id in exempt_panes do
		if not emitted_exempt[pane_id] and not emitted_hidden[pane_id] then
			emitted_exempt[pane_id] = true
			table.insert(lines, row_selector(pane_id) .. " {")
			append_exempt_cue(lines)
			table.insert(lines, "}")
		end
	end

	return table.concat(lines, "\n") .. "\n"
end

return M
