# Research: Umbriel Session with the Quickshell Rail

Sources: nixpkgs at the locked revision (`pkgs.umbriel`
`0-unstable-2026-11-18`, reports `umbriel 0.1.0`;
`nixos/modules/programs/wayland/umbriel.nix`), the package's own source and
`docs/user/` as fetched by its `src`, the built package (units, launcher,
`umbriel config schema`, `umbriel config validate`), the source of
`xdg-desktop-portal-umbriel`, <https://docs.noctalia.dev/umbriel/>, and
`modules/mango` in this repository.

Umbriel does not start in the build sandbox (`failed to create
fx_renderer`: no DRM device), so IPC shapes below are read from
`src/server/ipc_commands.cpp`, not observed. What still needs a live
session is listed at the end.

## R1. Where Umbriel comes from

- **Decision**: nixpkgs `programs.umbriel.enable` with its default
  `package` and `portalPackage`.
- **Rationale**: both packages and the module are in the locked nixpkgs and
  cached on cache.nixos.org. The module registers the session
  (`umbriel.desktop`, `Exec=start-umbriel`), installs the user units and
  adds the portal. Matches specs/010 FR-009 (prefer nixpkgs).
- **Alternatives considered**: the upstream flake
  (`github:noctalia-dev/umbriel`) with its Cachix cache: newer, but a new
  input, a third-party substituter, and its own nixpkgs pin. Rejected for a
  trial; revisit only if the nixpkgs snapshot proves too old.

## R2. Where the option lives

- **Decision**: `modules.mango.umbriel.enable`, implemented in
  `modules/mango/umbriel.nix`, with an assertion when it is on while
  `modules.mango.enable` is off.
- **Rationale**: Umbriel reuses the rail build, the helper scripts, the
  palette and the session services, all internals of `modules/mango`
  (`common.nix`). Constitution V forbids another module from reading those.
  The Mango module is in effect "the shell session"; Umbriel is a second
  compositor under it.
- **Alternatives considered**: `modules/umbriel` plus read-only options on
  the Mango module to export the internals: a wider interface for one
  consumer. Renaming `modules/mango` to a neutral name: churn across ten
  specs and the glossary, out of scope for a trial.

## R3. Session target and services

- **Finding**: the package ships `umbriel.service` (`Type=notify`),
  `umbriel-session.target` and `umbriel-shutdown.target`.
  `umbriel-session.target` `BindsTo=graphical-session.target` and wants
  `xdg-desktop-autostart.target`. `start-umbriel` imports the login
  environment into the user manager and starts the service; Umbriel then
  publishes `WAYLAND_DISPLAY`, `XDG_CURRENT_DESKTOP=umbriel`,
  `UMBRIEL_SOCKET` and the cursor variables to systemd and D-Bus.
- **Decision**: `common.nix` exports `sessionTargets`, a list:
  `mango-session.target`, plus `umbriel-session.target` when Umbriel is
  on. `bindToSession` and every `systemdTargets`/`WantedBy` use the
  list. Only one compositor runs per login, so each target starts the same
  set.
- **Rationale**: the services stay off under COSMIC (the reason they are not
  on `graphical-session.target` today) and stop with the session
  (FR-008). With Umbriel off the list has one entry and the units are
  byte-identical to today's (FR-011).
- **Consequence**: unlike Mango, Umbriel starts
  `graphical-session.target` and XDG autostart. No Home Manager service on
  `laptop` is wanted by `graphical-session.target` today (evaluated: empty
  list). `modules/gaming`'s `autostart/steam.desktop` now works by
  itself, so Umbriel's config does not start Steam.
- **Alternatives considered**: a third, shared target that both session
  targets want: one more unit and a rename of every `mango-session.target`
  reference for no behavioural gain.

## R4. How the shell knows which compositor runs

- **Decision**: one helper, `rail-compositor`
  (`writeShellApplication`), prints `umbriel` when
  `systemctl --user is-active umbriel.service` succeeds and `mango`
  otherwise. The Quickshell unit starts through a wrapper that exports
  `RAIL_COMPOSITOR` from it; `Compositor.qml` reads that once. Scripts
  call the helper directly. With Umbriel off, the helper is the constant
  `mango` and the wrapper is not used.
- **Rationale**: the answer comes from the unit that is actually running.
  Environment variables are not reliable for this: `XDG_CURRENT_DESKTOP`
  and `UMBRIEL_SOCKET` stay in the user manager after an Umbriel session
  unless the manager exits, so a quick Mango login could inherit them (spec
  edge case: one session's environment in the other).
- **Alternatives considered**: reading `XDG_CURRENT_DESKTOP` (stale, as
  above); two Quickshell configs or units (FR-004 wants one config; two
  units double the restart triggers); probing for the socket file in QML
  (async, and a stale socket file lies the same way).

## R5. Workspaces island

- **Finding**: `umbriel subscribe workspaces,outputs` prints one JSON line
  per event, `{"event": "workspaces", "data": [...]}`: a full snapshot at
  start and on each change, at most one per 16 ms, identical ones dropped.
  A workspace entry has `id`, `name`, `named`, `index` (1-based),
  `output`, `active`, `previous`, `focused`, `occupied`,
  `window_count`, `focused_window`, `urgent`, `layout`,
  `layout_override`. Workspaces are per output and dynamic by default: an
  empty one is kept at the end.
- **Decision**: `Compositor.qml` runs that one subscription and restarts it
  after 1 s when it ends, as `Tags.qml` does with `mmsg watch` today.
  `compositor.mjs` turns a snapshot into the shape the island already
  draws: per output, `{index, name, active, urgent, clients, layout}`
  sorted by index. Shown: occupied workspaces and the active one, which is
  the island's rule for Mango tags and hides Umbriel's trailing empty
  workspace. A click runs `umbriel msg workspace-switch INDEX --output
  NAME`. A named workspace shows its name, others their index.
- **Rationale**: same stream pattern, same model, so `Bar.qml` draws both
  without a branch. Full snapshots make appearing and disappearing
  workspaces a non-issue.
- **Alternatives considered**: Quickshell's ext-workspace support (Umbriel
  creates `ext_workspace_manager_v1`): no layout name and no urgency, and
  it would leave Mango on a different path. The raw socket from QML: more
  code than a `Process` for no gain.
- **Not carried over**: right-click "add tag to view" (`toggleview`).
  Umbriel shows one workspace per output; the click does nothing there.

## R6. Layout glyph and layout cycle

- **Finding**: layouts are `scrolling`, `dwindle`, `master`,
  `stacking`, reported per workspace in `layout`.
  `workspace-set-layout toggle A B C` cycles the listed modes on the
  active workspace.
- **Decision**: `compositor.mjs` maps Umbriel names to the rail's glyph
  symbols: `scrolling` to `S`, `dwindle` to `DW`, `master` to `T`,
  and a new `ST` glyph (overlapping windows) for `stacking`. An unknown
  name gets a new neutral fallback glyph (one outlined window) in both
  sessions, instead of hiding the glyph. The cycle (Super+N and a click) is
  `workspace-set-layout toggle master scrolling dwindle`, and `layout.mode`
  is `master`, so a workspace starts in tile as a Mango tag does; `stacking` is
  reachable only by its own action, as Mango's floating is.
- **Rationale**: three of four layouts already have a glyph that means the
  same thing. The fallback is the spec's edge case.
- **Open detail**: the action targets the focused output's active
  workspace. For a click on another screen's glyph the adapter first runs
  `workspace-switch ACTIVE_INDEX --output NAME`; whether that moves focus
  there is to confirm (C2). If not, the glyph on an unfocused screen only
  shows.
- **Not carried over**: `mango-layout watch` (portrait variants). Umbriel
  has no vertical variants; nothing to swap.

## R7. Which screen a popup opens on

- **Finding**: Umbriel's IPC has no pointer query. `outputs` entries carry
  `focused`.
- **Decision**: in Umbriel, `Rail.toggle` without a screen name uses the
  focused output from the `outputs` snapshot the adapter already holds. No
  process is started, so the popup opens at once.
- **Rationale**: a key press goes to the focused output, which is where the
  user looks. Spec scenario 7 is amended to say so.
- **Alternatives considered**: `focused-window` falls back to the pointer
  output but errors with no window; a layer-surface trick to read the
  pointer: fragile.

## R8. Screen sharing

- **Finding**: `xdg-desktop-portal-umbriel` implements ScreenCast and
  Screenshot (also GlobalShortcuts, InputCapture) and declares
  `UseIn=umbriel`. It reads
  `$XDG_CONFIG_HOME/xdg-desktop-portal-umbriel/config.toml`;
  `[screencast] chooser_cmd` replaces its own picker. The chooser gets one
  JSON object on stdin (`multiple`, `types`, `outputs`, `windows`) and
  answers one JSON line (`selections`). A window's `identifier` is its
  ext-foreign-toplevel identifier, the same value as `id` in
  `umbriel windows --json`.
- **Decision**: a portal routing entry for the `umbriel` desktop mirroring
  Mango's (gtk by default, `umbriel` for ScreenCast and Screenshot,
  gnome-keyring for Secret), and `chooser_cmd` set to a new
  `rail-share-pick`: jq turns the request into the `Monitor:` and
  `Window:` lines `mango-pick --layout sources` already takes, and the
  pick back into a `selections` line
  ([contracts/share-chooser.md](contracts/share-chooser.md)). Picker window
  rows get app and workspace from `umbriel windows --json` joined on
  `id`.
- **Rationale**: keeps the rail's picker (spec scenario 6) and uses the
  portal upstream tests against Umbriel.
- **Alternatives considered**: xdg-desktop-portal-wlr with the existing
  chooser (Umbriel has the capture protocols): possible, but an untested
  pairing with a young compositor. Umbriel's own share picker: works out of
  the box, but is not the rail's picker and brings Noctalia's toolkit look.

## R9. Lock, idle and blanking

- **Finding**: Umbriel creates `ext-session-lock` and `ext-idle-notify`
  globals, so `Lock.qml`, `mango-lock` and swayidle work as they are. It
  has no `wlr-output-power-management`, which `wlopm` needs; it has
  `dpms-off` and `dpms-on` actions.
- **Decision**: `mango-blank-when-locked` and swayidle's resume command
  ask `rail-compositor`: `umbriel msg dpms-off` / `dpms-on` in Umbriel,
  `wlopm` in Mango. Media, volume and brightness binds are
  `allow_when_locked`, as Mango's `bindl` are.

## R10. Clipboard and paste

- **Finding**: `ext-data-control`, `wlr-data-control` and
  `virtual-keyboard` globals exist.
- **Decision**: cliphist, wl-clip-persist and `mango-clip-pick` (wtype)
  run unchanged on `sessionTargets`.

## R11. Displays, lid, reload

- **Finding**: Umbriel implements wlr-output-management; its docs name
  kanshi, wlr-randr and wdisplays as working. `[events] lid_close` and
  `lid_open` run a command. The config file reloads when saved;
  `config-reload` forces it.
- **Decision**: kanshi runs in Umbriel too, so the existing display setups
  apply there, and the displays card (wlr-randr) works. `mango-lid-sync`
  uses `umbriel msg output-disable` / `output-enable` in Umbriel and is
  called from `[events]`. Duplicating a display (specs/020) depends on
  `mango-copy-guard` and Mango's focus rules: the card does not offer it
  in Umbriel. Home Manager's `onChange` for the config runs
  `umbriel msg config-reload` when `umbriel.service` is active, since a
  store symlink swap may not trip the file watcher. Super+R is
  `config-reload`.
- **Spec impact**: the assumption "display setups are not translated" is
  replaced (see plan, "Spec amendments").

## R12. The config file and its check

- **Finding**: `umbriel config validate -c FILE` runs without a
  compositor. It exits 1 and prints `unknown key ...` or `ignoring keybind
  ... (unknown action ...)` for a bad file, 0 for a good one (both
  verified with the packaged binary). `umbriel config schema --json` lists
  every key with type and allowed values.
- **Decision**: the config is a Nix attribute set rendered with
  `pkgs.formats.toml`, passed through a `runCommand` that runs
  `config validate` and fails the build with a message naming
  `modules/mango/umbriel.nix`, the same pattern as `mango -p` today. It is
  installed as `xdg.configFile."umbriel/config.toml"`.
- **Rationale**: SC-006, and it turns an upstream rename after a nixpkgs
  update into a build failure.
- **Alternatives considered**: upstream's Home Manager module
  (`programs.umbriel.settings`): only in the upstream flake, not in Home
  Manager.

## R13. Keys

- **Decision**: the chords of `compositor.nix` are kept wherever Umbriel
  has an action for them; the table is
  [contracts/keymap.md](contracts/keymap.md). Shell and session chords run
  the same store paths as in Mango. Tag-only chords (add a tag to the view,
  add a tag to a window, move a window keeping its tag number) and
  "swap with master" have no Umbriel action and are left unbound.
  `general.show_cheatsheet` stays at its default.
- **Open detail**: Umbriel has built-in `Mod+Q` and `Mod+O` binds; the
  config binds both chords itself, and a config bind is expected to win
  (C3).

## R14. The greeter's default

- **Finding**: the greeter puts
  `services.displayManager.defaultSession` first; on `laptop` it is null,
  so the order is the file order of the session directory, where `mango`
  sorts before `umbriel`.
- **Decision**: do not rely on the alphabet: when the greeter is on, the
  Mango module sets `services.displayManager.defaultSession` to `mango`
  with `mkDefault` (FR-002).

## R15. Look

- **Decision**: from the shared palette: `colors.border.focused` is `fg`,
  `unfocused` is `app` (a border shows only on the focused window, as in
  Mango); `appearance.border_width = 2`, `corner_radius = 18`,
  `layout.gap = 12`; tab bar colours and height as Mango's deck tabs;
  cursor Adwaita 24; `GTK_THEME` and `QT_QPA_PLATFORMTHEME` in
  `[environment]`; the frame colour through the same `swaybg` call.
  Blur, shadows and animations stay at Umbriel's defaults: they are part of
  what is being tried.

## R16. Autostart

- **Decision**: `general.autostart` starts swaybg, the browser and Emacs;
  two `[[window_rule]]` entries with `default_workspace` put them on
  workspaces 1 and 2. Lid sync runs once at start as in Mango.

## To confirm on the laptop

These cannot be checked without a GPU session. Each has a fallback, and
quickstart step 1 covers them.

| Id  | Fact to confirm                               | If it does not hold              |
|-----|-----------------------------------------------|----------------------------------|
| C1  | Rail, popups and lock screen map on Umbriel   | Fix per surface                  |
| C2  | `workspace-switch N --output X` focuses X     | Glyph click: focused screen only |
| C3  | A config bind beats built-in `Mod+Q`, `Mod+O` | Other chords for those two       |
| C4  | kanshi applies a setup; lid events fire       | Umbriel `[output]` sections      |
| C5  | Nothing unwanted starts with the session      | Mask it for Umbriel              |
| C6  | Snapshot field names match the fixtures       | Fix `compositor.mjs`, fixtures   |
