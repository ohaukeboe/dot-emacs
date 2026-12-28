# The Bash rewriter chain (workstation/agents/default.nix) must leave a call
# unchanged when sandbox.excludedCommands covers every command in it, and
# rewrite any other call. Uses the deployed hook and settings.
#
#   nix build .#test-rewriter-chain -L
{
  lib,
  runCommand,
  jq,
  writeText,
  settings,
}:

let
  chain = lib.findFirst (lib.hasInfix "agent-bash-rewriter-chain") (throw "no rewriter chain hook") (
    lib.concatMap (m: map (h: h.command or "") m.hooks) settings.hooks.PreToolUse
  );
  settingsFile = writeText "settings.json" (
    builtins.toJSON { sandbox = { inherit (settings.sandbox) excludedCommands; }; }
  );
in
runCommand "test-rewriter-chain" { nativeBuildInputs = [ jq ]; } ''
  export HOME="$PWD/home"
  mkdir -p "$HOME/.claude"
  cp ${settingsFile} "$HOME/.claude/settings.json"

  check() {
    local want=$1 got=unchanged
    [ -z "$(jq -n --arg c "$2" '{tool_name: "Bash", tool_input: {command: $c}}' | ${chain})" ] || got=rewritten
    [ "$got" = "$want" ] || { echo "want $want, got $got: $2"; exit 1; }
  }

  check unchanged 'bd update x --status open --assignee ""'
  check unchanged 'agent-workspace give x --to linus'
  check unchanged 'bd update x --status open && agent-workspace give x --to linus'
  check unchanged 'bd update x --notes "a && bd b"'

  check unchanged 'git -C /home/x/main merge --ff-only feat/y'
  check unchanged 'bd update x --notes "ready to commit"'

  check rewritten 'git -C /home/x/main merge --no-ff feat/y'
  check rewritten 'git -C /home/x/main commit -m "x merge --ff-only y"'
  check rewritten 'agent-workspace monitor add --name x'
  check rewritten 'bd update x && touch y'
  check rewritten 'touch y && bd update x'
  check rewritten 'bd update x &&'
  check rewritten 'bd update x & touch y'
  check rewritten 'bd update x &&& touch y'
  check rewritten 'bd list | head'
  check rewritten 'bd update x && bd show $(touch y)'
  check rewritten $'bd update x &&\ntouch y'

  touch "$out"
''
