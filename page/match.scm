;;; (page match): what a picker's list shows for the typed text.
;;;
;;; The two modes of Hubert's pickers:
;;;
;;; - orderless: every word must match, in any order, as a substring or a
;;;   regular expression. Case counts for a word with a capital letter in
;;;   it. The list keeps its order.
;;; - fuzzy (Alt+Z), with fzf's syntax: a word's letters in their order,
;;;   'text (exactly that), ^start, end$, !not, a | b. Best match first,
;;;   then the shorter one, then the list's order.

(define-module (page match)
  #:declarative? #f                    ; a redefinition reaches every caller
  #:use-module (ice-9 match)
  #:use-module (ice-9 regex)
  #:use-module (srfi srfi-1)
  #:export (make-query
            query-all?
            query-filter
            query-ranges))

;; One character for one, so positions in both texts agree (string-downcase
;; may change the length).
(define (lower s) (string-map char-downcase s))
(define (capital? s) (and (string-any char-upper-case? s) #t))
(define (words s) (string-tokenize s (char-set-complement char-set:whitespace)))

;; A query is (all), (orderless WORD ...) or (fuzzy (ATOM ...) ...): every
;; group must match, a group by one of its atoms.
;; WORD: #(text case? regexp-or-#f). ATOM: #(kind text case? not?), kind
;; one of fuzzy, substring, prefix, suffix, exact.
(define (make-query text mode)
  (match (words text)
    (() '(all))
    (ws (if (eq? mode 'fuzzy)
            (match (groups ws)
              (() '(all))               ; only an operator so far
              (gs (cons 'fuzzy gs)))
            (cons 'orderless (map word ws))))))

(define (query-all? q) (eq? (car q) 'all))

(define (word w)
  (let ((case? (capital? w)))
    (vector (if case? w (lower w)) case?
            ;; Only words with regular expression syntax are tried as one;
            ;; half-typed ones do not compile and stay text.
            (and (string-any (string->char-set "\\.+*?()|[]{}^$") w)
                 (false-if-exception
                  (if case? (make-regexp w) (make-regexp w regexp/icase)))))))

(define (word-range w text low)
  ;; (start . end) of the first match, or #f.
  (match w
    (#(s case? rx)
     (let ((i (string-contains (if case? text low) s)))
       (if i
           (cons i (+ i (string-length s)))
           (let ((m (and rx (regexp-exec rx text))))
             (and m (cons (match:start m) (match:end m)))))))))

(define (groups ws)
  (let loop ((ws ws) (join? #f) (acc '()))
    (match ws
      (() (reverse (map reverse acc)))
      (("|" . more) (loop more #t acc))
      ((w . more)
       (let ((a (atom w)))
         (cond ((not a) (loop more join? acc))
               ((and join? (pair? acc))
                (loop more #f (cons (cons a (car acc)) (cdr acc))))
               (else (loop more #f (cons (list a) acc)))))))))

(define (atom w)
  ;; #f for an operator without a text yet, like a lone "!".
  (let* ((not? (string-prefix? "!" w))
         (w (if not? (string-drop w 1) w))
         (quoted? (string-prefix? "'" w))
         (start? (string-prefix? "^" w))
         (w (if (or quoted? start?) (string-drop w 1) w))
         (end? (string-suffix? "$" w))
         (w (if end? (string-drop-right w 1) w))
         (case? (capital? w)))
    (and (not (string-null? w))
         (vector (cond ((and start? end?) 'exact) (start? 'prefix) (end? 'suffix)
                       ((or quoted? not?) 'substring) (else 'fuzzy))
                 (if case? w (lower w)) case? not?))))

;;; ----- scores -------------------------------------------------------------

;; fzf's scale: a matched letter counts 16, more at the start of a word or
;; right after the letter before it; a gap costs 3 and 1 for each letter
;; more.
(define (bonus text i)
  (if (= i 0)
      10
      (let ((before (string-ref text (- i 1))) (c (string-ref text i)))
        (cond ((char-whitespace? before) 10)
              ((memv before '(#\/ #\, #\: #\; #\|)) 9)
              ((not (or (char-alphabetic? before) (char-numeric? before))) 8)
              ((and (char-lower-case? before) (char-upper-case? c)) 7)
              ((and (char-numeric? c) (not (char-numeric? before))) 7)
              (else 0)))))

(define (subsequence? s hay)
  (let ((m (string-length s)))
    (let loop ((i 0) (from 0))
      (or (= i m)
          (let ((j (string-index hay (string-ref s i) from)))
            (and j (loop (+ i 1) (+ j 1))))))))

(define (fuzzy-match s hay text)
  "The best way to find the letters of S in their order in HAY (TEXT, or
TEXT in lower case): (score position ...), or #f."
  (and
   (subsequence? s hay)
   (let ((n (string-length hay)))
     ;; ROW has, for each position of HAY, the best (score position ...),
     ;; newest position first, with the last letter there; or #f.
     (define (next-row row c first?)
       (let ((new (make-vector n #f)))
         (let loop ((j 0) (gap #f))      ; gap: the best before j-1, less the gap
           (when (< j n)
             (let ((before (and (not first?) (> j 0) (vector-ref row (- j 1)))))
               (when (char=? (string-ref hay j) c)
                 (let ((b (bonus text j)))
                   (define (from way extra)
                     (and way (cons (+ (car way) 16 extra) (cons j (cdr way)))))
                   (vector-set! new j
                                (if first?
                                    (list (+ 16 (* 2 b)) j)
                                    (better (from before (max b 4)) (from gap b))))))
               (loop (+ j 1)
                     (better (and before (cons (- (car before) 3) (cdr before)))
                             (and gap (cons (- (car gap) 1) (cdr gap))))))))
         new))
     (let loop ((cs (string->list s)) (row #f))
       (if (null? cs)
           (let ((best (vector-fold-best row)))
             (and best (cons (car best) (reverse (cdr best)))))
           (loop (cdr cs) (next-row row (car cs) (not row))))))))

(define (better a b)
  (cond ((not a) b) ((not b) a) ((>= (car a) (car b)) a) (else b)))

(define (vector-fold-best row)
  (let loop ((j 0) (best #f))
    (if (= j (vector-length row)) best (loop (+ j 1) (better best (vector-ref row j))))))

(define (atom-match a text low)
  "(score position ...) when atom A matches, else #f."
  (match a
    (#(kind s case? not?)
     (let* ((hay (if case? text low))
            (at (lambda (i)
                  (and i (cons (+ (* 16 (string-length s)) (bonus text i))
                               (iota (string-length s) i)))))
            (found
             (case kind
               ((fuzzy) (fuzzy-match s hay text))
               ((substring) (at (string-contains hay s)))
               ((prefix) (at (and (string-prefix? s hay) 0)))
               ((suffix) (at (and (string-suffix? s hay)
                                  (- (string-length hay) (string-length s)))))
               ((exact) (at (and (string=? s hay) 0))))))
       (if not? (and (not found) '(0)) found)))))

(define (group-match g text low)
  (fold (lambda (a best) (better best (atom-match a text low))) #f g))

;;; ----- lists --------------------------------------------------------------

(define (query-filter q items text-of)
  "The ITEMS whose text (TEXT-OF item) matches Q, in the order to show."
  (match q
    (('all) items)
    (('orderless . ws)
     (filter (lambda (item)
               (let* ((text (text-of item)) (low (lower text)))
                 (every (lambda (w) (word-range w text low)) ws)))
             items))
    (('fuzzy . gs)
     (let ((scored
            (filter-map
             (lambda (item)
               (let* ((text (text-of item)) (low (lower text)))
                 (let loop ((gs gs) (score 0))
                   (if (null? gs)
                       (vector score (string-length text) item)
                       (let ((m (group-match (car gs) text low)))
                         (and m (loop (cdr gs) (+ score (car m)))))))))
             items)))
       (map (lambda (v) (vector-ref v 2))
            (stable-sort scored
                         (lambda (a b)
                           (let ((x (vector-ref a 0)) (y (vector-ref b 0)))
                             (or (> x y)
                                 (and (= x y)
                                      (< (vector-ref a 1) (vector-ref b 1))))))))))))

(define (query-ranges q text)
  "The parts of TEXT that Q matched: ((start . end) ...), in order and
apart, to light up."
  (let* ((low (lower text))
         (positions
          (match q
            (('all) '())
            (('orderless . ws)
             (append-map (lambda (w)
                           (match (word-range w text low)
                             ((a . b) (iota (- b a) a))
                             (#f '())))
                         ws))
            (('fuzzy . gs)
             (append-map (lambda (g)
                           (match (group-match g text low)
                             ((score . at) at)
                             (#f '())))
                         gs)))))
    (let loop ((ps (sort positions <)) (acc '()))
      (match ps
        (() (reverse acc))
        ((p . more)
         (match acc
           (((a . b) . done)
            (cond ((< p b) (loop more acc))
                  ((= p b) (loop more (cons (cons a (+ p 1)) done)))
                  (else (loop more (cons (cons p (+ p 1)) acc)))))
           (() (loop more (list (cons p (+ p 1)))))))))))
