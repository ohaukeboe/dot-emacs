---

description: "Task list for the Org document look"
---

# Tasks: Org Document Look

**Input**: Design documents from `specs/025-org-document-look/`

**Prerequisites**: [plan.md](plan.md), [spec.md](spec.md), [research.md](research.md),
[data-model.md](data-model.md), [contracts/ui.md](contracts/ui.md), [quickstart.md](quickstart.md)

**Tests**: ERT tests are included because plan.md (R10) asks for them. They
live in `workstation/emacs/config-test.el`, read `config.org` as text and
never load it. Run them with
`cd workstation/emacs && emacs -batch -l config-test.el -f ert-run-tests-batch-and-exit`.

**Organization**: Tasks are grouped by user story. Almost all code goes into
one file, `workstation/emacs/config.org`, so few tasks can run in parallel.
Edit the `.org` file only, never a tangled `.el` (constitution IV).

## Format: `[ID] [P?] [Story] Description`

- **[P]**: can run in parallel (different files, no dependencies)
- **[Story]**: the user story from spec.md (US1–US5)

## Path Conventions

- Emacs config: `workstation/emacs/config.org`, sections `*** Org`
  (around line 2880), `*** Org-modern` (around line 3145), `*** SVG tag`
  (directly after Org-modern).
- Tests: `workstation/emacs/config-test.el`.
- Glossary: `GLOSSARY.md`, section `### Emacs / …`.

---

## Phase 1: Setup

**Purpose**: Baselines that later phases compare against.

- [X] T001 Record baselines before any edit, outside the repo, in `$TMPDIR/025-baseline/`: create `sample.org` as described under "Prerequisites" in specs/025-org-document-look/quickstart.md; export it to HTML and LaTeX with `emacs -batch sample.org -f org-html-export-to-html` and `-f org-latex-export-to-latex`; and record the median of three `(benchmark-run 1 (find-file "workstation/emacs/config.org"))` runs in the running Emacs (quickstart steps 8 and 9, "before" half)
- [X] T002 [P] Check the installed org-modern 20261116.739 docstrings of `org-modern-block-name` and `org-modern-keyword` (in the store path of `org-modern.el` under the emacs-packages-deps elpa directory) and confirm that the values `'((t . ("" . "")))` and `'(("title" . "") (t . t))` from research.md R6 are valid; write the corrected values into research.md R6 if they are not, in specs/025-org-document-look/research.md
- [X] T003 [P] Check the org-tidy 20241212.28 source for a command that untidies only the drawer at point; record the answer under R5 in specs/025-org-document-look/research.md and in contracts/ui.md (drop the `my/org-tidy-drawer-at-point` row if org-tidy has such a command, and name it instead)

---

## Phase 2: Foundational (blocks all stories)

**Purpose**: The single switch that every story hangs its behaviour on, and the removal of `org-indent-mode`.

- [X] T004 Write a failing ERT test `config-test-org-document-look-hook` in workstation/emacs/config-test.el: `config.org` must contain a `define-minor-mode my/org-document-look-mode` form and a hook entry `(org-mode . my/org-document-look-mode)`
- [X] T005 Write a failing ERT test `config-test-org-no-indent` in workstation/emacs/config-test.el: `config.org` sets `(org-startup-indented nil)` and no longer sets `org-indent-indentation-per-level`
- [X] T006 In the `*** Org` `:custom` list of workstation/emacs/config.org, replace `(org-startup-indented t)` with `(org-startup-indented nil)` and delete `(org-indent-indentation-per-level 0)` (research.md R3)
- [X] T007 In workstation/emacs/config.org, rewrite the prose under `*** Org-modern`: delete the paragraph about overriding two org-modern functions for `org-indent-mode`, and say that org-indent is off so org-modern's star hiding and block fringes work
- [X] T008 In workstation/emacs/config.org, add a new heading `*** Document look` after `*** SVG tag` with one paragraph of prose (what the document look is, `C-c t v` to switch it off in a buffer) and an elisp block defining the buffer-local minor mode `my/org-document-look-mode` (per data-model.md: on enables, off disables, in this buffer only: `org-modern-mode`, `svg-tag-mode`; later stories add `org-num-mode`, `mixed-pitch-mode`, `org-tidy-mode`), add it to `org-mode-hook`, and bind `C-c t v` to it in `org-mode-map`
- [X] T009 In workstation/emacs/config.org, remove `:hook (org-mode . org-modern-mode)` from `use-package org-modern` and `:hook (org-mode . svg-tag-mode)` from `use-package svg-tag-mode` (add `:defer t` or `:commands` so both still load), since the document-look mode now switches them (research.md R8)
- [X] T010 Run the ERT suite and `nix build '.#homeConfigurations."oskar@x86_64-linux".activationPackage'`; T004 and T005 pass and the build succeeds

**Checkpoint**: Org buffers open with org-modern and svg-tag as before, but through one switch.

---

## Phase 3: User Story 1 – Read an Org file as a document (P1) 🎯 MVP

**Goal**: numbered sections, one heading colour, sans prose, hidden title keyword.

**Independent test**: quickstart.md step 2 on `sample.org`: no stars, no `#+title:`, numbers `1`, `1.1`, `1.1.1`, UNNUMBERED heading has none, headings one colour, prose in Oslo Sans.

### Tests for US1

- [X] T011 [US1] Write failing ERT test `config-test-org-level-faces` in workstation/emacs/config-test.el: no `org-level-N` spec in `config.org` inherits `outline-N`, and `org-level-1`, `org-level-2` and `org-level-3` heights are 1.4, 1.15 and 1.0
- [X] T012 [US1] Write failing ERT test `config-test-org-document-look-no-literal-colours` in workstation/emacs/config-test.el: the text of the `*** Document look` section contains no `#[0-9a-fA-F]{6}` colour (FR-016)

### Implementation for US1

- [X] T013 [US1] In the `*** Org` `:custom-face` list of workstation/emacs/config.org, change `org-level-1` to `(:inherit bold :height 1.4)`, `org-level-2` to `(:inherit bold :height 1.15)` and `org-level-3`…`org-level-8` to `(:inherit bold :height 1.0)`; set `org-document-title` to `(:height 1.8)`; add `org-meta-line` and `org-document-info-keyword` at `(:height 0.85)` (contracts/ui.md, Faces)
- [X] T014 [US1] In `use-package org-modern` in workstation/emacs/config.org, set `(org-modern-star nil)`, `(org-modern-hide-stars t)` and `(org-modern-keyword '(("title" . "") (t . t)))` (or the value T002 confirmed)
- [X] T015 [US1] In the `*** Document look` block of workstation/emacs/config.org, configure `org-num` (`org-num-skip-unnumbered` t, `org-num-skip-commented` t, `org-num-skip-footnotes` t, `org-num-max-level` nil, `org-num-face` inheriting `shadow`) and make the mode turn `org-num-mode` on and off (research.md R1)
- [X] T016 [US1] In the `*** Document look` block of workstation/emacs/config.org, add `(use-package mixed-pitch :ensure t)` with `mixed-pitch-set-height` nil, append `org-modern-tag`, `org-modern-label`, `org-modern-todo`, `org-modern-done`, `org-modern-date-active`, `org-modern-date-inactive` and `org-num-face` to `mixed-pitch-fixed-pitch-faces`, and make the mode turn `mixed-pitch-mode` on and off (research.md R2)
- [X] T017 [US1] In the `*** Document look` block of workstation/emacs/config.org, set the `variable-pitch` face family to "Oslo Sans" when `font-exists-p` finds it, otherwise "Noto Sans"; do it on `after-make-frame-functions` as well, the way `my/org-set-latex-scale` handles daemon start
- [ ] T018 [US1] Run the ERT suite (T011, T012 pass), rebuild the home configuration, and walk through quickstart.md step 2 on `sample.org`; compare with option C of the mockup

**Checkpoint**: US1 is the MVP; the file reads as a document.

---

## Phase 4: User Story 2 – Keep exact-width content exact (P1)

**Goal**: tables, blocks, inline code stay monospace and aligned; blocks get a language header.

**Independent test**: quickstart.md steps 3 and 4.

- [X] T019 [US2] Write failing ERT test `config-test-mixed-pitch-keeps-org-mono` in workstation/emacs/config-test.el: `config.org` does not remove `org-table`, `org-block`, `org-code` or `org-verbatim` from `mixed-pitch-fixed-pitch-faces` (no `delete`/`remove` of them, no `setq` that replaces the list)
- [X] T020 [US2] In `use-package org-modern` in workstation/emacs/config.org, set `(org-modern-table t)` and `(org-modern-block-name '((t . ("" . ""))))` (or the value T002 confirmed) and leave `org-modern-block-fringe` at its default (research.md R6, R7)
- [X] T021 [US2] In the `*** Org` `:custom-face` list of workstation/emacs/config.org, add `org-block-begin-line` at `(:height 0.8)`; keep the `org-block` `#252525` override unchanged
- [ ] T022 [US2] Run the ERT suite, rebuild, and walk through quickstart.md steps 3 and 4: begin line shows only the language, end line empty, `C-c C-c` runs the block, table re-aligns; scroll `workstation/emacs/config.org` and check every table and block (SC-004)

---

## Phase 5: User Story 3 – Task state and tags at a glance (P2)

**Goal**: TODO/WAIT as yellow labels, DONE/CANCELED dim, tags outlined.

**Independent test**: quickstart.md step 5.

- [X] T023 [US3] In `use-package org-modern` in workstation/emacs/config.org, set `(org-modern-todo t)`, `(org-modern-tag t)` and `(org-modern-todo-faces '(("TODO" :inherit (warning org-modern-label) :inverse-video t) ("WAIT" :inherit (warning org-modern-label) :inverse-video t)))`; keep `org-modern-priority` nil and `org-modern-timestamp` nil so svg-tag-mode still draws them (research.md R4)
- [ ] T024 [US3] Rebuild and walk through quickstart.md step 5: `C-c C-t` cycles TODO → WAIT → DONE → CANCELED and the label updates at once; DONE heading text is dim

---

## Phase 6: User Story 4 – Hide metadata until needed (P2)

**Goal**: drawers collapse to a dim marker; expandable; property commands unaffected.

**Independent test**: quickstart.md step 6.

- [X] T025 [US4] In the `*** Document look` block of workstation/emacs/config.org, add `(use-package org-tidy :ensure t)` with `org-tidy-properties-style` `'inline`, `org-tidy-general-drawer-flag` t and `org-tidy-protect-overlay` t; make the org-tidy marker face inherit `shadow`; make the mode turn `org-tidy-mode` on and off (research.md R5)
- [X] T026 [US4] In workstation/emacs/config.org, bind `C-c t p` to `org-tidy-toggle` in `org-mode-map`, and, only if T003 found no per-drawer command, add `my/org-tidy-drawer-at-point` that deletes the org-tidy overlay covering the drawer at point (contracts/ui.md)
- [ ] T027 [US4] Rebuild and walk through quickstart.md step 6: drawers open folded, `TAB` expands and collapses one; `C-c C-x p` sets a property while collapsed; org-capture of a Note (template `n`, which writes `:PROPERTIES:`) still works

---

## Phase 7: User Story 5 – Switch back to the raw view (P3)

**Goal**: `C-c t v` gives raw Org in one buffer only.

**Independent test**: quickstart.md step 7.

- [X] T028 [US5] Check that turning `my/org-document-look-mode` off in workstation/emacs/config.org disables all five sub-modes (`org-modern-mode`, `org-num-mode`, `mixed-pitch-mode`, `org-tidy-mode`, `svg-tag-mode`) and that turning it on again restores them without reopening the file; fix the mode body if not
- [X] T029 [US5] Walk through quickstart.md step 7 with two Org buffers open (SC-007)

---

## Phase 8: Polish & Cross-Cutting

- [X] T030 [P] Add a "Document look" entry to a `### Emacs / Org` section in GLOSSARY.md: the per-buffer display state of an Org buffer (numbered sections, sans prose, labels, collapsed drawers), switched with `C-c t v`; reference `specs/025-org-document-look`
- [ ] T031 Run quickstart.md steps 8–11 in the rebuilt Emacs: export `$TMPDIR/025-baseline/sample.org` again and `cmp` with the T001 output (SC-006); time opening `workstation/emacs/config.org` against the T001 median, at most 1.2× (SC-005); `emacsclient -t` on `sample.org` shows no errors (FR-015); `M-x org-present` and back works
- [X] T032 Run `nix fmt` (revert unrelated churn), `nix flake check`, the ERT suite and `nix build '.#homeConfigurations."oskar@x86_64-linux".activationPackage'`; all pass
- [X] T033 Tick the finished items above as `[X]` in specs/025-org-document-look/tasks.md, and stage `workstation/emacs/config.org`, `workstation/emacs/config-test.el`, `GLOSSARY.md` and `specs/025-org-document-look/` for the user's review (do not commit)

---

## Dependencies & Execution Order

- **Phase 1** (T001–T003): T001 first, before any edit. T002 and T003 run in parallel with each other.
- **Phase 2** (T004–T010): needs Phase 1. Blocks every story.
- **US1** (T011–T018): needs Phase 2. MVP.
- **US2** (T019–T022): needs Phase 2; uses `mixed-pitch` from T016, so do it after US1.
- **US3** (T023–T024): needs Phase 2 only.
- **US4** (T025–T027): needs Phase 2 and T003.
- **US5** (T028–T029): needs every sub-mode added, so after US1, US3 and US4.
- **Polish** (T030–T033): after all stories. T030 can run any time.

All of US1–US5 edit `config.org`, so they are sequential in practice even where the logic is independent.

## Parallel Opportunities

- T002 ∥ T003 (read-only research in different sections of research.md; edit one after the other).
- T030 (GLOSSARY.md) ∥ any task that edits config.org.
- Within a story, writing the ERT test (config-test.el) ∥ editing config.org, e.g. T011 ∥ T013.

## Implementation Strategy

1. Phase 1 and Phase 2, then US1. Stop and judge it against the mockup: this is the MVP, and the point where the look is decided.
2. US2 next, since sans prose without monospace tables is not usable day to day.
3. US3 and US4 in any order.
4. US5, then Polish.

## Implementation notes (2026-12-04)

- **Batch smoke test** (built emacs, `-batch`, sections Org-modern, SVG tag
  and Document look evaluated from `config.org`, sample file as in
  quickstart.md): numbers `1`, `1.1`, `1.1.1`, `1.1.2`, `2`, UNNUMBERED
  heading skipped; `#+title:` and `#+begin_src` display as empty; three
  drawers tidied, `my/org-tidy-drawer-at-point` opens one; turning the look
  off clears every overlay and sub-mode, on again restores them; a second Org
  buffer keeps the look. ASCII, LaTeX and HTML export identical with the look
  on and off (HTML after masking Org's random `orgXXXXXXX` ids).
- **T001** was done in batch instead of the running Emacs (its socket is
  hidden from the agent sandbox): export identity is compared on/off in the
  same build, and load time against the old look (org-indent + org-modern).
- **SC-005 not met in batch**: opening `config.org` takes 0.106–0.115 s with
  the look against 0.066–0.071 s with the old look (about 1.6×). Almost all of
  it is `org-tidy-mode` (0.038 s), which parses the whole buffer, and does so
  again on every save. Batch skips redisplay, so the ratio in a GUI frame is
  lower; T031 has to measure it there.
- **Deviation**: `org-num-face` is a variable, not a face; it stays nil so
  numbers take their heading's size (research.md R1).
- **Deviation**: svg-tag-mode signals "Window system frame should be used" when
  fontifying without a window system, so the look enables it only on a
  graphical frame (research.md R9).
- **Still open, need a GUI frame**: T018, T022, T024, T027 (visual
  walkthroughs), T031 (GUI timing, terminal frame, org-present).
- **Change 2026-12-04**: org-tidy removed at the user's request after the
  timing above (T025, T026 reverted; T027 now checks Org's own drawer
  folding). Without it, opening `config.org` takes 0.070 s against 0.066 s
  with the old look (1.05×). Batch smoke test re-run: numbers, folded
  drawers, on/off and buffer independence as before; ASCII and LaTeX export
  identical on/off. HTML differs only in Org's random ids and export time,
  which also differ between two exports with the look unchanged.
- **Change 2026-12-04 (after first GUI look)**: prose looked much smaller
  than RobotoMono, so the look scales `default` by
  `my/org-document-look-text-height` (1.2) and scales every mixed-pitch
  fixed face back by 1/1.2. Wrapped list items misaligned: Org's adaptive
  fill gives continuation lines a prefix of plain spaces, narrower than
  `• ` in a proportional face. The look now turns that prefix into a
  column count (filter-return advice on `visual-wrap--content-prefix`,
  pinned by an ERT test), so visual-wrap pads the bullet with `min-width`
  and aligns continuations with `:align-to`. `min-width` does not work on
  text replaced by a display string, so bullets are now compositions drawn
  by the look and `org-modern-list` is nil. Batch check: bullet has a
  composition and `(min-width ((2 . width)))`, wrap prefix
  `(space :align-to (2 . width))`; open time 1.07× the old look.

- **Change 2026-12-04 (second GUI look, headless renders)**: headings and
  the title were indented and table columns shifted. Cause: visual-wrap
  takes heading stars, `#+` keywords and table bars for an adaptive-fill
  prefix and pads them with `min-width`, though org-modern hides or
  narrows them. The look now switches visual-wrap off in its buffers
  (around advice on `visual-wrap-prefix-function`, pinned by an ERT test)
  and lays out list items itself: indentation and bullet take whole
  columns, continuation lines get a `wrap-prefix` of the same width.
  Numbered items are aligned the same way. A font-lock keyword hides the
  space after `#+title:`. Section numbers use `my/org-num-format`, whose
  face ends in `default`, so the TODO label no longer paints them.
  olivetti widened its body by the 1.2 text scale (it reads a `:height`
  on `default` as `text-scale-mode`), which removed the side margins; the
  look divides `olivetti-body-width` by the scale. Checked with headless
  weston renders of a sample (headings, lists at three levels, numbered
  item, table, TODO and DONE) with the look on and off, and in a narrow
  column. Batch smoke test and exports unchanged; open time 1.02×.
