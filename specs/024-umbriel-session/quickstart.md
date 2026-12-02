# Quickstart: validating the Umbriel session

Contracts: [compositor](contracts/compositor.md),
[keymap](contracts/keymap.md), [share chooser](contracts/share-chooser.md).
State and mappings: [data-model.md](data-model.md).

## At build time (any machine, in the sandbox)

```bash
git add -A modules machines/machines.nix   # the flake sees tracked files
nix fmt
nix flake check
nix build '.#nixosConfigurations.laptop.config.system.build.toplevel'
```

The `laptop` build runs, and fails on:

- `umbriel config validate` over the generated `config.toml` (SC-006);
- `compositor.test.mjs` and the chooser filter test;
- `qmllint` over the rail config.

Other machines change only in the rail's configuration (SC-005). Compare
`desktop` and `dig-laptop` before and after with `nix-diff` on their
toplevel derivations (`nix path-info --derivation`). Only the rail's QML
directory and what embeds it may differ: `rail-qml`, `Config.qml`,
`wm-greeter`, the QML checks and `quickshell.service`.

To see the check catch a mistake: misspell one action in
`modules/wm/umbriel/default.nix`, rebuild, expect
`ignoring keybind ... (unknown action ...)` and a failed build; revert.

## On the laptop

Deploy with `sudo nixos-rebuild switch --flake .#laptop`, log out.

### 1. Facts to confirm first (research C1-C6)

| Step                                              | Expect                           |
|---------------------------------------------------|----------------------------------|
| Greeter                                           | Mango first, Umbriel listed      |
| Pick Umbriel, log in                              | rail on every screen within 10 s |
| `umbriel workspaces --json`, `outputs`, `windows` | fields as in the fixtures        |
| `systemctl --user list-units --state=running`     | no second bar or notifier        |
| Mod+Q on a window, Mod+Shift+O with two screens   | close; swap                      |
| Dock with a known setup; close and open the lid   | setup applied; panel off, on     |
| Click the layout glyph on the unfocused screen    | that screen's layout steps       |

If a row fails, apply the fallback named in research.md before going on.

### 2. Session (User Story 1)

- Mod+Ctrl+Return opens a terminal, Mod+D the launcher.
- Open two windows; move focus and windows with Mod+arrows and Mod+Shift.
- Mod+2 switches workspace; Mod+Shift+2 sends a window there.
- Mod+Escape locks; the rail's lock screen covers every screen; unlock.
- Power menu, Log out: back at the greeter. Log in to Mango: unchanged.

### 3. Rail (User Story 2)

- Open quick controls, calendar, usage, displays card, launcher, picker,
  Proton Pass. None shows an error (SC-002).
- `notify-send hello`: the rail's notification popup, once.
- Volume, brightness and keyboard backlight keys: level changes, OSD shows.
- Workspaces island: open a window on workspace 3; the island shows 1 and 3
  with the active one marked; click 1; it switches. Check on both screens.
- Mod+N: the glyph changes within 1 s through scroller, tile, dwindle
  (SC-007). `umbriel msg workspace-set-layout stacking`: the stacking glyph.
- Mod+D on each screen: the launcher opens on the focused screen.
- `journalctl --user -u quickshell -b | grep -E 'WARN|ERROR'`: nothing that
  names a QML file.

### 4. Essentials (User Story 3)

- Copy two texts, Mod+V, pick the older one: it is pasted.
- Shift+Print: region screenshot saved and on the clipboard.
- In the browser, share a screen, then a window: the rail's picker lists
  screens as cards and windows with app and workspace; both shares work.
- `pkexec true`: the polkit prompt appears.
- Lock, wait 5 minutes: screens blank; a key wakes them to the lock screen.
- Close the lid undocked: suspend; open: the lock screen.

### 5. Switching back and forth

- Umbriel, log out, Mango at once (within a few seconds): the workspaces
  island shows Mango's tags, `rail-compositor` prints `mango`, and
  `systemctl --user is-active umbriel.service` is not active.
- Mango, log out, Umbriel: the reverse.

### 6. Turning it off

Remove the line from `machines/machines.nix`, rebuild: Umbriel is gone from
the greeter, `~/.config/umbriel` is gone, and
`systemctl --user cat quickshell.service` is the same as on `main`
(FR-012).
