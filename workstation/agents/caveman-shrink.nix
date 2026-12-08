# caveman-shrink: a stdio proxy that compresses MCP server output. The
# `shrink` option of mkMcpServer in mcp-servers.nix puts it in front of a
# server's command.
{ pkgs, ... }:
let
  caveman-shrink = pkgs.buildNpmPackage {
    pname = "caveman-shrink";
    version = pkgs.nvSources.caveman-shrink.version;
    src = pkgs.nvSources.caveman-shrink.src;
    sourceRoot = "package";
    forceEmptyCache = true;
    npmDepsHash = "sha256-zwmQFXAy1jNftdZjHNmogMlO9VNC5fHqvcwVfcpTc8Q=";
    dontNpmBuild = true;
    preInstall = "mkdir -p node_modules";
    postPatch = ''
            cat > package-lock.json << 'LOCKEOF'
      {
        "name": "caveman-shrink",
        "version": "${pkgs.nvSources.caveman-shrink.version}",
        "lockfileVersion": 3,
        "requires": true,
        "packages": {
          "": {
            "name": "caveman-shrink",
            "version": "${pkgs.nvSources.caveman-shrink.version}"
          }
        }
      }
      LOCKEOF
    '';
  };
in
{
  agents.tools.caveman-shrink.packages = [ caveman-shrink ];
}
