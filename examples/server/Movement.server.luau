--!strict
--[=[
	The example's server: one Rewind.Authority per player, stepped at a fixed
	60 Hz, plus a Timeline per player for lag-compensated hit checks.
]=]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Rewind = require(ReplicatedStorage.Packages.Rewind)
local Movement = require(ReplicatedStorage.RewindExample.Movement)

local remotes = Instance.new("Folder")
remotes.Name = "RewindRemotes"
local inputRemote = Instance.new("UnreliableRemoteEvent")
inputRemote.Name = "Input"
inputRemote.Parent = remotes
local ackRemote = Instance.new("UnreliableRemoteEvent")
ackRemote.Name = "Ack"
ackRemote.Parent = remotes
local snapshotRemote = Instance.new("UnreliableRemoteEvent")
snapshotRemote.Name = "Snapshot"
snapshotRemote.Parent = remotes
remotes.Parent = ReplicatedStorage

type Session = {
	authority: Rewind.Authority<Movement.State, Movement.Input>,
	history: Rewind.Timeline<Vector3>,
}
local sessions: { [Player]: Session } = {}

Players.PlayerAdded:Connect(function(player)
	sessions[player] = {
		authority = Rewind.Authority.new({
			state = Movement.spawnState(),
			simulate = Movement.simulate,
			tickRate = Movement.TICK_RATE,
		}),
		history = Rewind.Timeline.new({ duration = 1 }),
	}
end)

Players.PlayerRemoving:Connect(function(player)
	sessions[player] = nil
end)

inputRemote.OnServerEvent:Connect(function(player, data)
	local session = sessions[player]
	if session == nil then
		return
	end
	-- The client is untrusted: decode() refuses malformed buffers, NaN and
	-- out-of-range values, and Authority rejects old or far-ahead ticks.
	local packet = Movement.InputPacket:decode(data)
	if packet == nil then
		return
	end
	for _, entry in packet do
		session.authority:receive(entry.tick, entry.input)
	end
end)

--- Where `player` was at server time `time`. For hit checks, pass the time
--- the shooter saw: when they fired, minus their latency and the
--- interpolation delay.
local function positionAt(player: Player, time: number): Vector3?
	local session = sessions[player]
	return if session then session.history:sample(time) else nil
end

local ticker = Rewind.Ticker.new(Movement.TICK_RATE)
RunService.Heartbeat:Connect(function(dt)
	for _ = 1, ticker:advance(dt) do
		local now = workspace:GetServerTimeNow()
		local snapshot = { time = now, players = {} }
		local function flush()
			if #snapshot.players > 0 then
				snapshotRemote:FireAllClients(Movement.SnapshotPacket:encode(snapshot))
				snapshot = { time = now, players = {} }
			end
		end
		for player, session in sessions do
			local authority = session.authority
			if authority:step() > 0 then
				ackRemote:FireClient(
					player,
					Movement.AckPacket:encode({ tick = authority.tick, state = authority.state })
				)
			end
			session.history:push(now, authority.state.position)
			table.insert(snapshot.players, { userId = player.UserId, position = authority.state.position })
			if #snapshot.players == Movement.SNAPSHOT_PLAYERS then
				flush()
			end
		end
		flush()
	end
end)

-- An example hit check: was anyone within 4 studs of `point` when the
-- shooter saw it? A real game would also cap how far back it rewinds.
local function playersNear(point: Vector3, seenAt: number): { Player }
	local hits = {}
	for player in sessions do
		local position = positionAt(player, seenAt)
		if position and (position - point).Magnitude <= 4 then
			table.insert(hits, player)
		end
	end
	return hits
end

-- (Wire `playersNear` up to your weapon's remote.)
local _ = playersNear
