# Implementation Plan: Walkthrough diagrams stay rendered

**Branch**: `029-walkthrough-diagram-display` | **Date**: 2026-12-11 | **Spec**: [spec.md](spec.md)

**Input**: Feature specification from `/specs/029-walkthrough-diagram-display/spec.md`

## Summary

A walkthrough buffer puts each Mermaid diagram's image on the block as a `display` text property. Font-lock then removes it. Font-lock clears every property in `font-lock-extra-managed-props` when it fontifies a region, and the global value of that variable is `(display)`. `svg-tag-mode-on` puts it there with `(add-to-list 'font-lock-extra-managed-props 'display)`, which changes the global value when the buffer has no local value (research.md, R1).

The fix: `walkthrough-mode` makes `font-lock-extra-managed-props` buffer-local without `display`. Font-lock in a walkthrough buffer then leaves the diagram images alone. One ERT test fails without the fix. Nothing changes outside walkthrough buffers (FR-007).

## Technical Context

**Language/Version**: Emacs Lisp, Emacs 30 (the version this flake builds)

**Primary Dependencies**: Magit (`magit-diff-mode`, the parent of `walkthrough-mode`), font-lock, pele.el (renderer, unchanged)

**Storage**: Image cache `<git-dir>/walkthroughs/diagrams/`, unchanged

**Testing**: ERT in `workstation/emacs/packages/walkthrough-test.el`, run by `nix build .#test-walkthrough -L`

**Target Platform**: NixOS workstations, graphical Emacs frame (terminal falls back to source)

**Project Type**: Emacs package inside a NixOS / Home Manager flake

**Performance Goals**: No extra render or redisplay work. The fix removes work (font-lock no longer clears `display`).

**Constraints**: Do not change other buffers (FR-007). Keep the ADR 0012 fallbacks (FR-006).

**Scale/Scope**: One line in `walkthrough-mode`, one ERT test, one docstring or comment.

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Principle                 | Status | Note                                              |
|---------------------------|--------|---------------------------------------------------|
| I. Evaluation-time checks | Pass   | Runtime Emacs behaviour; evaluation cannot see it |
| II. Determinism           | Pass   | No new inputs or sources                          |
| III. Fast gate            | Pass   | Regression test goes in `test-walkthrough`        |
| IV. Single source         | Pass   | Edits `walkthrough.el`; contradicts no ADR        |
| V. Toggleable modules     | Pass   | No module change                                  |

Principle III requires a targeted `packages.*` regression test for a bug that evaluation cannot catch. FR-008 is that test, in the existing `test-walkthrough` suite. Post-design re-check: unchanged, all pass.

## Project Structure

### Documentation (this feature)

```text
specs/029-walkthrough-diagram-display/
├── plan.md              # This file
├── research.md          # Phase 0 output
├── data-model.md        # Phase 1 output
├── quickstart.md        # Phase 1 output
└── tasks.md             # Phase 2 output (/speckit-tasks)
```

No `contracts/`: the feature changes no interface. The walkthrough JSON, the MCP tool `open_walkthrough` and the keys stay the same.

### Source Code (repository root)

```text
workstation/emacs/packages/
├── walkthrough.el        # walkthrough-mode: buffer-local font-lock-extra-managed-props
└── walkthrough-test.el   # new ERT test: an image survives font-lock-ensure
```

**Structure Decision**: Change only the walkthrough package and its test. `config.org` stays as it is (research.md, R2).

## Complexity Tracking

No violations.
