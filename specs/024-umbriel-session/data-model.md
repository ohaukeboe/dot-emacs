# Data Model: Umbriel Session with the Quickshell Rail

No stored data. These are the values the configuration and the rail hold.

## Option

| Option                         | Type | Default | Meaning                           |
|--------------------------------|------|---------|-----------------------------------|
| `modules.mango.umbriel.enable` | bool | false   | Offer Umbriel as a second session |

Rules:

- On requires `modules.mango.enable`; otherwise an assertion fails naming
  `modules/mango/umbriel.nix` and the fix.
- Off: no package, unit, file or check is added, and the session services
  keep their single `WantedBy` (FR-011, FR-012).

## Session targets

`sessionTargets` (in `common.nix`): the ordered list of targets the shell's
services are wanted by.

| Umbriel | Value                                                 |
|---------|-------------------------------------------------------|
| off     | `[ "mango-session.target" ]`                          |
| on      | `[ "mango-session.target" "umbriel-session.target" ]` |

## Compositor kind

`mango` or `umbriel`. Decided once per rail start by `rail-compositor`
(research R4) and exported as `RAIL_COMPOSITOR`. An unset or unknown value
reads as `mango`, which is today's behaviour.

## Rail state held by `Compositor`

| Field           | Shape                    | Mango source      | Umbriel source |
|-----------------|--------------------------|-------------------|----------------|
| `kind`          | `"mango"`, `"umbriel"`   | `RAIL_COMPOSITOR` | same           |
| `connected`     | bool                     | stream alive      | stream alive   |
| `workspaces`    | output to Workspace list | `watch all-tags`  | `workspaces`   |
| `focusedOutput` | output name or `""`      | `get cursorpos`   | `outputs`      |
| `windows`       | id to Window, on request | `get all-clients` | `windows`      |

### Workspace

| Field     | Type   | Mango          | Umbriel                       |
|-----------|--------|----------------|-------------------------------|
| `index`   | int    | tag `index`    | `index` (1-based)             |
| `label`   | string | the index      | `name` if `named`, else index |
| `active`  | bool   | `is_active`    | `active`                      |
| `urgent`  | bool   | `is_urgent`    | `urgent`                      |
| `clients` | int    | `client_count` | `window_count`                |
| `layout`  | string | layout symbol  | symbol mapped from `layout`   |

Rules:

- A list is sorted by `index`.
- Shown in the island: `clients > 0 || active`.
- A snapshot replaces the whole map; an output missing from it has no
  workspaces.
- A line that does not parse, or lacks the expected array, keeps the last
  state (FR-014).

### Layout symbol

The rail's glyph key. Mango gives symbols directly. For Umbriel:

| Umbriel `layout` | Symbol | Tooltip  |
|------------------|--------|----------|
| `scrolling`      | `S`    | Scroller |
| `master`         | `T`    | Tile     |
| `dwindle`        | `DW`   | Dwindle  |
| `stacking`       | `ST`   | Stacking |
| anything else    | `?`    | the name |

`?` draws the neutral fallback glyph in both sessions.

### Window (picker rows)

| Field   | Type   | Mango                 | Umbriel                |
|---------|--------|-----------------------|------------------------|
| key     | string | `foreign_toplevel_id` | `id`                   |
| `appId` | string | `appid`               | `app_id`               |
| `place` | string | tags, joined          | label of its workspace |

In Umbriel, `windows[].workspace` is a workspace `id`; the label comes from
the workspace snapshot. An unknown id gives an empty label.

## Stream states

```text
starting --first snapshot--> connected --stream ends--> waiting --1 s--> starting
```

While not connected the last state stays on screen; nothing is shown as an
error (FR-014).

## Generated files

| File (under `~/.config`)                 | Checked at build by       |
|------------------------------------------|---------------------------|
| `umbriel/config.toml`                    | `umbriel config validate` |
| `xdg-desktop-portal-umbriel/config.toml` | nothing (two keys)        |
| the rail config (`Config.qml`)           | `replaceVars`, `qmllint`  |
