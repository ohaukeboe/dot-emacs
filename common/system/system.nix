{
  config,
  lib,
  pkgs,
  ...
}:

{
  nixpkgs.config.allowUnfreePredicate = import ../../common/unfree-predicates.nix { inherit lib; };
  nixpkgs.config.permittedInsecurePackages = import ../../common/insecure-packages.nix;
  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  nix.settings.auto-optimise-store = true;

  # Stock, not Zen: Zen gained nothing in game-bench (docs/gaming-benchmarks.md)
  # and broke amdgpu (Renoir) on hibernate resume on laptop.
  boot.kernelPackages = pkgs.linuxPackages_latest;

  # Compressed RAM swap (zram) — faster than disk swap, reduces SSD wear.
  zramSwap = {
    enable = true;
    algorithm = "zstd";
    memoryPercent = 50;
  };

  # Use the systemd-boot EFI boot loader.
  boot.loader = {
    systemd-boot = {
      enable = true;
      configurationLimit = 10;
    };

    efi.canTouchEfiVariables = true;
  };

  hardware.keyboard.zsa.enable = true;
  hardware.logitech.wireless.enable = true;

  # Authorizes Thunderbolt devices when the firmware security level is "user";
  # without it docks fall back to USB-C DP alt mode. udev starts boltd only when
  # a thunderbolt device appears, so machines without one never run it.
  services.hardware.bolt.enable = true;

  # Firmware updates from LVFS (BIOS, docks, SSDs) via `fwupdmgr`.
  services.fwupd.enable = true;

  # For the gc to work, it is important that the boot-loader stops
  # referencing old configurations (`configurationLimit' needs to be set)
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 30d";
    randomizedDelaySec = "45min";
  };

  # networking.hostName = "x1_laptop"; # Define your hostname.
  # Pick only one of the below networking options.
  # networking.wireless.enable = true;  # Enables wireless support via wpa_supplicant.
  networking.networkmanager.enable = true; # Easiest to use and most distros use this by default.

  # Set your time zone.
  time.timeZone = "Europe/Oslo";
  i18n.extraLocales = [ "nb_NO.UTF-8/UTF-8" ];

  # Realtime scheduling for pipewire
  security.rtkit.enable = true;

  services.pipewire = {
    enable = true; # if not already enabled
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
    # If you want to use JACK applications, uncomment the following
    #jack.enable = true;
    extraConfig.pipewire = lib.mkMerge [
      (lib.mkIf (config.system.audio.allowedSampleRates != null) {
        "allowed-samplerates" = {
          "context.properties" = {
            # "default.clock.rate" = 192000;
            # These can be found using 'grep -E 'Codec|Audio Output|rates' /proc/asound/card*/codec#*'
            "default.clock.allowed-rates" = config.system.audio.allowedSampleRates;
          };
        };
      })
      # System-wide acoustic echo cancellation: subtract all speaker output from
      # the microphone so speakers are usable during calls. monitor.mode taps the
      # monitor of the current default sink as the reference, so every playback is
      # cancelled without routing apps through a virtual sink, and it follows the
      # default sink across device swaps (BT headset, USB mic, headphone jack).
      # The rail's Microphone list switches it on and off and pins the capture
      # stream to the picked mic (specs/021-echo-cancel-switch), finding both
      # nodes by the names in system.audio.echoCancel.
      # See docs/aec-research.md for the rationale and the Topology-A alternative.
      (lib.mkIf config.system.audio.echoCancel.enable {
        "60-echo-cancel" = {
          "context.modules" = [
            {
              name = "libpipewire-module-echo-cancel";
              args = {
                # Omitting capture/sink node.target -> follow the default source/sink.
                "monitor.mode" = true;
                "library.name" = "aec/libspa-aec-webrtc";
                "source.props" = {
                  "node.name" = config.system.audio.echoCancel.sourceName;
                  "node.description" = "Echo Cancellation Source";
                };
                "capture.props" = {
                  "node.name" = config.system.audio.echoCancel.captureName;
                };
                # The only keys webrtc-audio-processing 2.x reads; typed in
                # common/options.nix (specs/022-voice-noise-suppression R7).
                "aec.args" = with config.system.audio.echoCancel.webrtc; {
                  "webrtc.high_pass_filter" = highPassFilter;
                  "webrtc.noise_suppression" = noiseSuppression;
                  "webrtc.gain_control" = gainControl;
                  "webrtc.mobile_mode" = mobileMode;
                };
              };
            }
          ];
        };
      })
      # Noise suppression as its own stage (specs/022-voice-noise-suppression):
      # RNNoise or DeepFilterNet (noiseSuppress.engine) in a filter-chain whose
      # source apps record from. Its capture follows the default source unless
      # the rail's Microphone list pins it, to the picked mic or, with echo
      # cancellation on, to the echo-cancel source, so the voice chain is
      # mic -> [AEC] -> [NS] -> apps.
      # The capture is passive: with the switch off nothing reads the source
      # and the chain stays idle.
      (lib.mkIf config.system.audio.noiseSuppress.enable {
        "61-noise-suppress" = {
          "context.modules" = [
            {
              name = "libpipewire-module-filter-chain";
              args = {
                "node.description" = "Noise Suppression Source";
                "media.name" = "Noise Suppression Source";
                "audio.rate" = 48000;
                "audio.position" = [ "MONO" ];
                "filter.graph" = {
                  nodes = [
                    (
                      if config.system.audio.noiseSuppress.engine == "rnnoise" then
                        {
                          type = "ladspa";
                          name = "rnnoise";
                          plugin = "${pkgs.rnnoise-plugin}/lib/ladspa/librnnoise_ladspa.so";
                          label = "noise_suppressor_mono";
                          control = {
                            "VAD Threshold (%)" = config.system.audio.noiseSuppress.vadThreshold;
                            "VAD Grace Period (ms)" = config.system.audio.noiseSuppress.vadGracePeriod;
                            # A look-back that delays the output by this much (R6).
                            "Retroactive VAD Grace (ms)" = 0;
                          };
                        }
                      else
                        # Ports checked with analyseplugin on deepfilternet 0.5.6;
                        # the rest keep the plugin's defaults.
                        {
                          type = "ladspa";
                          name = "deepfilter";
                          plugin = "${pkgs.deepfilternet}/lib/ladspa/libdeep_filter_ladspa.so";
                          label = "deep_filter_mono";
                          control = {
                            "Attenuation Limit (dB)" = config.system.audio.noiseSuppress.attenuationLimit;
                          };
                        }
                    )
                  ];
                };
                "capture.props" = {
                  "node.name" = config.system.audio.noiseSuppress.captureName;
                  "node.passive" = true;
                  "node.virtual" = true;
                };
                "playback.props" = {
                  "node.name" = config.system.audio.noiseSuppress.sourceName;
                  "media.class" = "Audio/Source";
                  "node.virtual" = true;
                };
              };
            }
          ];
        };
      })
    ];
  };

  assertions = with config.system.audio; [
    {
      assertion = !(echoCancel.enable && echoCancel.webrtc.mobileMode);
      message = "system.audio.echoCancel.webrtc.mobileMode replaces AEC3 with the mobile canceller; remove it (common/options.nix).";
    }
    {
      assertion = !(echoCancel.enable && echoCancel.webrtc.noiseSuppression && noiseSuppress.enable);
      message = "system.audio.echoCancel.webrtc.noiseSuppression and system.audio.noiseSuppress.enable would run two noise suppressors; set one of them to false (common/options.nix).";
    }
  ];

  warnings =
    lib.optional
      (config.system.audio.echoCancel.enable && config.system.audio.echoCancel.webrtc.gainControl)
      "system.audio.echoCancel.webrtc.gainControl: PipeWire enables AGC1 and AGC2 together, which pumps background noise between words; prefer leaving it false (common/system/system.nix).";

  services.avahi = {
    enable = true;
    nssmdns4 = true;
    openFirewall = true;
  };

  services.printing = {
    enable = true;
    drivers = with pkgs; [
      cups-filters
      cups-browsed
      gutenprint
    ];
  };

  systemd.services.fprintd = {
    wantedBy = [ "multi-user.target" ];
    serviceConfig.Type = "simple";
  };
  services.fprintd.enable = true;

  programs.kdeconnect.enable = true;

  # Enable CUPS to print documents.
  # services.printing.enable = true;

  services.tailscale.enable = true;

  services.resolved = {
    enable = true;
    settings = {
      Resolve = {
        DNSOverTLS = "opportunistic";
        FallbackDNS = [ "1.1.1.1" ];
      };
    };
  };

  # Improve compatibility with programs/scripts not made for nix
  services.envfs.enable = true;
  programs.nix-ld.enable = true;

  services.flatpak.enable = true;

  programs.virt-manager.enable = true;
  users.groups.libvirtd.members = [ config.user.username ];
  virtualisation.libvirtd = {
    enable = true;
    qemu = {
      vhostUserPackages = with pkgs; [ virtiofsd ];
      swtpm.enable = true;
    };
  };
  virtualisation.spiceUSBRedirection.enable = true;

  boot.binfmt.emulatedSystems = [
    "aarch64-linux"
    "riscv64-linux"
  ];

  virtualisation.docker = {
    enable = true;
    storageDriver = "btrfs";
    autoPrune.enable = true;
    rootless = {
      enable = true;
      setSocketVariable = true;
      daemon.settings = {
        dns = [
          "1.1.1.1"
          "8.8.8.8"
        ];
        registry-mirrors = [ "https://mirror.gcr.io" ];
      };
    };
  };

  virtualisation = {
    containers.enable = true;
    podman = {
      enable = true;
      defaultNetwork.settings.dns_enabled = true; # Required for containers under podman-compose to be able to talk to each other.
      autoPrune.enable = true;
    };
  };

  # Define a user account. Don't forget to set a password with ‘passwd’.
  users.users.${config.user.username} = {
    isNormalUser = true;
    # Declarative `loginctl enable-linger`: the user's systemd manager and
    # /run/user/$UID come up at boot, so sops-nix.service has decrypted the SSH
    # key before the first SSH login -- no interactive session required.
    linger = true;
    extraGroups = [
      "wheel"
      "networkmanager"
      "docker"
      "podman"
      "wireshark"
    ];
  };

  # programs.firefox.enable = true;
  programs._1password.enable = true;
  programs._1password-gui = {
    enable = true;
    polkitPolicyOwners = [ config.user.username ];
  };

  # Writes only the policy files under /etc/chromium/policies; the browser itself
  # comes from Home Manager's programs.chromium. Recommended, not mandatory, so
  # the setting stays changeable in the browser.
  programs.chromium = {
    enable = true;
    extraOptsRecommended.RestoreOnStartup = 1; # continue where you left off
  };

  programs.wireshark = {
    enable = true;
    usbmon.enable = true;
  };

  environment.etc = {
    "1password/custom_allowed_browsers" = {
      text = ''
        .zen-wrapped
        zen
      '';
      mode = "0755";
    };
  };

  # Let `nixos-rebuild switch` work without `--flake .#<hostname>`. It resolves
  # /etc/nixos/flake.nix and rebuilds the directory it lands in, taking the
  # attribute from the hostname -- which is how nixosConfigurations are keyed.
  #
  # A tmpfiles rule rather than environment.etc: that would copy flake.nix into
  # the store, and nixos-rebuild would then resolve to the store path and
  # silently rebuild a frozen snapshot instead of the working checkout.
  #
  # Link the directory, not flake.nix inside it. Targeting
  # /etc/nixos/flake.nix breaks badly on a machine where /etc/nixos is already a
  # symlink to the checkout: the path resolves through it to the repo's own
  # flake.nix, which the rule then replaces with a symlink to itself.
  #
  # `L` and not `L+`. The + variant deletes whatever is in the way, directories
  # included (tmpfiles.d(5)), which here would mean deleting a real /etc/nixos.
  # Plain `L` leaves an existing path alone, so a machine that already has this
  # set up by hand is untouched, and one that has a real /etc/nixos directory
  # keeps it and simply needs `--flake` until it is cleared by hand.
  systemd.tmpfiles.rules = [
    "L /etc/nixos - - - - ${config.system.flakePath}"
  ];

  # A freshly installed machine has an empty ~/.ssh/known_hosts, so the first
  # push over SSH fails with "Host key verification failed" until someone
  # accepts the key by hand. Declaring it writes /etc/ssh/ssh_known_hosts, the
  # global known-hosts file, which leaves ~/.ssh/known_hosts mutable and lets
  # finish-install switch origin to SSH unattended. Key taken from
  # https://api.github.com/meta (ssh_keys).
  programs.ssh.knownHosts."github.com" = {
    extraHostNames = [ "ssh.github.com" ];
    publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl";
  };

  programs.fish.enable = true;
  users.defaultUserShell = pkgs.fish;

  programs.partition-manager.enable = true;

  # List packages installed in system profile. To search, run:
  # $ nix search wget
  environment.systemPackages = with pkgs; [
    vim
    wget
    git
    tree
    lsof
    zip
    unzip
  ];

  # Some programs need SUID wrappers, can be configured further or are
  # started in user sessions.
  # programs.mtr.enable = true;
  # programs.gnupg.agent = {
  #   enable = true;
  #   enableSSHSupport = true;
  # };

  # Open ports in the firewall.
  # networking.firewall.allowedTCPPorts = [ ... ];
  # networking.firewall.allowedUDPPorts = [ ... ];
  # Or disable the firewall altogether.
  networking.firewall.enable = false;
}
