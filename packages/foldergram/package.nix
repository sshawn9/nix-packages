{
  lib,
  stdenv,
  fetchFromGitHub,
  fetchPnpmDeps,
  pnpmConfigHook,
  pnpm_10,
  nodejs_22,
  makeWrapper,
  autoPatchelfHook,
  ffmpeg,
}:

stdenv.mkDerivation (finalAttrs: {
  pname = "foldergram";
  version = "1.2.2";

  src = fetchFromGitHub {
    owner = "foldergram";
    repo = "foldergram";
    tag = "v${finalAttrs.version}";
    hash = "sha256-mVrDv2M898ewsGHpUOE/RUcxXOhy8DFPdmeBSvAyhzw=";
  };

  pnpmDeps = fetchPnpmDeps {
    inherit (finalAttrs) pname version src;
    pnpm = pnpm_10;
    fetcherVersion = 3;
    hash = "sha256-uCah6xuiPgujLctZ+I9S4Vaz7Izo//bodCpndBD8OlI=";
  };

  nativeBuildInputs = [
    nodejs_22
    pnpm_10
    pnpmConfigHook
    makeWrapper
    autoPatchelfHook
  ];
  buildInputs = [ stdenv.cc.cc.lib ];

  buildPhase = ''
    runHook preBuild
    pnpm run build
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    appDir="$out/lib/foldergram"
    mkdir -p "$out/bin" "$appDir/client"
    # Deploy only compiled code and migrations; omit development sources and tests.
    npm --prefix server pkg set --json 'files=["dist","db/migrations"]'
    pnpm --config.inject-workspace-packages=true --filter @foldergram/server \
      deploy --prod --offline --ignore-scripts "$appDir/server"
    rm "$appDir/server/pnpm-lock.yaml"
    # pnpm also installs Sharp's musl variants. Keep only glibc libraries so
    # autoPatchelf cannot select an incompatible libvips with the same SONAME.
    rm -rf "$appDir/server/node_modules/.pnpm/"@img+sharp-*linuxmusl-*
    find "$appDir/server/node_modules" -type l -path '*/@img/*linuxmusl*' -delete
    cp -r client/dist "$appDir/client/dist"
    cp LICENSE "$appDir/LICENSE"

    makeWrapper ${lib.getExe nodejs_22} "$out/bin/foldergram" \
      --set NODE_ENV production \
      --prefix PATH : ${lib.makeBinPath [ ffmpeg ]} \
      --add-flags "$appDir/server/dist/index.js"

    for action in migrate rescan; do
      makeWrapper ${lib.getExe nodejs_22} "$out/bin/foldergram-$action" \
        --set NODE_ENV production \
        --prefix PATH : ${lib.makeBinPath [ ffmpeg ]} \
        --add-flags "$appDir/server/dist/scripts/$action.js"
    done

    runHook postInstall
  '';

  meta = {
    description = "Folder-based photo and video gallery";
    homepage = "https://github.com/foldergram/foldergram";
    license = lib.licenses.agpl3Only;
    mainProgram = "foldergram";
    platforms = [ "x86_64-linux" ];
  };
})
