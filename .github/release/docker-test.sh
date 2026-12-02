#!/bin/bash
# The server's image as a user runs it, for gnustep-release-actions'
# docker-release.yml (given the target and the image built and loaded): its
# store in its volume (SQLite) by default, and on PostgreSQL by its
# settings (FreeCoreData's store, loaded by name); signed in to a fake GOG
# (Tests/fake-gog.py, in a container of its own) and synced, its library
# folder a volume; and once a sign-in is set, a token it cannot check
# refused (401), which needs the image's CA certificates to fetch the
# provider's keys. Its containers are its own, removed at the end.
#
# This is free and unencumbered software released into the public domain.
set -euo pipefail
image=$2
here=$(cd "$(dirname "$0")/../.." && pwd)
trap 'docker rm -f gm-db gm-gog gm-sqlite gm-postgres gm-oidc > /dev/null 2>&1 || true
      docker network rm gm-net > /dev/null 2>&1 || true' EXIT
docker network create gm-net > /dev/null
docker run -d --name gm-db --network gm-net -e POSTGRES_PASSWORD=gog -e POSTGRES_DB=gog postgres:16 > /dev/null
docker run -d --name gm-gog --network gm-net -v "$here/Tests:/tests:ro" python:3.12-slim \
  python3 /tests/fake-gog.py --port 9000 --host 0.0.0.0 > /dev/null
for _ in $(seq 1 60); do docker exec gm-db pg_isready -h 127.0.0.1 -U postgres > /dev/null 2>&1 && break; sleep 1; done
for _ in $(seq 1 60); do docker logs gm-gog 2>&1 | grep -q '^port 9000' && break; sleep 1; done
docker run -d --name gm-sqlite --network gm-net -p 18080:8080 -e GM_FAKE_GOG=http://gm-gog:9000 "$image" > /dev/null
docker run -d --name gm-postgres --network gm-net -p 18081:8080 -e GM_FAKE_GOG=http://gm-gog:9000 \
  -e GM_STORE_TYPE=PostgreSQL -e GM_STORE_URL=postgresql://postgres:gog@gm-db:5432/gog "$image" > /dev/null

post() {
  local out
  out=$(curl -s -w '\n%{http_code}' -H 'Content-Type: application/json' -d "$2" "http://127.0.0.1:$1/odata/$3")
  case "${out##*$'\n'}" in 2*) return 0 ;; esac
  echo "POST $3 on $1: $out" >&2
  return 1
}
for port in 18080 18081; do
  for _ in $(seq 1 60); do curl -sf -o /dev/null "http://127.0.0.1:$port/health" && break; sleep 1; done
  post $port '{"Address":"https://embed.gog.com/on_login_success?origin=client&code=fake-login-code"}' SignIn > /dev/null \
    || { docker logs gm-sqlite; docker logs gm-postgres; exit 1; }
  post $port '{"Force":false,"Names":false}' Sync > /dev/null
  count=0
  for _ in $(seq 1 60); do
    count=$(curl -sf "http://127.0.0.1:$port/odata/Games/\$count" || echo 0)
    [ "$count" = 5 ] && break
    sleep 1
  done
  echo "$port: $count games"
  [ "$count" = 5 ] || { docker logs gm-sqlite; docker logs gm-postgres; exit 1; }
done

docker run -d --name gm-oidc -p 18082:8080 -e GM_JWT_ISSUER=https://accounts.google.com \
  -e GM_ALLOW_ANONYMOUS=NO "$image" > /dev/null
for _ in $(seq 1 60); do curl -sf -o /dev/null http://127.0.0.1:18082/health && break; sleep 1; done
b64() { base64 -w0 | tr '+/' '-_' | tr -d '='; }
header=$(printf '{"alg":"RS256","typ":"JWT","kid":"none"}' | b64)
claims=$(printf '{"iss":"https://accounts.google.com","sub":"x","exp":9999999999}' | b64)
answer=$(mktemp)
status=$(curl -s -o "$answer" -w '%{http_code}' -H "Authorization: Bearer $header.$claims.c2ln" http://127.0.0.1:18082/odata/Games)
echo "$status: $(cat "$answer")"
[ "$status" = 401 ] || { docker logs gm-oidc; exit 1; }
