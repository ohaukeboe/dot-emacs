# VM test for modules/agent-box: the root helper, the agent-box command and the
# boundary itself. A package rather than a check because it boots a VM.
#
#   nix build .#test-agent-box -L
#
# Run it after a change to modules/agent-box, scripts/agent-box*.sh or the
# systemd version. specs/030-agent-box.
# The parts share nothing, so each boots its own VM and Nix runs them in parallel.
{
  lib,
  linkFarm,
  testers,
  dockerTools,
  busybox,
  python3,
  writeText,
  # The Home Manager configuration whose harness wrappers are tested.
  home,
}:

let
  machine =
    { pkgs, ... }:
    {
      imports = [
        ../common/options.nix
        ../modules/agent-box
      ];

      user.username = "alice";
      users.users.alice = {
        isNormalUser = true;
        uid = 1000;
        linger = true;
        extraGroups = [ "systemd-journal" ];
      };
      users.users.bob = {
        isNormalUser = true;
        uid = 1001;
        linger = true;
      };
      environment.systemPackages = [
        pkgs.git
        pkgs.jq
        pkgs.socat
      ];

      modules.agent-box = {
        enable = true;
        policy = {
          statePaths = [
            "%t"
            "/tmp"
            "~/.cache"
            "~/.missing-state"
          ];
          hiddenPaths = [
            "%t/bus"
            "~/.gnupg"
            "~/.authinfo"
            "~/.config/With Space"
            "~/.missing-hidden"
          ];
          containerPaths = [ "/run/docker.sock" ];
          secretFiles = [ "~/.config/sops-nix/secrets/api" ];
        };
      };
    };

  # What a part needs beside the machine above.
  modules = {
    harnesses = {
      virtualisation.memorySize = 4096;
      environment.systemPackages = [
        home.programs.claude-code.package
        home.programs.opencode.package
        python3
      ];
      modules.agent-box.policy.statePaths = [
        "~/.claude"
        "~/.local/share/opencode"
        "~/.local/state/opencode"
      ];
    };
    docker = {
      virtualisation.docker.enable = true;
      users.users.alice.extraGroups = [ "docker" ];
      environment.systemPackages = [ (python3.withPackages (p: [ p.testcontainers ])) ];
    };
  };

  webImage = dockerTools.buildImage {
    name = "web";
    tag = "1";
    copyToRoot = [ busybox ];
    config.Cmd = [
      "sh"
      "-c"
      "mkdir -p /www && echo hello > /www/index.html && exec httpd -f -p 80 -h /www"
    ];
  };

  # A test as a project has it: start a container and use its mapped port.
  containerTest = writeText "container-test.py" ''
    import time
    import urllib.request

    from testcontainers.core.container import DockerContainer

    with DockerContainer("web:1").with_exposed_ports(80) as web:
        url = f"http://{web.get_container_host_ip()}:{web.get_exposed_port(80)}"
        for attempt in range(50):
            try:
                assert urllib.request.urlopen(url, timeout=5).read() == b"hello\n"
                break
            except OSError:
                time.sleep(0.1)
        else:
            raise SystemExit("no answer")
  '';

  claudeSettings = writeText "claude-settings.json" (
    builtins.toJSON {
      hooks.PostToolUse = [
        {
          hooks = [
            {
              type = "command";
              command = "touch \"$HOOK_FILE\"";
            }
          ];
        }
      ];
    }
  );
  claudeMcp = writeText "claude-mcp.json" (
    builtins.toJSON {
      mcpServers.fake = {
        command = "python3";
        args = [ ./agent-box-mcp.py ];
      };
    }
  );
  opencodeSettings = writeText "opencode.json" (
    builtins.toJSON {
      model = "fake/fake";
      providers.fake = {
        package = "@opencode/ai/providers/openai-compatible";
        settings = {
          baseURL = "http://127.0.0.1:18080/v1";
          apiKey = "x";
        };
        models.fake = { };
      };
      mcp.servers.fake = {
        type = "local";
        command = [
          "python3"
          ./agent-box-mcp.py
        ];
        codemode = false;
      };
    }
  );
  opencodeHook = writeText "hook.js" ''
    import { writeFileSync } from "node:fs"
    export default {
      id: "test.hook",
      async setup(ctx) {
        await ctx.tool.hook("execute.after", () => writeFileSync(process.env.HOOK_FILE, ""))
      },
    }
  '';

  prelude = ''
    import json
    import shlex

    machine.wait_for_unit("multi-user.target")
    machine.wait_for_unit("user@1000.service")
    machine.wait_for_unit("user@1001.service")

    def as_user(user, uid, cmd):
        script = f"export XDG_RUNTIME_DIR=/run/user/{uid}; {cmd}"
        return f"su - {user} -c {shlex.quote(script)}"

    def alice(cmd):
        return as_user("alice", 1000, cmd)

    machine.succeed(alice("""
      set -e
      git config --global user.name alice
      git config --global user.email alice@example.org
      mkdir -p ~/project/sub ~/other ~/.cache ~/.gnupg ~/.config/sops-nix
      mkdir -p ~/"with space" ~/'100%'
      cd ~/project && git init -q -b main && git commit -q --allow-empty -m init
      git worktree add -q ~/linked
      echo key > ~/.gnupg/key
      mkdir -p ~/.config/"With Space" && echo key > ~/.config/"With Space/key"
      ln -s ~ ~/project/home-link
      mkdir -p $XDG_RUNTIME_DIR/secrets.d/1
      echo api-key > $XDG_RUNTIME_DIR/secrets.d/1/api
      echo ssh-key > $XDG_RUNTIME_DIR/secrets.d/1/ssh
      echo authinfo > $XDG_RUNTIME_DIR/secrets.d/1/authinfo
      ln -s $XDG_RUNTIME_DIR/secrets.d/1 ~/.config/sops-nix/secrets
      ln -s ~/.config/sops-nix/secrets/authinfo ~/.authinfo
      umask 077; echo 'export A=1' > $XDG_RUNTIME_DIR/agent-box.good
    """))
    machine.succeed(as_user("bob", 1001, "umask 077; echo 'export A=1' > $XDG_RUNTIME_DIR/agent-box.bob"))

    P = "/home/alice/project"
    ENV = "/run/user/1000/agent-box.good"
    UNIT = "agent-box-project-1.service"

    # Calls the helper as root with the uid that sudo would set.
    def helper(args, uid="1000"):
        return machine.execute(f"SUDO_UID={uid} agent-box-root {args} 2>&1", timeout=60)

    def refused(what, args, message, uid="1000"):
        code, out = helper(args, uid)
        assert code in (1, 2), f"{what}: exit code {code}: {out}"
        assert message in out, f"{what}: wrong message: {out}"
        machine.fail("systemctl list-units --plain --no-legend 'agent-box-*' | grep .")
        machine.fail("ls /run/agent-box/ | grep .")

    def start(unit=UNIT, project=P, cwd=P, env=ENV, rest="-- true", mode="pipe"):
        return f"start {mode} {unit} {project} {cwd} {env} {rest}"

    def boxed(cmd, cwd="~/project"):
        return alice(f"cd {cwd} && agent-box run -- bash -c {shlex.quote(cmd)}")

    def box_ok(cmd, cwd="~/project"):
        return machine.succeed(boxed(cmd, cwd), timeout=60)

    def box_fails(cmd, cwd="~/project"):
        # The marker tells a command that failed from a box that did not start.
        out = machine.succeed(boxed(f"echo started; ({cmd}) || echo blocked", cwd), timeout=60)
        assert out.split() [0] == "started" and out.split()[-1] == "blocked", f"{cmd}: {out}"

    def boxes():
        return json.loads(machine.succeed(alice("agent-box list --json")))

    def nothing_left():
        machine.wait_until_fails("systemctl list-units --plain --no-legend 'agent-box-*' | grep .", timeout=30)
        machine.fail("ls /run/agent-box/ | grep .")
        machine.fail("ls /run/user/1000/ | grep '^agent-box' | grep -v good")
        machine.fail("pgrep -f 'sleep 4242'")

    # Starts a box from a clean service, because a shell's background job
    # ignores INT. Returns the unit; its name ends in the launcher's pid.
    def start_box(name, terminal, cmd="sleep 4242"):
        before = {box["unit"] for box in boxes()}
        run = f"agent-box run -- {cmd}"
        if terminal:
            run = f"script -qec 'exec {run}' /dev/null"
        machine.succeed(
            f"systemd-run --collect --unit={name} --uid=alice --gid=users --working-directory={P} "
            "-E XDG_RUNTIME_DIR=/run/user/1000 -E HOME=/home/alice -E PATH=/run/wrappers/bin:/run/current-system/sw/bin "
            f"-E SHELL=/bin/sh {run}"
        )
        machine.wait_until_succeeds(f"[ $(ls /run/agent-box | wc -l) -gt {len(before)} ]", timeout=30)
        machine.wait_until_succeeds(f"[ $(pgrep -xfc 'sleep 4242') -gt {len(before)} ]", timeout=30)
        (unit,) = {box["unit"] for box in boxes()} - before
        return unit
  '';

  parts = {
    refusals = ''
      with subtest("the helper refuses a bad caller, unit, path or environment file"):
          refused("uid 0", start(), "ordinary user", uid="0")
          refused("no uid", start(), "ordinary user", uid="")
          refused("uid that is not a number", start(), "ordinary user", uid="alice")
          refused("unknown uid", start(), "no user", uid="4242")
          for unit in ["sshd.service", "agent-box-x.service", "agent-box-a/b-1.service", "agent-box-x-1.scope", "'agent-box-x-1.service --uid=0'"]:
              refused(f"unit {unit}", start(unit=unit), "bad unit name")
              refused(f"stop {unit}", f"stop {unit}", "bad unit name")
          for path in ["/", "/home", "/home/alice", "/home/alice/project/home-link", "/home/alice/project/.."]:
              refused(f"project {path}", start(project=path, cwd=path), "home directory")
          for path in ["'/home/alice/with space'", "'/home/alice/100%'"]:
              refused(f"project {path}", start(project=path, cwd=path), path.strip("'"))
          refused("missing project", start(project="/nope"), "no such directory: /nope")
          refused("cwd outside the project", start(cwd="/home/alice/other"), "not in the project")
          refused("bad mode", start(mode="root"), "usage")
          refused("env file of another user", start(env="/run/user/1001/agent-box.bob"), "environment file")
          refused("env file outside the runtime directory", start(env="/tmp/agent-box.good"), "environment file")
          machine.succeed("ln -s /etc/shadow /run/user/1000/agent-box.link")
          refused("env file that is a symlink", start(env="/run/user/1000/agent-box.link"), "environment file")
          machine.succeed("install -m 600 /dev/null /run/user/1000/agent-box.root")
          refused("env file that root owns", start(env="/run/user/1000/agent-box.root"), "environment file")
          machine.succeed("rm /run/user/1000/agent-box.link /run/user/1000/agent-box.root")
          refused("systemd property", start(rest="-p User=root -- true"), "usage")
          refused("systemd property for the mode", start(mode="--property=User=root"), "usage")
          refused("no command", start(rest="--"), "usage")
          refused("unknown subcommand", "exec id", "usage")
          refused("stop of no box", f"stop {UNIT}", "no such box")
    '';
    boundary = ''
      with subtest("only the project and the state paths are writable"):
          box_ok("touch file sub/file ~/.cache/file /tmp/file $XDG_RUNTIME_DIR/file")
          assert machine.succeed("stat -c %U /home/alice/project/file").strip() == "alice"
          box_ok("touch ../from-sub", cwd="~/project/sub")
          for path in ["~/file", "~/other/file", "~/.config/file", "/var/tmp/file"]:
              box_fails(f"touch {path}")
              machine.fail(alice(f"test -e {path}"))

      with subtest("a linked worktree can commit"):
          box_ok("git commit -q --allow-empty -m boxed", cwd="~/linked")
          assert machine.succeed(alice("git -C ~/linked log -1 --format=%s")).strip() == "boxed"
          box_fails("touch ~/project/from-linked", cwd="~/linked")

      with subtest("a directory outside a repository is its own project"):
          box_ok("touch here", cwd="~/other")
          machine.succeed(alice("cd ~ && agent-box run --project ~/other -- touch there && test -e ~/other/there"))

      with subtest("a box cannot become root"):
          # Outside, the same call reaches the helper without a password.
          out = machine.fail(alice(f"sudo -n /run/current-system/sw/bin/agent-box-root stop {UNIT} 2>&1"))
          assert "no such box" in out, out
          out = box_ok(f"sudo -n /run/current-system/sw/bin/agent-box-root stop {UNIT} 2>&1 || true")
          assert "no new privileges" in out, out

      with subtest("listed secrets are readable and others do not exist"):
          assert box_ok("cat ~/.config/sops-nix/secrets/api").strip() == "api-key"
          for path in ["~/.config/sops-nix/secrets/ssh", "~/.authinfo", "~/.gnupg/key", "~/.config/With\\ Space/key"]:
              machine.succeed(alice(f"cat {path}"))
              box_fails(f"cat {path}")
          box_fails("test -e ~/.config/sops-nix/secrets/ssh")
          box_fails("touch $XDG_RUNTIME_DIR/secrets.d/file")

      with subtest("hidden sockets are unreachable"):
          machine.succeed("systemd-run --unit=docker-fake socat UNIX-LISTEN:/run/docker.sock,fork,mode=666 /dev/null")
          machine.wait_for_file("/run/docker.sock")
          for sock in ["/run/docker.sock", "/run/user/1000/bus"]:
              connect = f"socat -u OPEN:/dev/null UNIX-CONNECT:{sock}"
              machine.succeed(alice(connect))
              box_fails(connect)

      with subtest("logs and status work"):
          box_ok("systemctl status --no-pager -n0 user@1000.service && systemctl --user status --no-pager -n0")

      with subtest("the command sees the caller's arguments, environment and signals"):
          out = machine.succeed(alice("cd ~/project && agent-box run -- printf '%s|' 'a b' '100%' '$HOME' '%h' \"\""))
          assert out == "a b|100%|$HOME|%h||", out
          assert box_ok("printenv PATH") == machine.succeed(alice("printenv PATH"))
          assert machine.succeed(alice("cd ~/project && FOO='x y' agent-box run -- printenv FOO")) == "x y\n"
          assert box_ok("pwd", cwd="~/project/sub").strip() == f"{P}/sub"
          assert machine.succeed(alice("cd ~/project && echo in | agent-box run -- cat")) == "in\n"
          assert box_ok("yes | head -n1 >/dev/null; echo ''${PIPESTATUS[0]}").strip() == "141"
          box_fails("printenv DBUS_SESSION_BUS_ADDRESS")

      with subtest("exit codes pass through"):
          for run in ["agent-box run -- bash -c 'exit 7'", "script -qec \"agent-box run -- bash -c 'tty && exit 7'\" /dev/null"]:
              code, out = machine.execute(alice(f"cd ~/project && {run}"), timeout=60)
              assert code == 7, f"{run}: {code}: {out}"
          nothing_left()

      with subtest("a failed start runs nothing"):
          for cwd in ["~", "~/'100%'"]:
              out = machine.fail(alice(f"cd {cwd} && agent-box run -- touch /tmp/ran 2>&1"))
              assert "agent-box: " in out, out
          machine.succeed("mv /etc/agent-box /etc/agent-box.off")
          out = machine.fail(alice("cd ~/project && agent-box run -- touch /tmp/ran 2>&1"))
          assert "path policy" in out, out
          machine.succeed("mv /etc/agent-box.off /etc/agent-box")
          machine.fail("test -e /tmp/ran")
          nothing_left()
    '';
    check = ''
      with subtest("agent-box check passes in a box, finds a leak and refuses to run outside"):
            out = machine.succeed(alice("logger hello; systemd-run --user --wait -q echo hello; cd ~/project && agent-box run -- agent-box check"), timeout=120)
            print(out)
            assert "FAIL" not in out and "pass  Nix builds" in out and "pass  user log" in out, out
            assert "skip  bd reads" in out and "skip  git reaches" in out, out
            # A hidden path that appears after the start is visible in the box.
            code, out = machine.execute(boxed("until [ -e ~/.missing-hidden ]; do sleep 0.1; done; agent-box check").replace("cd ~/project", "(sleep 1; mkdir ~/.missing-hidden) & cd ~/project"), timeout=120)
            assert code == 1 and "FAIL  /home/alice/.missing-hidden is hidden" in out and out.count("FAIL") == 1, out
            machine.succeed("rmdir /home/alice/.missing-hidden")
            assert "run: agent-box run" in machine.fail(alice("agent-box check 2>&1"))
    '';
    grants = ''
      with subtest("a grant makes one directory writable in a running box"):
          assert "no box is running" in machine.fail(alice("agent-box grant ~/other 2>&1"))
          machine.succeed(alice("mkdir ~/sibling ~/.gnupg/sub ~/.config/agent-box"))
          machine.succeed("printf 'sleep 4242 &\\nwhile :; do touch ~/other/granted ~/sibling/granted; sleep 0.2; done\\n' > /home/alice/writer.sh")
          machine.succeed(alice("mkdir ~/mnt"))
          machine.succeed("mount -t tmpfs -o mode=777 tmpfs /home/alice/mnt")
          unit = start_box("caller-grant", False, "bash /home/alice/writer.sh")
          machine.sleep(1)
          machine.fail("test -e /home/alice/other/granted")
          out = machine.succeed(alice("cd ~ && agent-box grant other 2>&1 && agent-box grant ~/other"))
          assert f"/home/alice/other is writable in {unit}" in out, out
          machine.wait_until_succeeds("test -e /home/alice/other/granted", timeout=10)
          machine.sleep(1)
          machine.fail("test -e /home/alice/sibling/granted")
          (box,) = boxes()
          assert box["grants"] == ["/home/alice/other"], box
          assert "/home/alice/other" in machine.succeed(alice("agent-box list"))

      with subtest("a repeated grant, or one of the project, keeps the directory writable"):
          pid = machine.succeed("pgrep -xf 'sleep 4242'").strip()
          for path in ["other", "other", "other", "project", "project", ".cache", "project/sub", "project/sub", "project", "mnt", "mnt"]:
              machine.succeed(alice(f"agent-box grant ~/{path}"))
              machine.succeed(f"nsenter -m -t {pid} setpriv --reuid=1000 --clear-groups touch /home/alice/{path}/after-grant")
          (box,) = boxes()
          assert box["grants"] == ["/home/alice/mnt", "/home/alice/other", "/home/alice/project/sub"], box

      with subtest("a grant is refused for the home directory, hidden paths and other users"):
          for path, message in [
              ("/home/alice", "home directory"),
              ("/home", "home directory"),
              ("/", "home directory"),
              ("/home/alice/project/home-link", "home directory"),
              ("/home/alice/.gnupg", "hidden"),
              ("/home/alice/.gnupg/sub", "hidden"),
              ("/home/alice/.config", "hidden"),
              ("/home/alice/.config/agent-box", "read-only"),
              ("/run/user/1000", "hidden"),
              ("/run/user/1000/secrets.d/1", "hidden"),
              ("/nope", "no such directory"),
              ("/home/alice/project/file-not-dir", "not a directory"),
          ]:
              machine.succeed("touch /home/alice/project/file-not-dir")
              code, out = helper(f"grant {unit} {path}")
              assert code == 1 and message in out, f"{path}: {code}: {out}"
          code, out = helper(f"grant {unit} /home/bob", uid="1001")
          assert code == 1 and "no such box" in out, out
          code, out = helper(f"grant {unit} /home/alice/sibling extra")
          assert code == 2, out
          (box,) = boxes()
          assert box["grants"] == ["/home/alice/mnt", "/home/alice/other", "/home/alice/project/sub"], box

      with subtest("a grant needs a named box when several run, and not from inside a box"):
          second = start_box("caller-second", False)
          out = machine.fail(alice("agent-box grant ~/sibling 2>&1"))
          assert "several boxes run" in out and unit in out and second in out, out
          machine.succeed(alice(f"agent-box grant ~/sibling {second}"))
          assert "inside a box" in box_ok(f"agent-box grant ~/sibling {second} 2>&1 || true")
          machine.succeed(alice(f"agent-box stop {unit} && agent-box stop {second}"))
          nothing_left()

      with subtest("a grant ends with the box"):
          box_fails("touch ~/other/again")
    '';
    containers = ''
      with subtest("a box cannot create the list of container choices"):
          machine.fail("test -e /home/alice/.config/agent-box")
          box_fails("mkdir -p agent-box && touch agent-box/containers", cwd="~/.config")
          machine.fail("test -e /home/alice/.config/agent-box/containers")

      with subtest("container services are reachable only for a listed project"):
          machine.succeed("systemd-run --unit=docker-fake socat UNIX-LISTEN:/run/docker.sock,fork,mode=666 /dev/null")
          machine.wait_for_file("/run/docker.sock")
          connect = "socat -u OPEN:/dev/null UNIX-CONNECT:/run/docker.sock"
          machine.succeed(alice("mkdir ~/project2 ~/project/deeper"))
          box_fails(connect)
          out = machine.succeed(alice("cd ~/project/sub && agent-box containers on 2>&1"))
          assert "weakens the boundary" in out, out
          machine.succeed(alice("agent-box containers on ~/project"))
          assert machine.succeed("cat /home/alice/.config/agent-box/containers") == f"{P}\n"
          box_ok(connect)
          box_fails(connect, cwd="~/project2")
          box_fails(connect, cwd="~/linked")
          out = box_ok("agent-box check")
          assert "skip  container services" in out and "FAIL" not in out, out

      with subtest("a box cannot make the container choice"):
          box_fails("echo x >> ~/.config/agent-box/containers")
          assert "inside a box" in box_ok("agent-box containers on 2>&1 || true")
          # Even when the project holds the list.
          box_ok("touch file", cwd="~/.config")
          box_fails("touch agent-box/containers", cwd="~/.config")

      with subtest("the container choice can be taken back"):
          machine.succeed(alice("agent-box containers on ~/project2 && agent-box containers off ~/project"))
          assert machine.succeed("cat /home/alice/.config/agent-box/containers") == "/home/alice/project2\n"
          box_fails(connect)
          box_ok(connect, cwd="~/project2")
    '';
    sessions = ''
      with subtest("a running box is listed, nested runs stay in it and it can be stopped"):
          unit = start_box("caller", False)
          (box,) = boxes()
          assert box["project"] == P and box["user"] == "alice" and box["grants"] == [], box
          assert unit in machine.succeed(alice("agent-box list"))
          assert "/agents.slice/" in machine.succeed(f"systemctl show -P ControlGroup {unit}")
          code, out = helper(f"stop {unit}", uid="1001")
          assert code == 1 and "no such box" in out, out
          machine.succeed(alice(f"agent-box stop {unit}"))
          nothing_left()
          out = box_ok("cat /proc/self/cgroup; agent-box run -- cat /proc/self/cgroup").splitlines()
          assert len(set(out)) == 1 and "agent-box-project-" in out[0], out
          # The harness wrappers read this variable (workstation/agents/box.nix).
          assert machine.succeed(alice("agent-box bypass -- printenv AGENT_BOX_BYPASS")) == "1\n"
          for cmd in ["bypass -- true", f"stop {unit}"]:
              assert "inside a box" in box_ok(f"agent-box {cmd} 2>&1 || true")

      with subtest("a secret that is decrypted later does not appear"):
          unit = start_box("caller-secret", False)
          machine.succeed(alice("mkdir $XDG_RUNTIME_DIR/secrets.d/2 && echo new > $XDG_RUNTIME_DIR/secrets.d/2/new"))
          pid = machine.succeed("pgrep -xf 'sleep 4242'").strip()
          machine.succeed(f"nsenter -m -t {pid} test -e /run/user/1000/secrets.d/1/api")
          machine.fail(f"nsenter -m -t {pid} test -e /run/user/1000/secrets.d/2")
          machine.succeed(alice(f"agent-box stop {unit}"))
          nothing_left()

      with subtest("the record goes when the box's paths are gone"):
          # A switch replaces the secrets of the running boxes.
          unit = start_box("caller-renewed", False)
          machine.succeed(alice("mv $XDG_RUNTIME_DIR/secrets.d/1 $XDG_RUNTIME_DIR/secrets.d/3"))
          machine.succeed(alice(f"agent-box stop {unit}"))
          machine.succeed(alice("mv $XDG_RUNTIME_DIR/secrets.d/3 $XDG_RUNTIME_DIR/secrets.d/1"))
          nothing_left()
          machine.succeed(alice("mkdir ~/project/gone && cd ~/project/gone && agent-box run -- rmdir ~/project/gone"))
          nothing_left()

      with subtest("TERM, INT and HUP end a box with and without a terminal"):
          for terminal in [False, True]:
              for signal in ["TERM", "INT", "HUP"]:
                  unit = start_box(f"caller-{signal.lower()}-{int(terminal)}", terminal)
                  pid = unit.removesuffix(".service").rsplit("-", 1)[1]
                  machine.succeed(f"kill -{signal} {pid}")
                  nothing_left()

      with subtest("a terminal that disappears ends the box"):
          start_box("caller-tty", True)
          machine.succeed("pkill -KILL -x script")
          nothing_left()
    '';
    harnesses = ''
      import time

      machine.succeed(alice("""
        set -e
        mkdir -p ~/.claude ~/.local/share/opencode ~/.local/state/opencode ~/.config/opencode/plugins
        echo '{}' > ~/.claude/claude.json
        ln -s .claude/claude.json ~/.claude.json
        cp ${opencodeSettings} ~/.config/opencode/opencode.json
        cp ${opencodeHook} ~/.config/opencode/plugins/hook.js
        cp ${home.xdg.configFile."opencode/service.json".source} ~/.config/opencode/service.json
      """))
      machine.succeed("systemd-run --unit=model python3 ${./agent-box-model.py} 18080 /tmp/model.log")
      machine.wait_for_open_port(18080)

      ENVIRONMENT = "ANTHROPIC_BASE_URL=http://127.0.0.1:18080 ANTHROPIC_API_KEY=x CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 CLAUDE_CODE_SHELL=/run/current-system/sw/bin/bash"
      CLAUDE = "claude -p --dangerously-skip-permissions --mcp-config ${claudeMcp} --settings ${claudeSettings}"
      OPENCODE = "opencode run --auto"

      # Per harness: the command, and the calls of its file, shell and MCP tools.
      HARNESSES = {
          "claude": (
              CLAUDE,
              lambda path: ("Write", {"file_path": path, "content": "x"}),
              lambda cmd: ("Bash", {"command": cmd, "description": "x"}),
              lambda path: ("mcp__fake__touch", {"path": path}),
          ),
          "opencode": (
              OPENCODE,
              lambda path: ("write", {"path": path, "content": "x"}),
              lambda cmd: ("shell", {"command": cmd}),
              lambda path: ("fake_touch", {"path": path}),
          ),
      }

      def session(command, calls, hook_file="/tmp/hook"):
          prompt = "\n".join("TOOL " + json.dumps({"name": name, "input": args}) for name, args in calls)
          return alice(f"cd ~/project && HOOK_FILE={hook_file} {ENVIRONMENT} {command} {shlex.quote(prompt)} </dev/null 2>&1")

      def ask(command, calls, hook_file="/tmp/hook"):
          out = machine.succeed(session(command, calls, hook_file), timeout=120)
          assert "DONE" in out, out

      for name, (command, write, shell, mcp) in HARNESSES.items():
          with subtest(f"{name}: a session from the plain command runs in a box"):
              ask(command, [shell("cat /proc/self/cgroup > cgroup")])
              assert "/agent-box-project-" in machine.succeed(f"cat {P}/cgroup; rm {P}/cgroup")

          with subtest(f"{name}: file tool, shell, MCP server and hook write only the project"):
              for directory, writable in [(P, True), ("/home/alice/other", False)]:
                  routes = {
                      "file": write(f"{directory}/{name}-file"),
                      "shell": shell(f"touch {directory}/{name}-shell"),
                      "mcp": mcp(f"{directory}/{name}-mcp"),
                      "hook": shell("true"),
                  }
                  for route, call in routes.items():
                      path = f"{directory}/{name}-{route}"
                      ask(command, [call], path if route == "hook" else "/tmp/hook")
                      code, _ = machine.execute(f"test -e {path}")
                      assert (code == 0) == writable, f"{path}: writable should be {writable}"

          with subtest(f"{name}: a session is saved and resumes in another box"):
              ask(command, [shell("echo remember-me")])
              ask(f"{command} --continue", [shell("true")])
              request = machine.succeed("tail -n1 /tmp/model.log")
              assert "remember-me" in request, request

          with subtest(f"{name}: a grant reaches an MCP server that already runs"):
              calls = [
                  mcp(f"/home/alice/other/{name}-before"),
                  shell(f"touch {name}-ready; until [ -e {name}-granted ]; do sleep 0.2; done"),
                  mcp(f"/home/alice/other/{name}-after"),
              ]
              machine.succeed(f"systemd-run --unit=ask-{name} -E PATH=/run/wrappers/bin:/run/current-system/sw/bin bash -c {shlex.quote(session(command, calls))}")
              machine.wait_for_file(f"{P}/{name}-ready", timeout=60)
              machine.succeed(alice(f"agent-box grant ~/other && touch ~/project/{name}-granted"))
              machine.wait_for_file(f"/home/alice/other/{name}-after", timeout=60)
              machine.fail(f"test -e /home/alice/other/{name}-before")
              nothing_left()

      with subtest("opencode: a server that runs without a box does not run a session's tools"):
          machine.succeed(alice(f"cd ~/project && HOOK_FILE=/tmp/hook {ENVIRONMENT} agent-box bypass -- opencode service start"), timeout=60)
          machine.succeed("pgrep -f 'serve --service'")
          _, _, shell, _ = HARNESSES["opencode"]
          ask(OPENCODE, [shell("cat /proc/self/cgroup > cgroup; touch ~/other/through-server")])
          assert "/agent-box-project-" in machine.succeed(f"cat {P}/cgroup")
          machine.fail("test -e /home/alice/other/through-server")

      with subtest("a box adds less than a second to a start"):
          began = time.monotonic()
          for _ in range(10):
              box_ok("true")
          average = (time.monotonic() - began) / 10
          print(f"average start: {average:.2f} s")
          assert average < 1, average
    '';
    docker = ''
      machine.wait_for_unit("docker.service")
      machine.succeed("docker load < ${webImage}")
      test = "TESTCONTAINERS_RYUK_DISABLED=true python3 ${containerTest}"

      with subtest("a Testcontainers test needs the container choice"):
          machine.succeed(alice(test), timeout=60)
          box_fails(test)
          machine.succeed(alice("agent-box containers on ~/project"))
          box_ok(test)
          box_fails(test, cwd="~/other")
    '';
  };
in
linkFarm "test-agent-box" (
  lib.mapAttrs (
    part: script:
    testers.runNixOSTest {
      name = "agent-box-${part}";
      nodes.machine.imports = [
        machine
        (modules.${part} or { })
      ];
      testScript = prelude + "\n" + script;
    }
  ) parts
)
