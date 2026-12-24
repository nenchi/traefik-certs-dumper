#!/bin/bash
# Release gate: runs the image exactly like the NAS (traefik repo, services/traefik-certs-dumper.yml):
# same entrypoint (jq waits for certificates, then `file --version v3 --watch`), network none, and checks
#   1. certs/<domain>.crt, private/<domain>.key, private/letsencrypt.key = the input, byte for byte
#   2. --watch: a renewed certificate in letsencrypt.json is dumped again
#   3. the jq wait: no certificates yet → nothing dumped, still running
#   4. pgrep (the NAS healthcheck) finds the process
#   5. --post-hook chown 1000:1000 (Authentik reads the keys as uid 1000) runs after the first dump and a renewal
set -u
IMG=$1
T=$(mktemp -d); C=tcd-smoke; DOMAIN=smoke.example.com
fail() { echo "FAIL: $*"; docker logs "$C" 2>&1 | tail -20; docker rm -f "$C" >/dev/null 2>&1; exit 1; }
b64() { base64 -w0 "$1"; }

mkcert() {  # $1 = output prefix, $2 = CN
  openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj "/CN=$2" -keyout "$1.key" -out "$1.crt" 2>/dev/null
}
# Account without "KeyType": Traefik >= 3.7.10 drops it from acme.json (lego v5); certs-dumper < 2.11.4
# panicked on that (upstream issue #246)
mkjson() {  # $1 = cert prefix ("" = no certificates yet)
  local certs="[]"
  [ -n "$1" ] && certs="[{\"domain\":{\"main\":\"$DOMAIN\"},\"certificate\":\"$(b64 "$1.crt")\",\"key\":\"$(b64 "$1.key")\",\"Store\":\"default\"}]"
  cat > "$T/data/letsencrypt.json.tmp" <<J
{"letsencrypt":{"Account":{"Email":"smoke@example.com","Registration":{"body":{"status":"valid"},"uri":"https://acme.test/acct/1"},
 "PrivateKey":"$(b64 "$T/account.der")"},"Certificates":$certs}}
J
  mv "$T/data/letsencrypt.json.tmp" "$T/data/letsencrypt.json"   # atomic, like Traefik
}

mkdir -p "$T/data"; chmod 777 "$T/data"
openssl genrsa -traditional 2048 2>/dev/null | openssl rsa -outform DER -out "$T/account.der" 2>/dev/null
mkcert "$T/c1" "$DOMAIN"; mkcert "$T/c2" "$DOMAIN"
mkjson ""   # 3: no certificates yet

docker run -d --name "$C" --network none -v "$T/data:/data" --entrypoint sh "$IMG" -c \
  'while ! [ -e /data/letsencrypt.json ] || ! [ $(jq ".[] | .Certificates | length" /data/letsencrypt.json | jq -s "add") != 0 ]; do sleep 1; done && traefik-certs-dumper file --version v3 --watch --source /data/letsencrypt.json --dest /data/certs --post-hook "chown -R 1000:1000 /data/certs"' \
  >/dev/null || fail "container did not start"
sleep 3
[ ! -e "$T/data/certs" ] && [ "$(docker inspect -f '{{.State.Running}}' "$C")" = true ] || fail "dumped or stopped before any certificate existed"
echo "OK: waits while letsencrypt.json has no certificates"

mkjson "$T/c1"   # 1
# keys are written 0600 by root inside the container: read them through the container
in_c() { docker exec "$C" cat "/data/certs/$1" 2>/dev/null; }
acct_ok() { in_c private/letsencrypt.key | openssl rsa -inform PEM -outform DER 2>/dev/null | cmp -s - "$T/account.der"; }
dumped() {  # $1 = cert prefix: cert + key (+ account key) all written (the dumper writes them one after another)
  in_c "certs/$DOMAIN.crt" | cmp -s - "$1.crt" && in_c "private/$DOMAIN.key" | cmp -s - "$1.key" && acct_ok
}
for _ in $(seq 1 30); do dumped "$T/c1" && break; sleep 1; done
in_c "certs/$DOMAIN.crt" | cmp -s - "$T/c1.crt" || fail "certs/$DOMAIN.crt differs from the input"
in_c "private/$DOMAIN.key" | cmp -s - "$T/c1.key" || fail "private/$DOMAIN.key differs from the input"
acct_ok || fail "private/letsencrypt.key is not the account key"
echo "OK: certificate, key and account key dumped byte for byte"
owned() { [ "$(docker exec "$C" stat -c %u:%g /data/certs/certs/$DOMAIN.crt /data/certs/private/$DOMAIN.key /data/certs/private/letsencrypt.key | sort -u)" = 1000:1000 ]; }
for _ in $(seq 1 10); do owned && break; sleep 1; done
owned || fail "post-hook: files not owned by 1000:1000 after the first dump"
echo "OK: post-hook chown after the first dump"

mkjson "$T/c2"   # 2: renewal
for _ in $(seq 1 30); do dumped "$T/c2" && break; sleep 1; done
in_c "certs/$DOMAIN.crt" | cmp -s - "$T/c2.crt" || fail "--watch did not dump the renewed certificate"
in_c "private/$DOMAIN.key" | cmp -s - "$T/c2.key" || fail "--watch: renewed key not dumped"
echo "OK: --watch dumps a renewed certificate"
for _ in $(seq 1 10); do owned && break; sleep 1; done
owned || fail "post-hook: files not owned by 1000:1000 after the renewal"
echo "OK: post-hook chown after the renewal"

docker exec "$C" pgrep -f traefik-certs-dumper >/dev/null || fail "pgrep (NAS healthcheck) does not find the process"
echo "OK: healthcheck command"
V=$(sed -n 's/^ARG UPSTREAM_VERSION=//p' Dockerfile)
docker exec "$C" traefik-certs-dumper version 2>&1 | grep -q "version *: *$V" || fail "binary does not report version $V"
echo "OK: binary reports $V"

docker rm -f "$C" >/dev/null; docker run --rm -v "$T:/t" alpine:3.25 rm -rf /t/data; rm -rf "$T"
echo "All smoke tests passed"
