# Contract: `audioInput.mjs`

The one seam of this feature (research R8). It is pure: no QML, no Quickshell,
no process calls. QML gathers a picture, calls these functions and carries out
the actions. Shapes are defined in [../data-model.md](../data-model.md).

## Exports

```js
// Picture -> View. Everything the Microphone list and row draw.
export function view(picture) -> View

// Actions for clicking the "Cancel speaker echo" switch. [] when the switch
// is not available.
export function toggle(picture) -> Action[]

// Actions for clicking a mic row in the Microphone list. [] when that mic
// is already active.
export function pick(picture, micName) -> Action[]

// What an app's pill and picker say. `target` is the app's pinned node name
// or null for Default.
export function appTarget(picture, target) -> { label, echoCancelled }
```

## Behaviour the test pins down

Each line is one or more `node:assert` cases in `audioInput.test.mjs`.

1. `view().shown` and `view().hiddenMics` never contain a virtual source,
   including `ecSource` (FR-001).
2. `showSwitch` is false when `enabled` is false. `shown`, `active` and
   `detail` then match today's list: the default source, if physical, is
   active (FR-012).
3. `on` is true only when available and the default is `ecSource`.
4. `toggle` from off returns `[pin(capture.id, active), setDefault(ecSource)]`
   in that order (FR-003, R7).
5. `toggle` from on returns `[setDefault(aecInput), unpin(capture.id)]` in
   that order (FR-004, R7).
6. `pick` with the switch on returns only `pin(capture.id, mic)`. With it off,
   it returns only `setDefault(mic)`. When not available, it returns
   `setDefault(mic)` (FR-005). It returns `[]` only when nothing would
   change: off and already the default, or on and already pinned and linked.
   Picking the mic WirePlumber fell back to pins it.
7. With the switch on, `active` is `capture.from` even when `capture.pin`
   names another mic or a mic that is gone (R3, R4, FR-011).
8. With the switch on and `capture.from` null, `active` is `capture.pin` if
   that mic is present, else null and `detail` is `No microphone`.
9. An external default set to a physical mic gives `on` false with that mic
   active, whatever `capture.pin` says (FR-006).
10. `detail` matches the table in the data model for each state (FR-007).
11. A hidden mic that is active is in `shown` and not in `hiddenMics`.
12. `appTarget(picture, null)` is `{ label: "Default", echoCancelled: on }`.
    `appTarget(picture, ecSource)` is
    `{ label: "Echo cancelled", echoCancelled: true }`. A physical mic gives
    its description and `echoCancelled: false` (FR-009).
13. `view().appDefault` is `<mic description>, echo cancelled` when on and
    `<mic description>` when off (FR-010).
14. No function mutates its input picture.

## QML side (not under test, checked with `verify-quickshell`)

- `AudioList.qml` (input) draws `view().shown` and `view().hiddenMics`, puts
  the switch row under the slider when `showSwitch`, and disables it when not
  `available`.
- The slider and mute bind to the node named `view().active` (R6).
- `Controls.qml`'s Microphone row uses `view().detail`, replaced by `Muted`
  when muted.
- `Rail.qml` applies actions: `setDefault` sets
  `Pipewire.preferredDefaultAudioSource`; `pin` and `unpin` go through the
  existing `routeStream` path.
