# Tasks: Echo Cancel Switch

**Input**: design documents in `specs/021-echo-cancel-switch/`

**Prerequisites**: [plan.md](plan.md), [spec.md](spec.md),
[research.md](research.md), [data-model.md](data-model.md),
[contracts/audio-input.md](contracts/audio-input.md),
[quickstart.md](quickstart.md)

**Tests**: FR-013 asks for build-time checks of the routing rules. They go in
`modules/mango/quickshell/audioInput.test.mjs`, one task per story, each
naming the contract items it covers. Write each story's tests first and see
them fail. Everything else is checked by `mango-qml-check`, `just qs-check`
and the quickstart by hand.

**Design reference**: `mocks/echo-cancel-mocks.html`, section "Mock A". All QML
uses the tokens and components of `modules/mango/quickshell/README.md`, with
no literal colour, size or radius.

**Words**: physical mic, AEC input, active mic, on, available, picture, view,
action, as defined in [data-model.md](data-model.md). In examples the
echo-cancel source is `echo-cancel-source` and the capture stream is
`echo-cancel-capture`.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: can run in parallel (different files, no unfinished dependency)
- **[Story]**: the user story the task belongs to (US1 to US5)

---

## Phase 1: Setup

- [X] T001 By hand, before any code, prove research R3 on the live session.
  Plug in a second mic. Find the capture stream id with
  `pw-dump | jq '.[] | select(.info.props["node.name"]=="echo-cancel-capture") | .id'`.
  Pin it: `pw-metadata <id> target.object <second mic node.name>`.
  Set the default: `wpctl set-default <echo-cancel-source id>`.
  Check `pw-link -l | grep -A2 echo-cancel-capture` shows the second mic.
  Unplug that mic. The capture stream must link to the remaining real mic,
  never to `echo-cancel-source`. Plug it back in and check that it re-links.
  Restore with `pw-metadata -d <id> target.object` and
  `wpctl set-default <previous mic id>`. Write the result under "Check" of
  R3 in `specs/021-echo-cancel-switch/research.md`. If the capture stream
  ever links to its own source, stop: the plan needs a shell-side guard for
  FR-011.

---

## Phase 2: Foundational (blocks every story)

- [X] T002 [P] In `common/options.nix`, next to `audio.echoCancel.enable`, add
  `audio.echoCancel.sourceName` (default `"echo-cancel-source"`) and
  `audio.echoCancel.captureName` (default `"echo-cancel-capture"`). Both are
  `types.str` with `readOnly = true` and a description saying the Quickshell
  Microphone panel finds the nodes by these names. Rewrite the `enable`
  description: drop "Select the Echo Cancellation Source device as your
  microphone in call apps", and say the rail's Microphone list has a
  "Cancel speaker echo" switch instead.
- [X] T003 In `common/system/system.nix` echo-cancel module args, set
  `"source.props"."node.name"` from
  `config.system.audio.echoCancel.sourceName`. Add
  `"capture.props" = { "node.name" = config.system.audio.echoCancel.captureName; }`.
  Keep `node.description = "Echo Cancellation Source"`. Rewrite the comment
  line "Select "Echo Cancellation Source" as the microphone in call apps" to
  point at the rail's switch. Depends on T002.
- [X] T004 [P] Create `modules/mango/quickshell/audioInput.mjs` with the four
  exports of [contracts/audio-input.md](contracts/audio-input.md) (`view`,
  `toggle`, `pick`, `appTarget`) as stubs. Add the private helpers from
  data-model "Derived entities", written exactly as defined there:
  - `isPhysical(s)`: `virtual` false.
  - `available(p)`: "`enabled` and the `ecSource` node is present and
    `capture` is not null".
  - `isOn(p)`: "`available` and `defaultSource === ecSource`".
  - `aecInput(p)`: "`capture.from` when it names a physical mic, else
    `capture.pin` when it names a present physical mic, else null".
  - `activeMic(p)`: "the AEC input when on, else `defaultSource` when it is a
    physical mic, else null".

  Action objects are exactly `{ setDefault: name }`,
  `{ pin: id, target: name }` and `{ unpin: id }`. Start the file with a
  comment saying it is pure and is tested by `audioInput.test.mjs`
  (`mango-audio-input-test`).
- [X] T005 [P] Create `modules/mango/quickshell/audioInput.test.mjs` in the
  style of `displayLayout.test.mjs`: `node:assert/strict`, `import * as Mic`,
  and a header comment naming `mango-audio-input-test`. Add fixtures:
  - `builtin`: `alsa_input.pci-0000_00_1f.3.analog-stereo`, "Built-in Audio
    Analog Stereo".
  - `jabra`: `alsa_input.usb-Jabra_Evolve2_65.mono-fallback`, "Jabra Evolve2
    65 Mono".
  - `ec`: `echo-cancel-source`, "Echo Cancellation Source", `virtual: true`.
  - `picture(overrides)`: a builder with defaults `enabled: true`,
    `ecSource: "echo-cancel-source"`, `sources: [builtin, jabra, ec]`,
    `hidden: []`, `defaultSource: builtin.name`, and
    `capture: { id: 39, pin: null, from: builtin.name }`.
- [X] T006 In `modules/mango/quickshell.nix`, add these `replaceVars` entries
  for `Config.qml`:
  - `echoCancel = lib.boolToString config.system.audio.echoCancel.enable;`
  - `echoCancelSource = config.system.audio.echoCancel.sourceName;`
  - `echoCancelCapture = config.system.audio.echoCancel.captureName;`

  Copy `audioInput.mjs` into `quickshellDir` beside `displayLayout.mjs`. Add an
  `audioInputTest` derivation (`mango-audio-input-test`), a copy of
  `displayLayoutTest` for `audioInput.mjs` and `audioInput.test.mjs`, with a
  comment naming specs/021 and the contract. Add it to
  `system.extraDependencies`. Depends on T002, T004, T005.
- [X] T007 In `modules/mango/quickshell/Config.qml`, add
  `readonly property bool echoCancel: @echoCancel@`,
  `readonly property string echoCancelSource: "@echoCancelSource@"` and
  `readonly property string echoCancelCapture: "@echoCancelCapture@"`, each
  with a one-line comment. Depends on T006.
- [X] T008 In `modules/mango/quickshell/Rail.qml`, import `audioInput.mjs` as
  `Mic`. Add:
  - `ecCapture`: the `audioStreams` node whose name is
    `Config.echoCancelCapture`.
  - A `PwNodeLinkTracker` on `ecCapture`, always running, not gated on
    `audioListOpen`. Its incoming link group's `source.name` is
    `capture.from` (research R4).
  - `micPicture`: the data-model Picture. `sources` comes from `audioInputs`
    as `{ name, description, virtual }`. `capture` is
    `{ id: ecCapture.id, pin: streamTargets[ecCapture.id] ?? null, from }`.
  - `micView`: `Mic.view(micPicture)`.
  - `applyMicActions(actions)`, applying in order. `setDefault` sets
    `Pipewire.preferredDefaultAudioSource` to the node with that name. `pin`
    and `unpin` run the same `pw-metadata` commands as `routeStream`.

  `streamTargets` is only filled while `audioListOpen`, so `pin` there may be
  null when the list is closed. That is fine, because `view` prefers
  `capture.from`. Also make `ecCapture` bind (add it to the tracker's
  `objects`) so its properties fill in. Depends on T004, T007.

**Checkpoint**: `nix build` of the host's system runs an empty
`mango-audio-input-test` and `mango-qml-check` cleanly.

---

## Phase 3: User Story 1 - Turn echo cancellation on and off (P1) MVP

**Goal**: one switch moves apps on the default between raw and echo-cancelled
input from the same mic.

**Independent test**: quickstart M2. With one real mic, flip the switch and
read `wpctl status` and `pw-link -l`.

- [X] T009 [US1] In `modules/mango/quickshell/audioInput.test.mjs`, add cases
  for contract items 3, 4, 5 and 10:
  - `on` only when available and the default is `ecSource`.
  - `toggle` from off returns
    `[{ pin: 39, target: builtin.name }, { setDefault: "echo-cancel-source" }]`
    in that order.
  - `toggle` from on returns
    `[{ setDefault: <aecInput> }, { unpin: 39 }]` in that order.
  - `toggle` returns `[]` when not available.
  - `detail` for each row of the data-model table: "`Echo
    cancelled · <mic>`", "`<mic>`", "`Echo cancel unavailable · <mic>`", "`No
    microphone`", where `<mic>` is the description.

  Run `node audioInput.test.mjs` and see it fail.
- [X] T010 [US1] In `modules/mango/quickshell/audioInput.mjs`, implement
  `view().showSwitch` ("`enabled` (FR-002, FR-012)"), `available`, `on` and
  `detail`, and implement `toggle`. Turning on pins first, then sets the
  default. Turning off sets the default first, then unpins (research R7).
  T009 passes.
- [X] T011 [US1] In `modules/mango/quickshell/AudioList.qml`, input case only:
  under the `CapsuleSlider`, add the switch row when
  `Rail.micView.showSwitch`. Build it from `ListRow`: label "Cancel speaker
  echo", detail "Removes speaker sound from the mic", `activeColor:
  Config.raised2`, and a trailing switch drawn from tokens. The track is
  `Config.raised3`, or `Config.fg` when on. The knob is `Config.dim`, or
  `Config.onAccent` when on. Radii are `height / 2`, with `Anim` on the knob.
  Show it at reduced opacity and ignore clicks when not `available`. A click
  calls `Rail.applyMicActions(Mic.toggle(Rail.micPicture))`. Follow Mock A.
- [X] T012 [US1] In `modules/mango/quickshell/Controls.qml`, Microphone
  `ToggleRow`: set `detail` to `Rail.micView.detail`, still replaced by
  `"Muted"` when muted. Keep `visible` true while any physical mic exists.
- [X] T013 [US1] Check quickstart M2 with the `verify-quickshell` skill:
  screenshot the open Microphone list with the switch off and on, and the
  closed row with it on.

**Checkpoint**: US1 works with one mic. The list may still show the
echo-cancel source until US2.

---

## Phase 4: User Story 2 - Pick which mic is used (P1)

**Goal**: only real mics are listed, and a pick changes the mic in use in
either switch position.

**Independent test**: quickstart M1, M3, M4, M5 and M7 with two mics.

- [X] T014 [US2] In `modules/mango/quickshell/audioInput.test.mjs`, add cases
  for contract items 1, 6, 7, 8, 9, 11 and 14:
  - No virtual source appears in `shown` or `hiddenMics`, even when hidden or
    the default.
  - `pick` when on gives only `[{ pin: 39, target: jabra.name }]`. When off it
    gives only `[{ setDefault: jabra.name }]`. When not available it gives
    `setDefault`. Picking the active mic gives `[]`.
  - When on, `active` is `capture.from` even when `pin` names jabra or a gone
    mic.
  - When on with `from: null`, `active` is the pin if present, else null with
    detail `No microphone`.
  - An external default of jabra gives `on` false and `active` jabra,
    whatever `pin` says.
  - An active hidden mic is in `shown`, not `hiddenMics`.
  - Inputs are deep-frozen with `Object.freeze` and every call still works.
- [X] T015 [US2] In `modules/mango/quickshell/audioInput.mjs`, implement
  `view().active`, `shown` ("Physical mics not hidden, plus the active mic
  always"), `hiddenMics` ("Hidden physical mics other than the active one")
  and `pick`. T014 passes.
- [X] T016 [US2] In `modules/mango/quickshell/AudioList.qml`, when `input`:
  - `shown`, `hidden` and `current` come from `Rail.micView` and are mapped
    back to `Rail.audioInputs` nodes by name.
  - A device row click calls
    `Rail.applyMicActions(Mic.pick(Rail.micPicture, modelData.name))`.
  - Hide and Show still use `Rail.setAudioHidden`.

  The output case (`input: false`) stays exactly as today.
- [X] T017 [US2] Check quickstart M1, M3, M4, M5 and M7 by hand and with
  `verify-quickshell`. M4 must never show `echo-cancel-source` as the AEC
  input.
  Done 2026-11-28: M1, M3 (re-pin), M7, plus M2, M6, M8 and M9 under their own
  tasks. The fallback was simulated with a pin to a missing node (T001).
  M4 and M5 (real unplug and replug) were confirmed by hand by the user in
  `dot-emacs-bqn.2`.

---

## Phase 5: User Story 3 - See what each recording app gets (P2)

**Goal**: app rows and the app device picker say whether Default means echo
cancelled.

**Independent test**: quickstart M8.

- [X] T018 [US3] In `modules/mango/quickshell/audioInput.test.mjs`, add cases
  for contract items 12 and 13:
  - `appTarget(p, null)` is `{ label: "Default", echoCancelled: on }`.
  - `appTarget(p, "echo-cancel-source")` is
    `{ label: "Echo cancelled", echoCancelled: true }`.
  - A physical mic gives its description and `echoCancelled: false`.
  - `appDefault` is "`<mic>, echo cancelled`" when on and "`<mic>`" when off.
- [X] T019 [US3] In `modules/mango/quickshell/audioInput.mjs`, implement
  `appTarget` and `view().appDefault`. T018 passes.
- [X] T020 [US3] In `modules/mango/quickshell/AudioList.qml`, Recording app
  rows (input case):
  - Set the pill label from `Mic.appTarget(Rail.micPicture, target?.name ??
    null).label`, and keep the 18-character cut.
  - When `echoCancelled`, show a `Detail` line under the app name, with the
    `graphic_eq`-style glyph from `Icons` (add one if missing) and
    "`<mic>, echo cancelled`".
  - In the device picker, set the "Default" `ListRow` detail to
    `Rail.micView.appDefault`, and list `micView.shown` and `hiddenMics`
    instead of all sources.
- [X] T021 [US3] Check quickstart M8 with Firefox in a call, using
  `verify-quickshell`.

---

## Phase 6: User Story 4 - Volume and mute act on the picked mic (P2)

**Goal**: the slider and mute follow the physical mic, and a mute survives a
switch flip.

**Independent test**: quickstart M6.

- [X] T022 [US4] In `modules/mango/quickshell/Rail.qml`, add:
  - `micNode`: the `audioInputs` node named `micView.active`.
  - `ecSourceNode`: the node named `Config.echoCancelSource`.
  - `micMuted`: `micNode?.audio?.muted || (micView.on &&
    ecSourceNode?.audio?.muted)` (research R6).
  - `setMicMuted(m)`: sets `micNode.audio.muted = m`. When unmuting, it also
    sets `ecSourceNode.audio.muted = false`.

  Bind both nodes in the tracker's `objects`.
- [X] T023 [US4] In `modules/mango/quickshell/AudioList.qml` (input slider)
  and `modules/mango/quickshell/Controls.qml` (Microphone `ToggleRow` `on`,
  `icon`, `onToggled` and the "Muted" detail), use `Rail.micNode` for
  volume, and `Rail.micMuted` / `Rail.setMicMuted` for mute, instead of
  `Pipewire.defaultAudioSource`.
- [X] T024 [US4] Check quickstart M6: mute, switch off, switch on. The row
  reads "Muted" throughout, and `pw-record --target echo-cancel-source`
  records silence.

---

## Phase 7: User Story 5 - Machines without echo cancellation (P3)

**Goal**: with echo cancel off, the panel is unchanged.

**Independent test**: quickstart M9.

- [X] T025 [US5] In `modules/mango/quickshell/audioInput.test.mjs`, add
  contract item 2. With `enabled: false` and `capture: null`, `showSwitch` is
  false, `toggle` is `[]`, `pick` gives `setDefault`, and a physical default
  is active with its plain description as `detail`. This passes on the T010
  and T015 code; fix `audioInput.mjs` if it does not.
- [X] T026 [US5] Check quickstart M9. Temporarily set
  `system.audio.echoCancel.enable = false` in
  `machines/<hostname>/config.nix` (do not commit). Build, run with
  `verify-quickshell`, and compare the Microphone list against a screenshot
  of today's (pre-feature) list. Revert the edit.

---

## Phase 8: Polish & cross-cutting

- [X] T027 [P] In `GLOSSARY.md` "Audio":
  - Rewrite **Reference signal**: in monitor mode, AEC uses the monitor of
    the default sink, so all playback is reference.
  - Rewrite **Echo-cancel pair**: the module gives a virtual source that apps
    record from, plus a capture stream and a monitor stream. Apps play to the
    real sink.
  - Add **AEC input**: the physical mic that AEC reads from, pinned by the
    Microphone panel's switch and pick. _Avoid_: echo-cancel mic.
- [X] T028 [P] In `docs/aec-research.md`, replace any advice to pick "Echo
  Cancellation Source" as the mic with the rail switch. Point to
  specs/021-echo-cancel-switch.
- [X] T029 [P] In `modules/mango/quickshell/README.md`, add a row for the
  switch only if T011 made it a component (`Switch.qml`). Otherwise make no
  change.
- [X] T030 Run the build gate from quickstart: `git add` the new files,
  `nix fmt` (revert unrelated churn), `nix flake check`,
  `nix build '.#nixosConfigurations.<hostname>.config.system.build.toplevel'`
  and `just qs-check`.
- [X] T031 Close the bd tickets for this feature, tick the matching lines here
  `[X]` in the same change, and close epic `dot-emacs-bqn` once all are done.

---

## Dependencies

- **Phase 1** (T001) gates the design. If R3 fails, revise the plan before
  Phase 2.
- **Phase 2**: T002 comes before T003 and T006. T004 and T005 come before
  T006. T006 comes before T007, and T007 before T008.
- **US1** (T009 to T013) needs Phase 2.
- **US2** (T014 to T017) needs Phase 2. Its QML (T016) edits the same file as
  T011, so do it after T011.
- **US3** (T018 to T021) needs US2's `shown` and `active` (T015).
- **US4** (T022 to T024) needs Phase 2 and T015 (`active`).
- **US5** (T025, T026) needs T010 and T015.
- **Polish**: T027 to T029 can run any time after Phase 2. T030 and T031
  come last.

Story order: US1, then US2, then US3, US4 and US5 in any order.

## Parallel examples

- Phase 2: T002, T004 and T005 together (three different files).
- After US2: the T018/T019 pair (US3) and T022 (US4, `Rail.qml`) in
  parallel. Their QML tasks T020 and T023 both touch `AudioList.qml`, so run
  those one after the other.
- Polish: T027, T028 and T029 together.

## Implementation strategy

- **MVP**: Phases 1 and 2 plus US1. That gives a working switch, though the
  list still shows the virtual source.
- **First shippable**: add US2, so the confusion this feature exists to
  remove is gone.
- Then US4 (the mute safety), US3 (app clarity) and US5 (the regression check
  for machines without AEC).
- Run the build gate (T030) at each checkpoint, not only at the end.
