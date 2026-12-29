# Project Instructions for AI Agents

This file provides instructions and context for AI coding agents working on this project.

## Project

Personal **NixOS + Home Manager** config (flakes). Started as an Emacs config
(hence the repo name); Emacs is literate org-mode in
`workstation/emacs/config.org` — **edit the `.org`, never generated `.el`**.

See **`AGENTS.md`** for the full guide (code style, module/machine patterns, structure).

## Build & Test

```bash
nix fmt                                              # format (nixfmt/shfmt/toml-sort) — run before commit
nix flake check                                      # validate flake
nix build '.#homeConfigurations."oskar@x86_64-linux".activationPackage'  # test build, no activate
nix build .#test-disk-layout -L                      # VM test of the disko layout (slow)
```

## Deploy

```bash
sudo nixos-rebuild switch --flake .#<hostname>  # hosts: attribute names in machines/machines.nix
```

## Key Paths

- secrets via **SOPS** (`workstation/sops.nix`, `sops/`); low-sensitivity private
  data via **git-agecrypt** (`private/`, `git-agecrypt.toml`) using the same age keys
- one shared host age key for all machines, committed encrypted as
  `sops/bootstrap/host-key.yaml`; `nix run github:ohaukeboe/dot-emacs#install`
  from the installer ISO runs the whole install; `just bootstrap` provisions a new machine (only
  step needing the YubiKey)
- Quickshell UI (`modules/quickshell/qml/`) is built from the tokens and components in its
  `README.md`; use them instead of literal sizes, colours and ad-hoc `Rectangle`s

## Gotchas

- Flake sees only **git-tracked** files — `git add` new files before `nix build`/`nix flake check` (else `"... is not tracked by Git"`).
- `default`/`oskar` config aliases use `builtins.currentSystem` (needs `--impure`); for a clean test build a concrete attr: `nix build '.#homeConfigurations."oskar@x86_64-linux".activationPackage'`.
- Only NixOS is tested. Standalone `homeConfigurations` still exist (build checks, future non-NixOS use) but have no setup docs — don't add any unasked.
- `nix fmt` runs treefmt across **all** files — may reformat unrelated ones; revert stray churn before committing.
- `just update-sources` regenerates nvfetcher sources (`nvfetcher.toml` → `_sources/`), consumed via the `pkgs.nvSources` overlay. `just fix-hashes` (part of `just update`) rewrites stale `vendorHash`/`npmDepsHash`; checked-in lock files still need a manual bump.
- Agent sessions run in an agent box (`modules/agent-box`, policy in `workstation/agents/box.nix`, `docs/adr/0016-agent-sessions-run-in-a-box.md`): only the project, `/tmp` and the state directories are writable, and credentials and the container, keyring and session-bus sockets are hidden. The user runs `agent-box grant DIR` to open one more directory for a running box, and `agent-box containers on` to let a project reach containers, which weakens the boundary: a container can change any file of the user. Claude in a Rex tab runs without a box for now. `agent-box check`, run in a box, tests it; the VM test is `nix build .#test-agent-box -L`.
- `~/projects` and `~/<user.workDir>` (`common/options.nix`, `dig` today) are btrfs subvolumes with hourly snapper snapshots (`modules/project-snapshots`, `docs/adr/0015-project-dirs-snapper-snapshots.md`): restore with `snapper -c projects|work undochange`; an existing plain dir is converted once with `sudo project-subvol-convert <dir>`.
- Claude instances run in Rex tabs, with a record in `$XDG_STATE_HOME/claude-rex/` on the machine they run on (`workstation/emacs/packages/claude-remote.el`, `docs/adr/0014-claude-instances-run-in-rex-tabs.md`); its suite is `nix build .#test-claude-remote -L`.

## Agent skills

### Issue tracker

Issues live in **beads (bd)**, a local Dolt-backed tracker — not GitHub Issues. See `docs/agents/issue-tracker.md`.

Task tracking and memory: `bd` (rules come from `bd prime` at session start; built-in task tools are denied).

### Triage labels

Default five-role vocabulary, applied as bd labels. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: `GLOSSARY.md` + `docs/adr/` at the repo root. See `docs/agents/domain.md`.
