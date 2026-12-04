# Implementation Plan: Walkthrough Review Rework

**Branch**: `025-walkthrough-review-rework` | **Date**: 2026-12-04 | **Spec**: [spec.md](spec.md)

**Input**: Feature specification from `/specs/025-walkthrough-review-rework/spec.md`

## Summary

Six changes to the review flow around walkthroughs, in the two Emacs packages
that own it and the Claude glue in `config.org`:

1. `@ s` opens a **hand-off buffer** (new mode in magit-review.el) that lists
   the items, a **route** and editable instructions, and sends on `C-c C-c`.
2. Marks are decoupled from replies. Findings and comments gain an **outcome**
   and an optional **design note** id, set by a thread through a new MCP tool,
   `set_review_outcome`.
3. A **thread** is still a fork (`--resume <id> --fork-session`), but it takes
   the main instance's side-window slot, is identified by its conversation id
   instead of its buffer, and is resumed by that id after it was closed.
4. The overview-first route makes the agent write a **plan**: a fourth
   walkthrough kind with no diff, whose steps are approved or dropped before
   "go".
5. Larger walkthroughs open with a **Design step**; `mermaid` blocks are
   rendered to SVG with `mmdc` at install and shown as images.
6. Reading: olivetti at 120, a `wrap-prefix` on diff lines, and `n`/`p` that
   scroll only when needed.

## Technical Context

**Language/Version**: Emacs Lisp (Emacs 30), literate glue in
`workstation/emacs/config.org`; Markdown skill files

**Primary Dependencies**: magit, transient, markdown-mode, olivetti (installed,
body width 90 for Org), claude-code-ide (flake input, internals as already
used), Claude Code CLI (`--resume`, `--fork-session`), mermaid-cli 12.0.0
(`mmdc`, already in `workstation/home.nix`), beads (`bd`, used by the thread,
not by Emacs)

**Storage**: Walkthrough JSON files under
`$(git rev-parse --git-common-dir)/walkthroughs/` (new finding keys, new
`plan` kind, a `diagrams/` cache beside them). Review comments stay in memory.

**Testing**: ERT, in four derivations (research R13):
`nix build .#test-walkthrough -L` (batch suite, then display tests in a
terminal frame under a pseudo-terminal), `nix build .#test-magit-review -L`,
`nix build .#test-claude-review -L` (thread glue against real claude-code-ide
and a fake CLI) and `nix build .#test-walkthrough-mermaid -L` (real `mmdc`).
Only what a real Claude does, and how two things look, is left to
[quickstart.md](quickstart.md).

**Target Platform**: NixOS workstations, graphical Emacs with the ghostel
terminal backend; a terminal frame must degrade, not break

**Project Type**: Two Emacs packages plus config glue and agent skills

**Performance Goals**: Opening a walkthrough whose diagrams are cached costs no
`mmdc` run. Installing one costs about 2 s per new diagram. `@ d` to a live
thread is as fast as today.

**Constraints**: magit-review.el and walkthrough.el name no agent; everything
Claude-specific lives in the new claude-review.el and in `config.org`, behind
function variables. The two
packages do not require each other at load. The ERT suites run in the Nix
build sandbox: no network, no browser, no agent.

**Scale/Scope**: About 350 lines in magit-review.el, 400 in walkthrough.el,
250 in the new claude-review.el (half of it moved from `config.org`), two new
test derivations, one new skill and three edited ones, three glossary edits
and four new terms.

All unknowns are resolved in [research.md](research.md) (R1–R12). Three of
them rest on behaviour that could not be checked from the agent sandbox and
are the first tasks: see "Verify first" there.

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Principle                   | Status | Note                                         |
|-----------------------------|--------|----------------------------------------------|
| I. Evaluation-time checks   | Pass   | No Nix options. New skill is registered in   |
|                             |        | `skills.nix`, so a missing file fails eval   |
| II. Determinism             | Pass   | No new inputs. `mmdc` and `~/.claude` are    |
|                             |        | used at Emacs runtime, not at evaluation     |
| III. Fast default gate      | Pass   | All four suites are `packages.test-*`, each  |
|                             |        | with its run command in a header comment     |
| IV. Single source of truth  | Pass   | Glossary updated in the same change. ADR     |
|                             |        | 0011's diagram rule is contradicted, so a    |
|                             |        | new ADR supersedes that part (research R8)   |
| V. Toggleable modules       | N/A    | No module                                    |
| Docs parity (AGENTS/CLAUDE) | N/A    | Neither file describes this flow             |

Post-design re-check: unchanged, pass. Principle I asks for executables by
store path; `mmdc` is called by name from Emacs, as `git` and `bd` already
are, through a defcustom. Recorded in research R8, not a violation.

One ADR is added. ADR 0011 says diagrams are fenced text blocks of at most 90
columns; rendered Mermaid changes that, and Principle IV requires the ADR to
be superseded in the same change. Nothing else here contradicts an ADR or is
hard to reverse: a plan and a design step are walkthrough steps without
code, which ADR 0007 and 0011 do not rule out. The thread design reverses
part of spec 016, which is stated in that spec by a note (see Source Code).

## Project Structure

### Documentation (this feature)

```text
specs/025-walkthrough-review-rework/
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   ├── handoff-buffer.md
│   ├── send-function.md
│   ├── mcp-tools.md
│   └── walkthrough-file.md
├── checklists/requirements.md
└── tasks.md             # /speckit-tasks
```

### Source Code (repository root)

```text
workstation/emacs/packages/
├── magit-review.el        # hand-off buffer mode, routes, outcome on comments,
│                          # thread ids, set-outcome entry point, menu
├── magit-review-test.el
├── walkthrough.el         # marks vs replies, outcome/note/thread keys, plan kind,
│                          # design step, mermaid, wrap-prefix, scrolling, width
├── walkthrough-test.el
├── walkthrough-display-test.el   # new: tests that need a real window
├── walkthrough-mermaid-test.el   # new: real mmdc render
├── claude-review.el       # new: thread glue moved out of config.org, then
│                          # slot sharing, thread ids, resume, show-main, footer
└── claude-review-test.el  # new
tests/
├── walkthrough.nix        # adds the terminal-frame run
├── claude-review.nix      # new: packages.test-claude-review
└── walkthrough-mermaid.nix  # new: packages.test-walkthrough-mermaid
flake.nix                  # the two new packages.test-* attributes
workstation/emacs/config.org
                           # use-package wiring, set_review_outcome tool,
                           # route instructions, prose
workstation/agents/skills/
├── review-plan/SKILL.md   # new: how to write a plan and when to stop
├── walkthrough/SKILL.md   # design step, diagram rule
├── project-tour/SKILL.md  # diagram rule
└── project-audit/SKILL.md # diagram rule
workstation/agents/skills.nix   # register review-plan
docs/adr/NNNN-walkthrough-diagrams-text-or-mermaid.md   # new; amends 0011
docs/adr/0011-tours-show-code-as-context-diffs.md       # one pointer line
GLOSSARY.md                # Reply, Thread, Review hand-off; new: Outcome,
                           # Route, Plan, Design step
specs/016-review-threads/spec.md   # one note: superseded in part by 025
```

**Structure Decision**: One new package, claude-review.el: the review-thread
glue leaves `config.org` so that it gets a suite (research R13). The hand-off
buffer lives in magit-review.el because it is review logic with a
stub-testable seam; plans, diagrams and reading live in walkthrough.el because
they are walkthrough kinds and rendering. `config.org` keeps wiring, tool
registration and prose.

## Delivery order

The order of [tasks.md](tasks.md): by priority, each story usable alone.

| Order | Story | Content                                             |
|-------|-------|-----------------------------------------------------|
| 1     | US1   | Hand-off buffer and routes                          |
| 2     | US2   | Marks decoupled from replies; outcome, design note, |
|       |       | `set_review_outcome`                                |
| 3     | US3   | Threads by default, in the main slot; ids, resume   |
| 4     | US4   | Plan kind and `review-plan` skill                   |
| 5     | US5   | Design step, Mermaid, ADR                           |
| 6     | US6   | Width, wrap-prefix, scrolling                       |

US4 needs US1. US3's thread footer names the tool of US2; until US3, an
outcome is set by the tool from the main instance. US5 and US6 are
independent and may be done first.

## Complexity Tracking

None.
