--!strict
-- Pure Layer 2 `tern.css("sidebar-shape", ...)` stylesheet generator.
-- Lifts resolved pinned tabs once to the top of Tern's vertical tab list in exact manual pin order
-- without duplicating DOM nodes, hides lifted pins when `pinned_collapsed == true`, dims offline
-- pins, preserves native active `.on` highlight, `[data-st]` marks, and Bell counts, and uses
-- Tern theme CSS variables ONLY (zero hardcoded hex colors, zero lifted `Needs you` rules,
-- zero `.nav-head` hacks).
--
-- Verified DOM structure in Tern 0.9.42 / 0.9.43 (`"tabs": "Vertical"`):
--   aside#sidebar
--     nav.tn-vt
--       div.tn-vt-host                       (present when >1 host is attached)
--       div.nav-group[.g-sp|.g-sp-cur][.collapsed]
--         button.nav-head
--         div.nav-items
--           div
--             button.nav-row[.on]
--               span.tn-dk.n1.row
--                 span.tn-dk-c.d0[data-pane='<id>'][data-st='...']
--
-- Using `display: contents` on `div.nav-group`, `div.nav-items`, and `div.nav-items > div`
-- promotes every `button.nav-head` and `button.nav-row` into flex items of `nav.tn-vt`
-- (`display: flex; flex-direction: column`), enabling single-DOM cross-session and cross-host
-- top lifting via negative flex `order` while keeping collapsed-session unpinned rows hidden.

export type PinnedCssRow = {
	pane_id: number,
	offline: boolean,
}

export type ShapeOptions = {
	layer2_enabled: boolean,
	pinned_collapsed: boolean,
	pinned_rows: { PinnedCssRow },
}

local M = {}

local PINNED_ORDER_BASE = -9000

local function format_pane_id(pane_id: number): string
	return string.format("%.0f", pane_id)
end

function M.generate(opts: ShapeOptions): string
	-- Instant live kill-switch: emit empty sheet when Layer 2 is disabled.
	if not opts.layer2_enabled then
		return ""
	end

	local count = #opts.pinned_rows
	if count == 0 then
		return ""
	end

	local lines: { string } = {}

	if opts.pinned_collapsed then
		table.insert(lines, "/* Session Sidebar Layer 2 (sidebar-shape) — pinned collapsed */")
		for _, row in opts.pinned_rows do
			local pane_str = format_pane_id(row.pane_id)
			table.insert(
				lines,
				string.format(
					'aside#sidebar nav.tn-vt > div.nav-group > div.nav-items > div > button.nav-row:has(.tn-dk-c[data-pane="%s"]) {',
					pane_str
				)
			)
			table.insert(lines, "  display: none;")
			table.insert(lines, "}")
		end
		return table.concat(lines, "\n") .. "\n"
	end

	table.insert(lines, "/* Session Sidebar Layer 2 (sidebar-shape) */")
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

	for i, row in opts.pinned_rows do
		local pane_str = format_pane_id(row.pane_id)
		local order_val = PINNED_ORDER_BASE + (i - 1)
		table.insert(
			lines,
			string.format(
				'aside#sidebar nav.tn-vt > div.nav-group > div.nav-items > div > button.nav-row:has(.tn-dk-c[data-pane="%s"]) {',
				pane_str
			)
		)
		table.insert(lines, "  display: flex;")
		table.insert(lines, string.format("  order: %d;", order_val))
		if row.offline then
			table.insert(lines, "  border-left: 2px solid var(--t4);")
			table.insert(lines, "  opacity: 0.55;")
			table.insert(lines, "  color: var(--t3);")
		else
			table.insert(lines, "  border-left: 2px solid var(--accent);")
		end
		if i == count then
			table.insert(lines, "  margin-bottom: 6px;")
		end
		table.insert(lines, "}")
	end

	return table.concat(lines, "\n") .. "\n"
end

return M
