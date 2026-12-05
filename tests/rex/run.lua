-- Pure Lua 5.1 / LuaJIT test runner for rex/session_sidebar.
-- Runs cleanly with either `luajit tests/rex/run.lua` or `rex do tests/rex/run.lua`.

local function script_dir()
	local info = debug and debug.getinfo and debug.getinfo(1, "S")
	local src = info and info.source or ""
	local dir = src:match("^@(.+)/[^/]+$")
	return dir or "tests/rex"
end

local dir = script_dir()
local repo_root = dir:gsub("/tests/rex$", "")
if repo_root == dir then
	repo_root = "."
end

package.path = repo_root .. "/rex/?.lua;"
	.. repo_root .. "/rex/?/init.lua;"
	.. repo_root .. "/tests/rex/?.lua;"
	.. (package.path or "")

local passed = 0
local failed = 0
local failures = {}

local T = {}

function T.assert_eq(actual, expected, msg)
	if actual ~= expected then
		error((msg or "assert_eq failed") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual), 2)
	end
end

function T.assert_true(val, msg)
	if not val then
		error((msg or "assert_true failed") .. ": got " .. tostring(val), 2)
	end
end

function T.assert_table_eq(a, b, msg)
	if type(a) ~= "table" or type(b) ~= "table" then
		T.assert_eq(a, b, msg)
		return
	end
	if #a ~= #b then
		error((msg or "array length mismatch") .. ": expected #" .. #b .. ", got #" .. #a, 2)
	end
	for k, v in pairs(b) do
		if type(v) == "table" then
			T.assert_table_eq(a[k], v, (msg or "table") .. "." .. tostring(k))
		elseif a[k] ~= v then
			error((msg or "table mismatch") .. "." .. tostring(k) .. ": expected " .. tostring(v) .. ", got " .. tostring(a[k]), 2)
		end
	end
	for k, _ in pairs(a) do
		if b[k] == nil then
			error((msg or "unexpected key") .. "." .. tostring(k), 2)
		end
	end
end

function T.test(suite, name, fn)
	local ok, err = pcall(fn)
	if ok then
		passed = passed + 1
		print("PASS  " .. suite .. " :: " .. name)
	else
		failed = failed + 1
		local line = "FAIL  " .. suite .. " :: " .. name .. "\n      " .. tostring(err)
		failures[#failures + 1] = line
		print(line)
	end
end

local suites = {
	"status_test",
	"state_test",
	"model_test",
	"actions_test",
}

for _, name in ipairs(suites) do
	local ok, mod = pcall(require, name)
	if not ok then
		failed = failed + 1
		local line = "FAIL  " .. name .. " :: load\n      " .. tostring(mod)
		failures[#failures + 1] = line
		print(line)
	else
		mod.run(T)
	end
end

print("")
print(string.format("Rex Lua tests: %d passed, %d failed.", passed, failed))
if failed > 0 then
	if rex and rex.stop then
		rex.stop(1)
	else
		os.exit(1)
	end
end
