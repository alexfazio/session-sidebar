--!strict
-- Seam 2 black-box tests for PersistedStateV1 schema, sanitization, and JSON empty-array encoding.

local harness = require("./harness")
local persistence = require("../tern/lib/persistence")

local cases: { harness.TestCase } = {
	{
		-- Catches user-visible bug: empty pins, selected_hosts, or statuses serialize as JSON `{}` instead of `[]` in tern.kv.
		name = "empty list fields serialize as JSON [] when tagged with array_tag",
		fn = function()
			local tjson = harness.new_tern_json()
			local state = persistence.default_state()
			state.defaults.statuses = {}

			local serialized = persistence.serialize(state, tjson.array_tag)
			local encoded = tjson.encode(serialized)

			harness.assert_true(
				string.find(encoded, '"pins":%[%]') ~= nil,
				"expected empty pins to encode as [] in: " .. encoded
			)
			harness.assert_true(
				string.find(encoded, '"selected_hosts":%[%]') ~= nil,
				"expected empty selected_hosts to encode as [] in: " .. encoded
			)
			harness.assert_true(
				string.find(encoded, '"statuses":%[%]') ~= nil,
				"expected empty statuses to encode as [] in: " .. encoded
			)

			-- Decoded output must be valid JSON round-tripping through load()
			local decoded = tjson.decode(encoded)
			local reloaded = persistence.load(decoded)
			harness.assert_eq(#reloaded.pins, 0, "reloaded pins should remain empty")
			harness.assert_eq(#reloaded.defaults.selected_hosts, 0, "reloaded selected_hosts should remain empty")
			harness.assert_eq(#reloaded.defaults.statuses, 0, "reloaded empty statuses should remain empty")
		end,
	},
	{
		-- Catches user-visible bug: window-local packed slot numbers (TabInfo.id, pane, session id) leak into tern.kv.
		name = "window-local packed slot IDs are stripped and never persisted",
		fn = function()
			local tjson = harness.new_tern_json()
			local raw_with_slots = {
				schema = 1,
				tab_id = 8589934593,
				session_id = 4294967297,
				pins = {
					{
						id = "pin-1",
						tab_id = 8589934593,
						pane = 12884901889,
						key = {
							host_name = "build-box",
							session_name = "Platform",
							tab_name = "API fix",
							fallback_title = "API fix",
							fallback_cwd = "/srv/platform",
							fallback_program = "omp",
							tab_id = 8589934593,
							pane = 12884901889,
							session = 4294967297,
							slot = 2,
						},
					},
				},
			}

			local loaded = persistence.load(raw_with_slots)
			local serialized = persistence.serialize(loaded, tjson.array_tag)
			local encoded = tjson.encode(serialized)

			harness.assert_true(string.find(encoded, "8589934593") == nil, "tab slot id must not be serialized: " .. encoded)
			harness.assert_true(string.find(encoded, "12884901889") == nil, "pane slot id must not be serialized: " .. encoded)
			harness.assert_true(string.find(encoded, "4294967297") == nil, "session slot id must not be serialized: " .. encoded)
			harness.assert_true(string.find(encoded, '"slot"') == nil, "slot key must not be serialized: " .. encoded)
			harness.assert_eq(#serialized.pins, 1, "valid pin should be preserved")
			harness.assert_eq(serialized.pins[1].key.host_name, "build-box", "host_name preserved")
			harness.assert_eq(serialized.pins[1].key.session_name, "Platform", "session_name preserved")
			harness.assert_eq(serialized.pins[1].key.tab_name, "API fix", "tab_name preserved")
		end,
	},
	{
		-- Catches user-visible bug: missing, corrupted, or partial kv.json breaks startup or drops valid persisted settings.
		name = "load normalizes missing and invalid fields while preserving valid schema v1 data",
		fn = function()
			local fresh = persistence.load(nil)
			harness.assert_eq(fresh.schema, 1, "default schema is 1")
			harness.assert_eq(fresh.layer2_enabled, true, "layer2_enabled defaults to true")
			harness.assert_eq(fresh.onboarding_shown, false, "onboarding_shown defaults to false")
			harness.assert_eq(fresh.pinned_collapsed, false, "pinned_collapsed defaults to false")
			harness.assert_eq(fresh.defaults.group_by, "host", "group_by defaults to host")
			harness.assert_eq(fresh.defaults.sort_by, "manual", "sort_by defaults to manual")
			harness.assert_eq(fresh.defaults.hosts_mode, "all", "hosts_mode defaults to all")
			harness.assert_deep_eq(
				fresh.defaults.statuses,
				{ "needs", "failed", "done", "working", "idle", "other" },
				"all 6 statuses enabled by default"
			)

			local partial = persistence.load({
				schema = 1,
				onboarding_shown = true,
				layer2_enabled = false,
				pinned_collapsed = true,
				defaults = {
					group_by = "not-a-group",
					sort_by = "name",
					hosts_mode = "custom",
					selected_hosts = { "local", 123, "build-box" },
					statuses = { "needs", "bogus", "failed", "needs" },
				},
				unseen_status = {
					["k1"] = "done",
					["k2"] = "failed",
					["k3"] = "working",
				},
				state_changed_epoch_ms = {
					["k1"] = 1700000000000,
					["k2"] = "not-a-number",
				},
				pins = {
					{ id = "", key = { host_name = "local", session_name = "s" } },
					{
						id = "p1",
						key = {
							host_name = "local",
							session_name = "Docs",
							tab_name = nil,
							fallback_title = "README.md",
							fallback_cwd = "/repo",
							fallback_program = "zsh",
						},
					},
				},
			})

			harness.assert_eq(partial.onboarding_shown, true, "onboarding_shown preserved")
			harness.assert_eq(partial.layer2_enabled, false, "layer2_enabled=false preserved")
			harness.assert_eq(partial.pinned_collapsed, true, "pinned_collapsed preserved")
			harness.assert_eq(partial.defaults.group_by, "host", "invalid group_by falls back to host")
			harness.assert_eq(partial.defaults.sort_by, "name", "valid sort_by preserved")
			harness.assert_eq(partial.defaults.hosts_mode, "custom", "valid hosts_mode preserved")
			harness.assert_deep_eq(partial.defaults.selected_hosts, { "local", "build-box" }, "non-string hosts dropped")
			harness.assert_deep_eq(partial.defaults.statuses, { "needs", "failed" }, "invalid and duplicate statuses dropped")
			harness.assert_eq(partial.unseen_status["k1"], "done", "done unseen preserved")
			harness.assert_eq(partial.unseen_status["k2"], "failed", "failed unseen preserved")
			harness.assert_eq(partial.unseen_status["k3"], nil, "invalid unseen status dropped")
			harness.assert_eq(partial.state_changed_epoch_ms["k1"], 1700000000000, "numeric timestamp preserved")
			harness.assert_eq(partial.state_changed_epoch_ms["k2"], nil, "non-numeric timestamp dropped")
			harness.assert_eq(#partial.pins, 1, "invalid empty-id pin dropped, valid pin kept")
			harness.assert_eq(partial.pins[1].key.tab_name, nil, "nil tab_name preserved")
		end,
	},
	{
		-- Catches user-visible bug: per-window view mutations corrupt shared defaults or persist search text.
		name = "default_window_view copies persisted defaults with empty non-persisted search",
		fn = function()
			local persisted = persistence.default_state()
			persisted.defaults.group_by = "group"
			persisted.defaults.sort_by = "state_age"
			persisted.defaults.hosts_mode = "custom"
			persisted.defaults.selected_hosts = { "local" }
			persisted.defaults.statuses = { "needs", "failed" }

			local view = persistence.default_window_view(persisted)
			harness.assert_eq(view.group_by, "group", "window view inherits group_by")
			harness.assert_eq(view.sort_by, "state_age", "window view inherits sort_by")
			harness.assert_eq(view.hosts_mode, "custom", "window view inherits hosts_mode")
			harness.assert_eq(view.search_query, "", "window view starts with empty search query")

			-- Mutating window view tables must not mutate persisted defaults
			table.insert(view.selected_hosts, "remote")
			table.insert(view.statuses, "done")
			harness.assert_deep_eq(persisted.defaults.selected_hosts, { "local" }, "persisted selected_hosts unchanged")
			harness.assert_deep_eq(persisted.defaults.statuses, { "needs", "failed" }, "persisted statuses unchanged")
		end,
	},
}

return cases
