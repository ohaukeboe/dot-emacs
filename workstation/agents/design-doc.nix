{
  config,
  pkgs,
  ...
}:
let
  # The agent's half of a design document (docs/design/<slug>/design.org):
  # executes the document's code blocks marked `:eval yes` (any Babel
  # language), recalculates its tables, Lisp formulas included, checks its
  # LaTeX fragments with tectonic, and saves. It runs in the agent's sandbox
  # and refuses to run anywhere it can write to $HOME, so what a block may do
  # is bounded by the sandbox. The user's Emacs only draws the diagrams; see
  # workstation/emacs/packages/design-doc.el and the "Design documents"
  # section of config.org.
  designDocRun = pkgs.writeShellApplication {
    name = "design-doc-run";
    runtimeInputs = [ pkgs.tectonic ];
    text = ''
      exec "${config.programs.emacs.finalPackage}/bin/emacs" --batch \
        -l ${../emacs/packages/design-doc.el} -f design-doc-batch-run "$@"
    '';
  };
in
{
  home.packages = [ designDocRun ];
}
