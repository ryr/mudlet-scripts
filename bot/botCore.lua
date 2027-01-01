-- name: botCore
-- group: (root)
-- order: 1
-- active: yes
-- =====================================================================
-- BotCore — автопрохождение зон «Сферы Миров» на MudMapper + generic_mapper
-- =====================================================================
-- Логика бота:
--   1) бег к клетке входа через MudMapper.goto_vnum (то же, что «гмуть», но по VNUM),
--      затем «гг !обл созда <направление> <сложность>» и проход;
--   2) пошаговый проход по записанным клеткам зоны: одна команда — один ack
--      по msdp.ROOM.VNUM, на каждой клетке бьём мобов по номеру (команду даёт профиль);
--   3) действия в комнатах, записанные командой ".триг <команда>".
--
-- Установка:
--   * скрипты Mudlet (в таком порядке в дереве профиля):
--       BotCore (этот файл) → BotWalk → BotCombat; панель BotPanel — в sowui/botPanel.lua
--   * алиасы: aliases/bot.lua (".бот ..."), aliases/botTrig.lua (".триг ..."),
--     aliases/botWait.lua (".пауза ..."). Удар по номеру цели — режим бота, не алиас.
--   * требуется скрипт scripts/mudMapper/core.lua (MudMapper + generic_mapper)
--     и анти-бот triggers/antiBot/core.lua (модуль antibot в профиле)
--   * требуется триггер статусной строки prompt (triggers/misc/prompt.lua):
--     он по промпту выставляет in_fight (идёт ли бой) и target (имя цели,
--     пробелы заменены точками). Свой разбор боя из промпта бот не делает,
--     поэтому без этого триггера бой он не увидит (предупреждение при старте).
--
-- Файлы данных (создаются/читаются автоматически):
--   <профиль>/bot/zones/<зона>.lua  — записанный маршрут + правила зоны
--       mode = "all" | "list", kill/aggro (имена),
--       noattack = { [имя] = true, [vnume] = { имя } } (везде по зоне / только комната)
--   <профиль>/bot/stats.csv         — статистика прогонов
--
-- Модель маршрута:
--   Bot.zones[зона] = {
--     entry = { vnum = "100051", dir = "юг", maxdiff = 2,        -- вход в зону
--               num = 472, title = "Королевский фрегат" },
--     -- или entry = { vnum = "113150", via = "портал", ... }
--     requires = { "кладба" },       -- зоны, нужные, чтобы дойти до entry.vnum
--     steps = {
--       { dir = "юг", room = 506022 },     -- ход; room = ожидаемый VNUM после хода
--       { cmd = "вл $tempMoney;снять 500000", room = 506023 }, -- действие в комнате
--     },
--     -- триггеры зоны (реакции на строки) живут в companion-файле
--     -- <зона>.trigger.lua: генератор маршрута его не трогает
--   }
-- =====================================================================

Bot = Bot or {}

-- ===================== настройки =====================

-- Значения по умолчанию. В живом профиле Bot.config уже существует (скрипт
-- перезапускается без очистки Lua), поэтому недостающие ключи доливаем: иначе
-- новые настройки (zoneProbe, entryWait, …) остались бы nil.
local config_defaults = {
  waitAfterMove   = 3.0,    -- сек: сколько ждём смену VNUM после хода
  waitAfterAct    = 1.0,    -- сек: пауза после действия из ".триг"
  waitAfterTrigger = 1.0,   -- сек: пауза после команды триггера зоны: даём серверу
                            -- выполнить её из очереди до «очистить» бота
  actRoomLimit    = 5,      -- попыток дождаться комнаты действия (cmd) до остановки
  triggerTimeout  = 10,     -- сек: сколько ждём строку-синхронизацию (шаг trigger)
  recoverLimit    = 3,      -- recovery (pathfinding/двери) на один шаг
  dynamicResyncLimit = 3,   -- сверок «выход ведёт в другой VNUM из маршрута» до стопа
  moveFailLimit   = 5,      -- неудачных ходов подряд до остановки бота
  combatTimeout   = 180,    -- сек: бой дольше — предупреждение
  combatGrace     = 2,      -- сек: ждём боевой промпт после команды атаки
  lookAfterBattle = true,   -- "look краткий" после окончания боя
  lookWait        = 2,      -- сек: ждём блок комнаты в ответ на look, потом идём без него
  lookEveryCell   = false,  -- принудительный look на каждой клетке
  -- Бой в комнате идёт не только у нас: в группе партнёры добивают мобов, а наш
  -- таргет уже пропал. Пока в комнате кто-то сражается — из комнаты не уходим.
  groupFightWait    = true, -- ждать, пока в комнате идёт бой
  groupFightAny     = true, -- true: любой бой в комнате; false: только assist_who
  groupFightRequireGroup = true, -- ждать только если в группе/в комнате свой игрок
  groupFightProbe   = 10,   -- сек: перепроверка комнаты look'ом, пока ждём
  groupFightIdle    = 5,    -- сек: тишина в боевых строках перед перепроверкой
  groupFightTimeout = 300,  -- сек: максимум ожидания боя (0 = без ограничения)
  -- Проверка согруппников после боя в клетке перед переходом дальше (группа >1):
  -- состояние берётся из sowui.group.rows, команды — см. botGroup.lua
  groupCare         = true, -- включить проверку
  groupCareTimeout  = 30,   -- сек: не исправилось — поставить бота на паузу
  groupCareRepeat   = 3,    -- сек: пауза перед повтором команд
  groupCareRefreshDelay = 1.5, -- сек: пауза после команд перед запросом группы
  groupCareRefreshEvery = 2,   -- сек: повтор запроса группы, если ответа нет
  -- Слепота: сервер показывает «Здесь темно…», а look обрабатывается вне очереди
  -- и приходит раньше заклинания снятия — бот «видит» пустую комнату. Пока не
  -- прозрели, маршрут стоит; через blindWait пробуем снять слепоту сами.
  blindWait      = 5,        -- сек: ждём «Вы прозрели!» перед попыткой снять
  blindCure      = "к слово.св", -- команда снятия слепоты ("" = не пробовать)
  blindCureEvery = 5,        -- сек: повтор попытки снятия
  blindTimeout   = 60,       -- сек: слепота не снимается — стоп (0 = ждать всегда)
  -- В группе выключать не нужно: удар по номеру считает номера от group_count,
  -- поэтому согрупники под удар не попадают. Включайте, если драться
  -- в комнате с игроками вообще не хотите.
  skipFightWithPlayer = false, -- не драться, если в комнате игрок
  mobSource       = "color", -- "color" (по умолчанию) | "text" (отладка/сервер без цветов)
  -- Действия из маршрута (".триг …") выполняем как ввод из командной строки,
  -- чтобы работали алиасы профиля ("оов шкаф"): send() их не раскрывает.
  expandActions   = true,
  -- Двери открывает профильный триггер (он смотрит на глобальную переменную dir),
  -- бот только повторяет шаг. Лимит повторов одного хода и пауза перед повтором.
  doorRetryLimit  = 5,      -- повторов хода в закрытую дверь до остановки
  doorRetryDelay  = 0.4,    -- сек: даём триггеру отправить «отпер»/«откры» до повтора
  holdRetryDelay = 1.0,   -- сек: повтор хода, пока персонаж замер (без счёта попыток)
  -- Каст заклинаний: сервер ставит команды в очередь, а персонаж занят кулдауном
  -- (2 с у произнесения). Ход, отправленный в это окно, выполняется позже, ack не
  -- приходит — и бот повторял ход, копя команды в очереди (desync/recovery).
  -- Поэтому: пока идёт каст, ходы не шлём, а очередь чистим «очистить».
  castBusy        = 2.0,    -- сек: кулдаун каста — персонаж занят после строки каста
  castSafety      = 0.2,    -- сек: запас на лаг/тик поверх кулдауна
  clearBeforeAction = true, -- «очистить» перед действием маршрута (cmd-шаг)
  clearWhenBusy   = true,   -- «очистить» перед ходом, если идёт каст
  clearOnMoveRetry = true,  -- «очистить» + ход, когда сервер молчит на ход
  coinPickupWait  = 2.6,    -- сек: ждём «Вы взяли кучку монет…» после «Кучка монет лежит здесь.»
                            -- (0 = не ждать; иначе «очистить» отменяет подъём монет)
  cmdRoomWait     = 2.0,    -- сек: после действия ждём смену комнаты, прежде чем идти
  zoneProbe       = "обл и",  -- запрос при записи: узнать смежные зоны ("" = не спрашивать)
  entryWait       = 5,      -- сек: ждём «Создан экземпляр зоны» после «гг !обл созда»
  entryDeleteDelay = 3,     -- сек: пауза перед «гг !обл удалить» (успеть отменить,
                            -- если экземпляр создал согрупник)
  entryDeleteWait = 2,      -- сек: пауза между «гг !обл удалить» и повторным «созда»
  entryMinDiff    = 0,      -- минимальная сложность при отказе сервера (0 = обычная, без +N)
  transitRerunCooldown = 2, -- сек: пауза между повторными перебегами к клетке входа
  transitRetryLimit    = 30, -- повторов перебега к входу, прежде чем сдаться
  transitFightLimit    = 6,  -- попыток убить моба, который не пускает пройти
  instanceWait    = 5,      -- сек: ждём ответ на «обл» (список экземпляров зон)
  repopUseInstances = true, -- круг: проверять «обл» (false = идти по списку без проверки)
  repopTick       = 60,     -- сек: как часто круг перепроверяет «обл»
  circleDeleteWait = 2,     -- сек: пауза перед повторным «обл» после «обл удалить»
  circleDeleteCooldown = 600, -- сек: не трогать «удалите вручную», если зона не освободилась
  restBelow       = 0,      -- MOVEMENT ниже — отдыхаем (0 = не отдыхать)
  restAbove       = 0.85,   -- доля от MOVEMENT_MAX, до которой отдыхаем
  restTimeout     = 300,    -- сек: максимум отдыха
  standAfterRest  = "встать", -- что шлём после отдыха ("" = ничего)
  lowHpPercent    = 0,      -- HP ниже доли от максимума — стоп (0 = выкл)
  debug           = false,  -- подробный вывод
  dry             = false,  -- не отправлять команды, только печатать
}

Bot.config = Bot.config or {}
for key, value in pairs(config_defaults) do
  if Bot.config[key] == nil then Bot.config[key] = value end
end

-- ===================== состояние =====================

-- "idle" | "record" | "transit" | "entry" | "walk" | "wait" | "done"
Bot.state = Bot.state or "idle"
Bot.zone = Bot.zone or nil            -- имя текущей зоны
Bot.route = Bot.route or nil          -- { entry = {...}, steps = {...} }
Bot.i = Bot.i or 0                    -- индекс текущего шага (1-based, шаг ещё не выполнен)
Bot.expect = Bot.expect or nil        -- ожидаемый VNUM после отправленного хода
Bot.deadline = Bot.deadline or 0      -- getEpoch()-дедлайн ожидания ack
Bot.waitUntil = Bot.waitUntil or 0    -- getEpoch()-дедлайн паузы Bot.wait()
Bot.paused = Bot.paused or false
-- getEpoch()-дедлайн: ждём блок комнаты в ответ на look (см. Bot.send)
Bot.lookPending = Bot.lookPending or nil
-- в комнате идёт бой (наш или группы): маршрут стоит, см. Bot.room_fight_wait
Bot.roomFight = Bot.roomFight or nil
Bot.roomFightUntil = Bot.roomFightUntil or nil
Bot.roomFightAt = Bot.roomFightAt or 0
Bot.roomFightProbeAt = Bot.roomFightProbeAt or 0
Bot.roomFightWarned = Bot.roomFightWarned or nil
Bot.fightNoiseAt = Bot.fightNoiseAt or 0
-- в текущей клетке был бой (наш или группы) — после него проверяем группу
Bot.cellFought = Bot.cellFought or false
-- комната-якорь шага .соло: пока группа намеренно оставлена здесь (игрок ушёл
-- в другую клетку), автоматический призыв «сумм» не вызывается; сбрасывается
-- при возврате в эту комнату, старте/стопе прохода
Bot.groupSoloRoom = Bot.groupSoloRoom or nil
-- каст заклинаний: getEpoch()-время, до которого персонаж занят кулдауном.
-- См. Bot.cast_line/casting/busy и Bot.clear_queue.
Bot.castUntil = Bot.castUntil or 0
Bot.castAt = Bot.castAt or 0
-- действие маршрута только что отправлено: ждём, пока комната «осела» (портал,
-- «отодвинуть гонг» и т.п. сервер выполняет из очереди), см. W.move
Bot.actAt = Bot.actAt or 0
Bot.actFrom = Bot.actFrom or nil
-- слепота: «Вы ослепли!» → ждём «Вы прозрели!» (см. Bot.blind_tick)
Bot.blind = Bot.blind or false
Bot.blindAt = Bot.blindAt or 0
Bot.blindCureAt = Bot.blindCureAt or 0
Bot.blindWarned = Bot.blindWarned or nil

Bot.hp = Bot.hp or 0
Bot.hpMax = Bot.hpMax or 0
Bot.mp = Bot.mp or 0
Bot.mpMax = Bot.mpMax or 0
Bot.mv = Bot.mv or 0
Bot.mvMax = Bot.mvMax or 0
Bot.exp = Bot.exp or 0
Bot.money = Bot.money or 0
Bot.exits = Bot.exits or ""
Bot.battle = Bot.battle or false
Bot.target = Bot.target or ""

Bot.room = Bot.room or { vnum = "", name = "", area = "", exits = {} }
-- переменные MSDP, которые ведёт бот: подписка (Bot.on_protocol), чтение текущих
-- значений при загрузке (Bot.init) и обработка событий (Bot.arm_events)
Bot.msdp_vars = Bot.msdp_vars or { "HEALTH", "HEALTH_MAX", "MANA", "MANA_MAX",
  "MOVEMENT", "MOVEMENT_MAX", "EXPERIENCE", "MONEY" }
-- блок комнаты: заголовок -> [ Exits: ... ] -> содержимое -> промпт
Bot.block = Bot.block or { open = false, title = "", lines = {}, color_lines = {},
  item_lines = {}, items = 0, has_color = false, last_line = nil }
Bot.segment = Bot.segment or { lines = {} }  -- строки между промптами (вне блока)
Bot.mobs = Bot.mobs or {}                    -- мобы последнего разобранного блока
Bot.mobSourceUsed = Bot.mobSourceUsed or nil -- "color" | "text": чем реально собрано
-- счётчики разбора комнаты (диагностика .бот цель): считаются заново при загрузке
Bot.colorHits = { mob = 0, item = 0 }
-- в комнате стоит свой игрок (sowvar.assist_who); ставится в commit_packet
Bot.playerInRoom = Bot.playerInRoom or false

Bot.rest = Bot.rest or { active = false, started = 0 }
Bot.recover = Bot.recover or { step = 0, count = 0, fails = 0 }

Bot.timers = Bot.timers or {}
Bot.triggers = Bot.triggers or {}
Bot.handlers = Bot.handlers or {}
-- временные триггеры зоны (<зона>.trigger.lua): снимаются на стоп/конце зоны
Bot.zoneTriggers = Bot.zoneTriggers or {}
-- кеш загруженных модулей триггеров: [зона] = { src = "...", rules = {...} }.
-- Пока текст файла не изменился, повторная загрузка возвращает ТОТ ЖЕ список
-- правил — поэтому local-переменные файла (замыкания body) переживают
-- .бот старт / .бот продолжить.
Bot.triggerModules = Bot.triggerModules or {}

Bot.doorAttempts = Bot.doorAttempts or 0
Bot.lastSent = Bot.lastSent or ""
Bot.lastFail = Bot.lastFail or ""

-- ===================== утилиты =====================

Bot.tag = "<112,229,0>(<73,149,0>Bot<112,229,0>): <255,255,255>"
Bot.warnTag = "<255,140,0>(<200,80,0>Bot<255,140,0>): <255,255,255>"

function Bot.echo(msg)
  decho(Bot.tag)
  cecho(tostring(msg))
  echo("\n")
end

function Bot.warn(msg)
  decho(Bot.warnTag)
  cecho(tostring(msg))
  echo("\n")
end

function Bot.dbg(msg)
  if not Bot.config.debug then return end
  decho("<112,229,0>(<73,149,0>Bot<112,229,0>): <140,140,140>")
  echo(tostring(msg) .. "\n")
end

function Bot.trim(s)
  return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

function Bot.split(s)
  local out = {}
  for word in tostring(s or ""):gmatch("%S+") do out[#out + 1] = word end
  return out
end

function Bot.now()
  return getEpoch()
end

-- любое написание направления -> полное русское имя (единый вид маршрута)
Bot.dir_names = {
  n = "север", north = "север", ["с"] = "север", ["север"] = "север",
  s = "юг", south = "юг", ["ю"] = "юг", ["юг"] = "юг",
  e = "восток", east = "восток", ["в"] = "восток", ["восток"] = "восток",
  w = "запад", west = "запад", ["з"] = "запад", ["запад"] = "запад",
  u = "вверх", up = "вверх", ["вв"] = "вверх", ["вверх"] = "вверх",
  d = "вниз", down = "вниз", ["вн"] = "вниз", ["вниз"] = "вниз",
}

Bot.dir_reverse = {
  ["север"] = "юг", ["юг"] = "север",
  ["восток"] = "запад", ["запад"] = "восток",
  ["вверх"] = "вниз", ["вниз"] = "вверх",
}

function Bot.dir_of(cmd)
  return Bot.dir_names[(tostring(cmd or ""):lower())]
end

-- короткое направление Mudlet/msdp: "север"/"с"/"north" -> "n"
Bot.dir_short = {
  ["n"] = "n", ["north"] = "n", ["север"] = "n", ["с"] = "n",
  ["s"] = "s", ["south"] = "s", ["юг"] = "s", ["ю"] = "s",
  ["e"] = "e", ["east"] = "e", ["восток"] = "e", ["в"] = "e",
  ["w"] = "w", ["west"] = "w", ["запад"] = "w", ["з"] = "w",
  ["u"] = "u", ["up"] = "u", ["вверх"] = "u", ["вв"] = "u",
  ["d"] = "d", ["down"] = "d", ["вниз"] = "d", ["вн"] = "d",
}

function Bot.dir_short_of(cmd)
  return Bot.dir_short[(tostring(cmd or ""):lower())]
end

-- Значение глобальной переменной dir для профильных триггеров: они открывают
-- двери по этой переменной, и в профиле её ставят стрелковые биндинги полными
-- именами («север», «запад»), а для вверх/вниз — коротко («вв»/«вн»).
Bot.dir_key_values = { ["вверх"] = "вв", ["вниз"] = "вн" }

function Bot.dir_for_profile(dir)
  dir = Bot.dir_of(dir) or dir
  if type(dir) ~= "string" or dir == "" then return nil end
  return Bot.dir_key_values[dir] or dir
end

-- выходы текущей комнаты по msdp.ROOM.EXITS (не путать с Bot.exits — текстом из промпта)
function Bot.exit_table()
  local ex = (msdp and msdp.ROOM and msdp.ROOM.EXITS) or Bot.room.exits
  if type(ex) ~= "table" then return nil end
  if next(ex) == nil then return nil end
  return ex
end

function Bot.exit_vnum(short)
  local ex = Bot.exit_table()
  if not ex or not short then return nil end
  for dir, vnum in pairs(ex) do
    if Bot.dir_short_of(dir) == short then return tostring(vnum) end
  end
  return nil
end

function Bot.running()
  return Bot.state == "walk" or Bot.state == "transit" or
    Bot.state == "entry" or Bot.state == "wait"
end

function Bot.in_battle()
  return Bot.battle == true
end

-- Идёт ли бой и с кем: единственный источник — профильный триггер статусной
-- строки (triggers/misc/prompt.lua). В бою он ставит sowvar.is_fighting = true и
-- sowvar.target = "<цель>", заменяя пробелы точками (профильные команды вида
-- «пом имя» получают одно слово); в мире — sowvar.is_fighting = false, а target
-- остаётся от прошлого боя. Поэтому имя берём только при is_fighting == true и
-- возвращаем пробелы на место.
--
-- Порядок гарантирован движком Mudlet: постоянные триггеры матчатся раньше
-- временных (TriggerUnit::processDataStream — «permanent trigger objects first,
-- temporary objects second»), а строчный триггер бота ^(.+)$ — временный.
-- Значит на строке промпта sowvar уже обновлён этим же промптом.
function Bot.fight_state()
  local state = rawget(_G, "sowvar")
  local fight = type(state) == "table" and state.is_fighting == true
  local name = ""
  if fight then
    name = Bot.trim((tostring(state.target or "")):gsub("%.", " "))
  end
  return fight, name
end

-- значение из таблицы профиля sowvar (пакет sow: sowvar.group_count, sowvar.assist_who, …)
function Bot.profile(key)
  local state = rawget(_G, "sowvar")
  if type(state) == "table" then
    local value = state[key]
    if value ~= nil then return value end
  end
  -- методы профиля (sow.sendWithClear, sow.getAttack …) лежат не в данных, а в sow
  local code = rawget(_G, "sow")
  if type(code) == "table" then
    return code[key]
  end
  return nil
end

function Bot.waiting()
  return Bot.now() < Bot.waitUntil
end

-- ===================== отправка =====================

-- Единая точка отправки: анти-бот, dry-run, пауза бота.
function Bot.send(cmd)
  cmd = Bot.trim(cmd)
  if cmd == "" then return false end
  if Bot.paused then
    Bot.dbg("[send] пауза, команда отброшена: " .. cmd)
    return false
  end
  -- ждём подъём монет: любые команды бота (ход, look, отдых) отложены, иначе
  -- они встанут в очередь/снимут «вз все.монет». Таймаут ожидания снимает
  -- блокировку сам (Bot.coin_waiting() становится false).
  if Bot.running() and Bot.coin_waiting and Bot.coin_waiting() then
    Bot.dbg("[send] ждём подъём монет, команда отложена: " .. cmd)
    return false
  end
  if Bot.config.dry then
    Bot.echo("[dry] " .. cmd)
    return true
  end
  if Bot.blocked_by_antibot() then
    Bot.paused = true
    Bot.warn("<orange>Проверка на бота — бот приостановлен. Снять: .бот пауза 0")
    return false
  end
  Bot.lastSent = cmd
  -- после хода или look сервер пришлёт новый блок комнаты
  local dir = Bot.dir_of(cmd)
  if dir or cmd:lower():match("^look") or cmd:lower():match("^осмотр") then
    Bot.expect_block()
    if dir then
      -- ход отменяет ожидание look: блок придёт от самого хода
      Bot.lookPending = nil
    else
      -- look: пока не пришёл блок комнаты, маршрут не двигаем (Bot.tick/W.pulse)
      Bot.lookPending = Bot.now() + (tonumber(Bot.config.lookWait) or 2)
    end
  end
  -- Профильные триггеры открывают двери по глобальной переменной dir; её ставят
  -- стрелковые биндинги профиля. Бот шлёт команды мимо них, поэтому выставляем
  -- сами: иначе триггер откроет дверь «восток» там, где бот идёт на север.
  -- Без пакета sow таблицы sowvar может не быть — не роняем отправку.
  if dir then
    local state = rawget(_G, "sowvar")
    if type(state) == "table" then state.dir = Bot.dir_for_profile(dir) end
  end
  send(cmd)
  Bot.sendCount = (Bot.sendCount or 0) + 1
  return true
end

function Bot.blocked_by_antibot()
  local last = Bot.profile("antiBotLastSent")
  return type(last) == "number" and last ~= 0
end

-- ===================== каст заклинаний и очередь команд =====================
-- Сервер обрабатывает команды из очереди: пока персонаж произносит заклинание
-- (кулдаун 2 с у произнесения), ход не выполняется сразу — он ждёт в очереди.
-- Подтверждение комнаты опаздывает, бот повторял ход, и в очереди копились
-- команды: персонаж проходил лишние клетки, карта расходилась с msdp.ROOM.VNUM.
--
-- Что делает бот:
--   * «Вы произнесли магические слова …» → Bot.casting() на castBusy секунд:
--     ходы не шлём, опоздавший ack не считаем провалом (см. BotWalk);
--   * перед действием маршрута и при повторе хода шлём «очистить» — оно снимает
--     ещё не выполненные команды из очереди (в т.ч. касты автоцепочки профиля).
-- Ветку закрытой двери «очистить» не трогает: там бот ждёт «отпер/откры»
-- профильного триггера, и очистка отменила бы её саму.
Bot.cast_patterns = {
  "^%s*Вы произнесли магические слова",  -- «Вы произнесли магические слова 'оковы тьмы'...»
  "^%s*Вы начали произносить",           -- начало каста (если сервер присылает)
}

-- Отказы «занят»: команда не выполнена из-за каста/очереди, а не из-за комнаты.
-- «Вы не можете идти в этом направлении» сюда НЕ входит — это настоящий отказ
-- хода, его обрабатывает W.blocked (дверь/направление).
Bot.cast_busy_patterns = {
  "^%s*Вы не можете двигаться",
  "^%s*Вы еще не закончили",
  "^%s*Вы ещё не закончили",
  "^%s*Вам сейчас не до этого",
}

-- Строка про каст/кулдаун? Заодно продлевает окно занятости и убирает строку из
-- содержимого комнаты (это не существо и не предмет). Возвращает true, если
-- строку обработали.
function Bot.cast_line(line)
  local s = tostring(line or "")
  if s == "" then return false end
  local window = (tonumber(Bot.config.castBusy) or 2) +
    (tonumber(Bot.config.castSafety) or 0)

  for _, pattern in ipairs(Bot.cast_patterns) do
    if s:find(pattern) then
      Bot.castAt = Bot.now()
      Bot.castUntil = Bot.castAt + window
      Bot.dbg("[каст] персонаж занят до " .. tostring(Bot.castUntil))
      return true
    end
  end

  for _, pattern in ipairs(Bot.cast_busy_patterns) do
    if s:find(pattern) then
      if Bot.casting() then Bot.castUntil = Bot.now() + window end
      Bot.dbg("[каст] отказ «занят»: " .. s)
      return true
    end
  end

  return false
end

-- идёт каст/кулдаун
function Bot.casting()
  return (tonumber(Bot.castUntil) or 0) > Bot.now()
end

-- персонаж не может действовать: каст/кулдаун или заморозка («Вы замерли…»)
function Bot.busy()
  return Bot.hold == true or Bot.casting()
end

function Bot.cast_reset()
  Bot.castUntil = 0
  Bot.castAt = 0
end

-- ===================== «очистить»: снимаем очередь команд =====================
-- В профиле sendClear.lua «очистить» добавляет sendWithClear(cmd), но она ещё и
-- дедуплицирует одинаковые вызовы (isDuplicate). Ходу это мешает: повтор после
-- таймаута — тот же текст, и второй раз он был бы проглочен. Поэтому бот шлёт
-- только «очистить», а саму команду — своим Bot.send.
Bot.clearDisabledUntil = Bot.clearDisabledUntil or 0

-- можно ли сейчас чистить очередь (антибот, пауза бота, пауза очистки профиля)
function Bot.clear_allowed()
  if Bot.paused or Bot.config.dry then return false end
  if Bot.blocked_by_antibot() then return false end
  -- disableClear(sec) профиля держит свою метку в sowvar.clearDisabledUntil
  local off = Bot.profile("clearDisabledUntil")
  if type(off) == "number" then Bot.clearDisabledUntil = off end
  if Bot.now() < (tonumber(Bot.clearDisabledUntil) or 0) then return false end
  return true
end

-- Ожидание подъёма монет: профильный триггер coins на «Кучка монет лежит здесь.»
-- отправляет «вз все.монет» без «очистить». Если бот сразу уйдёт или пошлёт
-- «очистить» (каст/действие/повтор), очередь снимет команду и монеты не
-- поднимутся. Поэтому на такую строку в проходе ждём подтверждение
-- «Вы взяли кучку монет, там было N монет…» (или таймаут coinPickupWait).
Bot.coinPending = Bot.coinPending or nil -- { at = now, deadline = now + coinPickupWait }

function Bot.coin_waiting()
  local p = Bot.coinPending
  if not p then return false end
  return Bot.now() < (p.deadline or 0)
end

function Bot.coin_pending_start()
  local wait = tonumber(Bot.config.coinPickupWait) or 2
  if wait <= 0 or Bot.paused or Bot.config.dry then return false end
  if Bot.state == "idle" or Bot.state == "record" then return false end
  local now = Bot.now()
  Bot.coinPending = { at = now, deadline = now + wait }
  Bot.dbg("[coins] ждём подтверждения подъёма монет " .. tostring(wait) .. "с")
  return true
end

function Bot.coin_pending_done()
  if not Bot.coinPending then return false end
  Bot.coinPending = nil
  Bot.dbg("[coins] подтверждение подъёма получено")
  if Bot.state == "walk" and not Bot.paused and Bot.walk and Bot.walk.pulse then
    Bot.later(0.05, "пульс после монет", Bot.walk.pulse)
  end
  return true
end

-- «очистить» — снимает ещё не выполненные команды из очереди сервера.
-- Возвращает true, если команда действительно ушла.
function Bot.clear_queue(why)
  if not Bot.clear_allowed() then return false end
  if Bot.coin_waiting() then
    Bot.dbg("[очистить] отложено: ждём подъём монет")
    return false
  end
  Bot.dbg("[очистить] " .. tostring(why or ""))
  send("очистить")
  return true
end

-- Действие из маршрута («.триг …»): выполняем как ввод из командной строки,
-- чтобы раскрывались алиасы профиля («оов шкаф» → отпер/откр/взя). send()
-- алиасы не раскрывает — команда уходила бы на сервер текстом.
-- Возвращает: true — действие отправлено; false — ошибка; false, "deferred" —
-- действие не отправлено из-за запрещённой сейчас очистки очереди (повторить).
function Bot.run_action(cmd)
  cmd = Bot.trim(cmd)
  if cmd == "" then return false end
  -- ждём подтверждение подъёма монет: действие отложим (как каст/очистка)
  if Bot.running() and Bot.coin_waiting and Bot.coin_waiting() then
    Bot.dbg("[act] ждём подъём монет — действие отложено: " .. cmd)
    return false, "deferred"
  end
  -- ходы и выключенное раскрытие — обычным путём (там своя логика dir/expect)
  if not Bot.config.expandActions or Bot.dir_of(cmd) then return Bot.send(cmd) end
  if Bot.paused or Bot.config.dry then return Bot.send(cmd) end
  if Bot.blocked_by_antibot() then
    Bot.paused = true
    Bot.warn("<orange>Проверка на бота — бот приостановлен. Снять: .бот пауза 0")
    return false
  end
  -- Действие маршрута («войти» в портал, «отодвинуть гонг») сервер выполняет из
  -- очереди: за кастом оно приедет позже, и бот уйдёт из комнаты раньше смены
  -- комнаты. Снимаем очередь только когда персонаж в кулдауне каста: без каста
  -- задержки нет, а лишняя очистка отменила бы ещё не выполненное действие
  -- (например, «взя все» перед «отодвинуть гонг»). Если «очистить» сейчас
  -- запрещено (disableClear профиля), окно каста НЕ сбрасываем и действие
  -- откладываем: вызывающий (W.pulse/W.final_pulse) повторит его позже.
  if Bot.config.clearBeforeAction and Bot.casting() then
    if not Bot.clear_queue("перед действием: " .. cmd) then
      Bot.dbg("[act] очередь не снята — действие отложено: " .. cmd)
      return false, "deferred"
    end
    Bot.cast_reset()
  end
  Bot.lastSent = cmd
  if type(expandAlias) ~= "function" then return Bot.send(cmd) end
  if cmd:lower():match("^look") or cmd:lower():match("^осмотр") then
    Bot.expect_block()
    -- как и в Bot.send: пока не придёт блок комнаты, маршрут не двигаем
    Bot.lookPending = Bot.now() + (tonumber(Bot.config.lookWait) or 2)
  end
  Bot.dbg("[act] как ввод: " .. cmd)
  local ok, err = pcall(expandAlias, cmd)
  if not ok then
    Bot.warn("<orange>Действие «" .. cmd .. "» не выполнилось: " .. tostring(err))
    return false
  end
  return true
end

-- Ошибка в колбэке не должна пропадать молча (и не должна убивать тик).
Bot.lastError = Bot.lastError or ""

function Bot.safe(label, fn, ...)
  local ok, err = pcall(fn, ...)
  if ok then return true end
  local text = tostring(err or "?")
  Bot.dbg("[safe] ошибка " .. tostring(label) .. ": " .. text)
  if text ~= Bot.lastError then
    Bot.lastError = text
    Bot.warn("<red>Ошибка " .. tostring(label) .. ": " .. text)
  end
  return false
end

-- tempTimer с защитой: падение колбэка не оставляет бота без следующего шага
function Bot.later(sec, label, fn)
  local generation = Bot.gen
  return tempTimer(sec, function()
    if generation ~= Bot.gen then return end
    Bot.safe(label, fn)
  end)
end

-- ===================== мир: MSDP, промпт, комната =====================

function Bot.vnum()
  local v = msdp and msdp.ROOM and msdp.ROOM.VNUM
  if v ~= nil and tostring(v) ~= "" then return tostring(v) end
  if map and map.currentRoom and map.currentRoom > 0 then
    local hash = getRoomHashByID(map.currentRoom)
    if hash and tostring(hash) ~= "" then return tostring(hash) end
  end
  return Bot.room.vnum or ""
end

-- активен ли режим «иду один» из шага .соло (группа осталась в другой клетке)
function Bot.group_solo_active()
  local anchor = Bot.groupSoloRoom
  if not anchor or tostring(anchor) == "" then return false end
  local v = tostring(Bot.vnum() or "")
  return v ~= "" and v ~= tostring(anchor)
end

-- сбросить временный игнор неудачного призыва (старт/стоп прохода)
function Bot.summon_reset()
  local sw = rawget(_G, "sow")
  local M = type(sw) == "table" and sw.GroupSummon or nil
  if type(M) == "table" and type(M.reset) == "function" then
    pcall(M.reset)
  end
end

-- запомнить комнату, где группа остаётся по шагу .соло
function Bot.set_group_solo(room)
  local v = tostring(Bot.vnum() or "")
  if v == "" then v = tostring(room or "") end
  if v == "" then
    Bot.groupSoloRoom = nil
    return nil
  end
  Bot.groupSoloRoom = v
  Bot.dbg("[solo] группа остаётся в комнате " .. v .. " — призыв отключён")
  return v
end

-- обновление комнаты по MSDP (событие msdp.ROOM)
function Bot.on_msdp_room()
  local r = msdp and msdp.ROOM
  if not r then return end
  local vnum = r.VNUM and tostring(r.VNUM) or nil
  -- комната сменилась: значит движение всё-таки прошло — окно каста больше не
  -- держим (иначе после каста бот «залипал» бы на castBusy в новой комнате)
  if vnum and vnum ~= Bot.room.vnum then
    Bot.cast_reset()
    Bot.cellFought = false
    if Bot.groupSoloRoom and tostring(Bot.groupSoloRoom) == tostring(vnum) then
      Bot.groupSoloRoom = nil
      Bot.dbg("[solo] вернулся в комнату группы " .. tostring(vnum) .. " — призыв снова разрешён")
    end
    if Bot.groupCare and type(Bot.groupCare.on_room) == "function" then
      pcall(Bot.groupCare.on_room, vnum)
    end
  end
  Bot.room.vnum = vnum or Bot.room.vnum
  Bot.room.name = r.NAME and tostring(r.NAME) or Bot.room.name
  Bot.room.area = r.AREA and tostring(r.AREA) or Bot.room.area
  Bot.room.exits = type(r.EXITS) == "table" and r.EXITS or Bot.room.exits
  Bot.dbg("[room] vnum=" .. tostring(Bot.room.vnum) .. " name=" .. tostring(Bot.room.name))
  if Bot.walk and Bot.walk.on_room then Bot.walk.on_room(Bot.room.vnum) end
  if Bot.record and Bot.record.on_room then Bot.record.on_room(Bot.room.vnum) end
  if Bot.panelUpdate then Bot.panelUpdate() end
end

-- ===================== бой в комнате (наш или группы) =====================
-- Профиль по строке «… стоит здесь, сражается с …!» делает автопомощь, а после
-- каждой смерти моба шлёт «встат/пом». Бот по тем же строкам понимает, что бой
-- в комнате ещё идёт (наш таргет мог пропасть, а партнёры дерутся) — уходить
-- нельзя, иначе бот убежит один и разорвёт группу.
Bot.fight_line_markers = { "сражается", " fight!" }

function Bot.line_in_fight(line)
  local s = Bot.fold(line or "")
  if s == "" then return false end
  for _, marker in ipairs(Bot.fight_line_markers) do
    if s:find(Bot.fold(marker), 1, true) then return true end
  end
  return false
end

-- считать ли строку признаком боя: по умолчанию любой бой в комнате,
-- groupFightAny = false — только свои из assist_who
function Bot.fight_line_relevant(line)
  if not Bot.line_in_fight(line) then return false end
  if Bot.config.groupFightAny == false then return Bot.is_protected(line) end
  return true
end

-- бой в комнате по последнему блоку: в цветном режиме игроки/мобы лежат в
-- color_lines, в текстовом — в lines
function Bot.block_in_fight()
  for _, line in ipairs(Bot.block.lines or {}) do
    if not Bot.is_service_line(line) and Bot.fight_line_relevant(line) then
      return true
    end
  end
  for _, line in ipairs(Bot.block.color_lines or {}) do
    if not Bot.is_service_line(line) and Bot.fight_line_relevant(line) then
      return true
    end
  end
  return false
end

-- состояние «в комнате идёт бой»: ставится блоком/событием, снимается ответом
-- «пом» без цели, свежим блоком без боя или таймаутом
function Bot.set_room_fight(on)
  if on then
    if not Bot.roomFight then Bot.dbg("[room] в комнате идёт бой — маршрут ждёт") end
    Bot.cellFought = true
    if Bot.groupCare and type(Bot.groupCare.on_fight) == "function" then
      pcall(Bot.groupCare.on_fight)
    end
    Bot.roomFight = true
    Bot.roomFightAt = Bot.now()
    Bot.roomFightProbeAt = 0
    Bot.roomFightWarned = nil
    local wait = tonumber(Bot.config.groupFightTimeout) or 300
    Bot.roomFightUntil = wait > 0 and (Bot.now() + wait) or 0
    return
  end
  if Bot.roomFight then Bot.dbg("[room] бой в комнате закончился") end
  Bot.roomFight = nil
  Bot.roomFightUntil = nil
  Bot.roomFightAt = 0
  Bot.roomFightProbeAt = 0
  Bot.roomFightWarned = nil
end

-- есть кого ждать: я в группе (sowvar.group_count в профиле — строка "15") или в
-- комнате стоит свой игрок из sowvar.assist_who (Bot.playerInRoom считает блок комнаты)
function Bot.in_group()
  local g = tonumber(Bot.profile("group_count")) or 1
  if g > 1 then return true end
  return Bot.playerInRoom == true
end

-- true, пока маршрут должен стоять из-за боя в комнате
function Bot.room_fight_wait()
  if not Bot.roomFight then return false end
  if not Bot.config.groupFightWait then return false end
  -- соло и в комнате нет своих: ждать некого
  if Bot.config.groupFightRequireGroup ~= false and not Bot.in_group() then
    return false
  end
  if Bot.roomFightUntil and Bot.roomFightUntil > 0 and Bot.now() > Bot.roomFightUntil then
    if not Bot.roomFightWarned then
      Bot.roomFightWarned = true
      Bot.warn("<orange>Бой в комнате идёт дольше " ..
        tostring(Bot.config.groupFightTimeout) .. "с — иду дальше")
    end
    return false
  end
  return true
end

-- пока ждём бой: изредка обновляем комнату look'ом (fallback, если «пом» без
-- цели не приходит — auto_assist выключен или нас вытолкнули из боя)
function Bot.room_fight_probe()
  if not Bot.room_fight_wait() then return end
  if Bot.lookPending then return end
  local idle = tonumber(Bot.config.groupFightIdle) or 5
  if Bot.now() - (Bot.fightNoiseAt or 0) < idle then return end
  local step = tonumber(Bot.config.groupFightProbe) or 10
  if Bot.now() - (Bot.roomFightProbeAt or 0) < step then return end
  Bot.roomFightProbeAt = Bot.now()
  Bot.dbg("[room] бой в комнате: перепроверяю look'ом")
  Bot.send("look краткий")
end

-- «пом» не нашёл, кому помогать: в комнате больше никто не сражается
Bot.no_assist_patterns = {
  "^Кому именно вы хотите помочь",
  "^Вам некому помочь",
}

function Bot.no_assist_line(line)
  local s = Bot.trim(line or "")
  if s == "" then return false end
  for _, pattern in ipairs(Bot.no_assist_patterns) do
    if s:find(pattern) then return true end
  end
  return false
end

function Bot.on_no_assist()
  if Bot.battle then return end          -- мы сами ещё дерёмся
  if not Bot.roomFight then
    Bot.dbg("[room] «пом» без цели, боя в комнате не ждали")
    return
  end
  Bot.set_room_fight(false)
  -- обновляем комнату: ход продолжится по промпту от look (Bot.lookPending).
  -- Слепым look не шлём: комната будет тёмной, обновимся на прозрении.
  if Bot.state == "walk" and not Bot.blind then Bot.send("look краткий") end
end

-- «X вступил(а) в бой на стороне Y» — в комнате начался бой (свой ловит Bot.battle)
function Bot.fight_start_line(line)
  local s = tostring(line or "")
  if s == "" or s:find("^Вы ") then return false end
  return s:find("вступил", 1, true) ~= nil and
    s:find(" в бой на стороне", 1, true) ~= nil
end

-- ===================== слепота =====================
-- «Вы ослепли!»: комната показывается как «Здесь темно…», существ не видно, а
-- look сервер обрабатывает вне очереди — он приходит раньше заклинания снятия.
-- Поэтому, пока не прозрели, маршрут стоит: ходы и look не шлём (иначе бот
-- «увидит» пустую комнату и уйдёт), а через blindWait пробуем снять слепоту.
Bot.blind_patterns = { "^Вы ослепли" }
Bot.sight_patterns = { "^Вы прозрели" }

function Bot.line_matches(patterns, line)
  local s = Bot.trim(line or "")
  if s == "" then return false end
  for _, pattern in ipairs(patterns) do
    if s:find(pattern) then return true end
  end
  return false
end

function Bot.blind_line(line) return Bot.line_matches(Bot.blind_patterns, line) end
function Bot.sight_line(line) return Bot.line_matches(Bot.sight_patterns, line) end

-- комната в блоке тёмная (слепота или нет света): существ не видно
function Bot.block_dark()
  for _, line in ipairs(Bot.block.lines or {}) do
    if tostring(line):find("^Здесь темно") then return true end
  end
  return false
end

function Bot.clear_blind(reason)
  if not Bot.blind then return false end
  Bot.blind = false
  Bot.blindAt, Bot.blindCureAt, Bot.blindWarned = 0, 0, nil
  Bot.dbg("[blind] прозрел: " .. tostring(reason or "?"))
  return true
end

function Bot.on_blind()
  if Bot.blind then
    -- ослепили снова: продлеваем ожидание и сбрасываем попытку снятия
    Bot.blindAt = Bot.now()
    Bot.blindCureAt = 0
    return
  end
  Bot.blind = true
  Bot.blindAt = Bot.now()
  Bot.blindCureAt = 0
  Bot.blindWarned = nil
  -- ход мог не пройти, а ожидание осталось: сверку сделаем на прозрении
  Bot.expect, Bot.awaiting, Bot.deadline = nil, false, 0
  Bot.lookPending = nil
  -- пока бот не запущен, только запоминаем состояние: без сообщений и команд
  if Bot.running() then
    Bot.warn("<orange>Ослеп: маршрут ждёт, пока не прозрею")
  else
    Bot.dbg("[blind] ослеп (бот не запущен) — ждём прозрения без действий")
  end
end

function Bot.on_sight()
  if not Bot.clear_blind("Вы прозрели") then return end
  Bot.expect, Bot.awaiting, Bot.deadline = nil, false, 0
  -- бот не запущен: просто снимаем состояние, без сообщений и look
  if not Bot.running() then
    Bot.dbg("[blind] прозрел (бот не запущен)")
    return
  end
  Bot.echo("<green>Прозрел: обновляю комнату")
  -- пока были слепы, ход мог пройти, а шаг не сдвинулся
  if Bot.state == "walk" then
    if Bot.walk and Bot.walk.resync then Bot.walk.resync() end
  elseif Bot.state == "transit" and (Bot.deadline or 0) <= 0 then
    -- on_blind обнулил общий дедлайн ожидания; в transit это окно перебега
    Bot.deadline = Bot.now() + 300
  end
  Bot.send("look краткий")
end

-- тик слепоты: ждём, потом пробуем снять сами, по таймауту — стоп
function Bot.blind_tick()
  if not Bot.blind then return false end
  local now = Bot.now()
  local wait = tonumber(Bot.config.blindWait) or 5
  if now - (Bot.blindAt or 0) >= wait then
    local cure = tostring(Bot.config.blindCure or "")
    local every = tonumber(Bot.config.blindCureEvery) or 5
    if Bot.trim(cure) ~= "" and now - (Bot.blindCureAt or 0) >= every then
      Bot.blindCureAt = now
      Bot.dbg("[blind] пробую снять слепоту: " .. cure)
      Bot.run_action(cure)
    end
  end
  local timeout = tonumber(Bot.config.blindTimeout) or 60
  if timeout > 0 and now - (Bot.blindAt or 0) >= timeout and not Bot.blindWarned then
    Bot.blindWarned = true
    if Bot.state ~= "idle" then
      Bot.fail("ослеп и не могу снять слепоту (" .. tostring(timeout) .. "с)")
    else
      Bot.warn("<orange>Слепота не снимается " .. tostring(timeout) .. "с")
    end
  end
  return true
end

-- конец комнатного блока (промпт): содержимое блока становится «мобами комнаты».
-- Если блок не открывался (промпт без описания комнаты), старые цели сохраняем:
-- так события между блоками («зайчик припрыгал с севера») не подменяют список.
function Bot.commit_packet()
  if not Bot.block.open then
    Bot.dbg("[room] промпт без блока — цели не меняем")
    Bot.segment.lines = {}
    return
  end
  -- комната пришла: ответ на look получен
  Bot.lookPending = nil
  -- бой в комнате считаем по блоку до его очистки, а применяем в конце — после
  -- обновления Bot.playerInRoom (его смотрит Bot.in_group)
  local block_fight = Bot.block_in_fight()
  -- слепота: «Здесь темно…» — существ не видно, цели не подменяем.
  -- Блок из видимой комнаты слепоту не снимает: он мог быть запрошен до неё.
  local block_dark = Bot.block_dark()
  local keep_mobs = Bot.blind and block_dark
  local text, color = {}, {}
  for _, line in ipairs(Bot.block.lines) do
    if not Bot.is_service_line(line) then text[#text + 1] = line end
  end
  for _, line in ipairs(Bot.block.color_lines or {}) do
    -- продолжения описания («...светится розовым сиянием.») — не отдельные цели
    if not Bot.is_service_line(line) and not Bot.is_continuation_line(line) then
      color[#color + 1] = line
    end
  end

  -- в текстовом режиме отсекаем прозу описания комнаты: строка-существо — это
  -- заглавная буква + законченное предложение и не «Вы …». Строки, распознанные
  -- как предметы по цвету, и заголовок комнаты мобами не считаем.
  local item_lines = {}
  for _, line in ipairs(Bot.block.item_lines or {}) do item_lines[line] = true end
  local title = Bot.block.title
  local filtered = {}
  for _, line in ipairs(text) do
    local skip = (title ~= "" and line == title) or item_lines[line]
    if not skip and Bot.looks_like_mob(line) then
      filtered[#filtered + 1] = line
    end
  end
  text = filtered

  local mode = Bot.config.mobSource or "color"
  local source, mobs
  if mode == "text" then
    source, mobs = "text", text
  else
    -- "color" и старое "auto": моб — только красная строка. Не красный —
    -- не существо (проза, события, предметы), бить не надо.
    source, mobs = "color", color
  end

  if not keep_mobs then
    Bot.mobs = {}
    -- боевые/эмоциональные строки — не существа (моб ударил, сказал, умер…)
    for _, line in ipairs(mobs) do
      if not Bot.is_action_line(line) then Bot.mobs[#Bot.mobs + 1] = line end
    end
    mobs = Bot.mobs
    Bot.mobSourceUsed = source
    Bot.itemsSeen = Bot.block.items or 0
  end
  Bot.block.items = 0
  Bot.block.item_lines = {}
  Bot.block.has_color = false
  Bot.block.lines = {}
  Bot.block.color_lines = {}
  Bot.block.open = false
  Bot.block.title = ""
  Bot.block.last_line = nil
  Bot.segment.lines = {}
  -- игроки и согрупники того же цвета, что мобы (цветом их не отделить) —
  -- признак «в комнате свой игрок» считаем здесь, по sowvar.assist_who
  if not keep_mobs and Bot.playerInRoom ~= true then
    for _, line in ipairs(mobs) do
      if Bot.is_protected(line) then
        Bot.playerInRoom = true
        break
      end
    end
  end
  Bot.dbg("[room] блок закрыт: источник " .. source .. ", строк " .. tostring(#mobs) ..
    (Bot.playerInRoom and ", в комнате игрок" or "") ..
    (keep_mobs and ", темно (слепота) — цели не меняем" or ""))
  -- бой в комнате: наш таргет мог пропасть, а партнёры ещё дерутся.
  -- Пока слепы и темно — состояние боя не трогаем (комнату не видно).
  if not keep_mobs then
    Bot.set_room_fight(block_fight)
    -- свежий снимок комнаты: бой и маршрут сверяют по нему, что список целей
    -- действительно относится к текущей комнате и обновился после хода/боя
    Bot.roomBlockSeq = (Bot.roomBlockSeq or 0) + 1
    Bot.roomBlockAt = Bot.now()
    Bot.roomBlockVnum = tostring(Bot.vnum() or "")
    Bot.roomBlockTitle = Bot.trim(title or "")
    if Bot.combat and Bot.combat.on_room_block then
      Bot.safe("бой: блок комнаты", Bot.combat.on_room_block)
    end
  end
end

-- MSDP-переменные (HEALTH/MANA/MOVEMENT/...).
-- В этой сборке Mudlet событие msdp.<VAR> приходит БЕЗ значения: в аргументах
-- только имя переменной (TLuaInterpreter::parseJSON кладёт event=msdp.MONEY,
-- param=msdp.MONEY), а сама величина лежит в глобальной таблице msdp.
-- Поэтому имя нормализуем, а значение читаем из msdp; arg — резерв на случай,
-- если сборка всё-таки пришлёт величину (тогда это не «msdp.<имя>»).
function Bot.on_msdp_var(name, arg)
  name = tostring(name or ""):gsub("^msdp%.", "")
  local raw = msdp and msdp[name]
  if raw == nil and arg ~= nil and tostring(arg) ~= "msdp." .. name then raw = arg end
  local n = tonumber(raw)
  if name == "HEALTH" then Bot.hp = n or Bot.hp
  elseif name == "HEALTH_MAX" then Bot.hpMax = n or Bot.hpMax
  elseif name == "MANA" then Bot.mp = n or Bot.mp
  elseif name == "MANA_MAX" then Bot.mpMax = n or Bot.mpMax
  elseif name == "MOVEMENT" then Bot.mv = n or Bot.mv
  elseif name == "MOVEMENT_MAX" then Bot.mvMax = n or Bot.mvMax
  elseif name == "EXPERIENCE" then Bot.exp = n or Bot.exp
  elseif name == "MONEY" then Bot.money = n or Bot.money
  end
  -- бой здесь не определяем: это делает профильный триггер статусной строки
  -- (in_fight/target), см. Bot.fight_state. Сервер msdp.OPPONENT_NAME не шлёт,
  -- а дублировать разбор промпта в боте смысла нет.
end

function Bot.on_battle_end()
  Bot.dbg("[battle] бой окончен")
  Bot.combat = Bot.combat or {}
  Bot.combat.target = nil
  Bot.combat.since = 0
  -- Обновляем комнату после боя: Bot.send("look краткий") выставит Bot.lookPending,
  -- и маршрут не двинется, пока не придёт блок комнаты (или не истечёт lookWait).
  -- Слепые: look вернёт «Здесь темно…», обновим комнату на прозрении.
  if Bot.config.lookAfterBattle and Bot.running() and not Bot.blind then
    Bot.send("look краткий")
  end
  if Bot.combat and Bot.combat.on_battle_end then
    Bot.safe("бой: конец боя", Bot.combat.on_battle_end)
  end
  -- Бег к клетке входа (transit) могли прервать аггро: в бою сервер не двигает,
  -- первая пачка MudMapper.goto_vnum потерялась. После боя догоняем вход.
  if Bot.state == "transit" and not Bot.paused and not Bot.blind and
     tostring(Bot.vnum()) ~= tostring(Bot.entryTarget) then
    Bot.later(0.5, "перебег после боя", function()
      Bot.transit_run("после боя")
    end)
  end
end

-- разбор строки промпта: "11533H 20747M 2298V 91.6636%X 465681C Вых:СВЮЗ> "
-- в бою: "... C [Варвар:100] [зайчик:36] Вых:СВЮЗ>"
-- Есть ли бой и с кем — здесь не разбираем: это уже посчитал профильный триггер
-- статусной строки (in_fight/target), см. Bot.fight_state.
function Bot.parse_prompt(line)
  line = tostring(line or "")
  local hp, mp, mv = line:match("^(%d+)H (%d+)M (%d+)V")
  local exits = line:match("Вых:([^>]*)>")
  local battle, target = Bot.fight_state()
  return {
    hp = tonumber(hp),
    mp = tonumber(mp),
    mv = tonumber(mv),
    exits = exits,
    battle = battle,
    target = target,
  }
end

-- промпт: в этой сборке Mudlet getCurrentLine() внутри prompt-триггера не даёт
-- строку (курсор может быть вне буфера → «ERROR: invalid line number»), поэтому
-- промпт берём из обычного строчного триггера — там строка из matches[2].
-- Сам бой (in_fight/target) к этому моменту выставил профильный триггер prompt:
-- постоянные триггеры движок матчит раньше временного ^(.+)$.
function Bot.on_prompt(line)
  line = tostring(line or "")
  if line == "" then return end
  Bot.safe("в промпте", function()
    Bot.apply_prompt(Bot.parse_prompt(line))
  end)
end

function Bot.apply_prompt(p)
  p = p or {}
  local was = Bot.battle
  if p.hp then Bot.hp = p.hp end
  if p.mp then Bot.mp = p.mp end
  if p.mv then Bot.mv = p.mv end
  if p.exits then Bot.exits = Bot.trim(p.exits) end
  Bot.battle = p.battle == true
  Bot.target = Bot.battle and (p.target or "") or ""
  if not was and Bot.battle then
    Bot.cellFought = true
    if Bot.groupCare and type(Bot.groupCare.on_fight) == "function" then
      pcall(Bot.groupCare.on_fight)
    end
  end
  if not was and Bot.battle and Bot.target ~= "" then
    Bot.safe("агрессор", Bot.learn_aggro, Bot.target)
  end

  Bot.commit_packet()
  if was and not Bot.battle then Bot.on_battle_end() end
  if Bot.battle and Bot.combat and Bot.combat.since == 0 then
    Bot.combat.since = Bot.now()
  end
  -- Пока не пришёл блок комнаты в ответ на look (после боя/обновления комнаты),
  -- маршрут стоит: иначе ход уйдёт раньше ответа и ROOM-событие от look собьёт
  -- ожидание (desync/recovery). Дедлайн истёк — продолжаем, как раньше.
  local look_pending = Bot.lookPending ~= nil and Bot.now() < Bot.lookPending
  if not look_pending then
    Bot.lookPending = nil
    if Bot.walk and Bot.walk.pulse then Bot.walk.pulse() end
  end
  if Bot.panelUpdate then Bot.panelUpdate() end
end

-- строки комнаты приходят в цветах сервера. Фактические цвета «Сферы Миров»
-- (проверено на живом клиенте через getFgColor):
--   мобы, другие игроки и согрупники — ВСЕ красные (255,0,0): цветом их не
--   разделить; предметы — жёлтые (255,255,0); название комнаты — светлый циан;
--   выходы — циан; промпт — зелёный; описание комнаты — обычный цвет.
-- Игроков отличаем по имени (assist_who из профиля).
--
-- Цвет берём из getTextFormat() по выделению capture-группы текущего триггера,
-- а не через tempColorTrigger и не по курсору: в этой сборке Mudlet цветовые
-- триггеры срабатывают на весь буфер (десятки раз в секунду), а getCurrentLine()
-- внутри них отдаёт «ERROR: invalid line number» — в мобов попадал мусор.
-- Классифицируем по оттенку (Mudlet отдаёт 0xBBGGRR), чтобы не зависеть от
-- конкретной палитры профиля и «светлых» вариантов.
function Bot.color_kind(r, g, b)
  if type(r) == "table" then
    local t = r
    r, g, b = t[1] or t.r, t[2] or t.g, t[3] or t.b
  elseif g == nil then
    local n = tonumber(r)
    if not n or n <= 0 then return nil end
    r = n % 256
    g = math.floor(n / 256) % 256
    b = math.floor(n / 65536) % 256
  end
  r, g, b = tonumber(r), tonumber(g), tonumber(b)
  if not (r and g and b) or r <= 0 then return nil end
  if r >= 128 and g >= 128 and b * 2 <= r + 96 then return "item" end -- жёлтый
  if r >= 128 and r >= 2 * g and r >= 2 * b then return "mob" end      -- красный
  return nil
end

-- цвет текущей строки как r, g, b.
-- В этой сборке Mudlet getCurrentLine()/getTextFormat() без выделения читают
-- строку под курсором пользователя, а не строку триггера (и возвращают
-- «ERROR: invalid line number», если курсор вне буфера). Поэтому цвет берём по
-- выделению capture-группы триггера: selectCaptureGroup(2) — это вся строка
-- шаблона ^(.+)$; getTextFormat() читает selectionStartChar. Старый
-- selectCurrentLine оставлен fallback'ом для стенда/других вызовов.
function Bot.line_rgb(capture)
  if type(getTextFormat) ~= "function" then return nil end
  local selected = false
  if type(selectCaptureGroup) == "function" then
    local ok, pos = pcall(selectCaptureGroup, capture or 2)
    pos = tonumber(pos)
    selected = ok and pos ~= nil and pos >= 0
  end
  if not selected and type(selectCurrentLine) == "function" then
    selected = pcall(selectCurrentLine)
  end
  if not selected then return nil end
  local ok, fmt = pcall(getTextFormat)
  pcall(deselect)
  if not ok or type(fmt) ~= "table" then return nil end
  local fg = fmt.foreground
  if type(fg) ~= "table" then return nil end
  local r = tonumber(fg[1] or fg.r)
  local g = tonumber(fg[2] or fg.g)
  local b = tonumber(fg[3] or fg.b)
  if not (r and g and b) then return nil end
  return r, g, b
end

-- суффиксы состояний, которые не входят в имя моба
Bot.mob_suffixes = {
  "(невидим)", "(невидима)", "(невидимо)", "(невидимы)",
  "(спрятался)", "(спряталась)", "(спряталось)", "(спрятались)",
  "(летит)", "(летят)",
  "...огненный щит", "...каменная кожа", "...магический щит",
  "...затуманивание", "...освящение", "...магическая аура",
}

function Bot.strip_mob_markers(line)
  local s = tostring(line or "")
  for _, suffix in ipairs(Bot.mob_suffixes) do
    s = s:gsub(suffix:gsub("%p", "%%%0"), "")
  end
  return Bot.trim(s)
end

function Bot.on_room_line(kind, line)
  -- строку храним как есть (вместе с «(невидим)» и «...огненный щит»): так её
  -- видно в .бот цель. Суффиксы срезаются только для сравнения — в line_head,
  -- is_continuation_line и looks_like_mob (Bot.strip_mob_markers).
  line = line or getCurrentLine()
  line = Bot.trim(line or "")
  if line == "" then return end
  -- Mudlet сам печатает в окно «ERROR: …» / «Lua: …», когда какой-то триггер
  -- профиля зовёт API без строки; такие строки не должны становиться мобами
  if line:find("^ERROR:") or line:find("^Lua:") then
    Bot.dbg("[room] служебная ошибка Mudlet: " .. line)
    return
  end
  if Bot.is_prompt_line(line) then return end

  -- 1) строка выходов — надёжный маркер: строка перед ней и есть заголовок комнаты
  if line:find("^%[%s*Exits") then
    Bot.mark_block_start()
    return
  end

  -- 2) строка «[Зона, на юг: Королевский фрегат, ур. 42-45]» — резерв для входа
  local hint_word, hint_title = line:match("^%[Зона,%s*на%s+(%S+):%s*(.-),%s*ур%.")
  if hint_word then
    Bot.zoneHint = { dir = Bot.dir_form(hint_word), title = Bot.trim(hint_title) }
  end

  -- 3) прочие служебные строки ([Зона, ...], (mapper): ..., ASCII-карта)
  if Bot.is_service_line(line) then return end

  -- 3a) строки-ауры («...вокруг летает маленький светящийся шарик.»):
  -- профильный триггер spam их удаляет, но строковый триггер бота всё равно
  -- их видит и уже без цвета — блок комнаты на них не закрываем, до промпта
  -- после них ещё идут мобы
  if Bot.is_aura_line(line) then return end

  -- 4) заголовок по имени из MSDP (комнаты без строки выходов)
  local name = Bot.room.name
  if name and name ~= "" and line == name then
    Bot.mark_block_start(line)
    return
  end

  if Bot.block.open then
    -- блок комнаты заканчивается на первой строке без цвета после цветного
    -- содержимого (мобов/предметов): дальше идут боевые сообщения, а не описание
    if kind == "text" and Bot.block.has_color then
      Bot.dbg("[room] блок закрыт: строка без цвета после содержимого: " .. line)
      Bot.commit_packet()
      if #Bot.segment.lines < 8 then
        Bot.segment.lines[#Bot.segment.lines + 1] = line
      end
      return
    end
    if kind == "mob" then
      -- боевая строка (моб ударил/промахнулся/умер) закрывает блок: дальше
      -- идут события, а не существа комнаты
      if Bot.is_action_line(line) then
        Bot.dbg("[room] боевая строка закрывает блок: " .. line)
        Bot.commit_packet()
        return
      end
      -- цветная строка (моб): отдельно от текстового потока — в описании комнаты
      -- тоже есть строки, и они не должны попадать в цели
      Bot.colorHits.mob = (Bot.colorHits.mob or 0) + 1
      Bot.block.has_color = true
      Bot.block.color_lines[#Bot.block.color_lines + 1] = line
      Bot.dbg("[room] цвет-моб: " .. line)
      return
    end
    if kind == "item" then
      -- предметы в комнате (жёлтые) — не цели; запоминаем строки, чтобы они
      -- не всплыли мобами, когда блок придётся разбирать по тексту
      Bot.colorHits.item = (Bot.colorHits.item or 0) + 1
      Bot.block.items = (Bot.block.items or 0) + 1
      Bot.block.has_color = true
      Bot.block.item_lines = Bot.block.item_lines or {}
      Bot.block.item_lines[#Bot.block.item_lines + 1] = line
      Bot.dbg("[room] предмет: " .. line)
      return
    end
    if kind == "text" then
      Bot.block.lines[#Bot.block.lines + 1] = line
      Bot.dbg("[room] содержимое: " .. line)
    end
    return
  end

  -- 4) вне блока: событие («зайчик припрыгал с севера»), держим как кандидата в заголовок
  if #Bot.segment.lines < 8 then
    Bot.segment.lines[#Bot.segment.lines + 1] = line
  end
end

-- блок комнаты: последняя строка до "[ Exits: ... ]" (или известное имя) — заголовок
function Bot.mark_block_start(title)
  if Bot.block.open and not title then
    -- блок уже открыт по имени комнаты из MSDP, строку выходов просто пропускаем
    return
  end
  if not title then
    for i = #Bot.segment.lines, 1, -1 do
      if Bot.segment.lines[i] ~= "" then title = Bot.segment.lines[i] break end
    end
  end
  Bot.block.open = true
  Bot.block.title = title or ""
  Bot.block.lines = {}
  Bot.block.color_lines = {}
  Bot.block.item_lines = {}
  Bot.block.items = 0
  Bot.block.has_color = false
  Bot.block.last_line = nil
  Bot.segment.lines = {}
  Bot.playerInRoom = false
  Bot.dbg("[room] блок комнаты, заголовок: " .. tostring(title))
end

-- служебные строки: [Зона, ...], (mapper): ..., ASCII-карта
Bot.service_line_patterns = {
  "^%[Зона",
  "^%(%a+%):",       -- сообщения mapper'а: "(mapper): Adding open door..."
  "^[%+%-|%s]+$",    -- ASCII-карта
}

function Bot.is_service_line(line)
  for _, pattern in ipairs(Bot.service_line_patterns) do
    if tostring(line):find(pattern) then return true end
  end
  return false
end

-- строки-ауры: профильный триггер spam (triggers/misc/spam.lua) их удаляет,
-- но строковый триггер бота всё равно их видит и уже без цвета. Блок комнаты
-- на них не закрываем — до промпта после них ещё идут мобы.
-- Список дублирует triggers/misc/spam.lua: новая аура — правим оба места.
Bot.aura_lines = {
  ["...светится белым сиянием."] = true,
  ["...светится синим сиянием."] = true,
  ["...светится розовым сиянием."] = true,
  ["...окружен магическим щитом."] = true,
  ["...окружена магическим щитом."] = true,
  ["...окружен огненным щитом."] = true,
  ["...окружена огненным щитом."] = true,
  ["...вокруг летает маленький светящийся шарик."] = true,
  ["...покрыт каменной кожей."] = true,
  ["...покрыта каменной кожей."] = true,
  ["...контуры расплывчаты и затуманены."] = true,
}

function Bot.is_aura_line(line)
  return Bot.aura_lines[Bot.trim(line or "")] == true
end

-- строка состояния (промпт), чтобы не тащить её в содержимое комнаты
function Bot.is_prompt_line(line)
  if tostring(line):find("^%d+H %d+M %d+V ") then return true end
  if tostring(line):find("Вых:[^>]*>%s*$") then return true end
  return false
end

-- текстовый сборщик: срабатывает на каждую строку (цвета у сервера могут быть выключены).
-- Строка приходит из matches[2] триггера: getCurrentLine() в этой сборке читает
-- курсор пользователя (его двигают echo/debug и серверное «очистить») и может
-- вернуть литерал «ERROR: invalid line number».
function Bot.on_text_line(line)
  line = line or getCurrentLine()
  line = tostring(line or "")
  if line:find("^ERROR:") or line:find("^Lua:") then
    Bot.dbg("[room] служебная строка Mudlet: " .. line)
    return
  end
  -- промпт ловим здесь же: prompt-триггер в этой сборке Mudlet не даёт строку
  if Bot.is_prompt_line(line) then
    if Bot.probe and Bot.probe.open then
      Bot.probe.open = false
      Bot.probe_apply()
    end
    -- ответ «обл» мог закончиться прямо перед промптом без пустой строки:
    -- закрываем его, иначе instanceQuery зависнет до таймаута
    local P = Bot.instance_probe
    if P then
      if P.open then
        P.open = false
        -- пустой/обрезанный ответ не считаем свежими данными: даём сработать
        -- таймауту «обл», иначе круг решит, что все зоны свободны
        if (P.rows or 0) > 0 or P.cols then Bot.on_instances_ready() end
      end
      P.ignore = false
    end
    Bot.on_prompt(line)
    return
  end
  -- «пом» без цели — в комнате больше никто не сражается (ответ на «встат/пом»,
  -- которые профиль шлёт после каждой смерти моба)
  if Bot.no_assist_line(line) then
    Bot.on_no_assist()
    return
  end
  -- слепота: «Вы ослепли!» → ждём «Вы прозрели!» (look обгоняет снятие слепоты)
  if Bot.blind_line(line) then
    Bot.on_blind()
    return
  end
  if Bot.sight_line(line) then
    Bot.on_sight()
    return
  end
  -- подъём монет: «Кучка монет лежит здесь.» — профильный триггер шлёт
  -- «вз все.монет», поэтому ждём подтверждение до хода/«очистить»
  if Bot.coinPending and line:find("^Вы взяли кучку монет") then
    Bot.coin_pending_done()
    return
  end
  if Bot.state == "walk" and not Bot.paused and
    line:find("^Кучка монет лежит здесь") then
    Bot.coin_pending_start()
    return
  end
  -- «Вы замерли на месте, не в силах шевельнуться!» — это не отказ хода и не
  -- моб: BotWalk повторит движение, не расходуя лимит попыток
  if Bot.walk and Bot.walk.hold_line and Bot.walk.hold_line(line) then return end
  -- каст/кулдаун («Вы произнесли магические слова …», «Вы не можете двигаться»):
  -- персонаж занят, ходы откладываются (Bot.casting/Bot.busy), строка не моб
  if Bot.cast_line(line) then return end
  -- ожидание сообщения (шаг trigger): сверяем строку, но дальше её тоже разбираем.
  -- Сначала пред-взвод: шаг-триггер мог ещё не стать активным (шёл бой), а
  -- строку уже прислали — запоминаем её по индексу шага.
  if Bot.walk and Bot.walk.prearm_line then Bot.walk.prearm_line(line) end
  if Bot.walk and Bot.walk.trigger_line then Bot.walk.trigger_line(line) end
  -- ответ «обл» (экземпляры зон и таймеры репопа)
  if Bot.instance_probe_line(line) then return end
  -- разбор ответа «обл и» (смежные зоны при записи маршрута)
  if Bot.zone_probe_line(line) then return end
  -- кто-то начал бой в комнате (в группе это партнёр): маршрут ждёт
  if Bot.fight_start_line(line) then Bot.set_room_fight(true) end
  -- боевая строка: пока комната «шумит», look-перепроверку не шлём
  if Bot.is_action_line(line) then Bot.fightNoiseAt = Bot.now() end
  -- агрессоры («… напал на вас»): в зоне-списке бьём их всегда
  Bot.safe("агрессор", Bot.aggro_scan, line)
  -- моб не пускает пройти («… не пускает вас на север»): в transit запоминаем,
  -- кого бить, чтобы после его смерти снова бежать к клетке входа
  if Bot.is_block_move_line(line) then Bot.on_move_blocked() end
  -- цвет нужен только внутри блока комнаты (проза/мобы/предметы приходят там);
  -- цвет читаем по выделению строки, см. Bot.line_rgb
  local kind = "text"
  if Bot.block.open then
    kind = Bot.color_kind(Bot.line_rgb()) or "text"
  end
  Bot.on_room_line(kind, line)
end

-- после хода/look начинается новый блок комнаты
function Bot.expect_block()
  Bot.segment.lines = {}
  Bot.block.open = false
  Bot.block.lines = {}
  Bot.block.color_lines = {}
  Bot.block.items = 0
  Bot.block.last_line = nil
end

-- ===================== файлы =====================

function Bot.base_dir()
  return getMudletHomeDir() .. "/bot"
end

function Bot.zone_path(name)
  return Bot.base_dir() .. "/zones/" .. tostring(name) .. ".lua"
end

function Bot.ensure_dir(path)
  if not (lfs and lfs.attributes and lfs.mkdir) then return end
  local parts = {}
  for part in tostring(path):gmatch("[^/]+") do parts[#parts + 1] = part end
  local cur = tostring(path):sub(1, 1) == "/" and "" or "."
  for _, part in ipairs(parts) do
    cur = cur .. "/" .. part
    if not lfs.attributes(cur) then lfs.mkdir(cur) end
  end
end

function Bot.count(t)
  local n = 0
  for _ in pairs(t or {}) do n = n + 1 end
  return n
end

-- признак «строка похожа на существо», когда цветов нет:
-- описание комнаты сервер режет по строкам, продолжения начинаются со строчной
-- или обрываются на запятой; строки существ — отдельные предложения с заглавной.
Bot.mob_start_blacklist = {
  "^Вы ", "^Вам ", "^Вас ", "^Ваш", "^Ваше", "^Это ", "^Здесь", "^Тут", "^Там",
}

-- строка — продолжение описания предыдущей («...», аура, обрыв строки).
-- В цветном режиме такие строки приходят тем же цветом, что и моб, и не должны
-- становиться отдельной целью.
function Bot.is_continuation_line(line)
  local s = Bot.strip_mob_markers(line or "")
  if s == "" then return true end
  if s:sub(1, 3) == "..." then return true end
  return not Bot.starts_uppercase(s)
end

function Bot.starts_uppercase(s)
  local b1, b2 = tostring(s or ""):byte(1, 2)
  if not b1 then return false end
  if b1 >= 65 and b1 <= 90 then return true end          -- A-Z
  if b1 == 208 and b2 then                                -- UTF-8 D0 ..
    if (b2 >= 144 and b2 <= 175) or b2 == 129 then return true end -- А-Я, Ё
  end
  return false
end

function Bot.looks_like_mob(line)
  local s = Bot.strip_mob_markers(line)
  if s == "" then return false end
  local tail = s:sub(-1)
  if tail == "," or tail == ";" or tail == ":" then return false end
  if not s:match("[%.%)!%?]$") then return false end
  if not Bot.starts_uppercase(s) then return false end
  for _, pattern in ipairs(Bot.mob_start_blacklist) do
    if s:find(pattern) then return false end
  end
  -- боевые строки («… ударил вас ногой! ...[14]») — не существа и в тексте
  if Bot.is_action_line and Bot.is_action_line(s) then return false end
  return true
end

-- строки-действия: бой, эмоции, события. Существо в комнате описывается
-- состоянием («стоит тут», «щиплет здесь травку»), а действие — прошедшим
-- временем («ударил вас ногой! ...[14]», «попытался рубануть, но промахнулся»).
-- Без этого фильтра красные боевые строки попадали в цели: «мобов в комнате 4»
-- вместо 2, лишние атаки и «не добил мобов».
Bot.action_markers = {
  " попытал", " промахнул", " ударил", " ударила", " ударили", " забил", " забилась",
  " произнес", " произнесла", " сказал", " сказала", " сказали", " крикнул",
  " воскликнул", " прошептал", " прошептала", " улыбнул", " улыбнулась",
  " вздохнул", " вздохнула", " всхлипнул", " посмотрел", " посмотрела",
  " пришел", " пришла", " пришли", " ушел", " ушла", " ушли", " вошел",
  " вошла", " вышел", " вышла", " вышли", " поднялся", " поднялась",
  " прекратил", " прекратила", " запаниковал", " снова здоров", " снова здорова",
  " следует за", " следовать за", " взмахнул", " сделал", " сделала",
  " пронзил", " пронзила", " окутал", " окутала", " замерцал", " отвлек",
  " пролил", " двинул", " оглушен", " оглушена", " побежал", " отбежал",
  " исчез", " появил", " скрыл", " напал", " атаковал", " убежал",
  " поспешил", " двинулся", " отступил", " схватил", " бросил", " починил",
  " установил", " собрал", " освободил", " разбил", " нажал", " повернул",
  " оставил", " приложил", " втиснул", " дал вам", " дала вам",
}

function Bot.is_action_line(line)
  local s = Bot.trim(line)
  if s == "" then return false end
  -- урон/яд: «... [252]», «(x2)», «------------- [ POISON ]»
  if s:find("%.%.%.%s*%[%d+%]") then return true end
  if s:find("%(%s*x%d+%s*%)") then return true end
  if s:find("%[%s*POISON%s*%]") then return true end
  -- строки про игрока: «Вы …», «Вам …», «Ваш вред …»
  for _, pattern in ipairs(Bot.mob_start_blacklist) do
    if s:find(pattern) then return true end
  end
  for _, marker in ipairs(Bot.action_markers) do
    if s:find(marker, 1, true) then return true end
  end
  return false
end

-- ===================== маршруты зон =====================

Bot.zones = Bot.zones or {}   -- кэш: [зона] = { entry = ..., steps = {...} }

local function sorted_keys(t)
  local keys = {}
  for key, value in pairs(t or {}) do
    if value then keys[#keys + 1] = tostring(key) end
  end
  table.sort(keys)
  return keys
end

-- набор имён: kill = { ["Ученик магов"] = true }
local function write_str_set(f, name, set, indent)
  if type(set) ~= "table" then return end
  local keys = sorted_keys(set)
  if #keys == 0 then return end
  f:write(indent .. name .. " = {\n")
  for _, key in ipairs(keys) do
    f:write(indent .. "  [" .. string.format("%q", key) .. "] = true,\n")
  end
  f:write(indent .. "},\n")
end

-- «не бить»: по комнатам и без комнаты (все комнаты зоны):
--   noattack = {
--     ["Шустрая черная"] = true,                                 -- все комнаты зоны (ручная правка)
--     ["110056"] = { ["Захудалый старикашка"] = true },         -- только эта комната
--   }
local function write_noattack(f, name, rooms, global, indent)
  local flat = sorted_keys(global)
  local room_list = {}
  if type(rooms) == "table" then
    for _, room in ipairs(sorted_keys(rooms)) do
      local list = type(rooms[room]) == "table" and rooms[room] or nil
      local names = sorted_keys(list)
      if #names > 0 then room_list[#room_list + 1] = { room = room, names = names } end
    end
  end
  if #flat == 0 and #room_list == 0 then return end
  f:write(indent .. name .. " = {\n")
  for _, one in ipairs(flat) do
    f:write(indent .. "  [" .. string.format("%q", one) .. "] = true,\n")
  end
  for _, item in ipairs(room_list) do
    f:write(indent .. "  [" .. string.format("%q", item.room) .. "] = {\n")
    for _, one in ipairs(item.names) do
      f:write(indent .. "    [" .. string.format("%q", one) .. "] = true,\n")
    end
    f:write(indent .. "  },\n")
  end
  f:write(indent .. "},\n")
end

local function chunk_load(src, name)
  local loader = loadstring or load
  return loader(src, name)
end

-- список зависимостей зоны: массив, без пустых и дублей
function Bot.zone_requires(data)
  local raw = type(data) == "table" and data.requires or nil
  local out, seen = {}, {}
  if type(raw) == "table" then
    for _, value in ipairs(raw) do
      local name = Bot.trim(value)
      if name ~= "" and not seen[name] then
        seen[name] = true
        out[#out + 1] = name
      end
    end
  end
  return out
end

function Bot.requires_desc(data)
  local reqs = Bot.zone_requires(data)
  if #reqs == 0 then return "" end
  return table.concat(reqs, ", ")
end

function Bot.save_zone(name, data)
  Bot.ensure_dir(Bot.base_dir() .. "/zones")
  local f, err = io.open(Bot.zone_path(name), "wb")
  if not f then return false, tostring(err) end
  f:write("-- маршрут зоны " .. tostring(name) .. " (сгенерировано BotCore)\n")
  f:write("-- dir — ход, room — ожидаемый VNUM после хода, cmd — действие в комнате, wait — пауза (сек)\n")
  f:write("-- entry — вход в зону: клетка, направление (dir) или портал (via) и макс. сложность\n")
  f:write("-- requires — зоны, которые нужно пройти, чтобы попасть на клетку входа\n")
  f:write("return {\n")
  if data.entry then
    local e = data.entry
    local parts = {}
    if e.vnum then
      parts[#parts + 1] = "vnum = " .. string.format("%q", tostring(e.vnum))
    end
    if e.dir then parts[#parts + 1] = "dir = " .. string.format("%q", tostring(e.dir)) end
    if e.via then parts[#parts + 1] = "via = " .. string.format("%q", tostring(e.via)) end
    if e.maxdiff then
      local n = tonumber(e.maxdiff)
      if n then
        parts[#parts + 1] = "maxdiff = " .. tostring(n)
      else
        parts[#parts + 1] = "maxdiff = " .. string.format("%q", tostring(e.maxdiff))
      end
    end
    if e.num then parts[#parts + 1] = "num = " .. tostring(e.num) end
    if e.title and e.title ~= "" then
      parts[#parts + 1] = "title = " .. string.format("%q", tostring(e.title))
    end
    if #parts > 0 then
      f:write("  entry = { " .. table.concat(parts, ", ") .. " },\n")
    end
  end
  local requires = Bot.zone_requires(data)
  if #requires > 0 then
    local quoted = {}
    for i, req in ipairs(requires) do quoted[i] = string.format("%q", tostring(req)) end
    f:write("  requires = { " .. table.concat(quoted, ", ") .. " },\n")
  end
  f:write("  mode = " .. string.format("%q", data.mode == "list" and "list" or "all") .. ",\n")
  write_str_set(f, "kill", data.kill, "  ")
  write_str_set(f, "aggro", data.aggro, "  ")
  write_noattack(f, "noattack", data.noattack, data.noattack_all, "  ")
  local function write_step(step, indent)
    local parts = {}
    if step.dir then parts[#parts + 1] = "dir = " .. string.format("%q", tostring(step.dir)) end
    if step.cmd then parts[#parts + 1] = "cmd = " .. string.format("%q", tostring(step.cmd)) end
    if step.trigger then
      parts[#parts + 1] = "trigger = " .. string.format("%q", tostring(step.trigger))
    end
    if step.timeout then parts[#parts + 1] = "timeout = " .. tostring(step.timeout) end
    if step.wait then parts[#parts + 1] = "wait = " .. tostring(step.wait) end
    if step.solo then parts[#parts + 1] = "solo = true" end
    if step.room then parts[#parts + 1] = "room = " .. tostring(step.room) end
    f:write(indent .. "{ " .. table.concat(parts, ", ") .. " },\n")
  end
  f:write("  steps = {\n")
  for _, step in ipairs(data.steps) do write_step(step, "    ") end
  f:write("  },\n")
  if type(data.final_steps) == "table" and #data.final_steps > 0 then
    f:write("  final_steps = {\n")
    for _, step in ipairs(data.final_steps) do write_step(step, "    ") end
    f:write("  },\n")
  end
  f:write("}\n")
  f:close()
  return true
end

-- ===================== триггеры зоны (<зона>.trigger.lua) =====================
-- Companion-файл рядом с маршрутом: обычный Lua-модуль со списком правил.
-- Генератор маршрута (save_zone) его не читает и не пишет: ручные правки
-- переживают .бот бить / .бот режим / повторную запись зоны.
--
--   return {
--     { regex = "^...(?<num>...)...$", room = 302050,
--       body = function(matches) return "команда " .. matches.num end },
--   }
--
-- regex — PCRE как у обычного триггера Mudlet (именованные группы (?<имя>...));
-- body — функция(matches) -> команда | nil (может сама вызвать Bot.send),
--        строкой тоже можно: "return 'команда ' .. matches.num";
-- send — шаблон команды, $имя подставляется из matches[имя];
-- room — срабатывать только в этой комнате (правил можно много, у каждого свой room);
-- once — один раз за проход.
-- pause — пауза после отправленной команды, сек (по умолчанию Bot.config.waitAfterTrigger).

function Bot.trigger_path(name)
  return Bot.base_dir() .. "/zones/" .. tostring(name) .. ".trigger.lua"
end

-- сбросить кеш модуля триггеров: следующая загрузка выполнит файл заново
-- (local-переменные начнутся с начальных значений)
function Bot.reset_zone_triggers(name)
  if name and Bot.triggerModules then Bot.triggerModules[name] = nil end
end

-- список правил из companion-файла; nil — файла нет (это нормально),
-- nil, err — файл есть, но битый/не той формы (зона не стартует).
-- Кеш по тексту исходника: пока файл не менялся, возвращаем тот же список
-- правил (и те же замыкания) — так local-переменные файла сохраняют значения.
function Bot.read_zone_triggers(name)
  local path = Bot.trigger_path(name)
  local f = io.open(path, "rb")
  if not f then
    if Bot.triggerModules then Bot.triggerModules[name] = nil end
    return nil
  end
  local src = f:read("*a")
  f:close()
  local cached = Bot.triggerModules and Bot.triggerModules[name]
  if cached and cached.src == src then
    return cached.rules
  end
  local function fail(msg)
    if Bot.triggerModules then Bot.triggerModules[name] = nil end
    return nil, msg
  end
  local chunk, err = chunk_load(src, "@" .. path)
  if not chunk then return fail("триггеры: синтаксис: " .. tostring(err)) end
  local ok, list = pcall(chunk)
  if not ok then return fail("триггеры: ошибка: " .. tostring(list)) end
  if type(list) ~= "table" then
    return fail("триггеры: ожидался список правил: " .. path)
  end
  local rules = {}
  for i, rule in ipairs(list) do
    if type(rule) ~= "table" or type(rule.regex) ~= "string" or rule.regex == "" then
      return fail("триггеры: правило #" .. tostring(i) .. " без regex: " .. path)
    end
    if rule.body ~= nil and type(rule.body) ~= "function" and type(rule.body) ~= "string" then
      return fail("триггеры: правило #" .. tostring(i) ..
        ": body — функция или строка: " .. path)
    end
    rules[#rules + 1] = rule
  end
  local result = #rules > 0 and rules or nil
  if Bot.triggerModules then
    Bot.triggerModules[name] = { src = src, rules = result }
  end
  return result
end

-- только чтение файла и нормализация: без кэша и без переноса «не бить»
function Bot.read_zone(name)
  local path = Bot.zone_path(name)
  local f = io.open(path, "rb")
  if not f then return nil, "нет файла " .. path end
  local src = f:read("*a")
  f:close()
  local chunk, err = chunk_load(src, "@" .. path)
  if not chunk then return nil, "синтаксис: " .. tostring(err) end
  local ok, data = pcall(chunk)
  if not ok or type(data) ~= "table" or type(data.steps) ~= "table" then
    return nil, "битый маршрут " .. path
  end
  -- старые файлы без правил читаются как «бить всех», списки пустые
  data.mode = (data.mode == "list") and "list" or "all"
  data.kill = type(data.kill) == "table" and data.kill or {}
  data.aggro = type(data.aggro) == "table" and data.aggro or {}
  -- «не бить»: комнаты (значение — таблица имён) и имена без комнаты (true) —
  -- во всех комнатах зоны. Разделяем: data.noattack — комнаты, data.noattack_all — имена
  local noattack_rooms, noattack_all = {}, {}
  for key, value in pairs(type(data.noattack) == "table" and data.noattack or {}) do
    local room = tostring(key)
    if type(value) == "table" then
      local names = {}
      for name, on in pairs(value) do
        if on then names[tostring(name)] = true end
      end
      if next(names) then noattack_rooms[room] = names end
    elseif value then
      noattack_all[room] = true
    end
  end
  data.noattack = noattack_rooms
  data.noattack_all = noattack_all
  data.requires = Bot.zone_requires(data)
  -- финальные шаги после маршрута (например, возврат в город и путь на склад).
  -- Комнату для них не проверяем: после «сл.воз» игрок может оказаться где угодно.
  if type(data.final_steps) == "table" then
    local final = {}
    for _, step in ipairs(data.final_steps) do
      if type(step) == "table" then final[#final + 1] = step end
    end
    data.final_steps = #final > 0 and final or nil
  else
    data.final_steps = nil
  end
  -- триггеры зоны — в companion-файле <зона>.trigger.lua; маршрут их не касается.
  -- Битый companion не ломает сам маршрут (запись/правила читаются), но зона
  -- не стартует: ошибка лежит в data.triggersError и проверяется в begin_zone.
  local triggers, terr = Bot.read_zone_triggers(name)
  data.triggers = triggers
  data.triggersError = terr
  -- сложность в файле — число
  if type(data.entry) == "table" and data.entry.maxdiff ~= nil then
    local n = tonumber(data.entry.maxdiff)
    if n then data.entry.maxdiff = n end
  end
  return data
end

function Bot.load_zone(name)
  local data, err = Bot.read_zone(name)
  if not data then return nil, err end
  Bot.zones[name] = data
  Bot.invalidate_rules(name)
  return data
end

-- данные зоны в памяти: для активного прохода — сам Bot.route (он остаётся
-- жить, даже если Bot.init при перезагрузке скрипта очистил кеш Bot.zones).
function Bot.zone_mem(zone)
  zone = zone or Bot.zone
  if not zone then return nil end
  local data = Bot.zones[zone]
  if data then return data end
  if zone == Bot.zone and type(Bot.route) == "table" then
    return Bot.route
  end
  return nil
end

function Bot.zone_data(name)
  local cached = Bot.zone_mem(name)
  if cached then return cached end
  return Bot.load_zone(name)
end

-- перечитать файл зоны с диска (ручные правки применяются без reload профиля)
function Bot.reload_zone(name)
  if not name or name == "" then return nil, "не указана зона" end
  Bot.zones[name] = nil
  Bot.invalidate_rules(name)
  return Bot.load_zone(name)
end

-- каталог записанных зон: имена файлов без ".lua", по алфавиту без регистра
local function zone_shell_quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local CP1251_SPECIAL = {
  [0x80]=0x0402,[0x81]=0x0403,[0x82]=0x201A,[0x83]=0x0453,[0x84]=0x201E,
  [0x85]=0x2026,[0x86]=0x2020,[0x87]=0x2021,[0x88]=0x20AC,[0x89]=0x2030,
  [0x8A]=0x0409,[0x8B]=0x2039,[0x8C]=0x040A,[0x8D]=0x040C,[0x8E]=0x040B,
  [0x8F]=0x040F,[0x90]=0x0452,[0x91]=0x2018,[0x92]=0x2019,[0x93]=0x201C,
  [0x94]=0x201D,[0x95]=0x2022,[0x96]=0x2013,[0x97]=0x2014,[0x99]=0x2122,
  [0x9A]=0x0459,[0x9B]=0x203A,[0x9C]=0x045A,[0x9D]=0x045C,[0x9E]=0x045B,
  [0x9F]=0x045F,[0xA0]=0x00A0,[0xA1]=0x040E,[0xA2]=0x045E,[0xA3]=0x0408,
  [0xA4]=0x00A4,[0xA5]=0x0490,[0xA6]=0x00A6,[0xA7]=0x00A7,[0xA8]=0x0401,
  [0xA9]=0x00A9,[0xAA]=0x0404,[0xAB]=0x00AB,[0xAC]=0x00AC,[0xAD]=0x00AD,
  [0xAE]=0x00AE,[0xAF]=0x0407,[0xB0]=0x00B0,[0xB1]=0x00B1,[0xB2]=0x0406,
  [0xB3]=0x0456,[0xB4]=0x0491,[0xB5]=0x00B5,[0xB6]=0x00B6,[0xB7]=0x00B7,
  [0xB8]=0x0451,[0xB9]=0x2116,[0xBA]=0x0454,[0xBB]=0x00BB,[0xBC]=0x0458,
  [0xBD]=0x0405,[0xBE]=0x0455,[0xBF]=0x0457,
}

local function utf8_from_cp(cp)
  if cp < 0x80 then
    return string.char(cp)
  elseif cp < 0x800 then
    return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40)
  elseif cp < 0x10000 then
    return string.char(0xE0 + math.floor(cp / 0x1000),
      0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
  end
  return string.char(0xF0 + math.floor(cp / 0x40000),
    0x80 + math.floor(cp / 0x1000) % 0x40,
    0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
end

local function valid_utf8(s)
  local i, n = 1, #s
  while i <= n do
    local b = s:byte(i)
    if b < 0x80 then
      i = i + 1
    elseif b >= 0xC2 and b <= 0xDF then
      local b2 = s:byte(i + 1)
      if not b2 or b2 < 0x80 or b2 > 0xBF then return false end
      i = i + 2
    elseif b >= 0xE0 and b <= 0xEF then
      local b2, b3 = s:byte(i + 1, i + 2)
      if not b2 or not b3 or b2 < 0x80 or b2 > 0xBF or b3 < 0x80 or b3 > 0xBF then
        return false
      end
      if (b == 0xE0 and b2 < 0xA0) or (b == 0xED and b2 >= 0xA0) then return false end
      i = i + 3
    elseif b >= 0xF0 and b <= 0xF4 then
      local b2, b3, b4 = s:byte(i + 1, i + 3)
      if not b2 or not b3 or not b4 or b2 < 0x80 or b2 > 0xBF or
         b3 < 0x80 or b3 > 0xBF or b4 < 0x80 or b4 > 0xBF then
        return false
      end
      if (b == 0xF0 and b2 < 0x90) or (b == 0xF4 and b2 >= 0x90) then return false end
      i = i + 4
    else
      return false
    end
  end
  return true
end

-- Имя файла из Windows ANSI (CP1251) -> UTF-8. Mudlet's utf8_filenames
-- конвертирует только входные пути, а lfs.dir отдаёт имена в ANSI.
function Bot.ansi_name_to_utf8(name, codepage)
  name = tostring(name or "")
  if codepage and tonumber(codepage) ~= 1251 then return name end
  local out = {}
  for i = 1, #name do
    local b = name:byte(i)
    local cp
    if b < 0x80 then
      cp = b
    elseif b >= 0xC0 then
      cp = 0x0410 + (b - 0xC0)
    else
      cp = CP1251_SPECIAL[b] or b
    end
    out[#out + 1] = utf8_from_cp(cp)
  end
  return table.concat(out)
end

function Bot.decode_fs_name(name)
  name = tostring(name or "")
  if name == "" or valid_utf8(name) then return name end
  local cp
  if type(getWindowsCodepage) == "function" then
    local ok, val = pcall(getWindowsCodepage)
    if ok then cp = tonumber(val) end
  end
  if not cp and type(getOS) == "function" then
    local ok, osname = pcall(getOS)
    if ok and tostring(osname):lower():find("win", 1, true) then cp = 1251 end
  end
  if cp == 1251 then return Bot.ansi_name_to_utf8(name, 1251) end
  return name
end

local function zone_lfs()
  local lib = lfs
  if lib and lib.dir then return lib end
  if type(require) == "function" then
    local ok, mod = pcall(require, "lfs")
    if ok and type(mod) == "table" and mod.dir then return mod end
  end
  return nil
end

function Bot.zone_files()
  local dir = Bot.base_dir() .. "/zones"
  local names, listed = {}, false
  local lib = zone_lfs()
  if lib then
    local ok, iter, state, init = pcall(lib.dir, dir)
    if ok and iter then
      listed = pcall(function()
        for entry in iter, state, init do
          local raw = tostring(entry)
          if raw ~= "." and raw ~= ".." then
            local full = Bot.decode_fs_name(raw)
            local name = full:match("^(.+)%.lua$")
            if name and name ~= "" and not name:match("%.trigger$") then
              names[#names + 1] = name
            end
          end
        end
      end)
      if not listed then names = {} end
    end
  end
  if not listed and io.popen then
    local cmd = "ls -1 " .. zone_shell_quote(dir) .. " 2>/dev/null"
    local ok, pipe = pcall(io.popen, cmd, "r")
    if ok and pipe then
      local text = ""
      local read_ok = pcall(function() text = pipe:read("*a") or "" end)
      pipe:close()
      if read_ok then
        listed = true
        for line in tostring(text):gmatch("[^\r\n]+") do
          local full = Bot.decode_fs_name(line)
          local name = full:match("^(.+)%.lua$")
          if name and name ~= "" and not name:match("%.trigger$") then
            names[#names + 1] = name
          end
        end
      end
      if not listed then names = {} end
    end
  end
  if not listed then
    return nil, "не удалось прочитать каталог " .. dir
  end
  table.sort(names, function(a, b)
    local fa, fb = Bot.fold(a), Bot.fold(b)
    if fa == fb then return a < b end
    return fa < fb
  end)
  return names
end

-- .бот зоны: локальные файлы маршрутов, без запроса «обл»
function Bot.zones_list()
  local names, err = Bot.zone_files()
  if not names then
    Bot.warn("<red>Зоны: " .. tostring(err))
    return
  end
  if #names == 0 then
    Bot.echo("<gray>Записанных зон нет. Каталог: <reset>" .. Bot.base_dir() .. "/zones")
    Bot.echo("<gray>Начать запись: <reset>.бот запись старт «зона»")
    return
  end
  local in_circle = {}
  for _, zone in ipairs((Bot.loop and Bot.loop.list) or {}) do
    in_circle[zone] = true
  end
  Bot.echo("<green>Записанные зоны: <yellow>" .. tostring(#names) ..
    "<gray> (" .. Bot.base_dir() .. "/zones)")
  for i, name in ipairs(names) do
    local flags = {}
    if Bot.zone == name then flags[#flags + 1] = "<yellow>[идёт]" end
    if Bot.resume and Bot.resume.zone == name and Bot.zone ~= name then
      flags[#flags + 1] = "<gray>[продолжение]"
    end
    if in_circle[name] then flags[#flags + 1] = "<green>[в круге]" end
    local tail = #flags > 0 and ("  " .. table.concat(flags, " ")) or ""
    local data, readerr = Bot.read_zone(name)
    if not data then
      Bot.echo(string.format("<gray>%2d. <cyan>%s<reset> <red>не читается: %s%s",
        i, name, tostring(readerr), tail))
    else
      Bot.echo(string.format(
        "<gray>%2d. <cyan>%s<reset> <gray>— <yellow>%d<gray> шагов, режим <reset>%s" ..
        "<gray>, целей <reset>%d<gray>, агрессоров <reset>%d",
        i, name, #data.steps, data.mode == "list" and "список" or "все",
        Bot.count(data.kill), Bot.count(data.aggro)))
      Bot.echo("<gray>     вход: <reset>" .. Bot.entry_desc(data.entry) .. tail)
      local reqs = Bot.requires_desc(data)
      if reqs ~= "" then
        Bot.echo("<gray>     зависит от: <reset>" .. reqs)
      end
    end
  end
end

-- ===================== запись маршрута =====================

Bot.record = Bot.record or {
  name = nil,       -- имя записываемой зоны
  steps = {},       -- готовые шаги (подтверждённые ходы + действия/паузы)
  queue = {},       -- отправленные, но ещё не подтверждённые ходы (FIFO)
  deferred = {},    -- действия/паузы, набранные до подтверждения ходов
  drops = 0,        -- сколько ходов не подтвердилось
  mode = "all",     -- тип зоны: all | list (задаётся при старте записи)
  kill = {},        -- цели в записи (режим list)
  aggro = {},       -- агрессоры, выученные в записи
  noattack = {},    -- «не бить» по комнатам, набранное в записи
  pending = {},     -- части маршрута до текущей (авто-разделение по зонам)
  prevVnum = "",
  area = "",
  mainEntered = false,
  adjacent = nil,
  adjacentRoom = "",
  history = {},
  unresolved = 0,
  transitions = 0,
  requires = nil,
}

function Bot.record_start(name, mode)
  if Bot.running() then
    Bot.warn("<orange>Бот идёт по зоне — сначала .бот стоп")
    return
  end
  mode = Bot.fold(mode)
  Bot.record.name = name
  Bot.record.steps = {}
  Bot.record.queue = {}
  Bot.record.deferred = {}
  Bot.record.drops = 0
  Bot.record.mode = (mode == "list" or mode == "список") and "list" or "all"
  Bot.resume = nil
  Bot.record.kill = {}
  Bot.record.aggro = {}
  Bot.record.noattack = {}
  Bot.record.pending = {}
  Bot.record.prevVnum = Bot.vnum()
  Bot.record.area = Bot.room.area or ""
  Bot.record.mainEntered = false
  Bot.record.adjacent = nil
  Bot.record.adjacentRoom = ""
  Bot.record.history = {}
  Bot.record.unresolved = 0
  Bot.record.transitions = 0
  Bot.record.requires = nil
  -- клетка, на которой начинается запись = клетка прямо перед зоной
  Bot.record.entry = { vnum = Bot.vnum() }
  Bot.probe_reset()
  Bot.zoneHint = nil
  Bot.state = "record"
  Bot.echo("<green>Запись зоны начата: <cyan>" .. tostring(name) ..
    "<reset>\n<gray>Ходы — по одной команде, действия — <yellow>.триг <команда>" ..
    "<gray>, ожидание — <yellow>.пауза <сек><gray>.")
  Bot.echo("<gray>Тип зоны: <yellow>" ..
    (Bot.record.mode == "list" and "список (бить только цели; .бот бить добавляет)"
      or "все (бить всех на пути)"))
  Bot.echo("<gray>Клетка входа: <yellow>" .. tostring(Bot.record.entry.vnum) ..
    "<gray>. Жду ответ «Наличие смежных зон» (можно набрать «обл и» руками).")
  local probe = Bot.config.zoneProbe
  if probe and probe ~= "" then Bot.send(probe) end
end

-- снимок текущей записи (части маршрута пишутся на диск только по «стоп»)
function Bot.record_snapshot()
  local R = Bot.record
  return {
    name = R.name,
    steps = R.steps or {},
    mode = R.mode or "all",
    kill = R.kill or {},
    aggro = R.aggro or {},
    noattack = R.noattack or {},
    entry = R.entry,
    requires = R.requires or {},
    drops = R.drops or 0,
    transitions = R.transitions or 0,
  }
end

-- имя файла новой зоны из её названия: «Преисподняя» → «преисподняя»
function Bot.zone_name_from_title(title, num)
  local s = Bot.fold(Bot.trim(title or ""))
  s = s:gsub("[%.,;:!%?%(%)%[%]%{%}%\"']", "")
  s = s:gsub("%s+", "_"):gsub("_+", "_"):gsub("^_+", ""):gsub("_+$", "")
  if s == "" then s = "зона_" .. tostring(num or "?") end
  local used = {}
  if Bot.record and Bot.record.name then used[tostring(Bot.record.name)] = true end
  for _, part in ipairs((Bot.record and Bot.record.pending) or {}) do
    if part and part.name then used[tostring(part.name)] = true end
  end
  local base, n = s, 2
  while used[s] do
    s = base .. "_" .. tostring(n)
    n = n + 1
  end
  return s
end

-- «не бить» делим по зонам: комнаты новой зоны уходят в новую запись
function Bot.record_partition_noattack(src, new_num)
  local old_keep, new_keep = {}, {}
  for room, list in pairs(src or {}) do
    local zone = Bot.vnum_zone(room)
    if new_num and zone == new_num then
      new_keep[room] = list
    else
      old_keep[room] = list
    end
  end
  return old_keep, new_keep
end

function Bot.record_zone_changed(prev_vnum, prev_area, vnum, area)
  if vnum == "" or vnum == prev_vnum then return false end
  if prev_area ~= "" and area ~= "" then
    return Bot.fold(prev_area) ~= Bot.fold(area)
  end
  local a, b = Bot.vnum_zone(prev_vnum), Bot.vnum_zone(vnum)
  return a ~= nil and b ~= nil and a ~= b
end

function Bot.record_is_main(vnum, area, entry)
  if type(entry) ~= "table" then return false end
  local num = tonumber(entry.num)
  if num and Bot.vnum_zone(vnum) == num then return true end
  if entry.title and entry.title ~= "" and area ~= "" then
    return Bot.fold(area) == Bot.fold(entry.title)
  end
  return false
end

-- подходящая смежная зона из последнего «обл и»
function Bot.record_pick_adjacent(vnum, area, prev_vnum)
  local list = type(Bot.record.adjacent) == "table" and Bot.record.adjacent or {}
  if #list == 0 then return nil, "нет данных «обл и»" end
  if Bot.record.adjacentRoom ~= "" and
    tostring(prev_vnum) ~= tostring(Bot.record.adjacentRoom) then
    return nil, "данные «обл и» из комнаты " .. tostring(Bot.record.adjacentRoom)
  end
  local want = Bot.fold(area or "")
  local zone = Bot.vnum_zone(vnum)
  for _, e in ipairs(list) do
    if want ~= "" and Bot.fold(e.title or "") == want then return e end
  end
  for _, e in ipairs(list) do
    if zone and tonumber(e.num) == zone then return e end
  end
  for _, e in ipairs(list) do
    local title = Bot.fold(e.title or "")
    if want ~= "" and title ~= "" and
      (title:find(want, 1, true) or want:find(title, 1, true)) then
      return e
    end
  end
  if #list == 1 then return list[1] end
  return nil, "смежных зон несколько, выбрать не удалось"
end

-- команда, которой игрок перешёл в другую зону (первый шаг новой записи)
function Bot.record_transition_cmd(prev_vnum)
  prev_vnum = tostring(prev_vnum or "")
  local R = Bot.record
  local function from_step(step)
    if type(step) == "table" and step.cmd and
      tostring(step.room or "") == prev_vnum then
      return { cmd = step.cmd, step = step, room = prev_vnum }
    end
  end
  local last_step = from_step(R.steps and R.steps[#R.steps])
  local last_defer = from_step(R.deferred and R.deferred[#R.deferred])
  local step = last_step or last_defer
  local hist
  local now = Bot.now()
  for i = #(R.history or {}), 1, -1 do
    local h = R.history[i]
    if h.room == prev_vnum and (now - (tonumber(h.at) or now)) <= 10 then
      hist = h
      break
    end
  end
  if hist and step then
    -- если последним действием был тот же «войти» — не дублируем его
    if Bot.fold(hist.cmd) == Bot.fold(step.cmd) then
      return { cmd = step.cmd, step = step.step, room = prev_vnum }
    end
    return { cmd = hist.cmd, room = prev_vnum }
  end
  if hist then return { cmd = hist.cmd, room = prev_vnum } end
  return step
end

-- разделить запись: текущая часть уходит в pending, начинается новая зона
function Bot.record_split(pick, prev_vnum, vnum, area, first_item, cmd_step)
  local R = Bot.record
  local new_num = tonumber(pick.num) or Bot.vnum_zone(vnum)
  local new_name = Bot.zone_name_from_title(pick.title, new_num)
  local entry = {
    vnum = tostring(prev_vnum),
    num = pick.num,
    title = pick.title,
    maxdiff = pick.maxdiff,
  }
  if entry.maxdiff == nil then entry.maxdiff = 0 end
  if pick.via then
    entry.via, entry.via_text = pick.via, pick.via_text
  elseif pick.dir then
    entry.dir = pick.dir
  elseif first_item and first_item.dir then
    entry.dir = first_item.dir
  elseif cmd_step and cmd_step.cmd then
    local cmd = Bot.fold(cmd_step.cmd)
    if cmd:find("войти", 1, true) or cmd:find("вход", 1, true) then
      entry.via = "портал"
    end
  end
  if not Bot.entry_word(entry) then
    return false, "нет via/dir для создания области"
  end
  if not first_item and not cmd_step then
    return false, "не нашёл команду перехода"
  end

  local snapshot = Bot.record_snapshot()
  local old_noattack, new_noattack =
    Bot.record_partition_noattack(R.noattack, new_num)
  snapshot.noattack = old_noattack
  R.pending = R.pending or {}
  R.pending[#R.pending + 1] = snapshot

  -- очередь (кроме первого хода) и отложенные действия относятся уже к новой зоне
  local queue = R.queue or {}
  if not first_item and queue[1] and queue[1].dir then first_item = queue[1] end
  local rest_queue = {}
  for i = 2, #queue do rest_queue[#rest_queue + 1] = queue[i] end
  local deferred = R.deferred or {}

  local first_step
  if first_item then
    first_item.deadline = nil
    first_item.room = vnum
    first_step = first_item
  elseif cmd_step and cmd_step.step then
    local step = cmd_step.step
    for i = #(R.steps or {}), 1, -1 do
      if R.steps[i] == step then table.remove(R.steps, i) end
    end
    for i = #deferred, 1, -1 do
      if deferred[i] == step then table.remove(deferred, i) end
    end
    first_step = step
  else
    first_step = { cmd = cmd_step.cmd, room = tostring(prev_vnum) }
  end

  local old_name = R.name
  R.name = new_name
  R.steps = { first_step }
  R.queue = rest_queue
  R.deferred = deferred
  R.drops = 0
  R.kill = {}
  R.aggro = {}
  R.noattack = new_noattack
  R.entry = entry
  R.requires = old_name and old_name ~= "" and { old_name } or {}
  R.prevVnum = vnum
  R.area = area or ""
  R.mainEntered = true
  R.adjacent = nil
  R.adjacentRoom = ""
  R.history = {}
  R.unresolved = 0
  R.transitions = (R.transitions or 0) + 1
  if #R.queue == 0 then Bot.record_flush() end

  Bot.echo("<cyan>[запись]<reset> смена зоны: <yellow>[" ..
    tostring(entry.num or "?") .. "] " .. tostring(entry.title or "?") ..
    "<reset> — разделяю «" .. tostring(old_name) .. "» (" ..
    tostring(#snapshot.steps) .. " шагов) → «" .. tostring(new_name) ..
    "» (вход: " .. Bot.entry_desc(entry) .. ", зависит от " ..
    tostring(old_name) .. ")")
  return true
end

function Bot.record_stop()
  if not Bot.record.name then
    Bot.warn("Запись не ведётся")
    return
  end
  Bot.record_drain()
  local all = {}
  for _, part in ipairs(Bot.record.pending or {}) do all[#all + 1] = part end
  all[#all + 1] = Bot.record_snapshot()
  local last_i = #all
  local saved = {}
  for idx, snap in ipairs(all) do
    local name = snap.name
    if name and name ~= "" then
      local data = { steps = snap.steps or {}, mode = snap.mode or "all" }
      local old = Bot.load_zone(name)
      data.kill, data.aggro, data.noattack = {}, {}, {}
      data.noattack_all = {}
      if old then
        for k, v in pairs(old.kill or {}) do data.kill[k] = v end
        for k, v in pairs(old.aggro or {}) do data.aggro[k] = v end
        for room, list in pairs(old.noattack or {}) do
          data.noattack[room] = {}
          for k, v in pairs(list) do data.noattack[room][k] = v end
        end
        -- ручные имена без комнаты переживают перезапись маршрута
        for name, on in pairs(old.noattack_all or {}) do
          if on then data.noattack_all[name] = true end
        end
      end
      local added = { kill = 0, aggro = 0, noattack = 0 }
      for k, v in pairs(snap.kill or {}) do
        if v and not data.kill[k] then data.kill[k] = true; added.kill = added.kill + 1 end
      end
      for k, v in pairs(snap.aggro or {}) do
        if v and not Bot.name_in(data.aggro, k) and not Bot.name_in(data.kill, k) then
          data.aggro[k] = true; added.aggro = added.aggro + 1
        end
      end
      for room, list in pairs(snap.noattack or {}) do
        data.noattack[room] = data.noattack[room] or {}
        for k, v in pairs(list) do
          if v and not data.noattack[room][k] then
            data.noattack[room][k] = true; added.noattack = added.noattack + 1
          end
        end
      end
      local entry = snap.entry
      if idx == last_i and entry and
        (not Bot.entry_word(entry) or entry.maxdiff == nil) and Bot.zoneHint then
        if not Bot.entry_word(entry) then entry.dir = Bot.zoneHint.dir end
        entry.title = entry.title or Bot.zoneHint.title
      end
      if entry and not (Bot.entry_word(entry) and entry.maxdiff ~= nil) then
        Bot.warn("<orange>Вход «" .. tostring(name) ..
          "» распознан не полностью (нет направления/портала/сложности): " ..
          "«гг !обл созда» при запуске отправлен не будет.")
      end
      if entry then data.entry = entry end
      -- зависимости: сохраняем старые и добавляем новые (авто-разделение)
      local reqs, seen = {}, {}
      local function add_req(req)
        req = Bot.trim(req)
        if req ~= "" and not seen[req] then
          seen[req] = true
          reqs[#reqs + 1] = req
        end
      end
      for _, req in ipairs(Bot.zone_requires(old)) do add_req(req) end
      for _, req in ipairs(Bot.zone_requires(snap)) do add_req(req) end
      data.requires = reqs
      -- финальные действия остаются только у последней зоны
      if idx == last_i and old then data.final_steps = old.final_steps end
      -- companion-триггеры не пишутся в маршрут, но пусть остаются в кэше зоны
      if old then
        data.triggers = old.triggers
        data.triggersError = old.triggersError
      end
      if data.mode == "list" and Bot.count(data.kill) == 0 and
        Bot.count(data.aggro) == 0 then
        Bot.warn("<orange>Зона «" .. tostring(name) ..
          "» в режиме «список», но цели пусты: бот не будет драться. " ..
          "Пометьте мобов командой <yellow>.бот бить<orange> при проходе.")
      end
      local ok, err = Bot.save_zone(name, data)
      if ok then
        Bot.zones[name] = data
        Bot.invalidate_rules(name)
        saved[#saved + 1] = {
          name = name, steps = #data.steps, entry = entry,
          requires = table.concat(reqs, ", "),
        }
      else
        Bot.warn("Не смог сохранить маршрут «" .. tostring(name) .. "»: " .. tostring(err))
      end
    end
  end
  Bot.record.name = nil
  Bot.state = "idle"
  for _, one in ipairs(saved) do
    Bot.echo("<green>Запись зоны <cyan>" .. one.name ..
      "<green> сохранена: <yellow>" .. tostring(one.steps) .. "<green> шагов" ..
      (one.requires ~= "" and ("<gray>, зависит от <reset>" .. one.requires) or ""))
    Bot.echo("<gray>  вход: " .. Bot.entry_desc(one.entry) ..
      "\n<gray>  файл: " .. Bot.zone_path(one.name))
  end
  if Bot.record.drops and Bot.record.drops > 0 then
    Bot.echo("<gray>потеряно ходов: <yellow>" .. tostring(Bot.record.drops))
  end
  if (Bot.record.unresolved or 0) > 0 then
    Bot.warn("<orange>Смен зоны без авто-разделения: " .. tostring(Bot.record.unresolved) ..
      ". Наберите «обл и» в комнате перехода и перезапишите участок.")
  end
  Bot.record.steps = {}
  Bot.record.queue = {}
  Bot.record.deferred = {}
  Bot.record.pending = {}
  Bot.record.entry = nil
  Bot.record.requires = nil
  Bot.record.prevVnum = ""
  Bot.record.area = ""
  Bot.record.mainEntered = false
  Bot.record.adjacent = nil
  Bot.record.adjacentRoom = ""
  Bot.record.history = {}
  Bot.record.unresolved = 0
  Bot.record.transitions = 0
end

function Bot.record_reset()
  Bot.record.name = nil
  Bot.record.steps = {}
  Bot.record.queue = {}
  Bot.record.deferred = {}
  Bot.record.entry = nil
  Bot.record.mode = "all"
  Bot.record.kill, Bot.record.aggro, Bot.record.noattack = {}, {}, {}
  Bot.record.pending = {}
  Bot.record.prevVnum = ""
  Bot.record.area = ""
  Bot.record.mainEntered = false
  Bot.record.adjacent = nil
  Bot.record.adjacentRoom = ""
  Bot.record.history = {}
  Bot.record.unresolved = 0
  Bot.record.transitions = 0
  Bot.record.requires = nil
  Bot.probe_reset()
  Bot.zoneHint = nil
  if Bot.state == "record" then Bot.state = "idle" end
  Bot.echo("Запись маршрута сброшена")
end

-- ===================== «обл и»: смежные зоны =====================
-- При записи бот спрашивает «обл и» и разбирает ответ:
--   Наличие смежных зон:
--          На юге: [472] Королевский фрегат
--                  Сложность макс: 1, текущая: 0, прохождений: 0
-- Отсюда берётся направление входа, [номер] зоны и её макс. сложность —
-- потом это уходит в «гг !обл созда <направление> <сложность>».

Bot.dir_forms = {
  ["севере"] = "север", ["юге"] = "юг", ["востоке"] = "восток", ["западе"] = "запад",
  ["вверху"] = "вверх", ["наверху"] = "вверх", ["внизу"] = "вниз", ["под"] = "вниз",
  ["северо-востоке"] = "северо-восток", ["северо-западе"] = "северо-запад",
  ["юго-востоке"] = "юго-восток", ["юго-западе"] = "юго-запад",
}

-- «юге» → «юг», «наверху» → «вверх»
function Bot.dir_form(word)
  local w = tostring(word or ""):lower()
  if Bot.dir_forms[w] then return Bot.dir_forms[w] end
  w = w:gsub("е$", "")
  return Bot.dir_names[w] or w
end

function Bot.probe_reset()
  Bot.probe = { open = false, list = {} }
end

-- номер зоны по VNUM комнаты: 113149 -> 113, 472001 -> 472
function Bot.vnum_zone(vnum)
  local n = tonumber(tostring(vnum or ""):match("^(%d+)"))
  if not n or n < 1000 then return nil end
  return math.floor(n / 1000)
end

-- слово для «гг !обл созда»: портал (via) или направление (dir)
function Bot.entry_word(e)
  if type(e) ~= "table" then return nil end
  local word = e.via
  if word == nil or tostring(word) == "" then word = e.dir end
  if word == nil or tostring(word) == "" then return nil end
  return tostring(word)
end

-- сложность в «гг !обл созда»: +3; 0 — обычная сложность (аргумент не шлём)
function Bot.diff_arg(maxdiff)
  if maxdiff == nil then return "" end
  local s = tostring(maxdiff)
  if s == "" or tonumber(s) == 0 then return "" end
  local sign = s:sub(1, 1)
  if sign ~= "+" and sign ~= "-" then s = "+" .. s end
  return s
end

function Bot.entry_command(e, maxdiff)
  local word = Bot.entry_word(e)
  if not word then return nil end
  local cmd = "гг !обл созда " .. word
  local diff = Bot.diff_arg(maxdiff)
  if diff ~= "" then cmd = cmd .. " " .. diff end
  return cmd
end

-- удаление своего экземпляра: как создание, но «обл удалить» и без сложности
-- (см. Bot.on_zone_already)
function Bot.entry_delete_command(e)
  local word = Bot.entry_word(e)
  if not word then return nil end
  return "гг !обл удалить " .. word
end

-- зависимости зоны: проверяем, что файлы существуют, и не зависим от себя
function Bot.zone_dependency_list(name, data)
  local reqs = Bot.zone_requires(data)
  local out = {}
  for _, req in ipairs(reqs) do
    if req == name then
      return nil, "зона «" .. tostring(name) .. "» зависит от самой себя"
    end
    local dep, err = Bot.read_zone(req)
    if not dep then
      return nil, "нет файла зависимости «" .. tostring(req) .. "» (" ..
        tostring(err) .. ")"
    end
    out[#out + 1] = req
  end
  return out
end

-- true — уже на клетке входа, зависимости не нужны
function Bot.at_zone_entry(data)
  local entry = type(data) == "table" and data.entry or nil
  local vnum = entry and entry.vnum and tostring(entry.vnum) or ""
  return vnum ~= "" and Bot.vnum() == vnum
end

function Bot.requirements_missing(name, data)
  local entry = type(data) == "table" and data.entry or nil
  local vnum = entry and entry.vnum and tostring(entry.vnum) or ""
  -- уже на входе: зависимость выполнена, файлы зависимостей можно не проверять
  if Bot.at_zone_entry(data) then return {} end
  local deps, err = Bot.zone_dependency_list(name, data)
  if not deps then return nil, err end
  if #deps == 0 then return {} end
  if vnum == "" then
    Bot.warn("<gray>У зоны «" .. tostring(name) ..
      "» нет entry.vnum — зависимости не проверить, иду как есть")
    return {}
  end
  return deps
end

-- развернуть зависимости для круга: [кладба, преисподняя]
function Bot.expand_requirements(zones)
  local out, seen = {}, {}
  local function add(zone, stack, top)
    zone = Bot.trim(zone)
    if zone == "" or seen[zone] then return true end
    if stack[zone] then return false, "цикл зависимостей: " .. zone end
    local data, err = Bot.read_zone(zone)
    if not data then
      -- верхнеуровневую зону без файла оставляем как есть: круг сам сообщит
      if top then
        seen[zone] = true
        out[#out + 1] = zone
        return true
      end
      return false, "нет файла зависимости «" .. zone .. "» (" .. tostring(err) .. ")"
    end
    stack[zone] = true
    for _, req in ipairs(Bot.zone_requires(data)) do
      local ok, dep_err = add(req, stack, false)
      if not ok then return false, dep_err end
    end
    stack[zone] = nil
    if not seen[zone] then
      seen[zone] = true
      out[#out + 1] = zone
    end
    return true
  end
  for _, zone in ipairs(zones) do
    local ok, err = add(zone, {}, true)
    if not ok then return nil, err end
  end
  return out
end

-- одна запись входа: «[472] Королевский фрегат, юг, макс. сложность 1, клетка 100051»
function Bot.entry_desc(e)
  if not e then return "не зафиксирован" end
  local parts = {}
  if e.num or e.title then
    parts[#parts + 1] = "[" .. tostring(e.num or "?") .. "] " .. tostring(e.title or "?")
  end
  if e.via then
    parts[#parts + 1] = "через " .. tostring(e.via_text or e.via)
  elseif e.dir then
    parts[#parts + 1] = "направление " .. tostring(e.dir)
  end
  if e.maxdiff ~= nil then
    local n = tonumber((tostring(e.maxdiff):gsub("^%+", "")))
    if n == 0 then
      parts[#parts + 1] = "обычная сложность"
    else
      parts[#parts + 1] = "макс. сложность " .. tostring(e.maxdiff)
    end
  end
  if e.vnum and tostring(e.vnum) ~= "" then parts[#parts + 1] = "клетка " .. tostring(e.vnum) end
  return table.concat(parts, ", ")
end

-- «огненный портал» → «портал» (команда «гг !обл созда портал»)
function Bot.entry_via_from_phrase(phrase)
  local s = Bot.fold(Bot.trim(phrase or ""))
  if s:find("портал", 1, true) then return "портал" end
  local last = s:match("(%S+)$")
  return last or s
end

-- разбор строки ответа «обл и»; true — строка наша (в блок комнаты её не пускаем)
function Bot.zone_probe_line(line)
  line = tostring(line or "")
  if line:find("^Наличие смежных зон") then
    Bot.probe = { open = true, list = {} }
    return true
  end
  if not (Bot.probe and Bot.probe.open) then return false end

  local dir_word, num, title = line:match("^%s*На%s+(%S+):%s*%[(%d+)%]%s*(.+)$")
  if dir_word then
    Bot.probe.list[#Bot.probe.list + 1] = {
      dir = Bot.dir_form(dir_word),
      num = tonumber(num),
      title = Bot.trim(title),
    }
    return true
  end

  -- смежная зона через портал/дверь: «Через огненный портал: [134] Преисподняя»
  local via_text, via_num, via_title = line:match("^%s*Через%s+(.-):%s*%[(%d+)%]%s*(.+)$")
  if via_text then
    Bot.probe.list[#Bot.probe.list + 1] = {
      via = Bot.entry_via_from_phrase(via_text),
      via_text = Bot.trim(via_text),
      num = tonumber(via_num),
      title = Bot.trim(via_title),
    }
    return true
  end

  local diff = line:match("^%s*Сложность макс:%s*(%d+)")
  if diff then
    local last = Bot.probe.list[#Bot.probe.list]
    if last then last.maxdiff = tonumber(diff) end
    return true
  end

  -- блок кончился: пустая строка или посторонний текст
  Bot.probe.open = false
  Bot.probe_apply()
  return Bot.trim(line) == ""
end

-- выбрать зону из ответа и запомнить её как вход в записываемую зону
function Bot.probe_apply()
  local list = Bot.probe and Bot.probe.list or {}
  if #list == 0 then return end
  if not (Bot.record and Bot.record.name) then return end

  -- список смежных зон нужен и на границе: по нему потом создаётся область
  Bot.record.adjacent = list
  Bot.record.adjacentRoom = Bot.vnum()

  local entry = Bot.record.entry or {}
  local steps = Bot.record.steps or {}
  local at_start = #steps == 0 or
    (entry.vnum and tostring(entry.vnum) ~= "" and
      Bot.vnum() == tostring(entry.vnum))
  if not at_start or (Bot.entry_word(entry) and entry.maxdiff ~= nil) then
    -- основной вход уже известен или это ответ на границе: только запоминаем смежные
    local names = {}
    for _, e in ipairs(list) do
      local how = e.via and ("через " .. tostring(e.via_text or e.via))
        or ("на " .. tostring(e.dir))
      names[#names + 1] = how .. " — " .. tostring(e.title)
    end
    Bot.echo("<gray>[запись] смежные зоны: <reset>" .. table.concat(names, "; "))
    return
  end

  local pick
  local want = Bot.fold(Bot.record.name or "")
  if want ~= "" then
    for _, e in ipairs(list) do
      local title = Bot.fold(e.title or "")
      if title:find(want, 1, true) or want:find(title, 1, true) then pick = e break end
    end
  end
  if not pick then
    pick = list[1]
    if #list > 1 then
      local names = {}
      for _, e in ipairs(list) do
        names[#names + 1] = (e.via and tostring(e.via_text or e.via) or tostring(e.dir)) ..
          " — " .. tostring(e.title)
      end
      Bot.warn("<orange>Смежных зон несколько, беру первую: " ..
        tostring(pick.title) .. " <gray>(" .. table.concat(names, "; ") .. ")")
    end
  end

  entry.vnum = entry.vnum or Bot.vnum()
  if pick.via then
    entry.via, entry.via_text, entry.dir = pick.via, pick.via_text, nil
  else
    entry.via, entry.via_text, entry.dir = nil, nil, pick.dir
  end
  entry.maxdiff = pick.maxdiff
  entry.num = pick.num
  entry.title = pick.title
  Bot.record.entry = entry
  if entry.title and Bot.room.area and
    Bot.fold(Bot.room.area) == Bot.fold(entry.title) then
    Bot.record.mainEntered = true
  elseif entry.num and Bot.vnum_zone(Bot.vnum()) == tonumber(entry.num) then
    Bot.record.mainEntered = true
  end
  Bot.echo("<gray>[запись] вход в зону: <yellow>" .. Bot.entry_desc(entry))
end

-- ===================== «обл»: экземпляры зон и таймеры репопа =====================
-- Ответ:
--   Ваши экземпляры зон:
--    Статус  Номер  Название    Лидер      Репоп  Таймер
--    активен  138   Муравейник  Игрок        60   1 минута 29 секунд
--    активен  466   Хельхейм    Другой      180   удалите вручную
-- Если зоны в списке нет — её можно создавать/заходить.

function Bot.instance_key(name)
  local s = Bot.fold(name or "")
  s = s:gsub("_", " "):gsub("%s+", " ")
  return Bot.trim(s)
end

-- «1 минута 29 секунд» → 89; «удалите вручную» → nil, true
function Bot.parse_instance_timer(text)
  local s = Bot.fold(text or "")
  if s:find("вручную", 1, true) or s:find("удал", 1, true) then
    return nil, true
  end
  local h = tonumber(s:match("(%d+)%s*час"))
  local m = tonumber(s:match("(%d+)%s*минут"))
  local sec = tonumber(s:match("(%d+)%s*секунд"))
  if not (h or m or sec) then return nil, false end
  return (h or 0) * 3600 + (m or 0) * 60 + (sec or 0), false
end

function Bot.secs_desc(sec)
  sec = math.max(0, math.floor(tonumber(sec) or 0))
  local m = math.floor(sec / 60)
  local s = sec % 60
  if m > 0 then return tostring(m) .. "м " .. tostring(s) .. "с" end
  return tostring(s) .. "с"
end

function Bot.instance_probe_reset()
  Bot.instance_probe = { open = false, ignore = false, cols = nil, rows = 0 }
end

-- разбор строки ответа «обл»; true — строка наша (в блок комнаты её не пускаем)
function Bot.instance_probe_line(line)
  local s = Bot.trim(line or "")
  local P = Bot.instance_probe or {}
  Bot.instance_probe = P

  if P.ignore then
    if s == "" then P.ignore = false end
    return true
  end

  if s:find("^Ваши экземпляры зон") then
    P.open = true
    P.ignore = false
    P.cols = nil
    P.rows = 0
    Bot.instances = {}
    return true
  end
  if not P.open then return false end

  if s:find("^У вас нет экземпляр") or s:find("^Нет экземпляр") then
    Bot.instances = {}
    P.open = false
    Bot.on_instances_ready()
    return true
  end

  if s:find("^Статус") and s:find("Номер", 1, true) and s:find("Название", 1, true) then
    local function pos(word) return line:find(word, 1, true) end
    local cols = {
      status = pos("Статус"), num = pos("Номер"), name = pos("Название"),
      leader = pos("Лидер"), repop = pos("Репоп"), timer = pos("Таймер"),
    }
    if cols.status and cols.num and cols.name then P.cols = cols end
    return true
  end

  if s:find("^Использование:") then
    P.open = false
    P.ignore = true
    Bot.on_instances_ready()
    return true
  end

  if s == "" then
    if P.rows > 0 or P.cols then
      P.open = false
      Bot.on_instances_ready()
    end
    return true
  end

  local status, num, rest = s:match("^(%S+)%s+(%d+)%s+(.+)$")
  if not status then
    P.open = false
    Bot.on_instances_ready()
    return false
  end

  local inst = { status = status, num = tonumber(num) }
  -- Поля разделены 2+ пробелами: имя может быть из нескольких слов с одним
  -- пробелом («Башня магов»), а лидер — одним словом.
  local name, leader, repop, timer = rest:match("^(.-)%s%s+(%S+)%s+(%d+)%s+(.+)$")
  if name then
    inst.name, inst.leader = name, leader
    inst.repop_text, inst.timer_text = repop, timer
  elseif P.cols then
    local function slice(from, to)
      if not from then return "" end
      return Bot.trim(line:sub(from, (to and (to - 1)) or #line))
    end
    inst.name = slice(P.cols.name, P.cols.leader)
    inst.leader = slice(P.cols.leader, P.cols.repop)
    inst.repop_text = slice(P.cols.repop, P.cols.timer)
    inst.timer_text = slice(P.cols.timer)
  end
  inst.repop = tonumber(inst.repop_text)
  inst.seconds, inst.manual = Bot.parse_instance_timer(inst.timer_text)
  if inst.name and inst.name ~= "" then
    Bot.instances[Bot.instance_key(inst.name)] = inst
    P.rows = P.rows + 1
  end
  return true
end

-- экземпляр для зоны: по имени, по entry.title, затем по вхождению
function Bot.instance_for(zone)
  if not zone or zone == "" then return nil end
  local key = Bot.instance_key(zone)
  local inst = Bot.instances[key]
  if inst then return inst end
  local data = Bot.zone_mem(zone)
  local title = data and data.entry and data.entry.title
  if title then
    inst = Bot.instances[Bot.instance_key(title)]
    if inst then return inst end
  end
  for k, value in pairs(Bot.instances) do
    if k:find(key, 1, true) or key:find(k, 1, true) then return value end
  end
  return nil
end

-- печать разобранного списка
function Bot.show_instances()
  if next(Bot.instances) == nil then
    Bot.echo("<gray>Экземпляров зон нет — все зоны свободны")
    return
  end
  Bot.echo("<green>Экземпляры зон:")
  local keys = {}
  for key in pairs(Bot.instances) do keys[#keys + 1] = key end
  table.sort(keys)
  for _, key in ipairs(keys) do
    local i = Bot.instances[key]
    local timer
    if i.manual then
      timer = "<orange>удалите вручную"
    elseif i.seconds then
      timer = "осталось " .. Bot.secs_desc(i.seconds)
    else
      timer = tostring(i.timer_text or "?")
    end
    Bot.echo(string.format(
      "<gray>  %s <yellow>[%s]<reset> %s<gray> — лидер %s, репоп %s мин, %s",
      tostring(i.status or "?"), tostring(i.num or "?"), tostring(i.name or "?"),
      tostring(i.leader or "?"), tostring(i.repop or "?"), timer))
  end
end

-- блок «обл» закончился: обновить данные и выполнить запрос
function Bot.on_instances_ready()
  Bot.instancesAt = Bot.now()
  local mode = Bot.instanceQuery
  Bot.instanceQuery = nil
  if mode == "show" then
    Bot.show_instances()
  elseif mode == "circle" then
    if Bot.circle_step then Bot.circle_step() end
  elseif mode == "circle_info" then
    if Bot.circle_info then Bot.circle_info() end
  end
end

-- запрос «обл» под конкретную задачу (show / circle / circle_info)
function Bot.instance_query(mode)
  Bot.instanceQuery = mode
  Bot.instance_probe_reset()
  Bot.send("обл")
  local wait = Bot.config.instanceWait or 5
  Bot.later(wait, "обл", function()
    if Bot.instanceQuery ~= mode then return end
    Bot.instanceQuery = nil
    Bot.warn("<orange>Нет ответа на «обл» — использую сохранённые данные")
    if mode == "show" then
      Bot.show_instances()
    elseif mode == "circle" then
      if Bot.circle_fallback then Bot.circle_fallback() end
    elseif mode == "circle_info" then
      if Bot.circle_info then Bot.circle_info() end
    end
  end)
end

-- ход отправлен: ставим в очередь на подтверждение VNUM (очередь, а не один pending:
-- быстрый ввод и спидвок не теряют шаги)
function Bot.record_move(dir)
  Bot.record_expire()
  local item = { dir = dir, deadline = Bot.now() + (Bot.config.waitAfterMove or 3) }
  Bot.record.queue[#Bot.record.queue + 1] = item
  Bot.dbg("[record] ход в очередь: " .. tostring(dir) ..
    " (" .. tostring(#Bot.record.queue) .. ")")
end

-- общий путь для действий и пауз: если есть неподтверждённые ходы, шаг откладывается
function Bot.record_push(step)
  if #Bot.record.queue > 0 then
    Bot.record.deferred[#Bot.record.deferred + 1] = step
    return false
  end
  step.room = step.room or Bot.vnum()
  Bot.record.steps[#Bot.record.steps + 1] = step
  return true
end

-- отложенные шаги получают комнату, когда все ходы подтверждены
function Bot.record_flush()
  if #Bot.record.queue > 0 or #Bot.record.deferred == 0 then return end
  local room = Bot.vnum()
  for _, step in ipairs(Bot.record.deferred) do
    step.room = step.room or room
    Bot.record.steps[#Bot.record.steps + 1] = step
  end
  Bot.record.deferred = {}
  Bot.dbg("[record] отложенные шаги добавлены, комната " .. tostring(room))
end

-- действие записано: выполняется в текущей комнате
function Bot.record_action(cmd)
  Bot.record_expire()
  cmd = Bot.trim(cmd)
  if cmd == "" then return end
  local now_room = Bot.record_push({ cmd = cmd })
  Bot.echo("<cyan>[запись]<reset> действие " ..
    (now_room and ("в комнате <yellow>" .. tostring(Bot.vnum())) or
      "(<gray>после подтверждения хода<reset>)") .. ": " .. cmd)
end

-- пауза записана: шаг { wait = сек } в маршруте
function Bot.record_wait(sec)
  Bot.record_expire()
  sec = tonumber((tostring(sec or ""):gsub(",", ".")))
  if not sec or sec <= 0 then
    Bot.warn("<orange>Формат: <yellow>.пауза <сек><orange>, например .пауза 3")
    return
  end
  local now_room = Bot.record_push({ wait = sec })
  Bot.echo("<cyan>[запись]<reset> пауза <yellow>" .. tostring(sec) .. "с<reset> " ..
    (now_room and ("в комнате " .. tostring(Bot.vnum())) or "(после подтверждения хода)"))
end

-- шаг .соло: дальше игрок идёт один, группа остаётся в этой комнате
function Bot.record_solo()
  Bot.record_expire()
  local now_room = Bot.record_push({ solo = true })
  Bot.echo("<cyan>[запись]<reset> дальше один (группа остаётся, призыв отключён) " ..
    (now_room and ("в комнате " .. tostring(Bot.vnum())) or "(после подтверждения хода)"))
end

-- ожидание сообщения записано: шаг { trigger = "..." } в маршруте
function Bot.record_trigger(text)
  Bot.record_expire()
  text = Bot.trim(text)
  if text == "" then
    Bot.warn("<orange>Формат: <yellow>.ждать <текст сообщения><orange>, например .ждать мост опустился")
    return
  end
  local now_room = Bot.record_push({ trigger = text })
  Bot.echo("<cyan>[запись]<reset> ждать сообщение <yellow>\"" .. text .. "\"<reset> " ..
    (now_room and ("в комнате " .. tostring(Bot.vnum())) or "(после подтверждения хода)"))
end

-- подтверждение хода по MSDP (событие msdp.ROOM): строго FIFO + авто-разделение
function Bot.record.on_room(vnum)
  if Bot.state ~= "record" then return end
  vnum = tostring(vnum or "")
  if vnum == "" then return end
  local R = Bot.record
  local prev = tostring(R.prevVnum or "")
  local prev_area = R.area or ""
  local area = Bot.room.area or ""
  local changed = Bot.record_zone_changed(prev, prev_area, vnum, area)
  local dest_main = changed and Bot.record_is_main(vnum, area, R.entry)

  -- первый вход в основную зону: не разделяем
  if changed and not R.mainEntered and dest_main then
    R.mainEntered = true
    R.adjacent = nil
    R.adjacentRoom = ""
  elseif changed and R.mainEntered and not dest_main then
    -- следующая зона: пробуем отделить её в свой файл
    local pick, pick_err = Bot.record_pick_adjacent(vnum, area, prev)
    if pick then
      local queue = R.queue or {}
      local first_item = queue[1]
      local cmd_step = nil
      if not first_item then cmd_step = Bot.record_transition_cmd(prev) end
      local ok, split_err = Bot.record_split(pick, prev, vnum, area, first_item, cmd_step)
      if ok then
        if Bot.panelUpdate then Bot.panelUpdate() end
        return
      end
      R.unresolved = (R.unresolved or 0) + 1
      Bot.warn("<orange>Смена зоны «" .. tostring(area) .. "»: " ..
        tostring(split_err) .. " — не разделяю")
    else
      R.unresolved = (R.unresolved or 0) + 1
      Bot.warn("<orange>Смена зоны «" .. tostring(area) .. "»: " ..
        tostring(pick_err) .. " — не разделяю, область создаваться не будет")
    end
  end

  local queue = R.queue or {}
  R.queue = queue
  if #queue > 0 then
    local item = table.remove(queue, 1)
    item.deadline = nil
    item.retries = nil
    item.room = vnum
    R.steps = R.steps or {}
    R.steps[#R.steps + 1] = item
    Bot.dbg("[record] " .. tostring(item.dir) .. " -> " .. tostring(vnum) ..
      " (шагов: " .. tostring(#R.steps) ..
      ", в очереди: " .. tostring(#queue) .. ")")
    if #queue == 0 then Bot.record_flush() end
  elseif changed and vnum ~= prev then
    -- не-направленный переход («войти»): команда должна стать шагом
    local cmd_step = Bot.record_transition_cmd(prev)
    if cmd_step then
      if not cmd_step.step then
        R.steps = R.steps or {}
        R.steps[#R.steps + 1] = { cmd = cmd_step.cmd, room = prev }
      end
    else
      R.unresolved = (R.unresolved or 0) + 1
      Bot.warn("<orange>Смена зоны «" .. tostring(area) .. "»: не нашёл команду перехода")
    end
  end

  R.prevVnum = vnum
  R.area = area
  if Bot.panelUpdate then Bot.panelUpdate() end
end

-- истёкшие ходы выбрасываем; если очередь опустела — фиксируем отложенные шаги
function Bot.record_expire()
  local queue = Bot.record.queue
  local now = Bot.now()
  while queue[1] and now >= (queue[1].deadline or 0) do
    local item = table.remove(queue, 1)
    Bot.warn("<orange>Ход «" .. tostring(item.dir) .. "» не подтвердился — не записан")
    Bot.record.drops = Bot.record.drops + 1
  end
  if #queue == 0 then Bot.record_flush() end
end

-- принудительно закрыть запись: всё неподтверждённое выбрасываем, отложенное фиксируем
function Bot.record_drain()
  local queue = Bot.record.queue
  while #queue > 0 do
    local item = table.remove(queue, 1)
    Bot.warn("<orange>Ход «" .. tostring(item.dir) .. "» не подтвердился — не записан")
    Bot.record.drops = Bot.record.drops + 1
  end
  Bot.record_flush()
end

-- ход отклонён сервером ("Вы не можете идти…"): выбрасываем первый
-- неподтверждённый ход — сервер обрабатывает очередь FIFO, отказ относится к её
-- голове, а не к последнему набранному ходу (иначе терялся бы валидный хвост)
function Bot.record_drop_last(dir)
  local queue = Bot.record.queue
  if #queue == 0 then return false end
  local item = table.remove(queue, 1)
  Bot.warn("<orange>Ход «" .. tostring(dir or item.dir) ..
    "» отклонён сервером — не записан")
  Bot.record.drops = Bot.record.drops + 1
  if #queue == 0 then Bot.record_flush() end
  return true
end

-- Дверь на записи: ход НЕ выбрасываем. Профильный триггер (он и отпирает, и
-- открывает по переменной dir) откроет дверь, бот повторит ход, а подтверждение
-- по VNUM запишет шаг. Повторяем только голову FIFO и не больше doorRetryLimit раз.
function Bot.record_retry(kind, door)
  local queue = Bot.record.queue
  local item = queue[1]
  if not item or not item.dir then return false end
  local dir = item.dir
  local limit = tonumber(Bot.config.doorRetryLimit) or 5
  item.retries = (item.retries or 0) + 1
  if item.retries > limit then
    Bot.warn("<orange>[запись] дверь «" .. tostring(door or "?") ..
      "» не открылась за " .. tostring(limit) .. " повторов — ход «" ..
      tostring(dir) .. "» не записан")
    return Bot.record_drop_last(dir)
  end
  item.deadline = Bot.now() + (Bot.config.waitAfterMove or 3)
  Bot.warn("<cyan>[запись]<reset> " ..
    (kind == "заперто" and "дверь заперта" or "дверь закрыта") ..
    " («" .. tostring(door or "?") .. "») — повторяю ход «" .. dir ..
    "» (" .. tostring(item.retries) .. "/" .. tostring(limit) .. ")")
  Bot.later(Bot.config.doorRetryDelay or 0.4, "повтор записи", function()
    if Bot.state ~= "record" then return end
    if Bot.record.queue[1] ~= item then return end
    -- sysDataSendRequest от повтора не должен добавить второй ход в очередь
    item.retry = true
    Bot.send(dir)
    item.retry = nil
  end)
  return true
end

-- служебные команды не могут быть «переходом в другую зону»
Bot.record_noise_cmds = {
  "look", "осмотр", "kill", "бой", "встат", "встать", "пом",
  "отдых", "сесть", "спать", "пить", "есть", "перевяз",
}

function Bot.record_is_noise(cmd)
  local s = Bot.fold(Bot.trim(cmd))
  if s == "" then return true end
  if s:sub(1, 1) == "." then return true end
  if s:find("^гг%s+!?обл") or s:find("^обл") then return true end
  if s:sub(1, 1) == "\"" or s:sub(1, 1) == "'" then return true end
  for _, word in ipairs(Bot.record_noise_cmds) do
    if s == word or s:sub(1, #word + 1) == word .. " " then return true end
  end
  return false
end

-- перехват реально ушедших команд (событие sysDataSendRequest)
function Bot.record_on_send(cmd)
  Bot.lastSent = tostring(cmd or "")
  if Bot.state ~= "record" then return end
  local text = Bot.trim(cmd)
  local dir = Bot.dir_of(text)
  if not dir then
    -- не-направленные команды нужны для перехода «войти» на границе зоны
    if not Bot.record_is_noise(text) then
      local R = Bot.record
      R.history = R.history or {}
      R.history[#R.history + 1] = { cmd = text, room = Bot.vnum(), at = Bot.now() }
      if #R.history > 20 then table.remove(R.history, 1) end
    end
    return
  end
  local first = Bot.record.queue[1]
  if first and first.retry and first.dir == dir then
    Bot.dbg("[record] повтор хода после двери — второй записи не нужно")
    return
  end
  Bot.record_move(dir)
end

-- ===================== управление прохождением =====================

Bot.queue = Bot.queue or {}         -- очередь зон после текущей
Bot.stats = Bot.stats or nil        -- статистика текущего прогона
Bot.entry = Bot.entry or nil        -- вход в текущую зону: { vnum, dir, maxdiff, num, title }
Bot.requiresTried = Bot.requiresTried or {}  -- защита от повторной зависимости
Bot.depPending = Bot.depPending or false     -- в очереди цепочка зависимостей
Bot.resume = Bot.resume or nil      -- точка остановки: { zone, entry, i } для .бот продолжить
Bot.entryTarget = Bot.entryTarget or nil
Bot.loop = Bot.loop or { list = {}, idx = 0, deleteAt = {}, diff = {} }
Bot.loop.deleteAt = Bot.loop.deleteAt or {}
Bot.loop.diff = Bot.loop.diff or {}
Bot.circleDelete = nil

function Bot.copy_list(t)
  local r = {}
  for i = 1, #t do r[i] = t[i] end
  return r
end

-- «зона+N»: явная сложность на старте (без пробела); «зона» без суффикса — авто-перебор
local function parse_start_token(tok)
  tok = tostring(tok or "")
  local zone, diff = tok:match("^(.-)%+(%d+)$")
  if zone and zone ~= "" then return zone, tonumber(diff) end
  return tok, nil
end

-- общий разбор токенов зон для .бот старт и .бот круг:
-- возвращает массив { zone, diff } и карту zone -> diff (только явные +N)
local function parse_zone_tokens(tokens)
  local items, wanted = {}, {}
  for _, tok in ipairs(tokens or {}) do
    local zone, diff = parse_start_token(tok)
    if zone ~= "" then
      items[#items + 1] = { zone = zone, diff = diff }
      if diff ~= nil then wanted[zone] = diff end
    end
  end
  return items, wanted
end

local function push_zone_diff(zone, diff)
  Bot.zoneDiff = Bot.zoneDiff or {}
  local list = Bot.zoneDiff[zone]
  if not list then
    list = {}
    Bot.zoneDiff[zone] = list
  end
  list[#list + 1] = { diff = diff }
end

local function take_zone_diff(zone)
  local map = Bot.zoneDiff
  local list = map and map[zone]
  if not list or #list == 0 then return nil end
  local entry = table.remove(list, 1)
  if #list == 0 then map[zone] = nil end
  return entry and entry.diff or nil
end

function Bot.start(names)
  if Bot.state == "record" then
    Bot.warn("Идёт запись — сначала <yellow>.бот запись стоп")
    return
  end
  if type(names) == "string" then names = Bot.split(names) end
  if not names or #names == 0 then
    Bot.warn("Укажите зону: <yellow>.бот старт «зона»[+сложность]")
    return
  end
  local items = parse_zone_tokens(names)
  if #items == 0 then
    Bot.warn("Укажите зону: <yellow>.бот старт «зона»[+сложность]")
    return
  end
  if Bot.running() then
    for _, item in ipairs(items) do
      Bot.queue[#Bot.queue + 1] = item.zone
      push_zone_diff(item.zone, item.diff)
      local what = item.zone
      if item.diff ~= nil then
        what = what .. (item.diff == 0 and " (обычная)" or (" (+" .. tostring(item.diff) .. ")"))
      end
      Bot.echo("В очередь добавлена зона <cyan>" .. what)
    end
    return
  end
  Bot.queue, Bot.zoneDiff = {}, {}
  for _, item in ipairs(items) do
    Bot.queue[#Bot.queue + 1] = item.zone
    push_zone_diff(item.zone, item.diff)
  end
  Bot.resume = nil
  Bot.requiresTried = {}
  Bot.depPending = false
  Bot.begin_zone(table.remove(Bot.queue, 1))
end

function Bot.begin_zone(name)
  Bot.entryStartDiff = nil
  -- всегда читаем актуальный файл: зону могли поправить руками
  local data, err = Bot.reload_zone(name)
  if not data then
    Bot.warn("Зона «" .. tostring(name) .. "»: " .. tostring(err))
    return Bot.next_zone()
  end
  if data.triggersError then
    Bot.warn("Триггеры зоны «" .. tostring(name) .. "»: " .. tostring(data.triggersError))
    return Bot.next_zone()
  end
  if #data.steps == 0 then
    Bot.warn("Маршрут зоны «" .. tostring(name) .. "» пуст")
    return Bot.next_zone()
  end

  -- зависимости: без кладбы до портала преисподней не добраться
  local missing, dep_err = Bot.requirements_missing(name, data)
  if dep_err then
    return Bot.fail(dep_err)
  end
  if missing and #missing > 0 then
    if Bot.requiresTried[name] then
      local e = data.entry
      return Bot.fail("после зависимостей «" .. table.concat(missing, ", ") ..
        "» мы не на входе «" .. tostring(name) .. "» (ждали " ..
        tostring(e and e.vnum or "?") .. ", сейчас " .. tostring(Bot.vnum()) ..
        "); проверьте, что маршрут зависимости заканчивается на этой клетке")
    end
    Bot.requiresTried[name] = true
    -- убрать возможные дубли зависимостей из очереди
    local drop = {}
    for _, req in ipairs(missing) do drop[req] = true end
    local kept = {}
    for _, zone in ipairs(Bot.queue) do
      if not drop[zone] then kept[#kept + 1] = zone end
    end
    Bot.queue = kept
    table.insert(Bot.queue, 1, name)
    for i = #missing, 1, -1 do table.insert(Bot.queue, 1, missing[i]) end
    Bot.depPending = true
    Bot.echo("<gray>Для «" .. tostring(name) .. "» сначала проходим: <cyan>" ..
      table.concat(missing, ", "))
    return Bot.next_zone()
  end
  Bot.requiresTried[name] = nil
  Bot.entryStartDiff = take_zone_diff(name)
  -- новый проход начинается без причины прошлой остановки (иначе она попадёт
  -- в stats.csv успешной зоны)
  Bot.lastFail = ""
  -- отдых от прошлого прохода не должен сработать таймаутом уже в новом
  Bot.rest.active = false
  Bot.rest.started = 0

  -- данные «обл» до старта зоны больше не актуальны: после прохода спросим заново
  Bot.instancesAt = 0
  Bot.circleDelete = nil
  Bot.zone = name
  Bot.route = data
  Bot.i = 1
  Bot.expect = nil
  Bot.deadline = 0
  Bot.waitUntil = 0
  Bot.paused = false
  Bot.doorAttempts = 0
  Bot.lookPending = nil
  Bot.set_room_fight(false)
  Bot.fightNoiseAt = 0
  Bot.recover = { step = 0, count = 0, fails = 0, queue = nil }
  Bot.stats = { zone = name, t0 = Bot.now(), money0 = Bot.money_now(),
    exp0 = Bot.exp_now(), kills = 0 }

  Bot.echo("<green>Бот включён: зона <cyan>" .. name .. "<reset> (" ..
    tostring(#data.steps) .. " шагов)")

  -- вход в зону: клетка перед ней + направление и макс. сложность для «гг !обл созда».
  local entry = data.entry
  Bot.entry = entry
  Bot.entryDone = false
  Bot.entryRetry = nil
  Bot.entryDeadline = 0
  local cur = Bot.vnum()
  if entry and entry.vnum and tostring(entry.vnum) ~= cur then
    local on_map = getRoomIDbyHash and getRoomIDbyHash(tostring(entry.vnum)) or -1
    if not (on_map and on_map > 0) then
      Bot.warn("<orange>Клетка входа " .. tostring(entry.vnum) ..
        " не на карте — иду с текущей позиции")
    elseif type(sow) == "table" and sow.MudMapper and sow.MudMapper.goto_vnum then
      Bot.state = "transit"
      Bot.entryTarget = tostring(entry.vnum)
      Bot.deadline = Bot.now() + 300
      Bot.transitReruns = 0
      Bot.transitRerunAt = 0
      Bot.transitBlock = nil
      Bot.transitAttackPending = nil
      Bot.transitFightRoom = nil
      Bot.transitFightCount = 0
      Bot.transitFightAt = 0
      sow.MudMapper.goto_vnum(tonumber(entry.vnum) or entry.vnum, "куп 2")
      Bot.echo("<green>Бегу к клетке входа <cyan>" .. tostring(entry.vnum) ..
        "<green> (MudMapper, куп 2)")
      if Bot.panelUpdate then Bot.panelUpdate() end
      return
    else
      Bot.warn("<orange>MudMapper недоступен — иду с текущей позиции")
    end
  end
  Bot.entry_begin()
end

-- Бег к клетке входа во время transit. Повторный вызов (например, после боя)
-- догоняет маршрут, если аггро прервал спидвок: в бою сервер не двигает
-- («Не получится! Вы сражаетесь за свою жизнь!»), и первая пачка команд
-- MudMapper.goto_vnum теряется. Пересчитываем путь из текущей комнаты.
-- reason — метка для лога; при reason cooldown не соблюдается (бой — не спам).
function Bot.transit_run(reason)
  if Bot.state ~= "transit" then return false end
  if Bot.paused or Bot.in_battle() then return false end
  local target = Bot.entryTarget
  if not target then return false end
  if tostring(Bot.vnum()) == tostring(target) then
    Bot.entry_begin()
    return true
  end
  local mapper = type(sow) == "table" and sow.MudMapper or nil
  if not (mapper and mapper.goto_vnum) then return false end
  -- защита от частых повторов; «после боя» ждёт лишь минимальный зазор, чтобы
  -- не задвоить бег, если тик уже пересчитал путь за мгновение до этого
  local cd = tonumber(Bot.config.transitRerunCooldown) or 2
  local gap = reason and math.min(cd, 0.6) or cd
  if (Bot.transitRerunAt or 0) + gap > Bot.now() then
    return false
  end
  local limit = tonumber(Bot.config.transitRetryLimit) or 30
  if (Bot.transitReruns or 0) >= limit then
    return Bot.fail("не добежал до клетки входа (повторов: " ..
      tostring(Bot.transitReruns) .. ")")
  end
  Bot.transitReruns = (Bot.transitReruns or 0) + 1
  Bot.transitRerunAt = Bot.now()
  Bot.transitBlock = nil
  Bot.transitAttackPending = nil
  Bot.deadline = Bot.now() + 300   -- бой не должен «съедать» окно 300 с
  Bot.lookPending = nil
  mapper.goto_vnum(tonumber(target) or target, "куп 2")
  Bot.warn("<orange>Снова бегу к клетке входа " .. tostring(target) ..
    (reason and (" (" .. tostring(reason) .. ")") or ""))
  if Bot.panelUpdate then Bot.panelUpdate() end
  return true
end

-- transit-бой: не пускающий моб — бьём его (удар профиля), затем пробуем снова идти.
-- Моб может умереть с одного удара и не завязать боя, поэтому здесь цикл
-- «удар → пауза combatGrace → снова бег к входу»: путь свободен — едем, снова
-- «не пускает» — приходит новая строка и бьём опять (в т.ч. следующего моба).
-- true — ударили/ждём, false — бить нечего, надо бежать заново.
function Bot.transit_fight()
  if Bot.state ~= "transit" or Bot.paused then return true end
  if Bot.in_battle() then return true end
  if not Bot.transitBlock then return false end

  local room = tostring(Bot.vnum())
  if Bot.transitFightRoom ~= room then
    Bot.transitFightRoom = room
    Bot.transitFightCount = 0
  end

  -- троттлинг: не чаще раза в combatGrace (даём удару долететь)
  local grace = tonumber(Bot.config.combatGrace) or 2
  if (Bot.transitFightAt or 0) + grace > Bot.now() then return true end

  -- фаза «удар»: заблокировали — бьём первого моба в комнате (он и преграждает)
  if Bot.transitAttackPending then
    local C = Bot.combat
    local targets = (C and C.attackable and C.attackable()) or {}
    local target = targets[1]
    if target then
      local limit = tonumber(Bot.config.transitFightLimit) or 6
      if (Bot.transitFightCount or 0) >= limit then
        Bot.fail("моб не пускает пройти, убить не удалось")
        return true
      end
      Bot.transitFightCount = (Bot.transitFightCount or 0) + 1
      Bot.transitFightAt = Bot.now()
      Bot.transitAttackPending = false
      local ok = C.attack(target)
      if ok then
        Bot.warn("<orange>Не пускают пройти — атакую")
      end
      return true
    end
    -- целей в комнате нет — нечего бить, пробуем бежать
    Bot.transitAttackPending = false
  end

  -- фаза «бег»: удар сделан — пробуем идти; если снова заблокируют, придёт
  -- «не пускает» и блок встанет заново
  return false
end

-- «Для создания области зоны 'X' сложности +2 вы должны 10 раз выполнить
-- задание в области сложности +1.» → 2, 10 (сложность и сколько заданий надо)
function Bot.parse_zone_diff_refused(line)
  local s = tostring(line or "")
  if not s:find("Для создания области зоны", 1, true) then return nil end
  local diff = s:match("сложности%s*%+(%d+)")
  if not diff and s:find("обычной сложности", 1, true) then diff = "0" end
  local times = s:match("вы должны.-(%d+)%s+раз")
  if not diff then return nil end
  return tonumber(diff), tonumber(times)
end

-- сервер отказал в сложности: пробуем следующую ниже (не трогая maxdiff зоны)
function Bot.on_zone_diff_refused(refused, times)
  if Bot.state ~= "entry" then return end
  local e = Bot.entry
  if not e or not Bot.entry_word(e) then return end
  local min = tonumber(Bot.config.entryMinDiff) or 0
  local current = tonumber(refused) or tonumber(Bot.entryTryDiff) or
    tonumber(e.maxdiff) or min
  if Bot.entryTryDiff and tonumber(Bot.entryTryDiff) < current then
    current = tonumber(Bot.entryTryDiff)
  end
  local current_label = (current == 0) and "обычная сложность"
    or ("сложность +" .. tostring(current))
  -- сложность была указана явно на старте (зона+N): ниже не перебираем
  if Bot.entryStartDiff ~= nil then
    return Bot.fail("не удалось создать область «" ..
      tostring(e.title or e.num or "?") .. "»: " .. current_label .. " недоступна" ..
      (times and (" (нужно " .. tostring(times) .. " раз выполнить задание)") or ""))
  end
  Bot.entryTried = Bot.entryTried or {}
  local nextd = current - 1
  while nextd >= min and Bot.entryTried[nextd] do nextd = nextd - 1 end
  if nextd < min then
    return Bot.fail("не удалось создать область «" ..
      tostring(e.title or e.num or "?") .. "»: " .. current_label .. " недоступна" ..
      (times and (" (нужно " .. tostring(times) .. " раз выполнить задание)") or ""))
  end
  Bot.entryTryDiff = nextd
  Bot.entryTried[nextd] = true
  Bot.entryDeadline = Bot.now() + (Bot.config.entryWait or 5)
  local next_label = (nextd == 0) and "обычную сложность (без +N)"
    or ("+" .. tostring(nextd))
  Bot.warn("<orange>" ..
    ((current == 0) and "Обычная сложность" or ("Сложность +" .. tostring(current))) ..
    " недоступна" ..
    (times and (" (нужно " .. tostring(times) .. " раз выполнить задание)") or "") ..
    " — пробую " .. next_label)
  local cmd = Bot.entry_command(e, nextd)
  if cmd then Bot.send(cmd) end
end

-- фаза «вход»: создаём экземпляр зоны и ждём подтверждения
function Bot.entry_begin()
  local e = Bot.entry
  Bot.entryTarget = nil
  Bot.deadline = 0
  if e and Bot.entry_word(e) and e.maxdiff ~= nil and not Bot.entryDone then
    Bot.entryDone = true
    Bot.entryRetry = nil
    Bot.state = "entry"
    Bot.entryDeadline = Bot.now() + (Bot.config.entryWait or 5)
    local want = tonumber(Bot.entryStartDiff)
    if want ~= nil then
      Bot.entryTryDiff = want
    else
      Bot.entryTryDiff = tonumber(e.maxdiff) or 1
    end
    Bot.entryTried = { [Bot.entryTryDiff] = true }
    local cmd = Bot.entry_command(e, Bot.entryTryDiff)
    if cmd then Bot.send(cmd) end
    Bot.echo("<green>Создаю экземпляр зоны: <reset>" .. cmd ..
      " <gray>([" .. tostring(e.num or "?") .. "] " .. tostring(e.title or "?") .. ")")
    if Bot.panelUpdate then Bot.panelUpdate() end
    return
  end
  Bot.walk_begin()
end

function Bot.walk_begin()
  Bot.coinPending = nil
  Bot.cellFought = false
  Bot.groupSoloRoom = nil
  Bot.summon_reset()
  if Bot.groupCare and type(Bot.groupCare.reset) == "function" then
    pcall(Bot.groupCare.reset)
  end
  Bot.entryTarget = nil
  Bot.entryDeadline = 0
  Bot.transitBlock = nil
  Bot.transitAttackPending = nil
  Bot.transitFightRoom = nil
  Bot.transitFightCount = nil
  Bot.transitFightAt = nil
  Bot.state = "walk"
  Bot.entryRetry = nil
  -- база дельты монет и опыта: экземпляр зоны уже создан, перебег к входу позади
  Bot.stats_money0()
  Bot.stats_exp0()
  -- стартуем слепыми: отсчёт ожидания заново, иначе blindTimeout сработает сразу
  if Bot.blind then
    Bot.blindAt = Bot.now()
    Bot.blindCureAt = 0
    Bot.blindWarned = nil
    Bot.warn("<orange>Ослеп: маршрут ждёт, пока не прозрею")
  end
  -- триггеры зоны ставим до первого шага маршрута
  Bot.arm_zone_triggers()
  if Bot.walk and Bot.walk.begin then
    Bot.walk.begin()
  else
    Bot.warn("<red>BotWalk не загружен — проход невозможен")
    Bot.stop("нет BotWalk")
  end
  if Bot.panelUpdate then Bot.panelUpdate() end
end

function Bot.next_zone()
  local zone = table.remove(Bot.queue, 1)
  if zone then return Bot.begin_zone(zone) end
  Bot.depPending = false
  return nil
end

function Bot.stop(reason)
  local was = Bot.state
  -- точка продолжения: запоминаем до очистки маршрута
  if Bot.route and Bot.zone and (tonumber(Bot.i) or 0) > 0 then
    Bot.resume = {
      zone = Bot.zone,
      entry = Bot.entry,
      i = tonumber(Bot.i) or 1,
    }
  end
  -- текущая зона остановлена: не оставляем её в Bot.zone (панель/правила/инфо
  -- видели бы старое имя) и сбрасываем её кеш правил
  Bot.invalidate_rules(Bot.zone)
  Bot.zone = nil
  Bot.state = "idle"
  Bot.expect = nil
  Bot.deadline = 0
  Bot.waitUntil = 0
  Bot.lookPending = nil
  Bot.coinPending = nil
  Bot.cellFought = false
  Bot.groupSoloRoom = nil
  Bot.summon_reset()
  if Bot.groupCare and type(Bot.groupCare.reset) == "function" then
    pcall(Bot.groupCare.reset)
  end
  Bot.set_room_fight(false)
  Bot.fightNoiseAt = 0
  Bot.entryTarget = nil
  Bot.entryDeadline = 0
  Bot.entryDone = false
  Bot.entryRetry = nil
  Bot.entryStartDiff = nil
  Bot.transitReruns = nil
  Bot.transitRerunAt = nil
  Bot.transitBlock = nil
  Bot.transitAttackPending = nil
  Bot.transitFightRoom = nil
  Bot.transitFightCount = nil
  Bot.transitFightAt = nil
  Bot.entry = nil
  Bot.jump = nil
  Bot.jumpCounts = nil
  Bot.circleDelete = nil
  Bot.hold = nil
  Bot.holdWarned = nil
  Bot.cast_reset()
  Bot.actAt = 0
  Bot.actFrom = nil
  Bot.final_i = nil
  Bot.trigger = nil
  Bot.triggerSeen = {}
  -- остановка во время отдыха: не оставляем таймер отдыха следующему проходу
  Bot.rest.active = false
  Bot.rest.started = 0
  Bot.disarm_zone_triggers()
  if Bot.route then Bot.stats_log() end
  Bot.route = nil
  Bot.i = 0
  Bot.echo("<yellow>Бот остановлен" ..
    (reason and (" (" .. tostring(reason) .. ")") or "") ..
    (was ~= "idle" and "" or " — он и не работал"))
  if Bot.resume then
    Bot.echo("<gray>  продолжить: <yellow>.бот продолжить<gray> (" ..
      tostring(Bot.resume.zone) .. ", шаг " .. tostring(Bot.resume.i) .. ")")
  end
  if Bot.loop and #Bot.loop.list > 0 then
    Bot.echo("<gray>  круг остался: <yellow>.бот круг стоп<gray> (или ждать следующего тика)")
  end
  if Bot.panelUpdate then Bot.panelUpdate() end
end

-- продолжить остановленную зону с сохранённого шага
function Bot.resume_continue()
  if Bot.state == "record" then
    Bot.warn("Идёт запись — сначала <yellow>.бот запись стоп")
    return
  end
  if Bot.running() then
    Bot.warn("Бот уже идёт: <yellow>.бот стоп")
    return
  end
  local r = Bot.resume
  if not r or not r.zone then
    Bot.warn("Нет сохранённой точки. <yellow>.бот стоп<reset> во время прохода " ..
      "запоминает шаг; начать заново: <yellow>.бот старт «зона»")
    return
  end
  local route = Bot.reload_zone(r.zone) or r.route
  if not route or type(route.steps) ~= "table" then
    Bot.warn("Зона «" .. tostring(r.zone) .. "» не читается — продолжение отменено")
    return
  end
  if route.triggersError then
    Bot.warn("Триггеры зоны «" .. tostring(r.zone) .. "»: " .. tostring(route.triggersError))
    return
  end

  local i = math.max(1, math.min(tonumber(r.i) or 1, #route.steps + 1))
  local vnum = tostring(Bot.vnum() or "")
  local function same(room)
    return room ~= nil and vnum ~= "" and tostring(room) == vnum
  end

  if vnum ~= "" then
    local before = (i > 1 and route.steps[i - 1] and route.steps[i - 1].room)
      or (r.entry and r.entry.vnum)
    if not same(before) then
      if route.steps[i] and same(route.steps[i].room) then
        i = i + 1
      else
        local idx
        for j = i, #route.steps do
          if same(route.steps[j].room) then idx = j break end
        end
        if not idx then
          for j = i - 1, 1, -1 do
            if same(route.steps[j].room) then idx = j break end
          end
        end
        if not idx then
          Bot.warn("<orange>Не нашёл комнату " .. tostring(vnum) ..
            " в маршруте «" .. tostring(r.zone) ..
            "» — продолжение отменено (точка сохранена)")
          return
        end
        i = idx + 1
      end
    end
  end

  Bot.resume = nil
  Bot.zone = r.zone
  Bot.route = route
  Bot.entry = r.entry
  Bot.entryDone = true          -- экземпляр зоны уже создан, «!обл созда» не шлём
  Bot.i = i
  Bot.paused = false
  Bot.expect, Bot.awaiting = nil, false
  Bot.deadline, Bot.waitUntil = 0, 0
  Bot.lookPending = nil
  Bot.set_room_fight(false)
  Bot.fightNoiseAt = 0
  Bot.recover = { step = 0, count = 0, fails = 0, queue = nil }
  Bot.walk_repair = nil
  Bot.doorAttempts = 0
  Bot.lastFail = ""
  Bot.stats = { zone = r.zone, t0 = Bot.now(), money0 = Bot.money_now(),
    exp0 = Bot.exp_now(), kills = 0 }
  Bot.echo("<green>Продолжаю зону <cyan>" .. tostring(r.zone) ..
    "<green> с шага <yellow>" .. tostring(i) .. "<green> (комната <cyan>" ..
    tostring(vnum) .. "<green>)")
  if Bot.panelUpdate then Bot.panelUpdate() end
  return Bot.walk_begin()
end

function Bot.fail(reason)
  Bot.lastFail = tostring(reason or "")
  Bot.warn("<red>Стоп: " .. tostring(reason))
  Bot.stop(reason)
end

function Bot.finish_zone(reason)
  local zone = Bot.zone
  Bot.state = "idle"
  Bot.expect = nil
  Bot.deadline = 0
  Bot.echo("<green>Зона <cyan>" .. tostring(zone) .. "<green> закончена" ..
    (reason and (" (" .. tostring(reason) .. ")") or ""))
  -- штатное завершение зоны не должно писать в stats.csv старую ошибку
  Bot.lastFail = ""
  Bot.stats_log()
  Bot.disarm_zone_triggers()
  Bot.zone = nil
  Bot.route = nil
  Bot.i = 0
  Bot.resume = nil
  Bot.final_i = nil

  -- явно заданная очередь важнее круга: сначала докатываем её (и зависимости
  -- кладба → преисподняя). Если в очереди только битые/пустые зоны, begin_zone
  -- их выбросит и ничего не запустит — тогда круг должен решить сразу, а не
  -- ждать следующего circle_tick (до repopTick).
  if #Bot.queue > 0 then
    Bot.next_zone()
    if Bot.running() or (Bot.lastFail or "") ~= "" then return end
  end
  Bot.depPending = false

  -- объединённый круг сам решает, кого запускать (пропускает кулдауны)
  if Bot.circle_step() then return end
  if Bot.panelUpdate then Bot.panelUpdate() end
end

function Bot.wait(sec)
  sec = tonumber(sec) or 1
  Bot.waitUntil = Bot.now() + sec
  if Bot.panelUpdate then Bot.panelUpdate() end
end

-- ===================== отдых и безопасность =====================

-- сколько выносливости надо набрать, чтобы идти дальше
function Bot.rest_target()
  local above = tonumber(Bot.config.restAbove) or 0
  if above > 0 and above <= 1 and (Bot.mvMax or 0) > 0 then
    return math.floor(Bot.mvMax * above)
  end
  return tonumber(Bot.config.restBelow) or 0
end

function Bot.needs_rest()
  local below = tonumber(Bot.config.restBelow) or 0
  if below <= 0 then return false end
  if (Bot.mv or 0) <= 0 then return false end   -- MSDP ещё не пришёл
  if not Bot.running() then return false end    -- маршрут уже остановлен
  return Bot.mv < below
end

function Bot.rest_start()
  if Bot.rest.active then return end
  Bot.rest.active = true
  Bot.rest.started = Bot.now()
  Bot.echo("<yellow>Отдыхаю: выносливость " .. tostring(Bot.mv) ..
    " < " .. tostring(Bot.config.restBelow) ..
    " (цель " .. tostring(Bot.rest_target()) .. ")")
  Bot.send("отдых")
  Bot.wait(2)
end

-- true, пока отдыхаем (маршрут стоит на паузе)
function Bot.rest_tick()
  if not Bot.rest.active then return false end
  local target = Bot.rest_target()
  local timeout = tonumber(Bot.config.restTimeout) or 300
  if (Bot.mv or 0) >= target then
    Bot.rest.active = false
    Bot.echo("<green>Отдых закончен: выносливость " .. tostring(Bot.mv))
    if Bot.config.standAfterRest and Bot.config.standAfterRest ~= "" then
      Bot.send(Bot.config.standAfterRest)
    end
    Bot.wait(1)
    return false
  end
  if Bot.now() - (Bot.rest.started or 0) > timeout then
    Bot.rest.active = false
    Bot.warn("<orange>Отдых не дал выносливости за " .. tostring(timeout) .. "с")
    -- встаём после отдыха (иначе маршрут продолжит сидя/лёжа) и останавливаемся:
    -- needs_rest() остаётся true, и без стопа W.pulse тут же начал бы отдых снова
    if Bot.config.standAfterRest and Bot.config.standAfterRest ~= "" then
      Bot.send(Bot.config.standAfterRest)
    end
    if Bot.running() then
      Bot.fail("отдых не дал выносливости за " .. tostring(timeout) .. "с")
    end
    -- true короткозамыкает W.pulse/Bot.tick: после остановки шаг маршрута не идём
    return true
  end
  return true
end

-- HP ниже заданной доли от максимума
function Bot.hp_critical()
  local share = tonumber(Bot.config.lowHpPercent) or 0
  if share <= 0 or (Bot.hpMax or 0) <= 0 then return false end
  return (Bot.hp or 0) < Bot.hpMax * share
end

-- ===================== статистика =====================

-- текущие монеты: значение MSDP MONEY; если сервер его не присылает — берём из
-- профильного триггера prompt (sowvar.money), в крайнем случае — последнее
-- известное значение. Нужна и для базы дельты, и для итога прогона.
function Bot.money_now()
  local m = msdp and tonumber(msdp.MONEY)
  if not m then m = tonumber(sowvar and sowvar.money) end
  if not m then m = tonumber(Bot.money) end
  return m or 0
end

-- текущий опыт: значение MSDP EXPERIENCE (абсолютное, копится за игру);
-- запасной вариант — последнее известное значение Bot.exp. Нужен и для базы
-- дельты, и для итога прогона. В профиле запасного источника нет: в промпте
-- только доля до уровня (%X), а не абсолют.
function Bot.exp_now()
  local e = msdp and tonumber(msdp.EXPERIENCE)
  if not e then e = tonumber(Bot.exp) end
  return e or 0
end

-- монеты на входе в зону фиксируем в момент начала прохода (Bot.walk_begin):
-- экземпляр зоны уже создан, перебег к клетке входа (в т.ч. платный «куп»)
-- позади — дельта считается только за саму зону.
function Bot.stats_money0()
  if Bot.stats then Bot.stats.money0 = Bot.money_now() end
end

-- опыт на входе в зону — та же точка отсчёта, что и у монет
function Bot.stats_exp0()
  if Bot.stats then Bot.stats.exp0 = Bot.exp_now() end
end

-- поле для stats.csv: разделитель «;» и переводы строк внутри текста ломают
-- колонки/строки файла; пустое значение остаётся пустым
local function stats_field(value)
  local text = tostring(value or "")
  text = text:gsub("[\r\n]+", " ")
  text = text:gsub(";", ",")
  return text
end

function Bot.stats_log()
  local s = Bot.stats
  if not s then return end
  Bot.stats = nil
  local dur = math.floor(Bot.now() - (s.t0 or Bot.now()))
  local money = math.floor(Bot.money_now() - (s.money0 or 0))
  local exp = math.floor(Bot.exp_now() - (s.exp0 or 0))
  local line = string.format("%s;%s;%d;%d;%d;%s",
    os.date("%Y-%m-%d %H:%M:%S"), stats_field(s.zone), dur, money,
    math.floor(tonumber(s.kills) or 0), stats_field(Bot.lastFail))
  Bot.ensure_dir(Bot.base_dir())
  local f = io.open(Bot.base_dir() .. "/stats.csv", "a")
  if f then
    f:write(line .. "\n")
    f:close()
  end
  local mins = math.floor(dur / 60)
  local secs = math.floor(dur - mins * 60)
  Bot.echo("<gray>Итог зоны <cyan>" .. tostring(s.zone) .. "<gray>: " ..
    tostring(mins) .. "м " .. tostring(secs) .. "с, монет " .. sow.digit_fmt(money) ..
    ", опыта " .. sow.digit_fmt(exp) ..
    ", боёв " .. tostring(tonumber(s.kills) or 0))
end

-- ===================== данные «обл» =====================

Bot.instances = Bot.instances or {}   -- разобранный ответ «обл»: [имя] = {...}
Bot.instancesAt = Bot.instancesAt or 0
Bot.instanceQuery = Bot.instanceQuery or nil
Bot.instance_probe = Bot.instance_probe or { open = false, ignore = false, cols = nil, rows = 0 }

-- "Создан экземпляр зоны X." — зона заселена, сбрасываем данные «обл»
function Bot.on_zone_spawn(name)
  name = Bot.trim(name)
  if name == "" then return end
  -- заселённая зона теперь активна: данные «обл» устарели
  Bot.instancesAt = 0
  if Bot.state == "entry" then
    Bot.entryDeadline = 0
    Bot.echo("<green>Зона создана: <cyan>" .. name .. "<green>, начинаю проход")
    Bot.walk_begin()
    return
  end
end

-- ===================== круг зон с проверкой «обл» =====================

function Bot.circle_start(zone)
  if Bot.state == "record" then return false end
  local L = Bot.loop
  local diff = L and L.diff and L.diff[zone]
  local label = tostring(zone)
  if diff ~= nil then
    label = label .. (diff == 0 and "+0" or ("+" .. tostring(diff)))
    -- разовая сложность для этого запуска (зависимости её не получат)
    push_zone_diff(zone, diff)
  end
  Bot.echo("<green>Круг: иду <cyan>" .. label)
  Bot.begin_zone(zone)
  return true
end

-- «обл» не ответил: идём в следующую зону без проверки кулдаунов
function Bot.circle_fallback()
  local L = Bot.loop
  if not L or #L.list == 0 then return false end
  if Bot.paused then return false end
  if Bot.state == "record" then return false end
  local pos = (L.idx % #L.list) + 1
  L.idx = pos
  Bot.warn("<orange>Нет ответа на «обл» — иду по кругу без проверки кулдаунов")
  return Bot.circle_start(L.list[pos])
end

-- следующая доступная зона: активные пропускаем, «вручную» удаляем
function Bot.circle_step()
  local L = Bot.loop
  if not L or #L.list == 0 then return false end
  if Bot.paused then return false end
  if Bot.state == "record" then return false end
  if Bot.running() then return false end

  if Bot.circleDelete then
    if Bot.now() < (Bot.circleDelete.at or 0) then return false end
    Bot.circleDelete = nil
    if not Bot.instanceQuery then Bot.instance_query("circle") end
    return false
  end

  local use = Bot.config.repopUseInstances
  local fresh = (Bot.instancesAt or 0) > 0 and
    (Bot.now() - Bot.instancesAt) <= (Bot.config.repopTick or 60)
  if use and not fresh and not Bot.instanceQuery then
    Bot.instance_query("circle")
    return false
  end
  if Bot.instanceQuery then return false end

  local n = #L.list
  for k = 1, n do
    local pos = (L.idx + k - 1) % n + 1
    local zone = L.list[pos]
    local inst = use and Bot.instance_for(zone) or nil
    if not inst then
      L.idx = pos
      return Bot.circle_start(zone)
    elseif inst.manual then
      local last = (L.deleteAt and L.deleteAt[zone]) or 0
      if Bot.now() - last >= (Bot.config.circleDeleteCooldown or 600) then
        local data = Bot.zone_data(zone)
        local word = data and Bot.entry_word(data.entry)
        if word then
          local cmd = "обл удалить " .. tostring(word)
          Bot.warn("<orange>Экземпляр «" .. tostring(zone) ..
            "» висит (удалите вручную) — выполняю " .. cmd)
          if not Bot.send(cmd) then
            Bot.warn("<orange>Команда удаления не отправлена — повторю позже")
            return false
          end
          L.deleteAt = L.deleteAt or {}
          L.deleteAt[zone] = Bot.now()
          Bot.circleDelete = { zone = zone, word = word,
            at = Bot.now() + (Bot.config.circleDeleteWait or 2) }
          Bot.later(Bot.config.circleDeleteWait or 2, "круг удаление", function()
            if Bot.circleDelete and Bot.circleDelete.zone == zone then
              Bot.circleDelete = nil
              if Bot.state ~= "record" and not Bot.running() and
                not Bot.instanceQuery then
                Bot.instance_query("circle")
              end
            end
          end)
          return false
        end
        Bot.warn("<orange>«" .. tostring(zone) ..
          "»: нет entry.dir/via — не могу удалить экземпляр, пропускаю")
      end
    end
  end
  Bot.dbg("[circle] все зоны заняты/на кулдауне — жду")
  return false
end

function Bot.circle_tick()
  local L = Bot.loop
  if not L or #L.list == 0 then return end
  if Bot.state == "record" then return end
  if Bot.running() then return end
  if Bot.paused then return end
  -- раз в repopTick спрашиваем «обл» заново, даже если данные ещё свежие
  if Bot.config.repopUseInstances and not Bot.instanceQuery then
    Bot.instance_query("circle")
    return
  end
  Bot.circle_step()
end

function Bot.circle_info()
  if not Bot.loop or #Bot.loop.list == 0 then
    Bot.echo("Круг пуст. Пример: <yellow>.бот круг тоннель_бесов башня_магов")
    return
  end
  Bot.echo("<green>Круг зон:")
  local fresh = (Bot.instancesAt or 0) > 0 and
    (Bot.now() - Bot.instancesAt) <= (Bot.config.repopTick or 60) * 2
  for i, zone in ipairs(Bot.loop.list) do
    local inst = fresh and Bot.instance_for(zone) or nil
    local status
    if not fresh then
      status = "<gray>нет данных «обл»"
    elseif not inst then
      status = "<green>свободна — можно идти"
    elseif inst.manual then
      status = "<orange>удалите вручную (обл удалить <направление>)"
    elseif inst.seconds then
      status = "<yellow>кулдаун, до репопа " .. Bot.secs_desc(inst.seconds)
    else
      status = "<yellow>активна"
    end
    local diff = Bot.loop.diff and Bot.loop.diff[zone]
    local zname = tostring(zone)
    if diff ~= nil then
      zname = zname .. (diff == 0 and "+0" or ("+" .. tostring(diff)))
    end
    Bot.echo(string.format("<gray>%2d. <cyan>%-28s<reset> %s", i, zname, status))
  end
end

-- ===================== команды ".бот ..." =====================

function Bot.help()
  Bot.echo("<green>[Бот v.1 — Mudlet]")
  Bot.echo("<gray>  .бот ?                        <reset>- эта справка")
  Bot.echo("<gray>  .бот старт «зона»[+N] [зона2[+N]…] <reset>- идти зону (без +N — перебор от maxdiff)")
  Bot.echo("<gray>  .бот стоп                     <reset>- остановить бота")
  Bot.echo("<gray>  .бот продолжить                <reset>- продолжить с сохранённого шага")
  Bot.echo("<gray>  .бот пауза 0|1                <reset>- снять/поставить паузу")
  Bot.echo("<gray>  .бот запись старт «зона» [список] <reset>- запись; «список» — бить только цели")
  Bot.echo("<gray>  .бот запись стоп              <reset>- сохранить маршрут(ы) в файл")
  Bot.echo("<gray>  .бот запись сброс             <reset>- выбросить запись")
  Bot.echo("<gray>  .бот запись вход [+ «напр|портал» «слож»] <reset>- вход: клетка/направление/портал/сложность")
  Bot.echo("<gray>  .бот круг «зона»[+N] ...    <reset>- задать список и ходить, пропуская кулдауны")
  Bot.echo("<gray>  .бот круг + «зона»[+N] ...   <reset>- добавить зону в круг")
  Bot.echo("<gray>  .бот круг - «зона» ...       <reset>- убрать зону из круга")
  Bot.echo("<gray>  .бот круг                     <reset>- статус круга (из «обл»)")
  Bot.echo("<gray>  .бот круг стоп                <reset>- остановить круг")
  Bot.echo("<gray>  .бот перезагрузить [зона]     <reset>- перечитать файл зоны с диска")
  Bot.echo("<gray>  .бот зоны                     <reset>- записанные маршруты (локальные файлы)")
  Bot.echo("<gray>  .бот обл                      <reset>- экземпляры зон и таймеры репопа («обл»)")
  Bot.echo("<gray>  .бот маршрут [зона]           <reset>- сводка по маршруту")
  Bot.echo("<gray>  .бот цель                     <reset>- существа в комнате и номера для боя")
  Bot.echo("<gray>  .бот небить [сброс]           <reset>- не бить это существо / снять список комнаты")
  Bot.echo("<gray>  .бот режим [зона] все|список <reset>- тип зоны: бить всех или только цели")
  Bot.echo("<gray>  .бот бить                      <reset>- ударить сейчас (в list-зоне — запомнить цель)")
  Bot.echo("<gray>  .бот debug / dry              <reset>- отладка / без отправки")
  Bot.echo("<gray>  .триг «команда»               <reset>- действие в комнате (при записи)")
  Bot.echo("<gray>  .пауза «сек»                  <reset>- ожидание в маршруте (при записи)")
  Bot.echo("<gray>  .ждать «текст»                <reset>- ждать сообщение в маршруте (при записи)")
end

-- ===================== способ атаки =====================
-- Бот бьёт по НОМЕРУ существа, а не по имени: в комнате ты №1, дальше
-- согрупники, петы и только потом мобы, которые были здесь до нас
-- (новый вошедший становится первым, остальные сдвигаются). Поэтому первый
-- «до-наш» моб — group_count + pet_count + 1; ровно это считает getTargets()
-- в профиле (autoAttack.lua). Имена мобов боту не нужны.
--
-- Удар всегда один и тот же: команду даёт профиль (sow.getAttack), отправка —
-- через sow.sendWithClear. Ни файла, ни поля в зоне для способа атаки нет.

-- сколько существ идёт до первого моба: я + согрупники + петы
function Bot.target_offset()
  local g = tonumber(Bot.profile("group_count")) or 0
  if g < 1 then g = 1 end          -- группа всегда включает меня
  local pets = tonumber(Bot.profile("pet_count")) or 0
  if pets < 0 then pets = 0 end
  return g + pets
end

-- номер k-го моба (k = 1 — первый моб, который был в комнате до нас)
function Bot.target_number(k)
  return Bot.target_offset() + (tonumber(k) or 1)
end

-- человекочитаемое описание удара (для .бот цель и dry)
function Bot.attack_desc()
  return "удар профиля: sow.getAttack() + sow.sendWithClear()"
end

-- одна атака: команду даёт профиль, номер цели n — только для запасного kill.
-- Возвращает true и описание того, что ушло (для лога), либо false.
function Bot.attack_do(n)
  n = tonumber(n) or Bot.target_number(1)

  if Bot.paused then
    Bot.dbg("[атака] бот на паузе — команда не отправлена")
    return false
  end

  -- ждём подъём монет: профильный sendWithClear() начался бы с «очистить»
  -- и отменил бы «вз все.монет» — атаку откладываем до подтверждения/таймаута
  if Bot.running() and Bot.coin_waiting and Bot.coin_waiting() then
    Bot.dbg("[атака] ждём подъём монет — команда не отправлена")
    return false
  end

  if Bot.config.dry then
    Bot.echo("[dry] атака " .. Bot.attack_desc())
    return true, "dry"
  end

  if Bot.blocked_by_antibot and Bot.blocked_by_antibot() then
    Bot.paused = true
    Bot.warn("<orange>Проверка на бота — бот приостановлен. Снять: .бот пауза 0")
    return false
  end

  -- «очистить» + антибот-логика профиля, если функции есть; иначе обычная отправка
  local function send_clear(cmd)
    local clear_fn = Bot.profile("sendWithClear")
    if type(clear_fn) == "function" then
      clear_fn(cmd)
      return true, cmd
    end
    if Bot.send(cmd) then return true, cmd end
    return false
  end

  -- удар по номеру: команду даёт профиль (sow.getAttack), отправляем через
  -- sow.sendWithClear — профильный алиас не участвует
  local get_fn = Bot.profile("getAttack")
  local clear_fn = Bot.profile("sendWithClear")
  if type(get_fn) == "function" and type(clear_fn) == "function" then
    local cmd = get_fn()
    if cmd == nil or cmd == "" then
      Bot.warn("<gray>атака: профиль не дал команду (антибот или пустая ротация)")
      return false
    end
    clear_fn(cmd)
    return true, tostring(cmd)
  end
  Bot.warn("<orange>атака: в профиле нет sow.getAttack()/sow.sendWithClear — отправляю kill " ..
    tostring(n))
  return send_clear("kill " .. tostring(n))
end

-- обороты, с которых начинается описание существа: имя стоит ДО них.
-- «Личный телохранитель короля стоит здесь, сражается с Съезо!» — это моб,
-- хотя в строке упомянут игрок Съезо.
Bot.mob_verb_markers = {
  " стоит", " летает", " сидит", " лежит", " парит", " блуждает", " беседует",
  " шепчет", " заваривает", " сражается", " спит", " ждет", " ждёт", " охраняет",
  " точит", " щиплет", " перебирает", " показывает", " идет", " идёт", " бродит",
  " кружит", " пляшет", " служит", " пытался", " пыталась", " ударил", " ударила",
}

-- «имя» строки комнаты: текст до первого глагола-маркера
function Bot.line_head(line)
  local s = Bot.strip_mob_markers(line or "")
  local cut = #s
  for _, marker in ipairs(Bot.mob_verb_markers) do
    local at = s:find(marker, 1, true)
    if at and at > 1 and (at - 1) < cut then cut = at - 1 end
  end
  return s:sub(1, cut)
end

-- ключ существа для списков зоны: «имя» до глагола. Если известного глагола в
-- строке нет, режем по первому слову со строчной буквы («Ученик магов бормочет
-- заклинание.» → «Ученик магов»), иначе ключ прыгал бы вместе с описанием.
function Bot.first_lower_word(s)
  s = tostring(s or "")
  local i, n, prev, spaces = 1, #s, nil, 0
  while i <= n do
    local b = s:byte(i)
    local len = 1
    if b >= 240 then len = 4 elseif b >= 224 then len = 3 elseif b >= 192 then len = 2 end
    local b2 = i + 1 <= n and s:byte(i + 1) or nil
    local is_lower = (b == 0xD0 and b2 and b2 >= 0xB0 and b2 <= 0xBF) or
      (b == 0xD1 and b2 and b2 >= 0x80 and b2 <= 0x8F)
    -- первые два слова — имя («Ученик магов»), глагол ищем начиная с третьего
    if is_lower and prev == 0x20 and spaces >= 2 then return i end
    if b == 0x20 then spaces = spaces + 1 end
    prev = s:byte(i + len - 1)
    i = i + len
  end
end

function Bot.mob_key(line)
  local head = Bot.trim(Bot.line_head(line or ""))
  local full = Bot.trim(Bot.strip_mob_markers(line or ""))
  if head ~= full then return head end
  local at = Bot.first_lower_word(head)
  if at and at > 2 then
    return (Bot.trim(head:sub(1, at - 1)):gsub("[,;:]+$", ""))
  end
  return head
end

-- нижний регистр: в Mudlet utf8 — luautf8, utf8.lower() корректно обрабатывает
-- кириллицу (в отличие от string.lower(), который трогает только ASCII).
-- В стенде системный Lua не имеет utf8.lower — его подменяет botHarness.lua.
function Bot.fold(s)
  return utf8.lower(tostring(s or ""))
end

-- защищено ли существо: игрок из assist_who или согрупник.
-- Имя игрока ищем только в «имени» строки (до глагола): упоминание игрока в
-- «... сражается с Съезо!» не значит, что само существо — игрок.
function Bot.is_protected(line)
  return Bot.assist_contains(Bot.line_head(line))
end

-- ===================== assist_who: игроки =====================
-- В профиле есть глобальная таблица assist_who: [имя] = имя — это ИГРОКИ
-- (в комнате они видны как «раса/титул + имя»: «Пещерный тролль Кофл» —
-- игрок Кофл). Их не бьём и считаем «в комнате игрок».

local function is_word_byte(b)
  if not b then return false end
  return b >= 128 or (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122)
end

-- входит ли слово в текст как отдельное (регистр русских букв не важен)
function Bot.has_word(text, word)
  text, word = Bot.fold(text), Bot.fold(word)
  if text == "" or word == "" then return false end
  local from = 1
  while true do
    local s, e = text:find(word, from, true)
    if not s then return false end
    local before = s > 1 and text:byte(s - 1) or nil
    local after = e < #text and text:byte(e + 1) or nil
    if not is_word_byte(before) and not is_word_byte(after) then return true end
    from = e + 1
  end
end

-- входит ли какое-то имя из sowvar.assist_who в текст как отдельное слово
-- (без учёта регистра: профиль может хранить «мералион», а в комнате — «Мералион»)
function Bot.assist_contains(text)
  local list = Bot.profile("assist_who")
  if type(list) ~= "table" or text == nil then return false end
  text = tostring(text)
  if text == "" then return false end
  for raw_name in pairs(list) do
    local name = tostring(raw_name)
    if #name >= 2 and Bot.has_word(text, name) then return true end
  end
  return false
end

-- сколько имён сейчас в sowvar.assist_who (для .бот цель)
function Bot.assist_count()
  local list = Bot.profile("assist_who")
  if type(list) ~= "table" then return 0 end
  return Bot.count(list)
end

-- ===================== правила зоны: режим, цели, агрессоры =====================
-- Файл зоны:
--   mode = "all" | "list"        (по умолчанию all — бьём всё, кроме «не бить»)
--   kill  = { [«имя»] = true }   — цели в режиме list (ключ — Bot.mob_key)
--   aggro = { [«имя»] = true }   — агрессоры: бьём всегда, даже в list
--   noattack = {
--     [«имя»] = true,               — не бить во всех комнатах зоны (ручная правка)
--     [vnume] = { [«имя»] = true }, — не бить только в этой комнате
--   }
-- Имена храним как «имя до глагола» и сравниваем без регистра: короткое имя из
-- промпта («Маленький зайчик») находит строку «Маленький зайчик щиплет травку.».

Bot.rulesCache = Bot.rulesCache or {}
Bot.empty_rules = { mode = "all", kill = {}, aggro = {}, noattack = {}, noattack_all = {} }

function Bot.zone_rules(zone)
  zone = zone or Bot.zone
  if not zone then return Bot.empty_rules end
  local cached = Bot.rulesCache[zone]
  if cached then return cached end
  local data = Bot.zone_mem(zone)
  local R = {
    zone = zone,
    mode = (data and data.mode == "list") and "list" or "all",
    kill = (data and data.kill) or {},
    aggro = (data and data.aggro) or {},
    noattack = (data and data.noattack) or {},
    noattack_all = (data and data.noattack_all) or {},
  }
  Bot.rulesCache[zone] = R
  return R
end

-- описание «не бить» для вывода: комнат N, плюс имена без комнаты (если есть)
function Bot.noattack_desc(R)
  local rooms = Bot.count(R and R.noattack)
  local flat = Bot.count(R and R.noattack_all)
  local text = tostring(rooms)
  if flat > 0 then text = text .. " (везде " .. tostring(flat) .. ")" end
  return text
end

function Bot.invalidate_rules(zone)
  zone = zone or Bot.zone
  if zone then Bot.rulesCache[zone] = nil end
end

function Bot.save_zone_rules(zone)
  zone = zone or Bot.zone
  local data = zone and Bot.zone_mem(zone)
  if not data then return false end
  Bot.invalidate_rules(zone)
  return Bot.save_zone(zone, data)
end

-- есть ли имя в наборе зоны: точно или как отдельное слово в строке
function Bot.name_in(set, name)
  if type(set) ~= "table" or name == nil then return false end
  name = Bot.trim(tostring(name))
  if name == "" then return false end
  if set[name] then return true end
  for key, value in pairs(set) do
    if value then
      local stored = tostring(key)
      if stored == name or Bot.has_word(name, stored) or Bot.has_word(stored, name) then
        return true
      end
    end
  end
  return false
end

-- цель ли существо строки: в all — любое, в list — только kill ∪ aggro
function Bot.rule_target(line)
  local R = Bot.zone_rules()
  if R.mode ~= "list" then return true end
  local key = Bot.mob_key(line)
  if key == "" then return false end
  if Bot.name_in(R.kill, key) or Bot.name_in(R.aggro, key) then return true end
  -- добавки/агрессоры, известные только коротким именем из промпта
  if Bot.battle and Bot.target and Bot.target ~= "" and
     (Bot.has_word(key, Bot.target) or Bot.has_word(Bot.target, key)) then
    return true
  end
  return false
end

-- совпало ли существо с набором «не бить»: имя до глагола или полная строка
local function noattack_hit(set, key, line)
  if type(set) ~= "table" then return false end
  if key ~= "" and set[key] then return true end
  if set[tostring(line)] then return true end
  for stored, value in pairs(set) do
    if value then
      -- в файле может лежать и полная строка, и «имя до глагола»
      local name = Bot.mob_key(stored)
      if name == key or Bot.has_word(key, name) or Bot.has_word(name, key) then
        return true
      end
    end
  end
  return false
end

function Bot.rule_noattack(line, room)
  local R = Bot.zone_rules()
  local key = Bot.mob_key(line)
  -- сначала имена без комнаты (все комнаты зоны), затем набор этой комнаты
  if noattack_hit(R.noattack_all, key, line) then return true end
  return noattack_hit(R.noattack[tostring(room or Bot.vnum())], key, line)
end

-- «Маленький зайчик напал на вас!» → «Маленький зайчик»
Bot.aggro_markers = {
  " напал", " атаковал", " набросил", " бросил", " кинул", " рванул", " ударил",
}

function Bot.aggro_name(line)
  local s = Bot.trim(line or "")
  if #s < 8 then return nil end
  local low = Bot.fold(s)
  local cut
  for _, marker in ipairs(Bot.aggro_markers) do
    local at = low:find(Bot.fold(marker), 1, true)
    if at and at > 1 and (not cut or at < cut) then cut = at end
  end
  if not cut then return nil end
  -- событие должно быть про нас: после глагола встречается «вас»
  if not low:find("вас", cut, true) then return nil end
  local name = Bot.trim(s:sub(1, cut - 1))
  if name == "" or name == "Вы" or name == "вы" then return nil end
  return name
end

-- цель, помеченная вручную (.бот бить): в запись или в kill текущей зоны
function Bot.mark_kill(line)
  local key = Bot.mob_key(line)
  if key == "" then return false, "пусто" end
  if Bot.state == "record" and Bot.record.name then
    Bot.record.kill = Bot.record.kill or {}
    if Bot.record.kill[key] then return false, "уже" end
    Bot.record.kill[key] = true
    Bot.echo("<cyan>[запись]<reset> цель: <yellow>" .. key ..
      "<gray> (в списке " .. tostring(Bot.count(Bot.record.kill)) .. ")")
    return true, "record"
  end
  local zone = Bot.zone
  local data = zone and Bot.zone_mem(zone)
  if not data then return false, "нет зоны" end
  if Bot.zone_rules(zone).mode ~= "list" then return false, "all" end
  data.kill = data.kill or {}
  if data.kill[key] then return false, "уже" end
  data.kill[key] = true
  Bot.save_zone_rules(zone)
  Bot.echo("<green>Цель зоны <cyan>" .. zone .. "<green>: <reset>" .. key ..
    "<gray> (всего " .. tostring(Bot.count(data.kill)) .. ")")
  return true, "zone"
end

function Bot.mark_aggro(name)
  local key = Bot.mob_key(name)
  if key == "" or Bot.is_protected(key) then return false end
  if Bot.state == "record" and Bot.record.name then
    if (Bot.record.mode or "all") ~= "list" then return false end
    Bot.record.aggro = Bot.record.aggro or {}
    if Bot.name_in(Bot.record.aggro, key) or Bot.name_in(Bot.record.kill, key) then
      return false
    end
    Bot.record.aggro[key] = true
    return true
  end
  local zone = Bot.zone
  local data = zone and Bot.zone_mem(zone)
  if not data then return false end
  local R = Bot.zone_rules(zone)
  if R.mode ~= "list" then return false end
  if Bot.name_in(R.aggro, key) or Bot.name_in(R.kill, key) then return false end
  data.aggro = data.aggro or {}
  data.aggro[key] = true
  Bot.save_zone_rules(zone)
  Bot.echo("<gray>агрессор в <cyan>" .. zone .. "<gray>: <reset>" .. key ..
    "<gray> — бью всегда")
  return true
end

-- агрессор, известный только коротким именем из промпта/MSDP
function Bot.learn_aggro(name)
  name = Bot.trim(tostring(name or ""))
  if name == "" or Bot.is_protected(name) then return false end
  if Bot.state == "record" then
    if (Bot.record.mode or "all") ~= "list" then return false end
  else
    local R = Bot.zone_rules()
    if R.mode ~= "list" then return false end
    if Bot.name_in(R.kill, name) or Bot.name_in(R.aggro, name) then return false end
  end
  return Bot.mark_aggro(name)
end

function Bot.aggro_scan(line)
  local name = Bot.aggro_name(line)
  if not name then return false end
  Bot.aggroSeen = name
  return Bot.mark_aggro(name)
end

-- ===================== «не пускает пройти»: мобы-блокеры =====================
-- «Магический голем не пускает вас на север.» — это ответ на НАШУ попытку хода,
-- значит моб реально преграждает путь. В transit бьём первого моба в комнате
-- и снова бежим к клетке входа.
Bot.block_move_markers = {
  " не пускает вас",
  " не пропускает вас",
  " не даёт вам пройти",
  " не дает вам пройти",
  " не позволяет вам пройти",
}

-- это строка-блокер? (ответ на нашу попытку хода — моб не пускает)
function Bot.is_block_move_line(line)
  local s = Bot.fold(Bot.trim(line or ""))
  if #s < 8 then return false end
  for _, marker in ipairs(Bot.block_move_markers) do
    local at = s:find(Bot.fold(marker), 1, true)
    if at and at > 1 then return true end
  end
  return false
end

-- нас не пускают: запоминаем, кого бить (реагируем только в transit)
function Bot.on_move_blocked()
  if Bot.state ~= "transit" then return false end
  Bot.transitBlock = { at = Bot.now() }
  Bot.transitAttackPending = true   -- заблокировали: сначала бьём, потом бежим
  return true
end

-- ===================== «не бить»: мирные и квестовые существа =====================
-- Сервер отвечает «Ваши убеждения не позволяют вам сделать этого» на атаку
-- мирного или квестового NPC.
-- Запоминаем имя существа для комнаты и больше её не бьём — иначе бот жжёт
-- ману и пишет «не добил мобов». Список живёт в файле зоны:
--   noattack = {
--     ["Шустрая черная"] = true,                         -- имя без комнаты: все комнаты зоны
--     ["110056"] = { ["Захудалый старикашка"] = true }, -- только эта комната
--   }
-- Имя без комнаты — ручная правка (бот её сохраняет при перезаписи файла).
-- Отдельного <профиль>/bot/noattack.lua больше нет: для комнат, которых нет в
-- записанном маршруте, пометка живёт только до перезапуска профиля (Bot.noAttack).
Bot.noAttack = Bot.noAttack or {}

function Bot.is_noattack(line)
  local room = Bot.vnum()
  -- сначала правила зоны (миграция/пометки при записи), затем память сессии
  if Bot.rule_noattack(line, room) then return true end
  local list = Bot.noAttack[room]
  if list == nil then return false end
  if list[tostring(line)] then return true end
  local key = Bot.mob_key(line)
  return key ~= "" and list[key] == true
end

-- принадлежит ли комната маршруту зоны (по шагам и клетке входа)
local function zone_owns_room(data, room)
  if not data or room == nil then return false end
  room = tostring(room)
  for _, step in ipairs(data.steps or {}) do
    if step.room and tostring(step.room) == room then return true end
  end
  local e = data.entry
  return e ~= nil and e.vnum ~= nil and tostring(e.vnum) == room
end

-- куда писать «не бить»: в запись, в файл зоны (если комната её) или глобально
function Bot.mark_noattack(room, line)
  room = tostring(room or Bot.vnum())
  line = Bot.trim(tostring(line or ""))
  if room == "" or line == "" then return false end
  local key = Bot.mob_key(line)
  if key == "" then return false end
  if Bot.state == "record" and Bot.record.name then
    Bot.record.noattack = Bot.record.noattack or {}
    local set = Bot.record.noattack[room] or {}
    Bot.record.noattack[room] = set
    if set[key] then return false end
    set[key] = true
    return true, "record"
  end
  local zone = Bot.zone
  local data = zone and Bot.zone_mem(zone)
  if data and zone_owns_room(data, room) then
    data.noattack = data.noattack or {}
    local set = data.noattack[room] or {}
    data.noattack[room] = set
    if set[key] then return false end
    set[key] = true
    Bot.save_zone_rules(zone)
    return true, "zone"
  end
  Bot.noAttack[room] = Bot.noAttack[room] or {}
  if Bot.noAttack[room][key] or Bot.noAttack[room][line] then return false end
  Bot.noAttack[room][key] = true
  Bot.noAttackWarned = Bot.noAttackWarned or {}
  if not Bot.noAttackWarned[room] then
    Bot.noAttackWarned[room] = true
    Bot.warn("<orange>Комната " .. room .. " не входит в маршрут зоны — " ..
      "«не бить» только до перезапуска профиля")
  end
  return true, "memory"
end

function Bot.noattack_room_clear(room)
  room = tostring(room or Bot.vnum())
  local cleared = false
  local zone = Bot.zone
  local data = zone and Bot.zone_mem(zone)
  if data and data.noattack and data.noattack[room] then
    data.noattack[room] = nil
    Bot.save_zone_rules(zone)
    cleared = true
  end
  if Bot.noAttack[room] then
    Bot.noAttack[room] = nil
    cleared = true
  end
  return cleared
end

-- есть ли в текущей комнате уже известный моб из «не бить» (например,
-- магический барьер из noattack_all): массовое заклинание задевает его, и
-- сервер отвечает «Ваши убеждения…» — это не отказ по текущей цели
function Bot.room_has_noattack()
  for _, line in ipairs(Bot.mobs or {}) do
    if Bot.is_noattack(line) then return line end
  end
  return nil
end

-- сервер отказал в атаке: это мирное/квестовое существо — больше его не бьём
function Bot.on_attack_refused()
  -- Отказ — ответ на атаку, которую отправил бот. В простое/переходе бот не
  -- бьёт: ручная атака в игре не должна менять «не бить», писать файл зоны и
  -- помечать комнату пропущенной (C.skipRoom).
  if Bot.state ~= "walk" and Bot.state ~= "record" then return end
  -- В комнате уже есть известный моб из noattack (барьер): отказ пришёл от
  -- него, а не от первого доступного моба — не помечаем других и не сбрасываем
  -- бой, пусть атака продолжается обычным циклом.
  local known = Bot.room_has_noattack()
  if known then
    Bot.dbg("[combat] отказ атаки относится к известному «не бить»: " .. tostring(known))
    return
  end
  local C = Bot.combat
  local mobs = (C and C.mobs and C.mobs()) or {}
  local first = mobs[1]
  if first then
    if Bot.mark_noattack(Bot.vnum(), first.name) then
      Bot.warn("<orange>Не бью (убеждения): <reset>" .. tostring(first.name))
    end
  elseif C then
    -- список существ неизвестен: пропускаем комнату, чтобы не долбить впустую
    C.skipRoom = Bot.vnum()
    Bot.warn("<orange>Атака запрещена, а списка существ нет — пропускаю комнату " ..
      tostring(Bot.vnum()))
  end
  if C then
    C.attempts = 0
    C.engagedAt = 0
    C.since = 0
    -- отказ — ответ на уже отправленный удар: свежий блок не нужен, следующая
    -- доступная цель в комнате бьётся сразу (первая уже помечена в noattack)
    C.needRefresh = nil
    C.refreshed = nil
    C.lastCount = #C.mobs()
  end
  if Bot.state == "walk" and Bot.walk and Bot.walk.pulse then
    return Bot.walk.pulse()
  end
end

-- true — после «Для вас уже создан активный экземпляр зоны…» ждём отложенного
-- «обл удалить» или повторного «обл созда» (фазы wait_delete/delete): сообщения
-- «уже создан»/«через …», пришедшие в это окно, относятся к старому экземпляру
-- и проход не запускают
function Bot.entry_retry_waiting()
  local r = Bot.entryRetry
  return Bot.state == "entry" and r ~= nil and
    (r.phase == "wait_delete" or r.phase == "delete")
end

-- экземпляр называется так же, как зона текущего входа
function Bot.entry_same_zone(name)
  local title = type(Bot.entry) == "table" and Bot.entry.title or nil
  if not title or tostring(title) == "" or tostring(name or "") == "" then
    return false
  end
  return Bot.instance_key(title) == Bot.instance_key(name)
end

-- экземпляр зоны уже существует: «… через 33 минуты 58 секунд» — не ждём
function Bot.on_zone_cooldown(name, when)
  name, when = tostring(name or ""), tostring(when or "")
  if Bot.state ~= "entry" then
    Bot.dbg("[зона] экземпляр «" .. name .. "» уже есть: " .. when)
    return
  end
  if Bot.entry_retry_waiting() then
    Bot.dbg("[зона] «через " .. when .. "» пришло во время удаления — ждём «созда»")
    return
  end
  Bot.entryDeadline = 0
  Bot.warn("<orange>Экземпляр зоны «" .. name .. "» уже существует" ..
    (when ~= "" and (" (следующий через " .. when .. ")") or "") ..
    " — прохожу текущий")
  return Bot.walk_begin()
end

-- «Для вас уже создан активный экземпляр зоны 'X'.» — висит свой экземпляр
-- (остался с прошлого прогона или его создал согрупник): удаляем и создаём
-- заново, но не сразу, а через entryDeleteDelay. Если за эту задержку согрупник
-- создал экземпляр этой зоны (см. Bot.on_zone_group_spawn) — удаление
-- отменяется, идём в созданную им зону и не трогаем её. Попытка одна: если и
-- второй раз не получилось — проходим существующий, чтобы не стоять на месте
-- (проход стартует только после второй неудачи).
function Bot.on_zone_already(name)
  name = tostring(name or ""):gsub("^[%s'\"«»]+", ""):gsub("[%s'\"«»]+$", "")
  if Bot.state ~= "entry" then
    Bot.dbg("[зона] активный экземпляр «" .. name .. "» уже есть (состояние " ..
      tostring(Bot.state) .. ") — не трогаем")
    return
  end
  if Bot.entry_retry_waiting() then
    Bot.dbg("[зона] «уже создан» пришло во время удаления — ждём «созда»")
    return
  end
  if Bot.entryRetry then
    Bot.warn("<orange>Экземпляр «" .. name ..
      "» не удалился со второй попытки — прохожу существующий")
    Bot.entryDeadline = 0
    return Bot.walk_begin()
  end
  local del = Bot.entry_delete_command(Bot.entry)
  if not del then
    Bot.warn("<orange>Активный экземпляр «" .. name ..
      "» уже есть, но в зоне нет entry.dir/via — удалить не могу, прохожу существующий")
    Bot.entryDeadline = 0
    return Bot.walk_begin()
  end
  local delay = tonumber(Bot.config.entryDeleteDelay) or 3
  local wait = tonumber(Bot.config.entryDeleteWait) or 2
  -- согрупник только что создал этот экземпляр (сообщение могло прийти раньше
  -- ответа «Для вас уже создан…»): его зону не удаляем, сразу идём в неё
  local g = Bot.groupZone and Bot.groupZone[Bot.instance_key(name)]
  if g and Bot.now() - (tonumber(g.at) or 0) <= delay then
    Bot.echo("<green>Экземпляр зоны «" .. name .. "» создал согрупник " ..
      tostring(g.who or "?") .. " — не удаляю, иду в него")
    Bot.entryDeadline = 0
    return Bot.walk_begin()
  end
  local retry = { phase = "wait_delete", at = Bot.now() }
  Bot.entryRetry = retry
  -- таймаут прохода не должен сработать, пока ждём задержку, удаление и пересоздание
  Bot.entryDeadline = Bot.now() + delay + wait + (tonumber(Bot.config.entryWait) or 5)
  Bot.echo("<orange>Экземпляр зоны «" .. name .. "» уже есть — удалю через " ..
    tostring(delay) .. " с: <reset>" .. del)
  if Bot.panelUpdate then Bot.panelUpdate() end
  retry.timer = Bot.later(delay, "удаление экземпляра зоны", function()
    if Bot.entryRetry ~= retry then return end
    retry.timer = nil
    if Bot.state ~= "entry" then
      Bot.entryRetry, Bot.entryDeadline = nil, 0
      return
    end
    local cur = Bot.entry
    local d = cur and Bot.entry_delete_command(cur)
    if not d then
      Bot.entryRetry, Bot.entryDeadline = nil, 0
      Bot.warn("<orange>Активный экземпляр «" .. name ..
        "» уже есть, но в зоне нет entry.dir/via — удалить не могу, прохожу существующий")
      return Bot.walk_begin()
    end
    Bot.echo("<orange>Удаляю экземпляр зоны «" .. name .. "»: <reset>" .. d)
    if not Bot.send(d) then
      Bot.entryRetry, Bot.entryDeadline = nil, 0
      Bot.warn("<orange>Команда удаления не отправлена — прохожу существующий экземпляр")
      return Bot.walk_begin()
    end
    retry.phase, retry.at = "delete", Bot.now()
    retry.timer = Bot.later(wait, "пересоздание экземпляра зоны", function()
      if Bot.entryRetry ~= retry then return end
      retry.timer = nil
      if Bot.state ~= "entry" then
        Bot.entryRetry, Bot.entryDeadline = nil, 0
        return
      end
      local cur = Bot.entry
      local create = cur and Bot.entry_command(cur, Bot.entryTryDiff)
      if not create then
        Bot.entryRetry, Bot.entryDeadline = nil, 0
        return Bot.walk_begin()
      end
      retry.phase, retry.at = "create", Bot.now()
      Bot.entryDeadline = Bot.now() + (tonumber(Bot.config.entryWait) or 5)
      Bot.echo("<gray>Пробую создать экземпляр заново: <reset>" .. create)
      Bot.send(create)
      if Bot.panelUpdate then Bot.panelUpdate() end
    end)
  end)
end

-- «Мряка создал экземпляр зоны 'Башня Амон Сул' (сложность +1).» — согрупник
-- создал экземпляр зоны. Запоминаем (ответ «Для вас уже создан…» мог прийти
-- раньше или прийти следом) и, если это зона нашего входа, отменяем удаление:
-- идём в экземпляр согрупника, его зону не удаляем.
function Bot.on_zone_group_spawn(who, name)
  who = Bot.trim(tostring(who or ""))
  name = Bot.trim(tostring(name or ""))
  local key = Bot.instance_key(name)
  if key == "" then return end
  Bot.groupZone = Bot.groupZone or {}
  Bot.groupZone[key] = { name = name, who = who, at = Bot.now() }
  if Bot.state ~= "entry" or not Bot.entry_same_zone(name) then return end
  local retry = Bot.entryRetry
  local what = " — иду в него"
  if retry then
    if retry.timer then
      killTimer(retry.timer)
      retry.timer = nil
    end
    if retry.phase == "wait_delete" then
      what = " — удаление отменено, иду в него"
    elseif retry.phase == "delete" then
      what = " — повторное создание отменено, иду в него"
    end
  end
  Bot.entryRetry, Bot.entryDeadline = nil, 0
  Bot.echo("<green>Согрупник " .. (who ~= "" and who or "?") ..
    " создал экземпляр зоны «" .. name .. "»" .. what)
  return Bot.walk_begin()
end

-- описание шага маршрута для вывода
function Bot.step_desc(step)
  if step.dir then return tostring(step.dir) end
  if step.cmd then return tostring(step.cmd) end
  if step.wait then return "пауза " .. tostring(step.wait) .. "с" end
  if step.solo then return "дальше один (без призыва)" end
  return "?"
end

function Bot.info(zone)
  Bot.echo("<green>[Бот: " .. tostring(Bot.state) .. "]")
  Bot.echo("<gray>  HP/MP/MV: <reset>" .. tostring(Bot.hp) .. "/" .. tostring(Bot.mp) ..
    "/" .. tostring(Bot.mv) .. "<gray>   опыт: <reset>" .. tostring(Bot.exp) ..
    "<gray>   монет: <reset>" .. tostring(Bot.money_now()))
  Bot.echo("<gray>  комната: <cyan>" .. tostring(Bot.room.vnum) .. "<reset> " ..
    tostring(Bot.room.name) .. " <gray>выходы: <reset>" .. tostring(Bot.exits))
  if Bot.zone then
    Bot.echo("<gray>  зона: <cyan>" .. tostring(Bot.zone) .. "<gray> шаг <yellow>" ..
      tostring(Bot.i) .. "<gray>/<reset>" ..
      tostring(#((Bot.route or {}).steps or {})))
  end
  if Bot.zone then
    local R = Bot.zone_rules()
    Bot.echo("<gray>  режим: <reset>" .. (R.mode == "list" and "список" or "все") ..
      "<gray> целей <reset>" .. tostring(Bot.count(R.kill)) ..
      "<gray> агрессоров <reset>" .. tostring(Bot.count(R.aggro)) ..
      "<gray> не бью <reset>" .. Bot.noattack_desc(R))
  end
  if Bot.resume and Bot.resume.zone then
    Bot.echo("<gray>  продолжение: <cyan>" .. tostring(Bot.resume.zone) ..
      "<gray> шаг <reset>" .. tostring(Bot.resume.i))
  end
  if Bot.battle then Bot.echo("<red>  бой: " .. tostring(Bot.target)) end
  if Bot.blind then
    Bot.echo("<orange>  ослеп: жду «Вы прозрели!» (" ..
      Bot.secs_desc(Bot.now() - (Bot.blindAt or Bot.now())) .. ")")
  end
  if Bot.state == "walk" and Bot.room_fight_wait() then
    local left = (Bot.roomFightUntil and Bot.roomFightUntil > 0) and
      Bot.secs_desc(Bot.roomFightUntil - Bot.now()) or "?"
    Bot.echo("<orange>  в комнате идёт бой — жду (до " .. left .. ", look раз в " ..
      tostring(Bot.config.groupFightProbe) .. "с)")
  end
  if Bot.paused then Bot.echo("<orange>  бот на паузе") end
  if zone then
    local data, err = Bot.zone_data(zone)
    if data then
      Bot.echo("<gray>  маршрут «" .. zone .. "»: <yellow>" .. tostring(#data.steps) ..
        "<gray> шагов")
      Bot.echo("<gray>    режим: <reset>" ..
        (data.mode == "list" and "список" or "все") ..
        "<gray>, целей " .. tostring(Bot.count(data.kill)) ..
        ", агрессоров " .. tostring(Bot.count(data.aggro)))
      local entry = data.entry
      Bot.echo("<gray>    вход: <reset>" .. Bot.entry_desc(entry))
      local reqs = Bot.requires_desc(data)
      if reqs ~= "" then
        Bot.echo("<gray>    зависит от: <reset>" .. reqs)
      end
      if #data.steps > 0 then
        local first, last = data.steps[1], data.steps[#data.steps]
        Bot.echo("<gray>    первый: " .. Bot.step_desc(first) ..
          " (" .. tostring(first.room) .. ")")
        Bot.echo("<gray>    последний: " .. Bot.step_desc(last) ..
          " (" .. tostring(last.room) .. ")")
      end
    else
      Bot.warn("Маршрут «" .. zone .. "»: " .. tostring(err))
    end
  end
end

function Bot.command(cmd, arg)
  cmd = (tostring(cmd or "")):lower()
  arg = Bot.trim(arg or "")
  local args = Bot.split(arg)

  if cmd == "" or cmd == "?" or cmd == "помощь" then return Bot.help() end

  if cmd == "старт" then return Bot.start(args) end
  if cmd == "стоп" then return Bot.stop() end
  if cmd == "продолжить" then return Bot.resume_continue() end

  if cmd == "пауза" then
    local on = args[1] ~= "0"
    Bot.paused = on
    -- пауза снимает ожидание подъёма монет: после продолжения маршрут
    -- не должен стоять до старого дедлайна coinPickupWait
    if on then
      Bot.coinPending = nil
      if Bot.groupCare and type(Bot.groupCare.reset) == "function" then
        pcall(Bot.groupCare.reset)
      end
    end
    Bot.echo(on and "<orange>Пауза включена" or "<green>Пауза снята")
    if not on then
      if Bot.walk and Bot.walk.pulse then Bot.walk.pulse() end
      if Bot.circle_step then Bot.circle_step() end
    end
    return
  end

  if cmd == "инфо" then return Bot.info(args[1]) end

  if cmd == "запись" then
    local sub = args[1]
    if sub == "старт" then
      if not args[2] then Bot.warn("Формат: <yellow>.бот запись старт «зона»") return end
      return Bot.record_start(args[2], args[3])
    elseif sub == "стоп" then
      return Bot.record_stop()
    elseif sub == "сброс" then
      return Bot.record_reset()
    elseif sub == "вход" then
      if args[2] == "+" then
        local diff = tonumber(args[4])
        if not args[3] or not diff then
          Bot.warn("Формат: <yellow>.бот запись вход + <направление|портал> <сложность>")
          return
        end
        local entry = Bot.record.entry or {}
        entry.vnum = entry.vnum or Bot.vnum()
        local word = Bot.trim(args[3])
        local dir = Bot.dir_of(Bot.dir_form(word))
        if dir then
          entry.dir, entry.via, entry.via_text = dir, nil, nil
        else
          entry.via, entry.dir = word, nil
        end
        entry.maxdiff = diff
        Bot.record.entry = entry
        Bot.echo("<green>Вход в зону: <reset>" .. Bot.entry_desc(entry))
        return
      end
      Bot.echo("<gray>Вход в зону: <reset>" .. Bot.entry_desc(Bot.record.entry))
      return
    end
    Bot.echo("<gray>Запись: " .. tostring(Bot.record.name or "не ведётся") ..
      ", шагов " .. tostring(#Bot.record.steps) ..
      ", в очереди " .. tostring(#Bot.record.queue) ..
      ", отложено " .. tostring(#Bot.record.deferred) ..
      ", частей до текущей " .. tostring(#(Bot.record.pending or {})) ..
      ", потеряно ходов " .. tostring(Bot.record.drops))
    Bot.echo("<gray>  вход: <reset>" .. Bot.entry_desc(Bot.record.entry))
    local reqs = Bot.requires_desc({ requires = Bot.record.requires })
    if reqs ~= "" then Bot.echo("<gray>  зависит от: <reset>" .. reqs) end
    return
  end

  if cmd == "круг" then
    if Bot.state == "record" and args[1] ~= "стоп" then
      Bot.warn("Идёт запись — сначала <yellow>.бот запись стоп")
      return
    end
    local L = Bot.loop or { list = {}, idx = 0, deleteAt = {}, diff = {} }
    Bot.loop = L
    L.deleteAt = L.deleteAt or {}
    L.diff = L.diff or {}
    if args[1] == "стоп" then
      L.list = {}
      L.idx = 0
      L.deleteAt = {}
      L.diff = {}
      Bot.circleDelete = nil
      Bot.echo("<green>Круг остановлен")
      return
    end
    if #args == 0 then
      if #L.list == 0 then
        Bot.echo("Круг пуст. Пример: <yellow>.бот круг тоннель_бесов башня_магов")
        return
      end
      Bot.echo("<gray>Запрашиваю «обл»…")
      return Bot.instance_query("circle_info")
    end

    local mode
    if args[1] == "+" then
      mode = "add"
      table.remove(args, 1)
    elseif args[1] == "-" then
      mode = "del"
      table.remove(args, 1)
    end
    if #args == 0 then
      Bot.warn("Укажите зоны: <yellow>.бот круг " ..
        (mode == "add" and "+ " or mode == "del" and "- " or "") .. "«зона1» «зона2» ...")
      return
    end

    local items, wanted = parse_zone_tokens(args)
    local tokens = {}
    for _, item in ipairs(items) do
      tokens[#tokens + 1] = item.zone
    end

    if mode == "add" then
      local expanded, exp_err = Bot.expand_requirements(tokens)
      if not expanded then
        Bot.warn("<orange>Круг не изменён: " .. tostring(exp_err))
        return
      end
      local have = {}
      for _, zone in ipairs(L.list) do have[zone] = true end
      for _, zone in ipairs(expanded) do
        if not have[zone] then
          L.list[#L.list + 1] = zone
          have[zone] = true
          L.diff[zone] = wanted[zone]
        elseif wanted[zone] ~= nil then
          L.diff[zone] = wanted[zone]
        end
      end
    elseif mode == "del" then
      local drop = {}
      for _, zone in ipairs(tokens) do
        drop[zone] = true
        L.deleteAt[zone] = nil
        L.diff[zone] = nil
      end
      local keep = {}
      for _, zone in ipairs(L.list) do
        if not drop[zone] then keep[#keep + 1] = zone end
      end
      L.list = keep
      if L.idx > #L.list then L.idx = 0 end
    else
      local expanded, exp_err = Bot.expand_requirements(tokens)
      if not expanded then
        Bot.warn("<orange>Круг не изменён: " .. tostring(exp_err))
        return
      end
      L.list = Bot.copy_list(expanded)
      L.idx = 0
      L.deleteAt = {}
      L.diff = {}
      for _, zone in ipairs(expanded) do
        if wanted[zone] ~= nil then L.diff[zone] = wanted[zone] end
      end
      Bot.circleDelete = nil
    end

    if #L.list == 0 then
      Bot.circleDelete = nil
      Bot.echo("<green>Круг пуст")
      return
    end
    local labels = {}
    for _, zone in ipairs(L.list) do
      local d = L.diff[zone]
      labels[#labels + 1] = tostring(zone) ..
        (d ~= nil and (d == 0 and "+0" or ("+" .. tostring(d))) or "")
    end
    Bot.echo("<green>Круг зон: <cyan>" .. table.concat(labels, ", "))
    if not Bot.running() then return Bot.circle_step() end
    return
  end

  if cmd == "перезагрузить" or cmd == "reload" then
    local zone = args[1] or Bot.zone
    if not zone then
      Bot.warn("Укажите зону: <yellow>.бот перезагрузить «зона»")
      return
    end
    if Bot.zone == zone and Bot.running() then
      Bot.warn("Зона «" .. zone .. "» уже идёт — сначала <yellow>.бот стоп")
      return
    end
    -- явная перезагрузка = сброс и маршрута, и состояния триггеров зоны
    Bot.reset_zone_triggers(zone)
    local data, err = Bot.reload_zone(zone)
    if not data then
      Bot.warn("Зона «" .. tostring(zone) .. "»: " .. tostring(err))
      return
    end
    local reqs = Bot.requires_desc(data)
    Bot.echo("<green>Зона <cyan>" .. zone .. "<green> перечитана: <yellow>" ..
      tostring(#data.steps) .. "<green> шагов, режим <reset>" ..
      (data.mode == "list" and "список" or "все") ..
      "\n<gray>вход: " .. Bot.entry_desc(data.entry) ..
      (reqs ~= "" and ("\n<gray>зависит от: <reset>" .. reqs) or ""))
    return
  end

  if cmd == "зоны" then
    return Bot.zones_list()
  end

  if cmd == "обл" then
    Bot.echo("<gray>Запрашиваю экземпляры зон…")
    return Bot.instance_query("show")
  end

  if cmd == "маршрут" then
    local zone = args[1] or Bot.zone
    if not zone then Bot.warn("Укажите зону: <yellow>.бот маршрут «зона»") return end
    local data, err = Bot.zone_data(zone)
    if not data then Bot.warn("Маршрут «" .. zone .. "»: " .. tostring(err)) return end
    Bot.echo("<green>Маршрут <cyan>" .. zone .. "<green>: " ..
      tostring(#data.steps) .. " шагов")
    for i, step in ipairs(data.steps) do
      if i > 40 then
        Bot.echo("<gray>  ... ещё " .. tostring(#data.steps - 40))
        break
      end
      Bot.echo(string.format("<gray>%3d. <reset>%s<gray> -> <cyan>%s",
        i, Bot.step_desc(step), tostring(step.room)))
    end
    if data.final_steps and #data.final_steps > 0 then
      Bot.echo("<green>Финальные шаги после маршрута: <yellow>" ..
        tostring(#data.final_steps))
      for i, step in ipairs(data.final_steps) do
        Bot.echo(string.format("<gray>%3d. <reset>%s", i, Bot.step_desc(step)))
      end
    end
    if type(data.triggers) == "table" and #data.triggers > 0 then
      Bot.echo("<green>Триггеры зоны: <yellow>" .. tostring(#data.triggers))
      for i, rule in ipairs(data.triggers) do
        local action = "?"
        if type(rule.send) == "string" then action = rule.send
        elseif type(rule.body) == "function" then action = "function"
        elseif type(rule.body) == "string" then action = "body" end
        Bot.echo(string.format("<gray>%3d. <reset>%s<gray> -> <cyan>%s<gray>%s",
          i, tostring(rule.regex), tostring(action),
          rule.room ~= nil and (" @ " .. tostring(rule.room)) or ""))
      end
    end
    if data.triggersError then
      Bot.warn("<orange>Триггеры зоны: " .. tostring(data.triggersError))
    end
    return
  end

  if cmd == "цель" then
    if #Bot.mobs == 0 then
      Bot.echo("<gray>В комнате нет записанных существ — нужен свежий look (бот обновляет список после хода/look)")
      return
    end
    -- мобы — строки как есть; игроки — короткое имя (текст до глагола).
    -- index — позиция в комнате: номер цели считается по ней, а не по счётчику
    -- «атакуемых» (мирный моб впереди тоже занимает номер).
    local players, mobs = {}, {}
    for i, line in ipairs(Bot.mobs) do
      if Bot.is_protected(line) then
        players[#players + 1] = Bot.line_head(line)
      else
        mobs[#mobs + 1] = { line = line, index = i }
      end
    end
    local spared = 0
    for _, m in ipairs(mobs) do
      if Bot.is_noattack(m.line) then spared = spared + 1 end
    end
    local R = Bot.zone_rules()
    local targets = 0
    for _, m in ipairs(mobs) do
      if Bot.rule_target(m.line) then targets = targets + 1 end
    end
    local parts = {
      "мобов " .. tostring(#mobs),
      "игроков " .. tostring(#players),
      "group_count " .. tostring(tonumber(Bot.profile("group_count")) or 1),
      "pet_count " .. tostring(tonumber(Bot.profile("pet_count")) or 0),
      "источник " .. tostring(Bot.mobSourceUsed or "?"),
    }
    if spared > 0 then parts[#parts + 1] = "не бью " .. tostring(spared) end
    if R.mode == "list" then
      parts[#parts + 1] = "режим список, целей " .. tostring(targets)
    end
    if Bot.mobSourceUsed == "color" then
      parts[#parts + 1] = "предметов " .. tostring(Bot.itemsSeen or 0)
    end
    Bot.echo("<green>Существа <gray>(" .. table.concat(parts, ", ") .. ")")
    local first = Bot.combat and Bot.combat.mobs and Bot.combat.mobs()[1]
    Bot.echo("<gray>  атака: <reset>" .. Bot.attack_desc())
    if #players > 0 then
      Bot.echo("<gray>  игроки (не бьются):")
      for _, name in ipairs(players) do
        Bot.echo("<gray>    <orange>" .. tostring(name))
      end
    end
    if #mobs == 0 then
      Bot.echo("<gray>  мобов нет — драться не с кем")
      return
    end
    Bot.echo("<gray>  мобы (номер = group_count + pet_count + место в комнате):")
    for _, m in ipairs(mobs) do
      local mark = ""
      if Bot.is_noattack(m.line) then
        mark = " <orange>(не бью — убеждения)"
      elseif R.mode == "list" and not Bot.rule_target(m.line) then
        mark = " <gray>(мимо — не цель)"
      elseif R.mode == "list" then
        mark = " <green>(цель)"
      end
      Bot.echo(string.format("<gray>    <yellow>№%d<reset>. %s%s",
        Bot.target_number(m.index), tostring(m.line), mark))
    end
    return
  end

  if cmd == "небить" or cmd == "небей" then
    if args[1] == "сброс" or args[1] == "-" then
      if Bot.noattack_room_clear() then
        Bot.echo("<green>Комната " .. tostring(Bot.vnum()) .. ": список «не бить» очищен")
      else
        Bot.echo("<gray>В комнате " .. tostring(Bot.vnum()) .. " список «не бить» пуст")
      end
      return
    end
    local mobs = (Bot.combat and Bot.combat.mobs and Bot.combat.mobs()) or {}
    local first = mobs[1]
    if not first then
      Bot.warn("Нет целей: нужен свежий look, либо все существа уже в списке «не бить»")
      return
    end
    local _, scope = Bot.mark_noattack(Bot.vnum(), first.name)
    Bot.echo("<green>Не бью в " .. tostring(Bot.vnum()) .. ": <reset>" ..
      tostring(first.name))
    if scope == "zone" then
      Bot.echo("<gray>  сохранено в файле зоны: " .. Bot.zone_path(Bot.zone))
    elseif scope == "record" then
      Bot.echo("<gray>  попадёт в файл зоны при «запись стоп»")
    else
      Bot.echo("<gray>  комната вне маршрута зоны — пометка только до перезапуска профиля")
    end
    return
  end

  if cmd == "режим" then
    local function is_mode(word)
      return word == "все" or word == "all" or word == "список" or word == "list"
    end
    local zone, want = Bot.zone, nil
    local a1 = Bot.fold(args[1] or "")
    local a2 = Bot.fold(args[2] or "")
    if a1 == "" then
      if not zone then
        Bot.warn("Бот не в зоне: укажите зону: <yellow>.бот режим «зона» список")
        return
      end
      local data = Bot.zone_data(zone)
      if not data then
        Bot.warn("Зона «" .. tostring(zone) .. "» не читается")
        return
      end
      local R = Bot.zone_rules(zone)
      Bot.echo("<green>Зона <cyan>" .. zone .. "<green>: режим <reset>" ..
        (R.mode == "list" and "список" or "все") ..
        "<gray>, целей " .. tostring(Bot.count(R.kill)) ..
        ", агрессоров " .. tostring(Bot.count(R.aggro)) ..
        ", не бью " .. Bot.noattack_desc(R))
      Bot.echo("<gray>  сменить: <yellow>.бот режим все|список")
      return
    end
    if is_mode(a1) then
      want = a1
    else
      zone, want = args[1], a2
    end
    if not zone then
      Bot.warn("Бот не в зоне: укажите зону: <yellow>.бот режим «зона» список")
      return
    end
    if not is_mode(want) then
      Bot.warn("Формат: <yellow>.бот режим [зона] все|список")
      return
    end
    if Bot.zone == zone and Bot.running() then
      Bot.warn("Зона «" .. zone .. "» уже идёт — сначала <yellow>.бот стоп" ..
        "<orange>, иначе режим перезапишет маршрут")
      return
    end
    local data, err = Bot.reload_zone(zone)
    if not data then
      Bot.warn("Зона «" .. tostring(zone) .. "»: " .. tostring(err))
      return
    end
    data.mode = (want == "список" or want == "list") and "list" or "all"
    Bot.invalidate_rules(zone)
    local ok, save_err = Bot.save_zone(zone, data)
    if not ok then
      Bot.warn("Не сохранил: " .. tostring(save_err))
      return
    end
    Bot.echo("<green>Зона <cyan>" .. zone .. "<green>: режим <reset>" ..
      (data.mode == "list" and "список" or "все") .. "<gray> (сохранено)")
    if data.mode == "list" and Bot.count(data.kill) == 0 then
      Bot.warn("<orange>Список целей пуст: при проходе пометьте мобов <yellow>.бот бить")
    end
    return
  end

  if cmd == "бить" then
    if not (Bot.combat and Bot.combat.manual) then
      Bot.warn("BotCombat не загружен: атаковать нечем")
      return
    end
    return Bot.combat.manual()
  end

  if cmd == "debug" then
    Bot.config.debug = not Bot.config.debug
    Bot.echo("debug: " .. tostring(Bot.config.debug))
    return
  end

  if cmd == "dry" then
    Bot.config.dry = not Bot.config.dry
    Bot.echo("dry-run: " .. tostring(Bot.config.dry))
    return
  end

  Bot.warn("Неизвестная команда «" .. cmd .. "». Справка: <yellow>.бот ?")
end

-- ===================== события и триггеры =====================

Bot.gen = (Bot.gen or 0) + 1
local gen = Bot.gen

-- при перезапуске скрипта снимаем триггеры/хендлеры прошлой загрузки
local function kill_trigger_id(id)
  if type(id) == "number" then
    if id > 0 then killTrigger(id) end
  elseif type(id) == "table" then
    for _, inner in ipairs(id) do kill_trigger_id(inner) end
  end
end

local function kill_old()
  for _, id in pairs(Bot.triggers) do kill_trigger_id(id) end
  Bot.triggers = {}
  for _, id in pairs(Bot.zoneTriggers or {}) do kill_trigger_id(id) end
  Bot.zoneTriggers = {}
  -- после перезагрузки скрипта старые замыкания не должны жить
  Bot.triggerModules = {}
  for _, id in pairs(Bot.handlers) do
    if type(id) == "number" and id > 0 then killAnonymousEventHandler(id) end
  end
  Bot.handlers = {}
end
kill_old()

function Bot.arm_triggers()
  local T = Bot.triggers
  -- промпт и строки комнаты ловит ОДИН строчный триггер: tempPromptTrigger в этой
  -- сборке Mudlet не даёт строку (getCurrentLine() → «ERROR: invalid line number»),
  -- поэтому промпт разбирается по шаблону в Bot.is_prompt_line.
  T.prompt = nil
  T.text = tempRegexTrigger("^(.+)$",
    function() Bot.safe("в комнате", Bot.on_text_line, matches and matches[2]) end)
  -- цветовые триггеры не нужны: цвет каждой строки берём через getTextFormat()
  -- в строчном триггере; пустые списки оставлены для совместимости
  T.mob, T.item, T.player, T.group = {}, {}, {}, {}
  -- серверные сообщения (каждый колбэк через Bot.safe: ошибка не ломает бота)
  T.noMove = tempRegexTrigger("^Вы не можете идти в этом направлении",
    function() Bot.safe("отказ хода", Bot.on_blocked_move, "направление") end)
  T.needOpen = tempRegexTrigger("^Попробуйте сначала открыть (.+)\\.$",
    function()
      Bot.safe("дверь", Bot.on_blocked_move, "дверь",
        matches and matches[2] or nil)
    end)
  -- «Деревянная дверь заперта.» — запертую профильный триггер не отопрёт.
  -- Формы через |, а не [аыо]: rex/tempRegexTrigger тут без UTF-8, и класс
  -- из кириллических букв режется по байтам и не срабатывает.
  T.doorLocked = tempRegexTrigger("^(.+?) (заперт|заперта|заперты|заперто)\\.$",
    function()
      Bot.safe("заперто", Bot.on_blocked_move, "заперто",
        matches and matches[2] or nil)
    end)
  T.spawn = tempRegexTrigger("^Создан экземпляр зоны (.+)\\.$",
    function()
      Bot.safe("заселение", Bot.on_zone_spawn, matches and matches[2] or "")
    end)
  -- сервер отказал в сложности: «… сложности +2 вы должны 10 раз …»
  T.zoneDiff = tempRegexTrigger("^Для создания области зоны .+$",
    function()
      local line = matches and matches[1] or ""
      local diff, times = Bot.parse_zone_diff_refused(line)
      if diff then
        Bot.safe("сложность зоны", Bot.on_zone_diff_refused, diff, times)
      end
    end)
  -- экземпляр зоны уже есть: «… через 33 минуты 58 секунд» — не ждём entryWait
  T.zoneCooldown = tempRegexTrigger(
    "^Вы сможете создать новый экземпляр зоны '(.+)' через (.+)\\.$",
    function()
      Bot.safe("кулдаун", Bot.on_zone_cooldown,
        matches and matches[2] or "", matches and matches[3] or "")
    end)
  -- висит свой экземпляр: «Для вас уже создан активный экземпляр зоны 'X'.» —
  -- удаляем и создаём заново (одна попытка), см. Bot.on_zone_already
  T.zoneAlready = tempRegexTrigger(
    "^Для вас уже создан активный экземпляр зоны (.+)\\.$",
    function()
      Bot.safe("экземпляр уже создан", Bot.on_zone_already,
        matches and matches[2] or "")
    end)
  -- согрупник создал экземпляр зоны: «Мряка создал экземпляр зоны 'X' (сложность +1).»
  -- если наш экземпляр ещё только собирались удалить — удаление отменяем
  -- (см. Bot.on_zone_group_spawn). Класс букв не используем: rex без UTF-8
  T.zoneGroupSpawn = tempRegexTrigger(
    "^(.+?) (?:создал|создала|создали) экземпляр зоны '([^']+)'",
    function()
      Bot.safe("зона согрупника", Bot.on_zone_group_spawn,
        matches and matches[2] or "", matches and matches[3] or "")
    end)
  -- сервер запретил атаку: мирное/квестовое существо — запоминаем и больше не бьём
  T.refused = tempRegexTrigger("^Ваши убеждения не позволяют вам сделать этого",
    function() Bot.safe("отказ атаки", Bot.on_attack_refused) end)
end

-- ===================== триггеры зоны (<зона>.trigger.lua) =====================
-- Правила живут в companion-файле и ставятся только на время прохода зоны:
-- Bot.walk_begin -> Bot.arm_zone_triggers, стоп/конец зоны -> disarm.
--
--   return {
--     { regex = "^...(?<num>...)...$", room = 302050,
--       body = function(matches) return "команда " .. matches.num end },
--     { regex = "...", room = 302051, send = "команда $имя" },
--   }
--
-- body — функция(matches) -> команда | nil (строка кода тоже поддерживается);
-- send — шаблон: $имя подставляется из matches[имя] (named-группы PCRE);
-- room — фильтр комнаты (у каждого правила свой); once — один раз за проход.
-- pause — пауза после отправленной команды, сек (по умолчанию Bot.config.waitAfterTrigger).
-- local в начале файла общий для body-функций (замыкания) и сохраняет значения
-- между .бот старт / .бот продолжить, пока текст файла не изменился.
-- Строковый body файловых local не видит: он компилируется отдельно.

-- body-строку компилируем один раз: результат кэшируем в самом правиле
local function zone_trigger_body_fn(rule)
  if rule._bodyFn then return rule._bodyFn end
  if type(rule.body) == "function" then return rule.body end
  if type(rule.body) ~= "string" or rule.body == "" then return nil end
  local chunk, err = chunk_load("return function(matches)\n" .. rule.body .. "\nend",
    "=zone_trigger_body")
  if not chunk then
    rule._bodyErr = tostring(err)
    return nil
  end
  local ok, fn = pcall(chunk)
  if not ok or type(fn) ~= "function" then
    rule._bodyErr = tostring(fn)
    return nil
  end
  rule._bodyFn = fn
  return fn
end

-- шаблон send: $имя -> matches[имя] (named-группа PCRE)
function Bot.zone_trigger_send(rule)
  local template = tostring(rule.send or "")
  if template == "" then return nil end
  return (template:gsub("%$([%a_][%w_]*)", function(name)
    local value = type(matches) == "table" and matches[name] or nil
    return value ~= nil and tostring(value) or ""
  end))
end

-- сработал триггер: проверяем состояние/комнату и отправляем команду
function Bot.zone_trigger_fire(rule)
  if Bot.state ~= "walk" or Bot.paused then return false end
  if rule.once and rule._fired then return false end
  if rule.room ~= nil and Bot.vnum() ~= tostring(rule.room) then return false end
  -- once расходуем только на реально подошедшем срабатывании (не на отказе
  -- по комнате/паузе/состоянию): иначе триггер исчезал бы, не отправив команду
  if rule.once then rule._fired = true end
  -- body может отправить команду сам (Bot.send) и вернуть nil: пауза нужна
  -- и в этом случае, поэтому считаем отправки, а не только cmd.
  local sends = Bot.sendCount or 0
  local cmd
  if type(rule.send) == "string" and rule.send ~= "" then
    cmd = Bot.zone_trigger_send(rule)
  else
    local fn = zone_trigger_body_fn(rule)
    if not fn then
      if rule._bodyErr and not rule._bodyWarned then
        rule._bodyWarned = true
        Bot.warn("<red>триггеры: ошибка в body: " .. tostring(rule._bodyErr))
      end
      return false
    end
    local ok, result = pcall(fn, matches)
    if not ok then
      if not rule._bodyWarned then
        rule._bodyWarned = true
        Bot.warn("<red>триггеры: ошибка в body: " .. tostring(result))
      end
      return false
    end
    cmd = result
  end
  cmd = Bot.trim(cmd or "")
  local sent = false
  if cmd ~= "" then
    Bot.dbg("[триггеры] " .. cmd)
    sent = Bot.send(cmd)
  end
  if sent or (Bot.sendCount or 0) ~= sends then
    -- Сервер выполняет команду из очереди. Атака и действия бота идут через
    -- sow.sendWithClear() и начинаются с «очистить» — без паузы оно снимает
    -- только что отправленную команду триггера, и квестовый шаг пропадает.
    -- Пауза держит W.pulse (ход/бой), пока команда не выполнится.
    local sec = tonumber(rule.pause) or tonumber(Bot.config.waitAfterTrigger) or 1
    if sec > 0 then Bot.wait(sec) end
  end
  return sent
end

function Bot.disarm_zone_triggers()
  for _, id in ipairs(Bot.zoneTriggers or {}) do
    if type(id) == "number" and id > 0 then killTrigger(id) end
  end
  Bot.zoneTriggers = {}
end

function Bot.arm_zone_triggers()
  Bot.disarm_zone_triggers()
  local list = Bot.route and Bot.route.triggers
  if type(list) ~= "table" or #list == 0 then return end
  for _, rule in ipairs(list) do
    if type(rule) == "table" and type(rule.regex) == "string" and rule.regex ~= "" then
      -- новый проход — once снова можно сработать один раз
      rule._fired = nil
      -- body-строку компилируем заранее: ошибка видна сразу, а не в бою
      if type(rule.body) == "string" and rule.body ~= "" then
        if not zone_trigger_body_fn(rule) and rule._bodyErr then
          Bot.warn("<red>триггеры: ошибка в body правила «" .. tostring(rule.regex) ..
            "»: " .. tostring(rule._bodyErr))
        end
      end
      -- once реализуем сами в zone_trigger_fire: встроенный expiry Mudlet
      -- снимал триггер даже при отказе по комнате/паузе/состоянию
      local ok, id = pcall(tempRegexTrigger, rule.regex,
        function() Bot.safe("триггеры", Bot.zone_trigger_fire, rule) end)
      if ok and type(id) == "number" and id > 0 then
        Bot.zoneTriggers[#Bot.zoneTriggers + 1] = id
      else
        Bot.warn("<orange>триггеры: не удалось поставить «" ..
          tostring(rule.regex) .. "»: " .. tostring(id))
      end
    end
  end
  Bot.dbg("[триггеры] зоны: " .. tostring(#Bot.zoneTriggers))
end

function Bot.arm_events()
  local H = Bot.handlers
  H.room = registerAnonymousEventHandler("msdp.ROOM",
    function() Bot.safe("комната MSDP", Bot.on_msdp_room) end)
  H.send = registerAnonymousEventHandler("sysDataSendRequest",
    function(_, cmd) Bot.safe("запись хода", Bot.record_on_send, cmd) end)
  H.protocol = registerAnonymousEventHandler("sysProtocolEnabled",
    function(_, protocol) Bot.safe("MSDP", Bot.on_protocol, protocol) end)
  local vars = Bot.msdp_vars
  for _, name in ipairs(vars) do
    local var = name
    H["msdp" .. var] = registerAnonymousEventHandler("msdp." .. var,
      function(_, value) Bot.safe("MSDP " .. var, Bot.on_msdp_var, var, value) end)
  end
end

function Bot.on_protocol(protocol)
  if protocol ~= "MSDP" then return end
  sendMSDP("REPORT", "ROOM")
  for _, v in ipairs(Bot.msdp_vars) do sendMSDP("REPORT", v) end
  Bot.dbg("[msdp] подписка на переменные")
end

-- "Вы не можете идти в этом направлении" / "Попробуйте сначала открыть" / "… заперт."
-- Двери открывает профильный триггер (по переменной dir), бот только повторяет шаг.
function Bot.on_blocked_move(kind, door)
  kind = kind or "направление"
  door = door and Bot.trim(door) or nil
  -- «Калитка не заперта.» — это ответ на «отпер», а не запертая дверь
  if door and door:find("%sне$") then return end
  if Bot.state == "record" then
    if kind == "направление" then
      Bot.record_drop_last()
    else
      Bot.record_retry(kind, door)
    end
    return
  end
  if Bot.state ~= "walk" then return end
  if Bot.walk and Bot.walk.blocked then Bot.walk.blocked(kind, door) end
end

-- ===================== тик =====================

function Bot.schedule_tick(generation)
  generation = generation or Bot.gen
  Bot.timers.tick = tempTimer(1, function()
    if generation ~= Bot.gen then return end
    -- Тик пере-планируем ВСЕГДА: ошибка внутри (pulse/бой/панель/круг) раньше
    -- обрывала цепочку, и бот замирал до следующего промпта — то есть до Enter.
    Bot.safe("в тике", Bot.tick, generation)
    if generation == Bot.gen then Bot.schedule_tick(generation) end
  end)
end

function Bot.tick(generation)
  if generation ~= Bot.gen then return end
  Bot.record_expire()

  -- низкое HP — стоп в любом активном состоянии (transit/entry/walk), не на паузе
  if Bot.running() and not Bot.paused and Bot.hp_critical() then
    Bot.fail("HP " .. tostring(Bot.hp) .. "/" .. tostring(Bot.hpMax) ..
      " ниже порога — останавливаюсь")
    return
  end

  -- блок комнаты в ответ на look не пришёл — не ждём дольше lookWait
  if Bot.lookPending and Bot.now() >= Bot.lookPending then
    Bot.dbg("[room] блок комнаты после look не пришёл — продолжаю")
    Bot.lookPending = nil
  end

  if Bot.waitUntil ~= 0 and Bot.now() >= Bot.waitUntil then
    Bot.waitUntil = 0
    Bot.act_wait = nil
    if Bot.walk and Bot.walk.pulse then Bot.walk.pulse() end
  end

  -- подтверждение подъёма монет не пришло (монет уже нет/триггер не сработал/
  -- чужая зачистка) — не ждём дольше coinPickupWait, идём дальше
  if Bot.coinPending and not Bot.coin_waiting() then
    Bot.coinPending = nil
    Bot.dbg("[coins] подтверждение подъёма не пришло — продолжаю")
  end

  if Bot.state == "transit" and not Bot.blind then
    if Bot.entryTarget and Bot.vnum() == Bot.entryTarget then
      Bot.entry_begin()
    elseif Bot.deadline > 0 and Bot.now() > Bot.deadline then
      Bot.fail("не добежал до клетки входа")
      return
    elseif not Bot.in_battle() and not Bot.paused then
      if Bot.transitBlock then
        -- моб не пускает пройти: бьём его; бить некого — догоняем вход
        if not Bot.transit_fight() then
          -- бежим заново; transit_run сам сбросит блок при успехе
          Bot.transit_run(nil)
        end
      elseif not (type(sow) == "table" and sow.MudMapper and sow.MudMapper.walking) then
        -- спидвок завершился (таймаут/обрыв), а мы всё ещё не на клетке входа
        -- (аггро без боевого промпта, лаг, дверь): догоняем (cooldown + лимит)
        Bot.transit_run(nil)
      end
    end
  elseif Bot.state == "entry" then
    if Bot.entryDeadline > 0 and Bot.now() > Bot.entryDeadline then
      Bot.entryDeadline = 0
      Bot.warn("<orange>«Создан экземпляр зоны» не пришёл — начинаю проход")
      Bot.walk_begin()
      return
    end
  end

  -- слепота: «Вы ослепли!» — комната темна, look обгоняет снятие слепоты.
  -- Пока не прозрели, маршрут стоит; снятие пробуем сами (Bot.blind_tick).
  -- Незапущенный бот ничего не делает и не пишет (состояние только запоминается).
  if Bot.blind and not Bot.paused and Bot.running() then Bot.blind_tick() end

  if Bot.state == "walk" and not Bot.paused and
    not (Bot.coin_waiting and Bot.coin_waiting()) then
    -- (пока ждём подъём монет, таймауты хода/бой/отдых не трогаем: когда
    -- coinPickupWait истечёт, coinPending снимется выше и ветка пойдёт)
    if Bot.combat and Bot.combat.check_timeout then Bot.combat.check_timeout() end
    if Bot.blind then
      -- ждём прозрения (попытки снятия — в Bot.blind_tick)
    elseif Bot.rest_tick() then
      -- отдыхаем: маршрут ждёт, пока не наберём выносливость
    elseif Bot.expect and Bot.deadline > 0 and Bot.now() > Bot.deadline then
      if Bot.walk and Bot.walk.timeout then Bot.walk.timeout() end
    elseif not Bot.expect and not Bot.waiting() then
      if Bot.battle then
        -- в бою маршрут стоит, но если бой застал вход в комнату — бьём её цели
        if not Bot.lookPending and Bot.walk and Bot.walk.pulse then Bot.walk.pulse() end
      elseif Bot.room_fight_wait() then
        -- в комнате ещё дерутся (наш таргет пропал): обновляем её изредка
        Bot.room_fight_probe()
      elseif not Bot.lookPending then
        if Bot.walk and Bot.walk.pulse then Bot.walk.pulse() end
      end
    end
  end

  Bot.circle_counter = (Bot.circle_counter or 0) + 1
  if Bot.circle_counter >= (Bot.config.repopTick or 60) then
    Bot.circle_counter = 0
    Bot.circle_tick()
  end

  if Bot.panelUpdate then Bot.panelUpdate() end
end

-- ===================== инициализация =====================

function Bot.init()
  -- кэши маршрутов/правил: скрипт перезапускается в живом Lua, файлы могли
  -- измениться руками — читаем заново
  Bot.zones = {}
  Bot.rulesCache = {}
  -- перезагрузка скрипта в живом Lua не должна терять правила идущего прохода:
  -- его маршрут остаётся в Bot.route, возвращаем его в кеш активной зоны
  if Bot.zone and type(Bot.route) == "table" then
    Bot.zones[Bot.zone] = Bot.route
  end
  Bot.instances = {}
  Bot.instancesAt = 0
  Bot.instanceQuery = nil
  Bot.instance_probe_reset()
  Bot.probe_reset()
  Bot.arm_triggers()
  Bot.arm_events()
  Bot.ensure_dir(Bot.base_dir() .. "/zones")
  -- подписка на MSDP: sysProtocolEnabled мог пройти задолго до загрузки скриптов
  if sendMSDP then Bot.on_protocol("MSDP") end
  -- значения, пришедшие до загрузки скриптов, уже лежат в таблице msdp: событие
  -- msdp.<VAR> поднимается только при изменении, поэтому читаем их сразу
  for _, name in ipairs(Bot.msdp_vars) do Bot.on_msdp_var(name) end
  -- и сразу читаем текущую комнату, чтобы VNUM/название были не пустыми
  Bot.on_msdp_room()
  -- бой определяет профильный триггер статусной строки (sowvar.is_fighting/sowvar.target):
  -- подтягиваем его состояние, если скрипт перезапустили прямо в бою
  if type(rawget(_G, "sowvar")) ~= "table" then
    Bot.warn("<orange>Нет таблицы sowvar: пакет sow не установлен " ..
      "(make install-package) — бой бот не увидит")
  else
    local fight, name = Bot.fight_state()
    Bot.battle, Bot.target = fight, fight and name or ""
  end
  Bot.schedule_tick(gen)
  Bot.echo("<green>загружен. Справка: <yellow>.бот ?")
  if not Bot.walk then
    Bot.warn("<orange>BotWalk не загружен: проход зон работать не будет")
  end
  if not Bot.combat then
    Bot.warn("<orange>BotCombat не загружен: бот не будет драться")
  end
  if Bot.panelUpdate then Bot.panelUpdate(true) end
end

tempTimer(0, function()
  if gen ~= Bot.gen then return end
  Bot.init()
end)
