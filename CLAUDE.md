# page: notes for Claude

- SPEC.md is the user's spec. Don't edit it; record deviations in
  DEVIATIONS.md.
- page is part of the user's Guile desktop: ~/Sync/Code/machine (Guix
  system config, SPEC.md with the whole design, my/packages.scm where page
  gets a Guix package). Hubert (~/Sync/Code/hubert) is the editor; its
  Scheme API (pickers, bind!, define-command) is the model for page's
  init.scm style.
- Guile 3 with G-Golf, GTK 4, WebKitGTK 6.0. Linux/Wayland only.
- This machine is NixOS: no global installs; use a flake dev shell
  (`nix develop -c ...`) or `nix shell nixpkgs#<pkg> -c ...`. Guix itself is
  not installed here; the Guix package is tested in the machine repo's VM
  test (tests/vm/).
- Don't invent requirements. Plain text files. Commit logically on main
  (never commit secrets; it will become a public GitHub repo). There is no
  remote yet: the user creates the GitHub repository; push once `origin`
  exists. Tests must pass before a commit.
- Long commands (builds, VM runs) go to the background with a log file.
