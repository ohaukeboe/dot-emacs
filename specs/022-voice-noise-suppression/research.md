# Research: Voice Noise Suppression

Builds on `docs/aec-gaming-research.md` (sections 7 and 8) and
`specs/021-echo-cancel-switch/research.md` (R3 to R8). Neither is repeated.

## R1. The suppressor stage

- **Decision**: A PipeWire `libpipewire-module-filter-chain` with one LADSPA
  node from nixpkgs `rnnoise-plugin` 1.10, configured in
  `common/system/system.nix` as `"61-noise-suppress"`.
  - Plugin: `${pkgs.rnnoise-plugin}/lib/ladspa/librnnoise_ladspa.so`. Checked
    2026-11-28: the built package has exactly that file.
  - Label: `noise_suppressor_mono`. `strings` on the `.so` shows both
    `noise_suppressor_mono` and `noise_suppressor_stereo`.
  - Controls, as named in the `.so`: `VAD Threshold (%)`,
    `VAD Grace Period (ms)` and `Retroactive VAD Grace (ms)`.
  - `audio.rate = 48000` and `audio.position = [ MONO ]` for the chain, so
    the BRIO's stereo capture is downmixed once and apps get one channel,
    which they play identically on both sides (spec edge case).
- **Rationale**: The user chose RNNoise (spec Clarifications). Filter-chain is
  how PipeWire hosts LADSPA without a running app such as EasyEffects
  (`docs/aec-gaming-research.md` section 7). The mono label halves the work and
  removes any left/right difference in suppression.
- **Alternatives considered**: `noise_suppressor_stereo` (twice the CPU for a
  voice that is mono anyway). EasyEffects as host (a GUI app that must keep
  running; the research rules it out as an AEC upgrade too).

## R2. The voice chain as pins

The two switches are independent (spec FR-004). Each stage is a pair: a capture
stream that reads its input and a virtual source that apps read. The chain is
built only from the default source and `target.object` pins, as spec 021 does.

| AEC | NS  | Default source          | NS capture pinned to | EC capture pinned to |
|-----|-----|-------------------------|----------------------|----------------------|
| off | off | mic M                   | nothing              | nothing              |
| on  | off | `echo-cancel-source`    | nothing              | M                    |
| off | on  | `noise-suppress-source` | M                    | M (R4)               |
| on  | on  | `noise-suppress-source` | `echo-cancel-source` | M                    |

- **Decision**: The switch positions are read from that state (FR-005):
  - NS on: the default is the NS source.
  - AEC on: the default is the EC source, or NS is on and the NS capture
    reads from the EC source.
  - The active mic is found by walking upstream from the default, reading each
    capture's linked node first and its pin second (021 R4).
- **Order of actions**, so apps never hear an unprocessed or wrong mic for a
  moment (extends 021 R7):

  | Click      | While   | Actions, in order                               |
  |------------|---------|-------------------------------------------------|
  | NS on      | AEC off | pin NS→M, pin EC→M, default = NS source         |
  | NS on      | AEC on  | pin NS→EC source, default = NS source           |
  | NS off     | AEC off | default = M, unpin NS, unpin EC                 |
  | NS off     | AEC on  | default = EC source, unpin NS                   |
  | AEC on     | NS on   | pin EC→M, pin NS→EC source                      |
  | AEC off    | NS on   | pin NS→M (EC stays pinned to M, R4)             |
  | AEC on/off | NS off  | as spec 021, unchanged                          |
  | pick N     | NS on   | pin the head stage (EC if AEC on, else NS) to N |

- **Rationale**: No new routing mechanism and no stored state. Spec 021's
  rules are the special case "NS off".
- **Alternatives considered**: One filter-chain holding both AEC and NS
  (PipeWire's echo-cancel is a separate module, not a LADSPA node, so it cannot
  join a filter graph). Routing apps by `target.object` instead of the default
  (breaks every app that follows the default).

## R3. Link groups and loops

021 R3 found that WirePlumber never links a capture stream to a source in its
own `node.link-group`, and falls back to the best other source.

- **Decision**: Rely on that for each pair, as 021 does. Filter-chain gives its
  capture and playback nodes a shared link group, like echo-cancel. The two
  modules get different groups, so the NS capture can read the EC source.
- **Risk**: With both captures unpinned and the NS source as the default (set
  by another tool), the NS capture could fall back to the EC source while the
  EC capture follows the default, the NS source: a loop with no mic in it.
- **Decision**: `audioInput.mjs` exports `repair(picture)`. It returns pins
  only for that loop state (both captures linked to each other's source): pin
  the EC capture to the system's preferred physical mic. `Rail.qml` applies it
  when the picture changes. This is the one place the shell writes a pin
  without a click, and it fires only in a state WirePlumber cannot leave.
- **Check (first implementation task)**: set the default to the NS source with
  both pins removed, and read `pw-link -l`. If WirePlumber never forms the
  loop, drop `repair` and record that here.

## R4. EC capture while AEC is off and NS is on

With AEC off and its capture unpinned, the EC capture follows the default. When
the default is the NS source, the EC capture would read the NS output: wasted
work, and one half of the loop in R3.

- **Decision**: While NS is on, keep the EC capture pinned to the active mic,
  even when AEC is off. Turning NS off with AEC off unpins both, which restores
  spec 021's "nothing pins AEC" state (021 FR-004).
- **Rationale**: It removes the loop's precondition in every state the panel
  creates. `repair` (R3) remains for states other tools create.

## R5. Idle cost while the switch is off

- **Decision**: `"node.passive" = true` in the NS capture props, as the
  upstream filter-chain examples do for sources. Nothing reads the NS source
  while NS is off, so the chain does not run.
- **Check**: with NS off, `pw-top` shows the NS nodes idle.

## R6. Gate and latency settings

- **Decision**: Typed per-machine options with these defaults:
  - `vadThreshold = 85` (`VAD Threshold (%)`), `types.ints.between 0 99`.
  - `vadGracePeriod = 200` (`VAD Grace Period (ms)`),
    `types.ints.between 0 1000`.
  - `Retroactive VAD Grace (ms)` fixed at `0` and not an option. Upstream
    describes it as a look-back that delays the output by that amount, which
    would break SC-002.
- **Rationale**: 85 and 200 are upstream's filter-chain example values
  (`docs/aec-gaming-research.md` section 7, from the noise-suppression-for-voice
  README). The grace period is what keeps quiet speech onsets and word ends
  from being cut (spec edge case).
- **Latency**: upstream states a fixed 30 ms for the plugin (same source).
  That leaves 10 ms of SC-002's 40 ms for the filter-chain's own buffering.
  Quickstart M7 measures it.

## R7. Typed echo-cancel settings

Research section 8 found that PipeWire 1.6.11 with webrtc-audio-processing 2.1
reads four `aec.args` keys and ignores the rest.

- **Decision**: Replace the free-form `aec.args` with a typed submodule
  `system.audio.echoCancel.webrtc` with no `freeformType`. Any other key is an
  evaluation error (FR-009).

  | Option             | Type | Default                       | Guard               |
  |--------------------|------|-------------------------------|---------------------|
  | `highPassFilter`   | bool | `true`                        | none                |
  | `noiseSuppression` | bool | `!noiseSuppress.enable`       | assert (FR-003)     |
  | `gainControl`      | bool | `false`                       | warning (FR-011)    |
  | `mobileMode`       | bool | `false`                       | assert (FR-010)     |

  - `mobileMode` is declared only so that setting it can fail with a message:
    "system.audio.echoCancel.webrtc.mobileMode replaces AEC3 with the mobile
    canceller; remove it (common/options.nix)".
  - `gainControl = true` adds a `warnings` entry naming the AGC1 plus AGC2
    double gain controller.
  - `noiseSuppression = true` together with `noiseSuppress.enable` fails an
    assertion: two suppressors (FR-003).
  - `extended_filter` disappears with the free-form attrset (FR-012).
- **Rationale**: Constitution Principle I. The message names the option and
  the fix; a missing option alone would only say "does not exist".
- **Alternatives considered**: `types.enum [ false ]` for `mobileMode` (an
  unreadable error message).

## R8. One decision module

- **Decision**: Extend `audioInput.mjs` and its test instead of adding a
  second module. The picture gains the NS pair; `view` gains the NS switch
  fields; `toggleNoise` and `repair` are new; `toggle`, `pick` and `appTarget`
  learn the chain.
- **Rationale**: Spec FR-013 and 021 FR-013: every Microphone-list decision in
  one place, checked by the existing `mango-audio-input-test`.
- **Alternatives considered**: `noiseSuppress.mjs` beside it. Both modules
  would need the chain walk, so the rules would be split.

## R9. Machine option and the shell

- **Decision**: `system.audio.noiseSuppress.enable` (default `true`, like
  `echoCancel.enable`), plus read-only `sourceName = "noise-suppress-source"`
  and `captureName = "noise-suppress-capture"`, all in `common/options.nix`.
  `quickshell.nix` passes them to `Config.qml` as 021 R5 does.
- **Both nodes** set `"node.virtual" = true`, so the existing filter drops the
  NS source from the device list and the NS capture from "Recording" apps
  (`Rail.qml` `appStreams`, 021 FR-001).
- **Independent of echo cancel**: NS works on a machine with
  `echoCancel.enable = false`. The module then sees no EC pair and the chain
  is NS only.

## R10. Wording

- Switch label "Suppress background noise", explanation "Removes keyboard, fan
  and game noise between words". A second switch row under "Cancel speaker
  echo", drawn the same way (021 plan, Structure Decision).
- Status line text: see `data-model.md`. The marker stays first, so a long mic
  name elides instead of the marker (021 FR-007).

## R11. DeepFilterNet as a second engine (follow-up)

- **Decision**: `system.audio.noiseSuppress.engine` (`"rnnoise"` default,
  `"deepfilternet"`) chooses the LADSPA plugin inside the one
  `61-noise-suppress` stage. DeepFilterNet uses `deep_filter_mono` from
  `pkgs.deepfilternet` and sets only `"Attenuation Limit (dB)"`
  (`attenuationLimit`, default 100 = no limit). Port names were read from the
  built plugin with `analyseplugin` (deepfilternet 0.5.6).
- **Rationale**: the node names stay the same, so `audioInput.mjs`, its test
  and the rail switch need no change. Switching engines needs a rebuild and a
  PipeWire restart.
- **Alternatives considered**: a live engine choice in the rail. That keeps
  both stages loaded all the time and adds a third stage to the chain logic,
  for a choice made rarely.
- **Open**: CPU load and added delay of DeepFilterNet are not measured yet
  (quickstart M7 applies the same way).
