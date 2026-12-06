# Tasks: Remote Claude Sessions

**Input**: Design documents from `/specs/028-remote-claude-sessions/`

**Prerequisites**: plan.md, spec.md, research.md, data-model.md,
contracts/instance-files.md, contracts/emacs-interface.md,
contracts/claude-ui-emacsclient.md, quickstart.md

**Tests**: ERT tests are included and written first, as is the repo's practice
for `workstation/emacs/packages/*.el`; the gate has its Python suite. What
needs two machines has no suite and is verified with `quickstart.md`.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: Can run in parallel (different files, no dependencies)
- **[Story]**: US1 = start on desktop from the laptop, US2 = Claude keeps
  working while the laptop is away, US3 = take an instance up from any Emacs,
  US4 = commit review and editor in the owner

## Path Conventions

- Package: `workstation/emacs/packages/claude-remote.el`, suite
  `claude-remote-test.el` beside it, run with
  `nix build .#test-claude-remote -L`.
- Wiring and prose: `workstation/emacs/config.org`. Edit the `.org`, never
  generated `.el`.
- `<state>` is `$XDG_STATE_HOME/claude-rex` on the instance's machine. No
  path is built from the local home or user name (FR-010): files of the
  instance's machine go through `claude-remote-host-file`.
- The only internals of rexel and claude-code-ide the package may call are the
  list of research R2. Adding one means adding it to that list and to T006.
- In the suite rexel is stubbed (`cl-letf` on the functions of R2); TRAMP is
  replaced by a fake prefix handled with a file name handler that maps
  `/fake:host:` to a temporary directory. claude-code-ide is the real package
  with a fake CLI, as in `tests/claude-review.nix`.
- "Verify" tasks (Phase 2) need `laptop` and `desktop` and a person at the
  keyboard. Each records its answer under a new heading "Verified" in
  `specs/028-remote-claude-sessions/research.md`, as `V<n>: yes|no` with what
  was run and seen. A "no" selects the fallback of the research table.
- The flake sees only git-tracked files: `git add` new files before
  `nix build`. Run `nix fmt` and revert unrelated churn.

---

## Phase 1: Setup

- [X] T001 Create `workstation/emacs/packages/claude-remote.el` (lexical-binding header, `Package-Requires: ((emacs "30.1"))`, a Commentary that names the instance record, the owner and the two Emacs sessions of D1, `(provide 'claude-remote)`; it requires `claude-code-ide` and `rexel` only inside the functions that need them) and `workstation/emacs/packages/claude-remote-test.el` with one passing smoke test that loads the package.
- [X] T002 Create `tests/claude-remote.nix` modelled on `tests/claude-review.nix` (batch Emacs with the real claude-code-ide from `inputs.claude-code-ide-src`, a fake `claude` CLI, no rexel; header comment with `nix build .#test-claude-remote -L`, when to run it, and why it is a package and not a check) and add `test-claude-remote` to `packages` in `flake.nix` beside `test-claude-review`, with the same comment form. `git add` the new files; `nix build .#test-claude-remote -L` passes.
- [X] T003 [P] Create `workstation/agents/remote-sessions.nix` with `options.agents.remoteSessions.enable` (`lib.types.bool`, default `true`, description naming spec 028) and a read-only option `stateDir` (`types.str`, default `"${config.xdg.stateHome}/claude-rex"`), all config under `lib.mkIf cfg.enable`; import it in `workstation/agents/default.nix`. No package yet. `nix flake check` passes.
- [X] T004 [P] Add the five terms to `GLOSSARY.md` in the file's existing form, beside "Claude instance": UI Emacs, Host Emacs, Remote instance, Owner, Instance record, with the definitions of spec.md "Context" and data-model.md; state in "Claude instance" that an instance runs in a Rex tab.
- [X] T005 [P] Write `docs/adr/0014-claude-instances-run-in-rex-tabs.md` in the form of the existing ADRs (first run `git ls-tree --name-only <branch> docs/adr/` on every local and remote branch and take the highest number plus one if 0014 is taken): every Claude instance runs in a Rex tab and leaves an instance record; its user-facing channels go to the owner, code navigation, diagnostics and format on edit to the host Emacs (D1 C, D3 A); consequences (fixed ports, records, the gate's dependence, the internals of research R2 and which upstream change would remove each); link `docs/design/remote-claude-sessions/design.org` and say that ADR 0006 is extended and ADR 0004 gains one hidden path.

---

## Phase 2: Foundational (verify first, then what every story uses)

**Purpose**: answer V1 to V7 of research.md before code depends on them, and
build the parts every story reads and writes through.

**CRITICAL**: no user story work before this phase is complete.

- [X] T006 Add a test `claude-remote-test-internals` in `workstation/emacs/packages/claude-remote-test.el` that fails by name when a claude-code-ide function or variable of research R2 is not `fboundp`/`boundp` after `(require 'claude-code-ide)`; list the rexel names of R2 in a `defconst claude-remote--rexel-internals` in `workstation/emacs/packages/claude-remote.el` and add `claude-remote-check-internals`, which signals a `user-error` naming the first missing one, called when `claude-remote-mode` is switched on (rexel is not in the suite's Emacs).
- [X] T007 [P] Verify V3 on one machine and record it in `specs/028-remote-claude-sessions/research.md`: in a scratch Emacs (`nocap emacs --daemon=scratch`), evaluate `(let ((server-name "claude-ui") (server-use-tcp t) (server-host "127.0.0.1") (server-process nil)) (server-start))`, then check that `emacsclient -f <server-auth-dir>/claude-ui --eval '(+ 1 1)'` and plain `emacsclient -s scratch --eval t` both answer and that killing a client buffer of one does not stop the other. If not, try a listener made with `make-network-process :server t :filter #'server-process-filter :sentinel #'server-sentinel` and a hand-written server file; record which works.
- [X] T008 [P] Verify V5 and V6 on one machine with a local Rex server and record them in `specs/028-remote-claude-sessions/research.md`: with `my/rexel-open-tab` open a tab, send `exec sh -c 'sleep 5'` with `ghostel-send-string` and return; record whether fish accepts `exec sh`, whether the tab's block closes when the command ends, and what happens to the block buffer then (killed, or kept with `rexel-block-live-p` nil; which event or hook runs: read `rexel.el` around the `"block_closed"` case and `rexel-kill-buffer-action`).
- [X] T009 Verify V1, V2 and V7 on `laptop` and `desktop` and record them in `specs/028-remote-claude-sessions/research.md`: by hand, start `claude` in a Rex tab on desktop with `CLAUDE_CODE_SSE_PORT=<p>`, a lockfile `~/.claude/ide/<p>.lock` on desktop copied from a local instance's with `workspaceFolders` in desktop's form, and `--mcp-config` naming `http://localhost:<q>/mcp/<session>`; open `rexel-port-forward-reverse` for both ports from the tab's buffer to a local claude-code-ide session started for a TRAMP directory. Record: do the IDE tools and `emacs-tools` connect; after closing both forwards for 2 minutes and reopening them, does each come back by itself, after `/ide`, after `/mcp`, or not at all; does the IDE connection survive one hour idle.
- [X] T010 Verify V4 on `laptop`, `desktop` and a second Emacs and record it in `specs/028-remote-claude-sessions/research.md`: with a reverse forward held by Emacs A in a session, attach Emacs B to the same session and send `(rexel--request rexel--conn "block.close" `((session_id . ,sid) (block_id . ,tunnel-bid)))` for A's tunnel block; record the answer, whether the port is free afterwards, and what A shows (`rexel--forward-block-closed`). If refused, try `"session.own_block"` with `(mode . "take")` followed by the close. Record "yes: <method>" or "no".
- [X] T011 Write failing tests in `workstation/emacs/packages/claude-remote-test.el` for the host-file helper and the record: `claude-remote-host-file` returns FILE under the prefix of a directory or session, expands `~` on that machine (the fake prefix's home differs from the local one) and is the identity for a local directory; `claude-remote--state-dir` is `$XDG_STATE_HOME/claude-rex` of that machine or `~/.local/state/claude-rex` there, created with mode `0700`; `claude-remote--write-record` writes the fields of data-model.md ("version": 1, `sessionId`, `name`, `projectDir`, `rexSession`, `rexBlock`, `idePort`, `toolsPort`, `emacsServerPort`, `owner`, `tunnelBlocks`, `started`) through a temporary file in the same directory and a rename, and keeps unknown fields of an existing record; `claude-remote--read-records` returns the records of a state directory and skips, with a message, one whose `version` is higher than 1 or whose JSON is broken; the three ports must be distinct ("The three ports are distinct") or writing signals.
- [X] T012 Implement the helper and record functions of the previous task in `workstation/emacs/packages/claude-remote.el`: read the machine's `XDG_STATE_HOME` and `CLAUDE_CONFIG_DIR` once per prefix with `process-file` (`sh -c 'printf %s ...'`) and cache them; JSON with `json-serialize`/`json-parse-buffer` (`:object-type 'alist`, null as `:null`); `owner` is null or `host`, `pid`, `token`, `prefix`, `since`. Tests pass.
- [X] T013 Write failing tests in `workstation/emacs/packages/claude-remote-test.el` for the port relay: `claude-remote--relay-open PORT TARGET-PORT` listens on `127.0.0.1` only and pipes bytes both ways to `127.0.0.1:TARGET-PORT` (test with a local echo server: a binary string with NUL and high bytes comes back intact, two connections at once stay apart, closing either end closes the other); it signals when PORT is in use; `claude-remote--relay-close` stops the listener and its connections; `claude-remote--free-port-p` is nil for a listening port.
- [X] T014 Implement the port relay of the previous task in `workstation/emacs/packages/claude-remote.el` with `make-network-process` (`:server t :host "127.0.0.1" :family 'ipv4 :coding 'binary :noquery t`), a filter per side that writes to the other, and sentinels that close the pair; bytes received before the outgoing connection is open are queued. Tests pass.

**Checkpoint**: V1 to V7 are recorded; records can be read and written on any
machine; ports can be relayed.

---

## Phase 2b: The IDE proxy (research R17, V8)

**Purpose**: The Rust program the launcher starts beside each instance. Blocks
User Story 1 (the launcher calls it) and User Story 3 (take-up relies on it).

- [X] T053 [P] Write failing tests for `claude-ide-proxy` in `workstation/agents/packages/claude-ide-proxy/tests/proxy.rs` (a Cargo package with `src/main.rs`, `Cargo.toml` and a checked-in `Cargo.lock`; dependencies tokio, tokio-tungstenite, serde_json, futures-util, a fake upstream WebSocket server and client in the test): a handshake without the token, or with a wrong one, is refused with 401; a request is relayed to the upstream and its answer back; with the upstream stopped, a request is answered at once with a JSON-RPC error whose `id` is the request's; a request in flight when the upstream goes is answered with that error; after the upstream comes back the proxy redials within 2 s, sends the last `ide_connected` first, and relays again; an `initialize` with no upstream is held until one appears (within 10 s) and then relayed; the proxy exits within 2 s once the `--parent` process is gone; each event is one line in the `--log` file; the subprotocol is `mcp` on both sides. Port the scenario of the spike `selftest.py`.
- [X] T054 Implement `claude-ide-proxy` in `workstation/agents/packages/claude-ide-proxy/src/main.rs` as research R17 states (arguments `--listen`, `--upstream`, `--token-file`, `--parent`, `--log`, `--retry` default 1.5 s; constant-time token comparison with `subtle` or an equivalent; 10 s ping to the upstream; listening only on 127.0.0.1). The proxy tests pass with `cargo test`.
- [X] T055 Package it in `workstation/agents/packages/claude-ide-proxy.nix` with `rustPlatform.buildRustPackage` (`cargoLock.lockFile`, tests run in `checkPhase`), install it from `workstation/agents/remote-sessions.nix` when `agents.remoteSessions.enable` (nothing when off), expose it as `packages.claude-ide-proxy` in `flake.nix`, and have `claude-remote--write-launcher` name the installed command. `nix build .#claude-ide-proxy -L` builds and runs its tests; `nix flake check` passes.

**Checkpoint**: `claude-ide-proxy` builds with its tests; US1's launcher can start it.

## Phase 3: User Story 1 - Start Claude on desktop from the laptop's Emacs (Priority: P1) MVP

**Goal**: The usual start command, in a directory under a TRAMP prefix, runs
Claude in a Rex tab on that machine; every Emacs feature works and every path
is mapped. Local instances run in Rex tabs too and lose nothing.

**Independent Test**: quickstart sections 1 and 2.

### Tests for User Story 1

- [X] T015 [P] [US1] Write failing tests in `workstation/emacs/packages/claude-remote-test.el` for the two mapping functions of contracts/emacs-interface.md: `claude-remote-to-emacs` prepends the session's prefix to an absolute path, maps `file:///a/b` to `file://<prefix>/a/b`, leaves a relative path and any path of a session without a prefix unchanged, and does not double a prefix already there; `claude-remote-to-claude` removes every occurrence of the prefix from a string (a bare file name, a `file://` URI, and a paragraph with two file names in it) and is the identity without a prefix; two sessions with prefixes `/fake:a:` and `/fake:user@a.lan:` each map with their own.
- [X] T016 [P] [US1] Write failing tests in `workstation/emacs/packages/claude-remote-test.el` for the mapping rule in both dispatches: `claude-remote--map-arguments` maps a string value whose argument name is `path`, `file`, `uri`, `directory`, `cwd` or ends in `Path`, `_path`, `File`, `_file`, `Dir`, `_dir`, and arrays of strings under such a name, and leaves `new_file_contents` beginning with `/` and every other name untouched; a tool made with `claude-code-ide-make-tool` whose argument has `:path t` is mapped under any name; `claude-remote--map-result` maps every string at any depth of an alist, vector or plain string. Then one test that walks the real claude-code-ide: for each IDE tool (`openFile`, `openDiff`, `getCurrentSelection`, `getOpenEditors`, `getWorkspaceFolders`, `getDiagnostics`, `checkDocumentDirty`, `saveDocument`, `close_tab`, `closeAllDiffTabs`, as far as the pinned version has them), a call through `claude-code-ide-mcp--handle-tools-call` for a session with the fake prefix reaches the handler with paths under the prefix, and the answer and every `claude-code-ide-mcp--send-notification` payload contain no prefix; the test prints the tools it covered and fails by name for a handler whose path argument was not mapped.
- [X] T017 [P] [US1] Write failing tests in `workstation/emacs/packages/claude-remote-test.el` for the launcher and lockfile of contracts/instance-files.md: `claude-remote--write-launcher` writes `<state>/<session-id>.sh` with mode `0700`, exports `CLAUDE_CODE_SSE_PORT=<idePort>`, `CLAUDE_REMOTE_SESSION=<session-id>`, `TERM_PROGRAM=emacs`, `FORCE_CODE_TERMINAL=true` (and `CLAUDE_CODE_NO_FLICKER=1` when `claude-code-ide-no-flicker`), `cd`s to the project directory in the machine's form, and before the `exec` writes the lockfile and `<state>/<session-id>.pid` with its own `$$` (research R10) and starts `claude-ide-proxy --listen <idePort> --upstream <ideUpstreamPort> --parent $$ --token-file <state>/<session-id>.token --log <state>/<session-id>.proxy.log &` (research R17; the token never on a command line), and ends in `exec claude ... "$@"` with every argument single-quoted (a system prompt with a newline and a quote survives `sh -n` and a run with a fake `claude` that prints its arguments); the `--mcp-config` JSON names `http://localhost:<toolsPort>/mcp/<session-id>`; running the launcher with a fake `claude` and a fake `claude-ide-proxy` for a session with a prefix leaves `<claude config>/ide/<idePort>.lock` of that machine with mode `0600`, `pid` equal to the fake claude's pid, `workspaceFolders` without the prefix and `authToken` equal to the token file's, the pid file with the same pid, and the fake proxy called with those arguments; `claude-remote--write-token` writes `<state>/<session-id>.token` with mode `0600` and 32 hex digits; Emacs itself writes no lockfile for an instance, local or remote, and the cleanup removes lockfile, token, pid file and proxy log.
- [X] T018 [P] [US1] Write failing tests in `workstation/emacs/packages/claude-remote-test.el` for a start with rexel stubbed (`my/rexel-open-tab` returns a ghostel-less buffer, forwards are recorded in a list, sent strings are captured): in a local directory `claude-code-ide--start-session` under `claude-remote-mode` yields a registered session whose buffer is the tab's, a record with four distinct ports, `owner` this Emacs and empty `tunnelBlocks`, a token file whose token is the claude-code-ide session's `authToken`, relays on `toolsPort` and `emacsServerPort`, the IDE server bound to `ideUpstreamPort` (not `idePort`, which the proxy holds), no forward, and the one line `exec sh <launcher>` sent to the tab; in a directory under the fake prefix the same plus three reverse forwards of `ideUpstreamPort`, `toolsPort` and `emacsServerPort` to the same port numbers, `tunnelBlocks` filled, and record, token file, server file and launcher on the fake machine (the lockfile is the launcher's); when the stub answers a forward with another port number the ports are drawn again (at most 5 times, then an error that names the port); when anything fails after the tab opened, the tab is closed and no file or listener is left; when the stand-in process is deleted, the session is cleaned up and record, server file, lockfile, launcher, token, pid file and proxy log are removed.

### Implementation for User Story 1

- [X] T019 [US1] Implement `claude-remote-to-emacs`, `claude-remote-to-claude`, `claude-remote--map-arguments` and `claude-remote--map-result` in `workstation/emacs/packages/claude-remote.el`, with `claude-remote--session-prefix` reading the prefix from the remote side of a session (data-model.md, "Remote side of a session": `prefix`, `record`, `forwards`, `relays`, `state`), kept in a hash table by session id. Mapping tests pass.
- [X] T020 [US1] Apply the mapping in both dispatches in `workstation/emacs/packages/claude-remote.el`, installed by `claude-remote-mode`: `:around` advice on `claude-code-ide-mcp--handle-tools-call` (map `arguments` in, result out, for the SESSION argument), `:filter-args` on `claude-code-ide-mcp--send-notification` (map params), and `:around` on `claude-code-ide-mcp-http-server--handle-tools-call` (session from `claude-code-ide-mcp-server--current-session-id`; map by the tool's argument specs including `:path t`, result text out). A request for a session this Emacs does not own is answered with an error. The dispatch tests pass.
- [X] T021 [US1] Implement the instance files in `workstation/emacs/packages/claude-remote.el`: `claude-remote--write-launcher` (arguments from `claude-code-ide--build-claude-command` with `claude-code-ide-mcp-server-get-port` bound to return `toolsPort`, split with `claude-code-ide--parse-command-string`, each single-quoted), with the lockfile and pid-file lines of research R10 (JSON with the workspace folder mapped, the token read from the token file and `$$` put in by the shell) and the proxy line of research R17; `claude-remote--write-token`; and `:around` advice on `claude-code-ide-mcp--create-lockfile` and `claude-code-ide-mcp--remove-lockfile` that writes and removes nothing for a session under `claude-remote-mode` (the cleanup of T023 removes the launcher's lockfile at the instance's end). Launcher and lockfile tests pass.
- [X] T022 [US1] Implement the Rex backend in `workstation/emacs/packages/claude-remote.el` in the order of research R6: `:around` advice on `claude-code-ide-mcp-create-session` that draws the four ports (random in `claude-code-ide-mcp-port-range`, free here by `claude-remote--free-port-p`), binds `claude-code-ide-mcp-port-range` to `(ideUpstreamPort . ideUpstreamPort+1)` around the original and sets the new session's `authToken` to a fresh token written to the token file; `:around` advice on `claude-code-ide--create-terminal-session` that opens the tab with `my/rexel-open-tab` (label `claude: <instance name or project>`), opens the reverse forwards from the tab's buffer for a remote directory and waits up to 10 s for each `rexel--forward-listen-port` to equal its port (else close, redraw, retry up to 5 times), opens the two relays, writes token file, server file placeholder, record and launcher, applies the ghostel setup upstream does for its ghostel backend (title tracking off, `ghostel-kill-buffer-on-exit` nil, the evil escape), sends `exec sh <launcher>` and return (or the V6 fallback), and returns `(buffer . stand-in process)` made with `make-pipe-process`; on any error close the tab and undo everything. Start tests pass.
- [X] T023 [US1] Implement the instance's end in `workstation/emacs/packages/claude-remote.el`, by the answer to V5: delete the stand-in process when the block closes (the hook or event V5 found, else a 2 s timer on `rexel-block-live-p` for instance buffers), and an `:after` advice on `claude-code-ide--cleanup-session` that closes the session's forwards and relays and removes record, server file, launcher, lockfile, token, pid file and proxy log from the instance's machine. Killing the instance's buffer ends the instance as today (rexel closes the block). The cleanup test passes.
- [X] T024 [US1] Define `claude-remote-mode` (global minor mode) in `workstation/emacs/packages/claude-remote.el`: on installs every advice of this phase and calls `claude-remote-check-internals`; off removes them, so claude-code-ide behaves as upstream. Add a test that switching it off leaves no advice on any function of research R2.
- [X] T025 [P] [US1] Route the local-file assumptions of research R14 through `claude-remote-host-file`: in `workstation/emacs/packages/claude-review.el`, read `sessions/<cli-pid>.json` from the instance machine's Claude config directory for a session with a prefix (keep the local path otherwise; extend `claude-review-test.el` with one case using the fake prefix); in `workstation/emacs/config.org`, compute the claude-pointer part of `claude-code-ide-cli-extra-flags` per start against the instance's machine (a function called from the launcher writer, not a value fixed at load).
- [X] T026 [US1] Wire the package in `workstation/emacs/config.org` under "Claude Code": a `use-package claude-remote` block after `claude-code-ide` and `rexel` that switches `claude-remote-mode` on, with prose that states the Rex tab, the record, the owner, the internals leaned on (pointing at research R2) and the suite's command; update the section's opening prose where it says instances are ghostel buffers. Keep `claude-code-ide-terminal-backend` at `ghostel`.
- [ ] T027 [US1] Run quickstart sections 1 and 2 on `laptop` and `desktop` after a test build (`nix build '.#homeConfigurations."oskar@x86_64-linux".activationPackage'`) and a switch on both; fix what fails. Record in `specs/028-remote-claude-sessions/quickstart.md`, under a new heading "Runs", the date and any step that needed a change.

**Checkpoint**: US1 works alone: instances start in Rex tabs, locally and on
desktop, with every path mapped. Closing Emacs still orphans a remote
instance's files until Phase 4.

---

## Phase 4: User Story 2 - Claude keeps working while the laptop is away (Priority: P2)

**Goal**: Detach, exit and network loss release the instance cleanly; it runs
on; nothing waits for an Emacs that is gone.

**Independent Test**: quickstart section 3.

### Tests for User Story 2

- [X] T028 [P] [US2] Write failing tests in `workstation/emacs/packages/claude-remote-test.el` for release: `claude-remote-release` on an owned session closes its forwards and relays, stops its IDE server, removes the server file (lockfile, token and proxy stay: Claude keeps its connection to the proxy, research R17), writes `owner` null and empty `tunnelBlocks`, keeps the launcher, deregisters the session from claude-code-ide without killing the tab (the stub records no `block.close` for the instance's block) and leaves the remote side in state `released`; `claude-remote--release-all`, run from `kill-emacs-hook` before claude-code-ide's own cleanup, does this for every owned session and returns within its time limit when a machine does not answer; killing the block buffers of a session by a stubbed `rexel-detach` releases its instances; a request arriving for a released session is answered with an error.
- [X] T029 [P] [US2] Add cases to `tests/agent-commit-gate_test.py` for the gate inside an instance: with `CLAUDE_REMOTE_SESSION` set and the configured `uiEmacsclient` a fake that exits 3, `review` returns `ask` with the reason "No Emacs holds this Claude instance for the commit review." within the 3 s probe limit; a fake that hangs is cut off at the limit with the same decision; without the variable the plain `emacsclient` is called exactly as before.

### Implementation for User Story 2

- [X] T030 [US2] Implement `claude-remote-release` (interactive: the instance of the current buffer, else one read with completion from the owned instances) and `claude-remote--release-all` in `workstation/emacs/packages/claude-remote.el`; add `claude-remote--release-all` to `kill-emacs-hook` at depth -90 so it runs before `claude-code-ide--cleanup-all-sessions`, bounded by 3 s per machine; mark released sessions so claude-code-ide's cleanup does not remove their records; release from the block buffer's `kill-buffer-hook` when the kill comes from a detach (the buffer's block is still live on the server) and end the instance otherwise. Release tests pass.
- [X] T031 [US2] Add the fallback to the gate: in `workstation/agents/commit-gate.nix` add `uiEmacsclient` to the JSON config (the path of `claude-ui-emacsclient` when `config.agents.remoteSessions.enable`, else null); in `workstation/agents/commit-gate.py`, when `CLAUDE_REMOTE_SESSION` is set and `uiEmacsclient` is configured, run the probe through it and return `ask` with the reason above on exit 3, any other failure or a timeout. Add the command here, since the fallback needs it (Phase 6 only adds callers): in `workstation/agents/remote-sessions.nix`, a `writeShellApplication` `claude-ui-emacsclient` that implements steps 1 to 3 of contracts/claude-ui-emacsclient.md (`jq` and `emacsclient` by store path, state directory from the option). The Python cases pass in `nix flake check`.
- [ ] T032 [US2] Make a request to a missing owner fail promptly (FR-011) and check the host-side channels, in `specs/028-remote-claude-sessions/quickstart.md` section 3 on `laptop` and `desktop`: with the instance released, confirm on desktop that a tool call to `emacs-tools` errors within Claude's own retry, that `lsp-mcp` and `elisp-dev-mcp` answer, that an edit is formatted, and that the gate's question appears within 5 s (SC-006). Fix what fails; record the run under "Runs".

**Checkpoint**: an instance outlives its owner without leftovers; the gate
asks instead of waiting.

---

## Phase 5: User Story 3 - Take an instance up again from any Emacs (Priority: P2)

**Goal**: Attaching to a project's Rex session takes its instances up; a held
instance is taken over after one question, or refused with the owner's name.

**Independent Test**: quickstart section 4.

### Tests for User Story 3

- [X] T033 [P] [US3] Write failing tests in `workstation/emacs/packages/claude-remote-test.el` for take-up with rexel stubbed: given two records of a session with `owner` null and live blocks, `claude-remote-resume` registers two sessions with claude-code-ide under their recorded `sessionId` and `name`, each with `authToken` read from the instance's token file and its IDE server bound to the recorded `ideUpstreamPort`, opens relays on the recorded `toolsPort` and `emacsServerPort`, opens three forwards per remote instance (`ideUpstreamPort`, `toolsPort`, `emacsServerPort`) to the same numbers, rewrites the server file, leaves lockfile, token and launcher untouched, writes itself as `owner` with its `prefix`, adopts the block's buffer (`rexel-block-buffer`) as the instance buffer with a stand-in process, sends nothing to the tab (Claude keeps running behind its proxy, research R17), and returns both sessions; a record this Emacs already owns is skipped; a record whose `rexBlock` is not among the session's blocks is removed with its files ("found stale"); a record with `owner` set whose `tunnelBlocks` are all gone from the session is taken up without a question; when a recorded port is in use here, the instance is still adopted, the other channels are opened, and the message of contracts/emacs-interface.md names the channel and port and `claude-remote-restart`; when the instance's proxy is not running (no process with the pid file's pid has a `claude-ide-proxy` child, checked through `process-file`), the message offers `claude-remote-restart`; taking up from a second fake prefix for the same machine works on the same record.
- [X] T034 [P] [US3] Write failing tests in `workstation/emacs/packages/claude-remote-test.el` for held instances: with `owner` another Emacs and its tunnel blocks present, take-up asks once for all instances of that owner (stub `y-or-n-p`, count the calls); on "no" nothing changes; with `claude-remote-take-over` nil (the release-first fallback) it does not ask and shows "Claude \"<name>\" is held by Emacs on <host>. Run M-x claude-remote-release there, or close that Emacs." and changes nothing; on "yes" with take-over enabled the stub receives a close for each id of `tunnelBlocks`, then the take-up proceeds; in the former owner, a closed forward of an owned session makes it re-read the record and, finding another `owner`, close its remaining forwards and relays, set the state `taken-over`, set the buffer's header line to "Taken over by <host>" and answer further requests with an error.

### Implementation for User Story 3

- [X] T035 [US3] Implement `claude-remote-resume` in `workstation/emacs/packages/claude-remote.el` (interactive; REX-SESSION defaults to the current project's): list the session's blocks, read the machine's records for that session, clean stale ones, and take up the unowned and stale-owned ones as the tests state, reusing the start path's port, relay, forward and file functions with the recorded ports; create the claude-code-ide session with `claude-code-ide-mcp-create-session` under the recorded id with the recorded token, assign its window slot and register it with the tools server as `claude-code-ide--start-session` does, then show it in the side window when the project's instance was shown before or none is. Take-up tests pass.
- [X] T036 [US3] Trigger take-up on attach in `workstation/emacs/packages/claude-remote.el`: a function on `rexel-block-mode-hook`, added by `claude-remote-mode`, that schedules one `claude-remote-resume` per Rex session with a 0.5 s idle timer (so an attach that creates many buffers runs it once) and does nothing for a session this Emacs is starting an instance in. Add a test with five block buffers of one session that counts one run.
- [X] T037 [US3] Implement the held case in `workstation/emacs/packages/claude-remote.el`: the option `claude-remote-take-over` (default by V4: t when V4 is "yes", else nil), the one question per owner, the refusal message, the take-over by the method V4 recorded (`rexel--request` with `block.close`, or `session.own_block` then close), and in the former owner an `:after` advice on `rexel--forward-block-closed` that re-reads the record of the forward's session and marks it `taken-over` as the tests state. Held-instance tests pass. If V4 is "no", leave the take-over branch out, keep the option nil without a `t` choice, and note FR-016 as open in `specs/028-remote-claude-sessions/research.md`.
- [X] T038 [US3] Implement `claude-remote-restart` in `workstation/emacs/packages/claude-remote.el`, research R16, the fallback for an instance whose IDE proxy is not running (FR-018): wait until the instance's terminal printed nothing for 2 s (reuse the wait `claude-review.el` uses before pasting), read the conversation id from the instance machine's `sessions/<cli-pid>.json` with the pid from `<state>/<session-id>.pid`, release the instance if this Emacs holds it so that closing its block runs no cleanup, close the old block, and start a new instance in the same Rex session with the recorded ports and token whose launcher line is `exec sh <launcher> --resume <id>`; with no id, change nothing and say so. Add tests for the launcher line, for the pid and id being read through `claude-remote-host-file`, and for the record and pid file surviving the old block's end.
- [X] T052 [US3] Implement the owner's side of a network loss (spec FR-019, research R16 and R17) in `workstation/emacs/packages/claude-remote.el`: when a session's Rex connection is ready again after rexel reconnected, open again those forwards of the instances this Emacs owns that rexel closed, and wait until each answers on its own port; the proxy redials by itself and nothing is restarted. Add tests with rexel stubbed: a reconnect after the forwards closed reopens exactly those, once; a reconnect with the forwards still open does nothing; a session released or taken over meanwhile is left alone.
- [X] T039 [P] [US3] Implement `claude-remote-list` in `workstation/emacs/packages/claude-remote.el`: a `tabulated-list-mode` buffer of a machine's records (name, project, owner host, state as seen from this Emacs), with `RET` to take up and `r` to release; and bind `claude-remote-resume`, `claude-remote-release`, `claude-remote-restart` and `claude-remote-list` under the `C-c o` prefix in `workstation/emacs/config.org`, with one prose line per command.
- [ ] T040 [US3] Run quickstart section 4 and the first four rows of section 6 on `laptop`, `desktop` and a second Emacs; measure the time from `M-z` to a working instance against SC-004 (15 s, at most one further action); fix what fails; record the run under "Runs" in `specs/028-remote-claude-sessions/quickstart.md`.

**Checkpoint**: an instance moves between the laptop, a second Emacs and
desktop's own Emacs (SC-005).

---

## Phase 6: User Story 4 - Review commits and edit text in the Emacs in front of you (Priority: P3)

**Goal**: The commit review and `EDITOR` open in the owner; without an owner
the gate asks.

**Independent Test**: quickstart section 5.

### Tests for User Story 4

- [X] T041 [P] [US4] Write failing tests in `workstation/emacs/packages/claude-remote-test.el` for the owner's Emacs server: `claude-remote--ui-server-ensure` starts one TCP server on `127.0.0.1` with a random key beside the normal server (by the method V3 recorded) and returns its port, and a second call returns the same; `claude-remote--write-server-file` writes `<state>/<session-id>.server` with mode `0600` in the format `emacsclient -f` reads, naming `127.0.0.1:<emacsServerPort>` and the key; start and take-up write it and open the relay from `emacsServerPort` to the server's port; release removes it; `claude-remote-call` maps each string argument that is an absolute file name with `claude-remote-to-emacs` for the named session, calls the function, and signals an error naming the session when this Emacs does not own it.
- [X] T042 [P] [US4] Add cases to `tests/agent-commit-gate_test.py` for the owner path: with `CLAUDE_REMOTE_SESSION=abc` and `uiEmacsclient` a fake that records its arguments and exits 0, every Emacs call of `review` is `--eval '(claude-remote-call "abc" (quote agent-commit-gate-review) ...)'` (and the same wrapping for `agent-commit-gate-review-cancel`), with the directory and request path unchanged in the form; the probe is `--eval t`.

### Implementation for User Story 4

- [X] T043 [US4] Implement `claude-remote--ui-server-ensure`, `claude-remote--write-server-file` and `claude-remote-call` in `workstation/emacs/packages/claude-remote.el`, and replace the server file placeholder of the start and take-up paths with the real file and relay. Tests pass.
- [X] T044 [US4] Wrap the gate's Emacs calls in `workstation/agents/commit-gate.py` as contracts/claude-ui-emacsclient.md states when `CLAUDE_REMOTE_SESSION` is set and `uiEmacsclient` is configured; leave the calls unchanged otherwise. The Python cases pass in `nix flake check`.
- [X] T045 [P] [US4] Extend `emacsEditor` in `workstation/home.nix`: when `CLAUDE_REMOTE_SESSION` is set and `config.agents.remoteSessions.enable`, read the owner's `prefix` from the record with `jq`, run `claude-ui-emacsclient` with `--tramp=<prefix>` when it is non-null, and on exit 3 print "No Emacs holds this Claude instance; cannot open an editor." to stderr and exit 1; otherwise the wrapper is unchanged. Put the branch before the `TERM_PROGRAM` test.
- [X] T046 [P] [US4] Hide the state directory from the agent's Bash commands in `workstation/agents/sandbox.nix`: add `config.agents.remoteSessions.stateDir` to the hidden read paths beside the Emacs socket, under `lib.mkIf config.agents.remoteSessions.enable`, with a comment that the server key evaluates Lisp in the owner's Emacs (research R12). `agent-sandbox-probe` still passes; add the path to the probe's checks if it lists hidden paths.
- [ ] T047 [US4] Run quickstart section 5 and the last two rows of section 6 on `laptop` and `desktop` (commit review on the laptop with an edited message reaching `git log -1` on desktop; `! git commit --amend` in the tab; `cat` of the `.server` file denied through Claude's Bash tool); fix what fails; record the run under "Runs" in `specs/028-remote-claude-sessions/quickstart.md`.

**Checkpoint**: all four stories work.

---

## Phase 7: Polish & Cross-Cutting Concerns

- [X] T048 [P] Add one gotcha line to both `AGENTS.md` and `CLAUDE.md` (same wording): Claude instances run in Rex tabs with a record in `$XDG_STATE_HOME/claude-rex/` on the machine they run on; `workstation/emacs/packages/claude-remote.el`, ADR 0014, `nix build .#test-claude-remote -L`.
- [X] T049 [P] Bring `docs/adr/0014-claude-instances-run-in-rex-tabs.md` and `specs/028-remote-claude-sessions/research.md` in line with what was built: the answers V1 to V7, the final list of internals, and whether FR-016 (take-over) shipped or stays open.
- [ ] T050 Check the measurable outcomes of spec.md on `laptop` and `desktop` and record each as met or not under "Runs" in `specs/028-remote-claude-sessions/quickstart.md`: SC-001 (one command), SC-002 (the suite's mapped-tools list is complete; a second user name or home on a test machine, or the fake prefix with a different home, resolves), SC-003 (a task finishes with the laptop off), SC-005 (three places, each to the other two), SC-007, SC-008, SC-009 (`nix build .#test-claude-review -L` and quickstart section 1).
- [X] T051 Final gates from the repository root: `nix fmt` (revert unrelated churn), `nix flake check`, `nix build .#test-claude-remote -L`, `nix build .#test-claude-review -L`, `nix build .#test-agent-commit-review -L`, `nix build '.#homeConfigurations."oskar@x86_64-linux".activationPackage'`. All pass.

---

## Dependencies & Execution Order

### Phase dependencies

- Phase 1: none.
- Phase 2: after Phase 1. Blocks every story.
- Phase 2b (IDE proxy): after Phase 1; may run beside Phase 2.
- Phase 3 (US1): after Phase 2 and Phase 2b. T022 and T023 need V5, V6 and V7.
- Phase 4 (US2): after Phase 3.
- Phase 5 (US3): after Phase 4 (take-up reads what release wrote). T037 needs
  V4; T038 needs V1 and V2; T052 after T035.
- Phase 6 (US4): after Phase 3 for the Emacs side; T044 needs T031. May be
  built before Phase 4 if the commit review is wanted early (plan, "Delivery
  order"); T043 then also covers take-up when Phase 5 lands.
- Phase 7: after the stories that are wanted.

### Within the phases

- Tests first, failing, then implementation.
- T011 → T012; T013 → T014; T053 → T054 → T055.
- T019 → T020 → T021 → T022 → T023 → T024; T026 after T024; T027 last.
- T030 → T031 → T032.
- T035 → T036 → T037 → T038; T040 last.
- T043 → T044; T047 last.
- Most implementation tasks edit `claude-remote.el`: sequential within a phase.

### Parallel opportunities

- T003, T004, T005 beside T001 and T002.
- T007, T008 (one machine) beside T011 to T014; T009 and T010 need both
  machines and can run while Phase 2's code is written.
- T015 to T018 together (one file, separate `ert-deftest` groups: append, do
  not interleave). T025 beside T019 to T024.
- T028 and T029; T033 and T034; T041 and T042; T045 and T046.
- T039 beside T037 and T038 if it stays in its own section of the file.
- T048 and T049.

## Parallel Example: User Story 1

```text
Task: "T015 tests for the two mapping functions in claude-remote-test.el"
Task: "T016 tests for the mapping rule in both dispatches"
Task: "T017 tests for launcher and lockfile"
Task: "T018 tests for a start with rexel stubbed"
Task: "T025 claude-review.el and config.org through claude-remote-host-file"
```

## Implementation Strategy

### MVP

Phases 1 to 3: Claude starts on desktop from the laptop with every path
mapped, and local instances run in Rex tabs (US1). Stop and validate with
quickstart 1 and 2. Do not leave it at the MVP for long: without Phase 4 a
closed Emacs leaves a remote instance's files behind.

### Incremental delivery

1. Phases 1 and 2: verified answers, records, relay.
2. Phase 3: start, locally and on desktop (MVP).
3. Phase 4: release; the instance outlives its owner.
4. Phase 5: take-up, release-first, then take-over if V4 allows.
5. Phase 6: commit review and editor in the owner.
6. Phase 7: docs parity, ADR and research brought in line, outcomes, gates.

## Notes

- Tracking is in beads, under the epic `dot-emacs-c8e`: when these tasks are
  filed as tickets, keep the `T0NN` ids in the titles and tick the line here
  when a ticket closes.
- Tasks that need two machines or a person (T009, T010, T027, T032, T040,
  T047, T050) are for the user or a supervised session, not for an unattended
  agent.
- Nothing is committed without the user's instruction.

## Phase 8: Convergence

- [X] T056 Name the state directory once, in Nix, and pass it to Emacs as the `stateDir` option's description and the plan's Constitution Check (IV) state: today `claude-remote--state-dir` in `workstation/emacs/packages/claude-remote.el` rebuilds `$XDG_STATE_HOME/claude-rex` (or `~/.local/state/claude-rex`) on its own, so the literal `claude-rex` lives in both `workstation/agents/remote-sessions.nix` and the package, and a machine whose `xdg.stateHome` differs from what TRAMP's `sh` sees gets records the commit gate, `claude-ui-emacsclient` and the sandbox rule do not look at; have the module publish `stateDir` where the Emacs of any machine can read it (for example an environment variable or a small file at a fixed place that `claude-remote--read-env` reads), use it in `claude-remote--state-dir` with today's computation only as the fallback, add a suite case for the fallback and for the published value under the fake prefix, or, if that is rejected, correct the option's description and the plan's IV row, per plan: Constitution Check IV (contradicts)

## Phase 9: Convergence

- [X] T057 Extend the mapping guarantee of contracts/emacs-interface.md ("for each tool registered in `config.org`") to the tools server in `workstation/emacs/packages/claude-remote-test.el`: today `claude-remote-test-ide-dispatch-every-tool` walks only the IDE tools, and `claude-remote-test-http-dispatch` uses one made-up tool, so a tools-server tool whose path argument the rule of R7 misses would not fail the suite; add a test that, after `(claude-code-ide-emacs-tools-setup)` (xref, treesit, imenu, project tools of the pinned claude-code-ide) and with stand-ins for the specs of the `claude-code-ide-make-tool` calls in `workstation/emacs/config.org` (`open_walkthrough`, `open_design_doc`, `magit_review_comments`, `set_review_outcome`, `list_shared_buffers`, `read_buffer`, and the rest found there), calls every tool of `claude-code-ide-mcp-server-tools` through `claude-remote--http-tools-call` for a session with the fake prefix, checks that each argument whose description or name says it is a file reaches the function under the prefix and that no answer carries the prefix, prints the tools covered and fails by name for one not mapped, per SC-002 / FR-009 (partial)
