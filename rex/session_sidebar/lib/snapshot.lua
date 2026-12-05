-- Thin Rex API collector for rex/session_sidebar.
-- Queries the current Rex server plus any configured remote hosts via rex.servers(),
-- inspects session.view and com.superlogical.terminal.program_status (plus optional
-- pwd/process metadata for Switcher search), and gracefully marks unreachable hosts offline.

local base = (...):match("^(.-)%.[^%.]+$") or "session_sidebar.lib"
local status = require(base .. ".status")

local M = {}

local TERM_CREATOR = "com.superlogical.terminal"

local function collect_window_blocks(win)
	local blocks = {}
	for _, layer in ipairs(win.layers or {}) do
		for _, blk in ipairs(layer.blocks or {}) do
			blocks[#blocks + 1] = blk
		end
	end
	return blocks
end

-- Finds the window_id owning a block_id inside a session view, falling back to active_window_id.
function M.resolve_active_window(view, block_id)
	if type(view) ~= "table" then
		return nil, nil
	end
	if type(block_id) == "string" and block_id ~= "" then
		for _, win in ipairs(view.windows or {}) do
			for _, blk in ipairs(collect_window_blocks(win)) do
				if blk.block_id == block_id then
					return win.window_id, win
				end
			end
		end
	end
	if type(view.active_window_id) == "string" and view.active_window_id ~= "" then
		for _, win in ipairs(view.windows or {}) do
			if win.window_id == view.active_window_id then
				return win.window_id, win
			end
		end
	end
	local first = view.windows and view.windows[1] or nil
	return first and first.window_id or nil, first
end

-- Collects status and optional details for a single Rex window on `srv`.
function M.inspect_window(srv, host_label, is_local, sess_id, sess_label, is_pinned_sess, win, include_details)
	local blocks = collect_window_blocks(win)
	local block_statuses = {}
	local first_cwd = ""
	local first_app = ""

	for _, blk in ipairs(blocks) do
		if blk.creator_name == TERM_CREATOR or blk.creator_name == nil then
			local ps = srv.block.call(TERM_CREATOR, "program_status", {
				session_id = sess_id,
				block_id = blk.block_id,
			})
			local last_exit = nil
			if include_details then
				local proc = srv.block.call(TERM_CREATOR, "process", {
					session_id = sess_id,
					block_id = blk.block_id,
				})
				if type(proc) == "table" then
					last_exit = proc.last_exit
					if first_app == "" and type(proc.foreground) == "table" and type(proc.foreground.name) == "string" then
						first_app = proc.foreground.name
					end
				end
				if first_cwd == "" then
					local p = srv.block.call(TERM_CREATOR, "pwd", {
						session_id = sess_id,
						block_id = blk.block_id,
					})
					if type(p) == "table" and type(p.pwd) == "string" then
						first_cwd = p.pwd
					end
				end
			end

			local st = status.derive_block(type(ps) == "table" and ps.records or nil, last_exit)
			if first_app == "" and type(st.app) == "string" and st.app ~= "" then
				first_app = st.app
			end
			block_statuses[#block_statuses + 1] = st
		end
	end

	local agg = status.aggregate_window(block_statuses)
	if first_app == "" and type(agg.app) == "string" and agg.app ~= "" then
		first_app = agg.app
	end

	local label = (type(win.label) == "string" and win.label ~= "" and win.label)
		or (blocks[1] and type(blocks[1].label) == "string" and blocks[1].label ~= "" and blocks[1].label)
		or win.window_id

	return {
		host = host_label,
		is_local = is_local,
		online = true,
		session_id = sess_id,
		session_label = sess_label,
		is_pinned_session = is_pinned_sess,
		window_id = win.window_id,
		label = label,
		cwd = first_cwd,
		app = first_app,
		pane_count = #blocks,
		status = agg,
	}
end

local function collect_one_server(srv, host_label, is_local, pinned_session_id, pinned_label, include_details)
	-- Attach all sessions in one round-trip (Rex rejects session.view/move on unattached sessions with 409 conflict).
	local sl, err = srv.call("session.attach_all", { event_scope = "session" })
	if not sl then
		sl, err = srv.call("session.list")
	end
	if not sl then
		return {
			host = { label = host_label, is_local = is_local, online = false, err = err },
			sessions = {},
			tabs = {},
		}
	end

	local st = srv.call("server.status")
	local host_id = type(st) == "table" and st.host_id or nil

	local sessions = sl.sessions or {}
	local tabs = {}
	for _, s in ipairs(sessions) do
		local is_pin_sess = is_local and (
			(pinned_session_id ~= nil and s.session_id == pinned_session_id)
			or (type(pinned_label) == "string" and pinned_label ~= "" and s.label == pinned_label)
		)
		local view = srv.call("session.view", { session_id = s.session_id })
		if type(view) == "table" then
			for _, win in ipairs(view.windows or {}) do
				tabs[#tabs + 1] = M.inspect_window(
					srv, host_label, is_local, s.session_id, s.label or "", is_pin_sess, win, include_details
				)
			end
		end
	end

	return {
		host = { label = host_label, host_id = host_id, is_local = is_local, online = true },
		sessions = sessions,
		tabs = tabs,
	}
end

-- Collects a snapshot across the current Rex server and (when enabled) remote hosts.
function M.collect(rex_api, ctx, cfg, persisted, opts)
	opts = opts or {}
	local include_remote = opts.include_remote ~= false and cfg.include_remote_hosts ~= false
	local include_details = opts.include_details == true

	local cur_is_local = (type(ctx) ~= "table" or ctx.server == nil or ctx.server == "")
	local cur_label = cur_is_local and (cfg.local_host_label or "This Mac") or ctx.server

	local hosts = {}
	local tabs = {}
	local sessions_by_host = {}
	local seen_host_ids = {}
	local seen_labels = {}

	local cur = collect_one_server(
		rex_api, cur_label, cur_is_local, persisted and persisted.pinned_session_id or nil, cfg.pinned_label, include_details
	)
	hosts[#hosts + 1] = cur.host
	sessions_by_host[cur.host.label] = cur.sessions
	seen_labels[cur.host.label] = true
	if cur.host.host_id then seen_host_ids[cur.host.host_id] = true end
	for _, t in ipairs(cur.tabs) do
		tabs[#tabs + 1] = t
	end

	if include_remote and type(rex_api.servers) == "function" and type(rex_api.server) == "function" then
		local ok_list, remote_labels = pcall(rex_api.servers)
		if ok_list and type(remote_labels) == "table" then
			for _, rlabel in ipairs(remote_labels) do
				if type(rlabel) == "string" and rlabel ~= "" and not seen_labels[rlabel] then
					seen_labels[rlabel] = true
					local ok_srv, rsrv = pcall(rex_api.server, rlabel)
					if ok_srv and type(rsrv) == "table" then
						-- Only fetch remote block details when explicitly requested to keep remote latency low.
						local res = collect_one_server(
							rsrv, rlabel, false, nil, nil, include_details and cfg.remote_block_details == true
						)
						if not (res.host.host_id and seen_host_ids[res.host.host_id]) then
							if res.host.host_id then seen_host_ids[res.host.host_id] = true end
							hosts[#hosts + 1] = res.host
							sessions_by_host[res.host.label] = res.sessions
							for _, t in ipairs(res.tabs) do
								tabs[#tabs + 1] = t
							end
						end
					else
						hosts[#hosts + 1] = { label = rlabel, is_local = false, online = false }
					end
				end
			end
		end
	end

	return {
		current_host = cur_label,
		current_is_local = cur_is_local,
		hosts = hosts,
		sessions_by_host = sessions_by_host,
		tabs = tabs,
	}
end

return M
