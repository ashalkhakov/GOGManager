#!/usr/bin/env python3
# A stand-in for Keycloak, for the checks: one realm's OpenID Connect
# discovery, the device flow (every code approved at once), refresh
# tokens, and the keys its RS256 access tokens are signed with. Its access
# tokens last FAKE_OIDC_LIFETIME seconds (20), so a check outlives them and
# sees the app refresh them, as Keycloak's (5 minutes) are.
#
#   python3 Tests/fake-oidc.py <port> <dir>
#
# The issuer is http://127.0.0.1:<port>/realms/home, the audience
# gogmanager. <dir> is unused (kept for the callers). The RSA key and the
# signatures are Python's own (no openssl, nor a package), for the checks only.
#
# This is free and unencumbered software released into the public domain.
import base64
import hashlib
import json
import os
import secrets
import sys
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

port = int(sys.argv[1])
work = sys.argv[2]
lifetime = int(os.environ.get("FAKE_OIDC_LIFETIME", "20"))
issuer = "http://127.0.0.1:%d/realms/home" % port


def probable_prime(bits):
    small = [p for p in range(3, 2000, 2) if all(p % q for q in range(3, int(p ** 0.5) + 1, 2))]
    while True:
        n = secrets.randbits(bits) | (1 << (bits - 1)) | (1 << (bits - 2)) | 1
        if any(n % p == 0 for p in small):
            continue
        d, r = n - 1, 0
        while d % 2 == 0:
            d, r = d // 2, r + 1
        for _ in range(24):
            x = pow(secrets.randbelow(n - 3) + 2, d, n)
            if x in (1, n - 1):
                continue
            for _ in range(r - 1):
                x = pow(x, 2, n)
                if x == n - 1:
                    break
            else:
                break
        else:
            return n


E = 65537
while True:
    P, Q = probable_prime(1024), probable_prime(1024)
    phi = (P - 1) * (Q - 1)
    if P != Q and phi % E:
        break
N = P * Q
D = pow(E, -1, phi)
SIZE = (N.bit_length() + 7) // 8


def sign(data):
    # RS256: PKCS#1 v1.5 over SHA-256
    info = bytes.fromhex("3031300d060960864801650304020105000420") + hashlib.sha256(data).digest()
    block = b"\x00\x01" + b"\xff" * (SIZE - len(info) - 3) + b"\x00" + info
    return pow(int.from_bytes(block, "big"), D, N).to_bytes(SIZE, "big")


def b64(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


keys = {"keys": [{"kty": "RSA", "kid": "k1", "use": "sig", "alg": "RS256", "n": b64(N.to_bytes(SIZE, "big")), "e": "AQAB"}]}
issued = {"access": 0, "refresh": 0}


def token():
    now = int(time.time())
    head = b64(json.dumps({"alg": "RS256", "kid": "k1", "typ": "JWT"}).encode())
    body = b64(json.dumps({"iss": issuer, "aud": "gogmanager", "azp": "gogmanager", "sub": "fake-user", "preferred_username": "tester",
                           "iat": now, "exp": now + lifetime, "scope": "openid profile offline_access"}).encode())
    signed = sign((head + "." + body).encode())
    issued["access"] += 1
    return {"access_token": head + "." + body + "." + b64(signed), "token_type": "Bearer", "expires_in": lifetime,
            "refresh_token": "refresh-%d" % issued["access"], "refresh_expires_in": 0, "scope": "openid profile offline_access"}


class Handler(BaseHTTPRequestHandler):
    def reply(self, status, value):
        data = json.dumps(value).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        path = urllib.parse.urlparse(self.path).path
        if path == "/realms/home/.well-known/openid-configuration":
            base = issuer + "/protocol/openid-connect"
            self.reply(200, {"issuer": issuer, "token_endpoint": base + "/token", "device_authorization_endpoint": base + "/auth/device",
                             "jwks_uri": base + "/certs", "authorization_endpoint": base + "/auth",
                             "grant_types_supported": ["refresh_token", "urn:ietf:params:oauth:grant-type:device_code"]})
        elif path == "/realms/home/protocol/openid-connect/certs":
            self.reply(200, keys)
        elif path == "/stats":
            self.reply(200, issued)
        else:
            self.reply(404, {"error": "not_found"})

    def do_POST(self):
        path = urllib.parse.urlparse(self.path).path
        form = urllib.parse.parse_qs(self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode())
        field = lambda name: (form.get(name) or [""])[0]
        if field("client_id") != "gogmanager":
            self.reply(401, {"error": "unauthorized_client"})
        elif path == "/realms/home/protocol/openid-connect/auth/device":
            self.reply(200, {"device_code": "device-1", "user_code": "ABCD-EFGH", "verification_uri": issuer + "/device",
                             "verification_uri_complete": issuer + "/device?user_code=ABCD-EFGH", "expires_in": 600, "interval": 1})
        elif path == "/realms/home/protocol/openid-connect/token":
            grant = field("grant_type")
            if grant == "refresh_token":
                issued["refresh"] += 1
            elif grant != "urn:ietf:params:oauth:grant-type:device_code":
                return self.reply(400, {"error": "unsupported_grant_type"})
            self.reply(200, token())
        else:
            self.reply(404, {"error": "not_found"})

    def log_message(self, *args):
        pass


ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
