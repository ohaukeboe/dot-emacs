# The ERT suite of workstation/emacs/packages/agent-shell-workspace.el.
#
#   nix build .#test-agent-shell-workspace -L
#
# Run it after any change to agent-shell-workspace.el or its test file, and
# after bumping emacs-overlay: the package reads agent-shell's state and calls
# some of its internals, and agent-shell changes often. The suite types the
# sidebar's keys in a real window layout, against the real agent-shell with
# fake shells, so the build needs no network, no agent and no credentials.
#
# Deliberately a package rather than a check: it builds an Emacs closure, and
# `nix flake check` runs before every commit.
{
  runCommand,
  emacs,
  emacsPackagesFor,
  coreutils,
}:

let
  emacsWithPackages = (emacsPackagesFor emacs).emacsWithPackages (epkgs: [ epkgs.agent-shell ]);
in
runCommand "test-agent-shell-workspace"
  {
    nativeBuildInputs = [
      emacsWithPackages
      # The fake shells run cat.
      coreutils
    ];
  }
  ''
    export HOME="$PWD/home"
    mkdir -p "$HOME"

    mkdir -p package
    cp ${../workstation/emacs/packages/agent-shell-workspace.el} package/agent-shell-workspace.el
    cp ${../workstation/emacs/packages/agent-shell-workspace-test.el} package/agent-shell-workspace-test.el
    cd package

    if ! emacs -batch -L . -l agent-shell-workspace-test.el -f ert-run-tests-batch-and-exit; then
      echo "agent-shell-workspace ERT suite failed (see the report above)"
      exit 1
    fi

    touch "$out"
  ''
