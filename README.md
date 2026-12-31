<picture>
  <source media="(prefers-color-scheme: dark)" srcset="logo/page-dark.svg">
  <img src="logo/page-light.svg" alt="page: a P cut out of a square" width="120">
</picture>

# page

**A web browser with nothing around the web page.**

[Use](#use) | [Keys](DESIGN.md#keys) | [Design](DESIGN.md) | [schemium.dev](https://schemium.dev)

page is a small browser in [Guile](https://www.gnu.org/software/guile/), on
WebKitGTK and GTK 4. It is the browser of
[Schemium](https://github.com/mariuswin/schemium), and it leaves a lot out:

- **No tabs, no address bar:** One web page, one window. Arranging windows
  is your window manager's job.
- **Keys instead of buttons:** Ctrl+L asks where to go, Ctrl+F finds in the
  page, Ctrl+Shift+P lists every command.
- **Plain files:** History is `~/history.scm`, a line per visit. A bookmark
  is a small file in `~/marks`, and you sort them into folders yourself.
- **Rules per site:** JavaScript off for one site, no history for your
  bank. A line of Scheme each.
- **Careful with logins:** A password is filled in only over HTTPS, only if
  the host is exactly the one on record, and only after you confirm it.
- **Open while it runs:** Connect a REPL and redefine a function. The
  browser uses it at once.

<p align="center">
  <img src="docs/img/page.png" alt="A page window showing schemium.dev, with the command list open at the top and filtered by the word find" width="860"><br>
  <sub>The whole window is the web page. The command list comes and goes on top of it, the same as in Hubert; here in Schemium's paper colours.</sub>
</p>

## Use

page comes with [Schemium](https://github.com/mariuswin/schemium), where it
is the default browser. To run it from a checkout, with
[Nix](https://nixos.org):

```sh
git clone https://github.com/mariuswin/page && cd page
nix develop -c bin/page gnu.org
```

```sh
page                      # a window with the picker
page gnu.org              # a URL, a bare host, a file or a search
page --profile work URL   # another set of cookies and storage
```

Linux and Wayland only.

```scheme
;; ~/.config/page/init.scm
(site "news.example" #:javascript #f)
(site "*.bank.example" #:history #f)     ; never record these
(set-option! 'search-url "https://duckduckgo.com/?q=%s")
```

## Documentation

| Document | What is in it |
|---|---|
| [Using page](docs/usage.md) | Where it keeps things, configuration, how logins are filled |
| [Keys](DESIGN.md#keys) | The default keys |
| [Development](docs/development.md) | Running from a checkout, the tests |
| [Design](DESIGN.md) | How it works, and what is still open |

## Status

Browsing, history, bookmarks, per-site settings, downloads and filling logins
work and are tested. What is missing is listed [here](DESIGN.md#open).

## License

GPL-3.0-or-later.
