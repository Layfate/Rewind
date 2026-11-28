# Changelog

All notable changes to Rewind are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and Rewind uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.1.0] - 2026-11-29

The first release.

- `Rewind.Predictor`: client-side prediction with reconciliation, replay of unconfirmed inputs, `recentInputs` for redundant sends, and detection of a `simulate` that changes its state in place.
- `Rewind.Authority`: server-side simulation in tick order, with tick credit against speed hacks, refusal of old, duplicate, far-ahead and invalid inputs, and filling in lost inputs.
- `Rewind.Timeline`: timestamped history with blended sampling, for interpolation and lag compensation.
- `Rewind.Ticker`: a fixed-timestep clock with render alpha.
- `Rewind.Codec`: buffer codecs (`u8` to `i32`, `f32`, `f64`, `bool`, `vector3`, `ranged`, `string`, `enum`, `optional`, `array`, `struct`) with inferred types, `quantize`, and a `decode` that never errors on untrusted input.
- `Rewind.Lerp`: default blending and comparison for numbers, vectors, Roblox types and tables.
- A playable example: a kinematic character over `UnreliableRemoteEvent`.
