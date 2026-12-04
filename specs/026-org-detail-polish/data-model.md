# Data Model: Org Detail Polish

Display-only. Nothing here is stored; every item is derived from buffer text
by font-lock while the document look is on.

## Colon block line

- **Source**: a line matching `^[ \t]*:\( \|$\)` inside a `fixed-width`
  element.
- **Parts**: indentation, the colon, the space (absent on an empty line), the
  text.
- **Shown as**: indentation unchanged; bar (3 px, shadow grey); gap (9 px);
  text in default foreground, monospace, 1.1 × the monospace size, no
  background.
- **Wrap**: continuation rows start with indentation, bar and gap.

## Tag group

- **Source**: `org-tag-line-re` on a heading; group 1 with colons, group 2
  without.
- **Shown as**: one string: per tag an icon (if in the icon list and
  displayable) or the lower-case name; parts joined by " · "; face `org-tag`.
- **Rule**: the buffer text and the tag list Org reads are unchanged.

## Tag icon list

- `my/org-document-look-tag-icons`: alist of tag name to nerd-icons
  Material Design name.
- Default: `("ATTACH" . "nf-md-paperclip")`, `("ARCHIVE" . "nf-md-archive")`.
- User-extensible (FR-011).

## Link target

- **Source**: `<<name>>`, not `<<<name>>>`.
- **States**:
  - *folded*: shown as `↪` in shadow grey; tooltip shows `name`.
  - *open*: shown as the raw text, editable; when point is inside.
- **Transitions**: folded to open when a command leaves point inside the
  target; open to folded when a command leaves point outside it.
- **Buffer state**: the bounds of the open target, or nil.

## List item padding (changed)

- The space after a bullet is displayed as `(space :align-to (C . width))`,
  C = indentation + bullet columns; no `min-width` anywhere.
