# Research: Walkthrough Review Rework

Phase 0 of [plan.md](plan.md). Sources: `walkthrough.el`, `magit-review.el`,
the Claude glue in `config.org`, claude-code-ide's source in the Nix store,
and spec 016's research, which already proved the fork.

## Verify first

Three decisions rest on behaviour that the agent sandbox could not show. Each
is the first task of its slice, and each has a fallback.

| What                                            | Decision | Fallback                |
|-------------------------------------------------|----------|-------------------------|
| `mmdc` renders without `--no-sandbox` (with it, | R8       | `walkthrough-mermaid-   |
| and a private profile directory, it rendered in |          | browser-args`; else the |
| 2.2 s inside the agent sandbox on 2026-12-04)   |          | text source is shown    |
| `--resume <thread-id>` keeps the conversation   | R2       | Glue re-reads the id on |
| id                                              |          | every delivery (R2)     |
| `--session-id <uuid>` is accepted together with | R2       | Read the id from        |
| `--resume … --fork-session`                     |          | `sessions/<pid>.json`   |

Verified 2026-12-04 (T002, Mermaid renderer, mermaid-cli 12.0.0 with Chromium
158, all inside the agent sandbox with `XDG_CONFIG_HOME` and `XDG_CACHE_HOME`
under `$TMPDIR`):

- (a) `--user-data-dir` alone, without `--no-sandbox`: does **not** render
  there. Chromium aborts at launch with "The SUID sandbox helper binary was
  found, but is not configured correctly" and no SVG is written. The agent
  sandbox denies what Chromium's own sandbox needs, so this says nothing about
  the user's Emacs, which runs outside it. The default stays without
  `--no-sandbox`; `walkthrough-mermaid-browser-args` is the fallback, and
  tests that render inside a sandbox must pass `--no-sandbox` themselves.
- (b) `emacs -batch --eval "(princ (image-type-available-p 'svg))"` prints `t`.
- (c) The source on stdin (`-i -`) renders, with `--no-sandbox` and a private
  `--user-data-dir`, in 1.6 s. Without `--no-sandbox` it fails as in (a).

## R1. Showing a thread in the Claude window that is already there

- **Decision**: During the fork, bind
  `claude-code-ide--assign-window-slot` to return the main session's
  `window-slot`. `claude-code-ide--display-buffer-in-side-window` displays by
  side and slot, so the thread's buffer replaces the main one in that window.
  `claude-review-show-main` displays the main instance's buffer the same
  way, which swaps it back. It is bound to `C-c m` in thread buffers and to
  `m` in the `@` menu. The thread's instance name stays `review-N: <label>`,
  and the Claude window's mode line already shows the instance name; the glue
  adds `N/M` to it for threads.
- **Rationale**: Upstream gives each instance its own slot so several can be
  visible. Sharing the slot is the smallest change that gives "one window".
  No `display-buffer-alist` rule is needed.
- **Alternatives considered**:
  - `set-window-buffer` on the main window after the fork: the fork first
    opens its own window, which flickers and has to be deleted. Rejected.
  - A `display-buffer-alist` rule for Claude buffers: upstream calls
    `display-buffer` with its own action, which wins over the alist. Rejected.
- **Consequence**: `my/claude-code-ide--instances-to-show` must skip threads,
  or the panel toggle would try to show two buffers in one slot.

## R2. Identifying a thread so it can be reopened

- **Decision**: A thread is identified by its Claude conversation id, a
  string. The glue keeps an in-memory table from id to live session. Delivering
  to an id with no live session starts an instance with
  `--resume <id>` (no fork) in the main slot. The id is chosen by Emacs: the
  fork passes `--session-id <uuid>` beside `--fork-session`. After every
  delivery the glue reads the thread's current id from
  `~/.claude/sessions/<cli-pid>.json` when the CLI is connected, and returns
  that, so a changed id is picked up.
- **Rationale**: A buffer cannot be stored in the walkthrough file and dies
  with the instance. The conversation is what survives, in Claude Code's own
  transcript store. Choosing the id up front avoids waiting for the fork to
  connect just to learn its id.
- **Alternatives considered**:
  - Keep buffers, never close threads: many processes, and nothing survives
    an Emacs restart. Rejected by the spec (FR-022).
  - Read the id from `sessions/<pid>.json` only: works (it is how 016 finds
    the main id), but the fork must connect first, which makes every `@ d`
    block for seconds. Kept as the fallback.
- **Risk**: Conversation transcripts are pruned by Claude Code after a
  retention period. A resume that fails is the edge case "thread is gone": a
  new thread is forked and the user is told.

## R3. How a thread reports an outcome

- **Decision**: A new MCP tool, `set_review_outcome`, registered in
  `config.org` with `claude-code-ide-make-tool`
  ([contracts/mcp-tools.md](contracts/mcp-tools.md)). It takes an item key, the
  outcome text and an optional design-note id, and calls
  `magit-review-set-outcome`. The item key is given to the thread in the
  prompt of every direct comment, in a closing line that also says when to
  call the tool and when to file a design note.
- **Rationale**: The tool call is the only path from a Claude instance back
  into Emacs that the config already uses. Passing the key in the prompt
  makes the tool independent of which instance calls it, so it also works
  after a resume and needs no lookup from session to item.
- **Alternatives considered**:
  - Derive the item from the calling session: needs a session-to-item table
    that must survive resumes. Rejected.
  - Parse an "Outcome:" line from the terminal: scraping a TUI. Rejected.

## R4. Design notes

- **Decision**: The thread files the note itself with
  `bd create --type=task --title=… --design=…` and passes the returned id as
  `design_note`. Emacs stores and shows the id only. Hand-off prints it as
  "Design note: <id> (read it with `bd show <id>`)".
- **Rationale**: The thread has a shell and the beads rules; Emacs needs no
  beads code. The instruction is part of the prompt's closing line (R3), so
  repositories without beads get a line without it: the glue checks for
  `.beads/` in the repository.
- **Alternatives considered**: Emacs calls `bd` on the thread's behalf with a
  long tool argument. More code for the same result. Rejected.

## R5. Marks and replies

- **Decision**: `walkthrough-reply` no longer sets `state`. `@ c` on a finding
  still stores the reply, which is handed off with the finding when it is
  accepted. `@ d` on a finding no longer stores a reply: the text goes to the
  finding's thread only. `a` on a sent finding is allowed and makes it a
  follow-up (sets `follow_up`), which is how a discussed, already-sent finding
  is handed off again.
- **Rationale**: FR-011 and FR-012. The follow-up path used to be triggered
  by the reply; it now needs an explicit mark, and `a` is the mark that means
  "hand this off".
- **Alternatives considered**: Keep storing `@ d` text as the reply. The
  reply would then be handed off beside an outcome that already contains it.
  Rejected.

## R6. The hand-off buffer

- **Decision**: `magit-review-handoff-mode`, derived from `special-mode`, in
  magit-review.el. `magit-review-send` builds a draft and pops the buffer;
  `C-c C-c` formats the included items with the instructions as intro and
  calls the existing `magit-review--hand-off` with THREAD nil. The
  instructions are the only editable region (the rest is read-only text with
  `SPC`, `m`, `RET`, `k` bound by text property keymap). Keys and layout:
  [contracts/handoff-buffer.md](contracts/handoff-buffer.md).
- **Route**: `magit-review-route`, a defcustom of type
  `(choice (const overview) (const implement) (const spec))`, default
  `overview`, changed by `m` for the session. The instruction text of each
  route is `magit-review-route-instructions`, an alist whose defaults name no
  agent; `config.org` sets the values that name `/implement`, `/to-spec`,
  `/implement-spec` and the `review-plan` skill.
- **Discussed, unmarked findings**: `walkthrough-discussed-findings` returns
  unmarked findings that have a `thread` or an `outcome`. They are listed
  excluded. Including one accepts it on send.
- **Rationale**: A buffer confirmed with `C-c C-c` is the commit-message
  idiom the user already has. Keeping `magit-review--hand-off` as the sender
  keeps the sent-marking and its tests.
- **Alternatives considered**: A transient with one infix per item: does not
  scale past a handful and cannot hold editable text. Rejected.
- **`@ p`, `@ l`**: `@ p` pastes the draft's prompt with all pending items
  and the current route. `@ l` is unchanged.

## R7. Plans

- **Decision**: A fourth walkthrough kind, `plan`
  ([contracts/walkthrough-file.md](contracts/walkthrough-file.md)). It reuses
  the code-kind path (one commit, no diff), with steps that carry `items`
  (the item keys they come from) and `touches` (paths) and no `files`. Step
  marks use the finding keys: `a` approve, `x` drop, `u` unmark, plus `A`
  to approve every unmarked step. `@ s` in a plan buffer opens the hand-off
  buffer with the route fixed to **go**: its items are the approved steps and
  the pending comments on the plan's steps. Sending marks the plan sent.
- **Agent side**: a new skill, `review-plan`, says how to write the draft,
  that it must call `open_walkthrough` and then stop, and that on "go" it
  implements the approved steps, commits nothing unless asked, and runs
  `/walkthrough` from the plan's `head` when done. The overview route's
  instruction names this skill.
- **Step comments**: a plan's label is `plan at <abbreviated commit>`, so
  comments on its steps are matched to it the way a tour's are by
  `code at <commit>`.
- **Coverage check**: every item key of the hand-off must appear in some
  step's `items`. Emacs remembers the keys of the last overview hand-off per
  repository, in memory; without them (after a restart) the check is skipped.
- **Rationale**: Steps, explanations, marks and step comments already exist
  for walkthroughs. A plan is those without a diff.
- **Alternatives considered**: The plan as plain text in the Claude buffer.
  It cannot be approved per step. Rejected by the user's choice of 3C.

## R8. Mermaid

- **Decision**: A fenced `mermaid` block in an explanation is rendered at
  install with `mmdc -i - -o <file>.svg -b transparent -c <config> -p
  <puppeteer config>`, where the config holds `themeVariables` taken from the
  current faces. The puppeteer config gives Chromium a private
  `--user-data-dir`, and the process gets `XDG_CONFIG_HOME` and
  `XDG_CACHE_HOME` in a temp directory: without them Chromium writes to
  `~/.config/chromium`, which is what failed in the first attempt.
  `--no-sandbox` is not passed by default, because the diagram source is
  written by an agent; `walkthrough-mermaid-browser-args` adds it where
  Chromium's sandbox cannot start (the Nix build sandbox). The SVG is
  stored at `walkthroughs/diagrams/<sha256 of source and theme>.svg`. On
  display the block gets a `display` image property; `TAB` on it toggles the
  source. A cache miss at open time (theme changed) renders asynchronously
  and shows the source until done. In a terminal frame, or when
  `walkthrough-mermaid-command` is not found, the source is shown.
- **Validation**: install fails with
  `steps[N].explanation: mermaid diagram does not render: <first error line>`
  when `mmdc` exits non-zero. When `mmdc` cannot run at all, install does not
  fail. The 90-column limit applies to text diagrams only.
- **Seam**: `walkthrough-render-diagram-function` (source, file → nil or
  error string). The batch suite binds a stub; the real renderer has its own
  derivation (R13).
- **Rationale**: Rendering once at install matches FR-036 and keeps the
  one-to-two-second browser start out of every open.
- **Alternatives considered**:
  - `ob-mermaid`: Org Babel, not usable in a Magit buffer. Rejected.
  - Rendering in the agent before `open_walkthrough`: the agent's sandbox
    cannot start Chromium (seen in this session). Rejected.
- **ADR 0011**: its consequence "Diagrams are fenced text blocks … at most 90
  columns wide" no longer holds for `mermaid` blocks. Constitution IV requires
  superseding it in the same change: a new ADR records that diagrams are text
  or Mermaid, why (text boxes fail on branching graphs; an image does not
  wrap), and what it costs (a browser start per new diagram, a cache, no image
  in a terminal). ADR 0011 gets a line pointing at it. The 90-column rule
  stays for text diagrams.
- **Constitution I**: `mmdc` is called by name through
  `walkthrough-mermaid-command`, like `git`. It is installed by
  `workstation/home.nix`.

## R9. Design step

- **Decision**: A step may carry `"kind": "design"`. It must be first, own no
  files and hold at least one diagram. A branch walkthrough with four or more
  other steps must have one. The buffer heads it "Design" in place of
  "Step 1/N" and numbers the rest from 1. The skill tells the agent what goes
  in it: one flow diagram and a "Decisions" list, each item with what was
  rejected, and no reading guide.
- **Rationale**: A typed step lets validation enforce FR-031 and FR-032 the
  way a tour's first diagram is enforced today.
- **Alternatives considered**: A top-level `design` field. It would need its
  own rendering, commenting and navigation. Rejected.

## R10. Reading

- **Width**: walkthrough.el has `walkthrough-body-width` (default 120) and
  turns on `olivetti-mode` with that width when olivetti can be loaded
  (`(require 'olivetti nil t)`). It is in the package, not in a `config.org`
  hook, so the display tests cover it. Without olivetti nothing happens.
- **Wrapped code**: `visual-line-mode` is already on, so lines already break
  at spaces. After a step's diff or excerpt is inserted, each hunk body line
  gets a `wrap-prefix`: the sign column holds a dim `↪`, followed by spaces
  to the line's own indentation plus 4. The prefix string carries the line's
  diff face, so the background continues.
- **Risk**: Magit repaints hunk faces when a section is highlighted. The
  prefix is a property string and is not repainted, so on the highlighted
  hunk its background can differ slightly. If it shows, the prefix is rebuilt
  in an `:after` advice on `magit-diff-paint-hunk`, buffer-locally guarded.
- **Scrolling**: `walkthrough--goto-top` keeps its behaviour for `N`/`P`.
  `n`/`p` use a new `walkthrough--goto`: `goto-char`, and when the position
  is not visible, `recenter` to line 3.
- **Alternatives considered**: `visual-wrap-prefix-mode` (Emacs 30): it
  computes the prefix from the line's leading whitespace, which for a diff
  line is the sign column. Rejected.

## R11. The `@` menu

- **Decision**: Remove `-t` and `-n`. Add `-m` "d asks the main instance"
  (`--main`), off by default and read only by `magit-review-comment-send`:
  a thread is the default for `@ d` (spec Clarifications). Saved `--thread`
  and `--new-thread` values are ignored.
  Add `m` "Main instance" (R1). `s` keeps its key and opens the buffer;
  `C-u s` sends at once.
- **Per item**: unless `--main` is on, `@ d` goes to the item's thread id, or
  `new`.
  The partition code of 016 reduces to this one case.

## R12. Idle threads

- **Decision**: Not built. FR-023 is optional, and with R2 the user can close
  a thread at any time without losing it.

## R13. What is tested automatically

- **Decision**: Four layers, so that the manual list holds only what needs a
  real Claude or a human eye.

  | Layer                 | Runs                            | Covers                    |
  |-----------------------|---------------------------------|---------------------------|
  | Batch ERT             | `test-walkthrough`,             | Data, validation, prompt  |
  |                       | `test-magit-review`             | text, hand-off buffer     |
  | Display ERT           | `test-walkthrough`, second run  | Scrolling, width, wrapped |
  |                       | in `emacs -nw` under `script`,  | lines, terminal fallback  |
  |                       | 160 by 50                       | of diagrams               |
  | Glue ERT              | `test-claude-review`: real      | Fork flags, shared slot,  |
  |                       | claude-code-ide, `eat` backend, | ids, resume, show-main    |
  |                       | fake CLI script                 |                           |
  | Real render           | `test-walkthrough-mermaid`      | `mmdc` output, errors,    |
  |                       |                                 | cache                     |

- **Rationale**:
  - Batch Emacs has no redisplay, so `pos-visible-in-window-p`, window
    margins and screen lines mean nothing there. A terminal frame on a
    pseudo-terminal has all three and needs no display server. It is also a
    real non-graphical frame, which is the diagram fallback case.
  - The glue was the only code with no suite. It leans on claude-code-ide
    internals that change with the flake input, so testing it against the
    real package, with a CLI that only records its arguments, catches upstream
    renames at build time instead of at the next review.
  - The fake CLI cannot speak MCP. The tests stub the two accessors that
    depend on the connection (`claude-code-ide-mcp-session-cli-pid`,
    `claude-code-ide-mcp-session-client`) and nothing else.
- **Alternatives considered**:
  - `xvfb-run` with a graphical Emacs: would also show real images, but pulls
    an X server into the closure for one assertion. Rejected; the image is
    asserted as a `display` property and as a loadable SVG file.
  - Stubbing `claude-code-ide--start-session`: tests the glue against my idea
    of upstream, not upstream. Kept only as the fallback.
- **Unverified, each with a fallback written into its task**: a terminal
  frame inside the Nix build sandbox; `eat` starting a process there under
  `emacs -batch`; Chromium starting there with `--no-sandbox`.
- **Still manual**: whether a real Claude calls `set_review_outcome`, files a
  design note, writes a plan and stops, implements only approved steps and
  writes a useful Design step; the look of the wrapped-line mark and of a
  rendered diagram; the CLI check of "Verify first", which needs the user's
  credentials.
