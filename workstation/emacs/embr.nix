# embr, a browser that draws a headless Chromium in an Emacs buffer.
#
# Upstream makes a Python venv, downloads a browser and compiles the canvas
# module next to embr.el on first use. The store is read-only, so all three
# come from Nix: a Python with Playwright and its Chromium, and the module of
# embr-canvas.nix, linked to where embr looks for it.
{
  melpaBuild,
  embr-canvas,
  makeWrapper,
  nvSources,
  playwright-driver,
  python3,
  runCommand,
}:

let
  browsers = playwright-driver.browsers.override {
    withFirefox = false;
    withWebkit = false;
  };
  python = runCommand "embr-python" { nativeBuildInputs = [ makeWrapper ]; } ''
    makeWrapper ${python3.withPackages (ps: [ ps.playwright ])}/bin/python3 $out/bin/python3 \
      --set PLAYWRIGHT_BROWSERS_PATH ${browsers}
  '';
in
melpaBuild {
  pname = "embr";
  # Upstream tags are like 0.99-2, which package.el reads as a pre-release.
  version = builtins.replaceStrings [ "-" ] [ "." ] nvSources.embr.version;
  inherit (nvSources.embr) src;

  # Render pages at the scale of the display. Upstream renders at 1x, which
  # Emacs then enlarges to a blurry image.
  patches = [ ./embr-hidpi.patch ];

  # setup.sh is for the optional blocklist and extensions.
  files = ''(:defaults "embr.py" "setup.sh" "native")'';

  postPatch = ''
    substituteInPlace embr.el --replace-fail \
      '(expand-file-name ".venv/bin/python" embr--data-dir)' \
      '"${python}/bin/python3"'
  '';

  postInstall = ''
    ln -s ${embr-canvas}/share/emacs/site-lisp/embr-canvas.so \
      $out/share/emacs/site-lisp/elpa/embr-*/native/
  '';
}
