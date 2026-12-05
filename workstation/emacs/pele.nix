# pele.el: Mermaid editing and SVG rendering in Emacs. Its renderer is a C
# module (QuickJS running the Pele engine) built here with Pango measuring
# text, since pele-download-module's prebuilt binary does not run on NixOS.
# pele.el loads pele-native.so from its own directory, so it is installed
# beside the Lisp files. Used by workstation/home.nix and by the render tests
# of walkthrough.el (tests/walkthrough-mermaid.nix).
{
  trivialBuild,
  markdown-mode,
  pkg-config,
  python3,
  pango,
  fontconfig,
  src,
  version,
}:

trivialBuild {
  pname = "pele";
  inherit src version;
  nativeBuildInputs = [
    pkg-config
    python3
  ];
  buildInputs = [
    pango
    fontconfig
  ];
  packageRequires = [ markdown-mode ];
  preBuild = ''
    make TEXT_BACKEND=pango pele-native.so
  '';
  postInstall = ''
    install -m444 pele-native.so $out/share/emacs/site-lisp/
  '';
}
