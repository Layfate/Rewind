--!nonstrict
local Rewind = require("../src")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	describe("sample", function()
		it("is nil when empty", function()
			expect(Rewind.Timeline.new():sample(0)).toBeNil()
		end)

		it("blends between the states around the time", function()
			local timeline = Rewind.Timeline.new({ duration = 5 })
			timeline:push(1, { x = 0 })
			timeline:push(2, { x = 10 })
			timeline:push(3, { x = 30 })
			expect(timeline:sample(1.5).x).toBeCloseTo(5)
			expect(timeline:sample(2.5).x).toBeCloseTo(20)
			expect(timeline:sample(2).x).toBeCloseTo(10)
		end)

		it("holds the ends instead of extrapolating", function()
			local timeline = Rewind.Timeline.new()
			timeline:push(1, { x = 0 })
			timeline:push(2, { x = 10 })
			expect(timeline:sample(0).x).toBe(0)
			expect(timeline:sample(5).x).toBe(10)
		end)

		it("gives the newest state for NaN, which a client could send", function()
			local timeline = Rewind.Timeline.new()
			timeline:push(1, { x = 0 })
			timeline:push(2, { x = 10 })
			timeline:push(3, { x = 20 })
			expect(timeline:sample(0 / 0).x).toBe(20)
		end)

		it("uses a custom lerp", function()
			local timeline = Rewind.Timeline.new({
				lerp = function(a, b, alpha)
					return if alpha < 0.5 then a else b
				end,
			})
			timeline:push(0, "a")
			timeline:push(1, "b")
			expect(timeline:sample(0.4)).toBe("a")
			expect(timeline:sample(0.6)).toBe("b")
		end)
	end)

	describe("push", function()
		it("ignores states that arrive out of order", function()
			local timeline = Rewind.Timeline.new()
			expect(timeline:push(2, 2)).toBe(true)
			expect(timeline:push(1, 1)).toBe(false)
			expect(timeline:push(2, 2)).toBe(false)
			expect(timeline:size()).toBe(1)
		end)

		it("refuses times that aren't finite", function()
			local timeline = Rewind.Timeline.new()
			expect(timeline:push(math.huge, 1)).toBe(false)
			expect(timeline:push(0 / 0, 1)).toBe(false)
			expect(timeline:push(1, 1)).toBe(true)
		end)

		it("keeps about `duration` seconds, plus one state to blend from", function()
			local timeline = Rewind.Timeline.new({ duration = 1 })
			for step = 0, 40 do
				timeline:push(step / 10, step)
			end
			-- Newest is 4.0, so 3.0 is the cutoff; 3.0 itself is the one kept before it.
			expect(timeline:size()).toBe(11)
			expect(timeline:sample(3)).toBe(30)
			expect(select(2, timeline:latest())).toBe(40)
		end)

		it("clear empties it", function()
			local timeline = Rewind.Timeline.new()
			timeline:push(1, 1)
			timeline:clear()
			expect(timeline:size()).toBe(0)
			expect(timeline:latest()).toBeNil()
		end)
	end)
end
