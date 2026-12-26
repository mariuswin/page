;;; A local HTTP server for tests/window.sh: serves one page whose script
;;; changes its title. Usage: guile tests/server.scm PORT
(use-modules (web server) (web response) (web request) (web uri))

(define page
  "<!doctype html><title>No JS</title><script>document.title = 'JS ran'</script>")

(run-server (lambda (request body)
              (values (build-response #:headers '((content-type . (text/html))))
                      page))
            'http
            (list #:addr INADDR_LOOPBACK
                  #:port (string->number (cadr (command-line)))))
