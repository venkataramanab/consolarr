# SPDX-License-Identifier: GPL-3.0-or-later
"""Self-test for seed.py's qBittorrent login and add handling (standard library only)."""
import http.server
import os
import sys
import threading
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import seed  # noqa: E402


def serve(login, add=(200, b"Ok.")):
    """Starts a fake qBittorrent. `login` is (status, body, sets_cookie)."""

    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_POST(self):
            self.rfile.read(int(self.headers.get("Content-Length", 0)))
            if self.path.endswith("/auth/login"):
                status, body, cookie = login
            else:
                (status, body), cookie = add, False
            self.send_response(status)
            if cookie:
                self.send_header("Set-Cookie", "SID=abc123; HttpOnly; path=/")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server, f"http://127.0.0.1:{server.server_port}"


class QbitLogin(unittest.TestCase):
    def run_login(self, login):
        server, base = serve(login)
        self.addCleanup(server.shutdown)
        self.addCleanup(server.server_close)
        return seed.qbit_login(base, "admin", "hunter-two")

    def test_accepts_qbit4_ok(self):
        self.assertIsNotNone(self.run_login((200, b"Ok.", True)))

    def test_accepts_qbit5_204_empty_with_sid(self):
        self.assertIsNotNone(self.run_login((204, b"", True)))

    def test_rejects_204_without_sid(self):
        with self.assertRaises(SystemExit):
            self.run_login((204, b"", False))

    def test_rejects_200_ok_without_sid(self):
        with self.assertRaises(SystemExit):
            self.run_login((200, b"Ok.", False))

    def test_rejects_200_fails(self):
        with self.assertRaises(SystemExit):
            self.run_login((200, b"Fails.", True))

    def test_rejects_403(self):
        with self.assertRaises(SystemExit):
            self.run_login((403, b"Forbidden", True))

    def test_diagnostic_has_lengths_not_values(self):
        with self.assertRaises(SystemExit) as ctx:
            self.run_login((200, b"Fails.", False))
        msg = str(ctx.exception)
        self.assertIn("HTTP 200", msg)
        self.assertIn("user length 5", msg)
        self.assertIn("password length 10", msg)
        self.assertNotIn("hunter", msg)
        self.assertNotIn("admin", msg)


class QbitAdd(unittest.TestCase):
    def run_seed(self, add):
        server, base = serve((204, b"", True), add)
        self.addCleanup(server.shutdown)
        self.addCleanup(server.server_close)
        seed.time.sleep = lambda _s: None
        seed.seed_qbit("admin", "hunter-two", base)

    def test_accepts_ok_and_empty(self):
        self.run_seed((200, b"Ok."))
        self.run_seed((200, b""))

    def test_rejects_fails_and_errors(self):
        for answer in ((200, b"Fails."), (415, b"bad"), (204, b"")):
            with self.subTest(answer=answer), self.assertRaises(SystemExit):
                self.run_seed(answer)


if __name__ == "__main__":
    unittest.main()
