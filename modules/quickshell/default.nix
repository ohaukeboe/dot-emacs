# The Quickshell rail and popups of the session (modules/wm), under either
# compositor: the built config (qml/), its checks, its service and the
# greeter.
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

with lib;

let
  cfg = config.modules.wm;

  inherit (import ../wm/common.nix { inherit config lib pkgs; })
    palette
    sessionTarget
    sessionTargets
    terminal
    bindToSession
    powerMenu
    lockScreen
    layout
    displaySetup
    copyGuard
    lidSync
    parkGap
    railCompositor
    ;

  # The rail and its popups (specs/012-mango-rail-bar, specs/013-mango-islands-shell,
  # specs/014-quickshell-rail).
  # Config.qml is the only file with placeholders; the rest is copied as is.
  hm = config.home-manager.users.${config.user.username};
  # Phone card and page (Phone.qml) through KDE Connect's own QML module.
  kdeconnect = hm.services.kdeconnect.enable;
  kdeconnectQml = "${hm.services.kdeconnect.package}/lib/qt-6/qml";
  # The rail's Bluetooth pairing agent; Rail.qml runs it and answers its prompts.
  btAgent = pkgs.writers.writePython3 "rail-bt-agent" {
    libraries = with pkgs.python3Packages; [
      dbus-python
      pygobject3
    ];
  } (builtins.readFile ./bt-agent.py);
  # Job progress from KDE programs as notifications, not KIO's own window.
  jobView = pkgs.writers.writePython3 "rail-job-view" {
    libraries = with pkgs.python3Packages; [
      dbus-python
      pygobject3
    ];
  } (builtins.readFile ./job-view.py);
  quickshellConfig = pkgs.replaceVars ./qml/Config.qml (
    palette
    // {
      inherit terminal;
      systemctl = "${config.systemd.package}/bin/systemctl";
      systemdRun = "${config.systemd.package}/bin/systemd-run";
      # "Open Claude" in the usage popup; hidden when Claude Code is off.
      claude = optionalString hm.programs.claude-code.enable (
        getExe hm.programs.claude-code.finalPackage
      );
      # "" for a compositor that is off; Compositor.qml calls only the one it runs under.
      mmsg = optionalString cfg.mango.enable (getExe' config.programs.mango.package "mmsg");
      umbriel = optionalString cfg.umbriel.enable (getExe config.programs.umbriel.package);
      mangoLayout = optionalString (layout != null) (getExe layout);
      btAgent = "${btAgent}";
      nmcli = getExe' config.networking.networkmanager.package "nmcli";
      pwMetadata = getExe' config.services.pipewire.package "pw-metadata";
      brightnessctl = getExe pkgs.brightnessctl;
      cliphist = getExe pkgs.cliphist;
      wlrRandr = getExe pkgs.wlr-randr;
      kanshictl = getExe' pkgs.kanshi "kanshictl";
      displaySetup = getExe displaySetup;
      # Duplicating displays (specs/020-duplicate-display).
      parkGap = toString parkGap;
      panel = cfg.displays.internal;
      # Duplicating is Mango-only (Compositor.canDuplicate).
      copyGuard = optionalString (copyGuard != null) (getExe copyGuard);
      lidSync = getExe lidSync;
      # The one package from outside nixpkgs (specs/016 FR-025, an exception
      # to specs/010-mango-wm-session FR-009).
      passBackend = getExe inputs.cosmic-pass.packages.${pkgs.stdenv.hostPlatform.system}.default;
      passClearSecs = toString config.modules.quickshell.pass.clipboardClearSeconds;
      powerMenu = getExe powerMenu;
      lock = getExe lockScreen;
      kdeconnect = lib.boolToString kdeconnect;
      # The Microphone list's echo cancel switch (specs/021-echo-cancel-switch).
      echoCancel = lib.boolToString config.system.audio.echoCancel.enable;
      echoCancelSource = config.system.audio.echoCancel.sourceName;
      echoCancelCapture = config.system.audio.echoCancel.captureName;
      # The noise suppression switch (specs/022-voice-noise-suppression).
      noiseSuppress = lib.boolToString config.system.audio.noiseSuppress.enable;
      noiseSuppressSource = config.system.audio.noiseSuppress.sourceName;
      noiseSuppressCapture = config.system.audio.noiseSuppress.captureName;
    }
  );
  quickshellDir = pkgs.runCommand "rail-qml" { } ''
    mkdir $out
    cp ${./qml}/*.qml ${./qml}/displayLayout.mjs ${./qml}/audioInput.mjs ${./qml}/compositor.mjs $out/
    install -m644 ${quickshellConfig} $out/Config.qml
    ${optionalString (!kdeconnect) "rm $out/Phone.qml $out/PhoneIcon.qml"}
  '';

  # The login screen (qml/greeter.qml) gets the user and the sessions
  # from the environment: every installed Wayland session as { id, name, command },
  # the default session first. shortcut: Exec is split on spaces with its field
  # codes dropped, so a quoted argument breaks; parse it properly if one appears.
  # greetd leaves the greeter's and the session's output on the console,
  # where it shows at logout and reboot; this sends it to the journal instead.
  toJournal = "${config.systemd.package}/bin/systemd-cat -t";
  displayManager = config.services.displayManager;
  greeterSessions = pkgs.runCommand "wm-greeter-sessions.json" { nativeBuildInputs = [ pkgs.jq ]; } ''
    for f in ${displayManager.sessionData.desktops}/share/wayland-sessions/*.desktop; do
      jq -n \
        --arg id "$(basename "$f" .desktop)" \
        --arg name "$(sed -n 's/^Name=//p' "$f" | head -1)" \
        --arg exec "$(sed -n 's/^Exec=//p' "$f" | head -1)" \
        '{ id: $id, name: $name, command: ("${toJournal} \($id) \($exec)" | split(" ") | map(select(. != "" and (startswith("%") | not)))) }'
    done | jq -s --arg default ${escapeShellArg (toString displayManager.sessionData.autologinSession)} \
      'sort_by(.id != $default)' > $out
  '';
  # The greeter user has no home, so Quickshell's cache and state go here.
  greeterState = "/var/cache/wm-greeter";
  greeter = pkgs.writeShellScript "wm-greeter" ''
    export WM_GREETER_USER=${escapeShellArg config.user.username}
    WM_GREETER_SESSIONS=$(< ${greeterSessions})
    export WM_GREETER_SESSIONS
    export XDG_CACHE_HOME=${greeterState}/cache XDG_STATE_HOME=${greeterState}/state
    # The session's cursor (default.nix); cage would fall back to its own.
    export XCURSOR_THEME=Adwaita XCURSOR_SIZE=24
    # cage offers no server-side decorations, so Qt would draw its own title
    # bar and frame around the window.
    export QT_WAYLAND_DISABLE_WINDOWDECORATION=1
    exec ${getExe pkgs.quickshell} -p ${quickshellDir}/greeter.qml
  '';

  # Fails the build on any qmllint warning in the popups. Two categories are
  # off: Quickshell's PanelWindow is registered uncreatable and BluetoothAdapter
  # is not exposed to qmllint, though both work at runtime. Quickshell
  # registers the config's own types at runtime; qmllint needs a qmldir.
  qmlCheck = pkgs.runCommand "rail-qml-check" { } ''
    cp -r ${quickshellDir} qml
    chmod -R u+w qml
    cd qml
    for f in [A-Z]*.qml; do
      if grep -q '^pragma Singleton' "$f"; then
        echo "singleton ''${f%.qml} 1.0 $f"
      else
        echo "''${f%.qml} 1.0 $f"
      fi
    done > qmldir
    if ! ${pkgs.qt6.qtdeclarative}/bin/qmllint \
        -I ${pkgs.quickshell}/lib/qt-6/qml \
        -I ${pkgs.qt6.qtdeclarative}/lib/qt-6/qml \
        ${optionalString kdeconnect "-I ${kdeconnectQml}"} \
        --max-warnings 0 \
        --unresolved-type disable \
        --uncreatable-type disable \
        "$PWD"/*.qml; then
      echo "modules/quickshell: qmllint failed; fix the QML" >&2
      exit 1
    fi
    touch $out
  '';

  # The displays card's geometry (qml/displayLayout.mjs): no overlap,
  # every display reachable, the exact wlr-randr arguments
  # (specs/018-display-layout-card, research R4), and the rules for displays
  # that copy another (specs/020-duplicate-display, research R6).
  displayLayoutTest =
    pkgs.runCommand "rail-display-layout-test" { nativeBuildInputs = [ pkgs.nodejs ]; }
      ''
        cp ${./qml}/displayLayout.mjs ${./qml}/displayLayout.test.mjs .
        if ! node displayLayout.test.mjs; then
          echo "modules/quickshell: displayLayout test failed; fix displayLayout.mjs" >&2
          exit 1
        fi
        touch $out
      '';

  # The Microphone list's echo cancel rules (qml/audioInput.mjs):
  # which mics are listed, the switch position and the actions a click runs
  # (specs/021-echo-cancel-switch, contracts/audio-input.md).
  audioInputTest = pkgs.runCommand "rail-audio-input-test" { nativeBuildInputs = [ pkgs.nodejs ]; } ''
    cp ${./qml}/audioInput.mjs ${./qml}/audioInput.test.mjs .
    if ! node audioInput.test.mjs; then
      echo "modules/quickshell: audioInput test failed; fix audioInput.mjs" >&2
      exit 1
    fi
    touch $out
  '';

  # The Quickshell unit's command when Umbriel is on: it tells the rail which
  # compositor it runs under (Compositor.qml reads RAIL_COMPOSITOR, which
  # unset means mango).
  railQuickshell = pkgs.writeShellApplication {
    name = "rail-quickshell";
    runtimeInputs = [ railCompositor ];
    text = ''
      RAIL_COMPOSITOR="$(rail-compositor)"
      export RAIL_COMPOSITOR
      exec ${getExe hm.programs.quickshell.package} --config rail
    '';
  };

  # How the rail reads the compositor (qml/compositor.mjs): Mango's
  # tags and Umbriel's workspaces as one shape, layout glyph keys, and the
  # picker's window rows (specs/024-umbriel-session, contracts/compositor.md).
  compositorTest = pkgs.runCommand "rail-compositor-test" { nativeBuildInputs = [ pkgs.nodejs ]; } ''
    cp ${./qml}/compositor.mjs ${./qml}/compositor.test.mjs .
    if ! node compositor.test.mjs; then
      echo "modules/quickshell: compositor test failed; fix compositor.mjs" >&2
      exit 1
    fi
    touch $out
  '';

  # qmllint misses errors that only show when Quickshell loads the config
  # (a reserved property name once stopped the whole shell). This loads the
  # built config against the running Wayland session for a few seconds, with
  # its own runtime dir, and fails on any error that names a QML file.
  #   just qs-check
  qsCheck = pkgs.writeShellApplication {
    name = "rail-qs-check";
    runtimeInputs = with pkgs; [
      coreutils
      gnugrep
      gnused
    ];
    text = ''
      : "''${WAYLAND_DISPLAY:?run this inside a Wayland session}"
      runtime=$(mktemp -d)
      trap 'rm -rf "$runtime"' EXIT
      socket=$WAYLAND_DISPLAY
      [[ $socket == /* ]] || socket="''${XDG_RUNTIME_DIR:?}/$socket"
      log=$(
        WAYLAND_DISPLAY=$socket XDG_RUNTIME_DIR=$runtime \
          ${optionalString kdeconnect "QML_IMPORT_PATH=${kdeconnectQml}"} \
          timeout 6 ${getExe pkgs.quickshell} -p ${quickshellDir}/shell.qml 2>&1 |
          sed 's/\x1b\[[0-9;]*m//g'
      ) || true
      problems=$(grep -E '^ *(WARN|ERROR)' <<<"$log" |
        grep -E '@[A-Za-z]+\.qml|rail-qml/[A-Za-z]+\.qml' || true)
      if [[ -n $problems ]] || ! grep -q 'Configuration Loaded' <<<"$log"; then
        echo "$log" >&2
        echo "rail-qs-check: the Quickshell config failed to load cleanly" >&2
        exit 1
      fi
      echo "rail-qs-check: config loaded without QML errors"
    '';
  };
in
{
  # The range cosmic-pass enforces (config::CLIPBOARD_CLEAR_RANGE).
  options.modules.quickshell.pass.clipboardClearSeconds = mkOption {
    type = types.ints.between 10 600;
    default = 90;
    description = ''
      Seconds a secret copied from the Proton Pass quick access stays on
      the clipboard (specs/016-proton-pass-quick-access).
    '';
  };

  config = mkIf cfg.enable {
    system.build.railQsCheck = qsCheck;
    system.extraDependencies = [
      qmlCheck
      displayLayoutTest
      audioInputTest
      compositorTest
    ];

    # Quickshell draws a plain window, so cage runs it full screen, on the
    # last output only (-m last) so a dock does not split it across screens.
    # cage has no layer shell, which is why greeter.qml is a plain window.
    services.greetd = mkIf cfg.greeter.enable {
      enable = true;
      settings.default_session.command = "${toJournal} wm-greeter ${pkgs.dbus}/bin/dbus-run-session ${getExe pkgs.cage} -s -m last -- ${greeter}";
    };
    systemd.tmpfiles.settings."10-wm-greeter" = mkIf cfg.greeter.enable {
      ${greeterState}.d = {
        user = "greeter";
        group = "greeter";
        mode = "0750";
      };
    };
    # The greeter's icons; the session gets this font from Home Manager.
    fonts.packages = mkIf cfg.greeter.enable [ pkgs.nerd-fonts.symbols-only ];

    # The rail's brightnessctl writes /sys/class/backlight/*/brightness; its
    # udev rule makes that group-video writable.
    services.udev.packages = [ pkgs.brightnessctl ];
    users.users.${config.user.username}.extraGroups = [ "video" ];

    home-manager.users.${config.user.username} = {
      # COSMIC starts kdeconnectd from XDG autostart; Mango runs no autostart.
      # Quick controls show the phone instead of the tray indicator.
      services.kdeconnect = {
        enable = true;
        indicator = false;
      };
      systemd.user.services.kdeconnect = bindToSession;
      # Only in this session: Plasma owns org.kde.JobViewServer and org.kde.kuiserver itself.
      systemd.user.services.rail-job-view = {
        Unit = {
          Description = "KDE job progress as notifications";
          PartOf = sessionTargets;
          After = sessionTargets;
        };
        Service = {
          ExecStart = "${jobView}";
          Restart = "on-failure";
        };
        Install.WantedBy = sessionTargets;
      };

      programs.quickshell = {
        enable = true;
        configs.rail = quickshellDir;
        activeConfig = "rail";
        systemd = {
          enable = true;
          target = sessionTarget;
        };
      };
      systemd.user.services.quickshell = mkMerge [
        {
          # The config is a store symlink, so Quickshell's file watcher misses a
          # rebuild; a changed unit makes home-manager restart the service instead.
          Unit.X-Restart-Triggers = [ "${quickshellDir}" ];
          Service.Environment = mkIf kdeconnect [
            "QML_IMPORT_PATH=${kdeconnectQml}"
          ];
        }
        # With Umbriel, the rail starts knowing which compositor it runs under
        # and follows every session target (specs/024-umbriel-session
        # research R3, R4).
        (mkIf cfg.umbriel.enable (
          recursiveUpdate bindToSession {
            Service.ExecStart = mkForce [ (getExe railQuickshell) ];
          }
        ))
      ];
    };
  };
}
