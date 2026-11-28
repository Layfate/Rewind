--!strict
--[=[
	The example's shared simulation and packets. Both the client and the
	server require this module, so they run exactly the same code.

	A kinematic character on a flat floor at y = 0: walk with WASD, jump with
	Space. No Humanoid; Rewind is for movement you simulate yourself.
]=]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Rewind = require(ReplicatedStorage.Packages.Rewind)
local Codec = Rewind.Codec

local Movement = {}

Movement.TICK_RATE = 60
Movement.WALK_SPEED = 16
Movement.JUMP_SPEED = 40
Movement.GRAVITY = 120
--- How far in the past other players are drawn, so there are always two
--- snapshots to blend between.
Movement.INTERPOLATION_DELAY = 0.1

Movement.Input = Codec.struct({
	moveX = Codec.ranged(-1, 1),
	moveZ = Codec.ranged(-1, 1),
	jump = Codec.bool,
})
export type Input = typeof(Movement.Input.Type)

Movement.State = Codec.struct({
	position = Codec.vector3,
	velocityY = Codec.f32,
})
export type State = typeof(Movement.State.Type)

--- Client -> server: the newest few inputs, so one lost packet loses nothing.
Movement.InputPacket = Codec.array(Codec.struct({ tick = Codec.u32, input = Movement.Input }), 4)

--- Server -> one client: its own simulation at a tick, to reconcile against.
Movement.AckPacket = Codec.struct({ tick = Codec.u32, state = Movement.State })

--- Server -> everyone: where each player is, to interpolate. Unreliable
--- events drop payloads over about 900 bytes, so a snapshot holds at most
--- 40 players (8 + 1 + 40 * 20 = 809 bytes); bigger servers send several.
Movement.SNAPSHOT_PLAYERS = 40
Movement.SnapshotPacket = Codec.struct({
	time = Codec.f64,
	players = Codec.array(Codec.struct({ userId = Codec.f64, position = Codec.vector3 }), Movement.SNAPSHOT_PLAYERS),
})

function Movement.spawnState(): State
	return { position = Vector3.new(0, 0, 0), velocityY = 0 }
end

--- Deterministic: the same state and input always give the same result.
--- Returns a new state and never changes the one it's given.
function Movement.simulate(state: State, input: Input, dt: number): State
	local move = Vector3.new(input.moveX, 0, input.moveZ)
	if move.Magnitude > 1 then
		move = move.Unit
	end

	local onFloor = state.position.Y <= 0
	local velocityY = state.velocityY
	if onFloor and input.jump then
		velocityY = Movement.JUMP_SPEED
	elseif not onFloor then
		velocityY -= Movement.GRAVITY * dt
	end

	local position = state.position + move * Movement.WALK_SPEED * dt + Vector3.new(0, velocityY * dt, 0)
	if position.Y <= 0 then
		position = Vector3.new(position.X, 0, position.Z)
		velocityY = 0
	end
	return { position = position, velocityY = velocityY }
end

return Movement
