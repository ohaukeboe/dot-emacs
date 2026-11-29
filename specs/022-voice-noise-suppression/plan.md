# Implementation Plan: Voice Noise Suppression

**Branch**: `022-voice-noise-suppression` | **Date**: 2026-11-28 | **Spec**: [spec.md](spec.md)

**Input**: Feature specification from `specs/022-voice-noise-suppression/spec.md`

## Summary

Two parts, from `docs/aec-gaming-research.md` recommendations 5 and 6.

- **Noise suppression stage.** A PipeWire filter-chain runs RNNoise
  (`rnnoise-plugin`, label `noise_suppressor_mono`) and presents
  `noise-suppress-source`. A second switch in the Microphone list, independent
  of "Cancel speaker echo", makes it the default. The chain is built from the
  default source and `target.object` pins only, as in spec 021: mic → [EC] →
  [NS] → apps (research R2). The WebRTC suppressor is off whenever this stage
  is enabled for the machine, so only one suppressor ever runs (FR-003).
- **Typed echo-cancel settings.** The free-form `aec.args` becomes the
  submodule `system.audio.echoCancel.webrtc` with the four keys PipeWire 1.6.11
  reads. Unknown keys fail evaluation, `mobileMode` fails an assertion,
  `gainControl` warns, and `extended_filter` is gone (research R7).

All Microphone-list rules stay in `audioInput.mjs` and its build-time test,
extended with the NS pair, `toggleNoise` and a loop guard `repair` (R3, R8).

## Technical Context

**Language/Version**: Nix, QML (Quickshell 0.3.2, Qt 6), one ECMAScript module

**Primary Dependencies**: PipeWire 1.6.11 (`libpipewire-module-echo-cancel`,
`libpipewire-module-filter-chain`), WirePlumber 0.5.19, nixpkgs
`rnnoise-plugin` 1.10 (new to the closure), `pw-metadata`

**Storage**: none (FR-005)

**Testing**:
- `nix flake check`, and the system build, which runs `mango-qml-check` and the
  extended `mango-audio-input-test` (contract items 1 to 28).
- Evaluation guards G1 to G5 and hand checks M1 to M11 in
  [quickstart.md](quickstart.md), with `verify-quickshell` screenshots.

**Target Platform**: NixOS, Mango session

**Project Type**: desktop shell and system audio configuration

**Performance Goals**: at most 40 ms added voice delay (SC-002); the NS chain
idle while its switch is off (R5); the panel reflects a flip within one
PipeWire update; the test still runs in under a second.

**Constraints**:
- EC always before NS; never two suppressors (SC-004).
- No capture stream pinned to its own source, and no EC↔NS loop (R3).
- Mute, level and mic in use survive either switch (FR-006).
- A machine with `noiseSuppress.enable = false` is exactly spec 021 (FR-014).

**Scale/Scope**:
- About 60 lines of module changes and 150 lines of test, including a small
  action simulator.
- About 40 changed QML lines in `Rail.qml`, `AudioList.qml`, `Controls.qml`
  and `Config.qml`.
- About 90 lines of Nix: options, assertions, the filter-chain, Config wiring.

No open NEEDS CLARIFICATION: R1 to R10 in [research.md](research.md) settle
them. R3 (whether WirePlumber can form the EC↔NS loop) is checked first in
implementation; its outcome only decides whether `repair` stays.

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Principle          | How this plan complies                                    | Pass |
|--------------------|-----------------------------------------------------------|------|
| I. Evaluation-time | Typed `webrtc` submodule, assertions, warning; rules test | Yes  |
| II. Determinism    | `rnnoise-plugin` from locked nixpkgs; no ambient state    | Yes  |
| III. Fast gate     | Same `mango-audio-input-test`; no VM, no large closure    | Yes  |
| IV. Single source  | Node names once as read-only options; glossary updated    | Yes  |
| V. Toggleable      | `noiseSuppress.enable`; off adds no nodes, no switch      | Yes  |

The two compliance questions:
- **Could evaluation have caught this class of error, and does it now?** Yes,
  for the settings mistake that started this: an ignored `aec.args` key now
  fails evaluation, and so do mobile mode and two suppressors. Chain ordering
  and loops are pinned by contract items 19 to 23 and 27. Whether RNNoise
  sounds better (SC-001) and its latency (SC-002) cannot be evaluated; M5 and
  M7 cover them.
- **Does this evaluate identically on the other machines?** Yes. Both options
  default to `true`; a machine that turns NS off loses the stage and the
  switch, and keeps the WebRTC suppressor (`noiseSuppression` defaults to
  `!noiseSuppress.enable`).

Principle IV edits in this change:
- `GLOSSARY.md`: add **Voice chain** and **NS pair** (the filter-chain's
  capture stream and source, by analogy with **Echo-cancel pair**). Note under
  **Noise suppression** that the repo runs it as its own stage after AEC.
- `common/options.nix`: `echoCancel.enable` description points at the typed
  `webrtc` settings and at spec 022.
- `docs/aec-research.md`: drop or correct any advice to set
  `webrtc.extended_filter`.

Post-design re-check: still passes. One new package, pinned through the flake
lock; no stored state.

## Project Structure

### Documentation (this feature)

```text
specs/022-voice-noise-suppression/
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   └── audio-input.md
├── checklists/
│   └── requirements.md
└── tasks.md             # /speckit-tasks, not yet
```

### Source Code (repository root)

```text
common/
├── options.nix                  # + echoCancel.webrtc submodule; noiseSuppress.{enable,
│                                #   sourceName, captureName, vadThreshold, vadGracePeriod}
└── system/system.nix            # aec.args from webrtc options; assertions + warning;
                                 #   "61-noise-suppress" filter-chain
modules/mango/
├── quickshell.nix               # pass noiseSuppress + names to Config.qml
└── quickshell/
    ├── audioInput.mjs           # NS pair in the picture; toggleNoise; repair;
    │                            #   chain-aware toggle, pick, appTarget, detail
    ├── audioInput.test.mjs      # contract items 15 to 28; action simulator
    ├── Config.qml               # + noiseSuppress, noiseSuppressSource, ...Capture
    ├── Rail.qml                 # nsCapture, nsSourceNode, nsCaptureFrom; picture;
    │                            #   apply repair; micMuted counts NS source
    ├── AudioList.qml            # NS switch row; app marker for both stages
    └── Controls.qml             # Microphone row detail (text from Mic.view)
GLOSSARY.md                      # Voice chain, NS pair
docs/aec-research.md             # extended_filter advice
```

**Structure Decision**: Everything stays in the files spec 021 already uses.
The NS switch row reuses the EC switch row's drawing from 021; if that was
drawn inline, this second use makes it a `Switch` component in the Quickshell
`README.md` tables, as 021's plan said a second use would.

## Complexity Tracking

No constitution violations. One deliberate exception to 021 R3's "no shell
repair pins": `repair` writes a pin without a click, only in the EC↔NS loop
state (research R3), and is dropped if the first implementation task shows
WirePlumber never forms it.
