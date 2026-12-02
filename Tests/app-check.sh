#!/bin/sh
# The desktop app driven from within against a server of its own (run with
# the fake GOG, GM_FAKE_GOG, by Tests/with-fake-gog.sh): its windows and
# menus loaded and connected, then signed in to GOG, a sync, and the
# missing files downloaded, as a user would (GMAppDelegate's --self-test).
#
#   Tests/with-fake-gog.sh Tests/app-check.sh obj/gogmanager-server GOGManager.app/GOGManager
#
# With GM_CHECK_OIDC=1 the server asks for a sign-in, as with Keycloak
# (Tests/fake-oidc.py: its tokens last 20 seconds, so the app's refreshing
# them is checked too).
#
# This is free and unencumbered software released into the public domain.
set -eu
server=$1
app=$2
work=$(mktemp -d)
port=$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
mkdir -p "$work/library"
oidc=
if [ "${GM_CHECK_OIDC:-}" = 1 ]; then
  oport=$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
  python3 "$(dirname "$0")/fake-oidc.py" "$oport" "$work" > "$work/oidc.log" 2>&1 &
  oidc=$!
  for _ in $(seq 1 100); do
    curl -sf -o /dev/null "http://127.0.0.1:$oport/realms/home/.well-known/openid-configuration" && break
    sleep 0.2
  done
  export GM_JWT_ISSUER="http://127.0.0.1:$oport/realms/home" GM_JWT_AUDIENCE=${GM_CHECK_AUDIENCE:-gogmanager} GM_ALLOW_ANONYMOUS=NO
fi
"$server" -Library "$work/library" -Data "$work/data" -Port "$port" -Localhost YES > "$work/server.log" 2>&1 &
pid=$!
trap 'kill $pid $oidc 2>/dev/null; wait $pid 2>/dev/null || true; rm -rf "$work"' EXIT
for _ in $(seq 1 100); do
  curl -sf -o /dev/null "http://127.0.0.1:$port/odata/" && break
  sleep 0.2
done
# Its defaults its own: the check leaves the user's alone
status=0
HOME="$work" GM_ICON_CACHE="$work/icons" "$app" --self-test "http://127.0.0.1:$port/" -ServerURL "http://127.0.0.1:$port/" || status=$?
[ $status = 0 ] || tail -30 "$work/server.log" >&2
[ -z "$oidc" ] || echo "fake-oidc: $(curl -s "http://127.0.0.1:$oport/stats")"
exit $status
