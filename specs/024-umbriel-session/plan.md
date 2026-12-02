# Implementation Plan: Umbriel Session with the Quickshell Rail

**Branch**: `024-umbriel-session` | **Date**: 2026-12-02 | **Spec**: [spec.md](spec.md)

**Input**: Feature specification from `specs/024-umbriel-session/spec.md`

## Summary

Umbriel (nixpkgs `umbriel` 0.1.0, `0-unstable-2026-11-18`) becomes a second
compositor of the existing Mango shell session on `laptop`, behind
`modules.mango.umbriel.enable`. Nothing new is fetched: the package, its
portal and the NixOS `programs.umbriel` options are in the locked nixpkgs.

The work has four parts ([research.md](research.md)):

- **Session**: `programs.umbriel`, a generated and build-validated
  `config.toml` (input, look, autostart, the Mango chords), and the session
  services tied to Umbriel's own `umbriel-session.target` as well as
  `mango-session.target`.
- **Rail**: one `Compositor` singleton and a pure, build-tested
  `compositor.mjs` replace the four places that call `mmsg` directly
  (workspaces island, layout glyph, picker window rows, popup screen). The
  backend is picked once at start from the running compositor.
- **Scripts**: the helpers that drive the compositor (lock blanking, log out,
  lid, reload) ask one `rail-compositor` helper which one is running.
- **Screen sharing**: Umbriel's portal with the rail's picker as its chooser,
  through a small JSON adapter.

Umbriel speaks the protocols the session already relies on (layer shell,
session lock, screencopy, data control, virtual keyboard, idle notify,
wlr-output-management), so the lock screen, clipboard tools, kanshi and the
displays card need no port. The spec was amended during planning on two
points (see "Spec amendments").

## Technical Context

**Language/Version**: Nix (flake, nixpkgs unstable as locked); QML (Qt 6,
Quickshell from nixpkgs); JavaScript modules for pure logic; bash through
`writeShellApplication`; TOML generated with `pkgs.formats.toml`.

**Primary Dependencies**: nixpkgs `umbriel`, `xdg-desktop-portal-umbriel`,
NixOS `programs.umbriel`; the existing `modules/mango` session (Quickshell,
swayidle, cliphist, kanshi, greetd greeter).

**Storage**: none. Generated files: `~/.config/umbriel/config.toml` and
`~/.config/xdg-desktop-portal-umbriel/config.toml` (store symlinks).

**Testing**: `umbriel config validate` on the generated config at build;
`node` tests for `compositor.mjs` and the chooser adapter's jq filters at
build; `qmllint` (existing `qmlCheck`); `nix flake check`;
`just qs-check`; the manual checks in [quickstart.md](quickstart.md).

**Target Platform**: `laptop` (x86_64-linux, amdgpu). Other machines must
evaluate unchanged.

**Project Type**: declarative workstation configuration (NixOS module +
Quickshell config).

**Performance Goals**: workspaces island and layout glyph follow a change
within 1 s (SC-007); Umbriel paces snapshots at 16 ms, so the budget is the
rail's redraw. Rail visible within 10 s of login (SC-001).

**Constraints**:

- Mango behaviour unchanged (FR-011, FR-013); with Umbriel off the build
  output of every machine is the same as today.
- One Quickshell config for both sessions (FR-004); no copy.
- Umbriel cannot start in the build sandbox (its renderer needs a DRM
  device), so nothing at build time talks to a live compositor. IPC shapes
  are taken from the packaged source and pinned by fixtures.
- Umbriel is 0.1.0 and its config and IPC may change: every key and action
  the config uses is checked by `config validate` at build (SC-006).

**Scale/Scope**: 1 new Nix file, 1 new QML singleton, 1 new `.mjs` with its
test, about 10 touched files, 1 line in `machines/machines.nix`. No flake
inputs, no nvfetcher entries.

No NEEDS CLARIFICATION remain: [research.md](research.md) resolves them.
Six facts can only be confirmed in a live session; they are listed in
research.md ("To confirm on the laptop") and are the first step of
[quickstart.md](quickstart.md).

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-checked after Phase 1 design.*

All gates pass.

- **I. Evaluation-time checks (pass)**: `modules.mango.umbriel.enable` is a
  typed option with an assertion naming the file and fix when Mango is off.
  The Umbriel config is validated at build (`config validate` exits 1 on an
  unknown key or action, verified). New scripts are
  `writeShellApplication`; every program is referenced by store path.
  `compositor.mjs` and the chooser filters have build-time tests.
- **II. Determinism (pass)**: no new sources; the package comes from the
  locked nixpkgs. The machine difference is one line of data in
  `machines/machines.nix`.
- **III. Fast gate (pass)**: nothing is added to `checks.*`. The new tests
  are `system.extraDependencies` of hosts that enable the module, like the
  existing `displayLayoutTest`.
- **IV. Single source of truth (pass)**: one rail config, one place that
  knows the compositor (`Compositor.qml` in QML, `rail-compositor` in
  shell), one palette, one keymap list feeding both configs where the chord
  is shared. New terms go in `GLOSSARY.md`.
- **V. Toggleable modules (pass)**: the option is off by default and all of
  its config sits under `mkIf (cfg.enable && cfg.umbriel.enable)`. It lives
  inside `modules/mango` because it shares that module's internals (rail
  build, scripts, session services); a separate `modules/umbriel` would
  have to reach into them, which Principle V forbids (research R2).
- **Docs parity (pass)**: `AGENTS.md` and `CLAUDE.md` need no change.

**Post-design re-check**: still passes. One point to watch, not a
violation: with Umbriel enabled, session services gain a second
`WantedBy`, which changes unit files on `laptop` only.

## Spec amendments

Made in [spec.md](spec.md) during planning:

- **Display setups** (Assumptions): they are no longer out of scope. Umbriel
  implements wlr-output-management, so kanshi applies the existing
  `modules.mango.displays.setups` unchanged. Only duplicating a display
  (specs/020) stays Mango-only.
- **Popup screen** (User Story 2, scenario 7): Umbriel has no pointer query.
  A popup opened by a key lands on Umbriel's focused screen.

## Project Structure

> **Moved after implementation** (ticket dot-emacs-slx): `modules/mango` was
> split into `modules/wm` (the shared session, options `modules.wm.*`),
> `modules/wm/mango`, `modules/wm/umbriel` (no longer needs Mango) and
> `modules/quickshell` (the rail, `qml/`). Shared scripts are `wm-*` and the
> Quickshell config is `rail`. The tree below is the layout as planned.

### Documentation (this feature)

```text
specs/024-umbriel-session/
├── spec.md
├── plan.md              # this file
├── research.md          # Phase 0: decisions R1-R16, facts to confirm
├── data-model.md        # Phase 1: session, compositor state, mappings
├── quickstart.md        # Phase 1: build-time and on-laptop validation
├── contracts/
│   ├── compositor.md    # the Compositor singleton and compositor.mjs
│   ├── keymap.md        # Mango chord to Umbriel action
│   └── share-chooser.md # portal chooser JSON to picker lines and back
├── checklists/requirements.md
└── tasks.md             # Phase 2 (/speckit-tasks), not created here
```

### Source Code (repository root)

```text
modules/mango/
├── default.nix           # option modules.mango.umbriel.enable
├── module.nix            # imports umbriel.nix
├── umbriel.nix           # new: programs.umbriel, config.toml and its
│                         # build check, portal routing, chooser config
├── common.nix            # sessionTargets (list); bindToSession over it
├── scripts.nix           # rail-compositor; lid, blank, log out and
│                         # reload per compositor; rail-share-pick
├── session.nix           # services on sessionTargets; blank via dpms
├── displays.nix          # kanshi on sessionTargets
├── quickshell.nix        # start wrapper sets RAIL_COMPOSITOR; umbriel
│                         # placeholder; compositor test
└── quickshell/
    ├── Compositor.qml        # new: backend choice, streams, actions
    ├── compositor.mjs        # new: parse snapshots, glyph and name maps
    ├── compositor.test.mjs   # new
    ├── Tags.qml              # reads Compositor; no mmsg of its own
    ├── Bar.qml               # glyph for stacking, fallback glyph, click
    ├── Rail.qml              # popup screen from Compositor
    ├── Picker.qml            # window rows from Compositor
    ├── PickerSources.qml     # workspace label instead of tags
    ├── DisplaysCard.qml      # no duplicate arrangement outside Mango
    ├── Config.qml            # umbriel placeholder
    └── README.md             # Compositor in the singleton list
machines/machines.nix         # laptop: modules.mango.umbriel.enable = true
GLOSSARY.md                   # Session (Umbriel), compositor backend
```

**Structure Decision**: Umbriel is a sub-option of the Mango module, in its
own file, as `displays.nix` and `portal.nix` are. Everything that decides
(how a snapshot becomes rail state, which glyph a layout gets) is in
`compositor.mjs`, because that is what the build can test.
`Compositor.qml` is the only QML file that runs `mmsg` or `umbriel`.
Names that say "mango" but serve both sessions (`qs -c mango`,
`mango-lock`, `mango-pick`, layer namespaces) keep their names; renaming
them is out of scope.

## Complexity Tracking

None.
