---
name: design-document
description: 'Write and refine a system design document for a larger change or a new program - an Org file in docs/design/<slug>/design.org, researched, with diagrams, open decisions laid out as options with a comparison and a recommendation, opened in the user''s Emacs. Use when the user asks for a system design, a design document or a design spec for something to build; when a prompt says "Use the design-document skill: process the N remarks in <path>"; and when it says "write a specification for <path>#fN" or "write a specification for the whole design in <path>".'
---

# Design document

A **design document** is one Org file, `<design dir>/<slug>/design.org`, that
you write from the user's brief and the user reads in Emacs. Diagrams are drawn
there, in the theme's colours. Open questions are **decisions**: options, a
comparison and a recommendation. The user settles them by writing **remarks**
into the file and sending them; you then update the document. The file, not
the conversation, is the record: a new session needs only its path.

Three invocations, by the prompt:

- a request for a design: **Write** below;
- "process the N remarks in <path>": **Refine**;
- "write a specification for <path>#fN" or "... for the whole design in
  <path>": **Specify**.

Two files beside this one are part of the skill. Read both before writing:

- `features.org`: every display feature a document may use, how it is written,
  its limits, and a working example. Use only these, written as shown there.
- `template.org`: the skeleton, every section in order, with a comment under
  each heading saying what goes there and when the section is left out.

The rules the file must pass are checked by the `open_design_doc` MCP tool;
each failure comes back as one line `<place>: <problem>`.

## Where the document goes

`docs/design/<slug>/design.org` under the session's working directory, with
its images in `img/` beside it. If the project's `CLAUDE.md` or `AGENTS.md`
names another directory for design documents, use that. Outside a repository
the same relative path is used under the working directory. The slug is short,
lowercase, words joined by hyphens.

## Write

1. **Size.** If the request is small enough for one feature specification (one
   component, no open architectural question), say so and offer to go on
   anyway. Stop until the user answers.
2. **Existing document.** Look under the design directory for a document on the
   same subject. If one exists, ask whether to continue it. Never overwrite a
   document.
3. **Questions.** Ask at most three, and only when the goal or the scope is
   unclear. Never ask how to build it: how is what the document answers.
4. **Research**, in this order:
   - the brief;
   - the project's `GLOSSARY.md` and the ADRs in `docs/adr/` that touch the
     area; use the glossary's terms;
   - the code the change touches, and what already exists that it can build on;
   - outside sources for each open question: documentation, standards, known
     designs. When the questions are independent and need more than a page or
     two each, research them in parallel subagents, each told to return the
     sources it read with title, URL and date.
   Every outside claim gets a footnote to its source. A claim no source
   confirmed ends in "(unverified)". When no outside source could be read (no
   network), the first line of "Goal and scope" says so.
5. **Write** the file from `template.org`:
   - The brief verbatim in a quote block, in the folded "Brief" section.
   - Every question with two or more workable approaches is an OPEN decision
     (see **Decisions**). A question with one workable approach is plain design,
     with one sentence on what was ruled out and why.
   - The body is written on the recommended options; each section that depends
     on a decision carries `:ASSUMES:` and a visible "Assumes" line.
   - An overview diagram; one diagram per main flow; data shapes and schemas as
     code in the target language; interface signatures. No implementations.
     When the brief and the project name no language, pick one and say so
     under "Assumptions".
   - Existing parts are marked as existing, in the prose and in the diagrams
     (in a diagram's labels, as `features.org` shows).
   - A diagram too large to read at the text width (about 15 nodes) is split
     into an overview and one diagram per area.
   - Diagrams grow down, not across. Emacs scales an image down to the text
     width, so a wide diagram gets small, unreadable text. Write
     `flowchart TD`, never `flowchart LR`; leave Graphviz at its default
     top-to-bottom `rankdir`; give a sequence diagram at most about four
     participants. Put branches below one another, not side by side.
   - If a diagram kind cannot be rendered on this machine (the tool reports
     it), use another kind from `features.org` or report the gap.
   - When no storage is proposed, leave "Storage" out and say why in one line
     in the overview.
   - Assumptions listed; sources as footnotes, defined under "Sources".
   - The last section is **Proposed features** (see **Proposed features**).
   - Never write the index table or `:AFFECTS:`: Emacs derives them.
6. **Run code.** If the document has a block marked `:eval yes`, a table
   formula (`#+TBLFM:`) or LaTeX, run `design-doc-run <path>` with the shell
   tool and fix what it reports. It runs in your agent box, executes those
   blocks, recalculates the tables, checks the fragments and saves the file.
7. **Open.** Call `open_design_doc` with the absolute path. Read the file again
   after each call (the tool saves it). Fix every error line and call again
   until it answers "Opened".
8. **Report** in a few lines: the path, the number of open decisions, and the
   keys: `C-c C-d r` writes a remark, `C-c C-d d` decides the decision at
   point, `C-c C-d s` sends the remarks. Then stop.

## Decisions

A decision is a second-level heading under "Decisions":

```org
** OPEN D2 How are devices found?
:PROPERTIES:
:CUSTOM_ID: d2
:RECOMMENDED: A
:DEPENDS: d1=B
:END:
What has to be decided, and why it matters for this system.
*** A: A static list
*** B: Discovery over mDNS
*** Comparison
| criterion      | A | B |
|----------------+---+---|
*** Recommendation
```

- Ids are `d1`, `d2`, ... in order of writing, never reused; the title starts
  with the id in capitals.
- Two or more options, titled `<letter>: <name>`. Each says what it is, what it
  means for this system, and shows a diagram or data shape where it differs in
  structure from the others.
- "Comparison" is a table of the options against named criteria (at least
  two). If it would be wider than 90 columns, write one list per option under
  the same criteria instead, still under a table of the criteria and a one-word
  verdict per option.
- "Recommendation" names the option and the reason. With no recommendation,
  `:RECOMMENDED: none` and what would settle it.
- `:DEPENDS:` names decisions this one hinges on, as `dN=X` or `dN`.
- A section built on a decision carries `:ASSUMES: d1=B d3=A` in its drawer and
  a visible line `Assumes [[#d1][D1]]: B.` For an OPEN decision the option is
  the recommended one; for a DECIDED one the chosen one. A MOOT decision is
  never assumed.

## Proposed features

The last section. One second-level heading per slice that can be specified and
built on its own, in build order:

```org
** F1 Collector
:PROPERTIES:
:CUSTOM_ID: f1
:ASSUMES: d1=B
:END:
What it delivers, and links to the sections it covers: [[#overview]], [[#data]].
Assumes [[#d1][D1]]: B.
```

## Refine ("process the N remarks in <path>")

1. Before any edit, call `open_design_doc` with `show` false. If it answers
   "Not checked: ... has unsaved changes in Emacs", ask the user to save and
   stop: nothing has been written yet.
2. Read the file again and find every `#+begin_remark` block. Each is about the
   element or heading just before it. Act on each by its first line:
   - `Decide: X` (then an optional reason): OPEN to DECIDED. Set `:CHOSEN: X`
     and `:DECIDED: [YYYY-MM-DD Day]` (an inactive timestamp, today); write an
     "Outcome" child heading with the option and the reason; give every other
     option `:VISIBILITY: folded` (adding a property drawer where it has
     none). If the reason contradicts the comparison, record the choice as
     given and name the conflict in the change log line and in your report.
     Then update every section, diagram and data
     shape whose `:ASSUMES:` names the decision, and its `:ASSUMES:` and
     "Assumes" line. Add decisions that now follow, researched as in step 4 of
     **Write**. Mark decisions it makes
     moot as MOOT, with an "Outcome" naming the decision that made them moot.
   - `Reopen` (then a reason): DECIDED or MOOT to OPEN. Remove `:CHOSEN:` and
     `:DECIDED:`, unfold the options, and keep the earlier outcome as a dated
     line in "Outcome". Sections go back to the recommended option. A changed
     choice also keeps the earlier outcome as a dated line. A decision that
     depends on the earlier choice stays OPEN; it becomes MOOT only once the
     reopened decision is settled on another option.
   - `Option: <name>` (then a description): add the option with the next
     letter; its first line is "Added by the user". Add it to the comparison on
     the same criteria and revisit the recommendation.
   - Anything else is a question or a change request. Answer a question by
     changing the document; when nothing in the design changes, the answer goes
     into the change log line.
3. Remove each processed remark and append a line to "Change log" (create the
   section when missing): date, place (the `CUSTOM_ID` or heading), the remark's
   text, what changed.
4. Edit with exact replacements. Keep every piece of text you are not changing,
   the user's own lines included. Never rewrite the whole file.
5. Run `design-doc-run` when step 6 of **Write** applies, then call
   `open_design_doc` until it answers "Opened". If it answers with the
   unsaved-changes line, ask the user to save and wait.
6. Report what changed, as a short list with places.

A remark the user types in the conversation instead ("on D2: take B") is
handled the same way, as if it stood at the place it names. A new session
needs only the path: read the document and continue from it.

## Specify ("write a specification for <path>#fN")

1. Read the document and the feature `fN`. When the path names no feature,
   list the proposed features and ask which one, or whether to specify the
   whole design as one feature.
2. Collect the decisions in the feature's `:ASSUMES:` and in the `:ASSUMES:` of
   the sections it links, a subsection counting its parent heading's. If any is OPEN, name them with their recommended
   options and ask whether to go on with the recommendations. Stop until the
   user answers.
3. Run the project's specification workflow: `speckit-specify` where `.specify/`
   exists, otherwise `to-spec`. Its description says what the feature delivers
   and links `<path>#fN`; it does not restate the design.
4. Set the feature's `:SPEC:` property to the specification's path. That is the
   only edit to the design document.

For "the whole design in <path>", one specification covers the document:

1. Read the document. If a proposed feature already has `:SPEC:`, name it
   and ask whether the new specification is to cover it too. Stop until the
   user answers.
2. Name every OPEN decision with its recommended option and ask whether to go
   on with the recommendations. Stop until the user answers.
3. Run the project's specification workflow as in step 3 above. Its
   description says what the design delivers, names the proposed features as
   its scope in build order, and links `<path>`; it does not restate the
   design.
4. Set `:SPEC:` on every proposed feature it covers to the specification's
   path. That is the only edit to the design document.

## Standing rules

- Touch no file of the project other than the document and its `img/`
  directory, except the specification that **Specify** writes.
- Code in a document: data shapes, schemas, interface signatures, short
  excerpts. A block longer than 40 lines has `:fold yes`.
- A block whose result matters more than its source gets `:fold t`, so it
  opens folded with the result in view: every diagram block, a block marked
  `:eval yes` whose output is the point (a figure, a plot), an `html`
  sketch. A block that is itself the content (a data shape, a schema) stays
  unfolded.
- A document may compute: a Python (or other) block marked `:eval yes` for a
  figure or a plot, a table formula in Calc or Lisp. Blocks that only show code
  stay unmarked and are never run. Never ask the user to execute a block, and
  never execute one through Emacs: `design-doc-run` does it, in your agent box.
- Diagram blocks have a `#+name:` and `:file img/<name>.svg` and no header
  arguments beyond those `features.org` lists.
- Tables are at most 90 columns wide.
- Never renumber a `CUSTOM_ID`: links and `:SPEC:` paths point at it. A new decision or feature takes the next unused number; one that is split keeps its id for one part and gives the other the next number.
- Org layout: each paragraph, list item and comment is one line, never hard-wrapped (the user reads with `visual-line-mode`); `#+TITLE:` stays at the top and every other setting line sits in the `:SETTINGS:` drawer below it, as in `template.org`.
- If the `open_design_doc` tool does not exist, Emacs is not connected: say so
  and give the document's path. The file is still the record.
