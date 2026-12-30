#!/usr/bin/env bash
# Window test: start page under a headless Weston with an empty HOME, load
# local pages and check what reaches ~/history.scm. Needs weston, GTK and
# WebKitGTK (nix develop provides them). Run: tests/window.sh
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/page-window-XXXXXX")
pids=()
cleanup() {
  for p in "${pids[@]}"; do kill "$p" 2>/dev/null || true; done
  wait 2>/dev/null || true
  rm -rf "$work"
}
trap cleanup EXIT

export HOME=$work/home XDG_RUNTIME_DIR=$work/run
export XDG_CONFIG_HOME=$HOME/.config XDG_DATA_HOME=$HOME/.local/share XDG_CACHE_HOME=$HOME/.cache
export GSK_RENDERER=cairo
unset DISPLAY
mkdir -p "$HOME/.config/page" "$XDG_RUNTIME_DIR"
chmod 700 "$XDG_RUNTIME_DIR"

weston --backend=headless --socket=wayland-page-test >"$work/weston.log" 2>&1 &
pids+=($!)
for _ in $(seq 100); do [ -S "$XDG_RUNTIME_DIR/wayland-page-test" ] && break; sleep 0.1; done
export WAYLAND_DISPLAY=wayland-page-test

cat >"$HOME/a.html" <<'EOF'
<!doctype html><title>Smoke Test</title><p>hello
EOF
# A title written by a stranger: control characters and a fake record.
printf '<!doctype html><meta charset=utf-8><title>Evil\x1b]0;x\x07 ((kind . mark)) \xe2\x80\xae</title>' >"$HOME/evil.html"

fail=0
check() { # description, grep pattern
  if grep -qF -- "$2" "$HOME/history.scm" 2>/dev/null; then
    echo "PASS: $1"
  else
    echo "FAIL: $1"; fail=1
  fi
}
wait_for() { # pattern, seconds
  for _ in $(seq $(( $2 * 10 ))); do
    grep -qF -- "$1" "$HOME/history.scm" 2>/dev/null && return 0
    sleep 0.1
  done
  return 1
}

"$here/bin/page" "$HOME/a.html" >"$work/page.log" 2>&1 &
pids+=($!)
wait_for "Smoke Test" 60 || true
check "a loaded page adds a history line" '(title . "Smoke Test") (url . "file://'"$HOME"'/a.html")'

# A second invocation goes to the running page, which opens a new window.
"$here/bin/page" "$HOME/evil.html" >>"$work/page.log" 2>&1 || true
wait_for "evil.html" 30 || true
check "a hostile title is stored without control characters" '(title . "Evil]0;x ((kind . mark))")'

lines=$(wc -l <"$HOME/history.scm" 2>/dev/null || echo 0)
if [ "$lines" -eq 2 ]; then echo "PASS: one line per visit"; else echo "FAIL: $lines lines"; fail=1; fi

if guile -c '(call-with-input-file (cadr (command-line))
  (lambda (p) (let loop ((n 0)) (let ((r (read p)))
    (cond ((eof-object? r) (exit (= n 2)))
          ((eq? (cdr (assq (quote kind) r)) (quote visit)) (loop (+ n 1)))
          (else (exit #f)))))))' "$HOME/history.scm"; then
  echo "PASS: every line reads back as a visit record"
else
  echo "FAIL: history does not read back"; fail=1
fi

kill -0 "${pids[1]}" 2>/dev/null && echo "PASS: page still running" || { echo "FAIL: page died"; fail=1; }

# The REPL socket: a form runs in the running page, a redefined function is
# used by page's own code, and a client that says nothing is dropped.
ask() { timeout 20 guile --no-auto-compile -c '
  (let ((s (socket AF_UNIX SOCK_STREAM 0)))
    (connect s AF_UNIX (cadr (command-line)))
    (display (caddr (command-line)) s)
    (force-output s)
    (display ((@ (ice-9 textual-ports) get-string-all) s)))' "$XDG_RUNTIME_DIR/page/default.sock" "$1"; }
expect() { # description, form, answer
  local got; got=$(ask "$2" 2>&1) || true
  if [ "$got" = "$3" ]; then echo "PASS: $1"; else echo "FAIL: $1: $got"; fail=1; fi
}
expect "the REPL runs in the page" \
  '(display (length ((@ (page browser) all-pages))))' 2
expect "a redefined function reaches page's own callers" \
  "(let* ((config (resolve-module '(page config)))
          (old (module-ref config 'init-file)))
     (eval '(define (init-file) (display \"mine\") \"/nonexistent\") config)
     ((module-ref config 'load-init))
     (module-set! config 'init-file old))" mine
expect "a form that fails is only reported" '(car 1)' ""
expect "a silent client is dropped" '' ""
expect "and page goes on" '(display "here")' here
[ "$(stat -c %a "$XDG_RUNTIME_DIR/page")" = 700 ] && echo "PASS: the socket's folder is private" ||
  { echo "FAIL: the socket's folder is open"; fail=1; }

# Commands, driven by an init.scm (tests/drive-init.scm) in a fresh page.
kill "${pids[1]}"; wait "${pids[1]}" 2>/dev/null || true
cp "$here/tests/drive-init.scm" "$HOME/.config/page/init.scm"
export PAGE_TEST_PORT=$(( 20000 + RANDOM % 20000 ))
guile "$here/tests/server.scm" "$PAGE_TEST_PORT" >"$work/server.log" 2>&1 &
pids+=($!)
cat >"$HOME/login.html" <<'EOF'
<!doctype html><title>Login</title>
<form><input id=u name=user><input id=p type=password name=pw></form>
EOF
# The machine's shared settings, with paper and ink colours: the picker
# is styled from them (and a CSS error would show in the log).
mkdir -p "$work/settings/my"
cat >"$work/settings/my/settings.scm" <<'EOF'
(define-module (my settings)
  #:export (font-ui font-size color-paper color-ink))
(define font-ui "DejaVu Sans")
(define font-size 11)
(define color-paper "#fffff8")
(define color-ink "#151515")
EOF
GUILE_LOAD_PATH="$work/settings:$GUILE_LOAD_PATH" \
  "$here/bin/page" "$HOME/a.html" >>"$work/page.log" 2>&1 &
pids+=($!)
for _ in $(seq 1200); do [ -s "$HOME/drive-result.scm" ] && break; sleep 0.1; done
if [ -s "$HOME/drive-result.scm" ]; then
  guile -c '(for-each (lambda (r)
              (if (eq? (cdr r) #t)
                  (format #t "PASS: ~a~%" (car r))
                  (format #t "FAIL: ~a: ~s~%" (car r) (cdr r))))
            (call-with-input-file (cadr (command-line)) read))' \
    "$HOME/drive-result.scm" | tee "$work/drive.txt"
  grep -q '^FAIL' "$work/drive.txt" && fail=1
  [ "$(grep -c '^PASS' "$work/drive.txt")" -ge 10 ] || { echo "FAIL: not every step ran"; fail=1; }
else
  echo "FAIL: the driven page wrote no result"; fail=1
fi

if grep -qi 'theme parser\|css.*error' "$work/page.log"; then
  echo "FAIL: GTK rejected page's CSS"; fail=1
else
  echo "PASS: the paper style loads"
fi

if [ $fail -ne 0 ]; then
  echo "--- page.log"; cat "$work/page.log"
  echo "--- history.scm"; cat "$HOME/history.scm" 2>/dev/null || true
fi
exit $fail
