# Tasks: Agent Box

**Input**: Design documents from `/specs/030-agent-box/`

**Prerequisites**: [plan.md](plan.md), [spec.md](spec.md), [research.md](research.md)

**Tests**: Included. The plan names a VM test, and FR-028 asks for a check command.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: can run in parallel (other files, no open dependency).
- **[Story]**: the user story that the task serves.
- **(user)**: needs `nixos-rebuild switch`, a live session or `desktop`. An agent
  prepares it, and the user does it.
- `git add` a new file before each Nix build. Stage only; the user decides on commits.

## Phase 1: Setup

- [X] T001 Create `modules/agent-box/default.nix` with `modules.agent-box.enable`,
  `memoryMax` (`60%`) and `swapMax` (`25%`) as typed options, default off. Import it in
  `modules/default.nix`.
- [X] T002 [P] Create `tests/agent-box.nix`, a NixOS VM test with two normal users and a
  git project, and add it to `flake.nix` as `packages.test-agent-box`, next to
  `test-disk-layout`.

## Phase 2: Foundational (blocks all stories)

**Goal**: A box can start and stop safely, and the two riskiest start paths are proven.
The wrappers stay off and the old sandbox stays on.

- [X] T003 Write the refusal tests for the helper in `tests/agent-box.nix` first: uid 0, a
  bad unit name, another user's box, the home directory and its parents, a symlink to
  the home directory, a path with a space or `%`, an `ENVFILE` of another user or
  outside the runtime directory, and an attempt to pass a systemd property.
- [X] T004 Write `scripts/agent-box-root.sh` with `start MODE UNIT PROJECT CWD ENVFILE --
  CMD` and `stop UNIT`, with every rule in plan.md "`agent-box-root`" and the unit
  properties of R1 and R8. It writes `/run/agent-box/<unit>.json`, and `ExecStopPost`
  removes it. The path policy comes from a root-owned file that T006 makes, never from
  the caller.
- [X] T005 Write `scripts/agent-box.sh` with `run`, `list [--json]`, `stop` and `bypass`:
  project from the git top level, shared git directory for a linked worktree (FR-003),
  0600 environment file (R7), `--pty` with a terminal, `--pipe --wait` and a signal trap
  without one (R4, R5), direct execution inside a box (R6). Remove
  `DBUS_SESSION_BUS_ADDRESS` and set `GIT_SSH_COMMAND` as in R8. Messages go to standard
  error. A failed start never runs `CMD` (FR-005).
- [X] T006 In `modules/agent-box/default.nix`, package both scripts with
  `writeShellApplication`, add the `NOPASSWD` rule for
  `/run/current-system/sw/bin/agent-box-root` (pattern: `modules/gaming/bench`), the
  system-level `agents.slice` with the limits of T001, and the root-owned policy file.
- [X] T007 Create `workstation/agents/box.nix` with `agents.box.enable`, `statePaths`,
  `hiddenPaths`, `containerPaths`, `secretFiles` and `harnesses` as typed options, and
  the three assertions in plan.md "Nix options". Compute `secretFiles` from
  `programs.mcp.servers.*.env.*.file` plus the Nix GitHub token. Create the state
  directories at login. Hand the policy to T006's file. Import it in
  `workstation/agents/default.nix`. Do not wrap a harness yet.
- [X] T008 Turn the module on in `common/nixos-default.nix`. The old sandbox stays.
- [X] T009 Extend `tests/agent-box.nix`: only the project and state paths are writable, a
  linked worktree can commit, `sudo` fails, listed secrets are readable and others do
  not exist, `list` shows the box, exit code 7 passes through, TERM, INT and HUP end a
  box with and without a terminal, and no process or record stays. Run
  `nix build .#test-agent-box -L`.
- [ ] T010 (user) V1: switch the laptop, start Claude in a Rex tab with `agent-box run`
  around the launcher of `workstation/emacs/packages/claude-remote.el`, and check the
  editor connection, `EDITOR`, the commit review and take-up from a second Emacs. Check
  that the record in `$XDG_STATE_HOME/claude-rex/` is written. Record the result in
  `specs/030-agent-box/research.md`.
- [X] T011 (user) V2: run agent-shell with a boxed `claude`, then cancel a turn and quit.
  `agent-box list` must be empty afterwards. Record the result in
  `specs/030-agent-box/research.md`.

**Checkpoint**: Stop here if V1 or V2 fails. Use the fallback in research.md "Verify
first" and correct plan.md before the next phase.

## Phase 3: User Story 1 - An agent can change only the current project (P1) MVP

**Goal**: `agent-box run -- claude` gives the full boundary, and the daily tools work.

**Independent test**: Run `agent-box run -- agent-box check`. Then ask a boxed Claude to
create a file in another project with its file tool and with the shell. Both fail.

- [X] T012 [US1] Add `check` to `scripts/agent-box.sh`: one pass or fail line per item of
  FR-028, and exit 1 if one fails. Start from the prototype in
  `~/.cache/agent-box/agent-box` and the probe in `workstation/agents/sandbox.nix`. It
  refuses to run outside a box.
- [X] T013 [US1] Complete the lists in `workstation/agents/box.nix`: state paths for Claude
  Code, OpenCode, `bd`, the MCP servers, direnv, devenv and Nix; hidden paths from
  `workstation/agents/sandbox.nix`, without the Emacs socket, the sops secrets and
  `~/.ssh` (plan.md "Nix options").
- [X] T014 [P] [US1] In `workstation/agents/process-cap.nix` and `process-cap-docs.md`, use
  the `timeout` branch in a box, and detect the box through `/proc/self/cgroup` (R11).
- [X] T015 [US1] Run `agent-box check` as a step in `tests/agent-box.nix`, for the items
  that a VM can have.
- [X] T016 [US1] (user) On the laptop, check acceptance scenarios 1 to 8 of story 1 with
  Claude Code: file tool, shell, hook and MCP server writes, the commit gate, `bd` sync,
  all MCP servers, a linked worktree. Include V4: `devenv up` and direnv. Add missing
  paths to `workstation/agents/box.nix`, and the V4 result to research.md.

**Checkpoint**: The boundary is usable by hand. The old sandbox is still on.

## Phase 4: User Story 2 - Every agent starts in the box by default (P2)

**Goal**: Each usual way to start an agent gives a box, and the old sandbox is gone.

**Independent test**: Start an agent in each way of FR-017. `agent-box list` shows each
one, and no start asks for a password.

- [X] T017 [US2] Wrap `claude` and `opencode` in `workstation/agents/box.nix` through
  `agents.box.harnesses`, and connect the wrapper in `workstation/agents/default.nix`
  where `memory-cap.nix` sets `programs.claude-code.package` today. The wrapper runs the
  real program inside a box.
- [X] T018 [P] [US2] In `workstation/emacs/packages/claude-remote.el`, make
  `claude-remote--launch-command` put `agent-box bypass --` in front, for local and
  remote instances: an open exception to FR-017. When T010 passes, change it to
  `agent-box run --project DIR --`. Cover both in `claude-remote-test.el`. Run
  `nix build .#test-claude-remote -L`.
- [X] T019 [P] [US2] In `workstation/emacs/config.org`, set
  `agent-shell-text-file-capabilities` to `nil` with the reason (R10), and rewrite the
  text that names the old sandbox: the `executeCode` instructions, the agent-workspace
  section and the design document section.
- [X] T020 [P] [US2] Correct the messages and comments for the box in
  `workstation/home.nix` (agent-workspace) and
  `workstation/emacs/packages/design-doc.el`. The home-directory probe there stays
  (ADR 0013). Update `design-doc-test.el` if a message is tested.
- [X] T021 [US2] Remove `workstation/agents/sandbox.nix`, `memory-cap.nix` and
  `memory-cap-docs.md` with their imports. In `workstation/agents/default.nix`, remove
  the `excludedCommands` code of the rewriter chain and the sandbox comments. Set the
  Claude Code sandbox to off (FR-010). Keep the permission deny rules that do not depend
  on the sandbox. Do this after T011, T016 and T017.
- [X] T022 [P] [US2] Remove the exclusion cases from `tests/rewriter-chain.nix`. Run
  `nix build .#test-rewriter-chain -L`. Needs T021.
- [X] T023 [P] [US2] Remove the unused signing agent and key from `workstation/ssh.nix` and
  `workstation/sops.nix`, together with each use of `agents.sandbox`. Needs T021.
- [X] T024 [P] [US2] Remove what only the old sandbox needed from
  `workstation/agents/remote-sessions.nix`, `rtk.nix`, `design-doc.nix`,
  `commit-gate.nix` and `packages/claude-ide-proxy.nix`. Most of it is comments. Needs
  T021.
- [X] T025 [US2] (user) Remove the `sandbox` key from `.claude/settings.local.json` here
  and in the other projects that have one.
- [X] T026 [US2] Find leftovers: `grep -rn "agents.sandbox\|excludedCommands\|memory-cap"
  workstation modules common tests flake.nix` gives nothing. Build both machines and
  `nix flake check`.
- [X] T027 [US2] (user) Switch the laptop. Start a terminal session, a local Rex tab,
  agent-shell and a crew. Check scenarios 1 to 6 of story 2, and V3: OpenCode saves and
  resumes a session. Time ten starts for SC-004. Record V3 in research.md.

**Checkpoint**: The laptop uses only the box.

## Phase 5: User Story 3 - Grant a second directory to a running session (P3)

**Goal**: One command makes a second directory writable without a restart.

**Independent test**: A write to a second project fails, the user grants it, the same
write passes, and a new session cannot write there.

- [X] T028 [US3] Add grant tests to `tests/agent-box.nix` first: the directory becomes
  writable for a process that already runs, a sibling does not, the grant is gone in the
  next box, and these are refused: the home directory, a parent of it, a directory that
  is, contains or lies in a hidden path, a missing directory, another user's box, and a
  grant from inside a box.
- [X] T029 [US3] Add `grant UNIT DIR` to `scripts/agent-box-root.sh` with `systemctl bind`
  (R2), and add the grant to the record.
- [X] T030 [US3] Add `grant DIR [UNIT]` to `scripts/agent-box.sh`. Without `UNIT` it needs
  exactly one box; with none it says that no box is running and how to start one. Show
  grants in `list`. Run `nix build .#test-agent-box -L`.
- [X] T031 [P] [US3] Add `agent-box-grant` on `C-c l g` in `workstation/emacs/config.org`:
  choose a box from `agent-box list --json` with the current project's first, ask for a
  directory, run on the machine of `default-directory`, and name `/add-dir` for Claude
  Code. Needs the `list --json` format of T005.
- [X] T032 [P] [US3] Write `workstation/agents/box-docs.md` for agents: what a box is, how
  to answer a blocked write (name the directory and `agent-box grant DIR`, do not work
  around it), the memory ceiling and how to read an OOM kill. Use it for both harnesses
  in `workstation/agents/box.nix`, and remove the sandbox section from
  `workstation/agents/agents-global.md`.
- [X] T033 [US3] (user) Check scenarios 1 to 6 of story 3 from a terminal and from Emacs,
  with an MCP server that already runs. Time one grant for SC-005.

## Phase 6: User Story 4 - Debug the running system from a box (P4)

**Goal**: Logs, status and builds work in a box, and activation does not.

**Independent test**: `agent-box check` passes its debugging items, and
`nixos-rebuild switch` fails in a box.

- [X] T034 [US4] Make sure `check` in `scripts/agent-box.sh` and `tests/agent-box.nix`
  cover the system journal, the user journal, `systemctl status`, `systemctl --user
  status` and the process list.
- [X] T035 [US4] (user) In a boxed session in this repository, read both logs, build the
  configuration, and confirm that activation fails.

## Phase 7: User Story 5 - Container tests by explicit choice (P5)

**Goal**: Only projects that the user listed can reach the container services.

**Independent test**: A container test fails without the choice and passes with it.

- [X] T036 [US5] Add `containers on|off [DIR]` to `scripts/agent-box.sh`. It edits
  `~/.config/agent-box/containers` and fails inside a box (R13).
- [X] T037 [US5] In `scripts/agent-box-root.sh`, leave `containerPaths` visible for a
  listed project. Read the list as the calling user and compare full paths.
- [X] T038 [US5] Test in `tests/agent-box.nix`: the socket is hidden by default and
  visible for a listed project, a project with the same prefix stays hidden, and a box
  cannot write the list.
- [X] T039 [US5] (user) V5: run a Testcontainers test with and without the choice. Record
  the result in research.md.

## Phase 8: Polish and change-over

- [X] T040 [P] Write `docs/adr/0016-agent-sessions-run-in-a-box.md`. It supersedes ADR
  0004 and lists the five "Protections given up" of spec.md, `/proc/<pid>/root` among
  them, and the `systemd-run --user` route (R12). First check the highest ADR number on all branches.
- [X] T041 [P] Mark ADR 0004 as superseded. Amend `docs/adr/0003-*.md` (no exclusions),
  `0006-*.md` (the Emacs socket is reachable), `0013-*.md` (the box is the sandbox) and
  `0014-*.md` (the state directory).
- [X] T042 [P] Replace the sandbox terms in `GLOSSARY.md` with box, grant, state
  directories, hidden locations and container choice.
- [X] T043 Replace the sandbox text in `CLAUDE.md` and `AGENTS.md` in the same change, and
  say there that container access weakens the boundary (FR-024).
- [X] T044 [P] Correct the sandbox text in `docs/design-documents.md`,
  `workstation/agents/skills/design-document/`, `workstation/agents/skills/flow-map/`,
  `.claude/skills/verify-emacs-look/` and `.claude/skills/verify-quickshell/`.
- [X] T045 Run `nix fmt`, revert unrelated changes, then run `nix flake check`, both
  machine builds, `test-agent-box`, `test-claude-remote` and `test-rewriter-chain`.
- [ ] T046 (user) Switch the laptop and `desktop` on the same day. Run `agent-box run --
  agent-box check` on both (SC-002), and start a remote Rex tab from the laptop.
- [ ] T047 (user) Do the final checks in plan.md, with the four write attempts of SC-001 in
  both Claude Code and OpenCode.
- [ ] T048 (user) After one week, check SC-006 and SC-007: note each use of
  `agent-box bypass` and its cause. Then delete `~/.cache/agent-box/`.

## Dependencies

- Phase 1, then Phase 2, then the stories. T011 gates everything after it. T010 was put
  off (2026-12-29) and gates only the change of Rex tabs to `agent-box run`.
- **US1** needs Phase 2 only.
- **US2** needs US1, because T021 removes the old protection.
- **US3**, **US4** and **US5** need US1 and not each other. They can come before US2, but
  they share `scripts/agent-box.sh` and `tests/agent-box.nix`, so do them one by one.
- T032 describes the state after T021, so switch to both together.
- Phase 8 needs all stories. T043 follows T040 to T042.

## Parallel examples

- **Setup**: T001 and T002.
- **US1**: T013 and T014.
- **US2**: T018, T019 and T020. After T021: T022, T023 and T024.
- **US3**: T031 and T032, while T028 to T030 run in order.
- **US4, US5**: none; the tasks share files.
- **Polish**: T040, T041, T042 and T044.

## Implementation strategy

**MVP**: Phases 1 to 3. The user can start a boxed session by hand, and nothing that works
today changes. Stop there and use it before Phase 4.

**After that**: Phase 4 is the change-over on the laptop. Phases 5 to 7 add one ability
each. FR-029 asks for one change, so Phases 4 and 8 go to `main` together, and a machine
does not switch from `main` in between.

**Going back**: Switch to the previous system generation.

**Tracking**: Tickets are in beads under the epic `dot-emacs-xro`, one for each task, with the `T0NN`
ids in their titles. Tick the line here when a ticket closes.
