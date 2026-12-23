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
  util-linux,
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
      # `script` runs the frame tests on a pseudo-terminal.
      util-linux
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

    # Batch Emacs cannot make frames, so the frame tests run in a terminal.
    # The timeout turns an Emacs that waits for a key into a failure.
    export TERM=xterm
    status=0
    timeout 120 script -qec "stty rows 60 cols 200; emacs -nw -Q -L . -l agent-shell-workspace-test.el --eval '(agent-shell-workspace-test-run-frames \"report.txt\")'" /dev/null \
      > /dev/null || status=$?
    cat report.txt || true
    if [ "$status" -ne 0 ] || [ ! -f report.txt ]; then
      echo "agent-shell-workspace frame tests failed (exit status $status)"
      exit 1
    fi

    touch "$out"
  ''
