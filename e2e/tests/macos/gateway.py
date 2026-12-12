"""Two path mounts behind a synthetic, shared gateway session."""
import http.client
import http.server
import pathlib
import sys

root = pathlib.Path(sys.argv[1])
ports = dict(mac=int(sys.argv[2]), nuc=int(sys.argv[3]))


class Gateway(http.server.BaseHTTPRequestHandler):
    def proxy(self):
        mount = self.path.split("/")[2]
        cookie = self.headers.get("Cookie", "")
        if mount == "nuc" and "fixture_gateway=ok" not in cookie:
            self.send_error(403)
            return
        if mount == "nuc" and "splash_auth_" in cookie:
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
        if mount == "mac" and "fixture_gateway=ok" not in cookie:
            self.send_header("Set-Cookie", "fixture_gateway=ok; HttpOnly; Path=/; SameSite=Strict")
        self.end_headers()
        self.wfile.write(response.read())
        connection.close()

    do_GET = do_POST = proxy


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Gateway)
(root / "gateway").write_text("http://127.0.0.1:%d/" % server.server_port)
server.serve_forever()
