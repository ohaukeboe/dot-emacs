# Feature Specification: Org Document Look

**Feature Branch**: `025-org-document-look`

**Created**: 2026-12-04

**Status**: Draft

**Input**: User description: "Option C from the Artifact" — option C ("Numbered
sections, sans, chrome collapsed") of the Org rendering mockups
(https://claude.ai/artifact/AbyR7THJkWpghpuQdLTJ9U), chosen in answer to: "I
want Org files to be easier to read and look a bit more like a document, with
little visual noise, while still being able to use all the advanced Org
features."

## Context

Today every Org heading is drawn 1.4 times the body size in its own colour
(four competing colours), and raw markup lines (`#+title:`, `:PROPERTIES:`,
`#+begin_src`/`#+end_src`, drawer contents) are as bright as the prose.
Everything, prose included, is in a monospace font. The result reads like
source code, not like a document.

Option C replaces colour and stars as the carrier of structure with section
numbers, sets prose and headings in one proportional sans face, shows task
state and tags as small filled labels, collapses property drawers to a small
marker, and gives code blocks a small language header instead of begin/end
lines.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Read an Org file as a document (Priority: P1)

The user opens an Org note, a literate config section or a report draft and
reads it top to bottom. Prose is set in a proportional sans face at a
comfortable line height in a centred column. Headings carry a section number
(`1`, `1.1`, `1.1.1`) and differ by size and weight, not by colour. The
document title is shown large without its `#+title:` keyword, and other
`#+keyword:` lines are dimmed so they recede.

**Why this priority**: It is the whole point of the request: easier reading,
less visual noise, a document feel.

**Independent Test**: Open any existing Org file with headings at three
levels, a title and running prose; compare against the "Now" frame of the
mockup.

**Acceptance Scenarios**:

1. **Given** an Org file with `#+title:` and nested headings, **When** it is
   opened, **Then** the title shows without its keyword and each heading shows
   its outline number before its text.
2. **Given** headings at levels 1, 2 and 3, **When** displayed, **Then** they
   share one foreground colour and differ only by size and weight, and the
   heading stars are not visible.
3. **Given** a paragraph of prose, **When** displayed, **Then** it uses a
   proportional sans face, wraps at the column edge, and stays inside the
   existing centred reading column.
4. **Given** a heading is added, moved or removed, **When** the buffer
   redisplays, **Then** all section numbers update without manual action.

---

### User Story 2 - Keep exact-width content exact (Priority: P1)

Tables, source blocks, inline code, verbatim text, property drawers when
expanded, and any other column-aligned content stay in the monospace font so
they line up exactly as before. Tables are drawn with box lines instead of
`|`, `-` and `+` characters.

**Why this priority**: "still be able to use all the advanced org-mode
features". A proportional face that breaks table alignment or code
indentation makes the look unusable.

**Independent Test**: Open a file with a table, a source block and inline
`=code=`/`~code~`; edit a table cell and re-align it.

**Acceptance Scenarios**:

1. **Given** an Org table, **When** displayed, **Then** its columns align and
   it is drawn with box lines; **When** a cell is edited and the table
   re-aligned, **Then** the columns still align.
2. **Given** a source block, **When** displayed, **Then** its body is
   monospace on the block background, a small header shows its language, and
   the `#+begin_src`/`#+end_src` lines are not shown as raw text.
3. **Given** inline code or verbatim text inside a prose line, **When**
   displayed, **Then** it is monospace and visibly set apart from the prose.

---

### User Story 3 - Scan task state and tags at a glance (Priority: P2)

TODO keywords show as small filled labels (an open state filled with the
accent colour, a closed state dimmed) and tags show as small outlined labels
next to the heading text, instead of right-aligned `:tag:` text. A finished
heading's title is dimmed.

**Why this priority**: Task files and notes depend on these; the change
improves scanning but the document look stands without it.

**Independent Test**: Open a file with TODO, WAIT, DONE and CANCELED headings
and tagged headings; cycle a heading's state.

**Acceptance Scenarios**:

1. **Given** a heading with an open keyword (TODO, WAIT), **When** displayed,
   **Then** the keyword shows as a filled label in the accent colour.
2. **Given** a heading with a closed keyword (DONE, CANCELED), **When**
   displayed, **Then** the keyword label and the heading text are dimmed.
3. **Given** a tagged heading, **When** displayed, **Then** each tag shows as a
   small outlined label after the heading text.
4. **Given** the user cycles a heading's state, **When** the keyword changes,
   **Then** the label updates immediately.

---

### User Story 4 - Hide metadata until it is needed (Priority: P2)

Property drawers and other drawers open folded to one dim line each. The user
can expand a drawer to read or edit it, and collapse it again.

*Amended 2026-12-04*: originally a small marker in place of the whole
drawer (org-tidy). Dropped because it made opening a large file about 1.6×
slower; Org's own drawer folding is used instead (research.md R5).

**Why this priority**: Drawers (`:PROPERTIES:`, `:LOGBOOK:`, IDs from
attachments, roam and capture) are the largest source of noise, but they must
stay reachable.

**Independent Test**: Open a file whose headings carry `:PROPERTIES:` and
`:LOGBOOK:` drawers; expand one, edit a property, collapse it.

**Acceptance Scenarios**:

1. **Given** a heading with a property drawer, **When** the file is opened,
   **Then** the drawer is shown folded, as one dim line.
2. **Given** a collapsed drawer, **When** the user expands it, **Then** its
   full contents are shown and editable; **When** collapsed again, **Then** it
   returns to one line.
3. **Given** a command that reads or writes properties (setting a property,
   clocking, attaching a file, capturing a note), **When** it runs, **Then** it
   works as before regardless of the drawer's visual state.

---

### User Story 5 - Switch back to the raw view (Priority: P3)

The user can turn the document look off in one buffer and see the plain Org
text (stars, keywords, drawer lines, `|` tables, monospace prose), then turn
it on again. Other buffers are unaffected.

**Why this priority**: Needed for debugging markup and for files where the
document look does not fit, but used rarely.

**Independent Test**: Toggle the look in one of two open Org buffers and
compare both.

**Acceptance Scenarios**:

1. **Given** an Org buffer in the document look, **When** the user toggles it
   off, **Then** that buffer shows the raw Org view and other Org buffers keep
   the document look.
2. **Given** the raw view, **When** the user toggles back, **Then** the
   document look returns without reopening the file.

### Edge Cases

- **Files with very many headings** (the literate `config.org`, several
  hundred headings): opening and scrolling stay as responsive as today, and
  numbers stay correct after folding and unfolding.
- **Headings excluded from numbering** (`:UNNUMBERED:` property or a
  `COMMENT` heading): they show no number, and later siblings are numbered as
  Org export would number them.
- **Footnote and other special headings**: not numbered.
- **Terminal frames**: proportional faces and image labels are unavailable;
  the buffer falls back to the monospace face and plain-text labels and stays
  readable.
- **Presentation mode** (the existing `org-present` setup): still works and
  scales up; numbers and labels scale with the text.
- **Inline images, LaTeX previews and PDF previews**: still shown inline and
  centred, unchanged in size.
- **Timestamps and progress cookies**: keep their current label and progress
  bar rendering.
- **Cursor inside hidden markup**: emphasis markers, a collapsed drawer
  marker or a hidden block delimiter become visible or reachable when the
  cursor is on them, as emphasis markers do today, so text is never edited
  blind.
- **Very long heading or tag list**: wraps inside the column; labels never
  overlap text.
- **Agenda, capture and export**: agenda views, capture templates and every
  export backend produce the same output as before; the look is display-only.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: Every Org buffer MUST open in the document look by default.
- **FR-002**: Running prose (paragraphs, list items, quotes, headings, the
  document title) MUST be set in a proportional sans face; the reading column
  MUST stay centred as today.
- **FR-003**: Tables, source and example blocks, inline code and verbatim,
  drawers when expanded, keyword lines, line numbers in blocks and any other
  column-aligned content MUST stay in the existing monospace face.
- **FR-004**: Each numbered heading MUST show its hierarchical section number
  before its text, kept current as the outline changes; headings that Org
  export would not number MUST show no number.
- **FR-005**: Heading levels MUST be distinguished by size and weight only,
  all in one foreground colour; heading stars MUST NOT be visible in the
  document look.
- **FR-006**: The `#+title:` keyword MUST be hidden with the title text shown
  large; other in-buffer keyword lines MUST be visibly dimmer than prose.
- **FR-007**: Open TODO keywords MUST render as filled labels in the accent
  colour; closed keywords MUST render as dimmed labels with the heading text
  dimmed.
- **FR-008**: Tags MUST render as small outlined labels after the heading text.
- **FR-009**: Drawers MUST open folded to one dim line, and the user MUST be
  able to expand and re-collapse each one.
- **FR-010**: Source blocks MUST show a small language header and MUST NOT show
  their begin/end delimiter lines as raw text; the block body keeps syntax
  highlighting.
- **FR-011**: Tables MUST be drawn with box lines and keep column alignment
  through editing.
- **FR-012**: The user MUST be able to toggle the document look per buffer,
  restoring the raw Org view in that buffer only.
- **FR-013**: The look MUST be display-only: file contents, agenda, capture,
  export, babel execution, links, attachments, clocking and properties MUST
  behave exactly as before.
- **FR-014**: Existing behaviour that already reduces noise MUST be kept:
  hidden emphasis markers revealed at point, inline LaTeX previews that toggle
  at point, inline images, timestamp and progress labels, list bullets and
  checkbox glyphs.
- **FR-015**: In a terminal frame the buffer MUST remain readable with
  monospace text and text-only labels, and MUST NOT signal errors.
- **FR-016**: All colours MUST come from the active theme and its existing
  overrides; no literal colours that would break on a theme change.

### Key Entities

- **Document look**: the per-buffer display state of an Org buffer, on or off.
- **Section number**: the hierarchical position of a heading (`2.1.3`),
  derived from the outline, shown before the heading text.
- **Label**: a small filled or outlined box drawn in place of a TODO keyword
  or tag.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: A heading-level-3 Org file with title, prose, a TODO heading, a
  tag, a property drawer, a table and a source block renders as option C of
  the mockup, judged side by side by the user.
- **SC-002**: In that file, no line of raw markup (`#+title:`,
  `:PROPERTIES:`, `:END:`, `#+begin_src`, `#+end_src`, heading stars) is
  visible at rest.
- **SC-003**: Heading colour count in that file drops from four distinct
  outline colours to one.
- **SC-004**: Every table and source block in `workstation/emacs/config.org`
  keeps exact column alignment.
- **SC-005**: Opening `workstation/emacs/config.org` takes no more than 20%
  longer than before the change, and scrolling through it shows no visible
  stutter.
- **SC-006**: Export of a sample file to HTML and LaTeX/PDF is byte-identical
  before and after the change.
- **SC-007**: Toggling the look off and on in one buffer takes one command and
  leaves other buffers unchanged.

## Assumptions

- The target is graphical Emacs frames; terminal frames only need to degrade
  gracefully (FR-015).
- The sans face is the one used in the mockup (Oslo Sans, already installed),
  with a common sans fallback when it is missing; the monospace face stays
  RobotoMono.
- The current theme (doom-tomorrow-night with the existing `#171717` /
  `#252525` overrides) stays; "accent colour" means its yellow, as in the
  mockup.
- The current reading column width (90 columns) is kept, though the effective
  prose width changes with the proportional face; a narrower column is a
  possible later tweak, not part of this feature.
- Section numbers renumbering on edit is accepted (noted as the cost of
  option C in the mockup).
- Agenda buffers are not Org file buffers and are out of scope.
- Adding new Emacs packages is acceptable where existing ones cannot meet a
  requirement.
