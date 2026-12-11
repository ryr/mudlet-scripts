-- name: core
-- group: mudMapper
-- order: 2
-- active: yes

-- Создайте триггеры:
-- name: Room Exits Catch
-- regex: ^\[ Exits: (?<exits>[NESWUD\(\)\s]+) \]$
-- regex: ^\[ Exits: (?<exits>None!) \]$
-- body: MudMapper.update_room(matches.exits)

-- name: Vision Fail Trigger
-- excact match: Здесь темно...
-- exact match: Вы последовали за кем-то.
-- body: MudMapper.on_vision_fail()

-- Создайте скрипт:
-- name: MudMapper
-- body:
-- =====================================================================
-- MudMapper — обёртка над generic_mapper, работающая от MSDP ROOM (VNUM)
-- =====================================================================
-- Карта строится не по разбору текста, а по данным MSDP: сервер сообщает
-- VNUM комнаты, её название, зону и выходы.
--   - при активации протокола запрашивает REPORT для ROOM, HEALTH, MANA,
--     MOVEMENT, LEVEL, EXPERIENCE, EXPERIENCE_MAX, MONEY;
--   - по VNUM обновляет позицию (sysManualLocationSetEvent), а если комнаты
--     ещё нет и маппинг включён — создаёт её с именем, зоной и координатами;
--   - связывает комнату с предыдущей по обратному выходу (setExit) и правит
--     координаты по dir_offset;
--   - выходы приводит в соответствие с msdp.ROOM.EXITS: лишние удаляет,
--     недостающие добавляет, для незнакомых комнат ставит заглушки;
--   - двери (open/closed) обновляет по строке «[ Exits: ... ]» без
--     пересоздания комнаты;
--   - «Здесь темно...» и «Вы последовали за кем-то.» тоже обновляют позицию:
--     MSDP всё равно отдаёт VNUM и выходы;
--   - понимает русские названия направлений (dir_map), при init()
--     восстанавливает английские lang_dirs и дополняет translate.
--
-- Наружу: goto_vnum(vnum, portal_cmd) — спидвок в известную комнату (шаги
-- уходят одной строкой через «;», портальная команда закрывает пачку и ждёт
-- подтверждение), mark_dt_dir(dir) / unmark_dt(id) — ловушки, start_walk() /
-- end_walk() — синхронизация плашки маппинга, dbg() — отладка (включая лог
-- отправляемых команд по sysDataSendRequest).
-- модуль живёт в sow (sow.module) — его таблица в профиль не попадает
local MudMapper = sow.module("MudMapper")

-- любой вариант написания направления -> короткое английское
MudMapper.dir_map = {
  ["n"]="n", ["north"]="n", ["север"]="n", ["с"]="n",
  ["s"]="s", ["south"]="s", ["юг"]="s", ["ю"]="s",
  ["e"]="e", ["east"]="e", ["восток"]="e", ["в"]="e",
  ["w"]="w", ["west"]="w", ["запад"]="w", ["з"]="w",
  ["u"]="u", ["up"]="u", ["вверх"]="u", ["вв"]="u",
  ["d"]="d", ["down"]="d", ["вниз"]="d", ["вн"]="d",
}

-- обратные направления (для связывания комнат)
MudMapper.reverse_dir = { n="s", s="n", e="w", w="e", u="d", d="u" }

-- смещения координат по направлениям (north=+y, east=+x)
MudMapper.dir_offset = {
  n = {0, 1, 0}, s = {0, -1, 0}, e = {1, 0, 0}, w = {-1, 0, 0},
  u = {0, 0, 1}, d = {0, 0, -1},
}

-- направления, которые считаем «выходами»
MudMapper.exit_dirs = { n=true, e=true, s=true, w=true, u=true, d=true }

-- короткое направление -> числовой код Mudlet (для стабов)
MudMapper.stub_num = { n=1, e=4, s=6, w=5, u=9, d=10 }
-- числовой код Mudlet -> короткое направление
MudMapper.num_dir = { [1]="n", [4]="e", [6]="s", [5]="w", [9]="u", [10]="d" }

-- после каких команд ждать какую строку-подтверждение (подстрока)
MudMapper.cmd_wait = {
  ["куп 1"] = "Вы почувствовали, что переместились в пространстве",
  ["куп 2"] = "Вы почувствовали, что переместились в пространстве",
}

-- команды входа в портал с оплатой (заменяем на предпочитаемую при спидвоке)
MudMapper.portal_fee_cmds = { ["куп 1"] = true, ["куп 2"] = true }

-- настройки (лежат в sowvar, поэтому сохраняются в профиле и видны в Variables)
-- максимум ожидания строки-подтверждения, сек
sowvar.mapperWaitTimeout = sowvar.mapperWaitTimeout or 10

-- таймаут спидвока, после которого восстанавливаем маппинг, сек
sowvar.mapperWalkTimeout = sowvar.mapperWalkTimeout or 90

-- найти/создать зону по имени и вернуть её числовой ID (не двигая комнаты)
function MudMapper.area_id(name)
  local n = tostring(name or "sowmud")
  local areas = getAreaTable() or {}
  for k, v in pairs(areas) do
    if string.lower(tostring(k)) == string.lower(n) then
      return v
    end
  end
  return addAreaName(n)
end

-- является ли команда входом в портал (enter / войти, с аргументом или без)
function MudMapper.is_portal_cmd(cmd)
  if not cmd then return nil end
  local c = string.lower(string.trim(cmd))
  -- string.lower не трогает кириллицу — приводим первую «В» вручную
  c = c:gsub("^В", "в")
  if c == "войти" or c:match("^войти%s+%S") or c == "enter" or c:match("^enter%s+%S") then
    return string.trim(cmd)
  end
  return nil
end

-- разместить комнату в своей зоне (справа от самой правой комнаты зоны)
function MudMapper.place_in_area(room_id, area_id)
  local rooms = getAreaRooms(area_id) or {}
  local best, bx, by, bz
  for _, id in ipairs(rooms) do
    if id ~= room_id then
      local x, y, z = getRoomCoordinates(id)
      if not best or x > bx then
        best, bx, by, bz = id, x, y, z
      end
    end
  end
  local nx, ny, nz
  if best then
    nx, ny, nz = bx + 1, by, bz
    setRoomCoordinates(room_id, nx, ny, nz)
  else
    nx, ny, nz = 0, 0, 0
    setRoomCoordinates(room_id, 0, 0, 0)
  end
  MudMapper.dbg("[place] room=" .. tostring(room_id) .. " -> (" .. tostring(nx) .. "," .. tostring(ny) .. "," .. tostring(nz) .. ")" .. (best and (" справа от " .. tostring(best)) or " (зона пуста)"))
end

-- печать сообщений в стиле generic_mapper
MudMapper.tag = "<112,229,0>(<73,149,0>MudMapper<112,229,0>): <255,255,255>"
function MudMapper.echo(msg)
  decho(MudMapper.tag)
  cecho(msg)
  echo("\n")
end

-- отладочный вывод: печатается только при map.configs.debug (команда "map debug")
function MudMapper.dbg(msg)
  if map and map.configs and map.echo then
    map.echo("MudMapper: " .. tostring(msg), true)
  end
end

-- утилита: собрать "dir->target, dir->target" из таблицы выходов
function MudMapper.exits_desc(t)
  if type(t) ~= "table" then return "-" end
  local out = {}
  for dir, target in pairs(t) do
    out[#out+1] = tostring(dir) .. "->" .. tostring(target)
  end
  table.sort(out)
  if #out == 0 then return "-" end
  return table.concat(out, ", ")
end

local msdp_vars = {
  "ROOM",
  "HEALTH",
  "MANA",
  "MOVEMENT",
  "LEVEL",
  "EXPERIENCE",
  "EXPERIENCE_MAX",
  "MONEY",
  "ACCOUNT_NAME",
  "AFFECTS",
  "ALIGNMENT",
  "CHARACTER_NAME",
  "EXPERIENCE_TNL",
  "EXPERIENCE_TNL_MAX",
  "HEALTH_MAX",
  "LAG",
  "MANA_MAX",
  "MOVEMENT_MAX",
  "OPPONENT_HEALTH",
  "OPPONENT_HEALTH_MAX",
  "OPPONENT_LEVEL",
  "OPPONENT_NAME",
  "OPPONENT_STRENGTH",
  "SERVER_ID",
  "SERVER_TIME",
  "SPECIFICATION"
}

-- подписка на MSDP-переменные
function MudMapper.on_protocol(event, protocol)
  if protocol == "MSDP" then
    for _, v in ipairs(msdp_vars) do
      sendMSDP("REPORT", v)
    end
  end
end

-- сигнал смены комнаты из MSDP
function MudMapper.on_msdp_room()
  MudMapper.update_room()
end

-- диагностика отправленных команд (видно, что попадает в move_queue generic_mapper)
function MudMapper.on_send(event, data)
  MudMapper.last_cmd = tostring(data)
  MudMapper.dbg("[send] " .. MudMapper.last_cmd)
end

-- нормализация направления
function MudMapper.normalize_dir(dir)
  if not dir then return nil end
  return MudMapper.dir_map[string.lower(string.trim(dir))]
end

-- приводим выходы произвольной комнаты в соответствие с её MSDP-выходами
function MudMapper.wire_room(room_id, msdp_exits, tag)
  if not room_id or type(msdp_exits) ~= "table" then return end
  tag = tag or "wire"

  MudMapper.dbg("[" .. tag .. "] room=" .. tostring(room_id) .. " msdp: " .. MudMapper.exits_desc(msdp_exits))

  -- направления, которые должны быть на комнате (по MSDP)
  local msdp_dirs = {}
  for d, _ in pairs(msdp_exits) do
    local s = MudMapper.normalize_dir(d)
    if s and MudMapper.exit_dirs[s] then msdp_dirs[s] = true end
  end

  -- чистка (реальные выходы + стабы) — ТОЛЬКО если MSDP реально что-то сообщил.
  -- При скрытых выходах MSDP пуст — чистить нельзя, иначе затёрли бы уже найденные связи.
  local existing = getRoomExits(room_id) or {}
  MudMapper.dbg("[" .. tag .. "] existing: " .. MudMapper.exits_desc(existing))
  if next(msdp_dirs) then
    for dir, _ in pairs(existing) do
      local s = MudMapper.normalize_dir(dir)
      if s and MudMapper.exit_dirs[s] and not msdp_dirs[s] then
        MudMapper.dbg("[" .. tag .. "] REMOVE " .. tostring(dir))
        setExit(room_id, -1, s)
      end
    end

    local stubs = getExitStubs(room_id)
    if type(stubs) == "table" then
      for _, num in pairs(stubs) do
        local s = MudMapper.num_dir[num]
        if s and not msdp_dirs[s] then
          MudMapper.dbg("[" .. tag .. "] REMOVE stub " .. tostring(s))
          setExitStub(room_id, num, false)
        end
      end
    end
  end

  -- установка выходов из MSDP: реальный выход, если комната известна, иначе стаб
  for d, target in pairs(msdp_exits) do
    local short = MudMapper.normalize_dir(d)
    if short and MudMapper.exit_dirs[short] then
      local num = MudMapper.stub_num[short]
      local tid = getRoomIDbyHash(tostring(target))
      if tid and tid > 0 then
        MudMapper.dbg("[" .. tag .. "] SET " .. tostring(short) .. " -> " .. tostring(tid))
        setExit(room_id, tid, short)
        if num then setExitStub(room_id, num, false) end
      else
        -- MSDP знает этот выход, но комната-цель ещё не на карте.
        -- Если на комнате уже висит реальный выход в этом направлении — он ведёт не туда
        -- (мусор от прошлых ошибок, например после телепорта вихрем) — убираем его.
        local stale = getRoomExits(room_id) or {}
        for dir, _ in pairs(stale) do
          if MudMapper.normalize_dir(dir) == short then
            MudMapper.dbg("[" .. tag .. "] REMOVE stale " .. tostring(dir) .. " (ожидался " .. tostring(target) .. ")")
            setExit(room_id, -1, short)
            break
          end
        end
        MudMapper.dbg("[" .. tag .. "] stub " .. tostring(short) .. " -> " .. tostring(target) .. " (комната ещё не на карте)")
        if num then setExitStub(room_id, num, true) end
      end
    end
  end

  MudMapper.dbg("[" .. tag .. "] final: " .. MudMapper.exits_desc(getRoomExits(room_id)))
end

-- связываем выходы текущей комнаты с уже известными комнатами по VNUM
function MudMapper.wire_exits()
  if not map then return end
  if not map.mapping then return end
  if not msdp then return end
  local r = msdp.ROOM
  local cur = map.currentRoom
  if not r or not cur or type(r.EXITS) ~= "table" then return end
  -- защита: выходы вешаем только на комнату, чей хэш == текущему VNUM
  if getRoomHashByID(cur) ~= tostring(r.VNUM) then
    MudMapper.dbg("[wire] хэш комнаты не совпадает с VNUM — пропуск")
    return
  end
  MudMapper.wire_room(cur, r.EXITS, "wire")
end

-- восстанавливаем выходы ПРЕДЫДУЩЕЙ комнаты по сохранённому MSDP
-- (move_map/connect_rooms с протухшим направлением может затереть верный выход)
function MudMapper.restore_prev()
  if not map then return end
  if not map.mapping then return end
  local prev_vnum = MudMapper.prev_vnum
  if not prev_vnum or type(MudMapper.prev_exits) ~= "table" then return end
  local prev_id = getRoomIDbyHash(prev_vnum)
  if prev_id and prev_id > 0 and prev_id ~= map.currentRoom then
    MudMapper.wire_room(prev_id, MudMapper.prev_exits, "prev")
  end
end

-- парсим строку выходов "[ Exits: (S) W ]" и расставляем двери
function MudMapper.apply_doors(exits_text)
  if not map then return end
  if not map.mapping then return end
  local cur = map.currentRoom
  if not cur or not exits_text then return end
  if exits_text:lower():find("none") then
    MudMapper.dbg("[doors] выходов нет")
    return
  end

  local closed, seen = {}, {}
  for d in string.gmatch(exits_text, "%(([%a]+)%)") do
    local s = MudMapper.normalize_dir(d)
    if s then closed[s] = true end
  end
  for d in string.gmatch(exits_text, "[%a]+") do
    local s = MudMapper.normalize_dir(d)
    if s then seen[s] = true end
  end

  MudMapper.dbg("[doors] text=\"" .. tostring(exits_text) .. "\"")

  local doors = getDoors(cur) or {}
  for s in pairs(seen) do
    if closed[s] then
      if doors[s] ~= 2 then
        MudMapper.dbg("[doors] " .. tostring(s) .. " -> closed")
        map.set_door(s, "closed")
      end
    else
      if doors[s] and doors[s] >= 2 then
        MudMapper.dbg("[doors] " .. tostring(s) .. " -> open")
        map.set_door(s, "open")
      end
    end
  end
end

-- связываем текущую комнату с предыдущей и исправляем её координаты по MSDP
-- (чистку мусора выполняет restore_prev по сохранённому MSDP предыдущей комнаты)
function MudMapper.link_prev(vnum)
  if not map then return end
  if not map.mapping then return end
  if not msdp then return end
  local cur = map.currentRoom
  local prev_vnum = MudMapper.prev_vnum
  if not cur or not prev_vnum then return end

  local ex = msdp.ROOM and msdp.ROOM.EXITS
  local back_dir
  local hidden = false
  if type(ex) == "table" then
    for d, target in pairs(ex) do
      if tostring(target) == prev_vnum then
        back_dir = MudMapper.normalize_dir(d)
        break
      end
    end
  end
  -- скрытый выход: MSDP пуст — направление берём из последней команды
  if not back_dir then
    local d = MudMapper.normalize_dir(MudMapper.last_cmd)
    if d and MudMapper.exit_dirs[d] then
      -- если предыдущая комната сообщала этот выход, но он ведёт в другой VNUM,
      -- значит нас телепортировало (вихрь и т.п.) — связь не создаём
      local expected = MudMapper.prev_exit_vnum(d)
      if expected and vnum and expected ~= tostring(vnum) then
        MudMapper.dbg("[link] телепорт: " .. tostring(prev_vnum) .. " -> " .. tostring(vnum) ..
          " (по " .. tostring(d) .. " ожидал " .. expected .. ")")
        local prev_id = getRoomIDbyHash(prev_vnum)
        if prev_id and prev_id > 0 and prev_id ~= cur then
          local px, py, pz = getRoomCoordinates(prev_id)
          local off = MudMapper.dir_offset[d] or {1, 0, 0}
          local tp_id = MudMapper.ensure_teleport_room(expected, getRoomArea(prev_id),
            px + off[1], py + off[2], pz + off[3])
          -- реальный выход из prev в телепорт-комнату (вместо стаба)
          setExit(prev_id, tp_id, d)
          local num = MudMapper.stub_num[d]
          if num then setExitStub(prev_id, num, false) end
          -- обратный выход не ставим: вихрь выбрасывает в случайную соседнюю клетку
          MudMapper.dbg("[link] телепорт-комната " .. tostring(expected) ..
            " id=" .. tostring(tp_id) .. " помечена и связана по " .. tostring(d))
        end
        return
      end
      back_dir = MudMapper.reverse_dir[d]
      hidden = true
    end
  end
  if not back_dir then
    MudMapper.dbg("[link] cur=" .. tostring(cur) .. " prev_vnum=" .. tostring(prev_vnum) .. " — нет обратного выхода")
    local prev_id = getRoomIDbyHash(prev_vnum)
    if prev_id and prev_id > 0 and prev_id ~= cur then
      local cmd = MudMapper.is_portal_cmd(MudMapper.last_cmd)
      if cmd then
        addSpecialExit(prev_id, cur, cmd)
        local old = getRoomUserData(cur, "portals") or ""
        local back = tostring(prev_id) .. ":" .. cmd
        setRoomUserData(cur, "portals", old ~= "" and (old .. "," .. back) or back)
        MudMapper.dbg("[link] портал: " .. tostring(prev_vnum) .. " --'" .. cmd .. "'--> " .. tostring(cur))
        -- координаты ставим только для только что созданной комнаты
        if MudMapper.just_created == cur then
          if getRoomArea(prev_id) == getRoomArea(cur) then
            local px, py, pz = getRoomCoordinates(prev_id)
            setRoomCoordinates(cur, px + 1, py, pz)
            MudMapper.dbg("[link] портал в той же зоне: ставлю рядом (" .. tostring(px+1) .. "," .. tostring(py) .. "," .. tostring(pz) .. ")")
          else
            MudMapper.place_in_area(cur, getRoomArea(cur))
            MudMapper.dbg("[link] портал в другую зону: размещаю в своей зоне")
          end
        end
      end
    end
    return   -- телепорт/реколл (не портал) — не трогаем
  end

  local prev_id = getRoomIDbyHash(prev_vnum)
  MudMapper.dbg("[link] cur=" .. tostring(cur) .. " prev_vnum=" .. tostring(prev_vnum) .. " prev_id=" .. tostring(prev_id) .. " back_dir=" .. tostring(back_dir))

  if prev_id and prev_id > 0 and prev_id ~= cur then
    local fwd = MudMapper.reverse_dir[back_dir]
    MudMapper.dbg("[link] fwd=" .. tostring(fwd))

    if fwd then
      MudMapper.dbg("[link] setExit(prev=" .. tostring(prev_id) .. " -> cur=" .. tostring(cur) .. ", " .. tostring(fwd) .. ")")
      setExit(prev_id, cur, fwd)
    end
    if hidden then
      MudMapper.dbg("[link] скрытый выход: только прямое " .. tostring(fwd) .. " (обратное зафиксируется при обратном проходе)")
    else
      MudMapper.dbg("[link] setExit(cur=" .. tostring(cur) .. " -> prev=" .. tostring(prev_id) .. ", " .. tostring(back_dir) .. ")")
      setExit(cur, prev_id, back_dir)
    end

    -- исправляем координаты по направлению из MSDP (только в пределах одной зоны)
    local off = MudMapper.dir_offset[fwd]
    if off then
      if getRoomArea(prev_id) == getRoomArea(cur) then
        local px, py, pz = getRoomCoordinates(prev_id)
        local cx, cy, cz = getRoomCoordinates(cur)
        -- если комната уже есть и на другом уровне (z различается) — её координаты не трогаем
        if cz ~= pz and MudMapper.just_created ~= cur then
          MudMapper.dbg("[link] комната уже есть и z различается (" .. tostring(cz) .. " vs " .. tostring(pz) .. ") — координаты не трогаю")
        else
          MudMapper.dbg("[link] coords cur: (" .. tostring(cx) .. "," .. tostring(cy) .. "," .. tostring(cz) ..
            ") -> (" .. tostring(px+off[1]) .. "," .. tostring(py+off[2]) .. "," .. tostring(pz+off[3]) .. ")")
          setRoomCoordinates(cur, px + off[1], py + off[2], pz + off[3])
        end
      else
        MudMapper.dbg("[link] переход в другую зону — координаты не трогаю")
      end
    end
  end
end

-- выравниваем позицию карты по VNUM и центрируем маркер игрока
function MudMapper.sync_position(vnum, r)
  MudMapper.just_created = nil
  -- currentRoom может быть nil (позиция не восстановилась после захода):
  -- сначала пробуем найти комнату по VNUM-хэшу и позиционировать игрока,
  -- и только при включённом маппинге создаём новую комнату в (0,0,0)
  if not map.currentRoom then
    local id = getRoomIDbyHash(vnum)
    if id and id > 0 then
      -- комната уже есть на карте: позиционируем игрока даже без режима маппинга
      MudMapper.dbg("[sync] комната уже есть id=" .. tostring(id) .. " — позиционирую")
      raiseEvent("sysManualLocationSetEvent", id)
    elseif map.mapping then
      id = createRoomID()
      addRoom(id)
      setRoomName(id, "[" .. vnum .. "] " .. (r.NAME or "Неизвестно"))
      setRoomIDbyHash(id, vnum)
      setRoomArea(id, MudMapper.area_id(r.AREA or "sowmud"))
      setRoomCoordinates(id, 0, 0, 0)
      MudMapper.just_created = id
      MudMapper.dbg("[sync] создаю первую комнату id=" .. tostring(id) .. " в (0,0,0)")
      raiseEvent("sysManualLocationSetEvent", id)
    else
      MudMapper.dbg("[sync] currentRoom=nil, комнаты нет и маппинг выключен — пропуск")
    end
    return
  end

  local cur_hash = getRoomHashByID(map.currentRoom)
  MudMapper.dbg("[sync] vnum=" .. tostring(vnum) .. " cur=" .. tostring(map.currentRoom) .. " cur_hash=" .. tostring(cur_hash))

  if cur_hash ~= vnum then
    local id = getRoomIDbyHash(vnum)
    if id and id > 0 then
      MudMapper.dbg("[sync] комната уже есть id=" .. tostring(id) .. " — переключаюсь")
      raiseEvent("sysManualLocationSetEvent", id)
    elseif map.mapping then
      id = createRoomID()
      addRoom(id)
      setRoomName(id, "[" .. vnum .. "] " .. (r.NAME or "Неизвестно"))
      setRoomIDbyHash(id, vnum)
      local area_id = MudMapper.area_id(r.AREA or "sowmud")
      setRoomArea(id, area_id)
      if area_id == getRoomArea(map.currentRoom) then
        local x, y, z = getRoomCoordinates(map.currentRoom)
        MudMapper.dbg("[sync] создаю комнату id=" .. tostring(id) .. " в (" .. tostring(x+1) .. "," .. tostring(y) .. "," .. tostring(z) .. ")")
        setRoomCoordinates(id, x + 1, y, z)
      else
        MudMapper.place_in_area(id, area_id)
        MudMapper.dbg("[sync] создаю комнату id=" .. tostring(id) .. " в своей зоне")
      end
      MudMapper.just_created = id
      raiseEvent("sysManualLocationSetEvent", id)
    else
      MudMapper.dbg("[sync] маппинг выключен — комнату не создаю")
      return   -- маппинг выключен: не создаём новые комнаты
    end
  end

  centerview(map.currentRoom)
end

-- сохраняем MSDP-выходы комнаты: на следующем ходу по ним восстановим предыдущую
function MudMapper.save_prev_exits(r)
  if type(r.EXITS) == "table" then
    MudMapper.prev_exits = {}
    for d, t in pairs(r.EXITS) do MudMapper.prev_exits[d] = t end
  else
    MudMapper.prev_exits = nil
  end
end

-- VNUM, в который ведёт short_dir по сохранённым MSDP-выходам предыдущей комнаты
function MudMapper.prev_exit_vnum(short_dir)
  if type(MudMapper.prev_exits) ~= "table" then return nil end
  for d, t in pairs(MudMapper.prev_exits) do
    if MudMapper.normalize_dir(d) == short_dir then
      return tostring(t)
    end
  end
  return nil
end

-- главная функция: обрабатываем текущую комнату из MSDP
function MudMapper.update_room(exits_text)
  if not map then return end
  if not msdp then
    MudMapper.dbg("[room] msdp недоступен — пропуск")
    return
  end
  local r = msdp.ROOM
  if not r or not r.VNUM then
    MudMapper.dbg("[room] нет msdp.ROOM/VNUM")
    return
  end
  local vnum = tostring(r.VNUM)
  local area = r.AREA or "sowmud"

  MudMapper.dbg("[room] vnum=" .. vnum .. " name=" .. tostring(r.NAME) .. " area=" .. area .. " last_vnum=" .. tostring(MudMapper.last_vnum))

  if MudMapper.last_vnum == vnum and map.currentRoom then
    MudMapper.dbg("[room] та же комната " .. vnum .. " — только двери")
    MudMapper.apply_doors(exits_text)
    return
  end
  MudMapper.prev_vnum = MudMapper.last_vnum
  MudMapper.last_vnum = vnum
  MudMapper.dbg("[room] prev_vnum=" .. tostring(MudMapper.prev_vnum) .. " last_vnum=" .. tostring(MudMapper.last_vnum))

  map.prompt.hash = vnum
  map.prompt.room = "[" .. vnum .. "] " .. (r.NAME or "Неизвестно")

  MudMapper.dbg("[room] msdp exits: " .. MudMapper.exits_desc(r.EXITS))

  -- маппинг включается ТОЛЬКО вручную (start mapping)
  if map.mapping and area ~= MudMapper.current_area then
    MudMapper.dbg("[room] смена области: " .. tostring(MudMapper.current_area) .. " -> " .. area)
    MudMapper.current_area = area
    -- map.set_area НЕ зовём: он перебросил бы ТЕКУЩУЮ (старую) комнату в новую зону
    centerview(map.currentRoom)
  end

  MudMapper.sync_position(vnum, r)

  -- спидвок: карту не редактируем; по прибытии восстанавливаем исходное состояние
  if MudMapper.walking then
    if MudMapper.walk_target == vnum then
      MudMapper.end_walk()
    end
    -- держим prev_exits актуальными, чтобы после ходьбы restore_prev не взял устаревшие данные
    MudMapper.save_prev_exits(r)
    return
  end

  MudMapper.wire_exits()
  MudMapper.restore_prev()
  MudMapper.link_prev(vnum)
  MudMapper.apply_doors(exits_text)

  -- сохраняем MSDP-выходы текущей комнаты: на следующем ходу восстановим по ним предыдущую
  MudMapper.save_prev_exits(r)
end

-- тёмная комната: MSDP всё равно отдаёт VNUM и выходы
function MudMapper.on_vision_fail()
  MudMapper.dbg("[event] onVisionFail")
  MudMapper.update_room()
end

-- ===== Спидвок: временно отключаем редактирование карты =====
-- на время ходьбы map.mapping выключается (только если был включён),
-- после завершения/таймаута восстанавливается исходное значение.
MudMapper.walking = false
MudMapper.walk_target = nil
MudMapper.walk_saved_mapping = nil
MudMapper.walk_timer = nil

-- запись map.mapping защищена метатаблицей generic_mapper — пишем через map.set
function MudMapper.set_mapping(on)
  if map.set then
    map.set("mapping", on)
  else
    map.mapping = on   -- fallback, если generic_mapper ещё не настроил метатаблицу
  end
end

function MudMapper.start_walk(vnum)
  -- если спидвок уже идёт, не перетираем исходное состояние маппинга
  if not MudMapper.walking then
    MudMapper.walk_saved_mapping = (map.mapping == true)
    -- запоминаем, был ли маппинг включён, и выключаем его на время ходьбы
    if MudMapper.walk_saved_mapping then
      MudMapper.set_mapping(false)
      MudMapper.dbg("[walk] маппинг был включён — временно выключаю")
    else
      MudMapper.dbg("[walk] маппинг и так выключен — не трогаю")
    end
  end
  -- плашка маппинга (mapperLabel.lua), если загружена
  if sow.updateMapperLabel then sow.updateMapperLabel() end
  MudMapper.walking = true
  MudMapper.walk_target = vnum and tostring(vnum) or nil
  if MudMapper.walk_timer then killTimer(MudMapper.walk_timer) end
  MudMapper.walk_timer = tempTimer(sowvar.mapperWalkTimeout, function()
    MudMapper.dbg("[walk] таймаут — путь не завершён, восстанавливаю маппинг")
    MudMapper.end_walk()
  end)
end

function MudMapper.end_walk()
  if not MudMapper.walking then return end
  if MudMapper.walk_timer then killTimer(MudMapper.walk_timer); MudMapper.walk_timer = nil end
  MudMapper.walking = false
  MudMapper.walk_target = nil
  if MudMapper.walk_saved_mapping then
    MudMapper.set_mapping(true)
    MudMapper.dbg("[walk] спидвок завершён — маппинг включён обратно")
  else
    MudMapper.dbg("[walk] спидвок завершён — маппинг остаётся выключенным")
  end
  -- плашка маппинга (mapperLabel.lua), если загружена
  if sow.updateMapperLabel then sow.updateMapperLabel() end
  MudMapper.walk_saved_mapping = nil
end

-- спидвок, запущенный generic_mapper (двойной клик по карте и т.п.)
-- ВАЖНО: sysSpeedwalkFinished не используем — он срабатывает при отправке последней
-- команды, а не по прибытии. Завершение ловим по VNUM цели в update_room или по таймауту.
function MudMapper.on_speedwalk_started()
  local target_id = speedWalkPath and speedWalkPath[#speedWalkPath]
  local target_vnum = target_id and getRoomHashByID(target_id)
  if not target_vnum or target_vnum == "" then target_vnum = nil end
  MudMapper.dbg("[walk] sysSpeedwalkStarted target_id=" .. tostring(target_id) ..
    " target_vnum=" .. tostring(target_vnum))
  MudMapper.start_walk(target_vnum)
end

function MudMapper.on_speedwalk_stopped()
  MudMapper.dbg("[walk] sysSpeedwalkStopped")
  MudMapper.end_walk()
end

-- speedwalk в комнату по VNUM (с паузами после "куп 1" и т.п.)
-- portal_cmd (опционально): "куп 1" или "куп 2" — заменить все шаги-порталы на эту команду
function MudMapper.goto_vnum(vnum, portal_cmd)
  local target = getRoomIDbyHash(tostring(vnum))
  if not (target and target > 0) then
    MudMapper.echo("Комната " .. tostring(vnum) .. " ещё не в карте")
    return
  end

  local cur = map.currentRoom
  if not cur then
    MudMapper.echo("Не знаю, где вы")
    return
  end

  getPath(cur, target)
  if not speedWalkPath or #speedWalkPath == 0 then
    MudMapper.echo("Путь не найден")
    return
  end

  local cmds = {}
  for i = 1, #speedWalkDir do cmds[i] = speedWalkDir[i] end

  -- заменяем шаг-портал ("куп 1"/"куп 2") на предпочитаемую команду
  if portal_cmd and MudMapper.portal_fee_cmds[portal_cmd] then
    for i, c in ipairs(cmds) do
      if MudMapper.portal_fee_cmds[c] then
        cmds[i] = portal_cmd
      end
    end
  end

  MudMapper.start_walk(vnum)
  MudMapper.send_path(cmds, 1)
end

-- пошаговая отправка: обычные команды копим в пачку через ";",
-- портальная команда закрывает пачку, после неё ждём строку-подтверждение
function MudMapper.send_path(cmds, i)
  local buf = {}
  while cmds[i] do
    local cmd = cmds[i]
    local pat = MudMapper.cmd_wait and MudMapper.cmd_wait[cmd]
    if pat then
      buf[#buf + 1] = cmd
      MudMapper.flush_cmds(buf)
      MudMapper.dbg('[walk] ждём строку "' .. pat .. '" после "' .. cmd .. '"')
      MudMapper.wait_line(pat, function()
        MudMapper.send_path(cmds, i + 1)
      end)
      return
    end
    buf[#buf + 1] = cmd
    i = i + 1
  end

  MudMapper.flush_cmds(buf)
  MudMapper.dbg("[walk] путь завершён")
end

-- отправляем накопленные команды одной строкой: "n;n;s;w;w;w;w;куп 1"
function MudMapper.flush_cmds(buf)
  if not buf or #buf == 0 then return end
  local line = table.concat(buf, ";")
  MudMapper.dbg('[walk] шлю пачкой: "' .. line .. '"')
  send(line)
end

-- ждём появления строки-подтверждения (с таймаутом)
function MudMapper.wait_line(pat, cb)
  local fired = false
  local timer_id
  local trig_id = tempTrigger(pat, function()
    if not fired then
      fired = true
      killTimer(timer_id)
      cb()
    end
  end)
  timer_id = tempTimer(sowvar.mapperWaitTimeout, function()
    if not fired then
      fired = true
      killTrigger(trig_id)
      MudMapper.echo("Таймаут ожидания строки: " .. pat)
    end
  end)
end

-- ===== Death trap (DT) =====
-- Комната-ловушка: при заходе игрок мгновенно умирает.
-- Помечаем её lockRoom (маппер никогда не проложит путь через неё)
-- и вешаем фичу "#" (видно на карте и ищется через searchRoomUserData).

MudMapper.dt_feature = "#"   -- имя фичи DT
MudMapper.dt_char = "#"      -- буква-маркер на 2D-карте
MudMapper.dt_env = 30                -- выделенный environment для DT
MudMapper.dt_color = {128, 128, 128} -- серый RGB

-- ===== Телепорт-комната (TP) =====
-- Комната, при входе в которую игрока сразу выбрасывает в случайную соседнюю клетку
-- (например, магический вихрь). Рисуем её синим и буквой "Т", блокируем для спидвока.
MudMapper.tp_feature = "Т"         -- имя фичи TP
MudMapper.tp_char = "Т"            -- буква-маркер на 2D-карте
MudMapper.tp_env = 31              -- выделенный environment для TP
MudMapper.tp_color = {0, 140, 255} -- синий RGB

-- создать фичу "#" при первом использовании (идемпотентно)
function MudMapper.ensure_dt_feature()
  if not map then return false end
  local feats = (map.getMapFeatures and map.getMapFeatures()) or {}
  if not feats[MudMapper.dt_feature] then
    if not map.createMapFeature then return false end
    map.createMapFeature(MudMapper.dt_feature, MudMapper.dt_char)
  end
  return true
end

-- пометить комнату по ID: заблокировать + фича "#"
function MudMapper.mark_dt(room_id)
  if not map then return false end
  room_id = room_id or map.currentRoom
  if not room_id or not getRoomName(room_id) then
    MudMapper.echo("Комната не найдена (id=" .. tostring(room_id) .. ")")
    return false
  end
  lockRoom(room_id, true)
  setCustomEnvColor(MudMapper.dt_env, MudMapper.dt_color[1], MudMapper.dt_color[2], MudMapper.dt_color[3], 255)
  setRoomEnv(room_id, MudMapper.dt_env)
  MudMapper.ensure_dt_feature()
  if map.roomCreateMapFeature then
    map.roomCreateMapFeature(MudMapper.dt_feature, room_id)
  end
  local vnum = getRoomHashByID(room_id)
  MudMapper.echo("DT: комната " .. tostring(vnum or "?") ..
    " (#" .. tostring(room_id) .. ") заблокирована и помечена '" .. MudMapper.dt_feature .. "'")
  MudMapper.dbg("[dt] lockRoom + feature на комнате id=" .. tostring(room_id))
  return true
end

-- снять пометку DT
function MudMapper.unmark_dt(room_id)
  if not map then return false end
  room_id = room_id or map.currentRoom
  if not room_id or not getRoomName(room_id) then return false end
  lockRoom(room_id, false)
  setRoomEnv(room_id, -1)
  if map.roomDeleteMapFeature then
    map.roomDeleteMapFeature(MudMapper.dt_feature, room_id)
  end
  MudMapper.echo("Комната #" .. tostring(room_id) .. " разблокирована, фича DT снята")
  return true
end

-- создать фичу "Т" при первом использовании (идемпотентно)
function MudMapper.ensure_tp_feature()
  if not map then return false end
  local feats = (map.getMapFeatures and map.getMapFeatures()) or {}
  if not feats[MudMapper.tp_feature] then
    if not map.createMapFeature then return false end
    map.createMapFeature(MudMapper.tp_feature, MudMapper.tp_char)
  end
  return true
end

-- пометить комнату как телепорт: заблокировать + синий цвет + фича "Т"
function MudMapper.mark_tp(room_id)
  if not map then return false end
  room_id = room_id or map.currentRoom
  if not room_id or not getRoomName(room_id) then return false end
  lockRoom(room_id, true)
  setCustomEnvColor(MudMapper.tp_env, MudMapper.tp_color[1], MudMapper.tp_color[2], MudMapper.tp_color[3], 255)
  setRoomEnv(room_id, MudMapper.tp_env)
  MudMapper.ensure_tp_feature()
  if map.roomCreateMapFeature then
    -- не вызываем повторно, если фича уже стоит (иначе generic_mapper пишет предупреждение
    -- "Room '...' has already map feature ..." на каждом повторном телепорте)
    local present = false
    local rfeats = (map.getRoomMapFeatures and map.getRoomMapFeatures(room_id)) or {}
    for _, f in ipairs(rfeats) do
      if string.lower(tostring(f)) == string.lower(MudMapper.tp_feature) then present = true break end
    end
    if not present then
      map.roomCreateMapFeature(MudMapper.tp_feature, room_id)
    end
  end
  MudMapper.dbg("[tp] lockRoom + feature '" .. MudMapper.tp_feature .. "' на комнате id=" .. tostring(room_id))
  return true
end

-- создать/получить телепорт-комнату по VNUM и пометить её
function MudMapper.ensure_teleport_room(vnum, area_id, x, y, z)
  local id = getRoomIDbyHash(tostring(vnum))
  if not (id and id > 0) then
    id = createRoomID()
    addRoom(id)
    setRoomName(id, "[" .. tostring(vnum) .. "] Телепорт")
    setRoomIDbyHash(id, tostring(vnum))
    setRoomArea(id, area_id or MudMapper.area_id("sowmud"))
    -- ставим в ожидаемую позицию; при коллизии кладём справа от самой правой комнаты
    local free = true
    for _, rid in ipairs(getAreaRooms(area_id) or {}) do
      if rid ~= id then
        local rx, ry, rz = getRoomCoordinates(rid)
        if rx == x and ry == y and rz == z then free = false break end
      end
    end
    if free then
      setRoomCoordinates(id, x, y, z)
    else
      MudMapper.place_in_area(id, area_id)
    end
  end
  MudMapper.mark_tp(id)
  return id
end

-- найти VNUM комнаты в направлении s по MSDP-выходам текущей комнаты
function MudMapper.exit_vnum(s)
  if not msdp then return nil end
  local r = msdp.ROOM
  if not r or type(r.EXITS) ~= "table" then return nil end
  for d, v in pairs(r.EXITS) do
    if MudMapper.normalize_dir(d) == s then
      return tostring(v)
    end
  end
  return nil
end

-- "дт восток" / "дт в": пометить комнату в направлении как DT.
-- Комната создаётся, если её ещё нет на карте; затем блокируется и метится фичей "#".
function MudMapper.mark_dt_dir(dir)
  if not map then return false end
  local s = MudMapper.normalize_dir(dir)
  if not s or not MudMapper.exit_dirs[s] then
    MudMapper.echo("Неизвестное направление: " .. tostring(dir))
    return false
  end
  local cur = map.currentRoom
  if not cur then
    MudMapper.echo("Не знаю, где вы")
    return false
  end

  local target_vnum = MudMapper.exit_vnum(s)
  local id
  if target_vnum then
    id = getRoomIDbyHash(target_vnum)
    if not (id and id > 0) then
      -- комнаты ещё нет на карте — создаём
      id = createRoomID()
      addRoom(id)
      setRoomName(id, "[" .. target_vnum .. "] Неизвестно")
      setRoomIDbyHash(id, target_vnum)
      local r = msdp.ROOM
      setRoomArea(id, MudMapper.area_id(r and r.AREA or "sowmud"))
      local x, y, z = getRoomCoordinates(cur)
      local off = MudMapper.dir_offset[s] or {1, 0, 0}
      setRoomCoordinates(id, x + off[1], y + off[2], z + off[3])
      MudMapper.dbg("[dt] создаю комнату vnum=" .. target_vnum .. " id=" .. tostring(id))
    end
  else
    -- MSDP не сообщает выход (скрытый) — пробуем по уже натянутому выходу карты
    id = map.relativeroom and map.relativeroom(cur, s)
    if not id then
      MudMapper.echo("Не могу найти комнату в направлении " .. tostring(s) .. " (нет выхода в MSDP и на карте)")
      return false
    end
  end

  -- связываем выход из текущей комнаты (убираем стаб, если был)
  setExit(cur, id, s)
  local num = MudMapper.stub_num[s]
  if num then setExitStub(cur, num, false) end
  -- обратный выход, чтобы карта была согласованной
  setExit(id, cur, MudMapper.reverse_dir[s])

  return MudMapper.mark_dt(id)
end

-- ===== Инициализация =====
function MudMapper.init()
  if not map then
    tempTimer(1, MudMapper.init)
    return
  end
  map.setConfigs("custom_name_search", false)
  map.setConfigs("mode", "normal")
  map.setConfigs("stretch_map", false)

  -- ЧИНИМ lang_dirs: восстанавливаем английские значения по умолчанию.
  local en = {
    n="n", ne="ne", nw="nw", e="e", w="w", s="s", se="se", sw="sw",
    u="u", d="d", ["in"]="in", out="out",
    north="north", northeast="northeast", east="east", west="west",
    south="south", southeast="southeast", southwest="southwest",
    northwest="northwest", up="up", down="down", l="l", look="look",
    ed="ed", eu="eu", eastdown="eastdown", eastup="eastup",
    nd="nd", nu="nu", northdown="northdown", northup="northup",
    sd="sd", su="su", southdown="southdown", southup="southup",
    wd="wd", wu="wu", westdown="westdown", westup="westup",
  }
  map.configs.lang_dirs = en

  -- пересобираем translate: английский (identity) + русский
  map.configs.translate = {}
  for k, v in pairs(en) do
    map.configs.translate[v] = k
  end

  -- добавляем русские направления
  local ru = {
    ["север"]="north", ["с"]="n",
    ["юг"]="south",    ["ю"]="s",
    ["восток"]="east", ["в"]="e",
    ["запад"]="west",  ["з"]="w",
    ["вверх"]="up",    ["вв"]="u",
    ["вниз"]="down",   ["вн"]="d",
  }
  for k, v in pairs(ru) do
    map.configs.translate[k] = v
  end

  MudMapper.echo("интеграция со Сферой Миров успешно настроена!")
  MudMapper.dbg("[init] stretch_map=false, mode=normal")
end

-- Обработчики событий. Строковое имя обработчика компилируется в глобальном окружении,
-- поэтому путь начинается с `sowvar`: модуль живёт в sowvar, а глобального MudMapper больше нет.
-- id запоминаем в самом модуле и при перезагрузке скрипта старые снимаем — иначе каждый
-- reload добавляет по копии обработчиков.
for _, id in ipairs(MudMapper.handlers or {}) do
  killAnonymousEventHandler(id)
end
MudMapper.handlers = {
  registerAnonymousEventHandler("sysProtocolEnabled", "sow.MudMapper.on_protocol"),
  registerAnonymousEventHandler("msdp.ROOM", "sow.MudMapper.on_msdp_room"),
  registerAnonymousEventHandler("sysDataSendRequest", "sow.MudMapper.on_send"),
  registerAnonymousEventHandler("sysSpeedwalkStarted", "sow.MudMapper.on_speedwalk_started"),
  registerAnonymousEventHandler("sysSpeedwalkStopped", "sow.MudMapper.on_speedwalk_stopped"),
}

tempTimer(1, MudMapper.init)
