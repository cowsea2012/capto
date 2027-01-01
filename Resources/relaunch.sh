#!/bin/sh
# Wait for the exact caller to exit; never kill it or create a second instance.
set -eu
[ "$#" -eq 3 ] || exit 64
case "$1" in ''|*[!0-9]*) exit 64 ;; esac
[ "$1" -gt 1 ] || exit 64
[ -d "$2/Contents" ] || exit 66
attempts=0
while kill -0 "$1" 2>/dev/null; do
    attempts=$((attempts + 1))
    [ "$attempts" -le 300 ] || exit 75
    /bin/sleep 0.1
done
exec /usr/bin/open "$2" --args --resume-restart "$3"
