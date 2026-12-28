# AGENTS.md — как работать с этим репозиторием

Инструкция для AI-агентов (и людей), которые правят конфиг Mudlet. Пользовательская
дока — [README.md](README.md), бот — [bot/README.md](bot/README.md) (использование)
и [bot/AGENTS.md](bot/AGENTS.md) (внутренности). Этот же файл
доступен как `CLAUDE.md` (симлинк) — для агентов, которые ищут именно такое имя.

**Короткая версия:** источник истины — файлы в репозитории. Правка → `make check` →
`make install-package`. Экспорта из Mudlet нет: клиент ничего не отдаёт обратно,
правки, сделанные в редакторе Mudlet у элементов пакета, будут перезаписаны.

## 1. Что где лежит

| Путь | Что это | Как попадает в Mudlet |
|---|---|---|
| `scripts/`, `triggers/`, `aliases/` | триггеры/алиасы/скрипты профиля, **источник истины** | `make package` → `make install-package` (пакет `sow`) |
| `bot/*.lua`, `bot/aliases/` | бот автопрохождения зон (глобальная таблица `Bot`) | `make package-bot` → `make install-bot` (пакет `sowbot`) |
| `sowui/*.lua` | UI поверх `mudlet-base-ui`: доки/колонки, чат `sowui.chat`, плашки, карта, миникарта (глобал `sowui`) | `make package-ui` → `make install-ui` (пакет `sowui`) |
| `bot/zones/` | маршруты зон, данные профиля | `make sync-zones` (в профиль) / `make import-zones` (из профиля), по дате изменения |
| `maps/<профиль>/` | карта Mudlet по зонам: по файлу `<зона>.lua` на область карты | `make map-export` (из Mudlet) / `make map-import` (в Mudlet) |
| `tools/` | `build_package.py` (сборка, бутстрап `sowvar`), `install_package.py`, `map_sync.py` (экспорт/импорт карт по зонам) | — |
| `bot/tools/` | `sync_zones.py` (зоны в профиль), `import_zones.py` (зоны из профиля), `mudlet_mcp.py` (CLI к MCP) | — |
| `tests/`, `bot/tests/` | стенды без Mudlet | `make test` |
| `docs/` | справочники (цвета Mudlet) | — |
| `build/` | артефакты сборки (`sow.xml`, `sow.mpackage`, `sowbot.*`, `sowui.*`), в `.gitignore` | — |
| `.env` | реальные секреты/персонажи (в `.gitignore`), шаблон — `.env.example` | подстановка при сборке |

## 2. Обязательный рабочий цикл

```sh
# 1. правим файл в scripts/ triggers/ aliases/ (шапка + тело, см. §3)
make check              # тесты + разбор шапок всех пакетов (без Mudlet)
make install-package    # пересборка пакета sowvar + переустановка в открытый профиль (MCP)
# 2. проверяем в живом клиенте (см. §6) — тесты не ловят ошибки времени выполнения
make install-bot        # только если менял bot/ (пакет sowbot + зоны)
make install-ui         # только если менял sowui/ (пакет sowui; PROFILE=sowmud.ru)
```

`make install` = `install-bot` + `install-package`. Профиль должен быть **открыт**
(инструменты работают через MCP-мост Mudlet).

## 3. Формат файла

Шапка — только комментарии, дальше тело (файл остаётся валидным Lua):

```lua
-- regex: ^\[ Exits: (?<exits>[NESWUD]+) \]$   -- можно несколько строк-паттернов
-- command: перевяз                            -- mCommand триггера / command алиаса
-- name: roomExitsCatch
-- group: mudMapper                           -- вложенность через /, (root) — без группы
-- order: 1                                   -- позиция в группе
-- active: yes
-- flags: multiline, filter                   -- только триггеры (см. ниже)
```

- типы паттернов: `regex` (PCRE), `exact`, `substring`, `start`, `lua`;
- флаги триггеров: `multiline`, `filter`, `colorizer`, `color`, `color-fg`, `color-bg`,
  `perl-slash-g`, `sound`;
- путь файла = группа, имя файла = имя элемента;
- `order` влияет только на **порядок в документе** (Mudlet не получает `<order>` и идёт
  по порядку документа). Скрипт `sow` сборщик принудительно ставит первым;
- в шапке не должно быть пустых строк между ключами: парсер читает шапку до первой
  незнакомой строки.

## 4. Данные `sowvar` и код `sow` — главное правило

Обе таблицы создаются в `scripts/sow.lua` (order 1, грузится первым), метатаблиц нет:

| Куда | Что кладём | Сохраняется в профиле |
|---|---|---|
| `sowvar` | **только данные**: числа, строки, булево, таблицы без функций (`sowvar.group_count`, `sowvar.assist_who`, `sowvar.equip_table`, настройки `sowvar.mapperWalkTimeout`) | **да** — группа `sowvar` в Variables |
| `sow` | **только код**: функции (`function sow.sendClear()`, `sow.getAttack = function…`) и модули (`sow.module("MudMapper")`) | нет, живёт в памяти (`sow = sow or {}`) |
| `local` в своём файле | то, что нужно **одному** скрипту: плашки Geyser (`assistLabel`, `mapperLabel` в `sowui/`), вспомогательные функции | нет |

```lua
sowvar.group_count = 14                 -- данные: сохраняется и правится в Variables
function sow.sendUnique(cmd) … end    -- код: в профиль не попадает
local Caster = sow.module("caster")   -- модуль: таблица с методами + состояние
Caster.rotator = sow.createRotator(…) -- объект, нужный нескольким файлам — полем модуля
```

**Почему это не стиль, а требование движка:** при сохранении Mudlet обходит глобальные
переменные, и **одна** несохраняемая величина (функция, объект) внутри глобальной
переменной помечает её целиком недостоверной (`LuaInterface.cpp:818-823`), после чего
`XMLexport` перестаёт писать поля, добавленные в рантайме («ride-along») — то есть новые
поля перестают попадать в профиль. Поэтому код в `sowvar` не кладём **никогда**.
Плюс лимит: таблица > 10 000 элементов несохраняема (`VarUnit::getUnsaveableReason`).

**Разделение по именам, а не по содержимому:** `sow.foo` физически отдельно от `sowvar`,
поэтому одна ошибка (`sowvar.f` вместо `sow.f`, объект Geyser полем данных) ломает сохранение
целой таблицы — аудит-рецепты в §6.

Практика:

- **новое сохраняемое поле** — `sowvar.myValue = ...`; группа `sowvar` в профиле должна уже
  существовать (иначе Mudlet её не сохранит). Её заводит сама установка: если корня в
  профиле нет, `make install-package` ставит вариант пакета с ним (`build/sow-vars.mpackage`);
- **новая настройка** — так, чтобы значение по умолчанию не затирало профиль:
  `sowvar.mapperWalkTimeout = sowvar.mapperWalkTimeout or 90`;
- **новая функция** — `function sow.имя(...)`, никаких `function sowvar.имя(...)`;
- **новый модуль** — `local M = sow.module("МойМодуль")`; снаружи `sow.МойМодуль.метод(...)`;
- **новый объект с методами** — нужен нескольким файлам: полем модуля
  (`Caster.rotator`, снаружи `sow.caster.rotator`); нужен одному скрипту — обычная
  `local`-переменная (плашки `assistLabel`, `mapperLabel` в `sowui/`);
- **нельзя** переносить в `sowvar` и переименовывать `line`, `matches`, `multimatches`,
  `command` — это глобалы, которые Mudlet подставляет только на время вызова скрипта
  триггера/алиаса (`TLuaInterpreter::set_lua_string`); `sowvar.line` вернул бы мусор;
- **транзиентное состояние не сохранять** (пример: `walking`, `last_vnum`) — после
  перезапуска залипнет в старом значении. Сохраняем настройки и данные, не «ход»;
- **не делать таблицу данных > 10 000 элементов** (для кэшей есть свои лимиты,
  например `antiBotMaxCache = 1500`).

## 5. Подводные камни (все проверены на практике)

1. **Строковые обработчики событий.** `registerAnonymousEventHandler(ev, "MudMapper.f")`
   Mudlet компилирует как `return MudMapper.f(...)` в **глобальном** окружении, а глобала
   `MudMapper` нет — модуль лежит в `sow`. Правильно: `"sow.MudMapper.f"`. Иначе —
   `attempt to index global 'MudMapper' (a nil value)` на каждое событие.
   **То же с колбэками плашек:** `label:setClickCallback("toggleMapper")` компилируется
   так же (`[string "toggleMapper"]:1: attempt to call global 'toggleMapper'` на клик) —
   передавайте функцию: `label:setClickCallback(toggleMapper)`. Колбэк нужен одной плашке,
   поэтому и плашка, и функция — `local` в своём скрипте (см. §4).
2. **Дубли обработчиков.** Каждая перезагрузка скрипта заново вызывает
   `registerAnonymousEventHandler`. Id надо хранить в модуле и снимать
   `killAnonymousEventHandler(id)` перед повторной регистрацией (см. `core.lua`).
   Старые обработчики, чьи id потеряны, живут до перезагрузки профиля —
   лечится `resetProfile()`.
3. **Профиль грузит самый свежий `*.xml` по mtime** (`Host::loadProfileSave`, `QDir::Time`).
   Поэтому «где состояние» — самый новый файл в `<profiles>/<профиль>/current/`.
4. **`make check` не видит ошибок рантайма.** Тесты гоняют логику бота со стабами
   (`sowvar = {}, sow = {}`), а не Mudlet. Ошибки вида «attempt to index …» ловятся только в клиенте.
5. **Правки в редакторе Mudlet для элементов пакета бессмысленны** — перезапишутся.
6. **Секреты только через плейсхолдеры.** В файлах — `${MUD_ACCOUNT}`, `${MUD_PASSWORD}`,
   `${MUD_CHAR_<КЛАСС>_<N>}`; значения в `.env`. `make package` **падает**, если значения
   нет, — так и задумано (иначе в профиль уедет литерал). Исключение — `${MUD_CLASSES}`:
   карта «имя → класс» для `triggers/autoEnter/character.lua` собирается из `MUD_CHARS`
   всегда (пустой список даёт `{}`), поэтому новый персонаж/класс — правка только `.env`,
   а флаги классов (`sowvar.is_warrior` … `sowvar.is_necromancer`) выставляет этот триггер.

## 6. Проверка и отладка в живом клиенте

```sh
make lua CMD='print(getProfileName())'                 # Lua в открытом профиле (MCP)
python3 bot/tools/mudlet_mcp.py 'print(sowvar.group_count)'
make lua CMD='print(saveProfile())'                    # сохранить профиль на диск
```

Рецепты:

- **поле действительно сохраняется?** `local n=0 for k in pairs(sowvar) do n=n+1 end print(n)`
  до/после, затем `print(rawget(sowvar,"моё_поле"))`; после `saveProfile()` проверить XML:
  `xmllint --xpath 'string(//VariableGroup[name="sowvar"]/*[name="моё_поле"]/value)' <свежий xml>`;
- **не попал ли код в данные?** (главная ошибка — опечатка `sowvar.` вместо `sow.`)
  ```lua
  for k, v in pairs(sowvar) do if type(v) == "function" then print("ФУНКЦИЯ В ДАННЫХ: " .. k) end end
  ```
  плюс проверка вложенных таблиц:
  ```lua
  local function hf(t,d) d=d or 0 if d>2 then return false end
    for _,v in pairs(t) do if type(v)=="function" then return true end
      if type(v)=="table" and hf(v,d+1) then return true end end return false end
  for k,v in pairs(sowvar) do if type(v)=="table" and hf(v) then print("ПРОТЕКЛО: "..k) end end
  ```
  пусто = всё в порядке; иначе перенести код в `sow` (функция) или в `local` (объект);
- **новое поле сохранилось?** записать `sowvar.проверка = 1`, `saveProfile()`, убедиться, что
  оно появилось в XML, затем убрать (`sowvar.проверка = nil`, снова `saveProfile()`);
- **что в `sow` (в профиль не попадает)?**
  `local o={} for k,v in pairs(sow) do o[#o+1]=k..":"..type(v) end print(table.concat(o," "))`;
- **сравнить состояние до/после изменения**: выгрузить список имён полей `xmllint`-ом и
  сравнить два файла через `comm` — видно ровно `+N` и `-0`.

Ошибки Mudlet печатает в консоль профиля; MCP возвращает только `print()`/возвращаемые
значения, `echo`/`cecho` в ответ не попадают — проси пользователя присылать текст ошибки
из консоли.

## 7. Типовые задачи

- **новый триггер/алиас/скрипт** — файл с шапкой в нужной папке → `make install-package`;
- **новая сохраняемая настройка** — `sowvar.foo = sowvar.foo or <default>` в скрипте-владельце,
  в коде использовать `sowvar.foo` (никаких констант в модулях, если значение хочется менять);
- **новый модуль** — `local M = sow.module("M")` в файле-владельце, снаружи `sowvar.M.x`;
- **правка бота** (`bot/*.lua`, `bot/aliases/*.lua`) — `make install-bot` (пакет `sowbot`
  + синхронизация зон); это же переподнимает `Bot` и перезапускает тик;
- **правка UI** (`sowui/*.lua`) — `make install-ui` (пакет `sowui`: раскладка
  поверх `mudlet-base-ui` в `uiLayout.lua`, слой совместимости `baseui_compat.lua`,
  чат `chat.lua`, раскладка/настройки `layout.lua`, плашки `botPanel`/`autoAssistLabel`/
  `mapperLabel`); нужен установленный пакет `mudlet-base-ui`, EMCO/EMCOChat не нужны.
  Исходник BaseUI не меняется: хуки только в `baseui_compat.lua`, при обновлении
  BaseUI проверяем, что `BaseUI.container`/`BaseUI.sections`/`layoutDock` на месте;
- **новая зона бота** — `bot/zones/<имя>.lua` → `make install-bot` (зоны синхронизируются
  по дате изменения, старые бэкапятся);
- **зону записали в игре** — `make import-zones` (`bot/tools/import_zones.py`): заберёт
  `<профиль>/bot/zones/*.lua` в `bot/zones/` по содержимому и дате, заменяемый файл
  репозитория — в `bot/zones/backup/`; `--dry-run` — только план, `--force` — перезаписать
  более свежий файл репозитория;
- **карта Mudlet (generic_mapper) — в репозиторий или обратно** — `make map-export` /
  `make map-import` (`tools/map_sync.py`): по файлу на каждую непустую область карты в
  `maps/<профиль>/<зона>.lua`. Экспорт сохраняет `roomID`, VNUM-хэши, выходы, special
  exits, stubs, двери, user data, карту комнат и т. п.; импорт обновляет/создаёт комнаты
  из файлов, не удаляя остальные области, перед изменениями кладёт бэкап карты в
  `<профиль>/map_sync_backup/`, в конце сохраняет `map/autosave.dat` и профиль.
  Настройки `generic_mapper` (`map downloads/configs.lua`, `map_save.dat`) не переносятся.
  Одна зона: `python3 tools/map_sync.py import --profile sowmud.ru --zone гален`;
  план: `--dry-run` у `export`/`import`;
- **новый секрет/персонаж** — плейсхолдер в файле + значение в `.env`
  (шаблон в `.env.example`);
- **разбор `attempt to index global 'X' (a nil value)`** — искать `"X."` в строковых
  аргументах (`registerAnonymousEventHandler`, `expandAlias`, `tempTrigger`, …) и
  глобальные присваивания: после переезда в `sowvar` глобалов этих имён больше нет.

## 8. Чего делать нельзя

- добавлять экспорт **кода/пакетов** из Mudlet: репозиторий — единственный источник истины
  для `scripts/`, `triggers/`, `aliases/`, `sowui/`, `bot/`; карты — данные профиля, их
  переносят только `make map-export` / `make map-import` (`tools/map_sync.py`);
- хранить функции/Geyser-объекты внутри сохраняемой части `sowvar`;
- переименовывать Mudlet-глобалы `line`, `matches`, `multimatches`, `command`;
- править `.env` так, чтобы он попал в git (он в `.gitignore`, секреты только там);
- менять профиль через MCP «на живую» без `saveProfile()` и проверки XML — изменения
  потеряются при выходе;
- удалять `tools/`-скрипты «насовсем» без бэкапа: часть из них не в git, копии лежат в
  `~/.cache/mudlet-scripts/`.

## 9. Где проверять поведение движка

Если нужно убедиться, «почему Mudlet так делает», смотри исходники Mudlet (локально —
`~/fun/Mudlet/src`):

| Вопрос | Место |
|---|---|
| какие переменные сохраняются | `LuaInterface::getVars/readSavedVars` (наполняется только из XML/редактора), `VarUnit::savedVars` |
| что нельзя сохранить | `VarUnit::getUnsaveableReason` (функции, ссылки, таблицы > 10 000) |
| почему одна функция ломает всю переменную | `LuaInterface.cpp:818-823` (`mSavedRootsHoldingUnsaveableValues`) |
| как пишется XML | `XMLexport::writeVariable` / `writeVariablePackage` (ride-along, «забор» для недостоверных корней) |
| какой XML грузится | `Host::loadProfileSave` (`QDir::Time`, `entries.at(0)` — самый свежий `*.xml`) |
| глобалы `line`/`matches`/`command` | `TLuaInterpreter::set_lua_string`, `setLineGlobal`, ленивые глобалы |
| когда выполняются скрипты профиля | `Host::loadProfileSave` → `ScriptUnit::compileAll` (после импорта переменных) |

## 10. Стиль правок

Репозиторий русскоязычный: комментарии, сообщения в консоль Mudlet и документация — по-русски.

- в файлах `scripts/triggers/aliases` **не менять шапку** без причины и **не добавлять**
  служебных строк: сборщик читает шапку до первой незнакомой строки;
- тело файла — обычный Lua; форматирование (2 пробела, `local` в начале функции) сохранять;
- в `sowvar` — `snake_case` для полей-данных, `camelCase` для настроек, которые видит
  пользователь (`sowvar.mapperWalkTimeout`), методы модулей — `snake_case` (`goto_vnum`);
- не переименовывать и не «улучшать» существующие поля `sowvar` без миграции: значения уже
  лежат в профиле, переименование = потеря настроек пользователя;
- большие таблицы-константы (списки сообщений, цвета) держать в модуле, а не в `sowvar`.

## 11. Ссылки

- [README.md](README.md) — пользовательская дока: установка, что внутри, данные и код;
- [bot/README.md](bot/README.md) — бот автопрохождения зон: установка, команды, быстрый старт;
- [bot/AGENTS.md](bot/AGENTS.md) — бот изнутри: модель маршрута, формат зоны, движок, отладка;
- [docs/colors.md](docs/colors.md) — цвета в Mudlet (`cecho`, `decho`, `hecho`);
- `Makefile` — все цели с комментариями (`make help`);
- `tools/build_package.py` — формат шапки и сборка (в т. ч. бутстрап `sowvar`);
- `tools/install_package.py`, `tools/map_sync.py`, `bot/tools/sync_zones.py`,
  `bot/tools/import_zones.py` — установка пакетов, карты по зонам, синхронизация и
  импорт зон.

