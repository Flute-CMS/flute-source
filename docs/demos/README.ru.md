# FluteSourceDemos

[English version](README.md)

Плагин SourceMod, который пишет демки SourceTV, собирает метаданные по раундам (убийства, ассисты, хедшоты,
урон, чат, счёт, игроки с SteamID64) и загружает всё на сайт Flute. Это порт [плагина для CS2](https://github.com/Flute-CMS/flute-cs2/blob/main/docs/demos/README.ru.md) на Source 1 с теми же шагами загрузки и той же
схемой метаданных: один бэкенд принимает демки CS2, Source и CS 1.6
(для CS 1.6 есть [FluteCS16Demos](https://github.com/Flute-CMS/flute-cs16)).

Игры: CS:GO (legacy), CS:S, TF2, DoD:S и другие игры на SourceMod с событиями раундов. Особенности по играм:
[Отличия от CS2](#отличия-от-cs2).

## Возможности

- Запись начинается сама на старте раунда: одна `.dem` на матч без участия админа; остановка по концу матча,
  `changelevel`/`map` и концу карты.
- JSON-метаданные по раундам: убийства (оружие, хедшот, ассистент, доп. поля CS:GO), чат, статистика игроков, счёт.
- Голос в SourceTV: SourceTV «слышит» всех игроков (`SetListenOverride`), поэтому голос попадает в `.dem`.
- Загрузка по шагам: `init`, части по 2 МиБ, `complete`, один запрос за раз, повторы через 2/5/15/30/60 с, затем
  паузы по 120 с, пока сервер работает; 429 и 5xx повторяются, остальные 4xx окончательные.
- Подписанная загрузка: токен не покидает сервер. В каждом запросе id ключа, время, свежий nonce и HMAC по точному
  телу, а в расчёт идёт только ответ, который сайт подписал под этот nonce (см. [Защита связи](#защита-связи)).
- Восстановление после падения: пары `<uuid>.dem` и `<uuid>.json` на диске догружаются на следующей карте; снимок
  метаданных переписывается каждый раунд.
- Запись, в которую не зашёл ни один живой игрок, удаляется, а не загружается.
- Предупреждение при очереди больше 5 загрузок, ошибка при 64.
- Битые байты UTF-8 в никах и чате вырезаются, управляющие символы экранируются.
- `demos_status` показывает состояние очереди в консоли или через RCON.

## Требования

| Что | Версия | Зачем |
|---|---|---|
| SourceMod | 1.11 или 1.12 | |
| Metamod:Source | под вашу игру | нужен SourceMod |
| [SteamWorks](https://github.com/KyleSanderson/SteamWorks) | 1.2.3c (32-битные серверы) | HTTP (ISteamHTTP, тот же клиент, что у CS2-плагина) |

Почему SteamWorks, а не RIPExt, как в FluteSourceConnect: RIPExt 1.3.2 не может говорить на этом протоколе.
`HTTPRequest.AppendFormParam` форматирует значение в буфер 8192 байта (`http_natives.cpp`), а `json_data`
реального матча намного больше; бинарное тело возможно только через `UploadFile`, а это `PUT` целого файла
(`CURLOPT_UPLOAD`), тогда как протокол требует `POST` чанками. SteamWorks передаёт поля формы любой длины и сырое
тело `POST`. Как и в CS2, для загрузки нужен вход сервера в Steam
(`steam_ready=1` в `demos_status`).

64-битные серверы (TF2/CS:S x64): официальный релиз SteamWorks только 32-битный, нужна 64-битная сборка
(CI репозитория SteamWorks собирает `pkg-linux-x86_64`). Не проверялось.

## Установка

1. Поставьте SteamWorks (`addons/sourcemod/extensions/SteamWorks.ext.so`).
2. Скачайте `flute-source-demos-sourcemod-<version>.zip` из [Releases](https://github.com/Flute-CMS/flute-source/releases) и распакуйте в папку игры или скопируйте
   `addons/sourcemod/plugins/flute_demos.smx` и `cfg/sourcemod/flute_demos.cfg`.
3. В `cfg/sourcemod/flute_demos.cfg`:
   ```
   demos_site  "https://ваш-сайт"
   demos_token "flute_srv_..."
   ```
   Нужен серверный токен GameLink (Админка → Серверы → GameLink), тот же, что у FluteSourceConnect.
4. При первой установке смените карту дважды (или один раз, если `tv_enable 1` уже в `server.cfg`): плагин
   ставит `tv_enable 1`, а Source 1 поднимает SourceTV только при загрузке карты.
5. Проверка: `demos_status` → `url=https://...`, `steam_ready=1`; `tv_status` показывает SourceTV.

Запись начнётся со следующего раунда.

## Настройка (`cfg/sourcemod/flute_demos.cfg`)

| ConVar | По умолчанию | Описание |
|---|---|---|
| `demos_site` | `""` | Корень сайта Flute, `https://`. Плагин шлёт на `/api/v1/demos/upload?action=init` и т.д. под ним. Если пусто, демки остаются на диске. |
| `demos_token` | `""` | Серверный токен GameLink (`flute_srv_...`). В сеть не уходит: им подписываются запросы и проверяются ответы. Если пусто, загрузка выключена. |
| `demos_allow_http` | `0` | `1` разрешает `http://` в `demos_site`. Только для сайта на этой же машине или в доверенной сети. |
| `demos_voice_capture` | `1` | SourceTV слышит всех игроков во время записи (`tv_relayvoice 1`, `tv_transmitall 1`, listen override). |
| `demos_voice_privacy_notice` | `1` | Флаг `voice.privacy_notice_required` в метаданных для сайта. |

Читается на каждой смене карты. Константы (размер чанка, повторы, таймауты, лимиты очереди) те же, что в CS2:
`scripting/demos/pure.sp` и `scripting/demos/upload.sp`.

## Защита связи

Запросы идут на `POST /api/v1/demos/upload?action=init|chunk|complete`. `init` и `complete` шлют тело формы
(`application/x-www-form-urlencoded`), `chunk` шлёт сырые байты. В каждом запросе:

| Заголовок | Значение |
|---|---|
| `X-Flute-Key` | первые 32 hex от `sha256(sha256(token))`; называет сервер и ничего не раскрывает |
| `X-Flute-Timestamp` | Unix-время в мс; сайт допускает ±60 с, часы сервера должны идти верно |
| `X-Flute-Nonce` | 32 hex, новый на каждый запрос |
| `X-Flute-Signature` | `sha256=` HMAC-SHA256 с ключом `sha256(token)` по `timestamp\nPOST\npath?query\nsha256(body)\nnonce` |

Сайт отвечает `{"signed": "<тело>", "signature": "sha256=…"}`, подпись по `response\nnonce\nstatus\nsha256(тело)`.
Плагин проверяет её и только потом читает тело: `{"ok": true}` двигает загрузку дальше, конверт ошибки
останавливает или повторяет её. Неподписанный 401 значит, что сайт не знает id ключа (неверный `demos_token`):
задача останавливается. Любой другой неподписанный ответ считается сетевой ошибкой и повторяется. Режимов
`X-API-KEY` и Bearer нет.

Хэш чанка в 2 МиБ на SourcePawn считается секундами, поэтому он идёт по несколько миллисекунд за кадр (50 мс, когда
на сервере нет игроков). Большая демка из-за этого грузится медленнее, чем позволяет сеть.

## Команды

| Команда | Что делает |
|---|---|
| `tv_record` (без аргументов) | Управляемая запись: новый uuid, `tv_record "addons/sourcemod/data/demos/<uuid>.dem"`, снимок метаданных. С аргументами команду обрабатывает движок, плагин не вмешивается. |
| `tv_stoprecord` | Дописывает метаданные, затем движок останавливает SourceTV; загрузка ставится в очередь, когда файл перестаёт расти. |
| `demos_status` | `[Demos] queue=N running=0/1 steam_ready=0/1 voice_capture=0/1 url=...`, строка на задачу (`uuid stage chunk retries waiting bytes`) и текущая запись. |

## Файлы

`addons/sourcemod/data/demos/`: `<uuid>.dem` (удаляется после успешной загрузки), `<uuid>.json` (остаётся как
история), `<uuid>.rounds` (сыгранные раунды текущей записи), `*.json.tmp` (временный). Чистку старых файлов
настраивайте сами (см. [Хранение](https://github.com/Flute-CMS/flute-cs2/blob/main/docs/demos/README.ru.md#хранение) в руководстве для CS2).

## Бэкенд

Протокол загрузки и схема метаданных: разделы [Протокол загрузки](https://github.com/Flute-CMS/flute-cs2/blob/main/docs/demos/reference.ru.md#протокол-загрузки) и
[Схема метаданных](https://github.com/Flute-CMS/flute-cs2/blob/main/docs/demos/reference.ru.md#схема-метаданных) справочника плагина для CS2. Плагин
добавляет в корень `platform: "source"` и `game: "<папка игры>"`. Если на сервере стоит плагин связи Flute
(FluteSourceConnect), в корень попадает и `match_id`: сайт привязывает запись точно к своему матчу. Без него поля
нет, всё работает как раньше. `demos/tools/mock_demos.py` в этом репозитории служит рабочим эталонным
приёмником для локальных тестов и подписывает так же, как сайт.

## Отличия от CS2

### Движок

| Тема | Плагин CS2 | Этот плагин (Source 1) |
|---|---|---|
| Включение SourceTV | `tv_enable_dynamic 1` + `tv_enable 1`, работает сразу | `tv_enable 1` действует только со следующей загрузки карты. До неё `tv_record` пропускается с `SourceTV is not active` в журнале ошибок. Пропишите `tv_enable 1` в `server.cfg`, чтобы не менять карту лишний раз. |
| `tv_delay` | — | SourceTV пишет задержанный поток: остановка в конце матча срезает последние `tv_delay` секунд. На сервере с записью ставьте `tv_delay 0` или сохраняйте хвост через `tv_delaymapchange 1` (CS:GO), смирившись с тем, что остановка наступит позже. |
| Голос | перехват `SetClientListening` заставляет GOTV слышать игроков | `SetListenOverride(sourcetv, player, Listen_Yes)` для каждого живого игрока на время записи, плюс `tv_relayvoice 1` и `tv_transmitall 1`. |
| Подсказка для воспроизведения | `tv_listen_voice_indices(_h) -1` | та же подсказка пишется только для CS:GO (там есть эти cvar); в других играх `voice.playback_console` нет. |
| События раунда | `round_start`, `round_end`, `warmup_end` | `round_start` / `teamplay_round_start` (TF2) / `dod_round_start`; `round_end` (`winner`) / `teamplay_round_win` / `dod_round_win` (`team`). Игры без событий раунда (deathmatch в HL2DM) никогда не записываются сами; запускайте `tv_record` без аргументов вручную. |
| Конец матча | `cs_win_panel_match` | `cs_win_panel_match`, `teamplay_game_over`, `tf_game_over`, `dod_game_over`, конец карты, `changelevel`, `map`. |
| Разминка и номер раунда | `CCSGameRules` | CS:GO `m_bWarmupPeriod` / `m_totalRoundsPlayed`; в играх без этих свойств: `warmup=false`, `round_num = score(2) + score(3)`. |
| HTTP | Steam `ISteamHTTP` из движка | расширение SteamWorks, те же вызовы `ISteamHTTP`. |
| Когда запускается восстановление | загрузка плагина + активация Steam | каждый старт карты + `SteamWorks_SteamServersConnected`; uuid в очереди не дублируются. |

### Метаданные

Всё, чего нет в этом списке, совпадает со [схемой метаданных](https://github.com/Flute-CMS/flute-cs2/blob/main/docs/demos/reference.ru.md#схема-метаданных) плагина для CS2.

| Поле | CS2 | Source |
|---|---|---|
| `platform` | нет | `"source"` (новое, необязательное; отсутствие = `"cs2"`) |
| `game` | нет | папка игры: `"csgo"`, `"cstrike"`, `"tf"`, `"dod"`, ... |
| `match_id` | нет | необязательная строка (≤ 64), id матча на сайте от плагина связи Flute (FluteSourceConnect, натив `FluteConnect_GetMatchId`), берётся при начале записи или, если у плагина ещё не было матча, на первом старте раунда записи. Есть и в снимке для восстановления после падения, так что восстановленная загрузка сохраняет свой матч. Без плагина связи поля нет. |
| `map_source` | нет | необязательный `{"fastdl":"<sv_downloadurl>","size":<bytes>,"crc32":"<8 hex>"}`, когда `sv_downloadurl` это адрес http(s), а карта не из Workshop: `size` и `crc32` (IEEE) файла `maps/<map>.bsp`; `crc32` только после того, как файл прочитан целиком (по куску за тик с начала записи). Площадка сайта скачивает оттуда свою карту, чтобы нарисовать радар. |
| `demo_uuid` | `time*1e6 + counter` | тот же формат; счётчик начинается со случайного значения при каждой загрузке плагина |
| `end_time`, `ct_score`, `t_score` | только в итоговом JSON | так же (в снимке для восстановления их нет) |
| `ct_score` / `t_score` | счёт команд CS | `GetTeamScore(3)` / `GetTeamScore(2)`. В TF2 это BLU / RED. |
| значения `team` | `"CT"`/`"T"` | команда 3 → `"CT"`, команда 2 → `"T"` (TF2: BLU/RED, DoD: Axis/Allies переводятся так же, переименовывайте по `game`). Зрителей нет в `players`; в `participants` их `team` равен `""`. |
| `voice.capture_source` | `"SourceTV/GOTV"` | `"SourceTV"` |
| `voice.server_auto_config` | 4 cvar, включая `tv_enable_dynamic` | `tv_enable 1`, `tv_relayvoice 1`, `tv_transmitall 1` |
| `voice.participants` при выключенном голосе | нет | есть: это состав игроков для правила пустой записи |
| `voice.participants[].slot` | слот игрока | индекс клиента − 1 (слот движка) |
| `rounds[]` | добавляется, когда в раунде есть убийства | добавляется, когда в раунде есть убийства или чат |
| `players[].data` | 13 показателей матча CS2 | только `kills`, `deaths`, `assists`, `damage`, `headshot_kills`: плагин считает их по `player_death`/`player_hurt` с начала записи (`equipment_value`, `money_saved`, `kill_reward`, `live_time`, `objective`, `cash_earned`, `utility_damage`, `enemies_flashed` из CS2 не существуют и не отправляются). |
| `events[].data` | все ключи CS2 | всегда `victim`, `attacker`, `assister` (объект или `null`), `weapon`, `headshot`; `dominated`, `revenge`, `wipe`, `penetrated`, `noscope`, `throughsmoke`, `attackerblinded`, `distance` только если они есть в `player_death` игры (в CS:GO почти все, в CS:S/TF2 мало). Хедшоты TF2 берутся из `customkill == 1`. |
| Боты и игроки без аутентификации | `steamid64 "0"` в ссылках событий, нет в `players`/`participants` | так же |

### Пустые записи

Запись отбрасывается (при остановке и при восстановлении), когда `voice.participants` пуст, то есть на сервере не было ни одного живого игрока
с подтверждённым SteamID. В CS2 правило действует только при включённом захвате голоса; здесь всегда,
потому что состав игроков ведётся всегда. Поэтому LAN-сервер (`sv_lan 1`, без SteamID) отбрасывает каждую запись.

## Если что-то не так

| Строка лога или признак | Причина |
|---|---|
| `SourceTV is not active` | `tv_enable 1` действует со следующей загрузки карты. Смените карту или пропишите `tv_enable 1` в `server.cfg`. |
| `steam_ready=0` в `demos_status` | Сервер не вошёл в Steam; загрузки ждут входа. |
| `http=401: the site refused the key id` | Неверный `demos_token`. `.dem` сохраняется: исправьте токен и смените карту, загрузка продолжится. |
| `discarding <uuid> — no players connected` | За время записи не зашёл ни один живой игрок с подтверждённым SteamID; такие демки удаляются намеренно. |
| Нет голоса при просмотре демки CS:GO | Перед `playdemo` выполните `tv_listen_voice_indices -1`. |

## Что ещё не проверено

Запись с живыми игроками (данные раундов, убийств и чата, голос, загрузка живой демки SourceTV) на живом сервере ещё не запускалась, а из поддерживаемых игр запускалась только CS:S, с ботами.

## Сборка из исходников

Из папки `demos/`:

```
bash tools/build.sh                 # SourceMod 1.12 (SM_BRANCH=1.11 для 1.11), предупреждения = ошибки
bash tools/package.sh               # dist/FluteSourceDemos.zip
```

## Лицензия

GPL-3.0, см. [LICENSE](https://github.com/Flute-CMS/flute-source/blob/main/LICENSE).
