# FluteSourceConnect

[Русская версия](README.ru.md)

SourceMod plugin that connects a Source-engine game server to a **Flute CMS** site through the GameLink API
(`/api/v1/link/*`). Games: CS:GO, CS:S, TF2, L4D/L4D2, DoD:S, HL2DM and other SourceMod 1.11+ games.
CS2 uses [FluteCS2Connect](https://github.com/Flute-CMS/flute-cs2), CS 1.6 uses [FluteCS16Connect](https://github.com/Flute-CMS/flute-cs16).

The server calls the site (outbound HTTPS only, no open ports, no RCON):

- Sync every `next_sync` seconds: map, online players; the answer carries commands to run;
- Site commands: console lines (`raw`) and actions (kick, messages, ban/mute/gag, admin groups, VIP, shop
  credits, Levels Ranks exp, admin/VIP reload); at-least-once delivery with duplicate protection;
- Offline players: the command is acked `deferred` and stays on the site, which re-delivers it after the join;
- Player commands: `!link CODE`, `!balance`, `!login`, `!menu` (`!flute`), `!settings`, `!report`;
- Reports: `!report` sends `chat.report` with the match, the round, the suspect's score and last chat lines;
- Match: a new match id on every map start, sent in the sync and readable by other plugins (`FluteConnect_GetMatchId`);
- Site menu in game (pages, priced buttons, toggles, confirmations) with SourceMod menus;
- Events for site modules: join/quit, death (with `tags`), round end, map start, `player.stats` (shots,
  hits, damage, MVPs, bombs, hostages; batched into the sync);
- Sanctions from the server: a ban, gag or mute an admin issued or lifted in game is reported to the site;
- The token never goes on the wire: requests carry its key id and an HMAC-SHA256 signature, answers are checked
  by the site's signature.

## Requirements

| What | Version | Why |
|---|---|---|
| SourceMod | 1.11 or 1.12 | |
| MetaMod:Source | for your game | SourceMod needs it |
| [RIPExt (REST in Pawn)](https://github.com/ErikMinekus/sm-ripext/releases) | 1.3.x (1.3.2 for Linux/Windows; the last macOS build is 1.3.1) | HTTPS + JSON |

RIPExt is a maintained extension with HTTPS (libcurl) and JSON in one package. SteamWorks does HTTP without JSON;
clugg's sm-json is JSON without HTTP. SourceMod has no crypto natives, so SHA-256/HMAC are implemented in
SourcePawn (`scripting/flute/pure.sp`) and pinned by FIPS/RFC 4231 vectors plus the Flute protocol vector.

## Install

1. Install RIPExt: unpack it into the game folder (`addons/sourcemod/extensions/rip.ext.*`).
2. Download `flute-source-sourcemod-<version>.zip` from [Releases](https://github.com/Flute-CMS/flute-source/releases) and unpack it into the game folder, or copy
   `plugins/flute_connect.smx` → `addons/sourcemod/plugins/`, `configs/flute_connect.cfg` →
   `addons/sourcemod/configs/`, `translations/flute_connect.phrases.txt` → `addons/sourcemod/translations/`.
3. In the site admin, open **Servers → server → GameLink** and copy the `flute_srv_…` token.
4. In the server console:
   ```
   sm_flute_setup https://your-site.com flute_srv_…
   ```
   It saves both into `cfg/sourcemod/flute_connect.cfg` and connects. Works only in the server console or over RCON, never from the
   game, admins included. The URL must be `https://`.
5. Check `sm_flute_status`: `configured=yes`, `last_sync` a few seconds ago, `last_error=-`.

GameLink setup on the server page in the Flute admin (Servers → server → Plugins):

![GameLink setup in the Flute admin](../images/connect-en.webp)

Players link their game account in their profile: Settings → Linked accounts → Get code.

![Linking a game account in the profile](../images/profile-link-en.gif)

## Configuration

### `cfg/sourcemod/flute_connect.cfg` (auto-generated)

| ConVar | Default | Meaning |
|---|---|---|
| `flute_url` | — | Site root, e.g. `https://example.com` (no `/api/...`); sub-folder sites work (`https://example.com/forum`). |
| `flute_token` | — | Server token `flute_srv_…`; hidden from clients (`FCVAR_PROTECTED`). |
| `flute_allow_http` | `0` | Allow an `http://` site URL. Only for a site on this machine or a network you trust. |
| `flute_allow_admin_groups` | `0` | Let the site grant admin groups with the `z` (root) or `m` (rcon) flag through `group.add`. Without it such a group is refused (`invalid_args`, the reason in the error log) and not applied on join even if granted earlier. VIP Core groups are not affected. |
| `flute_allow_raw` | `0` | Run console commands from the site; `0` = structured actions only. |
| `flute_http_timeout` | `10` | HTTP timeout, seconds. |
| `flute_events` | `player.join,player.quit,player.death,round.end,map.start` | Events sent to the site; `chat.message` is available but off (personal data). |
| `flute_stats` | `1` | Send `player.stats` (see "Player figures"). |
| `flute_chat_prefix` | `{green}[Flute]{default}` | Chat prefix; tags `{default}` `{green}` `{olive}`. |
| `flute_debug` | `0` | Log every request and command. |

### `addons/sourcemod/configs/flute_connect.cfg` (KeyValues)

`commands` (names, comma-separated; restart to apply),
`command_blacklist` (raw commands with `flute_allow_raw 1`: the line is cut at every `;` and line break, quotes
inside too, each statement loses its quotes and is compared ignoring case and extra spaces, so `say hi; rcon_password x`,
`"RCON_Password" x` and `sm   plugins` are all refused; a statement over 1 KB is refused whole; always refused whatever the config says: `alias,exec,execifexists,bind,rcon_password,rcon,sv_cheats,meta,plugin_load,plugin_unload,sm plugins,sm exts,sm_rcon,sm_execcfg,sm_cvar,sm_flute_setup,flute_url,flute_token,flute_allow_http,flute_allow_raw,flute_allow_admin_groups`; on top of that the default list is `sv_password,quit,exit,_restart,restart,killserver,writeid,writeip`, `changelevel` allowed; aliases already defined in the server's cfg are invisible to the plugin), `integrations` (`auto`/`on`/`off`), `templates`
(override or add console lines; placeholders `{userid} {steamid} {steam2} {steam3} {accountid} {name} {reason}
{minutes} {seconds} {group} {amount}`, plus on ban and gag/mute lines `{admin}` (the site moderator's name, `Flute`
when the site sends none) and `{ref}` (the site's handle of the sanction, may be empty); a line with `{userid}`
needs the player online; site text (`{reason}`, `{admin}`, `{ref}`, `{group}`) and `{name}` are cleaned: no control
characters or line breaks, `"` → `'`, `;` → `,`, `\` → `/`, `{` `}` → `(` `)` (a value never becomes a placeholder), a reason at most 128 bytes, the rest 64), `group_routing`
(`vip:gold` → VIP Core group `gold`, anything else → a SourceMod admin group from `admin_groups.cfg`, granted by the
plugin and re-applied on every join), `currencies` (`credits` → Shop, `exp` → Levels Ranks), `report` (see "Reports").

## Commands

| Command | Who | What |
|---|---|---|
| `!link CODE` | player | Link Steam to the site account (code: profile → Settings → Integrations, valid 10 min). Two steps: the command only claims the code, the account owner confirms it on the site. Until then the player sees the site's message, not "linked". |
| `!balance` | player | Site balance. |
| `!login` | player | One-time sign-in link (chat + console; Source chat links are not clickable). |
| `!menu`, `!flute` | player | Site menu. |
| `!settings` | player | Settings page (`core.settings`). |
| `!report [name]` | player | Report a player: pick them (or give part of the name), then a reason. |
| `sm_flute_setup <url> <token>` | server console / RCON | Save URL + token and connect. Refused from the game. |
| `sm_flute_status` | ROOT | Connection, last sync, queues, last error. |
| `sm_flute_sync` | ROOT | Sync now. |
| `sm_flute_reload` | ROOT | Reload `configs/flute_connect.cfg`. |

## Integrations

Checked against the plugins' sources (September 2026); enabled automatically when the plugin is loaded.

| Site action | Plugin | How |
|---|---|---|
| `ban.apply` / `ban.lift` | SourceBans++ | `sm_ban #userid min "reason"`; offline `sm_addban min STEAM_X "reason"`; `sm_unban STEAM_X` |
| | MaterialAdmin | same; offline `sm_addban STEAM_X min "reason"` (argument order differs) |
| | none | SourceMod `BanClient` / `BanIdentity` / `RemoveBan` |
| `comms.*` | SourceComms++ (sbpp_comms), MaterialAdmin | `sm_gag`/`sm_mute #userid min "reason"`, `sm_ungag`/`sm_unmute`, online only; offline waits for join |
| | none | built-in timed block of chat (commands still allowed) and voice, stored on disk |
| `group.*` with `vip:` | VIP Core (R1KO) | `sm_addvip "[U:1:N]" "group" seconds` (with `sm_vip_time_mode 0`), `sm_delvip`; works offline |
| other `group.*` | SourceMod | admin group from `admin_groups.cfg`, temporary admin on join; expiry from `expires_at` |
| `vip.reload` | VIP Core | `sm_refresh_vips` |
| `economy.*` credits | Shop Core (R1KO) | `sm_givecredits` / `sm_takecredits #userid N`, online only |
| `economy.*` exp | Levels Ranks | native `LR_ChangeClientValue`, online only |
| `admin.reload` | SourceMod / SB++ / MA | `sm_reloadadmins` |

`economy.*` and `vip.reload` are reported in `capabilities` only when something can execute them. Unknown actions are
answered `failed: unsupported_action`.

The built-in lines do not use `{admin}`: `sm_ban`, `sm_addban`, `sm_unban`, `sm_gag`, `sm_mute` of SourceBans++,
SourceComms++ and MaterialAdmin take no admin name, so a sanction from the site is booked on the console. If your
admin system can do more, override the line in `templates`.

## Sanctions issued on the server

A ban, gag or mute an admin issued or lifted in game (or with the admin system's console command) is sent to the
site as `ban.issued`, `ban.lifted`, `comms.issued`, `comms.lifted`: the player, reason, length, admin, `source`.
These four are always sent: `flute_events` does not filter them. The only sources are the admin systems' own
events; typed commands are not intercepted.

| Admin system | What the plugin sees | `source` |
|---|---|---|
| SourceMod (basebans and any plugin going through `BanClient` / `BanIdentity` / `RemoveBan`), only when neither SourceBans++ nor MaterialAdmin is loaded | online and SteamID bans, unbans | `sourcemod` |
| SourceBans++ (`SBPP_OnBanPlayer`) | a ban of an online player | `sourcebans` |
| SourceComms++ (`SourceComms_OnBlockAdded` / `SourceComms_OnBlockRemoved`) | gag, mute, silence and an admin lifting them | `sourcecomms` |
| MaterialAdmin (`MAOnClientBanned`, `MAOnClientAddBanned`, `MAOnClientUnBanned`, `MAOnClientMuted`, `MAOnClientUnMuted`) | online and offline bans, unbans, gag/mute and lifting them | `materialadmin` |

What the plugin cannot see, because the admin system does not announce it: SourceBans++ offline bans (`sm_addban`)
and unbans (`sm_unban`); "until the player leaves" blocks of SourceComms++ and MaterialAdmin (they have no length).
SourceMod's stock `basecomm` only announces "muted / unmuted" (no length, reason or admin) and fires inside
SourceComms++, so it is not sent. Sanctions that ran out are not sent.

A sanction the server applied on a site action comes back from the admin system as the same event. The plugin
remembers such an action for 30 seconds: the event goes to the site with the action's `ref` (the site takes it as
a confirmation), and is not sent at all when the action had no `ref`. The `ref` is also kept with the built-in
chat/voice block in the state file.

## Player figures: `tags` and `player.stats`

`player.death` carries `tags`, which tell how the killer made this kill, when the game reports it:

| Game | Words | Source |
|---|---|---|
| CS:GO | `first_blood`, `no_scope`, `thru_smoke`, `wallbang`, `blind`, `domination`, `revenge` | `first_blood` is the first kill of an enemy in the round, counted by the plugin (reset on `round_start`); the rest are the `noscope`, `thrusmoke`, `penetrated`, `attackerblind`, `dominated`, `revenge` fields of `player_death` |
| CS:S | `first_blood`, `domination`, `revenge` | of these fields, the CS:S `player_death` has only `dominated` and `revenge` |
| TF2 | `domination`, `revenge` | `death_flags` bits `TF_DEATHFLAG_KILLERDOMINATION`, `TF_DEATHFLAG_KILLERREVENGE` |

`tags` are sent only when the killer is a player (not a bot, not the world, not the victim).

`player.stats` carries what deaths do not: one event per player, the difference since their previous
`player.stats`, only the counters that moved.

| Game | Counters | Source |
|---|---|---|
| CS:GO, CS:S | `shots`, `hits`, `damage`, `mvp`, `bombs_planted`, `bombs_defused`, `bombs_exploded`, `hostages`, `teamkills`, `suicides` | `weapon_fire`; `player_hurt` (`dmg_health`); `round_mvp`; `bomb_planted` / `bomb_defused` / `bomb_exploded` (the explosion counts for the planter); `hostage_rescued`; `player_death` |
| TF2 | `damage`, `teamkills`, `suicides` | `player_hurt` (`damageamount`), `player_death` |
| L4D2 | `damage` | `player_hurt` (`dmg_health`): damage to players of the other team, special infected bots included; common infected are not players and do not count |
| others | — | nothing is sent |

- `shots` and `hits` are firearms only: knives, grenades, fire and the bomb do not count; the pellets of one
  shotgun shot are one hit per victim. `hits` and `damage` count against enemies only.
- `suicides`: the player killed themself (`kill`, their own grenade); a death by the world (a fall) does not
  count. `teamkills`: a kill of a teammate.
- Nothing is counted during warmup (CS:GO `m_bWarmupPeriod`, TF2 waiting for players `m_bInWaitingForPlayers`) or
  for bots. `player.death` is not sent during warmup either, nor for a TF2 Dead Ringer fake death.
- Kills, headshots, weapons and `tags` are not repeated here: the site reads them from `player.death`.
- Sent at round end, when the player leaves and at map end, through the same queue as every other event. A game
  without rounds would send once a minute; today every game that has counters has rounds, so that timer idles. `id` = `s-<run>-<span>-<SteamID64>`: the run as for other events, the span a
  number the plugin never reuses until it restarts. A batch sent twice adds once.
- Counters live in memory: unloading the plugin or a server crash loses the span not sent yet, like any other
  unsent event.
- Off: `flute_stats 0`. The event is not part of the `flute_events` list, so that list does not switch it off.

## Reports: `!report`

`!report` opens the list of the other players on the server (bots and the reporter are not in it), then the list of
reasons; `!report <name>` skips the first list (part of the name is enough, SourceMod's usual target matching).
The site gets `chat.report` through the usual event queue, with its own `id`, whatever
`flute_events` says: `target` (Steam), `target_name`, `reason` (the code), `map`, `match_id`, `round`
(CS:GO only, see "Match"), `target_stats` `{kills, deaths}` from the scoreboard and `recent_chat` (the suspect's
last chat lines, oldest first, `{at, text, team}`). Chat is kept in memory only, per player, dropped when they leave,
and leaves the server only inside a report about them; commands (`!…`, `/…`) are not kept.

`configs/flute_connect.cfg` → `report`:

| Key | Default | Meaning |
|---|---|---|
| `enabled` | `1` | `0` = the command does nothing (another plugin may own the name) |
| `reasons` | `wallhack,aimbot,abuse,grief,other` | Codes the site receives, in menu order. The site files a code by the words in it (`wall`, `aim` → cheat; `abuse`, `toxic` → abuse; `grief`, `team` → grief; anything else → other). The label is the phrase `Reason <code>` in `translations/flute_connect.phrases.txt` (en, ru, ua), or the code itself |
| `same_target_seconds` | `300` | One report about the same player per this many seconds |
| `max_reports`, `window_seconds` | `3`, `600` | At most this many reports from one player in this many seconds |
| `chat_lines`, `chat_seconds` | `10`, `300` | Last chat lines sent along (0 = none, at most 20), only those younger than this |

The command name is `commands` → `report` (default `sm_report`). Limits count by Steam account and survive a
reconnect, but not a plugin reload. The player is told when a report is sent and how long to wait when limited.

## Match

On every map start the plugin starts a match: `id` = 16 random lowercase hex characters, `map`, `started_at` (UTC).
Every sync carries `match` `{id, map, started_at, round?, teams?}` until the map ends.

- `teams` `[{key, name, score}]` on CS:GO, CS:S, TF2 and DoD:S (`t`/`ct` on Counter-Strike, the game's team name elsewhere).
- `round` on CS:GO only, and the same number FluteSourceDemos writes as `round_num`: `m_totalRoundsPlayed` + 1 while
  a round is on, `m_totalRoundsPlayed` between its end and the next round start (CS:GO counts the round before it
  fires `round_end`; `mp_restartgame` resets it). None during warmup. Elsewhere the recorder numbers rounds by the
  sum of team scores read at round end, so a draw or a stalemate keeps the number, and a round in progress cannot
  know its number yet: `round` is left out rather than sent wrong.

### For plugin authors: `FluteConnect_GetMatchId`

`scripting/include/flute_connect.inc` (in the release zip under `addons/sourcemod/scripting/include/`):

```sourcepawn
#undef REQUIRE_PLUGIN
#include <flute_connect>

char id[17];
if (LibraryExists("flute_connect") && FluteConnect_GetMatchId(id, sizeof(id)))
{
	// id is the match id the site knows: tag your own data with it
}
```

`native bool FluteConnect_GetMatchId(char[] buffer, int maxlen)` returns `false` and an empty buffer between maps.
The library is `flute_connect`; without `REQUIRE_PLUGIN` the native is optional and your plugin loads without
FluteSourceConnect.

## Delivery

Each command is acked in the next sync (`done` / `failed` + reason / `deferred`). Executed ids are kept 24 h, so a
re-delivered id is acked `done` without running again. `delay` and `expires_at` are honoured. Offline target →
`deferred`, and nothing is kept locally: the site stays the source of truth. A join triggers a sync ~1 s later;
the site sees the player and re-delivers `require_online` commands (their deferral carries no `retry_in`), so a
command cancelled or expired on the site meanwhile never runs. Actions that need a player but came without
`require_online` are deferred with `retry_in: 60`. State (pending delays, unsent acks, the 24 h dedupe list)
survives map changes and restarts: `addons/sourcemod/data/flute_connect_state.json`.

## Transport security

RIPExt 1.3.2 checks the site's TLS certificate (libcurl 7.75 + mbedTLS, `CURLOPT_CAINFO` = `configs/ripext/ca-bundle.crt`,
peer and host checks never switched off), but takes `http://` and follows redirects, https to http included. So the
token never goes on the wire, and every request and answer is signed:

- a request carries `X-Flute-Key` (the first 32 hex of sha256(sha256(token)), which does not give the token back),
  `X-Flute-Timestamp` (ms), a fresh `X-Flute-Nonce` and `X-Flute-Signature: sha256=…`, an HMAC-SHA256 over the
  timestamp, method, path with query, body hash and nonce. There is no `Authorization` header. The body hash covers
  the exact bytes on the wire: RIPExt serialises the body with the same `json_dumps(…, 0)` as `JSONObject.ToString`.
  The server clock must be within 60 s of the site (the plugin logs a warning above 30 s);
- only an answer with the site's valid signature for that nonce is accepted (same key; constant-time comparison, the
  body is parsed after the check). An answer without a valid signature is a network failure: nothing in it is run,
  queued acks and events are kept, the retry backs off;
- a signed `401` or `429` leaves the queue alone too: anybody who saw the nonce could have asked the site for it. A
  signed `400`/`422` is the site's own refusal of that batch: it is dropped instead of being resent forever;
- a plain unsigned `401` is how the site answers a key id it does not know (a reset token). The plugin only reports it
  in `last_error`: a man in the middle can answer exactly the same.

A signed answer over 64 KB cannot be verified, so it is refused, with a line in the error log. An `http://` `flute_url`
is refused (by `sm_flute_setup` and from the cfg) unless `flute_allow_http 1`.

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `last_error=not configured` | Run `sm_flute_setup` in the server console. |
| `http:// is refused` | The site URL is `http://`: use `https://` (or `flute_allow_http 1` for a site on this machine). |
| `the site refused the key id` | The site does not know the key id: the token was reset. Copy it again and run `sm_flute_setup`. |
| `sm_flute_setup` from the game: `runs only in the server console` | By design: run it in the server console or over RCON. |
| `the answer is not signed by the site` | The answer did not come from the site, or the site does not sign answers. Nothing from it was run. |
| `401 invalid_signature` | The server clock is off by > 60 s (enable NTP). |
| `429` | Rate limited; the plugin waits `Retry-After`. |
| `network_error`, DNS/SSL errors | Outbound HTTPS blocked or DNS broken on the host. |
| "Steam ID is not verified yet" | Steam has not authorised the player (or `sv_lan 1`); unverified players are not reported. |
| Empty menu | The site has no menu entries for this server. |
| A site command "does nothing" | An offline player's command is acked `deferred` and waits on the site until they join; `flute_debug 1` logs the line; `failed: invalid_args` = stopped by `command_blacklist`. |
| `group.add` → `invalid_args` | The group has the `z` or `m` flag (see `flute_allow_admin_groups`), or it is missing from `admin_groups.cfg` (or `vip:` without VIP Core). |
| `Unable to load extension "rip.ext"` | RIPExt missing or wrong platform build. |

Known: Source reconnects players on map change, so `player.quit`/`player.join` are also sent on map change.
On TF2 `round.end` is taken from `teamplay_round_win`, the round event TF2 plugins rely on.

## Build from source

From `connect/`:

```
bash tools/build.sh                 # fetches SourceMod 1.12 + RIPExt into .tools/, writes plugins/flute_connect.smx
SM_BRANCH=1.11 bash tools/build.sh
bash tools/package.sh               # dist/FluteSourceConnect.zip
SPCOMP=… SPSHELL=… bash tools/run-pure-tests.sh   # SHA-256/HMAC/ISO-8601/SteamID, player.stats, tags, report limits in the bare SourcePawn VM
python3 tools/mock_flute.py --port 18080          # a local site stand-in that signs its answers
```

## Which plugin for which game

| Game | Plugin | Menu renderer |
|---|---|---|
| CS2 | FluteCS2Connect (CounterStrikeSharp / SwiftlyS2) | framework menu / Panorama, chat fallback |
| CS:GO, CS:S, TF2, L4D/L4D2, DoD:S, HL2DM | **FluteSourceConnect** (SourceMod) | SourceMod menu: numbered lines, 7 per page (6 on CS:GO), `label_short` followed by ` »` / ` [150 ₽]` / ` [On]` / ` (reason)`, no images |
| CS 1.6 | FluteCS16Connect (AMX Mod X) | AMXX `newmenu`: numbered lines, 7 per page, `\y \r \w` colours |
| Minecraft | [flute-minecraft](https://github.com/Flute-CMS/flute-minecraft) (Paper, Folia, Fabric, NeoForge) | inventory GUI (item icons, lore descriptions) |
| Rust | [flute-rust](https://github.com/Flute-CMS/flute-rust) (Oxide/uMod, Carbon) | per platform |

Other games: [all plugins](https://github.com/Flute-CMS).

## License

GPL-3.0, see [LICENSE](../../LICENSE).
