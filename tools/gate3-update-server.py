#!/usr/bin/env python3
"""Tiny local HTTP file server with Range support for Gate 3 update tests."""
import http.server
import os
import shutil
import sys

ROOT = sys.argv[1]
PORT = int(sys.argv[2])
LOGFILE = sys.argv[3]


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=ROOT, **kwargs)

    def log_message(self, fmt, *args):
        with open(LOGFILE, "a", encoding="utf-8") as f:
            f.write(fmt % args + "\n")

    def do_GET(self):
        path = self.translate_path(self.path)
        if not os.path.isfile(path):
            self.send_error(404)
            return
        rng = self.headers.get("Range")
        with open(LOGFILE, "a", encoding="utf-8") as f:
            f.write(f"GET {self.path} range={rng or '-'}\n")
        size = os.path.getsize(path)
        start = 0
        if rng and rng.startswith("bytes="):
            first = rng.split("=", 1)[1].split("-", 1)[0]
            try:
                start = int(first)
            except ValueError:
                start = 0
            if start >= size:
                self.send_response(416)
                self.send_header("Content-Range", f"bytes */{size}")
                self.end_headers()
                return
            self.send_response(206)
            self.send_header("Content-Range", f"bytes {start}-{size - 1}/{size}")
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("Content-Length", str(size - start))
            self.end_headers()
        else:
            self.send_response(200)
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("Content-Length", str(size))
            self.end_headers()
        with open(path, "rb") as f:
            f.seek(start)
            shutil.copyfileobj(f, self.wfile)


http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
