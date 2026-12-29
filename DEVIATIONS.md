# Deviations from SPEC.md

Where page differs from the spec, and choices the spec leaves open.

## First cut (2026-12-27)

1. **G-Golf is built by the flake.** nixpkgs has no G-Golf, so `flake.nix`
   builds the GNU release 0.8.7, with the libraries it loads pointed at the
   store. The flake is for development and tests on NixOS only; `guix.scm`
   is the real package (not built here: no Guix on this machine).
2. **The picker reads ~/marks and ~/history.scm itself.** `(sys kinds)` and
   q do not exist yet. When they do, the picker should take its items from
   q. Deleting a history line is q's job (the visit kind) and is not in
   page.
3. **History line format** (decided 2026-12-27): `time` is local time as an
   ISO string, e.g.
   `((kind . visit) (title . "Guile Reference") (url . "https://...") (time . "2026-12-27T14:03:12"))`.
   Titles are stripped of control characters (and bidi overrides) before
   they are written as well as before they are shown. The file is created
   with mode 600. A line is written when a load finishes, after waiting up
   to 1.5 s for the title; back and forward add a line too. Only http,
   https and file pages are recorded.
4. **Bookmarks** (decided 2026-12-27): the mark key asks for tags (words,
   may be empty) and writes `~/marks/<title-as-words>.scm`. An existing
   file is never replaced (`-2`, `-3` is added). Folders are made by moving
   the files.
5. **Web search: DuckDuckGo** (decided 2026-12-27), set with
   `(set-option! 'search-url "https://...?q=%s")`. Typed text is a URL when
   it has a scheme (http, https, file, about, data), `https://` is added to
   a bare host (`gnu.org/software`), `http://` to localhost and IP
   addresses; everything else is a search.
6. **Site patterns:** `"*.bank.example"` matches bank.example itself and
   every host below it; a plain pattern matches only that host. A later
   `site` rule wins. Changing JavaScript between sites makes WebKit start
   that load once more (the setting has to be right before WebKit picks the
   web process for the navigation).
7. **One process per profile.** page is a GtkApplication
   (`io.github.mariuswin.page.<profile>`); `page URL` in a shell hands the
   URL to the running process, which opens a window. This matches the
   failure rule (if page crashes all pages close). `page --profile NAME`
   uses `~/.local/share/page/NAME` (cookies, storage) and
   `~/.cache/page/NAME`; the default profile is `default`.
8. **Default keys** (fill key decided 2026-12-27), all changeable in
   init.scm:

   | Key | Command |
   |---|---|
   | Ctrl+L | go-to (picker in this window) |
   | Ctrl+N | go-to-new-window |
   | Ctrl+D | mark-page |
   | Ctrl+Shift+L | fill-login |
   | Ctrl+Shift+P | command-palette (as in Hubert) |
   | Alt+Left / Alt+Right, the keyboard's Back/Forward keys | back / forward |
   | F5, Ctrl+R | reload |
   | Ctrl+= / Ctrl+- / Ctrl+0 | zoom |
   | Ctrl+W / Ctrl+Q | close-window / quit |

   In a picker: Up/Down, Tab, Ctrl+N/P move; Enter takes the selected item;
   Alt+Enter takes the typed text as it is; Escape or Ctrl+G cancels.
   Escape is left to the web page outside a picker. Bindings are single
   chords; key sequences ("Alt+KeyO KeyB") are not
   supported yet.
9. **Commands beyond the spec:** go-to-new-window, command-palette,
   reload, stop-loading, zoom, close-window, quit. The spec names
   mark-page, go-to, open-elsewhere and the clear command; the latter are
   `clear-site-data` (this page's site) and `clear-all-site-data`.
10. **Filling a login:** a record matches only when its host is exactly the
    page's host (lower case, trailing dot ignored); a subdomain does not
    match its parent. After you pick an entry and confirm with Enter, page
    checks the page's host again, runs `passage show NAME` with
    `PASSAGE_DIR=~/pass` and reads the first line through a pipe, then
    fills the form from an isolated script world (`page-fill`) of the main
    frame. Untested: age identities with a passphrase (passage then wants
    a terminal) and passkeys (the spec's open decision).
11. **open-elsewhere: WebKit stays the main engine, Chromium is the
    fallback** (decided 2026-12-27). The command runs, by default,
    `guix shell --container --network --no-cwd --expose=$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY --preserve=... ungoogled-chromium-wayland font-dejavu -- chromium URL`:
    a fresh profile each time, no access to your folders. Not tested yet
    (no Guix here; Chromium's own sandbox inside the container, /dev/shm
    and the GPU may need more options). It does not play DRM video:
    Widevine is not in Guix. Set your own with
    `(set-option! 'open-elsewhere (lambda (url) (list ...)))` or a list to
    which the URL is appended.
12. **Downloads** go to `~/downloads` (created when needed) under the name
    the site suggests, without path parts; an existing file is never
    replaced.
13. **Shared settings:** the picker and messages use `font-ui`,
    `font-size`, `color-paper` and `color-ink` from `(my settings)` when
    it loads: the picker is ink on paper with the selected line inverted,
    a message paper on ink, no rounded corners (the machine's paper look).
    Without the module, or with a colour that is not `#rgb`/`#rrggbb`/
    `#rrggbbaa`, GTK's own theme colours. The CSS is built by
    `(page style)`, tested without a window.
14. **Scripting hooks for init.scm and tests:** `(page browser)` exports
    `all-pages`, `current-page`, `page-uri`, `open-page`, `open-window`,
    `pick`, `prompt`, `prompt-set-text!`, `page-eval` and `show-message`.
    init.scm runs in a module that sees `(page config)` and
    `(page browser)`; an error in it is shown and page starts anyway.
15. **License: GPL-3.0-or-later** (decided 2026-12-27), as machine.
16. **A desktop entry** (`page.desktop`, installed to
    `share/applications`) declares page a web browser for `http`, `https`
    and HTML files, so `xdg-open`, and programs that use it (Hubert),
    open links in page. Which browser is the default is the machine's
    choice (its `mimeapps.list`), not page's.
17. **No GTK title bar:** windows are undecorated, so GTK draws no header
    bar (River asks clients to draw their own decorations, and GTK would
    otherwise draw title, minimise, maximise and close). The title shows
    in the window manager's tabs.
