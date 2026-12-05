-- Native Rex sidebar mutation actions for rex/session_sidebar:
-- toggle_pin (same-host ★ Pinned session via session.create/move/transfer_window/destroy
-- + cross-host remote pins in state.json), sort (session.move & session.move_window),
-- and move_tab (same-host session.transfer_window).

local base = (...):match("^(.-)%.[^%.]+$") or "session_sidebar.lib"
local snapshot_mod = require(base .. ".snapshot")
local model = require(base .. ".model")

local M = {}

local function list_all_sessions(rex_api)
	local res, err = rex_api.call("session.attach_all", { event_scope = "session" })
	if not res then
		res, err = rex_api.call("session.list")
	end
	if not res then
		return nil, err
	end
	return res.sessions or {}, nil
end

local function safe_session_move(rex_api, session_id, before_session_id)
	local args = { session_id = session_id }
	if before_session_id then
		args.before_session_id = before_session_id
	end
	local res, err = rex_api.call("session.move", args)
	if err and tostring(err):find("conflict", 1, true) then
		rex_api.call("session.attach", { session_id = session_id })
		res, err = rex_api.call("session.move", args)
	end
	return res, err
end

local function find_pinned_session(sessions, persisted, pinned_label)
	if persisted.pinned_session_id then
		for _, s in ipairs(sessions or {}) do
			if s.session_id == persisted.pinned_session_id then
				return s
			end
		end
	end
	for _, s in ipairs(sessions or {}) do
		if s.label == pinned_label then
			return s
		end
	end
	return nil
end

local function ensure_pinned_session(rex_api, sessions, persisted, pinned_label)
	local existing = find_pinned_session(sessions, persisted, pinned_label)
	if existing then
		persisted.pinned_session_id = existing.session_id
		if sessions[1] and sessions[1].session_id ~= existing.session_id then
			safe_session_move(rex_api, existing.session_id, sessions[1].session_id)
		end
		return existing.session_id, nil
	end

	local created, err = rex_api.call("session.create", { label = pinned_label })
	if not created or not created.session_id then
		return nil, err or "failed to create pinned session"
	end
	rex_api.call("session.attach", { session_id = created.session_id })
	persisted.pinned_session_id = created.session_id
	if sessions[1] and sessions[1].session_id ~= created.session_id then
		safe_session_move(rex_api, created.session_id, sessions[1].session_id)
	end
	return created.session_id, nil
end

function M.new(rex_api, cfg, load_state, save_state)
	local Ops = {}

	-- Pin / Unpin Active Tab (local ★ Pinned session via transfer_window; remote via state.json)
	function Ops.toggle_pin(ctx)
		if type(ctx) ~= "table" or not ctx.session_id then
			return { action = "noop", reason = "no_session" }
		end

		local persisted = load_state()
		local view, verr = rex_api.call("session.view", { session_id = ctx.session_id })
		if not view then
			error("session.view failed: " .. tostring(verr), 0)
		end
		local wid, win = snapshot_mod.resolve_active_window(view, ctx.block_id)
		if not wid or not win then
			return { action = "noop", reason = "no_window" }
		end

		-- Remote host: keep tab under its remote host, toggle cross-host pin in state.json.
		if type(ctx.server) == "string" and ctx.server ~= "" then
			local removed = false
			local kept = {}
			for _, rp in ipairs(persisted.remote_pins) do
				if rp.host == ctx.server and rp.window_id == wid then
					removed = true
				else
					kept[#kept + 1] = rp
				end
			end
			if removed then
				persisted.remote_pins = kept
				save_state(persisted)
				return { action = "unpinned_remote", host = ctx.server, window_id = wid }
			end
			local inspected = snapshot_mod.inspect_window(
				rex_api, ctx.server, false, ctx.session_id, view.label or "", false, win, false
			)
			kept[#kept + 1] = {
				host = ctx.server,
				session_id = ctx.session_id,
				session_label = view.label or "",
				window_id = wid,
				label = inspected.label,
				cwd = inspected.cwd,
				msg = inspected.status and inspected.status.msg or "",
			}
			persisted.remote_pins = kept
			save_state(persisted)
			return { action = "pinned_remote", host = ctx.server, window_id = wid }
		end

		-- Local host: transfer live tab into or out of real top ★ Pinned session.
		local sessions, serr = list_all_sessions(rex_api)
		if not sessions then
			error("session.list failed: " .. tostring(serr), 0)
		end
		local pinned_sess = find_pinned_session(sessions, persisted, cfg.pinned_label)

		if pinned_sess and ctx.session_id == pinned_sess.session_id then
			local origin = persisted.local_origins[wid]
			local dest_id = nil
			if origin then
				for _, s in ipairs(sessions) do
					if s.session_id == origin.session_id and s.session_id ~= pinned_sess.session_id then
						dest_id = s.session_id
						break
					end
				end
				if not dest_id and origin.session_label ~= "" then
					for _, s in ipairs(sessions) do
						if s.label == origin.session_label and s.session_id ~= pinned_sess.session_id then
							dest_id = s.session_id
							break
						end
					end
				end
			end
			if not dest_id then
				local items = {}
				for _, s in ipairs(sessions) do
					if s.session_id ~= pinned_sess.session_id then
						items[#items + 1] = { id = s.session_id, title = s.label or s.session_id, icon = "folder" }
					end
				end
				if #items == 1 then
					dest_id = items[1].id
				elseif #items > 1 then
					dest_id = rex_api.ui.pick({ title = "Unpin tab to session…", items = items })
					if not dest_id then
						return { action = "cancelled" }
					end
				else
					local created, cerr = rex_api.call("session.create", {
						label = (origin and origin.session_label ~= "" and origin.session_label) or "default",
					})
					if not created then error("session.create failed: " .. tostring(cerr), 0) end
					rex_api.call("session.attach", { session_id = created.session_id })
					dest_id = created.session_id
				end
			end

			local _, terr = rex_api.call("session.transfer_window", {
				session_id = pinned_sess.session_id,
				window_id = wid,
				to_session_id = dest_id,
				focus = true,
			})
			if terr then error("session.transfer_window failed: " .. tostring(terr), 0) end

			persisted.local_origins[wid] = nil
			local after_pin = rex_api.call("session.view", { session_id = pinned_sess.session_id })
			if type(after_pin) == "table" and #(after_pin.windows or {}) == 0 then
				rex_api.call("session.destroy", { session_id = pinned_sess.session_id })
				persisted.pinned_session_id = nil
			end
			save_state(persisted)

			rex_api.client.queue("session.select", { session_id = dest_id, window_id = wid })
			return { action = "unpinned", session_id = dest_id, window_id = wid }
		end

		local pinned_id, perr = ensure_pinned_session(rex_api, sessions, persisted, cfg.pinned_label)
		if not pinned_id then
			error(tostring(perr), 0)
		end

		persisted.local_origins[wid] = {
			session_id = ctx.session_id,
			session_label = view.label or "",
			pinned_at = os.time(),
		}
		local _, terr = rex_api.call("session.transfer_window", {
			session_id = ctx.session_id,
			window_id = wid,
			to_session_id = pinned_id,
			focus = true,
		})
		if terr then
			persisted.local_origins[wid] = nil
			error("session.transfer_window failed: " .. tostring(terr), 0)
		end
		save_state(persisted)

		rex_api.client.queue("session.select", { session_id = pinned_id, window_id = wid })
		return { action = "pinned", session_id = pinned_id, window_id = wid }
	end

	-- Real Native Sidebar Sorting (session.move & session.move_window)
	function Ops.sort(ctx, args)
		args = args or {}
		local persisted = load_state()
		local mode = args.mode
		if not mode then
			local picked, why = rex_api.ui.pick({
				title = "Sort Native Rex Sidebar",
				placeholder = "Choose sort mode…",
				items = {
					{ id = "sessions_waiting", title = "Sessions: Waiting / Failed first", subtitle = "Floats urgent sessions directly under ★ Pinned", detail = "session.move", icon = "clock" },
					{ id = "sessions_name",    title = "Sessions: Name (A–Z)", subtitle = "Alphabetizes sessions on this host (keeping ★ Pinned first)", detail = "session.move", icon = "tag" },
					{ id = "windows_urgency",  title = "Tabs in active session: Urgency", subtitle = "Orders tabs Blocked → Failed → Working → Done → Idle", detail = "move_window", icon = "clock" },
					{ id = "windows_age",      title = "Tabs in active session: Recent activity", subtitle = "Orders tabs by most recent OSC 7501 update", detail = "move_window", icon = "clock" },
					{ id = "windows_name",     title = "Tabs in active session: Name (A–Z)", subtitle = "Alphabetizes tabs inside the active session", detail = "move_window", icon = "tag" },
				},
			})
			if not picked then
				return { sorted = false, reason = why or "cancelled" }
			end
			mode = picked
		end

		if mode == "sessions_waiting" or mode == "sessions_name" then
			local sessions, serr = list_all_sessions(rex_api)
			if not sessions then error("session.list failed: " .. tostring(serr), 0) end
			local pinned = find_pinned_session(sessions, persisted, cfg.pinned_label)
			local pinned_id = pinned and pinned.session_id or nil

			local tabs_by_sess = {}
			if mode == "sessions_waiting" then
				for _, s in ipairs(sessions) do
					local view = rex_api.call("session.view", { session_id = s.session_id })
					local list = {}
					if type(view) == "table" then
						for _, w in ipairs(view.windows or {}) do
							list[#list + 1] = snapshot_mod.inspect_window(
								rex_api, cfg.local_host_label, true, s.session_id, s.label or "", s.session_id == pinned_id, w, false
							)
						end
					end
					tabs_by_sess[s.session_id] = list
				end
			end

			local sort_key = mode == "sessions_waiting" and "waiting_first" or "name"
			local order, moves = model.plan_session_sort(sessions, tabs_by_sess, sort_key, pinned_id)
			for _, mv in ipairs(moves) do
				safe_session_move(rex_api, mv.session_id, mv.before_session_id)
			end
			return { sorted = true, mode = mode, moved = #moves, order = order }
		end

		if type(ctx) ~= "table" or not ctx.session_id then
			return { sorted = false, reason = "no_session" }
		end
		local view, verr = rex_api.call("session.view", { session_id = ctx.session_id })
		if not view then error("session.view failed: " .. tostring(verr), 0) end

		local inspected = {}
		for _, w in ipairs(view.windows or {}) do
			inspected[#inspected + 1] = snapshot_mod.inspect_window(
				rex_api, cfg.local_host_label, true, ctx.session_id, view.label or "", false, w, false
			)
		end
		local wmode = (mode == "windows_urgency" and "urgency")
			or (mode == "windows_age" and "age")
			or "name"
		local order, moves = model.plan_window_sort(inspected, wmode)
		for _, mv in ipairs(moves) do
			local margs = { session_id = ctx.session_id, window_id = mv.window_id }
			if mv.before_window_id then
				margs.before_window_id = mv.before_window_id
			end
			rex_api.call("session.move_window", margs)
		end
		return { sorted = true, mode = mode, moved = #moves, order = order }
	end

	-- Move Active Tab to Another Same-Host Session (session.transfer_window)
	function Ops.move_tab(ctx, args)
		args = args or {}
		if type(ctx) ~= "table" or not ctx.session_id then
			return { moved = false, reason = "no_session" }
		end
		local view, verr = rex_api.call("session.view", { session_id = ctx.session_id })
		if not view then error("session.view failed: " .. tostring(verr), 0) end
		local wid = snapshot_mod.resolve_active_window(view, ctx.block_id)
		if not wid then return { moved = false, reason = "no_window" } end

		local sessions, serr = list_all_sessions(rex_api)
		if not sessions then error("session.list failed: " .. tostring(serr), 0) end

		local dest_id = args.to_session_id
		if not dest_id then
			local items = {}
			for _, s in ipairs(sessions) do
				if s.session_id ~= ctx.session_id then
					items[#items + 1] = {
						id = s.session_id,
						title = s.label or s.session_id,
						subtitle = "Transfer live tab (preserves running programs & scrollback)",
						icon = "folder",
					}
				end
			end
			if #items == 0 then
				return { moved = false, reason = "no_other_sessions" }
			end
			local picked, why = rex_api.ui.pick({
				title = "Move Tab to Session…",
				placeholder = "Choose destination session…",
				items = items,
			})
			if not picked then return { moved = false, reason = why or "cancelled" } end
			dest_id = picked
		end

		local _, terr = rex_api.call("session.transfer_window", {
			session_id = ctx.session_id,
			window_id = wid,
			to_session_id = dest_id,
			focus = true,
		})
		if terr then error("session.transfer_window failed: " .. tostring(terr), 0) end

		local persisted = load_state()
		if persisted.local_origins[wid] then
			persisted.local_origins[wid] = nil
			save_state(persisted)
		end

		rex_api.client.queue("session.select", { session_id = dest_id, window_id = wid })
		return { moved = true, to_session_id = dest_id, window_id = wid }
	end

	return Ops
end

return M
