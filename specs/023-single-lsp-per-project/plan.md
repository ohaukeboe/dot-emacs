# Implementation Plan: One Language Server per Project

**Branch**: `023-single-lsp-per-project` | **Date**: 2026-12-01 | **Spec**: [spec.md](spec.md)

**Input**: Feature specification from `specs/023-single-lsp-per-project/spec.md`

## Summary

Agents reach language servers through the user's editor: the lsp-mcp tools
and the format-after-edit hook. Servers pile up for three reasons
([research.md](research.md), R1):

- servers started for short-lived agent worktrees are never stopped
  (131 worktree roots of one repository in the saved session);
- the agent's project root can differ from the one the user picked for the
  same checkout, which starts a second server of the same kind;
- the hook's eglot start bypasses eglot's own reuse.

The change is confined to two Elisp files and their ERT suites:

- **One root function** (`lsp-mcp-project-root`): checkout top first, then
  the user's session folder inside it, then a configured sub-project marker.
- **One start function** (`lsp-mcp-start-server`) for both clients and both
  callers, with per-project failed-start records and a pending table for
  eglot.
- **An idle reaper** that stops servers agents started once they are unused
  for 15 minutes, or at once when their checkout is gone, and never touches
  the user's.
- **Restart** scoped to the file's own project, refused while starting.

The spec was amended during planning: idle shutdown moved from "out of
scope" to User Story 5 (P1), because R1 shows it is the main cause.

## Technical Context

**Language/Version**: Emacs Lisp (Emacs 31.1, lexical binding); Nix for the
test derivations.

**Primary Dependencies**: lsp-mode 20261109.751 (built with plists), eglot as
shipped with Emacs 31.1 (soft dependency, must not be loaded by lsp-mcp),
mcp-server-lib.

**Storage**: none of its own. In-memory tables in the editor; lsp-mode's
`.lsp-session-v1` is only shrunk.

**Testing**: ERT, run as `nix build .#test-lsp-mcp -L` and
`nix build .#test-format-on-edit -L`; `nix flake check`; the manual checks
in [quickstart.md](quickstart.md).

**Target Platform**: the NixOS hosts in `machines/machines.nix`; one editor
daemon per user session.

**Project Type**: editor package inside a declarative workstation
configuration.

**Performance Goals**:

- Root resolution without a subprocess, well under 1 ms per call.
- A reaper tick under 10 ms with 200 session folders.
- No tool or hook step waits for a server (ADR 0009 stays true).

**Constraints**:

- Never prompt; never block the editor.
- Never stop, replace or reconfigure a server the user started (FR-011).
- lsp-mcp must still load without eglot.
- Private lsp-mode and eglot functions that are bound or advised are each
  pinned by a test, so an upstream rename fails the suite.

**Scale/Scope**: 2 Elisp files, 2 test files, GLOSSARY. About 250 lines of
Elisp and 20 tests. No new flake inputs, no Nix options.

No NEEDS CLARIFICATION remain: [research.md](research.md) resolves them.

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-checked after Phase 1 design.*

All gates pass.

- **I. Evaluation-time checks (pass)**: no Nix values are added. The two new
  settings are typed `defcustom`s. What evaluation cannot see is covered by
  ERT (FR-013), as Principle III requires for such fixes.
- **II. Determinism (pass)**: no new sources; the same Elisp on every
  machine.
- **III. Fast gate (pass)**: nothing is added to `checks.*`. The tests stay
  in the existing `packages.test-lsp-mcp` and
  `packages.test-format-on-edit`, whose comments already state the command.
- **IV. Single source of truth (pass)**: one root function and one start
  function replace two start paths. `lsp-mcp.el` is a hand-written package,
  not generated output; `config.org` is not touched. New terms go in
  `GLOSSARY.md`.
- **V. Toggleable modules (pass)**: no module added or forked. The reaper
  and the session-folder filter exist only while lsp-mcp is enabled, and
  `lsp-mcp-disable` removes both.
- **Docs parity (pass)**: `AGENTS.md` and `CLAUDE.md` need no change.

**Post-design re-check**: still passes. One point to watch, not a
violation: the feature binds `lsp--suggest-project-root` and filters
`lsp-find-session-folder`, both lsp-mode internals. Each has a test that
fails if the symbol is gone.

## Project Structure

### Documentation (this feature)

```text
specs/023-single-lsp-per-project/
├── plan.md              # this file
├── research.md          # Phase 0: causes R1, decisions R2-R7
├── data-model.md        # Phase 1: checkout, project, server states, records
├── quickstart.md        # Phase 1: build-time and post-deploy validation
├── contracts/
│   ├── server-lifecycle.md  # Elisp functions other code may call
│   └── mcp-tool-replies.md  # what the agent sees
├── checklists/requirements.md
└── tasks.md             # Phase 2 (/speckit-tasks), not created here
```

### Source Code (repository root)

```text
workstation/emacs/packages/lsp-mcp/
├── lsp-mcp.el           # project root; start-server; failed-start and
│                        #   pending tables; touch; idle reaper; session-folder
│                        #   filter; restart scoping; enable/disable wiring
└── lsp-mcp-test.el      # root vectors; one start for ten files; eglot
                         #   pending; per-project failure; restart; reaper
workstation/agents/
├── format-on-edit.el    # start through lsp-mcp-start-server; touch on format
└── format-on-edit-test.el  # start goes through the shared function
tests/lsp-mcp.nix        # unchanged unless the fake server needs coreutils
GLOSSARY.md              # Checkout, Agent-started server, Idle shutdown
```

**Structure Decision**: everything stays in `lsp-mcp.el`. It already owns
"start a headless server" for both callers, and a second file would split
one lifecycle across two places. `format-on-edit.el` keeps only its job
logic and calls in.

## Delivery order (for /speckit-tasks)

1. **Root function** (US1, US2, US3). Pure, no editor state; tests first.
2. **Start function** for lsp-mode, with the per-project failed-start
   record; switch the MCP tools and the hook to it (US1, US2).
3. **Session-folder filter** for the user's own opens (US3).
4. **eglot path** with the pending table (US1, FR-012).
5. **Restart** scoping and the "still starting" reply (US4).
6. **Idle reaper**, last-use tracking, agent-opened buffer cleanup, session
   pruning (US5).
7. GLOSSARY entries; quickstart run on one machine.

Steps 1 to 3 remove the duplicates; step 6 removes the volume. Either half
is useful alone.

## Risks

- **An lsp-mode update renames an internal.** Mitigation: the pinned tests;
  the fallback is today's behaviour for that one path.
- **Idle shutdown stops a server mid-use.** Only possible if a use does not
  refresh last-use. Mitigation: every tool goes through one helper that
  calls `lsp-mcp-touch`; a test asserts each registered tool does.
- **Multi-root servers.** Removing one folder must not stop a process other
  projects use. Mitigation: a test with a fake multi-root client and two
  roots.
- **User chose a root above the checkout** (for example `~/projects`). The
  filter then no longer matches it and lsp-mode asks again. Accepted: such
  a root is what FR-005 forbids for worktrees.
- **Process counts were inferred, not measured**, because the sandbox hides
  them. Mitigation: quickstart measures before and after on the real
  machine.
