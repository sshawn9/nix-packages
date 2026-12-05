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
    writableTmpDirAsHomeHook
    gitMinimal
    jq
    expect
    curl
    python3
    versionCheckHook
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
  checkFeatures = features;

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

  nativeCheckInputs = [
    writableTmpDirAsHomeHook
    gitMinimal
    # 0.8.4 added tests/architecture/release_workflow.rs, which shells out to
    # scripts/release/scoop_metadata.sh; that script needs jq.
    jq
    # The daemon job-control test drives a PTY and probes HTTP/Unix sockets.
    expect
    curl
    python3
  ];

  # buildRustPackage exports RUST_LOG="" by default. The empty EnvFilter hides
  # the warning records checked by the CLI trace tests; use CLI defaults instead.
  preCheck = ''
    unset RUST_LOG
  '';

  checkFlags = [
    # wiremock tests require socket binding, which is denied in the darwin sandbox
    "--skip=commands::update::tests::download_binary_preserves_missing_checksum_fallback"
    "--skip=commands::update::tests::download_binary_rejects_checksum_mismatch_without_writing"
    "--skip=commands::update::tests::download_binary_verifies_checksum_before_writing"
    "--skip=tests::exchange_pairing_code_posts_code_and_returns_token"
    "--skip=tests::fetch_pairing_code_reads_gateway_pair_code_response"
    "--skip=tests::gateway_addr_in_use_message_skips_occupied_restart_hint_port"
    "--skip=tests::gateway_restart_hint_uses_gateway_bind_fallback_for_hostnames"
    "--skip=integration::telegram_attachment_fallback::"
    "--skip=integration::telegram_finalize_draft::"

    # These tests build plugin fixtures for wasm32-wasip2, which nixpkgs'
    # Rust toolchain does not ship. Running published .wasm plugins only
    # needs the Cranelift host enabled above, not this cross-compilation target.
    "--skip=component::plugin_update_cli::"
    "--skip=component::plugin_info_cli::refused_configuration::"
    # tests/plugin_channel_runtime_e2e.rs
    "--skip=configured_channel_reaches_real_guest_and_shared_listener_contract"
    "--skip=a_channel_whose_guest_rejects_its_config_is_not_activated"
    "--skip=duplicate_guest_routes_reject_every_claimant_before_registry_mutation"
    "--skip=a_channel_without_an_enabled_owner_is_not_activated"
    # tests/channel_egress_e2e.rs
    "--skip=a_granted_destination_reaches_the_server"
    "--skip=an_ungranted_destination_is_denied_before_the_network"
    "--skip=a_grant_for_a_different_host_still_denies_the_server"
    "--skip=a_grant_seeded_by_the_install_ceremony_reaches_the_server"
    "--skip=a_declined_grant_denies_egress_until_the_printed_command_is_applied"
    "--skip=the_command_for_undeclared_hosts_writes_nothing_as_printed"
    "--skip=the_command_for_undeclared_hosts_grants_the_hosts_appended_to_it"
    "--skip=install_refuses_an_alias_owned_by_another_package_before_publishing_and_a_retry_binds"
    # tests/channel_websocket_e2e.rs
    "--skip=a_granted_socket_carries_inbound_and_outbound_across_polls"
    "--skip=a_server_close_is_followed_by_one_reconnect_on_the_same_store"
    "--skip=retiring_listen_and_the_channel_closes_the_socket_and_frees_its_lease"
    "--skip=a_grant_for_a_different_host_is_refused_before_the_network"
    "--skip=a_granted_host_without_the_private_carveout_is_refused"
    "--skip=a_manifest_without_websocket_client_never_constructs"
    "--skip=a_sender_outside_the_peer_group_is_dropped_at_the_host"
  ];

  # The gateway serves the web dashboard from <binary_dir>/web/dist at runtime
  postInstall = ''
    mkdir -p $out/bin/web
    cp -r web/dist $out/bin/web/dist
  '';

  doInstallCheck = true;
  nativeInstallCheckInputs = [ versionCheckHook ];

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
