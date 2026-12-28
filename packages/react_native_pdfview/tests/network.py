"""Run the real URLSession reader against two origins with isolated cache storage."""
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
errors = []
race = []
replacements = []
delayed = []
revoked = []
counting = threading.Lock()
switched = []
cut = {"/cut": 0, "/denied": 0}
pending = []
release = threading.Event()
pending_started = threading.Event()
pending_released = threading.Event()


class Server(ThreadingHTTPServer):
    request_queue_size = 128


class Fixture(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def redirect(self, host, path):
        self.send_response(302)
        self.send_header("Location", host + path)
        self.end_headers()

    def do_GET(self):
        tag = self.headers.get("If-None-Match")
        if self.path in ("/release", "/release-pending", "/pending-started"):
            if self.path == "/pending-started":
                pending_started.wait(10)
            else:
                (release if self.path == "/release" else pending_released).set()
            self.send_response(204)
            self.end_headers()
            return
        if self.path in ("/foreign", "/back", "/foreign304"):
            for name in ("X-PDF-Test", "Authorization", "If-None-Match", "If-Modified-Since", "Cookie"):
                if self.headers.get(name):
                    errors.append((self.path, name))
            if self.path == "/foreign":
                return self.redirect(origin, "/back")
            if self.path == "/foreign304":
                self.send_response(304)
                self.end_headers()
                return
        elif self.headers.get("X-PDF-Test") != "reader":
            return self.send_error(403)
        if self.path == "/delayed":
            with counting:
                delayed.append(tag)
                number = len(delayed)
            if number == 2:
                if not release.wait(10):
                    return self.send_error(500)
                self.send_response(304)
                self.end_headers()
                return
            self.send_response(200)
            self.send_header("ETag", '"unchanged"')
            self.end_headers()
            self.wfile.write(str(number).encode())
            return
        if self.path == "/pending":
            pending.append(tag)
            number = len(pending)
            if number == 1:
                pending_started.set()
                if not pending_released.wait(10):
                    return self.send_error(500)
            if number > 2:
                self.connection.shutdown(socket.SHUT_RDWR)
                return
            self.send_response(200)
            self.send_header("Cache-Control", "no-store" if number == 2 else "private")
            self.end_headers()
            self.wfile.write(str(number).encode())
            return
        if self.path in cut:
            cut[self.path] += 1
            interrupted = cut[self.path] > 1
            self.send_response(403 if interrupted and self.path == "/denied" else 200)
            self.send_header("Content-Length", str(len(pdf)))
            if interrupted and self.path == "/cut":
                self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(pdf[:len(pdf) // 2] if interrupted else pdf)
            self.wfile.flush()
            if interrupted:
                self.connection.shutdown(socket.SHUT_RDWR)
            return
        if self.path == "/replace":
            replacements.append(tag)
            if len(replacements) == 3 and tag == '"one"':
                self.send_response(304)
                self.end_headers()
                return
            value = ["one", "two", "three"][len(replacements) - 1]
            self.send_response(200)
            self.send_header("ETag", f'"{value}"')
            self.end_headers()
            self.wfile.write(value.encode())
            return
        if self.path in ("/same", "/switch"):
            if tag or self.headers.get("If-Modified-Since"):
                errors.append((self.path, "validators for a different URL"))
            if self.path == "/switch":
                switched.append(tag)
                if len(switched) > 1:
                    self.send_response(304)
                    self.end_headers()
                    return
            return self.redirect(origin, "/normal")
        if self.path == "/bounce" and tag:
            return self.redirect(other, "/foreign")
        if self.path == "/cross" and tag:
            return self.redirect(other, "/foreign304")
        if self.path == "/reject" and tag:
            return self.send_error(403)
        if self.path == "/slow":
            time.sleep(5)
        if self.path == "/revoked":
            revoked.append(tag)
        if self.path == "/offline" and tag or self.path == "/revoked" and len(revoked) > 2:
            self.connection.shutdown(socket.SHUT_RDWR)
            self.connection.close()
            return
        if self.path == "/race":
            race.append(tag)
        elif tag == '"edition-1"' and self.path != "/revoked":
            self.send_response(304)
            if self.path == "/forget":
                self.send_header("Cache-Control", "private")
                self.send_header("Cache-Control", "No-Store")
            self.end_headers()
            return
        self.send_response(200)
        self.send_header("Content-Length", str(len(pdf)))
        self.send_header("ETag", '"edition-1"')
        self.send_header("Last-Modified", "Wed, 21 Oct 2015 07:28:00 GMT")
        if self.path == "/private" or self.path == "/revoked" and len(revoked) == 2:
            self.send_header("Cache-Control", "no-store")
            self.send_header("Cache-Control", "private")
        self.end_headers()
        try:
            self.wfile.write(pdf)
        except (BrokenPipeError, ConnectionResetError):
            pass


with Server(("127.0.0.1", 0), Fixture) as a, Server(("127.0.0.1", 0), Fixture) as b, tempfile.TemporaryDirectory() as home:
    origin = f"http://127.0.0.1:{a.server_port}"
    other = f"http://127.0.0.1:{b.server_port}"
    for server in (a, b):
        threading.Thread(target=server.serve_forever, daemon=True).start()
    env = dict(os.environ, HOME=home, CFFIXED_USER_HOME=home)
    subprocess.run([sys.argv[1], "--network", origin], check=True, env=env, timeout=90)
    assert not errors, errors
    assert delayed == [None, '"unchanged"', '"unchanged"', None], delayed
    assert len(race) == 121 and race[1:].count('"edition-1"') == 120, (len(race), race.count(None))
    print("All 120 concurrent opens sent the validator. No cross-origin headers.")
    a.shutdown()
    b.shutdown()
