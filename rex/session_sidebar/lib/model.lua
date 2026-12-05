-- Pure domain model for rex/session_sidebar:
-- builds rex.ui.pick Switcher items (pins first, urgency sorted, offline remote
-- pin retention, strictly valid Rex 16-icon allowlist), plans minimal server
-- session.move / session.move_window reorder steps, and classifies risky siblings
-- for guarded close_other_tabs.

local base = (...):match("^(.-)%.[^%.]+$") or "session_sidebar.lib"
local status = require(base .. ".status")

local M = {}

local function to_set(list)
	local s = {}
	for _, v in ipairs(list or {}) do
		s[v] = true
	end
	return s
end

local function has_any(tbl)
	for _ in pairs(tbl) do
		return true
	end
	return false
end

local function pick_icon(tab, is_pinned)
	if is_pinned then
		return "star"
	end
	local app = type(tab.app) == "string" and tab.app:lower() or ""
	if app:find("claude", 1, true) or app:find("codex", 1, true) or app:find("omp", 1, true)
		or app:find("opencode", 1, true) or app:find("agy", 1, true)
	then
		return "code"
	elseif app:find("vim", 1, true) or app:find("nano", 1, true) or app:find("code", 1, true) then
		return "document"
	elseif app:find("git", 1, true) then
		return "branch"
	elseif tab.is_local == false then
		return "server"
	end
	return "terminal"
end

local function compact_cwd(cwd)
	if type(cwd) ~= "string" or cwd == "" then
		return ""
	end
	-- Strip file://host prefix from OSC 7 pwd URLs.
	local path = cwd:gsub("^file://[^/]*", "")
	local home = os.getenv("HOME")
	if type(home) == "string" and home ~= "" and path:sub(1, #home) == home then
		path = "~" .. path:sub(#home + 1)
	end
	return status.sanitize_line(path)
end

local function make_item_id(host, session_id, window_id)
	return tostring(host or "") .. "|" .. tostring(session_id or "") .. "|" .. tostring(window_id or "")
end

function M.parse_item_id(id)
	if type(id) ~= "string" then
		return nil, nil, nil
	end
	local host, sid, wid = id:match("^([^|]*)|([^|]*)|(.*)$")
	return host, sid, wid
end

-- Builds Rex rex.ui.pick items from a live multi-host snapshot + persisted state.
function M.build_switcher_items(snapshot, persisted, now_s)
	now_s = type(now_s) == "number" and now_s or os.time()
	persisted = persisted or {}
	local filters = persisted.filters or {}
	local host_filter = to_set(filters.hosts)
	local status_filter = to_set(filters.statuses)
	local filter_hosts = has_any(host_filter)
	local filter_statuses = has_any(status_filter)

	local remote_pin_set = {}
	for _, rp in ipairs(persisted.remote_pins or {}) do
		remote_pin_set[rp.host .. "|" .. rp.window_id] = rp
	end

	local online_hosts = {}
	for _, h in ipairs(snapshot.hosts or {}) do
		if h.online then
			online_hosts[h.label] = true
		end
	end

	local entries = {}
	local live_seen = {}

	for _, tab in ipairs(snapshot.tabs or {}) do
		local st = tab.status and tab.status.state or "none"
		local key = (tab.host or "") .. "|" .. (tab.window_id or "")
		live_seen[key] = true
		local is_pinned = (tab.is_pinned_session == true) or (remote_pin_set[key] ~= nil)

		local host_ok = (not filter_hosts) or host_filter[tab.host]
		local status_ok = (not filter_statuses) or status_filter[st]
		if host_ok and status_ok then
			entries[#entries + 1] = {
				tab = tab,
				is_pinned = is_pinned,
				offline = (tab.online == false),
				state = st,
				epoch = tab.status and tab.status.updated_at_epoch or nil,
			}
		end
	end

	-- Retain remote pins for offline hosts (never silently dropped).
	for _, rp in ipairs(persisted.remote_pins or {}) do
		local key = rp.host .. "|" .. rp.window_id
		if not live_seen[key] and not online_hosts[rp.host] then
			local host_ok = (not filter_hosts) or host_filter[rp.host]
			local status_ok = (not filter_statuses) or status_filter["idle"]
			if host_ok and status_ok then
				entries[#entries + 1] = {
					tab = {
						host = rp.host,
						is_local = false,
						online = false,
						session_id = rp.session_id,
						session_label = rp.session_label,
						window_id = rp.window_id,
						label = rp.label,
						cwd = rp.cwd,
						app = "",
						status = { state = "idle", msg = rp.msg or "", updated_at_epoch = nil },
					},
					is_pinned = true,
					offline = true,
					state = "idle",
					epoch = nil,
				}
			end
		end
	end

	table.sort(entries, function(a, b)
		if a.is_pinned ~= b.is_pinned then
			return a.is_pinned
		end
		if a.offline ~= b.offline then
			return not a.offline
		end
		local ra = status.STATUS_RANK[a.state] or 99
		local rb = status.STATUS_RANK[b.state] or 99
		if ra ~= rb then
			return ra < rb
		end
		local ea = a.epoch or -1
		local eb = b.epoch or -1
		if ea ~= eb then
			return ea > eb
		end
		local la = (a.tab.label or ""):lower()
		local lb = (b.tab.label or ""):lower()
		if la ~= lb then
			return la < lb
		end
		return (a.tab.window_id or "") < (b.tab.window_id or "")
	end)

	local items = {}
	for _, e in ipairs(entries) do
		local t = e.tab
		local clean_label = status.sanitize_line(t.label or t.window_id or "Tab")
		local title = e.is_pinned and ("★ " .. clean_label) or clean_label

		local parts = {}
		if type(t.session_label) == "string" and t.session_label ~= "" then
			parts[#parts + 1] = status.sanitize_line(t.session_label)
		end
		if type(t.host) == "string" and t.host ~= "" then
			parts[#parts + 1] = e.offline and (t.host .. " (offline)") or t.host
		end
		if type(t.app) == "string" and t.app ~= "" then
			parts[#parts + 1] = status.sanitize_line(t.app)
		end
		local cwd = compact_cwd(t.cwd)
		if cwd ~= "" then
			parts[#parts + 1] = cwd
		end
		local subtitle = table.concat(parts, " · ")
		local msg = t.status and status.sanitize_line(t.status.msg) or ""
		if msg ~= "" then
			subtitle = (subtitle ~= "" and (subtitle .. " — ") or "") .. msg
		end

		local st_label = e.offline and "Offline" or (status.STATUS_LABEL[e.state] or e.state)
		local age = (not e.offline) and status.format_age(e.epoch, now_s) or ""
		local detail = age ~= "" and (st_label .. " · " .. age) or st_label

		items[#items + 1] = {
			id = make_item_id(t.host, t.session_id, t.window_id),
			title = title,
			subtitle = subtitle,
			detail = detail,
			icon = pick_icon(t, e.is_pinned),
		}
	end

	return items
end

-- Computes minimal ordered session.move operations to transform current_order into desired_order.
local function plan_reorder_moves(current_ids, desired_ids, id_key, before_key)
	local sim = {}
	for i, id in ipairs(current_ids) do
		sim[i] = id
	end
	local moves = {}
	-- Walk desired order back-to-front so each move places an item directly before its successor.
	for i = #desired_ids, 1, -1 do
		local target = desired_ids[i]
		local cur_idx = nil
		for j, id in ipairs(sim) do
			if id == target then cur_idx = j; break end
		end
		if cur_idx and cur_idx ~= i then
			local before_id = desired_ids[i + 1] -- nil moves to end
			table.remove(sim, cur_idx)
			if before_id then
				local b_idx = nil
				for j, id in ipairs(sim) do
					if id == before_id then b_idx = j; break end
				end
				if b_idx then
					table.insert(sim, b_idx, target)
				else
					sim[#sim + 1] = target
				end
			else
				sim[#sim + 1] = target
			end
			moves[#moves + 1] = {
				[id_key] = target,
				[before_key] = before_id,
			}
		end
	end
	return moves
end

-- Plans server-side session.move operations for native Rex sidebar sorting.
function M.plan_session_sort(sessions, tabs_by_session, mode, pinned_session_id)
	local current_ids = {}
	local sortable = {}
	for i, s in ipairs(sessions or {}) do
		current_ids[i] = s.session_id
		local best_rank = 99
		local latest_epoch = -1
		for _, t in ipairs((tabs_by_session and tabs_by_session[s.session_id]) or {}) do
			local st = t.status and t.status.state or "none"
			local r = status.STATUS_RANK[st] or 99
			if r < best_rank then best_rank = r end
			local ep = t.status and t.status.updated_at_epoch or -1
			if ep > latest_epoch then latest_epoch = ep end
		end
		sortable[i] = {
			session_id = s.session_id,
			label = s.label or "",
			is_pinned = (pinned_session_id ~= nil and s.session_id == pinned_session_id),
			best_rank = best_rank,
			latest_epoch = latest_epoch,
			orig_idx = i,
		}
	end

	table.sort(sortable, function(a, b)
		if a.is_pinned ~= b.is_pinned then
			return a.is_pinned
		end
		if mode == "waiting_first" then
			if a.best_rank ~= b.best_rank then
				return a.best_rank < b.best_rank
			end
			if a.latest_epoch ~= b.latest_epoch then
				return a.latest_epoch > b.latest_epoch
			end
		end
		local la = a.label:lower()
		local lb = b.label:lower()
		if la ~= lb then
			return la < lb
		end
		return a.orig_idx < b.orig_idx
	end)

	local desired_ids = {}
	for i, s in ipairs(sortable) do
		desired_ids[i] = s.session_id
	end
	local moves = plan_reorder_moves(current_ids, desired_ids, "session_id", "before_session_id")
	return desired_ids, moves
end

-- Plans server-side session.move_window operations for tabs inside one session.
function M.plan_window_sort(windows, mode)
	local current_ids = {}
	local sortable = {}
	for i, w in ipairs(windows or {}) do
		current_ids[i] = w.window_id
		local st = w.status and w.status.state or "none"
		sortable[i] = {
			window_id = w.window_id,
			label = w.label or "",
			rank = status.STATUS_RANK[st] or 99,
			epoch = w.status and w.status.updated_at_epoch or -1,
			orig_idx = i,
		}
	end

	table.sort(sortable, function(a, b)
		if mode == "urgency" then
			if a.rank ~= b.rank then
				return a.rank < b.rank
			end
			if a.epoch ~= b.epoch then
				return a.epoch > b.epoch
			end
		elseif mode == "age" then
			if a.epoch ~= b.epoch then
				return a.epoch > b.epoch
			end
		end
		local la = a.label:lower()
		local lb = b.label:lower()
		if la ~= lb then
			return la < lb
		end
		return a.orig_idx < b.orig_idx
	end)

	local desired_ids = {}
	for i, w in ipairs(sortable) do
		desired_ids[i] = w.window_id
	end
	local moves = plan_reorder_moves(current_ids, desired_ids, "window_id", "before_window_id")
	return desired_ids, moves
end

-- Separates sibling windows from the active window and flags blocked/working ones.
function M.classify_close_others(windows, active_window_id)
	local siblings = {}
	local risky = {}
	for _, w in ipairs(windows or {}) do
		if w.window_id ~= active_window_id then
			siblings[#siblings + 1] = w
			local st = w.status and w.status.state or "none"
			if st == "blocked" or st == "working" then
				risky[#risky + 1] = w
			end
		end
	end
	return siblings, risky
end

return M
