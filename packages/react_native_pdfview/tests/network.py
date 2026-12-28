"""Drive the host Swift reader against a conditional HTTP server on loopback."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import os
import socket
import subprocess
import sys
import tempfile
import threading
import time

pdf = Path("../flutter_pdfview/example/assets/demo-text.pdf").read_bytes()


class Fixture(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.headers.get("X-PDF-Test") != "reader":
            return self.send_error(403)
        if self.path == "/reject" and self.headers.get("If-None-Match"):
            return self.send_error(403)
        if self.path == "/slow":
            time.sleep(5)
        if self.path == "/offline" and self.headers.get("If-None-Match"):
            self.connection.shutdown(socket.SHUT_RDWR)
            self.connection.close()
            return
        if self.headers.get("If-None-Match") == '"edition-1"':
            self.send_response(304)
            self.end_headers()
            return
        self.send_response(200)
        self.send_header("Content-Length", str(len(pdf)))
        self.send_header("ETag", '"edition-1"')
        if self.path == "/private":
            self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(pdf)


with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server, tempfile.TemporaryDirectory() as home:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    env = dict(os.environ, HOME=home, CFFIXED_USER_HOME=home)
    subprocess.run([sys.argv[1], "--network", f"http://127.0.0.1:{server.server_port}"],
                   check=True, env=env, timeout=30)
    server.shutdown()
