;;; (page repl): a socket for talking to the running page in Scheme, for
;;; Schemium's `schemium repl page` and Hubert's *repl* page.
;;;
;;; A client connects, writes one form and gets what the form prints; then
;;; page closes the connection. GLib wakes page when someone connects, so
;;; nothing is polled, and the form runs in the event loop like a key's
;;; command. The socket is in a folder only you can enter; web pages have
;;; no way to open a Unix socket.

(define-module (page repl)
  #:declarative? #f                    ; a redefinition reaches every caller
  #:use-module (g-golf)
  #:use-module ((system foreign) #:select (pointer->procedure int uint32))
  #:use-module (page config)
  #:duplicates (merge-generics replace warn-override-core warn last)
  #:export (repl-socket-path start-repl-socket!))

(define (repl-socket-path profile)
  "The socket of the page that runs PROFILE, or #f without a folder for it."
  (let ((run (getenv "XDG_RUNTIME_DIR")))
    (and run (not (string-null? run))
         (string-append run "/page/"
                        (if (string-null? profile) "default" profile) ".sock"))))

;; A client that connects and writes nothing must not hold up the browser.
(define patience 1)                     ; seconds

(define (serve client)
  (dynamic-wind
    (const #t)
    (lambda ()
      (set-port-encoding! client "UTF-8")
      (when (pair? (car (select (list client) '() '() patience)))
        (let ((form (read client)))
          (unless (eof-object? form)
            (parameterize ((current-output-port client))
              (eval form (resolve-module '(guile-user))))
            (force-output client)))))
    (lambda () (false-if-exception (close-port client)))))

;; G-Golf's own g-unix-fd-add cannot be used: in 0.8.7 as compiled, the
;; table of conditions it needs was folded to #f. This is the same thing,
;; with the condition as its number.
(define g-unix-fd-source-new
  (pointer->procedure '* (dynamic-func "g_unix_fd_source_new" %libglib)
                      (list int uint32)))
(define G_IO_IN 1)

(define (call-when-readable fd proc)
  "Call PROC in the event loop whenever FD has something to read."
  (let* ((closure (make <closure>
                    #:function (lambda (fd condition) (proc) #t)
                    #:return-type 'boolean
                    #:param-types '(int uint32)))
         (g-closure (!g-closure closure))
         (source (g-unix-fd-source-new fd G_IO_IN)))
    (g-source-set-closure source g-closure)
    (g-source-attach source #f)
    (g-source-unref source)
    (g-closure-unref g-closure)))

(define (start-repl-socket! profile)
  "Listen for `schemium repl page`. Without a socket page runs as usual."
  (catch #t
    (lambda ()
      (let ((path (repl-socket-path profile)))
        (when path
          (let ((dir (dirname path))
                (sock (socket AF_UNIX (logior SOCK_STREAM SOCK_CLOEXEC) 0)))
            (unless (file-exists? dir) (mkdir dir #o700))
            (chmod dir #o700)
            ;; One page runs per profile, so a socket here is a dead one's.
            (when (file-exists? path) (delete-file path))
            (bind sock AF_UNIX path)
            (listen sock 5)
            (call-when-readable
             (fileno sock)
             (lambda ()
               (catch #t
                 (lambda () (serve (car (accept sock SOCK_CLOEXEC))))
                 (lambda (key . args)
                   (format (current-error-port)
                           "page: repl: ~a ~s~%" key args)))))))))
    (lambda (key . args)
      (message "No REPL: ~a ~s" key args))))
