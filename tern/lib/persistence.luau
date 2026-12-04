--!strict
-- PersistedStateV1 defaults, strict sanitization/load, and array-tagged serialization.
-- Pure Luau module (zero tern.* or cx.* calls).

local types = require("./types")

type GroupBy = types.GroupBy
type SortBy = types.SortBy
type HostsMode = types.HostsMode
type StatusKey = types.StatusKey
type UnseenStatus = types.UnseenStatus
type CompositeTabKey = types.CompositeTabKey
type PinEntry = types.PinEntry
type ViewDefaults = types.ViewDefaults
type PersistedStateV1 = types.PersistedStateV1
type WindowViewState = types.WindowViewState
type ArrayTagger = types.ArrayTagger

local M = {}

M.SCHEMA_VERSION = 1
M.KV_STATE_KEY = "state_v1"

local ALL_STATUSES: { StatusKey } = {
	"needs",
	"failed",
	"done",
	"working",
	"idle",
	"other",
}

local VALID_STATUS_SET: { [string]: StatusKey } = {
	needs = "needs",
	failed = "failed",
	done = "done",
	working = "working",
	idle = "idle",
	other = "other",
}

local VALID_GROUP_BY: { [string]: GroupBy } = {
	host = "host",
	group = "group",
	status = "status",
}

local VALID_SORT_BY: { [string]: SortBy } = {
	manual = "manual",
	state_age = "state_age",
	name = "name",
}

local VALID_HOSTS_MODE: { [string]: HostsMode } = {
	all = "all",
	online = "online",
	custom = "custom",
}

local function copy_statuses(source: { StatusKey }): { StatusKey }
	local out: { StatusKey } = {}
	for _, s in source do
		table.insert(out, s)
	end
	return out
end

local function copy_strings(source: { string }): { string }
	local out: { string } = {}
	for _, s in source do
		table.insert(out, s)
	end
	return out
end

local function copy_composite_key(key: CompositeTabKey): CompositeTabKey
	local tab_name: string? = nil
	if type(key.tab_name) == "string" and key.tab_name ~= "" then
		tab_name = key.tab_name
	end
	return {
		host_name = key.host_name,
		session_name = key.session_name,
		tab_name = tab_name,
		fallback_title = key.fallback_title,
		fallback_cwd = key.fallback_cwd,
		fallback_program = key.fallback_program,
	}
end

local function sanitize_composite_key(raw: any): CompositeTabKey?
	if type(raw) ~= "table" then
		return nil
	end
	local tbl = raw :: { [any]: any }
	if type(tbl.host_name) ~= "string" or tbl.host_name == "" then
		return nil
	end
	if type(tbl.session_name) ~= "string" or tbl.session_name == "" then
		return nil
	end
	local tab_name: string? = nil
	if type(tbl.tab_name) == "string" and tbl.tab_name ~= "" then
		tab_name = tbl.tab_name
	end
	return {
		host_name = tbl.host_name,
		session_name = tbl.session_name,
		tab_name = tab_name,
		fallback_title = if type(tbl.fallback_title) == "string" then tbl.fallback_title else "",
		fallback_cwd = if type(tbl.fallback_cwd) == "string" then tbl.fallback_cwd else "",
		fallback_program = if type(tbl.fallback_program) == "string" then tbl.fallback_program else "",
	}
end

local function sanitize_pins(raw: any): { PinEntry }
	local out: { PinEntry } = {}
	if type(raw) ~= "table" then
		return out
	end
	local list = raw :: { [any]: any }
	local seen_ids: { [string]: boolean } = {}
	for i = 1, #list do
		local entry = list[i]
		if type(entry) == "table" then
			local e = entry :: { [any]: any }
			local id = e.id
			local key = sanitize_composite_key(e.key)
			if type(id) == "string" and id ~= "" and key ~= nil and not seen_ids[id] then
				seen_ids[id] = true
				table.insert(out, {
					id = id,
					key = key,
				})
			end
		end
	end
	return out
end

local function sanitize_string_list(raw: any): { string }
	local out: { string } = {}
	if type(raw) ~= "table" then
		return out
	end
	local list = raw :: { [any]: any }
	local seen: { [string]: boolean } = {}
	for i = 1, #list do
		local item = list[i]
		if type(item) == "string" and item ~= "" and not seen[item] then
			seen[item] = true
			table.insert(out, item)
		end
	end
	return out
end

local function sanitize_statuses(raw: any): { StatusKey }
	if type(raw) ~= "table" then
		return copy_statuses(ALL_STATUSES)
	end
	local list = raw :: { [any]: any }
	local out: { StatusKey } = {}
	local seen: { [string]: boolean } = {}
	for i = 1, #list do
		local item = list[i]
		if type(item) == "string" then
			local valid = VALID_STATUS_SET[item]
			if valid ~= nil and not seen[valid] then
				seen[valid] = true
				table.insert(out, valid)
			end
		end
	end
	return out
end

local function sanitize_defaults(raw: any): ViewDefaults
	if type(raw) ~= "table" then
		return {
			group_by = "host",
			sort_by = "manual",
			hosts_mode = "all",
			selected_hosts = {},
			statuses = copy_statuses(ALL_STATUSES),
		}
	end
	local tbl = raw :: { [any]: any }
	local group_by: GroupBy = "host"
	if type(tbl.group_by) == "string" and VALID_GROUP_BY[tbl.group_by] ~= nil then
		group_by = VALID_GROUP_BY[tbl.group_by]
	end
	local sort_by: SortBy = "manual"
	if type(tbl.sort_by) == "string" and VALID_SORT_BY[tbl.sort_by] ~= nil then
		sort_by = VALID_SORT_BY[tbl.sort_by]
	end
	local hosts_mode: HostsMode = "all"
	if type(tbl.hosts_mode) == "string" and VALID_HOSTS_MODE[tbl.hosts_mode] ~= nil then
		hosts_mode = VALID_HOSTS_MODE[tbl.hosts_mode]
	end
	return {
		group_by = group_by,
		sort_by = sort_by,
		hosts_mode = hosts_mode,
		selected_hosts = sanitize_string_list(tbl.selected_hosts),
		statuses = sanitize_statuses(tbl.statuses),
	}
end

local function sanitize_unseen(raw: any): { [string]: UnseenStatus }
	local out: { [string]: UnseenStatus } = {}
	if type(raw) ~= "table" then
		return out
	end
	for k, v in raw :: { [any]: any } do
		if type(k) == "string" and k ~= "" then
			if v == "done" then
				out[k] = "done"
			elseif v == "failed" then
				out[k] = "failed"
			end
		end
	end
	return out
end

local function sanitize_timestamps(raw: any): { [string]: number }
	local out: { [string]: number } = {}
	if type(raw) ~= "table" then
		return out
	end
	for k, v in raw :: { [any]: any } do
		if type(k) == "string" and k ~= "" and type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then
			out[k] = v
		end
	end
	return out
end

function M.all_statuses(): { StatusKey }
	return copy_statuses(ALL_STATUSES)
end

function M.default_state(): PersistedStateV1
	return {
		schema = M.SCHEMA_VERSION,
		pins = {},
		pinned_collapsed = false,
		layer2_enabled = true,
		onboarding_shown = false,
		defaults = {
			group_by = "host",
			sort_by = "manual",
			hosts_mode = "all",
			selected_hosts = {},
			statuses = copy_statuses(ALL_STATUSES),
		},
		unseen_status = {},
		state_changed_epoch_ms = {},
	}
end

function M.load(raw: any): PersistedStateV1
	if type(raw) ~= "table" then
		return M.default_state()
	end
	local tbl = raw :: { [any]: any }
	local layer2_enabled = true
	if type(tbl.layer2_enabled) == "boolean" then
		layer2_enabled = tbl.layer2_enabled
	end
	return {
		schema = M.SCHEMA_VERSION,
		pins = sanitize_pins(tbl.pins),
		pinned_collapsed = tbl.pinned_collapsed == true,
		layer2_enabled = layer2_enabled,
		onboarding_shown = tbl.onboarding_shown == true,
		defaults = sanitize_defaults(tbl.defaults),
		unseen_status = sanitize_unseen(tbl.unseen_status),
		state_changed_epoch_ms = sanitize_timestamps(tbl.state_changed_epoch_ms),
	}
end

-- Produces a clean schema v1 table with zero window-local slot fields and every
-- list field tagged via `array_tag` (e.g., `tern.json.array`) so empty lists encode as `[]`.
function M.serialize(state: PersistedStateV1, array_tag: ArrayTagger?): PersistedStateV1
	local function tag<T>(list: T): T
		if array_tag ~= nil then
			return array_tag(list) :: T
		end
		return list
	end

	local pins: { PinEntry } = {}
	for _, entry in state.pins do
		table.insert(pins, {
			id = entry.id,
			key = copy_composite_key(entry.key),
		})
	end

	local selected_hosts = copy_strings(state.defaults.selected_hosts)
	local statuses = copy_statuses(state.defaults.statuses)

	local unseen: { [string]: UnseenStatus } = {}
	for k, v in state.unseen_status do
		if v == "done" then
			unseen[k] = "done"
		elseif v == "failed" then
			unseen[k] = "failed"
		end
	end

	local timestamps: { [string]: number } = {}
	for k, v in state.state_changed_epoch_ms do
		timestamps[k] = v
	end

	return {
		schema = M.SCHEMA_VERSION,
		pins = tag(pins),
		pinned_collapsed = state.pinned_collapsed == true,
		layer2_enabled = state.layer2_enabled ~= false,
		onboarding_shown = state.onboarding_shown == true,
		defaults = {
			group_by = state.defaults.group_by,
			sort_by = state.defaults.sort_by,
			hosts_mode = state.defaults.hosts_mode,
			selected_hosts = tag(selected_hosts),
			statuses = tag(statuses),
		},
		unseen_status = unseen,
		state_changed_epoch_ms = timestamps,
	}
end

function M.default_window_view(persisted: PersistedStateV1): WindowViewState
	local prior: "host" | "group" = if persisted.defaults.group_by == "group" then "group" else "host"
	return {
		group_by = persisted.defaults.group_by,
		prior_non_status_group_by = prior,
		sort_by = persisted.defaults.sort_by,
		hosts_mode = persisted.defaults.hosts_mode,
		selected_hosts = copy_strings(persisted.defaults.selected_hosts),
		statuses = copy_statuses(persisted.defaults.statuses),
		search_query = "",
	}
end

return M
