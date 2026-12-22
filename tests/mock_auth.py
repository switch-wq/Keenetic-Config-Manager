"""One local HTTP exchange per test. No real credentials, DNS or external services."""
import base64
import hashlib
import json
import subprocess
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

case, helper = sys.argv[1:]
LOGIN = "pcmt-fixture"
PASSWORD = "fixture-only"
SALT = "MDEyMzQ1Njc4OWFiY2RlZg=="
SUFFIX = "EBESExQVFhcYGRobHB0eHw=="
LEGACY = {"X-NDM-Realm": "test", "X-NDM-Challenge": "abc"}
COOKIE = {"Set-Cookie": "sid=fixture; Path=/; HttpOnly"}


def encode(obj):
    return base64.b64encode(json.dumps(obj).encode()).decode()


def reply(nonce):
    message = (f"login1={LOGIN},nonce1={nonce};iter2=2,memcost2=8,"
               f"nonce2={nonce}{SUFFIX},salt2={SALT};login3={LOGIN},nonce3={nonce}{SUFFIX}")
    data = dict(password=PASSWORD, salt=SALT, iterations=2, memoryKiB=8, authMessage=message)
    return json.loads(subprocess.check_output([helper], input=(encode(data) + "\n").encode(), timeout=5))


class Router(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def respond(self, code, next_step=None, headers=None, body=b""):
        self.server.step = next_step
        self.send_response(code)
        for name, value in (headers or {}).items():
            self.send_header(name, value)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        step = self.server.step
        if step == "start":
            assert self.path == "/auth"
            if case == "redirect":
                return self.respond(302, headers={"Location": "/login?token=DO_NOT_LEAK"})
            if case == "html":
                return self.respond(200, "version", COOKIE, b"<html>login</html>")
            if case == "no-challenge":
                return self.respond(401)
            if case.startswith("legacy"):
                return self.respond(401, "legacy", LEGACY)
            if case.startswith("rci"):
                return self.respond(200, "version", COOKIE)
            # The legacy offer must not be used when an NDW4 exchange fails.
            endpoint = f"//127.0.0.1:{self.server.server_port}/invalid" if case == "bad-endpoint" else "/ndw"
            offer = f'Basic realm="test", x-ndw4-interactive endpoint="{endpoint}"'
            headers = dict(LEGACY, **{"WWW-Authenticate": offer})
            return self.respond(401, None if case == "bad-endpoint" else "nonce", headers)
        assert self.headers.get("Cookie") == "sid=fixture"
        if step == "verify":
            assert self.path == "/auth"
            if case == "session-denied":
                return self.respond(401)
            return self.respond(200, "version")
        assert step == "version" and self.path == "/rci/show/version"
        if case == "rci-denied":
            return self.respond(403)
        if case == "rci-redirect":
            return self.respond(307, headers={"Location": "/login?token=DO_NOT_LEAK"})
        if case == "html":
            return self.respond(200, body=b"<html>login</html>")
        if case == "rci-empty":
            return self.respond(200, body=b"{}")
        return self.respond(200, body=b'{"release":"5.2-test"}')

    def do_POST(self):
        step = self.server.step
        data = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        assert data["login"] == LOGIN
        if step == "legacy":
            assert self.path == "/auth"
            inner = hashlib.md5(f"{LOGIN}:test:{PASSWORD}".encode()).hexdigest()
            digest = hashlib.sha256(("abc" + inner).encode()).hexdigest()
            assert data == {"login": LOGIN, "password": digest}
            if case == "legacy-denied":
                return self.respond(401)
            return self.respond(200, "version", COOKIE)
        assert self.path == "/ndw"
        if step == "nonce":
            assert set(data) == {"login", "nonce"}
            nonce = data["nonce"]
            assert len(base64.b64decode(nonce, validate=True)) == 16
            self.server.nonce = nonce
            if case == "bad-header":
                return self.respond(401, headers={"X-NDM-Data": "not-base64!"})
            if case == "ndw-redirect":
                return self.respond(307, headers={"Location": "/login?token=DO_NOT_LEAK"})
            challenge = dict(nonce=nonce + SUFFIX, salt=SALT, iter=2, memcost=8)
            if case == "bad-nonce":
                challenge["nonce"] = SUFFIX + nonce
            if case == "bad-cost":
                challenge["memcost"] = 262145
            next_step = None if case in ("bad-cost", "bad-nonce") else "proof"
            return self.respond(401, next_step, {"X-NDM-Data": encode(challenge)})
        assert data["nonce"] == self.server.nonce + SUFFIX
        if step == "proof":
            result = reply(self.server.nonce)
            assert set(data) == {"login", "nonce", "proof"} and data["proof"] == result["proof"]
            self.server.proof = result["signatureProof"]
            signature = result["serverSignature"]
            if case == "wrong-signature":
                signature = ("A" if signature[0] != "A" else "B") + signature[1:]
            next_step = None if case == "wrong-signature" else "final"
            return self.respond(200, next_step, {"X-NDM-Data": encode({"signature": signature})})
        assert step == "final" and set(data) == {"login", "nonce", "signature-proof"}
        assert data["signature-proof"] == self.server.proof
        if case == "ndw-denied":
            return self.respond(403)
        return self.respond(200, "verify", COOKIE)


with HTTPServer(("127.0.0.1", 0), Router) as server:
    server.step = "start"
    server.timeout = 10
    print(server.server_port, flush=True)
    while server.step:
        previous = server.step
        server.handle_request()
        if previous == server.step:
            raise RuntimeError(f"Missing or invalid request at step {previous}")
