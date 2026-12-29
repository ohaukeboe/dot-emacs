# ADR 0014: Claude instances run in Rex tabs, served by one owner Emacs

**Status:** Accepted (2026-12-06). Extends ADR 0006; adds one hidden path to
ADR 0004.

## Context

A Claude instance was a terminal buffer of the Emacs that started it: it ended
with that Emacs, and it ran on that Emacs's machine. To keep Claude working on
`desktop` with the laptop off, the user ran a terminal Emacs over ssh on
desktop and lost the laptop's graphical Emacs: the Claude side window, the
review hand-off and the Emacs tools.

The design document
[`docs/design/remote-claude-sessions/design.org`](../design/remote-claude-sessions/design.org)
settles how an instance can run on its project's machine and be served by
whichever Emacs the user sits at (decisions D1 to D5). The specification is
`specs/028-remote-claude-sessions/`.

## Decision

**Every Claude instance runs in a Rex tab** on the machine of its project: the
local machine for a local directory, the remote one for a directory under a
TRAMP prefix. Local instances move to Rex tabs too, so a local and a remote
instance differ only in their port forwards, and continuing a desktop instance
at desktop needs nothing that continuing it from a laptop does not.

**Each instance leaves an instance record** on its machine, under
`$XDG_STATE_HOME/claude-rex/`: four fixed ports (the IDE proxy's, the owner's
IDE server's, Emacs tools, Emacs server), the Rex session and block that run
it, and its owner. Claude cannot learn new ports after it starts, so the ports
never change.

**A small IDE proxy runs beside each instance** (`claude-ide-proxy`, Rust,
research R17). Claude connects to it; it dials the owner's IDE server and
redials when that goes, so take-up and a network loss restart nothing (verified
V8; a direct connection never comes back, V1). A launcher file on the
instance's machine writes Claude's lockfile with Claude's own pid and the
instance's token, starts the proxy and execs Claude.

**One owner Emacs answers an instance** (D1 C). The owner listens on the
record's three port numbers on its own loopback and, for a remote instance,
opens rexel reverse forwards from the same numbers on the instance's machine
(three: IDE upstream, tools, Emacs server).
The owner gets every user-facing channel: the IDE connection, the Emacs tools,
the commit review and `EDITOR`. The **host Emacs**, the daemon on the
instance's machine, keeps code navigation, diagnostics and format on edit,
because those are about that machine's files (D3 A). Paths are mapped between
the two views of a file where the owner's two servers dispatch.

**An instance outlives its owner.** Release, detach and Emacs exit clear the
record's owner; the tab and Claude run on. Attaching to the Rex session takes
the instances up again, from any Emacs that reaches the machine. An instance
another Emacs holds is taken over after one question, by closing that Emacs's
tunnel blocks (an attached Rex client may, verified V4; FR-016 shipped), or,
with `claude-remote-take-over` nil, refused with the owner's host.

The Emacs side is `workstation/emacs/packages/claude-remote.el`; its suite
is `nix build .#test-claude-remote -L`.

## Consequences

- **A Rex session of its own.** Claude's tabs open in a session beside the
  project's, labelled like it with `-claude` appended, so the project's
  session, its consult list and `rexel-project-kill` hold only its shells
  (`claude-remote-session-label-function`, set in `config.org`).

- **Fixed ports.** Four ports per instance stay taken on its machine while it
  runs. A port in use in the next owner leaves that channel down; the restart
  offer continues the conversation in a new process.
- **Records are the one description of an instance.** They are written whole
  (temporary file and rename), keep unknown fields, and carry a format
  version. A record whose block is gone is stale and removed by whoever finds
  it.
- **The commit gate depends on an owner.** Inside an instance the gate
  (ADR 0006) reviews in the owner through `claude-ui-emacsclient`; with no
  owner it falls back to `ask`, as it does when no Emacs answers.
- **The server key is hidden from the sandbox.** The owner's Emacs server
  file lets its holder evaluate Lisp outside the sandbox, the same capability
  as the Emacs socket, so `workstation/agents/sandbox.nix` hides the state
  directory as it hides the socket (ADR 0004 gains this one path).
- **Internals of rexel and claude-code-ide.** No modified copy of either is
  kept. Where their public functions do not reach, the package uses a short
  list of internals (research R2 of the specification), checked at build time
  for claude-code-ide and when the mode is switched on for rexel. Each would
  go with an upstream change:
  - `claude-code-ide--create-terminal-session`,
    `claude-code-ide--disable-ghostel-title-tracking`,
    `claude-code-ide--apply-ghostel-evil-escape`: a terminal backend hook.
  - `claude-code-ide--start-session`, `claude-code-ide--generate-session-id`,
    `claude-code-ide--read-instance-name`: a public "adopt a running CLI"
    function taking an id and a name (take-up registers through the start).
  - `claude-code-ide--cleanup-session`: a session-ended hook.
  - `claude-code-ide--build-claude-command`,
    `claude-code-ide--parse-command-string`,
    `claude-code-ide-mcp-server-get-port`: a function that returns the CLI's
    arguments for a session.
  - `claude-code-ide-mcp--handle-tools-call`,
    `claude-code-ide-mcp--send-notification`,
    `claude-code-ide-mcp-http-server--handle-tools-call`,
    `claude-code-ide-mcp-server--current-session-id`: a path-mapping hook on
    both servers' dispatch.
  - `claude-code-ide-mcp--create-lockfile`,
    `claude-code-ide-mcp--remove-lockfile`: a lockfile directory per session.
  - `claude-code-ide-mcp-port-range`, `claude-code-ide-mcp--find-free-port`
    and the session's `server` and `port` slots: a port argument to session
    creation.
  - rexel's `rexel--forwards` and the `rexel--forward-` accessors: a
    forward object returned by `rexel-port-forward-reverse`.
  - `rexel--request`, `rexel--conn`: public calls to list a session's
    blocks and close a block.
  - `rexel--connect-directory`, `rexel--attach`: a public "attach a
    session by id" function, for taking up a project's instance on start.
  - `rexel--forward-block-closed`: a hook run when a forward closes.
  - `rexel--open-session`: already used by `my/rexel-open-tab`; a public
    "open a tab" function.
  - `rexel--new-shell-layout`, wrapped by `my/rexel-open-tab` to start the
    tab's block with a command: a command argument to that function.
- **Local instances depend on the Rex server.** Starting any instance needs
  `services.rex` on the project's machine. With the mode off,
  claude-code-ide behaves as upstream, with its ghostel backend.

## Amendment (2026-12-29): the state directory is not hidden

ADR 0016 replaced ADR 0004. The state directory is now a writable state
directory of every agent box, so the owner's server key is readable there. The
Emacs socket is reachable too, so the key gives an agent nothing new. Claude in a
Rex tab itself starts without a box for now, which ADR 0016 lists as an open
exception.
