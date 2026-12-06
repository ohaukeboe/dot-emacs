# The ERT suite of workstation/emacs/packages/claude-review.el.
#
#   nix build .#test-claude-review -L
#
# Run it after any change to claude-review.el or claude-review-test.el, and
# after bumping the claude-code-ide-src flake input: the glue leans on
# claude-code-ide internals (how an instance is started, its side-window slot,
# its session struct), and this suite fails at build time when one is renamed.
# It guards what a review thread is started with (the fork and resume flags),
# which window slot it takes, how its conversation id is found again, and that
# the main instance is never treated as a thread.
#
# The Emacs closure holds the real claude-code-ide, built from the flake input
# the way workstation/home.nix builds it, and the eat terminal backend.  The
# tests start real instances with `claude-code-ide--start-session' under
# `emacs -batch'; only the CLI is fake, a shell script the suite writes that
# records its arguments.  So the build needs no network, no agent and no
# credentials.  Eat starts every process through /usr/bin/env, which the build
# sandbox does not have, so the suite's fixture points that one path at the
# `env' on PATH; nothing of claude-code-ide is stubbed but the two session
# accessors that need a connected CLI (see the suite's commentary).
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
    # The terminal backend the instances run in: it needs no native module.
    epkgs.eat
  ]);
in
runCommand "test-claude-review"
  {
    nativeBuildInputs = [
      emacsWithPackages
      # The fake CLI uses cat and mkdir.
      coreutils
    ];
  }
  ''
    export HOME="$PWD/home"
    mkdir -p "$HOME"

    mkdir -p package
    cp ${../workstation/emacs/packages/claude-review.el} package/claude-review.el
    cp ${../workstation/emacs/packages/claude-review-test.el} package/claude-review-test.el
    # For the session files of an instance on another machine.
    cp ${../workstation/emacs/packages/claude-remote.el} package/claude-remote.el
    cd package

    if ! emacs -batch -L . -l claude-review-test.el -f ert-run-tests-batch-and-exit; then
      echo "claude-review ERT suite failed (see the report above)"
      exit 1
    fi

    touch "$out"
  ''
