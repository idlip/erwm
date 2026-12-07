# Development shell for erwm: run nix-shell, or direnv allow once.
# Emacs is left out on purpose: erwm runs on your own Emacs 31 or
# newer from PATH (pwayl or pgtk).
with import <nixpkgs> { };

pkgs.mkShell {
  buildInputs = with pkgs; [
    just
    river
    foot
    git
  ];
}
