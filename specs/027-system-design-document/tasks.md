# Tasks: System Design Document

**Input**: Design documents from `/specs/027-system-design-document/`

**Prerequisites**: plan.md, spec.md, research.md, data-model.md,
contracts/document-format.md, contracts/open-design-doc-tool.md,
contracts/emacs-commands.md, contracts/skill.md, quickstart.md

**Tests**: ERT tests are included and written first, as is the repo's practice
for `workstation/emacs/packages/*.el`. The skill, the `config.org` wiring and
real rendering have no suite and are verified with `quickstart.md`.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: Can run in parallel (different files, no dependencies)
- **[Story]**: US1 = brief to document, US2 = reads well in Emacs,
  US3 = alternatives, US4 = refine in the document, US5 = hand off to SDD

## Path Conventions

- Package: `workstation/emacs/packages/design-doc.el`, suite
  `design-doc-test.el` beside it, run with `nix build .#test-design-doc -L`
- Wiring and prose: `workstation/emacs/config.org`. Edit the `.org`, never
  generated `.el`.
- Skill: `workstation/agents/skills/design-document/` (`SKILL.md`,
  `features.org`, `template.org`). `./skills` is linked whole; no
  registration in `skills.nix`.
- `design-doc.el` requires Org only. It must not name Claude, a skill, or
  require claude-code-ide, claude-review or magit-review. Agent text and the
  send function are set from `config.org`.
- Rule ids (F1–F5, D1–D7, B1–B7, T1–T3, P1) are those of
  `contracts/document-format.md`. Every error line is `<place>: <problem>`.
- In the suite, Babel executors are stubbed (`cl-letf` on
  `org-babel-execute:<lang>`): a stub writes the `:file` or signals.
- The flake sees only git-tracked files: `git add` new files before
  `nix build`. Run `nix fmt` and revert unrelated churn.
- Build order differs from priority order: US2 is built before US1 (plan,
  "Delivery order").

---

## Phase 1: Setup

- [X] T001 Create `workstation/emacs/packages/design-doc.el` (lexical-binding header, `Package-Requires: ((emacs "30.1") (org "9.7"))`, a Commentary that states the two execution places of research R6, `(require 'org)`, `(provide 'design-doc)`) and `workstation/emacs/packages/design-doc-test.el` with one passing smoke test that loads the package.
- [X] T002 Create `tests/design-doc.nix` modelled on `tests/ob-html.nix` (batch Emacs, no extra packages; header comment with `nix build .#test-design-doc -L`, when to run it, and why it is a package and not a check) and add `test-design-doc` to `packages` in `flake.nix` beside `test-ob-html`, with the same comment form. `git add` the new files; `nix build .#test-design-doc -L` passes.
- [X] T003 [P] Verify the LaTeX fragment check of research R9 in the agent sandbox: write an Org file with one valid fragment (`\\( a^2 + b^2 \\)`) and one invalid, and find a way for batch Emacs to compile each with tectonic and get the first error line (try `org-latex-preview-cache-images` or a direct tectonic call with the document's preview preamble). Record the working method, or "impractical: fragments are reported as unchecked", as V6 under "Verified" in `specs/027-system-design-document/research.md`. T021 follows the result.

---

## Phase 2: Foundational (parser and error format)

**Purpose**: everything every story reads the document through.

- [X] T004 Write failing tests in `workstation/emacs/packages/design-doc-test.el` for the parser: on a fixture string built from the skeleton of `contracts/document-format.md`, `design-doc--sections` returns the top-level headings with `CUSTOM_ID`, position and `ASSUMES` pairs; `design-doc--decisions` returns each second-level heading under `decisions` with id, state (`OPEN`, `DECIDED`, `MOOT`), properties `RECOMMENDED`, `CHOSEN`, `DECIDED`, `DEPENDS`, its options (child headings titled `<letter>: <name>`) and whether "Comparison", "Recommendation", "Outcome" exist; `design-doc--blocks` returns each source block with language, name, header arguments (file-level `header-args` properties merged) and line; `design-doc--remarks` returns each `remark` special block with position and first line.
- [X] T005 Implement the parser of T004 in `workstation/emacs/packages/design-doc.el` on `org-element`, plus `design-doc--place` (a heading's `CUSTOM_ID`, else a block's name, else `line N`) and `design-doc--error` (formats `<place>: <problem>`). Parse `ASSUMES` and `DEPENDS` as space-separated `dN=X` or `dN`. Tests of T004 pass.
- [X] T006 Define in `workstation/emacs/packages/design-doc.el` the constants `design-doc-drawn-languages` (`("mermaid" "plantuml" "dot" "html")`) and `design-doc-drawn-header-args` (`:file :width :height :exports :results :eval :fold`, plus `:theme` for mermaid) with `defconst`, and the options `design-doc-max-table-width` (90) and `design-doc-fold-lines` (40). Add a test that the two constants are not `custom-variable-p`.

**Checkpoint**: a design document can be read into structures; nothing is validated yet.

---

## Phase 3: User Story 2 - The document reads well in the user's Emacs (Priority: P1)

**Goal**: A valid document opens with every diagram drawn in theme colours; an invalid one comes back as error lines. Code runs only in the sandbox.

**Independent Test**: quickstart sections 2 and 4.

### Tests for User Story 2

- [X] T007 [P] [US2] Write failing tests in `workstation/emacs/packages/design-doc-test.el` for file rules F1–F5 and text rules T1, T3: one fixture per rule that breaks only it, asserting the exact error line (e.g. `storage: table row is 104 columns wide (limit 90)`), and one fixture that passes all. F2 required sections and order: `brief`, `goal`, `index`, `overview`, `decisions`, `assumptions`, `features`, `sources` required; `flows`, `data`, `storage`, `interfaces`, `risks`, `log` optional; order as in `data-model.md`. Also: `brief` without `:VISIBILITY: folded` fails F2; a fixture with `#+DESIGN_DOC: sample` and no sections passes, and still fails T1 on a wide table.
- [X] T008 [P] [US2] Write failing tests in `workstation/emacs/packages/design-doc-test.el` for block rules B1–B3, B5–B7 and T2: a drawn block without `#+name:` or with `:file` outside `img/` or containing `..`; duplicate names; `:cmdline`, `:var`, `:dir` on each drawn language (`line N: header argument :cmdline is not allowed on a plantuml block`); a `#+HEADER:` line and a `header-args` property that add one; PlantUML source with `!include`, `!import`, `!theme x from`; dot source with `image=` or `imagepath=`; a 41-line block without `:fold yes`; a python block with `:eval yes` and no result (`<name>: :eval yes but no result; run design-doc-run first`); a python block with `:eval yes` and `:var`, `:dir`, any language: no error (B6: not limited); a cell `#ERROR`. These cover FR-038; T011 covers FR-036 and FR-037.
- [X] T009 [P] [US2] Write failing tests in `workstation/emacs/packages/design-doc-test.el` for rendering: with stub executors, `design-doc--render` executes each mermaid, plantuml and dot block whose image is missing or whose stamp differs, and no other language even when marked `:eval yes`; a second call with unchanged source executes nothing; changing the source, a header argument or the theme colours (bind `design-doc--theme-colours`) executes that block again; a stub that signals yields `<name>: <first error line>` (B4) and leaves other images; an `html` block without a result is executed once; tables are never recalculated by `design-doc--render` (a Lisp formula with a side effect does not run).
- [X] T010 [P] [US2] Write failing tests in `workstation/emacs/packages/design-doc-test.el` for `design-doc-open`: returns `(unsaved . PATH)` when a buffer visiting the file is modified and changes nothing; `(errors . LINES)` on a rule failure without rendering or writing; on success saves the file and returns `(ok . "N diagrams, N open decisions, N remarks")`; refuses a path that is not `*.org`; visits the file with `enable-local-variables` nil (a fixture with an `eval:` local variable does not run it and is error F4).
- [X] T011 [P] [US2] Write failing tests in `workstation/emacs/packages/design-doc-test.el` for `design-doc-batch-run` internals (`design-doc--run`): executes every block with `:eval yes` whose language is not drawn, in document order, with `default-directory` the document's directory (use `emacs-lisp` blocks as the code language); skips blocks without `:eval yes` and all drawn languages; recalculates tables, a Lisp formula included; saves; returns `Ran N blocks, N tables, N fragments`, or error lines when a block signals; signals a refusal when `design-doc--sandboxed-p` is nil (stub it both ways). Also: a block in a language with no `ob-<language>` library yields `<place>: no Babel support for <language>` and the run goes on; `ob-<language>` is loaded on demand (assert with a language not yet loaded).

### Implementation for User Story 2

- [X] T012 [US2] Implement `design-doc-validate` in `workstation/emacs/packages/design-doc.el` for rules F1–F5, T1, T3: returns error lines for the current buffer, in document order. Tests of T007 pass. With `#+DESIGN_DOC: sample` apply only F1, F4, F5 and the block, table and text rules.
- [X] T013 [US2] Add block and table rules B1–B3, B5–B7, T2 to `design-doc-validate` in `workstation/emacs/packages/design-doc.el`. Tests of T008 pass.
- [X] T014 [US2] Implement theming in `workstation/emacs/packages/design-doc.el`: `design-doc--theme-colours` returns background and foreground of `default` and foreground of `shadow` as `#rrggbb`; `design-doc--plantuml-args` and `design-doc--dot-args` return the command-line arguments of research R3 (PlantUML `-tsvg -SbackgroundColor=transparent -SdefaultFontColor=<fg> -SarrowColor=<fg> -SarrowFontColor=<fg> -Sshadowing=false` and, for component, database, actor, note, participant, class, rectangle, node, `-S<e>BackgroundColor=<bg> -S<e>BorderColor=<border>`; Graphviz `-Tsvg -Gbgcolor=transparent -Gfontcolor=<fg> -Ncolor=<border> -Nfontcolor=<fg> -Ecolor=<fg> -Efontcolor=<fg>`). `design-doc-mode` sets `org-babel-default-header-args:plantuml` and `org-babel-default-header-args:dot` buffer-locally (`:cmdline`), and refreshes them before each render, so a block the user executes by hand is themed too; a block's own header arguments stay limited by B2. Unit-test the argument lists.
- [X] T015 [US2] Implement `design-doc--render` and the stamp cache in `workstation/emacs/packages/design-doc.el`: stamps in `(expand-file-name "design-doc/" (xdg-cache-home))`, file `<sha1 of the document's true path>.eld`, an alist from image path to `sha1` of source, header arguments and `design-doc--theme-colours`; create `img/`; execute stale drawn blocks with `org-babel-execute-src-block` inside `condition-case`; execute `html` blocks that have no result. Tests of T009 pass.
- [X] T016 [US2] Implement `design-doc-open` (PATH &optional SHOW) in `workstation/emacs/packages/design-doc.el` following the eight steps of `contracts/open-design-doc-tool.md`: unsaved check, visit or `revert-buffer` with `enable-local-variables` nil, validate, render, save when changed, and with SHOW display the buffer with `display-buffer` in a window that is not a side window, moving point to the top only on first display. Tests of T010 pass.
- [X] T017 [US2] Implement `design-doc--run` and the command-line entry `design-doc-batch-run` in `workstation/emacs/packages/design-doc.el`: read the path from `command-line-args-left`; `design-doc--sandboxed-p` is non-nil when creating a file in `$HOME` fails (the test `agent-sandbox-probe` uses in `workstation/agents/sandbox.nix`; remove the file if it was created); refuse with exit 2 and one line when not sandboxed; set `org-confirm-babel-evaluate` nil; `(require (intern (concat "ob-" lang)) nil t)` for each language met and report a language without `org-babel-execute:<lang>` as an error line; execute, recalculate (`org-table-recalculate-buffer-tables`), save; print the summary and exit 0, or error lines and exit 1. Tests of T011 pass.
- [X] T018 [US2] Create `workstation/agents/design-doc.nix` with a `writeShellApplication` `design-doc-run` that runs `${config.programs.emacs.finalPackage}/bin/emacs --batch -l ${../emacs/packages/design-doc.el} -f design-doc-batch-run "$@"` (as `format-on-edit.nix` names Emacs), add it to `home.packages`, and import the file in `workstation/agents/default.nix` beside `./format-on-edit.nix`. `git add` it; `nix build '.#homeConfigurations."oskar@x86_64-linux".activationPackage'` passes.
- [X] T019 [US2] Implement `design-doc-mode` in `workstation/emacs/packages/design-doc.el`: a buffer-local minor mode with `design-doc-mode-map`; `design-doc-maybe-enable` for `org-mode-hook`, which turns it on when `#+DESIGN_DOC:` is among the buffer's keywords; faces `design-doc-open`, `design-doc-decided`, `design-doc-moot` applied through a buffer-local `org-todo-keyword-faces`; a face and a left bar for `remark` blocks (font-lock on `#+begin_remark` … `#+end_remark`); on enable, when `design-doc-rerender-on-theme-change` (option, default t) and a stamp was made under other colours, render stale blocks from an idle timer, one block per tick. Disabling removes all of it. Commands `design-doc-render` (all drawn blocks, ignoring stamps) and `design-doc-check` (run `design-doc-validate`, show the lines in the echo area or a `*design-doc*` buffer). Test enabling by keyword and that disabling restores `org-todo-keyword-faces`. Also test that enabling the mode and `design-doc-open` with SHOW do not signal when `display-graphic-p` is nil (batch): diagrams then show as links.
- [X] T020 [US2] Wire into `workstation/emacs/config.org`: add `(dot . t)` to Babel in the "Dot" section; a new section "Design documents" after "Live HTML" with prose (what it is, the two execution places, the keys) and `(use-package design-doc :after org :demand t :hook (org-mode . design-doc-maybe-enable))`; register the MCP tool `open_design_doc` with `claude-code-ide-make-tool` beside `open_walkthrough` (args `path` string, `show` boolean optional; the function resolves the session's project directory as `open_walkthrough` does, refuses a path outside it, calls `design-doc-open` and returns `Opened <path>: <summary>`, `Checked <path>: <summary>`, `Not checked: <path> has unsaved changes in Emacs`, or the error lines joined by newlines; the description states those results).
- [X] T021 [US2] Add the LaTeX fragment check to `design-doc--run` in `workstation/emacs/packages/design-doc.el` by the method T003 recorded, with a test using a stubbed compiler; if T003 found it impractical, count the fragments and make the summary read `N fragments unchecked`.
- [X] T022 [P] [US2] Write `workstation/agents/skills/design-document/features.org`, marked `#+DESIGN_DOC: sample` (with the `#+TODO:` line and the five `header-args` properties of the skeleton) whose sections are the display features of research R7, one heading each with: what it is for in a design document, how it is written, limits, a working example. Features: Mermaid flowchart, sequence, state and ER; PlantUML component, class and deployment; Graphviz dot; a source block with `:fold yes`; an executed Python block (`:eval yes :results output`) and one that writes a plot to `img/`; a table with a Calc formula and one with a Lisp formula; LaTeX inline and display; an `html` block as an interface sketch (`:width 640 :height 360`); internal links and `CUSTOM_ID`; `:VISIBILITY: folded`; footnotes for sources. State for each drawn language that `:file img/<name>.svg`, `:width` at most 700 and no other header arguments are allowed. Tables at most 90 columns.
- [X] T023 [P] [US2] Add one line to each of the sections "Dot", "PlantUML", "Mermaid", "Live HTML", "LaTeX previews" and "Fold marked source blocks" in `workstation/emacs/config.org`: a change to how this is written or shown must be mirrored in `workstation/agents/skills/design-document/features.org`, the one description agents write design documents from.
- [X] T024 [US2] Add `.claude/skills/verify-emacs-look/samples/design.org` (OPEN, DECIDED and MOOT decision headings, an index table, a `remark` block, a section with an "Assumes" line) and render it with `bash .claude/skills/verify-emacs-look/render.sh` with `RENDER_SECTIONS` extended by "Design documents"; Read the PNG and adjust the faces of T019 until states and the remark stand out without outweighing the headings. If `.claude/skills` is not writable from the sandbox, put the sample in `workstation/agents/skills/design-document/sample-look.org` instead.

**Checkpoint**: a hand-written document passes or fails `open_design_doc` correctly; `design-doc-run` executes its code in the sandbox; quickstart 1, 2 and 4 pass.

---

## Phase 4: User Story 1 - From a brief to a researched design document (Priority: P1) 🎯 MVP

**Goal**: The agent turns a brief into one valid document without asking design questions.

**Independent Test**: quickstart section 3.

- [X] T025 [P] [US1] Write `workstation/agents/skills/design-document/template.org`: the skeleton of `contracts/document-format.md` with every section of `data-model.md` in order, the five `header-args` properties, `CUSTOM_ID` drawers, the empty `#+BEGIN: design-decisions` block, and under each heading an Org comment line (`# …`) saying what goes there and when the section is left out. It must pass `design-doc-validate` once the comments are replaced by a minimal body; add that as a test in `workstation/emacs/packages/design-doc-test.el` reading the file from a copy that `tests/design-doc.nix` places beside the suite (edit that file to copy `template.org` and `features.org` in; add a second test that `features.org` passes `design-doc-validate` as a sample). The `brief` section carries `:VISIBILITY: folded`.
- [X] T026 [US1] Write `workstation/agents/skills/design-document/SKILL.md`, frontmatter `name: design-document` and a description that triggers on a request for a system design, design document or design spec for something to build, and on the prompts "process the N remarks in" and "write a specification for <path>#fN". Section "Write" implements steps 1–8 of `contracts/skill.md`: the small-change check; the existing-document check (never overwrite); at most three questions and only about goal and scope (FR-003); research order of research R10 (glossary, ADRs, touched code, then outside sources, parallel subagents for independent questions, footnote per outside claim, `(unverified)` mark, a first-line note when no outside source could be read); read `features.org` and `template.org`; location rule of research R2 (`docs/design/<slug>/design.org` unless the project's `CLAUDE.md` or `AGENTS.md` names another directory; outside a repository the same path under the working directory); content rules FR-005 to FR-011; a diagram too large to read at the text width is split into an overview and one diagram per area; when a diagram kind cannot be rendered on this machine another kind is used or the gap is reported; an absent `storage` section is explained in one line; run `design-doc-run <path>` when the document has an `:eval yes` code block, a table formula or LaTeX; call `open_design_doc` until it opens, reading the file again after each call; the final report and stop. Section "Standing rules" from the contract, including: no other project file is changed (FR-035); if the tool does not exist, say Emacs is not connected and give the path.
- [X] T027 [US1] Run quickstart section 3 in a scratch repository under the scratchpad with the built configuration (ask the user to activate the home generation if the skill is not yet installed). Fix `SKILL.md`, `template.org` or `features.org` where the agent stumbled, and note the outcome under a "Validation" heading at the end of `specs/027-system-design-document/quickstart.md`.

**Checkpoint**: a brief yields a document that opens in Emacs. Decisions are still plain sections.

---

## Phase 5: User Story 3 - Alternatives are laid out, compared and recommended (Priority: P1)

**Goal**: Decisions have a checked structure, an index derived from them, and sections that say what they assume.

**Independent Test**: A brief with an evident fork yields an OPEN decision with two options, a comparison and a recommendation, listed in the index; breaking `ASSUMES` by hand makes `open_design_doc` report it.

### Tests for User Story 3

- [X] T028 [P] [US3] Write failing tests in `workstation/emacs/packages/design-doc-test.el` for decision rules D1–D7, one fixture per rule with the exact line: D2 `d2: OPEN decision has one option; it needs at least two`, missing "Comparison" table, missing "Recommendation", `RECOMMENDED` naming no option (`none` passes); D3 DECIDED without `CHOSEN`, without a `DECIDED` timestamp, without "Outcome", with an unchosen option lacking `:VISIBILITY: folded`; D4 MOOT without "Outcome"; D5 `DEPENDS` on a missing decision, a missing option, a cycle; D6 `overview: assumes d1=A but D1 chose B`, assumes an option other than `RECOMMENDED` of an OPEN decision, assumes a MOOT decision; D7 a section with `ASSUMES` whose body has no link `[[#d1]`.
- [X] T029 [P] [US3] Write failing tests in `workstation/emacs/packages/design-doc-test.el` for the derived parts: `org-dblock-write:design-decisions` writes a first line `Status: draft, N open of M` (or `Status: settled`) and a table with columns id (a link `[[#d1][D1]]`), decision, state, option (recommended when OPEN, chosen when DECIDED, empty when MOOT) and depends on, ordered OPEN first by number of dependents then the rest, at most 90 columns wide (titles truncated with `…`); `design-doc--write-affects` sets `:AFFECTS:` on each decision to the ids that depend on it and removes it when none do; both run in `design-doc-open` and from `before-save-hook` in `design-doc-mode`, and a second run changes nothing.

### Implementation for User Story 3

- [X] T030 [US3] Add rules D1–D7 to `design-doc-validate` in `workstation/emacs/packages/design-doc.el`. Tests of T028 pass.
- [X] T031 [US3] Implement `org-dblock-write:design-decisions`, `design-doc--write-affects` and `design-doc--update-derived` in `workstation/emacs/packages/design-doc.el`; call the last from `design-doc-open` (step 4 of the tool contract) and add it to a buffer-local `before-save-hook` in `design-doc-mode`; make the counts of the `ok` summary come from the parser. Add `design-doc-next-open` (next OPEN decision, wrapping). Tests of T029 pass.
- [X] T032 [US3] Extend "Write" in `workstation/agents/skills/design-document/SKILL.md` with a section "Decisions": every question with two or more workable approaches is an OPEN decision in the form of `data-model.md` (id, options `A:`, `B:`, "Comparison" table against named criteria, "Recommendation" with reason or `none` and what would settle it); each option says what it means for this system and shows a diagram or data shape where it differs (FR-013); a question with one workable approach is plain design with one sentence on what was ruled out; the body is written on the recommended options and each dependent section gets `:ASSUMES:` and a visible "Assumes [[#d1][D1]]: B." line (FR-015); `DEPENDS` for decisions that hinge on another (FR-016); never write the index table or `AFFECTS` by hand; a comparison wider than 90 columns becomes one list per option. Add the decision headings to `workstation/agents/skills/design-document/template.org` and one worked decision to `features.org`.

**Checkpoint**: quickstart 3 passes in full, the index shows on the first screen.

---

## Phase 6: User Story 4 - Settle the decisions together in the document (Priority: P2)

**Goal**: The user decides and remarks in the document and sends once; the agent updates the document and records what changed.

**Independent Test**: quickstart sections 5 and 6.

### Tests for User Story 4

- [X] T033 [P] [US4] Write failing tests in `workstation/emacs/packages/design-doc-test.el` for the commands: `design-doc-remark` on a paragraph inserts an empty `#+begin_remark` / `#+end_remark` after that element and leaves point inside; on a heading it inserts after the property drawer; with an active region it inserts after the element containing the region's end; `design-doc-decide` inside a decision (anywhere in its subtree) offers its options with the recommended one first and inserts under the decision heading a remark whose first line is `Decide: B` followed by the reason when given; outside a decision it signals a `user-error`; on a DECIDED decision it inserts `Reopen` when the user confirms.
- [X] T034 [P] [US4] Write failing tests in `workstation/emacs/packages/design-doc-test.el` for sending: `design-doc-send` saves the buffer and calls `design-doc-send-function` with `Use the design-document skill: process the 3 remarks in docs/design/x/design.org.` (path relative to the project root when inside one, absolute otherwise; "1 remark" in the singular); refuses with a `user-error` when the file has no remark or when the function is nil; `design-doc-open`'s summary counts remaining remarks.

### Implementation for User Story 4

- [X] T035 [US4] Implement `design-doc-remark`, `design-doc-decide`, `design-doc-send` and the option `design-doc-send-function` in `workstation/emacs/packages/design-doc.el`, and bind the prefix `C-c C-d` in `design-doc-mode-map` (it shadows `org-deadline`, which a design document does not use; `C-c d` is taken by `consult-lsp-diagnostics`): `r` remark, `d` decide, `s` send, `n` next open, `R` render, `c` check. Tests of T033 and T034 pass.
- [X] T036 [US4] In `workstation/emacs/config.org`, set `design-doc-send-function` to a lambda that calls `claude-review-paste` with the prompt (check its argument list in `workstation/emacs/packages/claude-review.el` and pass no thread, so it goes to the project's main instance), and list the keys of T035 in the section's prose.
- [X] T037 [US4] Add the section "Refine" to `workstation/agents/skills/design-document/SKILL.md` from `contracts/skill.md`: before any edit call `open_design_doc` with `show` false and, on the unsaved-changes line, ask the user to save and stop with nothing written; read the file again; handle each `remark` by its first line (`Decide: X`, `Reopen`, `Option: <name>`, free text) as in `data-model.md`; on OPEN → DECIDED set `CHOSEN` and `DECIDED` (inactive timestamp, today), write "Outcome" (option, reason), give every other option `:VISIBILITY: folded`, and update every section, diagram and data shape whose `ASSUMES` names the decision, then its `ASSUMES` and visible line; add decisions that follow; mark decisions made moot as MOOT with an "Outcome" naming the cause; on reopen or a changed choice keep the earlier outcome as a dated line in "Outcome" (FR-017); an option the user added starts with "Added by the user" and joins the comparison on the same criteria; a question is answered by changing the document, or in the change log line when nothing changes; remove each processed remark and append to "Change log" a line with date, place, the remark's text and what changed; edit by exact replacement and keep all other text (FR-028); run `design-doc-run` when needed, then `open_design_doc` until it passes; if it returns the unsaved-changes line, ask the user to save and wait; report the changes as a short list with places (FR-030). State that a new session needs only the path (FR-029) and that a remark typed in the conversation is treated as if it stood at the place it names.
- [X] T038 [US4] Run quickstart sections 5 and 6. Fix the skill or the package where they fail and add the outcome to the "Validation" heading of `specs/027-system-design-document/quickstart.md`. Then send eight more single-remark updates (ten in all) and confirm the line written in step 1 is still unchanged (SC-009).

**Checkpoint**: one remark and one update settle a decision; the user's own text survives.

---

## Phase 7: User Story 5 - Hand the settled design to spec-driven development (Priority: P3)

**Goal**: A proposed feature of a design document becomes the input of a feature specification that links back.

**Independent Test**: quickstart section 7.

- [X] T039 [P] [US5] Write failing tests in `workstation/emacs/packages/design-doc-test.el`: rule P1 (a second-level heading under `features` without a unique `CUSTOM_ID` `fN`, or without a body, is an error); D6 also applies to `ASSUMES` on a feature heading; `design-doc-specify` on or inside a feature heading calls `design-doc-send-function` with `Use the design-document skill: write a specification for docs/design/x/design.org#f2.` and signals a `user-error` elsewhere.
- [X] T040 [US5] Add rule P1 to `design-doc-validate` and implement `design-doc-specify` in `workstation/emacs/packages/design-doc.el`, bound to `f` under the `C-c C-d` prefix. Tests of T039 pass.
- [X] T041 [US5] Add to `workstation/agents/skills/design-document/SKILL.md`: in "Write", the last section "Proposed features" (one heading per independently specifiable slice in build order, `CUSTOM_ID` `fN`, what it delivers, links to the sections it covers, `:ASSUMES:`; FR-031); and the section "Specify" from `contracts/skill.md`: read the document and the feature; when the path names no feature, list the proposed features and ask which one, or whether to specify the whole design as one feature; if a decision in the feature's `ASSUMES` or in that of the sections it covers is OPEN, name them and ask whether to go on with the recommended options (FR-033); run the project's specification workflow (`speckit-specify` where `.specify/` exists, else `to-spec`) with a description that says what the feature delivers and links `<path>#fN` without restating the design (FR-032); set the feature's `:SPEC:` property to the specification's path as the only edit to the document. Add the feature headings to `template.org`.
- [X] T048 [P] [US5] Write failing tests in `workstation/emacs/packages/design-doc-test.el`: `design-doc-specify` with a prefix argument, or outside a feature heading once `y-or-n-p` confirms, calls `design-doc-send-function` with `Use the design-document skill: write a specification for the whole design in docs/design/x/design.org.`; declined, it sends nothing and signals a `user-error`.
- [X] T049 [US5] Implement the whole-design prompt in `design-doc-specify` (FR-032), and add its handling to "Specify" in `workstation/agents/skills/design-document/SKILL.md` and `contracts/skill.md`: name features that already have `:SPEC:` and every OPEN decision before running the workflow, link the document, set `:SPEC:` on every feature covered. Update `contracts/emacs-commands.md`, `docs/design-documents.md` and the "Design documents" section of `workstation/emacs/config.org`. Tests of T048 pass.
- [ ] T042 [US5] Run quickstart section 7 and add the outcome to the "Validation" heading of `specs/027-system-design-document/quickstart.md`.

---

## Phase 8: Polish & Cross-Cutting Concerns

- [X] T043 [P] Write the ADR. List `docs/adr/` on every local and remote branch (`git ls-tree -r --name-only <branch> docs/adr`) and take the highest number plus one. File `docs/adr/NNNN-design-document-code-runs-in-the-sandbox.md`, in the form of `docs/adr/0012-walkthrough-diagrams-text-or-mermaid.md`: the decision of research R6 (code of any language and Lisp formulas run only through `design-doc-run` in the agent sandbox; the user's Emacs draws mermaid, plantuml, dot and html with limited header arguments and evaluates nothing else), why the line is drawn by process, the rejected alternatives, and the consequences including the residuals. State that it extends ADR 0012 and leaves ADR 0004 unchanged. Cite FR-036 to FR-038 of the spec as the requirements it implements.
- [X] T044 [P] Add to `GLOSSARY.md`, under "Emacs / Claude Code", the terms Design document, Design decision, Option, Remark, Display feature and Proposed feature, from `data-model.md` and the spec's Key Entities, each with its `_Avoid_` line (Design document: not a design note, plan, walkthrough, ADR or `spec.md`; Remark: not a review comment or a reply; Design decision: not an ADR, not an outcome). Add "design document" to the `_Avoid_` line of Design note only if that line would otherwise mislead.
- [X] T045 [P] Complete the Commentary of `workstation/emacs/packages/design-doc.el` (format in brief, the two execution places, entry points, the Org internals relied on, the suite's command) and the header comment of `tests/design-doc.nix` (what the suite covers and what is left to the quickstart).
- [X] T046 Run the constitution's loop: `nix fmt` (revert unrelated churn), `nix flake check`, `nix build .#test-design-doc -L`, `nix build '.#homeConfigurations."oskar@x86_64-linux".activationPackage'`.
- [X] T047 Run quickstart sections 1, 2 and 4 once more on the built configuration, including the 25 s check: a document with about ten new Mermaid diagrams must come back from `open_design_doc` without the call being cut off (research V2). Record the result under "Verified" in `specs/027-system-design-document/research.md`. If the call is cut off, render from a timer and return `Rendering <path>: call again`, and update `contracts/open-design-doc-tool.md`.

---

## Dependencies & Execution Order

### Phase dependencies

- Phase 1 → Phase 2 → Phase 3 (US2) → Phase 4 (US1) → Phase 5 (US3).
- Phase 6 (US4) needs Phase 5 (decisions) and Phase 3.
- Phase 7 (US5) needs Phase 5; independent of Phase 6.
- Phase 8 after the stories that are delivered.

### Within a story

- Tests first, failing, then implementation.
- T012 → T013 → T015 → T016; T014 before T015; T017 → T018; T021 after T003 and T017.
- T019 before T020; T020 before T024 and T027.
- T030 and T031 both edit `design-doc.el`: sequential.

### Parallel opportunities

- T003 beside T001 and T002.
- T007–T011 together (one file, separate `ert-deftest` groups: append, do not interleave).
- T022 and T023 beside the Emacs Lisp of Phase 3; T025 beside T026.
- T028 and T029; T033 and T034.
- T043, T044, T045.
- After Phase 5: Phase 6 and Phase 7 by two workers, in separate worktrees, since both edit `design-doc.el` and `SKILL.md`.

## Parallel Example: User Story 2

```text
Task: "T007 tests for F1–F5, T1, T3 in design-doc-test.el"
Task: "T008 tests for B1–B3, B5–B7, T2 in design-doc-test.el"
Task: "T022 features.org"
Task: "T023 pointer lines in config.org"
```

## Implementation Strategy

### MVP

Phases 1–4: a brief yields a valid, drawn document (US2 + US1). Stop and
validate with quickstart 1–4.

### Incremental delivery

1. Phases 1–3: the format, the tool and `design-doc-run`; a hand-written
   document works.
2. Phase 4: the skill writes documents (MVP).
3. Phase 5: decisions, index, `ASSUMES` checks. All P1 stories done.
4. Phase 6: remarks and refining.
5. Phase 7: hand-off to specifications.
6. Phase 8: ADR, glossary, final gates.

## Notes

- Tracking is in beads: when these tasks are filed as tickets, keep the
  `T0NN` ids in the titles and tick the line here when a ticket closes.
- Nothing is committed without the user's instruction.
