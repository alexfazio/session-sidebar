-- Minimal pure-Lua 5.1 JSON encoder/decoder fallback.
-- Inside Rex, rex.json.encode / rex.json.decode is always used; this fallback
-- keeps state.lua runnable under standalone LuaJIT unit tests with zero deps.

local M = {}

local ESC_MAP = {
	['"'] = '\\"',
	['\\'] = '\\\\',
	['\b'] = '\\b',
	['\f'] = '\\f',
	['\n'] = '\\n',
	['\r'] = '\\r',
	['\t'] = '\\t',
}

local function encode_str(s)
	return '"' .. s:gsub('[%z\1-\31\\"]', function(c)
		return ESC_MAP[c] or string.format("\\u%04x", string.byte(c))
	end) .. '"'
end

local function is_array(t)
	local n = 0
	for k, _ in pairs(t) do
		if type(k) ~= "number" or k <= 0 or math.floor(k) ~= k then
			return false, 0
		end
		if k > n then n = k end
	end
	for i = 1, n do
		if t[i] == nil then return false, 0 end
	end
	return true, n
end

local function encode_val(v)
	local tv = type(v)
	if v == nil then
		return "null"
	elseif tv == "boolean" then
		return v and "true" or "false"
	elseif tv == "number" then
		if v ~= v or v == math.huge or v == -math.huge then
			return "null"
		end
		return tostring(v)
	elseif tv == "string" then
		return encode_str(v)
	elseif tv == "table" then
		local arr, n = is_array(v)
		if arr and n > 0 then
			local parts = {}
			for i = 1, n do
				parts[i] = encode_val(v[i])
			end
			return "[" .. table.concat(parts, ",") .. "]"
		end
		local keys = {}
		for k, _ in pairs(v) do
			if type(k) == "string" then
				keys[#keys + 1] = k
			end
		end
		table.sort(keys)
		local parts = {}
		for _, k in ipairs(keys) do
			parts[#parts + 1] = encode_str(k) .. ":" .. encode_val(v[k])
		end
		return "{" .. table.concat(parts, ",") .. "}"
	end
	return "null"
end

function M.encode(v)
	return encode_val(v)
end

local function skip_ws(s, i)
	return s:match("^%s*()", i)
end

local decode_val

local function decode_str(s, i)
	local out = {}
	i = i + 1
	local len = #s
	while i <= len do
		local c = s:sub(i, i)
		if c == '"' then
			return table.concat(out), i + 1
		elseif c == '\\' then
			local n = s:sub(i + 1, i + 1)
			if n == '"' or n == '\\' or n == '/' then out[#out + 1] = n; i = i + 2
			elseif n == 'b' then out[#out + 1] = '\b'; i = i + 2
			elseif n == 'f' then out[#out + 1] = '\f'; i = i + 2
			elseif n == 'n' then out[#out + 1] = '\n'; i = i + 2
			elseif n == 'r' then out[#out + 1] = '\r'; i = i + 2
			elseif n == 't' then out[#out + 1] = '\t'; i = i + 2
			elseif n == 'u' then
				local hex = s:sub(i + 2, i + 5)
				local code = tonumber(hex, 16)
				if code and code < 128 then
					out[#out + 1] = string.char(code)
				else
					out[#out + 1] = "?"
				end
				i = i + 6
			else
				return nil, "invalid escape"
			end
		else
			out[#out + 1] = c
			i = i + 1
		end
	end
	return nil, "unterminated string"
end

local function decode_arr(s, i)
	local res = {}
	i = skip_ws(s, i + 1)
	if s:sub(i, i) == "]" then return res, i + 1 end
	while true do
		local val, ni = decode_val(s, i)
		if ni == nil then return nil, val end
		res[#res + 1] = val
		i = skip_ws(s, ni)
		local c = s:sub(i, i)
		if c == "]" then return res, i + 1 end
		if c ~= "," then return nil, "expected ',' or ']'" end
		i = skip_ws(s, i + 1)
	end
end

local function decode_obj(s, i)
	local res = {}
	i = skip_ws(s, i + 1)
	if s:sub(i, i) == "}" then return res, i + 1 end
	while true do
		if s:sub(i, i) ~= '"' then return nil, "expected string key" end
		local key, ni = decode_str(s, i)
		if not key then return nil, ni end
		i = skip_ws(s, ni)
		if s:sub(i, i) ~= ":" then return nil, "expected ':'" end
		i = skip_ws(s, i + 1)
		local val, vi = decode_val(s, i)
		if vi == nil then return nil, val end
		res[key] = val
		i = skip_ws(s, vi)
		local c = s:sub(i, i)
		if c == "}" then return res, i + 1 end
		if c ~= "," then return nil, "expected ',' or '}'" end
		i = skip_ws(s, i + 1)
	end
end

decode_val = function(s, i)
	i = skip_ws(s, i)
	local c = s:sub(i, i)
	if c == '"' then return decode_str(s, i)
	elseif c == '[' then return decode_arr(s, i)
	elseif c == '{' then return decode_obj(s, i)
	elseif s:sub(i, i + 3) == "true" then return true, i + 4
	elseif s:sub(i, i + 4) == "false" then return false, i + 5
	elseif s:sub(i, i + 3) == "null" then return nil, i + 4
	else
		local num_str, ni = s:match("^(%-?%d+%.?%d*[eE]?[%+%-]?%d*)()", i)
		if num_str and #num_str > 0 then
			return tonumber(num_str), ni
		end
		return nil, "unexpected token at " .. tostring(i)
	end
end

function M.decode(str)
	if type(str) ~= "string" then
		return nil, "not a string"
	end
	local val, ni = decode_val(str, 1)
	if ni == nil then
		return nil, val
	end
	return val, nil
end

return M
