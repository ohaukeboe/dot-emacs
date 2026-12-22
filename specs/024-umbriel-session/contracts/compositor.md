# Contract: the compositor backend

What the rest of the rail may use. `Compositor.qml` is the only QML file
that runs `mmsg` or `umbriel`; `compositor.mjs` holds everything that
decides and is tested at build.

## `Compositor` (QML singleton)

| Member                      | Kind     | Meaning                                    |
|-----------------------------|----------|--------------------------------------------|
| `kind`                      | property | `"mango"` or `"umbriel"`, fixed at start   |
| `connected`                 | property | the state stream is alive                  |
| `workspaces`                | property | output name to Workspace list (data model) |
| `focusedOutput`             | property | Umbriel: focused output; Mango: `""`       |
| `canDuplicate`              | property | true only for `mango`                      |
| `switchTo(output, index)`   | function | show that workspace on that output         |
| `toggleView(output, index)` | function | Mango only; no effect in Umbriel           |
| `nextLayout(output)`        | function | step the output's layout cycle             |
| `queryOutput(callback)`     | function | name of the screen a key popup opens on    |
| `readDisplays(callback)`    | function | Umbriel: each display's own settings       |
| `setDisplays(changes, cb)`  | function | Umbriel: `config set` each change          |
| `queryWindows(callback)`    | function | window id to `{ appId, place }`            |

Rules:

- No member throws or logs a QML warning when the compositor does not
  answer; callbacks then get `""` or `{}`.
- `queryOutput` answers from held state in Umbriel and from
  `mmsg get cursorpos` in Mango. `""` means "every screen", as today.
- `Tags.qml` keeps its members (`monitors`, `visible`, `view`,
  `toggleView`, `connected`) and forwards to `Compositor`, so `Bar.qml`
  changes only where the glyph is concerned.

## Commands run

| Call         | Mango                            | Umbriel (`umbriel` …)               |
|--------------|----------------------------------|-------------------------------------|
| stream       | `mmsg watch all-tags`            | `subscribe workspaces,outputs`      |
| `switchTo`   | `mmsg dispatch viewcrossmon,I,O` | switch to workspace I, see below    |
| `nextLayout` | `mango-layout next O`            | switch to O, then the toggle below  |
| windows      | `mmsg get all-clients`           | `windows --json`                    |

Umbriel's switch (a bare argument is a workspace name since 1.1.0):
`umbriel msg workspace-switch --index I --output O`.

Umbriel's layout step:
`umbriel msg workspace-set-layout toggle master scrolling dwindle`.

## `compositor.mjs` (pure)

| Function                      | Returns                                    |
|-------------------------------|--------------------------------------------|
| `mangoTags(line)`             | workspaces map, or `null` to keep the last |
| `umbrielEvent(line, state)`   | next `{ workspaces, focusedOutput }`       |
| `umbrielWindows(text, state)` | window map                                 |
| `mangoWindows(text)`          | window map                                 |
| `layoutSymbol(kind, layout)`  | glyph key; `"?"` when unknown              |
| `shown(list)`                 | the workspaces the island draws            |

`compositor.test.mjs` covers, with fixtures written from
`src/server/ipc_commands.cpp` of the packaged Umbriel:

- a Mango `all_tags` line gives the same map `Tags.apply` gives today;
- an Umbriel `workspaces` event with two outputs, a named workspace, an
  urgent one and the trailing empty one;
- an `outputs` event sets `focusedOutput` and leaves workspaces alone;
- an unknown event, a broken line and an `{"err": ...}` line change nothing;
- every Umbriel layout name maps to a symbol `Bar.qml` can draw, and an
  invented name maps to `"?"`;
- a window whose workspace id is unknown gets an empty `place`.

A failing test fails the build of every host that enables the module, with
a message naming `modules/mango/quickshell/compositor.mjs`.

## `rail-compositor` (shell)

Prints `umbriel` or `mango` and exits 0. With Umbriel off it always prints
`mango`. Used by the Quickshell start wrapper, `mango-lid-sync`,
`mango-blank-when-locked`, swayidle's resume command, `mango-reload` and
`mango-power-menu`.

| Action        | Mango (`mmsg dispatch`, `wlopm`) | Umbriel (`umbriel msg`)           |
|---------------|----------------------------------|-----------------------------------|
| Log out       | `quit`                           | `session-quit skip-confirmation`  |
| Blank, wake   | `wlopm --off '*'`, `--on '*'`    | `dpms-off`, `dpms-on`             |
| Panel off, on | `disable_monitor`, `enable_…`    | `output-disable`, `output-enable` |
| Reload        | `reload_config`                  | `config-reload`                   |
