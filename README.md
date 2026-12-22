# Rewind

Client prediction, server reconciliation, interpolation and lag compensation for Roblox.

The player's own movement responds instantly, the server stays the authority, and other players move smoothly. You write one deterministic `simulate(state, input, dt)` that both sides run. Rewind handles the rest:

| Module | Side | What it does |
|---|---|---|
| `Rewind.Ticker` | both | Fixed-timestep clock: turns frame times into whole simulation ticks |
| `Rewind.Predictor` | client | Simulates inputs right away; when the server answers, rewinds and replays if the prediction was wrong |
| `Rewind.Authority` | server | Simulates each player's inputs in tick order. Speed hacks can't run more ticks than the server, and lost packets don't stall the player |
| `Rewind.Timeline` | both | Timestamped history: interpolate other players, or rewind hitboxes for lag compensation |
| `Rewind.Codec` | both | Compact `buffer` encoding for `UnreliableRemoteEvent`. Decoding untrusted buffers never errors |
| `Rewind.Lerp` | both | Default blending and comparison for states |

Rewind doesn't own your remotes or your characters, and it has no dependencies. It suits custom character controllers and anything else you move yourself. It isn't for Humanoid physics, which the engine owns.

## How it fits together

```lua
-- Shared: the same simulation on both sides.
local function simulate(state: State, input: Input, dt: number): State
	return { position = state.position + Vector3.new(input.moveX, 0, input.moveZ) * 16 * dt }
end

-- Client, every tick:
local tick = predictor:predict(Input:quantize(readInput()))
inputRemote:FireServer(InputPacket:encode(predictor:recentInputs(4)))
-- Client, when the server's state for a tick arrives:
predictor:reconcile(packet.tick, packet.state)

-- Server, when inputs arrive (repeats from redundant packets are ignored):
local packet = InputPacket:decode(data) -- nil if malformed
for _, entry in packet do
	authority:receive(entry.tick, entry.input)
end
-- Server, once per tick:
if authority:step() > 0 then
	ackRemote:FireClient(player, AckPacket:encode({ tick = authority.tick, state = authority.state }))
end
```

There's a complete, playable example in [`examples/`](examples): a kinematic character with walking, jumping, interpolated remote players and a lag-compensated hit check. Run `rojo serve dev.project.json` and start a local server with two players.

## Install

**Wally**

```toml
[dependencies]
Rewind = "layfate/rewind@0.1.1"
```

**pesde**

```sh
pesde add zense/rewind
```

The two names are the same package: each registry's scope is the account it's published from.

**Manually:** download `Rewind.rbxm` from the [latest release](https://github.com/Layfate/Rewind/releases/latest) and put it in `ReplicatedStorage`. Each release's model carries a signed attestation of the workflow run that built it from the tagged commit. To check yours:

```sh
gh attestation verify Rewind.rbxm --repo Layfate/Rewind
```

### Requirements

- **Luau's new type solver**, for the codec's inferred types. Rewind uses type functions, which the old solver doesn't support. At runtime it works either way.
- Rewind's modules use string requires (`require("./Lerp")`), which Roblox supports.

## Rules for `simulate`

1. **Deterministic.** The same state and input give the same result on the client and the server. Don't read `os.clock()`, `math.random()` or the workspace; put everything the simulation needs in the state or the input.
2. **Return a new state.** Don't change the one you're given: the predictor keeps old states to compare with the server's. Rewind errors if `simulate` returns the same table it got.
3. **Predict with quantized inputs.** A codec may round values (`Codec.ranged` uses 2 bytes). Use `Input:quantize(input)` so the client simulates exactly what the server will decode.

## Predictor

```lua
local predictor = Rewind.Predictor.new({
	state = spawnState,     -- the server must start from the same state
	simulate = simulate,
	tickRate = 60,          -- optional, default 60
	isClose = nil,          -- optional: compare predicted and server states (default: every field within 0.001)
	maxPending = 120,       -- optional: unconfirmed ticks to keep
})
```

| | |
|---|---|
| `predictor:predict(input)` | Simulates one tick now and returns its tick number |
| `predictor:reconcile(tick, state)` | Applies the server's state. Returns `true` if the prediction was wrong and it rewound and replayed. Old or reordered acknowledgements are ignored |
| `predictor:recentInputs(n)` | The newest `n` unconfirmed inputs. Send several per packet so one lost packet loses nothing |
| `predictor:reset(tick, state)` | Starts again, for example after a server-side teleport |
| `predictor.state`, `.tick`, `.ackTick`, `.corrections` | |

## Authority

```lua
local authority = Rewind.Authority.new({
	state = spawnState,
	simulate = simulate,
	validateInput = nil, -- optional: reject malformed inputs
	maxCatchUp = 3,      -- optional: most ticks per step() after jitter
	maxBuffer = 32,      -- optional: how far ahead of the server inputs may be, and the most kept waiting
	lossWait = 2,        -- optional: steps to wait for lost inputs before filling or skipping them
})
```

| | |
|---|---|
| `authority:receive(tick, input)` | Buffers an input. Returns `false` and `"Old"`, `"Duplicate"`, `"TooFarAhead"` or `"Invalid"` if refused |
| `authority:step()` | Call once per server tick. Simulates the inputs that are due and returns how many it simulated |
| `authority:reset(tick, state)` | Starts again. Tell the client so it resets its predictor |
| `authority.state`, `.tick`, `.filled`, `.skipped` | `filled` counts lost inputs replaced by the last one, `skipped` ticks passed over after an outage |

**Why it's safe:** each `step()` earns one tick of credit, saved up to `maxCatchUp`, so a client sending inputs faster than real time gains nothing. Inputs are only ever simulated, never trusted as state.

**When inputs are lost** but later ones have arrived, the server waits `lossWait` steps, then moves on. It repeats the last input for a gap of up to `maxCatchUp` ticks. It skips a longer gap, such as a network outage, without simulating it, so the player stands still for those ticks. Either way the client corrects when the server's state arrives.

## Timeline

```lua
local timeline: Rewind.Timeline<Vector3> = Rewind.Timeline.new({ duration = 1 })
timeline:push(serverTime, position)          -- times must increase; out-of-order pushes are ignored
local shown = timeline:sample(serverTimeNow - 0.1) -- blended between the two states around that time
```

- **Interpolation:** draw other players about 100 ms in the past, so there are always two snapshots to blend between.
- **Lag compensation:** keep a timeline per hitbox on the server and check a shot against `timeline:sample(shotTime)`, where `shotTime` is what the shooter saw. Cap how far back you rewind.

`sample` holds the oldest or newest state outside the range; it doesn't extrapolate. A NaN time gives the newest state. Pass `lerp` to blend your own types. The default handles numbers, `Vector3`, `CFrame`, `Vector2`, `Color3`, `UDim2` and tables of them.

## Codec

```lua
local Codec = Rewind.Codec

local Input = Codec.struct({
	moveX = Codec.ranged(-1, 1), -- 2 bytes; -1, 0 and 1 are exact
	moveZ = Codec.ranged(-1, 1),
	jump = Codec.bool,
})
export type Input = typeof(Input.Type) -- { jump: boolean, moveX: number, moveZ: number }

local InputPacket = Codec.array(Codec.struct({ tick = Codec.u32, input = Input }), 4)
local data = InputPacket:encode(predictor:recentInputs(4)) -- 37 bytes
local packet, err = InputPacket:decode(data)               -- nil, reason if malformed
```

| Codec | Bytes | Notes |
|---|---|---|
| `u8` `u16` `u32` `i8` `i16` `i32` | 1–4 | Encoding refuses values that don't fit instead of wrapping |
| `f32` `f64` | 4, 8 | NaN and ±infinity are refused in both directions |
| `bool` | 1 | Any byte other than 0 or 1 is refused |
| `vector3` | 12 | Three `f32`s |
| `ranged(min, max)` | 2 | Clamped. `min`, `max` and the midpoint are exact |
| `string(maxBytes)` | 1–2 + length | Valid UTF-8 only |
| `enum(values)` | 1 | Up to 256 values |
| `optional(codec)` | 1 + codec | |
| `array(codec, maxCount)` | 1–2 + items | |
| `struct(fields)` | sum of fields | Fields go in sorted name order, with no names on the wire |

`codec:decode(data)` **never errors**. A truncated, oversized or malformed buffer returns `nil` and a reason, so it's safe to call directly on whatever a client sends. `codec:size(value)` gives the encoded size. Unreliable events drop payloads over about 900 bytes, so check big packets.

## Development

Install the toolchain with [Rokit](https://github.com/rojo-rbx/rokit) by running `rokit install`, then:

```sh
lune run tests/run                         # tests (or: luau tests/run.luau)
stylua --check src tests examples          # format
selene src tests examples                  # lint
scripts/check-types.sh globalTypes.d.luau  # types, including the tests that must fail
rojo serve dev.project.json                # the example in Studio
```

**Tool versions** are written only in `rokit.toml`. CI installs the same versions from `tools.lock`, which pins the SHA-256 of each tool's Linux download and of the Roblox type definitions, and refuses any download that doesn't match. After changing a version in `rokit.toml`, run `python3 scripts/tools.py lock`, review the new hashes and commit both files; CI fails until they agree. Renovate opens pull requests for new tool versions (`renovate.json`) and Dependabot for the GitHub Actions, which are pinned to commit SHAs. Both wait a week after a release before proposing it.

The tests include an end-to-end run: a client and a server over a simulated network with latency, jitter and 20% packet loss in both directions, using the real codecs. Across 10 seeds, the client must end up in exactly the server's state. `check-types.sh` needs the Roblox type definitions from [luau-lsp](https://github.com/JohnnyMorganz/luau-lsp/blob/main/scripts/globalTypes.d.luau); `python3 scripts/tools.py install DIR globalTypes.d.luau` downloads the pinned copy. CI runs all of these on every push and pull request.

**Releasing:** bump the version in `src/init.luau`, `wally.toml`, `pesde.toml` and the Wally line above, add a `CHANGELOG.md` section, and push a `vX.Y.Z` tag on `main`. CI checks on every push that these versions agree (`scripts/check-versions.py`). The release workflow runs every CI check, refuses a tag that isn't on `main` or doesn't match the versions, then builds and attests `Rewind.rbxm` and creates the GitHub release. Last, from the `release` environment, it publishes to Wally and pesde when the `WALLY_TOKEN` and `PESDE_TOKEN` secrets are set. Give that environment required reviewers in the repository settings to approve each publish.

## License

MIT
