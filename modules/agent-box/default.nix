# The root half of the agent box: one boundary around each agent session.
# specs/030-agent-box. The path policy itself is a Home Manager module,
# workstation/agents/box.nix, and lib/mkNixosConfiguration.nix hands it over.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.modules.agent-box;

  limit = lib.types.strMatching "^([0-9]+[KMGT]?|[0-9]+%|infinity)$";
  pathList =
    args: description:
    lib.mkOption {
      type = lib.types.listOf (import ./path-type.nix lib args);
      default = [ ];
      inherit description;
    };

  agent-box-root = pkgs.writeShellApplication {
    name = "agent-box-root";
    # Runs as root: nothing may come from the caller's PATH.
    inheritPath = false;
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gawk
      pkgs.getent
      pkgs.git
      pkgs.gnugrep
      pkgs.jq
      pkgs.systemd
      pkgs.util-linux
    ];
    # SC2016: the single-quoted `bash -c` scripts take their values as arguments.
    excludeShellChecks = [ "SC2016" ];
    text = builtins.readFile ../../scripts/agent-box-root.sh;
  };

  tools = [
    pkgs.coreutils
    pkgs.findutils
    pkgs.git
    pkgs.gnugrep
    pkgs.jq
    pkgs.util-linux
  ];
  agent-box = pkgs.writeShellApplication {
    name = "agent-box";
    runtimeInputs = tools;
    # SC2016: the single-quoted `bash -c` scripts take their values as arguments.
    excludeShellChecks = [ "SC2016" ];
    # The script takes this prefix off PATH again for the command it starts.
    text = ''
      tool_path=${lib.makeBinPath tools}
    ''
    + builtins.readFile ../../scripts/agent-box.sh;
  };
in
{
  options.modules.agent-box = {
    enable = lib.mkEnableOption "boxes that confine agent sessions to one project";

    memoryMax = lib.mkOption {
      type = limit;
      default = "60%";
      description = ''
        MemoryMax for all boxes together. Above it the kernel OOM-kills inside
        agents.slice, so Emacs and the desktop survive.
      '';
    };

    swapMax = lib.mkOption {
      type = limit;
      default = "25%";
      description = ''
        MemorySwapMax for all boxes together, relative to swap size. Without it
        a leak fills the swap before the memory limit triggers an OOM kill.
      '';
    };

    policy = {
      statePaths = pathList { } "Paths outside the project that every box can write.";
      hiddenPaths = pathList { spaces = true; } "Credentials and sockets that no box can read or reach.";
      containerPaths = pathList { } "Container and VM sockets, hidden like hiddenPaths.";
      secretFiles = pathList { } ''
        Decrypted sops secrets that a box can read. The rest of the user's
        secrets.d does not exist in a box.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [
      agent-box
      agent-box-root
    ];

    # Root-owned, so the caller of agent-box-root cannot change the policy.
    environment.etc."agent-box/policy.json".text = builtins.toJSON cfg.policy;

    systemd.tmpfiles.rules = [ "d /run/agent-box 0755 root root -" ];

    systemd.slices.agents = {
      description = "Coding agents (memory-limited)";
      sliceConfig = {
        MemoryMax = cfg.memoryMax;
        MemorySwapMax = cfg.swapMax;
      };
    };

    # The path is stable across generations, so a session that started before a
    # switch can still use it.
    security.sudo.extraRules = [
      {
        users = [ config.user.username ];
        commands = [
          {
            command = "/run/current-system/sw/bin/agent-box-root";
            options = [ "NOPASSWD" ];
          }
        ];
      }
    ];
  };
}
