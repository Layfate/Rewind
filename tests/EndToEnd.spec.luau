--!nonstrict
--[=[
	A client and a server talking over a simulated network with latency,
	jitter and packet loss in both directions. Packets go through the real
	codecs. The client must end up agreeing with the server.
]=]
local Rewind = require("../src")
local Movement = require("./Movement")

local Codec = Rewind.Codec

local Input = Codec.struct({ move = Codec.ranged(-1, 1) })
local InputPacket = Codec.array(Codec.struct({ tick = Codec.u32, input = Input }), 8)
local StatePacket = Codec.struct({
	tick = Codec.u32,
	state = Codec.struct({ x = Codec.f64, v = Codec.f64 }),
})

local function run(options)
	local random = Movement.rng(options.seed)
	local predictor = Rewind.Predictor.new({ state = Movement.start(), simulate = Movement.simulate })
	local authority = Rewind.Authority.new({ state = Movement.start(), simulate = Movement.simulate })

	-- In-flight packets: { arrives = tick, data = buffer }
	-- After `ticks`, the network turns perfect and the player lets go of the
	-- stick for `settle` ticks; then the client stops so the last packets land.
	local settle = 120
	local function bad()
		return options.now <= options.ticks
	end

	local toServer, toClient = {}, {}
	local function send(queue, data)
		if bad() and random() < options.loss then
			return
		end
		local jitter = if bad() then options.jitter else 0
		local delay = options.latency + math.floor(random() * (jitter + 1))
		table.insert(queue, { arrives = options.now + delay, data = data })
	end
	local function deliver(queue, handle)
		local index = 1
		while index <= #queue do
			if queue[index].arrives <= options.now then
				handle(table.remove(queue, index).data)
			else
				index += 1
			end
		end
	end

	local move = 0
	for now = 1, options.ticks + settle + 60 do
		options.now = now

		if now <= options.ticks + settle then
			-- Steer somewhere new now and then. Predict with the quantized
			-- input: exactly what the server will decode.
			if not bad() then
				move = 0
			elseif random() < 0.05 then
				move = random() * 2 - 1
			end
			predictor:predict(Input:quantize({ move = move }))
			send(toServer, InputPacket:encode(predictor:recentInputs(3)))
		end

		deliver(toServer, function(data)
			local packet = assert(InputPacket:decode(data))
			for _, entry in packet do
				authority:receive(entry.tick, entry.input)
			end
		end)
		if authority:step() > 0 then
			send(toClient, StatePacket:encode({ tick = authority.tick, state = authority.state }))
		end

		deliver(toClient, function(data)
			local packet = assert(StatePacket:decode(data))
			predictor:reconcile(packet.tick, packet.state)
		end)
	end
	return predictor, authority
end

return function(t)
	local describe, it, expect = t.describe, t.it, t.expect

	describe("over a perfect network", function()
		it("never needs a correction", function()
			local predictor, authority = run({ seed = 1, ticks = 600, latency = 6, jitter = 0, loss = 0 })
			expect(authority.tick).toBe(720)
			expect(authority.filled).toBe(0)
			expect(predictor.corrections).toBe(0)
			expect(predictor.state.x).toBeCloseTo(authority.state.x)
		end)
	end)

	describe("over a bad network", function()
		it("agrees with the server exactly once the network recovers", function()
			for seed = 1, 10 do
				local predictor, authority = run({ seed = seed, ticks = 600, latency = 5, jitter = 6, loss = 0.2 })
				expect(authority.tick).toBe(720)
				expect(predictor.ackTick).toBe(720)
				expect(predictor.state.x).toBeCloseTo(authority.state.x, 1e-9)
			end
		end)

		it("loses inputs to the network, and corrects for them", function()
			local filled, corrections = 0, 0
			for seed = 1, 10 do
				local predictor, authority = run({ seed = seed, ticks = 600, latency = 5, jitter = 6, loss = 0.2 })
				filled += authority.filled
				corrections += predictor.corrections
			end
			-- With 20% loss some inputs are lost even with three copies of each
			-- sent, and the server fills them in. Not every fill causes a
			-- correction: a repeated input often matches the lost one.
			expect(filled > 0).toBe(true)
			expect(corrections > 0).toBe(true)
			expect(corrections <= filled).toBe(true)
		end)
	end)
end
