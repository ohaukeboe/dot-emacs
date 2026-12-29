# NixOS & Home Manager Configuration - Agent Guide

This is a personal NixOS and Home Manager configuration using flakes with literate Emacs config in org-mode.

## Build & Deploy Commands

### NixOS System
```bash
# Deploy NixOS configuration
sudo nixos-rebuild switch --flake .#<hostname>

# Available hostnames: the attribute names in machines/machines.nix
sudo nixos-rebuild switch --flake .#laptop
```

### Home Manager outside NixOS

Every machine runs NixOS, where `lib/mkNixosConfiguration.nix` imports Home
Manager as a NixOS module. The flake still exports standalone
`homeConfigurations` (built by `lib/mkHomeConfiguration.nix`, with `isNixos =
false`), and they double as a quick build check. Activating them on a non-NixOS
host is untested and has no documented setup; do not add instructions for it
unless asked.

### Testing & Validation
```bash
# Check formatting (treefmt: nixfmt, shfmt, toml-sort)
nix fmt

# Verify formatting without applying
nix flake check

# Build the user config without activating (quick check; needs --impure)
nix build .#homeConfigurations.default.activationPackage --impure

# Show all flake outputs
nix flake show
```

## Project Structure

```
.
├── flake.nix              # Main flake entry point
├── lib/                   # Helper functions (mkHomeConfiguration, mkNixosConfiguration)
├── machines/              # Hardware-specific configs, one directory per host
│   └── machines.nix       # Declarative machine definitions
├── common/                # Shared modules
│   ├── caches.nix         # Nix binary cache configuration
│   ├── unfree-predicates.nix  # Allowed unfree packages
│   ├── options.nix        # Custom options (user.username, system.audio.allowedSampleRates)
│   └── system/            # NixOS system defaults
├── modules/               # Optional feature modules
│   ├── gaming/            # Gaming setup (Steam, GameMode, game-bench, Lutris)
│   ├── cosmic-de/         # COSMIC desktop environment
│   ├── mango/             # Mango window manager session + Quickshell login screen
│   ├── secure-boot/       # Lanzaboote secure boot
│   └── sshd/              # SSH daemon configuration
└── workstation/           # Home Manager user configuration
    ├── home.nix           # Main home-manager config
    ├── emacs/             # Literate Emacs configuration
    │   ├── config.org     # Org-mode literate config (SOURCE OF TRUTH)
    │   └── init.el        # Bootstrap loader
    ├── dotfiles/          # Shell configs (fish, starship, etc.)
    └── ssh.nix            # SSH client configuration
```

## Code Style Guidelines

### Nix Files

#### Formatting
- **Indentation**: 2 spaces (enforced by `nixfmt`)
- **Line length**: Reasonable (nixfmt handles wrapping)
- **Strings**: Use double quotes `"string"` for strings
- **Multi-line strings**: Use `''` for heredocs and shell scripts

#### Function Arguments
```nix
# Multi-line argument set (opening brace on same line)
{
  config,
  lib,
  pkgs,
  ...
}:
```

#### Module Structure
```nix
{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.modules.feature-name;
in
{
  options.modules.feature-name = {
    enable = mkEnableOption "Feature description";

    someOption = mkOption {
      type = types.str;
      default = "default-value";
      description = "Clear description of what this does";
      example = "example-value";
    };
  };

  config = mkIf cfg.enable {
    # Implementation here
  };
}
```

#### Imports and Dependencies
- List imports in `imports = [ ... ]` array
- Import paths relative to file location
- Prefer explicit inputs over global references
- Use `inherit` to avoid repetition

#### Naming Conventions
- **Options**: `camelCase` for option names (e.g., `allowedSampleRates`)
- **Modules**: `kebab-case` for module directories (e.g., `cosmic-de/`, `secure-boot/`)
- **Variables**: `camelCase` in let bindings (e.g., `cfg`, `homeManagerNixosModule`)
- **Files**: `kebab-case.nix` (e.g., `unfree-predicates.nix`)

#### Comments
```nix
# Single-line comments for brief explanations

# Multi-line comments for complex logic
# explaining why something is done a certain way
```

#### Shell Scripts in Nix
```nix
pkgs.writeShellScriptBin "script-name" ''
  # Use full package paths for portability
  resolution=$(${pkgs.wlr-randr}/bin/wlr-randr | \
    ${pkgs.gnugrep}/bin/grep 'current)' | \
    ${pkgs.coreutils}/bin/head -1)
''
```

### Emacs Lisp

#### Emacs Package Management
- Packages managed through `emacsWithPackagesFromUsePackage` in Nix
- List packages in `extraEmacsPackages` in `workstation/home.nix`
- Use `use-package` declarations in `config.org`

### Commit Message Convention

Follow Conventional Commits format:

```
<type>[optional scope]: <description>

[optional body]
```

**Types**:
- `feat`: New feature or capability
- `fix`: Bug fix
- `refactor`: Code restructuring without changing behavior
- `chore`: Maintenance (dependency updates, etc.)
- `docs`: Documentation changes
- `build`: Build system or dependency changes
- `perf`: Performance improvements
- `style`: Code style/formatting changes

**Examples**:
```
feat(gaming): Add Steam autostart configuration
fix(audio): Configure PipeWire with 192kHz sample rate
refactor: Restructure machine configurations into directories
chore: Update flake dependencies
docs(emacs): Add custom conventional commit prompt for gptel-magit
build: Update flake dependencies and fix platform references
```

## Error Handling & Best Practices

### When Making Changes

1. **Test before deploying**: Use `nix build` to verify changes compile
2. **Format before committing**: Run `nix fmt`
3. **Check flake validity**: Run `nix flake check`
4. **Use module system**: Create optional modules in `modules/` for features
5. **Avoid hardcoding**: Use `config.user.username` instead of `"oskar"`

### Common Patterns

#### Adding a New Module
1. Create `modules/feature-name/default.nix`
2. Use `mkEnableOption` for the enable option
3. Wrap all config in `mkIf cfg.enable { ... }`
4. Import automatically via `modules/default.nix`

#### Adding a New Machine
Installing on fresh hardware is a full procedure with two unforgiving steps —
follow **`docs/new-machine.md`**, not this summary.

From the installer ISO, `nix run github:ohaukeboe/dot-emacs#install` (the
`install` app, `scripts/installer.sh`) clones the repo to `/root/dot-emacs` and
runs steps 1–4 below in order, resuming on re-run. `apps` and
`packages.installer` must never force `private`, or the entrypoint stops
evaluating on a machine that has not bootstrapped. The steps it sequences stay
usable on their own:

1. On the machine itself, run `just bootstrap` once with the "wallet" YubiKey
   inserted. No key material is per-machine, so nothing about secrets has to be
   edited when a machine is added or retired. This has to happen before any
   evaluation of the flake: `flake.nix` reads `private/hosts.json`, which is
   ciphertext until `agecrypt-init` has run.
2. `just new-machine <hostname> <device>` creates `machines/<hostname>/` with a
   `disk.nix`, a filesystem-free `hardware-configuration.nix` and a
   `default.nix`, registers the machine in `machines/machines.nix`, and git adds
   the result. It asks whether this is a work machine and leaves
   `modules.attic.push.enable` out if so.
3. Edit `machines/machines.nix` for the modules this machine wants. Anything
   machine-specific that is not a module toggle goes in `machines/<hostname>/config.nix`
   (see `work-laptop`).
4. `just install-machine <hostname>` partitions, installs, sets the user
   password and seeds the age key. It takes no device argument — it reads one
   from `disk.nix` — and refuses on a machine with no disko layout, an untracked
   machine directory, a missing `/var/lib/sops-nix/keys.txt`, or a disk with
   mounted partitions. `just install-machine <hostname> mount` retries a failed
   install without reformatting.
5. After the first boot, `just finish-install <hostname>` (re-runnable, nothing
   destructive).

TPM-backed LUKS unlock is opt-in per machine via
`modules.secure-boot.measuredBoot.enable`, which turns on lanzaboote's
systemd-pcrlock support so the volume is bound to a policy rather than to static
PCR values — lanzaboote refreshes it on every rebuild, so enrolment happens once
instead of after every firmware or Secure Boot key change. Enabling it forces
`configurationLimit` down to 8, a systemd-pcrlock limit. `just new-machine` asks
whether to turn it on. Enrolment (`systemd-cryptenroll --tpm2-pcrlock`, no PIN)
is `scripts/tpm-enroll.sh`, run by `just finish-install` and on its own as
`just tpm-enroll`; it skips machines without measured boot, a supported TPM or
user Secure Boot keys, and volumes that already have a tpm2 slot — see
`docs/new-machine.md` step 8.

`tests/disk-layout.nix` exercises the layout in a VM: it formats a virtual
disk, installs, reboots and asserts the mapper name, every subvolume and every
mountpoint against the running system. Run it with `nix build .#test-disk-layout
-L` after touching `lib/disk-layouts/`. It is a package rather than a flake
check on purpose, so `nix flake check` stays fast enough to run before a commit.

Disk layout is declared, not hand-partitioned: `machines/<hostname>/disk.nix`
imports `lib/disk-layouts/luks-btrfs.nix` (GPT + ESP + LUKS2 + btrfs subvolumes
`@`, `@home`, `@nix`, `@snapshots`, `@swap`), applied by disko at install time.
The LUKS mapper is named `crypted` because `modules/sleep-then-hibernate`
defaults `boot.resumeDevice` to `/dev/mapper/crypted`.

`desktop` and `work-laptop` predate disko and keep their generated
`hardware-configuration.nix`. Do not add a `disk.nix` to them without stripping
the filesystem, LUKS and swap stanzas in the same change — disko defines those
same options and the two collide.

#### Managing Secrets
There is exactly **one host age key**, shared by every machine. Its private
material is committed as `sops/bootstrap/host-key.yaml`, encrypted with SOPS to
the YubiKey (and to itself). `just bootstrap-host-key` decrypts it — the only
step that needs the YubiKey — and installs it to `~/.config/sops/age/keys.txt`
and `/var/lib/sops-nix/keys.txt`. Everything else then decrypts with no hardware
present. Machines are never enrolled as individual recipients.

On NixOS that is the *only* key placed by hand. `modules/sops` declares the same
shared key as `sops.secrets.host-age-key` (owner: the primary user) and points
`home-manager.users.<user>.sops.age.keyFile` at `/run/secrets/host-age-key`, so
no age key is needed in the home directory. This works because
`sops/bootstrap/host-key.yaml` lists the shared key as a recipient of itself.
Both fall back to `~/.config/sops/age/keys.txt` for standalone Home Manager and
whenever `sops.ageKey` is a `tpm`/`yubikey-*` value, since the bootstrap file is
not encrypted to those.

Two tiers, both encrypted to the same age recipients listed in `.sops.yaml`:

- **Secrets** — SOPS (`sops/home/*`), wired via `workstation/sops.nix`. Decrypted at
  activation time to runtime paths outside the Nix store. Use this for anything whose
  disclosure is actually harmful (tokens, passwords, API keys).
- **Private data** — git-agecrypt (`private/**`, see `.gitattributes` and
  `git-agecrypt.toml`). Encrypted in git, plaintext in the working tree, and therefore
  **world-readable in the Nix store**. Use this only for information that is merely
  private rather than secret — SSH host addresses, AWS SSO profile config.
- Never commit unencrypted secrets
- `private/hosts.json` is parsed in `flake.nix` and passed to configurations as the
  `private` parameter (e.g. `private.ssh_host.desktop` in `workstation/ssh.nix`)
- Recipients for `private/**` live in the tracked `git-agecrypt.toml`; decryption
  identities live in untracked `.git/config`, so a fresh checkout needs
  `just agecrypt-init` before `private/**` can be read
- After changing recipients in `git-agecrypt.toml`, run `just agecrypt-updatekeys`
  (and `just sops-updatekeys` for `sops/**`), then **commit immediately**
- `just agecrypt-updatekeys` deliberately bypasses the clean filter: git-agecrypt
  reuses the ciphertext already in `HEAD` whenever a configured identity can
  still decrypt it, so `git add --renormalize` silently ignores a recipient
  change. See `scripts/agecrypt-rekey.sh`
- To rotate the shared host key: `just sops-rotate-host-key`, commit, then
  `just bootstrap-host-key` on every other machine

## Tools & Resources

- **Package search**: https://search.nixos.org/packages
- **Home Manager options**: https://home-manager-options.extranix.com/
- **Version history**: https://www.nixhub.io/
- **MCP servers**: https://smithery.ai/

## Notes for Agents

- This repo started as Emacs config (hence name "dot-emacs")
- Primary user configuration in `workstation/home.nix`
- NixOS configs support multi-platform (x86_64-linux, aarch64-linux, aarch64-darwin)
- Always run `nix fmt` before committing Nix files
- When editing Emacs config, edit `config.org`, not generated `.el` files

## Shell commands are capped

Every command you run through the Bash tool runs inside a transient systemd
scope with a runtime limit: 1 hour in the foreground, 4 hours for
`run_in_background`. At the limit the whole process tree gets a `SIGTERM`, then
a `SIGKILL` a few seconds later. A capped command exits 143 or 137 and prints a
`[process-cap]` line on stderr.

- Prefix a command with `nocap ` to exempt it, for a daemon you mean to keep.
- Read kills back with `journalctl --user -g claude-cap`.
- A module that wants to rewrite Bash commands registers a stage in
  `agents.bashRewriters` (`workstation/agents/default.nix`) — never its own
  `PreToolUse` hook, because matching hooks run in parallel and the winning
  rewrite would be undefined. See `docs/adr/0003-agent-bash-rewriter-chain.md`.

## Agent sessions run in a box

- Agent sessions run in an agent box (`modules/agent-box`, policy in `workstation/agents/box.nix`, `docs/adr/0016-agent-sessions-run-in-a-box.md`): only the project, `/tmp` and the state directories are writable, and credentials and the container, keyring and session-bus sockets are hidden. The user runs `agent-box grant DIR` to open one more directory for a running box, and `agent-box containers on` to let a project reach containers, which weakens the boundary: a container can change any file of the user. Claude in a Rex tab runs without a box for now. `agent-box check`, run in a box, tests it; the VM test is `nix build .#test-agent-box -L`.
- Claude instances run in Rex tabs, with a record in `$XDG_STATE_HOME/claude-rex/` on the machine they run on (`workstation/emacs/packages/claude-remote.el`, `docs/adr/0014-claude-instances-run-in-rex-tabs.md`); its suite is `nix build .#test-claude-remote -L`.

## Agent skills

### Issue tracker

Issues live in **beads (bd)**, a local Dolt-backed tracker — not GitHub Issues. See `docs/agents/issue-tracker.md`.

Task tracking and memory: `bd` (rules come from `bd prime` at session start; built-in task tools are denied).

### Triage labels

Default five-role vocabulary, applied as bd labels. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: `GLOSSARY.md` + `docs/adr/` at the repo root. See `docs/agents/domain.md`.

<!-- BEGIN BEADS CODEX SETUP: generated by bd setup codex -->
## Beads Issue Tracker

Use Beads (`bd`) for durable task tracking in repositories that include it. Use the `beads` skill at `.agents/skills/beads/SKILL.md` (project install) or `~/.agents/skills/beads/SKILL.md` (global install) for Beads workflow guidance, then use the `bd` CLI for issue operations.

### Quick Reference

```bash
bd ready                # Find available work
bd show <id>            # View issue details
bd update <id> --claim  # Claim work
bd close <id>           # Complete work
bd prime                # Refresh Beads context
```

### Rules

- Use `bd` for all task tracking; do not create markdown TODO lists.
- Run `bd prime` when Beads context is missing or stale. Codex 0.129.0+ can load Beads context automatically through native hooks; use `/hooks` to inspect or toggle them.
- Keep persistent project memory in Beads via `bd remember`; do not create ad hoc memory files.

**Architecture in one line:** issues live in a local Dolt DB; sync uses `refs/dolt/data` on your git remote; `.beads/issues.jsonl` is a passive export. See https://github.com/gastownhall/beads/blob/main/docs/core-concepts/sync-concepts.md for details and anti-patterns.
<!-- END BEADS CODEX SETUP -->
