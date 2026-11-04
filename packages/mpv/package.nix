{
  ffmpeg,
  lib,
  mpv,
  mpvScripts,
  mpv-unwrapped,
  stdenv,
  ...
}:

let
  player = mpv-unwrapped.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [ ./mpv-video-triple.patch ];
  });
  next-subtitle = mpvScripts.buildLua {
    pname = "mpv-next-subtitle";
    version = "0-unstable";
    src = ./scripts;
    runtime-dependencies = [ ffmpeg ];
  };
in
mpv.override {
  mpv-unwrapped = player;
  scripts =
    lib.optionals stdenv.hostPlatform.isLinux [
      (mpvScripts.mpris.override { mpv-unwrapped = player; })
    ]
    ++ [
      mpvScripts.uosc
      (mpvScripts.thumbfast.override { mpv-unwrapped = player; })
      next-subtitle
    ];
}
