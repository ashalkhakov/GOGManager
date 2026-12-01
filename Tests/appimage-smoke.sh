#!/bin/bash
# The AppImage on a clean Ubuntu (no GNUstep, no fonts), as
# gnustep-release-actions' appimage-test runs it (.github/release/appimage.conf,
# SMOKE_SCRIPT), from the repository's root: the fake GOG and the image's
# own server started, and the app's self-test driving its windows against it.
#   Tests/appimage-smoke.sh <GOGManager AppImage>
#
# This is free and unencumbered software released into the public domain.
set -euo pipefail
image=$1
here=$(cd "$(dirname "$0")" && pwd)
python3 "$here/fake-gog.py" --port 18091 > /tmp/fake-gog.log 2>&1 &
export GM_FAKE_GOG=http://127.0.0.1:18091
mkdir -p /tmp/gm-library
"$image" --server -Library /tmp/gm-library -Data /tmp/gm-data -Port 18090 -Localhost YES > /tmp/server.log 2>&1 &
for i in $(seq 1 60); do python3 -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:18090/odata/')" 2>/dev/null && break; sleep 1; done
out=$(mktemp)
status=0
timeout -k 15 900 xvfb-run -a "$image" --self-test http://127.0.0.1:18090/ >"$out" 2>&1 || status=$?
cat "$out"
grep -q "^self-test: all passed" "$out" || { echo "FAIL the self-test did not pass"; status=1; }
[ $status -eq 0 ] || { echo "the server's log:"; cat /tmp/server.log; }
exit $status
