# Research: Echo Cancel Switch

Findings come from the live session on 2026-11-28 (PipeWire 1.6.11,
WirePlumber 0.5.19, Quickshell 0.3.2) and from the repository.

## R1. What the echo-cancel module creates

The module (`common/system/system.nix`, `monitor.mode = true`) creates three
nodes that share one `node.link-group` (`echo-cancel-<pid>-<n>`):

| Node                  | `media.class`        | Role                              |
|-----------------------|----------------------|-----------------------------------|
| `echo-cancel-capture` | `Stream/Input/Audio` | AEC input; reads a real mic       |
| `echo-cancel-sink`    | `Stream/Input/Audio` | Reference; reads the sink monitor |
| `echo-cancel-source`  | `Audio/Source`       | What apps record from             |

All three carry `node.virtual = true`. `echo-cancel-capture` has
`node.autoconnect = true` and `node.passive = true`, and has no
`target.object`, so WirePlumber links it to the default source.

- **Decision**: Identify the echo-cancel source and capture stream by node
  name. Set both names explicitly in the module's `source.props` and
  `capture.props`, from one read-only option (R5).
- **Rationale**: The names are the module's defaults today. Pinning them makes
  them a contract instead of an accident of upstream defaults.
- **Alternatives considered**: Matching on `node.link-group` prefix (changes
  per start, and is not a public contract). Matching on `node.virtual` only
  (also matches other filter chains a machine might add later).

## R2. Real mics versus virtual sources

`Rail.audioInputs` lists every non-stream source, so the echo-cancel source
appears next to the real mics today.

- **Decision**: A physical mic is an `Audio/Source` whose `node.virtual` is not
  `"true"`. The pure module filters on that, so any virtual source (not only
  echo cancel) stays out of the Microphone list.
- **Rationale**: It matches FR-001 and the existing rule in `Rail.qml` that
  treats `node.virtual` streams as filter chains, not apps.
- **Alternatives considered**: Excluding the echo-cancel name only. It would
  let other virtual sources back in under the same confusion.

## R3. Pinning AEC input, and what happens when the pin dangles

`target.object` in the `default` metadata works on `echo-cancel-capture` the
same way it does on app streams. `Rail.routeStream` already writes it with
`pw-metadata <id> target.object <node.name>`. With the BRIO as default, the
capture stream was linked to `alsa_input.usb-046d_BRIO_…` (seen with
`pw-link -l`).

WirePlumber skips targets in the stream's own link group, so the capture
stream is never linked to `echo-cancel-source`, even when that source is the
default. If the pinned mic disappears, WirePlumber falls back to the best
remaining source outside the group. When that mic returns, the pin re-binds
to it.

- **Decision**: Do not write any "repair" pin from the shell. The panel reads
  the mic that AEC actually reads from (R4) and shows that one. The stale pin
  stays in place, so the picked headset is used again when it reconnects.
- **Rationale**: WirePlumber already does the fallback FR-011 asks for, even
  while the shell is closed or restarting. A shell-side repair would fight it
  and only work while the panel runs.
- **Alternatives considered**: Re-pinning on every node change from
  `Rail.qml`. That adds a second writer of routing state and races
  WirePlumber.
- **Check**: quickstart M4 unplugs the pinned mic with the switch on and
  confirms the fallback. If WirePlumber ever links the capture stream to its
  own source, this decision is wrong and needs a shell-side guard.
- **Checked 2026-11-28 (T001)**, with the default source set to
  `echo-cancel-source` throughout:
  - Pinned to the AB13X headset adapter: the capture stream re-linked to it
    within 3 s. The ports renegotiate (`input_MONO` from `capture_MONO`), so
    read the linked node, not a port name.
  - Pinned to a node name that does not exist, which stands in for an
    unplugged mic: it fell back to the BRIO.
  - No pin: it stayed on the BRIO, and was never linked to
    `echo-cancel-source`.

  A real unplug and replug was not done (no hands on the hardware). Quickstart
  M4 and M5 still cover it.

## R4. Reading what AEC reads from

Quickshell 0.3.2 exposes `PwNodeLinkTracker { node; linkGroups }`, and each
`PwLinkGroup` has `source` and `target` nodes.

- **Decision**: `Rail.qml` keeps one `PwNodeLinkTracker` on the echo-cancel
  capture node, always (not only while the list is open). The `source` of its
  incoming link group is the **AEC input**, and the pure module receives that
  node's name as `captureFrom`.
- **Found in implementation**: `PwNodeLinkTracker` on the capture node
  reported no link groups, while the global `Pipewire.linkGroups` held
  `BRIO -> echo-cancel-capture`. `Rail.qml` therefore takes the group whose
  `target.id` is the capture node's id from `Pipewire.linkGroups`.
- **Rationale**: The closed Microphone row must name the mic (SC-001). This is
  read state, not a guess from the pin, so it is right after fallback (R3) and
  after changes made by other tools (FR-006).
- **Alternatives considered**: Deriving the mic from the pin alone (wrong after
  a fallback). Running `pw-link -l -m` as a process (a second long-running
  parser for data Quickshell already has).

## R5. Getting the machine's echo-cancel state into the shell

`modules/mango/quickshell.nix` is a NixOS module. It builds `Config.qml` with
`pkgs.replaceVars` and already reads `config.services.pipewire.package`.

- **Decision**: Add read-only options `system.audio.echoCancel.sourceName`
  (default `"echo-cancel-source"`) and `captureName` (default
  `"echo-cancel-capture"`) next to `system.audio.echoCancel.enable` in
  `common/options.nix`. `system.nix` uses them in the module args.
  `quickshell.nix` passes `echoCancel` (bool) and both names into `Config.qml`.
- **Rationale**: The names are defined once (constitution IV). The mango module
  depends only on declared options (constitution V).
- **Alternatives considered**: Hard-coding the names in QML (two copies).
  Detecting the module at runtime only (a machine without echo cancel would
  still need a rule to hide the switch, and FR-012 asks for it to be absent).

## R6. Volume and mute with the switch on

With the switch on, `Pipewire.defaultAudioSource` is the echo-cancel source.
Today's slider and mute act on it.

- **Decision**: The slider and mute act on the active physical mic. The row
  shows "Muted" if that mic is muted, or if the switch is on and the
  echo-cancel source is muted. Unmuting clears both.
- **Rationale**: FR-008, and the mute must never silently stop working after
  a switch change (story 4). A mute set by another tool on the echo-cancel
  source is still shown and can still be undone.
- **Alternatives considered**: Muting the echo-cancel source when on and the
  mic when off. The mute would then appear to clear when the switch flips.

## R7. Order of writes when the switch flips

- **Decision**: Turning on pins the capture stream to the active mic first,
  then sets the default source to the echo-cancel source. Turning off sets the
  default to the AEC input first, then deletes the pin.
- **Rationale**: At no moment does an app on the default source get a signal
  from a mic other than the picked one.

## R8. Test seam

- **Decision**: `modules/mango/quickshell/audioInput.mjs`, a pure ECMAScript
  module imported by QML as `import "audioInput.mjs" as Mic`. It is tested by
  `audioInput.test.mjs` with `node:assert`, run by a new
  `mango-audio-input-test` derivation in `system.extraDependencies`, the same
  way as `mango-display-layout-test`.
- **Rationale**: This is the seam the user agreed. It is cheap enough for the
  default gate (constitution III), and it is the prior art for QML logic in
  this repo.
