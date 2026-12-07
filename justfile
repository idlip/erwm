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
try:
    test -n "$WAYLAND_DISPLAY"
    timeout 1800 river -no-xwayland -c 'emacs -Q -L . -l docs/try.el; kill $PPID' 2>&1 | tee docs/run.log
