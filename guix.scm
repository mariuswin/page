;;; Guix package for page, built from this checkout:
;;;
;;;   guix build -f guix.scm
;;;   guix shell -f guix.scm -- page
;;;
;;; Not built here (the development machine has no Guix): the machine
;;; repository copies this definition into my/packages.scm, with a
;;; git-fetch source, and its VM test checks it.

(use-modules (guix packages)
             (guix gexp)
             (guix git-download)
             (guix build-system gnu)
             ((guix licenses) #:prefix license:)
             (gnu packages bash)
             (gnu packages glib)
             (gnu packages gnome)
             (gnu packages gtk)
             (gnu packages guile)
             (gnu packages guile-xyz)
             (gnu packages webkit))

(define %source-dir (dirname (current-filename)))

(package
  (name "page")
  (version "0.1.0-git")
  (source (local-file %source-dir "page-checkout"
                      #:recursive? #t
                      #:select? (git-predicate %source-dir)))
  (build-system gnu-build-system)
  (arguments
   (list
    #:make-flags #~(list (string-append "PREFIX=" #$output))
    ;; Unit tests only: the window test needs a Wayland compositor.
    #:test-target "check-unit"
    #:phases
    #~(modify-phases %standard-phases
        (delete 'configure)
        ;; patch-shebangs cannot handle "env -S"; Guile's meta switch (a
        ;; lone "\", the arguments on the next line) passes them instead.
        (add-after 'install 'patch-guile-shebang
          (lambda _
            (substitute* (string-append #$output "/bin/page")
              (("^#!/usr/bin/env -S guile -e main -s")
               (string-append "#!" #$(this-package-input "guile")
                              "/bin/guile \\\n-e main -s")))))
        (add-after 'patch-guile-shebang 'wrap
          (lambda* (#:key inputs #:allow-other-keys)
            (let ((site "/share/guile/site/3.0")
                  (ccache "/lib/guile/3.0/site-ccache")
                  (dirs (list #$output
                              #$(this-package-input "guile-g-golf")
                              #$(this-package-input "guile-lib"))))
              (wrap-program (string-append #$output "/bin/page")
                `("GUILE_LOAD_PATH" prefix
                  ,(map (lambda (d) (string-append d site)) dirs))
                `("GUILE_LOAD_COMPILED_PATH" prefix
                  ,(map (lambda (d) (string-append d ccache)) dirs))
                `("GI_TYPELIB_PATH" prefix (,(getenv "GI_TYPELIB_PATH")))
                ;; The settings schemas WebKit's network process (the proxy)
                ;; and GTK's file dialog ask for: without them GLib ends the
                ;; process, and no website loads.
                `("XDG_DATA_DIRS" prefix
                  ,(map (lambda (d) (string-append d "/share"))
                        (list #$(this-package-input "gsettings-desktop-schemas")
                              #$(this-package-input "gtk"))))
                ;; TLS for WebKit's network process.
                `("GIO_EXTRA_MODULES" prefix
                  (,(string-append #$(this-package-input "glib-networking")
                                   "/lib/gio/modules"))))))))))
  (native-inputs (list guile-3.0 gobject-introspection))
  (inputs (list bash-minimal
                guile-3.0
                guile-g-golf
                guile-lib
                gtk
                webkitgtk
                glib-networking
                gsettings-desktop-schemas))
  (synopsis "Small web browser in Guile: one WebKit view per window")
  (description
   "page puts one WebKitGTK view in one window, with no tabs and no address
bar.  A picker opens bookmarks (files in ~/marks), history (lines in
~/history.scm), URLs and web searches; logins are filled from age-encrypted
files in ~/pass.  It is configured in Scheme, in ~/.config/page/init.scm.")
  (home-page "https://github.com/mariuswin/page")
  (license license:gpl3+))
