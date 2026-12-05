# Data Model: System Design Document

How the spec's entities are represented. The file's exact syntax and the
checks are in [contracts/document-format.md](contracts/document-format.md).

## Design document

One Org file, `<dir>/<slug>/design.org`.

| Field           | Representation                                        |
|-----------------|-------------------------------------------------------|
| Title           | `#+TITLE:`                                            |
| Format version  | `#+DESIGN_DOC: 1` (turns `design-doc-mode` on)        |
| Created         | `#+DATE:`                                             |
| Decision states | `#+TODO: OPEN | DECIDED MOOT`                         |
| Brief           | Section `brief`, folded: the user's words, quoted     |
| Status          | Derived: draft while a decision is OPEN, else settled |
| Sections        | Top-level headings with fixed `CUSTOM_ID`s            |
| Images          | `img/<name>.svg` beside the file                      |

`#+DESIGN_DOC: sample` marks a file that only shows display features
(`features.org`): the mode and the block, table and text rules apply; the
section, decision and feature rules do not.

The brief carries `:VISIBILITY: folded`, so the first screen shows the
title, the goal and the index (SC-004).

Sections, in order (`CUSTOM_ID`): `brief`, `goal`, `index`, `overview`,
`flows`, `data`, `storage`, `interfaces`, `decisions`, `risks`,
`assumptions`, `features`, `sources`, `log`. Required: `brief`, `goal`,
`index`, `overview`, `decisions`, `assumptions`, `features`, `sources`.

## Design decision

A second-level heading under `decisions`.

| Field       | Representation                   | Rule                        |
|-------------|----------------------------------|-----------------------------|
| Id          | `CUSTOM_ID` `dN`, shown as `DN`  | Unique, never reused        |
| State       | TODO keyword                     | OPEN, DECIDED or MOOT       |
| Question    | Heading text and first paragraph | Required                    |
| Criteria    | Columns or rows of "Comparison"  | At least two                |
| Recommended | `:RECOMMENDED:` letter or `none` | Names an option             |
| Chosen      | `:CHOSEN:` letter                | Required when DECIDED       |
| Decided on  | `:DECIDED:` inactive timestamp   | Required when DECIDED       |
| Depends on  | `:DEPENDS:` `d1=A d4`            | Ids exist; no cycle         |
| Affects     | `:AFFECTS:`, written by Emacs    | Reverse of DEPENDS          |
| Outcome     | Child heading "Outcome"          | Required when DECIDED, MOOT |

State transitions:

```text
OPEN ──choose──▶ DECIDED ──reopen──▶ OPEN
OPEN ──another decision makes it moot──▶ MOOT ──reopen──▶ OPEN
```

- OPEN → DECIDED: the agent, on a remark that chooses. It sets `CHOSEN` and
  `DECIDED`, writes "Outcome" (option, reason), folds the other options, and
  updates every section whose `ASSUMES` names the decision.
- DECIDED → OPEN or a new choice: "Outcome" keeps the earlier outcome as a
  dated line (FR-017).
- → MOOT: "Outcome" says which decision made it moot. Never deleted.

## Option

A child heading of a decision, titled `<letter>: <name>`.

- Body: what it is, what it means for this system, and a diagram or data
  shape where it differs in structure (FR-013).
- An option the user added is marked in its first line: "Added by the user".
- In a DECIDED decision, every option but the chosen one has
  `:VISIBILITY: folded`.

## Assumption of a section

`:ASSUMES: d1=B d3=A` on any heading outside `decisions`, plus a visible
line with links. Rule: for each pair, the decision exists and the option
exists; when the decision is OPEN the option equals `RECOMMENDED`; when
DECIDED it equals `CHOSEN`; a MOOT decision may not be assumed.

## Remark

A `remark` special block, written by the user (or by `design-doc-remark`,
`design-doc-decide`), directly after the element or heading it is about.

| Kind       | First line of the block             | Agent does           |
|------------|-------------------------------------|----------------------|
| Decide     | `Decide: B` then an optional reason | OPEN → DECIDED       |
| Reopen     | `Reopen` then a reason              | DECIDED/MOOT → OPEN  |
| Add option | `Option: <name>` then a description | Adds it to the table |
| Other      | Free text: a question or a change   | Changes the document |

A remark exists only until the agent has acted on it. Then it is removed
and a line is added to `log`: date, where, the remark's text, what changed.

## Proposed feature

A second-level heading under `features`, `CUSTOM_ID` `fN`, in build order.
Body: what it delivers; links to the sections it covers; `:ASSUMES:`.
`:SPEC:` holds the path of the specification once one was written.

## Source

An Org footnote: a URL with its title and the date read, or a project path.
Section `sources` lists them. An unverified claim ends in `(unverified)`.

## Display feature

A heading of `features.org`: name, use in a design document, syntax, limits,
example. Not stored in a design document.

## Render stamp

Outside the document: `~/.cache/design-doc/<sha1 of the file's path>.eld`,
an alist from image path to the hash of the block's source, its header
arguments and the theme's colours. Deleting it only costs a render.
