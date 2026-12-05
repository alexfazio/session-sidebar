local M = {}

-- Builds an in-memory Rex runtime double matching Rex 0.1.0-preview.25 API contracts.
local function make_fake_rex(seed)
	local calls = {}
	local queued = {}
	local pick_queue = seed.pick_answers or {}
	local input_queue = seed.input_answers or {}
	local pick_i = 0
	local input_i = 0
	local servers_data = seed.servers or {}
	local created_seq = 0

	local function make_server_api(server_label)
		local srv = servers_data[server_label]
		-- Encode real Rex server contract: only initially attached session is accessible until session.attach / session.attach_all!
		local attached = {}
		if srv.sessions and srv.sessions[1] then
			attached[srv.sessions[1].session_id] = true
		end
		local attached_all = false

		local function is_attached(sid)
			return attached_all or attached[sid] == true
		end

		local function find_session(sid)
			for i, s in ipairs(srv.sessions) do
				if s.session_id == sid then return s, i end
			end
			return nil, nil
		end

		local function find_window(sess, wid)
			for i, w in ipairs(sess.windows) do
				if w.window_id == wid then return w, i end
			end
			return nil, nil
		end

		local api = {}
		function api.call(method, args)
			args = args or {}
			calls[#calls + 1] = { server = server_label, method = method, args = args }
			if srv.offline then
				return nil, "host offline"
			end
			if method == "server.status" then
				return { host_id = srv.host_id or server_label }, nil
			elseif method == "session.attach_all" then
				if args.event_scope ~= "session" and args.event_scope ~= "all" then
					return nil, 'event_scope must be "all" or "session" (status=400 code=bad_request)'
				end
				attached_all = true
				local out = {}
				for _, s in ipairs(srv.sessions) do
					out[#out + 1] = { session_id = s.session_id, label = s.label }
				end
				return { sessions = out }, nil
			elseif method == "session.list" then
				local out = {}
				for _, s in ipairs(srv.sessions) do
					out[#out + 1] = { session_id = s.session_id, label = s.label }
				end
				return { sessions = out }, nil
			elseif method == "session.view" then
				if not is_attached(args.session_id) then
					return nil, "stream is not attached to session " .. tostring(args.session_id) .. " (status=409 code=conflict)"
				end
				local s = find_session(args.session_id)
				if not s then return nil, "session_not_found" end
				return {
					session_id = s.session_id,
					label = s.label,
					revision = 1,
					active_window_id = s.active_window_id or (s.windows[1] and s.windows[1].window_id) or nil,
					windows = s.windows,
				}, nil
			elseif method == "session.create" then
				created_seq = created_seq + 1
				local sid = "session:new-" .. tostring(created_seq)
				local wins = {}
				if args.initial_windows and #args.initial_windows > 0 then
					for idx, iw in ipairs(args.initial_windows) do
						wins[#wins + 1] = {
							window_id = "window:new-" .. tostring(created_seq) .. "-" .. tostring(idx),
							label = iw.window_label or "zsh",
							layers = { { kind = "tiled", blocks = { { block_id = "block:new-" .. tostring(created_seq), creator_name = "com.superlogical.terminal", flavor = "com.superlogical.terminal.shell", label = "zsh" } } } },
						}
					end
				end
				srv.sessions[#srv.sessions + 1] = { session_id = sid, label = args.label or "new", windows = wins }
				return { session_id = sid, initial_windows = wins }, nil
			elseif method == "session.destroy" then
				local _, idx = find_session(args.session_id)
				if not idx then return nil, "session_not_found" end
				table.remove(srv.sessions, idx)
				return {}, nil
			elseif method == "session.move" then
				if not is_attached(args.session_id) then
					return nil, "stream is not attached to session " .. tostring(args.session_id) .. " (status=409 code=conflict)"
				end
				local s, idx = find_session(args.session_id)
				if not s then return nil, "session_not_found" end
				table.remove(srv.sessions, idx)
				if args.before_session_id then
					local _, bidx = find_session(args.before_session_id)
					if not bidx then return nil, "session_not_found" end
					table.insert(srv.sessions, bidx, s)
				else
					srv.sessions[#srv.sessions + 1] = s
				end
				return {}, nil
			elseif method == "session.move_window" then
				local s = find_session(args.session_id)
				if not s then return nil, "session_not_found" end
				local w, idx = find_window(s, args.window_id)
				if not w then return nil, "not_found" end
				table.remove(s.windows, idx)
				if args.before_window_id then
					local _, bidx = find_window(s, args.before_window_id)
					if not bidx then return nil, "not_found" end
					table.insert(s.windows, bidx, w)
				else
					s.windows[#s.windows + 1] = w
				end
				return { revision = 2 }, nil
			elseif method == "session.transfer_window" then
				local src = find_session(args.session_id)
				local dst = find_session(args.to_session_id)
				if not src or not dst then return nil, "session_not_found" end
				local w, idx = find_window(src, args.window_id)
				if not w then return nil, "not_found" end
				table.remove(src.windows, idx)
				dst.windows[#dst.windows + 1] = w
				if args.focus then dst.active_window_id = w.window_id end
				return { revision = 2, to_revision = 2 }, nil
			elseif method == "session.close_window" then
				local s = find_session(args.session_id)
				if not s then return nil, "session_not_found" end
				local _, idx = find_window(s, args.window_id)
				if not idx then return nil, "not_found" end
				table.remove(s.windows, idx)
				return { revision = 2 }, nil
			elseif method == "session.set_window_label" then
				local s = find_session(args.session_id)
				local w = s and find_window(s, args.window_id)
				if not w then return nil, "not_found" end
				w.label = args.label
				return { revision = 2 }, nil
			elseif method == "session.attach" then
				if args.session_id then attached[args.session_id] = true end
				return {}, nil
			end
			return nil, "unknown_method: " .. tostring(method)
		end

		api.session = setmetatable({}, {
			__index = function(_, name)
				return function(args)
					return api.call("session." .. name, args)
				end
			end,
		})

		api.block = {
			call = function(creator, method, args)
				calls[#calls + 1] = { server = server_label, creator = creator, method = method, args = args }
				if srv.offline then return nil, "host offline" end
				local bdata = srv.blocks and srv.blocks[args.block_id] or {}
				if method == "program_status" then
					return { records = bdata.records or {} }, nil
				elseif method == "pwd" then
					return { pwd = bdata.pwd }, nil
				elseif method == "process" then
					return { last_exit = bdata.last_exit, foreground = bdata.foreground }, nil
				elseif method == "title" then
					return { title = bdata.title or "" }, nil
				end
				return {}, nil
			end,
		}
		return api
	end

	local current_label = seed.current_server or "This Mac"
	local current_api = make_server_api(current_label)
	local other_labels = {}
	for k, _ in pairs(servers_data) do
		if k ~= current_label then other_labels[#other_labels + 1] = k end
	end
	table.sort(other_labels)

	local fake = {
		call = current_api.call,
		session = current_api.session,
		block = current_api.block,
		servers = function() return other_labels end,
		server = function(label) return make_server_api(label) end,
		client = {
			queue = function(name, args)
				queued[#queued + 1] = { name = name, args = args }
			end,
		},
		ui = {
			pick = function(opts)
				pick_i = pick_i + 1
				local ans = pick_queue[pick_i]
				if type(ans) == "function" then return ans(opts) end
				return ans, ans == nil and "cancelled" or nil
			end,
			input = function(opts)
				input_i = input_i + 1
				local ans = input_queue[input_i]
				if type(ans) == "function" then return ans(opts) end
				return ans, ans == nil and "cancelled" or nil
			end,
		},
		log = function() end,
		_calls = calls,
		_queued = queued,
	}
	return fake
end

local function make_block(id)
	return { block_id = id, creator_name = "com.superlogical.terminal", flavor = "com.superlogical.terminal.shell", label = id }
end

function M.run(T)
	local actions = require("session_sidebar.lib.actions")

	T.test("actions", "local toggle_pin creates ★ Pinned at index 1, transfers live tab, and unpin restores origin and cleans empty ★ Pinned", function()
		local state_path = "/tmp/rex-actions-pin-" .. tostring(os.time()) .. "-" .. tostring(math.random(100000)) .. ".json"
		local servers = {
			["This Mac"] = {
				host_id = "host-mac",
				sessions = {
					{
						session_id = "s:plat", label = "platform", active_window_id = "w:api",
						windows = {
							{ window_id = "w:api", label = "API fix", layers = { { kind = "tiled", blocks = { make_block("b:api") } } } },
							{ window_id = "w:sh", label = "Shell", layers = { { kind = "tiled", blocks = { make_block("b:sh") } } } },
						},
					},
				},
				blocks = {
					["b:api"] = { records = { { state = "blocked", msg = "Approve?", updated_at = "2026-12-05T12:00:00Z" } } },
				},
			},
		}
		local fake = make_fake_rex({ servers = servers })
		local handler = actions.new(fake, { state_path = state_path, local_host_label = "This Mac", pinned_label = "★ Pinned" })

		-- Pin API fix -> creates ★ Pinned at position 1 and transfers w:api
		local pin_res = handler.toggle_pin({ session_id = "s:plat", block_id = "b:api" }, {})
		T.assert_eq(pin_res.action, "pinned")
		T.assert_eq(servers["This Mac"].sessions[1].label, "★ Pinned", "★ Pinned moved to index 1")
		T.assert_eq(#servers["This Mac"].sessions[1].windows, 1)
		T.assert_eq(servers["This Mac"].sessions[1].windows[1].window_id, "w:api")
		T.assert_eq(#servers["This Mac"].sessions[2].windows, 1, "platform now has 1 remaining tab")

		-- Unpin API fix -> transfers back to platform and destroys empty ★ Pinned
		local pinned_sid = servers["This Mac"].sessions[1].session_id
		local unpin_res = handler.toggle_pin({ session_id = pinned_sid, block_id = "b:api" }, {})
		T.assert_eq(unpin_res.action, "unpinned")
		T.assert_eq(#servers["This Mac"].sessions, 1, "empty ★ Pinned session cleaned up")
		T.assert_eq(servers["This Mac"].sessions[1].session_id, "s:plat")
		T.assert_eq(#servers["This Mac"].sessions[1].windows, 2, "w:api restored to platform")

		os.remove(state_path)
	end)

	T.test("actions", "remote toggle_pin persists cross-host pin without creating remote ★ Pinned session", function()
		local state_path = "/tmp/rex-actions-rpin-" .. tostring(os.time()) .. "-" .. tostring(math.random(100000)) .. ".json"
		local servers = {
			["build-box"] = {
				host_id = "host-build",
				sessions = {
					{
						session_id = "s:ci", label = "platform", active_window_id = "w:ci",
						windows = { { window_id = "w:ci", label = "CI migration", layers = { { kind = "tiled", blocks = { make_block("b:ci") } } } } },
					},
				},
				blocks = { ["b:ci"] = { records = { { state = "error", msg = "3 failed", updated_at = "2026-12-05T12:00:00Z" } } } },
			},
		}
		local fake = make_fake_rex({ current_server = "build-box", servers = servers })
		local handler = actions.new(fake, { state_path = state_path })

		local res = handler.toggle_pin({ server = "build-box", session_id = "s:ci", block_id = "b:ci" }, {})
		T.assert_eq(res.action, "pinned_remote")
		T.assert_eq(#servers["build-box"].sessions, 1, "does not split remote host sessions")

		local res2 = handler.toggle_pin({ server = "build-box", session_id = "s:ci", block_id = "b:ci" }, {})
		T.assert_eq(res2.action, "unpinned_remote")
		os.remove(state_path)
	end)

	T.test("actions", "next_waiting and prev_waiting cycle oldest-first across local and remote servers", function()
		local state_path = "/tmp/rex-actions-wait-" .. tostring(os.time()) .. "-" .. tostring(math.random(100000)) .. ".json"
		local servers = {
			["This Mac"] = {
				host_id = "host-mac",
				sessions = {
					{
						session_id = "s:mac", label = "platform", active_window_id = "w:new",
						windows = { { window_id = "w:new", label = "Newer Wait", layers = { { kind = "tiled", blocks = { make_block("b:new") } } } } },
					},
				},
				blocks = { ["b:new"] = { records = { { state = "blocked", msg = "Q2", updated_at = "2026-12-05T12:05:00Z" } } } },
			},
			["build-box"] = {
				host_id = "host-build",
				sessions = {
					{
						session_id = "s:ci", label = "ci", active_window_id = "w:old",
						windows = { { window_id = "w:old", label = "Older Wait", layers = { { kind = "tiled", blocks = { make_block("b:old") } } } } },
					},
				},
				blocks = { ["b:old"] = { records = { { state = "blocked", msg = "Q1", updated_at = "2026-12-05T12:01:00Z" } } } },
			},
		}
		local fake = make_fake_rex({ servers = servers })
		local handler = actions.new(fake, { state_path = state_path })

		local r1 = handler.next_waiting({ session_id = "s:mac" }, {})
		T.assert_eq(r1.window_id, "w:old", "jumps to oldest blocked tab across hosts first")
		T.assert_eq(fake._queued[1].name, "session.select")
		T.assert_eq(fake._queued[1].args.window_id, "w:old")

		local r2 = handler.next_waiting({ session_id = "s:ci" }, {})
		T.assert_eq(r2.window_id, "w:new", "second call steps to next blocked tab")

		local r3 = handler.prev_waiting({ session_id = "s:mac" }, {})
		T.assert_eq(r3.window_id, "w:old", "prev_waiting steps backward cleanly")
		os.remove(state_path)
	end)

	T.test("actions", "sort reorders real Rex sessions and tabs via session.move and session.move_window", function()
		local state_path = "/tmp/rex-actions-sort-" .. tostring(os.time()) .. "-" .. tostring(math.random(100000)) .. ".json"
		local servers = {
			["This Mac"] = {
				host_id = "host-mac",
				sessions = {
					{ session_id = "s:z", label = "zebra", windows = {
						{ window_id = "w:b", label = "Beta", layers = { { kind = "tiled", blocks = { make_block("b:b") } } } },
						{ window_id = "w:a", label = "Alpha", layers = { { kind = "tiled", blocks = { make_block("b:a") } } } },
					} },
					{ session_id = "s:a", label = "alpha", windows = {
						{ window_id = "w:1", label = "One", layers = { { kind = "tiled", blocks = { make_block("b:1") } } } },
					} },
				},
				blocks = {},
			},
		}
		local fake = make_fake_rex({ servers = servers })
		local handler = actions.new(fake, { state_path = state_path })

		handler.sort({ session_id = "s:z" }, { mode = "sessions_name" })
		T.assert_eq(servers["This Mac"].sessions[1].session_id, "s:a", "sessions sorted A-Z")

		handler.sort({ session_id = "s:z" }, { mode = "windows_name" })
		T.assert_eq(servers["This Mac"].sessions[2].windows[1].window_id, "w:a", "windows sorted A-Z")
		os.remove(state_path)
	end)

	T.test("actions", "guarded close_others asks rex.ui.pick on blocked sibling and respects cancel vs confirm", function()
		local state_path = "/tmp/rex-actions-close-" .. tostring(os.time()) .. "-" .. tostring(math.random(100000)) .. ".json"
		local servers = {
			["This Mac"] = {
				host_id = "host-mac",
				sessions = {
					{
						session_id = "s:plat", label = "platform", active_window_id = "w:cur",
						windows = {
							{ window_id = "w:cur", label = "Current", layers = { { kind = "tiled", blocks = { make_block("b:cur") } } } },
							{ window_id = "w:wait", label = "Waiting Agent", layers = { { kind = "tiled", blocks = { make_block("b:wait") } } } },
						},
					},
				},
				blocks = { ["b:wait"] = { records = { { state = "blocked", msg = "Need approval", updated_at = "2026-12-05T12:00:00Z" } } } },
			},
		}
		-- First run: cancel -> keeps both tabs
		local fake1 = make_fake_rex({ servers = servers, pick_answers = { "cancel" } })
		local h1 = actions.new(fake1, { state_path = state_path })
		local r1 = h1.close_others({ session_id = "s:plat", block_id = "b:cur" }, {})
		T.assert_eq(r1.closed, 0)
		T.assert_eq(#servers["This Mac"].sessions[1].windows, 2)

		-- Second run: confirm -> closes waiting sibling
		local fake2 = make_fake_rex({ servers = servers, pick_answers = { "confirm" } })
		local h2 = actions.new(fake2, { state_path = state_path })
		local r2 = h2.close_others({ session_id = "s:plat", block_id = "b:cur" }, {})
		T.assert_eq(r2.closed, 1)
		T.assert_eq(#servers["This Mac"].sessions[1].windows, 1)
		os.remove(state_path)
	end)

	T.test("actions", "filter multiple=true updates persisted filters and chains into switcher; rename_tab and new_session use rex.ui.input", function()
		local state_path = "/tmp/rex-actions-misc-" .. tostring(os.time()) .. "-" .. tostring(math.random(100000)) .. ".json"
		local servers = {
			["This Mac"] = {
				host_id = "host-mac",
				sessions = {
					{
						session_id = "s:plat", label = "platform", active_window_id = "w:1",
						windows = { { window_id = "w:1", label = "Old Title", layers = { { kind = "tiled", blocks = { make_block("b:1") } } } } },
					},
				},
				blocks = { ["b:1"] = { records = { { state = "blocked", msg = "Q", updated_at = "2026-12-05T12:00:00Z" } } } },
			},
		}
		local saw_multiple = false
		local fake = make_fake_rex({
			servers = servers,
			pick_answers = {
				function(opts)
					saw_multiple = (opts.multiple == true)
					return { "status:blocked" }
				end,
				function(opts)
					return opts.items[1] and opts.items[1].id or nil
				end,
			},
			input_answers = { "Renamed Tab", "billing-refactor" },
		})
		local h = actions.new(fake, { state_path = state_path })

		h.filter({ session_id = "s:plat" }, {})
		T.assert_true(saw_multiple, "filter uses rex.ui.pick{ multiple = true }")
		T.assert_eq(fake._queued[1].name, "session.select", "filter chains cleanly into switcher jump")

		h.rename_tab({ session_id = "s:plat", block_id = "b:1" }, {})
		T.assert_eq(servers["This Mac"].sessions[1].windows[1].label, "Renamed Tab")

		local created = h.new_session({ session_id = "s:plat" }, {})
		T.assert_eq(created.label, "billing-refactor")
		T.assert_eq(#servers["This Mac"].sessions, 2)

		local reset_res = h.reset_filters()
		T.assert_true(reset_res.reset == true, "reset_filters clears saved filters")
		os.remove(state_path)
	end)

	T.test("actions", "move_tab transfers live tab to another same-host session and clears stale pin origin", function()
		local state_path = "/tmp/rex-actions-move-" .. tostring(os.time()) .. "-" .. tostring(math.random(100000)) .. ".json"
		local servers = {
			["This Mac"] = {
				host_id = "host-mac",
				sessions = {
					{
						session_id = "s:a", label = "alpha", active_window_id = "w:1",
						windows = { { window_id = "w:1", label = "One", layers = { { kind = "tiled", blocks = { make_block("b:1") } } } } },
					},
					{
						session_id = "s:b", label = "beta", active_window_id = "w:2",
						windows = { { window_id = "w:2", label = "Two", layers = { { kind = "tiled", blocks = { make_block("b:2") } } } } },
					},
				},
				blocks = {},
			},
		}
		local fake = make_fake_rex({ servers = servers, pick_answers = { "s:b" } })
		local h = actions.new(fake, { state_path = state_path })
		local res = h.move_tab({ session_id = "s:a", block_id = "b:1" }, {})
		T.assert_true(res.moved == true)
		T.assert_eq(res.to_session_id, "s:b")
		T.assert_eq(#servers["This Mac"].sessions[1].windows, 0)
		T.assert_eq(#servers["This Mac"].sessions[2].windows, 2)
		T.assert_eq(fake._queued[1].name, "session.select")
		os.remove(state_path)
	end)

	T.test("actions", "setup() registers all 11 actions, zero-conflict ctrl+alt defaults, and exclusive sidebar key mode", function()
		local reg_actions = {}
		local reg_binds = {}
		local reg_modes = {}
		local stub_rex = {
			action = function(spec) reg_actions[spec.name] = spec end,
			bind = function(k, a, args) reg_binds[k] = { action = a, args = args } end,
			mode = function(name, opts) reg_modes[name] = opts end,
		}
		local ss = require("session_sidebar")
		ss.setup({ rex = stub_rex })

		local action_count = 0
		for name, spec in pairs(reg_actions) do
			action_count = action_count + 1
			T.assert_true(name:find("%.") == nil, "custom action names must not contain dots: " .. name)
			T.assert_eq(spec.category, "Session Sidebar")
		end
		T.assert_eq(action_count, 11, "11 Session Sidebar actions registered")
		T.assert_true(reg_modes["sidebar"] ~= nil and reg_modes["sidebar"].exclusive == true, "exclusive sidebar mode registered")
		T.assert_eq(reg_binds["ctrl+alt+k"].action, "session_sidebar_switcher")
		T.assert_eq(reg_binds["ctrl+alt+space"].action, "client.mode.enter")
		T.assert_eq(reg_binds["sidebar/e"].action, "client.sidebar.activity.toggle")
	end)
end

return M
