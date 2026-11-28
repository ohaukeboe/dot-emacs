# Quickstart: Echo Cancel Switch

How to prove the feature works. The build gate covers the logic. The manual
checks cover PipeWire and the drawn panel.

## Prerequisites

- A Mango session on a machine with `system.audio.echoCancel.enable = true`.
- Two real mics, ideally one that can be unplugged (USB or Bluetooth).
- New files `git add`ed (the flake sees only tracked files).

## Build gate

```bash
nix fmt                      # then revert unrelated churn
nix flake check
nix build '.#nixosConfigurations.<hostname>.config.system.build.toplevel'
just qs-check
```

Expected: the system build runs `mango-audio-input-test` and
`mango-qml-check`. A broken rule from
[contracts/audio-input.md](contracts/audio-input.md) fails the build and names
`audioInput.mjs`.

## Manual checks

Run the working tree as a second instance with the `verify-quickshell` skill,
and read routing with:

```bash
wpctl status | sed -n '/Sources/,/Filters/p'
pw-link -l | grep -A2 echo-cancel-capture
pw-metadata -n default | grep target.object
```

- **M1** Open quick controls, open Microphone. Expect: Only real mics listed; switch under slider; screenshot it.
- **M2** Switch on. Expect: Default is `echo-cancel-source`; capture linked from the picked mic; row "Echo cancelled · …".
- **M3** Pick the other mic with the switch on. Expect: Capture re-linked to it; default unchanged; active row moves.
- **M4** Unplug the pinned mic with the switch on. Expect: Capture links to the remaining mic (R3); row names it; never `echo-cancel-source`.
- **M5** Plug it back in. Expect: Capture links to it again; row names it.
- **M6** Mute, switch off, switch on. Expect: Row says "Muted" throughout; apps on default record silence.
- **M7** `wpctl set-default <real mic id>` from a shell. Expect: Panel shows switch off with that mic active.
- **M8** Start a call in Firefox on Default with the switch on. Expect: Recording row says echo cancelled; picker "Default" detail names the mic.
- **M9** Build a machine with echo cancel off. Expect: No switch; list as before (screenshot compare).
