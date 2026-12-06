# Remote Claude sessions (specs/028-remote-claude-sessions): every Claude
# instance runs in a Rex tab on its project's machine and leaves an instance
# record in `stateDir` there; one owner Emacs serves it. The Emacs side is
# workstation/emacs/packages/claude-remote.el; see
# docs/adr/0014-claude-instances-run-in-rex-tabs.md.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.agents.remoteSessions;

  # Runs emacsclient against the Emacs that owns the instance named in
  # CLAUDE_REMOTE_SESSION (contracts/claude-ui-emacsclient.md). Exit 3: no
  # owner, nothing was sent. No `-a`: a server that does not answer fails with
  # emacsclient's own code, which callers treat like 3.
  uiEmacsclient = pkgs.writeShellApplication {
    name = "claude-ui-emacsclient";
    text = ''
      session=''${CLAUDE_REMOTE_SESSION:-}
      case $session in
        "" | */* | .*) exit 3 ;;
      esac
      state=${lib.escapeShellArg cfg.stateDir}
      record="$state/$session.json"
      server="$state/$session.server"
      [ -f "$record" ] || exit 3
      owner=$(${lib.getExe pkgs.jq} -c '.owner // null' "$record" 2>/dev/null) || exit 3
      if [ -z "$owner" ] || [ "$owner" = null ]; then
        exit 3
      fi
      [ -f "$server" ] || exit 3
      exec ${config.programs.emacs.finalPackage}/bin/emacsclient -f "$server" "$@"
    '';
  };
in
{
  options.agents.remoteSessions = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Whether Claude instances may run on another machine and be taken up
        from any Emacs (spec 028, remote Claude sessions). Off means no
        `claude-ui-emacsclient` or `claude-ide-proxy`, no sandbox rule for the state directory,
        and the commit gate as before.
      '';
    };

    stateDir = lib.mkOption {
      type = lib.types.str;
      default = "${config.xdg.stateHome}/claude-rex";
      readOnly = true;
      description = ''
        Directory of the instance records, server files and launchers on
        this machine. Named once here and passed to the shell command, the
        sandbox and Emacs: Emacs reads it, on this machine or over TRAMP,
        from `~/.config/claude-rex/state-dir' (under HOME whatever
        `xdg.configHome' is), falling back to `$XDG_STATE_HOME/claude-rex'
        without that file.
      '';
    };

    uiEmacsclient = lib.mkOption {
      type = lib.types.package;
      default = uiEmacsclient;
      readOnly = true;
      internal = true;
      description = ''
        `claude-ui-emacsclient`, for the commit gate and the EDITOR wrapper.
        Installed only when `enable` is on.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    # Publishes stateDir to Emacs (`claude-remote--state-dir-file'). A literal
    # path under HOME, not xdg.configFile: Emacs finds it without knowing
    # this machine's XDG variables.
    home.file.".config/claude-rex/state-dir".text = cfg.stateDir + "\n";

    # claude-ide-proxy: started by each instance's launcher from PATH
    # (`claude-remote-ide-proxy-program'), so it must be on every machine
    # that runs instances.
    home.packages = [
      uiEmacsclient
      (pkgs.callPackage ./packages/claude-ide-proxy.nix { })
    ];
  };
}
