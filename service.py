"""Dark Factory skeleton service: stdlib-only HTTP API (offline proof)."""
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ITEMS = {}

class H(BaseHTTPRequestHandler):
    def _send(self, code, obj):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def do_GET(self):
        if self.path == "/health":
            self._send(200, {"status": "ok"})
        elif self.path == "/items":
            self._send(200, {"items": sorted(ITEMS.values(), key=lambda x: x["id"])})
        else:
            self._send(404, {"error": "not found"})
    def do_POST(self):
        if self.path != "/items":
            return self._send(404, {"error": "not found"})
        n = int(self.headers.get("Content-Length") or 0)
        try:
            data = json.loads(self.rfile.read(n) or b"{}")
        except Exception:
            return self._send(400, {"error": "bad json"})
        name = data.get("name")
        if not isinstance(name, str) or not name:
            return self._send(400, {"error": "name required"})
        item = {"id": len(ITEMS) + 1, "name": name}
        ITEMS[item["id"]] = item
        self._send(201, item)
    def log_message(self, *a):
        pass

if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", 8080), H).serve_forever()
