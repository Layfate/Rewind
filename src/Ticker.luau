--!strict
--[=[
	A fixed-timestep clock. Feed it frame times; it tells you how many
	simulation ticks to run.

	  local ticker = Rewind.Ticker.new(60)
	  RunService.Heartbeat:Connect(function(dt)
	      for _ = 1, ticker:advance(dt) do
	          predictor:predict(readInput())
	      end
	      -- render between the last two ticks with ticker:alpha()
	  end)
]=]

export type Ticker = {
	tickRate: number,
	--- Seconds per tick.
	dt: number,
	--- Most ticks one advance() returns, so a long frame can't spiral.
	maxSteps: number,
	--- Adds `elapsed` seconds and returns how many ticks are due.
	advance: (self: Ticker, elapsed: number) -> number,
	--- How far between the last tick and the next one (0 to 1).
	alpha: (self: Ticker) -> number,
	_accumulator: number,
}

local Ticker = {}
Ticker.__index = Ticker

function Ticker.new(tickRate: number, maxSteps: number?): Ticker
	if type(tickRate) ~= "number" or tickRate <= 0 or tickRate ~= tickRate then
		error("[Rewind] Ticker.new: tickRate must be a positive number", 2)
	end
	local self = setmetatable({}, Ticker) :: any
	self.tickRate = tickRate
	self.dt = 1 / tickRate
	self.maxSteps = maxSteps or 5
	self._accumulator = 0
	return self :: Ticker
end

function Ticker.advance(self: Ticker, elapsed: number): number
	if elapsed ~= elapsed or elapsed <= 0 then
		return 0
	end
	self._accumulator += elapsed
	-- The small bias stops 1/60 + 1/60 + ... from landing just under a tick.
	local steps = math.floor(self._accumulator / self.dt + 1e-9)
	if steps > self.maxSteps then
		-- Too far behind to catch up: drop the backlog instead of freezing.
		self._accumulator = 0
		return self.maxSteps
	end
	self._accumulator -= steps * self.dt
	return steps
end

function Ticker.alpha(self: Ticker): number
	return math.clamp(self._accumulator / self.dt, 0, 1)
end

return Ticker
