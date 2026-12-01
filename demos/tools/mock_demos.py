#!/usr/bin/env python3
"""Reference receiver for the Demos upload, signed like the Flute site's POST /api/v1/demos/upload, for local tests.

    python3 tools/mock_demos.py --port 18090 --token flute_srv_secret --dir /tmp/demos-mock
    # plugin: demos_site "http://<host>:18090"  demos_token "flute_srv_secret"  demos_allow_http "1"

Every request must carry X-Flute-Key (first 32 hex of sha256(sha256(token))), X-Flute-Timestamp (ms, ±60 s),
X-Flute-Nonce and X-Flute-Signature = HMAC-SHA256(sha256(token), ts\nPOST\npath?query\nsha256(body)\nnonce).
Authorization, an unknown key or a missing nonce get an unsigned 401; every other answer is
{"signed": <body>, "signature": "sha256=" HMAC(key, "response\n" nonce "\n" status "\n" sha256(body))}, body
{"ok":true} or an error envelope. init/complete read form fields, chunk n is written at offset n * 2 MiB, complete
answers 503 until the file has total_size bytes. Every request is appended to <dir>/requests.jsonl.
--fail-first N answers 503 to the first N requests (retry/backoff test); --terminal-first N answers 403 to them
(terminal-failure test).
"""
from __future__ import annotations

import argparse
import hashlib
import hmac
import json
import re
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

CHUNK = 2 * 1024 * 1024
API = "/api/v1/demos/upload"


def sha(data: bytes | str) -> str:
    return hashlib.sha256(data.encode() if isinstance(data, str) else data).hexdigest()


def mac(key: str, message: str) -> str:
    return hmac.new(key.encode(), message.encode(), hashlib.sha256).hexdigest()


class Handler(BaseHTTPRequestHandler):
    cfg: argparse.Namespace
    served = 0

    def log(self, **entry) -> None:
        entry["t"] = time.time()
        with (Path(self.cfg.dir) / "requests.jsonl").open("a", encoding="utf-8") as fh:
            fh.write(json.dumps(entry, ensure_ascii=False) + "\n")

    def reply(self, code: int, error: str = "", nonce: str | None = None) -> None:
        body = json.dumps({"ok": True} if not error else {"errors": [{"code": error, "message": error}]})
        if nonce is not None:
            key = sha(self.cfg.token)
            body = json.dumps({"signed": body, "signature": "sha256=" + mac(key, f"response\n{nonce}\n{code}\n{sha(body)}")})
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(body.encode())

    def refusal(self, raw: bytes) -> tuple[str, str | None] | None:
        """Why the request is refused and the nonce to sign that answer with (None: unsigned), or None."""
        key = sha(self.cfg.token)
        nonce = self.headers.get("X-Flute-Nonce", "")
        if "Authorization" in self.headers or self.headers.get("X-Flute-Key") != sha(key)[:32]:
            return "unknown_key", None
        if not re.fullmatch(r"[A-Za-z0-9_-]{16,64}", nonce):
            return "no_nonce", None
        ts = self.headers.get("X-Flute-Timestamp", "")
        if not ts.isdigit() or abs(int(ts) / 1000 - time.time()) > 60:
            return "clock_skew", nonce
        want = "sha256=" + mac(key, f"{ts}\nPOST\n{self.path}\n{sha(raw)}\n{nonce}")
        if not hmac.compare_digest(self.headers.get("X-Flute-Signature", ""), want):
            return "invalid_signature", nonce
        return None

    def do_POST(self) -> None:  # noqa: N802
        query = parse_qs(urlparse(self.path).query)
        action = query.get("action", [""])[0]
        length = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(length)
        Handler.served += 1
        n = Handler.served
        self.log(n=n, method=self.command, path=self.path, action=action, content_type=self.headers.get("Content-Type"), bytes=len(raw))

        refused = self.refusal(raw)
        if refused:
            print("mock: refused", refused[0], self.path)
            with (Path(self.cfg.dir) / "refused").open("a") as fh:
                fh.write(f"{refused[0]} {self.path}\n")
            return self.reply(401, refused[0], refused[1])
        nonce = self.headers["X-Flute-Nonce"]
        if urlparse(self.path).path != API:
            return self.reply(404, "not_found", nonce)
        if n <= self.cfg.terminal_first:
            return self.reply(403, "terminal_test", nonce)
        if n <= self.cfg.fail_first:
            return self.reply(503, "retry_test", nonce)

        form = parse_qs(raw.decode("utf-8", "replace")) if action in ("init", "complete") else {}
        upload_id = query.get("upload_id", form.get("upload_id", [""]))[0]
        if not re.fullmatch(r"\d{1,20}", upload_id):
            return self.reply(400, "bad_upload_id", nonce)
        target = Path(self.cfg.dir) / upload_id
        target.mkdir(parents=True, exist_ok=True)

        if action == "init":
            meta, size = form.get("json_data", [""])[0], int(form.get("total_size", ["0"])[0])
            if size <= 0 or not meta:
                return self.reply(400, "bad_init", nonce)
            json.loads(meta)  # must be valid JSON, raises -> 500 otherwise
            (target / "metadata.json").write_text(meta, encoding="utf-8")
            (target / "total_size").write_text(str(size))
            (target / "demo.dem").unlink(missing_ok=True)  # idempotent restart
            return self.reply(200, nonce=nonce)
        if action == "chunk":
            index = int(query.get("chunk", ["-1"])[0])
            if index < 0 or not raw or len(raw) > CHUNK:
                return self.reply(400, "bad_chunk", nonce)
            path = target / "demo.dem"
            with path.open("r+b" if path.exists() else "wb") as fh:
                fh.seek(index * CHUNK)
                fh.write(raw)
            return self.reply(200, nonce=nonce)
        if action == "complete":
            size_file = target / "total_size"
            dem = target / "demo.dem"
            if not size_file.exists() or not dem.exists() or dem.stat().st_size != int(size_file.read_text()):
                return self.reply(503, "incomplete", nonce)
            (target / "complete").write_text(form.get("total_chunks", ["0"])[0])
            return self.reply(200, nonce=nonce)
        return self.reply(400, "unknown_action", nonce)

    def log_message(self, fmt: str, *args) -> None:
        print("mock:", fmt % args)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=18090)
    parser.add_argument("--token", default="flute_srv_secret")
    parser.add_argument("--dir", default="/tmp/demos-mock")
    parser.add_argument("--fail-first", type=int, default=0)
    parser.add_argument("--terminal-first", type=int, default=0)
    Handler.cfg = parser.parse_args()
    Path(Handler.cfg.dir).mkdir(parents=True, exist_ok=True)
    ThreadingHTTPServer(("0.0.0.0", Handler.cfg.port), Handler).serve_forever()


if __name__ == "__main__":
    main()
