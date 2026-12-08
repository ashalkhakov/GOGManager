#!/bin/sh
# Run a command with the fake GOG (Tests/fake-gog.py) listening on a port
# of its own, GM_FAKE_GOG naming it, and stop it afterwards.
#
#   GM_MOMD=$PWD/obj/GOGManager.momd Tests/with-fake-gog.sh xctest Tests/GMCoreTests.bundle
#
# This is free and unencumbered software released into the public domain.
set -e
here=$(cd "$(dirname "$0")" && pwd)
out=$(mktemp)
python3 "$here/fake-gog.py" ${GM_FAKE_LIBRARY:+--library "$GM_FAKE_LIBRARY"} > "$out" 2>&1 &
fake=$!
trap 'kill $fake 2>/dev/null; wait $fake 2>/dev/null || true; rm -f "$out"' EXIT
trap 'exit 143' HUP INT TERM
for _ in $(seq 1 50); do
  port=$(sed -n 's/^port //p' "$out")
  [ -n "$port" ] && break
  sleep 0.1
done
[ -n "$port" ] || { cat "$out" >&2; echo "the fake GOG did not start" >&2; exit 1; }
set +e
GM_FAKE_GOG=http://127.0.0.1:$port "$@"
status=$?
trap - EXIT
kill $fake 2>/dev/null
wait $fake 2>/dev/null
rm -f "$out"
exit $status
