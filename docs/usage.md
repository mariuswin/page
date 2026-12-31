# Using page

```sh
page                      # a window with the picker
page gnu.org              # a URL, a bare host, a file or a search
page --profile work URL   # another set of cookies and storage
```

`page URL` while page runs opens a new window in the running process.
There is no browser chrome: Ctrl+L asks for a URL or a web search and
shows no history while you type; the history and bookmarks commands
search those. Ctrl+F finds in the page. Ctrl+Shift+P
lists every command. The default keys are in [DESIGN.md](../DESIGN.md#keys).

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
