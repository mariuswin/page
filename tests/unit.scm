;;; Unit tests for the parts of page that need no window: records, URLs,
;;; password matching, keys and config. Run: guile tests/unit.scm
;;; (inside `nix develop`, or anywhere with this folder on the load path).

(use-modules (srfi srfi-64)
             (srfi srfi-1)
             (ice-9 rdelim)
             (ice-9 regex)
             (page records)
             (page url)
             (page pass)
             (page keys)
             (page config)
             (page match)
             (page style))

(define tmp
  (let ((d (string-append (or (getenv "TMPDIR") "/tmp")
                          "/page-test-" (number->string (getpid)))))
    (mkdir d)
    d))

(define (read-lines file)
  (call-with-input-file file
    (lambda (p)
      (let loop ((acc '()))
        (let ((l (read-line p)))
          (if (eof-object? l) (reverse acc) (loop (cons l acc))))))))

(test-begin "page")

;;; ----- strangers' text ----------------------------------------------------

(test-group "strip-control"
  (test-equal "plain" "Guile Reference" (strip-control "Guile Reference"))
  (test-equal "escape sequences" "[31mred" (strip-control "\x1b[31mred"))
  (test-equal "line breaks" "a b" (strip-control "a\n\r\tb"))
  (test-equal "C1 and DEL" "ab" (strip-control "a\x85\x7fb"))
  (test-equal "bidi override" "abc" (strip-control "a\u202Eb\u2066c"))
  (test-equal "spaces collapse" "a b" (strip-control "  a    b  ")))

;;; ----- history --------------------------------------------------------------

(test-group "history"
  (define file (string-append tmp "/history.scm"))
  (record-visit! "Guile Reference" "https://www.gnu.org/software/guile/manual/"
                 #:file file #:time "2026-12-27T14:03:12")
  (record-visit! "Evil\n((kind . mark))\x1b]0;x\a" "https://evil.example/"
                 #:file file #:time "2026-12-27T14:04:00")
  (record-visit! "Guile again" "https://www.gnu.org/software/guile/manual/"
                 #:file file #:time "2026-12-27T14:05:00")
  (test-equal "one line per visit" 3 (length (read-lines file)))
  (test-equal "line format"
    "((kind . visit) (title . \"Guile Reference\") (url . \"https://www.gnu.org/software/guile/manual/\") (time . \"2026-12-27T14:03:12\"))"
    (car (read-lines file)))
  (test-equal "a hostile title stays in its line" "Evil ((kind . mark))]0;x"
    (record-ref (second (read-record-lines file)) 'title))
  (let ((h (read-history file)))
    (test-equal "newest first, one per URL" '("Guile again" "Evil ((kind . mark))]0;x")
      (map (lambda (r) (record-ref r 'title)) h)))
  (test-equal "file mode" #o600 (logand #o777 (stat:perms (stat file))))
  (call-with-output-file (string-append tmp "/broken.scm")
    (lambda (p) (display "((kind . visit) (url . \"a\"))\n(unclosed\n#.(evil)\n" p)))
  (test-equal "broken lines are skipped, nothing is evaluated" 1
    (length (read-history (string-append tmp "/broken.scm"))))
  (test-equal "missing file" '() (read-history (string-append tmp "/none.scm")))
  (test-assert "iso-time format"
    (string-match "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}$"
                  (iso-time))))

;;; ----- bookmarks ------------------------------------------------------------

(test-group "marks"
  (define dir (string-append tmp "/marks"))
  (test-equal "file name" "guile-reference-manual.scm"
    (mark-file-name "Guile Reference — Manual!" "https://x/"))
  (test-equal "file name from the URL" "https-gnu-org.scm"
    (mark-file-name "" "https://gnu.org"))
  (test-equal "no path in a name" "etc-passwd.scm"
    (mark-file-name "../../etc/passwd" "u"))
  (test-equal "tags" '(guile docs) (parse-tags " guile  docs "))
  (let ((p1 (write-mark! "Guile Reference" "https://www.gnu.org/software/guile/manual/"
                         '(guile docs) #:dir dir))
        (p2 (write-mark! "Guile Reference" "https://other.example/" '() #:dir dir)))
    (test-equal "written" (string-append dir "/guile-reference.scm") p1)
    (test-equal "never replaced" (string-append dir "/guile-reference-2.scm") p2)
    (test-equal "record"
      '((kind . mark) (title . "Guile Reference")
        (url . "https://www.gnu.org/software/guile/manual/") (tags . (guile docs)))
      (call-with-input-file p1 read)))
  (mkdir (string-append dir "/work"))
  (write-mark! "Wiki" "https://wiki.example/" '() #:dir (string-append dir "/work"))
  (call-with-output-file (string-append dir "/junk.scm")
    (lambda (p) (write '(not a record) p)))
  (let ((marks (read-marks dir)))
    (test-equal "read, junk skipped" 3 (length marks))
    (test-equal "folders" '("" "" "work")
      (sort (map cdr marks) string<?))))

;;; ----- typed text -----------------------------------------------------------

(test-group "input->url"
  (test-equal "URL" "https://gnu.org/x" (input->url "https://gnu.org/x"))
  (test-equal "trimmed" "http://a.example/" (input->url "  http://a.example/ "))
  (test-equal "bare host" "https://gnu.org" (input->url "gnu.org"))
  (test-equal "host and path" "https://gnu.org/software/guile"
    (input->url "gnu.org/software/guile"))
  (test-equal "host and port" "https://example.org:8443/a"
    (input->url "example.org:8443/a"))
  (test-equal "localhost" "http://localhost:8080" (input->url "localhost:8080"))
  (test-equal "IP" "http://127.0.0.1/" (input->url "127.0.0.1/"))
  (test-equal "words" "https://duckduckgo.com/?q=guile%20goops"
    (input->url "guile goops"))
  (test-equal "one word" "https://duckduckgo.com/?q=guile" (input->url "guile"))
  (test-equal "file name is no host" "https://duckduckgo.com/?q=notes.txt1"
    (input->url "notes.txt1"))
  (test-equal "other engine" "https://s.example/search?q=a%26b&x=1"
    (input->url "a&b" #:search-url "https://s.example/search?q=%s&x=1"))
  (test-equal "file URL" "file:///tmp/a.html" (input->url "file:///tmp/a.html"))
  (test-equal "blank" #f (input->url "   ")))

(test-group "hosts"
  (test-equal "host" "github.com" (url-host "https://GitHub.com./login"))
  (test-equal "trailing dot and port" "github.com" (url-host "https://github.com.:443/"))
  (test-equal "trailing dot only" "github.com" (url-host "https://github.com."))
  (test-equal "dot in the path stays" "a.example" (url-host "https://a.example/x./y"))
  (test-equal "user name is not the host" "evil.example"
    (url-host "https://github.com@evil.example/login"))
  (test-equal "scheme" "https" (url-scheme "https://a.example/"))
  (test-assert "exact" (host-matches? "news.example" "news.example"))
  (test-assert "exact only" (not (host-matches? "news.example" "www.news.example")))
  (test-assert "wildcard base" (host-matches? "*.bank.example" "bank.example"))
  (test-assert "wildcard below" (host-matches? "*.bank.example" "www.bank.example"))
  (test-assert "wildcard look-alike" (not (host-matches? "*.bank.example" "evilbank.example"))))

;;; ----- password filling -----------------------------------------------------

(test-group "fill"
  (define dir (string-append tmp "/pass"))
  (mkdir dir)
  (mkdir (string-append dir "/work"))
  (call-with-output-file (string-append dir "/work/github.scm")
    (lambda (p) (write '((kind . pass) (host . "github.com") (user . "anna")
                         (changed . "2026-11-02") (tags . (work))) p)))
  (call-with-output-file (string-append dir "/bank.scm")
    (lambda (p) (write '((kind . pass) (host . "bank.example") (user . "a")) p)))
  (let ((entries (read-pass-records dir)))
    (define (users url)
      (map (lambda (e) (record-ref (car e) 'user)) (fill-candidates url entries)))
    (test-equal "names" '("bank" "work/github") (sort (map cdr entries) string<?))
    (test-equal "real host" '("anna") (users "https://github.com/login"))
    (test-equal "case and trailing dot" '("anna") (users "https://GITHUB.com./login"))
    (test-equal "HTTP is refused" '() (users "http://github.com/login"))
    (test-assert "HTTP refusal says why" (fill-refusal "http://github.com/login"))
    ;; Look-alike hosts are refused.
    (test-equal "suffix look-alike" '() (users "https://github.com.evil.example/"))
    (test-equal "prefix look-alike" '() (users "https://evilgithub.com/"))
    (test-equal "subdomain" '() (users "https://gist.github.com/"))
    (test-equal "user name in the URL" '() (users "https://github.com@evil.example/"))
    (test-equal "punycode homoglyph" '() (users "https://xn--gthub-zsa.com/"))
    (test-equal "digit for letter" '() (users "https://g1thub.com/"))
    (test-equal "title never matters" '() (users "https://evil.example/github.com"))
    (test-equal "other host" '("a") (users "https://bank.example/")))
  (test-equal "js-string" "\"a b\\u0022\\u005c\\u003c\\u000a\\ud83d\\ude00\""
    (js-string "a b\"\\<\n😀"))
  (test-assert "secret only as escaped literal"
    (let ((s (fill-script "anna" "x\"});alert(1);//")))
      (not (string-contains s "alert(1)")))))

(test-group "read-secret"
  ;; A stand-in for passage: prints the secret's name and PASSAGE_DIR.
  (define fake (string-append tmp "/fake-passage"))
  (call-with-output-file fake
    ;; sh from PATH: Guix's build environment has no /bin/sh.
    (lambda (p)
      (format p "#!~a\n" (search-path (parse-path (getenv "PATH")) "sh"))
      (display "echo \"secret-for-$2 in $PASSAGE_DIR\"\necho second line\n" p)))
  (chmod fake #o700)
  (test-equal "first line, through a pipe"
    "secret-for-work/github in /x/pass"
    (read-secret "work/github" #:dir "/x/pass" #:command (list fake "show")))
  (test-equal "failure" #f
    (read-secret "a" #:command '("false"))))

;;; ----- keys and config ------------------------------------------------------

(test-group "keys"
  (test-equal "Ctrl+KeyD" "Ctrl+KeyD" (key-name (+ 8 32) #t #f #f #f))
  (test-equal "order" "Ctrl+Alt+Shift+Super+KeyL" (key-name (+ 8 38) #t #t #t #t))
  (test-equal "arrow" "Alt+ArrowLeft" (key-name (+ 8 105) #f #t #f #f))
  (test-equal "F5" "F5" (key-name (+ 8 63) #f #f #f #f))
  (test-equal "modifier alone" #f (key-name (+ 8 29) #t #f #f #f))
  (test-equal "normalize" "Ctrl+Shift+KeyP" (normalize-keys "Shift+Ctrl+KeyP")))

(test-group "config"
  (define km (make-keymap 'test))
  (bind! km "Ctrl+KeyD" 'mark-page)
  (bind! km "Shift+Ctrl+KeyP" 'fill-login)
  (bind! km "Ctrl+KeyD" 'other)
  (test-equal "rebind" 'other (keymap-lookup km "Ctrl+KeyD"))
  (test-equal "normalized" 'fill-login (keymap-lookup km "Ctrl+Shift+KeyP"))
  (bind! km "Ctrl+KeyD" #f)
  (test-equal "unbind" #f (keymap-lookup km "Ctrl+KeyD"))
  (clear-sites!)
  (site "news.example" #:javascript #f)
  (site "*.bank.example" #:history #f)
  (test-equal "javascript off" #f (site-setting "news.example" 'javascript #t))
  (test-equal "other key default" #t (site-setting "news.example" 'history #t))
  (test-equal "history off below" #f (site-setting "www.bank.example" 'history #t))
  (test-equal "elsewhere default" #t (site-setting "gnu.org" 'javascript #t))
  (site "news.example" #:javascript #t)
  (test-equal "newest rule wins" #t (site-setting "news.example" 'javascript #f))
  (clear-sites!)
  (let ((init (string-append tmp "/init.scm"))
        (messages '()))
    (call-with-output-file init
      (lambda (p)
        (display "(bind! page-map \"Ctrl+KeyD\" 'mark-page)
(site \"*.bank.example\" #:history #f)
(set-option! 'search-url \"https://s.example/?q=%s\")
(define-command (hello) \"Say hello.\" (message \"hello\"))
(car '())
(set-option! 'after-error #t)\n" p)))
    (set-message-handler! (lambda (m) (set! messages (cons m messages))))
    (load-init init)
    (test-equal "init binds" 'mark-page (keymap-lookup page-map "Ctrl+KeyD"))
    (test-equal "init site" #f (site-setting "x.bank.example" 'history #t))
    (test-equal "init option" "https://s.example/?q=%s" (option 'search-url))
    (run-command 'hello)
    (test-equal "init command and the error reported"
      2 (length messages))
    (test-equal "stops at the error" #f (option 'after-error #f))))

(test-group "style"
  (test-assert "hex colours pass" (and (css-colour? "#fffff8") (css-colour? "#151515ff")))
  (test-assert "anything else does not" (not (or (css-colour? "red") (css-colour? "#12; }")
                                                 (css-colour? "#12345") (css-colour? 5))))
  (let ((css (style-css #:font "Iosevka" #:paper "#fffff8" #:ink "#151515"
                        #:picker-font '("NewComputerModern" "Libertinus Serif")
                        #:palette '((bg-alt . "#f6f5ec") (fg . "#151515") (border . "#e3e1d5")
                                    (dim . "#77756c") (accent . "#2b4f7e")))))
    (test-assert "the picker has the palette's panel colours"
      (string-contains css ".page-prompt { background: #f6f5ec; color: #151515; border: 1px solid #e3e1d5"))
    (test-assert "the picker's faces, in order"
      (string-contains css "font-family: \"NewComputerModern\", \"Libertinus Serif\""))
    (test-assert "the selected row is tinted with the accent"
      (string-contains css ".row.selected { background: alpha(#2b4f7e, 0.19)"))
    (test-assert "a message is paper on ink"
      (string-contains css ".page-message { background: #151515; color: #fffff8")))
  (test-assert "paper and ink alone will do"
    (string-contains (style-css #:paper "#fffff8" #:ink "#151515")
                     ".page-prompt { background: #fffff8; color: #151515"))
  (test-assert "no colours: GTK's theme"
    (string-contains (style-css) ".page-prompt { background: @theme_bg_color"))
  (test-assert "a bad colour falls back to GTK's theme"
    (string-contains (style-css #:paper "#fff; } * { color: red" #:ink "#000"
                                #:palette '((bg-alt . "red; }")))
                     ".page-prompt { background: @theme_bg_color"))
  (test-assert "a font name cannot close the rule"
    (string-contains (style-css #:font "x\"; } *{") "font-family: \"sans-serif\"")))

(test-group "match"
  (let* ((items '("back  Go back in this window." "close-window  Close this window."
                  "quit  Close every window." "zoom-in  Larger." "Zebra"))
         (found (lambda (text mode) (query-filter (make-query text mode) items identity)))
         (lit (lambda (text mode in)
                (map (lambda (r) (substring in (car r) (cdr r)))
                     (query-ranges (make-query text mode) in)))))
    (test-equal "nothing typed: everything" items (found "  " 'orderless))
    (test-equal "words in any order, the list's order"
      '("close-window  Close this window." "quit  Close every window.")
      (found "win clo" 'orderless))
    (test-equal "a capital letter counts" '("Zebra") (found "Z" 'orderless))
    (test-equal "a regular expression" '("zoom-in  Larger." "Zebra") (found "^z" 'orderless))
    (test-equal "half a regular expression is text" '() (found "(zo" 'orderless))
    (test-equal "the matched parts" '("Clo" "win") (lit "win clo" 'orderless "Close this window"))
    (test-equal "parts that overlap are one" '("window") (lit "wind indow" 'orderless "window"))
    (test-equal "fuzzy: the start of words first" "close-window  Close this window."
      (car (found "cw" 'fuzzy)))
    (test-equal "fuzzy: letters in a row before letters apart" '("abc" "axbxc")
      (query-filter (make-query "abc" 'fuzzy) '("axbxc" "abc") identity))
    (test-equal "fuzzy: letters out of order do not match" '() (found "kcab" 'fuzzy))
    (test-equal "fuzzy: ^ $ ! ' and |" '(("quit  Close every window.") ("Zebra") ("Zebra") ("zoom-in  Larger."))
      (list (found "^quit" 'fuzzy) (found "bra$" 'fuzzy)
            (found "!^b !window !zoom" 'fuzzy) (found "'larger | 'smaller" 'fuzzy)))
    (test-equal "fuzzy: the matched letters" '("c" "w") (lit "cw" 'fuzzy "close-window"))
    (test-equal "fuzzy: a lone operator matches all" items (found "!" 'fuzzy))))

(test-group "key labels"
  (define-keymap km)
  (bind-all! km "F5" 'reload "Ctrl+KeyR" 'reload "Alt+ArrowLeft" 'back "Ctrl+Digit0" 'zoom-reset)
  (test-equal "keys as people read them" '("F5" "Alt+Left" "Ctrl+0" #f)
    (map (lambda (c) (shortest-key c km)) '(reload back zoom-reset nothing))))

(define failures (test-runner-fail-count (test-runner-current)))
(test-end "page")
(system* "rm" "-rf" tmp)
(exit (if (zero? failures) 0 1))
