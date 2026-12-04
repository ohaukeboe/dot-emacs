# Research: Org Detail Polish

All decisions below are for the document look only. With the look off,
org-modern is off too, so changing org-modern options affects nothing else.

## R1 · Underline before a link in a list item

**Decision**: Stop giving the bullet and its space a `(min-width ((N . width)))`
display. Keep the bullet's composition, and give the whitespace after the
bullet (match group 3) a `(space :align-to (C . width))` display, where C is
the item's indentation plus the bullet's columns. The `wrap-prefix` stays
`(space :width (C . width))`.

**Rationale**: Emacs draws `min-width` padding after the display region,
with the face of the text that follows it. In `- [[url][text]]` that is the
hidden `[[`, which has the `org-link` face, so the padding is underlined. A
stretch glyph from a `space` display on the spaces themselves takes the face
of those spaces, which have none. `:align-to` counts from the start of the
text area, so olivetti's margins do not affect it, and it lands the first
letter on the same column as the continuation lines.

**Alternatives considered**: Keep `min-width` and put a `face` property on
the padding: Emacs offers no way to set the padding's face. Remove the
underline from `org-link`: loses the link marker the user kept in option A.

**Guard**: an ERT test fails if the Document look section uses `min-width`.

## R2 · Link weight

**Decision**: `(face-remap-add-relative 'org-link :weight 'normal)` while the
look is on, kept with the look's other remaps.

**Rationale**: doom-themes defines `link` with `:weight bold`, and
`org-link` inherits it. A buffer-local remap leaves the raw view and
non-Org buffers alone (FR-001).

**Alternatives considered**: `:custom-face` on `org-link`: changes every
view, against FR-001.

## R3 · Colon blocks

**Decision**: A font-lock keyword in `my/org-document-look--keywords` matches
`^\([ \t]*\)\(:\)\( \|$\)`, the regexp `org-element` uses, and checks
that the element at point is `fixed-width`. It then

- displays `:` as `(space :width (3))` with a bar face that inherits
  `shadow` with `:inverse-video t`, so the bar is a solid block in the
  theme's shadow grey;
- displays the following space, or nothing on an empty line, as a fixed gap
  of `(space :width (9))`;
- prepends a face that sets the foreground to the default foreground, so the
  text is not orange;
- sets `wrap-prefix` to the indentation plus a bar and gap, built as a
  string with the same display properties, so wrapped rows keep the bar.

**Rationale**: org-modern draws its table bars the same way, and the renders
of feature 025 show them as unbroken lines. Every glyph on a fixed-width line
is monospace at one height, so the bar has the line's full height and the
rows join with no gap. The element check keeps `: ` in a paragraph, a
property drawer or a source block from being drawn as a bar.

**Alternatives considered**: A fringe bitmap, as org-modern does for blocks:
thinner, outside the text column, and option C, which was not chosen. A `│`
character: leaves gaps between rows where the font's line spacing differs.

The default foreground is read from the theme with
`(face-foreground 'default nil t)` when the look switches on, so no literal
colour is written (FR-017).

## R4 · Inline code and colon block size and background

**Decision**: Both use `org-code` (Org's `org-activate-code` for
fixed-width lines and the `~` emphasis). The look remaps `org-code` to the
default background and scales it by `my/org-document-look-code-height`
(1.1) divided by the prose scale (1.2), instead of 1/1.2 as for the other
monospace faces.

**Rationale**: `org-code` inherits `org-block`, whose background the config
sets for source blocks; source blocks keep it (FR-009). The remap reads the
default background from the theme when the look switches on.

**Alternatives considered**: Changing `org-block`: would also clear the
source block background.

## R5 · Tags

**Decision**: Set `org-modern-tag` to nil. A font-lock keyword on
`org-tag-line-re` gives match group 1 (the tag group with its colons) one
`display` string, built from match group 2 split on `:`:

- a tag in `my/org-document-look-tag-icons` (`("ATTACH" . "nf-md-paperclip")`,
  `("ARCHIVE" . "nf-md-archive")`) becomes `(nerd-icons-mdicon NAME)` when
  the frame is graphical and the glyph is displayable;
- every other tag becomes its lower-case name;
- the parts are joined by " · " and use the `org-tag` face, which the theme
  sets to its doc-comment grey at normal weight.

`org-tag` joins `mixed-pitch-fixed-pitch-faces`, so tags stay monospace at
the monospace size, as in the mockup.

**Rationale**: One display string per tag group leaves the buffer text and
all tag commands untouched (FR-013). nerd-icons is already configured with
"Symbols Nerd Font Mono".

**Alternatives considered**: `org-modern-tag-faces`: can only restyle the
box, not drop it or show icons. svg-tag-mode: option B, not chosen.

## R6 · Link targets and their reveal

**Decision**: Set `org-modern-internal-target` to nil. A font-lock keyword on
`<<\([^<>\n]+\)>>`, skipping radio targets (`<<<`), puts on the whole
target a `display` of `↪` in the `shadow` face, a `help-echo` with the
name and a `my/org-target` marker, unless point in the selected window is
inside it. A buffer-local `post-command-hook` remembers the bounds of the
target under point; when point enters or leaves a target, it calls
`font-lock-flush` on the old and new bounds.

**Rationale**: org-appear handles emphasis, links, entities and keywords,
not targets, so a small helper is needed. Redisplay moves point out of a
display-replaced region to its edge, so arriving at a folded target from
either side puts point at its start, inside the bounds, and it unfolds.

**Alternatives considered**: `cursor-sensor-mode`: needs a second minor
mode and fires per window, for the same result. `'("↪" nil "")` in
`org-modern-internal-target`: removes the box but cannot reveal.

## R7 · Verification

**Decision**:

- ERT (static, reads `config.org`): no `min-width` in the Document look
  section; `org-modern-tag` and `org-modern-internal-target` nil; the tag
  icon list names ATTACH and ARCHIVE; `org-tag-line-re` still has groups 1
  and 2 (pin of the Org internal used).
- Batch smoke: on a sample file, check that the space after a bullet has a
  `:align-to` display and no `org-link` face, that `:` on a fixed-width line
  has the bar display and on a paragraph line does not, the tag display
  string, and that a target unfolds when point is set inside it and the hook
  runs.
- Render harness: screenshots of the sample with the look on, off, and in a
  narrow column, for each story.

## R8 · Cost

**Decision**: Measure open time of `config.org` and the sample with the
timing script of feature 025. The element check of R3 runs only on lines that
start with `:`, and Org's element cache answers it.
