local M = {}

function M.run(T)
	local status = require("session_sidebar.lib.status")

	T.test("status", "parses RFC 3339 timestamps with Z, positive/negative offsets, and fractional seconds", function()
		local utc = status.parse_rfc3339("2026-12-05T12:00:00Z")
		local plus1 = status.parse_rfc3339("2026-12-05T13:00:00.663884+01:00")
		local minus5 = status.parse_rfc3339("2026-12-05T07:00:00-05:00")
		T.assert_true(type(utc) == "number", "utc parsed")
		T.assert_eq(plus1, utc, "+01:00 matches UTC")
		T.assert_eq(minus5, utc, "-05:00 matches UTC")
		T.assert_eq(status.parse_rfc3339("not-a-timestamp"), nil, "invalid timestamp yields nil")
		T.assert_eq(status.parse_rfc3339(nil), nil, "nil yields nil")
	end)

	T.test("status", "formats compact ages cleanly without fabricating unknown ages", function()
		local now = 1796486400
		T.assert_eq(status.format_age(now - 12, now), "now")
		T.assert_eq(status.format_age(now - 120, now), "2m")
		T.assert_eq(status.format_age(now - 7200, now), "2h")
		T.assert_eq(status.format_age(now - 172800, now), "2d")
		T.assert_eq(status.format_age(nil, now), "")
	end)

	T.test("status", "derives OSC 7501 status by fixed urgency order and falls back to non-zero last_exit", function()
		local res = status.derive_block({
			{ state = "working", app = "codex", msg = "running", updated_at = "2026-12-05T12:00:00Z" },
			{ state = "blocked", kind = "permission", effective_app = "claude", msg = "Approve deploy?", updated_at = "2026-12-05T11:58:00Z" },
		}, nil)
		T.assert_eq(res.state, "blocked")
		T.assert_eq(res.kind, "permission")
		T.assert_eq(res.app, "claude")
		T.assert_eq(res.msg, "Approve deploy?")

		-- Unknown OSC 7501 state treated as idle per Rex schema
		local unk = status.derive_block({
			{ state = "future_state", app = "tool", updated_at = "2026-12-05T12:00:00Z" },
		}, nil)
		T.assert_eq(unk.state, "idle")

		-- Non-zero exit code without records becomes error
		local exited = status.derive_block({}, { exit_code = 1, error = "exit status 1" })
		T.assert_eq(exited.state, "error")
		T.assert_eq(exited.msg, "exit status 1")

		-- Empty records and running process becomes none
		local plain = status.derive_block({}, nil)
		T.assert_eq(plain.state, "none")
	end)

	T.test("status", "aggregates multi-pane window by highest urgency and orders waiting queue oldest-first", function()
		local agg = status.aggregate_window({
			{ state = "done", msg = "finished", updated_at_epoch = 200 },
			{ state = "error", msg = "3 failed", updated_at_epoch = 180 },
			{ state = "working", msg = "compiling", updated_at_epoch = 210 },
		})
		T.assert_eq(agg.state, "error")
		T.assert_eq(agg.msg, "3 failed")

		local q = status.waiting_queue({
			{ host = "mac", session_label = "docs", window_id = "w2", status = { state = "blocked", updated_at_epoch = 200 } },
			{ host = "build", session_label = "ci", window_id = "w3", status = { state = "error", updated_at_epoch = 100 } },
			{ host = "mac", session_label = "api", window_id = "w1", status = { state = "blocked", updated_at_epoch = 150 } },
			{ host = "mac", session_label = "shell", window_id = "w4", status = { state = "working", updated_at_epoch = 50 } },
		})
		T.assert_eq(#q, 3, "only blocked and error enter waiting queue")
		T.assert_eq(q[1].window_id, "w1", "oldest blocked comes first")
		T.assert_eq(q[2].window_id, "w2", "newer blocked comes second")
		T.assert_eq(q[3].window_id, "w3", "error comes after blocked")
	end)
end

return M
