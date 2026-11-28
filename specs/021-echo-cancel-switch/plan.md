# Implementation Plan: Echo Cancel Switch

**Branch**: `021-echo-cancel-switch` | **Date**: 2026-11-28 | **Spec**: [spec.md](spec.md)

**Input**: Feature specification from `specs/021-echo-cancel-switch/spec.md`

## Summary

The Microphone list in quick controls stops listing the virtual Echo
Cancellation Source. It lists real mics only, plus a "Cancel speaker echo"
switch under the volume slider.

- **Switch on**: the default source becomes the echo-cancel source, and the
  echo-cancel capture stream is pinned with `target.object` to the picked mic.
  The panel already uses that mechanism for app streams (research R3).
- **Switch off**: the picked mic becomes the default, and the pin is removed.
- **What the panel shows**: it is read from live state. The switch position
  comes from the default source. The mic in use comes from what the capture
  stream is actually linked to (R4). Nothing is stored.
- **Fallback**: WirePlumber already keeps the capture stream off its own
  source and falls back when the pinned mic is unplugged. The shell writes no
  repair pins (R3).

All the rules live in one pure module, `audioInput.mjs`, with a build-time
node test (R8). The QML only gathers state, draws it, and carries out the
actions the module returns. Two read-only options carry the module's node
names from the system config into `Config.qml` (R5).

## Technical Context

**Language/Version**: QML (Quickshell 0.3.2, Qt 6), one ECMAScript module, Nix

**Primary Dependencies** (all already in the session): Quickshell
`Quickshell.Services.Pipewire` (`PwNodeLinkTracker`), PipeWire 1.6.11
`libpipewire-module-echo-cancel`, WirePlumber 0.5.19, `pw-metadata`

**Storage**: none (FR-006)

**Testing**:
- `nix flake check`.
- The system build, which runs `mango-qml-check` and the new
  `mango-audio-input-test`.
- `just qs-check`.
- [quickstart.md](quickstart.md) M1 to M9 by hand, with `verify-quickshell`
  screenshots.

**Target Platform**: NixOS, Mango session

**Project Type**: desktop shell configuration

**Performance Goals**: the panel reflects a switch flip or a mic pick within
one PipeWire update (well under 0.5 s). The added test runs in under a second
(SC-004).

**Constraints**:
- An app on the default source never gets the echo-cancel source's own output
  as input (SC-003).
- Mute survives a switch flip (story 4).
- With echo cancel disabled, the panel is unchanged (FR-012).

**Scale/Scope**:
- About 120 lines of module and 200 lines of test.
- About 80 changed lines across `AudioList.qml`, `Controls.qml` and `Rail.qml`.
- About 25 lines of Nix.
- Glossary and option text edits.

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Principle            | How this plan complies                                  | Pass |
|----------------------|---------------------------------------------------------|------|
| I. Evaluation-time   | Typed read-only name options; rules tested in the build | Yes  |
| II. Determinism      | No new sources or ambient state                         | Yes  |
| III. Fast gate       | One node run in `extraDependencies`, like displayLayout | Yes  |
| IV. Single source    | Node names defined once as options; glossary fixed      | Yes  |
| V. Toggleable        | Mango reads only declared `echoCancel.*` options        | Yes  |

The two compliance questions:
- **Could evaluation have caught this class of error, and does it now?** The
  confusing routing states are rules in `audioInput.mjs`. The build test pins
  each of them (contract items 1 to 14). Whether WirePlumber falls back as
  research R3 says cannot be checked at evaluation time. Quickstart M4 covers
  it.
- **Does this evaluate identically on the other machines?** Yes. Only
  `system.audio.echoCancel.enable` differs, and it hides the switch.

Principle IV also requires these edits in this change:
- `GLOSSARY.md`: rewrite **Echo-cancel pair** and **Reference signal** for
  monitor mode (apps play to the real sink, and AEC reads its monitor). Add
  **AEC input**.
- `common/options.nix`: rewrite the `echoCancel.enable` description. It
  currently says "Select the Echo Cancellation Source device as your
  microphone".
- `common/system/system.nix`: rewrite the comment that says the same.
- `docs/aec-research.md`: check it for the same advice.

Post-design re-check: still passes. No new packages, and no stored state.

## Project Structure

### Documentation (this feature)

```text
specs/021-echo-cancel-switch/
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
├── options.nix                  # + echoCancel.sourceName, .captureName (readOnly)
└── system/system.nix            # use them in source.props / capture.props
modules/mango/
├── quickshell.nix               # pass echoCancel + names to Config.qml; copy
│                                #   audioInput.mjs; mango-audio-input-test
└── quickshell/
    ├── audioInput.mjs           # NEW: view / toggle / pick / appTarget
    ├── audioInput.test.mjs      # NEW: node:assert cases from the contract
    ├── Config.qml               # + echoCancel, echoCancelSource, echoCancelCapture
    ├── Rail.qml                 # micPicture; PwNodeLinkTracker on capture;
    │                            #   applyMicActions
    ├── AudioList.qml            # input list from Mic.view; switch row; slider on
    │                            #   the active mic; app pills via Mic.appTarget
    ├── Controls.qml             # Microphone row detail and mute from Mic.view
    └── README.md                # add the switch row to Components if it is a
                                 #   new component (see below)
GLOSSARY.md                      # audio terms (Principle IV)
```

**Structure Decision**: Everything stays in the existing Quickshell directory
and the two common Nix files. The switch row is a `ListRow` with a trailing
switch. `ListRow` has no switch today, and the README has no `Switch`
component. If nothing else needs one, it is drawn inline from tokens. If the
tasks find a second use, it becomes a `Switch` component in the README tables.

## Complexity Tracking

No constitution violations.
