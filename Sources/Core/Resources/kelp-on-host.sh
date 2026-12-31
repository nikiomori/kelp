#!/bin/sh
# Kelp's kelp on this host. It knows `kelp browser`, which drives a page in Kelp on the user's Mac, `kelp open <url or
# file>`, which opens a page, or a file of the project, on the Mac (BROWSER is kelp-open, beside it), and what the agent
# of a task needs: `kelp tree draft`, `prove` and `main`.
s=${KELP_SOCKET:-}
case "${1:-} ${2:-}" in
  "browser "*|"open "*|"tree draft"|"tree prove"|"tree main") cmd=$1 ;;
  *)
    echo "kelp ${1:-}: on this host Kelp has only kelp browser, kelp open and kelp tree draft, prove and main; the rest of kelp runs on the Mac." >&2
    exit 2 ;;
esac
shift
gone() {
  echo "Kelp isn't connected to this host (the Mac sleeps or the link dropped)." >&2
  echo "Everything is kept as it was: try again when Kelp is back." >&2
  exit 1
}
[ -S "$s" ] || gone
last=
for w in "$@"; do last=$w; done
send() {
  if command -v curl >/dev/null 2>&1; then
    curl -sS --no-buffer --unix-socket "$s" -H 'Expect:' --data-binary @- "http://kelp/$cmd" 2>/dev/null
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c 'import socket, sys
c = socket.socket(socket.AF_UNIX); c.connect(sys.argv[1]); b = sys.stdin.buffer.read()
c.sendall(b"POST /%s HTTP/1.0\r\nContent-Length: %d\r\n\r\n" % (sys.argv[2].encode(), len(b)) + b)
for line in c.makefile("rb"): sys.stdout.buffer.write(line); sys.stdout.flush()' "$s" "$cmd" 2>/dev/null
  else
    echo 'e kelp on this host needs curl or python3.'; echo 'x 1'
  fi
}
# Sends the words, prints the answer and returns its exit code, 255 when nobody answered.
ask() {
  {
    printf '%s\0%s\0%s\0' "$s" "$PWD" "$#"
    for w in "$@"; do printf '%s\0' "$w"; done
    if [ "$cmd" = browser ] && { [ $# -eq 0 ] || [ "$last" = - ]; } && [ ! -t 0 ]; then cat; fi
  } | send | awk 'BEGIN { c = 255 }
    /^o / { print substr($0, 3); fflush(); next }
    /^e / { print substr($0, 3) > "/dev/stderr"; next }
    /^x [0-9]/ { c = substr($0, 3) + 0 }
    END { exit c }'
}
if [ "$cmd" = tree ] && [ "$1" = main ]; then
  # The tests run here, as this command's own child. Kelp names the commit to test (exit code 3) until one that passed
  # is still the newest, and pushes that. In bash, because a test that fails before a pipe has to fail there too.
  [ $# -eq 2 ] || { echo 'kelp tree main "<the command that tests what you changed>"' >&2; exit 2; }
  command -v bash >/dev/null 2>&1 || { echo "kelp tree main needs bash on this host." >&2; exit 1; }
  tested= n=0
  while [ $n -lt 5 ]; do
    n=$((n + 1))
    said=$(ask main $tested)
    r=$?
    [ $r -eq 255 ] && gone
    [ $r -eq 3 ] || { [ -z "$said" ] || echo "$said"; exit $r; }
    bash -o pipefail -c "$2" || { echo "The tests didn't pass, so nothing went in." >&2; exit 1; }
    tested=$said
  done
  echo "Other work got in first each time. Run this again." >&2
  exit 1
fi
ask "$@"
r=$?
[ "$r" -eq 255 ] && gone
exit "$r"
