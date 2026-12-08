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

      workDir = mkOption {
        type = types.str;
        default = "dig";
        description = ''
          Name of the directory under $HOME that holds the current employer's
          repositories. Change it when changing workplace: the git work email
          and the work directory's snapshots (modules.project-snapshots)
          follow it.
        '';
        example = "acme";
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

          The WebRTC engine's settings are the typed options under
          system.audio.echoCancel.webrtc: only the keys the installed engine
          reads can be set (specs/022-voice-noise-suppression).
        '';
      };

      # Only the four aec.args keys PipeWire 1.6.11 passes to
      # webrtc-audio-processing 2.x (AEC3); everything else is ignored there, so
      # a submodule without freeformType makes any other key an evaluation
      # error (docs/aec-gaming-research.md section 1, specs/022 research R7).
      audio.echoCancel.webrtc = {
        highPassFilter = mkOption {
          type = types.bool;
          default = true;
          description = "webrtc.high_pass_filter. AEC3 enforces it anyway.";
        };

        noiseSuppression = mkOption {
          type = types.bool;
          default = !config.system.audio.noiseSuppress.enable;
          defaultText = literalExpression "!config.system.audio.noiseSuppress.enable";
          description = ''
            webrtc.noise_suppression, at PipeWire's fixed level kHigh. Off by
            default when the noise suppression stage (system.audio.noiseSuppress) is
            enabled, so only one noise suppressor ever runs; setting both is
            an evaluation error.
          '';
        };

        gainControl = mkOption {
          type = types.bool;
          default = false;
          description = ''
            webrtc.gain_control. PipeWire turns on AGC1 and AGC2 together,
            which pumps background noise between words; enabling it warns.
          '';
        };

        mobileMode = mkOption {
          type = types.bool;
          default = false;
          description = ''
            webrtc.mobile_mode. Never set: it replaces AEC3 with the much
            weaker mobile canceller (AECM). Declared only so that setting it
            fails with an explanation.
          '';
        };
      };

      audio.noiseSuppress = {
        enable = mkOption {
          type = types.bool;
          default = true;
          description = ''
            Run a noise suppressor (RNNoise or DeepFilterNet, see engine) as
            its own stage, after echo cancellation when that is on. Switched with
            "Suppress background noise" in the rail's Microphone list,
            independently of "Cancel speaker echo"
            (specs/022-voice-noise-suppression).
          '';
        };

        sourceName = mkOption {
          type = types.str;
          default = "noise-suppress-source";
          readOnly = true;
          description = ''
            node.name of the noise-suppressed source that apps record from. The
            Quickshell Microphone panel finds the node by this name.
          '';
        };

        captureName = mkOption {
          type = types.str;
          default = "noise-suppress-capture";
          readOnly = true;
          description = ''
            node.name of the noise suppression capture stream. The Quickshell
            Microphone panel pins it to the picked mic, or to the echo-cancel
            source when both stages are on.
          '';
        };

        vadThreshold = mkOption {
          type = types.ints.between 0 99;
          default = 85;
          description = ''
            RNNoise "VAD Threshold (%)": below this voice probability the
            output is muted, which also silences leftover game sound between
            words. Upstream's filter-chain example value.
          '';
        };

        vadGracePeriod = mkOption {
          type = types.ints.between 0 1000;
          default = 200;
          description = ''
            RNNoise "VAD Grace Period (ms)": how long output stays open after
            voice stops, so word ends are not cut.
          '';
        };

        engine = mkOption {
          type = types.enum [
            "rnnoise"
            "deepfilternet"
          ];
          default = "rnnoise";
          description = ''
            The suppressor the noise suppression stage runs. "rnnoise" is
            rnnoise-plugin (30 ms, VAD gate mutes between words);
            "deepfilternet" is DeepFilterNet's LADSPA plugin (20 ms minimum,
            heavier on CPU, no gate). Both keep the same node names, so the
            rail switch works the same for either. The vad* options apply
            only to rnnoise, attenuationLimit only to deepfilternet.
          '';
        };

        attenuationLimit = mkOption {
          type = types.ints.between 0 100;
          default = 100;
          description = ''
            DeepFilterNet "Attenuation Limit (dB)": the most noise is turned
            down. 100 is no limit (upstream's filter-chain example); 6-12 is
            light and 18-24 medium, which keeps some room tone.
          '';
        };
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
