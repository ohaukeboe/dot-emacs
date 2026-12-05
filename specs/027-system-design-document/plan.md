# Implementation Plan: System Design Document

**Branch**: `027-system-design-document` | **Date**: 2026-12-05 | **Spec**: [spec.md](spec.md)

**Input**: Feature specification from `/specs/027-system-design-document/spec.md`

## Summary

A design document is one Org file, `docs/design/<slug>/design.org`, written by
the agent from a brief and read by the user in Emacs. Three parts deliver it:

1. A skill, `design-document`, that tells the agent how to research, what the
   document contains, how a decision is written, and how to refine and hand
   off. It carries the one description of the display features
   (`features.org`) and a skeleton (`template.org`).
2. An Emacs package, `design-doc.el`: a minor mode for such files, a validator
   and renderer, the decision index (a dynamic block), and three commands for
   the user: write a remark, decide a decision, send the remarks.
3. One MCP tool, `open_design_doc`, through which the agent has Emacs
   validate the file, draw its diagrams and show it. Errors come back one
   per line, as with `open_walkthrough`.
4. One command, `design-doc-run`, which the agent runs in its sandbox: a
   batch Emacs that executes the document's code blocks (Python and any
   other Babel language) and recalculates its tables, Lisp formulas
   included.

The user's remarks and choices are written **into the document** as `remark`
blocks. Sending them tells the agent to process the remarks in the file, so
the file is the whole state: nothing is kept in memory or in the conversation.

## Technical Context

**Language/Version**: Emacs Lisp (Emacs 30+), wiring in
`workstation/emacs/config.org`; Org for the document, the catalogue and the
skeleton; Markdown for the skill

**Primary Dependencies**: Org (from main, as installed), ob-mermaid with the
config's `oh/ob-mermaid-execute`, ob-plantuml, ob-dot (newly loaded),
ob-python, ob-html (`packages/ob-html.el`),
`org-latex-preview-mode`, org-modern and the document look (features 025,
026), claude-code-ide (`claude-code-ide-make-tool`), claude-review.el
(`claude-review-paste`), mermaid-cli, plantuml, graphviz, tectonic, python3
(all installed by `workstation/home.nix`)

**Storage**: Files only. `docs/design/<slug>/design.org` and its `img/`
directory, in the designed project. Render stamps in
`~/.cache/design-doc/`, an optimisation that may be deleted.

**Testing**: ERT, `nix build .#test-design-doc -L` (parsing, validation, the
header-argument limit, the batch run, the index block, remarks, the prompt that is sent; diagram
executors stubbed). Real rendering and the look are checked by
[quickstart.md](quickstart.md), on `features.org`.

**Target Platform**: NixOS workstations, graphical Emacs. A terminal frame
shows diagram links instead of images and must not error.

**Project Type**: One Emacs package, one agent skill, config glue

**Performance Goals**: A check re-renders only the diagrams whose source,
header arguments or theme colours changed (about 2 s each for Mermaid). A
check of an unchanged document starts no external process.

**Constraints**: Code in a document is unrestricted in language but runs only
in the agent's sandbox (`design-doc-run`). The tool runs in Emacs, outside
the sandbox: it draws the four diagram languages from a fixed command line
with limited header arguments, and evaluates nothing else (research R6). `design-doc.el`
names no agent: sending goes through a function variable. Tables are at most
90 columns wide.

**Scale/Scope**: About 800 lines in `design-doc.el`, 550 in its suite, a skill
of about 300 lines with two Org reference files, one MCP tool, one shell
command, one ADR, six glossary terms.

All unknowns are resolved in [research.md](research.md) (R1–R14). Five
questions were checked in the running Emacs and the sandbox ("Verified"
there); one check, LaTeX fragments through tectonic, is left as a first task.

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Principle                   | Status | Note                                            |
|-----------------------------|--------|-------------------------------------------------|
| I. Evaluation-time checks   | Pass   | No Nix options. `./skills` is linked whole.     |
|                             |        | `design-doc-run` is a `writeShellApplication`   |
|                             |        | that names Emacs by store path                  |
| II. Determinism             | Pass   | No new inputs. Diagram tools run at Emacs       |
|                             |        | runtime, not at evaluation                      |
| III. Fast default gate      | Pass   | The suite is `packages.test-design-doc`, with   |
|                             |        | its run command in a header comment             |
| IV. Single source of truth  | Pass   | `features.org` is the one description of the    |
|                             |        | display features. Glossary and ADR in the same  |
|                             |        | change. The index block is derived, not written |
| V. Toggleable modules       | N/A    | No module                                       |
| Docs parity (AGENTS/CLAUDE) | N/A    | Neither file lists skills of this kind          |

Post-design re-check: unchanged, pass. Executables (`mmdc`, `plantuml`,
`dot`) are called by name from Emacs through the existing Babel setup, as
today.

One ADR is added: a design document's code runs in the agent's sandbox, and
the user's Emacs only draws diagrams. ADR 0004 (sandbox policy) and ADR 0012
(Emacs renders walkthrough Mermaid) are not contradicted; the new ADR says
where the line is for Org documents and why it is drawn by process.

The spec's assumption that refining reuses review comments and the review
hand-off is **not** followed (research R4). The spec allowed that.

## Project Structure

### Documentation (this feature)

```text
specs/027-system-design-document/
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   ├── document-format.md      # the Org file: sections, decisions, blocks
│   ├── open-design-doc-tool.md # the MCP tool and its checks
│   ├── emacs-commands.md       # mode, commands, the prompts they send
│   └── skill.md                # what the skill obliges the agent to do
├── checklists/requirements.md
└── tasks.md                    # /speckit-tasks
```

### Source Code (repository root)

```text
workstation/emacs/packages/
├── design-doc.el          # new: mode, parser, validator, renderer, index
│                          # block, remark/decide/send/specify commands,
│                          # the batch entry point of design-doc-run
└── design-doc-test.el     # new
tests/design-doc.nix       # new: packages.test-design-doc
flake.nix                  # the packages.test-design-doc attribute
workstation/agents/design-doc.nix
                           # new: the design-doc-run command, imported by
                           # workstation/agents/default.nix
workstation/emacs/config.org
                           # use-package design-doc, the open_design_doc
                           # tool, keys, (dot . t) for Babel, a pointer to
                           # features.org from the Mermaid, PlantUML, Dot,
                           # Live HTML and LaTeX sections
workstation/agents/skills/design-document/
├── SKILL.md               # new: write, refine, specify
├── features.org           # new: the display features, each with an example
└── template.org           # new: the skeleton of a design document
docs/adr/NNNN-design-document-code-runs-in-the-sandbox.md      # new
GLOSSARY.md                # Design document, Design decision, Option,
                           # Remark, Display feature, Proposed feature
.claude/skills/verify-emacs-look/samples/design.org   # new sample, for the look
```

**Structure Decision**: One new package, because validation and rendering
need a suite and must not name an agent. The skill sits in
`workstation/agents/skills/` so every project gets it. The MCP tool is
registered in `config.org` beside `open_walkthrough`, which it mirrors.

## Delivery order

| Order | Story | Content                                            |
|-------|-------|----------------------------------------------------|
| 0     | -     | Verify first: LaTeX check through tectonic, a      |
|       |       | long `open_design_doc` call                        |
| 1     | US2   | `features.org`, format, parser, validator,         |
|       |       | renderer, `open_design_doc`, `design-doc-run`      |
| 2     | US1   | Skill: research and write; `template.org`          |
| 3     | US3   | Decisions: format checks, index block, skill part  |
| 4     | US4   | Remarks, decide, send; skill: refine; change log   |
| 5     | US5   | Proposed features, specify command; skill: specify |

US2 comes before US1 in build order: the agent cannot write a document that
passes before the format and the tool exist. US1 then is usable alone (a
document with decisions written as plain sections would already pass). US3 to
US5 each add checks and one skill section.

## Complexity Tracking

No violations.
