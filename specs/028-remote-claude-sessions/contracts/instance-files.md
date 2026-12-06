# Contract: Files on the instance's machine

`<state>` is `$XDG_STATE_HOME/claude-rex` (default
`~/.local/state/claude-rex`), mode `0700`, on the machine Claude runs on. An
Emacs on another machine reaches it under its TRAMP prefix; the directory is
resolved on that machine, never from the local home (FR-010).

## `<state>/<session-id>.json`: the instance record

```json
{
  "version": 1,
  "sessionId": "x-1733480000-ab12",
  "name": "main",
  "projectDir": "/home/oskar/projects/x",
  "rexSession": "s_01",
  "rexBlock": "b_07",
  "idePort": 41231,
  "ideUpstreamPort": 41234,
  "toolsPort": 41232,
  "emacsServerPort": 41233,
  "owner": {"host": "laptop", "pid": 4242, "token": "9f3c",
            "prefix": "/ssh:desktop:", "since": "2026-12-06T12:00:00Z"},
  "tunnelBlocks": ["b_08", "b_09", "b_0a"],
  "started": "2026-12-06T12:00:00Z"
}
```

- UTF-8, one JSON object. Unknown fields are kept by a writer.
- A reader that finds a higher `version` does not take the instance up and
  says so.
- Readers other than Emacs: `claude-ui-emacsclient` and the `EDITOR` wrapper
  read `owner` only.
- Fields and rules: [data-model.md](../data-model.md).

## `<state>/<session-id>.server`: the owner's Emacs server

The format of an Emacs server file: first line `127.0.0.1:<emacsServerPort>
<pid>`, second line the key. Mode `0600`. Present exactly while the record has
an owner.

## `<state>/<session-id>.sh`: the launcher

```sh
#!/bin/sh
# Written by claude-remote.el. Starts the Claude instance <session-id>.
export CLAUDE_CODE_SSE_PORT=41231
export CLAUDE_REMOTE_SESSION=x-1733480000-ab12
export TERM_PROGRAM=emacs FORCE_CODE_TERMINAL=true CLAUDE_CODE_NO_FLICKER=1
cd /home/oskar/projects/x || exit 1
umask 077
printf '{"pid":%d,"workspaceFolders":["/home/oskar/projects/x"],...}' $$ \
  > /home/oskar/.claude/ide/41231.lock
echo $$ > /home/oskar/.local/state/claude-rex/x-1733480000-ab12.pid
claude-ide-proxy --listen 41231 --upstream 41234 --parent $$ \
  --token-file /home/oskar/.local/state/claude-rex/x-1733480000-ab12.token \
  --log /home/oskar/.local/state/claude-rex/x-1733480000-ab12.proxy.log &
exec claude --append-system-prompt '...' --mcp-config '...' "$@"
```

- Every argument is single-quoted by the writer; the file is the only place
  Claude's command line exists.
- The `--mcp-config` URL names `http://localhost:<toolsPort>/mcp/<session-id>`.
- `"$@"` lets the restart offer add `--resume <conversation id>`.
- The tab's block runs `sh -c 'read _ && exec sh "$0" "$@"' <launcher>` in place
  of an interactive shell, through Rex's `command` option; Emacs types return
  once the channels, token and launcher exist.
- The lockfile line carries the token read from the token file; the example
  elides it.
- The proxy's command line is research R17's: `--parent` is the pid it
  watches, the token comes from the file, never from the command line.

## `<claude config>/ide/<idePort>.lock`: Claude Code's lockfile

```json
{"pid": 4242, "workspaceFolders": ["/home/oskar/projects/x"],
 "ideName": "Emacs", "transport": "ws", "authToken": "..."}
```

- `<claude config>` is the instance machine's `CLAUDE_CONFIG_DIR`, or
  `~/.claude` there.
- `workspaceFolders` is in the instance machine's form.
- `pid` is Claude's own pid: the launcher writes the file with its `$$`
  just before `exec claude` (research R10), for local and remote instances
  alike; Emacs writes no lockfile for an instance (the token is the
  instance's, research R17).
- Mode `0600`, written new (never over an existing file in place).

## `<state>/<session-id>.token`: the instance's IDE token

One line, 32 hex digits, mode `0600`. Made at the start, kept until the
instance ends. Claude presents it (from the lockfile), the proxy checks it,
and each owner sets it as its claude-code-ide session's `authToken` before
opening the IDE server on `ideUpstreamPort`.

## `<state>/<session-id>.proxy.log`: the IDE proxy's log

One line per event (Claude connected, upstream connected or lost, a request
answered with an error), each with an ISO 8601 time. Removed with the
instance.

## `<state>/<session-id>.pid`: Claude's pid

One line, the launcher's `$$`, written with the lockfile. Take-up reads it to
find `sessions/<pid>.json` and the conversation id for `--resume` (R16).

## Lifetime

| Event         | record        | server file | lockfile    | launcher | pid, token, log |
|---------------|---------------|-------------|-------------|----------|-----------------|
| start         | written       | written     | by launcher | written  | written         |
| release       | owner = null  | removed     | kept        | kept     | kept            |
| take-up       | owner = taker | rewritten   | kept        | kept     | kept            |
| instance ends | removed       | removed     | removed     | removed  | removed         |
| found stale   | removed       | removed     | removed     | removed  | removed         |
