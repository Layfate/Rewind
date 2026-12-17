--!strict
--[=[
	The server's side of one player's simulation.

	The server runs the same `simulate` as the client, on the inputs the
	client sends, in tick order. Its state is the truth; send it back so the
	client can reconcile.

	  local authority = Rewind.Authority.new({
	      state = startState,
	      simulate = Movement.simulate,
	      validateInput = Movement.isValidInput,
	  })

	  -- when inputs arrive (several per packet is fine; repeats are ignored):
	  authority:receive(tick, input)

	  -- once per server tick:
	  if authority:step() > 0 then
	      sendToClient(authority.tick, authority.state)
	  end

	Cheating is limited by construction:
	  - Speed hacks: each step() earns one tick of credit (saved up to
	    `maxCatchUp`), so a client can't run more ticks than the server does.
	  - Inputs are only ever simulated, never trusted as state, and
	    `validateInput` can reject malformed ones.
	  - Inputs too far ahead of the server are refused, so a client can't
	    queue up unlimited work.
	Lost packets don't stall the player. When inputs are missing but later
	ones have arrived, the server waits `lossWait` steps. Then it repeats the
	last input for a short gap, and skips a gap longer than `maxCatchUp`
	(a network outage): the player stands still for those ticks.
]=]

export type Simulate<State, Input> = (state: State, input: Input, dt: number) -> State

export type AuthorityConfig<State, Input> = {
	state: State,
	simulate: Simulate<State, Input>,
	--- Ticks per second. Must match the client's. Defaults to 60.
	tickRate: number?,
	--- The tick `state` is at. Defaults to 0.
	tick: number?,
	--- Most ticks one step() may simulate, to catch up after jitter. Defaults to 3.
	maxCatchUp: number?,
	--- How far ahead of the server a client's input may be, and the most
	--- inputs kept waiting. Defaults to 32.
	maxBuffer: number?,
	--- Steps to wait for missing inputs before filling or skipping them. Defaults to 2.
	lossWait: number?,
	--- Rejects malformed inputs before they're buffered.
	validateInput: ((input: Input) -> boolean)?,
}

export type RejectReason = "Old" | "Duplicate" | "TooFarAhead" | "Invalid"

export type Authority<State, Input> = {
	--- The latest simulated tick.
	tick: number,
	--- The state at `tick`. This is the truth.
	state: State,
	--- How many missing inputs have been filled by repeating the last one.
	filled: number,
	--- How many ticks have been skipped without simulating them, after gaps
	--- too long to fill.
	skipped: number,
	dt: number,

	--- Buffers the input for `tick`. Returns false and a reason if it's refused.
	receive: (self: Authority<State, Input>, tick: number, input: Input) -> (boolean, RejectReason?),
	--- Call once per server tick. Simulates the inputs that are due and
	--- returns how many ticks were simulated.
	step: (self: Authority<State, Input>) -> number,
	--- How many inputs are waiting.
	buffered: (self: Authority<State, Input>) -> number,
	--- Starts again from `state` at `tick` (e.g. a server-side teleport).
	--- Tell the client so it can reset its predictor.
	reset: (self: Authority<State, Input>, tick: number, state: State) -> (),

	_simulate: Simulate<State, Input>,
	_validate: ((input: Input) -> boolean)?,
	_maxCatchUp: number,
	_maxBuffer: number,
	_lossWait: number,
	_credit: number,
	_waited: number,
	--- The tick the server would be at if every input had arrived on time:
	--- the starting tick plus one per step(). `tick` never passes it.
	_clock: number,
	_newest: number,
	_count: number,
	_last: Input?,
	_inputs: { [number]: Input },
}

local PREFIX = "[Rewind] "

local function positiveInteger(value: any, name: string, fallback: number): number
	local result = if value == nil then fallback else value
	if type(result) ~= "number" or result < 0 or result % 1 ~= 0 then
		error(PREFIX .. ("Authority.new: `%s` must be a whole number"):format(name), 3)
	end
	return result
end

-- Moves to `target` without simulating, dropping any inputs up to it.
local function skipTo<State, Input>(self: Authority<State, Input>, target: number)
	for tick in self._inputs do
		if tick <= target then
			self._inputs[tick] = nil
			self._count -= 1
		end
	end
	self.skipped += target - self.tick
	self.tick = target
end

local Authority = {}
Authority.__index = Authority

function Authority.new<State, Input>(config: AuthorityConfig<State, Input>): Authority<State, Input>
	if type(config) ~= "table" then
		error(PREFIX .. "Authority.new: expected a config table", 2)
	end
	if type(config.simulate) ~= "function" then
		error(PREFIX .. "Authority.new: `simulate` must be a function", 2)
	end
	local tickRate = config.tickRate or 60
	if type(tickRate) ~= "number" or tickRate <= 0 then
		error(PREFIX .. "Authority.new: `tickRate` must be a positive number", 2)
	end

	local self = setmetatable({}, Authority) :: any
	self.tick = config.tick or 0
	self.state = config.state
	self.filled = 0
	self.skipped = 0
	self.dt = 1 / tickRate
	self._simulate = config.simulate
	self._validate = config.validateInput
	self._maxCatchUp = math.max(1, positiveInteger(config.maxCatchUp, "maxCatchUp", 3))
	self._maxBuffer = math.max(1, positiveInteger(config.maxBuffer, "maxBuffer", 32))
	self._lossWait = positiveInteger(config.lossWait, "lossWait", 2)
	self._credit = 0
	self._waited = 0
	self._clock = self.tick
	self._newest = self.tick
	self._count = 0
	self._last = nil
	self._inputs = {}
	return self :: Authority<State, Input>
end

function Authority.receive<State, Input>(self: Authority<State, Input>, tick: number, input: Input): (boolean, RejectReason?)
	if type(tick) ~= "number" or tick % 1 ~= 0 then
		return false, "Invalid"
	end
	if tick <= self.tick then
		return false, "Old"
	end
	-- Measured from the clock, not from `self.tick`: after an outage the
	-- server is behind, and refusing the client's inputs would leave it there.
	if tick > self._clock + self._maxBuffer then
		return false, "TooFarAhead"
	end
	if self._inputs[tick] ~= nil then
		return false, "Duplicate"
	end
	local validate = self._validate
	if input == nil or (validate and not validate(input :: any)) then
		return false, "Invalid"
	end
	self._inputs[tick] = input
	self._count += 1
	if tick > self._newest then
		self._newest = tick
	end
	if tick - self.tick > self._maxBuffer then
		-- Too far behind to catch up: drop the oldest ticks.
		skipTo(self, tick - self._maxBuffer)
	end
	return true, nil
end

function Authority.step<State, Input>(self: Authority<State, Input>): number
	self._clock += 1
	self._credit = math.min(self._credit + 1, self._maxCatchUp)
	local simulated = 0
	while self._credit >= 1 and self.tick < self._clock do
		local nextTick = self.tick + 1
		local input = self._inputs[nextTick]
		if input ~= nil then
			self._inputs[nextTick] = nil
			self._count -= 1
			self._waited = 0
		else
			if self._newest <= nextTick then
				-- Nothing newer has arrived: the client is just behind. Wait.
				self._waited = 0
				break
			end
			-- This tick's input was lost but later ones are here. Wait once
			-- for the whole gap, not for each tick in it.
			if self._waited < self._lossWait then
				self._waited += 1
				break
			end
			-- receive() keeps _newest within maxBuffer, so this is short.
			local resume = nextTick + 1
			while self._inputs[resume] == nil do
				resume += 1
			end
			if self._last == nil or resume - nextTick > self._maxCatchUp then
				-- Nothing to repeat, or more than the saved credit can cover.
				local target = math.min(resume, self._clock) - 1
				if target <= self.tick then
					break
				end
				skipTo(self, target)
				continue
			end
			input = self._last :: Input
			self.filled += 1
		end
		self.state = self._simulate(self.state, input, self.dt)
		self.tick = nextTick
		self._last = input
		self._credit -= 1
		simulated += 1
	end
	return simulated
end

function Authority.buffered<State, Input>(self: Authority<State, Input>): number
	return self._count
end

function Authority.reset<State, Input>(self: Authority<State, Input>, tick: number, state: State)
	self.tick = tick
	self.state = state
	self._clock = tick
	self._newest = tick
	self._count = 0
	self._waited = 0
	self._credit = 0
	self._last = nil
	table.clear(self._inputs)
end

return Authority
