# The ERT suite of workstation/emacs/packages/walkthrough.el.
#
#   nix build .#test-walkthrough -L
#
# Run it after any change to walkthrough.el or walkthrough-test.el.  The
# suite guards what Nix evaluation cannot see: the hunk-coverage rule a draft
# walkthrough is validated against, the step buffer Magit builds from the two
# commits, the finding marks written back to the file, and the comment label
# that lost its range when Magit renamed `magit-buffer-range'.
#
# The tests build a throwaway repository with git, so the build needs git but
# no network and no agent.
#
# After the batch suite, the display tests of walkthrough-display-test.el run
# in a second Emacs.  Batch Emacs has no redisplay, so window widths, margins
# and wrapped lines mean nothing there.  That Emacs is started with `-nw`
# under `script`, which gives it a pseudo-terminal of 160 columns by 50 rows:
# a real frame that needs no display server.  It writes its ERT report to a
# file, which is printed here, and its exit status fails the build.
#
# Deliberately a package rather than a check: it builds an Emacs closure, and
# `nix flake check` runs before every commit.
{
  runCommand,
  emacs,
  emacsPackagesFor,
  git,
  coreutils,
  util-linux,
}:

let
  # magit brings its own dependencies onto the load path; markdown-mode is
  # what renders explanations, and the suite checks the rendering.  olivetti
  # is what the display tests centre the text with.
  emacsWithPackages = (emacsPackagesFor emacs).emacsWithPackages (epkgs: [
    epkgs.magit
    epkgs.markdown-mode
    epkgs.olivetti
  ]);
in
runCommand "test-walkthrough"
  {
    nativeBuildInputs = [
      emacsWithPackages
      git
      coreutils
      # `script` runs the display tests on a pseudo-terminal.
      util-linux
    ];
  }
  ''
    export HOME="$PWD/home"
    mkdir -p "$HOME"

    # git refuses to guess, and the fixture's commits would warn on every run.
    git config --global init.defaultBranch main
    git config --global user.email "test@example.com"
    git config --global user.name "Test"

    mkdir -p package
    cp ${../workstation/emacs/packages/walkthrough.el} package/walkthrough.el
    cp ${../workstation/emacs/packages/walkthrough-test.el} package/walkthrough-test.el
    cp ${../workstation/emacs/packages/walkthrough-display-test.el} package/walkthrough-display-test.el
    cd package

    if ! emacs -batch -L . -l walkthrough-test.el -f ert-run-tests-batch-and-exit; then
      echo "walkthrough ERT suite failed (see the report above)"
      exit 1
    fi

    # The display tests.  The terminal's size is set inside the pseudo-terminal
    # before Emacs starts, and what Emacs draws there is thrown away.  The
    # timeout turns an Emacs that waits for a key into a failure.
    export TERM=xterm
    display_status=0
    timeout 300 script -qec "stty rows 50 cols 160; emacs -nw -Q -L . -l walkthrough-display-test.el --eval '(walkthrough-display-test-run \"display-report.txt\")'" /dev/null \
      > /dev/null || display_status=$?
    if [ -f display-report.txt ]; then
      cat display-report.txt
    else
      echo "the display tests wrote no report: Emacs did not start in the terminal frame"
    fi
    if [ "$display_status" -ne 0 ] || [ ! -f display-report.txt ]; then
      echo "walkthrough display tests failed (exit status $display_status, see the report above)"
      exit 1
    fi

    touch "$out"
  ''
