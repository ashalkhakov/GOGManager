#!/bin/sh
# gogmanager, the command line, run against the fake GOG (GM_FAKE_GOG):
# signed in, synced, a folder scanned, downloads planned and fetched into
# it once allowed, the queue listed.
#
#   Tests/with-fake-gog.sh Tests/cli-check.sh obj/gogmanager
#
# GM_CHECK_LIBRARY_DIR: where to make the installers folder (an SMB share,
# say), the store staying in TMPDIR.
#
# This is free and unencumbered software released into the public domain.
set -eu
tool=$1
work=$(mktemp -d)
library=$(mktemp -d "${GM_CHECK_LIBRARY_DIR:-$work}/library.XXXXXX")
trap 'rm -rf "$work" "$library"' EXIT
gm() { "$tool" "$@" --datadir "$work/data"; }
fail() { echo "cli-check: $*" >&2; exit 1; }

gm login 'https://embed.gog.com/on_login_success?origin=client&code=wrong' 2>/dev/null && fail "a wrong code signed in"
gm login 'https://embed.gog.com/on_login_success?origin=client&code=fake-login-code' | grep -q 'signed in as 42' || fail "login"
gm sync 2> "$work/sync.log" || { cat "$work/sync.log" >&2; fail "sync"; }
grep -q 'library: 5 games' "$work/sync.log" || fail "the sync's report"
gm status "$library" > "$work/status" 2>/dev/null || fail "status"
grep -q '^Missing 4$' "$work/status" || { cat "$work/status" >&2; fail "four games missing"; }
gm plan missing > "$work/plan" 2>/dev/null || fail "plan"
grep -q '^Missing: 4 games, 9 files' "$work/plan" || { cat "$work/plan" >&2; fail "the plan"; }
gm fetch missing 2> "$work/fetch.log" && fail "fetched into a read-only folder"
gm allow 2>/dev/null && fail "allowed without --yes"
gm allow --yes || fail "allow"
gm queue retry 1 > /dev/null 2>&1 || true
for id in 2 3 4 5 6 7; do gm queue retry $id > /dev/null 2>&1 || true; done
gm status "$library" > "$work/status" 2>/dev/null || fail "status after"
grep -q '^Missing 0$' "$work/status" || { cat "$work/status" >&2; gm queue list >&2; fail "nothing missing after the fetch"; }
[ -f "$library/kestrel_run/setup_kestrel_run_1.0.exe" ] || fail "the installer in its folder"
gm queue list | grep -q ' done ' || fail "the queue lists what was done"

# Installs: none yet; a game with no installer for this system refused
gm installed > "$work/installed" 2>&1 || { cat "$work/installed" >&2; fail "installed"; }
[ ! -s "$work/installed" ] || { cat "$work/installed" >&2; fail "nothing installed yet"; }
gm run kestrel_run 2>&1 | grep -q 'is not installed here' || fail "run of a game not installed"
if [ "$(uname -s)" != Windows_NT ] && [ "${OS:-}" != Windows_NT ]; then
    code=0
    gm install kestrel_run > "$work/install" 2>&1 || code=$?
    [ $code -ne 0 ] && grep -q 'cannot install Kestrel Run' "$work/install" || { cat "$work/install" >&2; fail "a Windows game refused here ($code)"; }
fi
gm uninstall kestrel_run > "$work/uninstall" 2>&1 && fail "uninstalled a game not installed"
grep -q "isn't installed" "$work/uninstall" || { cat "$work/uninstall" >&2; fail "why uninstall is refused"; }
gm upgrade all | grep -q 'no installed game has an upgrade ready' || fail "upgrade all with nothing installed"
echo "cli-check: all passed"
