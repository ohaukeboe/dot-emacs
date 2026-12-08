# ADR 0015: Project directories are subvolumes with snapper snapshots

**Status:** Accepted (2026-12-08).

## Context

`~/projects` and the work directory (`~/dig` today, `user.workDir`) are where destructive commands run and where AI agents work with little supervision. A wrong `rm -rf`, `git clean -fdx` or `git reset --hard` there loses work that never reached a remote. Until now only work-laptop snapshotted `~/projects`, daily, with btrbk.

## Decision

**Each project directory is its own btrfs subvolume, snapshotted hourly by snapper**, on every machine whose `/home` is btrfs (`modules/project-snapshots`, on by default). Snapper keeps 24 hourly and 7 daily snapshots. This is a short-lived failsafe on the same disk, not a backup.

Snapper, not btrbk, for these directories:

- **Restore without root.** `ALLOW_USERS` and `SYNC_ACL` let the user list, diff and undo with `snapper -c projects ...` and read `<dir>/.snapshots/<n>/snapshot/` directly. btrbk's snapshots in `/snapshots` are root's.
- **Still out of an agent's reach.** The snapshots are read-only subvolumes owned by root, so neither the user nor an agent running as the user can delete them.
- **Retention fits.** Timeline limits express "hourly, for about a week" directly. btrbk's strength, sending snapshots to another disk or host, is not needed here.
- **No top-level mount.** btrbk wants its volume to be the btrfs top level; the project directories sit inside `@home` while `/snapshots` is `@snapshots`.

The work directory's name is one option, `user.workDir`, forwarded from NixOS to Home Manager, so changing employer renames the snapshotted directory and the git work-email include together.

A missing directory is created as a subvolume at boot. An existing plain directory is converted once by hand with `sudo project-subvol-convert <dir>` (a reflink copy into a new subvolume, then a swap), because moving a directory that editors and agents have open is not safe to do during activation.

## Consequences

- Snapshots cost little with CoW, but data deleted from build output (`node_modules`, `target`) stays on disk until its snapshots expire.
- Nested subvolumes inside a project directory are not in its snapshots.
- `snapper-timeline` logs an error for a directory that is still a plain directory, until it is converted.
