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
    """Starts a fake qBittorrent. `login` is (status, body, cookie): `cookie` is
    False (none), True (a `SID` cookie) or the whole `Set-Cookie` value. Once a
    cookie was set, every other request must send it back, or it gets 403."""

    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_POST(self):
            self.rfile.read(int(self.headers.get("Content-Length", 0)))
            if self.path.endswith("/auth/login"):
                status, body, cookie = login
            else:
                (status, body), cookie = add, False
                if login[2] and "=" not in (self.headers.get("Cookie") or ""):
                    status, body = 403, b"Forbidden"
            self.send_response(status)
            if cookie:
                value = "SID=abc123; HttpOnly; path=/" if cookie is True else cookie
                self.send_header("Set-Cookie", value)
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

    def test_accepts_qbit5_port_named_session_cookie(self):
        cookie = "QBT_SID_8080=abc123; HttpOnly; SameSite=Strict; path=/"
        self.assertIsNotNone(self.run_login((204, b"", cookie)))

    def test_rejects_a_cookie_that_is_not_the_session(self):
        with self.assertRaises(SystemExit):
            self.run_login((204, b"", "tracking=abc123; path=/"))

    def test_rejects_no_cookie_at_all(self):
        with self.assertRaises(SystemExit):
            self.run_login((200, b"Ok.", False))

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

    def test_sends_the_port_named_cookie_on_later_requests(self):
        server, base = serve((204, b"", "QBT_SID_8080=abc123; HttpOnly; path=/"))
        self.addCleanup(server.shutdown)
        self.addCleanup(server.server_close)
        seed.time.sleep = lambda _s: None
        seed.seed_qbit("admin", "hunter-two", base)  # 403 without the cookie

    def test_sends_a_secure_cookie_over_plain_http(self):
        # A `Secure` cookie is stored but, by default, never sent over http.
        cookie = "QBT_SID_8080=abc123; Secure; HttpOnly; path=/"
        server, base = serve((204, b"", cookie))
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

    def test_accepts_the_qbit51_json_answer(self):
        ok = b'{"success_count":1,"failure_count":0,"pending_count":0,"added_torrent_ids":["x"]}'
        pending = b'{"success_count":0,"failure_count":0,"pending_count":1,"added_torrent_ids":[]}'
        for body in (ok, pending, b'{"failure_count":0,"added_torrent_ids":[]}'):
            with self.subTest(body=body):
                self.run_seed((200, body))

    def test_rejects_the_qbit51_json_failure(self):
        failed = b'{"success_count":0,"failure_count":1,"pending_count":0,"added_torrent_ids":[]}'
        partial = b'{"success_count":1,"failure_count":2,"added_torrent_ids":["x"]}'
        for body in (failed, partial, b"{}", b'{"added_torrent_ids":[]}'):
            with self.subTest(body=body), self.assertRaises(SystemExit):
                self.run_seed((200, body))

    def test_rejects_malformed_or_oversized_json(self):
        big = b'{"failure_count":0,"pad":"' + b"x" * 70000 + b'"}'
        bodies = (b'{"added_torrent_ids":[', b"[]", b'{"failure_count":"0"}',
                  b'{"failure_count":true}', b'{"failure_count":-1}', big)
        for body in bodies:
            with self.subTest(body=body[:40]), self.assertRaises(SystemExit):
                self.run_seed((200, body))

    def test_add_diagnostic_keeps_the_body_cap_and_no_credentials(self):
        body = b'{"failure_count":1,"added_torrent_ids":["' + b"y" * 200 + b'"]}'
        with self.assertRaises(SystemExit) as raised:
            self.run_seed((200, body))
        message = str(raised.exception)
        self.assertIn("password length 10", message)
        self.assertNotIn("hunter-two", message)
        self.assertNotIn("y" * 100, message)


if __name__ == "__main__":
    unittest.main()
