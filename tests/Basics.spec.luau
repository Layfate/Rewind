--!nonstrict
-- Lerp and Ticker.
local Rewind = require("../src")

local Lerp = Rewind.Lerp

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	describe("Lerp.default", function()
		it("blends numbers, vectors and tables of them", function()
			expect(Lerp.default(0, 10, 0.25)).toBe(2.5)
			local v = Lerp.default(vector.create(0, 0, 0), vector.create(10, 20, 30), 0.5)
			expect(v.x).toBe(5)
			expect(v.z).toBe(15)
			expect(Lerp.default({ x = 0, y = { z = 0 } }, { x = 4, y = { z = 8 } }, 0.5)).toEqual({
				x = 2,
				y = { z = 4 },
			})
		end)

		it("keeps discrete values until the end", function()
			expect(Lerp.default("idle", "run", 0.99)).toBe("idle")
			expect(Lerp.default("idle", "run", 1)).toBe("run")
			expect(Lerp.default(true, false, 0.5)).toBe(true)
		end)

		it("doesn't blend across types", function()
			expect(Lerp.default(1, "a", 0.5)).toBe(1)
		end)
	end)

	describe("Lerp.close", function()
		it("compares within epsilon, field by field", function()
			expect(Lerp.close(1, 1.0005, 1e-3)).toBe(true)
			expect(Lerp.close(1, 1.01, 1e-3)).toBe(false)
			expect(Lerp.close(vector.create(1, 0, 0), vector.create(1, 0.0001, 0), 1e-3)).toBe(true)
			expect(Lerp.close({ a = 1, b = "x" }, { a = 1, b = "x" }, 1e-3)).toBe(true)
			expect(Lerp.close({ a = 1, b = "x" }, { a = 1, b = "y" }, 1e-3)).toBe(false)
			expect(Lerp.close({ a = 1 }, { a = 1, extra = 2 }, 1e-3)).toBe(false)
		end)
	end)

	describe("Ticker", function()
		it("turns frame times into whole ticks", function()
			local ticker = Rewind.Ticker.new(60)
			local total = 0
			for _ = 1, 60 do
				total += ticker:advance(1 / 60)
			end
			expect(total).toBe(60)
		end)

		it("carries the remainder and reports alpha", function()
			local ticker = Rewind.Ticker.new(10)
			expect(ticker:advance(0.25)).toBe(2)
			expect(ticker:alpha()).toBeCloseTo(0.5)
			expect(ticker:advance(0.05)).toBe(1)
		end)

		it("drops the backlog after a long hitch", function()
			local ticker = Rewind.Ticker.new(60, 5)
			expect(ticker:advance(10)).toBe(5)
			expect(ticker:advance(1 / 60)).toBe(1)
		end)

		it("ignores bad frame times", function()
			local ticker = Rewind.Ticker.new(60)
			expect(ticker:advance(0 / 0)).toBe(0)
			expect(ticker:advance(-1)).toBe(0)
		end)
	end)
end
