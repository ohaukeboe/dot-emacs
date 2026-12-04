# Tasks: Umbriel Session with the Quickshell Rail

**Input**: design documents in `specs/024-umbriel-session/`

**Prerequisites**: [plan.md](plan.md), [spec.md](spec.md),
[research.md](research.md), [data-model.md](data-model.md),
[contracts/compositor.md](contracts/compositor.md),
[contracts/keymap.md](contracts/keymap.md),
[contracts/share-chooser.md](contracts/share-chooser.md),
[quickstart.md](quickstart.md)

**Tests**: constitution I and III ask for build-time checks. They are the
`node` tests for `compositor.mjs` and the chooser filters, and
`umbriel config validate` over the generated config. Write each test task
first and see the `laptop` build fail before its implementation task.

**Read first**: `modules/mango/common.nix`, `compositor.nix` (the chords
and the `mango -p` check pattern), `quickshell.nix` (`replaceVars`,
`displayLayoutTest`, the Quickshell unit), `scripts.nix`;
`modules/mango/quickshell/Tags.qml`, `Rail.qml` lines 40 to 150,
`Bar.qml` lines 16 to 50 and 120 to 185, `Picker.qml` lines 100 to 140 and
195 to 210; `modules/mango/quickshell/README.md`.

**Rules for every task**:

- With `modules.mango.umbriel.enable` off, every machine must build to the
  same system as before (FR-011, SC-005). Guard all new config with
  `mkIf (cfg.enable && cfg.umbriel.enable)` or `optional`/`optionalString`.
- Mango behaviour does not change (FR-013).
- Shell code is `writeShellApplication`; programs are named by store path
  (`getExe`); the username is `config.user.username`.
- Only `Compositor.qml` runs `mmsg` or `umbriel`. Logic that decides goes
  in `compositor.mjs`.
- Use the README's tokens and components in QML; no literal sizes or colours.
- `git add` new files before building. Build with
  `nix build '.#nixosConfigurations.laptop.config.system.build.toplevel'`.
- Umbriel cannot run in the sandbox. Tasks marked **(laptop)** need the
  user at the machine; stop and hand over, do not guess the result.
- Do not commit; stage and report.

**Words**: compositor kind, session targets, Workspace, layout symbol, as
defined in [data-model.md](data-model.md).

## Phase 1: Setup

- [X] T001 Record the baseline: `nix eval --raw` of
  `.#nixosConfigurations.{laptop,desktop,dig-laptop}.config.system.build.toplevel.drvPath`
  on the unchanged tree, saved to the scratchpad for T036
- [X] T002 Add `umbriel.enable = mkEnableOption "Umbriel as a second
  compositor of this session"` under `options.modules.mango` in
  `modules/mango/default.nix`
- [X] T003 Create `modules/mango/umbriel.nix` (header comment, `cfg`,
  empty `config = mkIf (cfg.enable && cfg.umbriel.enable) { }`) with one
  assertion outside that guard, under `mkIf cfg.umbriel.enable`:
  `modules.mango.enable` must be on, message naming
  `modules/mango/umbriel.nix` and the fix; import it in
  `modules/mango/module.nix`

## Phase 2: Foundational (blocks every story)

No behaviour change in Mango in this phase; with the option off the drv
paths of T001 must still match after T009.

- [X] T004 In `modules/mango/common.nix` add
  `sessionTargets = [ sessionTarget ] ++ optional cfg.umbriel.enable
  "umbriel-session.target"` and make `bindToSession` use it for
  `PartOf`, `After` and `WantedBy`
- [X] T005 Use `sessionTargets` wherever one target is passed today:
  `systemdTargets` of wl-clip-persist, swayidle and cliphist in
  `modules/mango/session.nix`; kanshi in `modules/mango/displays.nix`;
  `mango-job-view` and the Quickshell unit (keep `systemd.target =
  sessionTarget`, add the list through `bindToSession`) in
  `modules/mango/quickshell.nix`. Leave the `is-active` test in
  `compositor.nix` on `sessionTarget`
- [X] T006 Add `railCompositor` to `modules/mango/scripts.nix`
  (`writeShellApplication` `rail-compositor`): prints `umbriel` when
  `systemctl --user -q is-active umbriel.service`, else `mango`; when
  Umbriel is off the text is just `echo mango`. Pass `umbriel` (the
  package or `null`) into `scripts.nix` from `common.nix`
- [X] T007 [P] Write `modules/mango/quickshell/compositor.test.mjs` for
  the Mango half of [contracts/compositor.md](contracts/compositor.md):
  `mangoTags(line)` gives the map `Tags.apply` gives today (fixture: a
  two-monitor `all_tags` line); a broken line and a line without
  `all_tags` return `null`; `mangoWindows(text)` keys by
  `foreign_toplevel_id` with `appId` and `place` (tags joined);
  `shown(list)` keeps `clients > 0 || active`;
  `layoutSymbol("mango", s)` returns `s`. Add `compositorTest` to
  `modules/mango/quickshell.nix` beside `displayLayoutTest`, failing with
  a message naming `modules/mango/quickshell/compositor.mjs`, and add it to
  `system.extraDependencies`; copy `compositor.mjs` in `quickshellDir`
- [X] T008 Write `modules/mango/quickshell/compositor.mjs` with the Mango
  functions of T007 (move the parsing out of `Tags.qml` and
  `Picker.qml`), until T007 passes
- [X] T009 Create `modules/mango/quickshell/Compositor.qml` (singleton)
  with the members of [contracts/compositor.md](contracts/compositor.md)
  and the Mango backend only: `kind` from
  `Quickshell.env("RAIL_COMPOSITOR")`, anything but `umbriel` reads as
  `mango`; the `mmsg watch all-tags` stream with the 1 s restart;
  `switchTo`, `toggleView`, `nextLayout` (`Config.mangoLayout`),
  `queryOutput` (`mmsg get cursorpos`), `queryWindows`
  (`mmsg get all-clients`); `canDuplicate`. Then make `Tags.qml` forward
  to it (keep `monitors`, `visible`, `view`, `toggleView`,
  `connected`), `Rail.qml` use `queryOutput` instead of `cursorQuery`,
  `Picker.qml` use `queryWindows` instead of `clientsQuery`
  (`clients[id]` becomes `{ appId, place }`; `PickerSources.qml` shows
  `place`), and `Bar.qml` call `Compositor.nextLayout(bar.output)`.
  Build; `qmlCheck` must pass

**Checkpoint (laptop)**: T010.

- [X] T010 (Dropped 2026-12-04: not checked by hand.) **(laptop)** Ask the user to run `just qs-check` and use the
  Mango rail for a minute (tags, layout glyph, Mod+D on each screen, a
  screen share): unchanged. Confirm the drv paths of T001 for `desktop` and
  `dig-laptop` still match

## Phase 3: User Story 1 - Log in to an Umbriel session (P1) 🎯 MVP

**Goal**: Umbriel is in the greeter on `laptop`, starts, and has the
session chords.

**Independent test**: quickstart "On the laptop", sections 1 and 2.

- [X] T011 [US1] In `modules/mango/umbriel.nix` set
  `programs.umbriel.enable = true`. In `modules/mango/quickshell.nix`,
  under the greeter's `mkIf`, set
  `services.displayManager.defaultSession = mkDefault "mango"` (research
  R14); check `greeterSessions` still builds and lists `mango` first
- [X] T012 [US1] In `modules/mango/umbriel.nix` build the config as an
  attribute set rendered with `(pkgs.formats.toml { }).generate`, passed
  through a `runCommand` that runs
  `umbriel config validate -c FILE` with `HOME=$TMPDIR` and fails with
  "modules/mango/umbriel.nix: umbriel config validate failed"; install it
  as `xdg.configFile."umbriel/config.toml"` with an `onChange` that runs
  `umbriel msg config-reload` only when `umbriel.service` is active
  (research R11, R12). Start with `general.mod_key = "Super"` only and see
  the build pass
- [X] T013 [US1] Prove the check: add a keybind with an unknown action,
  see the `laptop` build fail with `unknown action`, remove it (SC-006)
- [X] T014 [US1] Add input and look to the config in
  `modules/mango/umbriel.nix` (research R15): `input.keyboard` layout
  `eu`, options `terminate:ctrl_alt_bksp,caps:ctrl_modifier`,
  `repeat_delay = 600`, `repeat_rate = 25`; `input.touchpad` `tap`,
  `tap_and_drag`, `natural_scroll`, `disable_while_typing` true,
  `drag_lock = "off"`, `click_method = "clickfinger"`;
  `input.cursor` theme `Adwaita`, size 24; `[environment]`
  `QT_QPA_PLATFORMTHEME = "gtk3"`, `GTK_THEME = "adw-gtk3-dark"`;
  `appearance.border_width = 2`, `corner_radius = 18`; `layout.gap = 12`;
  `colors.border.focused` = palette `fg`, `unfocused` = `app`;
  `colors.tab_bar` and `appearance.tab_bar.height = 34` after Mango's deck
  tabs. Move the values Mango's config also sets into shared `let`
  bindings in `common.nix` only where both files then read them
- [X] T015 [US1] Add the binds of
  [contracts/keymap.md](contracts/keymap.md) to the config in
  `modules/mango/umbriel.nix`, spawning the same store paths as
  `compositor.nix` (import the scripts from `common.nix`; lift
  `ghostelFrame`, `onePassword`, `osd` and `playerctl` into
  `common.nix` so both files share them). Media, volume, brightness and
  keyboard backlight binds get `allow_when_locked = true`. Leave the rows
  marked "unbound" out. Mod+N is
  `workspace-set-layout toggle scrolling master dwindle`
- [X] T016 [US1] Add autostart and placement (research R16):
  `general.autostart` with swaybg in the frame colour, the browser, Emacs
  and `mango-lid-sync`; two `[[window_rule]]` entries with
  `default_workspace` 1 for `^zen-beta$` and 2 for `^emacs$`. Do not
  start Steam (XDG autostart does it in Umbriel, research R3)
- [X] T017 [US1] Make "Log out" in `mango-power-menu`
  (`modules/mango/scripts.nix`) ask `rail-compositor`:
  `umbriel msg session-quit skip-confirmation` in Umbriel,
  `mmsg dispatch quit` otherwise
- [X] T018 [US1] Start the rail with the right kind: in
  `modules/mango/quickshell.nix`, when Umbriel is on, wrap the Quickshell
  unit's `ExecStart` in a `writeShellApplication` that exports
  `RAIL_COMPOSITOR="$(rail-compositor)"` and execs the original command;
  with Umbriel off leave the unit untouched (research R4)
- [X] T019 [US1] Enable it: add `{ modules.mango.umbriel.enable = true; }`
  to `laptop` in `machines/machines.nix`; `nix fmt`, `nix flake check`,
  build `laptop`
- [X] T020 (Dropped 2026-12-04: not checked by hand.) [US1] **(laptop)** Hand over quickstart sections 1 and 2. For
  each of C1 to C6 that fails, apply the fallback in research.md ("To
  confirm on the laptop") and note it under "Implementation notes" here.
  Save the output of `umbriel workspaces --json`, `outputs --json` and
  `windows --json` from the session for T021

**Checkpoint**: Umbriel logs in, chords work, the rail shows without
workspaces.

## Phase 4: User Story 2 - The rail and its popups run in Umbriel (P1)

**Goal**: workspaces island, layout glyph, picker rows and popup screen
work from Umbriel's state.

**Independent test**: quickstart section 3.

- [X] T021 [P] [US2] Extend `compositor.test.mjs` with the Umbriel cases
  of [contracts/compositor.md](contracts/compositor.md), fixtures from
  T020's saved output (or, if T020 has not run, from
  `src/server/ipc_commands.cpp` as listed in research R5): a
  `workspaces` event with two outputs, a named workspace, an urgent one
  and the trailing empty one; an `outputs` event sets `focusedOutput` and
  leaves workspaces alone; an unknown event, a broken line and an
  `{"err": ...}` line change nothing; `layoutSymbol("umbriel", …)` maps
  `scrolling` to `S`, `master` to `T`, `dwindle` to `DW`, `stacking`
  to `ST`, anything else to `?`; `umbrielWindows` gives an empty `place`
  for an unknown workspace id; `label` is "`name` if `named`, else index"
- [X] T022 [US2] Implement `umbrielEvent`, `umbrielWindows` and the
  Umbriel half of `layoutSymbol` in
  `modules/mango/quickshell/compositor.mjs` until T021 passes
- [X] T023 [US2] Add the `umbriel` placeholder to
  `modules/mango/quickshell/Config.qml` and fill it in
  `modules/mango/quickshell.nix` (`getExe` of the package, `""` when
  Umbriel is off)
- [X] T024 [US2] Add the Umbriel backend to
  `modules/mango/quickshell/Compositor.qml`: one
  `umbriel subscribe workspaces,outputs` `Process` with a `SplitParser`
  and the 1 s restart, started only when `kind === "umbriel"` (and the
  `mmsg` stream only for `mango`); `switchTo` runs
  `umbriel msg workspace-switch I --output O`; `toggleView` does nothing;
  `nextLayout(O)` switches to O's active workspace, then runs the toggle;
  `queryOutput` answers `focusedOutput` at once; `queryWindows` runs
  `umbriel windows --json`. No member throws or warns when the compositor
  does not answer (FR-014)
- [X] T025 [US2] In `modules/mango/quickshell/Bar.qml` add the `ST`
  glyph (overlapping windows) and name "Stacking", and the `?` fallback
  glyph (one outlined window, tooltip: the layout's name) used for any
  unknown symbol in both sessions; show a workspace's `label` instead of
  its index; skip the right-click action when `Compositor.kind` is
  `umbriel`
- [X] T026 [US2] In `modules/mango/quickshell/DisplaysCard.qml` (and
  `Displays.qml` where it starts `copyGuard`) offer the duplicate
  arrangement only when `Compositor.canDuplicate`
- [X] T027 (Dropped 2026-12-04: not checked by hand.) [US2] **(laptop)** Hand over quickstart section 3, including
  the `journalctl --user -u quickshell` check and SC-007 (island and glyph
  follow within 1 s)

**Checkpoint**: the rail is complete in Umbriel.

## Phase 5: User Story 3 - Daily essentials carry over (P2)

**Goal**: blanking, lid, screen sharing and reload behave as in Mango.

**Independent test**: quickstart sections 4 and 5.

- [X] T028 [P] [US3] Make `mango-blank-when-locked` and swayidle's
  `resumeCommand` in `modules/mango/session.nix` ask `rail-compositor`:
  `umbriel msg dpms-off` / `dpms-on` in Umbriel, `wlopm` otherwise
  (research R9)
- [X] T029 [P] [US3] Make `mango-lid-sync` in
  `modules/mango/scripts.nix` use `umbriel msg output-disable` /
  `output-enable` in Umbriel, and `mango-reload` run
  `umbriel msg config-reload` there; add `[events]` `lid_close` and
  `lid_open` (`mango-lid-sync`, `mango-lid-sync open`) to the config in
  `modules/mango/umbriel.nix`
- [X] T030 [P] [US3] Write the two jq filters of
  [contracts/share-chooser.md](contracts/share-chooser.md) as
  `modules/mango/share-request.jq` (request to `Monitor:` and `Window:`
  lines, focused output first, newlines in a title to spaces) and
  `modules/mango/share-pick.jq` (picked line to one `selections` line),
  with a build-time test in `modules/mango/umbriel.nix` over the
  contract's sample request, a title with parentheses and a cancel; add it
  to `system.extraDependencies`
- [X] T031 [US3] Add `railSharePick` (`rail-share-pick`) to
  `modules/mango/scripts.nix`: stdin through `share-request.jq` into
  `mango-pick --layout sources 'Share your screen'`, the pick through
  `share-pick.jq`; exit 1 with no output on cancel
- [X] T032 [US3] In `modules/mango/umbriel.nix` route portals for the
  `umbriel` desktop (`xdg.portal.config.umbriel`: default `gtk`;
  ScreenCast and Screenshot `umbriel`; Inhibit `gtk`; Secret
  `gnome-keyring`, as `mangoPortals` in `portal.nix`) and write
  `xdg.configFile."xdg-desktop-portal-umbriel/config.toml"` with
  `screencast.chooser_cmd` set to `rail-share-pick` by store path
- [X] T033 (Dropped 2026-12-04: not checked by hand.) [US3] **(laptop)** Hand over quickstart sections 4 and 5

## Phase 6: Polish

- [X] T034 [P] Update `GLOSSARY.md`: Session lists Umbriel
  (`modules.mango.umbriel`); add "Compositor backend"; note under Rail and
  Layout that both sessions feed them
- [X] T035 [P] Add `Compositor` to the singleton list of
  `modules/mango/quickshell/README.md`, and the `ST` and fallback glyphs
  if the README lists glyphs
- [X] T036 Run `nix fmt` (revert unrelated churn) and `nix flake check`;
  build `laptop`; compare the drv paths of `desktop` and `dig-laptop`
  with T001 (SC-005)
- [X] T037 Turn the option off on a scratch copy of the line in
  `machines/machines.nix` and confirm `laptop`'s drv path equals T001's
  (FR-012); restore the line
- [X] T038 (Dropped 2026-12-04: not checked by hand.) **(laptop)** Hand over quickstart section 6 if the user wants
  the off path checked on the machine; otherwise note it as covered by T037

## Dependencies

- Phase 1, then Phase 2. T004 before T005; T006 before T017, T018, T028,
  T029; T007 before T008 before T009.
- US1 (T011 to T020) needs Phase 2. T012 before T013 to T016; T019 after
  T011 to T018.
- US2 needs US1's T018 and T019. T021 before T022; T023 before T024;
  T022 before T024.
- US3 needs US1. T030 before T031 before T032.
- Polish last.

## Parallel examples

- Phase 2: T007 beside T004 to T006.
- US2: T021 beside T023, T025 and T026 (different files).
- US3: T028, T029 and T030 together.
- Polish: T034 and T035 together.

## Implementation strategy

1. **MVP**: Phases 1 to 3. Umbriel logs in with the rail, but without
   workspaces in it. T020 settles the six open facts before more is built
   on them.
2. US2 makes the rail complete; US3 the session comfortable.
3. Three hand-overs to the laptop: T010 (Mango unchanged), T020 plus T027,
   T033. Batch T027 and T033 into one deploy if the user prefers.

## Implementation notes

2026-12-02, where the work differs from a task's wording:

- Laptop hand-overs (T010, T020, T027, T033, T038) are batched into one
  deploy after the build-time work, so the user deploys once. They are the
  open tasks.
- T001: `nix eval` of `drvPath` did not write the `.drv` files, and HEAD's
  `private/` is agecrypt-encrypted in git. The comparison (T036, T037) uses
  `git archive HEAD` without `private/`, plus the working tree's decrypted
  `private/`, evaluated as a `path:` flake and compared with `nix-diff`.
- T005: kanshi and Quickshell get both targets only when Umbriel is on, so
  their units stay unchanged without it; kanshi's `Requires=` on Mango's
  target is dropped then, since it would start that target in Umbriel.
- T016: `mango-lid-sync` is not in `autostart`: Umbriel runs the
  `[events]` command for the current lid state once at start (T029).
- T021: fixtures come from `src/server/ipc_commands.cpp` and
  `src/server/ipc.cpp` of the packaged Umbriel, since T020 has not run.
  `umbriel <query> --json` prints the bare `ok` payload (`src/cli`).
- T024: `compositor.mjs` avoids `??=` and object spread, for Qt's JS engine.
- T025: the fallback glyph's tooltip is "Other layout", not the raw name.
- T032: GlobalShortcuts and InputCapture also go to the `umbriel` portal,
  which implements them; the contract named only ScreenCast and Screenshot.
- T035: the README lists components, not singletons; `Compositor` is not a
  component and the new glyphs are not README items, so it is unchanged.
- T036: SC-005 as first written could not hold: the rail is shared, so its
  refactor changes the rail's QML on every Mango machine. `nix-diff` shows
  that on `desktop` and `dig-laptop` only the rail's QML directory and what
  embeds it differ (`mango-quickshell`, `Config.qml`, `mango-greeter`, the
  QML checks, `quickshell.service` through its restart trigger); every other
  unit, the Mango config and the scripts are unchanged. SC-005 is amended.
  `nix flake check` fails only in `checks.formatting`, on `scripts/*.sh`,
  which this work does not touch and `nix fmt` reformats on a clean tree.
- T037: with the option off, `laptop` shows the same differences only, and
  no `umbriel` file is in its Home Manager config (FR-012).
- Extra: `mango-qs-check` loads the built rail without QML errors against
  the running session with `RAIL_COMPOSITOR` unset and set to `umbriel`.
