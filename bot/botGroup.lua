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
-- В первом пакете после боя всегда (после очистки) уходит гг !оде все —
-- во время боя могут выбить оружие из рук.
-- Перед дебаффами вызывается локальный «сумм» (без гг !сумм): если кто-то
-- из игроков группы онлайн и не «Рядом», бот призывает его (sow.GroupSummon),
-- ждёт свежую таблицу и только потом отправляет лечение. В комнате после
-- шага .соло (группа намеренно оставлена) призыв не вызывается.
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
GC.warnedNoSummon = false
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

local HOLD_CMD = "гг !к свобод.воля"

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
-- flask_sent — таблица уже отправленных фляг (по имени): фляга после боя
-- уходит один раз и не повторяется, пока эффект ещё виден в таблице.
-- hold_sent — команда холда/молчи уже отправлена в этой клетке: без повторов.
-- Второе возвращаемое значение — список отправляемых фляг-команд.
function GC.plan(rows, char_name, flask_sent, hold_sent)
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
  if need_free and not hold_sent then cmds[#cmds + 1] = HOLD_CMD end
  if need_life then cmds[#cmds + 1] = "гг !к слов.жиз" end
  if need_light then cmds[#cmds + 1] = "гг !к слов.све" end
  if need_clean then cmds[#cmds + 1] = "гг !к обряд.очищ" end
  local flask_cmds = {}
  for _, name in ipairs(names) do
    local key = fold(name)
    if not (flask_sent and flask_sent[key]) then
      local cmd = "сказ " .. name .. " !осуш фляг.разру.закл"
      cmds[#cmds + 1] = cmd
      flask_cmds[#flask_cmds + 1] = { name = name, key = key, cmd = cmd }
    end
  end
  return cmds, flask_cmds
end

local function group_module()
  local sw = rawget(_G, "sowui")
  local G = type(sw) == "table" and sw.group or nil
  if type(G) == "table" and type(G.rows) == "table" then return G end
  return nil
end

local function summon_module()
  local sw = rawget(_G, "sow")
  local M = type(sw) == "table" and sw.GroupSummon or nil
  if type(M) == "table" and type(M.eligible) == "function"
     and type(M.commands) == "function" then
    return M
  end
  return nil
end

local function summon_names(G, now)
  local M = summon_module()
  if not M then
    if not GC.warnedNoSummon then
      GC.warnedNoSummon = true
      Bot.warn("<orange>Группа: sow.GroupSummon не найден — призыв отставших отключён")
    end
    return {}
  end
  if type(Bot.group_solo_active) == "function" and Bot.group_solo_active() then
    return {}
  end
  local ok, names = pcall(M.eligible, G and G.rows or {}, Bot.profile("char_name"), now)
  if ok and type(names) == "table" then return names end
  return {}
end

local function summon_commands(G, now)
  local M = summon_module()
  if not M then return {} end
  local ok, cmds = pcall(M.commands, G and G.rows or {}, Bot.profile("char_name"), now)
  if ok and type(cmds) == "table" then return cmds end
  return {}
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

local function has_group_command(cmds)
  for _, cmd in ipairs(cmds) do
    if cmd:match("^гг%s*!") then return true end
  end
  return false
end

local function timeout_pause(G, A)
  local timeout = tonumber(Bot.config.groupCareTimeout) or 30
  local rows = G and G.rows or {}
  local cmds = GC.plan(rows, Bot.profile("char_name"), A and A.flask_sent, A and A.hold_sent)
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
      flask_sent = {},
      hold_sent = false,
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
  local cmds, flask_cmds = GC.plan(G.rows or {}, Bot.profile("char_name"), A.flask_sent, A.hold_sent)
  local flask_by_cmd = {}
  for _, item in ipairs(flask_cmds or {}) do
    flask_by_cmd[item.cmd] = item
  end
  local equip_pending = not A.equip_sent
  local names = summon_names(G, now)
  local scmds = (#names > 0) and summon_commands(G, now) or {}
  local need_summon = #scmds > 0
  if #cmds == 0 and not equip_pending and not need_summon then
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

  if need_summon then
    if A.last_summon_at and (now - A.last_summon_at) < repeat_sec then
      A.phase = "cooldown"
      A.cooldown_until = A.last_summon_at + repeat_sec
      return false
    end
    local slog = {}
    local sany = false
    -- первым пакетом после боя (после очистки) экипируем группу, лечение
    -- откладываем до призыва отставших
    if equip_pending then
      if not A.self_cleared then
        if not Bot.send("очистить") then return false end
        A.self_cleared = true
        slog[#slog + 1] = "очистить"
        sany = true
      end
      if not Bot.send("гг !очистить") then return false end
      slog[#slog + 1] = "гг !очистить"
      sany = true
      if not Bot.send("гг !оде все") then return false end
      A.equip_sent = true
      slog[#slog + 1] = "гг !оде все"
      sany = true
    end
    local sent_summon = false
    for _, cmd in ipairs(scmds) do
      if Bot.send(cmd) then
        slog[#slog + 1] = cmd
        sany = true
        sent_summon = true
      else
        break
      end
    end
    if not sany then return false end
    Bot.dbg("[группа] отправлено: " .. table.concat(slog, " | "))
    if sent_summon then
      A.last_summon_at = now
      A.wait_version = ver
      A.phase = "wait"
      A.next_refresh_at = now + refresh_delay
    end
    return false
  end

  local sent_log = {}
  local sent_any = false
  -- групповая очистка нужна перед гг !оде все и перед групповыми командами;
  -- локальная очистить — один раз на клетку перед первой такой отправкой
  local need_clear = equip_pending or has_group_command(cmds)
  if need_clear then
    if not A.self_cleared then
      -- ждать подтверждение очистки не нужно — очистка выполняется раньше
      -- остальных команд
      if not Bot.send("очистить") then return false end
      A.self_cleared = true
      sent_log[#sent_log + 1] = "очистить"
      sent_any = true
    end
    if not Bot.send("гг !очистить") then return false end
    sent_log[#sent_log + 1] = "гг !очистить"
    sent_any = true
  end
  if equip_pending then
    -- после боя перед ходом всегда возвращаем экипировку всей группе:
    -- во время боя могли выбить оружие из рук
    if not Bot.send("гг !оде все") then return false end
    A.equip_sent = true
    sent_log[#sent_log + 1] = "гг !оде все"
    sent_any = true
  end
  for _, cmd in ipairs(cmds) do
    if Bot.send(cmd) then
      sent_log[#sent_log + 1] = cmd
      sent_any = true
      local fitem = flask_by_cmd[cmd]
      if fitem then A.flask_sent[fitem.key] = true end
      if cmd == HOLD_CMD then A.hold_sent = true end
    end
  end
  if not sent_any then return false end
  Bot.dbg("[группа] отправлено: " .. table.concat(sent_log, " | "))
  if #cmds == 0 then
    -- лечить нечего: отправлен только пакет с гг !оде все, ждать обновление
    -- группы не нужно
    GC.active = nil
    GC.done_room = room
    return true
  end
  A.last_send_at = now
  A.wait_version = ver
  A.phase = "wait"
  A.next_refresh_at = now + refresh_delay
  return false
end

return GC
