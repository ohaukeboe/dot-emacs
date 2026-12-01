# Tasks: One Language Server per Project

**Input**: design documents in `specs/023-single-lsp-per-project/`

**Prerequisites**: [plan.md](plan.md), [spec.md](spec.md),
[research.md](research.md), [data-model.md](data-model.md),
[contracts/server-lifecycle.md](contracts/server-lifecycle.md),
[contracts/mcp-tool-replies.md](contracts/mcp-tool-replies.md),
[quickstart.md](quickstart.md)

**Tests**: FR-013 asks for regression tests. They are ERT tests in the two
existing suites. Write each story's tests first and see them fail with
`nix build .#test-lsp-mcp -L` (or `.#test-format-on-edit`) before the
implementation task. Every existing test must keep passing after every task.

**Read first**: `workstation/emacs/packages/lsp-mcp/lsp-mcp.el` lines 56 to 143
(own-buffer marker, `lsp-mcp-start-lsp`,
`lsp-mcp--start-server`, `lsp-mcp--ensure-lsp-buffer`) and 668 to 712
(restart); the "Tool replies through the MCP interface" section of
`workstation/emacs/packages/lsp-mcp/lsp-mcp-test.el`
for the helpers `lsp-mcp-test--with-tools`, `--with-lang-file`,
`--call-tool-error`, `--run-timers` and `--make-workspace`;
`workstation/agents/format-on-edit.el` sections
"Language-server adapters" and `claude-format-on-edit--server`.

**Rules for every task**:

- Nothing may prompt, block on a server, or wait inside a tool or timer.
- lsp-mcp must load without eglot: reach eglot only through `fboundp`,
  `declare-function` and `defvar`. `tests/lsp-mcp.nix` fails the build
  otherwise.
- lsp-mode is built with plists; the suites set `LSP_USE_PLISTS=true`.
- Tests need no git binary and no language server. A checkout is fabricated
  by creating a `.git` directory (main checkout) or a `.git` file
  (worktree) in a temp directory.
- Public names are those of contracts/server-lifecycle.md. Everything else
  is `lsp-mcp--`.

**Words**: checkout, checkout top, project root, agent-started server,
agent-opened buffer, failed-start record, pending eglot start, as defined in
[data-model.md](data-model.md).

**Implementation notes** (2026-12-01, where the code differs from a task's
wording; the contracts and data model carry the final design):

- T001: the baseline run on the unchanged tree was skipped. The lsp-mode
  internals were checked in the source, and the suites' older tests pass
  unchanged in behaviour.
- T004: a submodule's `.git` file is not a checkout top; only a `.git`
  directory or a worktree's `.git` file is.
- T007: failed starts are keyed by (root, client, major mode), so one
  language without a server does not block the others.
- T008, T018, T021: the eglot hook, the idle timer and the session-folder
  filter are not tied to `lsp-mcp-enable` and `lsp-mcp-disable`, which run
  once per agent session. The hook and the filter are installed when the
  package loads; the timer runs while a server is recorded.
- T018: a buffer the format-after-edit hook opened is not killed by the
  idle check, and a modified buffer counts as the user's.
- T023: `lsp-mcp--restart-eglot` still returns a list of names.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: can run in parallel (different files, no unfinished dependency)
- **[Story]**: the user story the task belongs to (US1 to US5)

---

## Phase 1: Setup

- [X] T001 Run `nix build .#test-lsp-mcp -L` and
  `nix build .#test-format-on-edit -L` on the unchanged tree and confirm both
  pass, so later failures are this feature's. Confirm in the lsp-mode source
  the suite uses (`tests/lib/emacs-with-lsp-mode.nix`) that
  `lsp--suggest-project-root`, `lsp-find-session-folder`,
  `lsp-session-folders`, `lsp-session-folder->servers`,
  `lsp-workspace-folders-remove` and `lsp--workspace-status` exist. If one
  is missing, correct research R2 or R4 before continuing.

---

## Phase 2: Foundational (blocks every story)

**Purpose**: the project root function and the test fixture every story uses.

- [X] T002 In `workstation/emacs/packages/lsp-mcp/lsp-mcp-test.el`, add a fixture
  section "Checkouts":
  `lsp-mcp-test--with-tree (var spec &rest body)` creates a temp directory
  bound to VAR (truename, no trailing slash), creates every path in SPEC
  (a list of relative names; a name ending in `/` is a directory, any other
  an empty file, parents created), runs BODY and deletes the tree. Add
  `lsp-mcp-test--with-session (folders &rest body)`, which binds
  `lsp-session` (via `cl-letf` on the function `lsp-session`) to a fresh
  `make-lsp-session` whose `folders` is FOLDERS and stubs
  `lsp--persist-session` to `ignore`, so no test touches a session file.
- [X] T003 In `workstation/emacs/packages/lsp-mcp/lsp-mcp-test.el`, add failing tests
  for `lsp-mcp-project-root` covering
  the vectors of contracts/server-lifecycle.md that need no session
  (`C` is the tree root with `.git/`):
  - `C/a/b.nix`: `C`
  - worktree: `C/.claude/worktrees/w/.git` is a file, file
    `C/.claude/worktrees/w/a.nix`: `C/.claude/worktrees/w`
  - `C/sub/.project` exists, file `C/sub/a.py`, with
    `project-vc-extra-root-markers` bound to `(".project")`: `C/sub`
  - `C/pkg/package.json` exists, file `C/pkg/a.ts`: `C`
  - a file in a tree with no `.git`: `nil`
  - a marker directory above the checkout top is ignored: tree
    `.project`, `C/.git/`, file `C/a.nix`: `C`
  Compare with `file-equal-p` or after `directory-file-name`.
- [X] T004 In `workstation/emacs/packages/lsp-mcp/lsp-mcp.el`, add a section ";;;
  Projects" after
  ";;; LSP-enabled modes" with:
  - `lsp-mcp--checkout-top (file)`: `locate-dominating-file` for `.git`
    from FILE's directory; returns the directory name without trailing
    slash (`directory-file-name` of `expand-file-name`), or nil.
  - `lsp-mcp--inside-p (dir top)`: non-nil when DIR equals TOP or lies
    under it (`file-in-directory-p`).
  - `lsp-mcp-project-root (file)`: nil without a checkout top; else the
    nearest ancestor of FILE inside the top that holds a name from
    `project-vc-extra-root-markers` (`(bound-and-true-p ...)`); else the
    top. Leave a marked place for the session-folder step that T012 adds
    between "checkout top" and "marker".
  Docstrings state the order of research R2. No subprocess, no prompt.
  T003 passes.

**Checkpoint**: `nix build .#test-lsp-mcp -L` passes.

---

## Phase 3: User Story 1 - Agent work reuses the server a project already has (Priority:
P1) 🎯 MVP

**Goal**: every agent-side start goes through one function that fixes the
root, so lsp-mode and eglot reuse a ready or starting server.

**Independent Test**: quickstart "US1": ten files and two edits in one
project leave one server.

### Tests for User Story 1

- [X] T005 [US1] In `workstation/emacs/packages/lsp-mcp/lsp-mcp-test.el`, add failing
  tests:
  - **one start for ten files**: in a fabricated checkout with ten
    `.lspmcptest` files, with `lsp-mcp-test-lang-mode-hook` set to
    `(lsp-deferred)`, register a fake lsp-mode client for
    `lsp-mcp-test-lang-mode` whose `:new-connection` is
    `(lsp-stdio-connection '("cat"))` (it never answers `initialize`, so the
    workspace stays `starting`). Open each file with `find-file-noselect`,
    call `lsp-mcp-start-server` in it, and assert
    `(hash-table-count (lsp-session-folder->servers (lsp-session)))` is 1
    and its one value holds exactly one workspace. Kill the process and
    buffers in `unwind-protect`. If `cat` is not on the build's PATH, use
    `(list (expand-file-name invocation-name invocation-directory) "-Q"
    "--batch" "--eval" "(sleep-for 60)")` instead; do not add a Nix input.
  - **root handed to lsp-mode**: with `lsp` stubbed to record
    `(lsp--suggest-project-root)` and `lsp-auto-guess-root`, the recorded
    root is `(lsp-mcp-project-root buffer-file-name)` and the flag is `t`.
    This test also pins the internal: it fails if
    `lsp--suggest-project-root` is not `fboundp`.
  - **no project, no start**: for a file outside any checkout,
    `lsp-mcp-start-server` returns nil and `lsp` is not called; through the
    tools, `lsp-hover` replies exactly
    `No language server for <file>: it is not inside a repository.`
  - **failed start is per project**: `lsp` stubbed to signal; after a tool
    call and `lsp-mcp-test--run-timers` on file A, a call on file B of the
    same checkout replies with the "lsp-mode is not active in <file>: ..."
    text of contracts/mcp-tool-replies.md and `lsp` was called once.
  - **eglot pending**: with `eglot--guess-contact` stubbed to return a fixed
    list, `eglot--connect` stubbed to count calls, and
    `eglot-current-server` stubbed to nil, two `(lsp-mcp-start-server
    'eglot)` calls in two buffers of the same checkout and mode give one
    connect. After running `eglot-connect-hook` a third call connects again
    only if `eglot-current-server` is still nil. The stubs are defined with
    `cl-letf`; the test must not `require` eglot.
  - **eglot attaches to a running server**: `eglot-current-server` stubbed
    non-nil and `eglot--maybe-activate-editing-mode` stubbed to count: one
    call, no connect.
  Keep the existing tests `lsp-mcp-test-server-start-never-prompts` and
  `...-retry-on-starting-server-starts-once` passing.
- [X] T006 [P] [US1] In `workstation/agents/format-on-edit-test.el`, add a failing test
  that
  `claude-format-on-edit--start-server` calls `lsp-mcp-start-server` with
  the client symbol for both `lsp-mode` and `eglot`, and calls neither
  `eglot--connect` nor `lsp-mcp-start-lsp` (stub all three with counters;
  call the real `claude-format-on-edit--start-server`, not the suite's
  stub).

### Implementation for User Story 1

- [X] T007 [US1] In `workstation/emacs/packages/lsp-mcp/lsp-mcp.el`, add a section ";;;
  Starting servers" and move
  the start code into it:
  - `lsp-mcp--failed-starts`: `equal` hash table, key
    `(ROOT . CLIENT)`, value the reason string. Helpers
    `lsp-mcp--start-failure (root client)` and
    `lsp-mcp--clear-start-failures (root)` (removes every client's entry
    for ROOT).
  - `lsp-mcp-start-server (&optional client)` per the contract. CLIENT
    defaults to `(lsp-mcp-enabled-mode-p)`. Return nil when the buffer has
    no file, `lsp-mcp-project-root` is nil, CLIENT is nil, or a failure is
    recorded for `(root . client)`.
  - lsp-mode branch: the body of today's `lsp-mcp-start-lsp` (bindings
    `lsp-auto-guess-root t`, `lsp-restart 'ignore`,
    `lsp-enable-file-watchers nil`, `y-or-n-p` and `yes-or-no-p` answering
    no) plus `cl-letf` of `lsp--suggest-project-root` to a lambda returning
    the root. Returns `(bound-and-true-p lsp-mode)`.
  - On a signalled error, or on lsp-mode not coming on, record the failure
    for `(root . client)` with the text today's `lsp-mcp--start-server`
    uses, `message` it, and return nil. Errors do not propagate.
  - Delete `lsp-mcp-start-lsp` and the buffer-local
    `lsp-mcp--start-failed`.
- [X] T008 [US1] In `workstation/emacs/packages/lsp-mcp/lsp-mcp.el`, add the eglot
  branch of `lsp-mcp-start-server`:
  - If `(and (fboundp 'eglot-current-server) (eglot-current-server))`: call
    `eglot--maybe-activate-editing-mode`, return t.
  - `lsp-mcp--pending-eglot`: `equal` hash table keyed
    `(ROOT . MAJOR-MODE)`. A hit returns t without connecting.
  - A miss: require `eglot--guess-contact` and `eglot--connect` to be
    `fboundp` (else return nil), put the key, connect with
    `eglot-sync-connect` bound to nil inside `condition-case`, and on error
    remove the key and record a failed start.
  - Clear the key from a function added to `eglot-connect-hook` (added in
    `lsp-mcp-enable`, removed in `lsp-mcp-disable`; it clears every key
    whose ROOT matches the connected server's project root) and from a
    `run-at-time` timer after `(or (bound-and-true-p eglot-connect-timeout)
    30)` seconds.
  - `defvar` `eglot-sync-connect`, `eglot-connect-hook` and
    `eglot-connect-timeout`; `declare-function` the eglot functions.
- [X] T009 [US1] In `workstation/emacs/packages/lsp-mcp/lsp-mcp.el`, rewrite
  `lsp-mcp--start-server (buf)` to call
  `lsp-mcp-start-server` in BUF when lsp-mode is not on, and rewrite the
  `cond` in `lsp-mcp--ensure-lsp-buffer`:
  - first, after the existing ready check: a file whose
    `lsp-mcp-project-root` is nil throws
    `No language server for <file>: it is not inside a repository.`
  - the failed-start branch reads `lsp-mcp--start-failure` for
    `(root . lsp-mode)` instead of the buffer-local, with the same reply
    text as today.
  - the rest unchanged. Update the docstring. T005 passes except the
    restart-related expectations of later stories.
- [X] T010 [US1] In `workstation/emacs/packages/lsp-mcp/lsp-mcp.el`, in
  `lsp-mcp--restart-workspace`, replace the
  read and reset of the buffer-local `lsp-mcp--start-failed` by
  `lsp-mcp--start-failure` and `lsp-mcp--clear-start-failures` for
  `(lsp-mcp-project-root abs)`, keeping the three reply texts. Adjust
  `lsp-mcp-test-failed-start-is-reported` in
  `workstation/emacs/packages/lsp-mcp/lsp-mcp-test.el` only where it reads
  the removed variable.
- [X] T011 [US1] In `workstation/agents/format-on-edit.el`, replace the body of
  `claude-format-on-edit--start-server` by
  `(ignore-errors (lsp-mcp-start-server client))`, change the
  `declare-function` from `lsp-mcp-start-lsp` to `lsp-mcp-start-server`,
  and update the docstring. T006 passes; `nix build .#test-format-on-edit
  -L` passes.

**Checkpoint**: both suites pass. Agent starts no longer duplicate within a
project whose root the agent alone chose.

---

## Phase 4: User Story 2 - The user and the agents share one server (Priority: P1)

**Goal**: an agent start lands on the root the user already uses.

**Independent Test**: quickstart "US2": with `folindra/backend` open, an
agent request on another backend file starts nothing.

### Tests for User Story 2

- [X] T012 [US2] In `workstation/emacs/packages/lsp-mcp/lsp-mcp-test.el`, add failing
  tests using
  `lsp-mcp-test--with-session`:
  - session `{C, C/backend}`, file `C/backend/x.kt`: `C/backend`
  - session `{C/backend}`, file `C/frontend/y.ts`: `C`
  - the longest containing folder wins: session `{C, C/a, C/a/b}`, file
    `C/a/b/z`: `C/a/b`
  - a session folder beats a `.project` marker: `C/sub/.project` and
    session `{C}`, file `C/sub/a.py`: `C`
  - **attach, not start**: session `{C/backend}` with an initialized fake
    workspace for the test client registered under `C/backend` in
    `folder->servers`; `lsp-mcp-start-server` in a buffer for another file
    under `C/backend` leaves one workspace in the session and starts no
    process (`lsp--start-connection` stubbed to signal).

### Implementation for User Story 2

- [X] T013 [US2] In `workstation/emacs/packages/lsp-mcp/lsp-mcp.el`, add
  `lsp-mcp--session-root (file top)`: the
  longest element of `(lsp-session-folders (lsp-session))` that contains
  FILE and for which `(lsp-mcp--inside-p folder top)` holds; nil when
  `lsp-session` is not `fboundp`. Call it in `lsp-mcp-project-root` at
  the place T004 marked, before the marker step. T012 passes.

**Checkpoint**: both suites pass. Stories 1 and 2 together are the minimum
useful change (spec).

---

## Phase 5: User Story 5 - Servers from finished agent work go away (Priority: P1)

**Goal**: agent-started servers stop when idle or when their checkout is
gone; the user's never do.

**Independent Test**: quickstart "US5".

### Tests for User Story 5

- [X] T014 [US5] In `workstation/emacs/packages/lsp-mcp/lsp-mcp-test.el`, add failing
  tests. Drive the reaper by calling
  `lsp-mcp--reap` directly; stub `lsp-workspace-shutdown` (and
  `eglot-shutdown`) to record the server, stub
  `lsp-workspace-folders-remove` to record the root:
  - **record on start**: after `lsp-mcp-start-server` creates a workspace
    (fake client of T005), `lsp-mcp--agent-servers` has an entry for it; a
    workspace that existed before the call has none.
  - **idle stop**: entry with `last-used` older than
    `lsp-mcp-idle-shutdown-seconds`, attached buffers all agent-opened and
    not displayed: the server is shut down, those buffers are killed, an
    agent-added root is removed from the session.
  - **not yet idle**: `last-used` recent: nothing happens.
  - **user buffer attached**: one attached buffer without
    `lsp-mcp--own-buffer`: nothing happens, however old `last-used` is.
  - **displayed agent buffer**: `get-buffer-window-list` stubbed non-nil
    for the buffer: nothing happens.
  - **no record**: a workspace without an entry is never shut down.
  - **checkout gone**: the root directory deleted: shut down at once, even
    with recent `last-used`.
  - **root added by the user stays**: entry with `agent-root` nil: server
    stopped when idle, `lsp-workspace-folders-remove` not called.
  - **multi-root**: fake workspace whose client has `:multi-root t`
    serving two roots, one idle and agent-added: the folder is removed, the
    server is not shut down.
  - **disabled**: `lsp-mcp-idle-shutdown-seconds` nil: idle servers stay;
    a deleted checkout is still retired.
  - **touch**: `lsp-mcp-touch` in a buffer attached to a recorded server
    sets `last-used` to now; in a buffer whose server has no record it
    creates none.
  - **every tool touches**: with a ready server attached
    (`lsp-mcp-test--attach-ready-server`) and a record aged one hour, a
    successful `lsp-hover` call (request stubbed as in
    `lsp-mcp-test-ready-server-answers`) refreshes `last-used`.
  - **timer lifecycle**: `lsp-mcp-enable` sets `lsp-mcp--reap-timer`,
    `lsp-mcp-disable` cancels it and sets it to nil; a signalling
    `lsp-mcp--reap` body does not escape `lsp-mcp--reap-safely`.
  - **never prompts**: `y-or-n-p` and `yes-or-no-p` stubbed to signal
    during an idle stop.
- [X] T015 [P] [US5] In `workstation/agents/format-on-edit-test.el`, add a failing test
  that a job which
  formats calls `lsp-mcp-touch` once in the job's buffer (stub with a
  counter, real `claude-format-on-edit--format`).

### Implementation for User Story 5

- [X] T016 [US5] In `workstation/emacs/packages/lsp-mcp/lsp-mcp.el`, add the two
  settings of data-model.md, quoted:
  `lsp-mcp-idle-shutdown-seconds`: "`nil` or a positive integer, default
  `900`. `nil` disables idle shutdown." with `:type '(choice (const :tag
  "Never" nil) natnum)`; `lsp-mcp-idle-check-interval`: "positive integer
  seconds, default `60`" with `:type 'natnum`. Add a `defgroup lsp-mcp`
  if none exists.
- [X] T017 [US5] In `workstation/emacs/packages/lsp-mcp/lsp-mcp.el`, add a section ";;;
  Agent-started servers":
  - `lsp-mcp--agent-servers`: hash table `:test 'eq :weakness 'key`,
    key the lsp-mode workspace or eglot server object, value a plist
    `(:last-used FLOAT :agent-root BOOL :root DIR :client SYMBOL)`.
  - In the lsp-mode branch of `lsp-mcp-start-server`: note the workspaces
    under the root in `folder->servers` and whether the root is in
    `lsp-session-folders` before calling `lsp`; afterwards add a record
    for each workspace that is new, with `:agent-root` t when the root was
    not a session folder before.
  - In the eglot branch: record the server in the `eglot-connect-hook`
    function of T008 when its key was pending (`:agent-root` nil).
  - `lsp-mcp--buffer-servers ()`: the current buffer's lsp-mode workspaces
    (`lsp-workspaces` when `lsp-mode` is on) plus its eglot server.
  - `lsp-mcp-touch ()`: set `:last-used` to `(float-time)` for each of
    `lsp-mcp--buffer-servers` that has a record.
  - Call `lsp-mcp-touch` in `lsp-mcp--ensure-lsp-buffer` in the branch
    that returns the ready buffer, inside `with-current-buffer buf`, and in
    `lsp-mcp--workspace-symbols` in the buffer
    `lsp-mcp--any-lsp-buffer` returns.
- [X] T018 [US5] In `workstation/emacs/packages/lsp-mcp/lsp-mcp.el`, add the reaper:
  - `lsp-mcp--agent-buffer-p (buf)`: BUF has `lsp-mcp--own-buffer`, or is
    in `claude-format-on-edit--owned` (`bound-and-true-p`), and is not
    displayed (`get-buffer-window-list buf nil t` is nil).
  - `lsp-mcp--server-buffers (server)`: `lsp--workspace-buffers` for a
    workspace; for eglot `eglot--managed-buffers` when `fboundp`.
  - `lsp-mcp--retire (server record)`: kill the agent buffers of SERVER
    (`set-buffer-modified-p nil`, `kill-buffer-query-functions` nil,
    `lsp-keep-workspace-alive` t so killing does not itself shut down).
    For a workspace whose client is multi-root and that serves more than
    one folder: only `lsp-workspace-folders-remove` the record's root when
    `:agent-root`. Otherwise `lsp-workspace-shutdown` (eglot:
    `eglot-shutdown`), then `lsp-workspace-folders-remove` the root when
    `:agent-root` and no workspace is left under it. Remove the record.
    All under the y-or-n bindings of T007.
  - `lsp-mcp--reap ()`: for each record: retire when
    `(not (file-directory-p root))`; else when
    `lsp-mcp-idle-shutdown-seconds` is non-nil, `:last-used` is older than
    it, and every buffer of `lsp-mcp--server-buffers` satisfies
    `lsp-mcp--agent-buffer-p`.
  - `lsp-mcp--reap-safely ()`: `lsp-mcp--reap` inside `condition-case`
    that `message`s the error.
  - `lsp-mcp--reap-timer`: started in `lsp-mcp-enable` with
    `run-at-time` repeating every `lsp-mcp-idle-check-interval` (cancel an
    existing one first), cancelled and set to nil in `lsp-mcp-disable`.
  T014 passes.
- [X] T019 [US5] In `workstation/agents/format-on-edit.el`, call `(when (fboundp
  'lsp-mcp-touch)
  (lsp-mcp-touch))` at the start of `claude-format-on-edit--format` and
  `declare-function` it. Leave `claude-format-on-edit--cleanup` as it is:
  the buffer is killed, the server stays warm, and the reaper stops it
  later. Update its docstring's last sentence to say so. T015 passes.

**Checkpoint**: both suites pass. All three P1 stories done.

---

## Phase 6: User Story 3 - Each worktree keeps its own server (Priority: P2)

**Goal**: a worktree file never attaches to a project of the checkout that
contains the worktree's directory, for agents and for the user.

**Independent Test**: quickstart "US3".

### Tests for User Story 3

- [X] T020 [US3] In `workstation/emacs/packages/lsp-mcp/lsp-mcp-test.el`, add failing
  tests on a tree with `C/.git/`
  and worktree `C/.claude/worktrees/w/.git` (a file):
  - session `{C}`, file `C/.claude/worktrees/w/a.nix`:
    `lsp-mcp-project-root` is `C/.claude/worktrees/w`.
  - two servers: with the fake client of T005, `lsp-mcp-start-server` for
    `C/a.lspmcptest` and for `C/.claude/worktrees/w/a.lspmcptest` leaves
    two keys in `folder->servers`, one workspace each; a second file in
    the worktree adds none.
  - **filter on**: after `lsp-mcp-enable`, with session `{C}`,
    `(lsp-find-session-folder (lsp-session) "C/.claude/worktrees/w/a.nix")`
    is nil and `(lsp-find-session-folder (lsp-session) "C/a.nix")` is `C`.
  - **filter keeps a root inside the checkout**: session
    `{C, C/.claude/worktrees/w}`: the worktree file gives the worktree.
  - **file in no checkout**: the filter returns lsp-mode's answer
    unchanged.
  - **filter off**: after `lsp-mcp-disable` the worktree file gives `C`
    again, and `(advice-member-p #'lsp-mcp--filter-session-folder
    'lsp-find-session-folder)` is nil.

### Implementation for User Story 3

- [X] T021 [US3] In `workstation/emacs/packages/lsp-mcp/lsp-mcp.el`, add
  `lsp-mcp--filter-session-folder (orig session file-name)`: call ORIG; if
  the result is non-nil and FILE-NAME has a checkout top and the result is
  not `lsp-mcp--inside-p` that top, return nil; else the result. Install it
  as `:around` advice on `lsp-find-session-folder` in `lsp-mcp-enable` and
  remove it in `lsp-mcp-disable`. In `lsp-mcp--session-root` (T013) call
  the unadvised logic directly (it already bounds by the top), so the two
  do not depend on each other. T020 passes.

**Checkpoint**: both suites pass.

---

## Phase 7: User Story 4 - A server can still be restarted (Priority: P2)

**Goal**: restart is scoped to the file's project and never doubles a
server.

**Independent Test**: quickstart "US4".

### Tests for User Story 4

- [X] T022 [US4] In `workstation/emacs/packages/lsp-mcp/lsp-mcp-test.el`, add failing
  tests through the
  `lsp-restart-workspace` tool, with `lsp-workspace-restart` stubbed to
  record its argument:
  - **scoped to the worktree**: session `{C, C/.claude/worktrees/w}` with
    one initialized fake workspace under each; a restart for a worktree
    file restarts only the worktree's workspace and replies
    `Restarted: <id>`.
  - **user's sub-root**: session `{C, C/backend}` with a workspace under
    each; a restart for `C/backend/x` restarts only the one under
    `C/backend`.
  - **still starting**: the workspace has status `starting`: nothing is
    restarted and the reply is
    `<id> still starting; retry in a few seconds.`
  - **mixed**: one `initialized` and one `starting` workspace under the
    root: the first is restarted, and the reply names both outcomes, the
    restarted line first.
  - **touch**: a recorded server's `:last-used` is refreshed by a restart.
  - **failed start cleared**: unchanged reply
    `no server running; the next request starts one`, and the next tool
    call on a second file of the project schedules a start.
  - **dead server replaced**: with the fake client of T005, after the
    workspace is removed from `folder->servers` (as lsp-mode does on
    process exit) a new `lsp-mcp-start-server` call creates exactly one
    workspace.
  Keep `lsp-mcp-test-restart-lsp-mode-workspace`,
  `...-restart-eglot-server` and `...-restart-without-server` passing.

### Implementation for User Story 4

- [X] T023 [US4] In `workstation/emacs/packages/lsp-mcp/lsp-mcp.el`:
  - `lsp-mcp--restart-lsp-mode (file)`: take the folder from
    `(lsp-mcp-project-root file)` instead of `lsp-find-session-folder`;
    return `(RESTARTED . STARTING)`, two lists of server names; a
    workspace with `(eq (lsp--workspace-status ws) 'starting)` goes to
    STARTING and is not restarted. Refresh `:last-used` of each restarted
    workspace that has a record.
  - `lsp-mcp--restart-eglot (file)`: find the project as today; no change
    in behaviour, same return shape with an empty STARTING.
  - `lsp-mcp--restart-workspace (file)`: build the reply per
    contracts/mcp-tool-replies.md: `Restarted: a, b` and/or
    `c still starting; retry in a few seconds.`, joined by a newline; the
    two "no server running" replies as today.
  Update the three docstrings. T022 passes.

**Checkpoint**: both suites pass. All stories done.

---

## Phase 8: Polish & Cross-Cutting

- [X] T024 [P] In `GLOSSARY.md`, after **LSP-enabled mode**, add three
  entries in the file's format (bold term, definition, `_Avoid_` line):
  **Checkout** (a main checkout, worktree or submodule: the nearest
  directory holding `.git`; bounds a file's project; avoid: repo root,
  workspace), **Agent-started server** (a language server whose start an
  agent request or the format-after-edit step caused; the only kind subject
  to idle shutdown; avoid: agent server, headless server), **Idle
  shutdown** (stopping an agent-started server unused for
  `lsp-mcp-idle-shutdown-seconds` with no user-opened file attached, or
  whose checkout is gone; avoid: reaping, garbage collection). Rows at most
  90 characters.
- [X] T025 [P] In `tests/lsp-mcp.nix`, extend the header comment's
  sentence on what the suite guards with: project root resolution, one
  start per project, restart scoping and idle shutdown. Change nothing
  else unless T005 needed an input.
- [X] T026 In `workstation/emacs/packages/lsp-mcp/lsp-mcp.el`, update the file's `;;;
  Commentary:` to describe the
  project root order, the single start function and idle shutdown in a few
  lines, and remove any comment that still names `lsp-mcp-start-lsp` or
  `lsp-mcp--start-failed` (`rg -n "start-lsp|start-failed"
  workstation/` returns nothing).
- [X] T027 Run `nix fmt` and revert unrelated churn; then
  `nix flake check`, `nix build .#test-lsp-mcp -L`,
  `nix build .#test-format-on-edit -L` and
  `nix build '.#homeConfigurations."oskar@x86_64-linux".activationPackage'`.
  All must pass.
- [ ] T028 After deploy and one editor restart, run the "After deploy"
  section of [quickstart.md](quickstart.md) on one machine from a normal
  terminal (the agent sandbox hides the process list, so an agent cannot do
  this) and record the before and after server counts in the tracker
  ticket. This task is for the user.

---

## Dependencies & Execution Order

### Phase dependencies

- **Setup (1)**: none.
- **Foundational (2)**: after Setup. Blocks every story.
- **US1 (3)**: after Foundational.
- **US2 (4)**: after Foundational. Independent of US1 for the root tests;
  its "attach, not start" test needs T007.
- **US5 (5)**: after US1 (records are created in `lsp-mcp-start-server`).
- **US3 (6)**: after US2 (T021 refers to T013).
- **US4 (7)**: after US1 (T010) and US5 (touch on restart).
- **Polish (8)**: after the stories that are being shipped.

### Within a story

Tests first, seen failing, then implementation in task order. Almost every
task edits `workstation/emacs/packages/lsp-mcp/lsp-mcp.el` or
`workstation/emacs/packages/lsp-mcp/lsp-mcp-test.el`, so tasks within a story are
sequential.

### Parallel opportunities

- T006 with T005, and T015 with T014: different test files.
- T024 and T025 with each other and with any story task.
- With two workers after Phase 2: one takes US1 then US5, the other US2
  then US3, merging on `workstation/emacs/packages/lsp-mcp/lsp-mcp.el`; the sections are
  separate
  (";;; Starting servers", ";;; Agent-started servers", ";;; Projects").

### Parallel example: User Story 1

```text
Worker A: T005 (lsp-mcp-test.el)
Worker B: T006 (format-on-edit-test.el)
then, one worker: T007 → T008 → T009 → T010 → T011
```

---

## Implementation Strategy

### MVP

Phases 1 to 4 (T001 to T013): one root, one start path, shared with the
user. This removes the duplicates within a checkout. Validate with
quickstart US1 and US2.

### Increments

1. MVP as above.
2. US5 (T014 to T019): idle shutdown. This removes the volume from agent
   worktrees and is the larger effect in practice (research R1).
3. US3 (T020, T021): the user's own worktree opens.
4. US4 (T022, T023): restart scoping.
5. Polish, then T028 on the real machine.

Each increment leaves both suites green and can be deployed alone.

## Requirement coverage

- FR-001, FR-002, FR-008: T005, T007, T008, T009
- FR-003: T003, T004
- FR-004, FR-011: T012, T013
- FR-005: T020, T021
- FR-006: T022, T023
- FR-007: T022 (dead server replaced)
- FR-009: T005, T007, T010
- FR-010: T003, T005, T009
- FR-012: T005, T006, T008, T011
- FR-013: every test task
- FR-014 to FR-017: T014 to T019
