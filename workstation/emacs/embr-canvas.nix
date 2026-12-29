# embr's canvas module on its own: a dynamic module that decodes a JPEG into
# the pixel buffer of a canvas image (embr-canvas-blit-jpeg). ob-html.el
# (packages/) and embr (embr.nix) feed it the frames of a headless Chromium.
# Installed into site-lisp, so `(require 'embr-canvas)' finds it.
#
# The source enables the canvas API from Emacs 32 on. The Emacs it is built
# for here is 31 with the canvas patch (workstation/home.nix), whose
# emacs-module.h has the same canvas_data slot, so the version check is
# lowered; `embr-canvas-supported-p' still tests the running Emacs.
{
  lib,
  stdenv,
  emacs,
  libjpeg,
  pkg-config,
  nvSources,
}:

stdenv.mkDerivation {
  pname = "embr-canvas";
  inherit (nvSources.embr) version src;

  sourceRoot = "source/native";

  nativeBuildInputs = [ pkg-config ];
  buildInputs = [ libjpeg ];

  postPatch = lib.optionalString (lib.versionOlder emacs.version "32") ''
    substituteInPlace embr-canvas.c \
      --replace-fail 'EMACS_MAJOR_VERSION >= 32' 'EMACS_MAJOR_VERSION >= 31'
  '';

  makeFlags = [ "EMACS_INCLUDE=${emacs}/include" ];

  installPhase = ''
    runHook preInstall
    install -Dm444 embr-canvas.so $out/share/emacs/site-lisp/embr-canvas.so
    runHook postInstall
  '';

  meta = {
    description = "Dynamic module that blits JPEG frames into an Emacs canvas image";
    homepage = "https://github.com/emacs-os/embr.el";
    license = lib.licenses.gpl3Plus;
    platforms = lib.platforms.linux;
  };
}
