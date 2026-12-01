# FluteSourceConnect

[English version](README.md)

Плагин SourceMod, который связывает игровой сервер на движке Source с сайтом на **Flute CMS** через GameLink API
(`/api/v1/link/*`). Игры: CS:GO, CS:S, TF2, L4D/L4D2, DoD:S, HL2DM и другие игры с SourceMod 1.11+.
Для CS2 есть [FluteCS2Connect](https://github.com/Flute-CMS/flute-cs2), для CS 1.6 есть [FluteCS16Connect](https://github.com/Flute-CMS/flute-cs16).

Сервер сам ходит на сайт (только исходящий HTTPS, без открытых портов и RCON):

- Синхронизация каждые `next_sync` секунд: онлайн, карта, игроки; в ответе приходят команды к выполнению;
- Команды с сайта: консольные строки (`raw`) и действия (кик, сообщения, бан/мут/гаг, группы админов, VIP,
  кредиты магазина, опыт Levels Ranks, перезагрузка админов/VIP); доставка «хотя бы раз» с защитой от повторов;
- Игрок оффлайн: команда подтверждается `deferred` и остаётся на сайте, сайт пришлёт её снова после входа;
- Игровые команды: `!link КОД`, `!balance`, `!login`, `!menu` (`!flute`), `!settings`, `!report`;
- Жалобы: `!report` отправляет `chat.report` с матчем, раундом, счётом подозреваемого и его последними сообщениями;
- Матч: новый id матча на каждой карте, уходит в синхронизации, другие плагины читают его через `FluteConnect_GetMatchId`;
- Меню сайта в игре (страницы, кнопки с ценой, переключатели, подтверждения) через стандартные меню SourceMod;
- События для модулей сайта: вход/выход, смерть (с `tags`), конец раунда, смена карты, `player.stats`
  (выстрелы, попадания, урон, MVP, бомбы, заложники; пачками в синхронизации);
- Санкции с сервера: бан, гаг и мут, выданные или снятые админом в игре, уходят на сайт;
- Токен не уходит в сеть: запросы несут id ключа и подпись HMAC-SHA256, ответы сайта проверяются по подписи.


## Требования

| Что | Версия | Зачем |
|---|---|---|
| SourceMod | 1.11 или 1.12 | |
| MetaMod:Source | под вашу игру | нужен SourceMod |
| [RIPExt (REST in Pawn)](https://github.com/ErikMinekus/sm-ripext/releases) | 1.3.x (1.3.2 для Linux/Windows, для macOS последняя 1.3.1) | HTTPS + JSON |

RIPExt выбран потому, что это поддерживаемое расширение с HTTPS (libcurl) и JSON в одном пакете. SteamWorks
умеет HTTP, но без JSON; sm-json (clugg) даёт чистый JSON без HTTP. Криптографии в SourceMod нет, поэтому
SHA-256/HMAC реализованы на SourcePawn (`scripting/flute/pure.sp`) и проверены тест-векторами FIPS/RFC 4231 и
вектором из протокола Flute.

## Установка

1. Установите RIPExt: распакуйте архив в папку игры (`addons/sourcemod/extensions/rip.ext.*`).
2. Скачайте `flute-source-sourcemod-<version>.zip` из [Releases](https://github.com/Flute-CMS/flute-source/releases) и распакуйте в папку игры, либо скопируйте вручную:
   `plugins/flute_connect.smx` → `addons/sourcemod/plugins/`,
   `configs/flute_connect.cfg` → `addons/sourcemod/configs/`,
   `translations/flute_connect.phrases.txt` → `addons/sourcemod/translations/`.
3. В админке сайта откройте **Серверы → сервер → GameLink** и скопируйте токен `flute_srv_…`.
4. В консоли сервера:
   ```
   sm_flute_setup https://ваш-сайт.ru flute_srv_xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
   ```
   Команда запишет адрес и токен в `cfg/sourcemod/flute_connect.cfg` и сразу подключится. Работает только из
   консоли сервера или по RCON: из игры её не выполнить даже админу. Адрес должен начинаться с `https://`.
5. Проверка: `sm_flute_status` должен показать `configured=yes`, `last_sync` несколько секунд назад и `last_error=-`.

Подключение GameLink на странице сервера в админке Flute (Серверы → сервер → Плагины):

![Подключение GameLink в админке Flute](../images/connect-ru.webp)

Игроки привязывают игровой аккаунт в профиле: Настройки → Привязанные аккаунты → «Получить код».

![Привязка игрового аккаунта в профиле](../images/profile-link-ru.gif)

## Настройка

### `cfg/sourcemod/flute_connect.cfg` (создаётся автоматически)

| ConVar | По умолчанию | Описание |
|---|---|---|
| `flute_url` | — | Адрес сайта, например `https://example.com` (без `/api/...`). Сайт в подпапке тоже подходит: `https://example.com/forum`. |
| `flute_token` | — | Токен сервера `flute_srv_…`. Не показывается клиентам (`FCVAR_PROTECTED`). |
| `flute_allow_http` | `0` | Разрешить адрес `http://`. Только для сайта на этой же машине или в доверенной сети. |
| `flute_allow_admin_groups` | `0` | Разрешить сайту выдавать через `group.add` группы админов с флагом `z` (root) или `m` (rcon). Без него такая группа не выдаётся (`invalid_args`, причина в логе ошибок) и не применяется при входе, даже если выдана раньше. Группы VIP Core не затрагиваются. |
| `flute_allow_raw` | `0` | Выполнять консольные команды с сайта. При `0` только структурированные действия. |
| `flute_http_timeout` | `10` | Таймаут HTTP, секунд. |
| `flute_events` | `player.join,player.quit,player.death,round.end,map.start` | Какие события слать на сайт. Ещё есть `chat.message` (выключено: это личные данные). |
| `flute_stats` | `1` | Слать `player.stats` (см. «Цифры игроков»). |
| `flute_chat_prefix` | `{green}[Flute]{default}` | Префикс в чате; теги `{default}` `{green}` `{olive}`. |
| `flute_debug` | `0` | Логировать каждый запрос и команду. |

### `addons/sourcemod/configs/flute_connect.cfg` (KeyValues)

- `commands`: имена команд (`sm_link` даёт `!link` и `/link`), через запятую. Меняются после рестарта.
- `command_blacklist`: запрещённые консольные команды с сайта (при `flute_allow_raw 1`). Строка режется на
  части по `;` и переводам строки (и внутри кавычек тоже), в каждой части убираются кавычки, регистр и лишние
  пробелы не важны, поэтому не пройдут ни `say hi; rcon_password x`, ни `"RCON_Password" x`, ни `sm   plugins`.
  Часть длиннее 1 КБ отвергается целиком. Всегда, независимо от конфига, запрещены: `alias,exec,execifexists,bind,rcon_password,rcon,sv_cheats,meta,plugin_load,plugin_unload,sm plugins,sm exts,sm_rcon,sm_execcfg,sm_cvar,sm_flute_setup,flute_url,flute_token,flute_allow_http,flute_allow_raw,flute_allow_admin_groups`. В `command_blacklist` по умолчанию сверх этого: `sv_password,quit,exit,_restart,restart,killserver,writeid,writeip`; `changelevel` разрешён. Алиасы, которые уже
  заданы в cfg сервера, плагин не видит: не держите там алиасов на опасные команды, если включаете `flute_allow_raw`.
- `integrations`: `auto` / `on` / `off` для каждой интеграции.
- `templates`: переопределить консольную строку интеграции или добавить свою (переименованная команда, другой
  магазин). Плейсхолдеры: `{userid} {steamid} {steam2} {steam3} {accountid} {name} {reason} {minutes} {seconds}
  {group} {amount}`; в строках бана и гага/мута ещё `{admin}` (имя модератора сайта, `Flute`, если сайт его не
  прислал) и `{ref}` (идентификатор санкции на сайте, может быть пустым). Строка с `{userid}` требует, чтобы игрок
  был онлайн. Текст с сайта (`{reason}`, `{admin}`, `{ref}`, `{group}`) и `{name}` подставляются очищенными:
  без управляющих символов и переводов строки, `"` → `'`, `;` → `,`, `\` → `/`, `{` `}` → `(` `)` (значение не станет плейсхолдером), причина не длиннее 128 байт,
  остальное не длиннее 64.
- `group_routing`: куда отправлять `group.add`. `vip:gold` → группа `gold` в VIP Core, остальное → группа
  админов SourceMod (`admin_groups.cfg`), которую плагин выдаёт сам и восстанавливает при каждом входе.
- `currencies`: куда идёт валюта сайта, `credits` → Shop, `exp` → Levels Ranks.
- `report`: жалобы, см. «Жалобы».

## Команды

| Команда | Кто | Что делает |
|---|---|---|
| `!link КОД` | игрок | Привязать Steam к аккаунту на сайте (код: профиль → Настройки → Интеграции, живёт 10 минут). Привязка в два шага: команда только заявляет код, владелец аккаунта подтверждает её на сайте. До этого игрок видит сообщение сайта, а не «привязано». |
| `!balance` | игрок | Баланс на сайте. |
| `!login` | игрок | Одноразовая ссылка входа на сайт (в чат и консоль, потому что ссылки в чате Source не кликабельны). |
| `!menu`, `!flute` | игрок | Меню сайта. |
| `!settings` | игрок | Страница настроек (`core.settings`). |
| `!report [ник]` | игрок | Пожаловаться на игрока: выбрать его (или указать часть ника), потом причину. |
| `sm_flute_setup <url> <token>` | консоль сервера / RCON | Записать адрес и токен, подключиться. Из игры не выполняется. |
| `sm_flute_status` | ROOT | Состояние: подключение, последняя синхронизация, очереди, последняя ошибка. |
| `sm_flute_sync` | ROOT | Синхронизироваться сейчас. |
| `sm_flute_reload` | ROOT | Перечитать `configs/flute_connect.cfg`. |

## Интеграции

Команды сверены с исходниками плагинов (сентябрь 2026). Включаются автоматически, если плагин загружен.

| Действие сайта | Плагин | Как выполняется |
|---|---|---|
| `ban.apply` / `ban.lift` | SourceBans++ | `sm_ban #userid мин "причина"`; оффлайн `sm_addban мин STEAM_X "причина"`; `sm_unban STEAM_X` |
| | MaterialAdmin | то же, оффлайн `sm_addban STEAM_X мин "причина"` (другой порядок аргументов) |
| | без плагина банов | `BanClient` / `BanIdentity` / `RemoveBan` (basebans SourceMod) |
| `comms.gag` / `comms.mute` / `comms.unblock` | SourceComms++ (sbpp_comms), MaterialAdmin | `sm_gag`/`sm_mute #userid мин "причина"`, `sm_ungag`/`sm_unmute`; только онлайн, оффлайн ждёт входа |
| | без плагина | собственная блокировка: чат (кроме команд `!`/`/`) и голос, со сроком, хранится на диске |
| `group.add` / `group.remove` с `vip:` | VIP Core (R1KO) | `sm_addvip "[U:1:N]" "группа" секунды` (секунды при `sm_vip_time_mode 0`), `sm_delvip`; работает оффлайн |
| `group.add` / `group.remove` прочие | SourceMod | группа админов из `admin_groups.cfg`, временный админ при входе; срок берётся из `expires_at` |
| `vip.reload` | VIP Core | `sm_refresh_vips` |
| `economy.*` (credits) | Shop Core (R1KO) | `sm_givecredits` / `sm_takecredits #userid N`, только онлайн |
| `economy.*` (exp) | Levels Ranks | native `LR_ChangeClientValue`, только онлайн |
| `admin.reload` | SourceMod / SB++ / MA | `sm_reloadadmins` |

`economy.*` и `vip.reload` сообщаются сайту в `capabilities` только если есть чем их выполнить: сайт не продаст
то, что сервер не выдаст. Неизвестное действие получает `failed: unsupported_action`.

Готовые строки не используют `{admin}`: `sm_ban`, `sm_addban`, `sm_unban`, `sm_gag`, `sm_mute` в SourceBans++,
SourceComms++ и MaterialAdmin не принимают имя админа, поэтому санкция с сайта записывается на консоль. Если ваша
админка умеет больше, переопределите строку в `templates`.

## Санкции, выданные на сервере

Бан, гаг или мут, которые админ выдал или снял в игре (или командой админки в консоли), уходят на сайт событиями
`ban.issued`, `ban.lifted`, `comms.issued`, `comms.lifted`: игрок, причина, срок, админ, `source`. Эти четыре
события отправляются всегда, список `flute_events` на них не действует. Источником служат только собственные события
админок, набранные команды плагин не перехватывает.

| Админка | Что видит плагин | `source` |
|---|---|---|
| SourceMod (basebans и любой плагин через `BanClient` / `BanIdentity` / `RemoveBan`), только когда не загружены SourceBans++ и MaterialAdmin | бан онлайн и по SteamID, разбан | `sourcemod` |
| SourceBans++ (`SBPP_OnBanPlayer`) | бан игрока онлайн | `sourcebans` |
| SourceComms++ (`SourceComms_OnBlockAdded` / `SourceComms_OnBlockRemoved`) | гаг, мут, silence и их снятие админом | `sourcecomms` |
| MaterialAdmin (`MAOnClientBanned`, `MAOnClientAddBanned`, `MAOnClientUnBanned`, `MAOnClientMuted`, `MAOnClientUnMuted`) | бан онлайн и оффлайн, разбан, гаг/мут и их снятие | `materialadmin` |

Чего плагин не видит, потому что админка об этом не сообщает: в SourceBans++ оффлайн-бан (`sm_addban`) и разбан
(`sm_unban`); в SourceComms++ и MaterialAdmin блокировку «до выхода с сервера» (у неё нет срока). Штатный
`basecomm` SourceMod сообщает только «заглушён / снято» (без срока, причины и админа) и срабатывает внутри
SourceComms++, поэтому не отправляется. Истёкшие санкции не отправляются.

Санкция, которую сервер применил по действию сайта, возвращается от админки тем же событием. Плагин 30 секунд
помнит такое действие: событие уходит на сайт с `ref` действия (сайт считает его подтверждением), а если `ref` не
было, не уходит вовсе. `ref` также хранится со встроенной блокировкой чата/голоса в файле состояния.

## Цифры игроков: `tags` и `player.stats`

Если игра это сообщает, `player.death` несёт `tags`: как убийца сделал это убийство.

| Игра | Слова | Откуда |
|---|---|---|
| CS:GO | `first_blood`, `no_scope`, `thru_smoke`, `wallbang`, `blind`, `domination`, `revenge` | `first_blood` означает первое убийство противника в раунде, его считает плагин (сброс на `round_start`); остальные берутся из полей `noscope`, `thrusmoke`, `penetrated`, `attackerblind`, `dominated`, `revenge` события `player_death` |
| CS:S | `first_blood`, `domination`, `revenge` | в `player_death` CS:S из этих полей есть только `dominated` и `revenge` |
| TF2 | `domination`, `revenge` | биты `death_flags`: `TF_DEATHFLAG_KILLERDOMINATION`, `TF_DEATHFLAG_KILLERREVENGE` |

`tags` уходят, только если убил игрок (не бот, не мир и не сам погибший).

В `player.stats` идёт то, чего нет в смертях: одно событие на игрока, разница с его прошлым `player.stats`, только
сдвинувшиеся счётчики.

| Игра | Счётчики | Откуда |
|---|---|---|
| CS:GO, CS:S | `shots`, `hits`, `damage`, `mvp`, `bombs_planted`, `bombs_defused`, `bombs_exploded`, `hostages`, `teamkills`, `suicides` | `weapon_fire`; `player_hurt` (`dmg_health`); `round_mvp`; `bomb_planted` / `bomb_defused` / `bomb_exploded` (взрыв засчитывается поставившему); `hostage_rescued`; `player_death` |
| TF2 | `damage`, `teamkills`, `suicides` | `player_hurt` (`damageamount`), `player_death` |
| L4D2 | `damage` | `player_hurt` (`dmg_health`): урон по игрокам другой команды, особые заражённые-боты тоже; обычные заражённые не игроки и не считаются |
| остальные | — | ничего не отправляется |

- `shots` и `hits` считают только огнестрел: нож, гранаты, огонь и бомба не в счёт; дробь одного выстрела даёт одно
  попадание по каждой жертве. `hits` и `damage` считаются только по противнику.
- `suicides`: игрок убил сам себя (`kill`, своя граната); смерть от мира (падение) не считается.
  `teamkills`: убийство игрока своей команды.
- Ничего не считается в разминке (CS:GO `m_bWarmupPeriod`, ожидание игроков в TF2 `m_bInWaitingForPlayers`) и за
  ботов. `player.death` в разминке тоже не отправляется, как и ложная смерть от Dead Ringer в TF2.
- Убийства, хедшоты, оружие и `tags` сюда не повторяются: их сайт берёт из `player.death`.
- Отправка идёт в конце раунда, при выходе игрока и в конце карты, через ту же очередь, что и остальные события. В
  игре без раундов она шла бы раз в минуту; сейчас у всех игр со счётчиками раунды есть, так что этот таймер простаивает. `id` = `s-<запуск>-<отрезок>-<SteamID64>`: запуск такой же, как у других событий,
  отрезок означает номер, который плагин не повторяет до перезапуска. Повторно отправленная пачка не удваивается.
- Счётчики живут в памяти: выгрузка плагина или падение сервера теряют неотправленный отрезок, как и остальные
  неотправленные события.
- Выключить: `flute_stats 0`. Этого события нет в списке `flute_events`, поэтому этот список его не отключает.

## Жалобы: `!report`

`!report` показывает список остальных игроков на сервере (без ботов и без самого игрока), затем список причин;
`!report <ник>` пропускает первый список (хватит части ника, поиск обычный для SourceMod). На сайт уходит
`chat.report` через общую очередь событий, со своим `id`, независимо от `flute_events`:
`target` (Steam), `target_name`, `reason` (код), `map`, `match_id`, `round` (только CS:GO, см. «Матч»),
`target_stats` `{kills, deaths}` из таблицы счёта и `recent_chat` (последние сообщения подозреваемого, от старых к
новым, `{at, text, team}`). Чат хранится только в памяти, по игроку, стирается при его выходе и покидает сервер только
внутри жалобы на него; команды (`!…`, `/…`) не сохраняются.

`configs/flute_connect.cfg` → `report`:

| Ключ | По умолчанию | Что значит |
|---|---|---|
| `enabled` | `1` | При `0` команда ничего не делает (имя может занимать другой плагин) |
| `reasons` | `wallhack,aimbot,abuse,grief,other` | Коды, которые получает сайт, в порядке меню. Сайт относит код к категории по словам в нём (`wall`, `aim` → читы; `abuse`, `toxic` → оскорбления; `grief`, `team` → гриф; остальное → другое). Подписью служит фраза `Reason <код>` в `translations/flute_connect.phrases.txt` (en, ru, ua), иначе сам код |
| `same_target_seconds` | `300` | Одна жалоба на одного и того же игрока раз в столько секунд |
| `max_reports`, `window_seconds` | `3`, `600` | Не больше стольких жалоб от одного игрока за столько секунд |
| `chat_lines`, `chat_seconds` | `10`, `300` | Сколько последних сообщений приложить (0 значит ни одного, максимум 20), только моложе стольких секунд |

Имя команды задаётся в `commands` → `report` (по умолчанию `sm_report`). Лимиты считаются по Steam-аккаунту и переживают
перезаход, но не перезагрузку плагина. Игрок видит, что жалоба ушла, а при лимите узнаёт, сколько ждать.

## Матч

На каждой карте плагин начинает матч: `id` из 16 случайных шестнадцатеричных символов в нижнем регистре, `map`,
`started_at` (UTC). Каждая синхронизация несёт `match` `{id, map, started_at, round?, teams?}`, пока
карта идёт.

- `teams` `[{key, name, score}]` есть в CS:GO, CS:S, TF2 и DoD:S (`t`/`ct` в Counter-Strike, в остальных играх имя команды в игре).
- `round` есть только в CS:GO, и это тот же номер, который FluteSourceDemos пишет в `round_num`: `m_totalRoundsPlayed` + 1,
  пока раунд идёт, и `m_totalRoundsPlayed` от его конца до начала следующего (CS:GO засчитывает раунд до `round_end`;
  `mp_restartgame` сбрасывает счётчик). В разминке номера нет. В остальных играх запись нумерует раунды суммой счёта
  команд в конце раунда, ничья сохраняет номер, и идущий раунд своего номера ещё не знает: `round` не отправляется,
  чтобы не отправлять неверный.

### Для авторов плагинов: `FluteConnect_GetMatchId`

`scripting/include/flute_connect.inc` (в архиве релиза лежит в `addons/sourcemod/scripting/include/`):

```sourcepawn
#undef REQUIRE_PLUGIN
#include <flute_connect>

char id[17];
if (LibraryExists("flute_connect") && FluteConnect_GetMatchId(id, sizeof(id)))
{
	// id — тот же id матча, что знает сайт: помечайте им свои данные
}
```

`native bool FluteConnect_GetMatchId(char[] buffer, int maxlen)` между картами возвращает `false` и пустую строку.
Библиотека называется `flute_connect`; без `REQUIRE_PLUGIN` натив необязательный, и ваш плагин грузится без FluteSourceConnect.

## Как доставляются команды

- Каждая команда подтверждается (`ack`) в следующей синхронизации: `done`, `failed` (с причиной) или `deferred`.
- Выполненные id хранятся 24 часа: повторно пришедшая команда подтверждается `done` без повторного выполнения.
- `delay`: ожидание перед выполнением; `expires_at`: после этого момента команда не выполняется (`failed: expired`).
- Игрок оффлайн → `deferred`, локальной копии нет: источником истины остаётся сайт. Вход игрока запускает синхронизацию
  примерно через секунду, сайт видит игрока и присылает `require_online`-команды заново (для них `retry_in` не
  отправляется). Поэтому команда, отменённая или истёкшая на сайте за это время, не выполнится. Действия, которым
  нужен игрок, но пришедшие без `require_online`, откладываются с `retry_in: 60`.
- Ожидающие `delay`, неотправленные подтверждения и список выполненных id переживают смену карты и рестарт:
  `addons/sourcemod/data/flute_connect_state.json`.

## Защита связи

RIPExt 1.3.2 проверяет TLS-сертификат сайта (libcurl 7.75 + mbedTLS, `CURLOPT_CAINFO` = `configs/ripext/ca-bundle.crt`,
проверка пира и имени не отключается), но пускает `http://` и идёт по редиректам, в том числе с https на http. Поэтому
токен в сеть не уходит, а каждый запрос и ответ подписан:

- запрос несёт `X-Flute-Key` (первые 32 hex от sha256(sha256(токен)), по ним токен не восстановить),
  `X-Flute-Timestamp` (мс), свежий `X-Flute-Nonce` и `X-Flute-Signature: sha256=…` (HMAC-SHA256 от времени, метода,
  пути с query, хэша тела и nonce). Заголовка `Authorization` нет. Хэш считается по точным байтам тела: RIPExt
  сериализует тело тем же `json_dumps(…, 0)`, что и `JSONObject.ToString`. Часы сервера должны отличаться от сайта
  не больше чем на 60 с (плагин пишет в лог, если разница > 30 с);
- принимается только ответ с верной подписью сайта для этого nonce (тот же ключ; сравнение за постоянное время, разбор
  тела идёт после проверки). Ответ без подписи или с неверной считается сбоем сети: из него ничего не выполняется,
  очередь подтверждений и событий сохраняется, повтор идёт с растущей паузой;
- подписанные `401` и `429` тоже не трогают очередь: их мог запросить у сайта любой, кто видел nonce. Подписанный
  `400`/`422` означает настоящий отказ сайта в этой пачке: она выбрасывается, чтобы не повторять её вечно;
- обычный `401` без подписи: так сайт отвечает на незнакомый id ключа (токен сброшен). Плагин только пишет об этом в
  `last_error`: посредник может ответить точно так же.

Подписанный ответ больше 64 КБ проверить нельзя, поэтому он отвергается, в логе будет об этом строка. `flute_url` с
`http://` плагин не принимает (ни в `sm_flute_setup`, ни в cfg) без `flute_allow_http 1`.

## Решение проблем

| Симптом | Причина / что делать |
|---|---|
| `last_error=not configured` | Не заданы `flute_url` / `flute_token`: `sm_flute_setup`. |
| `http:// is refused` | Адрес сайта с `http://`: укажите `https://` (или `flute_allow_http 1` для сайта на этой машине). |
| `the site refused the key id` | Сайт не знает id ключа: токен сброшен. Скопируйте его заново и выполните `sm_flute_setup`. |
| `401 invalid_signature` | Часы сервера уходят больше чем на 60 с (настройте NTP). |
| `the answer is not signed by the site` | Ответ пришёл не от сайта или сайт не подписывает ответы. Из него ничего не выполнено. |
| `sm_flute_setup` из игры: `runs only in the server console` | Так задумано: выполните в консоли сервера или по RCON. |
| `429` | Слишком частые запросы; плагин сам ждёт `Retry-After`. |
| `network_error`, `Couldn't resolve host`, SSL | Проверьте DNS/файрвол исходящего HTTPS; RIPExt 1.3.x использует свои CA-сертификаты. |
| «Steam ID ещё не подтверждён» | Steam ещё не авторизовал игрока (или сервер в `sv_lan 1`). Неподтверждённые игроки не отправляются на сайт. |
| Меню пустое | На сайте нет пунктов меню для этого сервера, или модули не зарегистрированы. |
| Команда с сайта «не выполняется» | Команда для оффлайн-игрока подтверждается `deferred` и ждёт на сайте до его входа. `flute_debug 1` покажет строку. `failed: invalid_args` в админке значит, что строку остановил `command_blacklist`. |
| `group.add` → `invalid_args` | У группы флаг `z` или `m` (см. `flute_allow_admin_groups`), или группы нет в `admin_groups.cfg` (или маршрут `vip:` без VIP Core). |
| Нет `rip.ext` | `[SM] Unable to load extension "rip.ext"`: не установлен RIPExt или не та платформа. |

Известное поведение: при смене карты Source переподключает игроков, поэтому `player.quit`/`player.join` приходят и
на смену карты. В TF2 `round.end` берётся из `teamplay_round_win`: по этому событию раунды TF2 читают и другие плагины.

## Сборка из исходников

Из папки `connect/`:

```
bash tools/build.sh                 # SourceMod 1.12 + RIPExt качаются в .tools/, результат plugins/flute_connect.smx
SM_BRANCH=1.11 bash tools/build.sh
bash tools/package.sh               # dist/FluteSourceConnect.zip
SPCOMP=… SPSHELL=… bash tools/run-pure-tests.sh   # SHA-256/HMAC/ISO-8601/SteamID, player.stats, tags, лимиты жалоб в чистой VM SourcePawn
python3 tools/mock_flute.py --port 18080          # локальная замена сайта, подписывает ответы
```

## Какой плагин для какой игры

| Игра | Плагин | Меню |
|---|---|---|
| CS2 | FluteCS2Connect (CounterStrikeSharp / SwiftlyS2) | нативное меню фреймворка / Panorama, иначе чат |
| CS:GO, CS:S, TF2, L4D/L4D2, DoD:S, HL2DM | **FluteSourceConnect** (SourceMod) | меню SourceMod: нумерованные строки, 7 на страницу (6 на CS:GO), `label_short` и справа ` »` / ` [150 ₽]` / ` [Вкл]` / ` (причина)`, без картинок |
| CS 1.6 | FluteCS16Connect (AMX Mod X) | `newmenu` AMXX: нумерованные строки, 7 на страницу, цвета `\y \r \w` |
| Minecraft | [flute-minecraft](https://github.com/Flute-CMS/flute-minecraft) (Paper, Folia, Fabric, NeoForge) | инвентарь-GUI (картинки-иконки, описания) |
| Rust | [flute-rust](https://github.com/Flute-CMS/flute-rust) (Oxide/uMod, Carbon) | по возможностям платформы |

Другие игры: [все плагины](https://github.com/Flute-CMS).

## Лицензия

GPL-3.0, см. [LICENSE](../../LICENSE).
