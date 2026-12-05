# Feature Specification: System Design Document

**Feature Branch**: `027-system-design-document`

**Created**: 2026-12-05

**Status**: Draft

**Input**: User description: "I want to create a new emacs mode/claude skill or
whatever it would be. The aim is to be able to work together with claude to
come up with a system design for some software. It will typically be used for
larger changes/new programs. I want to first be able to tell claude what I am
after, then let claude do research for how best to implement it, and then for
it to write this into a design spec document written in org-mode. It should be
able to use all the fancy org-mode features I have, such as mermaid diagrams,
plantuml, html previews, make use of the advanced org-table features if needed,
use latex, and whatever else my emacs config supports that is useful. I will
read the design spec myself in emacs, so the important thing is how the design
document looks inside my emacs config. It should use diagrams for showcasing
data flow, and whatever else it is useful for. And then use code blocks for
showing code. I am mainly interested in the overall system design. I don't need
to see code for everything, but I am interested in seeing how data is
represented in code. I am also interested in seeing db design if applicable.
https://github.com/kLeZ/blueprint.el might serve as inspiration, although it is
more about documenting existing systems. What I am looking for is planning
specs for new features/new products, that I will later implement using sdd with
ai agents. If claude comes up with multiple different ways to solve something,
I want to see those different ways, with a comparison between the different
solutions, and perhaps a recommendation. I will then later work together with
claude on fine-tuning the decisions. Hence, the initial run which creates the
document should not ask too much about design choices, but instead represent
them in the document, so that claude and I can work together in said document
to make all the necessary design choices."

## Context

Today a larger piece of software goes straight from an idea to a feature
specification (`/speckit-specify`) and a plan. The specification says what the
user needs; the plan is written for the implementing agent. Neither is a
document in which the user and the agent settle the overall system design
together: which parts exist, how data moves between them, how data is
represented, how it is stored, and which of several workable approaches to
take.

This feature adds that step. The user states what they are after; the agent
researches and writes a **design document** in Org, made to be read in the
user's Emacs. Every design choice the agent would otherwise have asked about is
written into the document as an **open decision** with its options, a
comparison and a recommendation. The user and the agent then work through the
open decisions in the document itself. The finished document is the input to
spec-driven development.

A design document is not a design note (an issue holding one review item's
design), not an ADR (one lasting decision) and not a feature specification
(`spec.md`). It comes before a specification and may lead to several.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - From a brief to a researched design document (Priority: P1)

The user describes, in a few sentences or a few paragraphs, a new program or a
larger change they want. The agent researches how best to build it: the
existing code when there is some, and outside sources such as documentation of
candidate libraries, comparable systems and established patterns. It then
writes one design document and opens it in the user's Emacs. During this first
run the agent does not ask the user to choose between designs; wherever it
found more than one workable approach, the document carries the choice as an
open decision.

**Why this priority**: This is the feature. Without a document produced from a
brief there is nothing to read or refine.

**Independent Test**: Give a brief for a small but multi-part system (for
example "a service that collects readings from several devices and shows them
on a web page"); check that one document appears in Emacs without the agent
having asked a design question, and that it covers the sections of FR-005.

**Acceptance Scenarios**:

1. **Given** a brief for a new program, **When** the user starts a design
   document from it, **Then** the agent produces one Org document and shows it
   in the user's Emacs without asking the user to pick between design
   alternatives.
2. **Given** the brief concerns a change to an existing project, **When** the
   document is written, **Then** it describes the parts of the existing system
   the change touches and separates what exists from what is proposed.
3. **Given** the agent consulted outside sources, **When** the document is
   written, **Then** each claim that rests on a source links to it, and the
   document lists the sources it used.
4. **Given** the brief leaves the goal itself unclear (who uses it, what it
   must do), **When** the agent starts, **Then** it may ask at most three
   questions about the goal and scope before researching, and none about how
   to build it.
5. **Given** the agent had to assume something the brief did not say, **When**
   the document is written, **Then** the assumption is listed in the document
   where the user can correct it.

---

### User Story 2 - The document reads well in the user's Emacs (Priority: P1)

The user reads the design document in Emacs, in the document look. An overview
diagram shows the parts of the system and how they connect. Each important flow
of data is drawn as a diagram, not described only in prose. Data
representations are shown as code in the language the system would be written
in. When the system stores data, the document shows the storage design as an
entity diagram and the schema. Comparisons are tables. Everything that can be
shown as a picture is already rendered when the document opens; the user does
not have to run anything to see it.

**Why this priority**: The user reads the document only in Emacs and named its
appearance there as the thing that matters most. A correct design shown as
unrendered diagram source fails the feature.

**Independent Test**: Open a generated document in a fresh Emacs session and
read it top to bottom without running any command; check that every diagram
shows as an image, every code block is highlighted, and tables are aligned.

**Acceptance Scenarios**:

1. **Given** a generated document, **When** the user opens it, **Then** every
   diagram is visible as a rendered image in the theme's colours, without the
   user executing anything.
2. **Given** a system with more than one part, **When** the document is
   written, **Then** it contains an overview diagram of the parts and at least
   one data-flow diagram per main flow.
3. **Given** the design defines data that crosses a boundary or is stored,
   **When** the document is written, **Then** each such data shape is shown as
   a code block with its fields and types, in the target language.
4. **Given** the design includes persistent storage, **When** the document is
   written, **Then** it contains an entity-relationship diagram and the schema
   of each store.
5. **Given** the design includes no persistent storage, **When** the document
   is written, **Then** it has no storage section and says in one line that
   nothing is stored.
6. **Given** a part of the design that is behaviour rather than data (an
   algorithm, glue code), **When** the document is written, **Then** it is
   described in prose or a diagram, and code is shown only where the user
   could not judge the design without it.
7. **Given** a diagram source the agent wrote does not render, **When** the
   agent finishes, **Then** it has detected the failure and fixed or replaced
   the diagram before presenting the document.

---

### User Story 3 - Alternatives are laid out, compared and recommended (Priority: P1)

Where the agent found several workable ways to solve something (which storage
to use, how two parts talk to each other, which library to build on), the
document shows each as an option under one open decision: what the option is,
what it would look like in this system, and a comparison of the options against
the criteria that matter for this decision. The agent states which option it
recommends and why, or says that it has no recommendation and what would tip
the choice. The rest of the document is written on the recommended option, and
says so, so it reads as one coherent design.

**Why this priority**: The user asked for this explicitly, and it is what
makes the first run possible without questions: the questions become part of
the document.

**Independent Test**: Give a brief with an obvious fork (for example local
storage versus a server); check that the document has an open decision with at
least two options, a comparison table and a recommendation, and that a list at
the top of the document names every open decision.

**Acceptance Scenarios**:

1. **Given** the agent found two or more workable approaches to one question,
   **When** the document is written, **Then** that question is one open
   decision with each approach as an option, a comparison of the options and a
   recommendation or a stated reason for giving none.
2. **Given** a document with open decisions, **When** the user opens it,
   **Then** a list near the top names every decision with its state and the
   recommended option, and each entry leads to the decision.
3. **Given** an open decision, **When** the user reads another section that
   depends on it, **Then** that section says which decision and which option
   it assumes.
4. **Given** a question with only one workable approach, **When** the document
   is written, **Then** it is stated as part of the design, with the reason
   the alternatives were ruled out in a sentence, and not presented as an open
   decision.
5. **Given** an option differs from the others in structure or data, **When**
   it is described, **Then** the difference is shown (a diagram or a data
   shape), not only named.

---

### User Story 4 - Settle the decisions together in the document (Priority: P2)

After reading, the user works through the document with the agent. The user
picks an option for a decision, asks a question about one, proposes an option
the agent did not list, or changes a requirement. The agent answers in the
document: a decided decision is marked decided with the reason, the sections
that depended on it are rewritten to match, diagrams and data shapes are
updated, and new open decisions that follow from the choice are added. The
user's own edits to the document are kept.

**Why this priority**: The document is only half of the value without this,
but a document that is read and then discussed in the ordinary conversation
already works, so it comes after the three stories that produce it.

**Independent Test**: In a generated document with two open decisions, choose
the non-recommended option of one; check that the decision is marked decided,
that every section and diagram that assumed the other option now matches, and
that the user's hand-written note elsewhere in the file is untouched.

**Acceptance Scenarios**:

1. **Given** an open decision, **When** the user chooses an option, **Then**
   the decision is marked decided with the chosen option, the reason and the
   date, and the options not chosen stay readable but out of the way.
2. **Given** the user chose a different option than the one the document was
   written on, **When** the agent updates the document, **Then** every section,
   diagram and data shape that depended on it matches the chosen option.
3. **Given** the user asks a question about a decision or a section, **When**
   the agent answers, **Then** what the answer changes about the design is
   written into the document, not left only in the conversation.
4. **Given** the user proposes an option the agent did not list, **When** the
   agent updates the document, **Then** the option joins the comparison on the
   same criteria as the others.
5. **Given** the user edited the document by hand, **When** the agent next
   updates it, **Then** the user's text is preserved unless the user asked for
   it to be changed.
6. **Given** a decision is reopened after being decided, **When** it changes,
   **Then** the document records that it changed and what it was before.
7. **Given** work stops and resumes in a later session, **When** the agent is
   pointed at the document, **Then** it continues from the document's state
   alone, without the earlier conversation.

---

### User Story 5 - Hand the settled design to spec-driven development (Priority: P3)

When no decision is open, the user uses the design document as the starting
point for implementation with agents: one or more feature specifications are
written from it. The document proposes how the design splits into features
that can each be specified and built on their own, in an order.

**Why this priority**: This is why the document exists, but the existing
specification workflow already accepts any description as input, so a finished
design document is usable for this even without dedicated support.

**Independent Test**: With a document whose decisions are all decided, start a
feature specification from one of its proposed features; check that the
specification is consistent with the decided options and links back to the
document.

**Acceptance Scenarios**:

1. **Given** a document with no open decisions, **When** the user reads its
   last section, **Then** it lists the proposed features in build order, each
   with what it delivers and which parts of the design it covers.
2. **Given** a document that still has open decisions, **When** the user asks
   to start a specification from it, **Then** the agent names the open
   decisions that affect that feature and asks whether to go on with the
   recommended options.
3. **Given** a specification written from a design document, **When** the user
   reads it, **Then** it refers to the design document rather than repeating
   it, and does not contradict a decided option.

### Edge Cases

- The brief is a single sentence: the agent still produces a document; what it
  had to assume is listed, and scope questions are limited as in User Story 1.
- The brief describes something small (one function, one option): the agent
  says a design document is more than the change needs and offers to go on
  anyway.
- Outside research is unavailable (no network): the document is still written
  from the code and the agent's own knowledge, and says at the top that no
  outside sources were consulted.
- Sources disagree, or the agent could not verify a claim that a
  recommendation rests on: the claim is marked unverified where it is used.
- A diagram would be too large to read at the document's text width (many
  parts): it is split into an overview and per-area diagrams.
- An option depends on another decision (option B of decision 2 only exists
  under option A of decision 1): the dependency is stated in both decisions.
- Choosing an option makes another decision moot: that decision is closed as
  no longer applicable, with the reason, not deleted.
- The design has more open decisions than can be read at once (more than about
  ten): the list at the top orders them by how much of the design depends on
  each.
- A design document for the same subject already exists: the agent asks
  whether to continue that one or start a new one, and never overwrites it
  silently.
- The user edits the document while the agent is updating it: the user's
  unsaved or just-saved text is not lost.
- The document is opened outside the user's Emacs (a code host, a plain
  editor): it is still valid Org and readable, though diagrams may show as
  source.
- A rendering tool for one diagram kind is missing on the machine: the agent
  uses another diagram kind that does render, or reports which diagram could
  not be drawn.
- Mathematics is needed to state part of the design (a cost formula, a
  capacity estimate): it is typeset as mathematics, and estimates that are
  computed from other figures in the document are computed in a table, so
  they follow when a figure changes.
- The design includes a user interface: the document may show a sketch of it
  that renders in place; it is a sketch for judging the design, not a mockup
  to implement from.

## Requirements *(mandatory)*

### Functional Requirements

**Starting and researching**

- **FR-001**: The user MUST be able to start a design document from a free-text
  brief, in any project and outside any project.
- **FR-002**: Before writing, the agent MUST research the brief: the existing
  code and its documented decisions and terms when the brief concerns an
  existing project, and outside sources for candidate approaches.
- **FR-003**: During the first run the agent MUST NOT ask the user to choose
  between design alternatives. It MAY ask at most three questions, and only
  about the goal and scope of what is wanted.
- **FR-004**: The first run MUST end with exactly one new design document,
  shown in the user's Emacs, and a short summary in the conversation that
  names the document and the number of open decisions.

**Content**

- **FR-005**: A design document MUST contain, in this order where applicable:
  the goal and scope (including what is out of scope); the list of decisions
  with their states; an overview of the system's parts with a diagram; the
  main data flows, each with a diagram; the data representations; the storage
  design; the interfaces between parts and to the outside; the decisions in
  full; risks and unknowns; assumptions; the proposed split into features; and
  the sources.
- **FR-006**: A section that does not apply MUST be left out or reduced to one
  line saying so; no section is filled with placeholder text.
- **FR-007**: Data that crosses a boundary between parts, or is stored, MUST be
  shown as code with fields and types, in the language the system is to be
  written in, or the recommended one while that is still an open decision.
- **FR-008**: When the design stores data, the document MUST show the entities
  and their relations as a diagram and the schema of each store as code.
- **FR-009**: Code MUST be limited to data representations, schemas, interface
  signatures and short excerpts needed to judge the design. The document MUST
  NOT contain implementations.
- **FR-010**: Each claim taken from an outside source MUST link to the source.
  Claims the agent could not verify MUST be marked as such.
- **FR-011**: For a change to an existing system, the document MUST
  distinguish existing parts from proposed ones, in prose and in diagrams.

**Decisions**

- **FR-012**: Every question for which the agent found two or more workable
  approaches MUST be recorded as a decision with: the question, the options,
  a comparison of the options against named criteria, and a recommendation
  with its reason or an explicit statement that there is none.
- **FR-013**: Each option MUST say what it would mean for this system, and
  show the difference as a diagram or data shape where it has one.
- **FR-014**: Each decision MUST have a state: open, decided, or no longer
  applicable. The state MUST be visible at the decision and in the list of
  decisions near the top of the document.
- **FR-015**: The body of the document MUST be written on the recommended
  option of each open decision, and each section that depends on a decision
  MUST name the decision and the option it assumes.
- **FR-016**: Dependencies between decisions MUST be stated at both decisions.
- **FR-017**: A decided decision MUST keep the chosen option, the reason, the
  date, and the options that were not chosen. A decision that is changed after
  being decided MUST record its previous outcome.

**Appearance in Emacs**

- **FR-018**: The document MUST be an Org file that reads correctly in the
  user's document look, and MUST use the display features the user's Emacs
  configuration provides where they make the design clearer: rendered diagrams
  of several kinds (flow, sequence, component, entity-relationship, state),
  highlighted and foldable source blocks, tables including computed tables,
  typeset mathematics, and pages rendered in place.
- **FR-019**: Every diagram MUST be visible as a rendered image when the
  document is opened, without the user executing anything, and MUST follow the
  theme's colours where the user's configuration supports that.
- **FR-020**: The agent MUST check, before presenting the document and after
  each update, that every diagram and every other rendered element in it
  renders, and MUST fix or replace those that do not. A page rendered in
  place is the exception: it is started, but what it shows is not checked.
- **FR-021**: The agent MUST know which display features the user's Emacs
  configuration supports and how each is written, from a single description
  that is kept with the configuration, so that a feature added to the
  configuration becomes available to design documents without restating it
  elsewhere.
- **FR-022**: Tables MUST fit the user's reading width; a comparison too wide
  for it MUST be split or turned into a list per option.
- **FR-023**: Long supporting material (full schemas, long listings, rejected
  options of decided decisions) MUST be folded by default, so the document's
  outline and main line of reasoning are visible first.
- **FR-024**: The document MUST remain valid, readable Org outside the user's
  Emacs; it MUST NOT depend on anything stored outside the file and the
  files beside it.

**Refining**

- **FR-025**: The user MUST be able to, for any decision: choose an option, ask
  a question, add an option, or reopen it; and for any section: ask a question
  or request a change. The user MUST be able to do this from the document,
  without retyping what the remark is about.
- **FR-026**: When a decision is decided or changed, the agent MUST update
  every section, diagram and data shape that depends on it, in the same
  update, and add any new decisions that follow from it.
- **FR-027**: What a discussion changes about the design MUST be written into
  the document; the document, not the conversation, is the record.
- **FR-028**: The agent MUST preserve text the user wrote or changed in the
  document, and MUST NOT overwrite changes the user made since the agent last
  read it.
- **FR-029**: The agent MUST be able to continue work on a design document in
  a new session from the document alone.
- **FR-030**: Each update MUST be reported in the conversation as a short list
  of what changed and where, so the user does not have to reread the whole
  document.

**Handing off**

- **FR-031**: The document MUST end with a proposed split into features, in
  build order, each naming what it delivers and the parts of the design it
  covers.
- **FR-032**: The user MUST be able to start a feature specification from a
  design document or from one of its proposed features. The specification
  MUST refer to the design document and MUST NOT contradict a decided option.
- **FR-033**: Starting a specification while decisions that affect it are open
  MUST warn the user and name them.

**Storage and safety**

- **FR-034**: A design document for a project MUST be stored inside that
  project, together with the files it needs (rendered images), so that it is
  versioned with the project. The directory is a fixed default that a
  project can override in its instructions to agents. A document started
  outside any project MUST be stored under the directory the user started
  the agent in.
- **FR-035**: The agent MUST NOT overwrite or delete an existing design
  document without the user's confirmation, and MUST NOT change any other
  file of the project while writing or refining a design document.

**Computation**

- **FR-036**: A design document MAY contain code that is run to produce what
  it shows (a computed figure, a plot, a computed table), in any language
  the user's Emacs can run, including formulas written in the editor's own
  language. Which code a document may contain is not otherwise restricted.
- **FR-037**: Code of a design document that is run on the agent's behalf
  MUST run confined as the agent's own commands are: it MUST NOT be able to
  change files outside what the agent may write, nor read what is hidden
  from the agent.
- **FR-038**: On the agent's behalf, the user's Emacs MUST only draw
  diagrams and pages; it MUST NOT run a document's code or formulas. Code
  that is shown only to be read (a data shape, a schema) MUST never be run
  by the agent, and runs in the user's Emacs only when the user asks for it.

### Key Entities

- **Brief**: What the user said they are after, in their words. Kept in the
  design document so the design can be checked against it.
- **Design document**: One Org file describing the proposed system design for
  one brief: goal and scope, parts, data flows, data representations, storage,
  interfaces, decisions, risks, assumptions, feature split and sources. Has a
  status: draft while any decision is open, settled when none is.
- **Decision**: One design question with its options, comparison,
  recommendation and state (open, decided, no longer applicable). When
  decided: the chosen option, reason and date, and any earlier outcome.
- **Option**: One workable approach to a decision: what it is, what it means
  for this system, its strengths and costs against the decision's criteria.
- **Recommendation**: The option the agent would choose and why, or the
  statement that it has none and what would settle it.
- **Source**: Something the agent consulted during research (a document, a
  project, a file of the existing code), linked from the claims that rest on
  it.
- **Assumption**: Something the agent took as given because the brief did not
  say, listed for the user to correct.
- **Remark**: Something the user writes into the design document at the
  place it is about: a choice for a decision, a question, a new option or a
  requested change. It stays until the agent has acted on it and is then
  recorded in the document's change log.
- **Proposed feature**: One independently specifiable slice of the design,
  with its place in the build order; the unit handed to spec-driven
  development.
- **Display feature**: One thing the user's Emacs can show in an Org document
  beyond plain text (a diagram kind, typeset mathematics, a computed table, a
  page rendered in place), with how it is written.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: From a brief, the user has a design document open in Emacs after
  answering no design question and at most three scope questions.
- **SC-002**: On opening a generated document, 100% of its diagrams and other
  rendered elements are visible without the user running a command, in a fresh
  Emacs session.
- **SC-003**: For a brief with at least one evident fork, the document
  contains at least one decision with two or more options, a comparison and a
  recommendation; and no design choice between workable alternatives appears
  only in the conversation.
- **SC-004**: The user can tell, from the first screen of the document, what
  is being built, how many decisions are open, and which option is recommended
  for each.
- **SC-005**: Every data shape that crosses a boundary or is stored, and every
  store's schema, can be found in the document as code; no section contains an
  implementation longer than a short excerpt.
- **SC-006**: After the user decides a decision, no section, diagram or data
  shape in the document still describes an option that was not chosen as the
  design, checked by reading the dependent sections.
- **SC-007**: Deciding one decision takes one remark from the user and one
  update from the agent; the user never has to copy text out of the document
  to say what a remark is about.
- **SC-008**: A new agent session, given only a settled design document, can
  write a feature specification for one of its proposed features that the user
  accepts without correcting a contradiction with the document.
- **SC-009**: No text the user wrote in a design document is lost across ten
  consecutive agent updates.
- **SC-010**: A display feature newly added to the user's Emacs configuration
  can be used in the next design document after its description is updated in
  one place.
- **SC-011**: No code of a design document, run while the agent writes or
  updates it, creates or changes a file outside the project and the agent's
  temporary directory.

## Assumptions

- There is one user, who reads design documents only in their own Emacs, in
  the document look of features 025 and 026. Export to PDF or HTML is out of
  scope.
- "Display features" means what the user's Emacs configuration supports at the
  time: today that includes Mermaid and PlantUML diagrams rendered in theme
  colours, Graphviz, LaTeX previews, pages rendered in place ("live HTML"),
  Org table formulas, and source blocks that fold when marked. The
  specification names these because they are what the user asked for; which
  to use where is left to planning.
- The feature is used for larger changes and new programs. Small changes go
  straight to a feature specification as today.
- The first run takes minutes, not seconds; research depth is the agent's
  judgement, and the user may interrupt it.
- Design documents are used in any project, not only this repository, so what
  is built is delivered through this configuration to every project the user
  works in.
- A design document lives in the project it designs, under a directory for
  design documents, one directory per document with its rendered images
  beside it. The exact location is decided in planning.
- Refining does not reuse review comments and the review hand-off: the
  user's remarks are written into the document itself and sent with one
  command, so the document holds the whole state (decided in planning, see
  research R4). A small Emacs mode and a skill deliver the feature.
- Handing off to spec-driven development means the existing specification
  workflow (`/speckit-specify`, or the project's equivalent) takes a design
  document or a proposed feature as its input. The design document does not
  replace `spec.md`, `plan.md` or ADRs; a decided decision that is hard to
  reverse may additionally be recorded as an ADR by the project's own rules.
- The design document is not a task tracker: it holds no implementation tasks
  and no progress state beyond its decisions.
- Documenting an existing system as-is (what blueprint.el and the project
  tour do) is out of scope; existing parts are described only as far as a
  proposed change touches them.
- "Design document" is the working term. It is distinct from the glossary's
  design note, plan, walkthrough and ADR; the term is added to `GLOSSARY.md`
  when the feature is planned.
