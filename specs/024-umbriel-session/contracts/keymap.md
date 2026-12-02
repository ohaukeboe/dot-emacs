# Contract: keymap

Umbriel's packaged default chords (`share/umbriel/config.toml`), plus the
shell and session programs of Mango (`modules/wm/mango`). Where a default
chord is taken by an Umbriel action, the program moves to a free chord, so
some programs sit on different chords in the two compositors. `Mod` is
Super. "same" means the same chord and store path as in Mango. Every action
name here is checked by `umbriel config validate` at build. No hot corner.

Toggles, launches and window moves set `repeat = false`.

## Shell and session

| Umbriel chord           | Mango chord      | Does                               |
|-------------------------|------------------|------------------------------------|
| Mod (tap), Mod+D        | Mod+D            | launcher                           |
| Mod+Return              | same             | Emacs terminal frame               |
| Mod+Ctrl+Return         | same             | terminal                           |
| Mod+Shift+P             | Mod+P            | displays card                      |
| Mod+A                   | Mod+Space        | Proton Pass                        |
| Mod+Shift+A             | Mod+Shift+Space  | 1Password                          |
| Mod+V                   | same             | clipboard picker                   |
| Mod+Escape              | same             | lock                               |
| Mod+Ctrl+Escape         | Mod+Shift+Escape | power menu                         |
| Mod+Shift+Escape        | none             | `shortcuts-inhibit-toggle`         |
| Mod+Ctrl+R              | Mod+R            | `config-reload`                    |
| Mod+Slash               | none             | `cheatsheet-toggle`                |
| Print, Shift+Print      | same             | screenshot                         |
| Ctrl+Print              | same             | annotate                           |
| Mod+Shift+S, +Ctrl      | same             | region, full                       |
| volume, mic, brightness | same             | rail OSD, `allow_when_locked`      |
| keyboard backlight      | same             | `mango-kbd-backlight`, when locked |
| play, next, previous    | same             | playerctl, `allow_when_locked`     |

`Mod+Shift+Escape` sets `allow_when_inhibited`, so it also turns
passthrough off again. The cheatsheet no longer opens at login
(`general.show_cheatsheet = false`).

## Windows

| Chord                    | Umbriel action                                |
|--------------------------|-----------------------------------------------|
| Mod+Q                    | `window-close`                                |
| Mod+F                    | `window-toggle-fullscreen`                    |
| Mod+M                    | `window-toggle-maximize`                      |
| Mod+T                    | `window-toggle-floating`                      |
| Mod+Shift+T              | `window-focus-switch-floating`                |
| Mod+P                    | `window-toggle-pinned`                        |
| Mod+F1, +Shift           | `window-focus-next`, `-previous`              |
| Mod+arrows, Mod+HJKL     | `window-focus-DIR`                            |
| Mod+Shift+Up/Down/K/J    | `window-move-up`, `-down`                     |
| Mod+Shift+Left/Right/H/L | `column-move-left`, `-right`                  |
| Mod+R, +Shift            | `window-cycle-primary-extent`, `-back`        |
| Mod+Minus, Mod+Equal     | `window-modify-primary-extent -0.02`, `+0.02` |
| +Ctrl                    | `window-modify-secondary-extent`, same steps  |
| Mod+[, Mod+]             | `window-consume-left`, `-right`               |
| +Ctrl                    | `window-consume-from-left`, `-right`          |
| Mod+W                    | `column-toggle-tabbed`                        |
| Mod+Alt+Left/Right/H/L   | `column-focus-tab-previous`, `-next`          |
| Mod+WheelUp/Down         | `window-focus-left`, `-right`                 |
| Mod+O                    | `overview-toggle`                             |
| Mod+N                    | `workspace-set-layout toggle` …               |
| Mod+Space                | `scratchpad-toggle`                           |
| Mod+Shift+Space          | `window-move-to-scratchpad`                   |
| Mod+Ctrl+Space           | `window-restore-from-scratchpad`              |
| Mod+Tab                  | `scratchpad-focus-next`                       |
| Mod+left drag            | Umbriel's built-in move                       |
| Mod+right drag           | Umbriel's built-in resize                     |

Mango's Mod+Shift+Return (swap with master) has no Umbriel bind.

## Workspaces and screens

| Chord                 | Mango chord | Umbriel action                         |
|-----------------------|-------------|----------------------------------------|
| Mod+1..9              | same        | `workspace-switch N`                   |
| Mod+Shift+1..9        | same        | `window-move-to-workspace N`           |
| Mod+Comma/Period      | same        | `output-focus-previous`, `-next`       |
| Mod+Page_Up/Down      | none        | same as Mod+Comma/Period               |
| +Shift                | +Shift      | `window-move-to-output-previous`, …    |
| +Ctrl                 | none        | `workspace-move-to-output-previous`, … |
| Mod+Shift+O           | Mod+O       | `workspace-swap-active-output-next`    |

Mango's Mod+Ctrl+1..9 and Mod+Alt+1..9 (tags added to the view or the
window) have no Umbriel bind.

The layout cycle is `toggle master scrolling dwindle`; new workspaces start
in `master` (tile), as Mango tags start in tile. The column, consume, tab
and extent chords act mostly in `scrolling`. Lid close and open run
`mango-lid-sync` through `[events]`, not a bind.
