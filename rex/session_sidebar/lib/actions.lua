-- Action handlers for rex/session_sidebar:
-- Switcher, Next/Prev Waiting, Filter/Reset, Guarded Close Others, Rename Tab,
-- New Session, plus delegation of native sidebar mutations to sidebar_ops.lua.

local base = (...):match("^(.-)%.[^%.]+$") or "session_sidebar.lib"
local status = require(base .. ".status")
local state_mod = require(base .. ".state")
local snapshot_mod = require(base .. ".snapshot")
local model = require(base .. ".model")
local sidebar_ops = require(base .. ".sidebar_ops")

local M = {}

function M.new(rex_api, opts)
	local cfg = {
		local_host_label = (opts and opts.local_host_label) or "This Mac",
		pinned_label = (opts and opts.pinned_label) or "★ Pinned",
		include_remote_hosts = not (opts and opts.include_remote_hosts == false),
		remote_block_details = (opts and opts.remote_block_details == true),
		state_path = (opts and opts.state_path) or state_mod.default_path(),
	}

	local function load_state()
		return state_mod.load(cfg.state_path)
	end

	local function save_state(st)
		state_mod.save(cfg.state_path, st)
	end

	local ops = sidebar_ops.new(rex_api, cfg, load_state, save_state)
	local H = {
		toggle_pin = ops.toggle_pin,
		sort = ops.sort,
		move_tab = ops.move_tab,
	}

	-- Unified Switcher & 5-Field Search (cross-host rex.ui.pick)
	function H.switcher(ctx, args)
		args = args or {}
		local persisted = load_state()
		local snap = snapshot_mod.collect(rex_api, ctx, cfg, persisted, { include_details = true })
		local items = model.build_switcher_items(snap, persisted, os.time())

		if #items == 0 then
			return { switched = false, reason = "no_matching_tabs" }
		end

		local title = "Session Sidebar: Switch Session"
		if #(persisted.filters.hosts or {}) > 0 or #(persisted.filters.statuses or {}) > 0 then
			title = title .. " (Filtered)"
		end

		local choice = args.item_id
		if not choice then
			local picked, why = rex_api.ui.pick({
				title = title,
				placeholder = "Search tab, session, host, process, cwd, or status…",
				items = items,
			})
			if not picked then
				return { switched = false, reason = why or "cancelled" }
			end
			choice = picked
		end

		local host, sid, wid = model.parse_item_id(choice)
		if not sid or sid == "" then
			return { switched = false, reason = "invalid_choice" }
		end

		local sel_args = { session_id = sid }
		if wid and wid ~= "" then
			sel_args.window_id = wid
		end
		rex_api.client.queue("session.select", sel_args)
		return { switched = true, host = host, session_id = sid, window_id = wid }
	end

	-- Next / Previous Waiting Session across all hosts (oldest-first)
	local function step_waiting(ctx, direction)
		local persisted = load_state()
		local snap = snapshot_mod.collect(rex_api, ctx, cfg, persisted, { include_details = false })
		local q = status.waiting_queue(snap.tabs)
		if #q == 0 then
			return { jumped = false, count = 0 }
		end

		local cur_wid = nil
		if type(ctx) == "table" and ctx.session_id then
			local view = rex_api.call("session.view", { session_id = ctx.session_id })
			cur_wid = snapshot_mod.resolve_active_window(view, ctx.block_id)
		end

		local cur_idx = nil
		if cur_wid then
			for i, t in ipairs(q) do
				if t.window_id == cur_wid then
					cur_idx = i
					break
				end
			end
		elseif type(ctx) == "table" and ctx.session_id then
			for i, t in ipairs(q) do
				if t.session_id == ctx.session_id then
					cur_idx = i
					break
				end
			end
		end

		local next_idx
		if cur_idx then
			next_idx = ((cur_idx - 1 + direction) % #q) + 1
		else
			next_idx = direction >= 0 and 1 or #q
		end

		local target = q[next_idx]
		persisted.wait_index = next_idx
		save_state(persisted)

		rex_api.client.queue("session.select", {
			session_id = target.session_id,
			window_id = target.window_id,
		})
		return {
			jumped = true,
			index = next_idx,
			count = #q,
			host = target.host,
			session_id = target.session_id,
			window_id = target.window_id,
			state = target.status and target.status.state or nil,
		}
	end

	function H.next_waiting(ctx) return step_waiting(ctx, 1) end
	function H.prev_waiting(ctx) return step_waiting(ctx, -1) end

	-- Multi-select Host & Status Filter Picker (rex.ui.pick{ multiple = true })
	function H.filter(ctx)
		local persisted = load_state()
		local snap = snapshot_mod.collect(rex_api, ctx, cfg, persisted, { include_details = false })

		local cur_hosts, cur_statuses = {}, {}
		for _, h in ipairs(persisted.filters.hosts) do cur_hosts[h] = true end
		for _, s in ipairs(persisted.filters.statuses) do cur_statuses[s] = true end
		local all_hosts = #persisted.filters.hosts == 0
		local all_statuses = #persisted.filters.statuses == 0

		local items = {}
		for _, h in ipairs(snap.hosts) do
			items[#items + 1] = {
				id = "host:" .. h.label,
				title = "Host: " .. h.label,
				subtitle = h.online and "Connected host" or "Offline host",
				detail = h.online and "online" or "offline",
				icon = h.is_local and "terminal" or "server",
				selected = (not all_hosts) and (cur_hosts[h.label] == true) or false,
			}
		end
		for _, st in ipairs(status.STATUS_ORDER) do
			items[#items + 1] = {
				id = "status:" .. st,
				title = "Status: " .. (status.STATUS_LABEL[st] or st),
				subtitle = "Include tabs in " .. (status.STATUS_LABEL[st] or st) .. " state",
				detail = st,
				icon = "tag",
				selected = (not all_statuses) and (cur_statuses[st] == true) or false,
			}
		end

		local chosen, why = rex_api.ui.pick({
			title = "Filter Switcher (Hosts & Statuses)",
			placeholder = "Tick hosts/statuses (leave unticked for All)…",
			multiple = true,
			confirm = "Apply & Open Switcher",
			items = items,
		})
		if not chosen then
			return { updated = false, reason = why or "cancelled" }
		end

		local next_hosts, next_statuses = {}, {}
		for _, id in ipairs(chosen) do
			if id:sub(1, 5) == "host:" then
				next_hosts[#next_hosts + 1] = id:sub(6)
			elseif id:sub(1, 7) == "status:" then
				next_statuses[#next_statuses + 1] = id:sub(8)
			end
		end
		persisted.filters.hosts = next_hosts
		persisted.filters.statuses = next_statuses
		save_state(persisted)

		return H.switcher(ctx, {})
	end

	-- Reset Switcher Filters
	function H.reset_filters()
		local persisted = load_state()
		persisted.filters.hosts = {}
		persisted.filters.statuses = {}
		save_state(persisted)
		return { reset = true }
	end

	-- Guarded Close Other Tabs (checks OSC 7501 blocked/working siblings before closing)
	function H.close_others(ctx, args)
		args = args or {}
		if type(ctx) ~= "table" or not ctx.session_id then
			return { closed = 0, reason = "no_session" }
		end
		local view, verr = rex_api.call("session.view", { session_id = ctx.session_id })
		if not view then error("session.view failed: " .. tostring(verr), 0) end
		local wid = snapshot_mod.resolve_active_window(view, ctx.block_id)
		if not wid then return { closed = 0, reason = "no_window" } end

		local inspected = {}
		for _, w in ipairs(view.windows or {}) do
			inspected[#inspected + 1] = snapshot_mod.inspect_window(
				rex_api, cfg.local_host_label, true, ctx.session_id, view.label or "", false, w, false
			)
		end
		local siblings, risky = model.classify_close_others(inspected, wid)
		if #siblings == 0 then
			return { closed = 0, reason = "alone" }
		end

		if #risky > 0 and args.force ~= true then
			local names = {}
			for _, r in ipairs(risky) do
				names[#names + 1] = r.label .. " (" .. (status.STATUS_LABEL[r.status.state] or r.status.state) .. ")"
			end
			local choice = rex_api.ui.pick({
				title = "Close " .. tostring(#siblings) .. " other tab(s)?",
				placeholder = "Active or waiting agents detected…",
				items = {
					{ id = "cancel", title = "Cancel — keep all tabs open", subtitle = "Active: " .. table.concat(names, ", "), icon = "gear" },
					{ id = "confirm", title = "Close " .. tostring(#siblings) .. " sibling tab(s) anyway", subtitle = "Closed tabs can be reopened with Shift+Cmd+T", detail = "undoable", icon = "terminal" },
				},
			})
			if choice ~= "confirm" then
				return { closed = 0, reason = "cancelled" }
			end
		end

		local closed = 0
		for _, s in ipairs(siblings) do
			local _, cerr = rex_api.call("session.close_window", {
				session_id = ctx.session_id,
				window_id = s.window_id,
				undoable = true,
			})
			if not cerr then
				closed = closed + 1
			end
		end
		return { closed = closed }
	end

	-- Rename Active Tab via rex.ui.input
	function H.rename_tab(ctx, args)
		args = args or {}
		if type(ctx) ~= "table" or not ctx.session_id then
			return { renamed = false, reason = "no_session" }
		end
		local view, verr = rex_api.call("session.view", { session_id = ctx.session_id })
		if not view then error("session.view failed: " .. tostring(verr), 0) end
		local wid, win = snapshot_mod.resolve_active_window(view, ctx.block_id)
		if not wid then return { renamed = false, reason = "no_window" } end

		local label = args.label
		if not label then
			local entered, why = rex_api.ui.input({
				title = "Rename Active Tab",
				value = (win and win.label) or "",
				confirm = "Rename tab",
			})
			if not entered or entered == "" then
				return { renamed = false, reason = why or "cancelled" }
			end
			label = entered
		end

		local _, serr = rex_api.call("session.set_window_label", {
			session_id = ctx.session_id,
			window_id = wid,
			label = label,
		})
		if serr then error("session.set_window_label failed: " .. tostring(serr), 0) end
		return { renamed = true, window_id = wid, label = label }
	end

	-- Create New Group / Session via rex.ui.input
	function H.new_session(ctx, args)
		args = args or {}
		local label = args.label
		if not label then
			local entered, why = rex_api.ui.input({
				title = "New Session",
				placeholder = "e.g. billing-refactor",
				confirm = "Create session",
			})
			if not entered or entered == "" then
				return { created = false, reason = why or "cancelled" }
			end
			label = entered
		end

		local created, cerr = rex_api.call("session.create", {
			label = label,
			initial_windows = {
				{ layout = { block = { flavor = "com.superlogical.terminal.shell" } } },
			},
		})
		if not created or not created.session_id then
			error("session.create failed: " .. tostring(cerr), 0)
		end

		rex_api.client.queue("session.select", { session_id = created.session_id })
		return { created = true, session_id = created.session_id, label = label }
	end

	return H
end

return M
