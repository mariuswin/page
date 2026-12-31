;;; (page style): the look of the picker and the messages, as GTK CSS.
;;;
;;; The picker looks like Hubert's: a box near the top of a dimmed window,
;;; in the palette and faces of (my settings), with Hubert's sizes. A
;;; message is paper on ink. Without the settings, GTK's own theme colours.

(define-module (page style)
  #:declarative? #f                    ; a redefinition reaches every caller
  #:use-module (ice-9 regex)
  #:use-module (srfi srfi-1)
  #:export (style-css css-colour?))

(define (css-colour? s)
  "Whether S is a #rgb, #rrggbb or #rrggbbaa colour (nothing else gets into
the CSS)."
  (and (string? s)
       (string-match "^#([0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$" s)
       #t))

(define (css-font? s)
  (and (string? s) (not (string-null? s))
       (not (string-any (lambda (c) (memv c '(#\" #\\ #\; #\{ #\} #\newline))) s))))

(define (css-family fonts)
  ;; FONTS: a name or a list of names, the first installed one is used.
  (let ((names (filter css-font? (if (list? fonts) fonts (list fonts)))))
    (string-join (map (lambda (f) (string-append "\"" f "\""))
                      (if (null? names) '("sans-serif") names))
                 ", ")))

(define (positive-or n default) (if (and (real? n) (positive? n)) n default))

(define* (style-css #:key (font "sans-serif") (size 11) paper ink
                    (picker-font font) (text-size 16) (palette '()) dark?)
  "The CSS for the picker (.page-prompt, over .page-dim) and messages
(.page-message). PALETTE has the colours bg-alt, fg, border, dim and
accent; PAPER and INK stand in for a palette without them. SIZE is in
points, TEXT-SIZE (what you type in the picker) in pixels."
  (let* ((paper? (and (css-colour? paper) (css-colour? ink)))
         (colour (lambda (key default)
                   (let ((p (and (list? palette) (assq key palette))))
                     (if (and p (css-colour? (cdr p))) (cdr p) default))))
         (panel (colour 'bg-alt (if paper? paper "@theme_bg_color")))
         (text (colour 'fg (if paper? ink "@theme_fg_color")))
         (border (colour 'border (format #f "alpha(~a, 0.15)" text)))
         (dim (colour 'dim (format #f "alpha(~a, 0.6)" text)))
         (accent (colour 'accent (if paper? ink "@theme_selected_bg_color"))))
    (string-append
     (format #f "
.page-dim { background: rgba(0, 0, 0, ~a); }
.page-prompt { background: ~a; color: ~a; border: 1px solid ~a;
  border-radius: 8px; margin-top: 56px;
  box-shadow: 0 10px 15px -3px rgba(0, 0, 0, 0.1), 0 4px 6px -4px rgba(0, 0, 0, 0.1);
  font-family: ~a; font-size: 14px; }
"
             (if dark? "0.44" "0.125") panel text border (css-family picker-font))
     (format #f "
.page-prompt .title { color: ~a; font-weight: bold; padding-left: 12px; }
.page-prompt .hint { color: ~a; padding: 0 12px; }
.page-prompt entry { background: none; color: ~a; caret-color: ~a;
  border: none; border-radius: 0; box-shadow: none; outline: none;
  min-height: 34px; padding: 0 6px; font-size: ~apx; }
.page-prompt entry > text > selection { background: alpha(~a, 0.25); color: ~a; }
"
             dim dim text accent (positive-or text-size 16) accent text)
     (format #f "
.page-prompt .list { border-top: 1px solid ~a; padding: 4px 0; }
.page-prompt .row { padding: 1px 12px; min-height: 23px; }
.page-prompt .row.selected { background: alpha(~a, ~a); }
.page-prompt .detail { color: ~a; margin-left: 16px; }
.page-prompt .none { color: ~a; padding: 4px 12px; }
"
             border accent (if dark? "0.25" "0.19") dim dim)
     (format #f "
.page-message { background: ~a; color: ~a;
  font-family: ~a; font-size: ~apt; padding: 3px 8px; margin: 6px; border-radius: ~a; }
"
             (if paper? ink "alpha(black, 0.75)") (if paper? paper "white")
             (css-family font) (positive-or size 11) (if paper? "0" "4px")))))
