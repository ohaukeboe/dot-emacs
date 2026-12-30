# ADR 0003 — One ordered rewriter chain for agent Bash commands

**Status:** Accepted (2026-09-23)

## Context

Two things in this configuration want to rewrite the shell commands an agent
runs before they execute:

- `rtk` rewrites them to save tokens (`git status` → `rtk git status`), through a
  `PreToolUse` hook on the `Bash` matcher.
- The process cap (`dot-emacs-k6c`) wraps them in a transient systemd scope with
  a runtime limit, so a hang is killed instead of surviving its session.

The obvious shape — each module registering its own `PreToolUse` hook — does not
work. The Claude Code hooks documentation states that "All matching hooks run in
parallel", and says nothing about what happens when two of them return
`hookSpecificOutput.updatedInput`. Two independent rewriters of the same command
therefore race, and one of the two rewrites is lost nondeterministically. A cap
that applies to nine commands in ten is not a cap.

A second problem surfaced while designing the cap. Any rewrite moves a command's
first token off position 0: `git commit -m x` becomes `rtk git commit -m x`, and
a capped command becomes `agent-process-cap run fg <base64>`. This repository
sets `permissions.ask` rules like `Bash(git commit:*)` precisely to give the
`CLAUDE.md` git rule teeth. The documentation says PreToolUse hooks "run before
the permission prompt" and that "Claude Code evaluates deny and ask rules
regardless of what a PreToolUse hook returns", but never states whether those
rules are matched against the original input or against a hook's `updatedInput`.
Establishing which would require triggering real permission prompts.

Note that this exposure predates the cap: `rtk hook check "git commit -m x"`
already yields `rtk git commit -m x` today.

## Decision

**One `PreToolUse` hook on the `Bash` matcher, running an ordered chain of
stages.** Modules register a stage in `agents.bashRewriters` with an `order` and
an `executable`; no module adds a Bash `PreToolUse` hook of its own.
`workstation/agents/default.nix` sorts by order and renders the single hook.

- `rtk` is the stage at order 50.
- The process cap is the stage at order 90, asserted to be last, because it
  consumes the final command text into a base64 payload.
- Equal orders are an evaluation error: they would reintroduce exactly the
  nondeterminism this decision removes.

**The chain re-asserts the sensitive command prefixes itself.** It matches the
**original** command text against `agents.sensitiveBashPrefixes` and returns
`permissionDecision: "ask"` when one hits. That list is also what renders the
harness's own `permissions.ask` Bash rules, so there is one definition. The
outcome is then the same whichever input the harness matches its rules against;
the worst case is one prompt instead of a silently weakened rule.

**Stages are pure text transformations.** A stage reads the payload on stdin and
prints either nothing (no change) or a `hookSpecificOutput` carrying
`updatedInput`. Empty output means unchanged — the convention `rtk` already
uses. A stage must not execute the command, touch the filesystem, or depend on
the working directory.

**The chain fails open.** A stage that exits non-zero, prints nothing, or prints
output without an `updatedInput` leaves the command text as it was. The chain
always exits 0, because exit 2 from a `PreToolUse` hook blocks the tool call:
breaking every Bash command is a worse outage than any leak it would prevent.

## Consequences

- Adding a rewriter is now a two-line contribution to `agents.bashRewriters`,
  and its position relative to every other rewriter is explicit and asserted.
- The order is a real constraint, not a preference. A stage placed after the cap
  would rewrite text that is already inside the base64 payload and would have no
  effect on what runs.
- Rewritten sensitive commands keep prompting regardless of how the harness
  matches its rules, which also closes the pre-existing `rtk` exposure.
- The chain is one more process per Bash call. Measured cost is milliseconds
  against a documented 600 s hook timeout.
- The stage contract is ours, not upstream's. If Claude Code ever documents
  deterministic composition of parallel `updatedInput` hooks, this indirection
  could be dropped — but not before, and the stage contract would still be the
  cheaper way to order two rewrites.

## Amendment (2026-10-09): sandbox-excluded commands bypass the chain

Claude Code matches `sandbox.excludedCommands` against the command text after
`PreToolUse` hooks have rewritten it. A command wrapped by the chain, for
example as `agent-process-cap run fg <base64>`, never matched a project's
exclusion and stayed sandboxed (`specs/004-agent-sandbox-policy/research.md`
R16). The chain now reads `sandbox.excludedCommands` from the user settings and
the project's `.claude/settings.json` and `.claude/settings.local.json`. A plain
call that matches one passes through unchanged: no rtk, no process cap. Calls
with redirects, pipes, `cd`, substitutions or chaining are never treated as
excluded, because Claude Code keeps those sandboxed anyway. The cost is that
excluded commands run uncapped, outside the sandbox's PID-namespace cleanup.
See `docs/adr/0004-agent-sandbox-policy.md`.

## Amendment (2026-12-28): `&&` chains of excluded commands bypass it too

Claude Code takes a call out of the sandbox when its entries cover every
command in it, but the chain rewrote every chained call, so
`bd update … && agent-workspace give …` stayed sandboxed and `bd` failed on a
read-only `.beads`. A call now also passes through unchanged when `&&` joins
plain calls that each match an entry. One part that does not match keeps the
whole call in the chain, and so does a `git commit`, which the commit gate
must judge. `nix build .#test-rewriter-chain` tests the matcher.

## Amendment (2026-10-23): the chain owns the commit decision

The open question above is settled: Claude Code matches permission rules
against the hook's `updatedInput`, so the static `Bash(git commit:*)` rule
never matches a command the chain rewrote. The chain now calls the commit
gate on the original text of any `git commit` and emits the gate's
`allow`, `ask` or `deny` decision in place of the generic re-assertion. Unlike
the stages, the gate fails closed: no decision means `ask`. The separate
`commit-guard` hook is folded into the gate. See
`docs/adr/0006-agent-commit-gate.md`.

## Amendment (2026-12-29): no exclusions

The agent box (ADR 0016) replaced Claude Code's sandbox, so no command has to
reach it unchanged any more. The code of the amendments of 2026-10-09 and
2026-12-28 is gone, and every Bash call goes through all stages.
`nix build .#test-rewriter-chain` now tests the deployed chain itself.

## Amendment (2026-12-30): no process cap

The process cap is gone. The agent box (ADR 0016) holds the memory ceiling and ends
every process of a session with it, so an orphan cannot outlive its session. No limit
stops a command that hangs while its session is open. `rtk` is the only stage left. The
chain stays, because it also carries the commit gate and the sensitive prefixes.
