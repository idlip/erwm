# Development shell for erwm: run nix-shell, or direnv allow once.
# Emacs is left out on purpose: erwm runs on your own Emacs 31 or
# newer from PATH (pwayl or pgtk).
# nixpkgs-unstable is pinned so river and Zig move ahead of the OS.
# To bump it, set a newer rev and run nix-prefetch-url --unpack on the URL.
with import (fetchTarball {
  # nixpkgs-unstable, 2026-12-26
  url = "https://github.com/NixOS/nixpkgs/archive/dc6ea0273c338051f4e9a3cbfc6f6525e1a04aa0.tar.gz";
  sha256 = "1mk4kkd7856bfwzvy8b2hkx1mj02rffhi6vx7rh2al7navhpsdsz";
}) { };

pkgs.mkShell {
  buildInputs = with pkgs; [
    just
    river
    foot
    git
  ];
}
