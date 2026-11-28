# Data Model: Echo Cancel Switch

Nothing is stored. `<mic>` in the tables means the mic's description. Every entity below is read from live PipeWire state each
time it changes (FR-006). The input and output shapes are the contract of
`audioInput.mjs` (see [contracts/audio-input.md](contracts/audio-input.md)).

## Picture (input)

The audio state the panel needs, gathered by `Rail.qml`.

| Field           | Type              | Source                                   |
|-----------------|-------------------|------------------------------------------|
| `enabled`       | bool              | `Config.echoCancel` (R5)                 |
| `ecSource`      | string            | `Config.echoCancelSource`, the node name |
| `sources`       | `Source[]`        | Every `Audio/Source` node                |
| `hidden`        | string[]          | `Rail.hiddenAudio`                       |
| `defaultSource` | string or null    | `Pipewire.defaultAudioSource.name`       |
| `capture`       | `Capture` or null | The AEC capture stream, if any           |

**Source**: `{ name, description, virtual }`. `virtual` is
`node.virtual === "true"`. `description` falls back to nickname, then name, as
`AudioList.nameOf` does today.

**Capture**: `{ id, pin, from }`. `id` is the stream's id for `pw-metadata`.
`pin` is its `target.object` value, or null. `from` is the node name of the
source it is linked to, or null (R4).

## Derived entities

- **Physical mic**: a `Source` with `virtual` false.
- **Available**: `enabled` and the `ecSource` node is present and `capture` is
  not null.
- **On**: `available` and `defaultSource === ecSource`.
- **AEC input**: `capture.from` when it names a physical mic, else `capture.pin`
  when it names a present physical mic, else null.
- **Active mic**: the AEC input when on, else `defaultSource` when it is a
  physical mic, else null.

## View (output)

| Field        | Meaning                                                    |
|--------------|------------------------------------------------------------|
| `showSwitch` | `enabled` (FR-002, FR-012)                                 |
| `available`  | As derived; the switch is disabled when false              |
| `on`         | Switch position                                            |
| `active`     | Name of the active mic, or null                            |
| `shown`      | Physical mics not hidden, plus the active mic always       |
| `hiddenMics` | Hidden physical mics other than the active one             |
| `detail`     | Microphone row status, before mute (FR-007)                |
| `appDefault` | Detail for the "Default" entry in an app's picker (FR-010) |

`detail` values:

| State                     | `detail`                          |
|---------------------------|-----------------------------------|
| On, active mic known      | `Echo cancelled · <mic>`          |
| Off, active mic known     | `<mic>`                           |
| Enabled but not available | `Echo cancel unavailable · <mic>` |
| No physical mic           | `No microphone`                   |

The QML replaces `detail` with `Muted` when muted (R6), as today.

## Actions (output of a click)

An action list, applied in order (R7):

| Action                      | Effect                                        |
|-----------------------------|-----------------------------------------------|
| `{ setDefault: name }`      | `Pipewire.preferredDefaultAudioSource` = node |
| `{ pin: id, target: name }` | `pw-metadata <id> target.object <name>`       |
| `{ unpin: id }`             | `pw-metadata -d <id> target.object`           |

## State transitions

```text
            toggle (pin active, setDefault ecSource)
   Off  ───────────────────────────────────────────▶  On
   (default = mic M)                                  (default = ecSource,
        ◀───────────────────────────────────────────   capture pinned to M)
            toggle (setDefault AEC input, unpin)

   On  + pick N  → pin capture to N            (stays On)
   Off + pick N  → setDefault N                (stays Off)
   any + another tool sets default             → state re-derived; no action
   On  + pinned mic gone                       → WirePlumber falls back (R3);
                                                 active = capture.from; no action
```
