# FluteSourceDemos

[Русская версия](README.ru.md)

SourceMod plugin that records SourceTV demos, captures per-round metadata (kills, assists, headshots, damage,
chat, scores, players with SteamID64) and uploads everything to the Flute site. It is the Source 1 port of
the [CS2 plugin](https://github.com/Flute-CMS/flute-cs2/blob/main/docs/demos/README.md) with the same upload steps and
metadata schema, so one backend receives CS2, Source and CS 1.6 demos
(CS 1.6: [FluteCS16Demos](https://github.com/Flute-CMS/flute-cs16)).

Games: CS:GO (legacy), CS:S, TF2, DoD:S and other SourceMod games with round events. See
[Differences from CS2](#differences-from-cs2) for per-game behaviour.

## Features

- Records automatically from round start: one `.dem` per match, no admin action; stops on match end,
  `changelevel`/`map` and map end.
- Per-round JSON metadata: kills (weapon, headshot, assister, CS:GO extras), chat, per-player stats, scores.
- SourceTV voice: SourceTV is made to hear every player (`SetListenOverride`), so voice lands inside the `.dem`.
- Upload in steps: `init`, 2 MiB `chunk`s, `complete`, one request in flight, retries after 2/5/15/30/60 s, then
  120 s pauses while the server is up; 429 and 5xx are retried, other 4xx are final.
- Signed upload: the token never leaves the server. Every request carries the key id, a timestamp, a fresh nonce and
  an HMAC over the exact body, and only an answer the site signed for that nonce counts (see
  [Transport security](#transport-security)).
- Crash recovery: `<uuid>.dem` and `<uuid>.json` left on disk are uploaded on the next map start; the metadata
  snapshot is rewritten every round.
- A recording that no real player joined is deleted instead of uploaded.
- Warns at more than 5 queued uploads and logs an error at 64.
- Invalid UTF-8 bytes are stripped from names and chat, control characters are escaped.
- `demos_status` prints the queue state in the console or over RCON.

## Requirements

| What | Version | Why |
|---|---|---|
| SourceMod | 1.11 or 1.12 | |
| Metamod:Source | for your game | SourceMod needs it |
| [SteamWorks](https://github.com/KyleSanderson/SteamWorks) | 1.2.3c (32-bit servers) | HTTP (ISteamHTTP, the same client the CS2 plugin uses) |

Why SteamWorks and not RIPExt, which FluteSourceConnect uses: RIPExt 1.3.2 cannot speak this protocol.
`HTTPRequest.AppendFormParam` formats the value into an 8192-byte buffer (`http_natives.cpp`), and a real
match's `json_data` is far larger; a binary body is only possible through `UploadFile`, which is a `PUT` of a
whole file (`CURLOPT_UPLOAD`), while the protocol requires `POST` chunks. SteamWorks passes form fields of any
length and a raw `POST` body. Like CS2, uploads need the server's Steam
connection (`steam_ready=1` in `demos_status`).

64-bit servers (TF2/CS:S x64): the official SteamWorks release is 32-bit only; you need a 64-bit build (the
SteamWorks repository CI produces `pkg-linux-x86_64`). Not tested.

## Install

1. Install SteamWorks (`addons/sourcemod/extensions/SteamWorks.ext.so`).
2. Download `flute-source-demos-sourcemod-<version>.zip` from [Releases](https://github.com/Flute-CMS/flute-source/releases) and unpack it into the game folder, or copy
   `addons/sourcemod/plugins/flute_demos.smx` and `cfg/sourcemod/flute_demos.cfg`.
3. In `cfg/sourcemod/flute_demos.cfg`:
   ```
   demos_site  "https://your-site.example"
   demos_token "flute_srv_..."
   ```
   The token is the server's GameLink token (Admin → Servers → GameLink), the same one FluteSourceConnect uses.
4. Change the map twice on the first install (or once with `tv_enable 1` already in `server.cfg`): the plugin
   sets `tv_enable 1`, and Source 1 only starts SourceTV on a map load.
5. Check: `demos_status` → `url=https://...`, `steam_ready=1`; `tv_status` shows SourceTV online.

The next round start begins a recording.

## Configuration (`cfg/sourcemod/flute_demos.cfg`)

| ConVar | Default | Description |
|---|---|---|
| `demos_site` | `""` | Flute site root, `https://`. The plugin posts to `/api/v1/demos/upload?action=init` etc. under it. Empty = demos stay on disk (local-only mode). |
| `demos_token` | `""` | The server's GameLink token (`flute_srv_...`). Never sent: it signs requests and checks answers. Empty = uploads off. |
| `demos_allow_http` | `0` | `1` lets `demos_site` be `http://`. Only for a site on the same machine or a network you trust. |
| `demos_voice_capture` | `1` | SourceTV hears every player while recording (`tv_relayvoice 1`, `tv_transmitall 1`, listen override). |
| `demos_voice_privacy_notice` | `1` | Metadata flag `voice.privacy_notice_required` for the dashboard. |

Read on every map start (`OnConfigsExecuted`). Compile-time constants (chunk size, retries, timeouts, queue caps)
are identical to CS2 and live in `scripting/demos/pure.sp` and `scripting/demos/upload.sp`.

## Transport security

Requests go to `POST /api/v1/demos/upload?action=init|chunk|complete`. `init` and `complete` send a form body
(`application/x-www-form-urlencoded`), `chunk` the raw bytes. Each request carries:

| Header | Value |
|---|---|
| `X-Flute-Key` | first 32 hex of `sha256(sha256(token))`; names the server, reveals nothing |
| `X-Flute-Timestamp` | Unix time in ms; the site allows ±60 s, so keep the server clock right |
| `X-Flute-Nonce` | 32 hex, new for every request |
| `X-Flute-Signature` | `sha256=` HMAC-SHA256 with key `sha256(token)` over `timestamp\nPOST\npath?query\nsha256(body)\nnonce` |

The site answers `{"signed": "<body>", "signature": "sha256=…"}`, signed over `response\nnonce\nstatus\nsha256(body)`.
The plugin checks it and only then reads the body: `{"ok": true}` moves the upload on, an error envelope stops or
retries it. An unsigned 401 means the site does not know the key id (wrong `demos_token`): the job stops. Any other
unsigned answer counts as a network error and is retried. There is no `X-API-KEY` or Bearer mode.

Hashing a 2 MiB chunk in SourcePawn takes seconds, so it runs a few milliseconds per frame (50 ms with no players
on the server). A big demo therefore uploads slower than the network allows.

## Commands

| Command | What |
|---|---|
| `tv_record` (no arguments) | Managed recording: new uuid, `tv_record "addons/sourcemod/data/demos/<uuid>.dem"`, metadata snapshot. With arguments the engine handles it and the plugin stays out. |
| `tv_stoprecord` | Finalises metadata, then the engine stops SourceTV; the upload is queued once the file stops growing. |
| `demos_status` | `[Demos] queue=N running=0/1 steam_ready=0/1 voice_capture=0/1 url=...`, one line per job (`uuid stage chunk retries waiting bytes`), plus the live recording. |

## Files

`addons/sourcemod/data/demos/`: `<uuid>.dem` (deleted after a successful upload), `<uuid>.json` (kept as a
record), `<uuid>.rounds` (finished rounds of the live recording), `*.json.tmp` (transient). Retention is up to
you (see [Retention](https://github.com/Flute-CMS/flute-cs2/blob/main/docs/demos/README.md#retention) in the CS2 guide).

## Backend

Upload protocol and metadata schema: the [Upload protocol](https://github.com/Flute-CMS/flute-cs2/blob/main/docs/demos/reference.md#upload-protocol) and
[Metadata schema](https://github.com/Flute-CMS/flute-cs2/blob/main/docs/demos/reference.md#metadata-schema) sections of the CS2 plugin's reference. This plugin adds
`platform: "source"` and `game: "<game folder>"` at the top level. With the Flute link plugin (FluteSourceConnect)
installed it also adds `match_id`, so the site ties each recording to its exact match. Without it the field is left
out and nothing else changes. `demos/tools/mock_demos.py` in this repository is a runnable reference
receiver for local tests, signed the same way as the site.

## Differences from CS2

### Engine

| Topic | CS2 plugin | This plugin (Source 1) |
|---|---|---|
| Enabling SourceTV | `tv_enable_dynamic 1` + `tv_enable 1`, works immediately | `tv_enable 1` only takes effect on the next map load. Until then `tv_record` is skipped with `SourceTV is not active` in the error log. Put `tv_enable 1` in `server.cfg` to avoid the extra map change. |
| `tv_delay` | — | SourceTV writes the delayed stream: stopping at match end cuts the last `tv_delay` seconds. On a recording server use `tv_delay 0`, or keep the tail with `tv_delaymapchange 1` (CS:GO) and accept that the stop comes later. |
| Voice | `SetClientListening` hook forces GOTV to hear players | `SetListenOverride(sourcetv, player, Listen_Yes)` for every real player while recording, plus `tv_relayvoice 1` and `tv_transmitall 1`. |
| Playback hint | `tv_listen_voice_indices(_h) -1` | the same hint is written for CS:GO only (the cvars exist there); other games omit `voice.playback_console`. |
| Round events | `round_start`, `round_end`, `warmup_end` | `round_start` / `teamplay_round_start` (TF2) / `dod_round_start`; `round_end` (`winner`) / `teamplay_round_win` / `dod_round_win` (`team`). Games without round events (HL2DM deathmatch) are never auto-recorded; run `tv_record` without arguments by hand. |
| Match end | `cs_win_panel_match` | `cs_win_panel_match`, `teamplay_game_over`, `tf_game_over`, `dod_game_over`, map end, `changelevel`, `map`. |
| Warmup / round number | `CCSGameRules` | CS:GO `m_bWarmupPeriod` / `m_totalRoundsPlayed`; games without those props: `warmup=false`, `round_num = score(2) + score(3)`. |
| HTTP | Steam `ISteamHTTP` from the engine | SteamWorks extension, the same `ISteamHTTP` calls. |
| Recovery trigger | plugin load + Steam activation | every map start + `SteamWorks_SteamServersConnected`; queued uuids are de-duplicated. |

### Metadata

Everything not listed here is identical to the [metadata schema](https://github.com/Flute-CMS/flute-cs2/blob/main/docs/demos/reference.md#metadata-schema) of the CS2 plugin.

| Field | CS2 | Source |
|---|---|---|
| `platform` | absent | `"source"` (new, optional; absent = `"cs2"`) |
| `game` | absent | game folder: `"csgo"`, `"cstrike"`, `"tf"`, `"dod"`, ... |
| `match_id` | absent | optional string (≤ 64), the site's match id from the Flute link plugin (FluteSourceConnect, native `FluteConnect_GetMatchId`), taken at record start or, if the plugin had no match yet, at the first round start of the recording. Also in the crash-recovery snapshot, so a recovered upload keeps its own match. Absent without the link plugin. |
| `map_source` | absent | optional `{"fastdl":"<sv_downloadurl>","size":<bytes>,"crc32":"<8 hex>"}` when `sv_downloadurl` is an http(s) address and the map is not a Workshop one: `size` and `crc32` (IEEE) of `maps/<map>.bsp`; `crc32` only once the file has been read through (a slice per tick from record start). The site's platform fetches a custom map from there to draw its radar. |
| `demo_uuid` | `time*1e6 + counter` | same format; the counter starts at a random value per plugin load |
| `end_time`, `ct_score`, `t_score` | only in the final JSON | same (absent from the crash-recovery snapshot) |
| `ct_score` / `t_score` | CS team scores | `GetTeamScore(3)` / `GetTeamScore(2)`. In TF2 that is BLU / RED. |
| `team` values | `"CT"`/`"T"` | team 3 → `"CT"`, team 2 → `"T"` (TF2: BLU/RED, DoD: Axis/Allies map the same way; use `game` to relabel). Spectators are not in `players`; in `participants` their `team` is `""`. |
| `voice.capture_source` | `"SourceTV/GOTV"` | `"SourceTV"` |
| `voice.server_auto_config` | 4 cvars incl. `tv_enable_dynamic` | `tv_enable 1`, `tv_relayvoice 1`, `tv_transmitall 1` |
| `voice.participants` with voice off | absent | present: it is the player roster used by the empty-recording rule |
| `voice.participants[].slot` | player slot | client index − 1 (the engine slot) |
| `rounds[]` | appended when the round has kill events | appended when the round has kill events or chat |
| `players[].data` | 13 CS2 match stats | `kills`, `deaths`, `assists`, `damage`, `headshot_kills` only, counted by the plugin from `player_death`/`player_hurt` since the recording started (CS2's `equipment_value`, `money_saved`, `kill_reward`, `live_time`, `objective`, `cash_earned`, `utility_damage`, `enemies_flashed` do not exist and are omitted). |
| `events[].data` | all CS2 keys | `victim`, `attacker`, `assister` (object or `null`), `weapon`, `headshot` always; `dominated`, `revenge`, `wipe`, `penetrated`, `noscope`, `throughsmoke`, `attackerblinded`, `distance` only when the game's `player_death` has that key (CS:GO has most, CS:S/TF2 few). TF2 headshots come from `customkill == 1`. |
| Bots / unauthenticated players | `steamid64 "0"` in event references, excluded from `players`/`participants` | same |

### Empty recordings

A recording is dropped (on stop and on recovery) when `voice.participants` is empty, i.e. no real player with a
validated SteamID was on the server. CS2 applies the rule only while voice capture is on; here it always applies
because the roster is always kept. A LAN server (`sv_lan 1`, no SteamIDs) therefore drops every recording.

## Troubleshooting

| Log line or symptom | Cause |
|---|---|
| `SourceTV is not active` | `tv_enable 1` takes effect on the next map load. Change the map, or put `tv_enable 1` in `server.cfg`. |
| `steam_ready=0` in `demos_status` | The server is not logged in to Steam; uploads wait for it. |
| `http=401: the site refused the key id` | Wrong `demos_token`. The `.dem` is kept: fix the token and change the map, the upload resumes. |
| `discarding <uuid> — no players connected` | No real player with a validated SteamID joined during the recording; such demos are deleted by design. |
| No voice when playing a CS:GO demo | Run `tv_listen_voice_indices -1` before `playdemo`. |

## Not yet tested

A recording with human players (round, kill and chat metadata, voice, the upload of a live SourceTV demo) has not yet run on a live server, and of the supported games only CS:S has run, with bots.

## Build from source

From `demos/`:

```
bash tools/build.sh                 # SourceMod 1.12 (SM_BRANCH=1.11 for 1.11), warnings are errors
bash tools/package.sh               # dist/FluteSourceDemos.zip
```

## License

GPL-3.0, see [LICENSE](https://github.com/Flute-CMS/flute-source/blob/main/LICENSE).
