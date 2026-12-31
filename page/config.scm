;;; (page config): commands, keymaps, options and site settings, the API
;;; that ~/.config/page/init.scm uses. Modelled on Hubert's:
;;;
;;;   (bind! page-map "Ctrl+KeyD" 'mark-page)
;;;   (set-option! 'search-url "https://duckduckgo.com/?q=%s")
;;;   (site "news.example" #:javascript #f)
;;;   (site "*.bank.example" #:history #f)     ; never record these
;;;   (define-command (hello) "Say hello." (message "hello"))
;;;
;;; Keys are named by their position on the keyboard, as in the W3C
;;; KeyboardEvent.code standard: "Ctrl+KeyZ", "Alt+ArrowLeft", "F5".

(define-module (page config)
  #:declarative? #f                    ; a redefinition reaches every caller
  #:use-module (srfi srfi-1)
  #:use-module (srfi srfi-9)
  #:use-module (page url)
  #:export (define-command
            register-command!
            find-command
            run-command
            all-commands
            command-name
            command-doc
            command-proc

            make-keymap
            keymap-name
            keymap-bindings
            define-keymap
            page-map
            prompt-map
            find-map
            bind!
            bind-all!
            normalize-keys
            keymap-lookup

            set-option!
            option

            keys-for-command
            key-label
            shortest-key

            site
            site-setting
            clear-sites!

            message
            set-message-handler!

            load-init
            init-file))

;;; ----- commands -----------------------------------------------------------

(define-record-type <command>
  (make-command name doc proc)
  command?
  (name command-name)
  (doc command-doc)
  (proc command-proc))

(define *commands* (make-hash-table))

(define (register-command! name doc proc)
  (hashq-set! *commands* name (make-command name doc proc)))

(define (find-command name) (hashq-ref *commands* name #f))

(define (all-commands)
  (sort (hash-map->list (lambda (k v) v) *commands*)
        (lambda (a b) (string<? (symbol->string (command-name a))
                                (symbol->string (command-name b))))))

;; (define-command (name) "Docstring." body ...)
(define-syntax define-command
  (syntax-rules ()
    ((_ (name) doc body ...)
     (begin
       (define (name) body ...)
       (register-command! 'name doc name)))))

(define (run-command name)
  "Run the command called NAME (a symbol)."
  (let ((c (find-command name)))
    (if c
        ((command-proc c))
        (message "No command ~a" name))))

;;; ----- messages -----------------------------------------------------------

(define *message-handler*
  (lambda (text) (display text (current-error-port)) (newline (current-error-port))))

(define (set-message-handler! proc) (set! *message-handler* proc))

(define (message fmt . args)
  "Show a short message to the user."
  (*message-handler* (apply format #f fmt args)))

;;; ----- keymaps ------------------------------------------------------------

(define-record-type <keymap>
  (make-keymap* name bindings)
  keymap?
  (name keymap-name)
  (bindings keymap-bindings set-keymap-bindings!))   ; alist keys -> command

(define (make-keymap name) (make-keymap* name '()))

(define-syntax define-keymap
  (syntax-rules ()
    ((_ name) (define name (make-keymap 'name)))))

;; page-map: keys in a page window. prompt-map: keys while a picker or
;; prompt is open. find-map: keys while a find's matches are lit, before
;; page-map.
(define-keymap page-map)
(define-keymap prompt-map)
(define-keymap find-map)

(define %modifier-order '("Ctrl" "Alt" "Shift" "Super"))

(define (normalize-keys keys)
  "KEYS with its modifiers in one order: \"Shift+Ctrl+KeyP\" gives
\"Ctrl+Shift+KeyP\"."
  (let* ((parts (string-split keys #\+))
         (key (last parts))
         (mods (drop-right parts 1)))
    (for-each (lambda (m)
                (unless (member m %modifier-order)
                  (error "bind!: unknown modifier" m keys)))
              mods)
    (string-join (append (filter (lambda (m) (member m mods)) %modifier-order)
                         (list key))
                 "+")))

(define (bind! km keys command)
  "Bind KEYS (a string) in keymap KM to COMMAND (a symbol); #f unbinds."
  (let* ((k (normalize-keys keys))
         (rest (remove (lambda (b) (string=? (car b) k)) (keymap-bindings km))))
    (set-keymap-bindings! km (if command (cons (cons k command) rest) rest))))

(define (bind-all! km . pairs)
  "(bind-all! km \"Ctrl+KeyL\" 'go-to \"F5\" 'reload ...)"
  (let loop ((p pairs))
    (unless (null? p)
      (bind! km (car p) (cadr p))
      (loop (cddr p)))))

(define (keymap-lookup km keys)
  "The command bound to KEYS (normalized) in KM, or #f."
  (let ((b (assoc keys (keymap-bindings km))))
    (and b (cdr b))))

;; Key names for people, as Hubert writes them: "Ctrl+Shift+KeyO" is
;; "Ctrl+Shift+O", "Alt+ArrowUp" "Alt+Up", "Digit1" "1".
(define (key-label keys)
  (let* ((parts (string-split keys #\+))
         (key (last parts)))
    (string-join
     (append (drop-right parts 1)
             (list (or (any (lambda (prefix)
                              (and (string-prefix? prefix key)
                                   (string-drop key (string-length prefix))))
                            '("Key" "Digit" "Arrow"))
                       key)))
     "+")))

(define (keys-for-command name . keymaps)
  "The keys bound to command NAME in KEYMAPS."
  (append-map (lambda (km)
                (filter-map (lambda (b) (and (eq? (cdr b) name) (car b)))
                            (keymap-bindings km)))
              keymaps))

(define (shortest-key name . keymaps)
  "The shortest key bound to command NAME in KEYMAPS, as a label, or #f."
  (let ((keys (apply keys-for-command name keymaps)))
    (and (pair? keys)
         (key-label (fold (lambda (k best)
                            (if (< (string-length k) (string-length best)) k best))
                          (car keys) (cdr keys))))))

;;; ----- options ------------------------------------------------------------

(define *options* (make-hash-table))

(define (set-option! name value) (hashq-set! *options* name value))

(define* (option name #:optional default)
  (hashq-ref *options* name default))

;;; ----- sites --------------------------------------------------------------

;; Newest first: a later (site ...) in init.scm wins over an earlier one.
(define *sites* '())

(define (clear-sites!) (set! *sites* '()))

(define* (site pattern #:key (javascript 'unset) (history 'unset))
  "Settings for the hosts PATTERN names: an exact host, or \"*.example.org\"
for example.org and every host below it. #:javascript #f turns off
JavaScript there; #:history #f keeps its pages out of ~/history.scm."
  (set! *sites*
        (cons (cons pattern
                    (filter (lambda (p) (not (eq? (cdr p) 'unset)))
                            `((javascript . ,javascript) (history . ,history))))
              *sites*)))

(define (site-setting host key default)
  "KEY's value for HOST from the newest matching site rule, or DEFAULT."
  (let loop ((s *sites*))
    (cond ((null? s) default)
          ((and (host-matches? (caar s) host) (assq key (cdar s))) => cdr)
          (else (loop (cdr s))))))

;;; ----- init file ----------------------------------------------------------

(define (init-file)
  (string-append (or (getenv "XDG_CONFIG_HOME")
                     (string-append (or (getenv "HOME") "") "/.config"))
                 "/page/init.scm"))

(define* (load-init #:optional (file (init-file)) #:key (modules '()))
  "Load the user's init file, a Scheme program, in a fresh module that sees
this module and MODULES. An error in it is reported and the rest of page
starts with its defaults."
  (when (file-exists? file)
    (let ((m (make-fresh-user-module)))
      (for-each (lambda (name) (module-use! m (resolve-interface name)))
                (cons '(page config) modules))
      (catch #t
        (lambda ()
          (save-module-excursion
           (lambda ()
             (set-current-module m)
             (primitive-load file))))
        (lambda (key . args)
          (message "Error in ~a: ~a ~s" file key args))))))
