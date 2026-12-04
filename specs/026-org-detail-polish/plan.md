# Implementation Plan: Org Detail Polish

**Branch**: `026-org-detail-polish` | **Date**: 2026-12-04 | **Spec**: [spec.md](spec.md)

**Input**: Feature specification from `specs/026-org-detail-polish/spec.md`

## Summary

Four refinements to the document look of feature 025, all inside its
"Document look" section of `workstation/emacs/config.org`:

1. **Links** (US1): the list layout stops padding bullets with `min-width`,
   whose padding took the face of the hidden `[[` of a following link and was
   underlined. The space after a bullet aligns the text with
   `(space :align-to …)` instead, which keeps the space's own face (R1). A
   buffer-local remap gives `org-link` normal weight (R2).
2. **Colon blocks and inline code** (US2): a font-lock keyword draws the `:`
   of each fixed-width line as a 3 px bar in a theme grey and its space as a
   fixed gap, and gives the line the default foreground (R3). `org-code`,
   which both fixed-width lines and `~code~` use, loses its background and is
   scaled to 1.1 instead of 1.0 (R4).
3. **Tags** (US3): `org-modern-tag` is switched off; a font-lock keyword
   shows a heading's tag group as one display string, Org's own tags as
   nerd-icons glyphs and the others as lower-case text joined by " · " (R5).
4. **Targets** (US4): `org-modern-internal-target` is switched off; a
   font-lock keyword shows `<<name>>` as a grey `↪` with the name as
   tooltip, and a buffer-local post-command hook leaves the target under
   point unfolded (R6).

No new package, no Nix change.

## Technical Context

**Language/Version**: Emacs Lisp (lexical binding) in the literate
`workstation/emacs/config.org`, tangled into
`pkgs.emacsWithPackagesFromUsePackage` on `emacs-unstable-pgtk` (Emacs 31).

**Primary Dependencies**: Org 9.8.13, org-modern 20261116.739, mixed-pitch,
olivetti, nerd-icons (all present). Theme doom-tomorrow-night.

**Storage**: N/A. Display-only; the buffer text is never changed (FR-002).

**Testing**:

- ERT in `workstation/emacs/config-test.el`, reading `config.org` as text.
- A batch smoke script that loads the Document look section and checks text
  properties (display, face, wrap-prefix, reveal state) on a sample file.
- The headless render harness of feature 025 (weston headless, `x-export-frames`)
  for screenshots of each story, with the look on and off.
- `nix fmt`, `nix flake check` and the home-manager build.

**Target Platform**: graphical Emacs (pgtk); terminal frames fall back to text
(FR-012).

**Project Type**: editor configuration inside a declarative workstation
configuration.

**Performance Goals**: opening the largest Org file at most 1.1 times as slow
as after feature 025 (SC-008).

**Constraints**: display-only; active only with the look on (FR-001); no
literal colours (FR-017, enforced by an existing ERT test); exports unchanged
(SC-009).

**Scale/Scope**: about 100 lines of Elisp in one section, about 5 new ERT
tests, a sample file and screenshots in the scratchpad.

No NEEDS CLARIFICATION remain: [research.md](research.md) resolves them.

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-checked after Phase 1 design.*

| Principle                    | Status | Note                                       |
|------------------------------|--------|--------------------------------------------|
| I. Evaluation-time checks    | Pass   | No options or shell; ERT pins Org regexps. |
| II. Determinism              | Pass   | No new inputs or packages.                 |
| III. Fast gate, heavy opt-in | Pass   | ERT in config-test.el; no new `checks.*`.  |
| IV. Single source of truth   | Pass   | Only config.org; GLOSSARY entry extended.  |
| V. Toggleable modules        | N/A    | Emacs config, not a Nix module.            |
| Docs parity                  | N/A    | AGENTS.md and CLAUDE.md do not change.     |

Principle III, bug-fix clause: the underline is a bug that evaluation cannot
catch. The fix adds an ERT guard that the list layout uses no `min-width`
(R1), which counts as the evaluation-level guard.

**Post-design re-check**: unchanged, all pass.

## Project Structure

### Documentation (this feature)

```text
specs/026-org-detail-polish/
├── plan.md              # This file
├── research.md          # R1–R8
├── data-model.md        # Display elements and their state
├── quickstart.md        # Validation scenarios
├── contracts/
│   └── ui.md            # What each element shows, look on and off
├── checklists/
│   └── requirements.md
└── tasks.md             # /speckit-tasks
```

### Source Code (repository root)

```text
workstation/emacs/
├── config.org           # "Document look" and "Org-modern" sections
└── config-test.el       # ERT for config.org
GLOSSARY.md              # "Document look" entry: colon block, Org's own tag
```

**Structure Decision**: all code stays in the existing "Document look"
section, as helpers called from `my/org-document-look-mode` and entries in
`my/org-document-look--keywords`; the two org-modern options change in the
"Org-modern" section.

## Complexity Tracking

No violations.
