# Implementation Plan: Remote Claude Sessions

**Branch**: `028-remote-claude-sessions` | **Date**: 2026-12-06 | **Spec**: [spec.md](spec.md)

**Input**: Feature specification from `/specs/028-remote-claude-sessions/spec.md`

**Design**: [docs/design/remote-claude-sessions/design.org](../../docs/design/remote-claude-sessions/design.org) (D1 to D5
decided, features F1 to F4)

## Summary

Every Claude instance runs in a Rex tab on the machine its project is on, and
leaves an **instance record** there. The Emacs that serves its user-facing
channels is its **owner**. Any Emacs that attaches to the project's Rex session
reads the records and becomes the owner. Four parts deliver it:

1. An Emacs package, `claude-remote.el`: the path mapping, the instance record,
   the port relay, the Rex backend for claude-code-ide (an advice on its
   terminal start), take-up, release and take-over, and the second Emacs
   server for `emacsclient` callers on the instance's machine.
2. A shell command, `claude-ui-emacsclient`: `emacsclient` for the owner of the
   instance named in `CLAUDE_REMOTE_SESSION`, exit 3 when there is none.
3. Changes to the commit gate and the `EDITOR` wrapper so they use that
   command inside an instance, and fall back when it exits 3.
4. Wiring in `config.org`, one sandbox rule that hides the server key, one ADR
   and five glossary terms.

The design document's decisions hold. Reading the pinned sources of
claude-code-ide and rexel showed five places where the document's body cannot
be built as written; they are listed under
[Differences from the design document](#differences-from-the-design-document)
and reasoned in [research.md](research.md).

## Technical Context

**Language/Version**: Emacs Lisp (Emacs 30+) for the package and its wiring in
`workstation/emacs/config.org`; POSIX shell through `writeShellApplication`
for `claude-ui-emacsclient`; Python 3 for the existing commit gate; Nix

**Primary Dependencies**: claude-code-ide (flake input, rev 3e742ae), rexel
v0.7.0 with its Rex server (`services.rex`), ghostel, TRAMP, Emacs
`server.el`, `websocket` and `web-server` (already required by
claude-code-ide), `claude-review.el`, `agent-commit-gate.el`

**Storage**: Files only, on the instance's machine, under the state
directory `agents.remoteSessions.stateDir` (`$XDG_STATE_HOME/claude-rex/`),
which Nix publishes to Emacs in `~/.config/claude-rex/state-dir`: one record, one server file and one launcher
per instance ([data-model.md](data-model.md)). Claude Code's own lockfile under
its `ide/` directory.

**Testing**: ERT, `nix build .#test-claude-remote -L` (path mapping on every
request kind, record read and write, the relay, the launcher, start and take-up
against a stubbed rexel and the real claude-code-ide with a fake CLI, as
`test-claude-review` does). The gate's fallback in
`tests/agent-commit-gate_test.py` (the `agent-commit-gate` check). Two machines are checked by hand with
[quickstart.md](quickstart.md).

**Target Platform**: NixOS workstations with a graphical Emacs; `desktop` as
the remote machine

**Project Type**: One Emacs package, one shell command, config glue

**Performance Goals**: Take-up of a session's instances within 15 s of attach
(SC-004). The commit gate reaches `ask` within 5 s when no owner answers
(SC-006). Path mapping adds no round trip: it is string work on a message.

**Constraints**: No modified copy of claude-code-ide or rexel (FR-022); where
their public functions do not reach, a named list of internals is used and
checked at build time (research R2). Listeners on loopback only; the server
key readable by the user alone and hidden from the agent sandbox (FR-007). No
path may be built from the local home directory or user name (FR-010). Local
instances must keep working with no other machine reachable (FR-004).

**Scale/Scope**: About 600 lines in `claude-remote.el`, 450 in its suite, a
shell command of about 40 lines, about 40 changed lines in the gate, one ADR,
five glossary terms. A handful of instances per machine.

Unknowns are resolved in [research.md](research.md) (R1 to R15). Seven
questions cannot be answered by reading and are **verified first** (V1 to V7
there), each with the fallback the plan takes if the answer is no.

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Principle                   | Status | Note                                            |
|-----------------------------|--------|-------------------------------------------------|
| I. Evaluation-time checks   | Pass   | `claude-ui-emacsclient` is a                    |
|                             |        | `writeShellApplication`; `emacsclient` and `jq` |
|                             |        | by store path. One typed enable option          |
| II. Determinism             | Pass   | No new inputs. Ports and records are runtime    |
|                             |        | state, never read at evaluation                 |
| III. Fast default gate      | Pass   | The suite is `packages.test-claude-remote`,     |
|                             |        | with its run command in a header comment        |
| IV. Single source of truth  | Pass   | The record is the one description of an         |
|                             |        | instance. The state directory is named once in  |
|                             |        | Nix and passed to Emacs (a file under HOME)     |
|                             |        | and the shell command.                          |
|                             |        | No literal user name or home                    |
| V. Toggleable modules       | Pass   | `agents.remoteSessions.enable`; off means no    |
|                             |        | command, no sandbox rule, the gate as today     |
| Docs parity (AGENTS/CLAUDE) | Pass   | One gotcha line, added to both files            |

Post-design re-check: unchanged, pass.

One ADR is added, `0014-claude-instances-run-in-rex-tabs.md`: every instance
runs in a Rex tab, and its channels are split between the owner and the host
Emacs. It is hard to reverse (records, ports and the gate depend on it),
surprising without context, and the result of D1 and D3. It links the design
document.

ADR 0004 (sandbox policy) is not contradicted: the plan adds one path to the
sandbox's hidden paths, the directory holding the server key, for the same
reason the Emacs socket is hidden. ADR 0006 (commit gate) is extended, not
contradicted: the `emacs` mode reviews in the owner, and still falls back to
`ask`. ADR 0009 (format on edit) is unchanged.

## Differences from the design document

The decisions D1 to D5 stand. These points of the document's body do not, on
the evidence of the pinned sources. The design document is not edited by this
plan; a remark there can bring it in line.

| #  | Document says                         | Plan does                           |
|----|---------------------------------------|-------------------------------------|
| P1 | A local instance's forwards also go   | No forward for a local instance:    |
|    | through rexel, one code path          | rexel refuses one. The owner        |
|    |                                       | listens on the fixed ports itself   |
| P2 | A forward relays fixed port P to any  | The owner listens on the same port  |
|    | local port L                          | number P; rexel's reverse forward   |
|    |                                       | cannot ask for another remote port  |
| P3 | Forwards first, then the Rex tab      | Tab first: a forward is opened from |
|    |                                       | a block buffer of the session       |
| P4 | claude-code-ide writes no             | It does (`authToken`); the remote   |
|    | authorization token to the lockfile   | lockfile carries it                 |
| P5 | Functions `my/claude-...` as advice   | A package `claude-remote.el` with a |
|    | in `config.org`                       | suite; names `claude-remote-...`    |

Also new against the document: the tools server is one per Emacs, not one per
instance, so its fixed port is relayed (R5); taking up is triggered from
`rexel-block-mode-hook`, because rexel has no attach hook (R8); the server key
is hidden from the sandbox (R12); and FR-022 is met only with a short, tested
list of rexel and claude-code-ide internals (R2).

## Project Structure

### Documentation (this feature)

```text
specs/028-remote-claude-sessions/
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   ├── instance-files.md        # record, server file, launcher, lockfile
│   ├── emacs-interface.md       # commands, functions, path mapping rule
│   └── claude-ui-emacsclient.md # the shell command, gate and EDITOR use
├── checklists/requirements.md
└── tasks.md                     # /speckit-tasks
```

### Source Code (repository root)

```text
workstation/emacs/packages/
├── claude-remote.el        # new: mapping, record, relay, Rex backend,
│                           # take-up, release, take-over, UI server
├── claude-remote-test.el   # new
├── claude-review.el        # Claude's session file read on the instance's
│                           # machine
└── agent-commit-gate.el    # unchanged; called through claude-remote-call
tests/claude-remote.nix     # new: packages.test-claude-remote
tests/agent-commit-gate_test.py   # the owner path and the exit 3 fallback
flake.nix                   # the packages.test-claude-remote attribute
workstation/agents/
├── remote-sessions.nix     # new: agents.remoteSessions.enable,
│                           # claude-ui-emacsclient, the state directory,
│                           # claude-ide-proxy
├── packages/claude-ide-proxy.nix   # new: rustPlatform.buildRustPackage
├── packages/claude-ide-proxy/      # new: Rust IDE proxy (research R17)
├── default.nix             # imports it
├── commit-gate.nix         # passes the command's path to the gate
├── commit-gate.py          # uses it inside an instance; exit 3 is "ask"
└── sandbox.nix             # hides the state directory from Bash commands
workstation/home.nix        # emacsEditor: inside an instance, the owner
workstation/emacs/config.org
                            # use-package claude-remote, the backend switch,
                            # the take-up hook, keys
docs/adr/0014-claude-instances-run-in-rex-tabs.md      # new
GLOSSARY.md                 # UI Emacs, Host Emacs, Remote instance, Owner,
                            # Instance record
AGENTS.md, CLAUDE.md        # one gotcha line each
```

**Structure Decision**: One new package, because mapping, records and take-up
need a suite and `config.org` blocks cannot have one. The shell command gets
its own Nix file beside `commit-gate.nix`, with the option that switches the
whole feature. The gate stays one Python file.

## Delivery order

| Order | Story | Design | Content                                          |
|-------|-------|--------|--------------------------------------------------|
| 0     | -     | -      | Verify first: V1 to V7 of research.md. Glossary  |
|       |       |        | terms and the ADR                                |
| 1     | US1   | F1     | Path mapping with a fake prefix, in the dispatch |
|       |       |        | of both servers; identity for local instances    |
| 2     | US1   | F2     | Rex backend with local instances only: tab,      |
|       |       |        | launcher, record, fixed ports, cleanup           |
| 3     | US1   | F2     | Remote start: files on the instance's machine,   |
|       |       |        | reverse forwards, lockfile there                 |
| 4     | US2   | F3     | Detach and exit: release, nothing blocks, the    |
|       |       |        | instance outlives its owner                      |
| 5     | US3   | F3     | Take-up on attach, release command, refusal with |
|       |       |        | the owner's name                                 |
| 6     | US3   | F3     | Take-over (D5 A), if V4 allows it                |
| 7     | US4   | F4     | UI server, `claude-ui-emacsclient`, gate and     |
|       |       |        | `EDITOR`, sandbox rule                           |

Step 2 is usable alone and is the regression gate for SC-009: local instances
move to Rex tabs before anything remote exists. Step 5 before 6 follows D5's
outcome, release-first as the fallback. Step 7 can move before 4 if the commit
review is wanted early; it depends only on steps 1 to 3.

## Complexity Tracking

| Violation                 | Why Needed                  | Simpler Alternative Rejected |
|---------------------------|-----------------------------|------------------------------|
| Internals of rexel and    | rexel returns no forward    | A modified copy (FR-022      |
| claude-code-ide (FR-022,  | object and has no attach    | forbids it); waiting for     |
| not a constitution        | hook; claude-code-ide has   | upstream. The list is short, |
| principle)                | no backend hook             | in one place, build-checked  |
