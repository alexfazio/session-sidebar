--!strict
-- Minimal black-box test harness and Tern-faithful JSON array-tag encoder for Seam 2 (Lune).

local serde = require("@lune/serde")

export type TestCase = {
	name: string,
	fn: () -> (),
}

export type ArrayEncoder = {
	array_tag: (t: any) -> any,
	encode: (value: any) -> string,
	decode: (text: string) -> any,
	is_tagged: (t: any) -> boolean,
}

local M = {}

local function format_value(value: any): string
	if type(value) == "table" then
		local ok, encoded = pcall(function()
			return serde.encode("json", value)
		end)
		if ok then
			return encoded
		end
	end
	return tostring(value)
end

function M.assert_true(cond: any, message: string)
	if not cond then
		error(message, 2)
	end
end

function M.assert_eq(actual: any, expected: any, message: string)
	if actual ~= expected then
		error(
			string.format("%s (expected %s, got %s)", message, format_value(expected), format_value(actual)),
			2
		)
	end
end

local function deep_equal(a: any, b: any): boolean
	if a == b then
		return true
	end
	if type(a) ~= "table" or type(b) ~= "table" then
		return false
	end
	for k, v in a do
		if not deep_equal(v, b[k]) then
			return false
		end
	end
	for k, _ in b do
		if a[k] == nil then
			return false
		end
	end
	return true
end

function M.assert_deep_eq(actual: any, expected: any, message: string)
	if not deep_equal(actual, expected) then
		error(
			string.format("%s\n  expected: %s\n  actual:   %s", message, format_value(expected), format_value(actual)),
			2
		)
	end
end

-- Simulates Tern's `tern.json.array` + `tern.json.encode` contract:
-- empty tables encode as `{}` unless explicitly tagged via `array_tag`, in which case they encode as `[]`.
function M.new_tern_json(): ArrayEncoder
	local tagged: { [any]: boolean } = {}

	local function array_tag<T>(t: T): T
		if type(t) == "table" then
			tagged[t] = true
		end
		return t
	end

	local function is_sequence(tbl: { [any]: any }): (boolean, number)
		local count = 0
		local max_idx = 0
		for k, _ in tbl do
			if type(k) ~= "number" or k < 1 or math.floor(k) ~= k then
				return false, 0
			end
			count += 1
			if k > max_idx then
				max_idx = k
			end
		end
		if count == 0 then
			return false, 0
		end
		return count == max_idx, max_idx
	end

	local function encode_value(value: any): string
		local t = type(value)
		if t == "nil" then
			return "null"
		elseif t == "boolean" or t == "number" or t == "string" then
			return serde.encode("json", value)
		elseif t == "table" then
			local tbl = value :: { [any]: any }
			local seq, len = is_sequence(tbl)
			if tagged[tbl] or seq then
				local parts: { string } = {}
				if seq then
					for i = 1, len do
						table.insert(parts, encode_value(tbl[i]))
					end
				end
				return "[" .. table.concat(parts, ",") .. "]"
			else
				local keys: { string } = {}
				for k, _ in tbl do
					if type(k) ~= "string" then
						error("Non-string object key in JSON encoding: " .. tostring(k))
					end
					table.insert(keys, k)
				end
				table.sort(keys)
				local parts: { string } = {}
				for _, k in keys do
					table.insert(parts, serde.encode("json", k) .. ":" .. encode_value(tbl[k]))
				end
				return "{" .. table.concat(parts, ",") .. "}"
			end
		end
		error("Unsupported JSON value type: " .. t)
	end

	return {
		array_tag = array_tag,
		encode = encode_value,
		decode = function(text: string): any
			return serde.decode("json", text)
		end,
		is_tagged = function(t: any): boolean
			return tagged[t] == true
		end,
	}
end

function M.run_suite(suite_name: string, cases: { TestCase }): (number, number)
	local passed = 0
	local failed = 0
	for _, case in cases do
		local ok, err = pcall(case.fn)
		if ok then
			passed += 1
			print(string.format("PASS  %s :: %s", suite_name, case.name))
		else
			failed += 1
			print(string.format("FAIL  %s :: %s\n      %s", suite_name, case.name, tostring(err)))
		end
	end
	return passed, failed
end

return M
