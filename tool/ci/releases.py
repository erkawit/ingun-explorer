"""Stands in for this project's releases on GitHub: releases.py PORT FILE

Offers FILE as version 9.9.9 at the addresses that lib/core/update.dart asks,
slowly enough to see the progress.
"""
import hashlib
import http.server
import os
import re
import socketserver
import sys
import time

port, path = int(sys.argv[1]), sys.argv[2]
name, data = os.path.basename(path), open(path, "rb").read()
SUMS = f"{hashlib.sha256(data).hexdigest()}  {name}\n".encode()
LOG = {
    "CHANGELOG.md": "# IngUn Explorer 9.9.9\n\n- **A test:** this version only exists in our checks.\n- Another line about what changed.\n",
    "CHANGELOG.th.md": "# IngUn Explorer 9.9.9\n\n- **ทดสอบ:** เวอร์ชันนี้มีไว้ตรวจการอัปเดตเท่านั้น\n- อีกบรรทัดหนึ่งบอกว่าปรับแก้ส่วนใด\n",
}


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        last = self.path.split("/")[-1]
        if self.path == "/releases/latest":
            self.answer(302, b"", {"Location": f"http://{self.headers['Host']}/releases/tag/v9.9.9"})
        elif last == "SHA256SUMS.txt":
            self.answer(200, SUMS)
        elif last in LOG:
            self.answer(200, LOG[last].encode())
        elif last == name:
            m = re.match(r"bytes=(\d+)-(\d*)", self.headers.get("Range", "bytes=0-"))
            a, b = int(m[1]), int(m[2] or len(data) - 1)
            self.answer(206, data[a:b + 1], {"Content-Range": f"bytes {a}-{b}/{len(data)}"})
        else:
            self.answer(404, b"")

    def answer(self, code, body, headers={}):
        self.send_response(code)
        for k, v in {**headers, "Content-Length": len(body)}.items():
            self.send_header(k, str(v))
        self.end_headers()
        step = max(1, len(body) // 50 if len(body) > 1000000 else len(body))
        for i in range(0, len(body), step):
            self.wfile.write(body[i:i + step])
            if step < len(body):
                time.sleep(0.2)


class Server(http.server.ThreadingHTTPServer):
    def server_bind(self):
        # HTTPServer looks up the machine's name here, before it listens. That can
        # take minutes on a Mac or Windows machine, and nothing uses the name.
        socketserver.TCPServer.server_bind(self)


Server(("0.0.0.0", port), Handler).serve_forever()
