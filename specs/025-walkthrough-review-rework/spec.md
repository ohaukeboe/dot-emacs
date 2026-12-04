# Feature Specification: Walkthrough Review Rework

**Feature Branch**: `025-walkthrough-review-rework`

**Created**: 2026-12-04

**Status**: Draft

**Input**: User description: "The decisions in the Artifact" (the mockup page
"Walkthrough wish-list mockups", https://claude.ai/artifact/Y5CLSTKwvqe2RrfjRtjuPi,
as it stood on 2026-12-04 with one option chosen per section)

## Clarifications

### Session 2026-12-04

- Q: Does `@ d` open a thread by default, or only with the "Separate thread" option on? → A: A thread is the default. The `@` menu keeps one option, which sends direct comments to the main instance instead.

## Decisions taken from the mockup page

The page showed options for six wishes. These are the ones chosen there. The
rest of this specification states them as requirements.

1. **Threads (1D)**: a thread is a real forked Claude instance. It is shown in
   the Claude side window that is already open, in place of the main instance,
   and never in a window of its own. One key brings the main instance back.
2. **Findings (2A and 2C)**: discussing a finding and marking it are separate.
   Every thread keeps a one-paragraph outcome on its item. When the design is
   too big for a paragraph, or the item goes the spec route, the thread also
   files a design note in the issue tracker and links it.
3. **Hand-off (3B, with 3C as its overview route)**: `@ s` opens a hand-off
   buffer to review before sending. Its "overview first" route makes the agent
   answer with a plan, read as a walkthrough, before it changes anything. A
   hand-off always goes to the main instance. A direct comment (`@ d`) goes
   to its item's thread unless the user turns that off (see Clarifications;
   the page had threads as an opt-in).
4. **Width (4B)**: the walkthrough body is 120 columns wide and centred. Long
   code lines wrap at a space and continue indented, with a dim continuation
   mark.
5. **Scrolling (5B)**: `n`/`p` scroll only when the target is off screen.
   `N`/`P` still put the step heading at the top.
6. **Diagrams (6C and 6B)**: every larger walkthrough opens with a Design
   step. Diagrams may be Mermaid, rendered in the buffer.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Review the hand-off before it is sent (Priority: P1)

The user has accepted some findings and written some review comments. Today
`@ s` sends them at once, with no instruction on how to act, and the user
cannot see what was sent. Now `@ s` opens a hand-off buffer. It lists every
item that would go, lets the user untick items, shows the route the agent
should take, and shows the instructions, which the user can edit. The user
confirms to send, or cancels and nothing is sent.

**Why this priority**: The user named this as the largest problem: "very
difficult to see what it does, and I have very little control". It is useful
without any of the other stories.

**Independent Test**: Accept two findings and write one comment, press
`@ s`, untick one item, pick a route and confirm. The agent receives exactly
the two remaining items, with instructions naming the chosen route. The
unticked item is still pending.

**Acceptance Scenarios**:

1. **Given** pending review comments and accepted findings, **When** the user
   presses `@ s`, **Then** a hand-off buffer opens that lists each of them
   with its kind, severity or "comment", title and place, and nothing has been
   sent yet.
2. **Given** the hand-off buffer, **When** the user unticks an item and
   confirms, **Then** that item is not sent and stays pending, and the others
   are marked sent.
3. **Given** the hand-off buffer, **When** the user cancels, **Then** nothing
   is sent and every item keeps its state.
4. **Given** the hand-off buffer, **When** the user picks a route, **Then**
   the instructions change to match it, and the routes offered are: overview
   first and then implement; implement now; spec first, then implement from
   the spec.
5. **Given** the hand-off buffer, **When** the user edits the instructions and
   confirms, **Then** the agent receives the edited text above the items.
6. **Given** the hand-off buffer, **When** the user asks for a preview,
   **Then** the full prompt is shown as it would be sent.
7. **Given** a finding that was discussed in a thread but is still unmarked,
   **When** the hand-off buffer opens, **Then** the finding is listed,
   unticked and labelled as discussed but unmarked, so the user notices it.
8. **Given** any hand-off from this buffer, **When** it is sent, **Then** it
   goes to the project's main Claude instance, never to a thread.

---

### User Story 2 - Decide on a finding separately from discussing it (Priority: P1)

The user asks a question about a finding with `@ d`. The answer may make
them accept the finding, dismiss it or leave it. Today asking accepts the
finding as a side effect. Now the mark changes only when the user changes it.
When the discussion reaches a conclusion, that conclusion is kept on the
finding as its outcome, and it is handed off with the finding if the user
accepts it.

**Why this priority**: Without it the hand-off buffer of story 1 lists
findings the user never chose, and the conclusions of discussions are lost.

**Independent Test**: Ask about an unmarked finding with `@ d`. It stays
unmarked. Let the discussion conclude, then accept the finding and hand it
off. The agent receives the finding together with the outcome.

**Acceptance Scenarios**:

1. **Given** an unmarked finding, **When** the user asks about it with
   `@ d`, **Then** the finding is still unmarked.
2. **Given** a dismissed finding, **When** the user asks about it with
   `@ d`, **Then** it is still dismissed.
3. **Given** a finding with or without a thread, **When** the user accepts,
   dismisses or unmarks it, **Then** the mark changes in the same way in both
   cases.
4. **Given** a thread that reached a conclusion, **When** the user looks at
   the finding, **Then** it shows a one-paragraph outcome under its text.
5. **Given** a finding with an outcome, **When** the user edits the outcome,
   **Then** the edited text is what is shown and handed off.
6. **Given** an accepted finding with an outcome, **When** it is handed off,
   **Then** the prompt carries the outcome and says it comes from a discussion
   that is not in the receiving conversation.
7. **Given** a thread whose design is too large for one paragraph, or an item
   meant for the spec route, **When** the thread concludes, **Then** it files
   a design note in the issue tracker, and the finding shows a link to it
   beside the outcome.
8. **Given** an accepted finding with an outcome and a design note, **When**
   it is handed off, **Then** the prompt carries the outcome and the note's
   id.
9. **Given** a review comment on a step, a passage or a hunk, **When** it is
   discussed in a thread, **Then** it gets an outcome in the same way as a
   finding.

---

### User Story 3 - Talk about the thing at point inside the Claude window (Priority: P2)

The user wants to ask about a finding, a passage or a hunk without filling the
main conversation. `@ d` opens a thread: a Claude instance forked from the
main conversation, with every skill available. It appears in the Claude side
window that is already open, where the main instance was. No new window
opens. One key shows the main instance again. Asking again about the same item
later returns to the same thread, even if it was closed in between.

**Why this priority**: Threads exist today and work. This changes where they
are shown and how long they live, which removes the window clutter but is not
needed for stories 1 and 2 to be useful.

**Independent Test**: With one Claude side window open, press `@ d` on a
finding. The window count is unchanged, the Claude window shows the thread,
and the main conversation has no new turn. Press the key for the main
instance: it is shown again. Kill the thread, press `@ d` on the same
finding: the earlier conversation is there.

**Acceptance Scenarios**:

1. **Given** a Claude side window showing the main instance, **When** the
   user sends a direct comment with `@ d`, **Then** the same window shows a
   thread forked from the main conversation, and no other window opens.
2. **Given** a thread shown in the Claude window, **When** the user presses
   the key for the main instance, **Then** the window shows the main instance
   again and the thread keeps running.
3. **Given** an item that already has a thread, **When** the user presses
   `@ d` on it, **Then** that thread is shown and receives the new message.
4. **Given** an item whose thread was closed, **When** the user presses
   `@ d` on it, **Then** the thread is reopened with its earlier
   conversation and receives the new message.
5. **Given** an item without a thread, **When** the user presses `@ d` on
   it, **Then** a new thread is created for it.
6. **Given** any number of thread messages, **When** the user returns to the
   main instance, **Then** the main conversation holds none of them.
7. **Given** several open threads, **When** the user looks at the Claude
   window, **Then** it says which thread is shown and how many there are.
8. **Given** an item with a thread, **When** the user looks at it in the
   walkthrough, **Then** a mark on the item shows that it has one.
9. **Given** the user turned on "ask the main instance" in the `@` menu,
   **When** they send a direct comment with `@ d`, **Then** it goes to the
   main instance, no thread is created or shown, and the option is still on
   the next time the menu is opened.

---

### User Story 4 - See the plan before anything is changed (Priority: P2)

The user sends a hand-off with the "overview first" route. The agent does not
edit anything. It answers with a plan that opens like a walkthrough: one step
per planned change, each saying which items it comes from, what will change
and which files it touches. The user approves or drops steps and comments on
the ones that are wrong, then sends "go". The agent implements the approved
steps, and the result opens as a normal walkthrough of the new commits.

**Why this priority**: It answers "what will it do", which story 1 does not.
It depends on story 1 for the route choice.

**Independent Test**: Send three items with "overview first". A plan opens
and no file in the repository has changed. Drop one step, comment on another,
send "go". Only the approved steps are implemented, the comment is followed,
and a walkthrough of the result opens.

**Acceptance Scenarios**:

1. **Given** a hand-off sent with "overview first", **When** the agent
   answers, **Then** a plan opens in the walkthrough view and the working
   tree and history are unchanged.
2. **Given** a plan, **When** the user reads a step, **Then** it names the
   review items it comes from and the files it will touch.
3. **Given** a plan, **When** the user approves or drops a step or comments on
   it, **Then** the step shows that state or comment.
4. **Given** a plan with approved and dropped steps, **When** the user sends
   "go", **Then** the agent implements only the approved steps and takes the
   comments into account.
5. **Given** an item for which the agent plans no change, **When** the plan
   opens, **Then** the item still has a step that says so.
6. **Given** an implemented plan, **When** the agent finishes, **Then** a
   walkthrough of the resulting changes opens.

---

### User Story 5 - Understand the design before reading the code (Priority: P3)

The user opens a walkthrough of a larger branch. Its first step is a Design
step: a diagram of how the parts and the data flow fit together, and the
decisions that shaped the change, each with what was rejected. The steps after
it are in the order they are best read. Diagrams with branching or many nodes
are drawn as rendered Mermaid images in the buffer; only very simple flows are
drawn as text.

**Why this priority**: It improves what a walkthrough tells, not what the
user can do with it. It is independent of the other stories.

**Independent Test**: Ask for a walkthrough of a branch that touches several
files. Its first step is a Design step with a rendered diagram and a list of
decisions. A step with a branching flow shows a rendered diagram.

**Acceptance Scenarios**:

1. **Given** a larger walkthrough, **When** it opens, **Then** its first step
   is a Design step with one flow diagram and the decisions taken, each with
   what was rejected.
2. **Given** a small walkthrough, **When** it opens, **Then** it has no Design
   step.
3. **Given** a step whose explanation holds a Mermaid diagram, **When** the
   step is shown in a graphical frame, **Then** the diagram is drawn as an
   image in the frame's colours.
4. **Given** a rendered diagram, **When** the user toggles it, **Then** its
   source is shown instead, and toggling again shows the image.
5. **Given** a rendered diagram, **When** the user comments on it, **Then**
   the comment is on the diagram as a whole.
6. **Given** a draft walkthrough whose Mermaid diagram does not render,
   **When** the agent installs it, **Then** it is rejected with a message
   naming the step, and the previous walkthrough is untouched.
7. **Given** a terminal frame, **When** a step with a Mermaid diagram is
   shown, **Then** the diagram's source is shown.

---

### User Story 6 - Read comfortably (Priority: P3)

The walkthrough body is 120 columns wide and centred in a wide window. A code
line longer than that wraps at a space, and the rest continues indented under
the code with a dim mark, so it cannot be taken for a line of its own. Moving
between findings with `n`/`p` no longer jumps the view when the target is
already on screen.

**Why this priority**: Small, independent comfort changes.

**Independent Test**: Open a walkthrough in a window 160 columns wide: the
body is 120 columns, centred. A 150-column code line wraps at a space with a
mark and an indent. Press `n` to a finding that is on screen: the view does
not scroll. Press `N`: the next step's heading is at the top.

**Acceptance Scenarios**:

1. **Given** a window wider than 120 columns, **When** a walkthrough is
   shown, **Then** its text is 120 columns wide and centred.
2. **Given** a window narrower than 120 columns, **When** a walkthrough is
   shown, **Then** its text uses the window's width.
3. **Given** a diff or excerpt line longer than the body, **When** it is
   shown, **Then** it breaks at a space, the rest is indented 4 columns past
   the line's own indentation, it starts with a dim continuation mark, and it
   keeps the line's added, removed or context background.
4. **Given** point on a step heading or finding, **When** the user presses
   `n` or `p` and the target is on screen, **Then** point moves and the
   view does not scroll.
5. **Given** the same, **When** the target is off screen, **Then** the view
   scrolls just far enough to show it with 3 lines above it.
6. **Given** any position, **When** the user presses `N` or `P`, **Then**
   the target step's heading is at the top of the window.

### Edge Cases

- `@ s` with nothing pending and nothing accepted: the user is told so and
  no buffer opens.
- Every item unticked in the hand-off buffer: confirming is refused with a
  message.
- An item is discarded, or its finding is dismissed, while the hand-off buffer
  is open: the buffer shows the current state before it sends.
- No Claude side window is open when `@ d` is pressed: the thread opens in
  the place the main instance would open.
- The main instance is in the middle of a turn when a thread is forked: the
  fork holds the conversation up to the last finished turn.
- A closed thread cannot be reopened (its conversation was removed): a new
  thread is created and the user is told the earlier one is gone. The outcome
  already on the item is kept.
- Emacs is restarted: findings still know their thread, so `@ d` reopens it.
  Review comments are gone, as today, and their threads with them.
- A thread sets an outcome on an item that has since been dismissed or sent:
  the outcome is recorded and nothing else changes.
- The issue tracker is not available when a thread wants to file a design
  note: the outcome paragraph is still set, and the thread tells the user the
  note was not filed.
- A plan arrives while another plan for the same branch is open: the new one
  replaces it after the user confirms.
- "Go" is sent on a plan with no approved step: refused with a message.
- The branch moved between the plan and "go": the user is warned, as a
  walkthrough warns today.
- The diagram renderer is missing or fails when a walkthrough is opened: the
  diagram's source is shown and the rest of the walkthrough works.
- A code line has no space to break at: it breaks at the body's edge and
  still gets the mark and the indent.

## Requirements *(mandatory)*

### Functional Requirements

**Hand-off**

- **FR-001**: `@ s` MUST open a hand-off buffer and MUST NOT send anything
  until the user confirms.
- **FR-002**: The hand-off buffer MUST list every pending review comment and
  accepted finding of the repository, each with its kind, its severity where
  it has one, its title or first line, its place, and whether it has an
  outcome.
- **FR-003**: The user MUST be able to exclude an item from this hand-off. An
  excluded item MUST keep its state.
- **FR-004**: The hand-off buffer MUST offer three routes: overview first and
  then implement, implement now, and spec first then implement from the spec.
  The chosen route MUST be remembered for the rest of the Emacs session; a
  new session starts with the configured default, overview first.
- **FR-005**: The hand-off buffer MUST show the instructions that go above the
  items, derived from the route, and MUST let the user edit them.
- **FR-006**: The user MUST be able to see the full prompt before sending, and
  to cancel without any change.
- **FR-007**: A hand-off from this buffer MUST go to the project's main Claude
  instance.
- **FR-008**: Findings that have a thread but no mark MUST be listed in the
  hand-off buffer, excluded by default and labelled as discussed but unmarked.
- **FR-009**: A prefix argument on `@ s` MUST send at once with the
  remembered route, without the buffer.
- **FR-010**: A direct comment (`@ d`) MUST go to its item's thread by
  default. The `@` menu MUST offer one option that sends direct comments to
  the main instance instead, remembered like other menu options, and MUST no
  longer offer "Separate thread" or "New thread each time".

**Marks and outcomes**

- **FR-011**: Replying to or asking about a finding MUST NOT change its mark.
- **FR-012**: Accepting, dismissing and unmarking MUST behave the same whether
  or not the finding has a thread, a reply or an outcome.
- **FR-013**: A finding and a review comment MUST be able to hold one outcome:
  a short paragraph stating what a discussion concluded.
- **FR-014**: A thread MUST be able to set the outcome of the item it is
  about, without the user copying text.
- **FR-015**: The user MUST be able to edit and to remove an outcome.
- **FR-016**: An item's outcome MUST be shown with the item in the
  walkthrough, and MUST be included when the item is handed off, marked as the
  conclusion of a discussion the receiver has not seen.
- **FR-017**: A thread MUST be able to attach a link to a design note in the
  issue tracker to its item. The link MUST be shown with the item and its id
  MUST be handed off with it.
- **FR-018**: Outcomes and design-note links of findings MUST survive closing
  the walkthrough and restarting Emacs.

**Threads**

- **FR-019**: A thread MUST be shown in the Claude side window in place of
  whatever Claude instance that window shows, and MUST NOT create a window.
- **FR-020**: One key MUST switch the Claude side window back to the main
  instance, and `@ d` on an item MUST switch it to that item's thread.
- **FR-021**: Each item MUST keep at most one thread. Its thread MUST be
  reused for every later direct comment on it.
- **FR-022**: A thread that was closed MUST be reopened with its earlier
  conversation when its item is asked about again. For a finding this MUST
  also hold after Emacs was restarted. A review comment lasts only for the
  Emacs session, and so does its thread.
- **FR-023**: Threads idle for long MAY be closed automatically. Reopening
  them MUST work as in FR-022.
- **FR-024**: Nothing said in a thread MUST enter the main conversation.
- **FR-025**: An item that has a thread MUST show a mark saying so, and the
  Claude window MUST say which thread it shows.

**Plan**

- **FR-026**: With the overview-first route the agent MUST answer with a plan
  and MUST NOT change the working tree or history before the user sends "go".
- **FR-027**: A plan MUST open in the walkthrough view, with one step per
  planned change that names the review items it comes from and the files it
  will touch. Every handed-off item MUST appear in some step, including items
  the agent plans not to act on.
- **FR-028**: The user MUST be able to approve, drop and comment on each plan
  step, with the keys used for findings and review comments.
- **FR-029**: Sending "go" MUST hand the approved steps and the comments on
  them to the main instance. Dropped steps MUST NOT be implemented.
- **FR-030**: After implementing a plan the agent MUST open a walkthrough of
  the resulting changes.

**Design step and diagrams**

- **FR-031**: A larger walkthrough MUST open with a Design step holding one
  flow diagram and the decisions taken, each with the alternatives rejected.
  It MUST NOT hold a reading guide; the order of the steps is the guide.
- **FR-032**: A Design step MUST be allowed to own no changes.
- **FR-033**: An explanation MUST be able to hold a Mermaid diagram, which
  MUST be drawn as an image in a graphical frame, in colours that fit the
  current theme.
- **FR-034**: The user MUST be able to switch a rendered diagram to its source
  and back, and to comment on the diagram as a whole.
- **FR-035**: Installing a walkthrough MUST fail, naming the step, when one of
  its Mermaid diagrams does not render.
- **FR-036**: Opening a walkthrough MUST NOT wait on rendering more than once
  per diagram: a diagram already rendered MUST be shown from a stored image.
- **FR-037**: The walkthrough, tour and audit instructions for agents MUST say
  when to draw a diagram and in which form: text only for a very simple flow
  such as a straight line of a few boxes; Mermaid as soon as there is
  branching, crossing edges, more than a handful of nodes, or a sequence.

**Reading**

- **FR-038**: The walkthrough body MUST be 120 columns wide and centred when
  the window allows it, and as wide as the window otherwise.
- **FR-039**: Diff and excerpt lines longer than the body MUST wrap at a
  space, continue indented 4 columns past the line's own indentation, start
  with a dim continuation mark, and keep the line's background.
- **FR-040**: `n` and `p` MUST NOT scroll when their target is visible,
  and when it is not, MUST scroll only far enough to show it with 3 lines
  above it.
- **FR-041**: `N` and `P` MUST put the target step's heading at the top of
  the window.

### Key Entities

- **Hand-off draft**: what the hand-off buffer shows before sending: the
  candidate items with their included or excluded state, the route, and the
  instructions.
- **Route**: how the agent is told to act on a hand-off: overview first,
  implement now, or spec first.
- **Outcome**: the one-paragraph conclusion of a thread, held by the finding
  or review comment the thread is about. At most one per item.
- **Design note**: a longer design written by a thread into the issue
  tracker, linked from the item by its id.
- **Thread**: as in the glossary, a Claude instance forked from the main
  conversation, now kept one per item, identified so that it can be reopened
  after it was closed.
- **Plan**: the agent's answer to an overview-first hand-off: steps of
  planned changes, each with its source items, the files it touches and an
  approved or dropped state. It owns no changes.
- **Design step**: the first step of a larger walkthrough: a flow diagram and
  the decisions with their rejected alternatives.
- **Diagram**: a fenced block in an explanation, either text or Mermaid.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: Before any hand-off is sent, the user can see every item in it
  and the instructions that go with it, and can stop it. No item reaches the
  agent that the user did not see in that list.
- **SC-002**: Asking about a finding never changes how many findings are
  accepted.
- **SC-003**: A thread of any length adds nothing to the main conversation.
- **SC-004**: Opening ten threads in one review opens no additional window.
- **SC-005**: The user returns to the main instance from a thread, or to an
  item's thread from the walkthrough, with one key press.
- **SC-006**: A conclusion reached in a thread reaches the implementing agent
  without the user retyping or copying it.
- **SC-007**: With the overview-first route, no file changes between the
  hand-off and the user's "go".
- **SC-008**: Every walkthrough of a larger branch shows the flow of the
  change and its design decisions before the first line of code.
- **SC-009**: Reopening a walkthrough whose diagrams were already rendered
  renders nothing again: it opens as fast as one without diagrams.
- **SC-010**: In a window at least 124 columns wide, no line of prose is
  wider than 120 columns, and every wrapped code line is told apart from a
  real line at a glance by its mark and indent.
- **SC-011**: Moving to a finding that is already visible leaves every line on
  screen where it was.

## Assumptions

- Section 1 of the mockup page carries a recommendation (D) rather than a line
  marked "Chosen", while sections 2 to 6 say "Chosen". D is treated as chosen,
  because the chosen options of sections 2 and 3 are worded in terms of it.
- This changes three glossary entries, which must be updated in the same
  change: **Reply** ("Replying accepts the finding" no longer holds),
  **Thread** (no window of its own, one per item, reopened after it was
  closed) and **Review hand-off** (never to a thread). **Outcome**, **Plan**,
  **Route** and **Design step** are new terms.
- It supersedes parts of `specs/016-review-threads`: threads being off by
  default, the "Separate thread" and "New thread each time" options,
  hand-offs of `@ s` and `@ p` to threads, and threads in their own side
  window.
- A "larger" walkthrough is one with four or more steps. Smaller ones may
  carry a Design step but need not.
- The Design step applies to branch walkthroughs. A project tour already opens
  with an overview and a diagram, and a project audit keeps its form. Both may
  use Mermaid diagrams.
- The plan route is chosen per hand-off by the user. There is no automatic
  size threshold.
- "Spec first" tells the agent to write the items into a specification and
  then implement from it, with the skills the user already has for that
  (`/to-spec`, `/implement-spec`); "implement" uses `/implement`. This
  feature only writes the instruction; it does not change those skills.
- `@ p` (paste, don't submit) stays, and pastes what the hand-off buffer
  would send with the remembered route.
- Design notes go to the repository's issue tracker (beads in this
  repository). Where a repository has none, only the outcome paragraph is
  used.
- A thread can report an outcome to Emacs through the existing connection
  between Claude instances and Emacs, and a forked conversation can be resumed
  by an identifier after its process ended. Both were listed on the mockup
  page as "to verify" and are the first things to check in planning.
- The diagram renderer already installed on the workstation is used. It is
  slow enough (about a second per diagram) that rendering happens when a
  walkthrough is installed, not each time it is opened.
- The 120-column body and the scrolling change apply to walkthroughs, tours,
  audits and plans alike, since they share one view. Other Magit buffers are
  unchanged.
