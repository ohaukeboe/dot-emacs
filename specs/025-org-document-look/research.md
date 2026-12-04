# Research: Org Document Look

Each item: Decision, Rationale, Alternatives considered.

## R1 · Section numbers

**Decision**: Org's built-in `org-num-mode`, enabled by the document-look
mode. `org-num-skip-unnumbered` t, `org-num-skip-commented` t,
`org-num-skip-footnotes` t, `org-num-max-level` nil. `org-num-face` stays nil, so each number takes its
heading's face and size (it is a variable naming a face, and a dim face
would draw numbers at body size beside 1.4× headings). The default format
(`1.2 `, no trailing dot) matches the mockup.

**Rationale**: built in, updates numbers incrementally on edit (spec US1
scenario 4), and skips exactly the headings export skips (`:UNNUMBERED:`,
COMMENT, footnotes), which covers the edge cases.

**Alternatives**: a custom overlay numberer (reimplements org-num);
`org-modern-star 'replace` with level glyphs (no numbers).

## R2 · Proportional prose, monospace for aligned content

**Decision**: `mixed-pitch` (`mixed-pitch-mode`). The `variable-pitch`
face gets family "Oslo Sans", falling back to "Noto Sans" when the first is
missing (same `font-exists-p` test as `my-font`). Extend
`mixed-pitch-fixed-pitch-faces` with `org-modern-tag`, `org-modern-label`,
`org-modern-todo`, `org-modern-done`, `org-modern-date-active`,
`org-modern-date-inactive` (labels stay mono, as in the mockup). `mixed-pitch-set-height` nil: prose keeps the default height
and headings use their own heights.

Also append `org-drawer`, `org-special-keyword`, `org-property-value` and
`org-date`: the installed mixed-pitch 20210304.1900 does not list them.

**Rationale**: mixed-pitch already lists `org-table`, `org-code`,
`org-block`, `org-block-begin-line`, `org-verbatim`, `org-meta-line`,
`org-document-info-keyword`, `org-checkbox`, `org-formula` and
`line-number`, so FR-003 holds with a short addition. It is
buffer-local and turns off cleanly (US5).

**Alternatives**: `variable-pitch-mode` plus `:inherit fixed-pitch` on about
ten Org faces: global face changes, so mono content in the raw view would also
change family; TeX Gyre Pagella serif body: option B, not chosen.

## R3 · Hide stars; drop org-indent

**Decision**: `org-startup-indented` nil (and remove
`org-indent-indentation-per-level`). In org-modern: `org-modern-star` nil,
`org-modern-hide-stars` t. Heading faces `org-level-1..8` become
`(:inherit bold :height H)` with H = 1.4, 1.15, 1.0 for levels 1, 2, 3+; no
`outline-N` inheritance, so they take the default foreground (FR-005,
SC-003).

**Rationale**: org-modern's own docstrings say star hiding and
`org-modern-block-fringe` are "automatically disabled if `org-indent-mode` is
enabled". With indentation per level 0, org-indent adds nothing visible. The
current `:custom-face` entries inherit `outline-N`, which carries doom's four
colours.

**Risk**: a `:custom-face` spec replaces the theme's spec for that face, so
doom's `:extend t` on outline faces is lost; harmless for headings. Verify in
quickstart step 2.

**Alternatives**: keep org-indent and re-add the overriding of org-modern
internals the prose mentions (fragile, already gone from the code).

## R4 · TODO and tag labels

**Decision**: `org-modern-todo` t, `org-modern-tag` t.
`org-modern-todo-faces`: TODO and WAIT `(:inherit (warning org-modern-label)
:inverse-video t)`; DONE and CANCELED use org-modern's default
`org-modern-done` (dim). `org-headline-done` already dims the heading text
(doom: base5). Keep `org-modern-priority` nil and `org-modern-timestamp` nil:
svg-tag-mode keeps drawing priorities, dates and progress cookies (FR-014).

**Rationale**: `warning` is the theme's yellow (doom: `warning` = yellow),
so no literal colour (FR-016). org-modern labels are text with a box face,
so they work in terminals as plain text (FR-015).

**Alternatives**: svg-tag-mode labels for TODO and tags (images; worse on tty,
and duplicate org-modern's work).

## R5 · Drawer marker

> **Superseded 2026-12-04**: org-tidy was removed after implementation.
> It parses the whole buffer on enable and on every save: 0.038 s for
> `config.org`, making it open about 1.6× slower than with the old look
> (SC-005 allows 1.2×). Drawers now use Org's own startup folding
> (`org-cycle-hide-drawer-startup`, default t): one dim `:PROPERTIES:` line
> each, opened per drawer with TAB. Without org-tidy, opening `config.org`
> measured 0.070 s against 0.066 s (1.05×). The text below is the original
> decision.

**Decision**: `org-tidy` with `org-tidy-properties-style` `'inline`,
`org-tidy-general-drawer-flag` t (all drawers, not only PROPERTIES),
`org-tidy-protect-overlay` t. Its marker face inherits `shadow`.
`org-tidy-toggle` expands and re-collapses the buffer's drawers.

Per-drawer expansion (FR-009 "each one"): org-tidy 20241212.28 has no such
command (T003: only `org-tidy-buffer`, `org-tidy-untidy-buffer`,
`org-tidy-toggle`). Add `my/org-tidy-drawer-at-point`, which deletes the
org-tidy display and protect overlays of the drawers on the current heading
line; saving the buffer (`org-tidy-on-save`) or `org-tidy-toggle` tidies them
again. org-tidy's inline marker is a bare display string, so it is dimmed by
setting `org-tidy-properties-inline-symbol` to a string with face `shadow`.

**Rationale**: org-tidy is the only maintained package that replaces drawers
with a marker. `org-tidy-protect-overlay` stops edits inside a hidden drawer,
which covers the edge case of editing hidden text blind. Commands that
write properties (capture, attach, clock, roam IDs) work on buffer text and
are unaffected (US4 scenario 3).

**Alternatives**: built-in drawer folding (`org-cycle-hide-drawer-startup`):
per drawer and native, but leaves a full `:PROPERTIES:…` line per heading,
which is the noise the spec removes.

## R6 · Keywords and source blocks

**Decision**:

- `org-modern-keyword` `'(("title" . "") (t . t))`: hides `#+title:`
  completely, hides only `#+` on other keywords. `org-document-title` height
  1.8 (mockup); `org-meta-line` and `org-document-info-keyword` height 0.85
  on top of doom's dim `doc-comments` colour.
- `org-modern-block-name` `'(("src" "" "") (t . t))`: replaces the whole
  `#+begin_src` and `#+end_src` with nothing, leaving the language after the
  begin delimiter as the header and an empty, block-coloured end line. Other
  blocks (quote, example) keep their name with the `#+begin_` prefix hidden.
  Checked against org-modern 20261116 (`org-modern--block-name`): an entry for
  the block name replaces `#+begin_NAME` whole; the `t` entry replaces only
  the prefix; the value is a two-element list, not a cons.
  `org-block-begin-line` height 0.8.
- Keep `org-modern-block-fringe`, now active because org-indent is off.

**Rationale**: all in org-modern, already installed; no raw delimiter text at
rest (SC-002). Babel and export read buffer text and are unaffected.

**Verified** (T002): `org-modern-keyword` `'(("title" . "") (t . t))` matches
its docstring (alist of keyword to replacement string, `t` default).

## R7 · Tables

**Decision**: `org-modern-table` t with defaults (3 px vertical lines,
0.1 horizontal). Tables stay monospace through mixed-pitch.

**Rationale**: draws lines over `|`/`-`/`+` without changing text, so
`org-table-align` is unaffected (US2 scenario 1).

## R8 · The per-buffer toggle

**Decision**: buffer-local minor mode `my/org-document-look-mode`, added to
`org-mode-hook` (FR-001). On: `org-modern-mode`, `org-num-mode`,
`mixed-pitch-mode`, `org-tidy-mode`, `svg-tag-mode` on. Off: all five off,
so the buffer shows plain Org (stars, keywords, drawers, `|` tables, mono).
`org-appear`, `org-fragtog`, `olivetti` and inline images stay as they are
in both states. Bound to `C-c t v` (free; `C-c t d` is taken).

The existing `:hook (org-mode . org-modern-mode)` and
`:hook (org-mode . svg-tag-mode)` move into the new mode so there is one
switch.

**Rationale**: US5 needs one command, buffer-local; each sub-mode already
cleans up after itself.

## R9 · Terminal frames and presentation

- Terminal: mixed-pitch has no effect on a tty (one font); org-modern labels
  fall back to text faces. svg-tag-mode signals "Window system frame should
  be used" while fontifying without a window system, so the document look
  turns it on only when `display-graphic-p` (found by the batch smoke test).
- `org-present`: `org-present-big` scales text; org-num overlays and
  org-modern labels scale with it. Its hooks toggle `org-appear-mode` only;
  no change needed.

## R10 · Verification

- ERT (config-test.el, reads config.org): the hook adds
  `my/org-document-look-mode`; `mixed-pitch-fixed-pitch-faces` extension
  contains the label faces; no `org-level-N` spec inherits `outline-N`; no
  hex colour literal appears in the Document look section;
  `org-startup-indented` is nil.
- Manual: [quickstart.md](quickstart.md) for the visuals, SC-005 timing and
  SC-006 export identity.

## R11 · Prose size and wrapped list items (added after the first GUI look)

**Decision**: scale `default` by 1.2 with `face-remap-add-relative` and
each face in `mixed-pitch-fixed-pitch-faces` by 1/1.2, so only prose grows;
turn visual-wrap's whitespace prefix into a column count in the look, and
draw bullets as compositions.

**Rationale**: `mixed-pitch-set-height` would remap fixed faces to an
absolute height and wipe the 0.8/0.85 heights of keyword and block lines.
visual-wrap aligns exactly only for an integer prefix (it pads the first
line with `min-width` and aligns the rest with `:align-to`); `min-width`
is ignored on text that a display string replaces, which is how org-modern
draws bullets.

**Alternatives**: `org-indent-mode` back for its wrap prefixes (disables
org-modern's star hiding and fringes); plain `-` bullets (works, loses the
bullet glyph).
