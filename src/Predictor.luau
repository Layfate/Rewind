--!strict
--[=[
	Client-side prediction with server reconciliation.

	The client simulates its own inputs right away, so the game feels instant,
	and keeps each input until the server confirms that tick. When the
	server's state for a tick arrives, the predictor compares it with what it
	predicted. If they differ, it rewinds to the server's state and replays
	every input the server hasn't processed yet.

	  local predictor = Rewind.Predictor.new({
	      state = { position = Vector3.zero, velocity = Vector3.zero },
	      simulate = Movement.simulate, -- the same function the server runs
	  })

	  -- every tick:
	  local tick = predictor:predict(input)
	  sendToServer(predictor:recentInputs(3)) -- resend a few for packet loss

	  -- when the server's state arrives:
	  predictor:reconcile(serverTick, serverState)

	`simulate(state, input, dt)` must be deterministic and return a NEW state
	without changing the one it was given: the predictor keeps old states to
	compare against the server.
]=]

local Lerp = require("./Lerp")

export type Simulate<State, Input> = (state: State, input: Input, dt: number) -> State

export type PredictorConfig<State, Input> = {
	--- The starting state. The server must start from the same one.
	state: State,
	simulate: Simulate<State, Input>,
	--- Ticks per second. Defaults to 60.
	tickRate: number?,
	--- The tick `state` is at. Defaults to 0.
	tick: number?,
	--- Whether a predicted state matches the server's. Defaults to comparing
	--- every field within 0.001 (see Rewind.Lerp.close).
	isClose: ((predicted: State, authoritative: State) -> boolean)?,
	--- Most unconfirmed ticks to keep. When the server stops answering for
	--- longer than this, the oldest inputs are dropped. Defaults to 120.
	maxPending: number?,
}

export type TickInput<Input> = { tick: number, input: Input }

export type Predictor<State, Input> = {
	--- The latest predicted tick.
	tick: number,
	--- The predicted state at `tick`. Render this.
	state: State,
	--- The latest tick the server has confirmed.
	ackTick: number,
	--- How many corrections reconcile() has made so far.
	corrections: number,
	dt: number,

	--- Simulates one tick with `input` and returns its tick number.
	predict: (self: Predictor<State, Input>, input: Input) -> number,
	--- Applies the server's state for `ackTick`. Returns true when the
	--- prediction was wrong and the state was corrected.
	reconcile: (self: Predictor<State, Input>, ackTick: number, authoritative: State) -> boolean,
	--- The newest `count` unconfirmed inputs, oldest first. Send several each
	--- tick over an unreliable channel so one lost packet loses nothing.
	recentInputs: (self: Predictor<State, Input>, count: number) -> { TickInput<Input> },
	--- How many ticks are waiting for the server.
	pending: (self: Predictor<State, Input>) -> number,
	--- Forgets everything and starts again from `state` at `tick`, e.g. after
	--- the server teleports the player.
	reset: (self: Predictor<State, Input>, tick: number, state: State) -> (),

	_simulate: Simulate<State, Input>,
	_isClose: (predicted: State, authoritative: State) -> boolean,
	_maxPending: number,
	_oldest: number,
	_inputs: { [number]: Input },
	_states: { [number]: State },
}

local PREFIX = "[Rewind] "

local function step<State, Input>(self: Predictor<State, Input>, state: State, input: Input): State
	local nextState = self._simulate(state, input, self.dt)
	if type(state) == "table" and rawequal(nextState, state) then
		error(PREFIX .. "simulate must return a new state instead of changing the one it was given", 3)
	end
	return nextState
end

local Predictor = {}
Predictor.__index = Predictor

function Predictor.new<State, Input>(config: PredictorConfig<State, Input>): Predictor<State, Input>
	if type(config) ~= "table" then
		error(PREFIX .. "Predictor.new: expected a config table", 2)
	end
	if type(config.simulate) ~= "function" then
		error(PREFIX .. "Predictor.new: `simulate` must be a function", 2)
	end
	local tickRate = config.tickRate or 60
	if type(tickRate) ~= "number" or tickRate <= 0 then
		error(PREFIX .. "Predictor.new: `tickRate` must be a positive number", 2)
	end
	local maxPending = config.maxPending or 120
	if type(maxPending) ~= "number" or maxPending < 1 then
		error(PREFIX .. "Predictor.new: `maxPending` must be at least 1", 2)
	end
	local tick = config.tick or 0

	local self = setmetatable({}, Predictor) :: any
	self.tick = tick
	self.state = config.state
	self.ackTick = tick
	self.corrections = 0
	self.dt = 1 / tickRate
	self._simulate = config.simulate
	self._isClose = config.isClose or function(a: any, b: any): boolean
		return Lerp.close(a, b, 1e-3)
	end
	self._maxPending = maxPending
	self._oldest = tick + 1
	self._inputs = {}
	self._states = {}
	return self :: Predictor<State, Input>
end

function Predictor.predict<State, Input>(self: Predictor<State, Input>, input: Input): number
	local tick = self.tick + 1
	self.state = step(self, self.state, input)
	self.tick = tick
	self._inputs[tick] = input
	self._states[tick] = self.state
	while tick - self._oldest + 1 > self._maxPending do
		self._inputs[self._oldest] = nil
		self._states[self._oldest] = nil
		self._oldest += 1
	end
	return tick
end

function Predictor.reconcile<State, Input>(self: Predictor<State, Input>, ackTick: number, authoritative: State): boolean
	if type(ackTick) ~= "number" or ackTick % 1 ~= 0 or ackTick <= self.ackTick then
		-- Old or repeated news (unreliable channels reorder packets).
		return false
	end
	if ackTick >= self.tick then
		-- The server is at or past everything we predicted: take its state.
		local predicted = self._states[ackTick]
		local matched = predicted ~= nil and self._isClose(predicted, authoritative)
		self:reset(ackTick, if matched then self.state else authoritative)
		if not matched then
			self.corrections += 1
		end
		return not matched
	end

	local predicted = self._states[ackTick]
	for confirmed = self._oldest, ackTick do
		self._inputs[confirmed] = nil
		self._states[confirmed] = nil
	end
	self._oldest = math.max(self._oldest, ackTick + 1)
	self.ackTick = ackTick

	if predicted ~= nil and self._isClose(predicted, authoritative) then
		return false
	end

	-- Wrong prediction: rewind to the server's state and replay what's left.
	-- After a long stall some inputs may have been dropped; replay the rest.
	local state = authoritative
	for replay = self._oldest, self.tick do
		local input = self._inputs[replay]
		if input ~= nil then
			state = step(self, state, input)
			self._states[replay] = state
		end
	end
	self.state = state
	self.corrections += 1
	return true
end

function Predictor.recentInputs<State, Input>(self: Predictor<State, Input>, count: number): { TickInput<Input> }
	local out = {}
	for tick = math.max(self._oldest, self.tick - count + 1), self.tick do
		local input = self._inputs[tick]
		if input ~= nil then
			table.insert(out, { tick = tick, input = input })
		end
	end
	return out
end

function Predictor.pending<State, Input>(self: Predictor<State, Input>): number
	return self.tick - self._oldest + 1
end

function Predictor.reset<State, Input>(self: Predictor<State, Input>, tick: number, state: State)
	self.tick = tick
	self.state = state
	self.ackTick = tick
	self._oldest = tick + 1
	table.clear(self._inputs)
	table.clear(self._states)
end

return Predictor
