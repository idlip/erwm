# erwm tasks. Run `just` to list them.

default:
    @just --list

# Clone the reference projects into docs/refs, to read, never to run.
refs:
    mkdir -p docs/refs
    test -d docs/refs/river || git clone https://codeberg.org/river/river docs/refs/river
    test -d docs/refs/river-0.5.2 || git clone --depth 1 --branch v0.5.2 https://codeberg.org/river/river docs/refs/river-0.5.2
    test -d docs/refs/wiki || git clone https://codeberg.org/river/wiki docs/refs/wiki
    test -d docs/refs/wayland || git clone https://gitlab.freedesktop.org/wayland/wayland.git docs/refs/wayland
    test -d docs/refs/rau || git clone https://github.com/thkoch2001/rau docs/refs/rau
    test -d docs/refs/reka || git clone https://codeberg.org/tazjin/reka.git docs/refs/reka
    test -d docs/refs/exwm || git clone https://github.com/emacs-exwm/exwm docs/refs/exwm
    test -d docs/refs/gliver || git clone https://codeberg.org/ebeem/gliver docs/refs/gliver
    test -d docs/refs/tinyrwm || git clone https://codeberg.org/river/tinyrwm docs/refs/tinyrwm
    test -d docs/refs/rijan || git clone https://codeberg.org/ifreund/rijan docs/refs/rijan
    test -d docs/refs/ashrwm || git clone https://github.com/shadowash8/ashrwm docs/refs/ashrwm
    test -d docs/refs/ropotamo || git clone https://code.goryachev.org/ropotamo/ropotamo docs/refs/ropotamo
    test -d docs/refs/niri-wiki || git clone https://github.com/niri-wm/niri.wiki.git docs/refs/niri-wiki

# Pull the latest commit of each reference clone.
refs-update:
    for repo in docs/refs/*/; do git -C "$repo" pull --ff-only; done

# Hands-on run of docs/try.el in a nested river; output in docs/run.log.
try river="river":
    test -n "$WAYLAND_DISPLAY"
    timeout 1800 {{river}} -no-xwayland -c 'emacs -Q -L . -l docs/try.el; kill $PPID' 2>&1 | tee docs/run.log

# Build river with river-scenefx.patch (blur) into result-river-scenefx.
river-scenefx:
    nix-build -E 'with import <nixpkgs> { }; callPackage ./river-scenefx.nix { }' -o result-river-scenefx

# Hands-on run of docs/try.el on the river-scenefx build.
try-scenefx: river-scenefx
    just try ./result-river-scenefx/bin/river

# Run the ERT tests; a .elc older than its .el is not loaded.
test:
    emacs --batch -Q -L . --eval '(setq load-prefer-newer t)' \
        -l test/erwm-test.el -l test/erwm-utils-test.el \
        -f ert-run-tests-batch-and-exit

# Byte-compile in place, so a :load-path setup loads erwm compiled.
compile:
    emacs --batch -Q -L . -f batch-byte-compile erwm-protocol.el erwm.el erwm-utils.el

# Write the config blocks of README.org to etc/ and share/.
tangle:
    emacs --batch -Q -l ob-tangle --eval '(org-babel-tangle-file "README.org")'

# Rebuild erwm-protocol.el from the XML in protocol/.
protocols:
    emacs --batch -Q -l protocol/generate.el \
        --eval '(erwm-generate-protocol-file "erwm-protocol.el")'

# Byte-compile with warnings as errors, lint, then test.
check: && test
    #!/usr/bin/env bash
    set -euo pipefail
    package_directory=$(mktemp -d)
    generated_directory=$(mktemp -d)
    trap 'rm -rf "$package_directory" "$generated_directory"' EXIT
    emacs --batch -Q -l protocol/generate.el \
        --eval "(erwm-generate-protocol-file \"$generated_directory/erwm-protocol.el\")"
    diff -u erwm-protocol.el "$generated_directory/erwm-protocol.el" \
        || { echo "erwm-protocol.el is stale: run just protocols"; exit 1; }
    cp README.org "$generated_directory/"
    emacs --batch -Q -l ob-tangle --eval "(org-babel-tangle-file \"$generated_directory/README.org\")"
    for directory in etc share; do diff -ru "$directory" "$generated_directory/$directory" \
        || { echo "$directory/ is stale: run just tangle"; exit 1; }; done
    emacs --batch -Q -L . --eval '(setq byte-compile-error-on-warn t)' \
        -f batch-byte-compile erwm-protocol.el erwm.el erwm-utils.el
    for file in erwm.el erwm-protocol.el erwm-utils.el; do
        checkdoc=$(emacs --batch -Q --eval "(checkdoc-file \"$file\")" 2>&1)
        [ -z "$checkdoc" ] || { echo "$checkdoc"; exit 1; }
    done
    emacs --batch -Q -L . \
        --eval "(setq package-user-dir \"$package_directory\")" \
        -l tools/lint/package-lint.el \
        --eval '(setq package-lint-main-file "erwm.el")' \
        -f package-lint-batch-and-exit erwm.el erwm-protocol.el erwm-utils.el
    emacs --batch -Q -L . -l tools/lint/xr.el -l tools/lint/relint.el \
        -f relint-batch erwm.el erwm-protocol.el erwm-utils.el
