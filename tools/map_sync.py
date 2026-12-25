#!/usr/bin/env python3
"""Экспорт/импорт карты Mudlet по зонам (областям): <-> maps/<профиль>/<зона>.lua.

Карта хранится в репозитории не одним map.dat, а отдельным читаемым Lua-файлом
на каждую непустую область карты. В файле сохраняются исходные roomID и
VNUM-хэши (`setRoomIDbyHash`), поэтому после импорта бот и MudMapper
продолжают находить комнаты по VNUM.

    export — текущая карта живого профиля -> maps/<профиль>/<зона>.lua
    import — maps/<профиль>/<зона>.lua -> карта живого профиля

Правила:
    - экспорт выгружает каждую непустую область (кроме Default Area -1);
      файлы областей, которых нет в карте, не удаляются;
    - импорт обновляет/создаёт комнаты из файлов, остальные области и лишние
      комнаты в них не удаляет; заменяемые файлы репозитория уходят в
      maps/<профиль>/backup/;
    - перед импортом сохраняется бэкап текущей карты в
      <профиль>/map_sync_backup/map-<дата>.dat, в конце карта сохраняется в
      <профиль>/map/autosave.dat (и профиль — saveProfile());
    - настройки generic_mapper (map downloads/configs.lua, map_save.dat) в
      карту не входят и этой синхронизацией не трогаются.

Примеры:
    python3 tools/map_sync.py export --profile sowmud.ru
    python3 tools/map_sync.py export --profile sowmud.ru --dry-run
    python3 tools/map_sync.py import --profile sowmud.ru
    python3 tools/map_sync.py import --profile sowmud.ru --zone гален
    python3 tools/map_sync.py import --profile sowmud.ru --dry-run
"""
import argparse
import os
import re
import shutil
import sys
import time

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(REPO, "bot", "tools"))
from mudlet_mcp import DEFAULT_DISCOVERY, call_lua  # noqa: E402

MAPS = os.path.join(REPO, "maps")
DIRECTIONS = (
    "north", "northeast", "east", "southeast", "south",
    "southwest", "west", "northwest", "up", "down", "in", "out",
)


def lua_quote(text):
    """Строковый литерал Lua для произвольной строки (UTF-8 сохраняется)."""
    out = ['"']
    for ch in str(text):
        code = ord(ch)
        if ch == "\\":
            out.append("\\\\")
        elif ch == '"':
            out.append('\\"')
        elif ch == "\n":
            out.append("\\n")
        elif ch == "\r":
            out.append("\\r")
        elif ch == "\t":
            out.append("\\t")
        elif code < 32 or code == 127:
            out.append("\\%03d" % code)
        else:
            out.append(ch)
    out.append('"')
    return "".join(out)


def run_lua(code, profile, discovery, timeout=120):
    """Выполняет Lua через MCP; ошибки Mudlet/JSON-RPC превращает в SystemExit."""
    text, payload = call_lua(code, profile, discovery, timeout=timeout)
    if "error" in payload:
        raise SystemExit("Mudlet MCP: %s" % text)
    result = payload.get("result") or {}
    if result.get("isError"):
        raise SystemExit(text)
    return text


def live_info(profile, discovery):
    """(имя профиля, домашний каталог профиля) из живого Mudlet."""
    code = 'return tostring(getProfileName()) .. "\\n" .. tostring(getMudletHomeDir())'
    text = run_lua(code, profile, discovery)
    lines = text.splitlines()
    if len(lines) < 2 or not lines[0].strip() or not lines[1].strip():
        raise SystemExit("Mudlet вернул пустые имя/каталог профиля: %r" % text)
    name = lines[0].strip()
    home = lines[1].strip().rstrip("/\\")
    return name, home


def fallback_info(profile):
    """Запасной каталог для --dry-run без запущенного Mudlet."""
    if not profile:
        return None, None
    home = os.path.join(os.path.expanduser("~/.config/mudlet/profiles"), profile)
    return profile, home


def resolve_info(profile, discovery, dry_run):
    """Имя и каталог профиля; в --dry-run допускает отсутствие Mudlet."""
    try:
        return live_info(profile, discovery)
    except SystemExit:
        if not dry_run:
            raise
        return fallback_info(profile)


def maps_dir(profile):
    return os.path.join(MAPS, profile)


def format_time(timestamp):
    return time.strftime("%Y-%m-%d %H:%M", time.localtime(timestamp))


def backup_name(filename, timestamp):
    stamp = time.strftime("%Y-%m-%d-%H-%M-%S", time.localtime(timestamp))
    return "%s.%s.bak" % (filename, stamp)


def slugify(name, area_id):
    """Имя файла зоны: нижний регистр, пробелы/пунктуация -> '_' (кириллица остаётся)."""
    slug = re.sub(r"[^\w]+", "_", name.lower(), flags=re.UNICODE)
    slug = re.sub(r"_+", "_", slug).strip("_")
    return slug or ("zone_%d" % area_id)


def zone_filenames(areas):
    """areas: [(area_id, name, rooms)] -> {area_id: 'slug.lua'} без коллизий."""
    base = {}
    for area_id, name, _rooms in areas:
        base.setdefault(slugify(name, area_id), []).append(area_id)
    result = {}
    for slug, ids in base.items():
        if len(ids) == 1:
            result[ids[0]] = slug + ".lua"
        else:
            for area_id in ids:
                result[area_id] = "%s_%d.lua" % (slug, area_id)
    return result


# ---------------------------------------------------------------- экспорт

EXPORT_LUA = r"""
local outdir = __OUTDIR__
local function quote(s)
  s = tostring(s)
  s = s:gsub('[%c"\\]', function(c)
    if c == '\\' then return '\\\\' end
    if c == '"' then return '\\"' end
    if c == '\n' then return '\\n' end
    if c == '\r' then return '\\r' end
    if c == '\t' then return '\\t' end
    return string.format('\\%03d', string.byte(c))
  end)
  return '"' .. s .. '"'
end
local function keyrep(k)
  if type(k) == 'string' and k:match('^[A-Za-z_][A-Za-z0-9_]*$') then
    return k
  end
  return '[' .. quote(k) .. ']'
end
local function num(v)
  if type(v) ~= 'number' then return quote(v) end
  if v == math.floor(v) then return string.format('%d', v) end
  return tostring(v)
end
local function scalar(v)
  if type(v) == 'string' then return quote(v)
  elseif type(v) == 'number' then return num(v)
  elseif type(v) == 'boolean' then return v and 'true' or 'false'
  end
  return 'nil'
end
local function inline_map(t, order)
  local parts = {}
  local seen = {}
  if order then
    for _, k in ipairs(order) do
      if t[k] ~= nil then
        parts[#parts + 1] = keyrep(k) .. ' = ' .. scalar(t[k])
        seen[k] = true
      end
    end
  end
  local keys = {}
  for k in pairs(t) do
    if not seen[k] then keys[#keys + 1] = k end
  end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  for _, k in ipairs(keys) do
    parts[#parts + 1] = keyrep(k) .. ' = ' .. scalar(t[k])
  end
  return '{ ' .. table.concat(parts, ', ') .. ' }'
end
local function inline_list(t, order)
  local parts = {}
  local seen = {}
  if order then
    for _, k in ipairs(order) do
      if t[k] ~= nil then
        parts[#parts + 1] = scalar(t[k])
        seen[k] = true
      end
    end
  end
  for i = 1, #t do
    if not seen[i] then parts[#parts + 1] = scalar(t[i]) end
  end
  return '{ ' .. table.concat(parts, ', ') .. ' }'
end
local function sorted_numbers(list)
  local out = {}
  for _, v in ipairs(list or {}) do out[#out + 1] = v end
  table.sort(out)
  return out
end
local function sorted_strings(list)
  local out = {}
  for _, v in ipairs(list or {}) do out[#out + 1] = v end
  table.sort(out)
  return out
end

local areas = {}
local skippedEmpty = 0
local skippedDefault = 0
for name, id in pairs(getAreaTable()) do
  if id <= 0 then
    skippedDefault = skippedDefault + 1
  else
    local rooms = getAreaRooms(id)
    if rooms and #rooms > 0 then
      local ids = {}
      for _, rid in ipairs(rooms) do ids[#ids + 1] = rid end
      table.sort(ids)
      areas[#areas + 1] = { id = id, name = name, ids = ids }
    else
      skippedEmpty = skippedEmpty + 1
    end
  end
end
table.sort(areas, function(a, b) return a.id < b.id end)

local index = assert(io.open(outdir .. '/index.tsv', 'wb'))
index:write('EXPORT\t' .. #areas .. '\t' .. skippedEmpty .. '\t' .. skippedDefault .. '\n')
for _, area in ipairs(areas) do
  local id, name, ids = area.id, area.name, area.ids
  local lines = {}
  lines[#lines + 1] = '-- map-sync zone: ' .. name:gsub('[\t\r\n]+', ' ') .. ' (areaID ' .. id .. ', rooms ' .. #ids .. ')'
  lines[#lines + 1] = '-- Экспорт зоны карты Mudlet; roomID и VNUM-хэш сохраняются при импорте.'
  lines[#lines + 1] = 'return {'
  lines[#lines + 1] = '  name = ' .. quote(name) .. ','
  lines[#lines + 1] = '  areaID = ' .. id .. ','
  lines[#lines + 1] = '  rooms = {'
  for _, rid in ipairs(ids) do
    local parts = {}
    parts[#parts + 1] = 'name = ' .. quote(getRoomName(rid) or '')
    parts[#parts + 1] = 'hash = ' .. quote(getRoomHashByID(rid) or '')
    local x, y, z = getRoomCoordinates(rid)
    parts[#parts + 1] = 'x = ' .. num(x or 0)
    parts[#parts + 1] = 'y = ' .. num(y or 0)
    parts[#parts + 1] = 'z = ' .. num(z or 0)
    local env = getRoomEnv(rid)
    if env and env ~= -1 then parts[#parts + 1] = 'env = ' .. num(env) end
    local char = getRoomChar(rid)
    if char and char ~= '' then parts[#parts + 1] = 'char = ' .. quote(char) end
    local weight = getRoomWeight(rid)
    if weight and weight ~= 1 then parts[#parts + 1] = 'weight = ' .. num(weight) end
    if getRoomHidden(rid) then parts[#parts + 1] = 'hidden = true' end
    if roomLocked(rid) then parts[#parts + 1] = 'locked = true' end

    local ud = {}
    for _, k in ipairs(getRoomUserDataKeys(rid) or {}) do
      ud[k] = getRoomUserData(rid, k) or ''
    end
    if next(ud) then parts[#parts + 1] = 'userData = ' .. inline_map(ud) end

    local exits = getRoomExits(rid) or {}
    if next(exits) then parts[#parts + 1] = 'exits = ' .. inline_map(exits, __DIRECTIONS__) end

    local special = getSpecialExitsSwap(rid) or {}
    if next(special) then parts[#parts + 1] = 'special = ' .. inline_map(special) end

    local stubs = sorted_numbers(getExitStubs1 and getExitStubs1(rid) or {})
    if #stubs > 0 then parts[#parts + 1] = 'stubs = ' .. inline_list(stubs) end

    local doors = getDoors(rid) or {}
    if next(doors) then parts[#parts + 1] = 'doors = ' .. inline_map(doors) end

    local weights = getExitWeights(rid) or {}
    if next(weights) then parts[#parts + 1] = 'exitWeights = ' .. inline_map(weights) end

    local locks = {}
    for _, d in ipairs(__DIRECTIONS__) do
      if hasExitLock(rid, d) then locks[#locks + 1] = d end
    end
    if #locks > 0 then parts[#parts + 1] = 'exitLocks = ' .. inline_list(sorted_strings(locks)) end

    local slocks = {}
    for cmd, to in pairs(special) do
      if hasSpecialExitLock(rid, to, cmd) then slocks[#slocks + 1] = cmd end
    end
    if #slocks > 0 then parts[#parts + 1] = 'specialLocks = ' .. inline_list(sorted_strings(slocks)) end

    lines[#lines + 1] = '    [' .. rid .. '] = { ' .. table.concat(parts, ', ') .. ' },'
  end
  lines[#lines + 1] = '  },'
  lines[#lines + 1] = '}'
  local fname = outdir .. '/' .. id .. '.lua'
  local fh = assert(io.open(fname, 'wb'))
  fh:write(table.concat(lines, '\n') .. '\n')
  fh:close()
  index:write(id .. '\t' .. #ids .. '\t' .. name:gsub('[\t\r\n]+', ' ') .. '\n')
end
index:close()
return 'OK'
"""


def export_lua(staging):
    directions = "{ " + ", ".join('"%s"' % d for d in DIRECTIONS) + " }"
    return (EXPORT_LUA
            .replace("__OUTDIR__", lua_quote(staging))
            .replace("__DIRECTIONS__", directions))


def live_area_list(profile, discovery):
    """[(area_id, name, rooms)] из живого Mudlet (только чтение)."""
    code = r"""
local lines = {}
for name, id in pairs(getAreaTable()) do
  if id > 0 then
    local rooms = getAreaRooms(id)
    lines[#lines + 1] = string.format('%d\t%d\t%s', id, rooms and #rooms or 0,
      tostring(name):gsub('[\t\r\n]+', ' '))
  end
end
table.sort(lines)
return table.concat(lines, '\n')
"""
    text = run_lua(code, profile, discovery)
    areas = []
    for line in text.splitlines():
        if not line.strip():
            continue
        parts = line.split("\t", 2)
        if len(parts) != 3:
            continue
        try:
            area_id = int(parts[0])
            count = int(parts[1])
        except ValueError:
            continue
        areas.append((area_id, parts[2], count))
    return areas


def repo_files(profile):
    directory = maps_dir(profile)
    if not os.path.isdir(directory):
        return []
    return sorted(
        name for name in os.listdir(directory)
        if name.endswith(".lua") and os.path.isfile(os.path.join(directory, name))
    )


def write_with_backup(directory, filename, content, backup_dir):
    """Пишет файл; изменённый старый уходит в backup/<имя>.<mtime>.bak. -> create/update/same."""
    path = os.path.join(directory, filename)
    if os.path.exists(path):
        try:
            with open(path, "r", encoding="utf-8") as handle:
                old = handle.read()
        except OSError:
            old = None
        if old == content:
            return "same"
        os.makedirs(backup_dir, exist_ok=True)
        stamp = backup_name(filename, os.path.getmtime(path))
        backup = os.path.join(backup_dir, stamp)
        counter = 1
        while os.path.exists(backup):
            backup = os.path.join(backup_dir, stamp[:-4] + "-%d.bak" % counter)
            counter += 1
        shutil.copy2(path, backup)
        action = "update"
    else:
        action = "create"
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8", newline="\n") as handle:
        handle.write(content)
    os.replace(tmp, path)
    return action


def cmd_export(args):
    profile, home = resolve_info(args.profile, args.discovery, args.dry_run)
    if not profile:
        if args.dry_run:
            print("Карты: профиль не определён (Mudlet не запущен? укажите --profile)")
            return 0
        raise SystemExit("не смог определить профиль: укажите --profile или откройте Mudlet")

    target = maps_dir(profile)
    existing = repo_files(profile)

    if args.dry_run:
        print("План: экспорт карты в %s" % target)
        try:
            areas = live_area_list(profile, args.discovery)
        except SystemExit:
            areas = None
        if areas is None:
            print("  живая карта недоступна (Mudlet не запущен?) — есть файлов: %d" % len(existing))
            return 0
        nonempty = [(i, n, c) for i, n, c in areas if c > 0]
        names = zone_filenames(nonempty)
        planned = set()
        for area_id, name, count in sorted(nonempty, key=lambda x: x[1]):
            filename = names[area_id]
            planned.add(filename)
            state = "обновить" if filename in existing else "создать"
            print("  %-8s %-40s комнат %-4d %s" % (state, filename, count, name))
        extra = [name for name in existing if name not in planned]
        if extra:
            print("  в репозитории есть, в карте нет (не тронуты): %s" % ", ".join(extra))
        print("Итог: зон к экспорту %d." % len(nonempty))
        return 0

    os.makedirs(home, exist_ok=True)
    staging = os.path.join(home, ".map_sync_export_%d_%d" % (os.getpid(), int(time.time())))
    if os.path.exists(staging):
        shutil.rmtree(staging)
    os.makedirs(staging)
    try:
        result = run_lua(export_lua(staging), args.profile, args.discovery, timeout=180)
        if result.strip() != "OK":
            raise SystemExit("экспорт карты не удался: %s" % result.strip())
        index_path = os.path.join(staging, "index.tsv")
        with open(index_path, "r", encoding="utf-8") as handle:
            lines = handle.read().splitlines()
        if not lines or not lines[0].startswith("EXPORT\t"):
            raise SystemExit("экспорт карты вернул неожиданный индекс")
        _, exported, skipped_empty, skipped_default = lines[0].split("\t")
        areas = []
        for line in lines[1:]:
            parts = line.split("\t", 2)
            if len(parts) != 3:
                continue
            areas.append((int(parts[0]), parts[2], int(parts[1])))
        areas.sort(key=lambda x: x[0])
        filenames = zone_filenames(areas)

        planned = set()
        counts = {"create": 0, "update": 0, "same": 0}
        os.makedirs(target, exist_ok=True)
        backup_dir = os.path.join(target, "backup")
        print("Карта -> %s" % target)
        for area_id, name, room_count in areas:
            filename = filenames[area_id]
            planned.add(filename)
            staged = os.path.join(staging, "%d.lua" % area_id)
            if not os.path.isfile(staged):
                raise SystemExit("нет файла экспорта зоны %s (areaID %d)" % (name, area_id))
            with open(staged, "r", encoding="utf-8") as handle:
                content = handle.read()
            if content.count("\n") < 3 or ("-- map-sync zone:" not in content):
                raise SystemExit("файл зоны %s (areaID %d) пуст или повреждён" % (name, area_id))
            action = write_with_backup(target, filename, content, backup_dir)
            counts[action] += 1
            label = {"create": "создан", "update": "обновлён", "same": "без изменений"}[action]
            print("  %-13s %-40s комнат %-4d %s" % (label, filename, room_count, name))
        extra = [name for name in existing if name not in planned]
        if extra:
            print("  в репозитории есть, в карте нет (не тронуты): %s" % ", ".join(extra))
        print("Итог: новых %d, обновлено %d, без изменений %d; пропущено пустых областей %s, Default Area %s."
              % (counts["create"], counts["update"], counts["same"], skipped_empty, skipped_default))
    finally:
        shutil.rmtree(staging, ignore_errors=True)
    return 0


# ---------------------------------------------------------------- импорт

IMPORT_LUA = r"""
local path = __PATH__
local chunk, err = loadfile(path)
if not chunk then return 'ERR\t' .. tostring(err) end
local ok, data = pcall(chunk)
if not ok then return 'ERR\t' .. tostring(data) end
if type(data) ~= 'table' or type(data.name) ~= 'string' or type(data.rooms) ~= 'table' then
  return 'ERR\tфайл не похож на карту зоны (нужны name и rooms)'
end
local areaName = data.name
local areas = getAreaTable()
local areaID = nil
for n, id in pairs(areas) do
  if n == areaName then areaID = id break end
end
local createdArea = false
if not areaID then
  areaID = addAreaName(areaName)
  if not areaID then return 'ERR\tне удалось создать область ' .. areaName end
  createdArea = true
end

local DIRS = __DIRECTIONS__
local NUM_DIRS = { 'north', 'northeast', 'northwest', 'east', 'west', 'south',
  'southeast', 'southwest', 'up', 'down', 'in', 'out' }
local SHORT_DIRS = { north = 'n', northeast = 'ne', northwest = 'nw', east = 'e',
  west = 'w', south = 's', southeast = 'se', southwest = 'sw',
  up = 'up', down = 'down', ['in'] = 'in', out = 'out' }
local function norm_dir(d)
  if type(d) == 'number' then return NUM_DIRS[d] end
  d = tostring(d):lower()
  local short = { n = 'north', ne = 'northeast', e = 'east', se = 'southeast',
    s = 'south', sw = 'southwest', w = 'west', nw = 'northwest',
    u = 'up', d = 'down', i = 'in', o = 'out' }
  return short[d] or d
end
local function door_dir(d)
  d = tostring(d):lower()
  local long = norm_dir(d)
  return SHORT_DIRS[long] or d
end

local created, updated, conflicts = 0, 0, 0
local missingExits, missingSpecial = 0, 0
local warnings = {}
local function warn(msg)
  if #warnings < 30 then warnings[#warnings + 1] = msg end
end
local roomIDs = {}
local roomData = {}
for id, r in pairs(data.rooms) do
  if type(id) == 'number' and type(r) == 'table' then
    roomIDs[#roomIDs + 1] = id
    roomData[id] = r
  end
end
table.sort(roomIDs)

-- проход 1: комнаты и их свойства
for _, id in ipairs(roomIDs) do
  local r = roomData[id]
  local skip = false
  if roomExists(id) then
    local aid = getRoomArea(id)
    if aid and aid > 0 then
      local aname = getRoomAreaName(aid)
      if aname ~= areaName then
        conflicts = conflicts + 1
        warn(string.format('комната %d уже в области «%s» — пропущена', id, tostring(aname)))
        skip = true
      end
    end
  end
  if not skip then
    local isNew = not roomExists(id)
    if isNew then
      addRoom(id)
      setRoomArea(id, areaID)
      created = created + 1
    else
      local aid = getRoomArea(id)
      if aid ~= areaID then setRoomArea(id, areaID) end
      updated = updated + 1
    end
    setRoomName(id, tostring(r.name or ''))
    setRoomCoordinates(id, math.floor(tonumber(r.x) or 0), math.floor(tonumber(r.y) or 0), math.floor(tonumber(r.z) or 0))
    setRoomEnv(id, math.floor(tonumber(r.env) or -1))
    setRoomChar(id, tostring(r.char or ''))
    setRoomWeight(id, math.floor(tonumber(r.weight) or 1))
    setRoomHidden(id, r.hidden == true)
    lockRoom(id, r.locked == true)
    setRoomIDbyHash(id, tostring(r.hash or ''))
    clearRoomUserData(id)
    if type(r.userData) == 'table' then
      for k, v in pairs(r.userData) do setRoomUserData(id, tostring(k), tostring(v)) end
    end
    for _, d in ipairs(DIRS) do
      setExit(id, -1, d)
      setExitStub(id, d, false)
      lockExit(id, d, false)
    end
    clearSpecialExits(id)
  end
end

-- проход 2: выходы, заглушки, двери, special exits, замки и веса
for _, id in ipairs(roomIDs) do
  local r = roomData[id]
  if not (roomExists(id) and r) then
  elseif getRoomArea(id) == areaID then
    -- stubs (номера направлений 1..12)
    if type(r.stubs) == 'table' then
      for _, sd in ipairs(r.stubs) do
        local d = norm_dir(tonumber(sd) or sd)
        if d then setExitStub(id, d, true) end
      end
    end
    -- обычные выходы
    if type(r.exits) == 'table' then
      for dir, to in pairs(r.exits) do
        local d = norm_dir(dir)
        local tid = tonumber(to)
        if tid and roomExists(tid) then
          setExit(id, tid, d)
        else
          missingExits = missingExits + 1
          warn(string.format('комната %d: выход %s -> %s отсутствует', id, tostring(dir), tostring(to)))
        end
      end
    end
    -- special exits
    local special = {}
    if type(r.special) == 'table' then
      for cmd, to in pairs(r.special) do
        local tid = tonumber(to)
        if tid and roomExists(tid) then
          addSpecialExit(id, tid, tostring(cmd))
          special[cmd] = tid
        else
          missingSpecial = missingSpecial + 1
          warn(string.format('комната %d: special exit «%s» -> %s отсутствует', id, tostring(cmd), tostring(to)))
        end
      end
    end
    -- двери (после выходов/заглушек: setDoor требует выход или stub)
    if type(r.doors) == 'table' then
      for dir, status in pairs(r.doors) do
        local st = tonumber(status)
        if st and st >= 1 and st <= 3 then
          setDoor(id, door_dir(dir), math.floor(st))
        end
      end
    end
    if type(r.exitLocks) == 'table' then
      for _, dir in ipairs(r.exitLocks) do lockExit(id, norm_dir(dir), true) end
    end
    if type(r.specialLocks) == 'table' then
      for _, cmd in ipairs(r.specialLocks) do
        if special[cmd] then lockSpecialExit(id, special[cmd], tostring(cmd), true) end
      end
    end
    if type(r.exitWeights) == 'table' then
      for dir, w in pairs(r.exitWeights) do
        local n = tonumber(w)
        if n and n > 0 then setExitWeight(id, norm_dir(dir), math.floor(n)) end
      end
    end
  end
end

local lines = { string.format('RESULT\t%s\t%d\t%d\t%d\t%d\t%d\t%s',
  areaName, created, updated, conflicts, missingExits, missingSpecial, createdArea and '1' or '0') }
for _, w in ipairs(warnings) do lines[#lines + 1] = 'WARN\t' .. w end
return table.concat(lines, '\n')
"""


def import_lua(path):
    directions = "{ " + ", ".join('"%s"' % d for d in DIRECTIONS) + " }"
    return (IMPORT_LUA
            .replace("__PATH__", lua_quote(path))
            .replace("__DIRECTIONS__", directions))


def parse_zone_header(content):
    """Имя зоны из шапки map-sync (или None)."""
    match = re.search(r"^-- map-sync zone: (.*) \(areaID (-?\d+), rooms (\d+)\)$",
                      content, flags=re.MULTILINE)
    if not match:
        return None, None, None
    return match.group(1), int(match.group(2)), int(match.group(3))


def select_zone_files(files, directory, zone):
    if not zone:
        return files
    needle = zone.lower()
    selected = []
    for filename in files:
        stem = filename[:-4].lower()
        name = None
        try:
            with open(os.path.join(directory, filename), "r", encoding="utf-8") as handle:
                first = handle.readline()
            match = re.match(r"^-- map-sync zone: (.*) \(areaID (-?\d+), rooms (\d+)\)$", first.strip())
            if match:
                name = match.group(1).lower()
        except OSError:
            pass
        if needle == stem or (name is not None and needle == name):
            selected.append(filename)
    return selected


def cmd_import(args):
    profile, home = resolve_info(args.profile, args.discovery, args.dry_run)
    if not profile:
        if args.dry_run:
            print("Карты: профиль не определён (Mudlet не запущен? укажите --profile)")
            return 0
        raise SystemExit("не смог определить профиль: укажите --profile или откройте Mudlet")

    directory = maps_dir(profile)
    files = repo_files(profile)
    if not files:
        if args.dry_run:
            print("Импорт карты: в %s нет файлов зон" % directory)
            return 0
        raise SystemExit("в %s нет файлов зон" % directory)
    if args.zone:
        selected = select_zone_files(files, directory, args.zone)
        if not selected:
            raise SystemExit("зона «%s» не найдена в %s; есть: %s"
                             % (args.zone, directory, ", ".join(f[:-4] for f in files)))
        files = selected

    if args.dry_run:
        print("План: импорт карты из %s" % directory)
        try:
            live = {name.lower(): (area_id, count) for area_id, name, count in live_area_list(profile, args.discovery)}
        except SystemExit:
            live = None
        for filename in files:
            path = os.path.join(directory, filename)
            with open(path, "r", encoding="utf-8") as handle:
                content = handle.read()
            name, area_id, count = parse_zone_header(content)
            if live is not None and name is not None:
                state = "обновить" if name.lower() in live else "создать"
            else:
                state = "импортировать"
            print("  %-13s %-40s комнат %s" % (state, filename, count if count is not None else "?"))
        print("Итог: зон к импорту %d." % len(files))
        return 0

    backup_dir = os.path.join(home, "map_sync_backup")
    os.makedirs(backup_dir, exist_ok=True)
    os.makedirs(os.path.join(home, "map"), exist_ok=True)
    stamp = time.strftime("%Y-%m-%d_%H-%M-%S", time.localtime())
    backup_path = os.path.join(backup_dir, "map-%s.dat" % stamp)
    counter = 1
    while os.path.exists(backup_path):
        backup_path = os.path.join(backup_dir, "map-%s-%d.dat" % (stamp, counter))
        counter += 1
    result = run_lua("return tostring(saveMap(%s))" % lua_quote(backup_path),
                     args.profile, args.discovery, timeout=120).strip()
    if result != "true":
        raise SystemExit("не удалось сохранить бэкап карты в %s" % backup_path)
    print("Бэкап карты: %s" % backup_path)
    print("Карта <- %s" % directory)

    totals = {"created": 0, "updated": 0, "conflicts": 0, "missingExits": 0, "missingSpecial": 0}
    for filename in files:
        path = os.path.join(directory, filename)
        text = run_lua(import_lua(path), args.profile, args.discovery, timeout=180)
        lines = text.splitlines()
        if not lines:
            raise SystemExit("пустой ответ импорта для %s" % filename)
        head = lines[0].split("\t")
        if head[0] == "ERR":
            raise SystemExit("ошибка импорта %s: %s" % (filename, "\t".join(head[1:])))
        if head[0] != "RESULT" or len(head) < 8:
            raise SystemExit("неожиданный ответ импорта %s: %s" % (filename, text))
        name, created, updated, conflicts, miss_e, miss_s, created_area = (
            head[1], int(head[2]), int(head[3]), int(head[4]), int(head[5]), int(head[6]), head[7] == "1")
        totals["created"] += created
        totals["updated"] += updated
        totals["conflicts"] += conflicts
        totals["missingExits"] += miss_e
        totals["missingSpecial"] += miss_s
        extra = []
        if created_area:
            extra.append("новая область")
        if conflicts:
            extra.append("пропущено комнат %d" % conflicts)
        if miss_e or miss_s:
            extra.append("потеряно связей %d" % (miss_e + miss_s))
        suffix = (" (" + ", ".join(extra) + ")") if extra else ""
        print("  %-40s комнат: +%d ~%d%s" % (filename, created, updated, suffix))
        for line in lines[1:]:
            if line.startswith("WARN\t"):
                print("    ! %s" % line[5:])

    autosave = os.path.join(home, "map", "autosave.dat")
    final = run_lua(
        "local okMap = saveMap(%s)\nlocal okProfile = saveProfile()\nreturn tostring(okMap) .. '\\t' .. tostring(okProfile)"
        % lua_quote(autosave), args.profile, args.discovery, timeout=180)
    parts = final.strip().split("\t")
    if not parts or parts[0] != "true":
        raise SystemExit("не удалось сохранить карту в %s: %s" % (autosave, final.strip()))
    print("Карта сохранена: %s; профиль сохранён: %s"
          % (autosave, parts[1] if len(parts) > 1 else "?"))
    print("Итог: создано комнат %d, обновлено %d, пропущено комнат %d, потеряно связей %d."
          % (totals["created"], totals["updated"], totals["conflicts"],
             totals["missingExits"] + totals["missingSpecial"]))
    return 0


def main(argv=None):
    parser = argparse.ArgumentParser(
        description="Экспорт/импорт карты Mudlet по зонам (maps/<профиль>/<зона>.lua)")
    parser.add_argument("--profile", help="имя профиля (по умолчанию активный)")
    parser.add_argument("--discovery", default=DEFAULT_DISCOVERY,
                        help="путь к mcp-server.json")
    sub = parser.add_subparsers(dest="command", required=True)
    export = sub.add_parser("export", help="карта Mudlet -> maps/<профиль>/<зона>.lua")
    export.add_argument("--profile", default=argparse.SUPPRESS)
    export.add_argument("--discovery", default=argparse.SUPPRESS)
    export.add_argument("--dry-run", action="store_true", help="только показать план")
    imp = sub.add_parser("import", help="maps/<профиль>/<зона>.lua -> карта Mudlet")
    imp.add_argument("--profile", default=argparse.SUPPRESS)
    imp.add_argument("--discovery", default=argparse.SUPPRESS)
    imp.add_argument("--dry-run", action="store_true", help="только показать план")
    imp.add_argument("--zone", help="только одна зона (имя файла или имя области)")
    args = parser.parse_args(argv)
    # --profile/--discovery можно писать и до, и после подкоманды
    if not hasattr(args, "discovery"):
        args.discovery = DEFAULT_DISCOVERY
    if args.command == "export":
        return cmd_export(args)
    return cmd_import(args)


if __name__ == "__main__":
    sys.exit(main())
