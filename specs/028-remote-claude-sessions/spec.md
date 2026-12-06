# Feature Specification: Remote Claude Sessions

**Feature Branch**: `028-remote-claude-sessions`

**Created**: 2026-12-06

**Status**: Draft

**Input**: User description: "Remote Claude sessions: run Claude Code instances
on the desktop host from any Emacs (laptop) in a Rex tab, with path mapping,
re-attach from any Emacs, and commit gate/EDITOR through the UI Emacs. Whole
design as one feature; design: docs/design/remote-claude-sessions/design.org
(features f1-f4). Link the design, do not restate it."

## Context

Today the user works from a laptop by opening a terminal, connecting to the
machine `desktop` and running a terminal Emacs there, so that a Claude instance
keeps running with the laptop off and has desktop's compute power. The laptop's
own graphical Emacs, where the Claude side window, the review hand-off and the
Emacs tools live, is not part of that workflow.

This feature lets the user stay in the graphical Emacs in front of them. A
project on desktop is opened remotely, Claude is started as usual, and the
instance runs on desktop in a persistent terminal tab. It keeps working when
the laptop sleeps or is switched off, and any Emacs that reaches desktop can
take it up again, including another laptop and desktop itself.

The system design is settled in the **design document**
[`docs/design/remote-claude-sessions/design.org`](../../docs/design/remote-claude-sessions/design.org), with all five
decisions (D1 to D5) decided. This specification covers the whole design as one
feature, that is its proposed features
[F1](../../docs/design/remote-claude-sessions/design.org#f1) path mapping,
[F2](../../docs/design/remote-claude-sessions/design.org#f2) start a remote instance,
[F3](../../docs/design/remote-claude-sessions/design.org#f3) take remote instances up again and
[F4](../../docs/design/remote-claude-sessions/design.org#f4) commit gate and `EDITOR` through the UI Emacs.
It states what the user gets and how that is checked. How it is built is in
the design document and is not repeated here.

Terms, as the design document defines them (`GLOSSARY.md` has only "Claude
instance" so far):

- **UI Emacs**: the Emacs the user looks at.
- **Host Emacs**: the Emacs daemon on the machine where Claude runs.
- **Remote instance**: a Claude instance whose process runs on another machine
  than its UI Emacs.
- **Owner**: the one Emacs that has taken up an instance now and answers its
  requests.

## Clarifications

### Session 2026-12-06

- Q: Claude does not reconnect its editor connection by itself (research V1).
  How is FR-019 met when a short network loss closes that connection? → A: The
  owner restarts Claude by itself once the network is back, continuing the
  same conversation, as take-up does (research R16); FR-019 keeps its meaning.
- Q: Can a proxy that keeps Claude's connection open and reconnects to the
  current owner replace those restarts? → A: Yes (research V8). Each instance
  gets an IDE proxy on its machine, written in Rust (research R17); take-up
  and a network loss restart nothing. This supersedes the answer above.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Start Claude on desktop from the laptop's Emacs (Priority: P1)

The user opens a project on desktop from the laptop's graphical Emacs and
starts Claude the way they start a local instance. Claude runs on desktop. The
Claude side window, opening files and diffs, the selection, the Emacs tools and
the review hand-off behave as for a local instance, and every file Claude names
opens as the desktop file it is.

**Why this priority**: Without it nothing else exists. On its own it already
replaces the terminal Emacs on desktop while the laptop stays on.

**Independent Test**: From the laptop, open a desktop project, start Claude,
ask it to open a file, show a diff and call one Emacs tool that takes a path.
Each shows the desktop file in the laptop's Emacs, and the process is seen
running on desktop.

**Acceptance Scenarios**:

1. **Given** a buffer in a project on desktop, opened from the laptop,
   **When** the user starts Claude with the usual command, **Then** a Claude
   instance runs on desktop and appears in the Claude side window like a local
   one.
2. **Given** a running remote instance, **When** Claude opens a file or
   proposes a diff, **Then** the laptop's Emacs shows that file from desktop,
   not a file of the same name on the laptop and not an error.
3. **Given** a running remote instance, **When** the user sends a selection, an
   open buffer or a review hand-off to Claude, **Then** Claude receives paths
   it can read on desktop.
4. **Given** a running remote instance, **When** Claude calls an Emacs tool
   that shows something to the user (a design document, review comments),
   **Then** it appears in the laptop's Emacs.
5. **Given** a project on the laptop itself, **When** the user starts Claude,
   **Then** the instance works as it does today, and it too runs in a
   persistent terminal tab.
6. **Given** two machines on which the user's name or home directory differ,
   **When** a remote instance is used, **Then** paths still resolve correctly
   in both directions.

---

### User Story 2 - Claude keeps working while the laptop is away (Priority: P2)

The user closes the laptop or loses the network. Claude on desktop continues
its task. What needs only desktop (code navigation, diagnostics, formatting
after an edit) keeps working. What needs the user's eyes waits or falls back to
a plain question, and nothing hangs.

**Why this priority**: Running without the laptop is the reason for using
desktop at all.

**Independent Test**: Start a long task in a remote instance, put the laptop to
sleep, and check on desktop that the task goes on, that an edit is still
formatted and that a commit attempt is neither lost nor stuck.

**Acceptance Scenarios**:

1. **Given** a remote instance at work, **When** the laptop sleeps, exits its
   Emacs or loses the network, **Then** the instance keeps running on desktop.
2. **Given** no UI Emacs attached, **When** Claude uses code navigation or
   diagnostics, or edits a file, **Then** these work and the edit is formatted,
   served by the host Emacs.
3. **Given** no UI Emacs attached, **When** Claude tries to commit, **Then**
   the commit gate falls back to asking for permission in Claude's own prompt
   and does not wait for an Emacs that is not there.
4. **Given** no UI Emacs attached, **When** Claude calls a tool that needs the
   UI Emacs, **Then** the call fails promptly with an error Claude can report,
   and the instance goes on.

---

### User Story 3 - Take an instance up again from any Emacs (Priority: P2)

The user comes back: on the same laptop after sleep or a restart of Emacs, on
another laptop, or at desktop's own graphical Emacs. They attach to the
project's terminal session and the running instances are theirs again, with
the conversation as it stands and every Emacs feature working. If another
Emacs still holds an instance, the user is asked once and then takes it over.

**Why this priority**: Without it a detached instance can only be watched as
a terminal. It shares P2 with story 2: together they make the laptop
optional.

**Independent Test**: Start an instance from laptop A, detach, attach from
laptop B (or desktop's Emacs) and repeat the checks of story 1 there.

**Acceptance Scenarios**:

1. **Given** a remote instance whose UI Emacs went away, **When** the same
   Emacs attaches to the project's terminal session again, **Then** the
   instance is back in the Claude side window and opening files, diffs and
   Emacs tools work again.
2. **Given** an instance started from one laptop, **When** another laptop or
   desktop's own Emacs attaches, **Then** that Emacs becomes the owner and the
   instance works there as in story 1.
3. **Given** an instance started on desktop itself, **When** a laptop
   attaches, **Then** the laptop takes it up as a remote instance.
4. **Given** an instance another Emacs still holds, **When** the user takes it
   up, **Then** they are asked once to confirm, the new Emacs becomes the
   owner, and the former Emacs shows the instance as taken over, naming the
   new owner's machine, and answers no further requests for it.
5. **Given** a held instance that cannot be taken over, **When** the user
   takes it up, **Then** they are told which Emacs holds it and how to release
   it there, and nothing is changed.
6. **Given** an instance that cannot be reconnected to the new Emacs, **When**
   it is taken up, **Then** the user is told which part does not work and is
   offered a restart of Claude that continues the same conversation.
7. **Given** several instances in one project, **When** the user attaches,
   **Then** all of them are taken up.

---

### User Story 4 - Review commits and edit text in the Emacs in front of you (Priority: P3)

When Claude on desktop wants to commit, the commit review opens in the UI
Emacs, as it does for a local instance. When a command on desktop opens an
editor (a commit message, an interactive edit), that also opens in the UI
Emacs.

**Why this priority**: The instance is usable without it, by answering the
commit gate's question in Claude's prompt. The commit review is, however, one
of the main reasons to work in the graphical Emacs.

**Independent Test**: In a remote instance with the laptop attached, let
Claude commit: the review opens on the laptop and the user's edit to the
message ends up in the commit on desktop.

**Acceptance Scenarios**:

1. **Given** a remote instance with a UI Emacs attached, **When** Claude runs
   a commit, **Then** the commit review opens in the UI Emacs and the commit
   on desktop contains what the user approved, with their edits to the message.
2. **Given** the same, **When** a command in the instance's terminal opens the
   editor, **Then** the file opens in the UI Emacs and the command continues
   when the user finishes.
3. **Given** a remote instance with no UI Emacs attached, **When** Claude runs
   a commit, **Then** the gate asks in Claude's prompt (story 2, scenario 3).
4. **Given** a UI Emacs that took an instance over from another, **When**
   Claude commits, **Then** the review opens in the new owner, not the former
   one.

### Edge Cases

- The laptop's network drops for a moment and comes back without a detach: the
  instance stays attached and nothing has to be taken up again.
- A port the instance was started with is in use by something else when the
  instance is taken up: that channel cannot be restored. The user is told and
  offered the restart of story 3, scenario 6.
- Claude does not reconnect by itself after its UI Emacs returns, not even
  when asked to. A proxy beside each instance keeps Claude's connection open
  and reconnects to whichever Emacs owns the instance, so Claude is never
  restarted for this; while no Emacs is there, its editor requests fail at
  once.
- The former owner is asleep and cannot be told it lost the instance: it
  learns so when it wakes, and until then answers nothing for the instance.
- The user edits a file in the UI Emacs and does not save: code navigation and
  diagnostics on desktop see the file on disk. This is accepted; saving before
  handing work to Claude is the existing habit.
- Two Emacs sessions name desktop differently (a short name and a full name):
  both can take up the same instance.
- The instance ended while no Emacs was attached: on attach it is not offered
  as running, and what it left behind is cleaned up.
- Desktop's Emacs daemon is not running: the desktop-only tools fail with
  their usual error; the UI Emacs channels are not affected.
- A new Emacs tool with a path argument is added later: its paths are mapped
  without the tool doing anything for it.

## Requirements *(mandatory)*

### Functional Requirements

Starting and running:

- **FR-001**: The usual command to start Claude MUST work in a project opened
  remotely, and start the instance on the machine the project is on.
- **FR-002**: Every Claude instance, local or remote, MUST run in a persistent
  terminal tab on its machine, so that it outlives the Emacs that started it.
- **FR-003**: A remote instance MUST be a Claude instance in every respect the
  existing features rely on: the Claude side window, threads, sending text to
  it and the review hand-off.
- **FR-004**: Starting a local instance MUST keep working without any other
  machine being reachable.

Channels:

- **FR-005**: With a UI Emacs attached, the instance's requests that show
  something to the user or ask them something (opening files and diffs,
  selection, the Emacs tools, the commit review, the editor) MUST be served by
  that UI Emacs.
- **FR-006**: Code navigation, diagnostics and formatting after an edit MUST be
  served on the instance's machine and MUST work with no UI Emacs attached.
- **FR-007**: The listeners this feature adds MUST accept connections from the
  same machine only, and the editor channel MUST require a secret that is
  readable by the user alone.

Paths:

- **FR-008**: Every path a remote instance sends to the UI Emacs MUST be turned
  into the name under which that Emacs reaches the file, and every path the UI
  Emacs sends to the instance into the name on the instance's machine.
- **FR-009**: The mapping MUST apply to all requests of a channel at one place,
  so that a tool added later is covered without change.
- **FR-010**: The mapping MUST NOT depend on the user name or home directory
  being the same on both machines, and MUST leave local instances' paths
  unchanged.

Away and back:

- **FR-011**: When the UI Emacs detaches, exits or loses the network, the
  instance MUST keep running, and requests that need the UI Emacs MUST fail
  promptly instead of blocking.
- **FR-012**: With no UI Emacs attached, the commit gate MUST fall back to
  asking in Claude's prompt.
- **FR-013**: Attaching to a project's terminal session from any Emacs MUST
  take up the Claude instances running in it: they appear in the Claude side
  window, and the channels of FR-005 are served by that Emacs from then on.
  Claude keeps running through a take-up; its editor connection moves to the
  new owner without a restart.
- **FR-014**: Each instance MUST keep, on its own machine, a record of what
  another Emacs needs to take it up, including who the owner is. The record
  MUST be removed when the instance ends.
- **FR-015**: An instance MUST have at most one owner at a time.
- **FR-016**: Taking up an instance that another Emacs holds MUST ask the user
  once, then make the new Emacs the owner. The former Emacs MUST mark the
  instance as taken over, naming the new owner's machine, and stop answering
  for it.
- **FR-017**: When a take-over is not possible, the system MUST refuse, name
  the Emacs that holds the instance and say how to release it there. A command
  to release an instance MUST exist.
- **FR-018**: When a channel cannot be restored on take-up, the system MUST say
  which one and offer to restart Claude continuing the same conversation.
- **FR-019**: A short loss of the network that ends without a detach MUST NOT
  require the instance to be taken up again. Claude's editor connection MUST
  come back by itself once the network is back, without restarting Claude.

Commit gate and editor:

- **FR-020**: With a UI Emacs attached, the commit gate of a remote instance
  MUST open the commit review in that Emacs, with the same result as for a
  local instance.
- **FR-021**: With a UI Emacs attached, a command in the instance's terminal
  that opens the editor MUST open the file in that Emacs and wait for the user
  to finish.

Boundaries:

- **FR-022**: The feature MUST work through the public functions of the
  upstream Emacs packages it builds on and through this repository's own
  configuration. It MUST NOT require a modified copy of them.
- **FR-023**: The agent sandbox policy for shell commands on the instance's
  machine MUST stay as it is.

### Key Entities

- **Claude instance**: one running Claude with its conversation, in a terminal
  tab on its machine. Existing term; now always in a persistent tab.
- **Remote instance**: an instance seen from an Emacs on another machine.
- **Instance record**: what an instance leaves on its machine for any Emacs to
  take it up: which project and tab it is, how it is reached, and its owner.
- **Owner**: the one Emacs serving an instance's user-facing requests now.
- **UI Emacs / Host Emacs**: the Emacs the user looks at, and the Emacs daemon
  on the instance's machine.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: Starting Claude in a desktop project from the laptop takes the
  same number of user actions as starting a local instance: one command.
- **SC-002**: In a test covering every kind of request that carries a path, in
  both directions, 100% of paths resolve to the right file, on a pair of
  machines with different user names and home directories.
- **SC-003**: A task started in a remote instance completes with the laptop off
  for its whole duration.
- **SC-004**: After attaching, a detached instance is fully usable again
  (story 1's checks pass) within 15 seconds and with at most one further user
  action.
- **SC-005**: An instance started on one of three places (laptop A, laptop B,
  desktop's own Emacs) can be continued from each of the other two without
  touching the first.
- **SC-006**: With no UI Emacs attached, a commit attempt reaches a question in
  Claude's prompt within 5 seconds, and no request waits longer than its
  normal timeout.
- **SC-007**: With a UI Emacs attached, a commit from a remote instance is
  reviewed in that Emacs in 100% of attempts.
- **SC-008**: The user no longer needs a terminal Emacs on desktop for any step
  of working with Claude there.
- **SC-009**: Local instances lose nothing: every check that passes for a local
  instance before this feature passes after it.

## Assumptions

- The design document is the source for how this is built; where this
  specification and the document disagree, the document's decided outcomes
  (D1 to D5) hold and the specification is corrected.
- The machine in question is `desktop`. Other machines are supported only as
  far as the design gives it for free.
- Desktop runs the personal terminal multiplexer server and an Emacs daemon
  with this repository's configuration, as it does today.
- The laptop reaches desktop without a password or host key prompt.
- Unsaved buffers in the UI Emacs are not visible to the tools that run on
  desktop.
- One Emacs can end another's hold on an instance in the multiplexer in use
  (verified, research V4), so the take-over (FR-016) is built; release-first
  (FR-017) remains for when the take-over is turned off.
- Claude does not reconnect its editor connection by itself, and asking it to
  does not help (verified, research V1). Behind a proxy that keeps its
  connection open and redials the owner, the same Claude keeps working
  (verified, research V8), so take-up needs no restart and no user action
  (research R17); SC-004 is met without the extra action it allows.
- Changes to the upstream Emacs packages are out of scope; the design document
  names what an upstream change would simplify.
- New terms (UI Emacs, host Emacs, remote instance, owner, instance record) are
  added to `GLOSSARY.md` at planning.
