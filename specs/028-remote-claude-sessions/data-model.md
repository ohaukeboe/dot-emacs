# Data Model: Remote Claude Sessions

All state that must outlive an Emacs is in files on the **instance's machine**
(the machine Claude runs on). Formats are in
[contracts/instance-files.md](contracts/instance-files.md). State in Emacs is
derived from them and may be lost at any time.

## Entities

### Instance record

One per Claude instance. File `<state>/<session-id>.json`, where `<state>` is
`agents.remoteSessions.stateDir` on the instance's machine (`$XDG_STATE_HOME/claude-rex`),
which Emacs reads from `~/.config/claude-rex/state-dir` there, falling back to
`$XDG_STATE_HOME/claude-rex` (or `~/.local/state/claude-rex`) without that file.

| Field             | Type    | Meaning                                         |
|-------------------|---------|-------------------------------------------------|
| `version`         | integer | Format version, 1                               |
| `sessionId`       | string  | claude-code-ide's session id; the file's name   |
| `name`            | string  | Instance name, or null for the unnamed one      |
| `projectDir`      | string  | Project directory, in the machine's own form    |
| `rexSession`      | string  | Id of the Rex session holding the tab           |
| `rexBlock`        | string  | Id of the block running Claude                  |
| `idePort`         | port    | Fixed port of the IDE connection (the proxy)    |
| `ideUpstreamPort` | port    | Fixed port of the owner's IDE server            |
| `toolsPort`       | port    | Fixed port of the tools server                  |
| `emacsServerPort` | port    | Fixed port of the owner's Emacs server          |
| `owner`           | object  | The owner, or null when released                |
| `tunnelBlocks`    | array   | Ids of the owner's tunnel blocks; empty when    |
|                   |         | the owner is on the instance's machine          |
| `started`         | string  | ISO 8601 time of the start                      |

`owner`: `host` (string, the owner's host name), `pid` (integer, its Emacs),
`token` (string, random per Emacs process), `prefix` (string, the TRAMP prefix
under which the owner reaches this machine, or null when the owner is on it),
`since` (ISO 8601).

Rules:

- The four ports and the Rex ids never change after the start (design: Claude
  cannot learn new ones).
- The four ports are distinct and belong to one instance on that machine.
- `owner` is null or names exactly one Emacs (FR-015).
- Written whole, to a temporary file in the same directory and renamed, so a
  reader never sees half a record.
- A record whose `rexBlock` no longer exists in `rexSession` is stale: the
  instance ended. Whoever finds it removes it with its files (FR-014).

### Server file

One per instance while it has an owner. File `<state>/<session-id>.server`,
mode `0600`, in the format Emacs's `emacsclient -f` reads. Names
`127.0.0.1:<emacsServerPort>` and the owner's key. Rewritten on take-up,
removed on release.

### Launcher

One per instance. File `<state>/<session-id>.sh`, mode `0700`. Written once at
the start; holds the environment and Claude's arguments, writes the lockfile
and pid file, and starts the IDE proxy (research R17). Kept until the
instance ends, so the restart offer can reuse it.

### Token file

`<state>/<session-id>.token`, mode `0600`: the instance's IDE token, made at
the start and kept until the instance ends. Read by the proxy and by each
owner, which gives it to its claude-code-ide session.

### IDE proxy (process)

`claude-ide-proxy`, one per instance on its machine, started by the launcher
and ending with Claude. Holds `idePort`; dials `ideUpstreamPort`. Logs to
`<state>/<session-id>.proxy.log`.

### Lockfile (Claude Code's)

`<claude config>/ide/<idePort>.lock` on the instance's machine. Owned by
Claude Code's format; this feature only decides where it is written and what
`workspaceFolders` and `authToken` say. Written by the launcher at the start
with Claude's pid and the instance's token; kept across release and take-up;
removed at the instance's end.

### Remote side of a session (in Emacs)

Held by the owner for each instance it owns, beside claude-code-ide's session.

| Field      | Meaning                                                    |
|------------|------------------------------------------------------------|
| `prefix`   | TRAMP prefix of the instance's machine as this Emacs       |
|            | reaches it; nil for an instance on this machine            |
| `record`   | The record as last read or written                         |
| `forwards` | The three reverse forwards; nil for a local instance       |
| `relays`   | The listeners on `toolsPort` and `emacsServerPort`          |
| `state`    | `owned`, `released` or `taken-over`                         |

## States of an instance, seen from one Emacs

```text
            start / take-up
  (none) ─────────────────────▶ owned
                                 │  │
        release, detach, exit    │  │  another Emacs takes over
              ┌──────────────────┘  └──────────────────┐
              ▼                                        ▼
          released ──── take-up ───▶ owned         taken-over
              │                                        │
              └────────── instance ends ───────────────┘
                                 ▼
                              (none)
```

- **owned**: listeners, forwards and server file exist; the session
  is registered with claude-code-ide; requests are answered.
- **released**: none of those exist; the record's `owner` is null; the Rex tab
  and Claude run on. The buffer, if still shown, is a plain view of the tab.
- **taken-over**: as released, but the record names another owner. The buffer
  is marked with that owner's host (FR-016).

## States of the record's owner field

| From         | Event                              | To           |
|--------------|------------------------------------|--------------|
| null         | start, take-up                     | this Emacs   |
| this Emacs   | release, detach, Emacs exit        | null         |
| other Emacs  | take-up, tunnels gone (stale)      | this Emacs   |
| other Emacs  | take-up confirmed, take-over works | this Emacs   |
| other Emacs  | take-up, take-over not possible    | unchanged    |
| any          | instance ends                      | file removed |

## Relationships

- A project's Rex session holds any number of instances; each instance is one
  block and one record.
- An Emacs owns any number of instances, on any number of machines.
- An Emacs has one tools server and one TCP Emacs server; each owned instance
  has its own relay to each.
- A review thread is an instance of its own, with its own record.
