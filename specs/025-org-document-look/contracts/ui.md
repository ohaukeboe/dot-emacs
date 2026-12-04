# UI Contract: Org Document Look

## Commands and keys

| Key       | Command                       | Effect                                 |
|-----------|-------------------------------|----------------------------------------|
| `C-c t v` | `my/org-document-look-mode`   | Toggle document look in this buffer    |
| `TAB`     | `org-cycle` (on a drawer)     | Expand / collapse that drawer          |

`C-c t v` is bound in `org-mode-map` only.

## Faces (all colours inherited, no literals)

| Face                                   | Spec                                    |
|----------------------------------------|-----------------------------------------|
| `variable-pitch`                       | family Oslo Sans, else Noto Sans        |
| `org-level-1`                          | inherit `bold`, height 1.4              |
| `org-level-2`                          | inherit `bold`, height 1.15             |
| `org-level-3` … `org-level-8`          | inherit `bold`, height 1.0              |
| `org-document-title`                   | height 1.8 (keeps doom colour, bold)    |
| `org-meta-line`, `…-info-keyword`      | height 0.85                             |
| `org-block-begin-line`                 | height 0.8                              |
| `org-num-face` (variable)              | nil: number uses its heading's face     |
| `org-block`                            | unchanged (`#252525` override stays)    |

## Buffer appearance, document look on

- No heading stars; section number before each numbered heading.
- `#+title:` hidden, title large; other keywords without `#+`, dim, small.
- Drawers shown as one dim marker each.
- Source blocks: language label on the begin line, empty end line, fringe
  bar, monospace body.
- Tables: drawn lines, monospace.
- TODO/WAIT yellow filled labels; DONE/CANCELED dim labels; tags outlined.

## Buffer appearance, document look off

Plain Org text as it was before org-modern: stars, `#+` keywords, raw
drawers, `|` tables, monospace prose. Faces (heading sizes and colours)
stay as configured.
