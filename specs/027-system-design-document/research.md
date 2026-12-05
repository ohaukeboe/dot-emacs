# Research: System Design Document

Decisions for [plan.md](plan.md) (R1–R14). Each: what was chosen, why, what else was
considered.

## R1. Form: a skill, a small Emacs package and one MCP tool

**Decision**: Skill `design-document` (agent side), `design-doc.el` (Emacs
side), MCP tool `open_design_doc` between them.

**Rationale**: The agent's sandbox cannot start a browser (ADR 0012), so it
cannot run `mmdc`, and it has no theme. Only Emacs can render the diagrams the
way the user will see them and say which failed. That needs a tool. The
checks (FR-014, FR-015, FR-020, FR-022, FR-023) need code with a suite, hence
a package. What to research and how to write is prose for the agent, hence a
skill.

**Alternatives**: Skill only, the user presses `C-c C-c` on each block:
fails FR-019 and FR-020. A major mode derived from Org: gains nothing over a
minor mode and loses Org's own hooks and the document look's conditions.

## R2. Where a document lives

**Decision**: `docs/design/<slug>/design.org`, images in `img/` beside it,
relative to the session's working directory. A project that wants another
directory says so in its `CLAUDE.md` or `AGENTS.md`; the skill reads that
first. Outside a repository the same relative path is used under the
directory the session runs in. Images are committed with the document.

**Rationale**: One directory per document keeps the images' names short and
makes a document movable. The agent can write only under its working
directory, so "a place the user can configure" (FR-034) is the directory the
session is started in, plus the project's instruction file. No Emacs option
is needed.

**Alternatives**: `specs/`: that is Spec Kit's, and a design document may
lead to several specs. Images in `~/.cache`: the document would not read
outside the user's Emacs (FR-024) nor on another machine before a render.

## R3. Rendering, and the theme

**Decision**: Every diagram block names its image: `:file img/<name>.svg`.
`open_design_doc` executes the diagram blocks, so the file holds
`#+RESULTS:` links, which `org-startup-with-link-previews` shows on open
without executing anything (FR-019). A stamp per block (hash of source,
header arguments and the theme's colours) is kept in `~/.cache/design-doc/`;
a block is executed again only when its stamp differs or its image is
missing. On opening a document whose stamps were made under other theme
colours, `design-doc-mode` renders the stale blocks from an idle timer, one
per tick (`design-doc-rerender-on-theme-change`, default on).

Mermaid already follows the theme (`oh/ob-mermaid--config`). PlantUML and
Graphviz do not. In a design document the renderer passes the theme to them
on the command line: PlantUML `-tsvg -SbackgroundColor=transparent
-SdefaultFontColor=… -SarrowColor=… -S<element>BackgroundColor=…
-S<element>BorderColor=… -Sshadowing=false`, Graphviz `-Tsvg
-Gbgcolor=transparent -Ncolor=… -Nfontcolor=… -Ecolor=… -Efontcolor=…`,
with the `default` and `shadow` faces' colours. Both were rendered this way
and drawn with librsvg, the SVG library Emacs uses: text, lines and shapes
show on the dark background (verified 2026-12-05, PlantUML 1.2026.10).
`dot` joins `org-babel-load-languages` in `config.org`; it was not loaded.

**Rationale**: Committed images plus stamps outside the repository keep the
file self-contained and the repository free of render state. Re-rendering on
a theme change rewrites committed SVGs; that is the price of FR-019's "theme
colours", and the option turns it off for a user who switches themes often.

**Alternatives**: Render in the agent: impossible (sandbox). No `:file`, the
config's default cache: images outside the project. A stamp inside the
document: churns the file on every theme change.

## R4. Refining: remarks in the document, not review comments

**Decision**: The user's input is a `remark` special block placed after the
element it is about. `design-doc-remark` inserts one at point;
`design-doc-decide` inserts one under a decision with the chosen option;
`design-doc-send` saves the file and sends one prompt: "process the remarks
in <path>". The agent acts on each remark, removes it, and records it in the
document's change log.

**Rationale**: A remark's position is its context, so nothing is retyped
(FR-025, SC-007). The file is the whole state, so a new session continues
from it (FR-029) and nothing is lost with Emacs. Several remarks batch
naturally. It works outside a repository.

**Alternatives**: magit-review comments and the review hand-off (the spec's
default): comments are anchored to Magit sections, live in memory per
repository toplevel, and end in outcomes and threads, which the document
replaces. Adding an Org target type would touch the hand-off buffer, keys,
routes and decoration for no gain. Org's own inline comments or TODO items:
no clear "consumed" state, and they collide with the user's own notes.

## R5. How a decision is written

**Decision**: A decision is a second-level heading under "Decisions" with a
TODO keyword from `#+TODO: OPEN | DECIDED MOOT`, a `CUSTOM_ID` (`d1`, `d2`, …)
and properties `RECOMMENDED`, `CHOSEN`, `DECIDED`, `DEPENDS`. Options are
its child headings titled `A: …`, `B: …`; then "Comparison" (a table) and
"Recommendation"; when decided, "Outcome". A section that depends on
decisions carries `:ASSUMES: d1=B d3=A` and a visible line linking them.
Rejected options of a decided decision get `:VISIBILITY: folded`.

**Rationale**: Org's own TODO states give faces, cycling, sparse trees and
agenda for free, and the properties make FR-014 to FR-017 and SC-006
checkable by code: a section whose `ASSUMES` disagrees with a decision's
`CHOSEN` is an error the tool reports.

**Alternatives**: Free prose with a convention: nothing can be checked.
Decisions as separate files (ADR style): the user asked for one document.

## R6. Where code runs: in the sandbox; Emacs only draws

**Decision**: A design document may run code: source blocks in any Babel
language (Python, shell, Emacs Lisp, …) and table formulas, Lisp ones
included. Code runs in two places, and which one is fixed by what it is:

- **In the agent's sandbox**, by `design-doc-run <path>`: a batch Emacs that
  executes every block marked `:eval yes` except the four drawn languages,
  recalculates every table, checks the LaTeX fragments, and saves. This is
  ordinary agent shell work, so the sandbox baseline (ADR 0004) bounds what
  it can touch: the project directory and the temp directory. The command
  refuses to run outside the sandbox, by the test `agent-sandbox-probe`
  uses (a write to `$HOME` must fail).
- **In the user's Emacs**, by `open_design_doc`: only `mermaid`, `plantuml`,
  `dot` and `html` blocks, because they need the browser the sandbox cannot
  start (ADR 0012) or the theme's colours. Emacs passes their source to a
  fixed command line. For these four the header arguments are limited to
  `:file` (under `img/`, no `..`), `:width`, `:height`, `:exports`,
  `:results`, `:eval`, `:fold` and Mermaid's `:theme`. Emacs recalculates
  no table and evaluates no formula; it reads the file with
  `enable-local-variables` nil.

The document's default is `#+PROPERTY: header-args :eval no`, with
`:eval yes` for the four drawn languages. Most code in a design document is
a data shape to read, not to run; a block that should run says `:eval yes`.

**Rationale**: The user wants few limits on what a document may compute, and
one hard line: no code that touches files outside the sandbox. Lisp cannot
be confined inside the running Emacs, so the line is drawn by process, not
by inspecting code. A batch Emacs in the sandbox ran a Python block, a
`dot` and a `plantuml` block and a Lisp table formula and wrote the results
into the file (verified 2026-12-05). The header-argument limit on the four
drawn languages is what keeps that line: `:var`, `:dir` and `:cmdline`
would evaluate Lisp or pick an executable in the user's Emacs.

**Alternatives**: An allowlist of languages and no Lisp formulas (this
plan's first version): rejected by the user as too narrow. Everything in the
user's Emacs: full access for agent-written code, against ADR 0004. Emacs
starting its own bubblewrap: a second sandbox policy to keep equal to the
first.

**Residual**: When the user presses `C-c C-c` on a block, or
recalculates a table, in their own Emacs, it runs with their access, as
in any Org file; `:eval no` as the default makes that a deliberate act for
code blocks. PlantUML's `!include` and Graphviz's `image` attribute can
read a local file into a picture; both are refused in the source of a
block. An `html` page runs script in headless Chromium with the network,
as it does when executed by hand today.

## R7. One description of the display features

**Decision**: `workstation/agents/skills/design-document/features.org`. One
heading per feature: what it is for in a design document, how it is written,
its limits, and a working example. The skill tells the agent to read it
before writing. The config sections that implement a feature (Mermaid,
PlantUML, Live HTML, LaTeX previews, fold) get one line pointing at it.
It is marked `#+DESIGN_DOC: sample`, so the mode and the block, table and
text rules apply to it but not the section and decision rules; the
quickstart renders it.

**Rationale**: FR-021 and SC-010 ask for one place. An Org file that is its
own example cannot describe syntax that does not render without the
quickstart showing it.

**Alternatives**: Generate it from `config.org`: the prose there explains
the implementation, not when to use a feature. A section of `SKILL.md`:
Markdown cannot be rendered as a sample.

Features at the start: Mermaid (flowchart, sequence, state, ER), PlantUML
(component, class, deployment, C4), Graphviz `dot` (dependency and other
free-form graphs), source blocks with `:fold yes`, executed blocks (Python
and others, for a computed figure or a plot written to `img/`), tables with
Calc and Lisp formulas, LaTeX fragments, `html` blocks (interface sketches
only), link targets and internal links, `VISIBILITY` properties, footnotes
for sources. ditaa is left out: Mermaid, PlantUML and `dot` cover its uses.

## R8. The decision index is derived

**Decision**: The list of decisions near the top is an Org dynamic block,
`#+BEGIN: design-decisions`, written by `design-doc.el` from the decision
headings: id (a link), title, state, recommended or chosen option, what it
depends on. The tool and `before-save-hook` update it. The document's status
(draft or settled) is its first line.

**Rationale**: FR-014 wants the state in two places; deriving one from the
other keeps them equal (constitution IV). The table's text stays in the
file, so it reads outside Emacs.

**Alternatives**: The agent maintains the table: it drifts. A column view:
it shows properties but not a link per row nor the status line.

## R9. Checking LaTeX, tables and width

**Decision**: `design-doc-run` recalculates the tables; `open_design_doc`
then reports a cell `#ERROR`, a table row longer than 90 columns (FR-022)
and a source block longer than 40 lines without `:fold yes` (FR-023).
LaTeX fragments are checked by `design-doc-run`: it compiles them with
tectonic, as the preview does, and reports the first error of each failing
fragment. If that proves impractical the count is reported as unchecked.

**Rationale**: Org main's `org-latex-preview` has only asynchronous compile
functions (checked in the running Emacs, Org 10.0-pre), so the tool cannot
wait for a fragment's error. The sandbox may write tectonic's cache, so the
check can run there.

## R10. Research by the agent

**Decision**: The skill sets the order: read the brief; ask at most three
scope questions, only if the goal is unclear; read the project's glossary,
ADRs and the code the change touches; search outside sources for each open
question, in parallel subagents when the questions are independent; then
write. Every outside claim gets a footnote to its source; an unverified
claim is marked `(unverified)`. Without network the document says so in its
first lines.

**Rationale**: FR-002, FR-003, FR-010 and the user's standing subagent rules.

## R11. Handing off to spec-driven development

**Decision**: The last section, "Proposed features", holds one heading per
feature with `CUSTOM_ID` (`f1`, …), what it delivers, the sections it covers
and `:ASSUMES:`. `design-doc-specify` on such a heading sends: "Use the
design-document skill: specify <path>#f2". The skill then names the open
decisions in that feature's `ASSUMES` and asks whether to go on with the
recommendations (FR-033), and runs the project's spec workflow
(`speckit-specify` where `.specify/` exists, else `to-spec`) with a
description that links the document and does not copy it.

**Rationale**: The existing workflows take any description. Only the check
for open decisions and the link back are new.

## R12. Sending

**Decision**: `design-doc-send-function`, set in `config.org` to
`claude-review-paste`, called with the prompt. The prompt always goes to the
project's main instance, never a thread.

**Rationale**: Same seam as `magit-review-send-function` and
`walkthrough-request-function`; the package names no agent.

## R13. Concurrent edits

**Decision**: `design-doc-send` saves the buffer first. Before its first
edit of a refine run the agent calls the tool with `show` false, so unsaved
changes in Emacs stop the run before anything is written. The tool refuses
with one line when the document's buffer has unsaved changes, and otherwise
reverts it before checking. After rendering, the tool saves, so the agent
must read the file again before its next edit; the skill says so. The agent
edits with exact-string edits, never by rewriting the whole file after the
first run.

**Rationale**: FR-028, SC-009. `global-auto-revert-mode` is on with a
one-second interval, so an unmodified buffer follows the agent's edits. The
agent's edit tool already refuses a file that changed since it was read.

## R14. Testing

**Decision**: `design-doc-test.el` in `packages.test-design-doc`, batch
Emacs, with the Babel executors replaced by stubs that write a file or
signal. Covered: parsing, every validation rule of the contracts, the
header-argument limit, which blocks each side executes, the batch entry
point of `design-doc-run` (Emacs Lisp in the same package), stamps, the index block, remark insertion and removal detection,
the decide prompt, the send and specify prompts. Not covered there: real
`mmdc` and PlantUML output, the theme, the look; these are the quickstart.

**Rationale**: Constitution III. The Mermaid executor lives in `config.org`,
not in a package, so a sandboxed render test would test a copy of it.

## Verified

Checked on 2026-12-05, in the user's running Emacs and in the agent sandbox.

| #  | Question                                | Result                  |
|----|-----------------------------------------|-------------------------|
| V1 | Themed PlantUML and Graphviz SVG that   | Yes; rendered and drawn |
|    | librsvg draws                           | with librsvg (R3)       |
| V2 | A tool call that blocks 25 s is not     | Yes; a 25 s evaluation  |
|    | cut off                                 | returned its value      |
| V3 | Org main compiles LaTeX fragments       | No; async only. Checked |
|    | synchronously                           | in the sandbox (R9)     |
| V4 | `:VISIBILITY: folded` with              | Yes; folded, the next   |
|    | `org-startup-folded` `nofold`           | heading stays open      |
| V5 | Batch Emacs in the sandbox runs Python, | Yes; results written    |
|    | `dot`, PlantUML and a Lisp formula      | into the file (R6)      |
| V6 | tectonic, run by batch Emacs in the     | Yes; exit 1 and a `! `  |
|    | sandbox, compiles a valid fragment and  | line naming the error;  |
|    | fails an invalid one                    | one run per fragment    |

V6 (2026-12-05): `design-doc-run` writes each fragment into a small document
(`design-doc-latex-preamble`: article, amsmath, amssymb) and runs `tectonic -p
--untrusted --chatter minimal` on it, as the preview's own command does
without the preview preamble. A failing fragment's error is the text after
the first `! ` line, e.g. `File ended while scanning use of \frac.` The first
call fetched the bundle into `~/.cache/tectonic` (allowed in the sandbox) and
took 24 s; later calls take about a second. Without tectonic on PATH the
fragments are reported as unchecked.

V2 was measured through the IDE's evaluate tool, not a
`claude-code-ide-make-tool` tool; both are served by the same Emacs. The
first task repeats it with `open_design_doc` itself. Still unproven, and a
first task: the tectonic fragment check of R9.
