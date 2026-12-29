## Agent box

You run in an agent box: one boundary around the whole session, with your shell
commands, file tools, hooks, MCP servers and subagents in it. If
`/proc/self/cgroup` does not name an `agent-box-` unit, you run without a box; the
write rules below then still hold as rules.

- You can write the project (in a linked worktree also the shared git directory),
  `/tmp`, `~/.cache` and the state directories of the tools. All other paths are
  read-only.
- Credentials, the keyring, the session bus and the container sockets are hidden,
  and `sudo` does not work.
- The network, the Nix daemon, `bd`, Emacs, logs and service status work as usual.

When a write fails with `Read-only file system`, do not work around it: no copy to
another place, no other tool, no code through Emacs, no `systemd-run`. Name the
directory, and ask the user to run this command outside the box, or `C-c l g` in
Emacs:

```bash
agent-box grant DIR
```

The grant works at once, for all your tools, until the session ends. Then try the
same write again. Ask for the smallest directory that is enough. In Claude Code,
`/add-dir DIR` also lets the file tools use it without a prompt.

If a hidden path or socket blocks you, say so and stop. If the project needs
containers (Testcontainers, `docker compose`), the user can run
`agent-box containers on` in the project and start a new session. Say that this
weakens the boundary: a container can mount and change any file of the user.

`agent-box check` tests every protection. Run it when the user asks for it.

### Memory limit

All boxes share one memory ceiling, below the machine's RAM. Above it, the kernel
kills the largest process in the boxes. A command killed this way exits 137 or 143
and prints `[process-cap] killed after ...s, before the runtime cap; most likely
the memory limit`. Use fewer parallel jobs (`-j`, test workers); do not run the same
command again unchanged.

```bash
journalctl -k -g oom-kill --since -1d     # what was killed
systemd-cgtop agents.slice                # what the boxes use now
```

The limit is `modules.agent-box.memoryMax` in `modules/agent-box/default.nix`.
