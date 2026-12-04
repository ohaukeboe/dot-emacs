# Implementation Plan: Org Document Look

**Branch**: `025-org-document-look` | **Date**: 2026-12-04 | **Spec**: [spec.md](spec.md)

**Input**: Feature specification from `specs/025-org-document-look/spec.md`

## Summary

Org buffers get a buffer-local **document look**: numbered sections instead of
coloured, starred headings; a proportional sans face for prose with every
column-aligned element kept monospace; TODO keywords and tags as labels;
drawers collapsed to a marker; source blocks with a language header and no raw
delimiter lines.

The change lives in one file, `workstation/emacs/config.org`, plus its ERT
suite and the glossary. It is built from packages the configuration already
has (org-modern, svg-tag-mode, olivetti, org-appear), Org's built-in
`org-num-mode`, and one new MELPA package, `mixed-pitch`
([research.md](research.md), R2). `org-tidy` was planned for drawers and
removed after measuring its cost (R5). One new minor mode,
`my/org-document-look-mode`, turns the pieces on and off together, so the raw
view (US5) is one command.

`org-indent-mode` is switched off for Org buffers: with
`org-indent-indentation-per-level` at 0 it only costs, and while it is on,
org-modern disables both star hiding and block fringes (R3).

## Technical Context

**Language/Version**: Emacs Lisp (lexical binding) in the literate
`workstation/emacs/config.org`, tangled into
`pkgs.emacsWithPackagesFromUsePackage` on `emacs-unstable-pgtk`.

**Primary Dependencies**:

- Org (bundled), including `org-num`.
- org-modern 20261116.739, svg-tag-mode 20241021.1341, olivetti 20260524.213,
  org-appear 20260716.2120 (all present).
- New: `mixed-pitch` (nixpkgs `emacsPackages.mixed-pitch` 20210304.1900) and
  `org-tidy` (`emacsPackages.org-tidy` 20241212.28). Both are pulled in by
  `:ensure t` through `emacsWithPackagesFromUsePackage`, pinned by the
  emacs-overlay / nixpkgs flake inputs.
- Theme: doom-tomorrow-night with the existing `:custom-face` overrides.

**Storage**: N/A. Display-only; files are never rewritten.

**Testing**:

- ERT in `workstation/emacs/config-test.el`, which reads `config.org`
  without loading it (`emacs -batch -l config-test.el -f
  ert-run-tests-batch-and-exit`).
- `nix flake check` and the home-manager build: a misspelt `:ensure`
  package fails the build.
- Manual scenarios in [quickstart.md](quickstart.md) for the visual result,
  export identity (SC-006) and load time (SC-005).

**Target Platform**: graphical Emacs (pgtk) on the NixOS hosts in
`machines/machines.nix`; terminal frames degrade (FR-015).

**Project Type**: editor configuration inside a declarative workstation
configuration.

**Performance Goals**: opening `config.org` at most 20% slower than today
(SC-005); no visible stutter scrolling it.

**Constraints**:

- Display-only (FR-013): no change to export, agenda, capture, babel.
- No literal colours (FR-016): every face inherits a theme face.
- Must not break `org-present`, `org-fragtog`, `org-appear`,
  `org-inline-pdf`, svg-tag timestamps and progress cookies.

**Scale/Scope**: one Org section (about 80 lines of Elisp), about 5 ERT
tests, one GLOSSARY entry. Two new Emacs packages, no Nix options, no flake
inputs.

No NEEDS CLARIFICATION remain: [research.md](research.md) resolves them.

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-checked after Phase 1 design.*

| Principle                           | Status | Note                                                |
|-------------------------------------|--------|-----------------------------------------------------|
| I. Evaluation-time verification     | Pass   | New packages fail the build when missing; no shell. |
| II. Determinism                     | Pass   | Packages pinned through existing flake inputs.      |
| III. Fast gate, heavy tests opt-in  | Pass   | ERT stays in config-test.el; no new `checks.*`.     |
| IV. Single source of truth          | Pass   | Edits only config.org; new term in GLOSSARY.md.     |
| V. Toggleable modules               | N/A    | Emacs config, not a Nix module.                     |
| Docs parity (AGENTS.md / CLAUDE.md) | N/A    | Neither file changes.                               |

No ADR is touched. Re-check after Phase 1: unchanged, all pass.

## Project Structure

### Documentation (this feature)

```text
specs/025-org-document-look/
├── plan.md              # This file
├── research.md          # Phase 0
├── data-model.md        # Phase 1
├── quickstart.md        # Phase 1
├── contracts/
│   └── ui.md            # Commands, keys, faces, buffer states
├── checklists/
│   └── requirements.md
└── tasks.md             # Phase 2 (/speckit-tasks)
```

### Source Code (repository root)

```text
workstation/emacs/
├── config.org        # *** Org: drop org-indent, level faces, org-num
│                     # *** Org-modern: labels, keywords, blocks, stars
│                     # *** Document look (new): mixed-pitch, org-num,
│                     #     my/org-document-look-mode
└── config-test.el    # ERT: hook, fixed-pitch face list, no literal colours
GLOSSARY.md           # "Document look" under Emacs
```

**Structure Decision**: all behaviour stays in `config.org` next to the Org
and org-modern sections it changes; the stale prose in the Org-modern section
about overriding two org-modern functions for org-indent is removed, since
org-indent goes away.

## Complexity Tracking

No violations.
