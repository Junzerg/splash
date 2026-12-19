"""Three real mounts and a synthetic cross-origin identity redirect."""
import http.client
import http.server
import pathlib
import sys
import threading

root = pathlib.Path(sys.argv[1])
ports = dict(zip(["mac", "nuc", "go-rich-2"], map(int, sys.argv[2:])))


class Issuer(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.headers.get("Cookie"):
            (root / "leak").touch()
        self.send_response(303)
        self.send_header("Location", gateway + "oidc/callback/splash")
        self.end_headers()


class Gateway(http.server.BaseHTTPRequestHandler):
    def proxy(self):
        cookie = self.headers.get("Cookie", "")
        if self.path == "/oidc/callback/splash":
            self.send_response(303)
            self.send_header("Set-Cookie", "fixture_gateway=ok; HttpOnly; Path=/; SameSite=Lax")
            self.send_header("Location", "/")
            self.end_headers()
            return
        if self.path == "/oidc/logout":
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            if self.command == "GET":
                self.end_headers()
                self.wfile.write(b'<form method="post"><button data-testid="gateway-signout">Sign out</button></form>')
                return
            self.send_header("Set-Cookie", "fixture_gateway=; Max-Age=0; Path=/")
            self.end_headers()
            self.wfile.write(b"<h1>Signed out</h1>")
            return
        if "fixture_gateway=ok" not in cookie or (root / "expired").exists():
            if self.headers.get("Sec-Fetch-Dest") == "document":
                (root / "expired").unlink(missing_ok=True)
                self.send_response(303)
                self.send_header("Location", issuer)
            else:
                self.send_response(401)
            self.end_headers()
            return
        if self.path == "/oidc/memos" and self.command == "POST":
            if cookie != "fixture_gateway=ok" or self.headers.get("Origin") != gateway[:-1]:
                self.send_error(403)
                return
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(b'{"items":[{"id":"memos/test","content":"Pick Fuji rows 8-12 on Monday. #orchard","tags":["orchard"],"visibility":"PRIVATE","updated":"2026-12-19T02:00:00Z"}],"next":""}')
            return
        if not self.path.startswith("/hosts/"):
            self.send_error(404)
            return
        mount = self.path.split("/")[2]
        if mount not in ports:
            self.send_error(404)
            return
        expected = "splash_auth_" + (root / mount / "server.token").read_text()[:12]
        if any(part.strip().startswith("splash_auth_") and part.strip().split("=")[0] != expected
               for part in cookie.split(";")):
            (root / "leak").touch()
            self.send_error(400)
            return
        connection = http.client.HTTPConnection("127.0.0.1", ports[mount], timeout=40)
        headers = {k: v for k, v in self.headers.items() if k.lower() not in ("host", "origin", "connection")}
        connection.request(self.command, self.path, self.rfile.read(int(self.headers.get("Content-Length", 0))), headers)
        response = connection.getresponse()
        self.send_response(response.status)
        for key, value in response.getheaders():
            if key.lower() not in ("transfer-encoding", "connection"):
                self.send_header(key, value)
        self.end_headers()
        self.wfile.write(response.read())
        connection.close()

    do_GET = do_HEAD = do_POST = proxy


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Gateway)
identity = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Issuer)
gateway = "http://127.0.0.1:%d/" % server.server_port
issuer = "http://localhost:%d/" % identity.server_port
threading.Thread(target=identity.serve_forever, daemon=True).start()
(root / "issuer").write_text(issuer)
(root / "gateway").write_text(gateway)
server.serve_forever()
