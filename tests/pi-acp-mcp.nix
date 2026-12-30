# pi-acp gives the MCP servers of an ACP client to Pi, in a new and in a
# restored session.
#
#   nix build .#test-pi-acp-mcp -L
#
# Run it after an update of nixpkgs: the patch depends on the sources of pi-acp
# and on the extension API of Pi.
{
  callPackage,
  python3,
  runCommand,
}:
runCommand "test-pi-acp-mcp"
  {
    nativeBuildInputs = [
      (callPackage ../workstation/agents/packages/pi-acp.nix { })
      python3
    ];
  }
  ''
    export HOME=$PWD/home
    mkdir -p "$HOME/.pi/agent" project
    timeout 100 python3 ${./pi-acp-mcp.py} ${./agent-box-mcp.py}
    touch $out
  ''
