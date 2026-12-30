# emskin, a nested Wayland compositor that puts other programs in Emacs
# windows.
{
  autoPatchelfHook,
  fetchpatch,
  ffmpeg,
  lib,
  libGL,
  libx11,
  libxcursor,
  libxi,
  libxkbcommon,
  makeWrapper,
  nvSources,
  pkg-config,
  rustPlatform,
  stdenv,
  wayland,
  xwayland-satellite,
}:

rustPlatform.buildRustPackage {
  pname = "emskin";
  version = lib.removePrefix "v" nvSources.emskin.version;
  inherit (nvSources.emskin) src;

  # Tell embedded programs the fractional scale of the display; without it
  # they are blurry. Upstream closed the pull request without merging it:
  # https://github.com/emskin/emskin/pull/76
  patches = [
    (fetchpatch {
      url = "https://github.com/emskin/emskin/commit/09bb10143a71de36da329b82afa1073fd199e3f5.patch";
      hash = "sha256-HELZJ5n4T2i1CqMFAwZ3rZ0PFUDJBTxy60peQiRo+Ho=";
    })
  ];

  # Upstream commits no Cargo.lock. For a new release, run
  # `cargo generate-lockfile` in its source and copy the result here.
  cargoLock = {
    lockFile = ./emskin-Cargo.lock;
    outputHashes."smithay-0.7.0" = "sha256-oQ5zqAaQI2FbFxByterrgq5zfHGPU9vY5Dc1hDm39HM=";
  };
  postPatch = ''
    ln -s ${./emskin-Cargo.lock} Cargo.lock
  '';

  cargoBuildFlags = [
    "--package=emskin"
    "--package=emskin-bar"
  ];
  # The tests start compositors.
  doCheck = false;

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
    pkg-config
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

  # xwayland-satellite runs X11 programs, ffmpeg records the screen. emskin
  # does not take the keymap from the host, so repeat the layout of modules/wm.
  postInstall = ''
    install -Dm644 -t $out/share/applications crates/emskin/assets/emskin.desktop
    install -Dm644 -t $out/share/pixmaps crates/emskin/assets/emskin.png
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
    platforms = lib.platforms.linux;
  };
}
