;;; (page style): the look of the picker and the messages, as GTK CSS.
;;;
;;; With paper and ink colours (from (my settings)) the picker is ink on
;;; paper and a message paper on ink, like the rest of the machine;
;;; without them, GTK's own theme colours.

(define-module (page style)
  #:declarative? #f                    ; a redefinition reaches every caller
  #:use-module (ice-9 regex)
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

(define* (style-css #:key (font "sans-serif") (size 11) paper ink)
  "The CSS for the picker (.page-prompt) and messages (.page-message)."
  (let* ((font (if (css-font? font) font "sans-serif"))
         (size (if (and (real? size) (positive? size)) size 11))
         (paper? (and (css-colour? paper) (css-colour? ink)))
         (bg (if paper? paper "@theme_base_color"))
         (fg (if paper? ink "@theme_text_color")))
    (string-append
     (format #f "
.page-prompt { background: ~a; color: ~a;
  border-bottom: 1px solid alpha(~a, 0.3);
  font-family: \"~a\"; font-size: ~apt; padding: 4px; }
.page-prompt entry { font-size: ~apt; }
.page-message { background: ~a; color: ~a;
  font-family: \"~a\"; font-size: ~apt; padding: 3px 8px; margin: 6px; border-radius: ~a; }
"
             bg fg fg font size size
             (if paper? ink "alpha(black, 0.75)") (if paper? paper "white")
             font size (if paper? "0" "4px"))
     (if paper?
         (format #f "
.page-prompt entry { background: ~a; color: ~a; border-radius: 0;
  box-shadow: none; border: none; border-bottom: 1px solid ~a; }
.page-prompt list, .page-prompt row { background: ~a; color: ~a; }
.page-prompt row:selected { background: ~a; color: ~a; }
"
                 paper ink ink paper ink ink paper)
         ""))))
