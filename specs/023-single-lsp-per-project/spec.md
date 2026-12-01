# Feature Specification: One Language Server per Project

**Feature Branch**: `023-single-lsp-per-project`

**Created**: 2026-12-01

**Status**: Draft

**Input**: User description: "My claude code setup now uses the lsp server from
my emacs session. However, it keeps launching new lsp sessions for the same
project causing lots of lsp sessions running. Make it so that it only launches
an lsp-server once for each project/worktree. It should naturally be allowed to
restart the lsp session if it needs so"

## User Scenarios & Testing *(mandatory)*

The user is the single owner of this workstation configuration. Their coding
agents do not run language servers of their own: code intelligence requests and
the format-after-edit step both go through the user's running editor session,
which starts a language server when a file needs one. "Project" below means one
checkout of a repository: the main checkout and each worktree count as separate
projects. "Server" means one running language server process of one kind (for
example the Nix server or the TypeScript server).

### User Story 1 - Agent work reuses the server a project already has (Priority: P1)

The user lets an agent work in a project for a whole session. The agent looks
up definitions, asks for diagnostics and edits dozens of files. The first file
of a given language starts that language's server for the project. Every later
file of that language in the same project attaches to the server that is
already running. At the end of the session the project has one server per
language it uses, not one per file, per request or per edit.

**Why this priority**: This is the reported problem. Servers that pile up use
memory and processor time until the editor is restarted, and the agents share
one memory ceiling with everything else they run.

**Independent Test**: In a project with no server running, have an agent make
code intelligence requests on, and edits to, at least ten different files of
one language. Count the running servers of that language for the project
afterwards: exactly one.

**Acceptance Scenarios**:

1. **Given** a project with no server running, **When** an agent makes its
   first request on a file in an LSP-enabled mode, **Then** one server of that
   file's language starts for the project.
2. **Given** a project with a running server for a language, **When** an agent
   makes a request on a different file of that language in the same project,
   **Then** the file attaches to the running server and no new server starts.
3. **Given** a project with a running server for a language, **When** an agent
   edits a file of that language and the format-after-edit step runs, **Then**
   the step uses the running server and no new server starts.
4. **Given** a file in a subdirectory that could itself be mistaken for a
   project (it has its own manifest or build file), **When** an agent makes a
   request on it, **Then** it attaches to the server of the checkout that
   contains it, unless the user's own editor configuration treats that
   subdirectory as a separate project.
5. **Given** a server that is still starting, **When** further requests for
   files of the same language and project arrive before it is ready, **Then**
   they wait for or are told to retry against that same server, and no second
   server starts.

---

### User Story 2 - The user and the agents share one server (Priority: P1)

The user has a project open in the editor with a server running, and starts an
agent in the same project. The agent's requests use the user's server. The
reverse also holds: when an agent started the server first and the user then
opens a file of that project, the user's file attaches to the server the agent
started. Two agent sessions in the same project share the one server as well.

**Why this priority**: Without it the count is still two or more per project
(one for the user, one per agent session), which is the same problem at a
smaller scale. It ships with Story 1 as the minimum useful change.

**Independent Test**: Open a file of a project in the editor and wait for its
server. Start two agent sessions in the project and have each make requests on
other files of the same language. Count the servers: still one.

**Acceptance Scenarios**:

1. **Given** the user has a server running for a project, **When** an agent
   makes a request on a file of that language in the project, **Then** the
   request is answered by the user's server and no new server starts.
2. **Given** an agent started the only server of a project, **When** the user
   opens a file of that language in the project, **Then** the file attaches to
   that server and no new server starts.
3. **Given** two agent sessions working in the same project, **When** both
   make requests on files of the same language, **Then** both are served by
   one server.

---

### User Story 3 - Each worktree keeps its own server (Priority: P2)

The user runs an agent in a worktree of a repository while the main checkout
is also open. Files in the worktree are served by a server that belongs to the
worktree, and files in the main checkout by a server that belongs to the main
checkout. The two never share: a definition looked up in the worktree resolves
to the worktree's copy of the code, not the main checkout's.

**Why this priority**: Agents work in worktrees routinely. Merging the two
into one server would give wrong answers, and that is worse than extra
servers. It ranks below Stories 1 and 2 because today's behaviour already
separates them; this story keeps that true while the count is brought down.

**Independent Test**: With a main checkout and one worktree of the same
repository, have agents make requests on several files of one language in
each. Count the servers: exactly two, one per checkout. Look up a symbol that
differs between the two and confirm each answer points into its own checkout.

**Acceptance Scenarios**:

1. **Given** a main checkout with a running server, **When** an agent makes
   its first request on a file in a worktree of the same repository, **Then**
   a separate server starts for the worktree.
2. **Given** servers running for both a main checkout and a worktree,
   **When** an agent asks for a definition in the worktree, **Then** the
   answer points to a file inside the worktree.
3. **Given** a worktree with a running server, **When** an agent makes
   requests on more files of that language in the worktree, **Then** no
   further server starts for the worktree.

---

### User Story 4 - A server can still be restarted (Priority: P2)

A server sometimes hangs, crashes, or needs to pick up a newly installed tool
or changed project settings. The agent can ask for the servers of a project to
be restarted, and the user can restart them from the editor as before. A
restart replaces the server: afterwards the project again has exactly one
server per language, and the old one is gone. A server that died on its own is
replaced by the next request that needs it.

**Why this priority**: The user asked for it explicitly. "Start once" must not
turn into "can never start again"; that would trade a resource problem for a
broken tool.

**Independent Test**: With one server running for a project, ask for a
restart. Confirm the server's process is a new one, the old process is gone,
and requests are answered again. Then kill the server's process from outside
and make a request: a replacement starts, and the count is one.

**Acceptance Scenarios**:

1. **Given** a project with a running server, **When** the agent asks for the
   project's servers to be restarted, **Then** the old server stops, a new one
   starts, and exactly one is running afterwards.
2. **Given** a project whose server crashed or was killed, **When** an agent
   makes a request on a file of that language, **Then** one replacement server
   starts.
3. **Given** a project whose server could not be started (for example its
   program is not installed), **When** an agent makes further requests,
   **Then** each reports the failure without starting anything, until a
   restart is asked for.
4. **Given** servers running for a main checkout and for a worktree, **When**
   a restart is asked for a file in the worktree, **Then** only the worktree's
   servers restart.

---

### User Story 5 - Servers from finished agent work go away (Priority: P1)

Agents, and the sub-agents they spawn, do much of their work in short-lived
worktrees. Each worktree is its own project and gets its own servers, which is
correct while the work runs. When the work is over nothing uses those servers
again, yet today they keep running until the editor is restarted. A server
that an agent caused to start, and that nobody has used for a while, is
stopped on its own. A server the user started, or one the user has a file
open against, is never stopped this way. If the stopped server is needed
again, the next request starts it as in Story 1.

**Why this priority**: Planning found this to be the main source of the
reported pile-up: 131 agent worktrees of one repository were each registered
as a project within five days, and none of their servers was ever stopped.
Removing duplicates alone (Stories 1 and 2) would leave most of them running.

**Independent Test**: Have an agent make requests in three worktrees, then
leave them alone past the idle period. Count the servers: none remain for the
three worktrees, and a server the user started in the main checkout is still
running.

**Acceptance Scenarios**:

1. **Given** a server that an agent caused to start and that no user file is
   attached to, **When** no agent request or edit has used it for the idle
   period, **Then** it is stopped.
2. **Given** a server the user started, **When** it is idle for any length of
   time, **Then** it keeps running.
3. **Given** a server an agent started and a file of that project the user has
   since opened, **When** the idle period passes, **Then** the server keeps
   running for as long as the user's file is open.
4. **Given** a server whose checkout directory has been deleted, **When** the
   next idle check runs, **Then** it is stopped without waiting for the idle
   period.
5. **Given** a server that was stopped for being idle, **When** an agent makes
   a request on a file of that project, **Then** one server starts again.

---

### Edge Cases

- A file outside any repository (a scratch file, a file under a temporary
  directory): no server is started for it on an agent's behalf, as today.
- One project that uses several languages: one server per language is
  expected and is not a duplicate.
- One file that legitimately uses two servers at once (for example a language
  server plus a linting server): both run, once each per project.
- Many requests arriving at the same moment for files that do not yet have a
  server: they result in one server, not one per request.
- A restart requested while the server is still starting: the result is one
  server, not two.
- A worktree that is deleted while its server runs: the server does not move
  to another checkout, and it is stopped at the next idle check.
- A server of a kind that serves several projects from one process: it counts
  once in total, each project is still answered from its own checkout, and it
  is stopped only when none of its projects needs it.
- The user picked a subdirectory as the project for a checkout (for example a
  backend directory) before any agent worked there: agent requests on files
  under that subdirectory use the user's server rather than starting another
  one for the checkout top.
- The same repository cloned twice to different directories: two projects,
  two servers.
- The editor session is restarted: all servers are gone, and the rules apply
  afresh from the first request.
- The user opens a project file by hand before any agent does, in a way that
  asks the user which project the file belongs to: the user's answer decides
  the project, and later agent requests follow it rather than guessing a
  different one.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: For each project and each kind of server, at most one server
  MUST be running at any time, however many files, requests, edits or agent
  sessions use it.
- **FR-002**: Before a server is started on an agent's behalf, the system MUST
  check whether the file's project already has a running or starting server of
  that kind, and attach the file to it instead of starting another.
- **FR-003**: The project a file belongs to MUST be determined the same way
  for every file in a checkout, so that two files of one checkout never
  resolve to different projects by accident. Nested manifests and build files
  MUST NOT on their own make a subdirectory a separate project.
- **FR-004**: Agent requests, the format-after-edit step and the user's own
  editing MUST all resolve a file to the same project and the same server.
- **FR-005**: A main checkout and each of its worktrees MUST be separate
  projects. A file MUST NOT be answered from another checkout's copy of the
  code, and a file in a worktree MUST NOT attach to a project of the checkout
  that contains the worktree's directory. Server kinds that serve several
  projects from one process may do so, keeping the projects apart.
- **FR-006**: The agent MUST be able to ask for the servers of a file's
  project to be restarted. A restart MUST stop the old server before or as the
  new one starts, and MUST leave at most one server of each kind running.
- **FR-007**: When a project's server has exited, the next request that needs
  it MUST start one replacement.
- **FR-008**: Requests that arrive while a server is starting MUST NOT start a
  second server; they MUST use the one that is starting, or be told to retry.
- **FR-009**: A failed start MUST be remembered for the project and reported
  on later requests without a new start attempt, until a restart is asked for.
- **FR-010**: Files outside any repository MUST NOT cause a server to be
  started on an agent's behalf.
- **FR-011**: A server the user started MUST NOT be stopped, replaced or
  reconfigured by an agent request other than an explicit restart.
- **FR-012**: The rule MUST hold for every LSP-enabled mode in the user's
  editor configuration, whichever of the editor's two language server clients
  that mode uses.
- **FR-013**: The behaviour that cannot be verified by evaluating the
  configuration MUST be covered by an automated regression test that fails
  when a second server is started for a project that already has one.

- **FR-014**: A server that an agent caused to start MUST be stopped once no
  agent request or edit has used it for the idle period, provided no file the
  user opened is attached to it. The idle period MUST be configurable, and
  MUST be possible to switch off.
- **FR-015**: A server the user started, or one the user has a file attached
  to, MUST NOT be stopped for being idle.
- **FR-016**: A server whose checkout directory no longer exists MUST be
  stopped at the next idle check, and its project MUST be forgotten.
- **FR-017**: Files that an agent request opened in the editor without the
  user seeing them MUST be closed again when their server is stopped for
  being idle, so that they do not keep the project alive.

### Key Entities

- **Project**: One checkout of a repository on disk, identified by its top
  directory. A worktree is its own project. Owns zero or one server per kind.
- **Server**: One running language server process of one kind, belonging to
  exactly one project. Has a state: starting, ready, failed or exited.
- **Server kind**: Which language server program it is. A project can have
  several kinds, and a file can use more than one.
- **Agent-started server**: A server whose start was caused by an agent
  request or the format-after-edit step. Only these are subject to the idle
  rule, and only while no user-opened file is attached.
- **Requester**: Whoever causes a file to need a server: the user in the
  editor, an agent's code intelligence request, or the format-after-edit step.
  All requesters of a project share its servers.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: After an agent session that touches 50 or more files of one
  language in one project, exactly one server of that language is running for
  the project.
- **SC-002**: With the user's editor and three agent sessions active in the
  same project, the number of servers for the project equals the number of
  server kinds the project uses.
- **SC-003**: With a main checkout and two worktrees in use, each has its own
  server, and no code lookup in one returns a location in another.
- **SC-004**: After a working day of agent use, the total number of running
  servers is no higher than the sum, over the projects used that day, of the
  server kinds each uses.
- **SC-005**: A requested restart ends with a working server within the time a
  first start takes today, and with no server left over from before it.
- **SC-007**: One hour after agent work in 20 worktrees has ended, no server
  that only that work used is still running.
- **SC-006**: Requests on a file whose project already has a ready server are
  answered without the delay of a server start.

## Assumptions

- "Project/worktree" in the request means a checkout: the top directory of a
  main checkout or of a worktree. Subprojects inside one checkout share the
  checkout's servers unless the user's editor configuration says otherwise.
- "Lots of sessions" means duplicate servers of the same kind for the same
  checkout. One server per language in a multi-language project is expected.
- Servers are shared between the user and the agents rather than kept apart.
  The alternative, a separate set for agents, would double the count.
- Stopping unneeded servers was first assumed out of scope. Planning showed
  it to be the main cause (see `research.md`, R1), so it is in scope for
  servers that agents started. Servers the user started keep today's
  lifetime.
- The idle period defaults to 15 minutes.
- Removing the worktrees themselves from disk is out of scope; that belongs
  to whoever created them.
- Servers live inside the user's editor session and end with it. Nothing has
  to survive an editor restart.
- The existing rule stays: agents start a server only for files in an
  LSP-enabled mode (see `GLOSSARY.md`), and never wait for one to start.
- The existing restart request the agent already has is kept and brought under
  the one-server rule; no new way to restart is needed.
- The causes were established during planning and are recorded in
  `research.md`.
