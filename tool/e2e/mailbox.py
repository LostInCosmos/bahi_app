#!/usr/bin/env python3
"""Test-only mailbox for the e2e flows (DAS-233).

The backend's e2e server never sends mail: with ALLOW_FAKE_MAILER it writes
`fake_mail` lines (fields to=, kind=code|verification_code|taken, code=<6 digits|none>, with colour codes between) to its api.log.
The app under test runs on the emulator and cannot read that file, so run.sh
serves the newest code for an address here: GET /code?email=<address> answers
the 6 digits (or 404). Bound to localhost; the emulator reaches it as 10.0.2.2.
usage: mailbox.py <api.log> <port>
"""
import re
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import parse_qs, urlparse

LOG, PORT = sys.argv[1], int(sys.argv[2])
ANSI = re.compile(r"\x1b\[[0-9;]*m")
FIELD = re.compile(r"(\w+)=(\S+)")


class H(BaseHTTPRequestHandler):
    def do_GET(self):
        want = parse_qs(urlparse(self.path).query).get("email", [""])[0].lower()
        code = None
        try:
            for line in open(LOG, errors="replace"):
                line = ANSI.sub("", line)
                if "fake_mail" not in line:
                    continue
                f = dict(FIELD.findall(line))  # field order and colours vary
                if f.get("kind") in ("code", "verification_code") and f.get("to", "").lower() == want and re.fullmatch(r"\d{6}", f.get("code", "")):
                    code = f["code"]
        except OSError:
            pass
        self.send_response(200 if code else 404)
        self.end_headers()
        self.wfile.write((code or "").encode())

    def log_message(self, *a):
        pass


HTTPServer(("127.0.0.1", PORT), H).serve_forever()
