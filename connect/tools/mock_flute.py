#!/usr/bin/env python3
"""Minimal Flute GameLink v1 mock (PROTOCOL.md) for testing the plugin without a site.

    python3 tools/mock_flute.py --port 18080 --token flute_srv_<48 hex> [--log requests.jsonl]

- Checks X-Flute-Key and the HMAC signature over timestamp, method, path, body hash and X-Flute-Nonce exactly as the
  site does (PROTOCOL.md §1); a request with Authorization is refused 401. Every request is appended to --log as
  JSON (method, path, body, signature_ok).
- Queue commands for the next sync by writing JSON lines to --queue (default: mock_queue.jsonl): each line is a
  command without id/claim_token, e.g. {"kind":"raw","command":"say hi"} — ids are assigned on delivery.
- /accounts/link accepts the codes TESTCODE (already linked) and PENDCODE (claimed, waiting for the owner).
  /menu serves a two-level menu with a button, a toggle and a confirm.
- Every answer to a known key id is signed; --unsigned-answers answers unsigned, as a man in the middle would.
"""
import argparse, hashlib, hmac, itertools, json, os, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ARGS = None
IDS = itertools.count(1)
SEEN_SIGS = set()
TOGGLE = {"value": False}

MENU = lambda: {"id": "root", "type": "page", "label": "Flute", "label_short": "Flute", "items": [
    {"id": "core.profile", "type": "page", "label": "Profile", "label_short": "Profile", "icon": "user", "items": [
        {"id": "core.profile.balance", "type": "info", "label": "Balance: 100 RUB. This is a long information line that a text renderer has to wrap instead of cutting it.", "label_short": "Balance: 100 RUB"},
        {"id": "core.profile.login", "type": "button", "label": "Sign in on the site", "label_short": "Sign in", "action": {"type": "open_url", "mode": "hint"}},
    ]},
    {"id": "shop.vip30", "type": "button", "label": "VIP for 30 days", "label_short": "VIP 30d — 49.9 ₽", "price": {"amount": 49.9, "currency": "RUB"},
     "price_label": "49.9 ₽", "action": {"type": "confirm", "text": "Buy VIP for 49.90?"}},
    {"id": "shop.sold_out", "type": "button", "label": "Sold out item", "label_short": "Sold out item", "disabled": True, "reason": "sold out", "action": {"type": "command"}},
    {"id": "core.settings", "type": "page", "label": "Settings", "label_short": "Settings", "items": [
        {"id": "settings.notify", "type": "toggle", "label": "Notifications", "label_short": "Notifications", "value": TOGGLE["value"]},
    ]},
]}


def envelope(data=None, errors=None):
    return {"data": data, "meta": {}, "errors": errors or []}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def known(self):
        if self.headers.get("Authorization") is not None:
            return False
        key = hashlib.sha256(ARGS.token.encode()).hexdigest().encode()
        return self.headers.get("X-Flute-Key") == hashlib.sha256(key).hexdigest()[:32]

    def reply(self, status, payload):
        nonce = self.headers.get("X-Flute-Nonce")
        if nonce and self.known() and not ARGS.unsigned_answers:
            signed = json.dumps(payload, ensure_ascii=False)
            key = hashlib.sha256(ARGS.token.encode()).hexdigest().encode()
            msg = f"response\n{nonce}\n{status}\n{hashlib.sha256(signed.encode()).hexdigest()}".encode()
            payload = {"signed": signed, "signature": "sha256=" + hmac.new(key, msg, hashlib.sha256).hexdigest()}
        raw = json.dumps(payload, ensure_ascii=False).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def error(self, status, code, message=""):
        self.reply(status, envelope(None, [{"code": code, "message": message or code}]))

    def check_signature(self, body):
        ts, sig = self.headers.get("X-Flute-Timestamp"), self.headers.get("X-Flute-Signature")
        nonce = self.headers.get("X-Flute-Nonce") or ""
        if not ts or not sig or not 16 <= len(nonce) <= 64 or abs(int(ts) / 1000 - time.time()) > 60 or (ts, sig) in SEEN_SIGS:
            return False
        key = hashlib.sha256(ARGS.token.encode()).hexdigest().encode()
        msg = f"{ts}\n{self.command}\n{self.path}\n{hashlib.sha256(body).hexdigest()}\n{nonce}".encode()
        ok = hmac.compare_digest(sig, "sha256=" + hmac.new(key, msg, hashlib.sha256).hexdigest())
        if ok:
            SEEN_SIGS.add((ts, sig))
        return ok

    def handle_any(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        sig_ok = self.check_signature(body)
        try:
            data = json.loads(body) if body else {}
        except ValueError:
            data = None
        with open(ARGS.log, "a") as log:
            log.write(json.dumps({"t": time.time(), "method": self.command, "path": self.path, "signature_ok": sig_ok,
                                  "body": data if data is not None else body.decode(errors="replace")}, ensure_ascii=False) + "\n")
        if not self.known():
            return self.error(401, "unauthorized")
        if not sig_ok:
            return self.error(401, "invalid_signature")
        if data is None:
            return self.error(400, "bad_request", "malformed JSON")
        path = self.path.split("?")[0].removeprefix("/api/v1/link")

        if path == "/sync":
            commands = []
            if os.path.exists(ARGS.queue):
                with open(ARGS.queue) as q:
                    lines = [l for l in q.read().splitlines() if l.strip()]
                os.remove(ARGS.queue)
                for line in lines:
                    cmd = {"id": next(IDS), "claim_token": os.urandom(8).hex(), "kind": "raw", "command": None, "action": None,
                           "args": {}, "player": None, "require_online": False, "delay": 0, "expires_at": None, "attempt": 1}
                    cmd.update(json.loads(line))
                    commands.append(cmd)
            return self.reply(200, envelope({"server_id": 1, "server_time": time.strftime("%Y-%m-%dT%H:%M:%S+00:00", time.gmtime()),
                                             "next_sync": 5, "maintenance": False, "commands": commands, "data": {}, "menu_version": "v1"}))
        if path == "/commands/ack":
            return self.reply(200, envelope({"results": [{"id": a.get("id"), "status": a.get("status")} for a in data.get("acks", [])]}))
        if path == "/events":
            return self.reply(200, envelope({"accepted": len(data.get("events", []))}))
        if path == "/accounts/link":
            if str(data.get("code", "")).upper() == "PENDCODE":
                return self.reply(200, envelope({"user_id": 5, "name": "Tester", "linked": False, "pending": True,
                                                 "message": "Almost done! Confirm the link on the website.", "profile_url": "https://example.test/u/5"}))
            if str(data.get("code", "")).upper() != "TESTCODE":
                return self.error(422, "link_code_invalid")
            return self.reply(200, envelope({"user_id": 5, "name": "Tester", "linked": True, "pending": False, "profile_url": "https://example.test/u/5"}))
        if path == "/accounts/login-url":
            return self.reply(200, envelope({"url": "https://example.test/link/login/abc123", "expires_at": "2099-01-01T00:00:00+00:00"}))
        if path.startswith("/players/"):
            return self.reply(200, envelope({"identity": {"type": "steam", "value": path.split(":")[-1]}, "linked": True, "user_id": 5,
                                             "name": "Tester", "roles": [], "balance": 120.5, "currency": "RUB", "banned": False}))
        if path == "/menu":
            return self.reply(200, envelope({"version": "v1", "root": MENU()}))
        if path == "/menu/action":
            item, payload = data.get("item_id"), data.get("payload") or {}
            if item == "shop.vip30" and not payload.get("confirmed"):
                return self.reply(200, envelope({"result": "confirm", "confirm": {"text": "Buy VIP for 49.90?"}}))
            if item == "settings.notify":
                TOGGLE["value"] = bool(payload.get("value"))
                return self.reply(200, envelope({"result": "ok", "message": "Saved", "refresh": True}))
            if item == "core.profile.login":
                return self.reply(200, envelope({"result": "ok", "open_url": {"url": "https://example.test/link/login/xyz", "mode": "hint"}}))
            if item == "shop.vip30":
                return self.reply(200, envelope({"result": "ok", "message": "Purchased!", "notify": {"title": "Shop", "text": "VIP 30 days"}, "refresh": True}))
            return self.error(404, "unknown_menu_item")
        return self.error(404, "not_found")

    do_GET = do_POST = handle_any


def main():
    global ARGS
    p = argparse.ArgumentParser()
    p.add_argument("--port", type=int, default=18080)
    p.add_argument("--token", default="flute_srv_" + "0" * 48)
    p.add_argument("--unsigned-answers", action="store_true")
    p.add_argument("--log", default="mock_requests.jsonl")
    p.add_argument("--queue", default="mock_queue.jsonl")
    ARGS = p.parse_args()
    ThreadingHTTPServer(("0.0.0.0", ARGS.port), Handler).serve_forever()


if __name__ == "__main__":
    main()
