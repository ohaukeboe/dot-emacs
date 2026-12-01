# Research: One Language Server per Project

**Feature**: [spec.md](spec.md) | **Date**: 2026-12-01

All evidence below was read on 2026-12-01 from this repository, from the
lsp-mode 20261109.751 and Emacs 31.1 eglot sources in the Nix store, and from
the editor's saved session file `~/.config/emacs/.lsp-session-v1`. The
running editor could not be inspected: the agent sandbox hides its socket and
process list. Process counts are therefore inferred, not measured; the
quickstart measures them after the change.

## R1. Why servers pile up

**Decision**: Treat three causes, in this order of weight.

1. **Lifetime (main cause).** The saved session lists 179 project roots.
   131 of them are `folindra/.claude/worktrees/agent-*`, created on three
   days (42, 54 and 35 worktrees). Each is a correct, separate project, and
   each got its own servers. Nothing ever stops them:
   `lsp-keep-workspace-alive` is `t`, `claude-format-on-edit--cleanup` binds
   it to `t` on purpose, and lsp-mcp never closes the buffers it opens.
2. **Root disagreement inside one checkout.** The session holds
   `folindra`, `folindra/backend` and `folindra/frontend`. Neither
   subdirectory has a `.project` marker, so the user picked them at
   lsp-mode's prompt. `lsp-mcp-start-lsp` binds `lsp-auto-guess-root` to
   `t`, and `lsp--calculate-root` then asks `lsp--suggest-project-root`
   *before* it looks at the session folders. The agent therefore gets the
   repository top, a different key in `folder->servers`, and a second
   server of the same kind beside the user's.
3. **eglot starts are not shared.** `claude-format-on-edit--start-server`
   calls `eglot--connect` directly. Unlike `eglot-ensure` it does not look
   for a running server, and eglot records a server in
   `eglot--servers-by-project` only after `initialize` succeeds. Edits to
   several files of an eglot mode (JSON, BibTeX) inside that window each
   start a server.

**Rationale**: (1) explains the volume the user sees; (2) and (3) are real
duplicates per project and match the wording of the request.

**Ruled out**: a race in lsp-mode. `lsp--start-workspace` registers the
workspace in `folder->servers` synchronously, before `initialize` returns,
and `lsp--find-workspace` finds it in status `starting`. With one agreed
root, concurrent requests share one server.

**Also seen**: 18 roots under `/tmp` and one at `~/Downloads`. lsp-mcp has no
"inside a repository" check; only the shell hook has one.

## R2. Which directory is a file's project

**Decision**: One function decides for every agent-side start, in this order:

1. **Checkout top**: the nearest ancestor holding a `.git` directory (main
   checkout) or a `.git` file that points into a `worktrees` directory
   (worktree). A submodule's `.git` file is skipped, so a submodule stays
   with its parent. No ancestor: the file has no project and no server is
   started (FR-010).
2. **User's choice inside the checkout**: the longest lsp-mode session folder
   that contains the file *and* lies inside the checkout top. This keeps
   `folindra/backend`.
3. **Configured sub-project**: the nearest ancestor inside the checkout that
   holds a marker from `project-vc-extra-root-markers` (`.project` today).
4. Otherwise the checkout top.

lsp-mode is told the result by binding `lsp--suggest-project-root` around
the start, with `lsp-auto-guess-root` still `t` so nothing prompts.

For the user's own opens, `lsp-find-session-folder` gets a filter that drops
a session folder lying *outside* the file's checkout. Without it a worktree
file under `repo/.claude/worktrees/x` matches the session folder `repo` and
attaches to the main checkout's server (FR-005). With it the user is asked
for the root once, as for any new project, or lands on the root the agent
already registered.

**Rationale**: Step 2 is what makes agent and user agree (FR-004). Step 1
bounds every other step, which is what keeps worktrees apart. Finding `.git`
with `locate-dominating-file` needs no git binary, so the tests need none.

**Alternatives considered**:

- *`project-current` only* (today's behaviour): ignores the user's
  interactive choice; that is cause 2.
- *Always the checkout top, and migrate the user's sub-folder roots*:
  changes what the user's servers index, which FR-011 forbids.
- *Bind `lsp-auto-guess-root` to nil*: lsp-mode then prompts for unknown
  roots, and nobody is there to answer.

## R3. Starting at most once

**Decision**: One entry point, `lsp-mcp-start-server`, used by the MCP tools
and by the format-after-edit step. It replaces `lsp-mcp-start-lsp` and the
eglot branch in `format-on-edit.el`.

- **lsp-mode**: resolve the root (R2), then call `lsp`. lsp-mode's own
  lookup then reuses a ready or starting server.
- **eglot**: if `eglot-current-server` answers, attach the buffer. Otherwise
  look in a pending table keyed by project and major mode; a hit means a
  start is in flight and nothing is started. A miss records the key and
  connects. The key is cleared from `eglot-connect-hook`, and by a timer at
  `eglot-connect-timeout` when the connection never completes.
- **Failed starts** move from the buffer-local `lsp-mcp--start-failed` to a
  table keyed by project root and client, so a second file of the project
  reports the failure instead of trying again (FR-009). A restart clears it.

**Rationale**: lsp-mode needs only the root fixed. eglot needs the pending
table because its own registry lags behind the process.

**Alternatives considered**: calling `eglot-ensure` (it defers to
`post-command-hook` in the buffer, which never runs in a buffer nobody
displays); calling the `eglot` command (it shuts the current server down
first).

## R4. Stopping agent-started servers

**Decision**: An idle reaper inside the editor.

- A server is **agent-started** when `lsp-mcp-start-server` created it. That
  is recorded in a table with weak keys, together with its last use. Every
  MCP tool call and every format-after-edit job that touches a server
  refreshes the time.
- A timer runs every 60 s. It stops an agent-started server when
  1. its checkout directory is gone, or
  2. it has been unused for `lsp-mcp-idle-shutdown-seconds` (default 900)
     and every buffer attached to it was opened by an agent and is not
     displayed.
- Before stopping it kills those agent-opened buffers (FR-017).
- A root that an agent added to the lsp-mode session, and that has no server
  left, is removed from the session, so the saved file stops growing.
- A multi-root server (ruff and about 20 other clients set `:multi-root t`) is one
  process for many folders. Retiring a root removes the folder from it; the
  process stops only when it has no folder left.
- `nil` for the option switches the reaper off.

**Rationale**: It bounds the count by "projects used in the last 15 minutes"
without paying a cold start per edit, and it never touches a server the user
started or is looking at (FR-011, FR-015).

**Alternatives considered**:

- *Stop the server when the hook closes its buffer* (`lsp-keep-workspace-alive`
  nil): a cold start for every edit; ADR 0009 keeps the server warm on
  purpose.
- *Stop on a session-end hook of the agent*: sub-agents and crashed sessions
  never run it, and two sessions may share the project.
- *A cap on the number of servers*: stops servers in use during a wide
  fan-out, which is exactly when they are needed.
- *Leave it to the user (restart the editor)*: today's behaviour.

## R5. Restart

**Decision**: Keep the `lsp-restart-workspace` tool. Changes:

- It finds the project with the R2 function, so a worktree file never
  restarts the main checkout's servers.
- A server still in status `starting` is not restarted; the tool replies
  that it is starting and to retry (FR-008).
- It clears the project's failed-start records and refreshes last use.
- `lsp-workspace-restart` already stops the old process before the new one
  starts (`lsp--shutdown-workspace` with action `restart`, then
  `lsp--restart-if-needed`), and `eglot-reconnect` does the same. No change.
- A server that died is replaced by the next request: its workspace leaves
  `folder->servers` when the process exits, so the lookup misses and starts
  one.

## R6. Verification

**Decision**: Extend the two existing ERT suites, both already
`packages.*` (Constitution III):

- `nix build .#test-lsp-mcp -L`: root resolution over fabricated directory
  trees; ten files of one project produce one start, with real lsp-mode and
  a fake client whose server is `cat`; concurrent eglot starts produce one
  connect; failed start is per project; restart is scoped to the worktree;
  the reaper stops an idle agent-started server, spares a user-attached one,
  and retires a deleted checkout.
- `nix build .#test-format-on-edit -L`: the hook starts servers only
  through `lsp-mcp-start-server`.

Nix evaluation cannot see any of this (Constitution I), which is why
FR-013 asks for the regression test.

## R7. Records

- **GLOSSARY.md**: add *Checkout*, *Agent-started server* and *Idle
  shutdown* next to *LSP-enabled mode*.
- **ADR**: none. The idle period and the root order are cheap to change and
  not surprising once the glossary names them. ADR 0009 is not contradicted:
  tools still never wait, and the server still outlives the hook's buffer.
- **One-time cleanup**, documented in the quickstart, not automated: restart
  the editor once to drop the servers already running. The 131 stale
  worktrees stay on disk and in the session until removed with
  `git worktree remove`; nothing starts a server for them unless a file in
  them is opened.
