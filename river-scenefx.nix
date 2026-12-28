# river master with river-scenefx.patch: river draws with SceneFX and
# speaks ext-background-effect-v1, so Emacs can blur what shows through
# a translucent frame (the blur-background frame parameter).
#
# From a checkout:
#   nix-build -E 'with import <nixpkgs> { }; callPackage ./river-scenefx.nix { }'
{
  lib,
  stdenv,
  river,
  scenefx,
  fetchFromCodeberg,
  fetchFromGitHub,
}:

let
  # River master needs Zig 0.17.1. It comes from the nixpkgs-unstable rev
  # of shell.nix (bump both together); everything else comes from the
  # caller's nixpkgs. Zig only compiles: it links against the build's C
  # compiler and libraries.
  zig =
    (import (fetchTarball {
      url = "https://github.com/NixOS/nixpkgs/archive/dc6ea0273c338051f4e9a3cbfc6f6525e1a04aa0.tar.gz";
      sha256 = "1mk4kkd7856bfwzvy8b2hkx1mj02rffhi6vx7rh2al7navhpsdsz";
    }) { inherit (stdenv.hostPlatform) system; }).zig_0_17;

  # SceneFX master: blur fixes after the 0.5 release (a screencast crash,
  # stale pixels at blur edges) and the scene changes of wlroots 0.20.2.
  scenefx-master = scenefx.overrideAttrs {
    version = "0.5-unstable-2026-12-01";
    src = fetchFromGitHub {
      owner = "wlrfx";
      repo = "scenefx";
      rev = "40c7188fe44e0701987ae690f7bbef7376efa8d4";
      hash = "sha256-vtbNnulPCxHtOopiFJFG9k9VXIXh0V2N1G+iXyBa2WM=";
    };
  };
in
river.overrideAttrs (
  finalAttrs: previousAttrs: {
    pname = "river-scenefx";
    version = "0.6.0-dev-27a353d";

    src = fetchFromCodeberg {
      owner = "river";
      repo = "river";
      rev = "27a353de68d09462aabaabc6202c9aa0e24f7b2f";
      hash = "sha256-ZEgb1H8KmA1totB1DrYHIEUMNC1urnNp1PlwQBiubd4=";
    };

    patches = [ ./river-scenefx.patch ];

    nativeBuildInputs = map (
      input: if lib.getName input == "zig" then zig else input
    ) previousAttrs.nativeBuildInputs;

    zigDeps = zig.fetchDeps {
      inherit (finalAttrs) src pname version;
      fetchAll = true;
      hash = "sha256-m9qXQPqrZzw7N0VjfCFJ3PZKbb3udzR0r8Xys4YEGL4=";
    };

    buildInputs = previousAttrs.buildInputs ++ [ scenefx-master ];

    # The version check expects the nixpkgs release number.
    doInstallCheck = false;

    meta = previousAttrs.meta // {
      description = "river master drawn with SceneFX, with ext-background-effect-v1 blur";
    };
  }
)
