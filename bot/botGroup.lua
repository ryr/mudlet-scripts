-- name: botGroup
-- group: (root)
-- order: 4
-- active: yes
-- =====================================================================
-- BotGroup — проверка состояния согруппников после боя в клетке
-- =====================================================================
-- Перед переходом дальше (после завершения всех боёв в клетке), если в
-- группе больше одного человека, бот смотрит таблицу sowui.group.rows
-- (только участники с активным эффектом «Рядом», кроме себя) и отправляет
-- нужные команды в порядке:
--   позиция (Сидит → гг !вст, Спит → гг !проснут),
--   Х/М → гг !к свобод.воля,
--   Я → гг !к слов.жиз,
--   С → гг !к слов.све,
--   П → гг !к обряд.очищ,
--   Ф/У/З → сказ <имя> !осуш фляг.разру.закл.
-- После отправки ждёт свежее обновление группы (sowui.group.data_version),
-- при необходимости повторяет команды с паузой; по таймауту ставит бота на
-- паузу (эквивалент «.бот пауза»).
--
-- Настройки в Bot.config:
--   groupCare                = true/false
--   groupCareTimeout         = 30   -- сек до паузы
--   groupCareRepeat          = 3    -- сек между повторами команд
--   groupCareRefreshDelay    = 1.5  -- сек перед запросом свежей группы
--   groupCareRefreshEvery    = 2    -- сек между повторными запросами группы
-- =====================================================================

Bot = Bot or {}
local GC = type(Bot.groupCare) == "table" and Bot.groupCare or {}
GC.gen = (GC.gen or 0) + 1
GC.active = nil
GC.done_room = nil
GC.warnedMissing = false
GC.warnedNoChar = false
Bot.groupCare = GC

local UTF8_CHAR = "[%z\1-\127\194-\244][\128-\191]*"

local function trim(s)
  if type(Bot.trim) == "function" then return Bot.trim(s) end
  return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function fold(s)
  if type(Bot.fold) == "function" then return Bot.fold(s) end
  return tostring(s or ""):lower()
end

local NAME_LETTER = {
  ["Рядом"] = "Р", ["Ряд"] = "Р",
  ["Холд"] = "Х",
  ["Молч"] = "М", ["Молчание"] = "М",
  ["Слеп"] = "С",
  ["Яд"] = "Я",
  ["Бол"] = "Б", ["Болезнь"] = "Б",
  ["Пол"] = "Ф", ["Полим"] = "Ф",
  ["Прокл"] = "П", ["Проклятие"] = "П",
  ["Укр"] = "У", ["Украс"] = "У",
  ["Забв"] = "З", ["Забвение"] = "З",
}

local function effect_letter(e)
  if type(e) ~= "table" then return nil end
  if type(e.letter) == "string" and e.letter ~= "" then return e.letter end
  local n = trim(e.name or "")
  if NAME_LETTER[n] then return NAME_LETTER[n] end
  return n:match(UTF8_CHAR)
end

local function row_has(row, letter)
  for _, e in ipairs(row.effects or {}) do
    if e.on == true and effect_letter(e) == letter then return true end
  end
  return false
end

-- Список команд по текущей таблице группы (чистая функция, без отправки).
-- char_name — имя своего персонажа: его строка игнорируется.
function GC.plan(rows, char_name)
  local cmds = {}
  local need_sit, need_sleep = false, false
  local need_free, need_life, need_light, need_clean = false, false, false, false
  local names, seen = {}, {}
  local self_key = trim(char_name or "")
  self_key = self_key ~= "" and fold(self_key) or nil

  for _, row in ipairs(rows or {}) do
    if type(row) == "table" then
      local name = trim(row.name or "")
      local key = fold(name)
      local is_self = self_key ~= nil and key == self_key
      if not is_self and row_has(row, "Р") then
        local pos = fold(trim(row.pos or ""))
        if pos == "сидит" then
          need_sit = true
        elseif pos == "спит" then
          need_sleep = true
        end
        if row_has(row, "Х") or row_has(row, "М") then need_free = true end
        if row_has(row, "Я") then need_life = true end
        if row_has(row, "С") then need_light = true end
        if row_has(row, "П") then need_clean = true end
        if row_has(row, "Ф") or row_has(row, "У") or row_has(row, "З") then
          if name ~= "" and not seen[key] then
            seen[key] = true
            names[#names + 1] = name
          end
        end
      end
    end
  end

  -- последовательность: позиция, Х/М, Я, С, П, остальное (Ф/У/З)
  if need_sit then cmds[#cmds + 1] = "гг !вст" end
  if need_sleep then cmds[#cmds + 1] = "гг !проснут" end
  if need_free then cmds[#cmds + 1] = "гг !к свобод.воля" end
  if need_life then cmds[#cmds + 1] = "гг !к слов.жиз" end
  if need_light then cmds[#cmds + 1] = "гг !к слов.све" end
  if need_clean then cmds[#cmds + 1] = "гг !к обряд.очищ" end
  for _, name in ipairs(names) do
    cmds[#cmds + 1] = "сказ " .. name .. " !осуш фляг.разру.закл"
  end
  return cmds
end

local function group_module()
  local sw = rawget(_G, "sowui")
  local G = type(sw) == "table" and sw.group or nil
  if type(G) == "table" and type(G.rows) == "table" then return G end
  return nil
end

local function version_of(G)
  local v = G and tonumber(G.data_version)
  return v or 0
end

local function request_refresh(G)
  if G and type(G.refresh) == "function" then
    pcall(G.refresh, true)
    return true
  end
  return false
end

function GC.reset()
  GC.active = nil
  GC.done_room = nil
end

-- новый бой в клетке — проверка после него должна пройти заново
function GC.on_fight()
  GC.active = nil
  GC.done_room = nil
end

function GC.on_room(room)
  GC.reset()
end

-- пришла строка «Очередь команд очищена.» — можно слать остальные команды
function GC.on_line(line)
  local A = GC.active
  if not A or (A.phase ~= "clear_wait" and A.phase ~= "self_clear_wait") then return end
  local s = fold(line or "")
  if s:find(fold("Очередь команд очищена"), 1, true) then
    A.clear_confirmed = Bot.now()
  end
end

local function has_group_command(cmds)
  for _, cmd in ipairs(cmds) do
    if cmd:match("^гг%s*!") then return true end
  end
  return false
end

local function send_list(cmds)
  local sent_any = false
  local sent_log = {}
  for _, cmd in ipairs(cmds) do
    if Bot.send(cmd) then
      sent_any = true
      sent_log[#sent_log + 1] = cmd
    end
  end
  return sent_any, sent_log
end

local function timeout_pause(G, A)
  local timeout = tonumber(Bot.config.groupCareTimeout) or 30
  local rows = G and G.rows or {}
  local cmds = GC.plan(rows, Bot.profile("char_name"))
  local detail = (#cmds > 0) and ("осталось: " .. table.concat(cmds, " | "))
    or "не удалось дождаться обновления группы"
  GC.active = nil
  GC.done_room = nil
  Bot.warn("<orange>Группа: за " .. tostring(timeout) .. "с состояние не исправилось (" ..
    detail .. ") — ставлю бота на паузу")
  if type(Bot.command) == "function" then
    pcall(Bot.command, "пауза", "1")
  else
    Bot.paused = true
  end
end

-- true — можно идти дальше; false — маршрут ждёт (команды отправлены/ждём группу)
function GC.gate()
  if not Bot.config.groupCare then return true end
  if Bot.state ~= "walk" then return true end
  if not Bot.cellFought then return true end

  local room = tostring(Bot.vnum() or "")
  if GC.done_room ~= nil and GC.done_room == room then return true end

  local now = Bot.now()
  local G = group_module()
  if not G then
    if not GC.warnedMissing then
      GC.warnedMissing = true
      Bot.warn("<orange>Группа: пакет sowui/sowui.group не найден — проверка согруппников отключена")
    end
    GC.done_room = room
    return true
  end

  local timeout = tonumber(Bot.config.groupCareTimeout) or 30
  local repeat_sec = tonumber(Bot.config.groupCareRepeat) or 3
  local refresh_delay = tonumber(Bot.config.groupCareRefreshDelay) or 1.5
  local refresh_every = tonumber(Bot.config.groupCareRefreshEvery) or 2

  if not GC.active then
    local rows = G.rows or {}
    local gcount = tonumber(Bot.profile("group_count")) or 1
    if #rows <= 1 and gcount <= 1 then
      GC.done_room = room
      return true
    end
    local char_name = Bot.profile("char_name")
    if (not char_name or tostring(char_name) == "") and not GC.warnedNoChar then
      GC.warnedNoChar = true
      Bot.warn("<orange>Группа: не задан sowvar.char_name — свой персонаж не исключается из проверки")
    end
    local ver = version_of(G)
    GC.active = {
      gen = GC.gen,
      room = room,
      started_at = now,
      deadline = now + timeout,
      phase = "fresh",
      wait_version = ver,
      eval_version = ver,
      last_send_at = 0,
      next_refresh_at = now + refresh_every,
    }
    request_refresh(G)
    return false
  end

  local A = GC.active
  if A.gen ~= GC.gen or A.room ~= room then
    GC.active = nil
    return false
  end
  if now >= (A.deadline or 0) then
    timeout_pause(G, A)
    return false
  end

  local ver = version_of(G)
  local function maybe_refresh()
    if now >= (A.next_refresh_at or 0) then
      request_refresh(G)
      A.next_refresh_at = now + refresh_every
    end
  end

  if A.phase == "fresh" then
    if ver > A.wait_version then
      A.phase = "evaluate"
      A.eval_version = ver
    else
      maybe_refresh()
      return false
    end
  end

  if A.phase == "wait" then
    if ver > A.wait_version then
      A.phase = "evaluate"
      A.eval_version = ver
    else
      maybe_refresh()
      return false
    end
  end

  if A.phase == "self_clear_wait" then
    local wait_sec = tonumber(Bot.config.groupCareClearWait) or 1.5
    if A.clear_confirmed or now - (A.clear_sent_at or now) >= wait_sec then
      A.clear_confirmed = nil
      if not Bot.send("гг !очистить") then return false end
      Bot.dbg("[группа] отправлено: гг !очистить")
      A.self_cleared = true
      A.phase = "clear_wait"
      A.clear_sent_at = now
      return false
    end
    return false
  end

  if A.phase == "clear_wait" then
    local wait_sec = tonumber(Bot.config.groupCareClearWait) or 1.5
    if A.clear_confirmed or now - (A.clear_sent_at or now) >= wait_sec then
      local pending = A.pending or {}
      A.pending, A.clear_confirmed = nil, nil
      local sent_any, sent_log = send_list(pending)
      if not sent_any then
        A.phase = "evaluate"
        return false
      end
      Bot.dbg("[группа] после очистки отправлено: " .. table.concat(sent_log, " | "))
      A.last_send_at = now
      A.wait_version = ver
      A.phase = "wait"
      A.next_refresh_at = now + refresh_delay
      return false
    end
    return false
  end

  if A.phase == "cooldown" then
    if ver > A.eval_version then
      A.phase = "evaluate"
      A.eval_version = ver
    elseif now >= (A.cooldown_until or 0) then
      A.phase = "evaluate"
    else
      return false
    end
  end

  -- phase == "evaluate": свежая таблица группы
  local cmds = GC.plan(G.rows or {}, Bot.profile("char_name"))
  if #cmds == 0 then
    GC.active = nil
    GC.done_room = room
    Bot.dbg("[группа] все рядом стоящие в порядке")
    return true
  end
  if A.last_send_at > 0 and (now - A.last_send_at) < repeat_sec then
    A.phase = "cooldown"
    A.cooldown_until = A.last_send_at + repeat_sec
    return false
  end
  if Bot.coin_waiting and Bot.coin_waiting() then return false end

  if has_group_command(cmds) then
    A.pending = cmds
    if not A.self_cleared then
      -- перед первой отправкой гг !очистить очищаем свою очередь локально
      -- и дожидаемся «Очередь команд очищена.»
      if not Bot.send("очистить") then return false end
      Bot.dbg("[группа] отправлено: очистить")
      A.phase = "self_clear_wait"
      A.clear_sent_at = now
      A.clear_confirmed = nil
      return false
    end
    if not Bot.send("гг !очистить") then return false end
    Bot.dbg("[группа] отправлено: гг !очистить")
    A.phase = "clear_wait"
    A.clear_sent_at = now
    A.clear_confirmed = nil
    return false
  end
  local sent_any, sent_log = send_list(cmds)
  if not sent_any then return false end
  Bot.dbg("[группа] отправлено: " .. table.concat(sent_log, " | "))
  A.last_send_at = now
  A.wait_version = ver
  A.phase = "wait"
  A.next_refresh_at = now + refresh_delay
  return false
end

return GC
