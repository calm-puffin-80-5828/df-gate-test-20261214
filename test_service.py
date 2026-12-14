import json, threading, unittest, urllib.request
from http.server import ThreadingHTTPServer
import service

class T(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.srv = ThreadingHTTPServer(("127.0.0.1", 0), service.H)
        cls.port = cls.srv.server_address[1]
        threading.Thread(target=cls.srv.serve_forever, daemon=True).start()
    @classmethod
    def tearDownClass(cls):
        cls.srv.shutdown()
    def _get(self, p):
        with urllib.request.urlopen(f"http://127.0.0.1:{self.port}{p}") as r:
            return r.status, json.loads(r.read())
    def test_health(self):
        self.assertEqual(self._get("/health"), (200, {"status": "ok"}))
    def test_create_and_list(self):
        req = urllib.request.Request(f"http://127.0.0.1:{self.port}/items",
            data=json.dumps({"name": "a"}).encode(), method="POST",
            headers={"Content-Type": "application/json"})
        with urllib.request.urlopen(req) as r:
            self.assertEqual(r.status, 201)
        code, body = self._get("/items")
        self.assertEqual(code, 200)
        self.assertTrue(any(i["name"] == "a" for i in body["items"]))
    def test_bad_json(self):
        req = urllib.request.Request(f"http://127.0.0.1:{self.port}/items",
            data=b"{bad", method="POST", headers={"Content-Type": "application/json"})
        try:
            urllib.request.urlopen(req); self.fail("expected 400")
        except urllib.error.HTTPError as e:
            self.assertEqual(e.code, 400)

if __name__ == "__main__":
    unittest.main()
