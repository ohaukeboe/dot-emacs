# Project directories as btrfs subvolumes with hourly snapper snapshots.
#
# ~/projects and ~/<user.workDir> see destructive commands and AI agents every
# day. Each becomes its own subvolume, and snapper keeps a read-only snapshot of
# it every hour for about a week: a short-lived failsafe on the same disk, not a
# backup. The snapshots sit in <dir>/.snapshots, owned by root, so the user can
# browse and restore them (snapper -c projects undochange ...) but neither the
# user nor an agent can delete them. See docs/adr/0015-project-dirs-snapper-snapshots.md.
#
# Turning an existing plain directory into a subvolume is a one-time manual
# step, `sudo project-subvol-convert <dir>`: moving a directory that editors
# and agents have open is not something activation should do behind their back.
{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.modules.project-snapshots;
  user = config.users.users.${config.user.username};

  # A btrfs subvolume's root directory always has inode 256
  # (BTRFS_FIRST_FREE_OBJECTID); ordinary files and directories start at 257.
  # stat works for any user, unlike `btrfs subvolume show`.
  helpers = ''
    is_btrfs() { [ "$(stat -f -c %T "$1")" = btrfs ]; }
    is_subvolume() { is_btrfs "$1" && [ "$(stat -c %i "$1")" = 256 ]; }
  '';

  ensureSubvolumes = pkgs.writeShellApplication {
    name = "project-subvolumes";
    runtimeInputs = with pkgs; [
      btrfs-progs
      coreutils
    ];
    text = ''
      ${helpers}
      for dir in "$@"; do
        parent=$(dirname "$dir")
        if [ ! -d "$parent" ] || ! is_btrfs "$parent"; then
          echo "$dir: $parent is not a btrfs directory, skipping"
          continue
        fi
        if [ ! -e "$dir" ]; then
          btrfs subvolume create "$dir"
          chown ${user.name}:${user.group} "$dir"
        elif ! is_subvolume "$dir"; then
          echo "$dir is a plain directory: snapper cannot snapshot it until you run 'sudo project-subvol-convert $dir'" >&2
          continue
        fi
        if [ ! -e "$dir/.snapshots" ]; then
          btrfs subvolume create "$dir/.snapshots"
        fi
        chown root:root "$dir/.snapshots"
        chmod 0750 "$dir/.snapshots"
      done
    '';
  };

  convert = pkgs.writeShellApplication {
    name = "project-subvol-convert";
    runtimeInputs = with pkgs; [
      btrfs-progs
      coreutils
      findutils
      systemd
    ];
    text = ''
      ${helpers}
      if [ "$#" -ne 1 ] || [ "$(id -u)" -ne 0 ]; then
        echo "usage: sudo project-subvol-convert <dir>" >&2
        exit 2
      fi
      dir=$(realpath "$1")
      if [ ! -d "$dir" ]; then
        echo "$dir is not a directory" >&2
        exit 1
      fi
      if ! is_btrfs "$dir"; then
        echo "$dir is not on btrfs" >&2
        exit 1
      fi
      if is_subvolume "$dir"; then
        echo "$dir is already a subvolume" >&2
        exit 1
      fi
      # cp would copy a nested subvolume as a plain directory, and the old one
      # would then block deleting $dir.old. Leave that case to a human.
      nested=$(find "$dir" -mindepth 1 -type d -inum 256 -print -quit)
      if [ -n "$nested" ]; then
        echo "$dir contains a subvolume ($nested); move it out first" >&2
        exit 1
      fi
      for p in "$dir.new" "$dir.old"; do
        if [ -e "$p" ]; then
          echo "$p already exists; remove it first" >&2
          exit 1
        fi
      done

      owner=$(stat -c %u:%g "$dir")
      mode=$(stat -c %a "$dir")
      btrfs subvolume create "$dir.new"
      # Reflinks share the data extents: instant, and no extra space. btrfs
      # refuses (EINVAL) to clone a NOCOW (chattr +C) file, such as the Dolt
      # databases under .beads, into a COW one, and cp -a does not copy the
      # attribute first; --reflink=auto copies those few files byte by byte.
      cp -a --reflink=auto "$dir/." "$dir.new/"
      chown "$owner" "$dir.new"
      chmod "$mode" "$dir.new"
      mv "$dir" "$dir.old"
      mv "$dir.new" "$dir"

      systemctl restart project-subvolumes.service || true
      echo "$dir is now a subvolume. Check it, then delete the old copy: rm -rf '$dir.old'"
    '';
  };
in
{
  options.modules.project-snapshots = {
    enable = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Keep the project directories as btrfs subvolumes with hourly snapper
        snapshots. Does nothing for a directory whose parent is not on btrfs.
      '';
    };

    dirs = mkOption {
      type = types.attrsOf types.str;
      default = {
        projects = "${user.home}/projects";
        work = "${user.home}/${config.user.workDir}";
      };
      defaultText = literalExpression ''
        {
          projects = "''${home}/projects";
          work = "''${home}/''${config.user.workDir}";
        }
      '';
      description = ''
        Directories to snapshot, keyed by snapper config name
        (`snapper -c <name> list`). A missing directory is created as a
        subvolume at boot; an existing plain one has to be converted once
        with `sudo project-subvol-convert <dir>`.
      '';
    };
  };

  config = mkIf cfg.enable {
    environment.systemPackages = [ convert ];

    systemd.services.project-subvolumes = {
      description = "Create the project directory subvolumes snapper snapshots";
      wantedBy = [ "multi-user.target" ];
      after = [ "local-fs.target" ];
      before = [
        "snapper-timeline.service"
        "snapper-cleanup.service"
      ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${getExe ensureSubvolumes} ${escapeShellArgs (attrValues cfg.dirs)}";
      };
    };

    services.snapper = {
      # A laptop asleep on the hour snapshots when it wakes instead.
      persistentTimer = true;
      configs = mapAttrs (_: dir: {
        SUBVOLUME = dir;
        ALLOW_USERS = [ user.name ];
        # Grants ALLOW_USERS read access to .snapshots, so snapshots can be
        # browsed and restored from without sudo.
        SYNC_ACL = true;
        TIMELINE_CREATE = true;
        TIMELINE_CLEANUP = true;
        TIMELINE_LIMIT_HOURLY = 24;
        TIMELINE_LIMIT_DAILY = 7;
        TIMELINE_LIMIT_WEEKLY = 0;
        TIMELINE_LIMIT_MONTHLY = 0;
        TIMELINE_LIMIT_QUARTERLY = 0;
        TIMELINE_LIMIT_YEARLY = 0;
      }) cfg.dirs;
    };
  };
}
