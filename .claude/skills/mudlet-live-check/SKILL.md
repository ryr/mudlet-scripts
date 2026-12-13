---
name: mudlet-live-check
description: "Проверка изменений в живом профиле Mudlet через MCP (make lua / bot/tools/mudlet_mcp.py): сохранение sowvar, поиск кода в данных, XML профиля. Use when verifying that a field really persists, debugging a runtime Lua error, or comparing profile state before and after a change."
---

# Проверка в живом профиле Mudlet

Единственный способ поймать ошибки рантайма: `make check` гоняет стабы, а не Mudlet.
Профиль должен быть **открыт**, AI-доступ (MCP) включён.

## 1. Транспорт

```sh
make lua CMD='print(getProfileName())'
make lua PROFILE=sowmud.ru CMD='print(msdp.ROOM.VNUM)'
python3 bot/tools/mudlet_mcp.py 'print(#sowvar)'
python3 bot/tools/mudlet_mcp.py --file /tmp/q.lua
python3 bot/tools/mudlet_mcp.py --json 'return 1+1'
```

- порт и токен Mudlet кладёт в `~/.config/mudlet/mcp-server.json` (Windows:
  `%APPDATA%/mudlet/mcp-server.json`); протокол — HTTP POST `/mcp`, MCP `2026-07-28`,
  без `initialize`;
- пустой `PROFILE` = активный профиль клиента.

## 2. Что возвращается

Только `print()` и возвращаемые значения. `echo`/`cecho`/`decho` в ответ **не** попадают,
ошибки Mudlet печатает в консоль профиля — просить у пользователя текст ошибки оттуда.
По умолчанию код должен быть читающим: `send()`/`permScript()` меняют живой профиль.

## 3. Рецепты

**Поля `sowvar` и конкретное значение:**

```lua
local n = 0 for k in pairs(sowvar) do n = n + 1 end print(n)
print(rawget(sowvar, "group_count"))
```

**Не протёк ли код в данные** (классическая опечатка `sowvar.` вместо `sow.`):

```lua
for k, v in pairs(sowvar) do
  if type(v) == "function" then print("ФУНКЦИЯ В ДАННЫХ: " .. k) end
end
local function hf(t, d) d = d or 0 if d > 2 then return false end
  for _, v in pairs(t) do
    if type(v) == "function" then return true end
    if type(v) == "table" and hf(v, d + 1) then return true end
  end
  return false
end
for k, v in pairs(sowvar) do
  if type(v) == "table" and hf(v) then print("ПРОТЕКЛО: " .. k) end
end
```

Пусто — всё в порядке. Иначе перенести код в `sow` (функция) или в `local` (объект).

**Новое поле действительно сохраняется:**

```lua
sowvar.проверка = 1
print(saveProfile())
```

затем в XML свежего сейва:

```sh
ls -t ~/.config/mudlet/profiles/<профиль>/current/*.xml | head -1
xmllint --xpath 'string(//VariableGroup[name="sowvar"]/*[name="проверка"]/value)' <свежий.xml>
```

Убрать за собой: `sowvar.проверка = nil print(saveProfile())`.

**Что лежит в `sow` (в профиль не попадает):**

```lua
local o = {} for k, v in pairs(sow) do o[#o+1] = k .. ":" .. type(v) end
print(table.concat(o, " "))
```

**Сравнить состояние до/после:** выгрузить список имён полей через `xmllint` в два файла
и сравнить `comm` — видно ровно `+N` и `-0`.

## 4. Где состояние профиля

- самый свежий `*.xml` по mtime в `~/.config/mudlet/profiles/<профиль>/current/`
  (macOS/Linux; `Host::loadProfileSave`, `QDir::Time`) — его и грузит клиент;
- без `saveProfile()` изменения остаются только в памяти и теряются при выходе;
- группа `sowvar` должна существовать в профиле: её создаёт `make install-package`
  (вариант `sow-vars.mpackage`).

## 5. Осторожность

- код исполняется в живом профиле: по умолчанию только `print`/`display`, игровые команды
  и `permScript` меняют состояние;
- после любой мутации — `saveProfile()` и проверка XML, иначе изменение потеряется;
- залипшие обработчики событий и сломанное состояние лечатся `resetProfile()`.
