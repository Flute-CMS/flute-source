#!/usr/bin/env python3
"""End-to-end run on x86-64 Linux (CI): a real CS:S dedicated server (32-bit srcds) with Metamod:Source,
SourceMod 1.12, SteamWorks 1.2.3c and plugins/flute_demos.smx, tools/mock_demos.py as the backend.

    CSS_DIR=/path/to/css (steamcmd app 232330) python3 tools/e2e_srcds.py

Seeds addons/sourcemod/data/demos and checks what the plugin's scan does:
  A  <uuid>.dem + .json with a participant -> uploaded through SteamWorks (init/chunk/complete), every request
     signed and accepted by the mock, every answer signed, bytes identical
  D  <uuid>.dem + .json, no participants   -> both deleted (empty recording)
  E  <uuid>.dem without .json              -> deleted
Then SourceTV: the round start auto-records <uuid>.dem (tv_record over RCON if it did not), tv_stoprecord
discards it because no human player joined.
"""
from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import socket
import struct
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TOOLS = ROOT / ".tools"
CSS = Path(os.environ.get("CSS_DIR", Path.home() / "css"))
GAME = CSS / "cstrike"
DEMOS = GAME / "addons/sourcemod/data/demos"
LOG = Path("/tmp/srcds-e2e.log")
SERVER: subprocess.Popen | None = None
TOKEN = "flute_srv_e2e_token_0123456789"
PARTICIPANT = {"steamid64": "76561197960265731", "name": "Игрок 👾", "slot": 0, "team": "CT",
               "first_seen_time": 1729000000, "last_seen_time": 1729000600}


def get(url: str) -> bytes:
    # alliedmods.net answers 403 to Python's default User-Agent
    with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "curl/8.5"})) as r:
        return r.read()


def fetch(url: str, dest: Path, sha256: str) -> Path:
    dest.parent.mkdir(parents=True, exist_ok=True)
    if not dest.exists():
        dest.write_bytes(get(url))
    if hashlib.sha256(dest.read_bytes()).hexdigest() != sha256:
        dest.unlink()
        raise SystemExit(f"SHA-256 mismatch for {url}")
    return dest


def install() -> None:
    for tgz in (fetch("https://mms.alliedmods.net/mmsdrop/1.12/mmsource-1.12.0-git1230-linux.tar.gz", TOOLS / "mms-1.12.tar.gz",
                      "22dab1bbd312025e700dd526f136e2f6e3efcda6fcf6c1b66c0319488f513882"),
                fetch("https://sm.alliedmods.net/smdrop/1.12/sourcemod-1.12.0-git7260-linux.tar.gz", TOOLS / "sm-1.12-full.tar.gz",
                      "b01719e6143bc7d5bb63aae8086d031574da6ef838f041ba4b8ab72c8c75b888")):
        with tarfile.open(tgz) as tf:
            tf.extractall(GAME)
    # MM:S 1.12 ships a metamod.vdf pointing at the 64-bit loader for this game; the e2e runs 32-bit srcds
    (GAME / "addons/metamod.vdf").write_text('"Plugin"\n{\n\t"file"\t"../cstrike/addons/metamod/bin/server"\n}\n')
    for extra in (GAME / "addons").glob("metamod_x64.vdf"):
        extra.unlink()
    sw = fetch("https://github.com/KyleSanderson/SteamWorks/releases/download/1.2.3c/package-lin.tgz", TOOLS / "steamworks-lin.tgz",
               "6679e6dfd19d4c78a71d224ff3f7d72d9becbc256082ed4bce85cbaa1e012713")
    unpack = Path(tempfile.mkdtemp())
    with tarfile.open(sw) as tf:
        tf.extractall(unpack)
    ext = next(unpack.rglob("SteamWorks.ext.so"))
    shutil.copy2(ext, GAME / "addons/sourcemod/extensions/SteamWorks.ext.so")
    shutil.copy2(ROOT / "plugins/flute_demos.smx", GAME / "addons/sourcemod/plugins/flute_demos.smx")
    (GAME / "cfg/sourcemod").mkdir(parents=True, exist_ok=True)
    (GAME / "cfg/sourcemod/flute_demos.cfg").write_text(
        f'demos_site "http://127.0.0.1:18090"\ndemos_token "{TOKEN}"\ndemos_allow_http "1"\ndemos_voice_capture "1"\n', encoding="utf-8")


def meta(uuid: str, participants: list) -> str:
    doc = {"demo_uuid": int(uuid), "platform": "source", "game": "cstrike", "map": "de_dust2", "start_time": 1729000000,
           "end_time": 1729000600, "ct_score": 5, "t_score": 3,
           "voice": {"enabled": True, "storage": "embedded_in_sourcetv_demo", "participants": participants},
           "rounds": [{"round_num": 1, "warmup": False, "winner": "CT", "time": 1729000100, "players": []}]}
    return json.dumps(doc, ensure_ascii=False, separators=(",", ":"))


def seed() -> bytes:
    DEMOS.mkdir(parents=True, exist_ok=True)
    blob = os.urandom(5_000_000)
    (DEMOS / "1729000000000001.dem").write_bytes(blob)
    (DEMOS / "1729000000000001.json").write_text(meta("1729000000000001", [PARTICIPANT]), encoding="utf-8")
    (DEMOS / "1729000000000004.dem").write_bytes(b"idle")
    (DEMOS / "1729000000000004.json").write_text(meta("1729000000000004", []), encoding="utf-8")
    (DEMOS / "1729000000000005.dem").write_bytes(b"orphan")
    return blob


def rcon(command: str, password: str = "e2epw", port: int = 27015) -> str:
    """Source RCON (TCP): auth (type 3), then exec (type 2); the reply is type 0."""
    def packet(pid: int, kind: int, body: str) -> bytes:
        payload = struct.pack("<ii", pid, kind) + body.encode() + b"\x00\x00"
        return struct.pack("<i", len(payload)) + payload

    def read(s: socket.socket) -> tuple[int, int, str]:
        size = struct.unpack("<i", s.recv(4))[0]
        data = b""
        while len(data) < size:
            data += s.recv(size - len(data))
        pid, kind = struct.unpack("<ii", data[:8])
        return pid, kind, data[8:-2].decode("utf-8", "replace")

    with socket.create_connection(("127.0.0.1", port), timeout=5) as s:
        s.sendall(packet(1, 3, password))
        while True:
            pid, kind, _ = read(s)
            if kind == 2:
                if pid == -1:
                    raise SystemExit("rcon auth failed")
                break
        s.sendall(packet(2, 2, command))
        return read(s)[2]


def wait_for(predicate, seconds: int, what: str):
    deadline = time.time() + seconds
    last_error = None
    while time.time() < deadline:
        try:
            value = predicate()
        except (OSError, struct.error) as error:  # server not listening yet
            value, last_error = None, error
        if value:
            return value
        time.sleep(1)
    print("last error:", repr(last_error), "| server exit code:", SERVER.poll() if SERVER else None)
    try:
        print("status:", rcon("status"), "\nplugins:", rcon("sm plugins list"), "\nexts:", rcon("sm exts list"))
    except (OSError, struct.error) as error:
        print("rcon unavailable:", repr(error))
    print(LOG.read_text(errors="replace")[-15000:])
    raise SystemExit(f"timed out waiting for: {what}")


def main() -> None:
    if not (CSS / "srcds_linux").exists():
        raise SystemExit(f"no 32-bit srcds_linux in {CSS} (steamcmd +app_update 232330)")
    install()
    blob = seed()
    backend = Path(tempfile.mkdtemp(prefix="demos-e2e-"))
    mock = subprocess.Popen([sys.executable, str(ROOT / "tools/mock_demos.py"), "--port", "18090", "--token", TOKEN,
                             "--dir", str(backend)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    global SERVER
    env = dict(os.environ, LD_LIBRARY_PATH=f"{CSS}:{CSS / 'bin'}")
    server = SERVER = subprocess.Popen(
        # -ip 0.0.0.0: srcds otherwise binds RCON to the runner's LAN address, not 127.0.0.1
        ["./srcds_linux", "-game", "cstrike", "-console", "-ip", "0.0.0.0", "-port", "27015", "-norestart", "+tv_enable", "1",
         "+rcon_password", "e2epw", "+sv_lan", "0", "+map", "de_dust2", "+maxplayers", "8"],
        cwd=CSS, env=env, stdin=subprocess.DEVNULL, stdout=LOG.open("w"), stderr=subprocess.STDOUT)
    try:
        wait_for(lambda: "FluteSourceDemos" in rcon("sm plugins list"), 120, "plugin loaded")
        print(rcon("sm plugins list"))
        print(rcon("sm exts list"))
        # 1. scan + upload through SteamWorks
        wait_for(lambda: (backend / "1729000000000001" / "complete").exists(), 180, "upload complete")
        requests = [json.loads(line) for line in (backend / "requests.jsonl").read_text().splitlines()]
        print(f"backend saw {len(requests)} requests:", [(r["action"], r["content_type"], r["bytes"]) for r in requests])
        assert (backend / "1729000000000001/demo.dem").read_bytes() == blob, "uploaded bytes differ"
        assert (backend / "1729000000000001/complete").read_text() == "3", "total_chunks must be 3"
        got = json.loads((backend / "1729000000000001/metadata.json").read_text(encoding="utf-8"))
        assert got["voice"]["participants"][0]["name"] == PARTICIPANT["name"], "json_data not byte-exact (UTF-8)"
        assert all(r["method"] == "POST" for r in requests), "every request must be POST"
        assert all(r["path"].startswith("/api/v1/demos/upload?action=") for r in requests), "every request goes to the site route"
        assert not (backend / "refused").exists(), "the mock refused a request: " + (backend / "refused").read_text()
        wait_for(lambda: not (DEMOS / "1729000000000001.dem").exists(), 20, "uploaded .dem deleted")
        left = sorted(p.name for p in DEMOS.iterdir() if p.name.startswith("172900000000"))
        print("seeded files after scan:", left)
        assert left == ["1729000000000001.json"], f"unexpected files {left}"
        print(rcon("demos_status"))

        # 2. SourceTV recording: round_start already started one on its own (SourceTV is up); if not, start it.
        started = lambda: (re.findall(r"Starting demo recording (\d+)", LOG.read_text(errors="replace")) or [None])[-1]
        if not started():
            rcon("tv_record")
        uuid = wait_for(started, 30, "recording started")
        wait_for(lambda: (DEMOS / f"{uuid}.dem").exists() and (DEMOS / f"{uuid}.json").exists(), 30, "SourceTV demo + snapshot")
        print(rcon("tv_status"))
        print("tv_stoprecord ->", rcon("tv_stoprecord"))
        # srcds' stdout reaches the log file late, so check state over RCON and on disk instead
        wait_for(lambda: "recording uuid=" not in rcon("demos_status"), 20, "recording stopped")
        wait_for(lambda: not any(p.name.startswith(uuid) for p in DEMOS.iterdir()), 30, "empty recording discarded")
        print("E2E OK: SteamWorks upload (A), empty/orphan cleanup (D, E), SourceTV record + discard")
    finally:
        server.terminate()
        mock.terminate()
        time.sleep(1)
        server.kill()


if __name__ == "__main__":
    main()
