--!strict
-- Must type check with no errors.
local Rewind = require("../../../src")

local Codec = Rewind.Codec

local Input = Codec.struct({
	move = Codec.struct({ x = Codec.ranged(-1, 1), z = Codec.ranged(-1, 1) }),
	jump = Codec.bool,
	emote = Codec.optional(Codec.enum({ "Wave", "Dance" })),
})
type Input = typeof(Input.Type)

local Packet = Codec.array(Codec.struct({ tick = Codec.u32, input = Input }), 8)

local input: Input = { move = { x = 0, z = 1 }, jump = false }
local data = Packet:encode({ { tick = 1, input = input } })
local packet = Packet:decode(data)
if packet then
	local jump: boolean = packet[1].input.jump
	local x: number = packet[1].input.move.x
	print(jump, x)
end

type State = { x: number }
local predictor = Rewind.Predictor.new({
	state = { x = 0 } :: State,
	simulate = function(state: State, value: Input, dt: number): State
		return { x = state.x + value.move.x * dt }
	end,
})
local tick: number = predictor:predict(input)
local recent = predictor:recentInputs(3)
local first: Input = recent[1].input
local timeline: Rewind.Timeline<State> = Rewind.Timeline.new()
timeline:push(1, predictor.state)
print(tick, first, timeline:sample(1))
return nil
