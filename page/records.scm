;;; (page records): history and bookmarks as plain Scheme records.
;;;
;;; Records are data: they are read with `read` and never evaluated, and
;;; written with `write`, never by joining strings. Titles come from
;;; strangers, so control characters are stripped before a title is
;;; stored or shown.

(define-module (page records)
  #:declarative? #f                    ; a redefinition reaches every caller
  #:use-module (ice-9 binary-ports)
  #:use-module (ice-9 ftw)
  #:use-module (ice-9 rdelim)
  #:use-module (srfi srfi-1)
  #:use-module (srfi srfi-19)
  #:use-module (rnrs bytevectors)
  #:export (home-file
            strip-control
            record-ref
            read-record-lines
            append-record!
            iso-time
            visit-record
            record-visit!
            read-history
            mark-record
            mark-file-name
            write-mark!
            read-marks
            parse-tags))

(define (home-file . parts)
  "PARTS joined below $HOME."
  (string-join (cons (or (getenv "HOME") "/") parts) "/"))

(define (strip-control s)
  "S without control characters (C0, DEL and C1); tabs and line breaks
become spaces, and runs of spaces collapse."
  (let* ((cleaned
          (string-map (lambda (c)
                        (if (memv c '(#\tab #\newline #\return)) #\space c))
                      (string-filter
                       (lambda (c)
                         (let ((n (char->integer c)))
                           (or (memv c '(#\tab #\newline #\return))
                               (not (or (< n 32) (= n 127)
                                        (and (>= n #x80) (< n #xa0))
                                        ;; Bidi overrides and isolates can make
                                        ;; a title read as something else.
                                        (and (>= n #x202a) (<= n #x202e))
                                        (and (>= n #x2066) (<= n #x2069)))))))
                       s)))
         (words (filter (lambda (w) (not (string-null? w)))
                        (string-split cleaned #\space))))
    (string-join words " ")))

(define (record-ref record key)
  "The value of KEY in RECORD (an alist), or #f."
  (let ((p (and (list? record) (assq key record))))
    (and p (cdr p))))

(define (record? x)
  (and (list? x) (every pair? x)))

(define (read-record-lines file)
  "The records in FILE, one per line, oldest first. Lines that are not a
record are skipped; a missing file has none."
  (if (not (file-exists? file))
      '()
      (call-with-input-file file
        (lambda (port)
          (let loop ((acc '()))
            (let ((line (read-line port)))
              (if (eof-object? line)
                  (reverse acc)
                  (let ((r (catch #t
                             (lambda ()
                               (call-with-input-string line read))
                             (lambda _ #f))))
                    (loop (if (record? r) (cons r acc) acc))))))))))

(define (record->line record)
  (call-with-output-string
    (lambda (port) (write record port) (newline port))))

(define (append-record! file record)
  "Add RECORD to FILE as one line. The line goes out in one write to a file
opened for appending, so windows writing at the same time do not mix
their lines."
  (let* ((line (string->utf8 (record->line record)))
         (port (open file (logior O_WRONLY O_APPEND O_CREAT) #o600)))
    (setvbuf port 'block (max 4096 (bytevector-length line)))
    (put-bytevector port line)
    (close-port port)))

(define* (iso-time #:optional (time (current-time)))
  "TIME as local time, e.g. \"2026-12-27T14:03:12\"."
  (date->string (time-utc->date time) "~Y-~m-~dT~H:~M:~S"))

;;; ----- history (kind visit) ----------------------------------------------

(define* (visit-record title url #:optional (time (iso-time)))
  `((kind . visit) (title . ,(strip-control title)) (url . ,url) (time . ,time)))

(define* (record-visit! title url #:key (file (home-file "history.scm"))
                        (time (iso-time)))
  "Add a line for a visit to URL to the history file."
  (append-record! file (visit-record title url time)))

(define* (read-history #:optional (file (home-file "history.scm")))
  "Visits, newest first, one per URL (its latest)."
  (let ((seen (make-hash-table)))
    (filter-map
     (lambda (r)
       (let ((url (record-ref r 'url)))
         (and (eq? (record-ref r 'kind) 'visit)
              (string? url)
              (not (hash-ref seen url))
              (begin (hash-set! seen url #t) r))))
     (reverse (read-record-lines file)))))

;;; ----- bookmarks (kind mark) ---------------------------------------------

(define (parse-tags text)
  "Tags typed as words: \"guile docs\" gives (guile docs)."
  (map string->symbol
       (filter (lambda (w) (not (string-null? w)))
               (string-split (strip-control text) #\space))))

(define (mark-record title url tags)
  `((kind . mark) (title . ,(strip-control title)) (url . ,url) (tags . ,tags)))

(define (slug text)
  (let* ((s (string-map (lambda (c)
                          (if (or (char-alphabetic? c) (char-numeric? c))
                              (char-downcase c)
                              #\-))
                        (strip-control text)))
         (parts (filter (lambda (p) (not (string-null? p)))
                        (string-split s #\-)))
         (joined (string-join parts "-")))
    (if (> (string-length joined) 60)
        (string-trim-right (substring joined 0 60) #\-)
        joined)))

(define (mark-file-name title url)
  "A file name for a bookmark: the title as lower-case words joined by
dashes, or the URL when the title has none."
  (let ((s (slug title)))
    (string-append (if (string-null? s) (let ((u (slug url)))
                                          (if (string-null? u) "mark" u))
                       s)
                   ".scm")))

(define* (write-mark! title url tags #:key (dir (home-file "marks")))
  "Write a bookmark file in DIR and return its path. An existing file is
never replaced: a number is added to the name instead."
  (unless (file-exists? dir) (mkdir-p dir))
  (let* ((base (mark-file-name title url))
         (stem (substring base 0 (- (string-length base) 4))))
    (let loop ((n 1))
      (let ((path (string-append dir "/"
                                 (if (= n 1) base
                                     (format #f "~a-~a.scm" stem n)))))
        (let ((port (catch 'system-error
                      (lambda ()
                        (open path (logior O_WRONLY O_CREAT O_EXCL) #o644))
                      (lambda args
                        (if (= (system-error-errno args) EEXIST)
                            #f
                            (apply throw args))))))
          (if port
              (begin
                (write (mark-record title url tags) port)
                (newline port)
                (close-port port)
                path)
              (loop (+ n 1))))))))

(define (mkdir-p dir)
  (unless (or (string-null? dir) (file-exists? dir))
    (mkdir-p (dirname dir))
    (mkdir dir)))

(define* (read-marks #:optional (dir (home-file "marks")))
  "Bookmarks below DIR as (record . folder) pairs; FOLDER is the path of
the file's folder relative to DIR (\"\" at the top). Files that do not
hold a mark record are skipped."
  (if (not (file-exists? dir))
      '()
      (let ((prefix (string-length dir)))
        (file-system-fold
         (lambda (path stat result) #t)          ; enter every folder
         (lambda (path stat result)              ; a file
           (if (string-suffix? ".scm" path)
               (let ((r (catch #t
                          (lambda () (call-with-input-file path read))
                          (lambda _ #f))))
                 (if (and (record? r) (eq? (record-ref r 'kind) 'mark)
                          (string? (record-ref r 'url)))
                     (let ((folder (dirname (substring path prefix))))
                       (cons (cons r (string-trim (if (string=? folder "/") ""
                                                      folder)
                                                  #\/))
                             result))
                     result))
               result))
         (lambda (path stat result) result)      ; down
         (lambda (path stat result) result)      ; up
         (lambda (path stat result) result)      ; skip
         (lambda (path stat errno result) result) ; error
         '()
         dir))))
