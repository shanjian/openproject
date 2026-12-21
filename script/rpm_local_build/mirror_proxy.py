#!/usr/bin/env python3
"""Caching registry mirror inside the packaging sandbox (script/build_rpm_local.sh).

Serves http://127.0.0.1:$PKGR_MIRROR_PORT/<name>/<path> from the upstream registry <name> and keeps
every answer under $PKGR_MIRROR_CACHE/registry. When the upstream cannot be reached (no network in
an offline sandbox, outage of the registry) it answers from that cache; files that never change
(.tgz, .gem, .crate) are served from the cache first.

  npm       -> https://registry.npmjs.org
  rubygems  -> https://rubygems.org

Only GET is supported. The packages stay verified by the integrity hashes of the lock files.
"""
import hashlib
import http.server
import json
import os
import socketserver
import sys
import urllib.error
import urllib.request

UPSTREAMS = {
    "npm": "https://registry.npmjs.org",
    "rubygems": "https://rubygems.org",
}
IMMUTABLE = (".tgz", ".gem", ".crate")
CACHE = os.path.join(os.environ.get("PKGR_MIRROR_CACHE", "/pkgr/mirror"), "registry")
PORT = int(os.environ.get("PKGR_MIRROR_PORT", "4873"))
TIMEOUT = float(os.environ.get("PKGR_MIRROR_TIMEOUT", "20"))
FORCE_OFFLINE = os.environ.get("PKGR_OFFLINE") == "1"


def cache_path(name, path, accept):
    key = hashlib.sha256(f"{path}\n{accept}".encode()).hexdigest()
    folder = os.path.join(CACHE, name, key[:2])
    return os.path.join(folder, key)


def read_cache(base):
    try:
        with open(base + ".meta") as meta, open(base + ".body", "rb") as body:
            return json.load(meta), body.read()
    except (OSError, ValueError):
        return None


def write_cache(base, meta, body):
    os.makedirs(os.path.dirname(base), exist_ok=True)
    tmp = base + ".tmp"
    with open(tmp, "wb") as f:
        f.write(body)
    os.replace(tmp, base + ".body")
    with open(base + ".meta", "w") as f:
        json.dump(meta, f)


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        if os.environ.get("PKGR_MIRROR_VERBOSE"):
            sys.stderr.write("mirror: " + fmt % args + "\n")

    def reply(self, status, body=b"", content_type="application/octet-stream"):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def do_HEAD(self):
        self.do_GET()

    def do_GET(self):
        parts = self.path.lstrip("/").split("/", 1)
        name = parts[0]
        rest = parts[1] if len(parts) > 1 else ""
        if name not in UPSTREAMS:
            return self.reply(404, b"unknown mirror\n")
        accept = self.headers.get("Accept", "")
        base = cache_path(name, rest, accept)
        cached = read_cache(base)

        if cached and rest.split("?")[0].endswith(IMMUTABLE):
            return self.reply(200, cached[1], cached[0].get("content-type", "application/octet-stream"))

        if not FORCE_OFFLINE:
            request = urllib.request.Request(
                f"{UPSTREAMS[name]}/{rest}",
                headers={"Accept": accept or "*/*", "User-Agent": "pkgr-local-mirror"},
            )
            try:
                with urllib.request.urlopen(request, timeout=TIMEOUT) as response:
                    body = response.read()
                    content_type = response.headers.get("Content-Type", "application/octet-stream")
                write_cache(base, {"content-type": content_type}, body)
                return self.reply(200, body, content_type)
            except urllib.error.HTTPError as error:
                if error.code in (404, 410):  # the registry answered: do not hide it behind the cache
                    return self.reply(error.code, error.read() or b"not found\n", error.headers.get("Content-Type", "text/plain"))
            except (urllib.error.URLError, OSError):
                pass  # unreachable: fall back to the cache

        if cached:
            return self.reply(200, cached[1], cached[0].get("content-type", "application/octet-stream"))
        return self.reply(504, f"offline and not in the mirror cache: {name}/{rest}\n".encode(), "text/plain")


class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


if __name__ == "__main__":
    os.makedirs(CACHE, exist_ok=True)
    Server(("127.0.0.1", PORT), Handler).serve_forever()
