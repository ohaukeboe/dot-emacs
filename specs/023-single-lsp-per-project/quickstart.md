# Quickstart: verifying One Language Server per Project

See [contracts/](contracts/) for exact replies and
[data-model.md](data-model.md) for the terms.

## Build-time

```bash
nix fmt
nix flake check
nix build .#test-lsp-mcp -L
nix build .#test-format-on-edit -L
nix build '.#homeConfigurations."oskar@x86_64-linux".activationPackage'
```

Expected: all succeed. The two ERT suites cover FR-001 to FR-010, FR-012 and
FR-014 to FR-017 with stubbed servers.

## After deploy

Restart the editor once. That drops the servers left over from before.

Count servers from a normal terminal (not from an agent: its sandbox hides
the process list). Replace `nixd` by the server of the language under test.

```bash
pgrep -af nixd | wc -l
```

Inside the editor, `M-x lsp-describe-session` shows roots and their servers.

### US1: reuse within a project

1. In a repository with no server running, start an agent and ask it for
   diagnostics on ten different `.nix` files, then to edit two of them.
2. Expected: the count is 1. `lsp-describe-session` shows one root.

### US2: shared with the user

1. Open a file of `folindra/backend` yourself and wait for the server.
2. Ask an agent in `folindra` for a definition in another backend file.
3. Expected: the count for that server kind is unchanged, and the session
   shows the file under `folindra/backend`, not a new server under
   `folindra`.

### US3: worktrees stay apart

1. Start an agent in a worktree of the same repository; ask for a definition
   of a symbol that exists in both checkouts.
2. Expected: the answer's path is inside the worktree. The session shows the
   worktree as its own root.
3. Open a file of that worktree yourself. Expected: it does not attach to the
   main checkout's root.

### US4: restart

1. Note the server's pid, ask the agent to call `lsp-restart-workspace`.
2. Expected: reply `Restarted: ...`, a new pid, the old pid gone, count 1.
3. `kill` the server, then ask the agent for diagnostics. Expected:
   "starting; retry", then an answer; count 1.

### US5: idle shutdown

1. For a quick check set the period down:
   `M-: (setq lsp-mcp-idle-shutdown-seconds 120)`.
2. Have agents make requests in three worktrees, then stop.
3. Expected after about three minutes: no server remains for the three
   worktrees, their roots are gone from `lsp-describe-session`, and a server
   you started yourself is still running.
4. Open a file in a fourth agent-used project before the period ends.
   Expected: that server stays for as long as the file is open.
5. Set the period back to 900.

### Scratch files

1. Ask an agent for diagnostics on a `.py` file under `/tmp`.
2. Expected: the "not inside a repository" reply and no new server.

## Leftovers this feature does not remove

Old worktrees stay on disk and in the saved session until removed:

```bash
git -C ~/projects/folindra worktree list | wc -l
```
