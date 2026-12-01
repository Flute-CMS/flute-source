<a href="https://flute-cms.com">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/banner-dark.png">
    <img alt="flute-source, plugin for Flute CMS" src=".github/banner-light.png">
  </picture>
</a>

<p align="center">
  Connects a Source game server (CS:GO, CS:S, TF2, L4D/L4D2, DoD:S, HL2DM) to a Flute CMS site through SourceMod, and records SourceTV demos. Outbound HTTPS only, no open ports, no RCON.
</p>

<p align="center">
  <a href="LICENSE"><img alt="License: GPL-3.0" src="https://img.shields.io/badge/license-GPL--3.0-blue"></a>
  <a href="https://www.sourcemod.net"><img alt="SourceMod" src="https://img.shields.io/badge/SourceMod-1.11%20%7C%201.12-555"></a>
</p>

<p align="center"><b>English</b> · <a href="README.ru.md">Русский</a></p>

<p align="center">
  <img src=".github/demo.gif" width="420" alt="The site menu in the SourceMod skin, as the admin panel previews it">
</p>

## Features

- <img src=".github/icons/server-square.svg" width="18" height="18" align="top"> Sends the site the map and online players on every sync, plus the current match id.
- <img src=".github/icons/programming.svg" width="18" height="18" align="top"> Runs site commands: console lines and actions (kick, messages, ban, mute, gag, admin groups, VIP, Shop credits, Levels Ranks exp, admin and VIP reload). Duplicates never run twice; commands for offline players wait until they join.
- <img src=".github/icons/bell.svg" width="18" height="18" align="top"> Reports joins, quits, deaths with `tags`, round ends, map starts, `player.stats`, and bans, gags and mutes issued in game.
- <img src=".github/icons/link-round.svg" width="18" height="18" align="top"> `!link CODE` links the account, `!login` gives a one-time sign-in link, `!balance` shows the site balance.
- <img src=".github/icons/flag.svg" width="18" height="18" align="top"> `!report` sends a report with the match, round, the target's score and last chat lines.
- <img src=".github/icons/widget.svg" width="18" height="18" align="top"> `!menu` (`!flute`) opens the site menu with SourceMod menus.

## What the site needs

| Plugin feature | Site module | Price |
|---|---|---|
| Account linking, sign-in link, site balance, site menu, online players | Flute core | free |
| Bans, mutes and gags | [Sentinel](https://flute-cms.com) | paid |
| Player statistics | [Stats](https://flute-cms.com) | free |
| Player reports | [Reports](https://flute-cms.com) | paid |
| Granting groups and privileges | [GiveCore](https://flute-cms.com) | free |
| Demos: recording, viewing, 2D and 3D replay | [Demos](https://flute-cms.com) | paid |

## Requirements

- SourceMod 1.11 or 1.12 with Metamod:Source for your game.
- [RIPExt](https://github.com/ErikMinekus/sm-ripext/releases) 1.3.x for the connection; [SteamWorks](https://github.com/KyleSanderson/SteamWorks) 1.2.3c for demos.

## Install

1. Install RIPExt into the game folder (`addons/sourcemod/extensions/rip.ext.*`).
2. Download `flute-source-sourcemod-1.0.0.zip` from [Releases](https://github.com/Flute-CMS/flute-source/releases) and unpack it into the game folder.
3. On the site: Admin → Servers → your server → **GameLink** → copy the token.
4. In the server console:

   ```
   sm_flute_setup https://your-site.example flute_srv_xxxxxxxx
   ```

   It saves both into `cfg/sourcemod/flute_connect.cfg` and connects. `sm_flute_status` should show `configured=yes` and a recent `last_sync`.

## Settings

`cfg/sourcemod/flute_connect.cfg` (generated). The ConVars you change first:

| ConVar | Default | Meaning |
|---|---|---|
| `flute_allow_raw` | `0` | run console commands from the site; `0` leaves structured actions only |
| `flute_allow_http` | `0` | allow an `http://` site address (only for a site on this machine) |
| `flute_allow_admin_groups` | `0` | let the site grant admin groups with the root (z) or rcon (m) flag |
| `flute_stats` | `1` | send `player.stats` |

The token never leaves the server: every request carries the key id and a signature, and the plugin runs nothing from an unsigned answer. `sm_flute_setup` works only in the server console.

`flute_events` sets which events go to the site (by default `player.join,player.quit,player.death,round.end,map.start`). Command names, the command blacklist, integrations, templates and group routing live in `addons/sourcemod/configs/flute_connect.cfg`. Everything: [docs/connect](docs/connect/README.md).

## Demos

Viewing and handling demos on the site needs the paid [Demos](https://flute-cms.com) module.

A second plugin records SourceTV demos, adds per-round metadata (kills, assists, headshots, damage, chat, scores) and uploads them to the site with the same protocol as the CS2 and CS 1.6 recorders.

1. Install SteamWorks (`addons/sourcemod/extensions/SteamWorks.ext.so`).
2. Download `flute-source-demos-sourcemod-1.0.0.zip` from [Releases](https://github.com/Flute-CMS/flute-source/releases) and unpack it into the game folder.
3. Set `demos_site` and `demos_token` in `cfg/sourcemod/flute_demos.cfg`.
4. Change the map twice on the first install (once if `tv_enable 1` is already in `server.cfg`). `demos_status` should show `steam_ready=1`, and the next round start begins a recording.

Per-game behaviour and limits: [docs/demos](docs/demos/README.md).

## Links

[Flute CMS](https://flute-cms.com) · [All plugins](https://github.com/Flute-CMS) · [Connect docs](docs/connect/README.md) · [Demos docs](docs/demos/README.md) · License: [GPL-3.0](LICENSE)
