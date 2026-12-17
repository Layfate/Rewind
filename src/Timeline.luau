--!strict
--[=[
	A short history of timestamped states that you can sample at any time
	in between. Two uses:

	Interpolating other players. Their states arrive in bursts; render
	them a little in the past so there are always two to blend between:

	  local timeline: Rewind.Timeline<Vector3> = Rewind.Timeline.new()
	  -- when a snapshot arrives:
	  timeline:push(serverTime, state)
	  -- every frame:
	  local shown = timeline:sample(serverTimeNow - 0.1)

	Lag compensation. The server keeps a timeline per hitbox and checks a
	shot against where the target was when the shooter saw it:

	  local target = hitboxes[victim]:sample(shotTime - interpolationDelay)
]=]

local Lerp = require("./Lerp")

export type TimelineConfig<State> = {
	--- Seconds of history to keep. Defaults to 1.
	duration: number?,
	--- Blends two states. Defaults to Rewind.Lerp.default.
	lerp: ((a: State, b: State, alpha: number) -> State)?,
}

export type Timeline<State> = {
	duration: number,
	--- Adds a state. Times must increase; an older or equal time is ignored
	--- and returns false (unreliable channels reorder packets).
	push: (self: Timeline<State>, time: number, state: State) -> boolean,
	--- The state at `time`, blended between the two around it. Before the
	--- oldest state it returns the oldest, after the newest (or for NaN) the
	--- newest. Nil only when empty.
	sample: (self: Timeline<State>, time: number) -> State?,
	--- The newest time and state, if any.
	latest: (self: Timeline<State>) -> (number?, State?),
	size: (self: Timeline<State>) -> number,
	clear: (self: Timeline<State>) -> (),

	_lerp: (a: State, b: State, alpha: number) -> State,
	_times: { number },
	_states: { State },
}

local Timeline = {}
Timeline.__index = Timeline

-- Returns Timeline<any> because nothing in the config pins down the state
-- type; annotate where you keep it: `local t: Rewind.Timeline<Vector3> = ...`.
function Timeline.new(config: TimelineConfig<any>?): Timeline<any>
	local options: TimelineConfig<any> = config or {}
	local duration = options.duration or 1
	if type(duration) ~= "number" or duration <= 0 then
		error("[Rewind] Timeline.new: `duration` must be a positive number", 2)
	end
	local self = setmetatable({}, Timeline) :: any
	self.duration = duration
	self._lerp = options.lerp or Lerp.default
	self._times = {}
	self._states = {}
	return self :: Timeline<any>
end

function Timeline.push<State>(self: Timeline<State>, time: number, state: State): boolean
	if type(time) ~= "number" or time ~= time or math.abs(time) == math.huge then
		return false
	end
	local times, states = self._times, self._states
	local count = #times
	if count > 0 and time <= times[count] then
		return false
	end
	table.insert(times, time)
	table.insert(states, state)

	-- Drop history older than `duration`, but keep one state before the
	-- cutoff so a sample right at the cutoff can still blend.
	local cutoff = time - self.duration
	local drop = 0
	while drop + 2 <= #times and times[drop + 2] <= cutoff do
		drop += 1
	end
	if drop > 0 then
		table.move(times, drop + 1, #times, 1)
		table.move(states, drop + 1, #states, 1)
		for index = #times - drop + 1, #times do
			times[index] = nil :: any
			states[index] = nil :: any
		end
	end
	return true
end

function Timeline.sample<State>(self: Timeline<State>, time: number): State?
	local times, states = self._times, self._states
	local count = #times
	if count == 0 then
		return nil
	end
	if time <= times[1] then
		return states[1]
	end
	-- NaN compares false with everything. A client can send one as a shot
	-- time, so don't rewind for it, and don't blend it into the state.
	if time >= times[count] or time ~= time then
		return states[count]
	end
	-- Binary search for the last time <= `time`.
	local low, high = 1, count
	while high - low > 1 do
		local middle = (low + high) // 2
		if times[middle] <= time then
			low = middle
		else
			high = middle
		end
	end
	local alpha = (time - times[low]) / (times[high] - times[low])
	return self._lerp(states[low], states[high], alpha)
end

function Timeline.latest<State>(self: Timeline<State>): (number?, State?)
	local count = #self._times
	if count == 0 then
		return nil, nil
	end
	return self._times[count], self._states[count]
end

function Timeline.size<State>(self: Timeline<State>): number
	return #self._times
end

function Timeline.clear<State>(self: Timeline<State>)
	table.clear(self._times)
	table.clear(self._states)
end

return Timeline
