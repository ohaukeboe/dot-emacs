# The ERT suite of workstation/emacs/packages/design-doc.el.
#
#   nix build .#test-design-doc -L
#
# Run it after any change to design-doc.el, design-doc-test.el or the
# skill's template.org and features.org, which are copied in beside the suite
# and checked against the document rules. Babel executors are stubbed: the
# suite covers parsing, every rule of the document format, the
# header-argument limit, which blocks the user's Emacs and design-doc-run each
# execute, stamps, the decision index, remarks and the prompts sent. Real
# mmdc, PlantUML and Graphviz output, the theme and the look are left to
# specs/027-system-design-document/quickstart.md.
#
# Deliberately a package rather than a check: it builds an Emacs closure, and
# `nix flake check` runs before every commit.
{
  runCommand,
  emacs,
}:

runCommand "test-design-doc" { nativeBuildInputs = [ emacs ]; } ''
  export HOME="$PWD/home"
  mkdir -p "$HOME" package
  cp ${../workstation/emacs/packages/design-doc.el} package/design-doc.el
  cp ${../workstation/emacs/packages/design-doc-test.el} package/design-doc-test.el
  cp ${../workstation/agents/skills/design-document/template.org} package/template.org
  cp ${../workstation/agents/skills/design-document/features.org} package/features.org
  cd package

  if ! emacs -batch -L . -l design-doc-test.el -f ert-run-tests-batch-and-exit; then
    echo "design-doc ERT suite failed (see the report above)"
    exit 1
  fi

  touch "$out"
''
