-- Schema v1 persistence for rex/session_sidebar.
-- Stores local ★ Pinned origin mappings, cross-host remote pins, and Switcher
-- filter selections in ~/.config/rex/session_sidebar_state.json.

local base = (...):match("^(.-)%.[^%.]+$") or "session_sidebar.lib"
local status = require(base .. ".status")
local json_fallback = require(base .. ".json_fallback")

local M = {}

local function get_codec(codec)
	if type(codec) == "table" and codec.encode and codec.decode then
		return codec
	end
	if type(_G.rex) == "table" and type(_G.rex.json) == "table" then
		return _G.rex.json
	end
	return json_fallback
end

function M.default_path()
	local xdg = os.getenv("XDG_CONFIG_HOME")
	if type(xdg) == "string" and xdg ~= "" then
		return xdg:gsub("/+$", "") .. "/rex/session_sidebar_state.json"
	end
	local home = os.getenv("HOME")
	if type(home) == "string" and home ~= "" then
		return home:gsub("/+$", "") .. "/.config/rex/session_sidebar_state.json"
	end
	local appdata = os.getenv("APPDATA")
	if type(appdata) == "string" and appdata ~= "" then
		return appdata:gsub("[/\\]+$", "") .. "\\rex\\session_sidebar_state.json"
	end
	return "session_sidebar_state.json"
end

function M.normalize(raw)
	local out = {
		schema = 1,
		pinned_session_id = nil,
		local_origins = {},
		remote_pins = {},
		filters = {
			hosts = {},
			statuses = {},
		},
		wait_index = 0,
	}
	if type(raw) ~= "table" then
		return out
	end

	if type(raw.pinned_session_id) == "string" and raw.pinned_session_id ~= "" then
		out.pinned_session_id = raw.pinned_session_id
	end

	if type(raw.local_origins) == "table" then
		for wid, rec in pairs(raw.local_origins) do
			if type(wid) == "string" and wid ~= "" and type(rec) == "table"
				and type(rec.session_id) == "string" and rec.session_id ~= ""
			then
				out.local_origins[wid] = {
					session_id = rec.session_id,
					session_label = type(rec.session_label) == "string" and rec.session_label or "",
					pinned_at = type(rec.pinned_at) == "number" and rec.pinned_at or 0,
				}
			end
		end
	end

	if type(raw.remote_pins) == "table" then
		local seen = {}
		for _, rec in ipairs(raw.remote_pins) do
			if type(rec) == "table"
				and type(rec.host) == "string" and rec.host ~= ""
				and type(rec.window_id) == "string" and rec.window_id ~= ""
			then
				local key = rec.host .. "|" .. rec.window_id
				if not seen[key] then
					seen[key] = true
					out.remote_pins[#out.remote_pins + 1] = {
						host = rec.host,
						session_id = type(rec.session_id) == "string" and rec.session_id or "",
						session_label = type(rec.session_label) == "string" and rec.session_label or "",
						window_id = rec.window_id,
						label = type(rec.label) == "string" and rec.label or rec.window_id,
						cwd = type(rec.cwd) == "string" and rec.cwd or "",
						msg = type(rec.msg) == "string" and rec.msg or "",
					}
				end
			end
		end
	end

	if type(raw.filters) == "table" then
		if type(raw.filters.hosts) == "table" then
			local seen = {}
			for _, h in ipairs(raw.filters.hosts) do
				if type(h) == "string" and h ~= "" and not seen[h] then
					seen[h] = true
					out.filters.hosts[#out.filters.hosts + 1] = h
				end
			end
		end
		if type(raw.filters.statuses) == "table" then
			local seen = {}
			for _, st in ipairs(raw.filters.statuses) do
				if type(st) == "string" and status.STATUS_RANK[st] ~= nil and not seen[st] then
					seen[st] = true
					out.filters.statuses[#out.filters.statuses + 1] = st
				end
			end
		end
	end

	if type(raw.wait_index) == "number" and raw.wait_index >= 0 then
		out.wait_index = math.floor(raw.wait_index)
	end

	return out
end

function M.load(path, codec)
	local p = path or M.default_path()
	local f = io.open(p, "r")
	if not f then
		return M.normalize(nil)
	end
	local content = f:read("*a")
	f:close()
	if not content or content == "" then
		return M.normalize(nil)
	end
	local c = get_codec(codec)
	local ok, decoded = pcall(c.decode, content)
	if not ok or type(decoded) ~= "table" then
		return M.normalize(nil)
	end
	return M.normalize(decoded)
end

function M.save(path, state, codec)
	local p = path or M.default_path()
	local norm = M.normalize(state)
	local c = get_codec(codec)
	local ok, encoded = pcall(c.encode, norm)
	if not ok or type(encoded) ~= "string" then
		return false, "json encode failed: " .. tostring(encoded)
	end

	local tmp = p .. ".tmp." .. tostring(os.time())
	local f, err = io.open(tmp, "w")
	if not f then
		-- Fall back to direct write if tmp path fails.
		local df, derr = io.open(p, "w")
		if not df then
			return false, "cannot write state file " .. p .. ": " .. tostring(derr or err)
		end
		df:write(encoded)
		df:close()
		return true, nil
	end
	f:write(encoded)
	f:close()
	local rok, rerr = os.rename(tmp, p)
	if not rok then
		os.remove(tmp)
		return false, "cannot rename state file: " .. tostring(rerr)
	end
	return true, nil
end

return M
