# claude-ide-proxy: the IDE proxy of remote Claude sessions
# (specs/028-remote-claude-sessions, research R17). The launcher starts it
# beside each Claude instance; it holds Claude's IDE WebSocket open while the
# owner Emacs behind it comes and goes. Installed by
# workstation/agents/remote-sessions.nix.
#
# checkPhase runs tests/proxy.rs, which binds loopback ports (the build
# sandbox has loopback) and spawns `sleep` as a parent to watch.
{ lib, rustPlatform }:

rustPlatform.buildRustPackage {
  pname = "claude-ide-proxy";
  version = "0.1.0";

  src = lib.fileset.toSource {
    root = ./claude-ide-proxy;
    fileset = lib.fileset.unions [
      ./claude-ide-proxy/Cargo.toml
      ./claude-ide-proxy/Cargo.lock
      ./claude-ide-proxy/src
      ./claude-ide-proxy/tests
    ];
  };

  cargoLock.lockFile = ./claude-ide-proxy/Cargo.lock;

  meta = {
    description = "Keeps Claude Code's IDE WebSocket open while the Emacs behind it comes and goes";
    mainProgram = "claude-ide-proxy";
    platforms = lib.platforms.linux;
  };
}
