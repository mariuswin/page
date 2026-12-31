# Development

Guile 3, G-Golf, GTK 4 and WebKitGTK 6.0, Linux and Wayland only. On NixOS:

```sh
nix develop -c bin/page          # run from the checkout
nix develop -c make check        # unit tests, page.desktop and the window test
nix develop -c make check-unit   # unit tests only (no window)
```

The window test (`tests/window.sh`) starts page under a headless Weston
with an empty HOME, loads local pages and drives the commands through
`tests/drive-init.scm`. On Guix, `guix build -f guix.scm` builds the
package; the machine repository's VM test checks it there.
