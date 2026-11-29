# Quickstart: Voice Noise Suppression

Validation guide. Build-time checks first, then hand checks on the `desktop`
host after `sudo nixos-rebuild switch --flake .#desktop` and a PipeWire restart
(`systemctl --user restart pipewire wireplumber`;
`docs/aec-research.md` covers the deploy gotcha).

## Build gate

- **B1**: `nix flake check` passes.
- **B2**: `nix build '.#nixosConfigurations.desktop.config.system.build.toplevel'`
  passes.
- **B3**: B2 runs `mango-audio-input-test`; contract items 1 to 28 pass.
- **B4**: `just qs-check` reports no QML errors.

Evaluation guards (FR-009 to FR-011, SC-005), each on a scratch edit that is
reverted afterwards:

| Step | Edit                                              | Expect                      |
|------|---------------------------------------------------|-----------------------------|
| G1   | `webrtc.mobileMode = true`                        | assertion names fix         |
| G2   | `webrtc.gainControl = true`                       | build warns, double AGC     |
| G3   | `webrtc.noiseSuppression = true` with NS enabled  | assertion: two suppressors  |
| G4   | any other key under `webrtc`                      | "option does not exist"     |
| G5   | `noiseSuppress.enable = false`                    | builds; no NS nodes, no row |

## Hand checks

Routing is read with `pw-link -l` and `wpctl status`; screenshots with the
`verify-quickshell` skill.

- **M1**: Both switches off, turn NS on. The default is the NS source, and the
  NS capture reads the mic.
- **M2**: Turn AEC on with NS on. The chain is mic → EC → NS → default, and
  the row reads "Echo and noise removed · <mic>".
- **M3**: Turn NS off with AEC on. The default is the EC source, and the NS
  capture is unpinned.
- **M4**: In all four states, mute, then flip the other switch. The mic stays
  muted, with the same mic and level.
- **M5**: Record speech while typing, NS on and off, 5 trials. The NS
  recording is picked as cleaner in at least 4 of 5 (SC-001).
- **M6**: Game audio on speakers, user silent, NS on and off. Less game sound
  reaches the recording with NS on.
- **M7**: Clap into the mic and compare against a loopback, NS on and off. The
  added delay is at most 40 ms (SC-002).
- **M8**: With NS off, `pw-top` shows the NS nodes idle (research R5).
- **M9**: Default set to the NS source with both pins removed (R3 check).
  Either no loop forms, or `repair` pins EC to a mic.
- **M10**: Speak quietly in short words with NS on. No onsets or word ends are
  clipped.
- **M11**: Unplug the picked mic with NS on. The chain falls back to another
  mic, and the row names it.
