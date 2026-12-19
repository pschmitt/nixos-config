import time
import unittest
import http.client
import threading
from http.server import ThreadingHTTPServer
from unittest.mock import patch

from authlib.jose import JsonWebKey, jwt
from joserfc.errors import JoseError

from server import Handler, OfficeAuth


class Response:
    def __init__(self, value):
        self.value = value

    def raise_for_status(self):
        pass

    def json(self):
        return self.value


class AuthTests(unittest.TestCase):
    def setUp(self):
        self.auth = OfficeAuth("https://issuer.example", ["office.example"], "office-users")
        self.key = JsonWebKey.generate_key("EC", "P-256", is_private=True, options={"kid": "test"})
        self.metadata = {"issuer": self.auth.issuer, "authorization_endpoint": "https://issuer.example/authorize",
                         "token_endpoint": "https://issuer.example/token", "jwks_uri": "https://issuer.example/keys",
                         "userinfo_endpoint": "https://issuer.example/userinfo"}

    def test_callback_validates_identity_and_group(self):
        auth = self.auth
        key = self.key
        metadata = self.metadata
        group = ["office-users"]
        nonce = [""]
        claim_overrides = {}

        class Client:
            def create_authorization_url(self, url, **kwargs):
                nonce[0] = kwargs["nonce"]
                return url, kwargs["state"]

            def fetch_token(self, _url, **kwargs):
                self.assert_verifier = kwargs["code_verifier"]
                now = int(time.time())
                claims = {
                    "iss": auth.issuer, "sub": "person", "aud": "print-scan-web",
                    "iat": now, "exp": now + 300, "nonce": nonce[0],
                }
                claims.update(claim_overrides)
                encoded = jwt.encode({"alg": "ES256", "kid": "test"}, claims, key)
                return {"id_token": encoded.decode(), "access_token": "test-access-token"}

            def get(self, _url, **_kwargs):
                return Response({"sub": "person", "preferred_username": "person", "groups": group})

        def get(url, **_kwargs):
            return Response(metadata if url.endswith("openid-configuration") else {"keys": [key.as_dict()]})

        with patch.object(auth, "client", return_value=Client()), patch("server.requests.get", side_effect=get):
            state, _ = auth.login("office.example")
            with self.assertRaises(ValueError):
                auth.callback("office.example", state, "wrong-cookie", "code")
            session = auth.callback("office.example", state, state, "code")
            self.assertEqual(auth.user(session), "person")
            with self.assertRaises(ValueError):
                auth.callback("office.example", state, state, "code")
            for name, value in [("aud", "another-client"), ("iss", "https://wrong.example"), ("nonce", "wrong")]:
                claim_overrides[name] = value
                if name == "aud":
                    claim_overrides["azp"] = "print-scan-web"
                state, _ = auth.login("office.example")
                with self.assertRaises(JoseError, msg=name):
                    auth.callback("office.example", state, state, "code")
                claim_overrides.clear()
            group.clear()
            state, _ = auth.login("office.example")
            with self.assertRaises(ValueError):
                auth.callback("office.example", state, state, "code")

    def test_rejects_unregistered_redirect_host(self):
        with self.assertRaises(ValueError):
            self.auth.login("attacker.example")

    def test_expired_session_is_rejected(self):
        self.auth.sessions["session"] = (time.time() - 1, "person")
        self.assertEqual(self.auth.user("session"), "")

    def test_http_rejects_unauthenticated_and_spoofed_requests(self):
        server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        server.auth = self.auth
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)

        def request(method, path, host="office.example", anonymous=False):
            headers = {"Host": host, "X-Office-User": "person"}
            if anonymous:
                headers["X-Office-Anonymous"] = "1"
            conn = http.client.HTTPConnection("127.0.0.1", server.server_port, timeout=5)
            conn.request(method, path, headers=headers)
            response = conn.getresponse()
            status, location = response.status, response.getheader("Location")
            response.read()
            conn.close()
            return status, location

        self.assertEqual(request("GET", "/"), (302, "/login"))
        self.assertEqual(request("GET", "/api/inbox")[0], 401)
        self.assertEqual(request("POST", "/api/scan/pdf")[0], 401)
        self.assertEqual(request("GET", "/", "attacker.example")[0], 400)

        # Home LAN: no login, except for the filed scans.
        self.assertEqual(request("GET", "/api", anonymous=True)[0], 200)
        self.assertEqual(request("GET", "/api/log", anonymous=True)[0], 200)
        self.assertEqual(request("GET", "/api/inbox", anonymous=True)[0], 401)
        self.assertEqual(request("GET", "/api/inbox/file?name=x.pdf", anonymous=True)[0], 401)
        self.assertEqual(request("GET", "/api/inbox/thumb?name=x.pdf", anonymous=True)[0], 401)


if __name__ == "__main__":
    unittest.main()
