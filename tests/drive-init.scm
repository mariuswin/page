;;; init.scm for tests/window.sh: drives a running page through its
;;; commands (picker, bookmark, login filling) and writes what happened to
;;; ~/drive-result.scm as ((name . #t-or-detail) ...), then quits.

(use-modules (g-golf) (ice-9 match) ((srfi srfi-1) #:select (find)))

(define home (getenv "HOME"))
(define port (getenv "PAGE_TEST_PORT"))
(define local (string-append "http://127.0.0.1:" (or port "0")))

;; The test server's host: no JavaScript, no history.
(site "127.0.0.1" #:javascript #f #:history #f)
(define results '())
(define (note! name ok) (set! results (cons (cons name ok) results)))

(define (finish!)
  (call-with-output-file (string-append home "/drive-result.scm")
    (lambda (p) (write (reverse results) p)))
  (run-command 'quit))

(define (the-page) (and (pair? (all-pages)) (car (all-pages))))

(define (in-page thunk)
  (parameterize ((current-page (the-page))) (thunk)))

(define (loaded? suffix)
  (let ((p (the-page)))
    (and p (page-uri p) (string-suffix? suffix (page-uri p))
         (not (webkit-web-view-is-loading (page-view p))))))

;; Steps: (description wait-predicate action). An action that takes a
;; continuation calls it when done; the next step starts after that.
(define steps
  (list
   (list "first page loaded" (lambda () (loaded? "/a.html"))
         (lambda (next) (note! "first page loaded" #t) (next)))
   (list "mark-page" (lambda () #t)
         (lambda (next)
           (in-page (lambda ()
                      (run-command 'mark-page)
                      (prompt-set-text! (the-page) "test docs")
                      (run-command 'prompt-accept)))
           (let ((file (string-append home "/marks/smoke-test.scm")))
             (note! "mark-page writes a bookmark file"
                    (or (and (file-exists? file)
                             (equal? (call-with-input-file file read)
                                     `((kind . mark) (title . "Smoke Test")
                                       (url . ,(string-append "file://" home "/a.html"))
                                       (tags . (test docs)))))
                        (if (file-exists? file)
                            (call-with-input-file file read)
                            "no file"))))
           (next)))
   (list "go-to a typed URL" (lambda () #t)
         (lambda (next)
           (in-page (lambda ()
                      (run-command 'go-to)
                      (prompt-set-text! (the-page)
                                        (string-append "file://" home "/login.html"))
                      (run-command 'prompt-accept)))
           (next)))
   (list "fill" (lambda () (loaded? "/login.html"))
         (lambda (next)
           (note! "go-to opens a typed URL" #t)
           (fill-into-page (the-page) "anna" "s3cr\"et</script>"
                           (lambda (what)
                             (note! "fill reports what it filled"
                                    (or (equal? what "user password") what))
                             (page-eval (the-page)
                                        "document.getElementById('u').value + '|' + document.getElementById('p').value"
                                        (lambda (v)
                                          (note! "fill puts user and secret into the form"
                                                 (or (equal? v "anna|s3cr\"et</script>") v))
                                          (next)))))))
   (list "fill-login refuses a page that is not HTTPS" (lambda () #t)
         (lambda (next)
           (page-eval (the-page) "document.getElementById('u').value = ''; document.getElementById('p').value = ''; 'ok'"
                      (lambda (v)
                        (in-page (lambda () (run-command 'fill-login)))
                        (page-eval (the-page)
                                   "document.getElementById('p').value"
                                   (lambda (v)
                                     (note! "fill-login refuses a page that is not HTTPS"
                                            (or (equal? v "") v))
                                     (next)))))))
   (list "the address field lists nothing" (lambda () #t)
         (lambda (next)
           (in-page (lambda ()
                      (run-command 'go-to)
                      (prompt-set-text! (the-page) "smoke")
                      (note! "go-to shows no history or bookmarks as you type"
                             (or (null? ((@@ (page browser) prompt-shown) (the-page)))
                                 ((@@ (page browser) prompt-shown) (the-page))))
                      (run-command 'prompt-cancel)))
           (next)))
   (list "bookmarks" (lambda () #t)
         (lambda (next)
           (in-page (lambda ()
                      (run-command 'bookmarks)
                      (prompt-set-text! (the-page) "smoke docs")
                      (run-command 'prompt-accept)))
           (next)))
   (list "bookmark opened" (lambda () (loaded? "/a.html"))
         (lambda (next) (note! "bookmarks opens a matching bookmark" #t) (next)))
   (list "history" (lambda () #t)
         (lambda (next)
           (in-page (lambda ()
                      (run-command 'history)
                      (prompt-set-text! (the-page) "login")
                      (note! "history lists the visits you ask for"
                             (or (pair? ((@@ (page browser) prompt-shown) (the-page))) "empty"))
                      (run-command 'prompt-cancel)))
           (next)))
   (list "find" (lambda () #t)
         (lambda (next)
           (in-page (lambda ()
                      (run-command 'find)
                      (prompt-set-text! (the-page) "hello")))
           ;; The search runs after a pause in typing.
           (g-timeout-add 500
             (lambda ()
               (in-page (lambda ()
                          (run-command 'prompt-accept)
                          (note! "find keeps its text while the matches are lit"
                                 (or (equal? ((@@ (page browser) page-finding) (the-page)) "hello")
                                     ((@@ (page browser) page-finding) (the-page))))
                          (run-command 'find-next)
                          (run-command 'find-end)
                          (note! "find-end ends the find"
                                 (not ((@@ (page browser) page-finding) (the-page))))))
               (next)
               #f))))
   (list "command palette" (lambda () #t)
         (lambda (next)
           (in-page (lambda ()
                      (run-command 'command-palette)
                      (note! "the palette lists page's commands with their keys"
                             (and (find (lambda (c) (equal? (vector-ref c 2) "Ctrl+L"))
                                        ((@@ (page browser) prompt-shown) (the-page)))
                                  #t))
                      (prompt-set-text! (the-page) "no such command")
                      (run-command 'prompt-accept)
                      (note! "Enter with no match keeps the palette open"
                             ((@@ (page browser) prompt-open?) (the-page)))
                      (run-command 'prompt-toggle-fuzzy)
                      (prompt-set-text! (the-page) "^back")
                      (run-command 'prompt-accept)))
           (next)))
   (list "back went back" (lambda () (loaded? "/login.html"))
         (lambda (next)
           (note! "command palette runs back" #t)
           (open-page (the-page) (string-append local "/js.html"))
           (next)))
   (list "site rules" (lambda () (loaded? "/js.html"))
         (lambda (next)
           (g-timeout-add 2000      ; longer than the wait for a late title
             (lambda ()
               (note! "site rule: no JavaScript"
                      (or (equal? (get-title (page-view (the-page))) "No JS")
                          (get-title (page-view (the-page)))))
               (note! "site rule: no history"
                      (not (string-contains
                            (call-with-input-file (string-append home "/history.scm")
                              (lambda (p) ((@ (ice-9 rdelim) read-delimited) "" p)))
                            "127.0.0.1")))
               (next)
               #f))))))

(define deadline (+ (current-time) 90))

(g-timeout-add 250
  (let ((busy #f))
    (lambda ()
      (cond
       (busy #t)
       ((null? steps) (finish!) #f)
       ((> (current-time) deadline)
        (note! (string-append "timed out at: " (car (car steps))) #f)
        (finish!)
        #f)
       (else
        (match (car steps)
          ((name ready? action)
           (when (ready?)
             (set! busy #t)
             (catch #t
               (lambda ()
                 (action (lambda () (set! steps (cdr steps)) (set! busy #f))))
               (lambda (key . args)
                 (note! name (format #f "~a ~s" key args))
                 (set! steps (cdr steps))
                 (set! busy #f))))))
        #t)))))
