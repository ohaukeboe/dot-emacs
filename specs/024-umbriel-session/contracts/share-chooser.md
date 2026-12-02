# Contract: screen-share chooser

`rail-share-pick` is the `chooser_cmd` of `xdg-desktop-portal-umbriel`
(`[screencast]` in `~/.config/xdg-desktop-portal-umbriel/config.toml`). The
portal also runs it for an interactive screenshot. It adapts the portal's
JSON to the picker's sources layout
(`specs/015-picker-layouts/contracts/mango-pick.md`) and back.

## Input (stdin, one JSON object)

```json
{
  "multiple": false,
  "types": ["monitor", "window"],
  "outputs": [
    { "name": "eDP-1", "title": "eDP-1", "description": "…",
      "width": 1920, "height": 1200, "focused": true }
  ],
  "windows": [
    { "identifier": "…", "app_id": "emacs", "title": "plan.md" }
  ]
}
```

## Lines given to `mango-pick --layout sources`

| Source | Line                         |
|--------|------------------------------|
| output | `Monitor: NAME DESCRIPTION`  |
| window | `Window: TITLE (IDENTIFIER)` |

These are the forms `Picker.source` parses today. A title's newlines become
spaces. The focused output comes first, so Enter shares it.

## Output (stdout, one line)

| Pick     | Line                                                           |
|----------|----------------------------------------------------------------|
| a screen | `{"selections":[{"kind":"monitor","output":"NAME"}]}`          |
| a window | `{"selections":[{"kind":"window","identifier":"IDENTIFIER"}]}` |
| cancel   | nothing, exit 1                                                |

Rules:

- One selection only; `multiple` is ignored, as the picker picks one.
- No `dynamic` key: a share is fixed.
- Exit 0 with a valid line, or non-zero with no output. The portal treats
  an unsuccessful exit as a cancelled request.
- The two jq filters (request to lines, pick to selection) are separate
  files with a build-time test: the sample request above, a title with
  parentheses, and a cancel.
