;;; (page keys): key presses as names like "Ctrl+KeyD".
;;;
;;; Keys are named by position (W3C KeyboardEvent.code), so a binding
;;; stays on the same key whatever the keyboard layout. On Wayland GDK's
;;; hardware keycode is the Linux evdev code plus 8.

(define-module (page keys)
  #:declarative? #f                    ; a redefinition reaches every caller
  #:use-module (srfi srfi-1)
  #:export (evdev->code
            key-name))

(define %evdev
  (let ((v (make-vector 256 #f)))
    (for-each (lambda (p) (vector-set! v (car p) (cdr p)))
              `((1 . "Escape")
                ,@(map (lambda (i n) (cons i (string-append "Digit" n)))
                       (iota 10 2) '("1" "2" "3" "4" "5" "6" "7" "8" "9" "0"))
                (12 . "Minus") (13 . "Equal") (14 . "Backspace") (15 . "Tab")
                ,@(map (lambda (i c) (cons i (string-append "Key" c)))
                       (iota 10 16) '("Q" "W" "E" "R" "T" "Y" "U" "I" "O" "P"))
                (26 . "BracketLeft") (27 . "BracketRight") (28 . "Enter")
                (29 . "ControlLeft")
                ,@(map (lambda (i c) (cons i (string-append "Key" c)))
                       (iota 9 30) '("A" "S" "D" "F" "G" "H" "J" "K" "L"))
                (39 . "Semicolon") (40 . "Quote") (41 . "Backquote")
                (42 . "ShiftLeft") (43 . "Backslash")
                ,@(map (lambda (i c) (cons i (string-append "Key" c)))
                       (iota 7 44) '("Z" "X" "C" "V" "B" "N" "M"))
                (51 . "Comma") (52 . "Period") (53 . "Slash") (54 . "ShiftRight")
                (55 . "NumpadMultiply") (56 . "AltLeft") (57 . "Space")
                (58 . "CapsLock")
                ,@(map (lambda (i) (cons (+ 58 i) (format #f "F~a" i))) (iota 10 1))
                (74 . "NumpadSubtract") (78 . "NumpadAdd")
                (86 . "IntlBackslash") (87 . "F11") (88 . "F12")
                (96 . "NumpadEnter") (97 . "ControlRight") (100 . "AltRight")
                (102 . "Home") (103 . "ArrowUp") (104 . "PageUp")
                (105 . "ArrowLeft") (106 . "ArrowRight") (107 . "End")
                (108 . "ArrowDown") (109 . "PageDown") (110 . "Insert")
                (111 . "Delete") (125 . "MetaLeft") (126 . "MetaRight")
                (158 . "BrowserBack") (159 . "BrowserForward")))
    v))

(define (evdev->code n)
  "The KeyboardEvent.code name of Linux key code N, or #f."
  (and (<= 0 n 255) (vector-ref %evdev n)))

(define %modifier-keys
  '("ControlLeft" "ControlRight" "ShiftLeft" "ShiftRight" "AltLeft" "AltRight"
    "MetaLeft" "MetaRight" "CapsLock"))

(define (key-name hardware-keycode ctrl? alt? shift? super?)
  "The name of a key press, such as \"Ctrl+Shift+KeyP\", from GDK's
HARDWARE-KEYCODE and the modifiers held; #f for a modifier key alone or
an unknown key."
  (let ((code (evdev->code (- hardware-keycode 8))))
    (and code (not (member code %modifier-keys))
         (string-join
          (append (if ctrl? '("Ctrl") '()) (if alt? '("Alt") '())
                  (if shift? '("Shift") '()) (if super? '("Super") '())
                  (list code))
          "+"))))
