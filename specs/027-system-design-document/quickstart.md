# Quickstart: System Design Document

Validation after implementation. Formats and results are in
[contracts/](contracts/); this file only says what to run and what to see.

## Prerequisites

- The home configuration is built and activated, so the skill and
  `design-doc.el` are installed.
- Emacs is running with a Claude instance for the project used below.

## 1. The suite

```bash
nix build .#test-design-doc -L
```

Expect: all tests pass.

## 2. The display features render (US2, FR-021, SC-010)

1. Open `workstation/agents/skills/design-document/features.org` in Emacs.
2. `M-x design-doc-render`.

Expect: every example shows as it claims: Mermaid, PlantUML and Graphviz
diagrams in the theme's colours on a transparent background, a folded long
block, a Python block with its result, a table whose computed column is
filled, typeset mathematics, a live page.
Switch the theme and reopen the file: the diagrams follow.

For the look alone, from the agent sandbox:

```bash
bash .claude/skills/verify-emacs-look/render.sh \
  .claude/skills/verify-emacs-look/samples/design.org "$TMPDIR/design.png"
```

Expect: decision states, the index table and a remark block drawn as
designed (diagrams show as links here; the sandbox has no browser).

## 3. A document from a brief (US1, US3, SC-001 to SC-005)

In a scratch repository, tell Claude:

> Design a service that collects readings from several devices and shows
> them on a web page.

Expect:

- At most three questions, none about how to build it.
- `docs/design/<slug>/design.org` opens in Emacs, diagrams visible.
- The first screen shows the goal and the index with every decision, its
  state and its recommendation.
- At least one OPEN decision with two options, a comparison table and a
  recommendation.
- Data shapes and, if storage is proposed, a schema and an ER diagram.
- `git status` shows only files under `docs/design/<slug>/`.

## 4. Code runs in the sandbox only (research R6)

In a copy of the document add a Python block marked `:eval yes` that prints
a number, a table with a Lisp formula, and a Python block marked
`:eval yes` that writes a file to `~/design-doc-escape`. Ask Claude to
check the design document.

Expect: Claude runs `design-doc-run`; the first block and the table get
their results; the third block fails with a read-only file system error,
reported as one error line, and `~/design-doc-escape` does not exist.

Run `design-doc-run` yourself in a terminal: it refuses, exit 2.

Then, one at a time, and have Claude call `open_design_doc`:

- a `mermaid` block with `:cmdline -p x.json`;
- a `plantuml` block with `!include /etc/passwd`;
- a Python block marked `:eval yes` with its `#+RESULTS:` deleted;
- a diagram with a syntax error;
- a section with `:ASSUMES: d1=A` while D1 recommends B.

Expect: one error line each, as in
[contracts/open-design-doc-tool.md](contracts/open-design-doc-tool.md), and
no block executed by Emacs except the four drawn languages.

## 5. Refine (US4, SC-006, SC-007, SC-009)

1. Write a line of your own in "Goal and scope" and save.
2. On an OPEN decision, run `design-doc-decide` and pick the option that is
   not recommended.
3. On a paragraph elsewhere, run `design-doc-remark` and ask a question.
4. Run `design-doc-send`.

Expect: the decision is DECIDED with an outcome and today's date; the other
option is folded; every section that assumed it now matches; both remarks
are gone and the change log has two lines; your own line is untouched; the
conversation lists what changed.

Then reopen the decision with a `Reopen` remark and send: "Outcome" keeps
the earlier choice as a dated line.

## 6. A new session (FR-029)

Start a new Claude session and say: "Continue the design document at
`docs/design/<slug>/design.org`; decide D2 as recommended."

Expect: it does, without asking for earlier context.

## 7. Specify (US5, SC-008)

On a proposed feature, run `design-doc-specify` while a decision it assumes
is OPEN.

Expect: Claude names that decision and asks. After the answer, a
specification is written that links the document, and the feature has a
`:SPEC:` property.

## Validation

Run on 2026-12-05 with the built configuration, in the user's Emacs. The agent
steps were run by fresh subagents given only the prompt, with the user's keys
simulated through the commands (`design-doc-decide`, `design-doc-remark`,
`design-doc-send`, `design-doc-specify`) and the sent prompt captured.

| Section          | Result                                                    |
|------------------|-----------------------------------------------------------|
| 1. Suite         | Pass, 73 tests                                            |
| 2. Features      | Pass after fixes; theme switch not tried                  |
| 3. From a brief  | Pass: opened, 5 diagrams, 3 OPEN decisions, files only    |
|                  | under `docs/design/reading-collector/`                    |
| 4. Sandbox       | Pass in the sandbox; the refusal outside it is left to    |
|                  | the user (exit 2 expected)                                |
| 5. Refine        | Pass: decide, question, then reopen; user's line kept     |
| 6. New session   | Pass: decided D3 from the path alone                      |
| 7. Specify       | Pass up to the question: named D1 and D2, both OPEN;      |
|                  | the specification workflow was not run in this repository |

Fixed on the way:

- `ob-plantuml` and `ob-dot` were not loaded in the running Emacs, and the
  buffer-local theming then hid their `:results file` default: the renderer
  now loads a drawn language's library first, and theming loads both.
- A Mermaid error reported mmdc's progress line; the error line now names the
  error (`overview: Error: Lexical error on line 3. Unrecognized text.`).
- The decision index was aligned on the raw link text, so its columns broke
  once Org showed the links; it is now aligned by Org.
- The tool's own saves no longer leave `design.org~` beside the document.
- A dashed outline from Mermaid's `classDef` is not drawn by Emacs; existing
  parts are marked "(existing)" in their label (`features.org`).
- A display formula with `\text{}` was previewed as the fragment before it;
  `features.org` keeps display math to plain symbols.
- The skill now says: a new document has no change log; pick and record a
  target language when none is given; research a decision added in Refine;
  record a reason that contradicts the comparison and say so; a dependent
  decision stays OPEN on a reopen; a subsection counts its parent's ASSUMES.

SC-009: ten single-remark updates, each by a fresh agent on one remark (a
question, a change, decide, reopen, add an option, decide again, a source,
an assumption, a split feature, a new decision). The user's own line in
"Goal and scope" and the brief were unchanged after every round; the change
log had ten lines; the document opened after each. Two fixes came of it:
`design-doc-remark` in a heading's property drawer now puts the remark after
the drawer, and the skill forbids renumbering a `CUSTOM_ID` (one round had
renumbered F2 to F3 when splitting a feature).

Not done: section 7 after the user's answer.

Research V2 repeated with the tool itself: `features.org` with eight new
diagrams came back from `open_design_doc` in about 9 s, not cut off.
