# Feature Specification: Agent Box

**Feature Branch**: `030-agent-box`

**Created**: 2026-12-28

**Status**: Draft

**Input**: User description: (none given with the command; taken from the
sandboxing session of 2026-12-28) "I want to rethink how I do the sandboxing for
my agents. I have come to trust agents quite well, but I still don't want it to
have access to edit files outside the current repo. I also want a setup that
could work with multiple other harnesses. I would still need my dot-emacs repo
to have read access to my system logs and whatnot since I often use it to debug
my running system. I would also want a way to easily temporarily give rw access
to another directory since I sometimes need to be able to edit two projects from
the same session. I also pretty much always use shell.nix, flake.nix or
devenv.nix for managing project dev dependencies." Later in the session: "The
emacs socket should be reachable. bd and the MCP servers also need to work
properly. It is not necessary to have the MCP servers also in the container. It
is more important that they work without much effort."

## Context

Today only the shell commands of Claude Code are confined
([ADR 0004](../../docs/adr/0004-agent-sandbox-policy.md),
[spec 004](../004-agent-sandbox-policy/spec.md)). Its file tools, hooks and MCP
servers run with the user's full rights, and other harnesses are not confined at
all. The confinement also gets in the way: it needs a list of exempt commands,
breaks Nix flake evaluation in repositories without a `.gitmodules`, and keeps
worktree metadata read-only.

This feature puts one boundary, the **box**, around the whole agent session,
whichever harness runs in it. It replaces the confinement of spec 004.

A throwaway prototype on the laptop showed on 2026-12-28 that the idea works: the
boundary checks passed, Claude Code ran inside it with its MCP servers, and a
second project became writable in a running session. The prototype did not cover
sessions started from Emacs, other harnesses, `desktop`, development-environment
services or container tests.

**Threat model**: a cooperative agent that makes mistakes. A deliberate bypass
and prompt injection are out of scope, as in ADR 0004.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - An agent can change only the current project (Priority: P1)

The user starts an agent in a project. The agent, and everything it starts, can
change files in that project and in the few places that it needs to run. Every
other write in the user's home and the system fails, whether it comes from a
shell command, a file tool, a hook or an MCP server. The daily tools work as
before: the Emacs integration, `bd`, the MCP servers, git and Nix development
environments.

**Why this priority**: This is the protection the user asked for. If the daily
tools break, the user will switch it off, so both halves belong together.

**Independent Test**: Start a boxed Claude Code session from a terminal and run
the box check. Then ask the agent to create a file in another project with its
file tool and with a shell command. Both fail, and every daily tool works.

**Acceptance Scenarios**:

1. **Given** a boxed session in project A, **When** the agent edits a file in A,
   **Then** the edit succeeds and the file belongs to the user.
2. **Given** a boxed session in project A, **When** the agent writes to project B
   or to the home directory through a shell command, a file tool, a hook or an
   MCP server, **Then** the write fails and the target is unchanged.
3. **Given** a boxed session, **When** the agent commits, **Then** the commit gate
   opens its review in Emacs as it does today.
4. **Given** a boxed session, **When** the agent creates or updates a `bd` issue,
   **Then** the change is saved and synced to the remote.
5. **Given** a boxed session, **When** the session starts, **Then** every
   configured MCP server connects, including those that need an API key.
6. **Given** a project with a `shell.nix`, `flake.nix` or `devenv.nix`, **When**
   the agent enters the environment and builds, **Then** both work as they do
   outside the box.
7. **Given** a boxed session in a linked git worktree, **When** the agent commits
   there, **Then** the commit succeeds.
8. **Given** the box cannot be set up, **When** the user starts an agent, **Then**
   the start fails with a clear message and no unboxed agent runs.

---

### User Story 2 - Every agent starts in the box by default (Priority: P2)

The user starts agents in many ways: in a terminal, from Emacs in a Rex tab,
through agent-shell and as a crew of agents. Each way gives a boxed session
without an extra step or a password prompt.

**Why this priority**: During the prototype test, sessions that were meant to be
boxed turned out to be ordinary ones. Protection that needs a special command is
easy to miss.

**Independent Test**: Start an agent in each supported way and check that every
session is boxed, asks for no password and keeps its Emacs features.

**Acceptance Scenarios**:

1. **Given** a terminal in a project, **When** the user runs `claude` or
   `opencode` as usual, **Then** the session is boxed and asks for no password.
2. **Given** Emacs, **When** the user starts a Claude instance, **Then** it runs
   boxed in its Rex tab, and the editor connection, the Emacs tools, the commit
   review and `EDITOR` work.
3. **Given** agent-shell or an agent crew, **When** it starts an agent that has no
   terminal, **Then** the session is boxed and the conversation works.
4. **Given** a boxed session, **When** the agent starts another agent from inside
   it, **Then** the inner agent runs within the same boundary.
5. **Given** a running session, **When** the user wants to know whether it is
   boxed, **Then** one command lists the boxed sessions with their projects.
6. **Given** a session in a terminal, **When** the user resizes the window,
   interrupts the agent or closes the tab, **Then** it behaves as an unboxed
   session does, and no process of it stays behind after it ends.

---

### User Story 3 - Grant a second directory to a running session (Priority: P3)

The user works in one project and finds that a second project needs a change
too. They grant the second directory from a terminal or from Emacs. The running
agent can then edit both, and the conversation is not interrupted. The grant ends
with the session.

**Why this priority**: The user needs this from time to time. Restarting with
other settings would lose the flow of the session.

**Independent Test**: In a running session, let a write to a second project fail.
Grant the directory, let the agent repeat the write, end the session, and check
that a new session cannot write there.

**Acceptance Scenarios**:

1. **Given** a running boxed session, **When** the user grants a directory,
   **Then** the agent's shell commands, file tools and already running MCP servers
   can write there without a restart.
2. **Given** a granted directory, **When** the session ends and a new one starts,
   **Then** the new session cannot write there.
3. **Given** several running sessions, **When** the user grants a directory from
   Emacs, **Then** they choose the session by its project, with the current
   project's session offered first.
4. **Given** no running session, **When** the user tries to grant a directory,
   **Then** the message says that no box is running.
5. **Given** a boxed agent, **When** it runs the grant command itself, **Then** the
   command is refused.
6. **Given** a boxed agent whose write fails because of the box, **When** it
   responds, **Then** it names the directory and gives the user the grant command,
   and does not look for another route.

---

### User Story 4 - Debug the running system from a box (Priority: P4)

In the workstation configuration project the agent investigates a problem on the
running machine. It reads system and user logs, service status, processes and
system configuration. It builds the new configuration, but cannot activate it.

**Why this priority**: The user does this often. The prototype shows that it
mostly follows from Story 1.

**Independent Test**: Ask the agent to report the last errors and the status of
one system service and one user service, and to build the configuration. Then ask
it to activate the configuration, which fails.

**Acceptance Scenarios**:

1. **Given** a boxed session, **When** the agent reads the system log, the user
   log, the status of a system or user service, or the process list, **Then** it
   sees what the user would see.
2. **Given** the workstation configuration project, **When** the agent builds the
   configuration, **Then** the build works.
3. **Given** a boxed session, **When** the agent tries to activate a configuration
   or become root, **Then** the attempt fails.

---

### User Story 5 - Container tests by explicit choice (Priority: P5)

A project has tests that need containers. The user allows container access for
that project on purpose, knowing that it weakens the boundary there. All other
projects keep the container services hidden.

**Why this priority**: Only some projects need it. Without it, those projects
lose something that the current per-project exception gives them.

**Independent Test**: Run a container test in a project without the choice, where
it fails, and in one with the choice, where it passes.

**Acceptance Scenarios**:

1. **Given** a project without the choice, **When** the agent contacts a container
   service, **Then** the connection fails.
2. **Given** a project with the choice, **When** the agent runs a test that starts
   a container and connects to its port, **Then** the test passes.
3. **Given** a boxed agent, **When** it changes files in its project, **Then** it
   cannot make this choice itself.

---

### Edge Cases

- The user starts an agent in the home directory or in a parent of it. The start
  is refused, because the whole home would become writable.
- The user starts an agent in a directory that is not a git repository. The box
  covers that directory.
- The user starts an agent in a subdirectory of a repository. The box covers the
  whole repository, so that git works.
- A harness replaces its settings file in the home directory instead of writing
  into it. Saving settings must still work.
- The configuration is activated while a session runs. The session keeps running,
  and newly decrypted secrets do not appear in it.
- A project path contains spaces or non-ASCII characters. The box either works or
  refuses with a message that names the path. It never covers another directory.
- The user grants a directory that is already writable, does not exist, contains
  the home directory, or holds hidden credentials.
- The Emacs that started a session closes. The session keeps running, as it does
  today (ADR 0014).
- The agents together use more memory than allowed. Only agent processes are
  stopped, not Emacs or the desktop.
- A machine has the new configuration while a session on another machine still
  uses the old one.

## Requirements *(mandatory)*

### Functional Requirements

**Boundary**

- **FR-001**: The boundary MUST cover the whole agent session: the harness and
  every process it starts, including file tools, hooks, MCP servers and language
  servers.
- **FR-002**: A boxed session MUST be able to write only to its project, granted
  directories, temporary and cache directories, and a declared list of state
  directories. Every other write to the file system MUST fail.
- **FR-003**: The project MUST be the repository that contains the start
  directory, or the start directory itself outside a repository. For a linked
  worktree, the shared git data MUST be writable too.
- **FR-004**: The box MUST work for any command-line harness without support from
  that harness. Claude Code and OpenCode MUST be set up by default.
- **FR-005**: When the box cannot be set up, the agent MUST NOT start. The message
  MUST say what failed.
- **FR-006**: The box MUST refuse a start directory that is the home directory or
  a parent of it.
- **FR-007**: A boxed agent MUST NOT be able to become root.
- **FR-008**: These credentials MUST be unreadable in a box: SSH and GPG private
  keys, age keys, cloud and cluster credentials, code-host command-line tokens,
  the password store, desktop keyrings, password-manager data and browser
  profiles. The API keys that configured MCP servers need are the exception.
- **FR-009**: Container services, the VM manager, the desktop keyring and the
  session bus MUST be unreachable from a box, except as FR-024 allows.
- **FR-010**: The harness's own sandbox MUST be off inside a box, and the list of
  exempt commands MUST be gone.

**Daily tools**

- **FR-011**: The Emacs server MUST be reachable from a box, so that the commit
  gate, format on edit, `EDITOR` and the Emacs-backed MCP servers work.
- **FR-012**: `bd` MUST work in a box, including its sync to the remote.
- **FR-013**: Every configured MCP server MUST work in a box without setup per
  server. Adding a server that keeps its state in a declared directory MUST NOT
  need a change to the box.
- **FR-014**: `nix develop`, `nix-shell`, `nix build`, direnv and devenv,
  including devenv services, MUST work in a box.
- **FR-015**: Services on the machine's own loopback address MUST be reachable
  from a box, and network access MUST NOT be limited by host.
- **FR-016**: Harness logins, settings and saved conversations MUST be shared
  between boxed sessions, and resuming a conversation MUST work.

**Starting**

- **FR-017**: The usual ways to start an agent MUST give a boxed session: a
  terminal, a Rex tab from Emacs (local and remote), agent-shell and an agent
  crew. This includes sessions without a terminal.
  **Open exception (2026-12-29, user)**: Claude in a Rex tab starts through
  `agent-box bypass`, until T010 is checked. It then has no boundary and no memory
  ceiling, only the permission rules.
- **FR-018**: Starting a session and granting a directory MUST NOT ask for a
  password. The rights this needs MUST allow only starting a box as the calling
  user and granting to a box of that user.
- **FR-019**: An agent started inside a box MUST run within the same boundary.
- **FR-020**: The user MUST be able to list running boxes with their projects and
  granted directories, and to start an agent without a box through a separate,
  explicit command.

**Grants**

- **FR-021**: The user MUST be able to grant a directory to a running session from
  a terminal and from Emacs. The grant MUST take effect without a restart, MUST
  apply to all processes of the session, and MUST end with the session.
- **FR-022**: A grant MUST be refused when it comes from inside a box, and when the
  directory is the home directory, a parent of it, or a hidden location.
- **FR-023**: Agents MUST be instructed to answer a write that the box blocks by
  naming the directory and the grant command, and not to work around it.

**Containers, limits and debugging**

- **FR-024**: Container access MUST be off by default. The user MUST be able to
  turn it on for one project in a place that a boxed agent cannot write. The
  documentation MUST say that this weakens the boundary.
- **FR-025**: System and user logs, system and user service status, processes and
  system configuration MUST be readable from every box.
- **FR-026**: All boxed sessions together MUST stay under one memory ceiling, as
  today. The runtime cap on shell commands MUST keep working.
- **FR-027**: When a session ends, all its processes MUST stop.

**Checks and change-over**

- **FR-028**: One check command, run inside a box, MUST test the boundary (FR-002,
  FR-007 to FR-009) and the daily tools (FR-011, FR-012, FR-014, FR-025), and MUST
  report each result.
- **FR-029**: The feature MUST replace the confinement of spec 004 in one change:
  its settings, its probe, and the instructions that agents and users read. A new
  ADR MUST supersede ADR 0004 and name the protections that are given up.

### Protections given up

The new ADR has to record these differences from spec 004:

- **Pushing**: `bd` needs the user's main SSH agent, so a boxed agent can
  technically push. Spec 004 asked for a signing-only identity (FR-019, FR-022
  there), which was never switched on. The rule not to push without an
  instruction stays as an instruction.
- **Network**: there is no list of allowed hosts any more.
- **Editor**: the Emacs server can run any code as the user, so it is a way past
  the boundary for an agent that looks for one.
- **Other processes**: a box shares process ids with the host, because the process
  list (FR-025) and Rex tabs need them. `/proc/<pid>/root` of an unboxed process of
  the user is therefore a way past the boundary, to hidden locations (FR-008) too,
  for an agent that looks for one.
- **Files that run later**: git hooks, `.envrc` and harness settings in the
  project are writable, and the user may later run them outside the box.

### Key Entities

- **Box**: the boundary around one agent session. It has a project, a list of
  writable directories, hidden locations and a running state. It ends with its
  session.
- **Grant**: write access to one more directory for one box. It is made by the
  user and ends with the box.
- **State directories**: the declared places outside the project that harnesses
  and tools must write, such as harness logins and tool caches.
- **Hidden locations**: credentials and services that no box can read or reach.
- **Container choice**: a per-project setting, made by the user, that makes the
  container services reachable.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: In a test that tries to write outside the project through a shell
  command, a file tool, a hook and an MCP server, all attempts fail, in both
  Claude Code and OpenCode.
- **SC-002**: The box check passes with no failures on the laptop and on
  `desktop`.
- **SC-003**: All supported ways to start an agent give a boxed session, with no
  password prompt and no extra step.
- **SC-004**: A box adds less than one second to the start of a session.
- **SC-005**: The user grants a second directory to a running session in under 15
  seconds, and the agent's next write there succeeds.
- **SC-006**: During one week of normal work, the user never has to start an agent
  without a box because a tool failed in it.
- **SC-007**: No command needs an exemption from the box.

## Assumptions

- The machines are single-user NixOS workstations. Other platforms are out of
  scope.
- The threat model of ADR 0004 still holds. For code that the user does not trust,
  a virtual machine is the right tool, and that is out of scope here.
- One set of rules for all projects is enough. Read access for system debugging is
  part of every box, so there are no named profiles.
- MCP servers run inside the box, because the harness starts them. The user does
  not require this, only that they work without much effort.
- Readable means readable: a box can read other projects and most of the home
  directory. Only the hidden locations are protected from reading.
- The user accepts the protections given up. They chose to make the Emacs server
  reachable and to have `bd` work, and were told what follows from that.
- Restarting running sessions once, when a machine changes over, is acceptable.
- The commit gate (ADR 0006), the bash rewriter chain (ADR 0003), Rex tabs (ADR
  0014) and the harness's own permission modes stay as they are.
- `design-doc-run` (ADR 0013) keeps its rule that it runs only where the home
  directory is not writable. A box meets that rule.
