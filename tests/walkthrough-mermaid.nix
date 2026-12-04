# The real-render tests of workstation/emacs/packages/walkthrough.el.
#
#   nix build .#test-walkthrough-mermaid -L
#
# Run it after any change to how walkthrough.el calls the Mermaid renderer, and
# after a mermaid-cli bump.  tests/walkthrough.nix stubs the renderer; this
# suite calls the real `mmdc`, which starts Chromium, and guards what the stub
# cannot show: that the arguments and the two configuration files are accepted,
# that the output is an SVG image Emacs loads, that a syntax error comes back
# as one line and leaves no file, and that a cached diagram starts no process.
#
# Chromium's own sandbox needs user namespaces, which the Nix build sandbox
# does not give it, so the suite passes `--no-sandbox` through
# `walkthrough-mermaid-browser-args`.  The diagrams it renders are constants
# of the suite.  The build needs no network and no agent.
#
# Deliberately a package rather than a check: it builds an Emacs closure and
# pulls in Chromium, and `nix flake check` runs before every commit.
{
  runCommand,
  emacs,
  emacsPackagesFor,
  git,
  mermaid-cli,
  fontconfig,
  dejavu_fonts,
  makeFontsConf,
}:

let
  emacsWithPackages = (emacsPackagesFor emacs).emacsWithPackages (epkgs: [
    epkgs.magit
  ]);
in
runCommand "test-walkthrough-mermaid"
  {
    nativeBuildInputs = [
      emacsWithPackages
      git
      mermaid-cli
      fontconfig
    ];
    # Chromium measures labels with a real font; without one it logs errors.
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
