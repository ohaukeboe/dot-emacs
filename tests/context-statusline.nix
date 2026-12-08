# Byte-for-byte tests for workstation/agents/packages/context-statusline.nix,
# run by `nix flake check`. Contract:
# specs/007-context-hygiene/contracts/statusline.md, plus the usage tap's
# limits.json from specs/013-mango-islands-shell/contracts/usage-record.md.
#
# Each case pipes a status-line payload in and compares stdout and the exit
# code.
{
  runCommand,
  callPackage,
  jq,
}:

let
  plain = callPackage ../workstation/agents/packages/context-statusline.nix {
    warnTokens = 200000;
    strongTokens = 400000;
  };
  tapped = callPackage ../workstation/agents/packages/context-statusline.nix {
    warnTokens = 200000;
    strongTokens = 400000;
    usageTap = true;
  };
in
runCommand "context-statusline-test" { } ''
  export HOME="$TMPDIR/home"
  mkdir -p "$HOME/.claude"

  esc=$(printf '\033')
  dim() { printf '%s' "$esc[2m$1$esc[0m"; }
  yellow() { printf '%s' "$esc[33m$1$esc[0m"; }
  strong() { printf '%s' "$esc[1;37;41m$1$esc[0m"; }
  tokens() { printf '{"context_window":{"total_input_tokens":%s}}' "$1"; }

  failures=0
  # check NAME EXE INPUT EXPECTED
  check() {
    local actual rc=0
    actual=$(printf '%s' "$3" | "$2"; echo x) || rc=$?
    actual=''${actual%x}
    if [ "$rc" -ne 0 ] || [ "$actual" != "$4" ]; then
      echo "FAIL $1: exit $rc"
      printf '  expected: %q\n  actual:   %q\n' "$4" "$actual"
      failures=$((failures + 1))
    else
      echo "ok   $1"
    fi
  }

  sl=${plain}/bin/context-statusline
  check "empty object"  "$sl" '{}'                   ""
  check "null"          "$sl" 'null'                 ""
  check "zero"          "$sl" "$(tokens 0)"          ""
  check "garbage"       "$sl" 'garbage'              ""
  check "38211 dim"     "$sl" "$(tokens 38211)"      "$(dim 38K)"
  check "200000 dim"    "$sl" "$(tokens 200000)"     "$(dim 200K)"
  check "200001 yellow" "$sl" "$(tokens 200001)"     "$(yellow 200K)"
  check "412000 strong" "$sl" "$(tokens 412000)"     "$(strong 412K)"
  check "1250000 1.2M"  "$sl" "$(tokens 1250000)"    "$(strong 1.2M)"
  check "1000000 1.0M"  "$sl" "$(tokens 1000000)"    "$(strong 1.0M)"

  # Usage tap: same output, plus limits.json.
  export XDG_STATE_HOME="$TMPDIR/state"
  limits="$XDG_STATE_HOME/agent-usage/limits.json"
  tap=${tapped}/bin/context-statusline
  rl='{"context_window":{"total_input_tokens":38211},"rate_limits":{"five_hour":{"used_percentage":42.5,"resets_at":1794668040},"seven_day":{"used_percentage":61,"resets_at":1794992400}}}'
  check "tap output"    "$tap" "$rl" "$(dim 38K)"
  # tapfile NAME JQ-FILTER: the filter must hold on limits.json.
  tapfile() {
    if ${jq}/bin/jq -e "$2" "$limits" >/dev/null 2>&1; then
      echo "ok   $1"
    else
      echo "FAIL $1"; cat "$limits" 2>/dev/null || echo "  (no file)"
      failures=$((failures + 1))
    fi
  }
  tapfile "tap writes both" '.session == {used_percentage: 42.5, resets_at: 1794668040}
    and .weekly == {used_percentage: 61, resets_at: 1794992400}
    and (.updated_at | type) == "number"'
  check "tap no limits" "$tap" "$(tokens 38211)" "$(dim 38K)"
  tapfile "no limits keeps file" '.session.used_percentage == 42.5'
  check "tap one window" "$tap" '{"rate_limits":{"seven_day":{"used_percentage":70,"resets_at":1}}}' ""
  tapfile "missing window is null" '.session == null and .weekly.used_percentage == 70'
  check "tap garbage"   "$tap" 'garbage' ""
  tapfile "garbage keeps file" '.weekly.used_percentage == 70'
  rm -rf "$XDG_STATE_HOME"
  mkdir -p "$XDG_STATE_HOME"
  chmod a-w "$XDG_STATE_HOME"
  check "tap unwritable" "$tap" "$rl" "$(dim 38K)"
  chmod u+w "$XDG_STATE_HOME"

  [ "$failures" -eq 0 ] || { echo "$failures case(s) failed"; exit 1; }
  touch "$out"
''
