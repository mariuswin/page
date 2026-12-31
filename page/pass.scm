;;; (page pass): which login records may fill the page, and the secret.
;;;
;;; A pass record sits beside its secret in ~/pass:
;;;   ~/pass/work/github.scm   ((kind . pass) (host . "github.com") (user . "anna") ...)
;;;   ~/pass/work/github.age   the secret, encrypted with age (passage)
;;;
;;; A record fills a page only when its host equals the page's real host
;;; and the page came over HTTPS. Titles, look-alike names and user names
;;; in the URL never match.

(define-module (page pass)
  #:declarative? #f                    ; a redefinition reaches every caller
  #:use-module (ice-9 ftw)
  #:use-module (ice-9 format)
  #:use-module (ice-9 rdelim)
  #:use-module (srfi srfi-1)
  #:use-module (page records)
  #:use-module (page url)
  #:export (read-pass-records
            fill-refusal
            fill-candidates
            read-secret
            js-string
            fill-script))

(define* (read-pass-records #:optional (dir (home-file "pass")))
  "Pass records below DIR as (record . name) pairs; NAME is the secret's
name for passage (the path below DIR without .scm)."
  (if (not (file-exists? dir))
      '()
      (let ((prefix (+ 1 (string-length dir))))
        (file-system-fold
         (lambda (path stat result) #t)
         (lambda (path stat result)
           (if (string-suffix? ".scm" path)
               (let ((r (catch #t
                          (lambda () (call-with-input-file path read))
                          (lambda _ #f))))
                 (if (and (list? r) (every pair? r)
                          (eq? (record-ref r 'kind) 'pass)
                          (string? (record-ref r 'host)))
                     (cons (cons r (substring path prefix
                                              (- (string-length path) 4)))
                           result)
                     result))
               result))
         (lambda (path stat result) result)
         (lambda (path stat result) result)
         (lambda (path stat result) result)
         (lambda (path stat errno result) result)
         '()
         dir))))

(define (normal-host h)
  (string-trim-right (string-downcase (string-trim-both h)) #\.))

(define (fill-refusal url)
  "Why nothing may be filled into the page at URL, or #f when filling is
allowed there."
  (cond ((not (equal? (url-scheme url) "https")) "Not filled: the page is not HTTPS")
        ((not (url-host url)) "Not filled: the page has no host")
        (else #f)))

(define (fill-candidates url entries)
  "The entries (pairs from read-pass-records) that may fill the page at
URL: none unless the page is HTTPS, and then those whose host is exactly
the page's host."
  (if (fill-refusal url)
      '()
      (let ((host (url-host url)))
        (filter (lambda (e)
                  (string=? (normal-host (record-ref (car e) 'host)) host))
                entries))))

(define* (read-secret name #:key (dir (home-file "pass"))
                      (command '("passage" "show")))
  "The first line of the secret NAME, read from COMMAND through a pipe
(no shell, no file, no clipboard), or #f if it fails."
  (let* ((p (pipe))
         (in (car p))
         (out (cdr p))
         (env (cons (string-append "PASSAGE_DIR=" dir)
                    (remove (lambda (v) (string-prefix? "PASSAGE_DIR=" v))
                            (environ))))
         (pid (catch #t
                (lambda ()
                  (spawn (car command) (append command (list name))
                         #:output out #:environment env))
                (lambda _ #f))))
    (close-port out)
    (let ((line (and pid (read-line in))))
      ;; The other lines too: a command that is still writing when the pipe
      ;; closes ends with an error.
      (when (and pid (not (eof-object? line)))
        (let loop () (unless (eof-object? (read-line in)) (loop))))
      (close-port in)
      (and pid
           (let ((status (cdr (waitpid pid))))
             (and (eqv? 0 (status:exit-val status))
                  (string? line)
                  (not (string-null? line))
                  line))))))

(define (js-string s)
  "S as a JavaScript string literal in which every character but letters,
digits and spaces is escaped, so no text can end the literal."
  (call-with-output-string
    (lambda (port)
      (define (u n) (format port "\\u~4,'0x" n))
      (display "\"" port)
      (string-for-each
       (lambda (c)
         (let ((n (char->integer c)))
           (cond ((or (char<=? #\a c #\z) (char<=? #\A c #\Z)
                      (char<=? #\0 c #\9) (char=? c #\space))
                  (display c port))
                 ((> n #xffff)
                  (let ((m (- n #x10000)))
                    (u (+ #xd800 (ash m -10)))
                    (u (+ #xdc00 (logand m #x3ff)))))
                 (else (u n)))))
       s)
      (display "\"" port))))

(define (fill-script user secret)
  "JavaScript that puts USER and SECRET into the login form of the page.
It runs in an isolated world, so the page's own scripts cannot replace
the functions it calls. It returns what it filled."
  (string-append
   "(function (user, secret) {
  function shown(e) { return e.getClientRects().length > 0 && !e.disabled; }
  function put(e, v) {
    e.focus();
    e.value = v;
    e.dispatchEvent(new Event('input', {bubbles: true}));
    e.dispatchEvent(new Event('change', {bubbles: true}));
  }
  var pw = Array.prototype.filter.call(
    document.querySelectorAll('input[type=password]'), shown);
  var a = document.activeElement;
  var target = (a && a.tagName === 'INPUT' && a.type === 'password') ? a : pw[0];
  var scope = (target && target.form) || document;
  var names = Array.prototype.filter.call(
    scope.querySelectorAll('input[autocomplete~=username], input[type=email], '
                           + 'input[type=text], input:not([type])'), shown);
  var name = null;
  for (var i = 0; i < names.length; i++) {
    if (!target || (names[i].compareDocumentPosition(target)
                    & Node.DOCUMENT_POSITION_FOLLOWING)) name = names[i];
  }
  var done = [];
  if (name && user) { put(name, user); done.push('user'); }
  if (target) { put(target, secret); done.push('password'); }
  return done.join(' ');
})(" (js-string (or user "")) ", " (js-string secret) ")"))
