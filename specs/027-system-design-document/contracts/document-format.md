# Contract: the document format

What `open_design_doc` accepts. The skeleton is
`workstation/agents/skills/design-document/template.org`; this file states
the rules. Entities: [../data-model.md](../data-model.md).

## Skeleton

```org
#+TITLE: Reading collector
:SETTINGS:
#+DATE: [2026-12-05]
#+DESIGN_DOC: 1
#+TODO: OPEN | DECIDED MOOT
#+PROPERTY: header-args :eval no
#+PROPERTY: header-args:mermaid :eval yes
#+PROPERTY: header-args:plantuml :eval yes
#+PROPERTY: header-args:dot :eval yes
#+PROPERTY: header-args:html :eval yes
:END:

* Brief
:PROPERTIES:
:CUSTOM_ID: brief
:VISIBILITY: folded
:END:
#+begin_quote
The user's words.
#+end_quote

* Goal and scope
:PROPERTIES:
:CUSTOM_ID: goal
:END:

* Decisions at a glance
:PROPERTIES:
:CUSTOM_ID: index
:END:
#+BEGIN: design-decisions
#+END:

* Overview
:PROPERTIES:
:CUSTOM_ID: overview
:ASSUMES: d1=B
:END:
Assumes [[#d1][D1]]: B.

#+name: overview
#+begin_src mermaid :file img/overview.svg :width 640
flowchart LR
  device --> collector --> store
#+end_src

* Data
:PROPERTIES:
:CUSTOM_ID: data
:END:
#+begin_src rust
struct Reading { device: DeviceId, at: Timestamp, value: f64 }
#+end_src

#+name: volume
#+begin_src python :eval yes :results output
print(40 * 86400 // 10, "readings a day")
#+end_src

| devices | per day |  total |
|---------+---------+--------|
|      40 |    8640 | 345600 |
#+TBLFM: $3='(* (string-to-number $1) (string-to-number $2))

* Decisions
:PROPERTIES:
:CUSTOM_ID: decisions
:END:
** OPEN D1 Where are readings stored?
:PROPERTIES:
:CUSTOM_ID: d1
:RECOMMENDED: B
:END:
*** A: One file per device
*** B: An embedded database
*** Comparison
*** Recommendation

* Assumptions
* Proposed features
** F1 Collector
:PROPERTIES:
:CUSTOM_ID: f1
:ASSUMES: d1=B
:END:
* Sources
* Change log
```

(`CUSTOM_ID` drawers of the last four sections are left out here.)

## Rules

Each failed rule is one error line, `<place>: <what is wrong>`.

**File**

- F1. `#+DESIGN_DOC: 1`, `#+TITLE:`, the `#+TODO:` line and the five
  `header-args` properties of the skeleton are present.
- F2. The required sections exist, each once, in the order of the data
  model, and `brief` has `:VISIBILITY: folded`.
- F3. A section has a body or is absent; a heading with no content is an
  error. (That an absent `storage` is explained in one line is the skill's
  rule and is not checked.)
- F4. No file-local variables, `#+BIND:`, `#+SETUPFILE:` or `#+INCLUDE:`.
- F5. Every `file:` link to an image points inside the document's
  directory.

**Decisions**

- D1. Every second-level heading under `decisions` has a state, a unique
  `CUSTOM_ID` `dN` and the title prefix `DN`.
- D2. OPEN: at least two options, a "Comparison" with a table, a
  "Recommendation", and `RECOMMENDED` naming an option or `none`.
- D3. DECIDED: `CHOSEN` names an option, `DECIDED` is a timestamp,
  "Outcome" exists, every other option has `:VISIBILITY: folded`.
- D4. MOOT: "Outcome" exists.
- D5. `DEPENDS` names existing decisions and, where given, existing
  options; the dependencies have no cycle.
- D6. Every `ASSUMES` pair is consistent with its decision (data model).
- D7. The body of each section with `ASSUMES` contains a link to each
  decision it names.

**Blocks**

The drawn languages are `mermaid`, `plantuml`, `dot` and `html`; Emacs
executes them. Every other language is code; only `design-doc-run` executes
it, in the sandbox, and only where the block says `:eval yes`.

- B1. A `mermaid`, `plantuml` or `dot` block has `#+name:` and
  `:file img/<name>.svg`; names are unique.
- B2. Header arguments of a drawn block are among `:file`, `:width`,
  `:height`, `:exports`, `:results`, `:eval`, `:fold` and, for Mermaid,
  `:theme`. No `#+HEADER:` line or `header-args` property other than those
  of F1 adds to them.
- B3. PlantUML source has no `!include`, `!import` or remote theme; `dot`
  source has no `image` or `imagepath` attribute.
- B4. Each drawn block renders; the error line carries the tool's first
  error line.
- B5. A source block of more than 40 lines has `:fold yes`.
- B6. A code block with `:eval yes` has a result in the file (so
  `design-doc-run` was run), and its `:file`, if any, is under `img/`. Its
  language and its other header arguments are not limited.
- B7. A code block without `:eval yes` is never executed by either side.

**Tables and text**

- T1. No table row is longer than 90 columns.
- T2. No cell holds `#ERROR`. Formulas may be Calc or Lisp; tables are
  recalculated by `design-doc-run` only, never by the tool.
- T3. Every footnote reference has a definition.

**Features**

- P1. Every second-level heading under `features` has a unique `CUSTOM_ID`
  `fN` and a body.

With `#+DESIGN_DOC: sample` only F1, F4, F5 and the block, table and text
rules apply.

Not errors, but counted in the result: remarks still in the file, LaTeX
fragments not checked.
