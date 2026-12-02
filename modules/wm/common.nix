# Values that more than one module of the session needs (modules/wm, its
# compositors and modules/quickshell), and the session helper scripts.
{
  config,
  lib,
  pkgs,
}:

with lib;

let
  cfg = config.modules.wm;

  # How far below its source the displays card parks a display that copies
  # another, in layout pixels (specs/020-duplicate-display, research R3).
  # The card, mango-copy-guard and wm-display-setup all read this value.
  parkGap = 8192;
in
rec {
  inherit parkGap;

  # The targets the session services are wanted by: the session target of
  # each compositor that is on, which that compositor starts itself
  # (specs/024 research R3). One compositor runs per login, so each target
  # starts the same set. graphical-session.target would also start them
  # under COSMIC.
  sessionTargets =
    optional cfg.mango.enable "mango-session.target"
    ++ optional cfg.umbriel.enable "umbriel-session.target";
  # For a unit that takes one target; with both compositors on, it also
  # follows the other through bindToSession.
  sessionTarget = head sessionTargets;

  # The one palette for the session (specs/013-mango-islands-shell). Frame is
  # the wallpaper and gaps, app the windows, island the bar capsules and
  # popups, raised the controls on them; fg is both text and accent.
  palette = {
    frame = "111111";
    app = "171717";
    island = "212121";
    raised = "2c2c2c";
    fg = "cabab4";
    dim = "9c918d";
    onAccent = "171717";
  };

  terminal = getExe cfg.terminal;

  # Commands both compositors bind (mango/compositor.nix, umbriel/).
  # The rail's Quickshell IPC (modules/quickshell/qml/shell.qml).
  quickshellIpc = "${getExe pkgs.quickshell} -c rail ipc call";
  osd = "${quickshellIpc} osd";
  playerctl = getExe pkgs.playerctl;
  # A script so spawn needs no shell quoting. my/ghostel-frame (config.org)
  # opens a new ghostel buffer that closes together with the frame.
  ghostelFrame = pkgs.writeShellScript "ghostel-frame" ''
    exec ${
      config.home-manager.users.${config.user.username}.programs.emacs.finalPackage
    }/bin/emacsclient -c -a "" -e "(my/ghostel-frame)"
  '';
  onePassword = "${getExe' config.programs._1password-gui.package "1password"} --quick-access";

  # For HM modules that hardcode graphical-session.target or
  # wayland.systemd.target in their unit.
  bindToSession = {
    Unit.PartOf = mkForce sessionTargets;
    Unit.After = mkForce sessionTargets;
    Install.WantedBy = mkForce sessionTargets;
  };
}
// import ./scripts.nix {
  inherit lib pkgs parkGap;
  # Each compositor's package when it is on, else null.
  mango = if cfg.mango.enable then config.programs.mango.package else null;
  umbriel = if cfg.umbriel.enable then config.programs.umbriel.package else null;
  panel = cfg.displays.internal;
  systemd = config.systemd.package;
}
# Mango-only scripts; null without Mango, which the rail reads as "".
// (
  if cfg.mango.enable then
    import ./mango/scripts.nix {
      inherit pkgs;
      mango = config.programs.mango.package;
    }
  else
    {
      layout = null;
      swapMonitors = null;
      copyGuard = null;
    }
)
