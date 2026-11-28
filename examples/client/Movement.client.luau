--!strict
--[=[
	The example's client: predicts the local player with Rewind.Predictor and
	draws everyone else from interpolated snapshots. Each player is a plain
	Part, so the example stays about the networking.
]=]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Rewind = require(ReplicatedStorage.Packages.Rewind)
local Movement = require(ReplicatedStorage.RewindExample.Movement)

local remotes = ReplicatedStorage:WaitForChild("RewindRemotes")
local inputRemote = remotes:WaitForChild("Input") :: UnreliableRemoteEvent
local ackRemote = remotes:WaitForChild("Ack") :: UnreliableRemoteEvent
local snapshotRemote = remotes:WaitForChild("Snapshot") :: UnreliableRemoteEvent

local localPlayer = Players.LocalPlayer

local function makeBody(color: Color3): Part
	local part = Instance.new("Part")
	part.Size = Vector3.new(2, 4, 2)
	part.Anchored = true
	part.CanCollide = false
	part.Color = color
	part.Parent = workspace
	return part
end

local predictor = Rewind.Predictor.new({
	state = Movement.spawnState(),
	simulate = Movement.simulate,
	tickRate = Movement.TICK_RATE,
})
local ownBody = makeBody(Color3.fromRGB(80, 160, 255))

type Other = { body: Part, timeline: Rewind.Timeline<Vector3> }
local others: { [number]: Other } = {}

local function readInput(): Movement.Input
	local function axis(positive: Enum.KeyCode, negative: Enum.KeyCode): number
		local value = 0
		if UserInputService:IsKeyDown(positive) then
			value += 1
		end
		if UserInputService:IsKeyDown(negative) then
			value -= 1
		end
		return value
	end
	-- Quantize, so the client predicts with exactly what the server decodes.
	return Movement.Input:quantize({
		moveX = axis(Enum.KeyCode.D, Enum.KeyCode.A),
		moveZ = axis(Enum.KeyCode.S, Enum.KeyCode.W),
		jump = UserInputService:IsKeyDown(Enum.KeyCode.Space),
	})
end

ackRemote.OnClientEvent:Connect(function(data)
	local packet = Movement.AckPacket:decode(data)
	if packet then
		predictor:reconcile(packet.tick, packet.state)
	end
end)

snapshotRemote.OnClientEvent:Connect(function(data)
	local packet = Movement.SnapshotPacket:decode(data)
	if packet == nil then
		return
	end
	for _, entry in packet.players do
		if entry.userId ~= localPlayer.UserId then
			local other: Other? = others[entry.userId]
			if other == nil then
				local created: Other = {
					body = makeBody(Color3.fromRGB(255, 120, 80)),
					timeline = Rewind.Timeline.new(),
				}
				others[entry.userId] = created
				other = created
			end
			(other :: Other).timeline:push(packet.time, entry.position)
		end
	end
end)

Players.PlayerRemoving:Connect(function(player)
	local other = others[player.UserId]
	if other then
		other.body:Destroy()
		others[player.UserId] = nil
	end
end)

local ticker = Rewind.Ticker.new(Movement.TICK_RATE)
local previous = predictor.state.position
RunService.RenderStepped:Connect(function(dt)
	for _ = 1, ticker:advance(dt) do
		previous = predictor.state.position
		predictor:predict(readInput())
		inputRemote:FireServer(Movement.InputPacket:encode(predictor:recentInputs(4)))
	end

	-- Draw between the last two ticks so movement is smooth at any frame rate.
	local shown = previous:Lerp(predictor.state.position, ticker:alpha())
	ownBody.CFrame = CFrame.new(shown + Vector3.new(0, 2, 0))

	local renderTime = workspace:GetServerTimeNow() - Movement.INTERPOLATION_DELAY
	for _, other in others do
		local position = other.timeline:sample(renderTime)
		if position then
			other.body.CFrame = CFrame.new(position + Vector3.new(0, 2, 0))
		end
	end
end)
