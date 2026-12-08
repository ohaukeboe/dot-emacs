# VM test for lib/disk-layouts/luks-btrfs.nix.
#
#   nix build .#test-disk-layout -L
#
# disko's own harness formats a virtual disk with the layout, installs NixOS on
# it, reboots into the result and runs the assertions below against the running
# system. Evaluation alone cannot tell us any of this: it says nothing about
# whether the partitioning script runs, whether the LUKS mapper gets the name
# the rest of the config depends on, or whether the subvolumes end up mounted
# where they were declared.
{
  pkgs,
  disko,
  nixpkgs,
}:

let
  # What disko's flake.nix passes when it builds `lib`.
  diskoLib = import "${disko}/lib" {
    inherit (pkgs) lib;
    makeTest = import "${nixpkgs}/nixos/tests/make-test-python.nix";
    eval-config = import "${nixpkgs}/nixos/lib/eval-config.nix";
    qemu-common = import "${nixpkgs}/nixos/lib/qemu-common.nix";
  };
in
diskoLib.testLib.makeDiskoTest {
  inherit pkgs;
  name = "luks-btrfs-layout";

  # makeDiskoTest rewrites `device` positionally -- the first disk becomes the
  # test runner's -- so the path named here is never used. Kept as /dev/vda
  # because that is what it becomes in the booted machine.
  disko-config =
    { lib, ... }:
    lib.recursiveUpdate (import ../lib/disk-layouts/luks-btrfs.nix { device = "/dev/vda"; }) {
      # The layout carries no key material, so askPassword defaults to true and
      # formatting would block on a passphrase prompt. The harness writes this
      # file in both the installer and the booted machine.
      disko.devices.disk.main.content.partitions.luks.content.settings.keyFile = "/tmp/secret.key";
    };

  # The layout exists to host the sleep-then-hibernate swapfile, so boot the
  # installed system with that module on and check logind will hibernate.
  extraSystemConfig = {
    imports = [
      ../modules/sleep-then-hibernate
      # The project directory snapshots live on this layout's @home.
      ../common/options.nix
      ../modules/project-snapshots
    ];
    modules.sleep-then-hibernate = {
      enable = true;
      swapSize = 512;
    };
    users.users.oskar.isNormalUser = true;
  };

  extraTestScript = ''
    # The machines that predate disko use the same mapper name.
    machine.succeed("cryptsetup isLuks /dev/vda2")
    machine.succeed("test -b /dev/mapper/crypted")

    # Every declared subvolume exists...
    for subvol in ["@", "@home", "@nix", "@snapshots", "@swap"]:
        machine.succeed(f"btrfs subvolume list / | grep -qs 'path {subvol}$'")

    # ...and is mounted where the layout says it should be.
    for mountpoint, subvol in [
        ("/", "@"),
        ("/home", "@home"),
        ("/nix", "@nix"),
        ("/snapshots", "@snapshots"),
        ("/swap", "@swap"),
    ]:
        machine.succeed(f"findmnt -no FSTYPE {mountpoint} | grep -qs btrfs")
        # findmnt reports the subvolume in SOURCE as /dev/mapper/crypted[/@home].
        # Matching that as a fixed string beats matching subvol= in OPTIONS,
        # where the value for "@" has no word boundary to anchor against and
        # "@" would otherwise prefix-match "@home".
        machine.succeed(f"findmnt -no SOURCE {mountpoint} | grep -qsF '[/{subvol}]'")

    # /snapshots is what machines/work-laptop/config.nix points btrbk at, and
    # /swap is where a machine enabling sleep-then-hibernate puts its swapfile.
    # Both have to be writable directories, not just mountpoints.
    machine.succeed("touch /snapshots/.probe /swap/.probe")

    # logind answers "na" when it cannot match the active swapfile to the
    # resume config (e.g. resume= set without resume_offset), and lid-close
    # then silently degrades to plain suspend.
    machine.wait_for_unit("systemd-logind.service")
    machine.wait_for_unit("swap-swapfile.swap")
    machine.succeed(
        "busctl call org.freedesktop.login1 /org/freedesktop/login1 "
        "org.freedesktop.login1.Manager CanSuspendThenHibernate | grep -qsF '\"yes\"'"
    )

    # The project directories are created as subvolumes, each with the
    # .snapshots subvolume snapper needs. A subvolume root has inode 256.
    machine.wait_for_unit("project-subvolumes.service")
    for d in ["/home/oskar/projects", "/home/oskar/dig"]:
        machine.succeed(f"test $(stat -c %i {d}) = 256")
        machine.succeed(f"test $(stat -c %i {d}/.snapshots) = 256")
        machine.succeed(f"test $(stat -c %U {d}) = oskar")

    # A timeline run snapshots both, and the user can list and read them...
    machine.succeed("su oskar -c 'echo hello > /home/oskar/projects/file'")
    # Type=simple: without --wait, start returns before the snapshot exists.
    machine.succeed("systemctl start --wait snapper-timeline.service")
    machine.succeed("su oskar -c 'snapper -c projects list' | grep -qs timeline")
    machine.succeed("su oskar -c 'snapper -c work list' | grep -qs timeline")
    machine.succeed("su oskar -c 'cat /home/oskar/projects/.snapshots/1/snapshot/file' | grep -qs hello")
    # ...and undo a deletion with them, but never delete them.
    machine.succeed("su oskar -c 'rm /home/oskar/projects/file'")
    machine.succeed("su oskar -c 'snapper -c projects undochange 1..0 /home/oskar/projects/file'")
    machine.succeed("grep -qs hello /home/oskar/projects/file")
    machine.fail("su oskar -c 'rm -rf /home/oskar/projects/.snapshots'")
    machine.succeed("test -e /home/oskar/projects/.snapshots/1/snapshot")

    # An existing plain directory is converted in place, contents and owner kept.
    machine.succeed("su oskar -c 'mkdir -p /home/oskar/legacy/sub && echo x > /home/oskar/legacy/sub/f'")
    machine.succeed("project-subvol-convert /home/oskar/legacy")
    machine.succeed("test $(stat -c %i /home/oskar/legacy) = 256")
    machine.succeed("test $(stat -c %U /home/oskar/legacy) = oskar")
    machine.succeed("grep -qs x /home/oskar/legacy/sub/f")
    machine.succeed("test -d /home/oskar/legacy.old")
    machine.fail("project-subvol-convert /home/oskar/legacy")

    # The ESP holds signed boot artifacts and must not be world-readable.
    machine.succeed("findmnt -no FSTYPE /boot | grep -qs vfat")
    machine.succeed("findmnt -no OPTIONS /boot | grep -qs fmask=0077")
  '';
}
