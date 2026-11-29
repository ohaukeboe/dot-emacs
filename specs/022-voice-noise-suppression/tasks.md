# Tasks: Voice Noise Suppression

**Input**: design documents in `specs/022-voice-noise-suppression/`

**Prerequisites**: [plan.md](plan.md), [spec.md](spec.md),
[research.md](research.md), [data-model.md](data-model.md),
[contracts/audio-input.md](contracts/audio-input.md),
[quickstart.md](quickstart.md)

**Tests**: FR-013 asks for build-time checks of the Microphone-list rules. They
go in `modules/mango/quickshell/audioInput.test.mjs`, one task per story, each
naming the contract items it covers. Write each story's tests first and see
them fail. The evaluation guards of US3 are checked by building scratch
configurations (quickstart G1 to G5). Everything else is checked by
`mango-qml-check`, `just qs-check` and the quickstart by hand.

**Builds on spec 021**: read `modules/mango/quickshell/audioInput.mjs`,
`specs/021-echo-cancel-switch/contracts/audio-input.md` and
`specs/021-echo-cancel-switch/data-model.md` before any task. All 021 test
items (1 to 14) must keep passing after every task.

**Design reference**: the NS switch row is a second `ListRow` with
`switchShown: true`, drawn exactly like the "Cancel speaker echo" row in
`modules/mango/quickshell/AudioList.qml`. `ListRow` already has a switch, so
no new component is needed. Use the tokens of
`modules/mango/quickshell/README.md`; no literal colour, size or radius.

**Words**: NS pair, EC pair, NS on, EC on, NS upstream, head stage, active mic,
loop, as defined in [data-model.md](data-model.md). In examples the NS source
is `noise-suppress-source` and its capture stream `noise-suppress-capture`.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: can run in parallel (different files, no unfinished dependency)
- **[Story]**: the user story the task belongs to (US1 to US3)

---

## Phase 1: Setup

- [X] T001 Run `nix build --no-link --print-out-paths
  '.#nixosConfigurations.desktop.pkgs.rnnoise-plugin'` and confirm
  `lib/ladspa/librnnoise_ladspa.so` exists, and that
  `strings <so> | grep -E 'noise_suppressor_mono|VAD'` lists
  `noise_suppressor_mono`, `VAD Threshold (%)`, `VAD Grace Period (ms)` and
  `Retroactive VAD Grace (ms)` (research R1). If any name differs, correct
  research R1 and R6 before continuing.

---

## Phase 2: Foundational (blocks every story)

- [X] T002 In `common/options.nix`, next to `audio.echoCancel`, add
  `system.audio.noiseSuppress` with:
  - `enable`: `types.bool`, default `true`. Description: runs RNNoise as its
    own stage after echo cancellation, switched in the rail's Microphone list
    ("Suppress background noise", specs/022-voice-noise-suppression).
  - `sourceName`: `types.str`, default `"noise-suppress-source"`,
    `readOnly = true`.
  - `captureName`: `types.str`, default `"noise-suppress-capture"`,
    `readOnly = true`.
  - `vadThreshold`: `types.ints.between 0 99`, default `85`, maps to
    `VAD Threshold (%)`.
  - `vadGracePeriod`: `types.ints.between 0 1000`, default `200`, maps to
    `VAD Grace Period (ms)` (research R6).
- [X] T003 In `modules/mango/quickshell.nix`, next to the echo-cancel entries
  of the `Config.qml` substitutions, add `noiseSuppress =
  lib.boolToString config.system.audio.noiseSuppress.enable`,
  `noiseSuppressSource = config.system.audio.noiseSuppress.sourceName` and
  `noiseSuppressCapture = config.system.audio.noiseSuppress.captureName`,
  with a comment naming specs/022-voice-noise-suppression.
- [X] T004 In `modules/mango/quickshell/Config.qml`, under the echo-cancel
  properties, add `readonly property bool noiseSuppress: @noiseSuppress@`,
  `readonly property string noiseSuppressSource: "@noiseSuppressSource@"` and
  `readonly property string noiseSuppressCapture: "@noiseSuppressCapture@"`,
  with a comment like the echo-cancel one.

**Checkpoint**: `git add` the touched files, then `nix build
'.#nixosConfigurations.desktop.config.system.build.toplevel'` passes.

---

## Phase 3: User Story 1 - Clean voice while gaming (Priority: P1) MVP

**Goal**: one switch turns RNNoise on and off for apps on the default mic, with
echo cancellation off (chain `mic → NS`).

**Independent test**: quickstart M1, M5, M8 and M10 with the echo-cancel switch
off.

### Tests for User Story 1

- [X] T005 [US1] In `modules/mango/quickshell/audioInput.test.mjs`, add a
  `ns` source `{ name: "noise-suppress-source", description: "Noise
  Suppression Source", virtual: true }` and extend the `picture()` helper with
  `nsEnabled: true`, `nsSource: ns.name`, `nsCapture: { id: 41, pin: null,
  from: builtin.name }`, and `ns` in `sources`. Add a block per contract item
  15, 16, 17, 24 (rows "EC off, NS on", "Both off", "NS enabled, not
  available"), 25 and 26 (NS-only rows), and the "NS on, AEC off" and "NS off,
  AEC off" rows of item 19: NS on is `[pin(41, M), pin(39, M),
  setDefault(ns)]`, NS off is `[setDefault(M), unpin(41), unpin(39)]`. Also
  check all 021 blocks still use a picture where NS is off. Run
  `node audioInput.test.mjs` in that directory and see the new blocks fail.

### Implementation for User Story 1

- [X] T006 [US1] In `common/system/system.nix`, under `extraConfig.pipewire`,
  add `(lib.mkIf config.system.audio.noiseSuppress.enable { "61-noise-suppress"
  = ...; })` with one `libpipewire-module-filter-chain` (research R1, R5, R6,
  R9):
  - `"node.description" = "Noise Suppression Source"`, `"audio.rate" = 48000`,
    `"audio.position" = [ "MONO" ]`.
  - `"filter.graph".nodes`: one `type = "ladspa"`, `name = "rnnoise"`,
    `plugin = "${pkgs.rnnoise-plugin}/lib/ladspa/librnnoise_ladspa.so"`,
    `label = "noise_suppressor_mono"`, `control` with
    `"VAD Threshold (%)"` and `"VAD Grace Period (ms)"` from the T002 options
    and `"Retroactive VAD Grace (ms)" = 0`.
  - `"capture.props"`: `"node.name"` = `noiseSuppress.captureName`,
    `"node.passive" = true`, `"node.virtual" = true`.
  - `"playback.props"`: `"node.name"` = `noiseSuppress.sourceName`,
    `"media.class" = "Audio/Source"`, `"node.virtual" = true`.
  - A comment naming specs/022 and saying the capture follows the default
    unless the rail pins it.
- [X] T007 [US1] In the same file's echo-cancel `aec.args`, set
  `"webrtc.noise_suppression" = !config.system.audio.noiseSuppress.enable` so
  only one suppressor runs (FR-003). US3 later replaces this with the typed
  option. (Done directly in its T019 form: `aec.args` is built from the typed
  options.)
- [X] T008 [US1] In `modules/mango/quickshell/audioInput.mjs`, add the NS pair
  for the chain `mic → NS` only: `nsAvailable(p)` (`p.nsEnabled`, the
  `p.nsSource` node present, `p.nsCapture != null`), `nsOn(p)`, `nsUpstream(p)`
  (`nsCapture.from`, else `nsCapture.pin` when present). Make `activeMic` use
  the head stage: when NS on and EC not on, the NS upstream if physical. Add
  `nsShowSwitch`, `nsAvailable`, `nsOn` to `view`. Add `toggleNoise(p)`
  returning the two "AEC off" rows of research R2. Make `pick` pin the NS
  capture when NS is the head stage. Extend `detailOf` and `appDefault` with
  the data-model rows "EC off, NS on" (`Noise suppressed · <mic>`) and
  "NS enabled, not available" (`Noise suppression unavailable · <mic>`);
  when both are unavailable the EC text wins. Make `appTarget` return
  `noiseSuppressed` and handle `target === p.nsSource` as
  `{ label: "Noise suppressed", noiseSuppressed: true, echoCancelled: <EC on> }`.
  Update the header comment's Picture shape. T005 passes.
- [X] T009 [US1] In `modules/mango/quickshell/Rail.qml`, mirror the EC pair:
  `nsCapture` (stream named `Config.noiseSuppressCapture`, only when
  `Config.noiseSuppress`), `nsSourceNode`, add `nsCapture` to the
  `PwObjectTracker` objects, `nsCaptureFrom` from `pwLinkGroups` exactly as
  `ecCaptureFrom`. Add `nsEnabled`, `nsSource`, `nsCapture { id, pin, from }`
  to `micPicture`. Extend `micMuted` with `(micView.nsOn &&
  (nsSourceNode?.audio?.muted ?? false))` and make `setMicMuted(false)` clear
  a mute on `nsSourceNode` too.
- [X] T010 [US1] In `modules/mango/quickshell/AudioList.qml`, add a second
  `ListRow` directly under "Cancel speaker echo": `visible: list.input &&
  Rail.micView.nsShowSwitch`, `label: "Suppress background noise"`, `detail:`
  `"Removes keyboard, fan and game noise between words"` when
  `nsAvailable`, else `"Noise suppression is not running"`, `switchOn:
  Rail.micView.nsOn`, `enabled: Rail.micView.nsAvailable`, `onClicked:
  Rail.applyMicActions(Mic.toggleNoise(Rail.micPicture))`. In the app row,
  show the marker when `routed.echoCancelled || routed.noiseSuppressed`, and
  for a pinned app use `routed.label` instead of the literal
  `"Echo cancelled"`.
- [X] T011 [US1] In `modules/mango/quickshell/Controls.qml`, update the
  Microphone row comment to say the detail also names noise suppression
  (text comes from `Rail.micView.detail`, no logic change).
- [ ] T012 [US1] `git add` all touched files, build the desktop system, run
  `just qs-check`, deploy, restart PipeWire and WirePlumber, and run
  quickstart M1, M5, M8 and M10 with the echo-cancel switch off. Take
  `verify-quickshell` screenshots of the open Microphone list with NS on and
  off. Record results under "Check" in research R5 and R6.

**Checkpoint**: US1 works alone; spec 021 behaviour is unchanged with NS off.

---

## Phase 4: User Story 2 - Noise suppression and echo cancellation together (Priority: P1)

**Goal**: all four switch combinations, EC always before NS, no loop.

**Independent test**: quickstart M2, M3, M4, M6, M7, M9 and M11.

- [ ] T013 [US2] By hand, prove research R3 on the live session after T012:
  find both capture ids with `pw-dump | jq` on `node.name`, remove both pins
  with `pw-metadata -d <id> target.object`, set the default to the NS source
  with `wpctl set-default`, and read `pw-link -l`. Record under "Check" in
  research R3 whether `noise-suppress-capture` ever links to
  `echo-cancel-source` while `echo-cancel-capture` links to
  `noise-suppress-source`. If it never does, mark `repair` as dropped in R3,
  in contract item 27 and in plan.md Complexity Tracking, and skip T016.

### Tests for User Story 2

- [X] T014 [US2] In `modules/mango/quickshell/audioInput.test.mjs`, add a
  small `apply(picture, actions)` simulator (test-only): `setDefault` sets
  `defaultSource`; `pin` sets the matching capture's `pin` and `from`;
  `unpin` clears `pin` and leaves `from`. Add blocks for contract items 18,
  19 (rows "NS on, AEC on" and "NS off, AEC on"), 20, 21 (for every
  combination of 1 to 3 mics, both switches and both picks, no applied
  result has the NS capture's `from` upstream of EC, or any capture pinned to
  its own source), 22, 23 (`view().active` unchanged after `apply` for every
  toggle), 24 ("EC on, NS on" `Echo and noise removed · <mic>`), 25, 26
  (`<mic>, echo cancelled, noise suppressed`), 27 and 28. See them fail.

### Implementation for User Story 2

- [X] T015 [US2] In `modules/mango/quickshell/audioInput.mjs`, make EC on
  true also when NS on and the NS upstream is `p.ecSource`; make `toggle` and
  `toggleNoise` return all rows of research R2's order table, including
  "AEC off while NS on" (`[pin(NS, M)]`, EC stays pinned, research R4); make
  `pick` pin the head stage (EC when EC on, else NS); add the "EC on, NS on"
  detail and `appDefault` wording. With `p.enabled` false, `toggle` returns
  `[]` and the chain is `mic → NS` (item 28). T014 passes, except item 27.
- [X] T016 [US2] In `modules/mango/quickshell/audioInput.mjs`, export
  `repair(p)`: `[]` unless `nsCapture.from === p.ecSource &&
  capture.from === p.nsSource`; then `[{ pin: capture.id, target: <first
  present physical mic> }]` (research R3). In
  `modules/mango/quickshell/Rail.qml`, add `onMicPictureChanged:
  applyMicActions(Mic.repair(micPicture))` with a comment that this is the
  only pin written without a click. Item 27 passes.
- [ ] T017 [US2] Build, deploy and run quickstart M2, M3, M4, M6, M7, M9 and
  M11. Record M7's measured delay under "Latency" in research R6. If it is
  over 40 ms, stop and raise it with the user (SC-002).

**Checkpoint**: both P1 stories done; spec 021's 14 items still pass.

---

## Phase 5: User Story 3 - Echo-cancel settings say only what takes effect (Priority: P2)

**Goal**: the four WebRTC keys as typed options with guards; `extended_filter`
gone (FR-009 to FR-012).

**Independent test**: quickstart G1 to G5; echo cancellation behaves as before.

- [X] T018 [P] [US3] In `common/options.nix`, add the submodule
  `system.audio.echoCancel.webrtc` with no `freeformType` and these options
  (research R7): `highPassFilter` (bool, default `true`), `noiseSuppression`
  (bool, default `!config.system.audio.noiseSuppress.enable`), `gainControl`
  (bool, default `false`, description naming the AGC1 plus AGC2 double gain
  controller), `mobileMode` (bool, default `false`, description "Never set:
  replaces AEC3 with the mobile canceller"). Rewrite the
  `echoCancel.enable` description to point at these settings and at
  specs/022.
- [X] T019 [US3] In `common/system/system.nix`, build `aec.args` from the
  T018 options: `"webrtc.high_pass_filter"`, `"webrtc.noise_suppression"`,
  `"webrtc.gain_control"`, `"webrtc.mobile_mode"`. Delete
  `"webrtc.extended_filter" = true` and the T007 line. Add, under `mkIf
  echoCancel.enable`:
  - an assertion `!webrtc.mobileMode` with message
    `"system.audio.echoCancel.webrtc.mobileMode replaces AEC3 with the mobile canceller; remove it (common/options.nix)"`;
  - an assertion `!(webrtc.noiseSuppression && noiseSuppress.enable)` with a
    message saying two noise suppressors would run and to set one of them to
    false (FR-003);
  - `warnings = lib.optional webrtc.gainControl "..."` explaining that
    PipeWire enables AGC1 and AGC2 together (FR-011).
- [ ] T020 [US3] Run quickstart G1 to G5 as scratch edits in a machine's
  `machines/<hostname>/config.nix`, reverting each one. Confirm G1 and G3 fail
  with their messages, G2 builds with the warning, G4 fails with "option does
  not exist", and G5 builds with no NS nodes. Then build and deploy the clean
  config and confirm with `pw-dump` that the echo-cancel module's
  `aec.args` holds only the four keys.
  - **Done 2026-11-28 at evaluation level** (`extendModules` via
    `nix eval --apply`, no file edits): G1 and G3 fail with their messages,
    G2 warns, G4 gives "The option
    `system.audio.echoCancel.webrtc.extendedFilter' does not exist", G5 has
    no `61-noise-suppress` and WebRTC NS back on. Deploy and `pw-dump` still
    open.

**Checkpoint**: all stories done.

---

## Phase 6: Polish and cross-cutting

- [X] T021 [P] In `GLOSSARY.md`, add **Voice chain** (`mic → [EC] → [NS] →
  app`, EC always first) and **NS pair** (the filter-chain's capture stream
  and source), and add to **Noise suppression** that the repo runs it as its
  own stage after AEC, switched in the Microphone list (specs/022).
- [X] T022 [P] In `docs/aec-research.md`, remove or correct any advice to set
  `webrtc.extended_filter`, pointing at `docs/aec-gaming-research.md`
  section 1.
- [X] T023 [P] In `specs/022-voice-noise-suppression/contracts/audio-input.md`
  and `data-model.md`, correct anything implementation changed (for example
  `repair` dropped in T013).
- [X] T024 Run `nix fmt` and revert unrelated churn, then `nix flake check`
  and the desktop system build, then `just qs-check`. All must pass
  (constitution Development Workflow steps 2 to 4).

---

## Dependencies

- T001 → T002 to T004 → US1 (T005 to T012) → US2 (T013 to T017).
- US3 (T018 to T020) depends only on T002 (it reads `noiseSuppress.enable`),
  and on T007 being in place so T019 can delete it. It can run beside US1's
  QML tasks.
- Polish after all stories.

Within US1: T005 before T008; T006 and T007 touch `system.nix` in sequence;
T008 before T009 and T010; T012 last.
Within US2: T013 first (it can drop T016); T014 before T015 and T016.

## Parallel examples

- After T004: T006 (`system.nix`) beside T005 (test file) beside T018
  (`options.nix`, US3).
- In US1 after T008: T009 (`Rail.qml`) beside T011 (`Controls.qml`).
- Polish: T021, T022 and T023 together.

## Implementation strategy

1. **MVP**: Phases 1 to 3. Noise suppression works with echo cancellation off,
   which covers gaming on headphones, the case the research ranks first.
2. **Then US2**: the combined chain for speakers.
3. **Then US3**: settings cleanup. Small and independent; it can also land
   first as its own commit.
4. Commit per story (Conventional Commits), only when the user says so.
