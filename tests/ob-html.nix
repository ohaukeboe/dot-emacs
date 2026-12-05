# The ERT suite of workstation/emacs/packages/ob-html.el.
#
#   nix build .#test-ob-html -L
#
# Run it after any change to ob-html.el or ob-html-test.el. Batch Emacs has
# no canvas images and the suite starts no Chromium: it covers the key
# translation, the result region and the handling of frames out of sight. That
# a page really shows is checked by eye (see the ob-html section of config.org).
#
# Deliberately a package rather than a check: it builds an Emacs closure, and
# `nix flake check` runs before every commit.
{
  runCommand,
  emacs,
  emacsPackagesFor,
}:

let
  emacsWithPackages = (emacsPackagesFor emacs).emacsWithPackages (epkgs: [ epkgs.websocket ]);
in
runCommand "test-ob-html" { nativeBuildInputs = [ emacsWithPackages ]; } ''
  export HOME="$PWD/home"
  mkdir -p "$HOME" package
  cp ${../workstation/emacs/packages/ob-html.el} package/ob-html.el
  cp ${../workstation/emacs/packages/ob-html-test.el} package/ob-html-test.el
  cd package

  if ! emacs -batch -L . -l ob-html-test.el -f ert-run-tests-batch-and-exit; then
    echo "ob-html ERT suite failed (see the report above)"
    exit 1
  fi

  touch "$out"
''
