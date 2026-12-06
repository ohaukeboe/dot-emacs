# Contract: `claude-ui-emacsclient`

A shell command on the instance's machine, built with
`writeShellApplication`, installed when `agents.remoteSessions.enable` is on.

## Synopsis

```text
claude-ui-emacsclient [EMACSCLIENT-ARG...]
```

Runs `emacsclient` against the Emacs that owns the instance named in
`CLAUDE_REMOTE_SESSION`.

## Behaviour

1. `CLAUDE_REMOTE_SESSION` unset or empty: exit 3.
2. No record `<state>/$CLAUDE_REMOTE_SESSION.json`, `owner` null, or no server
   file: exit 3.
3. Otherwise `exec emacsclient -f <server file> "$@"`.

It adds no `-a`: a server that does not answer makes `emacsclient` fail with
its own exit code, which callers treat like 3.

## Exit codes

| Code  | Meaning                                              |
|-------|------------------------------------------------------|
| 0     | `emacsclient` succeeded                              |
| 3     | No owner: nothing was sent                           |
| other | `emacsclient`'s own failure (server gone, eval error) |

## Callers

**Commit gate** (`commit-gate.py`, mode `emacs`). With
`CLAUDE_REMOTE_SESSION` set, every call to Emacs becomes

```text
claude-ui-emacsclient --eval '(claude-remote-call "<id>" (quote <function>) <args>...)'
```

where the plain form was `(<function> <args>...)`. The reachability probe is
the same command with `--eval t`, with its 3 s limit. Exit 3 or any failure of
the probe gives `ask` with the reason "No Emacs holds this Claude instance for
the commit review." Without the variable the gate is unchanged.

**`EDITOR`** (`emacsEditor` in `workstation/home.nix`). With the variable
set: `claude-ui-emacsclient --tramp=<prefix> "$@"`, where `<prefix>` is read
from the record's owner entry when the owner is on another machine. On exit 3
it prints `No Emacs holds this Claude instance; cannot open an editor.` to
stderr and exits 1. Without the variable the wrapper is unchanged.

**Not callers**: the stdio MCP servers and format on edit. They keep the
default socket, the host Emacs (D1).

## Security

- The server file is `0600` in a `0700` directory.
- The agent sandbox hides `<state>` from Bash commands. The gate and the
  editor wrapper run as hooks or user programs, outside it, as they do today.
