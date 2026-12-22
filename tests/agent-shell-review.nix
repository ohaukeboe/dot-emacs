# The ERT suite of workstation/emacs/packages/agent-shell-review.el.
#
#   nix build .#test-agent-shell-review -L
#
# Run it after any change to agent-shell-review.el or its test file, and after
# bumping emacs-overlay: the package calls agent-shell internals, and
# agent-shell changes often. The suite starts real shells of the real
# agent-shell with a fake agent, so the build needs no network and no
# credentials.
#
# Deliberately a package rather than a check: it builds an Emacs closure, and
# `nix flake check` runs before every commit.
{
  runCommand,
  emacs,
  emacsPackagesFor,
  python3,
}:

let
  emacsWithPackages = (emacsPackagesFor emacs).emacsWithPackages (epkgs: [ epkgs.agent-shell ]);
in
runCommand "test-agent-shell-review"
  {
    nativeBuildInputs = [
      emacsWithPackages
      # The fake agent.
      python3
    ];
  }
  ''
    export HOME="$PWD/home"
    mkdir -p "$HOME"

    mkdir -p package
    cp ${../workstation/emacs/packages/agent-shell-review.el} package/agent-shell-review.el
    cp ${../workstation/emacs/packages/agent-shell-review-test.el} package/agent-shell-review-test.el
    # For the label of a thread.
    cp ${../workstation/emacs/packages/claude-review.el} package/claude-review.el
    cd package

    if ! emacs -batch -L . -l agent-shell-review-test.el -f ert-run-tests-batch-and-exit; then
      echo "agent-shell-review ERT suite failed (see the report above)"
      exit 1
    fi

    touch "$out"
  ''
