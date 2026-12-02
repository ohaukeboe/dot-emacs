# Mango as a compositor of the session (modules/wm): the package and its
# session target. Its config is compositor.nix, its portals portal.nix.
{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.modules.wm.mango;
in
{
  options.modules.wm.mango.enable = mkEnableOption "Mango as a compositor of the session";

  config = mkIf cfg.enable {
    programs.mango.enable = true;
    programs.mango.package =
      pkgs.expiringOverride
        {
          pkg = pkgs.mangowc;
          brokenAt = "0.18.6";
          reason = "deck tab strip slides along with a window moved into the stack";
        }
        (
          p:
          p.overrideAttrs (old: {
            patches = (old.patches or [ ]) ++ [ ./patches/deck-tab-strip-anchor.patch ];
          })
        );
    # Ships mango-session.target; nixpkgs' programs.mango does not add it.
    systemd.packages = [ config.programs.mango.package ];
  };
}
