#!/usr/bin/env python3
"""Backend sederhana webapp: listen di 127.0.0.1:APP_PORT.

Gabungkan dengan route lama Anda di fungsi route().
"""
import logging
import os
import socket
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HOST = os.environ.get("APP_HOST", "127.0.0.1")
PORT = int(os.environ.get("APP_PORT", "8000"))
DB_HOST = os.environ.get("DB_HOST", "127.0.0.1")
DB_PORT = int(os.environ.get("DB_PORT", "3306"))

logging.basicConfig(
    stream=sys.stderr,
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(message)s",
)
log = logging.getLogger("webapp")

FRIENDLY_503 = (
    "Layanan sedang dalam pemulihan. "
    "Silakan coba lagi dalam beberapa saat.\n"
)


def check_database():
    """Lempar exception jika port database tidak bisa dihubungi."""
    with socket.create_connection((DB_HOST, DB_PORT), timeout=2):
        pass


class Handler(BaseHTTPRequestHandler):
    server_version = "webapp"
    sys_version = ""

    def _send(self, status, body, ctype="text/plain; charset=utf-8"):
        data = body.encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Connection", "close")
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(data)

    def route(self):
        path = self.path.split("?", 1)[0]
        if path == "/health":
            check_database()  # exception -> 503 ramah di do_GET
            self._send(200, "OK")
        elif path == "/":
            self._send(200, "Webapp berjalan.\n")
        else:
            self._send(404, "Halaman tidak ditemukan.\n")

    def do_GET(self):  # noqa: N802
        try:
            self.route()
        except Exception:  # pylint: disable=broad-except
            log.exception("Terjadi kesalahan saat memproses %s", self.path)
            try:
                self._send(503, FRIENDLY_503)
            except Exception:  # pylint: disable=broad-except
                log.exception("Gagal mengirim respons 503")

    do_HEAD = do_GET

    def log_message(self, fmt, *args):
        log.info("%s - %s", self.address_string(), fmt % args)


class WebServer(ThreadingHTTPServer):
    """Backlog besar agar 100 koneksi serentak tidak ditolak/terlambat (default hanya 5)."""

    request_queue_size = 128
    daemon_threads = True


def main():
    server = WebServer((HOST, PORT), Handler)
    log.info("Webapp listen di %s:%s", HOST, PORT)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        log.info("Dihentikan")
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
