<picture>
  <source media="(prefers-color-scheme: dark)" srcset="logo/page-dark.svg">
  <img src="logo/page-light.svg" alt="page: a P cut out of a square" width="120">
</picture>

# page

A small web browser in Guile: one WebKitGTK view in one window, no tabs,
no address bar, history in a plain file (`~/history.scm`), bookmarks as
files in `~/marks`. The browser of
[Schemium](https://schemium.dev), a Guile desktop where
everything is a file; windows are arranged by the window manager, not by
page.

<p align="center">
  <img src="docs/img/page.png" alt="A page window showing schemium.dev, with the command list open at the top and filtered by the word find" width="860"><br>
  <sub>The whole window is the web page. The command list (Ctrl+Shift+P) comes and goes on top of it, the same as in Hubert; here in Schemium's paper colours.</sub>
</p>

**Status:** browsing, the picker, history, bookmarks, per-site settings,
downloads and login filling work and are tested, and page is Schemium's
default browser. How it is built and what is still open:
[DESIGN.md](DESIGN.md).

## Use

```sh
page                      # a window with the picker
page gnu.org              # a URL, a bare host, a file or a search
page --profile work URL   # another set of cookies and storage
```

`page URL` while page runs opens a new window in the running process.
There is no browser chrome: Ctrl+L asks for a URL or a web search and
shows no history while you type; the history and bookmarks commands
search those. Ctrl+F finds in the page. Ctrl+Shift+P
lists every command. The default keys are in [DESIGN.md](DESIGN.md#keys).

| What | Where |
|---|---|
| History, one line per page load | `~/history.scm` |
| Bookmarks, one file each; folders are yours | `~/marks/*.scm` |
| Login records and their age-encrypted secrets | `~/pass/*.scm`, `~/pass/*.age` |
| Downloads | `~/downloads` |
| Cookies, cache, site storage | `~/.local/share/page/<profile>`, `~/.cache/page/<profile>` |
| Configuration | `~/.config/page/init.scm` |
| Desktop entry (for `xdg-open` and a default-browser setting) | `share/applications/page.desktop` |

```scheme
;; ~/.config/page/init.scm
(bind! page-map "Ctrl+KeyD" 'mark-page)
(bind! page-map "Ctrl+KeyL" 'go-to)
(site "news.example" #:javascript #f)
(site "*.bank.example" #:history #f)     ; never record these
(set-option! 'search-url "https://duckduckgo.com/?q=%s")
(define-command (gnu) "Open gnu.org." (open-page (current-page) "https://gnu.org"))
```

page listens on a socket in `$XDG_RUNTIME_DIR/page/`: Schemium's
`schemium repl page` and Hubert's `*repl*` page talk to the running browser
through it, and a function you redefine there is used at once.

Records are data: page reads them with `read` and never evaluates them.
Titles from web pages are stripped of control characters. A login is
filled only into an HTTPS page whose host equals the record's host, after
you pick and confirm it; the secret goes from `passage` through a pipe into
the page.

## Develop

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

## License

GPL-3.0-or-later.
