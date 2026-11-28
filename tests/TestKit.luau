--!nonstrict
--[=[
	A small, dependency-free test runner. Runs under the Luau CLI, Lune or a
	Roblox server.

	A spec module returns `function(t)` and uses:
	  t.describe(name, fn), t.it(name, fn), t.expect(value)
]=]

local TestKit = {}

local function deepEqual(a: any, b: any): boolean
	if rawequal(a, b) or (a ~= a and b ~= b) then
		return true
	end
	if type(a) ~= "table" or type(b) ~= "table" then
		return a == b
	end
	for key, value in a do
		if not deepEqual(value, b[key]) then
			return false
		end
	end
	for key in b do
		if a[key] == nil then
			return false
		end
	end
	return true
end

local function show(value: any, depth: number?): string
	local level = depth or 0
	if type(value) == "string" then
		return string.format("%q", value)
	elseif type(value) == "table" and level < 3 then
		local parts = {}
		for key, child in value do
			table.insert(parts, tostring(key) .. " = " .. show(child, level + 1))
		end
		table.sort(parts)
		return "{ " .. table.concat(parts, ", ") .. " }"
	end
	return tostring(value)
end

local function expect(actual: any)
	local matchers = {}

	function matchers.toBe(expected: any)
		if not (rawequal(actual, expected) or (actual ~= actual and expected ~= expected)) then
			error(("expected %s to be %s"):format(show(actual), show(expected)), 2)
		end
	end

	function matchers.toEqual(expected: any)
		if not deepEqual(actual, expected) then
			error(("expected %s to deeply equal %s"):format(show(actual), show(expected)), 2)
		end
	end

	function matchers.toBeNil()
		if actual ~= nil then
			error(("expected nil, got %s"):format(show(actual)), 2)
		end
	end

	function matchers.toBeCloseTo(expected: number, epsilon: number?)
		if type(actual) ~= "number" or math.abs(actual - expected) > (epsilon or 1e-6) then
			error(("expected %s to be close to %s"):format(show(actual), show(expected)), 2)
		end
	end

	function matchers.toContain(fragment: string)
		if type(actual) ~= "string" or not string.find(actual, fragment, 1, true) then
			error(("expected %s to contain %q"):format(show(actual), fragment), 2)
		end
	end

	function matchers.toThrow(fragment: string?)
		local ok, err = pcall(actual)
		if ok then
			error("expected the function to throw", 2)
		end
		if fragment and not string.find(tostring(err), fragment, 1, true) then
			error(("expected the error %q to contain %q"):format(tostring(err), fragment), 2)
		end
	end

	return matchers
end

export type Spec = (t: any) -> ()

--- Runs the specs and returns the number of failures.
function TestKit.run(specs: { { name: string, spec: Spec } }): number
	local passed, failed = 0, 0
	local failures = {}
	for _, entry in specs do
		local prefix = { entry.name }
		local t = {}
		t.expect = expect
		function t.describe(name: string, fn: () -> ())
			table.insert(prefix, name)
			fn()
			table.remove(prefix)
		end
		function t.it(name: string, fn: () -> ())
			local label = table.concat(prefix, " > ") .. " > " .. name
			local ok, err = xpcall(fn, debug.traceback)
			if ok then
				passed += 1
			else
				failed += 1
				table.insert(failures, label .. "\n    " .. tostring(err))
			end
		end
		local ok, err = xpcall(entry.spec, debug.traceback, t)
		if not ok then
			failed += 1
			table.insert(failures, entry.name .. " (while loading)\n    " .. tostring(err))
		end
	end
	for _, failure in failures do
		print("FAIL " .. failure)
	end
	print(("%d passed, %d failed"):format(passed, failed))
	return failed
end

return TestKit
