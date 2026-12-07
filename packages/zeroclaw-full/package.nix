{
  lib,
  pkgs,
  ...
}:

let
  inherit (pkgs)
    rustPlatform
    fetchFromGitHub
    fetchNpmDeps
    npmHooks
    nodejs
    pkg-config
    protobuf
    sqlite
    alsa-lib
    nix-update-script
    ;

  # Cargo's `default` set carries only the lean `default-channels` bundle, so
  # every channel and subsystem below has to be named. Names are from
  # `[features]` in the tagged Cargo.toml — they drift between releases, so
  # re-check this list whenever `version` moves.
  #
  # Deliberately left off:
  #   peripheral-rpi / probe                      — need a Pi or a debug probe
  #   embedded-web                                — postInstall already ships
  #                                                 the dashboard next to the
  #                                                 binary
  #   channel-feishu                              — an alias for channel-lark
  features =
    [
      # Broad channel bundle: lark, line, slack, signal, mattermost, irc,
      # imessage, dingtalk, qq, bluesky, git, twitch, twitter, reddit, notion,
      # mqtt, amqp, linq, nextcloud, mochat, wecom, wecom-ws, clawdtalk,
      # whatsapp-cloud, voice-call.
      "channels-full"

      # Channels outside every bundle.
      "channel-matrix"
      "channel-nostr"
      "channel-wechat"
      "voice-wake"

      # Git channel providers.
      "provider-github"
      "provider-gitea"

      # WhatsApp over the web client, alongside the Cloud API channel that
      # `channels-full` already carries.
      "whatsapp-web"

      # Keep the formerly built-in SaaS and coding CLI tools enabled.
      "tools-compat"

      # Subsystems.
      "memory-postgres"
      "observability-otel"
      "browser-native"
      "plugins-wasm"
      "plugins-wasm-cranelift"
      "webauthn"

      # Hardware discovery and simulated serial peripherals.
      "hardware"
      "dev-sim"
    ]
    ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [
      "sandbox-landlock"
      "sandbox-bubblewrap"
    ];
in
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "zeroclaw-full";
  version = "0.9.0";

  src = fetchFromGitHub {
    owner = "zeroclaw-labs";
    repo = "zeroclaw";
    tag = "v${finalAttrs.version}";
    hash = "sha256-h5x5+ubEHLS6//Fge30wp2b+MBXSasXC/YNS3uk05bM=";
  };

  cargoHash = "sha256-w0g8THP4Dg59dMPMVeK3hTQciZ2+1ldRZ8bBmFAIr9I=";

  npmDeps = fetchNpmDeps {
    inherit (finalAttrs) src;
    sourceRoot = "${finalAttrs.src.name}/web";
    hash = "sha256-xwp8rzQeZf51W4c/F//HlpYHi18Z61TeGuKD3DjUltk=";
  };
  npmRoot = "web";

  buildFeatures = features;

  doCheck = false;
  doInstallCheck = false;

  # Upstream's release profile (`lto = "fat"`, `codegen-units = 1`) is kept as
  # shipped. It makes the final link a single rustc process holding the whole
  # program, which needs more memory than a hosted CI runner has; the workflow
  # adds swap rather than relaxing the profile here.

  postPatch = ''
    # build.rs runs `npm ci && npm run build` during compilation,
    # skip and handle it ourselves in postBuild
    substituteInPlace crates/zeroclaw-gateway/build.rs \
      --replace-fail 'build_web_dashboard();' '// dashboard built via postBuild'

    # upstream hardcodes a Debian cross toolchain name that doesn't exist in the Nix sandbox
    substituteInPlace .cargo/config.toml \
      --replace-fail 'linker = "aarch64-linux-gnu-gcc"' ""
  '';

  nativeBuildInputs = [
    pkg-config
    protobuf
    nodejs
    npmHooks.npmConfigHook
  ];

  buildInputs = [
    sqlite
  ]
  ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [
    alsa-lib
  ];

  postBuild = ''
    cargo run --frozen --release --package xtask --bin web -- gen-api
    pushd web
    npm run build
    popd
  '';

  # The gateway serves the web dashboard from <binary_dir>/web/dist at runtime
  postInstall = ''
    mkdir -p $out/bin/web
    cp -r web/dist $out/bin/web/dist
  '';

  passthru.updateScript = nix-update-script { };

  meta = {
    description = "Fast, small, and fully autonomous AI assistant infrastructure, built with every channel and subsystem feature";
    homepage = "https://github.com/zeroclaw-labs/zeroclaw";
    changelog = "https://github.com/zeroclaw-labs/zeroclaw/releases/tag/${finalAttrs.src.tag}";
    license = lib.licenses.mit;
    mainProgram = "zeroclaw";
    platforms = lib.platforms.linux ++ lib.platforms.darwin;
  };
})
