<a href="https://flute-cms.com">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/banner-dark.png">
    <img alt="flute-source, плагин для Flute CMS" src=".github/banner-light.png">
  </picture>
</a>

<p align="center">
  Связывает игровой сервер на Source (CS:GO, CS:S, TF2, L4D/L4D2, DoD:S, HL2DM) с сайтом на Flute CMS через SourceMod и записывает демки SourceTV. Только исходящий HTTPS, без открытых портов и RCON.
</p>

<p align="center">
  <a href="LICENSE"><img alt="License: GPL-3.0" src="https://img.shields.io/badge/license-GPL--3.0-blue"></a>
  <a href="https://www.sourcemod.net"><img alt="SourceMod" src="https://img.shields.io/badge/SourceMod-1.11%20%7C%201.12-555"></a>
</p>

<p align="center"><a href="README.md">English</a> · <b>Русский</b></p>

<p align="center">
  <img src=".github/demo.gif" width="420" alt="Меню сайта в скине SourceMod, как его показывает предпросмотр в админке">
</p>

## Что умеет

- <img src=".github/icons/server-square.svg" width="18" height="18" align="top"> При каждой синхронизации передаёт сайту карту и игроков онлайн, а также id текущего матча.
- <img src=".github/icons/programming.svg" width="18" height="18" align="top"> Выполняет команды сайта: консольные строки и действия (кик, сообщения, бан, mute, gag, админ-группы, VIP, кредиты Shop, опыт Levels Ranks, перезагрузка админов и VIP). Повторы не выполняются дважды, команды для игроков не в сети ждут их входа.
- <img src=".github/icons/bell.svg" width="18" height="18" align="top"> Сообщает о входах, выходах, смертях с `tags`, концах раундов, старте карты, шлёт `player.stats`, а также баны, gag и mute, выданные в игре.
- <img src=".github/icons/link-round.svg" width="18" height="18" align="top"> `!link КОД` привязывает аккаунт, `!login` даёт одноразовую ссылку для входа, `!balance` показывает баланс на сайте.
- <img src=".github/icons/flag.svg" width="18" height="18" align="top"> `!report` отправляет жалобу с матчем, раундом, счётом и последними строками чата игрока.
- <img src=".github/icons/widget.svg" width="18" height="18" align="top"> `!menu` (`!flute`) открывает меню сайта через меню SourceMod.

## Что нужно на сайте

| Функция плагина | Модуль сайта | Цена |
|---|---|---|
| Привязка аккаунта, ссылка для входа, баланс, меню сайта, игроки онлайн | Ядро Flute | бесплатный |
| Баны, муты и гэги | [Sentinel](https://flute-cms.com) | платный |
| Статистика игроков | [Stats](https://flute-cms.com) | бесплатный |
| Жалобы на игроков | [Reports](https://flute-cms.com) | платный |
| Выдача групп и привилегий | [GiveCore](https://flute-cms.com) | бесплатный |
| Демки: запись, просмотр, 2D- и 3D-повтор | [Demos](https://flute-cms.com) | платный |

## Требования

- SourceMod 1.11 или 1.12 с Metamod:Source для вашей игры.
- [RIPExt](https://github.com/ErikMinekus/sm-ripext/releases) 1.3.x для связи с сайтом; [SteamWorks](https://github.com/KyleSanderson/SteamWorks) 1.2.3c для демок.

## Установка

1. Установите RIPExt в папку игры (`addons/sourcemod/extensions/rip.ext.*`).
2. Скачайте `flute-source-sourcemod-1.0.0.zip` из [Releases](https://github.com/Flute-CMS/flute-source/releases) и распакуйте в папку игры.
3. На сайте: Админка → Серверы → ваш сервер → **GameLink** → скопируйте токен.
4. В консоли сервера:

   ```
   sm_flute_setup https://ваш-сайт.example flute_srv_xxxxxxxx
   ```

   Команда сохранит адрес и токен в `cfg/sourcemod/flute_connect.cfg` и подключится. `sm_flute_status` должен показать `configured=yes` и свежий `last_sync`.

## Настройки

`cfg/sourcemod/flute_connect.cfg` (создаётся сам). Что меняют в первую очередь:

| ConVar | По умолчанию | Смысл |
|---|---|---|
| `flute_allow_raw` | `0` | выполнять консольные команды сайта; `0` оставляет только типовые действия |
| `flute_allow_http` | `0` | разрешить адрес сайта с `http://` (только для сайта на этой же машине) |
| `flute_allow_admin_groups` | `0` | разрешить сайту выдавать админ-группы с флагом root (z) или rcon (m) |
| `flute_stats` | `1` | слать `player.stats` |

Токен не покидает сервер: в каждом запросе id ключа и подпись, а из неподписанного ответа плагин ничего не выполняет. `sm_flute_setup` работает только в консоли сервера.

`flute_events` задаёт, какие события уходят на сайт (по умолчанию `player.join,player.quit,player.death,round.end,map.start`). Имена команд, чёрный список, интеграции, шаблоны и маршрутизация групп задаются в `addons/sourcemod/configs/flute_connect.cfg`. Всё подробно: [docs/connect](docs/connect/README.ru.md).

## Демки

Для просмотра и работы демок на сайте нужен платный модуль [Demos](https://flute-cms.com).

Второй плагин записывает демки SourceTV, добавляет данные по раундам (убийства, помощи, хедшоты, урон, чат, счёт) и загружает их на сайт тем же протоколом, что и запись демок для CS2 и CS 1.6.

1. Установите SteamWorks (`addons/sourcemod/extensions/SteamWorks.ext.so`).
2. Скачайте `flute-source-demos-sourcemod-1.0.0.zip` из [Releases](https://github.com/Flute-CMS/flute-source/releases) и распакуйте в папку игры.
3. Укажите `demos_site` и `demos_token` в `cfg/sourcemod/flute_demos.cfg`.
4. При первой установке смените карту дважды (один раз, если `tv_enable 1` уже есть в `server.cfg`). `demos_status` должен показать `steam_ready=1`, а со следующего раунда начнётся запись.

Поведение в разных играх и ограничения: [docs/demos](docs/demos/README.ru.md).

## Ссылки

[Flute CMS](https://flute-cms.com) · [Все плагины](https://github.com/Flute-CMS) · [Документация связи](docs/connect/README.ru.md) · [Документация демок](docs/demos/README.ru.md) · Лицензия: [GPL-3.0](LICENSE)
