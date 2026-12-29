# Workstation Config

Personal NixOS + Home Manager configuration for three machines (x13-laptop,
work-laptop, desktop). This glossary pins down terms used when designing
config changes. Keep terms short and link decisions to the relevant ADR under
`docs/adr/`.

## Language

### Audio

**Acoustic Echo Cancellation (AEC)**:
Subtracting the known playback signal (the reference) from the microphone
input so remote parties don't hear the local speakers.
_Avoid_: noise cancellation, noise suppression, mic filtering

**Noise suppression**:
Removing unpredictable background noise (fans, keyboards) from the
microphone. Does not use a reference signal and cannot remove speaker bleed.
This repo runs it as its own stage (RNNoise or DeepFilterNet in a filter-chain) after AEC,
switched with "Suppress background noise" in the rail's Microphone list
(`specs/022-voice-noise-suppression`); the WebRTC engine's own suppressor is
then off.
_Avoid_: conflating with AEC

**NS pair**:
What the noise suppression filter-chain adds: a virtual source that apps
record from (`noise-suppress-source`) and a capture stream that reads its
input (`noise-suppress-capture`), pinned to the picked mic or, with AEC on,
to the echo-cancel source.

**Voice chain**:
The ordered stages between the picked mic and an app on the default
microphone: `mic → [AEC] → [noise suppression] → app`. AEC always comes
first; each stage is optional and switched on its own.
_Avoid_: putting a suppressor before AEC

**Reference signal**:
The audio an AEC implementation knows is being played, and therefore can
cancel. This repo runs the echo-cancel module in monitor mode, so the
reference is the monitor of the default sink: all playback, with no app
routed through a virtual sink.

**Echo-cancel pair**:
What PipeWire's echo-cancel module adds: a virtual source that apps record
from, a capture stream that reads the physical mic (the AEC input), and, in
monitor mode, a stream that reads the default sink's monitor. Apps play to
the real sink.

**AEC input**:
The physical mic the echo-cancel capture stream reads from. The rail's
Microphone list pins it to the picked mic, and its "Cancel speaker echo"
switch decides whether apps on the default mic hear it echo cancelled
(`specs/021-echo-cancel-switch`).
_Avoid_: echo-cancel mic, picking "Echo Cancellation Source" as a device

### Emacs / Claude Code

**Claude instance**:
One running Claude Code process together with its terminal buffer, bound to
a project. A project may run several at once; each has an optional name. It
runs in a Rex tab on the project's machine, so it outlives the Emacs that
started it (`specs/028-remote-claude-sessions`, ADR 0014).
_Avoid_: Claude frame, Claude session (upstream's internal struct name)

**UI Emacs**:
The Emacs the user looks at. It shows a Claude instance and, as its owner,
answers its user-facing requests, wherever the instance runs.
_Avoid_: local Emacs, client Emacs

**Host Emacs**:
The Emacs daemon on the machine where a Claude instance runs. It serves what
is about that machine's files: code navigation, diagnostics and format on
edit. For an instance on the UI Emacs's own machine the two are the same
machine.
_Avoid_: remote Emacs, server Emacs

**Remote instance**:
A Claude instance whose process runs on another machine than its UI Emacs,
which reaches the project under a TRAMP prefix.
_Avoid_: remote session (rexel's and TRAMP's word for other things)

**Owner**:
The one Emacs that has taken up a Claude instance now and answers its
requests. An instance has at most one; with none it is released and runs on.
_Avoid_: controller, client

**Instance record**:
The JSON file a Claude instance leaves on its machine, under
`$XDG_STATE_HOME/claude-rex/`: its fixed ports, the Rex session and block
that run it, and its owner. Any Emacs reads it to take the instance up.
_Avoid_: lockfile (Claude Code's own file in its `ide/` directory)

**Claude side window**:
The dedicated side window (right edge by default) that shows one Claude
instance. The default place an instance is displayed.
_Avoid_: Claude frame, Claude popup

**Claude panel**:
The set of Claude side windows visible in the current tab. Hiding the panel
remembers the set so a project's members can be restored later.

**Review comment**:
A remark the user attaches to something Magit shows: a hunk, a region of a
hunk, a whole file, one or more commits, or another item such as a branch; or
to a walkthrough's step or a passage of its explanation. Pending until handed
off, then sent; sent comments stay visible, dimmed, until discarded.

**Passage**:
The part of a step's explanation a review comment is about: the text the user
selected, or else the list item or paragraph they were in. Handed off quoted,
so the agent reads which of its words the comment answers.
_Avoid_: section (a Magit section is something else)

**Review hand-off**:
Sending the repository's pending review comments, and the accepted findings of
its walkthroughs, to its agent-shell as one prompt, which marks them sent.
It is reviewed in the hand-off buffer first, carries a route, and always goes
to the project's main conversation, never to a thread. Dismissed findings are
not mentioned. Findings that were discussed but left unmarked are offered,
excluded until the user includes them, which accepts them.
_Avoid_: send, submit (the last key press of a hand-off, not the whole of it)

**Hand-off buffer**:
The buffer a review hand-off is checked in before anything is sent. It lists
the items, each included or excluded, shows the route and ends in the
instructions the prompt opens with, the only text the user can edit. Only
included items are sent; excluded ones keep their state.
_Avoid_: draft (its state in memory), review list (which only shows the
prompt), handoff note (a summary for a fresh context)

**Route**:
How the agent is asked to treat a review hand-off: overview first (say per
item what it will change, then wait for "go"), implement now, or spec first.
Chosen in the hand-off buffer and kept for the session. It supplies the
instructions the prompt opens with, until the user edits them.
_Avoid_: mode, workflow

**Thread**:
An agent-shell forked from the project's main conversation to discuss one
review item, named `review: <label>` after what it is about. It starts
with the main conversation's history but adds nothing to it, and it is never
itself a fork source. When the project has no main shell, it starts empty.
An item has at most one. It is shown in the
window of the main shell, in its place, is identified by its conversation, and
is reopened from that conversation after it was closed. A finding's thread
survives an Emacs restart; a comment's lasts the session.
_Avoid_: branch (git), session, side window (where it is shown)

**Direct comment**:
A review comment handed off alone, the moment it is written, leaving other
pending comments untouched. It goes to the item's thread by default; the `@`
menu's `-m` sends it to the main conversation instead. Phrased neutrally,
since it is often a question rather than a change request.
_Avoid_: quick comment (clashes with quick prompt)

**Walkthrough**:
An agent's guided tour of the committed changes between a base and a head
commit, or, as a project tour or project audit, of the code at one commit.
It splits them into steps in reading order and carries the agent's findings
on them. Fixed to its commits, so it does not change as the branch moves on.
A plan is the fourth kind, and the one that shows no code. A diagram in an
explanation is a text block or a Mermaid block rendered as an image. A
walkthrough of a change with four or more steps opens with a design step.
_Avoid_: tour (unqualified), review (which is the user's side)

**Plan**:
A walkthrough that says what the agent will change in answer to a review
hand-off on the overview route, written at one commit before anything is
changed. Each step names the review items it answers and the files it will
touch, and shows no code and no findings. The user approves or drops each
step; "go", handed off from the plan, sends the approved steps and the
pending comments on them, and marks the plan sent. A branch has at most one.
_Avoid_: overview (the route that asks for it), proposal, spec (a
specification is the spec-first route's), todo list

**Project tour**:
A walkthrough that introduces a whole project, or one area of it, at one
commit: an overview with a diagram first, then its parts and the flows that
cross them, each saying what it uses and what uses it. A diagram is a text
block or a Mermaid block rendered as an image. It shows code as excerpts and
carries no findings.

**Project audit**:
A walkthrough that reviews a whole project, or one area of it, at one commit
for defects and code smells. Its findings are grouped into one step per area
and are marked and handed off like any other.
_Avoid_: review (which is the user's side), security scan (a separate tool)

**Code excerpt**:
Lines of one file at a project tour's or audit's commit, shown as a hunk of
context lines, so it is visited and commented on like any hunk. The
walkthrough stores where the lines are, not the lines.

**Step**:
One concept of a walkthrough: an explanation plus the diffs or code excerpts
that make it up. Definitions come before their consumers, wiring after its
parts and tests beside their subjects. A design step is the one step that
shows neither, and is not counted among the numbered steps.

**Design step**:
The first step of a walkthrough of a change, headed "Design": one flow
diagram of the parts and data the change touches, then the decisions behind
it, each with its reason and what was rejected. It owns no files. Required
when the walkthrough has four or more other steps.
_Avoid_: overview (a project tour's first step, and a route), design note (an
issue filed from a discussion), reading guide (the steps' order is the guide)

**Finding**:
A suggestion the agent makes about a walkthrough's changes or code, with a
severity and usually anchored to lines of one file. A project audit's
finding is also a defect (behaves wrongly) or a smell (works, but costs to
keep). Unmarked until the user accepts or dismisses it. Only accepted
findings are handed off; one already handed off can be accepted again, as
a follow-up. Discussing a finding never marks it.
_Avoid_: review comment, which is always the user's own remark

**Reply**:
The user's answer to a finding: agreement with a twist, a correction or a
question. A finding has at most one, kept with it and handed off under it
once the finding is accepted. Replying marks nothing: it neither accepts
the finding nor sends it again. What the user types to ask about a finding
at once (`@ d`) is not a reply: it goes out with the finding that one time
and is not kept.
_Avoid_: review comment (that is on a diff or an explanation, not on a
finding), message (what `@ d` reads on a finding)

**Follow-up**:
A finding already handed off that the user accepted again, handed off once
more with its reply and outcome. It is marked as a follow-up, so the agent
reads it as a continuation rather than a new finding. Replying to a sent
finding does not make one; accepting it does.

**Outcome**:
What a discussion about one review item agreed, as one paragraph kept with
the item: a finding or a review comment. Recorded by the agent that held
the discussion, or edited by the user; shown with the item and handed off
with it as an agreed outcome. It is not a mark: the item stays pending,
accepted, dismissed or sent as it was.
_Avoid_: conclusion, resolution, decision (an ADR records one), reply (the
user's own words on a finding)

**Design note**:
An issue in the tracker that holds a design too long for an outcome's one
paragraph. The item keeps only its id, beside the outcome, and the hand-off
names it so the agent reads it there.
_Avoid_: ADR (a lasting decision under `docs/adr/`), spec, design doc

**Design document**:
One Org file, `docs/design/<slug>/design.org`, that the agent writes from a
brief for a larger change or a new program and the user reads in Emacs: the
goal, the parts and flows as diagrams, data shapes, the design decisions, and
the proposed features. Marked `#+DESIGN_DOC: 1`. The file, not the
conversation, is the record.
_Avoid_: design note (an issue), plan (a review plan answers a hand-off),
walkthrough (of changes already made), ADR (one lasting decision), `spec.md`
(the specification of one feature)

**Design decision**:
A question of a design document with two or more workable approaches: its
options, a comparison against named criteria and a recommendation. OPEN until
the user chooses; then DECIDED, or MOOT when another decision removed the
question. Sections that build on it say so with `ASSUMES`.
_Avoid_: ADR (records a lasting decision of this repository), outcome (what a
review discussion agreed)

**Option**:
One workable approach to a design decision, titled with a letter: what it is
and what it means for the system. An option the user adds says so.

**Remark**:
The user's input to a design document: a `remark` block written into the file
after the element it is about, to decide, reopen, add an option or ask. The
agent removes it once acted on and records it in the change log.
_Avoid_: review comment (on a diff or an explanation, kept by Magit), reply
(the user's answer to a finding)

**Display feature**:
One thing a design document can show (a Mermaid diagram, an executed block, a
table formula, a folded heading, ...), described once with a working example
in the design-document skill's `features.org`.

**Proposed feature**:
A slice of a design document that can be specified and built on its own,
listed in build order in its last section, `fN`. Handing one off starts a
feature specification that links back to it.
_Avoid_: feature (unqualified: a Spec Kit feature is the specification it
leads to), display feature

**LSP-enabled mode**:
A major mode for which the user's Emacs config starts a language server,
through lsp-mode or eglot, directly or through a parent mode. Agents start a
language server only for files in such a mode.
_Avoid_: LSP filetype, supported language

**Checkout**:
A main checkout or a worktree of a repository: the nearest directory holding
a `.git` directory, or a `.git` file that points into a `worktrees`
directory. It bounds the project a file's language servers belong to, so a
worktree never shares a server with the checkout its directory lies in. A
submodule belongs to the checkout around it.
_Avoid_: repo root, workspace

**Agent-started server**:
A language server whose start an agent caused, through an lsp-mcp tool or
the format-after-edit hook. Only these are subject to idle shutdown. A server
the user started is never one, whoever uses it later.
_Avoid_: agent server, headless server

**Idle shutdown**:
Stopping an agent-started server that no agent has used for
`lsp-mcp-idle-shutdown-seconds` and that no file the user opened is attached
to, or whose checkout is gone.
_Avoid_: reaping, garbage collection

### Agents / command rewriting

**Rewriter chain**:
The ordered set of stages that rewrite a Bash command before an agent runs
it, declared in `agents.bashRewriters` and run by a single `PreToolUse` hook.
One hook, because matching hooks run in parallel and the winning rewrite would
otherwise be undefined. See `docs/adr/0003-agent-bash-rewriter-chain.md`.
_Avoid_: hook chain, rewrite pipeline

**Rewriter stage**:
One executable in that chain, identified by its `order`. Reads the hook
payload on stdin, prints either nothing (no change) or an `updatedInput`.
`rtk` is order 50, the process cap order 90.
_Avoid_: rewriter hook, filter

**Cap policy**:
The per-machine limits the process cap enforces: a foreground allowance, a
longer background allowance, a grace period between the stop request and the
kill, and the token that opts a command out.

**Capped command**:
One Bash tool call with a runtime limit. In an agent box `timeout` enforces the
limit, and a child that left the process group lives until the box ends. Outside a
box a transient systemd scope does it, and the whole process tree ends with it.
_Avoid_: wrapped command, scoped command

**Kill record**:
The journal entry a capped termination leaves behind — command text, time and
the allowance that applied, all tagged `claude-cap`. Read them with
`journalctl --user -g claude-cap`. The only durable trace; there is no log file.

### Agents / commits

**Commit gate**:
The decision on every `git commit` an agent runs, made by
`agent-commit-gate` inside the rewriter chain. It denies a commit that stages
in the same call, lets commits through in an agent worktree when that is
enabled, and otherwise applies the gate mode. Fails closed: when it cannot
decide, it asks. See `docs/adr/0006-agent-commit-gate.md`.
_Avoid_: commit guard (its predecessor, which only did the staging check),
commit hook

**Gate mode**:
How the commit gate handles a commit outside agent worktrees: `ask` (the
permission prompt), `emacs` (review in Magit, where Emacs makes the commit) or
`deny`. Taken from `AGENT_COMMIT_GATE` at launch, then the override file that
`agent-commit-gate-set` writes, then `agents.commitGate.mainCheckout`.

**Agent worktree**:
A linked worktree created for an agent. Claude Code makes them as
`.claude/worktrees/<name>` on the branch `worktree-<name>`, with the
`CLAUDE_BASE` marker in its git dir. Also one that agent-workspace made for a
crew agent: `.agent-shell/worktrees/<role>-<name>`, on a branch it noted as an
agent's. A worktree the user made, or an agent
worktree with another branch checked out, is not one.
_Avoid_: Claude worktree, isolated checkout

**Worktree include list**:
A repository's own list of local-only paths (`.worktreeinclude` at the root of
the main worktree, itself kept out of git) that every new linked worktree gets
from the main worktree. Each path is linked back to the main worktree's copy,
so all worktrees share one; paths under `.claude/` are copied instead, so each
worktree keeps its own approvals. Claude Code reads the same list for agent
worktrees.
_Avoid_: worktree template, shared files

### Agents / box

**Agent box**:
The boundary around one agent session: a transient systemd service that runs as
the user, where only the project, the state directories and granted directories
are writable. It covers the harness, shell commands, hooks and MCP servers, and
ends with its session. See `docs/adr/0016-agent-sessions-run-in-a-box.md`.
_Avoid_: sandbox, which is Claude Code's own feature and is off; container, jail

**Grant**:
Write access to one more directory for one running box, given by the user with
`agent-box grant` or `C-c l g` in Emacs. It ends with the box.
_Avoid_: permission, which is a rule of the harness

**State directories**:
The declared places outside the project that every box can write, such as harness
logins and tool caches (`agents.box.statePaths`).
_Avoid_: allowed paths, writable paths

**Hidden locations**:
Credentials and sockets that no box can read or reach (`agents.box.hiddenPaths`,
and `agents.box.containerPaths` without the container choice).
_Avoid_: denied paths, credential list

**Container choice**:
The user's decision, for one project, that its new boxes can reach Docker, Podman
and libvirt (`agent-box containers on`). It weakens the boundary, because a
container can mount and change any file of the user.
_Avoid_: container permission, container mode

### Agents / context

**Context size**:
The number of tokens the agent currently holds for the session. Read-only,
supplied by Claude Code to the status line. See
`docs/adr/0008-agent-context-hygiene.md`.
_Avoid_: context window, which is the model's maximum, not the current size

**Warning point**:
A context size at which the status line changes state. There are two: 200K
(yellow) and 400K (bold red), set by `agents.context.warnTokens` and
`agents.context.strongTokens`.
_Avoid_: threshold, limit

**Summarization point**:
The context size at which the agent automatically summarizes its
conversation: Claude Code's default, unless `agents.context.autoCompactTokens`
sets one.
_Avoid_: compaction limit, auto-compact window

**Handoff note**:
A short note with "Tried", "Failed" and "Next" parts, appended to the
in-progress bead by `/bead-handoff` before a reset. Lives with the bead, not
in the conversation, so the next session finds it through `bd prime`.
_Avoid_: summary, session notes

**Tool-server loadout**:
The set of MCP servers connected for a session: the global default plus any
servers a repository opts in to through `agents.mcp.optIn.servers` plugins.
_Avoid_: MCP config, server list

### Emacs / beads

**Bead**:
One issue in the beads tracker, identified by `dot-emacs-<suffix>`. Lives in
`.beads/` beside the worktree, so it belongs to a repository the way a branch
does.
_Avoid_: ticket; task, which is one of bd's `issue_type` values and so already
means something narrower

**Ready**:
Open and unblocked: every dependency of the bead is closed, so it can be
claimed now. Computed by `bd`, never derived in Emacs — a second
implementation of blocker resolution would drift from the first.
_Avoid_: open, which includes blocked beads

**In progress**:
Claimed, by a person or by an agent. The assignee says who holds it, not
whether it is yours; a bead an agent is working on is in progress.

**Claim**:
Taking a bead: the assignee becomes you and the status becomes in
progress, in one act rather than two. Claiming a bead somebody else holds
is a takeover, and asks first.

**Beads section**:
The Magit status section showing the open beads and the memories of the
repository at `magit-toplevel`. Absent when the repository has no `.beads/`,
and when it has neither an open bead nor a memory.

**Issue tree**:
The `Issues` part of the Beads section: every open bead once, drawn under the
first open bead it waits on, or else under its parent, or else at the top. A
bead with further blockers is pointed at from under each of them rather than
repeated.
_Avoid_: dependency graph; a bead with two blockers still has one place in the
tree.

**Blocked**:
Open and not claimable, because bd names an open blocker for it. The tree also
draws as blocked an open bead that bd calls neither ready nor deferred: that it
cannot be started is the one thing known about it.

**Deferred**:
Put off until a date with `bd defer`, and out of the ready set until then.
Read off bd's own `deferred` status or `defer_until` field, never worked out
from the date.

**Memory**:
A note stored with `bd remember`, identified by a key bd derives from its
first words. Lives in the tracker beside the beads, not in a file.
_Avoid_: memory file, MEMORY.md

**Parent**:
The larger bead a bead belongs to — an epic over its tasks, a task over its
subtasks. A bead has at most one, named by bd's own `parent` field.
_Avoid_: epic for the relation; an epic is an `issue_type`, and a parent need
not be one.

**Blocker**:
An open bead a bead depends on, and so cannot be claimed past. Which beads are
blocked and by what is `bd blocked`'s answer, never derived in Emacs — the same
rule as **Ready**, and for the same reason. A dependency on a closed bead is
not a blocker, which falls out of asking bd rather than being decided here.

**Dependent**:
A bead that depends on this one. In the issue tree it is a bead drawn
underneath; the identities beyond that cost a call bd warns is slow on a bead
many others hang off, so they are read only when asked for.
_Caveat_: `bd list` and `bd ready` count only the beads joined by a `blocks`
edge, while `bd show` also counts children — an epic of seven tasks is reported
as having no dependents by the first two and seven by the third. Moving to a
dependent asks `bd show`, so an epic's children stay reachable.

**Jump history**:
Where the relation jumps of this Emacs session started, most recent first, so
`beads-go-back` can retrace them. Pushed only once a jump has happened, and not
persisted across sessions.

**Agent session**:
The Claude Code instance of this repository that a prompt about a bead goes to.
A repository can have none, one or several; with several, `claude-code-ide`
chooses as it does for the review hand-off, and a prefix argument asks.
`beads.el` never names the agent package — the configuration plugs it in.

**Quick prompt**:
A reference to one or more beads pasted, unsent, into the agent session's
input, for the developer to finish in their own words. Only the id travels; the
agent reads the bead from `bd` itself.

**Explore prompt**:
The configurable instruction that has the agent study one bead — through
`bd show`, with its relations and comments, and the code it concerns — and
reply with its understanding and the decisions still open, as questions. It
forbids implementing anything, so which skill carries out the work stays the
developer's choice.
_Avoid_: plan, which suggests the agent produces an implementation plan

### Emacs / windows

**Side-by-side split**:
Dividing a window into windows placed left and right of each other.
_Avoid_: horizontal split, vertical split (Emacs uses both for this)

**Stacked split**:
Dividing a window into windows placed above and below each other.
_Avoid_: horizontal split, vertical split

**Row**:
A group of windows that share one side-by-side split. Windows in a row
are kept at equal width.
_Avoid_: combination, column

**Automatic split**:
A split Emacs chooses on its own to show a buffer, as opposed to one the
user asks for with a split command. Automatic splits are always
side-by-side and never make windows narrower than a set minimum.
_Avoid_: pop-up window

### Emacs / projects

**Project**:
A git repository that project.el remembers. Created in Emacs by either
cloning or creating a new one; both land directly under a project parent
directory.
_Avoid_: repo (when the project.el registration matters), projection
project, flake

**Project parent directory**:
A directory whose immediate children are projects. project.el scans each one
at startup, and it is where new and cloned projects are placed. Any path can
be chosen at the prompt, but only the configured ones are scanned.
_Avoid_: workspace, projects root

### Emacs / Org

**Document look**:
How an Org buffer is shown by default: numbered sections instead of
starred, coloured headings, prose in a proportional sans face with
tables, blocks and inline code kept monospace, TODO keywords as labels,
tags as quiet text, and drawers folded to one dim line. It is a per-buffer display state,
switched with `C-c t v` (`my/org-document-look-mode`); turning it off shows
the plain Org text. It never changes the file or export
(`specs/025-org-document-look`, `specs/026-org-detail-polish`).
_Avoid_: theme, org-modern (one of its parts)

**Colon block**:
Consecutive Org lines starting with `:` and a space, Org's fixed-width
example text. The document look draws a grey bar in place of the colons.
_Avoid_: blockquote, fixed-width block

**Org's own tag**:
A tag Org adds itself, such as ATTACH when a file is attached or ARCHIVE when
a subtree is archived, as opposed to a tag the user types. The document look
shows these as icons.
_Avoid_: system tag, special tag

### Binary cache

**attic cache**:
A named namespace on the private binary cache these machines pull from, each
with its own signing key and its own push permission. These machines use one,
`homestach`, for both directions: they pull from it and the ones that are not
work machines push to it, alongside the homestach repo's own closures. Other
projects have namespaces on the same server; they are not listed here, because
a namespace nothing on these machines pulls from is only a substituter to time
out on. A namespace is not free — it needs a key and a token issued on the
server, in the homestach repo — which is why this repo has none of its own.
`modules.attic.cacheName` is where that choice is written. Public in the sense
that pulling needs no token; reachable only from the tailnet.
_Avoid_: "the cache" unqualified, which reads as cache.nixos.org

**push hook**:
The mechanism that uploads freshly built paths to an **attic cache**. Fires
per build, hands the paths off, and never makes the build wait on the upload.
_Avoid_: "watcher", which names a different upstream mechanism that does not
work here

**pull-only machine**:
A machine configured to fetch from the **attic cache** but not to upload to
it. The work laptop is one: what it builds can involve dependencies fetched
with work credentials, which have no business on a personal cache.

### Dev environments

**Environment kind**:
One of the four things `nix-init` can scaffold for a project: `shell`,
`flake`, `devenv`, `services-flake`. A project has at most one, identified
by its marker file.
_Avoid_: template, which is the file a kind is written from, not the choice

**Loader directive**:
The line in `.envrc` that hands control to nix — `use nix`, `use flake`,
`use devenv`. Each environment kind maps to exactly one. A project has a
single `.envrc`, so the directive is what a second kind collides with.

**Service**:
A long-running process an environment declares (postgres, redis). Started by
a supervisor — `just up`, `devenv up` — never by direnv, which only enters an
environment and exits.
_Avoid_: conflating with the environment that declares it

**Secrets backend**:
Where a project's secrets live and which tool reads them: `sops`, `dotenv`,
or `secretspec`. Chosen independently of the environment kind, so any kind
can carry any backend, and a project may have none.
_Avoid_: provider, which is secretspec's word for the 33 stores it can read;
the secretspec backend uses the sops provider, and those are two levels

**Backend marker**:
The file whose presence means a project already has a secrets backend —
`secretspec.toml`, `.sops.yaml`, `.env`. The counterpart to an environment
kind's marker, and what a second backend collides with.

**Load-time secret**:
A secret direnv exports on entering the directory, so every process under
that root inherits it — including, under `envrc.el`, everything Emacs spawns
there. Only the dotenv backend works this way.
_Avoid_: treating the blast radius as terminal-only; it is not

**Explicit-run secret**:
A secret that reaches only the one child process asked for it, via
`sops exec-env` or `secretspec run`. The sops and secretspec backends work
this way.

### Provisioning

**Installer entrypoint**:
The single command run from a booted NixOS installer that takes a machine
from "no repo" to "installed": it fetches this repo and walks through every
provisioning step in order. Safe to re-run; it resumes where it stopped. It
can also reinstall a machine that is already registered. Firmware
preparation is outside it.
_Avoid_: bootstrap, which already names the host-key + git-agecrypt step
that the entrypoint runs as one of its stages

**Bootstrap**:
Installing the shared host age key and unlocking the encrypted private files
in a checkout. The first thing any fresh checkout needs, installer or not.
_Avoid_: using it for the whole install

**Registered machine**:
A machine with an entry in the machine registry, and so a NixOS
configuration to install or rebuild. Only a registered machine with a
declarative disk layout can be (re)installed by the installer entrypoint.

### Desktop / sessions

**Session**:
What the user picks at login and runs until logout: COSMIC
(`modules/cosmic-de`), or the shared Wayland session (`modules/wm`) under
one of its compositors: Mango (`modules/wm/mango`) or Umbriel
(`modules/wm/umbriel`, `specs/024-umbriel-session`). Either compositor runs
the same rail (`modules/quickshell`), scripts and services, and either can
be on without the other. Several sessions can be installed on one machine.
_Avoid_: desktop (ambiguous between session and machine)

**Login screen**:
The greeter greetd runs before any session starts; it lists every installed
session. Exactly one module owns it per machine: `cosmic-greeter` from
`modules/cosmic-de`, or the Quickshell greeter from `modules/quickshell`
(switched by `modules.wm.greeter.enable`).
_Avoid_: display manager (greetd is the display manager; the greeter is its UI)

**Display setup**:
A known combination of connected displays (matched as a whole set by make,
model and serial) with each display's position, mode, scale, rotation and on/off,
declared in `modules.wm.displays.setups` and applied by kanshi on hotplug.
Displays that match no setup get the compositor's auto placement.
_Avoid_: profile (kanshi's word for the generated form), monitor config

**Undocked profile**:
The kanshi profile `modules/wm` always generates for the laptop panel
alone, enabled at `0,0`, so undocking from a setup that turned the panel off
brings it back. The setup name `undocked` is reserved for it.

**Displays card**:
The floating card, "Displays" in the launcher, that draws the connected
displays to scale and lets the user drag them, change one display's mode,
scale, rotation and on/off, and apply the result. An applied layout reverts
after ten seconds unless kept. It stores nothing: a layout that should
return on hotplug is copied from it as a display setup
(`specs/018-display-layout-card`).
_Avoid_: display settings, wdisplays (the program it replaced)

**Copy** (display):
A display that shows another display's picture instead of a part of the
desktop. The displays card makes one and the shell draws the picture; the
pointer, focus and windows never go to it
(`specs/020-duplicate-display`).
_Avoid_: mirror, clone

**Source** (display):
The display a copy shows. In every other way an ordinary display; it can
have several copies, and a copy is never a source.

**Stack** (displays):
A source and its copies, drawn and dragged as one tile in the displays
card.
_Avoid_: stacked split (that is a window layout)

**Orientation**:
Whether a display is landscape (wider than tall) or portrait (taller than
wide), as it is currently shown, rotation included. Read from the live
display, not from its display setup, so unknown displays have one too.
_Avoid_: rotation (one cause of portrait, not the same thing)

**Tiling layout**:
How Mango arranges the windows of one tag: tile, scroller, grid, deck,
monocle, their vertical variants, and others. Each tag has its own. In
Umbriel, each workspace has one of scrolling, master, dwindle or stacking,
shown with the glyph of scroller, tile, dwindle and a stacking glyph. A tag
shown on a portrait display never keeps a landscape layout from the layout
cycle: it gets the vertical variant, and the reverse on a landscape display.
_Avoid_: layout alone (the picker and the disk have layouts too)

**Layout cycle**:
The tiling layouts Super+n, or a click on the rail's layout glyph, steps
through for the active tag: tile, scroller, grid, deck, monocle on a
landscape display; their vertical variants and monocle on a portrait one.
In Umbriel: master (tile, the default), scrolling, dwindle, on any display.

**Rail**:
The Mango and Umbriel sessions' bar: three capsules in the island colour along the top
edge of each screen, on the frame (workspaces, clock, status), with gaps
between them. Drawn by Quickshell together with its popups
(`specs/012-mango-rail-bar`, restyled in `specs/013-mango-islands-shell`,
moved off waybar in `specs/014-quickshell-rail`).
_Avoid_: panel (that is the laptop's built-in display)

**Compositor backend**:
Which compositor the rail talks to, Mango or Umbriel, and the code that
does it (`quickshell/Compositor.qml`, `compositor.mjs`). Fixed when the rail
starts, from the compositor unit that is running (`rail-compositor`). The
rest of the rail sees one shape for Mango's tags and Umbriel's workspaces.
_Avoid_: reading `XDG_CURRENT_DESKTOP` for this (it outlives a session in
the user manager)

**Island**:
A rounded surface in the `island` colour on the frame: each rail capsule
and each popup card. Rows inside an island use the `raised` colour.
_Avoid_: card (for the rail capsules), bubble

**Picker**:
The clock-island popup that `wm-pick` opens for a script's choice
(dmenu-style: lines in, the picked one out), in one of four layouts: list
(the default), tiles (the power menu), sources (the screencast chooser) or
clipboard (Super+v) (`specs/015-picker-layouts`).
_Avoid_: menu, dmenu, launcher

**Quick access**:
The clock-island popup on Super+Space (Super+A under Umbriel) that finds a
Proton Pass item and copies one of its fields. The shell draws it; `cosmic-pass serve`, a child
process of the shell, does the searching and copying
(`specs/016-proton-pass-quick-access`).
_Avoid_: password manager, vault popup, cosmic-pass (that is the backend)

**Quick controls**:
The popup the rail's phone, Wi-Fi, sound and battery icons open (they share
one capsule): volume, brightness, mic, Wi-Fi, Bluetooth, power profile, the
phone card, battery and the power menu. Drawn by
Quickshell, which in this repo draws the rail, its popups and notification
popups, not a full desktop shell.
_Avoid_: control centre

**Notification popup**:
A desktop notification shown as an island card under the rail's status
capsule, newest on top. Quickshell owns the notification service in the
Mango session (mako is off). Critical ones are accent-filled and stay until
dismissed; others hide after their timeout, 5 s by default.
_Avoid_: toast, banner

**Usage pill**:
The rail item showing the Claude Code session limit as a ring, with the
percentage in its tooltip; it opens the usage popup with both limits and recent token use.
_Avoid_: token meter, quota bar

**Phone card**:
The KDE Connect row in quick controls: the active phone's name, battery and
notification count, four actions (ring, send file, clipboard, browse), and
an arrow to the phone page.
_Avoid_: device tile, KDE Connect widget

### Sleep / hibernation

See ADR 0001.

**suspend-then-hibernate**:
systemd sleep mode: suspend to RAM first, then automatically hibernate after
`HibernateDelaySec`, or on critical battery.

**hibernate (S4)**:
Write RAM contents to disk swap and power off; restore on next boot.

**suspend (S3)**:
Keep RAM powered, everything else off. Fast resume, but drains battery and
loses state if power is lost.

**swapfile**:
A regular file used as swap space; here it is the hibernation-image target.
Created declaratively via `swapDevices.*.size`.

**zswap**:
Kernel compressed _cache_ in front of a real disk swap device; pages fall
through to the swapfile when the pool is full. Configured via `zswap.*`
kernel parameters.
_Avoid_: conflating with zram

**zram**:
A compressed _block device_ used directly as swap, backed by RAM. Disabled on
machines using suspend-then-hibernate, to avoid overlapping with zswap.
_Avoid_: conflating with zswap

**resume_offset / HibernateLocation**:
The block offset of the hibernation image within the swapfile. With systemd
in initrd, recorded automatically in the `HibernateLocation` EFI variable
instead of a static kernel parameter.

**NoCOW (`chattr +C`)**:
btrfs attribute disabling copy-on-write; required for swapfiles on btrfs.
NixOS sets it automatically when creating a swapfile via `swapDevices.*.size`.

### Package overrides

**Workaround override**:
An override that exists only because a package in nixpkgs is broken, flaky or
lagging upstream. Meant to be deleted once nixpkgs catches up, so it always
carries an expiry condition, a fix reference, or both.
_Avoid_: hack, patch (a patch is one possible body of an override)

**Preference override**:
An override expressing how this config wants a package built (e.g.
`LSP_USE_PLISTS`, extra Lutris libraries). Permanent; no expiry condition.

**Expiry condition**:
The check, evaluated against pinned nixpkgs, that says a workaround override
may be obsolete. Three kinds:
- **fixed-in**: the fix release is known; expires when nixpkgs reaches it and
  the override stops being applied.
- **broken-at**: the version observed broken; expires when nixpkgs ships any
  other version, but the override keeps applying until a human re-checks.
- **while-marked-broken**: expires when nixpkgs drops `meta.broken`.

**Fix reference**:
A nixpkgs PR (preferred) or issue recorded next to a workaround, naming the
change that should make it obsolete. Evaluation cannot tell whether that
change has reached the pinned nixpkgs, so a separate check, run by hand,
reports it. May stand alone or accompany one expiry condition; it is not an
expiry condition itself.
_Avoid_: tracking issue, upstream link

**Expiry warning**:
The evaluation warning an expired workaround override emits. A prompt to
re-check, never a build failure.

### Gaming / benchmarks

**Variant**:
One named tuning, or the unchanged baseline, that `game-bench` switches on
for a single run (a scheduler, a CPU or GPU power setting, an environment
variable for the game). Defined once in `modules.gaming.benchmark.variants`.
See ADR 0009.
_Avoid_: profile, preset (both are names of specific amdgpu and PPD settings)

**Workload**:
The repeatable thing a run measures: a game's built-in benchmark started
unattended (`proton` kind, logged by the game or MangoHud) or Factorio's headless tick
benchmark (`native` kind). A variant that cannot affect a workload's kind is
reported as n/a for it.

**Benchmark session**:
One unattended `game-bench run`: a discarded warm-up, then every chosen
variant run N times round-robin on one kernel, idle or under background
load, ending in a summary table. Sessions are compared with
`game-bench compare`.
_Avoid_: test, run (a run is one launch inside a session)
