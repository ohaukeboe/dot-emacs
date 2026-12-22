{
  android-tools,
  buildNpmPackage,
  makeWrapper,
  nvSources,
}:

buildNpmPackage {
  pname = "mobile-mcp";
  version = nvSources.mobile-mcp.version;
  src = nvSources.mobile-mcp.src;
  sourceRoot = "package";
  npmDepsFetcherVersion = 2;
  npmDepsHash = "sha256-JFKla09R0TicdxbE9kBRioFgpIPucGIB42Kpabv9aMA=";
  npmFlags = [
    "--omit=dev"
    "--ignore-scripts"
    # upstream 1.0.23 pins @modelcontextprotocol/server 2.4.0 below the ^2.6.0 peer of @modelcontextprotocol/node
    "--legacy-peer-deps"
  ];
  dontNpmBuild = true;
  preInstall = "mkdir -p node_modules";
  postPatch = "cp ${../mobile-mcp-lock.json} package-lock.json";

  nativeBuildInputs = [ makeWrapper ];
  # Android device control shells out to `adb`; the server resolves it from
  # ANDROID_HOME/platform-tools first, then bare `adb` on PATH.
  postFixup = ''
    wrapProgram $out/bin/mcp-server-mobile \
      --prefix PATH : ${android-tools}/bin
  '';
}
