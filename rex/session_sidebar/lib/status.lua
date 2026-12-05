-- Pure Lua 5.1 OSC 7501 status derivation, RFC 3339 timestamp parsing,
-- compact age formatting, multi-pane aggregation, and waiting-queue sorting.

local M = {}

M.STATUS_ORDER = { "blocked", "error", "working", "done", "idle", "none" }

M.STATUS_RANK = {}
for i, name in ipairs(M.STATUS_ORDER) do
	M.STATUS_RANK[name] = i
end

M.STATUS_LABEL = {
	blocked = "Blocked",
	error   = "Failed",
	working = "Working",
	done    = "Done",
	idle    = "Idle",
	none    = "No status",
}

local KNOWN_STATES = {
	blocked = true,
	error   = true,
	working = true,
	done    = true,
	idle    = true,
}

-- Timezone-independent days since 1970-01-01 (Howard Hinnant civil-from-days inverse).
local function days_from_civil(y, m, d)
	if m <= 2 then
		y = y - 1
	end
	local era = math.floor(y / 400)
	local yoe = y - era * 400
	local mp = m > 2 and (m - 3) or (m + 9)
	local doy = math.floor((153 * mp + 2) / 5) + d - 1
	local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
	return era * 146097 + doe - 719468
end

-- Parses an RFC 3339 timestamp (e.g. "2026-12-05T13:00:00.663884+01:00" or "...Z")
-- into integer UTC Unix epoch seconds, or nil on invalid input.
function M.parse_rfc3339(str)
	if type(str) ~= "string" or #str < 20 then
		return nil
	end
	local y, mo, d, h, mi, s, rest = str:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)[Tt ](%d%d):(%d%d):(%d%d)(.*)$")
	if not y then
		return nil
	end
	y, mo, d = tonumber(y), tonumber(mo), tonumber(d)
	h, mi, s = tonumber(h), tonumber(mi), tonumber(s)
	if mo < 1 or mo > 12 or d < 1 or d > 31 or h > 23 or mi > 59 or s > 60 then
		return nil
	end

	-- Strip optional fractional seconds (e.g. ".663884").
	rest = rest:gsub("^%.%d+", "")

	local tz_offset = 0
	if rest == "Z" or rest == "z" then
		tz_offset = 0
	else
		local sign, tzh, tzm = rest:match("^([%+%-])(%d%d):?(%d%d)$")
		if not sign then
			return nil
		end
		tz_offset = (tonumber(tzh) * 3600) + (tonumber(tzm) * 60)
		if sign == "-" then
			tz_offset = -tz_offset
		end
	end

	local days = days_from_civil(y, mo, d)
	return days * 86400 + h * 3600 + mi * 60 + s - tz_offset
end

function M.format_age(epoch_s, now_s)
	if type(epoch_s) ~= "number" or epoch_s <= 0 then
		return ""
	end
	now_s = type(now_s) == "number" and now_s or os.time()
	local delta = now_s - epoch_s
	if delta < 60 then
		return "now"
	elseif delta < 3600 then
		return tostring(math.floor(delta / 60)) .. "m"
	elseif delta < 86400 then
		return tostring(math.floor(delta / 3600)) .. "h"
	else
		return tostring(math.floor(delta / 86400)) .. "d"
	end
end

function M.sanitize_line(text)
	if type(text) ~= "string" then
		return ""
	end
	local s = text:gsub("[\r\n\t]+", " "):gsub("%s+", " ")
	s = s:gsub("^%s+", ""):gsub("%s+$", "")
	return s
end

-- Normalizes one Rex OSC 7501 state string per Rex's program_status schema
-- ("Treat a value you don't know as 'idle'").
function M.normalize_osc_state(state)
	if KNOWN_STATES[state] then
		return state
	end
	return "idle"
end

-- Derives a single terminal block's status from Rex's program_status records and
-- optional process.last_exit metadata.
function M.derive_block(records, last_exit)
	local best = nil

	if type(records) == "table" and #records > 0 then
		for _, rec in ipairs(records) do
			if type(rec) == "table" and type(rec.state) == "string" then
				local st = M.normalize_osc_state(rec.state)
				local rank = M.STATUS_RANK[st] or M.STATUS_RANK.idle
				local epoch = M.parse_rfc3339(rec.updated_at)
				local cand = {
					state = st,
					kind = type(rec.kind) == "string" and rec.kind or nil,
					app = (type(rec.effective_app) == "string" and rec.effective_app ~= "" and rec.effective_app)
						or (type(rec.app) == "string" and rec.app ~= "" and rec.app)
						or (type(rec.owner) == "table" and type(rec.owner.name) == "string" and rec.owner.name)
						or nil,
					title = type(rec.title) == "string" and M.sanitize_line(rec.title) or "",
					msg = type(rec.msg) == "string" and M.sanitize_line(rec.msg) or "",
					updated_at_epoch = epoch,
				}
				if not best then
					best = cand
				else
					local best_rank = M.STATUS_RANK[best.state] or M.STATUS_RANK.none
					if rank < best_rank then
						best = cand
					elseif rank == best_rank then
						local ce = cand.updated_at_epoch or 0
						local be = best.updated_at_epoch or 0
						if ce > be then
							best = cand
						end
					end
				end
			end
		end
	end

	if best then
		return best
	end

	if type(last_exit) == "table" and type(last_exit.exit_code) == "number" and last_exit.exit_code ~= 0 then
		local msg = (type(last_exit.error) == "string" and last_exit.error ~= "" and M.sanitize_line(last_exit.error))
			or ("exit status " .. tostring(last_exit.exit_code))
		return {
			state = "error",
			kind = nil,
			app = nil,
			title = "",
			msg = msg,
			updated_at_epoch = nil,
		}
	end

	return {
		state = "none",
		kind = nil,
		app = nil,
		title = "",
		msg = "",
		updated_at_epoch = nil,
	}
end

-- Aggregates statuses across all terminal blocks inside a single Rex window (tab).
function M.aggregate_window(block_statuses)
	if type(block_statuses) ~= "table" or #block_statuses == 0 then
		return { state = "none", msg = "", title = "", updated_at_epoch = nil }
	end

	local best = nil
	for _, st in ipairs(block_statuses) do
		if type(st) == "table" and type(st.state) == "string" then
			local rank = M.STATUS_RANK[st.state] or M.STATUS_RANK.none
			if not best then
				best = st
			else
				local best_rank = M.STATUS_RANK[best.state] or M.STATUS_RANK.none
				if rank < best_rank then
					best = st
				elseif rank == best_rank then
					local se = st.updated_at_epoch
					local be = best.updated_at_epoch
					if st.state == "blocked" or st.state == "error" then
						-- Prefer oldest waiting/failed pane so waiting queue is deterministic.
						if se and (not be or se < be) then
							best = st
						end
					else
						if se and (not be or se > be) then
							best = st
						end
					end
				end
			end
		end
	end
	return best or { state = "none", msg = "", title = "", updated_at_epoch = nil }
end

-- Returns tabs needing attention (blocked first, then error), oldest updated_at first.
function M.waiting_queue(tabs)
	local q = {}
	for _, tab in ipairs(tabs or {}) do
		local st = tab.status and tab.status.state or "none"
		if st == "blocked" or st == "error" then
			q[#q + 1] = tab
		end
	end

	table.sort(q, function(a, b)
		local sa = a.status and a.status.state or "none"
		local sb = b.status and b.status.state or "none"
		if sa ~= sb then
			return (M.STATUS_RANK[sa] or 99) < (M.STATUS_RANK[sb] or 99)
		end
		local ea = a.status and a.status.updated_at_epoch or nil
		local eb = b.status and b.status.updated_at_epoch or nil
		if ea and eb and ea ~= eb then
			return ea < eb
		elseif ea and not eb then
			return true
		elseif eb and not ea then
			return false
		end
		local ka = (a.host or "") .. "|" .. (a.session_label or "") .. "|" .. (a.window_id or "")
		local kb = (b.host or "") .. "|" .. (b.session_label or "") .. "|" .. (b.window_id or "")
		return ka < kb
	end)

	return q
end

return M
