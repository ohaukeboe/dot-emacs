---

description: "Task list for 029-walkthrough-diagram-display"
---

# Tasks: Walkthrough diagrams stay rendered

**Input**: Design documents from `/specs/029-walkthrough-diagram-display/`

**Prerequisites**: plan.md, spec.md, research.md, data-model.md, quickstart.md

**Tests**: Requested. FR-008 and SC-004 require a regression test that fails without the fix.

**Organization**: Tasks are grouped by user story. Both stories touch the same two files, so no task is marked [P].

## Format: `[ID] [P?] [Story] Description`

- **[P]**: Can run in parallel (different files, no dependencies)
- **[Story]**: The user story the task belongs to (US1, US2)

## Phase 1: Setup

No setup. The walkthrough package, its test suite and the `test-walkthrough` package exist.

## Phase 2: Foundational

No foundational work. The cause and the fix are known (research.md, R1 and R2).

---

## Phase 3: User Story 1 - See each Mermaid diagram as an image (Priority: P1) 🎯 MVP

**Goal**: Font-lock in a walkthrough buffer never removes a diagram's image.

**Independent Test**: Open a walkthrough with Mermaid diagrams in a graphical frame, scroll through it and back, mark a finding. Every diagram shows as an image (quickstart.md, steps 3 and 4).

### Tests for User Story 1 (write first, see them fail)

- [X] T001 [US1] Add `(ert-deftest walkthrough-test-mermaid-display-survives-font-lock ...)` after `walkthrough-test-mermaid-display` in workstation/emacs/packages/walkthrough-test.el. Build it like that test: `walkthrough-test--with-repo`, `walkthrough-test--with-renderer #'walkthrough-test--render-ok`, `walkthrough-test--designed-draft base head`, `display-graphic-p` stubbed to t with `cl-letf`, and `walkthrough-test--open`. Before it opens the buffer, bind the global value with `(let ((font-lock-extra-managed-props '(display))) ...)` – the value `svg-tag-mode-on` leaves behind (research.md, R1). In the buffer, call `(font-lock-mode 1)`, `(font-lock-flush)` and `(font-lock-ensure)`, then assert `(eq (car-safe (get-text-property (walkthrough-test--diagram-pos) 'display)) 'image)`. Docstring: "A diagram keeps its image when font-lock fontifies the buffer."
- [X] T002 [US1] Run `nix build .#test-walkthrough -L` (git add nothing new: both files are tracked). Confirm that T001 fails and that every other test passes. If T001 passes, the test does not reproduce the bug: check that font-lock runs in the batch buffer (`font-lock-mode` is t after the call) before you go on.

### Implementation for User Story 1

- [X] T003 [US1] In `walkthrough-mode` in workstation/emacs/packages/walkthrough.el, after `(add-to-invisibility-spec 'markdown-markup)`, add `(setq-local font-lock-extra-managed-props (remq 'display font-lock-extra-managed-props))` with a one-line comment: the buffer sets `display` itself (diagram images), so font-lock must never clear it, whatever another package put in the global value.
- [X] T004 [US1] Run `nix build .#test-walkthrough -L`. Every test passes, T001 included.

**Checkpoint**: User Story 1 works and the regression test guards it (SC-004).

---

## Phase 4: User Story 2 - Switch between a diagram's image and its source (Priority: P2)

**Goal**: The `TAB` choice holds through font-lock: a diagram switched to source stays source, and switched back stays image.

**Independent Test**: On a rendered diagram, press `TAB`, scroll away and back, press `TAB` again (quickstart.md, step 5).

### Tests for User Story 2

- [X] T005 [US2] Extend the test of T001 in workstation/emacs/packages/walkthrough-test.el: after the first assertion, `(goto-char (walkthrough-test--diagram-pos))`, call `walkthrough-toggle-diagram`, run `font-lock-flush` and `font-lock-ensure`, and assert `display` is still absent; then toggle again, fontify again and assert it is an `image`.
- [X] T006 [US2] Run `nix build .#test-walkthrough -L`. Every test passes. No code change is expected: `walkthrough-toggle-diagram` sets and removes `display` itself, and T003 stops font-lock from touching it.

**Checkpoint**: Both stories work.

---

## Phase 5: Polish & Cross-Cutting Concerns

- [X] T007 Run `nix fmt`, then revert any change to files other than workstation/emacs/packages/walkthrough.el and workstation/emacs/packages/walkthrough-test.el.
- [X] T008 Run `nix flake check` and `nix build '.#homeConfigurations."oskar@x86_64-linux".activationPackage'`. Both MUST pass (constitution, Development Workflow).
- [X] T009 Ask the user to check by hand in a graphical Emacs, per quickstart.md steps 2 to 6: evaluate the new workstation/emacs/packages/walkthrough.el, refresh an open walkthrough with `g`, scroll, mark a finding, toggle a diagram, and look at an Org file with svg-tag-mode tags (FR-007).
- [X] T010 Ask the user whether to file a beads issue for the global leak in `svg-tag-mode-on` (`(add-to-list 'font-lock-extra-managed-props 'display)`, research.md R2). Do not fix it in this feature.

---

## Dependencies & Execution Order

- T001 → T002 → T003 → T004: test first, see it fail, fix, see it pass.
- US2 (T005, T006) depends on T003: without the fix, font-lock removes the image after the second toggle.
- Polish (T007–T010) runs after both stories.

## Parallel Opportunities

None. All code tasks edit the same two files in sequence, and the change is one line plus one test.

## Implementation Strategy

### MVP (User Story 1 only)

1. Do T001 to T004.
2. Stop and check: the diagrams in an open walkthrough stay images (quickstart.md, step 3).

### Then

1. Do T005 and T006. This only adds test coverage for the `TAB` toggle.
2. Do the polish tasks.
