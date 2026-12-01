#!/usr/bin/env bash
# Speaks the signed upload by hand against tools/mock_demos.py, the way the plugin does: out-of-order chunks, early
# complete, refused requests (old X-API-KEY, Bearer, wrong signature, no nonce), every answer's signature checked,
# then the assembled demo and the metadata must be byte-identical. Guards the reference receiver used for e2e tests.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIR="$(mktemp -d)"
TOKEN=flute_srv_smoke_token_0123456789
python3 "$ROOT/tools/mock_demos.py" --port 18091 --token "$TOKEN" --dir "$DIR" >/dev/null 2>&1 &
PID=$!
trap 'kill $PID; rm -rf "$DIR"' EXIT
sleep 1
DIR="$DIR" TOKEN="$TOKEN" python3 - <<'PY'
import hashlib, hmac, json, os, re, secrets, time, urllib.error, urllib.request
from pathlib import Path

DIR, TOKEN = Path(os.environ["DIR"]), os.environ["TOKEN"]
BASE, API = "http://127.0.0.1:18091", "/api/v1/demos/upload"
KEY = hashlib.sha256(TOKEN.encode()).hexdigest()
KEY_ID = hashlib.sha256(KEY.encode()).hexdigest()[:32]
sha = lambda b: hashlib.sha256(b).hexdigest()
mac = lambda m: hmac.new(KEY.encode(), m.encode(), hashlib.sha256).hexdigest()

def form(**fields):  # the plugin's encoding: only % & + =, space and control characters are escaped
    esc = lambda v: re.sub(rb"[\x00-\x20\x7f%&+=]", lambda m: b"%%%02X" % m.group()[0], v.encode())
    return b"&".join(k.encode() + b"=" + esc(v) for k, v in fields.items())

def post(query, body, headers=None, sign=True, nonce=None):
    nonce = secrets.token_hex(16) if nonce is None else nonce
    h = {"X-Flute-Key": KEY_ID, "X-Flute-Nonce": nonce}
    if sign:
        ts = str(int(time.time() * 1000))
        h["X-Flute-Timestamp"] = ts
        h["X-Flute-Signature"] = "sha256=" + mac(f"{ts}\nPOST\n{API}{query}\n{sha(body)}\n{nonce}")
    h.update(headers or {})
    h = {k: v for k, v in h.items() if v is not None}
    req = urllib.request.Request(BASE + API + query, data=body, headers=h, method="POST")
    try:
        with urllib.request.urlopen(req) as r:
            status, raw = r.status, r.read()
    except urllib.error.HTTPError as e:
        status, raw = e.code, e.read()
    answer = json.loads(raw)
    if "signed" not in answer:
        return status, None
    want = "sha256=" + hmac.new(KEY.encode(), f"response\n{nonce}\n{status}\n{sha(answer['signed'].encode())}".encode(), hashlib.sha256).hexdigest()
    assert hmac.compare_digest(answer["signature"], want), f"answer signature for {query}"
    return status, json.loads(answer["signed"])

def expect(want, got, what):
    status, inner = got
    if status != want or (want == 200 and inner != {"ok": True}):
        raise SystemExit(f"FAIL {what}: got {status} {inner}, want {want}")
    print("ok", what, status, "signed" if inner is not None else "unsigned")

blob = os.urandom(3_000_000)
U = "1729012345000001"
meta = json.dumps({"demo_uuid": int(U), "map": "de_dust2", "name": "a&b=c+d %20 Игрок 👾\n"}, ensure_ascii=False)
expect(200, post("?action=init", form(upload_id=U, json_data=meta, total_size=str(len(blob)))), "init")
expect(503, post("?action=complete", form(upload_id=U, total_chunks="2")), "complete before chunks")
expect(200, post(f"?action=chunk&upload_id={U}&chunk=1", blob[2097152:], {"Content-Type": "application/octet-stream"}), "chunk1")
expect(200, post(f"?action=chunk&upload_id={U}&chunk=0", blob[:2097152], {"Content-Type": "application/octet-stream"}), "chunk0")
assert post("?action=complete", b"x", {"X-API-KEY": TOKEN, "X-Flute-Key": None}, sign=False) == (401, None), "X-API-KEY"
print("ok X-API-KEY refused unsigned")
assert post("?action=complete", b"x", {"Authorization": "Bearer " + TOKEN}) == (401, None), "Bearer"
print("ok Bearer refused unsigned")
expect(401, post("?action=complete", b"x", {"X-Flute-Signature": "sha256=" + "0" * 64}), "wrong signature")
assert post("?action=complete", b"x", {"X-Flute-Nonce": None}, nonce="") == (401, None), "no nonce"
print("ok no nonce refused unsigned")
expect(200, post("?action=complete", form(upload_id=U, total_chunks="2")), "complete")
assert (DIR / U / "demo.dem").read_bytes() == blob, "assembled demo differs"
assert (DIR / U / "metadata.json").read_text(encoding="utf-8") == meta, "metadata differs"
print("ok assembled demo and metadata identical")
PY
