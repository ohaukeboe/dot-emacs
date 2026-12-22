# A one-shot run of `agentico session` that a Claude Code agent can start, to check agentico
# end to end with a real Claude credential (agentico specs/004, T038).
#
# The agent builds agentico and its guest itself and puts the request in requestDir:
#   agentico      out-link to the agentico package (nix build .#default)
#   config.toml   the global config; its secret file is the credential path below
#   repo/         the sample repository for --dir
#   prompt        the --prompt text
#   stdin         a FIFO (mode 0666) for follow-up messages
# The unit runs that build as the agentico user, never as root. The agent's code can read the
# token: the owner accepts this for this one token and rotates it if it leaks.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.modules.agentico-e2e;
  inDir = "/run/agentico-e2e/in";
  outDir = "/var/lib/agentico-e2e/out";
  stateDir = "/var/lib/agentico-e2e/state";

  # A copy of agentico's nix/sandbox.nft: drops every packet from a sandbox tap to the host,
  # except to the proxy port, and every forwarded one. Keep it in step with that file.
  sandboxNft = pkgs.writeText "agentico-sandbox.nft" ''
    table inet agentico {
      chain input {
        type filter hook input priority filter - 1; policy accept;
        iifname "agt-*" tcp dport 3128 accept
        iifname "agt-*" drop
      }
      chain forward {
        type filter hook forward priority filter - 1; policy accept;
        iifname "agt-*" drop
        oifname "agt-*" drop
      }
    }
  '';

  prepare = pkgs.writeShellScript "agentico-e2e-prepare" ''
    rm -rf ${outDir}
    mkdir -p ${outDir} ${stateDir}
    chmod 0700 ${stateDir}
  '';

  # exec: agentico becomes the main process, so "systemctl kill --kill-whom=main -s INT"
  # reaches only it, as Ctrl-C does. <> opens the FIFO read-write, so stdin never ends.
  # With a file "daemon" in the request, the unit runs the daemon instead (agentico specs/005,
  # T048): it polls GitHub and starts a session for each trigger.
  run = pkgs.writeShellScript "agentico-e2e-run" ''
    if [ -e ${inDir}/daemon ]; then
      exec ${inDir}/agentico/bin/agentico --config ${inDir}/config.toml \
        > ${outDir}/events.jsonl 2> ${outDir}/stderr
    fi
    exec ${inDir}/agentico/bin/agentico session \
      --config ${inDir}/config.toml --repo e2e/sample --dir ${inDir}/repo \
      --prompt "$(cat ${inDir}/prompt)" \
      <> ${inDir}/stdin > ${outDir}/events.jsonl 2> ${outDir}/stderr
  '';

  # systemd sets EXIT_STATUS and SERVICE_RESULT for ExecStopPost.
  collect = pkgs.writeShellScript "agentico-e2e-collect" ''
    mkdir -p ${outDir}
    echo "$EXIT_STATUS" > ${outDir}/status
    echo "$SERVICE_RESULT" > ${outDir}/result
    ${pkgs.sqlite}/bin/sqlite3 -json ${stateDir}/agentico.db \
      "SELECT * FROM event" > ${outDir}/store-events.json 2>&1 || true
    ${pkgs.iproute2}/bin/ip -o link show | grep -c ' agt-' > ${outDir}/leftover-taps || true
  '';
in
{
  options.modules.agentico-e2e = {
    enable = lib.mkEnableOption "the agentico end-to-end test unit for Claude Code agents";

    requestDir = lib.mkOption {
      type = lib.types.str;
      default = "/home/${config.user.username}/projects/agentico/.e2e";
      description = "Directory where the agent puts the request. The unit sees it read-only.";
    };

    tokenFile = lib.mkOption {
      type = lib.types.str;
      default = "/root/agentico-e2e-claude-token";
      description = ''
        Root-only file with the Claude token. The unit gets it as a systemd credential at
        /run/credentials/agentico-e2e.service/claude-token. Do not use a file under
        /run/secrets: sops-nix replaces that directory at each switch.
      '';
    };

    githubKeyFile = lib.mkOption {
      type = lib.types.str;
      default = "/root/agentico-e2e-github-key";
      description = ''
        Root-only file with the private key of the test GitHub App. The unit gets it as a
        systemd credential at /run/credentials/agentico-e2e.service/github-key. The unit does
        not start when this file is missing.
      '';
    };

    clientSecretFile = lib.mkOption {
      type = lib.types.str;
      default = "/root/agentico-e2e-client-secret";
      description = ''
        Root-only file with the client secret of the test GitHub App, for the web UI login
        (agentico specs/006). The unit gets it as a systemd credential at
        /run/credentials/agentico-e2e.service/client-secret. The unit does not start when this
        file is missing.
      '';
    };

    user = lib.mkOption {
      type = lib.types.str;
      default = config.user.username;
      description = "The user that may start, stop and signal the unit without a password.";
    };
  };

  config = lib.mkIf cfg.enable {
    users.users.agentico = {
      isSystemUser = true;
      group = "agentico";
    };
    users.groups.agentico = { };

    systemd.services.agentico-e2e-firewall = {
      description = "Agentico sandbox firewall (end-to-end unit)";
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        # Add, then delete: nft has no "delete if it exists" on older kernels.
        ExecStartPre = [
          "${pkgs.nftables}/bin/nft add table inet agentico"
          "${pkgs.nftables}/bin/nft delete table inet agentico"
        ];
        ExecStart = "${pkgs.nftables}/bin/nft -f ${sandboxNft}";
        ExecStop = "${pkgs.nftables}/bin/nft delete table inet agentico";
      };
    };

    # Not wanted by any target: it runs only when started.
    systemd.services.agentico-e2e = {
      description = "Agentico end-to-end session";
      requires = [ "agentico-e2e-firewall.service" ];
      after = [
        "network-online.target"
        "agentico-e2e-firewall.service"
      ];
      wants = [ "network-online.target" ];
      # As agentico's nix/module.nix: ip makes the taps, tar copies the repository in.
      path = [
        pkgs.iproute2
        pkgs.gnutar
      ];
      serviceConfig = {
        Type = "exec";
        User = "agentico";
        Group = "agentico";
        SupplementaryGroups = [ "kvm" ];
        AmbientCapabilities = "CAP_NET_ADMIN";
        CapabilityBoundingSet = "CAP_NET_ADMIN";
        DeviceAllow = [
          "/dev/kvm rw"
          "/dev/net/tun rw"
        ];
        LoadCredential = [
          "claude-token:${cfg.tokenFile}"
          "github-key:${cfg.githubKeyFile}"
          "client-secret:${cfg.clientSecretFile}"
        ];
        BindReadOnlyPaths = "${cfg.requestDir}:${inDir}";
        StateDirectory = "agentico-e2e";
        StateDirectoryMode = "0755";
        ExecStartPre = prepare;
        ExecStart = run;
        ExecStopPost = collect;
        # 130: the session was cancelled by SIGINT (agentico contracts/cli.md).
        SuccessExitStatus = "130";
        RuntimeMaxSec = "1h";
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
      };
    };

    # Lets the user start, stop and signal this one unit without a password.
    security.polkit.extraConfig = ''
      polkit.addRule(function (action, subject) {
        if (action.id == "org.freedesktop.systemd1.manage-units" &&
            action.lookup("unit") == "agentico-e2e.service" &&
            subject.user == "${cfg.user}" &&
            ["start", "stop", "restart", "kill"].indexOf(action.lookup("verb")) >= 0) {
          return polkit.Result.YES;
        }
      });
    '';
  };
}
