# page: spec

*The user's spec for page, taken from the system spec of 2026-12-26
(the `machine` repository, SPEC.md, which has the whole picture: kinds, q,
rules, Gliver). Do not edit it; record differences in DEVIATIONS.md.*

Context from the system spec:

- page is a new, small browser: one window per page, no tabs, and its
  history in a plain file. Browser history is the only activity that is
  logged.
- Gliver (a Guile window manager on River) is the only program that splits,
  stacks or tabs. page only opens windows and never asks for a position.
- Shared settings come from the Guile module `(my settings)` (fonts,
  colours, theme). Programs must start without it and fall back to their
  own defaults.
- Rules: records are data, parsed with `read`, never `eval`; secrets are
  never plain files and never appear in search results; plain tools keep
  working; any part may crash alone; use one Guile version for everything.
- Kinds: `mark` (~/marks, one small .scm file per bookmark: title, url,
  tags; opens in page) and `visit` (~/history.scm, one line per page visit:
  title, url, time; opens in page, delete removes the line). A bookmark is
  one record:
  `((kind . mark) (title . "Guile Reference") (url . "https://www.gnu.org/software/guile/manual/") (tags . (guile docs)))`
- Security: page titles are written by strangers; write records with
  `write`, never by joining strings, and strip control characters before
  showing them. Web pages have no route to q, the shell or your folders.
  WebKit's process sandbox stays on.
- Failure: if page crashes all pages close; recovery is reopening from
  history.
- Build order step 7: "page with bookmarks, history and password filling.
  Done when it is your browser for a week, and a look-alike host is
  refused." Open decision: test WebKitGTK with passkeys on important sites
  first.
- Passwords (step 6, the pass kind): passage (Guix: pass-age) in ~/pass,
  one `.age` file per secret with a `.scm` record beside it:
  `((kind . pass) (host . "github.com") (user . "anna") (changed . "2026-11-02") (tags . (work)))`

## Browser

Build page: a small Guile program that puts one WebKitGTK view in one window.
Nothing available fits as it is.

| Option | Guile | One window per page | Problem |
|---|---|---|---|
| page (new) | Yes | Yes | You maintain it |
| Nomad | Yes | No | Removed from Guix in September 2025 |
| surf | No, C | Yes | Controlled through X11 window properties |
| qutebrowser | No, Python | With tabs_are_windows | Keeps its own history and bookmarks |

page uses G-Golf, the Guile bindings for GNOME libraries, with GTK 4 and
WebKitGTK 6.0.

### Behaviour

- No browser chrome. No tab bar, address bar, bookmark menu or history page.
- Opening: one key shows a picker over bookmarks and history. Text that
  matches none is a URL or a web search.
- New windows: Ctrl+click and links that ask for a new tab open a new window,
  which Gliver puts in the same stack.
- Back and forward work within a window, because many sites depend on them.
  The list lives in memory and ends with the window.
- History is one file. Each page you load adds a line with time, title and
  URL to ~/history.scm. You search it and delete from it like any other kind,
  and page has no history view of its own.
- Bookmark: one key writes a file to ~/marks. Its folders are your bookmark
  folders.
- Downloads go to ~/downloads as ordinary files.

```scheme
;; ~/.config/page/init.scm
(bind! page-map "Ctrl+KeyD" 'mark-page)
(bind! page-map "Ctrl+KeyL" 'go-to)
(site "news.example" #:javascript #f)
(site "*.bank.example" #:history #f)     ; never record these
```

### Cookies and cache

Cookies, cache and site storage are databases owned by WebKit, in one folder
per profile. They persist, so you stay logged in to sites. A command clears
them for one site or all.

### When a site does not work

Expect problems with DRM video and some heavy web apps. The open-elsewhere
command opens the current URL in a second browser inside a Guix container.


### Filling a login

1. You press the fill key in page.
2. page looks for records whose host equals the page's real host. It never
   matches on the title, and requires HTTPS.
3. You choose an entry and confirm it. Nothing is filled without a key press.
4. The secret goes from age through a pipe into the page. It never touches a
   file or the clipboard.

For other programs, `sys pass copy` uses the clipboard, clears it after 45
seconds, and marks it as sensitive for clipboard managers.

