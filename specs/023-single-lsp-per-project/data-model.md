# Data Model: One Language Server per Project

**Feature**: [spec.md](spec.md) | **Research**: [research.md](research.md)

All state lives in the running editor. Nothing is written to disk except
lsp-mode's own session file, which this feature only shrinks.

## Checkout

The directory a file's project is bounded by.

- **top**: nearest ancestor of the file that holds a `.git` directory (main
  checkout) or a `.git` file pointing into a `worktrees` directory
  (worktree).
- A submodule is not a checkout of its own: it belongs to the checkout
  around it, as with `project-vc-merge-submodules`. This keeps the user's
  own opens in a submodule on the parent's server, as before.
- A file with no checkout has no project.

## Project

What a server is started for.

- **root**: absolute, canonical directory inside (or equal to) a checkout
  top. Chosen by the order in research R2.
- **origin**: `user` (already in the lsp-mode session before an agent start)
  or `agent` (added to the session by an agent start).
- Invariant: two files with the same checkout top and the same enclosing
  session folder resolve to the same root.
- Invariant: a root never lies outside the file's checkout top.

## Server

One language server process.

- **client**: `lsp-mode` or `eglot`.
- **kind**: lsp-mode server id, or eglot's managed major modes.
- **roots**: one root; several for an lsp-mode multi-root kind.
- **state**: see below.
- Invariant (FR-001): at most one server per (root, kind) in state
  `starting` or `ready`.

### States

```text
(none) --start--> starting --initialized--> ready
starting --error/timeout--> failed
ready --process exit--> (none)
ready --restart--> starting        old process stopped first
ready --idle stop--> (none)        agent-started only
failed --restart--> (none)         record cleared; next request starts
```

- `starting`: requests reply "starting; retry". No second start, no restart.
- `failed`: requests reply with the recorded reason. No start.

## Agent-started record

One per server that `lsp-mcp-start-server` created. Weakly keyed by the
server object, so it disappears with the server.

- **last-used**: time of the latest MCP tool call or format-after-edit job
  that touched the server.
- **agent-root**: whether the start also added the root to the session.
- **owned**: false when the start only attached the root to a multi-root
  server that was already running. Such a server is never stopped, it only
  loses the folder.

A server without a record is the user's and is never stopped for idleness.

## Failed-start record

Keyed by (root, client, major mode). The mode is part of the key so that a
language without an installed server does not block the project's other
languages.

- **reason**: text shown to the agent.
- Removed by a restart request for the project.

## Pending eglot start

Keyed by (project, major mode).

- Present from the connect call until `eglot-connect-hook` runs or
  `eglot-connect-timeout` passes.

## Agent-opened buffer

A buffer lsp-mcp opened (marker `lsp-mcp--own-buffer`).

- Stops being agent-opened for the idle rule once it is displayed in a
  window or holds unsaved changes: it is the user's then.
- A buffer the format-after-edit hook opened is not one: it lives only for
  the length of a job, and while it lives the server is in use.

## Settings

- `lsp-mcp-idle-shutdown-seconds`: `nil` or a positive integer, default
  `900`. `nil` disables idle shutdown.
- `lsp-mcp-idle-check-interval`: positive integer seconds, default `60`.

Both are typed `defcustom`s in `lsp-mcp.el`. They are editor settings, not
Nix options: no machine sets them differently.
