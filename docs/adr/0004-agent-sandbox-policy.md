# ADR 0004 — Claude Code's built-in sandbox with a Nix-generated baseline

**Status:** Superseded by [ADR 0016](0016-agent-sessions-run-in-a-box.md)
(2026-12-29). Accepted 2026-10-08.

## Context

Claude Code runs in auto mode on these machines with the user's full
authority. Two of the user's group memberships, `docker` (with the rootful
`/run/docker.sock`) and `libvirtd`, are equivalent to root. The session D-Bus
serves gnome-keyring's `org.freedesktop.secrets`, sops-nix decrypts keys into
`~/.config/sops-nix/secrets`, and the main ssh-agent holds a key that both
signs commits and authenticates pushes.

The threat model is a cooperative agent deciding on its own to do something
the user did not ask for: restart a container, read a key while debugging,
apply the system configuration. Prompt injection and deliberate evasion are
out of scope. Under that model, controls that match command text, such as
permission rules and the auto mode classifier, are meaningful.

An earlier attempt turned the built-in sandbox on and was reverted. The note
in `workstation/agents/default.nix` said it "broke nix daemon access,
ssh-agent signing and nested sessions". The cause was Unix sockets. On Linux
the optional seccomp filter blocks every Unix socket, and per-path socket
allowlisting (`allowUnixSockets`) is macOS-only. The Nix daemon and ssh-agent
are both Unix sockets.

The alternatives were surveyed in
https://claude.ai/artifact/8D4UEUDdrqXyLTgvFdgapY: sandbox-runtime around the
whole process, ai-jail, jail.nix/nixpak, systemd-nspawn, microvm.nix, and a
separate Unix user. All of them confine more, including the file tools, hooks
and MCP servers. All of them would also break the Emacs integration, which
launches `claude` inside Emacs, and none of them provides an approval flow for
widening access.

## Decision

**Use Claude Code's built-in sandbox, configured from Nix, in three layers.**

1. **Sandbox baseline** (`agents.sandbox`, `workstation/agents/sandbox.nix`),
   rendered into the read-only user settings:
   - `allowAllUnixSockets = true`, so the Nix daemon and a signing agent work.
   - Dangerous sockets and credential paths are hidden by path as
     `credentials.files` denies, which no project scope can remove.
   - `allowUnsandboxedCommands = false`: no unconfined retry.
   - `failIfUnavailable = true`: no silent fallback when bwrap is missing.
   - Writes: shell commands may write only the project, `/tmp` and `~/.cache`.
     All of `~/.cache` is writable because many tools fail without their
     cache. This is an accepted risk: programs outside the sandbox run code
     from there (fish sources `~/.cache/fish/generated_completions`). Under
     the cooperative-agent threat model above, that risk is small.
   - `Read()` deny rules generated from the same credential list, because the
     Read tool runs outside the sandbox.
2. **Project policy**: per-project additions in `.claude/settings.local.json`.
   Shell commands cannot write it (sandbox protected path). The Edit tool can,
   but `ask` rules on both project settings files make every change a prompt
   the user approves, even in auto mode.
3. **Auto mode classifier**: unchanged. It covers actions outside the sandbox.

Commits are signed by a dedicated signing-only key in its own ssh-agent. The
main agent is hidden. The session bus is hidden. Inside the sandbox the process
cap uses `timeout` instead of `systemd-run`, because the user manager rejects
sandboxed callers. The sandbox's `--die-with-parent` and private PID namespace
already stop commands outliving their session.

## Consequences

- The file tools, hooks, MCP servers and LSP servers still run with full user
  rights. Read denies and the classifier cover accidental use only.
- Agent commands lose the process cap's per-command memory scope. The
  session's scope still bounds them. Daemons started with `nocap` die when
  their command returns.
- The sandbox masks a missing `.gitmodules`, which breaks Nix flake
  evaluation of git repos inside it (research R17).
- Whether masking a socket path blocks `connect()` is not documented. The
  `agent-sandbox-probe` command checks it in the real session, and research R3
  in `specs/004-agent-sandbox-policy/` records the fallback.
- Commands that need containers, such as Testcontainers test suites, are
  excluded per project (`excludedCommands`) rather than given a container
  socket. A socket would let every sandboxed command bind-mount credentials
  through the daemon. It would also not work: the sandbox's own network
  namespace cannot reach host-mapped container ports. The excluded command
  runs agent-written code with full user access, which this threat model
  accepts.
- `git worktree remove` and `git worktree prune` are excluded in every
  project (`agents.sandbox.excludedCommands`). Claude Code mounts
  `.git/worktrees` read-only, so inside the sandbox they leave stale worktree
  metadata behind, and no policy can lift a protected path. Both only delete
  worktree checkouts and their metadata. Permission allow rules in
  `workstation/agents/default.nix` let the agent run them, and delete the
  `worktree-*` branch, without asking, but only for its own worktrees under
  `.claude/worktrees/`. Each pattern is also listed with an `rtk ` prefix,
  because the rtk hook rewrites the command before the sandbox and the
  permission rules match it. The exclusion holds only for a plain call:
  Claude Code keeps a call sandboxed unless every command in it matches an
  entry, and always for a loop, `cd`, substitution or redirect. The rewriter
  chain lets a call through unchanged only if it is plain, or plain calls
  joined with `&&` that all match (ADR 0003). Agents are
  told to remove each worktree in its own call. `git branch -d` needs no
  exclusion: deleting a ref works in the sandbox.
- `git -C <dir> merge --ff-only` is excluded in every project. An agent in a
  worktree cannot write to the main checkout, so it could not merge there. An
  `allowWrite` would open the checkout to every command instead. Only the
  fast-forward form is excluded, which makes no commit. The pattern
  `git -C * merge --ff-only *` needs a wildcard for the path, so it also
  matches a call with extra git options, such as `-c core.hooksPath=…`, which
  can run a program outside the sandbox. This threat model accepts that. The
  rewriter chain does not let a `git commit` that matches it skip the commit
  gate. Permission rules still decide whether the merge asks.
- `bd` (beads) is excluded in every project (`agents.sandbox.excludedCommands`).
  It syncs issues to a Dolt remote on the project's git origin over ssh, and
  with `dolt.auto-push` every bd write pushes, so excluding only
  `bd dolt push`/`pull` would leave auto-push failing. It is the one bare tool
  name in the list: bd is a fixed program that runs no agent-written code,
  and the agent can push issue data, not code, through it. Once
  `agents.sandbox.signing` is on, `SSH_AUTH_SOCK` names the signing agent for
  every command Claude Code starts, so bd will need the main agent's socket
  passed to it again.
- `agent-workspace give`, `send` and `status` are excluded in every project,
  so that a crew's agents can message each other through Emacs and its lead can
  hand out issues. `give` takes an issue id and an agent name, no command.
  Emacs refuses it from a crew agent whose role does not lead, but takes a
  session outside the crew for the user's own shell. The
  Emacs socket itself stays hidden, because it evaluates any Lisp. The other
  operations stay sandboxed: `monitor add` takes a shell command, which Emacs
  would run with the user's full access.
- If prompt injection enters the threat model, this ADR is superseded by a
  whole-process boundary.
- Supersedes the "Keep the Claude Code sandbox off" comment in
  `workstation/agents/default.nix`.

## Amendment (2026-10-23): an unsandboxed hook reaches Emacs

The Emacs server socket stays hidden from sandboxed commands. The commit gate
(ADR 0006) reaches Emacs anyway, because Claude Code runs command hooks
outside the sandbox. It is a fixed program that decides only commits, and
it opens a review the user must finish. It is not a path for agent-written
elisp.
