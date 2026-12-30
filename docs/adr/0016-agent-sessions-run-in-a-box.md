# ADR 0016: Every agent session runs in an agent box

**Status:** Accepted (2026-12-29). Supersedes ADR 0004. Amends ADRs 0003, 0006,
0013 and 0014.

## Context

ADR 0004 used Claude Code's own sandbox. It covered shell commands only: the file
tools, hooks and MCP servers ran with the user's full rights, and other harnesses
were not confined at all. Inside it, `bd`, merges, worktree cleanup, Emacs messages and
container tests did not work, so each needed an exemption, and the Bash rewriter
chain had to keep those commands unchanged. A second directory needed a settings
change.

The threat model stays the one of ADR 0004: a cooperative agent that makes mistakes.
Prompt injection and an agent that looks for a way out are out of scope.

## Decision

**Each agent session runs in an agent box: a transient systemd system service that
runs as the user** (`modules/agent-box`, policy in `workstation/agents/box.nix`).

- **Boundary**: the project, the declared state directories and `/tmp` are writable.
  Everything else is read-only (`ProtectSystem=strict`, `ProtectHome=read-only`),
  hidden locations cannot be read or reached, and `NoNewPrivileges` stops `sudo`. It
  covers every process of the session, in any harness.
- **Start**: `claude`, `opencode` and `pi` are wrappers around `agent-box run`. Claude Code's
  own sandbox is off.
- **Root rights**: `agent-box-root` has fixed subcommands behind one `NOPASSWD` rule.
  It takes the user from `SUDO_UID` and the policy from a file that root owns.
- **Grant**: `agent-box grant DIR` makes one more directory writable in a running box,
  until the box ends. Only the user can do it, outside the box.
- **Containers**: the container sockets are hidden, unless the user runs
  `agent-box containers on` for the project. **This weakens the boundary**: a container
  can mount and change any file of the user.
- **Memory**: all boxes are in one `agents.slice` with one ceiling.

`agent-box check`, run in a box, tests the boundary and the daily tools. The VM test
`nix build .#test-agent-box` also runs both harnesses, with a fake model server, and Docker.

We rejected these alternatives:

- **bubblewrap around the session**: a second directory needs a restart.
- **A systemd user service**: it cannot get a new mount while it runs.
- **Landlock**: a running process cannot get more rights.
- **A microVM**: it has its own journal and loopback, so debugging the machine and
  local services does not work.
- **A polkit rule in place of the root helper**: the caller would choose the unit's
  properties, `User=root` included.

The evidence is in `specs/030-agent-box/research.md`.

## Consequences

ADR 0004 gave these protections, and the box does not:

- **Pushing**: `bd` needs the user's main SSH agent, so an agent can technically push.
  The signing-only key of ADR 0004 was never switched on and is gone. The rule not to
  push stays an instruction, with an `ask` rule on `git push`.
- **Network**: there is no list of allowed hosts.
- **Editor**: the Emacs socket is reachable, and Emacs can run any code as the user.
- **Other processes**: a box shares process ids with the host. `/proc/<pid>/root` of an
  unboxed process of the user leads past the boundary, to hidden locations too.
- **Files that run later**: git hooks, `.envrc` and harness settings in the project are
  writable, and the user may run them outside the box.

`systemd-run --user` also starts a process outside the box, because the user manager's
socket stays reachable for `systemctl --user status`. We accept all of these under the
threat model. If prompt injection enters it, this ADR needs a new decision.

Other consequences:

- **Open exception: Rex tabs.** Claude in a Rex tab starts through `agent-box bypass`
  until its editor connection and take-up are tested in a box (T010 of the
  specification). Until then it has no boundary and no memory ceiling, only the
  permission rules. Since the process cap went (ADR 0003, amendment of 2026-12-30), its
  shell commands can also outlive it.
- An agent in a linked worktree can write the shared git directory but not the main
  checkout. To merge there, it needs a grant.
- A box does not start with the home directory, or a parent of it, as its project.
- Agents in agent-shell do not see unsaved changes in buffers, because writing files
  through Emacs would go past the box.
- OpenCode sessions do not share a server any more (`service.json`, `disabled`). The shared
  server ran the tools of all sessions, so the box of the first session, or none, held for
  all of them. `claude --bg` has the same design, so Claude Code's background sessions
  are off (`disableAgentView`).
- `~/.claude.json` is a link to `~/.claude/claude.json`. A program outside the box that
  replaces a single writable file takes the write access of every running box away, so
  state paths are directories only.
- A disk that is mounted while a box runs is writable in it.
- After a switch that renews secrets, an MCP server that starts in an old session finds
  no key. Restart the session.
