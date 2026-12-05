--!strict
-- Pure Pinned sessions lifecycle, cross-restart 3-tier composite-key re-matching,
-- manual reordering, connected-host tab_closed pruning, and offline-host retention.
-- Zero tern.* or cx.* references.

local types = require("./types")

type CompositeTabKey = types.CompositeTabKey
type PinEntry = types.PinEntry
type HostState = types.HostState
type HostSnapshot = types.HostSnapshot
type SessionSnapshot = types.SessionSnapshot
type TabSnapshot = types.TabSnapshot
type Snapshot = types.Snapshot

export type TabPinBinding = {
	pin_id: string,
	host_name: string,
	session_name: string,
	session_id: number,
}

export type ResolvedPin = {
	pin_id: string,
	index: number,
	entry: PinEntry,
	tab: TabSnapshot?,
	session_id: number?,
	pane_id: number?,
	host_name: string,
	session_name: string,
	display_label: string,
	is_offline: boolean,
	offline_state: HostState?,
	is_focused: boolean,
}

export type PinResolution = {
	resolved: { ResolvedPin },
	pin_index_by_tab: { [number]: number },
	tab_bindings: { [number]: TabPinBinding },
	focused_tab: TabSnapshot?,
	focused_host_name: string?,
	focused_session_name: string?,
	focused_pin_index: number?,
	current_session_id: number?,
	keys_updated: boolean,
}

type LiveTabContext = {
	tab: TabSnapshot,
	host_name: string,
	session_name: string,
	host_state: HostState?,
	is_offline: boolean,
}

local M = {}

function M.is_host_offline(state: HostState?): boolean
	return state ~= "connected"
end

local function normalize_tab_name(name: string?): string?
	return if type(name) == "string" and name ~= "" then name else nil
end

function M.build_composite_key(host_name: string, session_name: string, tab: TabSnapshot): CompositeTabKey
	return {
		host_name = host_name,
		session_name = session_name,
		tab_name = normalize_tab_name(tab.name),
		fallback_title = tab.title,
		fallback_cwd = tab.cwd or "",
		fallback_program = tab.program,
	}
end

function M.composite_keys_equal(a: CompositeTabKey, b: CompositeTabKey): boolean
	return a.host_name == b.host_name
		and a.session_name == b.session_name
		and normalize_tab_name(a.tab_name) == normalize_tab_name(b.tab_name)
		and a.fallback_title == b.fallback_title
		and a.fallback_cwd == b.fallback_cwd
		and a.fallback_program == b.fallback_program
end

function M.display_label_for_key(key: CompositeTabKey): string
	if key.tab_name ~= nil and key.tab_name ~= "" then
		return key.tab_name
	elseif key.fallback_title ~= "" then
		return key.fallback_title
	elseif key.fallback_program ~= "" then
		return key.fallback_program
	end
	return "Tab"
end

local function display_label_for_tab(tab: TabSnapshot, fallback_key: CompositeTabKey): string
	if tab.name ~= nil and tab.name ~= "" then
		return tab.name
	elseif tab.title ~= "" then
		return tab.title
	elseif tab.program ~= "" then
		return tab.program
	end
	return M.display_label_for_key(fallback_key)
end

local function next_pin_id(pins: { PinEntry }): string
	local max_num = 0
	local existing: { [string]: boolean } = {}
	for _, entry in pins do
		existing[entry.id] = true
		local digits = string.match(entry.id, "^pin%-(%d+)$")
		if digits ~= nil then
			local n = tonumber(digits)
			if n ~= nil and n > max_num then
				max_num = n
			end
		end
	end
	local candidate = max_num + 1
	while existing["pin-" .. tostring(candidate)] do
		candidate += 1
	end
	return "pin-" .. tostring(candidate)
end

local function find_tab_by_id(tabs: { TabSnapshot }, tab_id: number): TabSnapshot?
	for _, tab in tabs do
		if tab.id == tab_id then
			return tab
		end
	end
	return nil
end

local function find_focused_tab(snapshot: Snapshot): TabSnapshot?
	local focused_pane = snapshot.focused_pane
	if focused_pane ~= nil then
		for _, pane in snapshot.panes do
			if pane.pane == focused_pane and pane.tab ~= nil then
				local found = find_tab_by_id(snapshot.tabs, pane.tab)
				if found ~= nil then
					return found
				end
			end
		end
		for _, tab in snapshot.tabs do
			if tab.pane == focused_pane then
				return tab
			end
		end
	end
	for _, pane in snapshot.panes do
		if pane.focused == true and pane.tab ~= nil then
			local found = find_tab_by_id(snapshot.tabs, pane.tab)
			if found ~= nil then
				return found
			end
		end
	end
	return nil
end

-- Resolves persisted pins against a workspace snapshot without storing or comparing packed slot IDs across restarts.
-- Priority order:
--   0. In-memory same-process live binding (empty after restart; keeps live renames/cwd edits bound)
--   1. Exact (host_name, session_name, tab_name) when tab_name is non-empty
--   2. Exact (host_name, session_name, fallback_title, fallback_cwd, fallback_program)
--   3. Unique (host_name, session_name, fallback_cwd, fallback_program) within session
function M.resolve(
	pins: { PinEntry },
	snapshot: Snapshot,
	prev_tab_bindings: { [number]: TabPinBinding }?
): PinResolution
	local host_by_id: { [number]: HostSnapshot } = {}
	local host_by_name: { [string]: HostSnapshot } = {}
	for _, host in snapshot.hosts do
		host_by_id[host.id] = host
		host_by_name[host.name] = host
	end

	local session_by_id: { [number]: SessionSnapshot } = {}
	local current_session_id: number? = nil
	for _, sess in snapshot.sessions do
		session_by_id[sess.id] = sess
		if sess.current then
			current_session_id = sess.id
		end
	end

	local live_tabs: { LiveTabContext } = {}
	local live_by_tab_id: { [number]: LiveTabContext } = {}
	for _, tab in snapshot.tabs do
		local sess = session_by_id[tab.session]
		local host = if sess ~= nil then host_by_id[sess.host] else nil
		local host_state: HostState? = if host ~= nil then host.state else nil
		local ctx: LiveTabContext = {
			tab = tab,
			host_name = if host ~= nil then host.name else "local",
			session_name = if sess ~= nil then sess.name else "",
			host_state = host_state,
			is_offline = M.is_host_offline(host_state),
		}
		table.insert(live_tabs, ctx)
		live_by_tab_id[tab.id] = ctx
	end

	local focused_tab = find_focused_tab(snapshot)
	local focused_ctx: LiveTabContext? = if focused_tab ~= nil then live_by_tab_id[focused_tab.id] else nil
	local focused_tab_id: number? = if focused_tab ~= nil then focused_tab.id else nil

	local matched: { [number]: LiveTabContext } = {}
	local claimed: { [number]: boolean } = {}

	if prev_tab_bindings ~= nil then
		local prev_by_pin_id: { [string]: { tab_id: number, binding: TabPinBinding } } = {}
		for tab_id, binding in prev_tab_bindings do
			prev_by_pin_id[binding.pin_id] = { tab_id = tab_id, binding = binding }
		end
		for i, entry in pins do
			local prev = prev_by_pin_id[entry.id]
			if prev ~= nil and not claimed[prev.tab_id] then
				local live = live_by_tab_id[prev.tab_id]
				if
					live ~= nil
					and live.host_name == entry.key.host_name
					and (live.session_name == entry.key.session_name or live.tab.session == prev.binding.session_id)
				then
					matched[i] = live
					claimed[prev.tab_id] = true
				end
			end
		end
	end

	-- Pass 1: exact (host_name, session_name, tab_name).
	for i, entry in pins do
		local wanted = normalize_tab_name(entry.key.tab_name)
		if matched[i] == nil and wanted ~= nil then
			for _, live in live_tabs do
				if not claimed[live.tab.id]
					and live.host_name == entry.key.host_name
					and live.session_name == entry.key.session_name
					and normalize_tab_name(live.tab.name) == wanted
				then
					matched[i] = live
					claimed[live.tab.id] = true
					break
				end
			end
		end
	end

	-- Pass 2: exact (host_name, session_name, fallback_title, fallback_cwd, fallback_program).
	-- Never match an explicitly named pin onto a tab with a different explicit tab.name.
	for i, entry in pins do
		if matched[i] == nil then
			local key = entry.key
			local wanted = normalize_tab_name(key.tab_name)
			for _, live in live_tabs do
				if not claimed[live.tab.id]
					and live.host_name == key.host_name
					and live.session_name == key.session_name
					and live.tab.title == key.fallback_title
					and (live.tab.cwd or "") == key.fallback_cwd
					and live.tab.program == key.fallback_program
				then
					local live_name = normalize_tab_name(live.tab.name)
					if wanted == nil or live_name == nil or live_name == wanted then
						matched[i] = live
						claimed[live.tab.id] = true
						break
					end
				end
			end
		end
	end

	-- Pass 3: unique (host_name, session_name, fallback_cwd, fallback_program) within session.
	for i, entry in pins do
		if matched[i] == nil then
			local key = entry.key
			local wanted = normalize_tab_name(key.tab_name)
			local candidates: { LiveTabContext } = {}
			for _, live in live_tabs do
				if not claimed[live.tab.id]
					and live.host_name == key.host_name
					and live.session_name == key.session_name
					and (live.tab.cwd or "") == key.fallback_cwd
					and live.tab.program == key.fallback_program
				then
					local live_name = normalize_tab_name(live.tab.name)
					if wanted == nil or live_name == nil or live_name == wanted then
						table.insert(candidates, live)
					end
				end
			end
			if #candidates == 1 then
				matched[i] = candidates[1]
				claimed[candidates[1].tab.id] = true
			end
		end
	end

	local resolved: { ResolvedPin } = {}
	local pin_index_by_tab: { [number]: number } = {}
	local tab_bindings: { [number]: TabPinBinding } = {}
	local focused_pin_index: number? = nil
	local keys_updated = false

	for i, entry in pins do
		local live = matched[i]
		if live ~= nil then
			if not live.is_offline then
				local fresh_key = M.build_composite_key(live.host_name, live.session_name, live.tab)
				if not M.composite_keys_equal(entry.key, fresh_key) then
					entry.key = fresh_key
					keys_updated = true
				end
			end
			local is_focused = focused_tab_id ~= nil and live.tab.id == focused_tab_id
			if is_focused then
				focused_pin_index = i
			end
			pin_index_by_tab[live.tab.id] = i
			tab_bindings[live.tab.id] = {
				pin_id = entry.id,
				host_name = live.host_name,
				session_name = live.session_name,
				session_id = live.tab.session,
			}
			table.insert(resolved, {
				pin_id = entry.id,
				index = i,
				entry = entry,
				tab = live.tab,
				session_id = live.tab.session,
				pane_id = live.tab.pane,
				host_name = live.host_name,
				session_name = live.session_name,
				display_label = display_label_for_tab(live.tab, entry.key),
				is_offline = live.is_offline,
				offline_state = if live.is_offline then live.host_state else nil,
				is_focused = is_focused,
			})
		else
			local host = host_by_name[entry.key.host_name]
			local host_state: HostState? = if host ~= nil then host.state else nil
			local offline = M.is_host_offline(host_state)
			table.insert(resolved, {
				pin_id = entry.id,
				index = i,
				entry = entry,
				tab = nil,
				session_id = nil,
				pane_id = nil,
				host_name = entry.key.host_name,
				session_name = entry.key.session_name,
				display_label = M.display_label_for_key(entry.key),
				is_offline = offline,
				offline_state = if offline then host_state else nil,
				is_focused = false,
			})
		end
	end

	return {
		resolved = resolved,
		pin_index_by_tab = pin_index_by_tab,
		tab_bindings = tab_bindings,
		focused_tab = focused_tab,
		focused_host_name = if focused_ctx ~= nil then focused_ctx.host_name else nil,
		focused_session_name = if focused_ctx ~= nil then focused_ctx.session_name else nil,
		focused_pin_index = focused_pin_index,
		current_session_id = current_session_id,
		keys_updated = keys_updated,
	}
end

function M.pin_tab(pins: { PinEntry }, host_name: string, session_name: string, tab: TabSnapshot): (boolean, string)
	local key = M.build_composite_key(host_name, session_name, tab)
	table.insert(pins, { id = next_pin_id(pins), key = key })
	return true, M.display_label_for_key(key)
end

function M.toggle_focused(
	pins: { PinEntry },
	resolution: PinResolution
): (boolean, "pinned" | "unpinned" | "noop", string?)
	local focused_tab = resolution.focused_tab
	if focused_tab == nil then
		return false, "noop", nil
	end
	local existing_idx = resolution.focused_pin_index
	if existing_idx ~= nil then
		local removed = table.remove(pins, existing_idx)
		return true, "unpinned", if removed ~= nil then M.display_label_for_key(removed.key) else nil
	end
	local _added, label = M.pin_tab(
		pins,
		resolution.focused_host_name or "local",
		resolution.focused_session_name or "",
		focused_tab
	)
	return true, "pinned", label
end

function M.unpin_by_id(pins: { PinEntry }, pin_id: string): (boolean, string?)
	for i, entry in pins do
		if entry.id == pin_id then
			local label = M.display_label_for_key(entry.key)
			table.remove(pins, i)
			return true, label
		end
	end
	return false, nil
end

function M.move_index(pins: { PinEntry }, index: number, direction: "up" | "down"): boolean
	if index < 1 or index > #pins then
		return false
	end
	local target = if direction == "up" then index - 1 else index + 1
	if target < 1 or target > #pins then
		return false
	end
	pins[index], pins[target] = pins[target], pins[index]
	return true
end

function M.move_by_id(pins: { PinEntry }, pin_id: string, direction: "up" | "down"): boolean
	for i, entry in pins do
		if entry.id == pin_id then
			return M.move_index(pins, i, direction)
		end
	end
	return false
end

function M.move_focused(pins: { PinEntry }, resolution: PinResolution, direction: "up" | "down"): (boolean, boolean)
	local idx = resolution.focused_pin_index
	if idx == nil then
		return false, false
	end
	return true, M.move_index(pins, idx, direction)
end

function M.unpin_all(pins: { PinEntry }): number
	local removed = #pins
	table.clear(pins)
	return removed
end

-- Prunes a closed tab's pin ONLY when its host is explicitly connected in snapshot.hosts.
-- Never prunes pins on disconnected hosts (failed, stalled, reconnecting, connecting, or absent).
function M.prune_closed_tab(
	pins: { PinEntry },
	snapshot: Snapshot,
	prev_tab_bindings: { [number]: TabPinBinding },
	closed_tab_id: number
): boolean
	local binding: TabPinBinding? = prev_tab_bindings[closed_tab_id]
	if binding == nil then
		local temp = M.resolve(pins, snapshot, nil)
		binding = temp.tab_bindings[closed_tab_id]
	end
	if binding == nil then
		return false
	end
	for _, host in snapshot.hosts do
		if host.name == binding.host_name then
			if host.state == "connected" then
				local removed = M.unpin_by_id(pins, binding.pin_id)
				return removed
			end
			return false
		end
	end
	return false
end

return M
