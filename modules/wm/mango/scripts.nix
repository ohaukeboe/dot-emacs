# Mango-only helper scripts: they drive Mango through mmsg. Imported by
# ../common.nix when Mango is on; every script is a writeShellApplication
# (shellcheck at build).
{
  pkgs,
  mango,
}:

{
  # Swaps the visible windows of the focused monitor and the next one, each
  # onto the other monitor's current tag; focus and cursor follow the focused
  # window.
  swapMonitors = pkgs.writeShellApplication {
    name = "mango-swap-monitors";
    runtimeInputs = [
      pkgs.jq
      mango
    ];
    text = ''
      active() { mmsg get all-monitors | jq -r '.monitors[] | select(.active) | .name'; }
      visible() { mmsg get all-clients | jq -r --arg m "$1" '.clients[] | select(.monitor == $m and .is_visible) | .id'; }
      focused=$(mmsg get focusing-client | jq -r '.id // empty')
      # focusmon,next skips disabled outputs, which all-monitors still lists.
      a=$(active)
      mmsg dispatch focusmon,next
      b=$(active)
      [ "$a" != "$b" ] || exit 0
      from_a=$(visible "$a")
      from_b=$(visible "$b")
      for id in $from_a; do mmsg dispatch "tagmon,$b,0" "client,$id"; done
      for id in $from_b; do mmsg dispatch "tagmon,$a,0" "client,$id"; done
      # focusid leaves the cursor behind and focusmon (which warps it) is a
      # no-op on the selected monitor, so step to $a first.
      mmsg dispatch "focusmon,$a"
      mmsg dispatch "focusmon,$b" ''${focused:+"client,$focused"}
    '';
  };

  # Keeps focus and windows off a display that copies another
  # (specs/020-duplicate-display, research R5). The displays card parks a
  # copy where the pointer cannot go, but focusmon and tagmon still reach
  # it. Runs while a copy exists, with COPY=SOURCE for each:
  # a window on a copy goes to its source; a focused copy passes focus on to
  # the next display that is not a copy, in the direction it came from.
  copyGuard = pkgs.writeShellApplication {
    name = "mango-copy-guard";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
      mango
    ];
    text = ''
      usage() {
        echo "usage: mango-copy-guard COPY=SOURCE [COPY=SOURCE ...]" >&2
        exit 2
      }
      [ "$#" -gt 0 ] || usage
      declare -A source_of
      for pair in "$@"; do
        case "$pair" in
          ?*=?*) source_of["''${pair%%=*}"]="''${pair#*=}" ;;
          *) usage ;;
        esac
      done

      # The last focused display that is not a copy: where focus came from.
      last=""
      sweep() {
        local monitors active id monitor names n i from to forward step target
        while read -r id monitor; do
          if [ -n "''${source_of[$monitor]:-}" ]; then
            mmsg dispatch "tagmon,''${source_of[$monitor]},0" "client,$id"
          fi
        done < <(mmsg get all-clients | jq -r '.clients[] | "\(.id) \(.monitor)"')
        monitors=$(mmsg get all-monitors)
        active=$(jq -r 'first(.monitors[] | select(.active) | .name) // empty' <<<"$monitors")
        [ -n "$active" ] || return 0
        if [ -z "''${source_of[$active]:-}" ]; then
          last=$active
          return 0
        fi
        # Displays that are off are listed with no size; focusmon skips them.
        mapfile -t names < <(jq -r '.monitors[] | select(.width > 0) | .name' <<<"$monitors")
        n=''${#names[@]}
        from=-1
        to=-1
        for i in "''${!names[@]}"; do
          if [ "''${names[$i]}" = "$last" ]; then from=$i; fi
          if [ "''${names[$i]}" = "$active" ]; then to=$i; fi
        done
        target=''${source_of[$active]}
        if [ "$from" -ge 0 ] && [ "$to" -ge 0 ]; then
          forward=$(((to - from + n) % n))
          step=1
          if [ "$forward" -gt $((n - forward)) ]; then step=-1; fi
          i=$to
          for _ in "''${names[@]}"; do
            i=$(((i + step + n) % n))
            if [ -z "''${source_of[''${names[$i]}]:-}" ]; then
              target=''${names[$i]}
              break
            fi
          done
        fi
        mmsg dispatch "focusmon,$target"
      }

      dir=$(mktemp -d)
      mkfifo "$dir/events"
      mmsg watch all-monitors >"$dir/events" &
      a=$!
      mmsg watch all-clients >"$dir/events" &
      b=$!
      trap 'kill "$a" "$b" 2>/dev/null || true; rm -rf "$dir"' EXIT
      trap 'exit 0' TERM INT
      exec 3<"$dir/events"
      sweep
      # Ends with the shell that started it, also when that one was killed.
      while kill -0 "$PPID" 2>/dev/null; do
        status=0
        read -r -t 5 _ <&3 || status=$?
        if [ "$status" -eq 0 ]; then
          # One sweep answers a burst of events.
          while read -r -t 0.05 _ <&3; do :; done
          sweep
        elif [ "$status" -le 128 ]; then
          # Not a timeout: the watchers ended, and so has the session.
          break
        fi
      done
    '';
  };

  # Tiling layouts by orientation (GLOSSARY: Orientation, Layout cycle).
  # `next [MONITOR]` steps the active tag through its display's layout cycle
  # (Super+n, the rail's layout glyph). `watch` swaps a landscape layout for
  # its vertical variant on a portrait display, and back. Mango can only set
  # the focused display's active tag, so the swap happens when a tag is
  # shown on the focused display, not for hidden tags.
  layout = pkgs.writeShellApplication {
    name = "mango-layout";
    runtimeInputs = [
      pkgs.jq
      mango
    ];
    text = ''
      # Orientation and layout name of the focused display's active tag.
      current() {
        mmsg get all-monitors | jq -r --argjson names "$(names)" '
          .monitors[] | select(.active)
          | "\(if .height > .width then "portrait" else "landscape" end) \($names[.layout_symbol] // "")"'
      }
      names() { mmsg get layouts | jq -c '.layouts | map({(.symbol): .name}) | add'; }

      case "''${1:-}" in
        next)
          if [ -n "''${2:-}" ]; then mmsg dispatch "focusmon,$2"; fi
          read -r orientation layout < <(current)
          cycle=(tile scroller grid deck monocle)
          if [ "$orientation" = portrait ]; then
            cycle=(vertical_tile vertical_scroller vertical_grid vertical_deck monocle)
          fi
          target=''${cycle[0]}
          for i in "''${!cycle[@]}"; do
            if [ "''${cycle[$i]}" = "$layout" ]; then
              target=''${cycle[$(((i + 1) % ''${#cycle[@]}))]}
            fi
          done
          mmsg dispatch "setlayout,$target"
          ;;
        watch)
          # Each event prints a snapshot; ends with the session, as mmsg then fails.
          while mmsg get version >/dev/null 2>&1; do
            mmsg watch all-monitors | while read -r _; do
              read -r orientation layout < <(current)
              case "$orientation $layout" in
                "portrait tile" | "portrait scroller" | "portrait grid" | "portrait deck")
                  mmsg dispatch "setlayout,vertical_$layout"
                  ;;
                "landscape vertical_tile" | "landscape vertical_scroller" | \
                  "landscape vertical_grid" | "landscape vertical_deck")
                  mmsg dispatch "setlayout,''${layout#vertical_}"
                  ;;
              esac
            done
            sleep 1
          done
          ;;
        *)
          echo "usage: mango-layout next [MONITOR] | watch" >&2
          exit 2
          ;;
      esac
    '';
  };
}
