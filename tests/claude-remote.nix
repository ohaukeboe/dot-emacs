# The ERT suite of workstation/emacs/packages/claude-remote.el.
#
#   nix build .#test-claude-remote -L
#
# Run it after any change to claude-remote.el or claude-remote-test.el, and
# after bumping the claude-code-ide-src flake input or rexel: the package
# leans on a short list of claude-code-ide and rexel internals (research R2
# of specs/028-remote-claude-sessions), and this suite fails at build time,
# by name, when one of claude-code-ide's is renamed. It guards the path
# mapping on every request kind, the instance record, the port relay, the
# launcher and lockfile, and start and take-up of instances.
#
# The Emacs closure holds the real claude-code-ide, built from the flake
# input the way workstation/home.nix builds it. rexel is not in it: the
# tests stub the rexel functions the package calls. The CLI is fake, a shell
# script the suite writes, so the build needs no network, no agent and no
# credentials.
#
# Deliberately a package rather than a check: it builds an Emacs closure, and
# `nix flake check` runs before every commit.
{
  runCommand,
  emacs,
  emacsPackagesFor,
  coreutils,
  claude-code-ide-src,
}:

let
  emacsWithPackages = (emacsPackagesFor emacs).emacsWithPackages (epkgs: [
    # As in workstation/home.nix.
    (epkgs.trivialBuild {
      pname = "claude-code-ide";
      version = claude-code-ide-src.shortRev or "unstable";
      src = claude-code-ide-src;
      packageRequires = [
        epkgs.websocket
        epkgs.transient
        epkgs.web-server
      ];
    })
  ]);
in
runCommand "test-claude-remote"
  {
    nativeBuildInputs = [
      emacsWithPackages
      # The fake CLI and the launcher tests use sh, cat and chmod.
      coreutils
    ];
  }
  ''
    export HOME="$PWD/home"
    mkdir -p "$HOME"

    # The suite reads the tools of config.org from ../config.org, as in the
    # repository, to call each one through the path mapping.
    cp ${../workstation/emacs/config.org} config.org
    mkdir -p package
    cp ${../workstation/emacs/packages/claude-remote.el} package/claude-remote.el
    cp ${../workstation/emacs/packages/claude-remote-test.el} package/claude-remote-test.el
    cd package

    if ! emacs -batch -L . -l claude-remote-test.el -f ert-run-tests-batch-and-exit; then
      echo "claude-remote ERT suite failed (see the report above)"
      exit 1
    fi

    touch "$out"
  ''
