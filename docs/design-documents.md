# Design documents: usage guide

A **design document** is one Org file, `docs/design/<slug>/design.org`, that
Claude writes from your brief. It holds a researched design for a larger change
or a new program. You read it in Emacs, where its diagrams are drawn in the
theme's colours. Open questions are **decisions**, each with options, a
comparison and a recommendation. You settle them by writing **remarks** into
the file and sending them. Claude then updates the document. The file is the
record: a new session needs only its path.

Use one when the work spans several components or has open architectural
questions. For one component with no open question, go straight to a feature
specification. Claude says so when a brief is that small.

## Before you start

- The home configuration is built and activated, so the `design-document` and
  `design` skills, `design-doc.el` and `design-doc-run` are installed.
- Emacs is running and connected to the Claude session (claude-code-ide), so
  the `open_design_doc` MCP tool exists. Without it Claude still writes the
  file and gives you its path, but nothing opens or renders.

## 1. Start a document

Run `/design` with a brief:

```text
/design A service that collects readings from several devices and shows them
on a web page. Existing: the sensor firmware. Out of scope: alerting.
```

The brief can also be a path to a file that holds it. With no brief, `/design`
asks for one. Asking in plain words ("design a service that ...") works too.

What follows:

1. Claude checks the size, and looks for an existing document on the same
   subject. It never overwrites one.
2. It asks at most three questions, about the goal and scope only, never about
   how to build it.
3. It researches the brief, the project's `GLOSSARY.md` and ADRs, the code,
   and outside sources. Outside claims get footnotes; unconfirmed ones end in
   "(unverified)".
4. It writes the file, runs any code in its sandbox, and opens the document in
   Emacs with the diagrams drawn.
5. It reports the path and the number of open decisions, then stops.

Claude touches no file outside `docs/design/<slug>/` (the document and its
`img/`), except a specification you ask for later.

## 2. Read the document

The first screen shows the goal and **Decisions at a glance**: every decision
with its state and recommendation. Emacs rebuilds that index on save; never
edit it by hand.

| Section           | What it holds                                         |
|-------------------|-------------------------------------------------------|
| Brief             | Your brief, verbatim, folded                          |
| Goal and scope    | What the design must achieve, and what it leaves out  |
| Overview          | The overview diagram; existing parts marked as such   |
| Main flows        | One diagram per main flow                             |
| Data, Storage     | Data shapes and schemas as code, an ER diagram        |
| Interfaces        | Interface signatures, no implementations              |
| Decisions         | The open questions, with options and a comparison     |
| Risks             | What could go wrong with this design                  |
| Assumptions       | What the design takes as given                        |
| Proposed features | Slices that can be specified and built on their own   |
| Sources           | The footnotes                                         |
| Change log        | One line per processed remark                         |

A decision is in one of three states:

| State   | Meaning                                                       |
|---------|---------------------------------------------------------------|
| OPEN    | Not settled; the body is written on the recommended option    |
| DECIDED | Settled; "Outcome" names the choice, the other options fold   |
| MOOT    | No longer a question, because another decision made it so     |

A section built on a decision says so in a visible line, such as
"Assumes D1: B". When the decision changes, Claude rewrites those sections.

## 3. Refine it

Keys in a design document, under `C-c C-d`:

| Key         | Command                | What it does                                 |
|-------------|------------------------|----------------------------------------------|
| `C-c C-d r` | `design-doc-remark`    | Write a remark after the element at point    |
| `C-c C-d d` | `design-doc-decide`    | Decide the decision at point, or reopen it   |
| `C-c C-d s` | `design-doc-send`      | Save and send all remarks to Claude          |
| `C-c C-d n` | `design-doc-next-open` | Go to the next OPEN decision                 |
| `C-c C-d f` | `design-doc-specify`   | Ask for a specification of the feature here  |
|             |                        | (`C-u`: of the whole design)                 |
| `C-c C-d R` | `design-doc-render`    | Render every diagram anew                    |
| `C-c C-d c` | `design-doc-check`     | Run the document's checks                    |

A remark is about the element or heading just before it. On a heading,
`C-c C-d r` puts it after the property drawer. With a region active, it goes
after the element where the region ends. Its first line says what you want:

| First line          | Effect                                                   |
|---------------------|----------------------------------------------------------|
| `Decide: B`         | Decide on option B; a reason may follow on later lines   |
| `Reopen`            | Make a DECIDED or MOOT decision OPEN again; the earlier  |
|                     | outcome stays as a dated line                            |
| `Option: <name>`    | Add an option; Claude researches and compares it         |
| anything else       | A question or a change request                           |

`C-c C-d d` writes the `Decide:` remark for you: it offers the options, the
recommended one first, and asks for a reason.

Collect as many remarks as you like, then send them with `C-c C-d s`. Claude
processes each one, removes it, adds a line to the change log and reports what
changed. A decision may lead to new decisions or make others MOOT.

Your own lines in the document are kept: Claude edits with exact replacements
and never rewrites the whole file. You can also give a remark in the
conversation ("on D2: take B"); it is handled as if written at that place.

## 4. Continue later

Start a new session and give the path:

```text
Continue the design document at docs/design/reading-collector/design.org;
decide D2 as recommended.
```

No earlier conversation is needed.

## 5. Hand a feature to spec-driven development

Put point on a proposed feature (`F1`, `F2`, ...) and press `C-c C-d f`.
If a decision the feature assumes is still OPEN, Claude names it and asks
whether to go on with the recommendation. It then runs the project's
specification workflow (`speckit-specify` where `.specify/` exists, otherwise
`to-spec`). The specification links the feature, and the feature gets a
`:SPEC:` property with its path.

For a small design, ask for one specification of the whole document instead:
press `C-u C-c C-d f` anywhere, or `C-c C-d f` outside a proposed feature and
confirm. Claude names every OPEN decision first, and every feature that
already has a specification. The new specification links the document, and
every feature it covers gets the `:SPEC:` property.

## Code and diagrams

Code in a document runs in one of two places (ADR 0013):

- Claude runs `design-doc-run <path>` in its sandbox. It runs the blocks marked
  `:eval yes`, recalculates the tables and checks the LaTeX. It refuses to run
  outside the sandbox, so do not run it yourself.
- Your Emacs, through `open_design_doc`, only draws `mermaid`, `plantuml`,
  `dot` and `html` blocks, with a fixed set of header arguments. It evaluates
  nothing else and reads the file with local variables off.

**Caution:** `C-c C-c` on a block, or recalculating a table yourself, runs the
code in your Emacs with your full access, as in any Org file. A document is
written by an agent from outside sources; read a block before you run it.

After a theme switch, reopen the file or press `C-c C-d R` to redraw the
diagrams in the new colours.

## Troubleshooting

| Symptom                                    | Do this                          |
|--------------------------------------------|----------------------------------|
| "Not checked: ... has unsaved changes"     | Save the buffer, then send again |
| Claude says `open_design_doc` is missing   | Connect Emacs to the session     |
| `C-c C-d` does nothing                     | The file needs `#+DESIGN_DOC: 1` |
| A diagram shows an error line              | Send a remark on it, or ask      |

## Reference

- `workstation/agents/skills/design-document/features.org`: every display
  feature a document can use, with an example. Open it and run
  `M-x design-doc-render` to see them all.
- `workstation/agents/skills/design-document/SKILL.md`: the rules Claude
  follows.
- `workstation/emacs/config.org`, section "Design documents": the Emacs setup.
- `docs/adr/0013-design-document-code-runs-in-the-sandbox.md`: where code
  runs, and why.
- `specs/027-system-design-document/`: the specification and its contracts.
