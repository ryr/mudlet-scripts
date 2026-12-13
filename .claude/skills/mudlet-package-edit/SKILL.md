---
name: mudlet-package-edit
description: "Правка пакета sow в mudlet-scripts (scripts/, triggers/, aliases/): шапка элемента, граница sowvar/sow, сборка и установка через make. Use when adding or fixing a Mudlet trigger, alias or script, or when a change must reach the open Mudlet profile and survive profile saves."
---

# Правка пакета `sow`

Источник истины — файлы этого репозитория, а не редактор Mudlet: правки у элементов
пакета в клиенте перезапишутся следующей установкой, экспорта из Mudlet нет. Полные
правила — `AGENTS.md` (§3–§5), здесь рабочая выжимка.

## 1. Цикл правки

1. Правим файл в `scripts/`, `triggers/` или `aliases/`.
2. `make check` — стенды (`botHarness`, `reconnectHarness`, `rebindHarness`) и разбор шапок
   обоих пакетов в `--dry-run`; Mudlet не нужен.
3. `make install-package` — пересборка `build/sow.mpackage` (+ `sow-vars.mpackage` с
   бутстрапом таблицы `sowvar`) и установка в **открытый** профиль через MCP
   (`make install PROFILE=<имя>` — если профиль не активный).
4. Проверка в живом клиенте — скилл `mudlet-live-check`. `make check` не ловит ошибки
   времени выполнения: тесты гоняют логику бота со стабами, а не Mudlet.

`make package` только собирает пакет. `bot/` ставится отдельно — `make install-bot`.

## 2. Шапка файла

Шапка — только комментарии до тела; парсер читает её до первой незнакомой строки,
поэтому пустых строк между ключами быть не должно. Пример
`triggers/mudMapper/roomExitsCatch.lua`:

```lua
-- regex: ^\[ Exits: (?<exits>[NESWUD\(\)\s]+) \]$
-- regex: ^\[ Exits: (?<exits>None!) \]$
-- name: roomExitsCatch
-- group: mudMapper
-- order: 1
-- active: yes

sow.MudMapper.update_room(matches.exits)
```

- типы паттернов: `regex` (PCRE, `(?<name>…)` → `matches.name`), `exact`, `substring`,
  `start`, `lua`; у триггера несколько паттернов возможны, тело одно;
- `-- command:` — `mCommand` триггера / `command` алиаса;
- `-- name:` и `-- group:` (вложенность через `/`, `(root)` — без группы); путь файла =
  группа, имя файла = имя элемента;
- `-- order:` влияет только на порядок в документе (Mudlet не получает `<order>`); скрипт
  `sow` сборщик принудительно ставит первым — он создаёт обе таблицы;
- флаги триггеров: `multiline`, `filter`, `colorizer`, `color`, `color-fg`, `color-bg`,
  `perl-slash-g`, `sound`;
- пример алиаса: `aliases/mudMapper/pathfinder.lua` (`-- regex:` с `(?<cmd>гмуть|муть)`,
  `-- name: pathfinder`, `-- group: mudMapper`).

## 3. Граница данных и кода

Обе таблицы создаются в `scripts/sow.lua` (order 1, грузится первым).

| Куда | Что | Сохраняется в профиле |
|---|---|---|
| `sowvar` | только данные: числа, строки, булево, таблицы без функций | **да** — группа `sowvar` в Variables |
| `sow` | только код: функции и модули (`sow.MudMapper`) | нет, живёт в памяти |
| `local` | то, что нужно одному файлу: плашки, вспомогательные функции | нет |

```lua
sowvar.group_count = sowvar.group_count or 1     -- данные, профиль главнее
function sow.sendUnique(cmd) ... end             -- код: в sowvar его быть не должно
local Mapper = sow.module("MudMapper")           -- модуль: методы + состояние
```

Одна функция внутри сохраняемой таблицы помечает всю глобальную переменную
недостоверной (`LuaInterface.cpp:818-823`), после чего `XMLexport` перестаёт писать поля,
добавленные в рантайме. Лимит: таблица > 10 000 элементов несохраняема.

- **новое поле** — `sowvar.myValue = ...`; корень `sowvar` в профиле создаёт
  `make install-package` (вариант `--with-vars`), без него Mudlet поля не пишет;
- **новая настройка** — `sowvar.mapperWalkTimeout = sowvar.mapperWalkTimeout or 90`, чтобы
  не затереть значение пользователя;
- **новая функция** — `function sow.имя(...)`; **модуль** — `local M = sow.module("M")`;
- **транзиентное состояние не сохранять** (`walking`, `last_vnum`): после перезапуска
  залипнет в старом значении;
- **не переименовывать** глобалы `line`, `matches`, `multimatches`, `command` — Mudlet
  подставляет их только на время вызова; `sowvar.line` вернул бы мусор;
- не переименовывать существующие поля `sowvar` без миграции — значения уже в профиле.

## 4. Ловушки (проверены на практике)

- строковый обработчик события компилируется в глобальном окружении: писать
  `registerAnonymousEventHandler("sysLoadEvent", "sow.MudMapper.f")`, не `"MudMapper.f"`;
- `label:setClickCallback(toggleMapper)` — передавать функцию, не имя строкой;
- дубли обработчиков: id хранить в модуле и снимать `killAnonymousEventHandler(id)` перед
  повторной регистрацией (см. `scripts/mudMapper/core.lua`); потерянные id живут до
  перезагрузки профиля (лечится `resetProfile()`);
- секреты только плейсхолдерами `${MUD_ACCOUNT}`, `${MUD_PASSWORD}`,
  `${MUD_CHAR_<КЛАСС>_<N>}` — значения в `.env`; `make package` **падает**, если значения
  нет. Исключение `${MUD_CLASSES}`: карта «имя → класс» собирается из `MUD_CHARS` всегда.

## 5. Смотри также

- `AGENTS.md` §3–§5 — формат, `sowvar`/`sow`, подводные камни;
- `README.md` «Данные и код»;
- скилл `mudlet-live-check` — проверка результата в живом профиле.
