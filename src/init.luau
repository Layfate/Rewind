--!strict
--[=[
	Rewind: client prediction, server reconciliation, interpolation and lag
	compensation for Roblox.

	  Rewind.Ticker     fixed-timestep clock
	  Rewind.Predictor  client: predict inputs now, correct when the server answers
	  Rewind.Authority  server: simulate each player's inputs in order, safely
	  Rewind.Timeline   timestamped history: interpolate others, rewind hitboxes
	  Rewind.Codec      compact buffers for UnreliableRemoteEvent
	  Rewind.Lerp       default blending and comparison for states

	Rewind doesn't own your remotes or your characters. You write one
	deterministic `simulate(state, input, dt)` that both sides run, and send
	the packets however you like. It suits custom character controllers and
	anything you move yourself (not Humanoid physics, which the engine owns).
]=]

local Authority = require("@self/Authority")
local Codec = require("@self/Codec")
local Lerp = require("@self/Lerp")
local Predictor = require("@self/Predictor")
local Ticker = require("@self/Ticker")
local Timeline = require("@self/Timeline")

local VERSION = "0.1.0"

export type Simulate<State, Input> = Predictor.Simulate<State, Input>
export type PredictorConfig<State, Input> = Predictor.PredictorConfig<State, Input>
export type Predictor<State, Input> = Predictor.Predictor<State, Input>
export type TickInput<Input> = Predictor.TickInput<Input>
export type AuthorityConfig<State, Input> = Authority.AuthorityConfig<State, Input>
export type Authority<State, Input> = Authority.Authority<State, Input>
export type RejectReason = Authority.RejectReason
export type TimelineConfig<State> = Timeline.TimelineConfig<State>
export type Timeline<State> = Timeline.Timeline<State>
export type Ticker = Ticker.Ticker
export type Codec<T> = Codec.Codec<T>

return table.freeze({
	VERSION = VERSION,
	Authority = Authority,
	Codec = Codec,
	Lerp = Lerp,
	Predictor = Predictor,
	Ticker = Ticker,
	Timeline = Timeline,
})
