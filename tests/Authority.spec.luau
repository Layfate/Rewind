--!nonstrict
local Rewind = require("../src")
local Movement = require("./Movement")

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	local function newAuthority(config)
		local options = { state = Movement.start(), simulate = Movement.simulate }
		for key, value in config or {} do
			options[key] = value
		end
		return Rewind.Authority.new(options)
	end

	describe("receive", function()
		it("buffers inputs and refuses old, duplicate and far-ahead ones", function()
			local authority = newAuthority({ maxBuffer = 8 })
			expect((authority:receive(1, { move = 1 }))).toBe(true)
			expect(select(2, authority:receive(1, { move = 1 }))).toBe("Duplicate")
			expect(select(2, authority:receive(0, { move = 1 }))).toBe("Old")
			expect(select(2, authority:receive(9, { move = 1 }))).toBe("TooFarAhead")
			expect(select(2, authority:receive(1.5, { move = 1 }))).toBe("Invalid")
			expect(authority:buffered()).toBe(1)
		end)

		it("runs validateInput", function()
			local authority = newAuthority({
				validateInput = function(input)
					return type(input) == "table" and type(input.move) == "number" and input.move == input.move
				end,
			})
			expect(select(2, authority:receive(1, { move = 0 / 0 }))).toBe("Invalid")
			expect(select(2, authority:receive(1, "nonsense"))).toBe("Invalid")
			expect((authority:receive(1, { move = 1 }))).toBe(true)
		end)
	end)

	describe("step", function()
		it("simulates inputs in tick order, one per step", function()
			local authority = newAuthority()
			authority:receive(2, { move = -1 })
			authority:receive(1, { move = 1 })
			expect(authority:step()).toBe(1)
			expect(authority.tick).toBe(1)
			expect(authority.state.v).toBe(10)
			expect(authority:step()).toBe(1)
			expect(authority.state.v).toBe(-10)
			expect(authority:step()).toBe(0)
		end)

		it("can't be sped up: a burst of inputs still runs at the server's rate", function()
			local authority = newAuthority({ maxBuffer = 32, maxCatchUp = 3 })
			for tick = 1, 32 do
				authority:receive(tick, { move = 1 })
			end
			for _ = 1, 10 do
				authority:step()
			end
			expect(authority.tick).toBe(10)
			expect(authority:buffered()).toBe(22)
		end)

		it("catches up after jitter using saved credit", function()
			local authority = newAuthority({ maxCatchUp = 3 })
			-- Two steps with nothing to do save up credit...
			authority:step()
			authority:step()
			-- ...so three late inputs can all run in the next step.
			for tick = 1, 3 do
				authority:receive(tick, { move = 1 })
			end
			expect(authority:step()).toBe(3)
		end)

		it("repeats the last input for a lost tick once later ones arrive", function()
			local authority = newAuthority({ lossWait = 2 })
			authority:receive(1, { move = 1 })
			authority:step()
			-- Tick 2 is lost; 3 and 4 arrive.
			authority:receive(3, { move = -1 })
			authority:receive(4, { move = -1 })
			expect(authority:step()).toBe(0) -- waits
			expect(authority:step()).toBe(0) -- waits
			expect(authority:step() > 0).toBe(true) -- gives up on tick 2
			expect(authority.filled).toBe(1)
			expect(authority.tick >= 2).toBe(true)
			-- Tick 2 arriving now is too late.
			expect(select(2, authority:receive(2, { move = 1 }))).toBe("Old")
		end)

		it("waits rather than invent inputs when nothing newer has arrived", function()
			local authority = newAuthority({ lossWait = 0 })
			authority:receive(1, { move = 1 })
			authority:step()
			for _ = 1, 10 do
				expect(authority:step()).toBe(0)
			end
			expect(authority.tick).toBe(1)
			expect(authority.filled).toBe(0)
		end)
	end)

	describe("reset", function()
		it("clears the buffer and moves to the new tick", function()
			local authority = newAuthority()
			authority:receive(1, { move = 1 })
			authority:reset(100, { x = 7, v = 0 })
			expect(authority:buffered()).toBe(0)
			expect(authority.tick).toBe(100)
			expect(select(2, authority:receive(50, { move = 1 }))).toBe("Old")
			expect((authority:receive(101, { move = 1 }))).toBe(true)
		end)
	end)
end
