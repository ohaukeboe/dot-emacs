# emskin, a nested Wayland compositor that puts other programs in Emacs
# windows. Upstream's release binary; nvfetcher.toml says why.
{
  autoPatchelfHook,
  ffmpeg,
  lib,
  libGL,
  libx11,
  libxcursor,
  libxi,
  libxkbcommon,
  makeWrapper,
  nvSources,
  stdenv,
  wayland,
  xwayland-satellite,
}:

stdenv.mkDerivation {
  pname = "emskin";
  inherit (nvSources.emskin) version src;
  sourceRoot = ".";

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];
  buildInputs = [
    libxkbcommon
    stdenv.cc.cc.lib
  ];
  # Opened with dlopen, so autoPatchelf cannot find them by itself.
  runtimeDependencies = map lib.getLib [
    libGL
    libx11
    libxcursor
    libxi
    libxkbcommon
    wayland
  ];

  installPhase = ''
    runHook preInstall
    install -Dm755 -t $out/bin emskin emskin-bar
    install -Dm644 -t $out/share/applications assets/emskin.desktop
    install -Dm644 -t $out/share/pixmaps assets/emskin.png
    runHook postInstall
  '';

  # xwayland-satellite runs X11 programs, ffmpeg records the screen. emskin
  # does not take the keymap from the host, so repeat the layout of modules/wm.
  postInstall = ''
    wrapProgram $out/bin/emskin \
      --suffix PATH : ${
        lib.makeBinPath [
          ffmpeg
          xwayland-satellite
        ]
      } \
      --set-default XKB_DEFAULT_LAYOUT eu \
      --set-default XKB_DEFAULT_OPTIONS caps:ctrl_modifier
  '';

  meta = {
    description = "Nested Wayland compositor for Emacs";
    homepage = "https://github.com/emskin/emskin";
    license = lib.licenses.gpl3Only;
    mainProgram = "emskin";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
