;;; (page browser): the window. One WebKit view per window, no chrome;
;;; a picker and short messages float over the page when needed.

(define-module (page browser)
  #:declarative? #f                    ; a redefinition reaches every caller
  #:use-module (oop goops)
  #:use-module (ice-9 match)
  #:use-module ((srfi srfi-1) #:select (filter-map take every any last))
  #:use-module (g-golf)
  #:use-module (page records)
  #:use-module (page url)
  #:use-module (page pass)
  #:use-module (page keys)
  #:use-module (page match)
  #:use-module (page config)
  #:use-module (page style)
  #:use-module (page repl)
  #:duplicates (merge-generics replace warn-override-core warn last)
  #:export (main
            current-page
            page-view
            page-window
            page-uri
            open-page
            open-window
            show-message
            pick
            candidate
            prompt
            fill-into-page
            all-pages
            prompt-set-text!
            page-eval))

(eval-when (expand load eval)
  (g-irepository-require "Gtk" #:version "4.0")
  (for-each (lambda (name) (gi-import-by-name "Gtk" name))
            '("Application" "ApplicationWindow" "Window" "Overlay" "Box" "Entry"
              "Label" "EventControllerKey" "GestureClick" "CssProvider" "StyleContext"))
  (g-irepository-require "Gdk" #:version "4.0")
  (gi-import-by-name "Gdk" "Display")
  (g-irepository-require "Gio" #:version "2.0")
  (for-each (lambda (name) (gi-import-by-name "Gio" name))
            (quote ("File" "ApplicationCommandLine")))
  (g-irepository-require "JavaScriptCore" #:version "6.0")
  (gi-import-by-name "JavaScriptCore" "Value")
  (g-irepository-require "WebKit" #:version "6.0")
  (for-each (lambda (name) (gi-import-by-name "WebKit" name))
            '("WebView" "Settings" "NetworkSession" "WebsiteDataManager"
              "CookieManager" "PolicyDecision" "NavigationPolicyDecision"
              "ResponsePolicyDecision"
              "NavigationAction" "URIRequest" "Download" "WebsiteData"
              "FindController")))

;;; ----- state --------------------------------------------------------------

(define-class <page> ()
  (window #:init-keyword #:window #:getter page-window)
  (view #:init-keyword #:view #:getter page-view)
  (overlay #:init-keyword #:overlay #:getter page-overlay)
  (prompt-box #:init-keyword #:prompt-box #:getter page-prompt-box)
  (entry #:init-keyword #:entry #:getter page-entry)
  (dim #:init-keyword #:dim #:getter page-dim)
  (title #:init-keyword #:title #:getter page-prompt-title)
  (hint #:init-keyword #:hint #:getter page-prompt-hint)
  (list #:init-keyword #:list #:getter page-prompt-list)
  (rows #:init-keyword #:rows #:getter page-prompt-rows)
  (none #:init-keyword #:none #:getter page-prompt-none)
  (label #:init-keyword #:label #:getter page-label)
  ;; The open prompt: its title, its items (#f: a prompt for text alone),
  ;; those that match, the selected one, the first one on screen, and what
  ;; Enter does.
  (prompt-open? #:init-value #f #:accessor prompt-open?)
  (prompt-text #:init-value "" #:accessor prompt-text)
  (items #:init-value #f #:accessor prompt-items)
  (shown #:init-value '() #:accessor prompt-shown)
  (selected #:init-value 0 #:accessor prompt-selected)
  (top #:init-value 0 #:accessor prompt-top)
  (mode #:init-value 'orderless #:accessor prompt-mode)
  (free? #:init-value #f #:accessor prompt-free?)
  (prompt-timer #:init-value #f #:accessor prompt-timer)
  (on-accept #:init-value #f #:accessor prompt-on-accept)
  ;; Called with the text as it is typed, and when the prompt is cancelled
  ;; (the find prompt searches as you type and ends on Escape).
  (on-change #:init-value #f #:accessor prompt-on-change)
  (on-cancel #:init-value #f #:accessor prompt-on-cancel)
  ;; What Ctrl+F found, while its matches are highlighted: Enter and
  ;; Shift+Enter walk them, Escape ends.
  (finding #:init-value #f #:accessor page-finding)
  (find-timer #:init-value #f #:accessor find-timer)
  (message-timer #:init-value #f #:accessor message-timer)
  ;; A loaded URI whose history line waits for the page's title.
  (pending-visit #:init-value #f #:accessor pending-visit))

(define *app* #f)
(define *session* #f)
(define *pages* '())
(define current-page (make-parameter #f))

(define (page-uri page) (get-uri (page-view page)))

(define (all-pages) "Open windows, newest first." *pages*)

;;; ----- messages -----------------------------------------------------------

(define (show-message page text)
  "Show TEXT at the bottom of PAGE's window for a few seconds."
  (let ((label (page-label page)))
    (set-text label (strip-control text))
    (set-visible label #t)
    (when (message-timer page) (g-source-remove (message-timer page)))
    (set! (message-timer page)
          (g-timeout-add 4000 (lambda ()
                                (set-visible label #f)
                                (set! (message-timer page) #f)
                                #f)))))

(define (message-to-current text)
  (let ((p (or (current-page) (and (pair? *pages*) (car *pages*)))))
    (if p
        (show-message p text)
        (begin (display text (current-error-port))
               (newline (current-error-port))))))

;;; ----- the prompt (picker) -------------------------------------------------

;; The picker is Hubert's, drawn with GTK: the same box in the same place,
;; the same matching, keys and rows. A change to one belongs in both.

(define %rows 15)

(define* (candidate text value #:optional (detail ""))
  "A picker entry showing TEXT; picking it gives VALUE. DETAIL is shown
dimmed at the right."
  (vector (one-line text) value (one-line detail)))

(define (one-line s)
  ;; Titles come from strangers: no control characters. Spaces stay.
  (string-join (map strip-control (string-split s #\space)) " "))

(define (item->candidate item)
  (match item
    ((? vector? c) c)
    ((label . value) (candidate label value))))

(define (candidate-text c) (vector-ref c 0))

(define (page-query page)
  (make-query (get-text (page-entry page)) (prompt-mode page)))

(define (escape-markup s)
  (string-concatenate
   (map (lambda (c)
          (case c ((#\&) "&amp;") ((#\<) "&lt;") ((#\>) "&gt;") (else (string c))))
        (string->list s))))

(define (lit-markup text ranges)
  ;; TEXT with RANGES bold and in the accent colour.
  (let* ((palette (shared-setting 'palette '()))
         (accent (and (list? palette) (assq-ref palette 'accent)))
         (open (if (css-colour? accent)
                   (format #f "<span weight=\"bold\" foreground=\"~a\">" accent)
                   "<span weight=\"bold\">")))
    (let loop ((ranges ranges) (at 0) (acc '()))
      (match ranges
        (() (string-concatenate
             (reverse (cons (escape-markup (substring text at)) acc))))
        (((a . b) . more)
         (loop more b
               (cons* "</span>" (escape-markup (substring text a b)) open
                      (escape-markup (substring text at a)) acc)))))))

(define (refill-list! page)
  "The typed text changed: what matches it now, the first one selected."
  (when (prompt-items page)
    (set! (prompt-shown page)
          (query-filter (page-query page) (prompt-items page) candidate-text)))
  (set! (prompt-selected page) 0)
  (set! (prompt-top page) 0)
  (draw-prompt! page))

(define (draw-prompt! page)
  (let* ((list? (and (prompt-items page) #t))
         (shown (prompt-shown page))
         (n (length shown))
         (selected (prompt-selected page))
         ;; The selected row stays on screen.
         (top (max (min (prompt-top page) selected) (- selected (- %rows 1))))
         (query (page-query page)))
    (set! (prompt-top page) top)
    (set-text (page-prompt-title page)
              (if list? (format #f "~a (~a)" (prompt-text page) n) (prompt-text page)))
    (set-text (page-prompt-hint page)
              (if (eq? (prompt-mode page) 'fuzzy) "[fzf]" "[Alt+Z: fzf]"))
    (set-visible (page-prompt-hint page) list?)
    (set-visible (page-prompt-list page) list?)
    (set-visible (page-prompt-none page) (= n 0))
    (let loop ((rows (page-prompt-rows page)) (i top)
               (left (if (< top n) (list-tail shown top) '())))
      (match rows
        (() #t)
        (((row label detail) . more)
         (set-visible row (pair? left))
         (when (pair? left)
           (match (car left)
             (#(text value extra)
              (set-markup label (lit-markup text (query-ranges query text)))
              (set-text detail extra)
              (set-visible detail (not (string-null? extra)))))
           (if (= i selected)
               (add-css-class row "selected")
               (remove-css-class row "selected")))
         (loop more (+ i 1) (if (pair? left) (cdr left) '())))))))

(define (fit-prompt! page)
  "Make the prompt 760 pixels wide, or nine tenths of a narrower window, now
and whenever the window's width changes while it is open. (A new window has
no width yet, and GTK has no signal for a tiled one.)"
  (define fitted #f)
  (define (fit)
    (let ((width (get-width (page-window page))))
      (unless (eqv? width fitted)
        (set! fitted width)
        (set-size-request (page-prompt-box page)
                          (if (> width 0) (min 760 (quotient (* 9 width) 10)) 760)
                          -1))))
  (fit)
  (when (prompt-timer page) (g-source-remove (prompt-timer page)))
  (set! (prompt-timer page)
        (g-timeout-add 50 (lambda ()
                            (cond ((prompt-open? page) (fit) #t)
                                  (else (set! (prompt-timer page) #f) #f))))))

(define (move-selection! page delta)
  ;; One step goes round at the ends, a page stops there.
  (let ((n (length (prompt-shown page)))
        (next (+ (prompt-selected page) delta)))
    (when (> n 0)
      (set! (prompt-selected page)
            (if (= (abs delta) 1) (modulo next n) (max 0 (min next (- n 1)))))
      (draw-prompt! page))))

(define* (open-prompt! page text items on-accept
                       #:key (initial "") on-change on-cancel free? (dim? #t))
  (set! (prompt-open? page) #f)         ; set-text below is not typing
  (set! (prompt-on-change page) on-change)
  (set! (prompt-on-cancel page) on-cancel)
  (set! (prompt-text page) (strip-control text))
  (set! (prompt-items page) (and items (map item->candidate items)))
  (set! (prompt-shown page) '())
  (set! (prompt-mode page) 'orderless)
  (set! (prompt-free? page) free?)
  (set! (prompt-on-accept page) on-accept)
  (set-text (page-entry page) initial)
  (set! (prompt-open? page) #t)
  (refill-list! page)
  (fit-prompt! page)
  (set-visible (page-dim page) dim?)
  (set-visible (page-prompt-box page) #t)
  (grab-focus (page-entry page)))

(define (close-prompt! page)
  (set! (prompt-open? page) #f)
  (set! (prompt-on-change page) #f)
  (set! (prompt-on-cancel page) #f)
  (set! (prompt-items page) #f)
  (set! (prompt-shown page) '())
  (set-visible (page-dim page) #f)
  (set-visible (page-prompt-box page) #f)
  (grab-focus (page-view page)))

(define (accept! page use-text?)
  ;; Enter: the selected item's value and the text; or #f and the text, in a
  ;; prompt for text and where the text may be the answer. A list where
  ;; nothing matches stays open.
  (let* ((text (get-text (page-entry page)))
         (shown (prompt-shown page))
         (text-answers? (or (not (prompt-items page)) (prompt-free? page)))
         (k (prompt-on-accept page))
         (done (lambda (value)
                 (close-prompt! page)
                 (when k (k value text)))))
    (cond ((and (pair? shown) (not use-text?))
           (done (vector-ref (list-ref shown (prompt-selected page)) 1)))
          (text-answers? (done #f)))))

(define (prompt-set-text! page text)
  "Type TEXT into PAGE's open prompt (for init.scm scripts and tests)."
  (set-text (page-entry page) text))

(define* (pick page text items k #:key free?)
  "Show a picker over ITEMS, a list of (label . value) or (candidate label
value detail), and call K with the chosen value and the typed text. With
#:free? #t the text may be the answer: Enter with nothing matching, or
Alt+Enter, calls K with #f and the text. Escape cancels without calling K."
  (open-prompt! page text items k #:free? free?))

(define* (prompt page text k #:key (initial "") on-change on-cancel (dim? #t))
  "Ask for one line of text and call K with it. Escape cancels. ON-CHANGE,
if given, is called with the text as it is typed, ON-CANCEL on Escape.
#:dim? #f leaves the page behind it as it is."
  (open-prompt! page text #f (lambda (value typed) (k typed))
                #:initial initial #:on-change on-change #:on-cancel on-cancel
                #:dim? dim?))

;;; ----- keys ---------------------------------------------------------------

(define (on-key page keycode state)
  ;; G-Golf gives GdkModifierType as a list of flags; take bits too.
  (define (held? flag bit)
    (if (integer? state) (logtest state bit) (and (list? state) (memq flag state) #t)))
  (let* ((name (key-name keycode
                         (held? 'control-mask 4) (held? 'alt-mask 8)
                         (held? 'shift-mask 1) (held? 'super-mask #x4000000)))
         (cmd (and name
                   (if (prompt-open? page)
                       (keymap-lookup prompt-map name)
                       (or (and (page-finding page) (keymap-lookup find-map name))
                           (keymap-lookup page-map name))))))
    (and cmd
         (begin
           (parameterize ((current-page page))
             (catch #t
               (lambda () (run-command cmd))
               (lambda (key . args)
                 (show-message page (format #f "~a: ~a ~s" cmd key args)))))
           #t))))

;;; ----- windows and views ----------------------------------------------------

(define (settings-for-view)
  (make <webkit-settings>
    #:enable-developer-extras #f
    #:allow-file-access-from-file-urls #f
    #:allow-universal-access-from-file-urls #f
    #:enable-javascript #t))

(define (recordable? uri)
  (and (string? uri)
       (member (url-scheme uri) '("http" "https" "file"))
       (let ((host (url-host uri)))
         (or (not host) (site-setting host 'history #t)))))

(define (flush-visit! page)
  ;; Write the line for the loaded page, with the title it has now.
  (let ((uri (pending-visit page)))
    (when uri
      (set! (pending-visit page) #f)
      (catch #t
        (lambda () (record-visit! (or (get-title (page-view page)) "") uri))
        (lambda (key . args)
          (show-message page (format #f "History not written: ~a ~s" key args)))))))

(define (note-visit! page uri)
  ;; WebKit may report the title after the load has finished: wait for it
  ;; a moment, then write the line with or without one.
  (flush-visit! page)
  (set! (pending-visit page) uri)
  (if (let ((t (get-title (page-view page)))) (and t (not (string-null? t))))
      (flush-visit! page)
      (g-timeout-add 1500 (lambda ()
                            (when (equal? (pending-visit page) uri)
                              (flush-visit! page))
                            #f))))

(define (wire-view! page)
  (let ((view (page-view page))
        (window (page-window page)))
    (connect view 'notify::title
             (lambda (v pspec)
               (let ((t (get-title v)))
                 (when (and t (not (string-null? t))) (flush-visit! page))
                 (set-title window (if (and t (not (string-null? t)))
                                       (strip-control t)
                                       "page")))))
    (connect view 'load-changed
             (lambda (v event)
               (case event
                 ((started redirected)
                  (flush-visit! page))
                 ((finished)
                  (when (recordable? (get-uri v))
                    (note-visit! page (get-uri v)))))))
    (connect view 'load-failed
             (lambda (v event uri err)
               (show-message page (format #f "Could not load ~a" uri))
               #f))
    (connect view 'decide-policy
             (lambda (v decision type)
               (cond
                ((eq? type 'response)
                 ;; Per-site JavaScript. The setting must be right before the
                 ;; navigation starts (WebKit may already have made a new web
                 ;; process for it), so when it has to change, stop this load,
                 ;; change it and load the same request again.
                 (and (webkit-response-policy-decision-is-main-frame-main-resource
                       decision)
                      (let* ((request (webkit-response-policy-decision-get-request
                                       decision))
                             (host (url-host (or (get-uri request) "")))
                             (want (if host (site-setting host 'javascript #t) #t))
                             (settings (get-settings v)))
                        (and (not (eq? want (get-enable-javascript settings)))
                             (begin
                               (set-enable-javascript settings want)
                               (webkit-policy-decision-ignore decision)
                               (load-request v request)
                               #t)))))
                ((eq? type 'navigation-action)
                   (let* ((action (get-navigation-action decision))
                          (mods (webkit-navigation-action-get-modifiers action))
                          (button (webkit-navigation-action-get-mouse-button action))
                          (uri (get-uri (webkit-navigation-action-get-request action))))
                     ;; Ctrl+click and middle click open a new window.
                     (if (and (or (logtest mods 4) (= button 2))
                              (eq? (webkit-navigation-action-get-navigation-type action)
                                   'link-clicked))
                         (begin
                           (open-window uri)
                           (webkit-policy-decision-ignore decision)
                           #t)
                         #f)))
                (else #f))))
    ;; Links that ask for a new tab, and window.open: a new window.
    (connect view 'create
             (lambda (v action)
               (let ((new (new-page #:related v)))
                 (connect (page-view new) 'ready-to-show
                          (lambda (nv) (present (page-window new))))
                 (page-view new))))
    (connect view 'close
             (lambda (v) (destroy (page-window page))))))

(define* (new-page #:key related)
  "A new window with its view, not yet shown when RELATED (a view that
asked for it with window.open) is given."
  ;; Undecorated: no GTK title bar either (the window manager shows the
  ;; title in its tabs).
  (let* ((window (make <gtk-application-window> #:application *app*
                       #:title "page" #:decorated #f
                       #:default-width 1100 #:default-height 800))
         (view (if related
                   (make <webkit-web-view> #:related-view related
                         #:settings (settings-for-view)
                         #:hexpand #t #:vexpand #t)
                   (make <webkit-web-view> #:network-session *session*
                         #:settings (settings-for-view)
                         #:hexpand #t #:vexpand #t)))
         (overlay (make <gtk-overlay>))
         (dim (make <gtk-box> #:visible #f #:hexpand #t #:vexpand #t))
         (prompt-box (make <gtk-box> #:orientation 'vertical #:visible #f
                           #:valign 'start #:halign 'center #:overflow 'hidden))
         (head (make <gtk-box> #:orientation 'horizontal))
         (title (make <gtk-label> #:ellipsize 'end #:max-width-chars 60))
         (entry (make <gtk-entry> #:hexpand #t #:width-chars 8))
         (hint (make <gtk-label>))
         (rows-box (make <gtk-box> #:orientation 'vertical))
         (none (make <gtk-label> #:label "no matches" #:xalign 0.0))
         (rows (map (lambda (i)
                      (list (make <gtk-box> #:orientation 'horizontal)
                            (make <gtk-label> #:xalign 0.0 #:hexpand #t #:ellipsize 'end
                                  #:max-width-chars 1) ; the box sets the width
                            (make <gtk-label> #:xalign 1.0)))
                    (iota %rows)))
         (label (make <gtk-label> #:visible #f #:valign 'end #:halign 'start
                      #:xalign 0.0 #:ellipsize 'end))
         (page (make <page> #:window window #:view view #:overlay overlay
                     #:prompt-box prompt-box #:entry entry #:dim dim
                     #:title title #:hint hint #:list rows-box #:rows rows
                     #:none none #:label label))
         (keys (make <gtk-event-controller-key> #:propagation-phase 'capture)))
    (add-css-class prompt-box "page-prompt")
    (add-css-class label "page-message")
    (add-css-class dim "page-dim")
    (add-css-class title "title")
    (add-css-class hint "hint")
    (add-css-class rows-box "list")
    (add-css-class none "none")
    (append head title)
    (append head entry)
    (append head hint)
    (append prompt-box head)
    (append prompt-box rows-box)
    (for-each
     (lambda (r i)
       (match r
         ((row text detail)
          (let ((click (make <gtk-gesture-click>)))
            (add-css-class row "row")
            (add-css-class detail "detail")
            (append row text)
            (append row detail)
            (append rows-box row)
            (connect click 'released
                     (lambda (g presses x y)
                       (set! (prompt-selected page) (+ (prompt-top page) i))
                       (accept! page #f)))
            (add-controller row click)))))
     rows (iota %rows))
    (append rows-box none)
    (set-child overlay view)
    (add-overlay overlay dim)
    (add-overlay overlay prompt-box)
    (add-overlay overlay label)
    (set-child window overlay)
    (connect keys 'key-pressed
             (lambda (ctl keyval keycode state)
               (on-key page keycode state)))
    (add-controller window keys)
    (connect entry 'activate (lambda (e) (accept! page #f)))
    (connect entry 'changed
             (lambda (e)
               (when (prompt-open? page)
                 (refill-list! page)
                 (let ((k (prompt-on-change page))) (when k (k (get-text e)))))))
    (connect window 'destroy
             (lambda (w)
               (set! (prompt-open? page) #f)
               (set! *pages* (delete page *pages*))))
    (wire-view! page)
    (set! *pages* (cons page *pages*))
    page))

(define (open-page page uri)
  "Load URI in PAGE's window."
  (let ((host (url-host uri)))
    ;; Set per-site JavaScript now, so the load need not start twice.
    (set-enable-javascript (get-settings (page-view page))
                           (if host (site-setting host 'javascript #t) #t)))
  (load-uri (page-view page) uri))

(define* (open-window #:optional uri)
  "A new window showing URI, or the picker when URI is #f."
  (let ((page (new-page)))
    (present (page-window page))
    (if uri
        (open-page page uri)
        (parameterize ((current-page page)) (run-command 'go-to)))
    page))

;;; ----- downloads ------------------------------------------------------------

(define (safe-file-name name)
  (let* ((base (basename (if (string-null? name) "download" name)))
         (clean (strip-control (string-map (lambda (c) (if (char=? c #\/) #\_ c))
                                            base))))
    (if (or (string-null? clean) (member clean '("." ".."))) "download" clean)))

(define (unique-path dir name)
  (let* ((dot (string-rindex name #\.))
         (stem (if (and dot (> dot 0)) (substring name 0 dot) name))
         (ext (if (and dot (> dot 0)) (substring name dot) "")))
    (let loop ((n 1))
      (let ((p (string-append dir "/" (if (= n 1) name
                                         (format #f "~a-~a~a" stem n ext)))))
        (if (file-exists? p) (loop (+ n 1)) p)))))

(define (wire-downloads! session)
  (connect session 'download-started
           (lambda (s download)
             (connect download 'decide-destination
                      (lambda (d suggested)
                        (let ((dir (home-file "downloads")))
                          (unless (file-exists? dir) (mkdir dir))
                          (set-allow-overwrite d #f)
                          (set-destination d (unique-path dir (safe-file-name
                                                               (or suggested "")))))
                        #t))
             (connect download 'finished
                      (lambda (d)
                        (let ((dest (get-destination d)))
                          (when dest (message-to-current
                                      (string-append "Saved " dest))))))
             (connect download 'failed
                      (lambda (d err) (message-to-current "Download failed"))))))

;;; ----- scripts --------------------------------------------------------------

(define (page-eval page script k)
  "Run SCRIPT in PAGE's main world (the page's own) and call K with the
result as a string, or #f. For init.scm scripts and tests."
  (webkit-web-view-evaluate-javascript
   (page-view page) script -1 #f #f #f
   (lambda (view result data)
     (k (catch #t
          (lambda ()
            (let ((v (webkit-web-view-evaluate-javascript-finish view result)))
              (and v (jsc-value-to-string v))))
          (lambda _ #f))))
   #f))

;;; ----- password filling ------------------------------------------------------

(define (fill-into-page page user secret k)
  "Put USER and SECRET into the login form of PAGE, in an isolated script
world; call K with what was filled (a string) or #f."
  (webkit-web-view-evaluate-javascript
   (page-view page) (fill-script user secret) -1 "page-fill" #f #f
   (lambda (view result data)
     (k (catch #t
          (lambda ()
            (let ((v (webkit-web-view-evaluate-javascript-finish view result)))
              (and v (jsc-value-to-string v))))
          (lambda _ #f))))
   #f))

(define (fill-login page)
  (let ((url (page-uri page)))
    (cond
     ((fill-refusal url) => (lambda (why) (show-message page why)))
     (else
      (let ((entries (fill-candidates url (read-pass-records))))
        (if (null? entries)
            (show-message page (format #f "No login for ~a" (url-host url)))
            (pick page "Login to fill"
                  (map (lambda (e)
                         (cons (format #f "~a  ~a"
                                       (or (record-ref (car e) 'user) "")
                                       (record-ref (car e) 'host))
                               e))
                       entries)
                  (lambda (e text)
                    (when e (confirm-fill page url e))))))))))

(define (confirm-fill page url entry)
  (let ((user (or (record-ref (car entry) 'user) ""))
        (host (url-host url)))
    (prompt page (format #f "Fill ~a on ~a? Enter fills, Escape cancels" user host)
            (lambda (text)
              ;; The page may have moved on while the prompt was open.
              (let ((now (page-uri page)))
                (if (not (and (not (fill-refusal now))
                              (equal? (url-host now) host)))
                    (show-message page "Not filled: the page changed")
                    (let ((secret (read-secret (cdr entry))))
                      (if (not secret)
                          (show-message page "Not filled: the secret could not be read")
                          (fill-into-page page user secret
                                          (lambda (what)
                                            (show-message
                                             page
                                             (if (and what (not (string-null? what)))
                                                 (string-append "Filled " what)
                                                 "No login form found"))))))))))))

;;; ----- site data --------------------------------------------------------------

(define (data-manager) (get-website-data-manager *session*))

(define (clear-all-site-data page)
  (webkit-website-data-manager-clear
   (data-manager) '(all) 0 #f
   (lambda (m result data)
     (show-message page
                   (if (catch #t (lambda () (webkit-website-data-manager-clear-finish m result))
                         (lambda _ #f))
                       "Cleared cookies, cache and storage of all sites"
                       "Clearing failed")))
   #f))

(define (clear-site-data page)
  (let ((host (url-host (or (page-uri page) ""))))
    (if (not host)
        (show-message page "This page has no site")
        (let ((m (data-manager)))
          (webkit-website-data-manager-fetch
           m '(all) #f
           (lambda (m result data)
             (let* ((all (catch #t
                           (lambda () (webkit-website-data-manager-fetch-finish m result))
                           (lambda _ '())))
                    (mine (filter-map
                           (lambda (d)
                             (let ((name (webkit-website-data-get-name d)))
                               (and name
                                    (or (host-matches? (string-append "*." name) host)
                                        (host-matches? (string-append "*." host) name))
                                    d)))
                           (or all '()))))
               (if (null? mine)
                   (show-message page (format #f "No data stored for ~a" host))
                   (webkit-website-data-manager-remove
                    m '(all) mine #f
                    (lambda (m result data)
                      (show-message page (format #f "Cleared data of ~a" host)))
                    #f))))
           #f)))))

;;; ----- open elsewhere -----------------------------------------------------------

(define (default-elsewhere-command url)
  ;; The fallback browser: ungoogled-chromium in a Guix container that sees
  ;; only the network and the Wayland socket, with a fresh profile each
  ;; time (nothing it stores outlives the container).
  (let ((runtime (or (getenv "XDG_RUNTIME_DIR") ""))
        (display (or (getenv "WAYLAND_DISPLAY") "wayland-0")))
    (list "guix" "shell" "--container" "--network" "--no-cwd"
          (string-append "--expose=" runtime "/" display)
          "--preserve=^WAYLAND_DISPLAY$" "--preserve=^XDG_RUNTIME_DIR$"
          "ungoogled-chromium-wayland" "font-dejavu"
          "--" "chromium" url)))

(define (spawn-detached args)
  (let ((pid (spawn (car args) args)))
    ;; Reap it when it ends, without blocking the window.
    (g-timeout-add 2000 (lambda ()
                          (let ((r (catch #t (lambda () (waitpid pid WNOHANG))
                                     (lambda _ (cons pid 0)))))
                            (zero? (car r)))))))

(define (open-elsewhere page)
  (let ((uri (page-uri page))
        (cmd (option 'open-elsewhere default-elsewhere-command)))
    (if (not uri)
        (show-message page "Nothing to open")
        (catch #t
          (lambda ()
            (spawn-detached (if (procedure? cmd) (cmd uri) (append cmd (list uri))))
            (show-message page "Opening elsewhere"))
          (lambda (key . args)
            (show-message page (format #f "open-elsewhere: ~a ~s" key args)))))))

;;; ----- commands -------------------------------------------------------------------

;; Like define-command, but binds no name in this module: several commands
;; are named like WebKit methods (reload, stop-loading) or helpers here.
(define-syntax command
  (syntax-rules ()
    ((_ (name) doc body ...)
     (register-command! 'name doc (lambda () body ...)))))

(define (here) (or (current-page) (error "No page window")))

;; Picker items for bookmarks and for history: only when you ask for them
;; (the bookmarks and history commands); the address field (Ctrl+L) shows
;; neither, so nothing of where you have been appears as you type.
(define (mark-items)
  (map (match-lambda
         ((r . folder)
          (cons (string-append (or (record-ref r 'title) "") "  "
                               (record-ref r 'url)
                               (if (string-null? folder) "" (string-append "  " folder "/"))
                               (let ((tags (record-ref r 'tags)))
                                 (if (and (list? tags) (pair? tags))
                                     (string-append "  " (string-join (map (lambda (t) (format #f "~a" t)) tags) " ")) "")))
                (record-ref r 'url))))
       (sort (read-marks)
             (lambda (a b) (string<? (or (record-ref (car a) 'title) "")
                                     (or (record-ref (car b) 'title) ""))))))

(define (history-items)
  ;; Newest first.
  (map (lambda (r)
         (cons (string-append (or (record-ref r 'title) "") "  " (record-ref r 'url))
               (record-ref r 'url)))
       (read-history)))

(define (go-to-in page open)
  (prompt page "URL or search"
          (lambda (text)
            (let ((target (input->url text #:search-url
                                      (option 'search-url
                                              "https://duckduckgo.com/?q=%s"))))
              (when target (open target))))))

(command (history)
  "Pick a page from your history (newest first) and open it here."
  (let ((page (here)))
    (pick page "History" (history-items)
          (lambda (url text) (when url (open-page page url))))))

(command (bookmarks)
  "Pick a bookmark (by title, address, folder or tag) and open it here."
  (let ((page (here)))
    (pick page "Bookmarks" (mark-items)
          (lambda (url text) (when url (open-page page url))))))

;;; ----- find in page -------------------------------------------------------

;; WebKitFindOptions as the number the C function takes (a guint32, not
;; the flags type): case-insensitive (1) and wrap-around (16).
(define find-options 17)

(define (find-controller page)
  (get-find-controller (page-view page)))

(define (find-end! page)
  (set! (page-finding page) #f)
  (search-finish (find-controller page)))

(command (find)
  "Find text in this page: the matches light up as you type; Enter or F3
goes to the next, Shift+Enter or Shift+F3 to the previous, Escape ends."
  (let* ((page (here)) (fc (find-controller page)))
    (prompt page "Find in page"
            (lambda (text)
              (if (string-null? text)
                  (find-end! page)
                  (set! (page-finding page) text)))
            #:initial (or (page-finding page) "")
            #:dim? #f                   ; the matches are on the page
            ;; Searched from a short timer, not inside the entry's changed
            ;; signal (WebKit called from there crashed GTK), which also
            ;; waits for a pause in typing.
            #:on-change (lambda (text)
                          (when (find-timer page) (g-source-remove (find-timer page)))
                          (set! (find-timer page)
                                (g-timeout-add 120
                                  (lambda ()
                                    (set! (find-timer page) #f)
                                    (if (string-null? text)
                                        (search-finish fc)
                                        (search fc text find-options 1000))
                                    #f))))
            #:on-cancel (lambda () (find-end! page)))))

(command (find-next) "The next match of the last find."
  (let ((page (here)))
    (if (page-finding page) (search-next (find-controller page)) (run-command 'find))))
(command (find-previous) "The previous match of the last find."
  (let ((page (here)))
    (if (page-finding page) (search-previous (find-controller page)) (run-command 'find))))
(command (find-end) "Stop finding: the matches go dark." (find-end! (here)))

(command (go-to)
  "Open an address, or search the web, in this window."
  (let ((page (here)))
    (go-to-in page (lambda (url) (open-page page url)))))

(command (go-to-new-window)
  "Like go-to, in a new window."
  (go-to-in (here) open-window))

(command (mark-page)
  "Bookmark this page: a file in ~/marks, with the tags you type."
  (let* ((page (here))
         (uri (page-uri page))
         (title (or (get-title (page-view page)) "")))
    (if (not uri)
        (show-message page "Nothing to bookmark")
        (prompt page (format #f "Tags for \"~a\" (Enter to save)" (strip-control title))
                (lambda (text)
                  (let ((path (write-mark! title uri (parse-tags text))))
                    (show-message page (string-append "Bookmarked: " path))))))))

(command (back) "Go back in this window." (go-back (page-view (here))))
(command (forward) "Go forward in this window." (go-forward (page-view (here))))
(command (reload) "Load this page again." (reload (page-view (here))))
(command (stop-loading) "Stop loading." (stop-loading (page-view (here))))
(command (close-window) "Close this window." (destroy (page-window (here))))
(command (quit) "Close every window." (quit *app*))

(command (zoom-in) "Larger."
  (let ((v (page-view (here)))) (set-zoom-level v (* (get-zoom-level v) 1.1))))
(command (zoom-out) "Smaller."
  (let ((v (page-view (here)))) (set-zoom-level v (/ (get-zoom-level v) 1.1))))
(command (zoom-reset) "Normal size." (set-zoom-level (page-view (here)) 1.0))

(command (fill-login)
  "Fill a login for this page's host from ~/pass, after you choose and confirm."
  (fill-login (here)))

(command (clear-site-data)
  "Delete cookies, cache and storage of this page's site."
  (clear-site-data (here)))

(command (clear-all-site-data)
  "Delete cookies, cache and storage of every site."
  (clear-all-site-data (here)))

(command (open-elsewhere)
  "Open this page in the fallback browser (Chromium in a Guix container)."
  (open-elsewhere (here)))

;; As in Hubert: a command is listed with the first sentence of its text and
;; its shortest key; those that only have a key while a prompt or a find is
;; open are left out.
(define (first-sentence s)
  (let* ((flat (string-map (lambda (c) (if (char=? c #\newline) #\space c)) s))
         (end (string-contains flat ". ")))
    (if end (substring flat 0 (+ end 1)) flat)))

(define (command-items)
  (filter-map
   (lambda (c)
     (let* ((name (command-name c)) (key (shortest-key name page-map)))
       (and (or key (null? (keys-for-command name prompt-map find-map)))
            (candidate (format #f "~a  ~a" name (first-sentence (command-doc c)))
                       name (or key "")))))
   (all-commands)))

(command (command-palette)
  "Pick any command by name or by what it does, and run it."
  (let ((page (here)))
    (pick page "Command" (command-items)
          (lambda (name text)
            (when name
              (parameterize ((current-page page)) (run-command name)))))))

(command (prompt-next) "Next item." (move-selection! (here) 1))
(command (prompt-previous) "Previous item." (move-selection! (here) -1))
(command (prompt-page-down) "One page of items down."
  (move-selection! (here) %rows))
(command (prompt-page-up) "One page of items up."
  (move-selection! (here) (- %rows)))
(command (prompt-accept) "Take the selected item." (accept! (here) #f))
(command (prompt-accept-text)
  "Take the typed text as it is, not the selected item."
  (accept! (here) #t))
(command (prompt-toggle-fuzzy)
  "Switch between matching words in any order and fzf's matching."
  (let ((page (here)))
    (set! (prompt-mode page) (if (eq? (prompt-mode page) 'fuzzy) 'orderless 'fuzzy))
    (refill-list! page)))
(command (prompt-cancel) "Close the prompt."
  (let* ((page (here)) (k (prompt-on-cancel page)))
    (close-prompt! page)
    (when k (k))))

(bind-all! page-map
  "Ctrl+KeyL" 'go-to
  "Ctrl+KeyN" 'go-to-new-window
  "Ctrl+KeyD" 'mark-page
  "Alt+ArrowLeft" 'back            "BrowserBack" 'back
  "Alt+ArrowRight" 'forward        "BrowserForward" 'forward
  "F5" 'reload                     "Ctrl+KeyR" 'reload
  "Ctrl+KeyW" 'close-window
  "Ctrl+KeyQ" 'quit
  "Ctrl+Equal" 'zoom-in            "Ctrl+NumpadAdd" 'zoom-in
  "Ctrl+Minus" 'zoom-out           "Ctrl+NumpadSubtract" 'zoom-out
  "Ctrl+Digit0" 'zoom-reset
  "Ctrl+Shift+KeyL" 'fill-login
  "Ctrl+Shift+KeyP" 'command-palette
  "Ctrl+KeyF" 'find
  "F3" 'find-next                  "Shift+F3" 'find-previous)

;; While the matches of a find are lit (after Enter in the find prompt).
(bind-all! find-map
  "Enter" 'find-next               "NumpadEnter" 'find-next
  "Shift+Enter" 'find-previous
  "Escape" 'find-end)

(bind-all! prompt-map
  "ArrowDown" 'prompt-next
  "ArrowUp" 'prompt-previous
  "Tab" 'prompt-next               "Shift+Tab" 'prompt-previous
  "Alt+ArrowDown" 'prompt-next     "Alt+ArrowUp" 'prompt-previous
  "PageDown" 'prompt-page-down     "PageUp" 'prompt-page-up
  "Enter" 'prompt-accept           "NumpadEnter" 'prompt-accept
  "Shift+Enter" 'prompt-accept     "Ctrl+Enter" 'prompt-accept
  "Alt+Enter" 'prompt-accept-text
  "Alt+KeyZ" 'prompt-toggle-fuzzy
  "Escape" 'prompt-cancel)

;;; ----- style ------------------------------------------------------------------------

(define (shared-setting name default)
  ;; (my settings) is optional: page starts without it.
  (let ((m (false-if-exception (resolve-interface '(my settings)))))
    (if (and m (module-variable m name))
        (module-ref m name)
        default)))

(define (install-css!)
  (let ((provider (make <gtk-css-provider>)))
    (gtk-css-provider-load-from-string
     provider
     (style-css #:font (shared-setting 'font-ui "sans-serif")
                #:size (shared-setting 'font-size 11)
                #:paper (shared-setting 'color-paper #f)
                #:ink (shared-setting 'color-ink #f)
                #:picker-font (shared-setting 'font-picker
                                              (shared-setting 'font-ui "sans-serif"))
                #:text-size (shared-setting 'text-size 16)
                #:palette (shared-setting 'palette '())
                #:dark? (shared-setting 'dark? #f)))
    (gtk-style-context-add-provider-for-display
     (gdk-display-get-default) provider 600)))

;;; ----- start ------------------------------------------------------------------------

(define (profile-dirs profile)
  (let ((data (or (getenv "XDG_DATA_HOME") (home-file ".local/share")))
        (cache (or (getenv "XDG_CACHE_HOME") (home-file ".cache"))))
    (values (string-append data "/page/" profile)
            (string-append cache "/page/" profile))))

(define (make-session profile)
  (call-with-values (lambda () (profile-dirs profile))
    (lambda (data cache)
      (let ((s (webkit-network-session-new data cache)))
        (system* "mkdir" "-p" data cache)
        (set-persistent-storage (get-cookie-manager s)
                                (string-append data "/cookies.sqlite") 'sqlite)
        (wire-downloads! s)
        s))))

(define (argument->uri arg cwd)
  ;; A file name is relative to the folder page was started in.
  (let ((path (if (string-prefix? "/" arg) arg (string-append cwd "/" arg))))
    (if (and (not (string-null? arg)) (file-exists? path))
        (string-append "file://" (canonicalize-path path))
        (input->url arg #:search-url (option 'search-url "https://duckduckgo.com/?q=%s")))))

(define (usage)
  (display "Usage: page [--profile NAME] [URL-OR-FILE...]\n"))

(define (parse-args args)
  ;; (values profile arguments)
  (let loop ((args args) (profile "default") (rest '()))
    (match args
      (() (values profile (reverse rest)))
      (("--profile" name . more) (loop more name rest))
      (((or "-h" "--help") . more) (usage) (exit 0))
      ((arg . more)
       (if (string-prefix? "-" arg)
           (begin (usage) (exit 2))
           (loop more profile (cons arg rest)))))))

(define (app-id profile)
  (string-append "io.github.mariuswin.page."
                 (string-map (lambda (c)
                               (if (or (char-alphabetic? c) (char-numeric? c)) c #\_))
                             (if (string-null? profile) "default" profile))))

(define (main args)
  (set-message-handler! message-to-current)
  (load-init (init-file) #:modules '((page browser)))
  (call-with-values (lambda () (parse-args (cdr args)))
    (lambda (profile rest)
      (let ((app (make <gtk-application> #:application-id (app-id profile)
                       #:flags '(handles-command-line))))
        (set! *app* app)
        (connect app 'startup
                 (lambda (a)
                   (set! *session* (make-session profile))
                   (install-css!)
                   (start-repl-socket! profile)))
        ;; This process, or a later `page URL` handed to it by GApplication:
        ;; each argument opens a window, none opens one with the picker.
        (connect app 'command-line
                 (lambda (a cmdline)
                   (call-with-values
                       (lambda () (parse-args (cdr (get-arguments cmdline))))
                     (lambda (profile args)
                       (let ((cwd (or (get-cwd cmdline) (getcwd))))
                         (if (null? args)
                             (open-window)
                             (for-each (lambda (arg)
                                         (let ((uri (argument->uri arg cwd)))
                                           (when uri (open-window uri))))
                                       args)))))
                   0))
        (exit (run app args))))))
