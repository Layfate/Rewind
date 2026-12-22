# Changelog

All notable changes to Rewind are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and Rewind uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.1.2] - 2026-12-22

No changes to the library's code: this release is about how it's built.

### Added

- `Rewind.rbxm` on each GitHub release comes with a signed attestation of the workflow run that built it. Check a download with `gh attestation verify Rewind.rbxm --repo Layfate/Rewind`.

### Changed

- Releases are built with Rojo 7.8.1, only from commits on `main` that pass every check, with tools whose downloads are pinned by SHA-256.

## [0.1.1] - 2026-12-18

### Fixed

- `Rewind.Authority` no longer freezes a player for good after a network outage of about a third of a second or more, or when a player's first inputs are lost. Gaps longer than `maxCatchUp` are now skipped without simulating them, and `lossWait` applies once per gap instead of once per lost tick.
- `Authority:reset` no longer lets an input from before the reset be repeated after it.
- `Timeline:sample` returns the newest state for a NaN time instead of a NaN state, and `Timeline:push` refuses infinite times.
- `Codec.f32` and `Codec.string` now error when encoding a number too big for an f32 or invalid UTF-8, which the other side would refuse to decode.

### Added

- `authority.skipped`: how many ticks were skipped after an outage.

## [0.1.0] - 2026-11-29

The first release.

- `Rewind.Predictor`: client-side prediction with reconciliation, replay of unconfirmed inputs, `recentInputs` for redundant sends, and detection of a `simulate` that changes its state in place.
- `Rewind.Authority`: server-side simulation in tick order, with tick credit against speed hacks, refusal of old, duplicate, far-ahead and invalid inputs, and filling in lost inputs.
- `Rewind.Timeline`: timestamped history with blended sampling, for interpolation and lag compensation.
- `Rewind.Ticker`: a fixed-timestep clock with render alpha.
- `Rewind.Codec`: buffer codecs (`u8` to `i32`, `f32`, `f64`, `bool`, `vector3`, `ranged`, `string`, `enum`, `optional`, `array`, `struct`) with inferred types, `quantize`, and a `decode` that never errors on untrusted input.
- `Rewind.Lerp`: default blending and comparison for numbers, vectors, Roblox types and tables.
- A playable example: a kinematic character over `UnreliableRemoteEvent`.
