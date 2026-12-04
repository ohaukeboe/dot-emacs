# Data Model: Org Document Look

Display state only; nothing is persisted.

## Document look (per buffer)

| Field   | Type    | Notes                                           |
|---------|---------|-------------------------------------------------|
| enabled | boolean | `my/org-document-look-mode`, buffer-local       |

States and transitions:

- **off → on** (`org-mode-hook`, or `C-c t v`): enable org-modern, org-num,
  mixed-pitch, svg-tag (graphical frames only) in this buffer.
- **on → off** (`C-c t v`): disable the same five; buffer shows raw Org.

Invariant: the five sub-modes are all on or all off while the document look
is in a stable state. Other buffers never change (FR-012).

## Section number

Derived by `org-num-mode` from the outline: list of integers per heading,
shown as `1.2.3 `. Absent for headings with `:UNNUMBERED:`, COMMENT
headings and footnote sections. Recomputed on edit.

## Label

Box-faced text drawn by org-modern over a TODO keyword or a tag.

| Kind        | Face                                            |
|-------------|-------------------------------------------------|
| open TODO   | `warning` + `org-modern-label`, inverse video    |
| closed TODO | `org-modern-done`                               |
| tag         | `org-modern-tag`                                |

## Drawer marker

org-tidy overlay replacing a drawer from `:NAME:` to `:END:`; inline after
the heading for property drawers. States: tidied (marker) / untidied (full
drawer). Edits inside a tidied drawer are refused.
