# Contract: Server lifecycle functions

Elisp interface of `workstation/emacs/packages/lsp-mcp/lsp-mcp.el` that other
code may call. `workstation/agents/format-on-edit.el` is the only caller
outside the package. Everything else stays private (`lsp-mcp--`).

## `lsp-mcp-project-root (file)`

- **Returns**: the project root of FILE as an absolute directory name, or
  `nil` when FILE is in no checkout.
- **Order**: research R2, steps 1 to 4.
- **Never**: prompts, calls a subprocess, or returns a directory outside
  FILE's checkout top.

Test vectors (`C` is a checkout top, `S` the lsp-mode session folders):

- `C/a/b.nix`, `S` empty: `C`
- `C/backend/x.kt`, `S = {C, C/backend}`: `C/backend`
- `C/.claude/worktrees/w/a.nix` (worktree `w`), `S = {C}`:
  `C/.claude/worktrees/w`
- `C/sub/.project` exists, file `C/sub/a.py`, `S` empty: `C/sub`
- `C/pkg/package.json` exists, file `C/pkg/a.ts`, `S` empty: `C`
- `/tmp/scratch.py`: `nil`
- submodule `C/sub` (its `.git` file does not point into `worktrees`),
  file `C/sub/a.nix`, `S` empty: `C`

## `lsp-mcp-start-server (&optional client)`

Start, or attach to, the server for the current buffer without waiting.

- **CLIENT**: `lsp-mode` or `eglot`; defaults to `(lsp-mcp-enabled-mode-p)`.
- **Returns**: non-nil when the buffer has a server attached or one is
  starting for its project; `nil` when nothing was started.
- **Starts nothing** when: the file has no project; a server of that kind is
  ready or starting for the project; a failed start is recorded for the
  buffer's major mode in the project.
- **Records**: an agent-started record for a server it creates; a failed
  start for the project when the start signals.
- **Never**: prompts, blocks on the connection, or enables file watchers.

Replaces `lsp-mcp-start-lsp`, which is removed.

## `lsp-mcp-touch ()`

Mark the current buffer's servers as used now. Called by every MCP tool
after it has a server, and by the format-after-edit job when it formats.
No-op for a server without an agent-started record.

## `lsp-mcp-enabled-mode-p (&optional mode)`

Unchanged.

## Idle reaper

Its timer runs exactly while at least one agent-started server is recorded:
the first record starts it, and it cancels itself when none is left. It is
not tied to `lsp-mcp-enable` and `lsp-mcp-disable`: those run once per
agent session, and servers must still be stopped after the last session
has ended. On each tick, for every agent-started server:

- checkout directory gone: stop it, remove an agent-added root from the
  session;
- unused for the idle period and every attached buffer agent-opened, not
  displayed and unmodified: kill those buffers, stop it, remove an
  agent-added root;
- no longer known to its client (it exited): drop the record;
- otherwise leave it.

It must not prompt, must not signal out of the timer, and must not stop a
server that has no agent-started record.

## Session-folder filter

From the moment lsp-mcp is loaded, `lsp-find-session-folder` does not return
a folder that lies outside the file's checkout top. It is installed at load
time and not by `lsp-mcp-enable`, because it is the user's own file opens
that need it, with or without an agent session. `unload-feature` removes it
(`lsp-mcp-unload-function`).
