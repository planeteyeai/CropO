"""Local CORS proxy so Flutter Chrome can talk to the ngrok Django API.

Chrome cannot send `ngrok-skip-browser-warning` because django-cors-headers
does not list that name in Access-Control-Allow-Headers, so every login/offers
preflight fails. This process sits on localhost, answers OPTIONS itself, then
forwards the real request to API_BASE_URL with the ngrok skip header added.

  python local_api_proxy_server.py

Flutter web uses http://127.0.0.1:8006 automatically when API_BASE_URL is ngrok.
Phones keep calling ngrok directly.

Port 8006 is NOT the backend — it is only this Chrome helper. The real
backend is whatever API_BASE_URL says in assets/app.env (e.g. your ngrok URL).
"""

from http.client import HTTPConnection, HTTPSConnection
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
import ssl
from urllib.parse import urlsplit


def from_app_env(key):
    env_path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "assets", "app.env")
    try:
        with open(env_path, encoding="utf-8") as fh:
            for raw in fh:
                line = raw.strip()
                if not line or line.startswith("#") or "=" not in line:
                    continue
                name, value = line.split("=", 1)
                if name.strip() == key:
                    return value.strip()
    except OSError:
        return ""
    return ""


def resolve_target():
    """Re-read each request so app.env / env-var changes apply without restart."""
    return (
        os.environ.get("LOCAL_API_TARGET")
        or from_app_env("API_BASE_URL")
        or "https://dill-skillful-tag.ngrok-free.dev"
    ).rstrip("/")


HOST = os.environ.get("LOCAL_API_PROXY_HOST", "127.0.0.1")
PORT = int(os.environ.get("LOCAL_API_PROXY_PORT", "8006"))
TIMEOUT_SECONDS = float(os.environ.get("LOCAL_API_PROXY_TIMEOUT_SECONDS", "120"))
ALLOWED_METHODS = "GET, HEAD, POST, PUT, PATCH, DELETE, OPTIONS"
HOP_BY_HOP_HEADERS = {
    "connection", "keep-alive", "proxy-authenticate", "proxy-authorization",
    "te", "trailer", "transfer-encoding", "upgrade",
}
DROP_WHEN_FORWARDING = HOP_BY_HOP_HEADERS | {
    "host", "origin", "referer", "content-length", "accept-encoding",
    "sec-fetch-site", "sec-fetch-mode", "sec-fetch-dest", "sec-fetch-user",
}


class ProxyHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def _cors_headers(self):
        origin = self.headers.get("Origin")
        if origin:
            self.send_header("Access-Control-Allow-Origin", origin)
            self.send_header("Vary", "Origin")
        else:
            self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", ALLOWED_METHODS)
        requested = self.headers.get("Access-Control-Request-Headers", "").strip()
        self.send_header(
            "Access-Control-Allow-Headers",
            requested
            or "Accept, Authorization, Content-Type, X-Access-Token, ngrok-skip-browser-warning",
        )
        self.send_header("Access-Control-Max-Age", "86400")

    def _send_json(self, status, payload):
        body = json.dumps(payload).encode("utf-8")
        self.send_response(status)
        self._cors_headers()
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_OPTIONS(self):
        if not is_local_origin(self.headers.get("Origin")):
            return self._send_json(403, {"error": "Only localhost browser origins are allowed."})
        self.send_response(204)
        self._cors_headers()
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_GET(self):
        self._forward()

    def do_HEAD(self):
        self._forward()

    def do_POST(self):
        self._forward()

    def do_PUT(self):
        self._forward()

    def do_PATCH(self):
        self._forward()

    def do_DELETE(self):
        self._forward()

    def _forward(self):
        origin = self.headers.get("Origin")
        if not is_local_origin(origin):
            return self._send_json(403, {"error": "Only localhost browser origins are allowed."})

        target = resolve_target()
        parsed = urlsplit(target)
        if not parsed.hostname:
            return self._send_json(500, {"error": f"Invalid API_BASE_URL / LOCAL_API_TARGET: {target}"})

        if urlsplit(self.path).path == "/__proxy_health":
            return self._send_json(200, {"ok": True, "target": target})

        length = int(self.headers.get("Content-Length", "0") or 0)
        body = self.rfile.read(length) if length else None
        headers = {
            key: value for key, value in self.headers.items()
            if key.lower() not in DROP_WHEN_FORWARDING
        }
        headers["Host"] = parsed.netloc
        if "ngrok" in (parsed.hostname or ""):
            headers["ngrok-skip-browser-warning"] = "true"
        if body is not None:
            headers["Content-Length"] = str(len(body))

        path = self.path
        if parsed.path and parsed.path != "/":
            path = parsed.path.rstrip("/") + path

        connection = None
        try:
            if parsed.scheme == "https":
                connection = HTTPSConnection(
                    parsed.hostname,
                    parsed.port or 443,
                    timeout=TIMEOUT_SECONDS,
                    context=ssl.create_default_context(),
                )
            else:
                connection = HTTPConnection(
                    parsed.hostname,
                    parsed.port or 80,
                    timeout=TIMEOUT_SECONDS,
                )
            connection.request(self.command, path, body=body, headers=headers)
            response = connection.getresponse()
            payload = response.read()
            response_headers = {
                key: value for key, value in response.getheaders()
                if key.lower() not in HOP_BY_HOP_HEADERS
                and not key.lower().startswith("access-control-")
                and key.lower() != "content-length"
            }
            self.send_response(response.status, response.reason)
            self._cors_headers()
            for key, value in response_headers.items():
                self.send_header(key, value)
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(payload)
            print(f"{self.command} {self.path} -> {response.status} via {target}", flush=True)
        except Exception as exc:
            self._send_json(502, {
                "error": f"Could not reach the API at {target}",
                "details": str(exc),
            })
            print(f"{self.command} {self.path} -> 502 via {target} ({exc})", flush=True)
        finally:
            if connection is not None:
                try:
                    connection.close()
                except Exception:
                    pass

    def log_message(self, fmt, *args):
        print(f"{self.address_string()} {fmt % args}", flush=True)


def is_local_origin(origin):
    if not origin:
        return True
    try:
        parsed = urlsplit(origin)
        return parsed.scheme in {"http", "https"} and parsed.hostname in {
            "localhost", "127.0.0.1", "::1",
        }
    except ValueError:
        return False


if __name__ == "__main__":
    boot_target = resolve_target()
    server = ThreadingHTTPServer((HOST, PORT), ProxyHandler)
    print(f"Local API CORS proxy listening at http://{HOST}:{PORT}", flush=True)
    print(f"Forwarding requests to {boot_target}", flush=True)
    print("(Chrome only — phones call the ngrok URL directly.)", flush=True)
    server.serve_forever()
