# page: install and test. Inside `nix develop` on NixOS; Guix uses guix.scm.

PREFIX ?= /usr/local
GUILE ?= guile
GUILD ?= guild
SITE = $(PREFIX)/share/guile/site/3.0
CCACHE = $(PREFIX)/lib/guile/3.0/site-ccache
MODULES = page/records.scm page/url.scm page/pass.scm page/keys.scm page/match.scm page/config.scm page/style.scm page/repl.scm page/browser.scm

.PHONY: all check check-unit check-window check-desktop install clean

all: $(MODULES:.scm=.go)

%.go: %.scm
	$(GUILD) compile -L . -o $@ $<

check: check-unit check-desktop check-window

check-unit:
	$(GUILE) --no-auto-compile -L . tests/unit.scm

check-desktop:
	desktop-file-validate page.desktop

check-window:
	tests/window.sh

install: all
	install -d $(SITE)/page $(CCACHE)/page $(PREFIX)/bin
	install -m 644 $(MODULES) $(SITE)/page/
	install -m 644 $(MODULES:.scm=.go) $(CCACHE)/page/
	install -m 755 bin/page $(PREFIX)/bin/page
	install -d $(PREFIX)/share/applications
	install -m 644 page.desktop $(PREFIX)/share/applications/page.desktop

clean:
	rm -f page/*.go
