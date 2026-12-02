# Known display setups, applied by kanshi.
{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.modules.wm;

  inherit (import ./common.nix { inherit config lib pkgs; })
    sessionTarget
    bindToSession
    lidSync
    ;

  panel = cfg.displays.internal;

  kanshiProfile = name: outputs: {
    profile = {
      inherit name outputs;
      exec = [ (getExe lidSync) ];
    };
  };

  kanshiOutput =
    o:
    {
      inherit (o) criteria;
      status = if o.enable then "enable" else "disable";
      position = "${toString o.position.x},${toString o.position.y}";
    }
    // optionalAttrs (o.mode != null) { inherit (o) mode; }
    // optionalAttrs (o.scale != null) { scale = o.scale * 1.0; }
    // optionalAttrs (o.transform != null) { inherit (o) transform; };

  # Umbriel's own settings of one display (docs/user/outputs.md of
  # Umbriel); null leaves Umbriel's default.
  monitorType = types.submodule {
    options = {
      vrr = mkOption {
        type = types.nullOr (
          types.enum [
            "disabled"
            "always"
            "fullscreen"
            "fullscreen_any"
          ]
        );
        default = null;
        description = "Variable refresh policy; Umbriel's default is disabled.";
      };
      hdr = mkOption {
        type = types.nullOr (
          types.enum [
            "off"
            "on"
            "auto"
            "fullscreen"
          ]
        );
        default = null;
        description = "HDR policy; Umbriel's default is off.";
      };
      colorProfile = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = ''"none", "edid", or the path of an ICC profile.'';
      };
      sdrGamut = mkOption {
        type = types.nullOr (
          types.enum [
            "native"
            "srgb"
          ]
        );
        default = null;
        description = "SDR gamut while a colour profile describes the panel.";
      };
      bitDepth = mkOption {
        type = types.nullOr (
          types.enum [
            8
            10
          ]
        );
        default = null;
        description = "Render bit depth of SDR output.";
      };
    };
  };

  outputType = types.submodule {
    options = {
      criteria = mkOption {
        type = types.nonEmptyStr;
        description = ''Output name or "Make Model Serial", as kanshi(5) matches.'';
      };
      enable = mkOption {
        type = types.bool;
        default = true;
      };
      mode = mkOption {
        type = types.nullOr (types.strMatching "[0-9]+x[0-9]+(@[0-9.]+(Hz)?)?");
        default = null;
        description = "WxH[@R]; null uses the preferred mode.";
      };
      # Unsigned: XWayland misplaces clicks on negative coordinates (mango docs).
      position = {
        x = mkOption {
          type = types.ints.unsigned;
          default = 0;
        };
        y = mkOption {
          type = types.ints.unsigned;
          default = 0;
        };
      };
      scale = mkOption {
        type = types.nullOr types.numbers.positive;
        default = null;
      };
      # A rotated display may turn portrait, which picks its layout cycle (mango-layout).
      transform = mkOption {
        type = types.nullOr (
          types.enum [
            "normal"
            "90"
            "180"
            "270"
            "flipped"
            "flipped-90"
            "flipped-180"
            "flipped-270"
          ]
        );
        default = null;
        description = "Rotation as kanshi(5) takes it; null leaves the display unrotated.";
      };
    };
  };
in
{
  options.modules.wm.displays = {
    internal = mkOption {
      type = types.nonEmptyStr;
      default = "eDP-1";
      description = "Output name of the laptop panel.";
    };

    setups = mkOption {
      type = types.attrsOf (
        types.submodule {
          options.outputs = mkOption {
            type = types.nonEmptyListOf outputType;
            description = "Every output of this setup; matched as a whole set.";
          };
        }
      );
      default = { };
      description = ''
        Known display setups, applied by kanshi when exactly these outputs
        are connected. Print the current one with `wm-display-setup <name>`.
        Unknown setups get Mango's auto placement (right of the panel).
      '';
    };
  };

  options.modules.wm.displays.monitors = mkOption {
    type = types.attrsOf monitorType;
    default = { };
    example = literalExpression ''
      {
        "Samsung Electric Company Odyssey G80SD H1AK500000" = {
          vrr = "fullscreen";
          hdr = "auto";
        };
      }
    '';
    description = ''
      Umbriel's own settings of each display, whatever setup it is part
      of: variable refresh, HDR, colour profile and bit depth. Keyed by the
      name Umbriel's [output.<name>] section takes: "Make Model Serial" as
      `umbriel outputs` prints it (Config name), or a connector. Mango
      ignores them. The displays card's Copy as setup prints them.
    '';
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = !(cfg.displays.setups ? undocked);
        message = ''
          modules/wm/displays.nix: modules.wm.displays.setups.undocked is
          reserved for the generated panel-only profile; rename that setup.
        '';
      }
    ]
    ++ concatLists (
      mapAttrsToList (
        name: s:
        let
          crits = map (o: o.criteria) s.outputs;
        in
        [
          {
            assertion = length crits == length (unique crits);
            message = ''
              modules/wm/displays.nix: modules.wm.displays.setups.${name} lists
              the same criteria twice; rename or remove the duplicate output.
            '';
          }
          {
            assertion = any (o: o.enable) s.outputs;
            message = ''
              modules/wm/displays.nix: modules.wm.displays.setups.${name} has
              no enabled output; enable at least one.
            '';
          }
        ]
      ) cfg.displays.setups
    );

    home-manager.users.${config.user.username} = {
      services.kanshi = {
        enable = true;
        systemdTarget = sessionTarget;
        settings = [
          (kanshiProfile "undocked" [
            {
              criteria = panel;
              status = "enable";
              position = "0,0";
            }
          ])
        ]
        ++ mapAttrsToList (name: s: kanshiProfile name (map kanshiOutput s.outputs)) cfg.displays.setups;
      };
      # kanshi takes one target and Requires it, which would start Mango's
      # target inside an Umbriel session; with Umbriel it follows both.
      systemd.user.services.kanshi = mkIf cfg.umbriel.enable (
        recursiveUpdate bindToSession { Unit.Requires = mkForce [ ]; }
      );
    };
  };
}
