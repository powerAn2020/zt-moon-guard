#!/usr/bin/env python3
"""Zero-dependency HMAC-SHA256 CLI client for zt-moon-guard HTTPS API."""

import argparse
import hashlib
import hmac
import json
import os
import secrets
import ssl
import sys
import time
import urllib.error
import urllib.request


def sign_request(secret: str, method: str, path_and_query: str, body: bytes) -> dict:
    ts = str(int(time.time()))
    nonce = secrets.token_hex(16)
    body_hash = hashlib.sha256(body).hexdigest()
    canonical = f"{method.upper()}\n{path_and_query}\n{ts}\n{nonce}\n{body_hash}"
    sig = hmac.new(secret.encode("utf-8"), canonical.encode("utf-8"), hashlib.sha256).hexdigest()
    return {
        "X-ZT-Timestamp": ts,
        "X-ZT-Nonce": nonce,
        "X-ZT-Signature": sig,
    }


def main():
    parser = argparse.ArgumentParser(description="zt-moon-guard HMAC HTTPS API client")
    parser.add_argument("--url", default=os.environ.get("ZT_API_URL", ""), help="API base URL, e.g. https://203.0.113.10:8443")
    parser.add_argument("--secret", default=os.environ.get("ZT_API_SECRET", ""), help="128-hex-char HMAC secret")
    parser.add_argument("--method", default="GET", help="HTTP method (GET/POST/PUT/DELETE)")
    parser.add_argument("--path", default="/api/v1/status", help="API path with optional query string")
    parser.add_argument("--data", default="", help="JSON request body")
    parser.add_argument("--cacert", default="", help="Custom CA or self-signed certificate path")
    parser.add_argument("--insecure", action="store_true", help="Skip TLS certificate verification (testing only)")
    parser.add_argument("--timeout", type=int, default=15, help="Request timeout in seconds")
    args = parser.parse_args()

    if not args.url or not args.secret:
        parser.error("必须提供 --url 和 --secret（或设置环境变量 ZT_API_URL / ZT_API_SECRET）")

    base_url = args.url.rstrip("/")
    path = args.path if args.path.startswith("/") else "/" + args.path
    method = args.method.upper()
    body = args.data.encode("utf-8") if args.data else b""

    headers = sign_request(args.secret, method, path, body)
    if body:
        headers["Content-Type"] = "application/json; charset=utf-8"

    ctx = ssl.create_default_context()
    if args.cacert:
        ctx.load_verify_locations(cafile=args.cacert)
    if args.insecure:
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE

    req = urllib.request.Request(
        f"{base_url}{path}",
        data=body if body else None,
        headers=headers,
        method=method,
    )
    try:
        with urllib.request.urlopen(req, context=ctx, timeout=args.timeout) as resp:
            raw = resp.read().decode("utf-8", errors="replace")
            print(f"HTTP {resp.status}")
            try:
                print(json.dumps(json.loads(raw), ensure_ascii=False, indent=2))
            except json.JSONDecodeError:
                print(raw)
    except urllib.error.HTTPError as e:
        raw = e.read().decode("utf-8", errors="replace")
        print(f"HTTP {e.code}")
        print(raw)
        sys.exit(1)


if __name__ == "__main__":
    main()
