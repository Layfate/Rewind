--!strict
-- A tiny deterministic simulation shared by the tests: move along one axis.

export type State = { x: number, v: number }
export type Input = { move: number }

local Movement = {}

Movement.SPEED = 10

function Movement.simulate(state: State, input: Input, dt: number): State
	local v = math.clamp(input.move, -1, 1) * Movement.SPEED
	return { x = state.x + v * dt, v = v }
end

function Movement.start(): State
	return { x = 0, v = 0 }
end

-- A deterministic pseudo-random sequence (no Random outside Roblox).
function Movement.rng(seed: number): () -> number
	local value = seed
	return function()
		value = (value * 1103515245 + 12345) % 2147483648
		return value / 2147483648
	end
end

return Movement
