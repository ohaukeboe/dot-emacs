# Org built from its main branch (the org-src flake input), packaged the way
# GNU ELPA packages a release: `make autoloads` generates org-version.el and
# org-loaddefs.el, which the git tree lacks, and the tarball carries etc/ for the
# ODT exporter. Installed with elpaBuild, it lands in site-lisp/elpa like the
# ELPA Org it replaces, so package.el activates it ahead of the Org bundled
# with Emacs. Used by the org override in workstation/home.nix.
{
  lib,
  stdenv,
  emacs,
  elpaBuild,
  compat,
  src,
}:

let
  # The Version: header of lisp/org.el, e.g. "10.0-pre".
  orgVersion = lib.removePrefix ";; Version: " (
    lib.findFirst (lib.hasPrefix ";; Version: ") (throw "org-main: no Version: header in lisp/org.el") (
      lib.splitString "\n" (builtins.readFile "${src}/lisp/org.el")
    )
  );
  date = lib.substring 0 8 (src.lastModifiedDate or "19700101");
  # package.el cannot parse "-pre"; "10.0pre20261204" parses and sorts below
  # "10.0", so the release counts as newer.
  version =
    if lib.hasSuffix "-pre" orgVersion then
      "${lib.removeSuffix "-pre" orgVersion}pre${date}"
    else
      "${orgVersion}.${date}";

  tarball = stdenv.mkDerivation {
    name = "org-${version}.tar";
    inherit src;
    nativeBuildInputs = [ emacs ];

    buildPhase = ''
      runHook preBuild
      make autoloads EMACS=emacs \
        ORGVERSION=${orgVersion} \
        GITVERSION=${orgVersion}-g${src.shortRev or "unknown"}
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      dir=org-${version}
      mkdir "$dir"
      cp lisp/*.el "$dir"/
      cp -r etc "$dir"/etc
      cat > "$dir"/org-pkg.el <<'EOF'
      (define-package "org" "${version}"
        "Outline-based notes management and organizer"
        '((emacs "28.2") (compat "31")))
      EOF
      tar cf "$out" "$dir"
      runHook postInstall
    '';
  };
in
elpaBuild {
  pname = "org";
  inherit version;
  src = tarball;
  packageRequires = [ compat ];
  meta = {
    homepage = "https://orgmode.org";
    description = "Outline-based notes management and organizer (main branch)";
    license = lib.licenses.gpl3Plus;
  };
}
