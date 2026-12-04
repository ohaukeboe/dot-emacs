---

description: "Task list for Org Detail Polish"
---

# Tasks: Org Detail Polish

**Input**: Design documents from `specs/026-org-detail-polish/`

**Prerequisites**: plan.md, spec.md, research.md, data-model.md,
contracts/ui.md, quickstart.md

**Tests**: ERT tests are included: the plan (R1, R7) and Principle III ask for
an evaluation-level guard on the underline fix and pins on the Org internals
used. Visual checks use the headless render harness of feature 025.

**Organization**: one phase per user story, in spec priority order. All code
goes in the "Document look" section of `workstation/emacs/config.org`
(edit with anchored edits, never the generated `.el`), and all ERT tests in
`workstation/emacs/config-test.el`.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: can run in parallel (different files, no dependency on open tasks)
- **[Story]**: the user story the task belongs to (US1–US4)

## Path Conventions

- `C` = `workstation/emacs/config.org`
- `T` = `workstation/emacs/config-test.el`
- `$S` = the session scratchpad directory `…/scratchpad/025/`, which holds
  `render.el`, `smoke3.el`, `extra3.el` and `sample.org` from feature 025

---

## Phase 1: Setup

**Purpose**: the sample file and a baseline to compare against.

- [X] T001 [P] Write the sample `$S/render-026.org` listed in quickstart.md
  "Prerequisites": a bulleted list of 3 links, a paragraph with a link and
  `~KanApnes~`, a 3-line colon block with one empty `:` line and one line
  longer than 90 columns, a colon block inside a list item, headings tagged
  `:ATTACH:`, `:ARCHIVE:hw:` and `:hw:fest:`, two list items starting with
  `<<qr-scanner>>` and `<<react-qr-scanner>>`, a source block and a table
- [X] T002 Render baselines with the current config: `$S/026-before-on.png`
  (look on) and `$S/026-before-off.png` (`RENDER_EVAL='(my/org-document-look-mode -1)'`)
  with `$S/render.el` and the weston headless command; record the open
  time of `config.org` with `$S/extra3.el` as the SC-008 baseline in tasks.md
  notes

---

## Phase 2: Foundational

**Purpose**: shared plumbing that several stories use.

- [X] T003 In C, Document look section: add `(defvar my/org-document-look-code-height 1.1)`
  with a docstring ("Height of inline code and colon blocks, relative to the
  monospace size"), and change `my/org-document-look--scale-text` so
  `org-code` is remapped to `:height (/ my/org-document-look-code-height scale)`
  instead of `(/ 1.0 scale)`; other fixed faces keep `(/ 1.0 scale)`
- [X] T004 In C, add a helper `my/org-document-look--remap (face &rest props)`
  (or extend `--scale-text`) that pushes a `face-remap-add-relative` cookie
  onto `my/org-document-look--remaps`, so every remap in this feature is
  removed when the look turns off (FR-001)

**Checkpoint**: look toggles on and off with no visible change yet except
code size; ERT still passes.

---

## Phase 3: User Story 1 - Links read as part of the prose (Priority: P1) 🎯 MVP

**Goal**: underline starts at the link text; links at prose weight.

**Independent Test**: quickstart.md scenario 1.

### Tests for User Story 1

- [X] T005 [P] [US1] In T, add `config-test-document-look-no-min-width`:
  `(config-test--org-section "Document look")` contains no `min-width`
  (research R1 guard)

### Implementation for User Story 1

- [X] T006 [US1] In C, `my/org-document-look--style-item`: drop the
  `(min-width ((,bullet . width)))` display on match 2..3; give match group 3
  (the whitespace after the bullet) `'display \`(space :align-to (,(+ indent bullet) . width))`;
  keep the bullet composition, the indentation display and the `wrap-prefix`
  `(space :width (C . width))` unchanged (data-model "List item padding")
- [X] T007 [US1] In C, in `my/org-document-look-mode` (via T004): remap
  `org-link` with `:weight 'normal` (research R2)
- [X] T008 [US1] Update the "List items" prose paragraph above the code in C
  so it describes `:align-to` instead of `min-width` padding, and why
  (the padding took the face of the following hidden `[[`)
- [X] T009 [US1] Render `$S/render-026.org` and `$S/render-test.org` /
  `$S/render-list.org` with the look on; read the PNGs: underlines start at
  the first letter, links not bold, nested and numbered items still align as
  in feature 025 (FR-004)

**Checkpoint**: US1 works alone.

---

## Phase 4: User Story 2 - Colon blocks and inline code fit the page (Priority: P1)

**Goal**: grey bar instead of colons; default-colour, larger text; inline code
orange without box.

**Independent Test**: quickstart.md scenarios 2 and 6.

### Tests for User Story 2

- [X] T010 [P] [US2] In T, add `config-test-org-element-fixed-width-regexp-pinned`:
  `(require 'org-element)`, then check that `org-element` still recognises
  `": x"` and `":"` lines as `fixed-width` (parse a temp Org buffer and
  check `(org-element-type (org-element-at-point))`), so a change in Org's
  syntax fails here

### Implementation for User Story 2

- [X] T011 [US2] In C, define two faces without literal colours:
  `my/org-document-look-bar` (`:inherit shadow :inverse-video t`) and
  `my/org-document-look-fixed-width` (empty spec; its foreground is set by a
  remap when the look turns on: `:foreground (face-foreground 'default nil t)`,
  research R3)
- [X] T012 [US2] In C, add `my/org-document-look--style-fixed-width` and a
  keyword in `my/org-document-look--keywords` matching
  `"^\\([ \t]*\\)\\(:\\)\\( \\|$\\)"`, applied only when
  `(org-element-type (org-element-at-point))` is `fixed-width`. It sets:
  `:` → `display (space :width (3))` with face `my/org-document-look-bar`;
  the following space (or an empty match at eol) → `display (space :width (9))`;
  the rest of the line → face `my/org-document-look-fixed-width` prepended;
  `wrap-prefix` from bol to eol → a string of the indentation plus a bar and a
  gap carrying the same display properties (data-model "Colon block line")
- [X] T013 [US2] In C, remap `org-code` while the look is on:
  `:background (face-background 'default nil t)` (research R4); source blocks
  keep `org-block`'s background (FR-009)
- [X] T014 [US2] Add `face` and `wrap-prefix` handling to
  `font-lock-extra-managed-props` if not already there, so turning the look
  off removes the bar display (check `display` is already managed by Org;
  else add it) in C `my/org-document-look--keywords` (on/off function)
- [X] T015 [US2] Render `$S/render-026.org` with the look on and with
  `olivetti-body-width` 60; read the PNGs: no colons, one unbroken bar per
  block including the empty and wrapped rows, bar at the item indentation in
  the list item, text default colour and larger, inline code orange without
  box, source block and table unchanged. If rows show gaps, record it and
  fix before going on (plan: unverified)
- [X] T016 [US2] Update the Document look prose in C: one paragraph on colon
  blocks and inline code (bar, colour, size, why `org-code` changes and
  `org-block` does not)

**Checkpoint**: US1 and US2 work.

---

## Phase 5: User Story 3 - Tags stay out of the way (Priority: P2)

**Goal**: user tags as quiet text, ATTACH/ARCHIVE as icons.

**Independent Test**: quickstart.md scenario 3.

### Tests for User Story 3

- [X] T017 [P] [US3] In T, add `config-test-org-modern-tag-off`: the
  "Org-modern" section contains `(org-modern-tag nil)`; and
  `config-test-document-look-tag-icons`: the Document look section defines
  `my/org-document-look-tag-icons` naming `"ATTACH"` and `"ARCHIVE"`
- [X] T018 [P] [US3] In T, add `config-test-org-tag-line-re-pinned`:
  `(require 'org)`; `org-tag-line-re` matches `"* Head :a:b:"` with group 1
  `":a:b:"` and group 2 `"a:b"`

### Implementation for User Story 3

- [X] T019 [US3] In C, "Org-modern" section: `(org-modern-tag t)` → `(org-modern-tag nil)`,
  and update that section's prose ("tags become labels" no longer holds)
- [X] T020 [US3] In C, add `(defvar my/org-document-look-tag-icons '(("ATTACH" . "nf-md-paperclip") ("ARCHIVE" . "nf-md-archive")))`
  with a docstring saying the user may extend it (FR-011)
- [X] T021 [US3] In C, add `my/org-document-look--tag-string (tags)` that
  turns group 2 into the display string: per tag, `(nerd-icons-mdicon NAME)`
  when the tag is in the icon list, `(display-graphic-p)` and the glyph is
  `char-displayable-p`, else `(downcase tag)`; joined by `" · "`; face
  `org-tag` on text parts (FR-010, FR-012). Require nerd-icons with
  `(require 'nerd-icons nil t)` and fall back to text when it is missing
- [X] T022 [US3] In C, add a keyword on `org-tag-line-re` to
  `my/org-document-look--keywords` putting that string as `display` on match
  group 1; add `org-tag` to `mixed-pitch-fixed-pitch-faces` in the
  mixed-pitch `:config`
- [X] T023 [US3] Render `$S/render-026.org`; read the PNG: paperclip,
  archive icon then "hw", "hw · fest", all grey, no boxes; in batch run
  `org-get-tags` on each heading and confirm the real tags (FR-013)

**Checkpoint**: US1–US3 work.

---

## Phase 6: User Story 4 - Link targets recede until needed (Priority: P3)

**Goal**: targets folded to `↪`, open under point, tooltip with the name.

**Independent Test**: quickstart.md scenario 4.

### Tests for User Story 4

- [X] T024 [P] [US4] In T, add `config-test-org-modern-internal-target-off`:
  the "Org-modern" section contains `(org-modern-internal-target nil)`

### Implementation for User Story 4

- [X] T025 [US4] In C, "Org-modern" section: add `(org-modern-internal-target nil)`
- [X] T026 [US4] In C, add `(defvar-local my/org-document-look--open-target nil)`
  holding the bounds `(BEG . END)` of the target under point, and a keyword
  on `"<<\\([^<>\n]+\\)>>"` that skips a match preceded by `<` (radio
  target) and puts `display "↪"`, `face shadow`, `help-echo NAME` and
  `my/org-target t` on the whole target, unless `(window-point)` of the
  selected window showing the buffer is within it (data-model "Link target")
- [X] T027 [US4] In C, add `my/org-document-look--reveal-target`, a
  buffer-local `post-command-hook` added and removed by the mode: find the
  target bounds at point (by the `my/org-target` property or by matching
  the regexp around point), compare with `my/org-document-look--open-target`,
  and when they differ `font-lock-flush` the old and new bounds and store the
  new ones (research R6)
- [X] T028 [US4] Add `help-echo` and `my/org-target` to
  `font-lock-extra-managed-props` in the keywords on/off function in C
- [X] T029 [US4] Batch check in `$S/smoke-026.el`: open the sample, enable the
  look, fontify; at a target the `display` is `"↪"`; set point inside, run
  the hook and fontify, the `display` is gone; move point out, run the hook,
  it is back. Render once with point on the first target and read the PNG

**Checkpoint**: all stories work.

---

## Phase 7: Polish & Cross-Cutting

- [X] T030 [P] Extend the "Document look" entry in `GLOSSARY.md` with
  **Colon block** and **Org's own tag** (definitions from spec Key Entities)
- [X] T031 Raw view: render `$S/render-026.org` with the look off and compare
  with `$S/026-before-off.png` (SC-007); they must match
- [X] T032 Run `$S/smoke3.el` (exports identical, SC-009) and `$S/extra3.el`
  (open time ≤ 1.1 × the T002 baseline, SC-008)
- [X] T033 Run the gates: `cd workstation/emacs && emacs -batch -l config-test.el -f ert-run-tests-batch-and-exit`,
  `nix fmt` (revert stray reformatting), `nix flake check`, and
  `nix build '.#homeConfigurations."oskar@x86_64-linux".activationPackage'`
- [X] T034 Add implementation notes and deviations to the end of this file,
  then stage C, T, `GLOSSARY.md` and `specs/026-org-detail-polish/`, leaving
  the user's unstaged `(org-startup-folded 'nofold)` hunk in C out (hash-object
  + update-index as in feature 025); show the screenshots to the user; do not
  commit until asked

---

## Dependencies & Execution Order

- Setup (T001–T002) → Foundational (T003–T004) → stories.
- US1 (T005–T009) and US2 (T010–T016) both edit the Document look section;
  do them one after the other, US1 first.
- US3 (T017–T023) and US4 (T024–T029) each also touch the "Org-modern"
  section; run in order after US2.
- Polish after all stories.

### Within each story

Tests first (they fail before the change where they assert new config),
then implementation, then the render check.

### Parallel opportunities

- T001 alongside T003/T004 (different files).
- All ERT tasks (T005, T010, T017, T018, T024) touch only T and can be
  written together, before the config edits.
- T030 (GLOSSARY.md) anytime.

## Parallel Example: tests for all stories

```text
T005 config-test-document-look-no-min-width
T010 config-test-org-element-fixed-width-regexp-pinned
T017 config-test-org-modern-tag-off / -tag-icons
T018 config-test-org-tag-line-re-pinned
T024 config-test-org-modern-internal-target-off
```

## Implementation Strategy

### MVP

Phases 1–3: the underline fix and link weight. Smallest change, removes the
visible defect.

### Incremental delivery

US2 next (same priority, most visible), then US3, then US4. Each ends with a
render the user can look at.

---

## Implementation notes (2026-12-04)

- **T002 baseline**: `config.org` open time 0.068 s raw, 0.072 s with the
  look (1.06×). After: 0.073 s / 0.078 s (1.06×; 1.08× the old look's
  time), within SC-008.
- **T004**: no separate helper; every new remap is pushed onto
  `my/org-document-look--remaps` in `--scale-text`, which already removes
  them when the look turns off.
- **T009, T015, T023, T029 renders**: `$S/026-after-top.png`,
  `026-after-bot.png`, `026-after-narrow.png` (column 60),
  `026-after-target.png` (cursor on the first target), `026-list.png`
  (nested and numbered items unchanged). Batch checks in `$S/smoke-026.el`.
  Colon block bars join without gaps, on empty and wrapped rows too: the
  open question in plan.md is settled.
- **T031**: `026-after-off.png` is byte-identical to `026-before-off.png`.
- **T032**: ASCII, LaTeX and HTML exports identical with the look on and off.
- **Deviation (US3)**: Org pads tags out to a column, which put them at the
  right edge and let them wrap in a narrow column. The look now also shows
  the whitespace before a tag group as a 3-column gap, so tags sit right
  after the heading, as in the mockup. Thin spaces around " · " were tried
  to stop wrapping inside the group and dropped: Emacs marks them with
  `nobreak-char-display`.
- **Deviation (US4)**: the `↪` display string inherited the target's
  underline from the text it covers; its face now sets `:underline nil`.
- **Icons in batch**: without a graphical frame, ATTACH and ARCHIVE show as
  "attach" and "archive" (FR-012), as the smoke test shows.
