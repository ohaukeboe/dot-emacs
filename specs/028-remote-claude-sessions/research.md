# Research: Remote Claude Sessions

Sources read on 2026-12-06: the pinned packages in the Nix store
(claude-code-ide rev 3e742ae, rexel v0.7.0), `workstation/emacs/config.org`,
`workstation/agents/`, and the design document with its sources
([design.org](../../docs/design/remote-claude-sessions/design.org#sources)). "Read" means the statement is taken from
that code. "Verify first" means it can only be settled by running it; those
are V1 to V7 at the end.

## R1 How the Rex backend plugs into claude-code-ide

- **Decision**: An `:around` advice on
  `claude-code-ide--create-terminal-session`, active when
  `claude-remote-mode` is on. `claude-code-ide-terminal-backend` stays
  `ghostel`.
- **Rationale**: Read: the backend is a `cond` over three symbols in that one
  function; there is no backend table to add to. Read: a rexel block buffer is
  a ghostel buffer, so the `ghostel` branches of send-string, send-return and
  the key setup work on it unchanged. The function's contract is small: take
  buffer name, directory, IDE port and session id, return `(buffer . process)`.
- **Alternatives**: A fourth backend symbol (every `cond` in the package would
  need advice). A separate start command (D3 B, rejected in the design).

## R2 Internals used, and how they are kept honest

- **Decision**: The package may call these and no others. A test in the suite
  fails at build time when one is missing, as `test-claude-review` does today.
  - claude-code-ide: `--create-terminal-session`, `--build-claude-command`,
    `-mcp--handle-tools-call`, `-mcp--send-notification`,
    `-mcp-http-server--handle-tools-call`, `-mcp--create-lockfile`,
    `-mcp--remove-lockfile`, `-mcp-server-get-port`,
    `-mcp-port-range`, the session struct's accessors.
  - rexel: `rexel--open-session` (already used by `my/rexel-open-tab`),
    `rexel--forwards`, the `rexel--forward-` accessors `reverse`, `port`,
    `listen-port`, `block` and `buffer`, `rexel--request`, `rexel--conn`,
    `rexel--forward-block-closed`.
  - **As built** (2026-12-06), the list grew by these, each in
    `claude-remote--claude-code-ide-internals` and checked by the suite:
    `-mcp--find-free-port` and the session's `server` slot (a port the Rex
    server cannot listen on is drawn again, which moves the IDE server),
    `-mcp-server--current-session-id` (the tools server's session),
    `--parse-command-string` (the launcher's argument list),
    `--cleanup-session` (an instance's end), `--start-session`,
    `--generate-session-id` and `--read-instance-name` (take-up registers
    an instance through the start, under the record's id and name),
    `--disable-ghostel-title-tracking` and `--apply-ghostel-evil-escape`
    (the ghostel setup of an instance's tab). The public
    `rexel-port-forward-reverse` and `rexel-port-forward-close` are checked
    with the rexel list. The suite alone uses
    `claude-code-ide-mcp--build-tool-list` to cover every IDE tool.
- **Rationale**: Read: `rexel-port-forward-reverse` is public but returns
  nothing and answers asynchronously; the port the server listens on is only
  in the forward struct. Read: closing a tunnel block and listing a session's
  blocks are `rexel--request` calls. FR-022 forbids a modified copy, not a
  tested dependency; the repository already works this way for
  claude-code-ide.
- **Alternatives**: Public functions only: not possible, see above. Upstream
  changes first: out of scope; the ADR names what would remove each internal
  (a forward object returned, an attach hook, a backend hook).

## R3 The "process" of an instance

- **Decision**: The advice returns the block buffer and a stand-in process,
  made with `make-pipe-process`, that lives as long as the block. It is
  deleted when the block's buffer is killed or the server reports
  `block_closed`, which fires claude-code-ide's sentinel and its cleanup.
- **Rationale**: Read: `claude-code-ide--start-session` sets a sentinel on the
  process, checks `process-live-p` after the start delay, and
  `--cleanup-dead-sessions` reaps sessions whose process is dead. Read: no
  `make-process` or `get-buffer-process` in `rexel.el`; a block's bytes come
  over rexel's WebSocket. How the block's end reaches the buffer is V5.
- **Alternatives**: Advising every user of the process slot.

## R4 Starting Claude in the tab

- **Decision**: Open a tab with `my/rexel-open-tab` (existing), write a
  **launcher** file on the instance's machine, and send the tab's shell one
  line: `exec sh <launcher>`. The launcher sets the environment, writes
  Claude's lockfile and the pid file with its own pid (`$$`, which `exec`
  hands on to Claude), and execs `claude` with its arguments and any extra
  ones given to it (`"$@"`, used for `--resume <id>`, see R16).
- **Rationale**: Read: Rex tabs start the user's shell (fish); the existing
  justl glue types a quoted command line into it. Claude's command line holds a
  system prompt with newlines and a JSON `--mcp-config`, which is what broke
  `split-string-shell-command` before (see the advice in `config.org`). A file
  has no quoting or length limit. `exec` makes the tab end with Claude, so the
  block closes and the instance is cleaned up (V6). Verified (V1): Claude
  deletes a lockfile whose `pid` is not alive on its own machine, so the
  pid has to be one there; `$$` of the launcher is, and a Claude started
  this way connected at once.
- **Alternatives**: Typing the whole command (fragile). A Rex tab that runs a
  command instead of a shell: not offered by `rexel--open-session`.

## R5 Fixed ports and who listens on them

- **Decision**: Each instance has four ports on its machine, chosen at start
  and written to its record: IDE (the proxy's, R17), IDE upstream (the
  owner's IDE server), tools and Emacs server. Claude only learns the IDE,
  tools and Emacs server ports. The **owner listens
  on the IDE upstream, tools and Emacs server port numbers on its own
  loopback**. For a remote instance it also opens three rexel reverse
  forwards, each from a port to the same
  number. For a local instance there is no forward.
  - IDE: the session's WebSocket server is bound to the IDE upstream port, by
    binding `claude-code-ide-mcp-port-range` to that one port around the
    session's creation; the proxy on the instance's machine holds the IDE
    port.
  - Tools and Emacs server: a **port relay** in Emacs, a loopback listener on
    the fixed port that pipes each connection to the Emacs-wide server.
- **Rationale**:
  - Read: `rexel--forward-ensure-context` signals "This block runs on this
    machine; its ports need no forward" for a local server. So a local
    instance cannot go through a forward (difference P1).
  - Read: a reverse forward's tunnel block listens on the forward's
    `listen-port` or else on the target's port number, and
    `rexel-port-forward-reverse` sets no `listen-port`. So through the public
    function the remote port equals the target port (difference P2). Setting
    the slot by hand would mean copying `rexel--forward-open`.
  - Read: the tools server (`claude-code-ide-mcp-http-server-start`) is one per
    Emacs on one port, and Emacs has one server process. Two instances on one
    machine with different owners need different ports there, so these two
    cannot be bound directly.
  - With "same number on both ends" a local and a remote instance differ only
    in the forward, and continuing a desktop instance at desktop needs nothing
    that continuing it from a laptop does not.
- **Forwards live with the tab**: verified, a reverse forward closes when the
  block buffer it was opened from is killed (`rexel--block-buffer-killed`).
  The forwards are opened from the instance tab, so they end with it. That is
  what is wanted: a restart (R16) opens a new tab and opens the forwards again
  from it. A helper block that outlives the tab was considered and is not
  needed.
- **Port choice**: random in claude-code-ide's range, probed free on the owner
  and, for a remote instance, accepted only if the server answers with the same
  number; otherwise close and draw again (at most 5 times).
- **Alternatives**: A second tools server per instance (uses more internals).
  The record keeping different numbers per side (needs the `listen-port` slot).

## R6 Order of a start

- **Decision**: session and IDE server on the IDE port; tab; forwards (remote);
  relays; token file, server file, record and launcher on the instance's
  machine; `exec sh <launcher>`, which writes the lockfile and pid file,
  starts the IDE proxy (R17) and execs Claude.
- **Rationale**: Read: a forward is opened from a block buffer
  (`rexel--forward-open` takes connection and session from the current
  buffer), so the tab comes first (difference P3). Claude must find the
  lockfile and both ports when it starts, so the launcher line is last, and
  the lockfile is written by the launcher just before Claude starts (R10).
- **Alternatives**: none workable.

## R7 Path mapping

- **Decision**: Two rules, applied where the two servers dispatch.
  - **To Claude** (results and notifications): every string in the outgoing
    message has the instance's TRAMP prefix removed wherever it occurs.
  - **To Emacs** (tool arguments): a string argument is mapped when its name
    is a path name: `path`, `file`, `uri`, `directory`, `cwd`, or it ends in
    `Path`, `_path`, `File`, `_file`, `Dir` or `_dir`; a `file://` URI keeps
    its scheme. A tool can name further arguments with a `:path t` slot.
    Mapping prepends the prefix to an absolute path and leaves the rest.
- **Rationale**: Read: the IDE handlers take `filePath`, `old_file_path`,
  `new_file_path`, `path` and `uri`; they send `filePath`, `uri` and
  workspace folders. The tools defined in `config.org` take `path`. Tools also
  return free text with file names in it (xref, diagnostics), which no rule by
  key can reach; removing the prefix literal reaches all of it, and the prefix
  (`/ssh:desktop:`) does not occur in text by accident. Arguments cannot be
  mapped by content: `new_file_contents` may begin with a slash.
- **Local instances**: no prefix, both rules are the identity (FR-010).
- **Alternatives**: A proxy on the instance's machine (ruled out in the
  design). A table of every tool's path arguments (misses new tools, FR-009).

## R8 When instances are taken up

- **Decision**: From `rexel-block-mode-hook`, debounced to once per session
  per attach: read the records of that machine whose Rex session is this one
  and whose block still exists, and take up those this Emacs does not hold.
  `claude-remote-resume` does the same by hand.
- **Rationale**: Read: `rexel.el` runs no hook of its own on attach; the
  block mode hook runs for every block buffer an attach creates and is what
  `my/rexel-open-tab` already uses. Read: `rexel-session-id`, `rexel-block-id`
  and `rexel-block-buffer` are public, so the record names its block by id and
  the buffer is found without matching labels.
- **Alternatives**: Advising `rexel--attach-session` (one more internal).

## R9 Owner, release, take-over (D5)

- **Decision**: The record's `owner` is host name, Emacs pid and a random
  token. Release clears it and closes the owner's forwards and listeners.
  Emacs exit and `rexel-detach` release. Take-up of an unowned instance just
  proceeds; Claude keeps running behind its proxy (R17). Take-up of an owned
  one asks once, then closes the tunnel blocks
  the record lists and writes itself as owner; the former owner sees its
  forwards close, re-reads the record, and marks the instance taken over.
- **Rationale**: Read: `rexel--leave-servers` closes forwards on Emacs exit,
  and on attach `rexel--forward-close-leftovers` closes tunnel blocks that
  have no owner, which is the case once the former Emacs's connection ended.
  So a laptop that went away needs no take-over: its ports are free on the next
  attach. Read: the comment in `rexel-detach`, "the server closes a tunnel
  block only for a client attached to its session", and `session.own_block`
  with mode `take`, suggest an attached client may close or take another's
  tunnel. Verified (V4): a plain `block.close` from another client attached
  to the session closes the tunnel block; no `session.own_block` is needed.
- **Built**: take-over shipped (FR-016), as `claude-remote-take-over` t,
  the default.
- **Fallback (release-first)**: kept as the `claude-remote-take-over` nil
  setting. Refuse with the owner's host and
  how to release there (`M-x claude-remote-release`).
- **Stale owner**: an owner whose tunnel blocks are gone from the session is
  treated as none.

## R10 The lockfile

- **Decision**: For every instance (local or remote, R17 puts a proxy in
  front of both) an `:around` advice on the lockfile functions writes
  nothing; the **launcher** writes
  `<port>.lock` in the instance machine's Claude `ide/` directory, with
  `pid` its own `$$`, the workspace folder in that machine's form and the
  instance's token, mode `0600`, just before `exec claude`. The file
  stays until the instance ends, when the cleanup removes it. The directory is that
  machine's `CLAUDE_CONFIG_DIR` or `~/.claude`, read there once per
  connection.
- **Rationale**: Read: this version writes `authToken` and checks it on the
  WebSocket handshake (`claude-code-ide-mcp-require-auth-token`), so the risk
  the design lists as "writes no token" is gone (difference P4). Read: the
  lockfile directory is a fixed local `~/.claude/ide/` upstream. Verified
  (V1): Claude deletes lockfiles whose `pid` is not alive on its machine,
  so the owner's Emacs pid, which upstream writes, does not work for a remote
  instance; Claude's own pid does.
- **Take-up**: nothing changes in the file. The token is the instance's for
  its whole life (R17), and the pid is Claude's, so the lockfile written at
  the start stays valid across owners.
- **Alternatives**: Emacs writing the file with the pid of some long-lived
  process there (rex's): worked in the experiment, but ties the file to a
  process the feature does not own.

## R11 The owner's Emacs server (D4)

- **Decision**: One TCP Emacs server per Emacs beside its normal one, on
  loopback with a random key, started on first need. Per instance a relay from
  the fixed Emacs server port, and a server file on the instance's machine
  naming `127.0.0.1:<port>` and the key. `claude-ui-emacsclient` calls
  `emacsclient -f <server file>`. Calls that carry paths in a Lisp form go
  through `claude-remote-call`, which maps them for the named instance.
- **Rationale**: Read: the gate runs `emacsclient -a false --eval FORM` with
  `(agent-commit-gate-review DIR REQUEST)`; both are paths on the instance's
  machine, and the result is written back to `REQUEST`. `--tramp` maps file
  arguments only, so the form must be mapped in Emacs. Magit then commits over
  TRAMP in `DIR`.
- **Unknown**: whether a second server can run beside the first by binding
  `server-name`, `server-use-tcp` and `server-process` around `server-start`:
  V3. Fallback: a listener made by hand with `server-process-filter` and
  `server-sentinel`, which is what `server-start` does.
- **Alternatives**: Making the one server TCP (changes every local
  `emacsclient` call).

## R12 Security

- **Decision**: All listeners bind 127.0.0.1. The state directory is `0700`,
  the server file `0600`. `sandbox.nix` hides the state directory from the
  agent's Bash commands.
- **Rationale**: The server key lets its holder evaluate Lisp in the owner's
  Emacs, which runs outside the sandbox. Read: the sandbox already hides the
  Emacs socket (`$XDG_RUNTIME_DIR/emacs`) and Claude's `ide/` directory for
  that reason; the key is the same capability in a file. Read: sandboxed
  commands have a private network, so the forwarded ports are out of their
  reach. The tools port has no token, as today; on the instance's machine it is
  reachable by that machine's local programs, which is today's exposure moved
  to desktop.
- **FR-023**: the policy for Bash commands is not widened; one path is added
  to what is hidden.

## R13 Channels that stay on the instance's machine

- **Decision**: No change to the stdio MCP servers and format on edit.
- **Rationale**: Read: both call `emacsclient` on the default socket, which on
  desktop is the host Emacs. For a laptop instance the host Emacs is the
  laptop's own. The launcher does not touch their configuration.

## R14 What else must run on the instance's machine

- **Decision**: Three existing local assumptions are routed through one
  helper, `claude-remote-host-file`, which returns a file of the instance's
  machine as this Emacs reaches it:
  - Claude's session files (`sessions/<cli-pid>.json`), which
    `claude-review.el` reads for forks and which the restart offer reads for
    `claude --resume <id>`;
  - the claude-pointer `mcp.json` test in `claude-code-ide-cli-extra-flags`;
  - the state directory.
- **Rationale**: Read: each is `expand-file-name` on a local `~` today.
  `claude-code-ide--ensure-cli` runs `claude --version` with `call-process`,
  which is local even in a TRAMP directory; both machines have the same Nix
  profile, so it is left alone.

## R15 Environment of the instance

- **Decision**: The launcher sets `CLAUDE_CODE_SSE_PORT`, `TERM_PROGRAM=emacs`,
  `FORCE_CODE_TERMINAL=true` and `CLAUDE_CODE_NO_FLICKER` as upstream does,
  plus `CLAUDE_REMOTE_SESSION=<session id>`. The gate and the `EDITOR` wrapper
  act on that variable.
- **Rationale**: Read: `emacsEditor` in `workstation/home.nix` picks by
  `TERM_PROGRAM` and `INSIDE_EMACS`; a Rex tab has neither set for Emacs. With
  the variable set, `EDITOR` is the owner; exit 3 from the command makes the
  wrapper fail with a message instead of opening a frame on a daemon nobody
  looks at (FR-011).

## R16 Restarting Claude (the command, and the fallback to R17)

- **Superseded for take-up by R17** (V8): the IDE proxy keeps Claude's
  connection open, so take-up and a network loss restart nothing. What
  follows remains as `claude-remote-restart`, offered when the proxy of an
  instance is not running (FR-018).
- **Decision**: Restarting an instance restarts Claude in its Rex session,
  continuing the same conversation: read the conversation id from the
  instance machine's `sessions/<cli-pid>.json` (the pid from
  `<state>/<session-id>.pid`, which the launcher writes), release the
  instance if this Emacs holds it (so the block's end does not run the
  instance's cleanup), end the old Claude by closing its block, open a new
  tab, open the forwards from it, and run the
  launcher with `--resume <id>`. The record keeps `sessionId`, name and
  ports and gets the new `rexBlock`. When Claude is busy (its terminal
  printed output in the last 2 s), the restart waits until it is quiet, as
  `claude-review.el` waits before pasting.
- **Rationale**: Verified (V1): once its IDE WebSocket has closed, a running
  Claude does not open a new one, neither by itself nor on `/ide`, even when
  the port answers again; a new Claude with `--continue` connected at once.
  Every take-up follows a closed WebSocket (release closes the forwards and
  stops the IDE server), so every take-up restarts. The tools server needs no
  restart (V2) but comes back with it anyway.
- **After a network loss (FR-019)**: with R17 nothing is restarted. The proxy
  redials by itself; the owner only opens again those of its forwards that
  rexel closed (each answering on its own port again), once rexel has
  reconnected.
- **Cost**: a turn Claude is running when the restart comes is cut off; the
  wait above makes that rare, and the conversation itself continues.
- **Alternatives**: Typing `/ide` into the tab (V1: does not work). Keeping
  the IDE port's listener alive across a release, so the WebSocket never
  closes: needs a relay on the instance's machine that outlives the owner,
  the design's reserve D2 C, more machinery for the same result.

## R17 The IDE proxy (Rust)

- **Decision**: Each instance has a small proxy on its own machine,
  `claude-ide-proxy`, written in Rust (tokio, tokio-tungstenite, serde_json)
  and packaged with `rustPlatform.buildRustPackage` in
  `workstation/agents/packages/claude-ide-proxy/`; `agents.remoteSessions`
  installs it. The launcher starts it in the background before `exec claude`:
  - It listens on `idePort` (what `CLAUDE_CODE_SSE_PORT` and the lockfile
    name) and accepts a WebSocket with subprotocol `mcp` whose
    `x-claude-code-ide-authorization` header equals the instance's token,
    compared in constant time.
  - Per Claude connection it dials `ws://127.0.0.1:<ideUpstreamPort>` with
    the same token and relays text frames both ways. `ideUpstreamPort` is the
    owner's IDE server: on the same machine directly, from elsewhere through
    the owner's reverse forward of that port.
  - With no upstream it answers each request from Claude at once with a
    JSON-RPC error ("Emacs is not connected"), drops notifications, and
    redials every 1.5 s. Requests in flight when the upstream goes are
    answered with the same error. An `initialize` that arrives with no
    upstream waits up to 10 s for one before it is answered with the error.
  - It keeps the last `ide_connected` notification and sends it first on
    every new upstream, which is all claude-code-ide's server needs: its
    `initialize` only schedules a notification and `tools/call` needs no
    setup (`claude-code-ide-mcp.el`, `--handle-initialize` and the method
    dispatch).
  - It pings the upstream every 10 s, so a dead tunnel is noticed, and exits
    when Claude does (its parent pid, `$$` of the launcher, is gone).
  - It logs one line per event to `<state>/<session-id>.proxy.log`.
- **Token**: one per instance, made at the start, kept in
  `<state>/<session-id>.token` (mode `0600`) for the instance's life. Claude
  gets it from the lockfile, the proxy from the file, and each owner gives it
  to its claude-code-ide session before opening the IDE server. The lockfile
  is written once by the launcher and kept until the instance ends.
- **Rationale**: Verified (V8): a fresh Claude behind the spike proxy kept
  answering IDE questions in the same session after the upstream was cut for
  20 s and restored, while V1 showed a direct connection never comes back.
  So take-up and a network loss need no restart (R16): the new owner, or the
  same one, opens its IDE server and forward on `ideUpstreamPort` and the
  proxy finds it. Requests during the gap fail at once (FR-011).
- **Why Rust**: the user's choice. A static binary with no runtime to install
  on each instance machine; the spike was Python (`websockets`).
- **Alternatives**: Restart on every take-up (R16; cuts off a running turn).
  A proxy in Emacs on the instance's machine (needs an Emacs there that
  outlives the owner). The other two channels need no proxy: the tools
  server is plain HTTP per request (V2) and `emacsclient` connects per call.

## Verify first

Each is one short experiment on two machines (V3 on one). The plan's fallback
is what is built if the answer is no.

| #  | Question                                   | Fallback                          |
|----|--------------------------------------------|-----------------------------------|
| V1 | Does Claude reconnect the IDE connection   | No, nor on `/ide`: take-up        |
|    | by itself once the port answers again?     | restarts Claude (R16)             |
| V2 | Does the tools server come back after      | Yes, by itself; the restart       |
|    | Claude marked it failed?                   | of R16 covers it too              |
| V3 | Can a second, TCP Emacs server run beside  | A listener made by hand with      |
|    | the normal one?                            | `server-process-filter`           |
| V4 | May an attached client close a tunnel      | Release-first only (FR-017);      |
|    | block another client owns?                 | FR-016 stays open, reported       |
| V5 | How does a block's end reach its buffer?   | Poll `rexel-block-live-p` on a    |
|    |                                            | timer for instance buffers        |
| V6 | Does `exec sh <launcher>` work under fish  | Type `sh <launcher>; exit`        |
|    | in a Rex tab, and close the tab at exit?   |                                   |
| V7 | Does the IDE WebSocket hold through a      | Not measured; a drop is redialed  |
|    | reverse forward for hours?                 | by the IDE proxy (R17)            |
| V8 | Does Claude keep working through a proxy   | Yes: R17 built in Rust; else R16  |
|    | whose upstream goes and comes back?        | restart on every take-up          |

## Verified

Answers to V1 to V7, as run. A "no" selects the fallback of the table above.

- **V3: yes.** Run on 2026-12-06 by the agent, in a batch Emacs (`emacs -Q
  -batch`, Emacs 31.1) inside the agent sandbox rather than a daemon;
  `server.el` is the same code either way. The normal server was started with
  `server-name` "scratch" on a local socket, then a second one with `(let
  ((server-name "claude-ui") (server-use-tcp t) (server-host "127.0.0.1")
  (server-process nil) (server-clients nil)) (server-start) ...)`, keeping the
  process the let saw. Both listened at once; `server-process` outside the let
  was still the normal server. `emacsclient -f <server-auth-dir>/claude-ui
  --eval '(+ 1 1)'` answered `2` and `emacsclient -s scratch --eval t` answered
  `t`. The server file's first line was `127.0.0.1:<port> <pid>`, the second
  the key. Deleting the TCP server's process left the socket server answering,
  and stopping the socket server left a restarted TCP server answering.
  `server-clients` must be bound to nil too: `server-start` otherwise asks to
  delete the first server's clients. The fallback (a listener made by hand) is
  not needed.

- **V6: yes.** Run on 2026-12-06 by the user on the laptop with the local Rex
  server, through `verify-v5-v6.el`: a tab opened with `my/rexel-open-tab`
  in `~`, then `ghostel-send-string` of `exec sh -c 'echo V56-RAN; sleep 5'`
  and RET. fish accepted `exec sh`, the command printed `V56-RAN`, and when
  it ended after 5 s the tab's block closed and its buffer was killed. The
  fallback (`sh <launcher>; exit`) is not needed.

- **V5: the block's end kills its buffer.** Same run as V6. When the command
  ended, rexel messaged `program exited with status 0`, then on the server's
  `block_closed` event `rexel--discard-buffer` killed the block buffer: its
  `kill-buffer-hook` ran (with `rexel-block-live-p` still t at that moment),
  and only after that `rexel--forward-block-closed` was called for the block.
  The buffer was gone 3 s later. So the stand-in process is deleted from the
  instance buffer's `kill-buffer-hook`; no timer is needed. A kill from the
  block's end runs with `rexel--keep-blocks` bound to t, which tells it apart
  from the user killing the buffer (which closes the block).

- **V1: no, and `/ide` does not bring it back.** Run on 2026-12-06 by the
  user and the agent: laptop Emacs as owner, Claude on desktop in a Rex tab of
  the desktop server, started by a launcher like R4's, with the IDE (36368) and
  tools (38785) ports reverse-forwarded (`verify-v1-v2-v7.el`). Both forwards
  were closed, then opened again after about a minute. The forwards came back
  on the same port numbers, and `curl` on desktop got the session's 401
  through 36368, but Claude never opened a new WebSocket: the session's client
  stayed nil, no handshake reached Emacs (an advice on
  `claude-code-ide-mcp--handshake-rejection` logged none), and `/ide` →
  Emacs, also after picking None first, answered "Couldn't connect to Emacs".
  `strace -f -e trace=execve,connect` on that Claude showed `/ide` running
  `ps -A -o pid= -o ppid= -o pgid=` and no `connect` at all. Pointing the
  lockfile's `pid` at Claude itself did not help either. A **fresh** Claude
  connected at once: `claude --continue`, started by a launcher that first
  writes the lockfile with its own `$$` (Claude's pid after `exec`), logged
  `handshake: token ok` and the client became live. So the table's fallback
  (typing `/ide`) does not work; take-up must restart Claude with
  `--continue`/`--resume` once the forwards are back. Not separated: whether
  the first Claude was stuck for good or only within some retry window.

- **V2: yes.** Same run. After the forwards were opened again,
  `emacs-tools` was connected in `/mcp` and its tools answered (the stuck
  Claude used them to list buffers) without any `/mcp` reconnect. The tools
  server is plain HTTP, one request per connection, so nothing stays broken.

- **Found on the way (affects R5 and R10):**
  - Claude deletes `~/.claude/ide/*.lock` files whose `pid` is not alive on
    its own machine. A lockfile with the owner's (laptop) Emacs pid was gone
    within seconds. The pid must be a process on the instance's machine; the
    launcher writing `$$` before `exec claude` does this and works.
  - A reverse forward closes when the block buffer it was opened from is
    killed (`rexel--block-buffer-killed` calls `rexel--forwards-close` on
    `rexel--buffer-forwards`). Forwards opened from the instance tab end with
    Claude; a restart of Claude in a new tab needs them opened again, from a
    buffer that outlives it.
  - `localhost` resolves to `::1` first on desktop, while rex's reverse
    listener binds `127.0.0.1` only. The working Claude connected anyway;
    noted in case another client uses `localhost`.

- **V4: yes, a plain `block.close`.** Run on 2026-12-06. Emacs A (laptop)
  held the reverse forward of port 38785, opened from a tab of the Rex session
  `emacs` on desktop's server. Emacs B (desktop's own Emacs) attached to the
  same session and, in one of its block buffers, sent ``(rexel--request
  rexel--conn "block.close" `((session_id . ,rexel--session-id) (block_id .
  ,bid)))`` with A's tunnel block id. The server answered `((block_id . <bid>)
  (revision . 30))`, no error; no `session.own_block` take was needed. A
  messaged "rexel: the reverse forward from port 38785 on desktop was closed
  on the server" and dropped the forward from `rexel--forwards`; A's other
  forward (36368) and the IDE WebSocket through it stayed up. Block ids are
  `block:<uuid>`, 42 characters; a pasted id with stray whitespace is
  refused with `bad_request` "invalid UUID length".

- **V7: covered by R17, not measured.** Hours of idle were not tested. With
  the IDE proxy (R17, verified by V8) a link the tunnel drops is noticed by
  the proxy's 10 s ping and redialed, and Claude keeps working; only requests
  made during the gap fail. So the answer no longer changes the design. The
  walkthrough (T027) runs an instance for hours; `upstream lost` lines in the
  proxy log show how often the tunnel drops an idle link.

- **V8: yes.** Run on 2026-12-06 by the user and the agent with the spike
  `v8_proxy.py` (Python, `websockets` 17) on desktop: listening on 36400 with
  the laptop test session's token, upstream 36368, the laptop session's
  reverse forward. A fresh Claude started with `CLAUDE_CODE_SSE_PORT=36400`
  and a lockfile written by its launcher. Before the forward was up, Claude's
  `initialize` got the proxy's error; Claude closed and dialed again by
  itself (after 25, 38 and 62 s) and connected once the forward was there.
  Then:
  1. An IDE question was answered (handshake `token ok` in Emacs).
  2. `v8-drop` closed the forward: the proxy logged "upstream lost", Emacs
     "WS closed", and the next two `tools/call` requests got the proxy's
     error at once.
  3. 20 s later `v8-reopen` opened the forward again: the proxy redialed,
     replayed `ide_connected` (Emacs had Claude's pid again), and the same
     Claude answered the next IDE question correctly, with no restart.
  So R17 is built, in Rust.
