# page: design

page is a small web browser in Guile: one WebKitGTK view in one window, no
tabs, history in a plain file. It is the browser of
[Schemium](https://github.com/mariuswin/schemium), whose
[DESIGN.md](https://github.com/mariuswin/schemium/blob/main/DESIGN.md) has
the whole picture (kinds, q, Gliver, the rules). This document describes
page as it is and what is still open; it is kept up to date with the code.

## Context

- Gliver, the window manager, is the only program that splits, stacks or
  tabs. page only opens windows and never asks for a position; a new one
  goes into the focused stack.
- Shared settings come from the Guile module `(my settings)`. page starts
  without it and falls back to its own defaults.
- Records are data, parsed with `read`, never `eval`. Secrets are never
  plain files and never appear in search results. Plain tools keep working.
  Any part may crash alone. One Guile version for everything.
- Browser history is the only activity on the machine that is logged.
- page is Guile 3 (3.0.9 or later, the version Guix pins) with G-Golf, GTK
  4 and WebKitGTK 6.0, on Linux and Wayland.

Why a new browser: Nomad (Guile) was removed from Guix in September 2025
and has tabs; surf is controlled through X11 window properties;
qutebrowser keeps its own history and bookmarks.

## Behaviour

- No browser chrome: no tab bar, address bar, bookmark menu, history page
  or GTK title bar. Windows are undecorated; the title shows in Gliver's
  tabs.
- Opening: Ctrl+L asks for a URL or a search. It lists nothing while you
  type, so history never shows over your shoulder. The history and
  bookmarks commands search those on purpose.
- Finding: Ctrl+F finds in the page as you type; Enter and F3 go to the
  next match, Shift+Enter and Shift+F3 to the previous one, Escape ends.
- New windows: Ctrl+click, middle click and links that ask for a new tab
  (or `window.open`) open a new window.
- Back and forward work within a window. The list lives in memory and ends
  with the window.
- One process per profile. page is a GtkApplication
  (`io.github.mariuswin.page.<profile>`); `page URL` in a shell hands the
  URL to the running process, which opens a window. If page crashes, all
  pages close; you reopen them from history.

```sh
page                      # a window asking for a URL
page gnu.org              # a URL, a bare host, a file or a search
page --profile work URL   # another set of cookies and storage
```

## Files

| What | Where |
|---|---|
| History, one line per page load | `~/history.scm` |
| Bookmarks, one file each; folders are yours | `~/marks/*.scm` |
| Login records and their age-encrypted secrets | `~/pass/*.scm`, `~/pass/*.age` |
| Downloads | `~/downloads` |
| Cookies, cache, site storage | `~/.local/share/page/<profile>`, `~/.cache/page/<profile>` |
| Configuration | `~/.config/page/init.scm` |
| Desktop entry | `share/applications/page.desktop` |

### History

Each page load (http, https and file pages; back and forward too) adds one
line to `~/history.scm`, created with mode 600:

```scheme
((kind . visit) (title . "Guile Reference") (url . "https://www.gnu.org/software/guile/manual/") (time . "2026-12-27T14:03:12"))
```

`time` is local time as an ISO string. A line is written when a load
finishes, after waiting up to 1.5 s for the title. Titles are written by
strangers: control characters and bidi overrides are stripped before they
are written and before they are shown, and the record is written with
`write`. You search history and delete lines from it with q (the visit
kind); page has no history view of its own.

### Bookmarks

Ctrl+D asks for tags (words, may be empty) and writes
`~/marks/<title-as-words>.scm`:

```scheme
((kind . mark) (title . "Guile Reference")
 (url . "https://www.gnu.org/software/guile/manual/") (tags . (guile docs)))
```

An existing file is never replaced (`-2`, `-3` is added). Folders are made
by moving the files; the picker shows a bookmark's folder.

### Downloads

Downloads go to `~/downloads` (created when needed) under the name the site
suggests, without path parts. An existing file is never replaced.

## The picker

go-to (Ctrl+L) is a prompt without items: the typed text is the address.
The bookmarks command picks from `~/marks`, the history command from
`~/history.scm`, newest first. The command palette lists each command with
the first sentence of its text and its shortest key, without those that
only work in a prompt or a find.

`(page match)` matches as Hubert does: words in any order, each a substring
or a regular expression, case counting only for a word with a capital; or,
after Alt+Z, fzf's syntax and a ranking on fzf's scale (Hubert uses the
nucleo library, so the order of close matches can differ). Enter takes the
selected item; with nothing matching the list stays open. In a picker with
`#:free? #t` the typed text may be the answer: Enter with nothing matching,
or Alt+Enter, takes it. Until q exists,
page reads `~/marks` and `~/history.scm` itself; then it should take its
items from q.

A prompt can also follow the text as you type (`#:on-change`) and run
something when cancelled (`#:on-cancel`); find uses both. While a find is
lit, `find-map` comes before `page-map`.

Typed text is a URL when it has a scheme (http, https, file, about, data).
`https://` is added to a bare host (`gnu.org/software`), `http://` to
localhost and IP addresses. Everything else is a web search, DuckDuckGo by
default:

```scheme
(set-option! 'search-url "https://duckduckgo.com/?q=%s")
```

## Keys

All changeable in init.scm. Keys name physical key positions, as in Hubert.

| Key | Command |
|---|---|
| Ctrl+L | go-to (address or search, this window) |
| Ctrl+F | find (as you type) |
| F3 / Shift+F3 | find-next / find-previous |
| Ctrl+N | go-to-new-window |
| Ctrl+D | mark-page |
| Ctrl+Shift+L | fill-login |
| Ctrl+Shift+P | command-palette |
| Alt+Left / Alt+Right, the Back/Forward keys | back / forward |
| F5, Ctrl+R | reload |
| Ctrl+= / Ctrl+- / Ctrl+0 | zoom |
| Ctrl+W / Ctrl+Q | close-window / quit |

In a picker: Up/Down, Tab move; Page Up/Down move 15; Enter takes the
selected item; Alt+Enter takes the typed text where it may be the answer;
Alt+Z switches to fzf's matching; Escape cancels. Outside a
picker, Escape belongs to the web page. Bindings are single chords; key
sequences ("Alt+KeyO KeyB") are not supported yet.

While a find is lit (find-map): Enter / Shift+Enter next / previous,
Escape find-end.

Other commands: history, bookmarks, stop-loading, clear-site-data (this page's site),
clear-all-site-data, open-elsewhere.

## Configuration

```scheme
;; ~/.config/page/init.scm
(bind! page-map "Ctrl+KeyD" 'mark-page)
(bind! page-map "Ctrl+KeyL" 'go-to)
(site "news.example" #:javascript #f)
(site "*.bank.example" #:history #f)     ; never record these
(set-option! 'search-url "https://duckduckgo.com/?q=%s")
(define-command (gnu) "Open gnu.org." (open-page (current-page) "https://gnu.org"))
```

init.scm runs in a module that sees `(page config)` and `(page browser)`.
An error in it is shown and page starts anyway. `(page browser)` exports
`all-pages`, `current-page`, `page-uri`, `open-page`, `open-window`,
`pick`, `prompt`, `prompt-set-text!`, `page-eval` and `show-message`, for
init.scm and tests.

Site rules: `"*.bank.example"` matches bank.example itself and every host
below it; a plain pattern matches only that host. A later rule wins.
Changing JavaScript between sites makes WebKit start that load once more
(the setting has to be right before WebKit picks the web process).

## The REPL socket

`page/repl.scm` listens on `$XDG_RUNTIME_DIR/page/PROFILE.sock`. A client
connects and writes one form; page evaluates it in `(guile-user)`, sends
what it prints and closes. Prompt, values, errors and `,doc` are the
client's: Schemium's `tools/repl.scm` sends a form that makes them.

- The form runs in GTK's event loop, as a key's command does, so it may
  touch windows. It holds the browser up while it runs; the client puts a
  limit of ten seconds around it. GLib wakes page for a connection, and a
  client that writes nothing is dropped after a second.
- Page's modules are not declarative, so the compiler inlines nothing
  across them and a redefinition reaches page's own callers.
- Whoever can open the socket can do what page can, cookies and filling
  logins included. It is in a folder only you can enter. Web pages
  have no way to open a Unix socket.
- Not Guile's own server (`(system repl server)`): each client is a thread
  there, and GTK may be used from one thread only.
- G-Golf 0.8.7's `g-unix-fd-add` fails (its table of conditions is compiled
  to `#f`), so the module makes the GLib source itself.

## Look

The picker looks like Hubert's floating one: the same box (at most 760
pixels wide, 56 from the top, over a dimmed page), colours, faces and rows,
from `palette`, `dark?`, `font-picker` and `text-size` in `(my settings)`.
It is drawn here with GTK, so a change to one picker belongs in both (in
Hubert `app/src/picker.rs`). Find does not dim the page, its matches are on
it. Messages use `font-ui`, `font-size`, `color-paper` and `color-ink`:
paper on ink, no rounded corners. Without the module, or with a colour that
is not `#rgb`, `#rrggbb` or `#rrggbbaa`, GTK's own theme colours.
`(page style)` builds the CSS and is tested without a window.
Its width follows the window's while it is open (`fit-prompt!`, checked every
50 ms: a new window has no width yet, and GTK has no signal for a tiled one).

## Cookies and cache

Cookies, cache and site storage are databases owned by WebKit, in one
folder per profile. They persist, so you stay logged in. clear-site-data
and clear-all-site-data delete them for one site or all.

## Filling a login

1. You press Ctrl+Shift+L.
2. page looks for records whose host is exactly the page's host (lower
   case, trailing dot ignored). It never matches on the title; a subdomain
   does not match its parent, and nothing is filled unless the page is
   HTTPS.
3. You pick an entry and confirm it with Enter. Nothing is filled without a
   key press.
4. page checks the page's host again, runs `passage show NAME` with
   `PASSAGE_DIR=~/pass` and reads the first line through a pipe: the secret
   never touches a file or the clipboard. It fills the form from an isolated
   script world (`page-fill`) of the main frame.

Web pages have no route to q, the shell or your folders; WebKit's process
sandbox stays on.

## When a site does not work

Expect problems with DRM video and some heavy web apps. open-elsewhere runs,
by default,
`guix shell --container --network --no-cwd --expose=$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY --preserve=... ungoogled-chromium-wayland font-dejavu -- chromium URL`:
a fresh profile each time and no access to your folders. It does not play
DRM video (Widevine is not in Guix). Set your own with
`(set-option! 'open-elsewhere (lambda (url) (list ...)))` or a list to which
the URL is appended.

## Default browser

`page.desktop` declares page a web browser for http, https and HTML files,
so `xdg-open`, and programs that use it, open links in page. Which browser
is the default is the machine's choice (Schemium's `home.scm`), not page's.

## Building and testing

The Guix package is `guix.scm`; Schemium copies it into `my/packages.scm`
with a git-fetch source and checks it in its VM test. `flake.nix` is for
development and tests on NixOS only: nixpkgs has no G-Golf, so the flake
builds the GNU release 0.8.7, with the libraries it loads pointed at the
store.

`make check` runs the unit tests (records, URLs, login matching, keys,
config, style), checks `page.desktop`, and runs the window test: page under
a headless Weston with an empty HOME, driven through `tests/drive-init.scm`. It also talks to the REPL socket.

## Open

- [ ] Passkeys: test WebKitGTK on your important sites.
- [ ] open-elsewhere has not run on the machine yet (Chromium's own sandbox
  inside the container, /dev/shm and the GPU may need more options).
- [ ] Age identities protected by a passphrase: passage then wants a
  terminal.
- [ ] Key sequences in bindings.
- [ ] The picker from q instead of reading the files itself.
- [ ] A week as the only browser, and a look-alike host refused on a real
  site (Schemium's build step 7).

## License

GPL-3.0-or-later.
