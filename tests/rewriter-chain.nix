# The Bash rewriter chain (workstation/agents/default.nix), as deployed: it
# runs the rtk stage, asks for a sensitive command and leaves other commands and
# tools alone.
#
#   nix build .#test-rewriter-chain -L
{
  lib,
  runCommand,
  jq,
  settings,
}:

let
  chain = lib.findFirst (lib.hasInfix "agent-bash-rewriter-chain") (throw "no rewriter chain hook") (
    lib.concatMap (m: map (h: h.command or "") m.hooks) settings.hooks.PreToolUse
  );
in
runCommand "test-rewriter-chain" { nativeBuildInputs = [ jq ]; } ''
  export HOME="$PWD/home"
  mkdir -p "$HOME"

  # check JQ-TEST COMMAND [TOOL]: the test sees the hook's output, or {}.
  check() {
    local out
    out=$(jq -n --arg c "$2" --arg t "''${3:-Bash}" '{tool_name: $t, tool_input: {command: $c}}' | ${chain})
    jq -e ".hookSpecificOutput | $1" <<<"''${out:-{\}}" >/dev/null || { echo "failed: $2: $out"; exit 1; }
  }

  check '.updatedInput.command == "rtk git status"' 'git status'
  check '. == null' 'sleep 1'
  check '.permissionDecision == "ask"' 'git push origin main'
  check '.permissionDecision == "ask"' 'git clean -fd'
  check '. == null' 'bd update x' Read

  touch "$out"
''
