# Session helper scripts for modules/wm, shared by both compositors; the
# Mango-only ones are in mango/scripts.nix. Kept apart from common.nix for
# size only; every script is a writeShellApplication (shellcheck at build).
{
  lib,
  pkgs,
  # Each compositor's package when it is on, else null.
  mango,
  umbriel,
  panel,
  parkGap,
  systemd,
}:

with lib;

let
  both = mango != null && umbriel != null;
in
rec {
  # A command for the running compositor: the one compositor's alone when
  # only one is on, and a runtime choice when both are.
  onCompositor =
    mangoCmd: umbrielCmd:
    if umbriel == null then
      mangoCmd
    else if mango == null then
      umbrielCmd
    else
      ''if [ "$(rail-compositor)" = umbriel ]; then ${umbrielCmd}; else ${mangoCmd}; fi'';
  # What a script needs for onCompositor.
  compositorInputs =
    remove null [
      mango
      umbriel
    ]
    ++ optional both railCompositor;

  # Which compositor runs this session: `umbriel` or `mango`
  # (specs/024-umbriel-session research R4). Asks the running unit, not the
  # environment: XDG_CURRENT_DESKTOP and UMBRIEL_SOCKET stay in the user
  # manager after an Umbriel session ends. With one compositor on, it is
  # always that one.
  railCompositor = pkgs.writeShellApplication {
    name = "rail-compositor";
    runtimeInputs = optional both systemd;
    text =
      if !both then
        "echo ${if mango != null then "mango" else "umbriel"}"
      else
        ''
          if systemctl --user -q is-active umbriel.service; then
            echo umbriel
          else
            echo mango
          fi
        '';
  };

  screenshot = pkgs.writeShellApplication {
    name = "wm-screenshot";
    runtimeInputs = with pkgs; [
      grim
      slurp
      satty
      wl-clipboard
      xdg-user-dirs
      coreutils
    ];
    text = ''
      dir="$(xdg-user-dir PICTURES)/Screenshots"
      mkdir -p "$dir"
      file="$dir/$(date +%Y-%m-%d_%H-%M-%S).png"
      case "''${1:-full}" in
        full) grim "$file" ;;
        region) grim -g "$(slurp)" "$file" ;;
        annotate)
          # satty saves and copies itself; nothing to copy afterwards.
          grim -g "$(slurp)" - |
            satty --filename - --output-filename "$file" --copy-command wl-copy --early-exit
          exit 0
          ;;
        *)
          echo "usage: wm-screenshot [full|region|annotate]" >&2
          exit 2
          ;;
      esac
      wl-copy <"$file"
    '';
  };

  # Lid closed while another output is connected: turn the panel off. logind
  # already ignores the lid when docked (HandleLidSwitchDocked defaults to
  # ignore), so undocked lid close still suspends (ADR 0001).
  # `open` (lid opened) turns the panel on, then lets kanshi re-apply the
  # matched setup, which may turn it off again on purpose.
  # `state` only prints `open` or `closed` (`open` on a machine with no
  # lid), for the displays card (specs/020-duplicate-display).
  lidSync = pkgs.writeShellApplication {
    name = "wm-lid-sync";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
      pkgs.kanshi
      pkgs.wlr-randr
    ]
    ++ compositorInputs;
    text = ''
      lid_state() {
        local lid="" f
        for f in /proc/acpi/button/lid/*/state; do
          if [ -r "$f" ]; then lid="$(cat "$f")"; fi
        done
        case "$lid" in
          *closed*) echo closed ;;
          *) echo open ;;
        esac
      }
      if [ "''${1:-sync}" = state ]; then
        lid_state
        exit 0
      fi
      if [ "''${1:-sync}" = open ]; then
        ${onCompositor "mmsg dispatch enable_monitor,${panel}" "umbriel msg output-enable ${panel}"}
        kanshictl reload || true
        exit 0
      fi
      [ "$(lid_state)" = closed ] || exit 0
      others="$(wlr-randr --json | jq --arg p ${escapeShellArg panel} '[.[] | select(.name != $p)] | length')"
      if [ "$others" -gt 0 ]; then
        ${onCompositor "mmsg dispatch disable_monitor,${panel}" "umbriel msg output-disable ${panel}"}
      fi
    '';
  };

  # Keyboard backlight keys: nothing in the session handles them. On ROG
  # N-KEY keyboards the asus-wmi LED (and so UPower) does not reach the
  # keyboard; asusd does. `asusctl leds next/prev` wrap, so step and clamp
  # here, and show the level in the rail's OSD (modules/quickshell/qml/shell.qml).
  kbdBacklight = pkgs.writeShellApplication {
    name = "wm-kbd-backlight";
    runtimeInputs = [
      pkgs.asusctl
      pkgs.quickshell
    ];
    text = ''
      levels=(off low med high)
      cur="$(asusctl leds get)"
      cur="''${cur##*: }"
      i=0
      for n in "''${!levels[@]}"; do
        if [ "''${levels[n]}" = "''${cur,,}" ]; then i=$n; fi
      done
      case "''${1:-}" in
        up) i=$((i < 3 ? i + 1 : 3)) ;;
        down) i=$((i > 0 ? i - 1 : 0)) ;;
        *)
          echo "usage: wm-kbd-backlight up|down" >&2
          exit 2
          ;;
      esac
      asusctl leds set "''${levels[i]}"
      quickshell -c rail ipc call osd keyboard "$i" 3
    '';
  };

  # Reloads the running compositor's config. Mango's reload re-enables every
  # output that has no monitor_rule (src/config/reapply.c), undoing kanshi
  # and the lid; so re-apply both.
  reload = pkgs.writeShellApplication {
    name = "wm-reload";
    runtimeInputs = [ pkgs.kanshi ] ++ compositorInputs;
    text = ''
      ${onCompositor "mmsg dispatch reload_config" "umbriel msg config-reload"}
      kanshictl reload || true
      ${getExe lidSync}
    '';
  };

  # Prints the connected displays as a displays.setups entry to paste into
  # machines/machines.nix. `--copy` puts it on the clipboard instead, for the
  # displays card (modules/quickshell/qml/Displays.qml). A display parked as a copy
  # (specs/020-duplicate-display) is written as an extended one, right of the
  # others: a setup cannot describe a duplicate. In an Umbriel session it
  # adds a displays.monitors entry for each connected display whose own
  # settings (vrr, hdr, colour profile, bit depth) are not Umbriel's
  # defaults, from the section that applies to it: the one named by its
  # identity, else by its connector (modules/quickshell/qml/compositor.mjs).
  displaySetup = pkgs.writeShellApplication {
    name = "wm-display-setup";
    runtimeInputs = [
      pkgs.jq
      pkgs.wl-clipboard
      pkgs.wlr-randr
    ]
    ++ optionals (umbriel != null) compositorInputs;
    text = ''
      copy=""
      if [ "''${1:-}" = --copy ]; then
        copy=1
        shift
      fi
      entry="$(wlr-randr --json | jq -r --arg name "''${1:-new-setup}" --arg panel ${escapeShellArg panel} --argjson gap ${toString parkGap} '
        def crit:
          if .name == $panel then .name
          else [.make, .model, .serial] | map(select(. != null and . != "")) | join(" ")
          end;
        def mode: first(.modes[] | select(.current)) | "\(.width)x\(.height)@\(.refresh)";
        def width:
          first(.modes[] | select(.current)) as $m
          | (if (.transform // "normal") | test("90$|270$") then $m.height else $m.width end) / .scale | floor;
        # A copy is parked a gap or more below its source.
        (map(select(.enabled and .position.y < $gap) | .position.x + width) | max // 0) as $right |
        reduce .[] as $o ({ out: [], x: $right };
          if $o.enabled and $o.position.y >= $gap
          then .x as $x | .out += [$o | .position = { x: $x, y: 0 }] | .x += ($o | width)
          else .out += [$o] end) | .out |
        # Shift the layout so its top-left corner is 0,0: positions are unsigned.
        (map(select(.enabled) | .position) | [(map(.x) | min // 0), (map(.y) | min // 0)]) as [$minx, $miny] |
        "modules.wm.displays.setups.\($name).outputs = [",
        (.[] | "  { criteria = \(crit | tojson); enable = \(.enabled);"
          + (if .enabled then
               " mode = \(mode | tojson); position = { x = \(.position.x - $minx); y = \(.position.y - $miny); }; scale = \(.scale);"
               + (if (.transform // "normal") != "normal" then " transform = \(.transform | tojson);" else "" end)
             else "" end)
          + " }"),
        "];"')"
      ${optionalString (umbriel != null) ''
        monitors() {
          local table
          table="$(umbriel config get --json output 2>/dev/null || echo '{"value":{}}')"
          umbriel outputs --json | jq -r --argjson t "$table" '
            ($t.value // {}) as $sections |
            { vrr: ["vrr", "disabled"], hdr: ["hdr", "off"], color_profile: ["colorProfile", "none"],
              sdr_gamut: ["sdrGamut", "native"], bit_depth: ["bitDepth", 8] } as $keys |
            .[] |
            ((.make // "") + (.model // "") + (.serial // "") != "") as $known |
            (.config_name // "") as $identity | .name as $connector |
            ([$sections | keys[] | select($known and ascii_downcase == ($identity | ascii_downcase))]
              + [$sections | keys[] | select(ascii_downcase == ($connector | ascii_downcase))]) as $found |
            ($found[0] // (if $known then $identity else $connector end)) as $section |
            ($sections[$section] // {}) as $values |
            [$keys | to_entries[] | select(($values[.key] // .value[1]) != .value[1])
              | " \(.value[0]) = \($values[.key] | tojson);"] |
            select(length > 0) |
            "modules.wm.displays.monitors.\($section | tojson) = {" + join("") + " };"'
        }
        add_monitors() {
          local m
          m="$(monitors)" || m=""
          if [ -n "$m" ]; then entry="$entry"$'\n'"$m"; fi
        }
        ${onCompositor ":" "add_monitors"}
      ''}
      if [ -n "$copy" ]; then
        # Typed: wl-copy would guess application/x-ruby from the leading
        # "module" and offer no text type, so Emacs could not paste it.
        printf '%s\n' "$entry" | wl-copy --type text/plain
      else
        printf '%s\n' "$entry"
      fi
    '';
  };

  # dmenu for the rail's Quickshell picker (modules/quickshell/qml/Picker.qml): lines on
  # stdin, the picked one on stdout, exit 1 on cancel, 10 on the alternate
  # pick (specs/015-picker-layouts/contracts/mango-pick.md). `--layout tiles`,
  # `sources` or `clipboard` picks a layout; anything else gets the list.
  # The screencast portal runs it as its chooser, so it names every program
  # by store path.
  pick = pkgs.writeShellApplication {
    name = "wm-pick";
    runtimeInputs = [
      pkgs.quickshell
      pkgs.coreutils
    ];
    text = ''
      layout=""
      if [[ ''${1:-} == --layout ]]; then
        layout="''${2:-}"
        shift 2 || shift
      fi
      items="$(cat)"
      dir="$(mktemp -d)"
      trap 'rm -rf "$dir"' EXIT
      mkfifo "$dir/reply"
      quickshell ipc -c rail --any-display call picker open "''${1:-Select}" "$items" "$dir/reply" "$layout" >/dev/null
      # Quickshell answers on every close; the timeout covers a shell restart.
      choice="$(timeout 300 cat "$dir/reply")" || exit 1
      [[ -n $choice ]] || exit 1
      if [[ $choice == alt$'\t'* ]]; then
        printf '%s\n' "''${choice#alt$'\t'}"
        exit 10
      fi
      printf '%s\n' "$choice"
    '';
  };

  # Locks with the Quickshell lock screen (Lock.qml) and returns once every
  # screen is covered, so swayidle's before-sleep holds the suspend until then.
  # Falls back to swaylock only when Quickshell does not answer: once it has
  # taken the lock, a second locker would be refused.
  lockScreen = pkgs.writeShellApplication {
    name = "wm-lock";
    runtimeInputs = [
      pkgs.quickshell
      pkgs.swaylock
      pkgs.coreutils
    ];
    text = ''
      ipc() { timeout 2 qs -c rail ipc call lock "$@" 2>/dev/null; }
      ipc lock >/dev/null || exec swaylock -f
      for _ in $(seq 20); do
        [[ $(ipc secure) == true ]] && exit 0
        sleep 0.1
      done
      echo "wm-lock: the lock screen is not secure yet" >&2
      exit 1
    '';
  };

  # Ends the running compositor's session.
  logOut = onCompositor "mmsg dispatch quit" "umbriel msg session-quit skip-confirmation";

  powerMenu = pkgs.writeShellApplication {
    name = "wm-power-menu";
    runtimeInputs = [
      pick
      lockScreen
      systemd
    ]
    ++ compositorInputs;
    text = ''
      # label<TAB>icon[<TAB>confirm]: the tiles picker arms confirm items first.
      choice="$(printf '%s\n' $'Lock\tlock' $'Log out\tlogout\tconfirm' $'Suspend\tsleep' \
        $'Reboot\trestart\tconfirm' $'Power off\tpower\tconfirm' |
        wm-pick --layout tiles Power)" || exit 0
      case "$choice" in
        Lock) wm-lock ;;
        'Log out') ${logOut} ;;
        Suspend) systemctl suspend ;;
        Reboot) systemctl reboot ;;
        'Power off') systemctl poweroff ;;
      esac
    '';
  };

  # xdg-desktop-portal-umbriel's chooser: its JSON request becomes the
  # picker's sources lines, the pick a selections line back
  # (specs/024-umbriel-session/contracts/share-chooser.md). Cancel exits 1
  # with nothing on stdout, which the portal takes as a cancelled share.
  railSharePick = pkgs.writeShellApplication {
    name = "rail-share-pick";
    runtimeInputs = [
      pkgs.jq
      pick
    ];
    text = ''
      lines="$(jq -r -f ${./umbriel/share-request.jq})"
      status=0
      choice="$(printf '%s\n' "$lines" | wm-pick --layout sources 'Share your screen')" || status=$?
      case "$status" in
        0 | 10) ;;
        *) exit 1 ;;
      esac
      answer="$(printf '%s\n' "$choice" | jq -R -c -f ${./umbriel/share-pick.jq})"
      [ -n "$answer" ] || exit 1
      printf '%s\n' "$answer"
    '';
  };

  clipPick = pkgs.writeShellApplication {
    name = "wm-clip-pick";
    runtimeInputs = with pkgs; [
      cliphist
      coreutils
      pick
      wl-clipboard
      wtype
    ];
    # Enter (status 0) copies and pastes with Shift+Insert into the window
    # that had focus; Ctrl+Enter (10) only copies. Cancel exits before
    # wl-copy, which would otherwise empty the clipboard. The picker has
    # closed before it answers; the sleep covers focus going back.
    text = ''
      status=0
      choice="$(cliphist list | wm-pick --layout clipboard Clipboard)" || status=$?
      case "$status" in
        0 | 10)
          # Text is typed: wl-copy guesses from the content, and a guess such
          # as application/x-ruby (text starting with "module") comes with no
          # text type, which Emacs cannot paste. Images keep the guess.
          type=(--type text/plain)
          [[ $choice =~ ^[0-9]+$'\t'"[[ binary data " ]] && type=()
          cliphist decode <<<"$choice" | wl-copy "''${type[@]}"
          ;;
        *) exit 0 ;;
      esac
      if [[ $status == 0 ]]; then
        sleep 0.05
        wtype -M shift -k Insert -m shift
      fi
    '';
  };

}
