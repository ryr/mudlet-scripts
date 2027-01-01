-- name: botWalk
-- group: (root)
-- order: 2
-- active: yes
-- =====================================================================
-- BotWalk — пошаговый проход маршрута зоны (гибридная навигация)
-- =====================================================================
-- Один шаг маршрута = одна команда + ack по msdp.ROOM.VNUM.
-- Если VNUM после хода не совпал с ожидаемым (телепорт, сбили, дверь),
-- включается recovery: мягкий ресинк по маршруту, затем generic_mapper
-- (getPath) — и всё это тем же пошаговым циклом, с добиванием мобов.
--
-- Зависимости: BotCore (глобал Bot), BotCombat (удар по номеру), mapper.lua.
-- =====================================================================

Bot = Bot or {}
Bot.walk = Bot.walk or {}
local W = Bot.walk

-- Пред-взвод шага-триггера: сообщение могло прийти РАНЬШЕ, чем шаг стал активным.
-- Пока в комнате идёт бой, W.pulse не доходит до шага (in_battle), а строку
-- («Астарот мертв» и т.п.) уже прислали. W.prearm_line запоминает её по индексу
-- шага, и когда walk до шага доберётся — он просто идёт дальше.
Bot.triggerSeen = Bot.triggerSeen or {}

local function fmt(...)
  return string.format(...)
end

-- ===================== старт / выравнивание =====================

-- на старте пропускаем шаги, в комнате которых уже стоим
function W.resync()
  if not Bot.route then return end
  local vnum = Bot.vnum()
  if vnum == "" then return end
  while Bot.i <= #Bot.route.steps do
    local step = Bot.route.steps[Bot.i]
    if step.dir and step.room and tostring(step.room) == vnum then
      Bot.i = Bot.i + 1
    else
      break
    end
  end
end

-- «Окованный сундук заперт.» — это контейнер, а не выход: триггер профиля
-- ловит любое «… заперт.», и без этого фильтра бот принимал ответ на «оов сун»
-- за заблокированный ход.
Bot.container_words = Bot.container_words or {
  "сундук", "сундуч", "ларец", "ящик", "сейф", "шкаф", "контейнер",
}

function Bot.is_container_name(name)
  local s = Bot.fold(name or "")
  for _, word in ipairs(Bot.container_words) do
    if s:find(word, 1, true) then return true end
  end
  return false
end

-- «Вы замерли на месте, не в силах шевельнуться!» — ход не проходит, но это
-- не дверь и не ошибка маршрута. Пока персонаж замер, повторяем движение и
-- НЕ расходуем doorAttempts/recover: иначе после пяти повторов бот уходил в
-- recovery и падал с «не довёл до комнаты».
-- Паттерн адресован ИГРОКУ («Вы …») и сверяется С НАЧАЛА строки: строки мобов
-- («…муравей замер на месте…») не должны включать «замер».
Bot.hold_patterns = {
  "Вы замерли на месте",   -- «Вы замерли на месте, не в силах шевельнуться!»
}

function W.hold_line(line)
  local s = Bot.fold(Bot.trim(line or ""))
  for _, pattern in ipairs(Bot.hold_patterns) do
    local p = Bot.fold(pattern)
    if p ~= "" and s:sub(1, #p) == p then   -- строка НАЧИНАЕТСЯ с фразы
      if Bot.state == "walk" then
        Bot.hold = true
        if not Bot.holdWarned then
          Bot.holdWarned = true
          Bot.warn("<orange>Замер: не могу двигаться — повторяю ход без счёта попыток")
        end
      end
      return true
    end
  end
  return false
end

function W.begin()
  Bot.expect = nil
  Bot.awaiting = false
  Bot.deadline = 0
  Bot.walk_repair = nil
  Bot.jump = nil
  Bot.jumpCounts = {}
  Bot.lastRoomVnum = Bot.vnum()
  Bot.recover = { step = 0, count = 0, fails = 0 }
  Bot.doorAttempts = 0
  Bot.act_retry = 0
  Bot.act_wait = nil
  Bot.trigger = nil
  Bot.triggerSeen = {}
  Bot.hold = nil
  Bot.holdWarned = nil
  Bot.cast_reset()
  Bot.actAt = 0
  Bot.actFrom = nil
  Bot.final_i = nil
  W.roomChangedAt = Bot.now()
  W.roomWait = nil
  W.resync()
  Bot.dbg("[walk] старт с шага " .. tostring(Bot.i) .. " из " ..
    tostring(#(Bot.route and Bot.route.steps or {})))
  W.pulse()
end

-- ===================== свежесть блока комнаты =====================
-- После смены VNUM нужен блок именно этой комнаты: иначе можно уйти дальше,
-- не увидев мобов, или ударить по списку/номерам прошлой комнаты.
function W.room_block_ready()
  local wait = W.roomWait
  if not wait then return true end
  local vnum = tostring(Bot.vnum() or "")
  if wait.vnum ~= vnum then return true end
  if tostring(Bot.roomBlockVnum or "") == vnum and
     (Bot.roomBlockAt or 0) >= (wait.notBefore or 0) then
    W.roomWait = nil
    return true
  end
  return false
end

-- ждём блок после хода/действия; через короткую паузу сами просим look,
-- чтобы не ждать вечно и не слать его на каждый тик
function W.wait_room_block()
  local wait = W.roomWait
  if not wait then return end
  if Bot.lookPending and Bot.now() < Bot.lookPending then return end
  local look_wait = tonumber(Bot.config.lookWait) or 2
  if not wait.looked then
    if Bot.now() - (wait.at or 0) < 0.5 then return end
    wait.looked = true
    wait.lookAt = Bot.now()
    Bot.dbg("[room] свежего блока после смены комнаты нет — запрашиваю look краткий")
    Bot.send("look краткий")
    return
  end
  if Bot.now() - (wait.lookAt or 0) >= look_wait then
    -- look не принёс блок: не блокируем маршрут навсегда (как таймаут lookWait),
    -- но и не используем список существ прошлой комнаты
    Bot.dbg("[room] свежий блок комнаты не пришёл даже после look — продолжаю")
    Bot.mobs = {}
    Bot.playerInRoom = false
    W.roomWait = nil
  end
end

-- ===================== основной цикл =====================

-- В бою маршрут стоит (ходы/действия не шлём), но цели комнаты всё равно
-- атакуем: бой мог начаться уже при входе (агрессия/группа), и без этого бот
-- вообще не бьёт. Повторный удар в той же комнате блокирует C.attacked.
function W.battle_pulse()
  if Bot.state ~= "walk" or Bot.paused then return end
  if Bot.coin_waiting and Bot.coin_waiting() then return end
  if Bot.expect or Bot.awaiting or Bot.waiting() then return end
  if Bot.lookPending and Bot.now() < Bot.lookPending then return end
  if not Bot.route or Bot.blind then return end
  if Bot.hp_critical() then
    return Bot.fail("HP " .. tostring(Bot.hp) .. "/" .. tostring(Bot.hpMax) ..
      " ниже порога — останавливаюсь")
  end
  if Bot.walk_repair then return end
  -- после смены комнаты не бьём по списку существ прошлой комнаты
  if not W.room_block_ready() then
    W.wait_room_block()
    return
  end
  if Bot.combat and Bot.combat.should_fight and Bot.combat.should_fight() then
    return Bot.combat.engage()
  end
end

function W.pulse()
  if Bot.state ~= "walk" or Bot.paused then return end
  -- ждём подтверждение подъёма монет: профильный триггер уже отправил
  -- «вз все.монет», а ход/бой/действие с «очистить» отменили бы его
  if Bot.coin_waiting and Bot.coin_waiting() then return end
  -- бой не отменяет атаку по доступным целям комнаты; ходы/действия в бою
  -- по-прежнему не шлются
  if Bot.in_battle() then return W.battle_pulse() end
  if Bot.expect or Bot.awaiting or Bot.waiting() then return end
  -- ждём блок комнаты в ответ на look (после боя / обновления комнаты)
  if Bot.lookPending and Bot.now() < Bot.lookPending then return end
  if not Bot.route then return end

  -- безопасность и выносливость важнее любых шагов и recovery
  if Bot.hp_critical() then
    return Bot.fail("HP " .. tostring(Bot.hp) .. "/" .. tostring(Bot.hpMax) ..
      " ниже порога — останавливаюсь")
  end
  -- ослепли: комнату не видно — ходы не шлём (ждём «Вы прозрели!»)
  if Bot.blind then return end
  -- Замер/каст НЕ тормозит маршрут здесь: ход всё равно отправляется, а
  -- W.move/W.timeout/W.blocked решают, повторять его или ждать (иначе бот
  -- завис бы навсегда: «замер» снимается только сменой комнаты, а её без хода
  -- не будет). Перед ходом во время каста очередь снимается «очистить».
  -- kill отправлен, ждём боевой промпт — шаг не двигаем
  if Bot.combat and Bot.combat.pending and Bot.combat.pending() then return end
  if Bot.rest_tick() then return end
  if Bot.state ~= "walk" then return end   -- отдых по таймауту мог остановить бота
  if Bot.needs_rest() then return Bot.rest_start() end

  if Bot.walk_repair then return W.repair_step() end
  -- после смены комнаты не идём дальше и не бьём, пока не пришёл её блок
  if not W.room_block_ready() then
    W.wait_room_block()
    return
  end

  while true do
    -- финальные действия (после возврата в город) не должны уходить в бой
    if Bot.i > #Bot.route.steps and Bot.route.final_steps and
      #Bot.route.final_steps > 0 then
      -- но и в бою (своём или группы) финальные действия не делаем
      if Bot.room_fight_wait() then return end
      if Bot.groupCare and type(Bot.groupCare.gate) == "function"
         and not Bot.groupCare.gate() then
        return
      end
      return W.final_pulse()
    end
    -- сначала бой: на входе в клетку удар по номеру запускает бой, даже если моб не агро
    if Bot.combat and Bot.combat.should_fight and Bot.combat.should_fight() then
      return Bot.combat.engage()
    end
    -- бой в комнате уже идёт (наш таргет пропал, партнёры добивают) — не уходим
    if Bot.room_fight_wait() then return end
    -- после боёв в клетке проверяем согруппников (если группа >1)
    if Bot.groupCare and type(Bot.groupCare.gate) == "function"
       and not Bot.groupCare.gate() then
      return
    end
    if Bot.i > #Bot.route.steps then
      return Bot.finish_zone("маршрут пройден")
    end

    local step = Bot.route.steps[Bot.i]
    if step.cmd then
      -- (шаг-действие может отложиться, если каст и «очистить» запрещено)
      -- Действие выполняется в step.room. Если мы ещё не там (предыдущий перенос
      -- опоздал или не сработал) — ждём, пока комната не совпадёт: действовать
      -- в чужой комнате нельзя.
      if step.room and Bot.vnum() ~= "" and Bot.vnum() ~= tostring(step.room) then
        Bot.act_retry = (Bot.act_retry or 0) + 1
        local limit = tonumber(Bot.config.actRoomLimit) or 5
        if Bot.act_retry > limit then
          return Bot.fail("действие «" .. step.cmd .. "» не в комнате " ..
            tostring(step.room) .. " (сейчас " .. Bot.vnum() .. ")")
        end
        Bot.act_wait = true
        Bot.dbg("[act] ждём комнату " .. tostring(step.room) .. " (сейчас " ..
          Bot.vnum() .. ", " .. tostring(Bot.act_retry) .. "/" .. tostring(limit) .. ")")
        Bot.wait(Bot.config.waitAfterAct or 1)
        return
      end
      Bot.act_retry = 0
      Bot.act_wait = nil
      Bot.dbg("[act] " .. step.cmd)
      local ok, why = Bot.run_action(step.cmd)
      if not ok then
        if why == "deferred" then
          -- действие не ушло (каст, а «очистить» сейчас запрещено): шаг не
          -- продвигаем, повторим после паузы
          Bot.dbg("[act] действие отложено: " .. tostring(step.cmd))
          Bot.wait(math.max(tonumber(Bot.config.waitAfterAct) or 1, 1))
          return
        end
        -- настоящая ошибка действия: не зацикливаемся на шаге
        if Bot.paused then return end
        return Bot.fail("действие «" .. tostring(step.cmd) .. "» не выполнено")
      end
      Bot.i = Bot.i + 1
      -- действие могло сменить комнату (портал) — сервер выполняет его из
      -- очереди, поэтому следующий ход ждёт «осадку» (см. W.move, cmdRoomWait)
      Bot.actAt = Bot.now()
      Bot.actFrom = Bot.vnum()
      Bot.act_wait = true
      if Bot.config.waitAfterAct > 0 then Bot.wait(Bot.config.waitAfterAct) end
      if Bot.waiting() or Bot.in_battle() or Bot.paused then return end
    elseif step.trigger then
      -- сообщение могло прийти РАНЬШЕ, чем шаг стал активным (пока шёл бой,
      -- W.pulse до шага не доходил). W.prearm_line его запомнил — идём дальше.
      if Bot.triggerSeen and Bot.triggerSeen[Bot.i] then
        Bot.triggerSeen[Bot.i] = nil
        Bot.trigger = nil
        Bot.echo("<green>[ждём] сообщение уже приходило — иду дальше")
        Bot.i = Bot.i + 1
      else
        -- ждём от сервера строку-синхронизацию (например, «мост опустился»)
        if not Bot.trigger or Bot.trigger.step ~= Bot.i then
          local timeout = tonumber(step.timeout) or tonumber(Bot.config.triggerTimeout) or 10
          Bot.trigger = {
            text = Bot.fold(step.trigger),
            step = Bot.i,
            deadline = Bot.now() + timeout,
          }
          Bot.dbg("[trigger] жду сообщение: " .. tostring(step.trigger) ..
            " (шаг " .. tostring(Bot.i) .. ", таймаут " .. tostring(timeout) .. "с)")
        end
        if Bot.now() > (Bot.trigger.deadline or 0) then
          local text = tostring(step.trigger)
          Bot.trigger = nil
          return Bot.fail("не дождался сообщения «" .. text .. "» (шаг " ..
            tostring(Bot.i) .. ")")
        end
        return
      end
    elseif step.wait then
      Bot.i = Bot.i + 1
      local sec = tonumber(step.wait) or 1
      Bot.dbg("[wait] пауза " .. tostring(sec) .. "с (комната " .. tostring(step.room) .. ")")
      Bot.wait(sec)
      return
    elseif step.solo then
      Bot.set_group_solo(step.room)
      Bot.i = Bot.i + 1
    elseif not step.dir then
      Bot.i = Bot.i + 1
    elseif step.room and Bot.vnum() == tostring(step.room) then
      -- уже стоим там, куда ведёт шаг (рестарт/возврат)
      Bot.i = Bot.i + 1
    else
      return W.move(step)
    end
  end
end

-- ближайший впереди шаг-триггер, чья комната — текущая: индекс в route.steps или nil
function W.prearm_target()
  if Bot.state ~= "walk" or not Bot.route then return nil end
  local vnum = Bot.vnum()
  if vnum == "" then return nil end
  local steps = Bot.route.steps
  for j = Bot.i, #steps do
    local st = steps[j]
    if st.trigger then
      if not st.room or tostring(st.room) == vnum then return j end
      return nil
    end
    -- dir/cmd/wait вне текущей комнаты — дальше не смотрим
    if st.room and tostring(st.room) ~= vnum then return nil end
  end
  return nil
end

-- то же для финальных шагов (после маршрута), ключ в triggerSeen — "f:<i>"
function W.final_prearm_target()
  if Bot.state ~= "walk" or not Bot.route then return nil end
  if Bot.i <= #Bot.route.steps then return nil end
  local fs = Bot.route.final_steps
  if not fs or #fs == 0 then return nil end
  local vnum = Bot.vnum()
  if vnum == "" then return nil end
  for j = (Bot.final_i or 1), #fs do
    local st = fs[j]
    if st.trigger then
      if not st.room or tostring(st.room) == vnum then return j end
      return nil
    end
    if st.room and tostring(st.room) ~= vnum then return nil end
  end
  return nil
end

-- пред-взвод: строку видели, пока шаг-триггер ещё не был активен (шёл бой)
function W.prearm_line(line)
  if Bot.state ~= "walk" or not Bot.route then return end
  -- живое ожидание уже взведено (self.step активен) — им занимается W.trigger_line
  if Bot.trigger then return end
  local s = Bot.fold(line or "")
  local j = W.prearm_target()
  if j then
    local st = Bot.route.steps[j]
    if st and st.trigger and s:find(Bot.fold(st.trigger), 1, true) then
      if not Bot.triggerSeen[j] then
        Bot.triggerSeen[j] = true
        Bot.echo("<green>[ждём] сообщение пришло заранее: <reset>" .. tostring(line))
      end
      return
    end
  end
  local fj = W.final_prearm_target()
  if fj then
    local st = Bot.route.final_steps[fj]
    local key = "f:" .. tostring(fj)
    if st and st.trigger and s:find(Bot.fold(st.trigger), 1, true) then
      if not Bot.triggerSeen[key] then
        Bot.triggerSeen[key] = true
        Bot.echo("<green>[ждём] сообщение пришло заранее: <reset>" .. tostring(line))
      end
    end
  end
end

-- проверка входящей строки на ожидаемое сообщение (шаг trigger)
function W.trigger_line(line)
  local wm = Bot.trigger
  if not wm then return false end
  if Bot.fold(line or ""):find(wm.text, 1, true) then
    Bot.trigger = nil
    Bot.echo("<green>[ждём] пришло: <reset>" .. tostring(line))
    if wm.final then
      if Bot.final_i == wm.step then Bot.final_i = Bot.final_i + 1 end
    elseif Bot.i == wm.step then
      Bot.i = Bot.i + 1
    end
    Bot.dbg("[trigger] сообщение пришло, продолжаю с шага " .. tostring(Bot.i))
    Bot.later(0.1, "пульс", W.pulse)
    return true
  end
  return false
end

-- финальные действия после маршрута. После «сл.воз» игрок может оказаться в
-- случайной комнате города, поэтому room/dir здесь не проверяем и не воюем.
-- Поддерживаются cmd / wait / trigger; всё выполняется до finish_zone и круга.
function W.final_pulse()
  if Bot.state ~= "walk" or Bot.paused then return end
  local fs = Bot.route and Bot.route.final_steps
  if not fs or #fs == 0 then
    Bot.final_i = nil
    return Bot.finish_zone("маршрут пройден")
  end
  if Bot.final_i == nil then Bot.final_i = 1 end

  while Bot.final_i <= #fs do
    local step = fs[Bot.final_i]
    if step.cmd then
      Bot.dbg("[final] " .. tostring(step.cmd))
      local ok, why = Bot.run_action(step.cmd)
      if not ok then
        if why == "deferred" then
          Bot.dbg("[final] действие отложено: " .. tostring(step.cmd))
          Bot.wait(math.max(tonumber(Bot.config.waitAfterAct) or 1, 1))
          return
        end
        if Bot.paused then return end
        return Bot.fail("финальное действие «" .. tostring(step.cmd) ..
          "» не выполнено")
      end
      Bot.final_i = Bot.final_i + 1
      Bot.act_wait = true
      if (Bot.config.waitAfterAct or 0) > 0 then Bot.wait(Bot.config.waitAfterAct) end
      if Bot.waiting() or Bot.in_battle() or Bot.paused then return end
    elseif step.trigger then
      local fkey = "f:" .. tostring(Bot.final_i)
      if Bot.triggerSeen and Bot.triggerSeen[fkey] then
        -- сообщение пришло заранее (пока шаг не был активен)
        Bot.triggerSeen[fkey] = nil
        Bot.trigger = nil
        Bot.echo("<green>[ждём] сообщение уже приходило — иду дальше (финал)")
        Bot.final_i = Bot.final_i + 1
      else
        if not Bot.trigger or not Bot.trigger.final or Bot.trigger.step ~= Bot.final_i then
          local timeout = tonumber(step.timeout) or tonumber(Bot.config.triggerTimeout) or 10
          Bot.trigger = {
            text = Bot.fold(step.trigger),
            step = Bot.final_i,
            deadline = Bot.now() + timeout,
            final = true,
          }
          Bot.dbg("[final] жду сообщение: " .. tostring(step.trigger) ..
            " (шаг " .. tostring(Bot.final_i) .. ", таймаут " .. tostring(timeout) .. "с)")
        end
        if Bot.now() > (Bot.trigger.deadline or 0) then
          local text = tostring(step.trigger)
          Bot.trigger = nil
          return Bot.fail("не дождался сообщения «" .. text .. "» (финал, шаг " ..
            tostring(Bot.final_i) .. ")")
        end
        return
      end
    elseif step.wait then
      Bot.final_i = Bot.final_i + 1
      local sec = tonumber(step.wait) or 1
      Bot.dbg("[final] пауза " .. tostring(sec) .. "с")
      Bot.wait(sec)
      return
    elseif step.solo then
      Bot.set_group_solo(step.room)
      Bot.final_i = Bot.final_i + 1
    else
      Bot.warn("<orange>final_steps: шаг " .. tostring(Bot.final_i) ..
        " пропущен (поддерживаются cmd/wait/trigger)")
      Bot.final_i = Bot.final_i + 1
    end
  end

  Bot.final_i = nil
  return Bot.finish_zone("маршрут пройден")
end

-- ближайший шаг, чья комната — vnum: сначала вперёд от текущего, потом назад;
-- приоритет ходам (dir), затем действиям. Нужен, когда выход внезапно ведёт в
-- комнату, которая в маршруте есть, но в другом месте (динамический выход).
function W.find_route_room(vnum)
  vnum = tostring(vnum)
  local steps = Bot.route and Bot.route.steps
  if not steps then return nil end
  local function scan(from, to, step_by, dir_only)
    local j = from
    while (step_by > 0 and j <= to) or (step_by < 0 and j >= to) do
      local st = steps[j]
      if st and st.room and tostring(st.room) == vnum and (not dir_only or st.dir) then
        return j
      end
      j = j + step_by
    end
  end
  return scan(Bot.i, #steps, 1, true)
    or scan(Bot.i - 1, 1, -1, true)
    or scan(Bot.i, #steps, 1, false)
    or scan(Bot.i - 1, 1, -1, false)
end

function W.move(step, retry)
  if not step or not step.dir then return end
  -- ждём подтверждение подъёма монет: ход/«очистить» отменили бы «вз все.монет»
  if Bot.coin_waiting and Bot.coin_waiting() then
    Bot.dbg("[move] ждём подъём монет — ход «" .. tostring(step.dir) .. "» отложен")
    return
  end
  -- ослепли: комнату не видно — ход отложим до «Вы прозрели!»
  if Bot.blind then
    Bot.dbg("[move] ослеп — ход «" .. tostring(step.dir) .. "» отложен")
    Bot.expect, Bot.awaiting = nil, false
    Bot.deadline = 0
    return
  end
  -- в бою и пока ждём боевой промпт после атаки не двигаемся (ход отложим)
  if Bot.in_battle() or (Bot.combat and Bot.combat.pending and Bot.combat.pending()) then
    Bot.dbg("[move] бой/ожидание боя — ход «" .. tostring(step.dir) .. "» отложен")
    -- старый expect/deadline мог остаться от хода, который не отправился из-за
    -- боя. Иначе после боя pulse навсегда упирается в expect и бот стоит.
    Bot.expect = nil
    Bot.awaiting = false
    Bot.deadline = 0
    return
  end
  -- незавершённая сверка относится только к своему шагу
  if Bot.jump and Bot.jump.step ~= Bot.i then Bot.jump = nil end

  -- предпроверка по msdp.ROOM.EXITS: выход есть? ведёт туда, куда ждём?
  local expect_room = step.room and tostring(step.room) or nil
  local short = Bot.dir_short_of(step.dir)

  -- Действие (портал «войти», «отодвинуть гонг») сервер выполняет из очереди:
  -- комната ещё не сменилась, и нужного выхода пока нет. Не шлём заведомо
  -- невалидный ход (он ушёл бы из старой комнаты) — ждём смену комнаты в
  -- пределах cmdRoomWait, потом идём как обычно.
  if short and Bot.actAt > 0 and Bot.actFrom and
    tostring(Bot.vnum()) == tostring(Bot.actFrom) and
    Bot.now() - Bot.actAt < (tonumber(Bot.config.cmdRoomWait) or 2) and
    Bot.exit_table() and not Bot.exit_vnum(short) then
    if not retry then
      Bot.dbg("[act] ждём комнату после действия: выхода «" ..
        tostring(step.dir) .. "» в " .. tostring(Bot.vnum()) .. " пока нет")
    end
    Bot.expect, Bot.awaiting = nil, false
    Bot.deadline = 0
    return Bot.later(0.3, "ждём комнату после действия", W.pulse)
  end

  if short and Bot.exit_table() then
    local target = Bot.exit_vnum(short)
    if not target then
      -- MSDP выход не сообщает (скрытый/невидимый) — не блокируем, но предупреждаем:
      -- окончательное решение остаётся за сервером ("Вы не можете идти…")
      if not retry then
        Bot.warn("<gray>MSDP не показывает выход «" .. step.dir ..
          "» — пробую всё равно")
      end
    elseif step.room and target ~= tostring(step.room) then
      -- выход ведёт в другой VNUM. Если он есть в маршруте — идём туда и
      -- продолжаем с места, где этот VNUM в маршруте; если нет — стоп.
      local idx = W.find_route_room(target)
      if not idx then
        return Bot.fail("маршрут устарел: «" .. step.dir .. "» ведёт в " ..
          target .. ", а в маршруте " .. tostring(step.room) ..
          "; комнаты " .. target .. " в маршруте нет")
      end
      local already = Bot.jump and Bot.jump.step == Bot.i and
        tostring(Bot.jump.expect) == tostring(target)
      if not already then
        local key = tostring(Bot.vnum()) .. "|" .. tostring(step.dir) .. "|" .. tostring(target)
        Bot.jumpCounts = Bot.jumpCounts or {}
        local tries = (Bot.jumpCounts[key] or 0) + 1
        Bot.jumpCounts[key] = tries
        local limit = tonumber(Bot.config.dynamicResyncLimit) or 3
        if tries > limit then
          return Bot.fail("динамический выход «" .. step.dir .. "» в " ..
            tostring(Bot.vnum()) .. " снова ведёт в " .. target ..
            " — сверка по маршруту зациклилась (лимит " .. tostring(limit) .. ")")
        end
        Bot.warn("<orange>Выход «" .. step.dir .. "» ведёт в " .. target ..
          " (ждали " .. tostring(step.room) .. ") — в маршруте это шаг " ..
          tostring(idx) .. ", продолжу с шага " .. tostring(idx + 1) ..
          " (" .. tostring(tries) .. "/" .. tostring(limit) .. ")")
        Bot.jump = { expect = tostring(target), resume = idx + 1, step = Bot.i }
      end
      expect_room = tostring(target)
    else
      Bot.jump = nil
    end
  end

  Bot.recover.step = Bot.i
  Bot.sentDir = step.dir

  -- Каст/кулдаун (2 с): ход, отправленный в это окно, встанет в очередь за
  -- заклинанием — ack опоздает, бот начнёт повторять ход и размножит команды.
  -- Снимаем очередь «очистить» (заодно отменяет ещё не выполненные касты, в т.ч.
  -- автоцепочку профиля) и идём сразу. Очистка недоступна (антибот/dry) —
  -- откладываем ход до конца окна, как в бою.
  if Bot.casting() then
    if not (Bot.config.clearWhenBusy and Bot.clear_queue("перед ходом: " .. tostring(step.dir))) then
      Bot.dbg("[move] каст — ход «" .. tostring(step.dir) .. "» отложен до конца окна")
      Bot.expect, Bot.awaiting = nil, false
      Bot.deadline = 0
      return
    end
    Bot.cast_reset()
  end

  if expect_room then
    Bot.expect = expect_room
    Bot.awaiting = false
  else
    Bot.expect = nil
    Bot.awaiting = true   -- маршрут без VNUM: ждём любую смену комнаты
  end
  Bot.deadline = Bot.now() + Bot.config.waitAfterMove
  if not retry then Bot.doorAttempts = 0 end
  Bot.dbg(fmt("[move] %s -> %s (шаг %d/%d)", step.dir,
    tostring(step.room or "?"), Bot.i, #Bot.route.steps))
  if not Bot.send(step.dir) then
    Bot.expect = nil
    Bot.awaiting = false
    Bot.deadline = 0
  end
end

-- ===================== события комнаты =====================

function W.on_room(vnum)
  if Bot.state == "transit" then
    if Bot.entryTarget and vnum == Bot.entryTarget then
      Bot.echo("<green>На клетке входа")
      Bot.entry_begin()
    end
    return
  end
  if Bot.state ~= "walk" then return end
  if not Bot.route then return end

  -- успешное перемещение (любой путь: ack, ресинк, recovery) сбрасывает
  -- счётчик попыток двери, чтобы следующая дверь начинала с нуля
  local changed = Bot.lastRoomVnum ~= vnum
  if changed then
    local prevChangedAt = W.roomChangedAt or 0
    Bot.lastRoomVnum = vnum
    W.roomChangedAt = Bot.now()
    W.roomWait = {
      vnum = tostring(vnum or ""),
      notBefore = prevChangedAt,
      at = Bot.now(),
      looked = false,
    }
    Bot.doorAttempts = 0
    -- действие (портал/гонг) отработало: ждать «осадку» комнаты больше не нужно
    Bot.actAt = 0
    Bot.actFrom = nil
    -- бой и список существ принадлежали комнате, из которой ушли:
    -- свежий блок новой комнаты выставит их заново
    Bot.set_room_fight(false)
    Bot.mobs = {}
    Bot.playerInRoom = false
    if Bot.hold then
      Bot.hold = nil
      Bot.holdWarned = nil
      Bot.warn("<green>Движение восстановилось")
    end
  end

  -- пока ослепли, комнаты не сверяем: на прозрении сделает W.resync
  if Bot.blind then return end

  -- recovery-путь: VNUM заранее неизвестен, идём по карте
  if Bot.walk_repair then return W.on_room_repair(vnum) end

  -- Действие (cmd) могло перенести в другую комнату (портал/вход). Если комната
  -- сменилась во время паузы после действия (или пока ждали комнату действия) —
  -- продолжаем сразу, не дожидаясь остатка waitAfterAct.
  if changed and Bot.act_wait and Bot.waiting() and
    not Bot.expect and not Bot.awaiting then
    Bot.act_wait = nil
    Bot.waitUntil = 0
    Bot.deadline = 0
    return Bot.later(0.1, "пульс", W.pulse)
  end

  if Bot.expect then
    if vnum == Bot.expect then
      Bot.expect = nil
      Bot.deadline = 0
      local jump = Bot.jump
      if jump and jump.step == Bot.i and tostring(jump.expect) == tostring(vnum) then
        Bot.i = jump.resume
        Bot.warn("<orange>Сверка по маршруту: " .. tostring(vnum) ..
          ", продолжаю с шага " .. tostring(Bot.i))
      else
        Bot.i = Bot.i + 1
      end
      Bot.jump = nil
      Bot.recover.count = 0
      Bot.recover.fails = 0
      Bot.doorAttempts = 0
      if Bot.config.lookEveryCell then Bot.send("look краткий") end
      return Bot.later(0.1, "пульс", W.pulse)
    end
    return W.desync(vnum)
  end

  if Bot.awaiting then
    Bot.awaiting = false
    Bot.deadline = 0
    Bot.jump = nil
    Bot.i = Bot.i + 1
    Bot.recover.fails = 0
    if Bot.config.lookEveryCell then Bot.send("look краткий") end
    return Bot.later(0.1, "пульс", W.pulse)
  end

  -- без ожидания: бот не двигался, но комнату сменили извне. Пропускаем только
  -- ходы (dir), у которых room — целевая комната; у действий (cmd) и пауз (wait)
  -- room — комната, где действие выполняется, поэтому их не перескакиваем (иначе
  -- два «войти» подряд: после первого портал меняет комнату, и бот пропускал
  -- второй «войти», переходя сразу к следующему действию).
  if Bot.i <= #Bot.route.steps then
    local step = Bot.route.steps[Bot.i]
    if step.dir and step.room and tostring(step.room) == Bot.vnum() then
      Bot.i = Bot.i + 1
      return Bot.later(0.1, "пульс", W.pulse)
    end
  end
end

-- ===================== десинк и recovery =====================

-- ближайший шаг впереди, ведущий в комнату vnum
function W.find_forward(vnum, from)
  if not Bot.route then return nil end
  for i = from, #Bot.route.steps do
    local step = Bot.route.steps[i]
    if step.dir and step.room and tostring(step.room) == tostring(vnum) then
      return i
    end
  end
  return nil
end

-- можно ли перепрыгнуть шаги from..to-1 (там только ходы, без действий)
function W.safe_skip(from, to)
  if to < from or to - from > 200 then return false end
  for i = from, to - 1 do
    local step = Bot.route.steps[i]
    if not step.dir then return false end
  end
  return true
end

function W.desync(vnum)
  local expect = Bot.expect
  Bot.jump = nil
  Bot.dbg(fmt("[desync] ждал %s, пришёл %s (шаг %d)", tostring(expect),
    tostring(vnum), Bot.i))

  local idx = W.find_forward(vnum, Bot.i)
  if idx and W.safe_skip(Bot.i, idx) then
    Bot.expect = nil
    Bot.deadline = 0
    Bot.i = idx + 1
    Bot.recover.count = 0
    Bot.warn("<orange>Ресинк по VNUM " .. tostring(vnum) ..
      ", пропущено шагов: " .. tostring(idx - Bot.recover.step))
    return Bot.later(0.1, "пульс", W.pulse)
  end

  return W.recover(expect)
end

-- позиция карты совпадает с живым VNUM (иначе getPath построит путь из чужой комнаты)
function W.map_sync()
  if not (map and map.currentRoom and map.currentRoom > 0) then return false end
  if not getRoomHashByID then return false end
  return tostring(getRoomHashByID(map.currentRoom)) == tostring(Bot.vnum())
end

-- карта отстала от msdp.ROOM.VNUM (портал, телепорт, чужой спидвок): если
-- комната с нашим VNUM на карте есть — ставим маркер на неё и центрируем,
-- как это делает MudMapper.sync_position. Тогда recovery снова построит путь.
-- Комнаты нет на карте (транзитная клетка портала, маппинг выключен) — false:
-- звать маппер бессмысленно, решение принимает W.recover.
function W.map_realign()
  local vnum = Bot.vnum()
  if vnum == "" or type(getRoomIDbyHash) ~= "function" then return false end
  local id = getRoomIDbyHash(tostring(vnum))
  if not (id and id > 0) then return false end
  if type(raiseEvent) ~= "function" then return false end
  if not pcall(raiseEvent, "sysManualLocationSetEvent", id) then return false end
  if type(centerview) == "function" then pcall(centerview, id) end
  if W.map_sync() then
    Bot.warn("<orange>Карта отстала от комнаты " .. tostring(vnum) ..
      " — поставил маркер на неё")
    return true
  end
  return false
end

-- путь по карте к комнате vnum (generic_mapper)
function W.path_to(vnum)
  if not (map and getPath and getRoomIDbyHash and map.currentRoom) then return nil end
  if not vnum or tostring(vnum) == "" then return nil end
  local id = getRoomIDbyHash(tostring(vnum))
  if not (id and id > 0) then return nil end
  if not map.currentRoom or map.currentRoom <= 0 then return nil end
  if not W.map_sync() then
    Bot.dbg("[recover] карта не синхронна: currentRoom=" .. tostring(map.currentRoom) ..
      " hash=" .. tostring(getRoomHashByID(map.currentRoom)) ..
      " vnum=" .. tostring(Bot.vnum()))
    if not W.map_realign() then return nil, "desync" end
  end
  getPath(map.currentRoom, id)
  if not speedWalkDir or #speedWalkDir == 0 then return nil end
  local dirs = {}
  for i = 1, #speedWalkDir do dirs[i] = speedWalkDir[i] end
  return dirs
end

function W.recover(target)
  Bot.expect = nil
  Bot.awaiting = false
  Bot.deadline = 0
  Bot.jump = nil
  Bot.recover.count = Bot.recover.count + 1

  if not target or tostring(target) == "" then
    Bot.recover.fails = Bot.recover.fails + 1
    if Bot.recover.fails > Bot.config.moveFailLimit then
      return Bot.fail("не знаю, куда идти (нет VNUM маршрута)")
    end
    return Bot.later(0.5, "пульс", W.pulse)
  end

  if Bot.recover.count > Bot.config.recoverLimit then
    return Bot.fail("recovery исчерпан для комнаты " .. tostring(target))
  end

  local dirs, reason = W.path_to(target)
  if not dirs then
    -- Карта не знает нашу комнату (транзитная клетка портала, маппинг выключен),
    -- но маршрут всё равно объясняет выход: если msdp подтверждает, что ход
    -- текущего шага ведёт в его комнату — идём дальше без recovery. Иначе бот
    -- вставал на ровном месте: «карта стоит на 166055, а вы в 166080».
    local step = Bot.route and Bot.route.steps[Bot.i]
    local short = step and step.dir and Bot.dir_short_of(step.dir)
    if short and step.room and Bot.exit_table() and
      tostring(Bot.exit_vnum(short) or "") == tostring(step.room) then
      Bot.warn("<orange>Карта не знает комнату " .. tostring(Bot.vnum()) ..
        " — иду по маршруту без recovery (шаг " .. tostring(Bot.i) .. ")")
      Bot.expect, Bot.awaiting = nil, false
      Bot.deadline = 0
      Bot.walk_repair = nil
      return Bot.later(0.2, "пульс", W.pulse)
    end
    if reason == "desync" then
      return Bot.fail("карта стоит на " .. tostring(getRoomHashByID(map.currentRoom)) ..
        ", а вы в " .. tostring(Bot.vnum()) ..
        " — включи mapping (или промепь комнату), иначе recovery невозможен")
    end
    return Bot.fail("нет пути к комнате " .. tostring(target) ..
      " (карта не промеплена?)")
  end
  Bot.walk_repair = { dirs = dirs, target = tostring(target), last = nil }
  Bot.warn("<orange>Recovery: иду по карте к " .. tostring(target) ..
    " (" .. tostring(#dirs) .. " шагов)")
  return W.repair_step()
end

function W.repair_step()
  local rep = Bot.walk_repair
  if not rep then return W.pulse() end
  if Bot.in_battle() then return end   -- в бою не двигаемся (recovery отложим)
  if Bot.blind then return end         -- ослепли: recovery отложим
  if Bot.coin_waiting and Bot.coin_waiting() then return end -- ждём монеты

  if #rep.dirs == 0 then
    Bot.walk_repair = nil
    Bot.deadline = 0
    local vnum = Bot.vnum()
    if vnum == rep.target then
      Bot.warn("<green>Recovery: на месте (" .. tostring(vnum) .. ")")
      W.resync()
      return Bot.later(0.1, "пульс", W.pulse)
    end
    Bot.recover.count = Bot.recover.count + 1
    if Bot.recover.count > Bot.config.recoverLimit then
      return Bot.fail("recovery не довёл до " .. rep.target ..
        " (стою в " .. tostring(vnum) .. ")")
    end
    local more, reason = W.path_to(rep.target)
    if not more then
      if reason == "desync" then
        return Bot.fail("recovery прерван: карта рассинхронизирована с msdp.ROOM.VNUM")
      end
      return Bot.fail("recovery: пути к " .. rep.target .. " больше нет")
    end
    Bot.walk_repair = { dirs = more, target = rep.target }
    return W.repair_step()
  end

  local dir = table.remove(rep.dirs, 1)
  rep.last = dir
  Bot.deadline = Bot.now() + Bot.config.waitAfterMove
  Bot.dbg("[repair] " .. tostring(dir) .. " (осталось " .. tostring(#rep.dirs) .. ")")
  if not Bot.send(dir) then Bot.deadline = 0 end
end

function W.on_room_repair(vnum)
  local rep = Bot.walk_repair
  if not rep then return end
  Bot.deadline = 0
  Bot.doorAttempts = 0
  if #rep.dirs == 0 then
    Bot.walk_repair = nil
    if vnum == rep.target then
      Bot.warn("<green>Recovery: на месте (" .. tostring(vnum) .. ")")
      W.resync()
      return Bot.later(0.1, "пульс", W.pulse)
    end
    return W.recover(rep.target)
  end
  return Bot.later(0.1, "повтор шага", W.repair_step)
end

-- ===================== запрет хода и таймауты =====================

-- сервер: "Вы не можете идти...", "Попробуйте сначала открыть ...", "… заперт."
-- Двери открывает профильный триггер (он смотрит на глобальную переменную dir,
-- которую выставляет Bot.send), бот только повторяет шаг. Команд открытия не
-- шлём и в recovery из-за двери не уходим: getPath упирается в закрытую дверь,
-- и бот вставал с «нет пути» вместо того, чтобы пройти дальше.
function W.blocked(kind, door)
  if Bot.state ~= "walk" then return end

  kind = kind or "направление"
  local step = Bot.route and Bot.route.steps[Bot.i]
  local is_door = (kind == "дверь" or kind == "заперто")

  -- «… заперт.» бывает и про контейнер (ответ на «оов сун»), а не про выход.
  -- Такое сообщение не должно ни ретраить ход, ни останавливать бота.
  if is_door then
    if not step or not step.dir then
      Bot.dbg("[door] «" .. tostring(door or "?") .. "» при шаге без хода (" ..
        tostring(step and step.cmd or "?") .. ") — не дверь, пропускаю")
      return
    end
    if not (Bot.expect or Bot.awaiting) then
      Bot.dbg("[door] «" .. tostring(door or "?") ..
        "» без ожидания хода — не дверь, пропускаю")
      return
    end
    if Bot.is_container_name and Bot.is_container_name(door) then
      Bot.dbg("[door] «" .. tostring(door or "?") ..
        "» — контейнер, не дверь, пропускаю")
      return
    end
  end

  -- замер/каст: сервер может ответить и обычным отказом хода; это не повод
  -- расходовать лимит — повторяем, пока персонаж не освободится
  if Bot.busy() and step and step.dir then
    Bot.deadline = 0
    return Bot.later(Bot.config.holdRetryDelay or 1.0, "замер", function()
      if Bot.state == "walk" and Bot.busy() and Bot.route and
        Bot.route.steps[Bot.i] == step then
        W.move(step, true)
      end
    end)
  end

  local limit = is_door and (Bot.config.doorRetryLimit or 5) or 1

  if step and step.dir and Bot.doorAttempts < limit then
    Bot.doorAttempts = Bot.doorAttempts + 1
    -- ожидание шага оставляем: иначе tick вызовет pulse и отправит ход второй раз
    Bot.deadline = 0
    Bot.warn("<orange>" ..
      (is_door and ("Дверь «" .. tostring(door or "?") .. "» закрыта")
        or ("Ход «" .. step.dir .. "» отклонён")) ..
      " — повторяю «" .. step.dir .. "» (" .. tostring(Bot.doorAttempts) ..
      "/" .. tostring(limit) .. ")")
    return Bot.later(Bot.config.doorRetryDelay or 0.4, "повтор хода", function()
      if Bot.state == "walk" then W.move(step, true) end
    end)
  end

  Bot.expect = nil
  Bot.awaiting = false
  Bot.deadline = 0

  if is_door then
    return Bot.fail("дверь «" .. tostring(door or "?") .. "» не открылась (шаг " ..
      tostring(Bot.i) .. "/" ..
      tostring(#(Bot.route and Bot.route.steps or {})) .. ", " ..
      tostring(step and (step.dir or step.cmd) or "?") .. ")")
  end
  return Bot.fail("не прохожу «" .. tostring(step and step.dir) .. "» (" .. kind .. ")")
end

-- Снять очередь перед повтором движения по таймауту. Если очистка отключена
-- настройкой или сейчас недоступна (антибот/пауза/disableClear/dry), повтор не
-- шлём вслепую: первая команда может ещё ждать в очереди сервера.
local function retry_clear(dir)
  if not Bot.config.clearOnMoveRetry then return true end
  if Bot.config.dry then return true end
  return Bot.clear_queue("повтор хода: " .. tostring(dir or "?"))
end

local function timeout_retry_later(delay, still_valid)
  local function arm()
    return Bot.later(delay, "повтор хода", function()
      if Bot.state ~= "walk" or not still_valid() then return end
      if Bot.paused then return arm() end
      W.timeout()
    end)
  end
  return arm()
end

-- молчание сервера после хода
function W.timeout()
  if Bot.state ~= "walk" then return end
  -- пока ждём подъём монет, не повторяем ход и не шлём «очистить»;
  -- после подтверждения/таймаута тик сам вызовет W.pulse/W.timeout
  if Bot.coin_waiting and Bot.coin_waiting() then return end

  -- пока персонаж замер, сервер не присылает новую комнату: повторяем ход
  -- без увеличения doorAttempts/recover и без recovery
  if Bot.hold then
    local rep = Bot.walk_repair
    local step = Bot.route and Bot.route.steps[Bot.i]
    local delay = Bot.config.holdRetryDelay or 1.0
    if rep then
      local dir = rep.last or (rep.dirs and rep.dirs[1]) or "recovery"
      local function still_valid()
        return Bot.hold and Bot.walk_repair == rep
      end
      if not retry_clear(dir) then
        Bot.deadline = 0
        return timeout_retry_later(delay, still_valid)
      end
      Bot.deadline = 0
      return Bot.later(delay, "замер", function()
        if Bot.state ~= "walk" or not Bot.hold then return end
        if Bot.walk_repair ~= rep then return end
        if rep.last then
          Bot.deadline = Bot.now() + (Bot.config.waitAfterMove or 3)
          Bot.send(rep.last)
        else
          W.repair_step()
        end
      end)
    elseif step and step.dir then
      local function still_valid()
        return Bot.hold and Bot.route and Bot.route.steps[Bot.i] == step
      end
      if not retry_clear(step.dir) then
        Bot.deadline = 0
        return timeout_retry_later(delay, still_valid)
      end
      Bot.deadline = 0
      return Bot.later(delay, "замер", function()
        if Bot.state ~= "walk" or not Bot.hold then return end
        if Bot.route and Bot.route.steps[Bot.i] == step then
          W.move(step, true)
        end
      end)
    end
  end

  -- Каст/кулдаун: ход стоял в очереди за заклинанием, поэтому ack опоздал.
  -- Не повторяем ход вслепую (в очереди появилась бы ещё одна команда) и не
  -- тратим попытку: снимаем очередь «очистить» и повторяем ход один раз.
  -- Если очистка недоступна (антибот/dry) — просто продлеваем окно ожидания:
  -- ход уже в очереди, сервер выполнит его, когда каст закончится.
  if Bot.casting() then
    local rep = Bot.walk_repair
    local step = Bot.route and Bot.route.steps[Bot.i]
    local dir = rep and rep.last or (step and step.dir)
    Bot.deadline = 0
    if Bot.config.clearOnMoveRetry and dir and
      Bot.clear_queue("повтор хода: " .. tostring(dir)) then
      Bot.cast_reset()
      Bot.expect, Bot.awaiting = nil, false
      return Bot.later(Bot.config.doorRetryDelay or 0.4, "повтор хода", W.pulse)
    end
    Bot.deadline = Bot.now() + (tonumber(Bot.config.castBusy) or 2)
    return
  end

  local rep = Bot.walk_repair
  if rep then
    local dir = rep.last or (rep.dirs and rep.dirs[1]) or "recovery"
    if not retry_clear(dir) then
      Bot.deadline = 0
      return timeout_retry_later(Bot.config.doorRetryDelay or 0.4, function()
        return Bot.walk_repair == rep
      end)
    end
    Bot.doorAttempts = Bot.doorAttempts + 1
    if Bot.doorAttempts > 2 then
      Bot.walk_repair = nil
      Bot.recover.fails = Bot.recover.fails + 1
      if Bot.recover.fails > Bot.config.moveFailLimit then
        return Bot.fail("recovery: ходы не проходят")
      end
      return W.recover(rep.target)
    end
    if rep.last then
      -- дверь открывает профильный триггер по переменной dir, мы только повторяем
      Bot.deadline = Bot.now() + Bot.config.waitAfterMove
      return Bot.later(Bot.config.doorRetryDelay or 0.4, "повтор хода", function()
        if Bot.state == "walk" and Bot.walk_repair == rep then Bot.send(rep.last) end
      end)
    end
    Bot.deadline = 0
    return W.repair_step()
  end

  local step = Bot.route and Bot.route.steps[Bot.i]
  if step and step.dir and Bot.doorAttempts < (Bot.config.doorRetryLimit or 3) then
    local delay = Bot.config.doorRetryDelay or 0.4
    local function still_valid()
      return Bot.route and Bot.route.steps[Bot.i] == step and
        (Bot.expect or Bot.awaiting)
    end
    if not retry_clear(step.dir) then
      Bot.deadline = 0
      return timeout_retry_later(delay, still_valid)
    end
    Bot.doorAttempts = Bot.doorAttempts + 1
    Bot.warn("<orange>Нет ответа на «" .. step.dir .. "» — повтор (" ..
      tostring(Bot.doorAttempts) .. "/" ..
      tostring(Bot.config.doorRetryLimit or 3) .. ")")
    -- ожидание шага оставляем, deadline = 0: tick не должен звать pulse
    Bot.deadline = 0
    return Bot.later(delay, "повтор хода", function()
      if Bot.state ~= "walk" or not still_valid() then return end
      W.move(step, true)
    end)
  end

  if step and step.dir and not retry_clear(step.dir) then
    Bot.deadline = 0
    return timeout_retry_later(Bot.config.doorRetryDelay or 0.4, function()
      return Bot.route and Bot.route.steps[Bot.i] == step
    end)
  end
  Bot.recover.fails = Bot.recover.fails + 1
  if Bot.recover.fails > Bot.config.moveFailLimit then
    return Bot.fail("ход «" .. tostring(step and step.dir) .. "» не проходит")
  end
  W.recover(step and step.room or nil)
end

-- после боя: продолжаем с того же шага (см. Bot.resume_continue)
