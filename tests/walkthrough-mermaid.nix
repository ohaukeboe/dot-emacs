# The real-render tests of workstation/emacs/packages/walkthrough.el.
#
#   nix build .#test-walkthrough-mermaid -L
#
# Run it after any change to how walkthrough.el calls the Mermaid renderer, and
# after a pele.el bump.  tests/walkthrough.nix stubs the renderer; this suite
# calls the real pele.el with its native module (workstation/emacs/pele.nix),
# and guards what the stub cannot show: that pele accepts the call, that the
# output is an SVG image Emacs loads, that a syntax error comes back as one
# line and leaves no file, that the render started without waiting calls back,
# and that a cached diagram renders nothing.  The build needs no network and
# no browser.
#
# Deliberately a package rather than a check: it builds an Emacs closure and
# the native module, and `nix flake check` runs before every commit.
{
  runCommand,
  emacs,
  emacsPackagesFor,
  callPackage,
  git,
  dejavu_fonts,
  makeFontsConf,
  peleSrc,
}:

let
  emacsWithPackages = (emacsPackagesFor emacs).emacsWithPackages (epkgs: [
    epkgs.magit
    (callPackage ../workstation/emacs/pele.nix {
      inherit (epkgs) trivialBuild markdown-mode;
      src = peleSrc;
      version = peleSrc.shortRev or "unstable";
    })
  ]);
in
runCommand "test-walkthrough-mermaid"
  {
    nativeBuildInputs = [
      emacsWithPackages
      git
    ];
    # Pango measures labels with a real font.
    FONTCONFIG_FILE = makeFontsConf { fontDirectories = [ dejavu_fonts ]; };
  }
  ''
    export HOME="$PWD/home"
    mkdir -p "$HOME"

    mkdir -p package
    cp ${../workstation/emacs/packages/walkthrough.el} package/walkthrough.el
    cp ${../workstation/emacs/packages/walkthrough-mermaid-test.el} package/walkthrough-mermaid-test.el
    cd package

    if ! emacs -batch -L . -l walkthrough-mermaid-test.el -f ert-run-tests-batch-and-exit; then
      echo "walkthrough Mermaid render suite failed (see the report above)"
      exit 1
    fi

    touch "$out"
  ''
