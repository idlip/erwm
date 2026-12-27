# river master with river-scenefx.patch: river draws with SceneFX and
# speaks ext-background-effect-v1, so Emacs can blur what shows through
# a translucent frame (the blur-background frame parameter).
#
# From a checkout:
#   nix-build -E 'with import <nixpkgs> { }; callPackage ./river-scenefx.nix { }'
{
  lib,
  river,
  scenefx,
  zig_0_17,
  fetchFromCodeberg,
  fetchFromGitHub,
}:

# River master needs Zig 0.17.1, and the nixpkgs river recipe uses
# zig_0_17 from river 0.5.2 on.
assert lib.assertMsg
  (lib.versionAtLeast river.version "0.5.2" && lib.versionAtLeast zig_0_17.version "0.17.1")
  "river-scenefx needs a nixpkgs with river 0.5.2 and Zig 0.17.1 or newer (this one has river ${river.version}, Zig ${zig_0_17.version}); use nixpkgs-unstable";

let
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
    version = "0.6.0-dev-606390d";

    src = fetchFromCodeberg {
      owner = "river";
      repo = "river";
      rev = "606390d05cbd3a8dece6d934cc3e906fb0bc1855";
      hash = "sha256-FbHVI1Lj71spQzsklaaOCmJXj1IRGdzhPE+FCkJ6Cug=";
    };

    patches = [ ./river-scenefx.patch ];

    buildInputs = previousAttrs.buildInputs ++ [ scenefx-master ];

    # The version check expects the nixpkgs release number.
    doInstallCheck = false;

    meta = previousAttrs.meta // {
      description = "river master drawn with SceneFX, with ext-background-effect-v1 blur";
    };
  }
)
