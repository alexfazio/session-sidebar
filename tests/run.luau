--!strict
-- Entry point for Seam 2 black-box Luau core tests (run via `lune run tests/run.luau`).

local process = require("@lune/process")
local harness = require("./harness")
local persistence_cases = require("./persistence_test")
local core_cases = require("./core_test")
local status_cases = require("./status_test")
local pins_cases = require("./pins_test")
local filters_cases = require("./filters_test")
local tab_ops_cases = require("./tab_ops_test")
local views_search_cases = require("./views_search_test")

local total_passed = 0
local total_failed = 0

local function run_group(name: string, cases: { harness.TestCase })
	local p, f = harness.run_suite(name, cases)
	total_passed += p
	total_failed += f
end

run_group("persistence", persistence_cases)
run_group("core", core_cases)
run_group("status", status_cases)
run_group("pins", pins_cases)
run_group("filters", filters_cases)
run_group("tab_ops", tab_ops_cases)
run_group("views_search", views_search_cases)

print(string.format("\nSeam 2 summary: %d passed, %d failed.", total_passed, total_failed))
if total_failed > 0 then
	process.exit(1)
end
