# Contract: `audioInput.mjs` (spec 022 additions)

Extends `specs/021-echo-cancel-switch/contracts/audio-input.md`. Every 021
behaviour item must still pass with `nsEnabled` false, and with `nsEnabled`
true and NS off. Shapes are in [../data-model.md](../data-model.md).

## Exports

```js
export function view(picture) -> View              // + nsShowSwitch, nsAvailable, nsOn
export function toggle(picture) -> Action[]        // EC switch, now chain-aware
export function toggleNoise(picture) -> Action[]   // NEW: NS switch
export function pick(picture, micName) -> Action[] // pins the head stage
export function appTarget(picture, target)
  -> { label, echoCancelled, noiseSuppressed }     // + noiseSuppressed
export function repair(picture) -> Action[]        // NEW: [] unless Loop
```

## Behaviour the test pins down

Numbering continues from 021.

15. `view().shown` and `hiddenMics` never contain `nsSource` (FR-001 of 021).
16. `nsShowSwitch` is false when `nsEnabled` is false, and `toggleNoise`
    returns `[]` (FR-014).
17. `nsOn` is true only when NS is available and the default is `nsSource`.
18. `on` (EC) is true when the default is `nsSource` and the NS upstream is
    `ecSource`.
19. `toggleNoise` returns research R2's action list for each of its four rows,
    in that order.
20. `toggle` with NS on returns R2's rows: on is
    `[pin(EC, M), pin(NS, ecSource)]`; off is `[pin(NS, M)]`.
21. No action list from any click ever leaves a state where the NS capture is
    upstream of the EC capture (EC before NS, FR-002), or where a capture is
    pinned to its own source.
22. `pick` with NS on pins the head stage: EC when EC on, else NS. When NS
    is the head stage, it also pins the EC capture to the same mic, so the
    unused EC capture never follows the NS source (research R4).
23. Neither switch's actions change the active mic: `view().active` is the same
    before and after applying them to a simulated picture (FR-006).
24. `detail` matches the data-model table for every row, including the
    unavailable rows (FR-007).
25. `appTarget(p, null)` gives `noiseSuppressed: nsOn`;
    `appTarget(p, nsSource)` gives `{ label: "Noise suppressed",
    noiseSuppressed: true, echoCancelled: <EC on> }`; a physical mic gives both
    flags false (FR-007).
26. `appDefault` follows the data-model wording for all four states.
27. `repair` returns `[]` for every state the panel's own actions create, and
    `[pin(EC, preferred physical mic)]` for the Loop state.
28. With EC disabled for the machine (`enabled` false) and NS on, the chain is
    `mic → NS`, and `toggle` returns `[]`.

Item 23 needs a small simulator in the test that applies actions to a picture
(setDefault, pin; `from` follows the pin, and an unpinned capture follows the
default unless that is its own source). It lives in the test file, not the
module. The test walks every sequence of up to four clicks (both switches,
two picks) and checks items 21, 23 and that `repair` stays `[]`.

## QML side (not under test, checked with `verify-quickshell`)

- `AudioList.qml` adds the NS switch row under the EC row when
  `nsShowSwitch`, disabled when not `nsAvailable`, wired to
  `Mic.toggleNoise`.
- `Rail.qml` adds `nsCapture`, `nsSourceNode`, `nsCaptureFrom` (same global
  link group lookup as 021 R4), the new picture fields, and applies
  `Mic.repair(micPicture)` when the picture changes.
- `micMuted` also counts a mute on the NS source when `nsOn`; unmute clears it.
- The app row's "echo cancelled" marker becomes a marker for whichever stages
  apply.
