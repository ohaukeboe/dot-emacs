# Umbriel as a compositor of the session (modules/wm,
# specs/024-umbriel-session): its generated and checked config, and screen
# sharing through its portal with the rail's picker. The rail, the helper
# scripts and the session services are the shared ones in modules/wm.
{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.modules.wm;

  inherit (import ../common.nix { inherit config lib pkgs; })
    palette
    terminal
    lockScreen
    screenshot
    kbdBacklight
    powerMenu
    clipPick
    osd
    playerctl
    rexelFrame
    onePassword
    lidSync
    railSharePick
    quickshellIpc
    ;

  umbriel = config.programs.umbriel.package;
  hm = config.home-manager.users.${config.user.username};
  color = c: "#${c}ff";

  # Umbriel's packaged default chords (share/umbriel/config.toml), with the
  # shell and session programs of mango/compositor.nix on the chords those
  # defaults leave free (specs/024-umbriel-session/contracts/keymap.md).
  directions = {
    Left = "left";
    Right = "right";
    Up = "up";
    Down = "down";
    H = "left";
    L = "right";
    K = "up";
    J = "down";
  };
  # Safe on a locked session, as Mango's bindl binds are.
  whenLocked = action: {
    inherit action;
    allow_when_locked = true;
  };
  # Toggles, launches and moves: holding the chord does not run them again.
  once = action: {
    inherit action;
    repeat = false;
  };
  keybinds = {
    # A tap of Mod alone; a chord with Mod cancels it.
    "Mod" = "spawn ${quickshellIpc} launcher toggle";
    "Mod+D" = once "spawn ${quickshellIpc} launcher toggle";
    "Mod+Return" = once "spawn ${rexelFrame}";
    "Mod+Ctrl+Return" = once "spawn ${terminal}";
    "Mod+Shift+P" = once "spawn ${quickshellIpc} displays toggle";
    "Mod+A" = once "spawn ${quickshellIpc} pass toggle";
    "Mod+Shift+A" = once "spawn ${onePassword}";
    "Mod+V" = once "spawn ${getExe clipPick}";
    "Mod+Escape" = once "spawn ${getExe lockScreen}";
    "Mod+Ctrl+Escape" = once "spawn ${getExe powerMenu}";
    # Passes all chords to the focused window (games, remote desktops); the
    # same chord turns it off again.
    "Mod+Shift+Escape" = {
      action = "shortcuts-inhibit-toggle";
      allow_when_inhibited = true;
      repeat = false;
    };
    "Mod+Ctrl+R" = once "config-reload";
    "Mod+Slash" = once "cheatsheet-toggle";
    "Print" = "spawn ${getExe screenshot} full";
    "Shift+Print" = "spawn ${getExe screenshot} region";
    "Ctrl+Print" = "spawn ${getExe screenshot} annotate";
    # The laptop's Fn+F6 screenshot key sends Super+Shift+S, not Print.
    "Mod+Shift+S" = "spawn ${getExe screenshot} region";
    "Mod+Ctrl+Shift+S" = "spawn ${getExe screenshot} full";

    "XF86AudioRaiseVolume" = whenLocked "spawn ${osd} volumeUp";
    "XF86AudioLowerVolume" = whenLocked "spawn ${osd} volumeDown";
    "XF86AudioMute" = whenLocked "spawn ${osd} mute";
    "XF86AudioMicMute" = whenLocked "spawn ${osd} micMute";
    "XF86MonBrightnessUp" = whenLocked "spawn ${osd} brightnessUp";
    "XF86MonBrightnessDown" = whenLocked "spawn ${osd} brightnessDown";
    "XF86KbdBrightnessUp" = whenLocked "spawn ${getExe kbdBacklight} up";
    "XF86KbdBrightnessDown" = whenLocked "spawn ${getExe kbdBacklight} down";
    "XF86AudioPlay" = whenLocked "spawn ${playerctl} play-pause";
    "XF86AudioNext" = whenLocked "spawn ${playerctl} next";
    "XF86AudioPrev" = whenLocked "spawn ${playerctl} previous";

    # Window state
    "Mod+Q" = once "window-close";
    "Mod+F" = once "window-toggle-fullscreen";
    "Mod+M" = once "window-toggle-maximize";
    "Mod+T" = once "window-toggle-floating";
    "Mod+Shift+T" = once "window-focus-switch-floating";
    "Mod+P" = once "window-toggle-pinned";
    "Mod+F1" = "window-focus-next";
    "Mod+Shift+F1" = "window-focus-previous";
    # Mango's layout cycle, as far as Umbriel has the layouts (research R6).
    "Mod+N" = "workspace-set-layout toggle master scrolling dwindle";

    # Sizes, columns and tabs
    "Mod+R" = "window-cycle-primary-extent";
    "Mod+Shift+R" = "window-cycle-primary-extent-back";
    "Mod+Minus" = "window-modify-primary-extent -0.02";
    "Mod+Equal" = "window-modify-primary-extent +0.02";
    "Mod+Ctrl+Minus" = "window-modify-secondary-extent -0.02";
    "Mod+Ctrl+Equal" = "window-modify-secondary-extent +0.02";
    # On brackets, so comma and period focus screens as in Mango.
    "Mod+BracketLeft" = "window-consume-left";
    "Mod+BracketRight" = "window-consume-right";
    "Mod+Ctrl+BracketLeft" = "window-consume-from-left";
    "Mod+Ctrl+BracketRight" = "window-consume-from-right";
    "Mod+W" = once "column-toggle-tabbed";
    "Mod+Alt+Left" = "column-focus-tab-previous";
    "Mod+Alt+Right" = "column-focus-tab-next";
    "Mod+Alt+H" = "column-focus-tab-previous";
    "Mod+Alt+L" = "column-focus-tab-next";
    "Mod+WheelUp" = "window-focus-left";
    "Mod+WheelDown" = "window-focus-right";
    "Mod+O" = once "overview-toggle";

    # Screens
    "Mod+Page_Up" = "output-focus-previous";
    "Mod+Page_Down" = "output-focus-next";
    "Mod+Shift+Page_Up" = "window-move-to-output-previous";
    "Mod+Shift+Page_Down" = "window-move-to-output-next";
    "Mod+Ctrl+Page_Up" = "workspace-move-to-output-previous";
    "Mod+Ctrl+Page_Down" = "workspace-move-to-output-next";
    # Mango's screen chords.
    "Mod+Comma" = "output-focus-previous";
    "Mod+Period" = "output-focus-next";
    "Mod+Shift+Comma" = "window-move-to-output-previous";
    "Mod+Shift+Period" = "window-move-to-output-next";
    "Mod+Ctrl+Comma" = "workspace-move-to-output-previous";
    "Mod+Ctrl+Period" = "workspace-move-to-output-next";
    "Mod+Shift+O" = once "workspace-swap-active-output-next";

    # Scratchpad
    "Mod+Space" = "scratchpad-toggle";
    "Mod+Shift+Space" = once "window-move-to-scratchpad";
    "Mod+Ctrl+Space" = once "window-restore-from-scratchpad";
    "Mod+Tab" = "scratchpad-focus-next";
  }
  # Sideways moves take the whole column, as in Umbriel's defaults.
  // concatMapAttrs (key: dir: {
    "Mod+${key}" = "window-focus-${dir}";
    "Mod+Shift+${key}" =
      if dir == "left" || dir == "right" then "column-move-${dir}" else "window-move-${dir}";
  }) directions
  // listToAttrs (
    concatMap (
      n:
      let
        i = toString n;
      in
      [
        (nameValuePair "Mod+${i}" "workspace-switch --index ${i}")
        (nameValuePair "Mod+Shift+${i}" "window-move-to-workspace --index ${i}")
      ]
    ) (range 1 9)
  );

  # The frame colour behind the windows; a script, so the colour's "#" is
  # not read as a shell comment.
  background = pkgs.writeShellScript "umbriel-background" ''
    exec ${getExe pkgs.swaybg} -c '#${palette.frame}'
  '';

  settings = {
    general = {
      mod_key = "Super";
      # The keybind cheatsheet opens on Mod+Slash, not at login.
      show_cheatsheet = false;
      # The browser on workspace 1 and Emacs on 2 at login (window_rule).
      autostart = [
        "${background}"
        (getExe hm.programs.zen-browser.finalPackage)
        (getExe hm.programs.emacs.finalPackage)
      ];
    };

    # The COSMIC module sets QT_QPA_PLATFORMTHEME=cosmic system-wide.
    environment = {
      QT_QPA_PLATFORMTHEME = "gtk3";
      GTK_THEME = "adw-gtk3-dark";
    };

    # Keyboard and touchpad as in Mango (mango/compositor.nix) and COSMIC.
    input = {
      keyboard = {
        layout = "eu";
        options = "terminate:ctrl_alt_bksp,caps:ctrl_modifier";
        repeat_delay = 600;
        repeat_rate = 25;
      };
      touchpad = {
        tap = true;
        tap_and_drag = true;
        drag_lock = "off";
        natural_scroll = true;
        disable_while_typing = true;
        # A two-finger click anywhere is a right click.
        click_method = "clickfinger";
      };
      cursor = {
        theme = "Adwaita";
        size = 24;
      };
      # The window under the pointer takes focus; only clicks raise it.
      focus.follows_mouse = "sloppy";
    };

    # The session palette (common.nix). App-coloured borders, so a border
    # only shows on the focused window; tabs drawn like the rail's capsules,
    # as Mango's deck tabs are.
    appearance = {
      border_width = 2;
      corner_radius = 18;
      tab_bar = {
        height = 34;
        corner_radius = 14;
        padding = 12;
        font = "sans-serif DemiBold 10.5";
      };
    };
    # Tile, as Mango starts every tag; Umbriel's own default is scrolling.
    layout = {
      mode = "master";
      gap = 12;
    };
    colors = {
      border = {
        focused = color palette.fg;
        unfocused = color palette.app;
      };
      tab_bar = {
        background = color palette.island;
        text = color palette.dim;
        active = color palette.fg;
        active_text = color palette.onAccent;
        active_unfocused = color palette.raised;
        active_unfocused_text = color palette.fg;
      };
    };

    inherit keybinds;

    # Each display's own settings (modules.wm.displays.monitors), in a
    # section of only those keys: Umbriel then keeps the modes and
    # positions kanshi gives the displays.
    output = mapAttrs (
      _: m:
      filterAttrs (_: v: v != null) {
        inherit (m) vrr hdr;
        color_profile = m.colorProfile;
        sdr_gamut = m.sdrGamut;
        bit_depth = m.bitDepth;
      }
    ) cfg.displays.monitors;

    # Panel off while the lid is closed on a dock, as in Mango. Umbriel also
    # runs the command for the current state once at start.
    events = {
      lid_close = getExe lidSync;
      lid_open = "${getExe lidSync} open";
    };

    window_rule = [
      # Only Zen windows opened at login (the first 60 s, see below).
      {
        match.app_id = "^zen-beta$";
        match.at_startup = true;
        default_workspace = 1;
      }
      # Only the Emacs frame opened at login; later frames open where the
      # user is. Umbriel has no once-only rule like Mango's
      # window_rule_once, so this matches any frame in the first 60 s.
      {
        match.app_id = "^emacs$";
        match.at_startup = true;
        default_workspace = 2;
      }
    ];
  };

  # The share chooser's two jq filters (rail-share-pick in scripts.nix):
  # the contract's sample request, a title with parentheses and a newline,
  # a screen pick, a window pick and a cancel.
  shareChooserTest =
    pkgs.runCommand "umbriel-share-chooser-test" { nativeBuildInputs = [ pkgs.jq ]; }
      ''
        fail() {
          echo "modules/wm/umbriel/share-*.jq: $1; fix the filter" >&2
          exit 1
        }
        cat > request.json <<'EOF'
        {"multiple":false,"types":["monitor","window"],
         "outputs":[{"name":"DP-1","title":"DP-1","description":"Samsung Odyssey","width":3840,"height":2160,"focused":false},
                    {"name":"eDP-1","title":"eDP-1","description":"","width":1920,"height":1200,"focused":true}],
         "windows":[{"identifier":"ab12","app_id":"emacs","title":"plan.md (draft)\nline2"}]}
        EOF
        printf '%s\n' 'Monitor: eDP-1' 'Monitor: DP-1 Samsung Odyssey' 'Window: plan.md (draft) line2 (ab12)' > lines.want
        jq -r -f ${./share-request.jq} request.json > lines.got
        cmp -s lines.want lines.got || fail "request lines differ: $(cat lines.got)"

        pick() { printf '%s\n' "$1" | jq -R -c -f ${./share-pick.jq}; }
        [ "$(pick 'Monitor: DP-1 Samsung Odyssey')" = '{"selections":[{"kind":"monitor","output":"DP-1"}]}' ] ||
          fail "screen pick"
        [ "$(pick 'Window: plan.md (draft) line2 (ab12)')" = '{"selections":[{"kind":"window","identifier":"ab12"}]}' ] ||
          fail "window pick"
        [ -z "$(pick "")" ] || fail "cancel gives output"
        touch $out
      '';

  # `umbriel config validate` rejects unknown keys and actions; a typo or an
  # upstream rename fails the build instead of the login (SC-006).
  umbrielConfig =
    pkgs.runCommand "umbriel-config.toml"
      {
        src = (pkgs.formats.toml { }).generate "umbriel-config-unchecked.toml" settings;
      }
      ''
        export HOME=$TMPDIR
        if ! ${getExe umbriel} config validate -c "$src"; then
          echo "modules/wm/umbriel/default.nix: umbriel config validate failed; fix the settings" >&2
          exit 1
        fi
        cp "$src" $out
      '';
in
{
  options.modules.wm.umbriel.enable = mkEnableOption "Umbriel as a compositor of the session";

  config = mkIf cfg.umbriel.enable {
    programs.umbriel.enable = true;
    system.extraDependencies = [ shareChooserTest ];

    # Portals in the Umbriel session (XDG_CURRENT_DESKTOP=umbriel), as
    # Mango's in mango/portal.nix: Umbriel's own backend for capture and
    # shortcuts, gtk for the rest, gnome-keyring for secrets.
    xdg.portal.config.umbriel = {
      default = [ "gtk" ];
      "org.freedesktop.impl.portal.ScreenCast" = [ "umbriel" ];
      "org.freedesktop.impl.portal.Screenshot" = [ "umbriel" ];
      "org.freedesktop.impl.portal.GlobalShortcuts" = [ "umbriel" ];
      "org.freedesktop.impl.portal.InputCapture" = [ "umbriel" ];
      "org.freedesktop.impl.portal.Inhibit" = [ "gtk" ];
      "org.freedesktop.impl.portal.Secret" = [ "gnome-keyring" ];
    };

    # The greeter puts the default session first (research R14): Mango
    # when both are on.
    services.displayManager.defaultSession = mkIf cfg.greeter.enable (
      mkDefault (if cfg.mango.enable then "mango" else "umbriel")
    );

    home-manager.users.${config.user.username} = {
      # The rail's picker chooses what to share (research R8).
      xdg.configFile."xdg-desktop-portal-umbriel/config.toml".source =
        (pkgs.formats.toml { }).generate "xdg-desktop-portal-umbriel.toml"
          {
            screencast.chooser_cmd = getExe railSharePick;
          };

      xdg.configFile."umbriel/config.toml" = {
        source = umbrielConfig;
        # A store symlink swap may not trip Umbriel's file watcher.
        # Activation runs outside the session; Umbriel publishes
        # UMBRIEL_SOCKET to the user manager.
        onChange = ''
          export XDG_RUNTIME_DIR="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
          if ${config.systemd.package}/bin/systemctl --user -q is-active umbriel.service; then
            eval "$(${config.systemd.package}/bin/systemctl --user show-environment \
              | grep -E '^(UMBRIEL_SOCKET|WAYLAND_DISPLAY)=' | sed 's/^/export /')"
            ${getExe umbriel} msg config-reload || echo "umbriel config-reload failed" >&2
          fi
        '';
      };
    };
  };
}
