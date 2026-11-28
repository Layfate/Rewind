--!nonstrict
local Rewind = require("../src")
local Movement = require("./Movement")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	local function newPredictor(config)
		local options = { state = Movement.start(), simulate = Movement.simulate }
		for key, value in config or {} do
			options[key] = value
		end
		return Rewind.Predictor.new(options)
	end

	describe("predict", function()
		it("simulates immediately and numbers the ticks", function()
			local predictor = newPredictor()
			expect(predictor:predict({ move = 1 })).toBe(1)
			expect(predictor:predict({ move = 1 })).toBe(2)
			expect(predictor.state.x).toBeCloseTo(2 * 10 / 60)
			expect(predictor:pending()).toBe(2)
		end)

		it("refuses a simulate that changes the state in place", function()
			local predictor = Rewind.Predictor.new({
				state = { x = 0 },
				simulate = function(state)
					state.x += 1
					return state
				end,
			})
			expect(function()
				predictor:predict({})
			end).toThrow("must return a new state")
		end)

		it("drops the oldest inputs past maxPending", function()
			local predictor = newPredictor({ maxPending = 4 })
			for _ = 1, 10 do
				predictor:predict({ move = 1 })
			end
			expect(predictor:pending()).toBe(4)
			local ticks = {}
			for _, entry in predictor:recentInputs(10) do
				table.insert(ticks, entry.tick)
			end
			expect(ticks).toEqual({ 7, 8, 9, 10 })
		end)
	end)

	describe("reconcile", function()
		it("keeps the prediction when the server agrees", function()
			local predictor = newPredictor()
			local server = Movement.start()
			for _ = 1, 5 do
				predictor:predict({ move = 1 })
			end
			for _ = 1, 3 do
				server = Movement.simulate(server, { move = 1 }, 1 / 60)
			end
			local before = predictor.state
			expect(predictor:reconcile(3, server)).toBe(false)
			expect(rawequal(predictor.state, before)).toBe(true)
			expect(predictor.ackTick).toBe(3)
			expect(predictor:pending()).toBe(2)
			expect(predictor.corrections).toBe(0)
		end)

		it("rewinds and replays when the server disagrees", function()
			local predictor = newPredictor()
			for _ = 1, 5 do
				predictor:predict({ move = 1 })
			end
			-- The server says that at tick 2 the player was pushed to x = 100.
			expect(predictor:reconcile(2, { x = 100, v = 0 })).toBe(true)
			-- Ticks 3, 4 and 5 are replayed on top of that.
			expect(predictor.state.x).toBeCloseTo(100 + 3 * 10 / 60)
			expect(predictor.tick).toBe(5)
			expect(predictor.corrections).toBe(1)
		end)

		it("ignores old and repeated acknowledgements", function()
			local predictor = newPredictor()
			for _ = 1, 5 do
				predictor:predict({ move = 1 })
			end
			predictor:reconcile(4, predictor.state)
			expect(predictor:reconcile(3, { x = 999, v = 0 })).toBe(false)
			expect(predictor:reconcile(4, { x = 999, v = 0 })).toBe(false)
			expect(predictor.state.x < 999).toBe(true)
		end)

		it("takes the server's state when it's ahead of the prediction", function()
			local predictor = newPredictor()
			predictor:predict({ move = 1 })
			expect(predictor:reconcile(10, { x = 5, v = 0 })).toBe(true)
			expect(predictor.tick).toBe(10)
			expect(predictor.state).toEqual({ x = 5, v = 0 })
			expect(predictor:pending()).toBe(0)
		end)

		it("uses a custom isClose", function()
			local predictor = newPredictor({
				isClose = function(a, b)
					return math.abs(a.x - b.x) < 1
				end,
			})
			predictor:predict({ move = 1 })
			predictor:predict({ move = 1 })
			expect(predictor:reconcile(1, { x = 0.5, v = 10 })).toBe(false)
		end)
	end)

	describe("recentInputs and reset", function()
		it("returns the newest unconfirmed inputs, oldest first", function()
			local predictor = newPredictor()
			for index = 1, 5 do
				predictor:predict({ move = index / 10 })
			end
			predictor:reconcile(3, predictor._states[3])
			local recent = predictor:recentInputs(3)
			expect(#recent).toBe(2)
			expect(recent[1].tick).toBe(4)
			expect(recent[2].tick).toBe(5)
		end)

		it("reset forgets pending inputs", function()
			local predictor = newPredictor()
			predictor:predict({ move = 1 })
			predictor:reset(50, { x = 1, v = 0 })
			expect(predictor.tick).toBe(50)
			expect(predictor.ackTick).toBe(50)
			expect(predictor:pending()).toBe(0)
			expect(predictor:predict({ move = 0 })).toBe(51)
		end)
	end)
end
