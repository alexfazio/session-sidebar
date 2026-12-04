--!strict
-- Pure Layer 1 `tern.css("marks", ...)` stylesheet generator.
-- Targets ONLY Tern's documented `.tn-dk-c[data-pane='<id>']` selector using Tern theme
-- CSS variables (`--ok`, `--ok-fill`, `--panel`, `--ink`) with zero hardcoded hex colors
-- and zero mutation of Tern's native `[data-st="waiting"|"failed"|"working"]` marks.

local M = {}

local HEADER = "/* session-sidebar:marks */\n"
local NATIVE_GUARD = ":not([data-st='waiting']):not([data-st='failed']):not([data-st='working'])"

local function format_pane_id(pane_id: number): string
	return string.format("%.0f", pane_id)
end

-- Generates deterministic CSS for unseen Done badges on recognized agent panes.
function M.render(unseen_done_pane_ids: { number }): string
	if #unseen_done_pane_ids == 0 then
		return HEADER
	end

	local sorted: { number } = {}
	local seen: { [number]: boolean } = {}
	for _, id in unseen_done_pane_ids do
		if type(id) == "number" and id == id and not seen[id] then
			seen[id] = true
			table.insert(sorted, id)
		end
	end

	if #sorted == 0 then
		return HEADER
	end

	table.sort(sorted)

	local base_selectors: { string } = {}
	local badge_selectors: { string } = {}
	for _, id in sorted do
		local base = ".tn-dk-c[data-pane='" .. format_pane_id(id) .. "']" .. NATIVE_GUARD
		table.insert(base_selectors, base)
		table.insert(badge_selectors, base .. "::after")
	end

	local lines: { string } = {
		"/* session-sidebar:marks */",
		table.concat(base_selectors, ",\n") .. " {",
		"\tposition: relative;",
		"\toverflow: visible;",
		"}",
		table.concat(badge_selectors, ",\n") .. " {",
		'\tcontent: "✓";',
		"\tposition: absolute;",
		"\tright: -2px;",
		"\tbottom: -2px;",
		"\twidth: 10px;",
		"\theight: 10px;",
		"\tborder-radius: 999px;",
		"\tbackground: var(--ok-fill, var(--ok));",
		"\tcolor: light-dark(var(--panel), var(--ink));",
		"\tborder: 1px solid var(--panel);",
		"\tbox-shadow: 0 0 0 1px rgb(from var(--ok) r g b / 35%);",
		"\tdisplay: flex;",
		"\talign-items: center;",
		"\tjustify-content: center;",
		"\tfont-size: 7px;",
		"\tfont-weight: 700;",
		"\tline-height: 1;",
		"\tpointer-events: none;",
		"}",
	}

	return table.concat(lines, "\n") .. "\n"
end

return M
