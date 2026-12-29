# Research: Agent Box

**Feature**: [spec.md](spec.md) | **Date**: 2026-12-28

Evidence: **(VM)** tested in a NixOS VM with systemd 262, **(laptop)** tested by the
user with the prototype, **(source)** read in the source.

## R1 Boundary: a systemd system service

- **Decision**: Each session is a transient system service that runs as the user,
  with `PrivateMounts`, `ProtectSystem=strict`, `ProtectHome=read-only`,
  `NoNewPrivileges` and a list of `ReadWritePaths`.
- **Rationale**: It covers every process of any harness. It adds no user, PID or
  network namespace, so the journal, `/proc` and loopback ports stay reachable.
  Other writes and `sudo` fail (VM, laptop). A start costs about 0.1 s (VM).
- **Alternatives**: A user service cannot get a mount while it runs (source).
  bubblewrap wrappers need a restart for a second directory. Landlock cannot be
  widened. A microVM has its own journal and loopback. Own mount code in a root
  helper repeats what systemd already does.

## R2 Grant: `systemctl bind`

- **Decision**: The root helper runs `systemctl bind <unit> <dir>`.
- **Rationale**: The directory becomes writable at once, and a sibling does not (VM).
  It worked with Claude Code (laptop).
- **Trap**: A bind over a mount that the box already has can remove that mount, so a
  second grant, or a grant of the project, made the directory read-only (laptop, VM,
  2026-12-29). The helper reads the box's mounts first and does nothing if the
  directory is a writable mount.
- **Limit**: Binding a parent of a hidden path would show that path again, so the
  helper refuses a directory that is, contains or lies in a hidden path.

## R3 Root rights: a helper behind sudo

- **Decision**: `agent-box-root`, with fixed subcommands and a `NOPASSWD` rule, as
  in `modules/gaming/bench`. It always drops to `SUDO_UID`.
- **Alternative**: A polkit rule for `manage-units`. Rejected: the caller picks the
  unit's properties, `User=root` included.

## R4 Sessions with a terminal: `--pty`

The window size reaches the service. When the terminal closes through TERM, INT, HUP
or KILL, the unit and all its processes end (VM).

## R5 Sessions without a terminal: `--pipe --wait` and a launcher

- **Finding**: `systemd-run` ignores TERM, INT and HUP here, and the unit runs on (VM).
- **Decision**: `agent-box run` stays the parent, traps these signals and stops the
  unit. This works (VM). After KILL the unit ends when its input closes (VM).
- **Gap**: If a caller kills only the launcher with KILL and keeps the pipe open, the
  box stays. `agent-box list` shows it and `agent-box stop` ends it.

## R6 Where the box starts

- **Decision**: Wrappers replace the `claude` and `opencode` packages, as
  `memory-cap.nix` does today. agent-shell uses the same `claude` package (source).
- **Nested agents**: The wrapper runs the real program when `/proc/self/cgroup` shows
  an `agent-box-` unit.
- **Rex tabs**: The launcher of `claude-remote.el` writes its own process id to
  Claude's lockfile, and Claude deletes a lockfile whose process is gone (spec 028,
  R10). So the box goes *around* the launcher. Process ids are shared with the host.

## R7 Environment

- **Decision**: The launcher writes the environment to a file with mode 0600 in the
  runtime directory. A shell in the box reads and deletes it.
- **Rationale**: A service starts with an almost empty environment (VM). `--setenv`
  would show tokens to other processes.

## R8 Credentials

- **Decision**: Hide credential directories and control sockets with
  `InaccessiblePaths`. Cover the user's `secrets.d` with an empty read-only file
  system and bind only the files in `programs.mcp.servers.*.env.*.file`, plus the Nix
  GitHub token file.
- **Rationale**: The API key is readable, the SSH key does not exist, and later
  secrets do not appear (VM). A new MCP server needs no change here.
- **SSH**: `GIT_SSH_COMMAND="ssh -o IdentitiesOnly=no -o ControlPath=none"`, because
  the key files are hidden and `~/.ssh` is read-only. `bd` and `git` then use the
  main agent (laptop).
- **Limit**: After a switch that renews secrets, an MCP server that starts in an old
  session finds no key. Restart the session.

## R9 `~/.claude.json`

- **Finding**: Replacing a single writable file fails in a box (VM), but Claude Code
  2.1.355 then writes into it. That was not enough: when a Claude *outside* a box replaced
  the file, the mount went away in every running box, and the file was read-only there
  (laptop, 2026-12-29).
- **Decision**: `~/.claude.json` is a link to `~/.claude/claude.json`, made at activation.
  Claude Code follows the link and replaces its target, also in a read-only home (tested
  with `claude mcp add`). No `CLAUDE_CONFIG_DIR`. State paths are directories only.

## R10 agent-shell writes files through Emacs

`agent-shell-text-file-capabilities` is `t` by default, so a harness may ask Emacs to
write a file, which goes past the box (source). **Decision**: set it to `nil`. A
harness then no longer sees unsaved buffer changes.

## R11 Memory and runtime caps

- **Decision**: `agents.slice` moves to the system manager with the same limits, and
  boxes run in it (VM). In a box, `process-cap.nix` uses its `timeout` branch, because
  the session bus is hidden. When the main process ends, systemd stops the rest.

## R12 Debugging

Both journals, `systemctl status` and `systemctl --user status` work in a box (VM).
The user manager's socket also allows `systemd-run --user`, which starts a process
outside the box. This is accepted under the threat model and goes into the ADR.

## R13 Container choice

**Decision**: `~/.config/agent-box/containers` lists project paths. The box does not
hide the container sockets for them. A box cannot write that file (FR-024), and the
host network makes container ports reachable.

## R14 Harnesses that share a server

- **OpenCode**: By default all sessions of a user share one server, which runs their tools.
  The box of the first session, or none, then held for every session (VM, 2026-12-29).
  **Decision**: `~/.config/opencode/service.json` has `disabled: true`, so each session has
  its own server. `opencode pair` needs the shared server and does not work.
- **Claude Code**: `claude --bg` uses one background service for each user, with the same
  effect for background sessions (from its design, not tested). **Decision** (user,
  2026-12-29): the setting `disableAgentView` turns it off.

## Results on the laptop

- **V2 (2026-12-29): passes.** agent-shell with a boxed `claude` answers, a turn can be
  cancelled and the conversation goes on, and no box stays after the buffer is killed.
  With `agent-shell-text-file-capabilities` set to `nil`, a file tool write to the home
  directory fails and one to the project works.
- **V4 (2026-12-29): passes.** `devenv up` starts Postgres in a box, and Ctrl-C ends it.
  Entering an approved `.envrc` needs no state path. direnv's allow list stays read-only
  on purpose, so only the user approves an `.envrc`, outside the box.
- **Story 1 (2026-12-29): passes** with Claude Code: `agent-box check`, MCP servers, file
  tool and shell writes, `bd` sync, the commit review and a linked worktree. Writes from a
  hook and an MCP server were not tried; T047 covers them.
- **Story 3, in part (2026-12-29): passes.** In agent-shell and in a terminal, a write to
  a second project fails, works after a grant from Emacs without a restart, and needs the
  old Claude Code sandbox off for shell commands. Still open for T033: scenario 6 (needs
  T032), a running MCP server, and the time for SC-005.
- **Records of ended boxes (2026-12-29): fixed.** A switch replaces the secrets, and the
  step that removes a box's record then failed on the old paths. These paths and the
  working directory are now optional (`-`) in the unit.
- **Story 2, in part (2026-12-29): passes.** After the switch, agent-shell and a crew with
  two worktree agents run boxed, and the `~/.claude.json` link holds.
- **Secrets after a switch (2026-12-29)**: an old session keeps the old generation, so
  `agent-box check` fails there on the secret files (R8, Limit). New sessions get the
  current one.
- **Harness VM part (2026-12-29): passes.** `test-agent-box.entries.harnesses` runs the
  deployed wrappers of Claude Code 2.1.355 and OpenCode 2.5.1 against a fake model server.
  In both, the file tool, the shell, an MCP server and a hook write the project and nothing
  beside it (SC-001), a session resumes in another box (V3), and a grant reaches an MCP
  server that already runs. Ten starts took 0.39 s each on average (SC-004).
- **Story 3 and OpenCode (2026-12-29): pass** on the laptop, reported by the user: a real
  OpenCode session, a timed grant, and an agent that asks for a grant after a blocked write.
- **V5 (2026-12-29): passes.** In `test-agent-box.entries.docker`, a Testcontainers test
  with a mapped port fails without the container choice and passes with it.
- **V1: open.** The user put Rex tabs off on 2026-12-29. Until it is checked, they start
  Claude through `agent-box bypass` (FR-017, open exception).

## Verify first

| #  | Question                                   | If not                           |
|----|--------------------------------------------|----------------------------------|
| V1 | Does Claude in a Rex tab work with the box | Start the box inside the         |
|    | around its launcher (IDE, take-up)?        | launcher and fix the process id  |
| V2 | Does agent-shell work, with cancel and     | Box `claude-agent-acp` instead   |
|    | quit?                                      |                                  |
| V3 | Does OpenCode save its sessions?           | Add its path to the state paths  |
| V4 | Do `devenv up` and direnv work?            | Add their state path             |
| V5 | Does a Testcontainers test pass with the   | Use `agent-box bypass` for that  |
|    | container choice on?                       | project and document it          |
