{ config, lib, ... }:

with lib;

{
  options = {
    user = {
      username = mkOption {
        type = types.str;
        default = "oskar";
        description = "Primary username for the system";
        example = "alice";
      };

      # Example of additional options you can add later:
      # email = mkOption {
      #   type = types.str;
      #   default = "";
      #   description = "User's email address";
      # };
      #
      # fullName = mkOption {
      #   type = types.str;
      #   default = "";
      #   description = "User's full name";
      # };
    };

    sops = {
      ageKey = mkOption {
        type = types.enum [
          "default"
          "tpm"
          "yubikey-wallet"
          "yubikey-home"
        ];
        default = "default";
        description = ''
          Which age key type to use for SOPS decryption.
          Each context resolves this to its own directory:
            NixOS system:  /var/lib/sops-nix/<key>.txt  (default -> keys.txt)
            Home Manager:  ~/.config/sops/age/<key>.txt  (default -> keys.txt)

          Leave this at "default": that is the single shared host key, the same
          private key on every machine, installed by `just bootstrap-host-key`
          from sops/bootstrap/host-key.yaml. Machines are not individually
          enrolled as recipients any more.

          "yubikey-*" and "tpm" decrypt directly with the hardware key instead,
          which means a touch or PIN on every activation. They exist for
          recovery and for a machine that must not hold the shared key on disk.
          Note: "tpm" is only functional on NixOS/Linux with a TPM.
        '';
      };
    };

    system = {
      flakePath = mkOption {
        type = types.str;
        default = "/home/${config.user.username}/projects/dot-emacs";
        description = ''
          Absolute path of the checkout this machine rebuilds from.

          Symlinked to as /etc/nixos, which is how `nixos-rebuild` finds a
          flake without being given `--flake`: it resolves /etc/nixos/flake.nix
          and uses the directory it lands in, with the attribute taken from the
          hostname. `scripts/install-machine.sh` puts the checkout here.

          Only the symlink target -- nothing evaluates this, so a machine whose
          checkout lives elsewhere just gets a dead symlink and has to pass
          `--flake` as before.
        '';
      };

      audio.echoCancel.enable = mkOption {
        type = types.bool;
        default = true;
        description = ''
          Enable system-wide acoustic echo cancellation (AEC) via PipeWire's
          libpipewire-module-echo-cancel with the WebRTC backend.

          Uses monitor.mode so all speaker output is used as the cancellation
          reference and removed from the microphone, letting you use speakers
          during online calls. Turn it on and off with "Cancel speaker echo" in
          the rail's Microphone list, which also picks the mic it reads from
          (specs/021-echo-cancel-switch).

          Follows the default sink across device swaps. If it misbehaves with a
          particular Bluetooth headset, set this to false for that host.
          See docs/aec-research.md for details.
        '';
      };

      audio.echoCancel.sourceName = mkOption {
        type = types.str;
        default = "echo-cancel-source";
        readOnly = true;
        description = ''
          node.name of the echo-cancelled source that apps record from. The
          Quickshell Microphone panel finds the node by this name.
        '';
      };

      audio.echoCancel.captureName = mkOption {
        type = types.str;
        default = "echo-cancel-capture";
        readOnly = true;
        description = ''
          node.name of the echo-cancel capture stream, which reads the physical
          mic. The Quickshell Microphone panel finds it by this name and pins it
          to the picked mic.
        '';
      };

      audio.allowedSampleRates = mkOption {
        type = types.nullOr (types.listOf types.int);
        default = null;
        description = ''
          List of allowed sample rates for PipeWire audio.
          These values should match the capabilities of your audio hardware.
          Common values: 44100 (CD quality), 48000 (professional), 96000, 192000 (high-res).
          Set to null to disable custom sample rate configuration.
          To check what sample rates your DAC supports, run
          `grep -E 'Codec|Audio Output|rates' /proc/asound/card*/codec#*`
        '';
        example = [
          44100
          48000
          96000
        ];
      };
    };

  };
}
