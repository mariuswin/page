;;; (page url): what typed text means, and which host a URL is on.

(define-module (page url)
  #:declarative? #f                    ; a redefinition reaches every caller
  #:use-module (ice-9 regex)
  #:use-module (srfi srfi-1)
  #:use-module (web uri)
  #:export (input->url
            url-host
            url-scheme
            host-matches?))

(define %schemes '("http" "https" "file" "about" "data"))

(define host-like
  ;; host[:port] followed by a path, query or nothing.
  (make-regexp "^([^/?#:@]+)(:[0-9]+)?([/?#].*)?$"))

(define (ipv4? host)
  (let ((parts (string-split host #\.)))
    (and (= (length parts) 4)
         (every (lambda (p)
                  (let ((n (string->number p)))
                    (and n (exact-integer? n) (<= 0 n 255)
                         (string-every char-numeric? p))))
                parts))))

(define (domain? host)
  ;; Labels of letters, digits and dashes (any letters, so a domain in
  ;; another script works), the last one at least two letters.
  (let ((labels (string-split host #\.)))
    (and (>= (length labels) 2)
         (every (lambda (l)
                  (and (not (string-null? l))
                       (string-every (lambda (c)
                                       (or (char-alphabetic? c)
                                           (char-numeric? c)
                                           (char=? c #\-)))
                                     l)))
                labels)
         (let ((tld (last labels)))
           (and (>= (string-length tld) 2)
                (string-every char-alphabetic? tld))))))

(define* (input->url text #:key (search-url "https://duckduckgo.com/?q=%s"))
  "The URL to open for TEXT typed into the picker: a URL as it is, a bare
host such as \"gnu.org/software\" with https:// in front (http:// for
localhost and IP addresses), and anything else a web search through
SEARCH-URL, where %s stands for the encoded text. #f for blank text."
  (let ((t (string-trim-both text)))
    (cond
     ((string-null? t) #f)
     ((string-any char-whitespace? t) (search t search-url))
     ((let ((colon (string-index t #\:)))
        (and colon (member (string-downcase (substring t 0 colon)) %schemes)
             (parse-url t)))
      t)
     ((regexp-exec host-like t)
      => (lambda (m)
           (let ((host (string-downcase (match:substring m 1))))
             (cond ((or (string=? host "localhost") (ipv4? host))
                    (string-append "http://" t))
                   ((domain? host) (string-append "https://" t))
                   (else (search t search-url))))))
     (else (search t search-url)))))

(define (search text search-url)
  (let ((at (string-contains search-url "%s"))
        (q (uri-encode text)))
    (if at
        (string-append (substring search-url 0 at) q
                       (substring search-url (+ at 2)))
        (string-append search-url q))))

(define (parse-url url)
  "URL as a URI record, or #f. Guile 3.0.9's string->uri refuses a host
with a trailing dot (https://github.com./), so the dot that ends the
authority is dropped first; url-host drops it anyway."
  (and (string? url)
       (string->uri
        (regexp-substitute/global
         #f "^([A-Za-z][A-Za-z0-9+.-]*://[^/?#]*)\\.([:/?#]|$)" url
         'pre 1 2 'post))))

(define (url-scheme url)
  "The scheme of URL as a lower-case string, or #f."
  (let ((u (parse-url url)))
    (and u (symbol->string (uri-scheme u)))))

(define (url-host url)
  "The host of URL in lower case without a trailing dot, or #f. A user
name in the URL (https://github.com@evil.example/) is not the host."
  (let* ((u (parse-url url))
         (h (and u (uri-host u))))
    (and h (not (string-null? h))
         (string-trim-right (string-downcase h) #\.))))

(define (host-matches? pattern host)
  "Whether HOST is named by PATTERN: an exact host, or \"*.example.org\"
for example.org and every host below it."
  (let ((p (string-downcase pattern))
        (h (and host (string-downcase host))))
    (and h
         (if (string-prefix? "*." p)
             (let ((base (substring p 2)))
               (or (string=? h base)
                   (string-suffix? (string-append "." base) h)))
             (string=? h p)))))
