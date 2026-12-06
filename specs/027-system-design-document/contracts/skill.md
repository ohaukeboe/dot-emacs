# Contract: the `design-document` skill

`workstation/agents/skills/design-document/SKILL.md`, with `features.org` and
`template.org` beside it. What it obliges the agent to do, by invocation.

## Write (a brief)

Trigger: the user asks for a system design, a design document or a design
spec for something to build.

1. If the request is small enough for a feature specification, say so and
   offer to go on anyway.
2. Look for an existing document on the subject under the design directory.
   If one exists, ask whether to continue it. Never overwrite.
3. Ask at most three questions, only when the goal or scope is unclear.
   Never ask how to build it (FR-003).
4. Research (research R10). Read `features.org` and `template.org`.
5. Write `<design dir>/<slug>/design.org`:
   - the brief verbatim;
   - every question with two or more workable approaches as an OPEN
     decision with a recommendation; a question with one workable approach
     as plain design with one sentence on what was ruled out;
   - the body on the recommended options, each dependent section with
     `ASSUMES`;
   - an overview diagram, one diagram per main flow, data shapes and
     schemas as code in the target language, no implementations;
   - existing parts marked as existing, in prose and in diagrams;
   - sources as footnotes; assumptions listed;
   - a diagram too large to read at the text width is split into an
     overview and one diagram per area; when a diagram kind cannot be
     rendered on this machine, another kind is used or the gap is reported.
6. If the document has a code block marked `:eval yes`, a table formula or
   LaTeX, run `design-doc-run <path>` and fix what it reports.
7. Call `open_design_doc`. Fix every error and call again until it opens.
8. Report in a few lines: the path, the number of open decisions, and the
   keys for a remark, a decision and sending. Then stop.

Touches no other file of the project (FR-035).

## Refine ("process the N remarks in <path>")

1. Before any edit, call `open_design_doc` with `show` false. If it
   answers that the buffer has unsaved changes, ask the user to save and
   stop; nothing has been written yet. Then read the file again and find
   every `remark` block.
2. For each, by kind (data model): decide, reopen, add an option, or answer
   and change. A question is answered by changing the document; when nothing
   in the design changes, the answer goes into the change log entry.
3. After a decision changes: update every section, diagram and data shape
   whose `ASSUMES` names it, add decisions that follow, mark decisions it
   makes moot (FR-026).
4. Remove each processed remark and add its change log line.
5. Edit with exact replacements; keep all text that is not being changed
   (FR-028).
6. Run `design-doc-run` when step 6 of "Write" applies, then call
   `open_design_doc` until it passes.
7. Report what changed and where, as a short list (FR-030).

Without Emacs the same applies to a remark the user types in the
conversation: it is processed as if it stood at the place it names.

## Specify ("write a specification for <path>#fN")

1. Read the document and the feature. When the path names no feature, list
   the proposed features and ask which one, or whether to specify the whole
   design as one feature.
2. If any decision in the feature's `ASSUMES`, or in the `ASSUMES` of the
   sections it covers, is OPEN: name them and ask whether to go on with the
   recommended options (FR-033).
3. Run the project's specification workflow with a description that states
   what the feature delivers and links `<path>#fN`; it must not restate the
   design (FR-032).
4. Set the feature's `:SPEC:` to the specification's path. This is the only
   edit to the design document.

"write a specification for the whole design in <path>" asks for one
specification of the whole document (FR-032): name any proposed feature that
already has `:SPEC:` and ask whether to cover it too; name every OPEN
decision and ask whether to go on with the recommended options (FR-033); run
the workflow with a description that says what the design delivers, names the
proposed features as its scope and links `<path>`; set `:SPEC:` on every
feature it covers.

## Standing rules

- The document, not the conversation, is the record (FR-027).
- A new session needs only the path (FR-029).
- Code in the document: data shapes, schemas, interface signatures, short
  excerpts. Longer than 40 lines: `:fold yes`.
- Tables at most 90 columns; wider comparisons become one list per option.
- Only the display features of `features.org`, written as shown there.
- A document may compute: a Python (or other) block marked `:eval yes` for
  a figure or a plot, a table formula in Calc or Lisp. Blocks that only
  show code stay unmarked and are never run. Never ask the user to execute
  a block, and never execute one through Emacs: `design-doc-run` does it.
