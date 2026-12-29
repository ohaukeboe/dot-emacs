# Implementation Plan: Agent Box

**Branch**: `030-agent-box` | **Date**: 2026-12-28 | **Spec**: [spec.md](spec.md)

**Input**: Feature specification from `/specs/030-agent-box/spec.md`

## Summary

Every agent session runs as a transient systemd system service under the user's own
id. The file system is read-only except for the project and a declared list of state
paths. `claude` and `opencode` become wrappers that start such a box, so every way to
start an agent gets it. A small root helper starts boxes and adds a second directory
with `systemctl bind`. The Claude Code sandbox goes away.

## Technical Context

**Language/Version**: Nix, Bash, Emacs Lisp

**Primary Dependencies**: systemd 262, sudo, jq. No new flake input

**Storage**: Box records in `/run/agent-box/`; `~/.config/agent-box/containers`

**Testing**: `packages.test-agent-box` (new NixOS VM test), `test-claude-remote`,
`test-rewriter-chain`, and `agent-box check` on the real machine

**Target Platform**: The NixOS machines in `machines/machines.nix`

**Project Type**: Workstation configuration

**Performance Goals**: Under one second per start (SC-004); measured about 0.1 s

**Constraints**: No password prompt. Fail closed. Messages go to standard error,
because standard output can carry the harness protocol

**Scale/Scope**: One user, a handful of boxes

No open clarifications. [research.md](research.md) has the decisions (R1 to R13) and
five checks that need the real machine (V1 to V5).

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Principle                  | Status | Note                                         |
|----------------------------|--------|----------------------------------------------|
| I. Evaluation-time checks  | Pass   | Typed options, assertions,                   |
|                            |        | `writeShellApplication` for both scripts     |
| II. Determinism            | Pass   | No new input; runtime state is not evaluated |
| III. Fast default gate     | Pass   | The VM test is a `packages.*` attribute      |
| IV. Single source of truth | Pass   | One path policy; MCP key files are computed  |
| V. Toggleable modules      | Pass   | `modules.agent-box.enable`; off adds nothing |
| ADRs and docs parity       | Pass   | ADR 0016 supersedes 0004 in this change;     |
|                            |        | `CLAUDE.md` and `AGENTS.md` change together  |

Post-design re-check: unchanged, pass.

## Interfaces

### `agent-box` (runs as the user)

| Command                              | Effect                                   |
|--------------------------------------|------------------------------------------|
| `run [--project DIR] -- CMD...`      | Run `CMD` in a box; return its exit code |
| `grant DIR [UNIT]`                   | Make `DIR` writable in a running box     |
| `list [--json]`                      | Show boxes, projects and grants          |
| `stop UNIT`                          | End a box                                |
| `containers on\|off [DIR]`           | Set the container choice for a project   |
| `bypass -- CMD...`                   | Run `CMD` without a box                  |
| `check`                              | Test the box that it runs in (FR-028)    |

- The project is the git top level of `DIR`, or `DIR` itself outside a repository. A
  linked worktree also gets the shared git directory.
- In a box, `run` runs `CMD` directly. `grant`, `stop`, `containers` and `bypass` fail.
- `grant` without `UNIT` needs exactly one running box. With none, it says so.
- The exit code is 1 for a refusal and 2 for wrong usage.

### `agent-box-root` (through `sudo -n`)

`start MODE UNIT PROJECT CWD ENVFILE -- CMD`, `grant UNIT DIR` and `stop UNIT`. It
trusts no argument:

- The unit runs as `SUDO_UID`, which must not be 0.
- `UNIT` matches `^agent-box-[A-Za-z0-9_]+-[0-9]+\.service$`. For `grant` and `stop`,
  its record must name the same user.
- After `realpath`, a project or directory must not be the home directory or a parent
  of it. A grant must also not be, contain or lie in a hidden path.
- Paths may only have the characters `A-Za-z0-9/._@+-`, because spaces and `%` have a
  meaning for systemd. The refusal names the path.
- `ENVFILE` belongs to the caller and lies in their runtime directory.
- The caller cannot pass a systemd property.

It writes `/run/agent-box/<unit>.json` (unit, user, project, grants, start time), and
`ExecStopPost` removes it.

### Nix options

| Option                          | Content                                       |
|---------------------------------|-----------------------------------------------|
| `modules.agent-box.enable`      | Helper, sudo rule, `agents.slice`; on for all |
|                                 | machines in `common/nixos-default.nix`        |
| `modules.agent-box.memoryMax`   | `60%`, and `swapMax` `25%`, as today          |
| `agents.box.enable`             | Follows the NixOS option                      |
| `agents.box.statePaths`         | Writable: harness, `bd`, MCP and tool state,  |
|                                 | `~/.cache`, the runtime directory             |
| `agents.box.hiddenPaths`        | Today's credential and socket lists, without  |
|                                 | the Emacs socket, sops secrets and `~/.ssh`   |
| `agents.box.containerPaths`     | Docker, Podman and libvirt sockets            |
| `agents.box.secretFiles`        | Computed from the MCP servers (R8)            |
| `agents.box.harnesses`          | Packages to wrap: `claude`, `opencode`        |

- `~/.ssh` stays readable: it holds `known_hosts` and `config`, not the private keys.
- State directories are created at login, because a box cannot create them.
- Assertions: `agents.box.enable` needs the NixOS option; no state path contains the
  home directory; no hidden path covers the Nix, Emacs or SSH agent socket or a secret
  file.

### Emacs

- `agent-box-grant` (`C-c l g`) chooses a box from `agent-box list --json`, with the
  current project's first, asks for a directory and grants it. It uses the machine of
  `default-directory`, so it works in remote projects. It reminds the user of
  `/add-dir` for Claude Code.
- `claude-remote--launch-command` puts `agent-box run --project DIR --` in front.
- `agent-shell-text-file-capabilities` is `nil` (R10).

## Project Structure

### Documentation (this feature)

```text
specs/030-agent-box/
├── spec.md, plan.md, research.md
├── checklists/requirements.md
└── tasks.md                     # made by /speckit-tasks
```

The data model, contracts and quickstart are left out on the user's request. The
interfaces are above and the final checks are below.

### Source Code (repository root)

```text
modules/agent-box/default.nix            # new; imported in modules/default.nix
common/nixos-default.nix                 # turn it on
scripts/agent-box.sh, agent-box-root.sh  # new
workstation/agents/box.nix, box-docs.md  # new: policy, wrappers, agent instructions
workstation/agents/sandbox.nix           # removed
workstation/agents/memory-cap.nix, memory-cap-docs.md    # removed
workstation/agents/process-cap.nix, process-cap-docs.md  # timeout branch in a box
workstation/agents/default.nix           # wrapper package; no exclusion code
workstation/agents/remote-sessions.nix   # comments and options without the sandbox
workstation/agents/agents-global.md      # sandbox section replaced
workstation/ssh.nix, sops.nix            # unused signing agent removed
workstation/home.nix                     # agent-workspace message
workstation/emacs/config.org             # grant command, agent-shell setting
workstation/emacs/packages/claude-remote.el, claude-remote-test.el
workstation/emacs/packages/design-doc.el # messages
tests/agent-box.nix                      # new; test-agent-box in flake.nix
tests/rewriter-chain.nix                 # exclusion cases removed
docs/adr/0016-agent-sessions-run-in-a-box.md  # new; 0003, 0004, 0013 amended
GLOSSARY.md, CLAUDE.md, AGENTS.md
```

**Structure Decision**: What needs root is a NixOS module. The policy is a Home Manager
module, because it depends on the MCP servers and harness packages there.

## Order of work

1. **Prove the start paths.** Build the scripts, the module and the VM test. Then do V1
   and V2 on the laptop, with the wrappers off and the old sandbox still on.
2. **Stories 1 and 2.** Policy, wrappers, Emacs start paths, process cap. Remove the old
   sandbox in the same step (FR-010).
3. **Story 3.** Grant, list, the Emacs command and the agent instructions.
4. **Stories 4 and 5.** Debugging checks, V3 to V5 and the container choice.
5. **Change-over.** ADR 0016, glossary, docs, then the final checks on the laptop and on
   `desktop`. Switch both on the same day: an instance on a machine without `agent-box`
   does not start. To go back, switch to the previous generation.

## Final checks

1. `nix flake check`, both machines' builds and `nix build .#test-agent-box -L` pass.
2. `agent-box run -- agent-box check` passes on both machines.
3. In Claude Code and OpenCode, a write to another project fails from the file tool and
   from the shell, and every MCP server connects.
4. These start in a box without a password: a terminal, a local and a remote Rex tab,
   agent-shell and a crew. `agent-box list` is empty after they end.
5. A grant from Emacs works in a running session and is gone in the next one.
6. A container test fails without the container choice and passes with it.

## Risks

- **A harness moves its tools into a shared process** (R14). Run `nix build
  .#test-agent-box` after each update of a harness.
- **The helper is a new path to root.** Keep it small, and test each refusal in the VM.
- **A tool needs a path that is not listed.** It fails with "Read-only file system". Add
  the path to `statePaths`, or use `agent-box grant` until then.
- **A later Claude Code may replace the link `~/.claude.json` with a file** (R9). The sign
  is that settings are not saved in a box. The next switch makes the link again.

## Complexity Tracking

No violations.
