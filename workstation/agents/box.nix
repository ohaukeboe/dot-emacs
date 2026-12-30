# The policy of the agent box: what a boxed agent can write, and what it cannot
# read or reach. modules/agent-box starts the boxes; lib/mkNixosConfiguration.nix
# hands these lists to its root helper. specs/030-agent-box.
{
  config,
  lib,
  pkgs,
  osConfig,
  ...
}:
let
  cfg = config.agents.box;
  pathType = import ../../modules/agent-box/path-type.nix lib;
  pathList = lib.types.listOf (pathType { });
  home = config.home.homeDirectory;

  # `%t` stays: the runtime directory needs the uid, and no other path form
  # points into it.
  expand = p: if lib.hasPrefix "~/" p then home + lib.removePrefix "~" p else p;
  covers = dir: p: lib.hasPrefix "${expand dir}/" "${expand p}/";

  # Home Manager's modules read the version, passthru and mainProgram.
  wrap =
    name: package:
    let
      launcher = pkgs.writeShellScript name ''
        # Emacs asks for the version from any directory, also from those that
        # cannot be a project.
        if [ -n "''${AGENT_BOX_BYPASS:-}" ] || [ "$*" = --version ]; then
          exec ${lib.getExe package} "$@"
        fi
        exec /run/current-system/sw/bin/agent-box run -- ${lib.getExe package} "$@"
      '';
    in
    pkgs.symlinkJoin {
      inherit (package) name version meta;
      pname = lib.getName package;
      passthru = package.passthru or { };
      paths = [ package ];
      postBuild = ''
        ln -sf ${launcher} "$out/bin/${name}"
      '';
    };
in
{
  options.agents.box = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = osConfig != null && osConfig.modules.agent-box.enable;
      defaultText = lib.literalExpression "osConfig.modules.agent-box.enable";
      description = "Prepare this home for agent boxes. Follows the NixOS option.";
    };

    statePaths = lib.mkOption {
      type = pathList;
      default = [
        "%t"
        "/tmp"
        "/var/tmp"
        "~/.cache"
        # Harnesses, and the status line's usage cache.
        "~/.claude"
        "~/.local/share/opencode"
        "~/.local/state/opencode"
        "~/.pi"
        "~/.local/share/billion-context"
        "~/.local/state/billion-context"
        "~/.local/state/claude-rex"
        "~/.local/state/agent-usage"
        # bd
        "~/.beads"
        "~/.dolt"
        "~/.config/bd"
        # MCP servers; codebase-memory and the rest keep theirs in ~/.cache.
        "~/.local/share/chrome-devtools-mcp"
        "~/.local/share/fastmcp"
        "~/.mobilecli"
        # Development environments and package managers. Not direnv's allow list
        # (~/.local/share/direnv): the user's own shell and Emacs run an .envrc
        # that is on it, so only the user approves one, outside the box.
        "~/.local/share/devenv"
        "~/.local/state/secretspec"
        "~/.local/state/nix"
        "~/.local/share/nvfetcher"
        "~/.local/share/rtk"
        "~/.local/share/uv"
        "~/.npm"
        "~/.cargo"
      ];
      description = ''
        Directories outside the project that every box can write. A box cannot
        create them, so the ones in the home directory are created at login.
        Not single files: a program outside the box that replaces the file
        takes the write access of every running box away.
      '';
    };

    hiddenPaths = lib.mkOption {
      type = lib.types.listOf (pathType {
        spaces = true;
      });
      default = [
        "~/.authinfo"
        "~/.gnupg"
        "~/.aws"
        "~/.kube"
        "~/.azure"
        "~/.config/gcloud"
        "~/.config/gh"
        "~/.config/glab-cli"
        "~/.config/sops"
        # The system secrets, with the host age key among them.
        "/run/secrets.d"
        "~/.password-store"
        "~/.local/share/keyrings"
        "~/.config/1Password"
        "~/.config/Proton Pass"
        "~/.local/share/proton-pass-cli"
        "~/.local/share/protonmail"
        # Browser profiles. The browser MCP server has its own profile.
        "~/.zen"
        "~/.config/zen"
        "~/.mozilla"
        "~/.librewolf"
        "~/.config/chromium"
        "~/.config/google-chrome"
        "~/.config/microsoft-edge"
        "~/.config/BraveSoftware"
        "~/.config/vivaldi"
        "~/.config/vivaldi-snapshot"
        "%t/gnupg"
        "%t/keyring"
        "%t/1Password-BrowserSupport.sock"
        # The session bus serves the keyring (org.freedesktop.secrets).
        "%t/bus"
      ];
      description = ''
        Credentials and sockets that no box can read or reach. Not here on
        purpose: `~/.ssh`, which holds no private key, and the user's sops
        secrets, which a box replaces with `secretFiles`.
      '';
    };

    containerPaths = lib.mkOption {
      type = pathList;
      default = [
        "/run/docker.sock"
        "/run/podman"
        "/run/libvirt"
        "%t/docker.sock"
        "%t/docker"
        "%t/podman"
      ];
      description = "Container and VM manager sockets, hidden from every box.";
    };

    secretFiles = lib.mkOption {
      type = pathList;
      default = lib.unique (
        lib.concatMap (
          server:
          lib.concatMap (value: lib.optional ((value.file or null) != null) value.file) (
            lib.attrValues (server.env or { })
          )
        ) (lib.attrValues config.programs.mcp.servers)
        ++ [ config.sops.templates."nix-github-token".path ]
      );
      defaultText = lib.literalMD "the key files of `programs.mcp.servers`, and the GitHub token of Nix";
      description = "Decrypted sops secrets that a box can read. All others do not exist in it.";
    };

    harnesses = lib.mkOption {
      type = lib.types.attrsOf lib.types.package;
      default = { };
      apply = lib.mapAttrs (if cfg.enable then wrap else _: package: package);
      description = ''
        Agent harnesses by command name. Reading an entry gives the package
        whose command starts in a box; without boxes it is the package itself.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    agents.tools.box.docs.both = [ ./box-docs.md ];

    # `:` sets the mode only on a path that the rule creates.
    systemd.user.tmpfiles.rules = map (p: "d %h${lib.removePrefix "~" p} :0700 - - -") (
      lib.filter (lib.hasPrefix "~/") cfg.statePaths
    );

    # By default all OpenCode sessions share one server, which runs their tools.
    # The box of the first session, or none, would then hold for all of them.
    xdg.configFile."opencode/service.json".text = builtins.toJSON { disabled = true; };
    # `claude --bg` has the same design: one service runs all background sessions.
    programs.claude-code.settings.disableAgentView = true;

    # Claude Code replaces ~/.claude.json, but follows a link and then replaces
    # its target. So the file moves into ~/.claude, a state path. The link takes
    # the file's place in one step, because Claude may run.
    home.activation.claudeJsonInStatePath = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      if [ ! -L "$HOME/.claude.json" ]; then
        run mkdir -p -m 0700 "$HOME/.claude"
        if [ -e "$HOME/.claude.json" ]; then
          run ln --backup=numbered "$HOME/.claude.json" "$HOME/.claude/claude.json"
        elif [ ! -e "$HOME/.claude/claude.json" ]; then
          run install -m 0600 ${pkgs.writeText "claude.json" "{}"} "$HOME/.claude/claude.json"
        fi
        run ln -sfn .claude/claude.json "$HOME/.claude.json.link"
        run mv -fT "$HOME/.claude.json.link" "$HOME/.claude.json"
      fi
    '';

    assertions =
      let
        tooWide = lib.filter (p: covers p home) cfg.statePaths;
        needed = [
          "/nix/var/nix/daemon-socket"
          "%t/emacs"
          "%t/${config.services.ssh-agent.socket}"
          # The helper covers this one itself and binds secretFiles into it.
          "%t/secrets.d"
        ]
        ++ cfg.secretFiles;
        clashes = lib.filter (h: lib.any (covers h) needed) (cfg.hiddenPaths ++ cfg.containerPaths);
      in
      [
        {
          assertion = osConfig != null && osConfig.modules.agent-box.enable;
          message = ''
            agents.box.enable is set, but modules.agent-box.enable is off, so nothing can start a
            box. Turn it on in common/nixos-default.nix, or turn agents.box.enable off.
          '';
        }
        {
          assertion = tooWide == [ ];
          message = ''
            agents.box.statePaths has ${lib.concatStringsSep ", " tooWide}, which contains the home
            directory, so every box could write all of it. Name the directories that a tool needs
            in workstation/agents/box.nix.
          '';
        }
        {
          assertion = clashes == [ ];
          message = ''
            agents.box hides ${lib.concatStringsSep ", " clashes}, which covers the Nix, Emacs or
            SSH agent socket or a file in agents.box.secretFiles. Remove the entry from
            hiddenPaths or containerPaths in workstation/agents/box.nix.
          '';
        }
      ];
  };
}
