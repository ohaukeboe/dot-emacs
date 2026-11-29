# Data Model: Voice Noise Suppression

Extends `specs/021-echo-cancel-switch/data-model.md`. Nothing is stored; every
entity is read from live PipeWire state (FR-005). Fields not listed here are
unchanged from 021.

## Picture (input), new fields

| Field       | Type              | Source                                   |
|-------------|-------------------|------------------------------------------|
| `nsEnabled` | bool              | `Config.noiseSuppress`                   |
| `nsSource`  | string            | `Config.noiseSuppressSource`, node name  |
| `nsCapture` | `Capture` or null | The NS capture stream, if any            |

`Capture` is 021's `{ id, pin, from }`. `enabled`, `ecSource` and `capture`
keep their 021 meaning: the EC pair.

## Derived entities

- **EC available**: as 021 `available`.
- **NS available**: `nsEnabled`, the `nsSource` node is present and
  `nsCapture` is not null.
- **NS on**: NS available and `defaultSource === nsSource`.
- **NS upstream**: `nsCapture.from`, else `nsCapture.pin` when that node is
  present.
- **EC on**: EC available and either `defaultSource === ecSource`, or NS on
  and NS upstream is `ecSource`.
- **Head stage**: the stage that reads the physical mic: EC when EC on, else
  NS when NS on, else none.
- **Active mic**: the head stage's input (its capture `from`, else its `pin`)
  when it is a present physical mic; with no head stage, `defaultSource` when
  physical; else null.
- **Loop**: `nsCapture.from === ecSource` and `capture.from === nsSource`
  (research R3).

## Voice chain

The ordered stages from the active mic to an app on the default:
`mic → [EC] → [NS] → app`. EC always precedes NS (FR-002). Valid states are
the four rows of research R2.

## View (output), new fields

| Field          | Meaning                                                 |
|----------------|---------------------------------------------------------|
| `nsShowSwitch` | `nsEnabled`                                             |
| `nsAvailable`  | As derived; the NS switch is disabled when false        |
| `nsOn`         | NS switch position                                      |

`showSwitch`, `available`, `on` keep their meaning for the EC switch, with
`on` now meaning EC on as derived above.

`detail` values (replaces the 021 table):

| State                     | `detail`                                |
|---------------------------|-----------------------------------------|
| EC on, NS on              | `Echo and noise removed · <mic>`        |
| EC on, NS off             | `Echo cancelled · <mic>`                |
| EC off, NS on             | `Noise suppressed · <mic>`              |
| Both off                  | `<mic>`                                 |
| EC enabled, not available | `Echo cancel unavailable · <mic>`       |
| NS enabled, not available | `Noise suppression unavailable · <mic>` |
| No physical mic           | `No microphone`                         |

When both stages are unavailable, the EC text wins. The QML still replaces
`detail` with `Muted` when muted.

`appDefault`: `<mic>`, then `, echo cancelled` when EC on, then
`, noise suppressed` when NS on.

## Actions

Unchanged shapes (021): `{ setDefault }`, `{ pin, target }`, `{ unpin }`. The
lists each click returns are research R2's order table.

## State transitions

```text
                 NS on                          NS on
  (off,off) ─────────────▶ (off,on)   (on,off) ─────────▶ (on,on)
            ◀─────────────            ◀─────────
                 NS off                         NS off
  (off,off) ◀── AEC ──▶ (on,off)      (off,on) ◀── AEC ──▶ (on,on)

  any + pick N           → pin head stage to N, or setDefault N with no stage
  any + another tool     → state re-derived; no action
  Loop detected          → repair: pin EC capture to the preferred mic (R3)
```
