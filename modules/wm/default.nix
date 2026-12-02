# The Wayland session Mango (mango/) and Umbriel (umbriel/) share: its
# options, the login screen's switch and the system services under it. The
# rail it draws is modules/quickshell.
{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.modules.wm;
in
{
  options.modules.wm = {
    # On when either compositor is (mango/, umbriel/): the session they share,
    # the rail (modules/quickshell) and its helper scripts.
    enable = mkOption {
      type = types.bool;
      readOnly = true;
      default = cfg.mango.enable || cfg.umbriel.enable;
      defaultText = literalExpression "modules.wm.mango.enable || modules.wm.umbriel.enable";
      description = "Whether a compositor of the shared Wayland session is on.";
    };

    greeter.enable = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Whether this module provides the login screen (greetd and the
        Quickshell greeter, modules/quickshell/qml/greeter.qml). It lists
        every installed session, so COSMIC stays selectable.
      '';
    };

    terminal = mkPackageOption pkgs "foot" { };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = !(cfg.greeter.enable && config.services.displayManager.cosmic-greeter.enable);
        message = ''
          modules/wm/default.nix: modules.wm.greeter.enable and COSMIC's
          login screen are both on. Set modules.cosmic-de.greeter.enable = false
          for this machine in machines/machines.nix, or set
          modules.wm.greeter.enable = false.
        '';
      }
    ];

    security.pam.services.greetd.enableGnomeKeyring = true;

    # Same values as modules/cosmic-de, so both merge: gnome-keyring for the
    # secret portal, but not its gcr-ssh-agent, which would take
    # SSH_AUTH_SOCK away from the Home Manager agent that signs git commits.
    services.gnome.gnome-keyring.enable = true;
    services.gnome.gcr-ssh-agent.enable = false;
    services.power-profiles-daemon.enable = true;
    # The Quickshell battery and Bluetooth widgets read these daemons; COSMIC
    # used to enable them, so they vanished when it was dropped.
    services.upower.enable = true;
    hardware.bluetooth.enable = true;
    # Also lost with COSMIC: dconf backs the Home Manager dconf.settings below,
    # gvfs gives GTK apps Trash and MTP/smb/sftp, noto-fonts the non-Latin
    # fallback glyphs.
    programs.dconf.enable = true;
    services.gvfs.enable = true;
    fonts.packages = [ pkgs.noto-fonts ];
    # pass-cli keeps its database key in this store; its default, kernel, is
    # the per-login session keyring, which a new login does not share, and a
    # store that changes forces a logout. dbus puts it in gnome-keyring above.
    environment.sessionVariables.PROTON_PASS_LINUX_KEYRING = "dbus";

    environment.systemPackages = [
      pkgs.adw-gtk3
      pkgs.adwaita-icon-theme
    ];

    home-manager.users.${config.user.username} = {
      # libadwaita reads these through the gtk portal's Settings here;
      # COSMIC answers Settings from its own portal, so they do not affect it.
      dconf.settings."org/gnome/desktop/interface" = {
        color-scheme = "prefer-dark";
        cursor-theme = "Adwaita";
        cursor-size = 24;
      };
    };
  };
}
