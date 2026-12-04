# Feature Specification: Org Detail Polish

**Feature Branch**: `026-org-detail-polish`

**Created**: 2026-12-04

**Status**: Draft

**Input**: User description: "The decisions made in the artifact" — the Org
detail polish mockups (https://claude.ai/artifact/TMCst8cbYbR42w22RaMnVM), made
in answer to five complaints about the document look of
`specs/025-org-document-look`: heading tags are too loud, colon blocks look
off and their text is too small, inline code looks off the same way, a link's
underline starts before its text, and link targets and link text stand out too
much. The decisions recorded in the artifact are:

1. Heading tags: option C, icons for Org's own tags and quiet text for the
   user's own tags.
2. Colon blocks and inline code: option A, a grey bar and no box.
3. Link underline: apply the fix.
4. Links and targets: option A, regular weight and a small arrow, with the
   target name shown when the cursor is on it.

## Context

This feature refines the document look (feature 025). It changes only what
the document look draws. With the look switched off (the raw view), every
element below looks as it does today, and the file's text is never changed.

Today, in the document look:

- Every heading tag is a filled grey box with white text, often louder than
  the heading itself.
- A colon block (lines starting with `: `, Org's fixed-width example text)
  shows its colons, is orange on a dark background, and is set noticeably
  smaller than the prose around it. Inline code (`~code~`) has the same orange
  on a dark box, at the same small size.
- In a list item that starts with a link, the link's underline begins at the
  bullet instead of at the first letter of the link text.
- Link text is bold, blue and underlined. A link target (`<<name>>`) is a
  white-on-grey box with an arrow and the target's name.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Links read as part of the prose (Priority: P1)

The user reads a list of references, or a paragraph with links in it. The
underline of each link sits under the link text only. Link text has the same
weight as the prose around it, keeping its link colour and underline, so a list
of links no longer reads as a block of bold text.

**Why this priority**: The stray underline is a visible defect in every list
that starts with a link, and bold links dominate any reference list. Both
touch the most common Org content.

**Independent Test**: Open a file with a bulleted list of links and a
paragraph containing a link, in the document look; check where each underline
starts and compare the link weight with the prose.

**Acceptance Scenarios**:

1. **Given** a list item whose text starts with a link, **When** it is shown,
   **Then** the underline starts at the first letter of the link text and
   nothing between the bullet and the link is underlined.
2. **Given** a link with a description in running prose, **When** it is shown,
   **Then** its text has the prose's weight, the link colour and an underline.
3. **Given** a list item that does not start with a link, **When** it is
   shown, **Then** bullet, indentation and wrapping look as they do today.

---

### User Story 2 - Colon blocks and inline code fit the page (Priority: P1)

The user reads a section that quotes raw output in a colon block and mentions
field names as inline code. The colon block shows a solid grey line at its
left edge instead of a colon on each row, running unbroken from the first row
to the last, with the text in the normal text colour, no background box, and a
size that sits comfortably next to the prose. Inline code keeps its orange
colour as the only marker, at the same comfortable size, with no box.

**Why this priority**: The user named both as "looking off" and the text as
too small; colon blocks are common in the user's notes for scanner output,
commands and examples.

**Independent Test**: Open a file with a colon block of three or more lines
and a paragraph with inline code; compare against option A of section 2 of
the mockup.

**Acceptance Scenarios**:

1. **Given** a colon block of several lines, **When** it is shown, **Then**
   no colon is visible and a single solid grey line runs along the left edge
   of the block with no gap between rows.
2. **Given** a colon block, **When** it is shown, **Then** its text is
   monospace, in the default text colour, with no background, and larger than
   it is today.
3. **Given** inline code in prose, **When** it is shown, **Then** it is
   monospace and orange, has no background box, and has the same size as the
   colon block text.
4. **Given** a source block or a table, **When** it is shown, **Then** it
   looks as it does today.
5. **Given** the cursor is in a colon block, **When** the user edits it,
   **Then** typing, deleting and moving work on the real text, including the
   colon and the space after it.

---

### User Story 3 - Tags stay out of the way (Priority: P2)

The user scans the headings of a file. A tag the user set (`:hw:`, `:fest:`)
shows as small lower-case grey text after the heading, several tags joined by
" · ", with no box and no colons. A tag that Org sets itself shows as a small
grey icon: a paperclip for ATTACH and an archive box for ARCHIVE.

**Why this priority**: Tags are less frequent than links and code, but the
current boxes compete with the heading text on every tagged heading.

**Independent Test**: Open a file with a heading tagged ATTACH, one tagged
ARCHIVE and one with two user tags; compare against option C of section 1 of
the mockup.

**Acceptance Scenarios**:

1. **Given** a heading with the tags `:hw:fest:`, **When** it is shown,
   **Then** it reads "hw · fest" in a muted grey, lower case, without colons
   or a box.
2. **Given** a heading with the ATTACH tag, **When** it is shown, **Then** a
   grey paperclip icon stands in for the word.
3. **Given** a heading with the ARCHIVE tag and a user tag, **When** it is
   shown, **Then** the archive icon and the user tag both show, in that
   heading's tag order.
4. **Given** any tagged heading, **When** the user searches, filters or
   matches by tag (agenda, sparse tree, tag completion), **Then** these work
   on the real tags as before.

---

### User Story 4 - Link targets recede until needed (Priority: P3)

The user reads a list where items carry a link target (`<<qr-scanner>>`). Each
target shows as a small grey arrow only. When the text cursor moves onto a
target, it opens to show the arrow and the target's name, and it folds back
when the cursor leaves. Hovering the mouse over the arrow shows the target's
name as a tooltip.

**Why this priority**: Targets are rare in the user's files, but where they
appear they currently outweigh the content they mark.

**Independent Test**: Open a file with two list items that each start with a
target; move the cursor onto and off the first target; hover the second.

**Acceptance Scenarios**:

1. **Given** a target the cursor is not on, **When** it is shown, **Then** only
   a grey arrow is visible, with no box and no name.
2. **Given** the cursor moves onto a target, **When** the display updates,
   **Then** the arrow and the target's name show, and the name can be edited.
3. **Given** the cursor leaves the target, **When** the display updates,
   **Then** the target folds back to the arrow.
4. **Given** the mouse pointer rests on a folded target, **When** a tooltip
   appears, **Then** it shows the target's name.
5. **Given** a link that points to a target, **When** the user follows it,
   **Then** point lands on the target as before.

### Edge Cases

- A colon block line that is longer than the column wraps: the grey line
  continues beside the wrapped part, and the wrapped text starts under the
  text of the line above, not under the line.
- An empty colon line (a lone `:`) still shows the grey line, so the block
  stays unbroken.
- A colon block inside a list item: the grey line sits at the item's text
  indentation, not at the left edge of the page.
- Inline code inside a heading or a table cell: the size and colour rule of
  User Story 2 applies; a table's own alignment is not disturbed.
- A heading tag that is Org's own but has no icon assigned shows as quiet text
  like a user tag.
- The frame cannot show the icon glyphs (a terminal without the icon font):
  the tag shows as quiet text instead of an empty or broken glyph.
- A heading whose tag list is very long still keeps the heading text first and
  never wraps the heading text because of the tags.
- A link without a description, or a bare URL: same weight rule as described
  links; the underline still starts at the first visible character.
- A radio target (`<<<name>>>`) is out of scope and looks as it does today.
- Exports (HTML, LaTeX, ASCII) are unaffected by any of this.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: Every change in this feature MUST apply only while the document
  look is on in a buffer; with the look off, tags, colon blocks, inline code,
  links and targets MUST look as they did before this feature.
- **FR-002**: No change in this feature MUST alter the text of the file;
  saving a buffer that was only viewed MUST produce an identical file.
- **FR-003**: In a list item, the underline of a link MUST start at the link's
  first visible character; the space between the bullet and the link MUST NOT
  be underlined.
- **FR-004**: The list layout of feature 025 (bullets, indentation, aligned
  continuation lines) MUST look the same after the fix in FR-003.
- **FR-005**: Link text MUST be drawn at the weight of the surrounding text,
  keeping its link colour and underline.
- **FR-006**: The leading colon and space of each colon block line MUST be
  hidden and replaced by a solid grey vertical line, unbroken across
  consecutive lines of the same block, including wrapped and empty lines.
- **FR-007**: Colon block text MUST be monospace, in the default text colour,
  without a background, and 1.1 times its current size.
- **FR-008**: Inline code MUST be monospace and orange, without a background,
  at the same size as colon block text.
- **FR-009**: Source blocks, tables and verbatim text (`=text=`) MUST look as
  they do in feature 025.
- **FR-010**: A tag the user set MUST show as lower-case muted grey text,
  without colons or box; several such tags MUST be joined by " · ".
- **FR-011**: The tags ATTACH and ARCHIVE MUST show as a grey icon each (a
  paperclip and an archive box); the list of tags with icons MUST be one
  place in the configuration that the user can extend.
- **FR-012**: Where an icon cannot be shown, the tag MUST show as text per
  FR-010.
- **FR-013**: Tag search, filtering, completion and agenda views MUST work on
  the real tags unchanged.
- **FR-014**: A link target the cursor is not on MUST show as a grey arrow
  alone, without its name or a box.
- **FR-015**: When the cursor is on a target, it MUST show the arrow and the
  name, and the name MUST be editable; when the cursor leaves, it MUST fold
  back.
- **FR-016**: Hovering the mouse over a folded target MUST show its name as a
  tooltip.
- **FR-017**: All colours MUST come from the active theme, as in feature 025;
  no literal colour values.
- **FR-018**: Opening a file in the document look MUST NOT become noticeably
  slower than it is after feature 025.

### Key Entities

- **Colon block**: consecutive lines starting with `:` followed by a space or
  the end of the line; Org's fixed-width example text.
- **Org's own tag**: a tag Org adds itself (ATTACH when a file is attached,
  ARCHIVE when a subtree is archived), as opposed to a tag the user types.
- **Link target**: `<<name>>` in the text, which internal links point to.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: In a list of 10 links, 0 underlines start before the first
  letter of the link text.
- **SC-002**: In a sample file, link text is set at the same weight as the
  prose in 100% of links.
- **SC-003**: In a colon block of 5 lines, 0 colons are visible and the left
  line has 0 gaps between rows.
- **SC-004**: Colon block and inline code text is at least 10% larger than
  before the change.
- **SC-005**: On a heading with tags, no tag has a filled background, and the
  heading text remains the largest and brightest element of the line.
- **SC-006**: A folded target takes no more than 2 character cells of width.
- **SC-007**: With the look off, a screenshot of the sample file is identical
  to one taken before the change.
- **SC-008**: Opening the user's largest Org file takes at most 1.1 times as
  long as after feature 025.
- **SC-009**: The ASCII, LaTeX and HTML exports of the sample file are the
  same as before the change (ignoring Org's random ids and export time).

## Assumptions

- The tags with icons are ATTACH and ARCHIVE, the ones Org sets itself, as
  named in the mockup. Export tags such as `noexport` and `ignore` are typed
  by the user and count as user tags.
- "A comfortable size" for colon block and inline code text is 1.1 times the
  current monospace size, as drawn in the mockup.
- The grey of the colon block line and of tags is a muted grey from the
  theme, as in the mockup frames.
- The tooltip on a target is a convenience; the cursor behaviour of User Story
  4 is the requirement.
- The graphical frame is the main target; a terminal frame needs to stay
  readable, not to match the mockup.
- The headless render harness used for feature 025 is reused to take
  screenshots for the visual checks.
