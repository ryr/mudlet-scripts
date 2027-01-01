-- Стенд: заглушки Mudlet API + прогон BotCore/BotWalk/BotCombat/BotPanel.
-- Нужен только Lua 5.1+ (проверяет логику, а не GUI):
--   lua tests/botHarness.lua
-- Возвращает 0 при успехе; при ошибке печатает FAIL и выходит с кодом 1.

local HERE = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
local BASE = HERE .. "/../"
local HOME = "/tmp/bot-harness-home"

os.execute("rm -rf '" .. HOME .. "'")
os.execute("mkdir -p '" .. HOME .. "/bot/zones'")

local NOW = 1000
local timers, nextId = {}, 1
local sent = {}
local errors = 0

local function fail(msg)
  errors = errors + 1
  io.write("FAIL: ", msg, "\n")
end

local function check(cond, msg)
  if cond then io.write("ok: ", msg, "\n") else fail(msg) end
end

-- ===== Mudlet API =====
function getEpoch() return NOW end
function cecho(t) io.write(t) end
function decho(t) io.write(t) end
function echo(t) io.write(t) end
function send(cmd) sent[#sent + 1] = cmd end

-- боевая часть профиля: удар по номеру делает сам бот (sow.getAttack() + sow.sendWithClear()),
-- а номер цели профиль считает от group_count/pet_count
local expanded = {}
local attack_cmd = "колд доминирование"
sowvar = {}
sow = {}
-- как scripts/functions.lua профиля: «600000» → «600.000»
function sow.digit_fmt(num)
  local s = tostring(num)
  local result, len = "", #s
  for i = 1, len do
    result = result .. s:sub(i, i)
    if (len - i) % 3 == 0 and i < len then result = result .. "." end
  end
  return result
end
sowvar.group_count, sowvar.pet_count = 1, 0
-- профильный триггер статусной строки (triggers/misc/prompt.lua) держит in_fight/target
sowvar.is_fighting, sowvar.target = false, ""
function sow.getAttack() return attack_cmd end
function sow.sendWithClear(cmd)
  if cmd == nil or cmd == "" then return end
  sent[#sent + 1] = "clear:" .. tostring(cmd)
end
function expandAlias(name)
  expanded[#expanded + 1] = name
end
function tempTimer(sec, fn)
  local id = nextId; nextId = nextId + 1
  timers[id] = { at = NOW + (tonumber(sec) or 0), fn = fn }
  return id
end
function killTimer(id) timers[id] = nil end
function tempPromptTrigger() return 0 end
function tempColorTrigger() return 0 end
-- tempRegexTrigger: реестр вместо заглушки, чтобы тесты могли «выстрелить»
-- триггером зоны (<зона>.trigger.lua) и проверить подстановку/фильтры.
local tempTriggers, nextTempTriggerId = {}, 1
function tempRegexTrigger(pattern, fn, expiry)
  local id = nextTempTriggerId
  nextTempTriggerId = nextTempTriggerId + 1
  tempTriggers[id] = { pattern = pattern, fn = fn, left = tonumber(expiry) or -1 }
  return id
end
function killTrigger(id)
  if type(id) == "number" then tempTriggers[id] = nil end
end
-- имитация срабатывания: Mudlet кладёт захваты в глобальную matches
local function fireTrigger(id, m)
  local t = tempTriggers[id]
  if not t then return false end
  local before = matches
  matches = m or {}
  local ok, err = pcall(t.fn)
  matches = before
  if not ok then fail("триггер упал: " .. tostring(err)) end
  if t.left > 0 then
    t.left = t.left - 1
    if t.left == 0 then tempTriggers[id] = nil end
  end
  return true
end
function registerAnonymousEventHandler() return 0 end
function killAnonymousEventHandler() end
function getMudletHomeDir() return HOME end
function sendMSDP() end
function getCurrentLine() return currentLine or "" end
-- цвет текущей строки: Mudlet отдаёт его в getTextFormat().foreground = {r,g,b};
-- getFgColor() вне выделения здесь бесполезен (всегда 255), поэтому не используется
local fgColor = nil
function getFgColor() return fgColor end
local function setFg(v) fgColor = v end
local textFormat = nil
function getTextFormat() return textFormat end
-- выделение нужно getTextFormat(): без него Mudlet ругается «no character under cursor»
local selectedLine = nil
function selectCurrentLine() selectedLine = currentLine return true end
function deselect() selectedLine = nil end
-- цвет в этой сборке Mudlet читаем по выделению capture-группы триггера
local selectedCapture = nil
function selectCaptureGroup(n) selectedCapture = n return 1 end
local function setFmt(r, g, b)
  if r == nil then
    textFormat = nil
  else
    textFormat = { foreground = { r, g, b } }
  end
end

local function run_timers(target)
  while true do
    local bestId, best
    for id, t in pairs(timers) do
      if t.at <= target and (not best or t.at < best.at) then bestId, best = id, t end
    end
    if not best then break end
    timers[bestId] = nil
    NOW = best.at
    local ok, err = pcall(best.fn)
    if not ok then fail("таймер упал: " .. tostring(err)) end
  end
  NOW = target
end
function advance(sec) run_timers(NOW + sec) end

msdp = { ROOM = {} }
map = { currentRoom = 0 }
getRoomIDbyHash = function() return -1 end
getRoomHashByID = function() return "" end
currentLine = ""
matches = {}
speedWalkDir = {}
-- mudlet API для MapperEchoFix: последняя строка буфера через getLines
function getLastLineNumber() return 0 end
function getLines() return { currentLine or "" } end
function moveCursorEnd() end

-- MudMapper: бег к клетке входа (то, что делает «гмуть», но по VNUM и с «куп 2»)
local mudGoto = nil
local mudGotoCount = 0
sow.MudMapper = {
  goto_vnum = function(vnum, portal)
    mudGoto = { vnum = tostring(vnum), portal = portal }
    mudGotoCount = mudGotoCount + 1
  end,
}

-- заглушка Geyser.Label
Geyser = { Label = {} }
function Geyser.Label:new(args)
  local label = { name = args and args.name }
  function label:echo() end
  function label:setStyleSheet() end
  function label:setClickCallback() end
  return label
end

-- В Mudlet utf8 — luautf8: есть utf8.lower/upper/sub. Системный Lua даёт
-- стандартную таблицу utf8 без lower, поэтому для стенда добавляем заглушку.
if type(utf8) ~= "table" then utf8 = {} end
if not utf8.lower then
  -- прежняя реализация Bot.fold: UTF-8 А-П/Р-Я/Ё → строчные + ASCII
  function utf8.lower(s)
    s = tostring(s or "")
    local out, i, n = {}, 1, #s
    while i <= n do
      local b = s:byte(i)
      if b == 0xD0 and i + 1 <= n then
        local b2 = s:byte(i + 1)
        if b2 >= 0x90 and b2 <= 0x9F then
          out[#out + 1] = string.char(0xD0, b2 + 0x20)
        elseif b2 == 0x81 then
          out[#out + 1] = string.char(0xD1, 0x91)
        elseif b2 >= 0xA0 and b2 <= 0xAF then
          out[#out + 1] = string.char(0xD1, b2 - 0x20)
        else
          out[#out + 1] = s:sub(i, i + 1)
        end
        i = i + 2
      else
        out[#out + 1] = string.sub(s, i, i):lower()
        i = i + 1
      end
    end
    return table.concat(out)
  end
end

-- ===== загрузка скриптов =====
local base = BASE
dofile(base .. "botCore.lua")
dofile(base .. "botWalk.lua")
dofile(base .. "botCombat.lua")
dofile(base .. "../sowui/botPanel.lua")
dofile(base .. "mapperEchoFix.lua")
dofile(base .. "../scripts/groupSummon.lua")

-- Старые тесты меняют комнату через msdp.ROOM, не присылая полный блок текста;
-- для совместимости считаем, что блок уже пришёл. Новые тесты свежести комнаты
-- выключают авто-отметку (Bot._roomBlockAuto = false).
Bot._roomBlockAuto = true
local real_on_msdp_room = Bot.on_msdp_room
function Bot.on_msdp_room()
  real_on_msdp_room()
  if Bot._roomBlockAuto then
    Bot.roomBlockSeq = (Bot.roomBlockSeq or 0) + 1
    Bot.roomBlockAt = Bot.now()
    Bot.roomBlockVnum = tostring(Bot.vnum() or "")
    Bot.roomBlockTitle = tostring(Bot.room.name or "")
    Bot.walk.roomWait = nil
  end
end

advance(0.5)
check(Bot ~= nil and Bot.state == "idle", "BotCore загружен, состояние idle")
check(Bot.walk ~= nil, "BotWalk подключён")
check(Bot.combat ~= nil, "BotCombat подключён")
check(Bot.config.mobSource == "color", "по умолчанию мобы только по цвету")
check(Bot.config.doorRetryLimit == 5, "двери: лимит повторов по умолчанию 5")
check(Bot.config.waitAfterTrigger == 1.0, "триггеры: пауза после команды по умолчанию 1 с")

-- ===== помощники имитации вывода сервера =====
-- Профильный триггер статусной строки (triggers/misc/prompt.lua) выставляет
-- in_fight и target (пробелы заменены точками). В Mudlet он постоянный, поэтому
-- движок матчит его раньше временного ^(.+)$ бота. В стенде его тело повторяем
-- сами — иначе бой не увидит ни бот, ни nextFrag.
local function fake_prompt_trigger(line)
  local head = line:match("^(.-)%s*Вых:") or ""
  local target, count = nil, 0
  for name in head:gmatch("%[([^:]+):[^%]]+%]") do
    count = count + 1
    target = name
  end
  -- как в prompt.lua: цель есть только когда в промпте две скобки ([я:хп] [цель:хп])
  if count < 2 then target = nil end
  sowvar.is_fighting = target ~= nil
  if target then sowvar.target = target:gsub(" ", ".") end
end

local function feed(line)
  currentLine = line
  if Bot.is_prompt_line(line) then fake_prompt_trigger(line) end
  Bot.on_text_line()
end

local function room_block(title, content)
  feed(title)
  feed("[ Exits: N E S W ]")
  for _, line in ipairs(content or {}) do feed(line) end
end

-- строки промптов как их присылает сервер
local PEACE = "500H 100M 300V 91.6636%X 465681C Вых:св> "
local BATTLE = "450H 100M 300V 91.6636%X 465681C [Варвар:450] [Равнинный тролль:36] Вых:св> "
local PEACE_LOW = "400H 100M 300V 91.6636%X 465681C Вых:св> "

local function prompt(line)
  fake_prompt_trigger(line)
  currentLine = line
  Bot.on_prompt(line)
end

-- ===== 0. разбор промпта и состояние боя =====
-- сам бой бот не разбирает: in_fight/target ставит профильный триггер
fake_prompt_trigger(BATTLE)
local p = Bot.parse_prompt(BATTLE)
check(p.battle == true and p.target == "Равнинный тролль",
  "промпт: бой и цель из in_fight/target (точки → пробелы)")
check(p.hp == 450 and p.mp == 100 and p.mv == 300, "промпт: HP/MP/MV")
check(p.exits == "св", "промпт: выходы")
fake_prompt_trigger(PEACE)
local p2 = Bot.parse_prompt(PEACE)
check(p2.battle == false and p2.target == "",
  "промпт: мирный без цели (старый target не берётся)")
local VICTIM = "556H 205M 160V 672MX 1309C [Варвар:100]-[Гоблин:20] [тролль:36] Ч12 Вых:сю> "
fake_prompt_trigger(VICTIM)
local p3 = Bot.parse_prompt(VICTIM)
check(p3.battle == true and p3.target == "тролль", "промпт: жертва в скобках и Ч12")

-- ===== 0b. MSDP: значение переменной лежит в таблице msdp, а не в аргументах =====
-- В этой сборке Mudlet событие msdp.<VAR> приходит без значения: в аргументах
-- только имя переменной (TLuaInterpreter::parseJSON: event=msdp.MONEY,
-- param=msdp.MONEY), а сама величина — в глобальной таблице msdp.
msdp.MONEY = "1317457"
Bot.on_msdp_var("MONEY", "msdp.MONEY")
check(Bot.money == 1317457, "MSDP: монеты из таблицы msdp, а не из аргумента события")
msdp.HEALTH_MAX = 13476
Bot.on_msdp_var("HEALTH_MAX", "msdp.HEALTH_MAX")
check(Bot.hpMax == 13476, "MSDP: максимум HP из таблицы")
msdp.MOVEMENT_MAX = 2480
Bot.on_msdp_var("MOVEMENT_MAX", "msdp.MOVEMENT_MAX")
check(Bot.mvMax == 2480, "MSDP: максимум выносливости из таблицы")

-- сервер не присылает MONEY — берём значение из профильного триггера prompt
msdp.MONEY, sowvar.money = nil, "500"
check(Bot.money_now() == 500, "монеты: запасной источник sowvar.money")

-- опыт: абсолютное значение из MSDP EXPERIENCE, в итоге — дельта от старта
msdp.EXPERIENCE, Bot.exp = nil, 42
check(Bot.exp_now() == 42, "опыт: запасной источник Bot.exp")

-- база дельты — момент старта прохода (экземпляр зоны уже создан, перебег позади)
msdp.MONEY, sowvar.money = "1000", nil
msdp.EXPERIENCE = "5000000"
Bot.on_msdp_var("EXPERIENCE", "msdp.EXPERIENCE")
check(Bot.exp == 5000000, "MSDP: опыт из таблицы msdp")
Bot.money, Bot.stats = 0, { zone = "moneyzone", t0 = Bot.now(), money0 = 0, kills = 2 }
Bot.stats_money0()
Bot.stats_exp0()
check(Bot.stats.money0 == 1000, "статистика: money0 фиксируется на старте прохода")
check(Bot.stats.exp0 == 5000000, "статистика: exp0 фиксируется на старте прохода")
msdp.MONEY, msdp.EXPERIENCE = "1600", "5004500"
-- вывод «Итога зоны» перехватываем, чтобы проверить дельту опыта
local captured = {}
local oldCe, oldDe, oldEcho = cecho, decho, echo
cecho = function(t) captured[#captured + 1] = tostring(t) end
decho = function(t) end
echo = function(t) captured[#captured + 1] = tostring(t) end
Bot.stats_log()
cecho, decho, echo = oldCe, oldDe, oldEcho
local statsFile = io.open(HOME .. "/bot/stats.csv", "r")
local statsCsv = statsFile and statsFile:read("*a") or ""
if statsFile then statsFile:close() end
check(statsCsv:find(";moneyzone;0;600;2;\n", 1, true) ~= nil,
  "статистика: дельта монет от старта зоны, формат stats.csv прежний")
local summary = table.concat(captured)
check(summary:find("монет 600", 1, true) ~= nil and
  summary:find("опыта 4.500", 1, true) ~= nil and
  summary:find(", боёв 2", 1, true) ~= nil,
  "статистика: в итоге зоны монеты, дельта опыта и бои (" .. summary .. ")")
Bot.money, Bot.hpMax, Bot.mvMax, Bot.exp = 0, 0, 0, 0
msdp.MONEY, msdp.HEALTH_MAX, msdp.MOVEMENT_MAX, msdp.EXPERIENCE = nil, nil, nil, nil
sowvar.money = nil

-- ===== 1. блок комнаты и запись маршрута =====
-- этот блок проверяет разбор текста, поэтому текстовый режим включаем явно
Bot.config.mobSource = "text"
msdp.ROOM = { VNUM = 100, NAME = "Старт", EXITS = {} }
Bot.on_msdp_room()
room_block("Старт", { "Острый гарпун лежит тут." })
check(Bot.block.open == true and Bot.block.title == "Старт",
  "блок комнаты открыт по строке выходов, заголовок верный")
prompt(PEACE)
check(#Bot.mobs == 1 and Bot.block.open == false, "блок закрыт, содержимое сохранено")
feed("Маленький зайчик припрыгал с севера.")
check(#Bot.block.lines == 0 and #Bot.mobs == 1,
  "событие между блоками не попало в цели")

Bot.command("запись", "старт testzone")
check(Bot.state == "record", "запись включена")

Bot.record_on_send("юг")
msdp.ROOM = { VNUM = 101, NAME = "Зал", EXITS = {} }
Bot.on_msdp_room()
Bot.record_on_send("восток")
msdp.ROOM = { VNUM = 102, NAME = "Ниша", EXITS = {} }
Bot.on_msdp_room()
Bot.record_action("кзаб :Барб2 все;од все")
Bot.record_on_send("север")
advance(5)
Bot.command("запись", "стоп")

local route, err = Bot.load_zone("testzone")
check(route ~= nil, "маршрут прочитан с диска" .. (err and (" (" .. err .. ")") or ""))
check(route and #route.steps == 3, "в маршруте 3 шага (2 хода + действие)")
check(route and route.steps[1].dir == "юг" and tostring(route.steps[1].room) == "101",
  "первый шаг: юг -> 101")
check(route and route.steps[3].cmd == "кзаб :Барб2 все;од все",
  "действие сохранено как cmd")

-- ===== 2. «имя» строки: до глагола-маркера (для игроков и подписей) =====
check(Bot.line_head("Равнинный тролль стоит тут.") == "Равнинный тролль",
  "line_head: имя до « стоит»")
check(Bot.line_head("Маленький зайчик щиплет здесь травку.") == "Маленький зайчик",
  "line_head: имя до « щиплет»")
check(Bot.line_head("Фаэри Мералион летает здесь. (невидим)") == "Фаэри Мералион",
  "line_head: суффикс «(невидим)» срезается")
check(Bot.line_head("Рохмар Каменный Кулак стоит здесь, сражается с Съезо!")
  == "Рохмар Каменный Кулак", "line_head: хвост «сражается с …» отрезан")
check(Bot.line_head("Королевский боевой маг, предано служит королю.")
  == "Королевский боевой маг, предано", "line_head: обрезка на глаголе «служит»")

-- ===== 3. проход маршрута с мобом =====
Bot.route = { steps = {
  { dir = "юг", room = 101 },
  { dir = "восток", room = 102 },
  { cmd = "кзаб :Барб2 все;од все", room = 102 },
} }
Bot.zone = "testzone"
Bot.i = 1
Bot.state = "walk"
Bot.expect, Bot.awaiting = nil, false
Bot.recover = { step = 0, count = 0, fails = 0 }
Bot.deadline, Bot.waitUntil = 0, 0
Bot.paused, Bot.battle = false, false
-- чистое состояние боя: мобов в «текущей» комнате нет
Bot.mobs = {}
Bot.playerInRoom = false
Bot.combat.attempts = 0
Bot.combat.skipRoom = nil
Bot.combat.engagedAt = 0
msdp.ROOM = { VNUM = 100, NAME = "Старт", EXITS = {} }
Bot.on_msdp_room()

sent = {}
Bot.walk.pulse()
check(sent[#sent] == "юг", "первый ход: юг (получено: " .. tostring(sent[#sent]) .. ")")
check(Bot.expect == "101", "ожидаем VNUM 101")

msdp.ROOM = { VNUM = 101, NAME = "Зал", EXITS = {} }
Bot.on_msdp_room()
local mobs_before = #Bot.mobs
room_block("Зал", { "Равнинный тролль стоит тут." })
check(#Bot.mobs == mobs_before, "до промпта цели ещё не обновлены")
prompt(PEACE)
check(Bot.i == 2, "шаг сдвинут после ack")
check(#Bot.mobs == 1, "после промпта блок закрыт, цель одна")
advance(0.5)
check(sent[#sent] == "clear:" .. attack_cmd,
  "на клетке атака ушла через sow.sendWithClear (получено: " .. tostring(sent[#sent]) .. ")")

prompt(BATTLE)
check(Bot.battle == true, "бой начался (боевой промпт)")

prompt(PEACE_LOW)
check(Bot.battle == false, "бой закончился")
check(sent[#sent] == "look краткий", "после боя шлём look краткий")
check(Bot.i == 2, "после боя шаг не сдвинулся сам")

Bot.combat.engagedAt = 0   -- бой закончился, грейс-период снят
-- тик в окне ожидания look не должен отправлять ход: иначе ответ look приходит
-- при выставленном expect → desync/recovery и дубль хода
local sent_look_wait = #sent
Bot.tick(Bot.gen)
check(#sent == sent_look_wait,
  "ожидание look: тик не шлёт ход (получено: " .. tostring(sent[#sent]) .. ")")
check(Bot.expect == nil and Bot.lookPending ~= nil,
  "ожидание look: тик не ставит expect, флаг жив")

room_block("Зал", {})
prompt(PEACE)   -- ответ на look: комната пуста
check(sent[#sent] == "восток", "после look продолжаем маршрут (получено: " ..
  tostring(sent[#sent]) .. ")")

msdp.ROOM = { VNUM = 102, NAME = "Ниша", EXITS = {} }
Bot.on_msdp_room()
advance(0.5)
check(expanded[#expanded] == "кзаб :Барб2 все;од все",
  "действие в комнате 102 — как ввод из командной строки (получено: " ..
  tostring(expanded[#expanded]) .. ")")

-- ===== 3б. два действия подряд, первое меняет комнату (регрессия «войти») =====
-- room у действия — комната, где оно выполняется, а не куда ведёт. Смена комнаты
-- (портал) не должна перескакивать следующее действие.
Bot.route = { steps = {
  { dir = "запад", room = 166071 },
  { cmd = "войти", room = 166071 },
  { cmd = "войти", room = 166075 },
  { cmd = "оторвать лепесток", room = 166073 },
} }
Bot.zone = "testzone"
Bot.i = 1
Bot.state = "walk"
Bot.expect, Bot.awaiting = nil, false
Bot.recover = { step = 0, count = 0, fails = 0 }
Bot.deadline, Bot.waitUntil = 0, 0
Bot.paused, Bot.battle = false, false
Bot.mobs, Bot.segment.lines = {}, {}
Bot.walk_repair, Bot.jump = nil, nil
Bot.jumpCounts = {}
Bot.doorAttempts = 0
Bot.hold = nil
Bot.combat.engagedAt = 0
msdp.ROOM = { VNUM = 101046, NAME = "Дорога в гору", EXITS = {} }
Bot.on_msdp_room()

sent = {}
expanded = {}
Bot.walk.pulse()
check(sent[#sent] == "запад", "войти-регрессия: первый ход запад (получено: " ..
  tostring(sent[#sent]) .. ")")

msdp.ROOM = { VNUM = 166071, NAME = "Бездна мира", EXITS = {} }
Bot.on_msdp_room()
advance(0.5)
check(expanded[#expanded] == "войти", "войти-регрессия: первое действие войти (получено: " ..
  tostring(expanded[#expanded]) .. ")")
check(Bot.waiting() == true, "войти-регрессия: бот ждёт смену комнаты после первого войти")

-- «войти» телепортировало в комнату следующего действия — его не пропускаем
msdp.ROOM = { VNUM = 166075, NAME = "Темное облако", EXITS = {} }
Bot.on_msdp_room()
check(Bot.i == 3, "войти-регрессия: второе войти не пропущено (Bot.i=" ..
  tostring(Bot.i) .. ", ждали 3)")

-- перенос подтверждён сменой комнаты — бот сразу продолжает (не ждёт остаток паузы)
advance(0.2)
check(#expanded == 2 and expanded[2] == "войти",
  "войти-регрессия: второе войти выполнено (действий: " .. tostring(#expanded) .. ")")

-- ===== 3в. действие в чужой комнате: ждём комнату (регрессия late-перенос) =====
Bot.route = { steps = {
  { cmd = "войти", room = 166075 },
  { cmd = "оторвать лепесток", room = 166073 },
} }
Bot.zone = "testzone"
Bot.i = 1
Bot.state = "walk"
Bot.expect, Bot.awaiting = nil, false
Bot.recover = { step = 0, count = 0, fails = 0 }
Bot.deadline, Bot.waitUntil = 0, 0
Bot.paused, Bot.battle = false, false
Bot.mobs, Bot.segment.lines = {}, {}
Bot.walk_repair, Bot.jump = nil, nil
Bot.jumpCounts = {}
Bot.doorAttempts = 0
Bot.act_retry = 0
Bot.act_wait = nil
Bot.hold = nil
Bot.combat.engagedAt = 0
-- перенос ещё не завершился: бот стоит в старой комнате
msdp.ROOM = { VNUM = 166071, NAME = "Бездна мира", EXITS = {} }
Bot.on_msdp_room()

sent = {}
expanded = {}
Bot.walk.pulse()
check(#expanded == 0, "late-перенос: действие не выполнено в чужой комнате (действий: " ..
  tostring(#expanded) .. ")")
check(Bot.act_retry == 1, "late-перенос: одна попытка дождаться комнаты (получено " ..
  tostring(Bot.act_retry) .. ")")

-- комната наконец сменилась на нужную — бот выполняет действие
msdp.ROOM = { VNUM = 166075, NAME = "Темное облако", EXITS = {} }
Bot.on_msdp_room()
advance(0.2)
check(expanded[#expanded] == "войти", "late-перенос: действие после прихода в комнату (получено: " ..
  tostring(expanded[#expanded]) .. ")")

-- ===== 4. десинк и recovery по карте =====
Bot.route = { steps = {
  { dir = "юг", room = 201 },
  { dir = "юг", room = 202 },
} }
Bot.i = 1
Bot.state = "walk"
Bot.expect, Bot.awaiting = nil, false
Bot.recover = { step = 0, count = 0, fails = 0 }
Bot.deadline, Bot.waitUntil = 0, 0
Bot.paused, Bot.battle = false, false
Bot.mobs, Bot.segment.lines = {}, {}
msdp.ROOM = { VNUM = 200, NAME = "Площадка", EXITS = {} }
Bot.on_msdp_room()
map.currentRoom = 200
getRoomIDbyHash = function(h) return tonumber(h) end
getRoomHashByID = function() return tostring(msdp.ROOM and msdp.ROOM.VNUM or "") end
getPath = function() speedWalkDir = { "север", "север" } end
Bot.combat.engagedAt = 0

sent = {}
Bot.walk.pulse()
check(sent[#sent] == "юг", "ход к 201 отправлен")
msdp.ROOM = { VNUM = 999, NAME = "Куда-то", EXITS = {} }
Bot.on_msdp_room()
check(Bot.walk_repair ~= nil, "включился recovery по карте")
check(sent[#sent] == "север",
  "recovery идёт по пути карты (получено: " .. tostring(sent[#sent]) .. ")")

msdp.ROOM = { VNUM = 201, NAME = "Зал", EXITS = {} }
Bot.on_msdp_room()
advance(0.5)
check(Bot.walk_repair == nil or #Bot.walk_repair.dirs == 0,
  "recovery: путь отправлен, ждём прибытия")
msdp.ROOM = { VNUM = 201, NAME = "Зал", EXITS = {} }
Bot.on_msdp_room()
advance(0.5)
check(Bot.walk_repair == nil, "recovery завершён, маршрут выровнен")

-- ===== 5. круг =====
Bot.state = "idle"
Bot.command("круг", "z1 z2")
check(#Bot.loop.list == 2, "круг задан")
Bot.command("круг", "+ z2 z3")
check(#Bot.loop.list == 3 and Bot.loop.list[3] == "z3", "круг: зона добавлена")
Bot.command("круг", "- z1")
check(#Bot.loop.list == 2 and Bot.loop.list[1] == "z2", "круг: зона убрана")
Bot.command("круг", "z1+1 z2+0 z3")
check(#Bot.loop.list == 3 and Bot.loop.diff.z1 == 1 and Bot.loop.diff.z2 == 0 and
  Bot.loop.diff.z3 == nil, "круг: сложности +N сохранены по зонам")
Bot.command("круг", "+ z2+2 z4")
check(#Bot.loop.list == 4 and Bot.loop.diff.z2 == 2 and Bot.loop.diff.z4 == nil,
  "круг: добавление зоны с +N (существующая обновлена)")
Bot.command("круг", "- z1+1")
check(#Bot.loop.list == 3 and Bot.loop.diff.z1 == nil and Bot.loop.list[1] == "z2",
  "круг: удаление зоны убирает и сложность")
sent = {}
Bot.instanceQuery = nil
Bot.command("круг", "")
check(sent[#sent] == "обл" and Bot.instanceQuery == "circle_info",
  "круг: статус спрашивает «обл»")
Bot.instanceQuery = nil
Bot.command("круг", "стоп")
check(#Bot.loop.list == 0, "круг остановлен")
Bot.instanceQuery = nil
Bot.command("круг", "стоп")

-- ===== 6. анти-бот и пауза =====
sowvar.antiBotLastSent = 5
sent = {}
Bot.paused = false
Bot.send("север")
check(#sent == 0 and Bot.paused == true, "анти-бот ставит бота на паузу")
sowvar.antiBotLastSent = 0
Bot.command("пауза", "0")
check(Bot.paused == false, "пауза снимается")

-- ===== 7. закрытая дверь: триггер профиля открывает, бот повторяет шаг =====
-- Двери открывает профильный триггер (он смотрит на глобальную dir), поэтому
-- бот не шлёт «открыть дверь», а просто повторяет тот же шаг.
Bot.route = { steps = { { dir = "север", room = 301 } } }
Bot.i = 1
Bot.state = "walk"
Bot.expect, Bot.awaiting = nil, false
Bot.recover = { step = 0, count = 0, fails = 0 }
Bot.deadline, Bot.waitUntil = 0, 0
Bot.paused, Bot.battle = false, false
Bot.mobs, Bot.segment.lines = {}, {}
Bot.doorAttempts = 0
Bot.walk_repair = nil
Bot.lastFail = ""
msdp.ROOM = { VNUM = 300, NAME = "Дверь", EXITS = {} }
Bot.on_msdp_room()
map.currentRoom = 300
sowvar.dir = nil
sent = {}
Bot.walk.pulse()
check(sent[#sent] == "север", "дверь: ход отправлен")
check(sowvar.dir == "север", "дверь: профильному триггеру выставлена sowvar.dir = «север» (получено " ..
  tostring(sowvar.dir) .. ")")
Bot.on_blocked_move("дверь", "деревянную дверь")
check(#sent == 1, "дверь: своих команд открытия не шлём — это делает триггер профиля")
check(Bot.doorAttempts == 1, "дверь: одна попытка повтора")
advance(0.5)   -- ждём tempTimer повтора
check(sent[#sent] == "север", "дверь: шаг повторён тем же ходом")
Bot.on_blocked_move("дверь", "деревянную дверь")
advance(0.5)
check(Bot.doorAttempts == 2, "дверь: вторая попытка")
Bot.on_blocked_move("дверь", "деревянную дверь")
advance(0.5)
check(Bot.doorAttempts == 3, "дверь: третья попытка")
Bot.on_blocked_move("дверь", "деревянную дверь")
advance(0.5)
check(Bot.doorAttempts == 4, "дверь: четвёртая попытка")
Bot.on_blocked_move("дверь", "деревянную дверь")
advance(0.5)
check(Bot.doorAttempts == 5, "дверь: пятая попытка")
Bot.on_blocked_move("дверь", "деревянную дверь")
check(Bot.state == "idle", "дверь: лимит 5 повторов — останов")
check(Bot.walk_repair == nil, "дверь: в recovery по карте не уходим")
check(tostring(Bot.lastFail):find("дверь") ~= nil,
  "дверь: причина остановки — дверь (получено: " .. tostring(Bot.lastFail) .. ")")

-- запертая дверь: профильный триггер и отпирает, и открывает — бот только повторяет
Bot.route = { steps = { { dir = "запад", room = 302 } } }
Bot.i = 1
Bot.state = "walk"
Bot.expect, Bot.awaiting = nil, false
Bot.doorAttempts = 0
Bot.deadline, Bot.waitUntil = 0, 0
Bot.paused, Bot.battle = false, false
Bot.mobs = {}
sent = {}
Bot.walk.pulse()
sent = {}
Bot.on_blocked_move("заперто", "деревянную дверь")
check(#sent == 0, "заперто: своих команд бот не шлёт — отпирает триггер профиля")
advance(0.5)
check(sent[#sent] == "запад", "заперто: шаг повторён")

-- «заперт» от контейнера на шаге-действии — не дверь и не повод останавливаться
Bot.route = { steps = { { cmd = "оов 1.сун", room = 304 } } }
Bot.i = 1
Bot.state = "walk"
Bot.expect, Bot.awaiting = nil, false
Bot.doorAttempts = 0
Bot.walk_repair = nil
Bot.lastFail = ""
sent = {}
Bot.on_blocked_move("заперто", "Окованный сундук")
check(Bot.state == "walk" and Bot.doorAttempts == 0 and #sent == 0,
  "контейнер: «заперт» на шаге-действии игнорируется")

-- тот же «заперт» при ожидании хода — тоже контейнер, не дверь
Bot.route = { steps = { { dir = "запад", room = 305 } } }
Bot.i = 1
Bot.state = "walk"
Bot.expect, Bot.awaiting = "305", false
Bot.doorAttempts = 0
Bot.deadline = 0
sent = {}
Bot.on_blocked_move("заперто", "Окованный сундук")
check(Bot.doorAttempts == 0 and Bot.state == "walk" and #sent == 0,
  "контейнер: не считается дверью и не ретраит ход")

-- успешная смена комнаты сбрасывает попытки двери
Bot.route = { steps = { { dir = "юг", room = 306 } } }
Bot.i = 2
Bot.state = "walk"
Bot.expect, Bot.awaiting = nil, false
Bot.doorAttempts = 3
Bot.walk_repair = nil
msdp.ROOM = { VNUM = 306, NAME = "Комната", EXITS = {} }
Bot.on_msdp_room()
check(Bot.doorAttempts == 0, "смена комнаты сбрасывает попытки двери")

-- «Вы не можете идти в этом направлении» — это не дверь: один повтор и стоп
Bot.route = { steps = { { dir = "юг", room = 303 } } }
Bot.i = 1
Bot.state = "walk"
Bot.expect, Bot.awaiting = nil, false
Bot.doorAttempts = 0
Bot.deadline, Bot.waitUntil = 0, 0
Bot.paused, Bot.battle = false, false
Bot.mobs = {}
Bot.lastFail = ""
sent = {}
Bot.walk.pulse()
Bot.on_blocked_move("направление")
advance(0.5)
check(sent[#sent] == "юг", "нет выхода: шаг повторён один раз")
Bot.on_blocked_move("направление")
check(Bot.state == "idle" and Bot.walk_repair == nil,
  "нет выхода: после повтора останавливаемся, а не уходим в карту")

-- запись: дверь не выбрасывает ход, триггер откроет, бот повторит
Bot.command("запись", "старт doortest")
msdp.ROOM = { VNUM = 500, NAME = "Дверь", EXITS = {} }
Bot.on_msdp_room()
Bot.record_on_send("север")
check(#Bot.record.queue == 1, "запись: ход в очереди")
Bot.on_blocked_move("дверь", "деревянную дверь")
check(#Bot.record.queue == 1, "запись: дверь не выбрасывает ход")
advance(0.5)
check(#Bot.record.queue == 1, "запись: повтор не добавил второй ход")
msdp.ROOM = { VNUM = 501, NAME = "За дверью", EXITS = {} }
Bot.on_msdp_room()
check(#Bot.record.steps == 1 and Bot.record.steps[1].dir == "север" and
  tostring(Bot.record.steps[1].room) == "501",
  "запись: ход после двери записан один раз (шагов: " ..
  tostring(#Bot.record.steps) .. ")")
Bot.command("запись", "сброс")

-- ===== 7b. боевые строки — не существа =====
Bot.state = "idle"
Bot.config.mobSource = "color"
Bot.playerInRoom = false
Bot.block.open = true
Bot.block.title = "Утренний коридор"
Bot.block.lines = {}
Bot.block.color_lines = {}
Bot.block.item_lines = {}
Bot.block.items = 0
Bot.block.has_color = false
Bot.mobs = {}
setFmt(255, 0, 0)
feed("Смотритель проходит тут в поисках нарушителей покоя.")
feed("Смотритель проходит тут в поисках нарушителей покоя.")
feed("Смотритель ударил вас ногой!  ...[14]")
check(Bot.block.open == false, "боевая строка с уроном закрывает блок комнаты")
setFmt(nil)
check(#Bot.mobs == 2, "строка урона не стала мобом (мобов " .. #Bot.mobs .. ")")
check(Bot.is_action_line("Смотритель ударил вас ногой!  ...[14]"), "урон — действие")
check(Bot.is_action_line("Смотритель попытался рубануть вас, но промахнулся."),
  "«попытался … промахнулся» — действие")
check(Bot.is_action_line("Вы полетели на землю от мощного удара! ...[14]"),
  "строка «Вы …» — действие")
check(Bot.is_action_line("Смотритель забился в судорогах.  ...[8] ------------- [ POISON ]"),
  "яд — действие")
check(not Bot.is_action_line("Олень перебирает здесь копытами."),
  "описание моба — не действие")
check(not Bot.is_action_line("Травник бормочет какие-то слова."),
  "заклинание в описании — не действие")
check(not Bot.is_action_line("Личный телохранитель короля стоит здесь, сражается с Съезо!"),
  "«сражается с …» — не действие")

-- ===== 7c. «не бить»: отказ сервера и номер цели =====
Bot.noAttack, Bot.noAttackWarned = {}, {}
Bot.zone = nil
Bot.state = "walk"
Bot.route = { steps = { { dir = "юг", room = 401 } } }
Bot.i = 1
Bot.expect, Bot.awaiting = nil, false
Bot.paused, Bot.battle = false, false
Bot.deadline, Bot.waitUntil = 0, 0
Bot.doorAttempts = 0
Bot.walk_repair = nil
Bot.config.restBelow = 0
Bot.config.lowHpPercent = 0
Bot.hp, Bot.hpMax = 1000, 1000
Bot.mv, Bot.mvMax = 1800, 2000
msdp.ROOM = { VNUM = 400, NAME = "Квест", EXITS = {} }
Bot.on_msdp_room()
Bot.mobs = { "Захудалый старикашка сидит тут.",
             "Маленький зайчик щиплет здесь травку." }
Bot.playerInRoom = false
Bot.combat.skipRoom = nil
Bot.combat.attempts = 0
Bot.combat.engagedAt = 0
Bot.combat.target = nil
sowvar.group_count, sowvar.pet_count = 1, 0
expanded = {}
Bot.on_attack_refused()
check(Bot.noAttack["400"] ~= nil and
  Bot.noAttack["400"]["Захудалый старикашка"] == true,
  "отказ вне зоны: существо записано в память сессии")
check(#Bot.combat.mobs() == 1, "отказ: в целях остался только зайчик (мобов " ..
  #Bot.combat.mobs() .. ")")
check(Bot.combat.target == "№3", "номер цели учитывает мирного впереди (получено " ..
  tostring(Bot.combat.target) .. ")")
check(Bot.is_noattack("Захудалый старикашка сидит тут.") == true,
  "память сессии: существо больше не цель")
Bot.noattack_room_clear("400")
check(Bot.is_noattack("Захудалый старикашка сидит тут.") == false,
  "сброс комнаты очищает память")

-- в зоне отказ пишется в её файл (отдельного noattack.lua больше нет)
Bot.save_zone("noatkzone", { steps = { { dir = "юг", room = 400 } } })
Bot.zones["noatkzone"] = nil
Bot.load_zone("noatkzone")
Bot.zone = "noatkzone"
Bot.mobs = { "Захудалый старикашка сидит тут." }
Bot.combat.target = nil
Bot.on_attack_refused()
local nz = Bot.read_zone("noatkzone")
check(nz and nz.noattack and nz.noattack["400"] and
  nz.noattack["400"]["Захудалый старикашка"] == true,
  "отказ в зоне: «не бить» сохранено в файле зоны")
Bot.zone = nil
Bot.zones["noatkzone"] = nil
Bot.mobs = {}

-- ===== 7c-1b. «не бить» без комнаты: плоское имя в noattack файла зоны =====
Bot.state, Bot.zone = "idle", nil
local noatk_flat_file = assert(io.open(Bot.zone_path("noatkflat"), "wb"))
noatk_flat_file:write(table.concat({
  "return {",
  "  mode = \"all\",",
  "  noattack = {",
  "    [\"Шустрая черная\"] = true,",
  "    [\"401\"] = { [\"Сторож правит тут ограду заброшенной могилы\"] = true },",
  "  },",
  "  steps = { { dir = \"юг\", room = 401 }, { dir = \"восток\", room = 402 } },",
  "}",
  "",
}, "\n"))
noatk_flat_file:close()
Bot.zones["noatkflat"] = nil
local flat = Bot.load_zone("noatkflat")
check(flat and flat.noattack_all and flat.noattack_all["Шустрая черная"] == true,
  "файл зоны: имя без комнаты читается в noattack_all")
check(flat and flat.noattack["Шустрая черная"] == nil,
  "файл зоны: имя без комнаты не осталось в комнатном наборе")
check(flat and flat.noattack["401"] and
  flat.noattack["401"]["Сторож правит тут ограду заброшенной могилы"] == true,
  "файл зоны: комнатный набор отделён от имён без комнаты")
Bot.zone = "noatkflat"
Bot.invalidate_rules("noatkflat")
check(Bot.rule_noattack("Шустрая черная сидит тут.", "402") == true,
  "плоское имя: не бью в любой комнате зоны")
check(Bot.rule_noattack("Шустрая черная сидит тут.", "999") == true,
  "плоское имя: не бью и вне комнат маршрута (правило зоны)")
check(Bot.rule_noattack("Сторож правит тут ограду заброшенной могилы.", "401") == true,
  "комнатное имя: не бью в своей комнате")
check(Bot.rule_noattack("Сторож правит тут ограду заброшенной могилы.", "402") == false,
  "комнатное имя: в другой комнате бью")
-- сохранение зоны: смешанный noattack пишется без потерь
Bot.save_zone_rules("noatkflat")
Bot.zones["noatkflat"] = nil
local flat2 = Bot.load_zone("noatkflat")
check(flat2 and flat2.noattack_all["Шустрая черная"] == true and
  flat2.noattack["401"] and
  flat2.noattack["401"]["Сторож правит тут ограду заброшенной могилы"] == true,
  "save_zone: плоские и комнатные имена сохранились")
-- сброс комнаты не трогает имена без комнаты
Bot.zone = "noatkflat"
Bot.invalidate_rules("noatkflat")
Bot.noattack_room_clear("401")
Bot.zones["noatkflat"] = nil
local flat3 = Bot.load_zone("noatkflat")
check(flat3 and flat3.noattack_all["Шустрая черная"] == true,
  "сброс комнаты: имя без комнаты осталось")
check(flat3 and flat3.noattack["401"] == nil,
  "сброс комнаты: комнатный набор очищен")
-- авто-пометка по-прежнему пишет только комнату
Bot.zone = "noatkflat"
Bot.invalidate_rules("noatkflat")
Bot.mark_noattack("402", "Захудалый старикашка сидит тут.")
Bot.zones["noatkflat"] = nil
local flat4 = Bot.load_zone("noatkflat")
check(flat4 and flat4.noattack["402"] and
  flat4.noattack["402"]["Захудалый старикашка"] == true,
  "авто-пометка: пишется по комнате")
check(flat4 and flat4.noattack_all["Захудалый старикашка"] == nil and
  flat4.noattack_all["Шустрая черная"] == true,
  "авто-пометка: имена без комнаты не меняются")
-- перезапись маршрута («запись стоп») сохраняет имена без комнаты
Bot.zone = nil
Bot.record_reset()
Bot.command("запись", "старт noatkflat")
Bot.record.entry = { vnum = "400", dir = "юг", maxdiff = 1 }
Bot.command("запись", "стоп")
Bot.zones["noatkflat"] = nil
local flat5 = Bot.load_zone("noatkflat")
check(flat5 and flat5.noattack_all["Шустрая черная"] == true,
  "перезапись маршрута: имя без комнаты сохранилось")
Bot.zone = nil
Bot.zones["noatkflat"] = nil
Bot.invalidate_rules("noatkflat")
Bot.mobs = {}

-- ===== 7c-1c. перезагрузка скрипта в идущем проходе не теряет правила зоны =====
local old_zone, old_route, old_state = Bot.zone, Bot.route, Bot.state
local old_zones, old_cache = Bot.zones, Bot.rulesCache
Bot.save_zone("reloadrules", {
  mode = "all",
  noattack = { ["504015"] = { ["Закутанная в плащ фигура"] = true } },
  steps = { { dir = "север", room = 504015 } },
})
Bot.load_zone("reloadrules")
local reload_data = Bot.zones["reloadrules"]
Bot.zone, Bot.route, Bot.state = "reloadrules", reload_data, "walk"
Bot.zones, Bot.rulesCache = {}, {}   -- как после Bot.init при перезагрузке скрипта
Bot.noAttack = {}
msdp.ROOM = { VNUM = 504015, NAME = "Засохшее болото", EXITS = {} }
Bot.on_msdp_room()
Bot.mobs = { "Закутанная в плащ фигура стоит тут." }
check(Bot.is_noattack("Закутанная в плащ фигура стоит тут.") == true,
  "перезагрузка скрипта в проходе: noattack активного маршрута действует")
check(#Bot.combat.mobs() == 0,
  "перезагрузка скрипта в проходе: цель из noattack исключена")
local remarked = Bot.mark_noattack("504015", "Закутанная в плащ фигура стоит тут.")
check(remarked == false and Bot.noAttack["504015"] == nil,
  "перезагрузка скрипта в проходе: правило не дублируется в память сессии")
Bot.zone, Bot.route, Bot.state = old_zone, old_route, old_state
Bot.zones, Bot.rulesCache = old_zones, old_cache
Bot.zones["reloadrules"], Bot.rulesCache["reloadrules"] = nil, nil
Bot.mobs = {}
Bot.combat.room = nil
msdp.ROOM = { VNUM = 400, NAME = "Квест", EXITS = {} }
Bot.on_msdp_room()

-- ===== 7c-2. отказ сервера без бота: правила не меняем =====
Bot.state, Bot.zone = "idle", nil
Bot.noAttack = {}
Bot.mobs = { "Захудалый старикашка сидит тут." }
Bot.combat.skipRoom = nil
Bot.combat.attempts = 3
Bot.combat.engagedAt = 0
Bot.on_attack_refused()
check(next(Bot.noAttack) == nil, "простой: отказ не пишет «не бить»")
check(Bot.combat.skipRoom == nil, "простой: комната не пропускается")
check(Bot.combat.attempts == 3, "простой: счётчики боя не трогаются")

Bot.mobs = {}
Bot.on_attack_refused()
check(Bot.combat.skipRoom == nil, "простой без списка существ: комната не пропускается")

-- запись: отказ по-прежнему попадает в record.noattack
Bot.state = "record"
Bot.record.name = "testzone"
Bot.record.noattack = {}
Bot.mobs = { "Захудалый старикашка сидит тут." }
Bot.on_attack_refused()
check(Bot.record.noattack["400"] and
  Bot.record.noattack["400"]["Захудалый старикашка"] == true,
  "запись: отказ запоминается в record.noattack")
Bot.record.name, Bot.record.noattack = nil, {}
Bot.mobs = {}
Bot.state = "walk"

-- ===== 7d. экземпляр зоны уже есть — не ждём entryWait =====
Bot.route = { steps = { { dir = "север", room = 401 } } }
Bot.i = 1
Bot.state = "entry"
Bot.entry = { vnum = "400", dir = "север", maxdiff = 2, title = "Тест" }
Bot.entryDone = true
Bot.entryDeadline = Bot.now() + 5
Bot.paused, Bot.battle = false, false
Bot.deadline, Bot.waitUntil = 0, 0
Bot.mobs = {}
Bot.combat.engagedAt = 0
Bot.combat.skipRoom = nil
sent = {}
Bot.on_zone_cooldown("Башня магов", "33 минуты 58 секунд")
check(Bot.state == "walk", "кулдаун: сразу начинаем проход (состояние " ..
  tostring(Bot.state) .. ")")
check(Bot.entryDeadline == 0, "кулдаун: таймер ожидания сброшен")
Bot.state, Bot.route = "idle", nil

-- ===== 7e. «Для вас уже создан активный экземпляр зоны»: удалить и создать заново =====
local function sent_has(part)
  for _, cmd in ipairs(sent) do
    if tostring(cmd):find(part, 1, true) then return true end
  end
  return false
end
local function setup_entry_retry()
  Bot.route = { steps = { { dir = "войти", room = 402 } } }
  Bot.i = 1
  Bot.state = "entry"
  Bot.entry = { vnum = "400", via = "портал", maxdiff = 3, num = 134, title = "Преисподняя" }
  Bot.entryDone = true
  Bot.entryTryDiff, Bot.entryTried = 3, { [3] = true }
  Bot.entryRetry, Bot.entryDeadline = nil, Bot.now() + 5
  Bot.paused, Bot.battle = false, false
  Bot.deadline, Bot.waitUntil, Bot.lookPending = 0, 0, nil
  Bot.mobs, Bot.combat.engagedAt, Bot.combat.skipRoom = {}, 0, nil
  Bot.groupZone = nil
  sent = {}
end

setup_entry_retry()
check(fireTrigger(Bot.triggers.zoneAlready,
  { "Для вас уже создан активный экземпляр зоны 'Преисподняя'.", "'Преисподняя'" }),
  "экземпляр есть: триггер поставлен")
check(#sent == 0 and Bot.entryRetry and Bot.entryRetry.phase == "wait_delete",
  "экземпляр есть: удаление отложено, «обл удалить» сразу не шлём")
check(Bot.state == "entry", "экземпляр есть: проход пока не начат")
check(Bot.entryDeadline == Bot.now() + Bot.config.entryDeleteDelay +
  Bot.config.entryDeleteWait + Bot.config.entryWait,
  "экземпляр есть: таймаут прохода продлён на задержку, удаление и создание")

-- ответы «уже создан» / «через N минут» во время задержки проход не начинают
Bot.on_zone_already("Преисподняя")
Bot.on_zone_cooldown("Преисподняя", "10 минут")
check(Bot.state == "entry" and #sent == 0,
  "экземпляр есть: во время задержки проход не начинаем")

advance(Bot.config.entryDeleteDelay - 0.5)
check(#sent == 0 and Bot.entryRetry and Bot.entryRetry.phase == "wait_delete",
  "экземпляр есть: до конца задержки удаление не отправлено")
advance(0.5)
check(sent[#sent] == "гг !обл удалить портал" and
  Bot.entryRetry and Bot.entryRetry.phase == "delete",
  "экземпляр есть: после задержки удаляем без сложности (получено " ..
  tostring(sent[#sent]) .. ")")

-- ответы на удаление («уже создан», «через N минут») проход не начинают
Bot.on_zone_already("Преисподняя")
Bot.on_zone_cooldown("Преисподняя", "10 минут")
check(Bot.state == "entry" and #sent == 1,
  "экземпляр есть: во время удаления проход не начинаем")

advance(Bot.config.entryDeleteWait)
check(sent[#sent] == "гг !обл созда портал +3" and
  Bot.entryRetry and Bot.entryRetry.phase == "create",
  "экземпляр есть: после удаления создаём заново (получено " ..
  tostring(sent[#sent]) .. ")")

-- вторая попытка не удалась — проходим существующий
Bot.on_zone_already("'Преисподняя'")
check(Bot.state == "walk", "экземпляр есть: вторая неудача — начинаем проход")
Bot.state, Bot.route, Bot.entry = "idle", nil, nil
Bot.entryRetry, Bot.entryDone, Bot.entryDeadline = nil, false, 0

-- согрупник создал ту же зону за время задержки — удаление отменяем
setup_entry_retry()
Bot.on_zone_already("'Преисподняя'")
check(Bot.entryRetry and Bot.entryRetry.phase == "wait_delete",
  "согрупник: удаление запланировано с задержкой")
check(fireTrigger(Bot.triggers.zoneGroupSpawn,
  { "Мряка создал экземпляр зоны 'Другая зона' (сложность +1).", "Мряка", "Другая зона" }),
  "согрупник: триггер создания зоны поставлен")
check(Bot.state == "entry" and Bot.entryRetry and
  Bot.entryRetry.phase == "wait_delete",
  "согрупник: другая зона удаление не отменяет")
advance(Bot.config.entryDeleteDelay - 0.5)
check(#sent == 0, "согрупник: за полсекунды до удаления команды ещё нет")
fireTrigger(Bot.triggers.zoneGroupSpawn,
  { "Мряка создал экземпляр зоны 'Преисподняя' (сложность +1).", "Мряка", "Преисподняя" })
check(Bot.state == "walk" and Bot.entryRetry == nil and Bot.entryDeadline == 0,
  "согрупник: его зона — удаление отменено, сразу идём в неё")
check(not sent_has("обл удалить"),
  "согрупник: «обл удалить» так и не отправлено")
advance(Bot.config.entryDeleteDelay)
check(not sent_has("обл удалить") and not sent_has("обл созда"),
  "согрупник: отменённый таймер удаления не сработал")
Bot.state, Bot.route, Bot.entry = "idle", nil, nil
Bot.entryRetry, Bot.entryDone, Bot.entryDeadline = nil, false, 0

-- согрупник создал зону до ответа «уже создан»: ответ тоже не запускает удаление
setup_entry_retry()
Bot.state = "walk"
Bot.on_zone_group_spawn("Мряка", "Преисподняя")
Bot.state = "entry"
Bot.entryRetry, Bot.entryDeadline = nil, Bot.now() + 5
sent = {}
Bot.on_zone_already("'Преисподняя'")
check(Bot.state == "walk" and not sent_has("обл удалить"),
  "согрупник раньше ответа: «уже создан» не запускает удаление его зоны")
Bot.state, Bot.route, Bot.entry = "idle", nil, nil
Bot.entryRetry, Bot.entryDone, Bot.entryDeadline = nil, false, 0

-- согрупник создал зону после удаления, пока ждём повторное «созда»
setup_entry_retry()
Bot.on_zone_already("'Преисподняя'")
advance(Bot.config.entryDeleteDelay)
check(sent[#sent] == "гг !обл удалить портал" and
  Bot.entryRetry and Bot.entryRetry.phase == "delete",
  "согрупник после удаления: удаление отправлено, ждём повторное создание")
Bot.on_zone_group_spawn("Мряка", "Преисподняя")
check(Bot.state == "walk" and Bot.entryRetry == nil,
  "согрупник после удаления: повторное создание отменено, идём в его зону")
advance(Bot.config.entryDeleteWait)
check(not sent_has("обл созда"),
  "согрупник после удаления: «обл созда» не отправлено")
Bot.state, Bot.route, Bot.entry = "idle", nil, nil
Bot.entryRetry, Bot.entryDone, Bot.entryDeadline = nil, false, 0

-- нет entry.dir/via: удалить нечем — сразу проход
Bot.route = { steps = { { dir = "войти", room = 402 } } }
Bot.state = "entry"
Bot.entry = { vnum = "400", maxdiff = 1 }
Bot.entryDone, Bot.entryRetry = true, nil
Bot.paused, Bot.battle = false, false
Bot.mobs, Bot.combat.engagedAt, Bot.combat.skipRoom = {}, 0, nil
sent = {}
Bot.on_zone_already("'Преисподняя'")
local delete_sent = sent_has("обл удалить")
check(Bot.state == "walk" and not delete_sent,
  "экземпляр есть: без entry.dir/via — сразу проход, без «удалить»")
Bot.state, Bot.route, Bot.entry = "idle", nil, nil
Bot.entryRetry, Bot.entryDone, Bot.entryDeadline = nil, false, 0

-- ===== 23b. сервер отказал в сложности: +3 → +2 → +1 → обычная → стоп =====
local zd, zt = Bot.parse_zone_diff_refused(
  "Для создания области зоны 'Башня магов' сложности +3 вы должны 10 раз выполнить задание в области сложности +2.")
check(zd == 3 and zt == 10, "сложность: отказ разобран (получено " ..
  tostring(zd) .. "/" .. tostring(zt) .. ")")
local zd2, zt2 = Bot.parse_zone_diff_refused(
  "Для создания области зоны 'Башня магов' сложности +1 вы должны еще 4 раза выполнить задание в области обычной сложности.")
check(zd2 == 1 and zt2 == 4, "сложность: «еще 4 раза» разобрано (получено " ..
  tostring(zd2) .. "/" .. tostring(zt2) .. ")")
local zd0 = Bot.parse_zone_diff_refused(
  "Для создания области зоны 'Башня магов' обычной сложности вы должны 2 раза выполнить задание.")
check(zd0 == 0, "сложность: обычная сложность разобрана (получено " ..
  tostring(zd0) .. ")")
check(Bot.diff_arg(0) == "" and Bot.diff_arg(nil) == "",
  "сложность: 0 = без +N")
Bot.state = "entry"
Bot.entry = { dir = "запад", maxdiff = 3, num = 110, title = "Башня магов" }
Bot.entryDone = true
Bot.entryTryDiff = 3
Bot.entryTried = { [3] = true }
Bot.entryDeadline = 0
Bot.paused = false
Bot.lastFail = ""
sent = {}
Bot.on_zone_diff_refused(3, 10)
check(sent[#sent] == "гг !обл созда запад +2" and Bot.entryTryDiff == 2,
  "сложность: +3 недоступна — пробуем +2 (получено " ..
  tostring(sent[#sent]) .. ")")
Bot.on_zone_diff_refused(2, 10)
check(sent[#sent] == "гг !обл созда запад +1" and Bot.entryTryDiff == 1,
  "сложность: +2 недоступна — пробуем +1")
Bot.on_zone_diff_refused(1, 4)
check(sent[#sent] == "гг !обл созда запад" and Bot.entryTryDiff == 0,
  "сложность: +1 недоступна — пробуем обычную без +N (получено " ..
  tostring(sent[#sent]) .. ")")
Bot.on_zone_diff_refused(0, 4)
check(Bot.state == "idle" and tostring(Bot.lastFail):find("обычная сложность") ~= nil,
  "сложность: обычная недоступна — стоп (получено: " .. tostring(Bot.lastFail) .. ")")

-- entry_begin при maxdiff=0 шлёт команду без +N
Bot.state, Bot.entry, Bot.entryDone = "idle", { dir = "запад", maxdiff = 0, num = 1, title = "Тест" }, false
Bot.entryTryDiff, Bot.entryTried, Bot.entryDeadline = nil, nil, 0
sent = {}
Bot.entry_begin()
check(sent[#sent] == "гг !обл созда запад",
  "старт: обычная сложность — без +N (получено " .. tostring(sent[#sent]) .. ")")
Bot.state, Bot.entry, Bot.entryDone, Bot.entryDeadline = "idle", nil, false, 0

-- вне entry отказ игнорируется
Bot.state = "idle"
Bot.entry = { dir = "запад", maxdiff = 3 }
sent = {}
Bot.on_zone_diff_refused(3, 10)
check(#sent == 0, "сложность: вне entry не трогаем")
Bot.entry, Bot.entryTryDiff, Bot.entryTried = nil, nil, nil

-- ===== 23c. сложность на старте: зона+N (у каждой зоны своя) =====
local function reset_diff_start_test()
  Bot.state, Bot.zone, Bot.route, Bot.i = "idle", nil, nil, 0
  Bot.queue, Bot.zoneDiff = {}, nil
  Bot.requiresTried, Bot.depPending = {}, false
  Bot.entry, Bot.entryDone, Bot.entryRetry, Bot.entryDeadline = nil, false, nil, 0
  Bot.entryStartDiff, Bot.entryTryDiff, Bot.entryTried = nil, nil, nil
  Bot.paused, Bot.battle = false, false
  Bot.resume, Bot.lastFail = nil, ""
  sent = {}
end
Bot.save_zone("cdiff1", {
  entry = { vnum = "100", dir = "запад", maxdiff = 3, num = 1, title = "СД1" },
  steps = { { dir = "юг", room = 101 } },
})
Bot.save_zone("cdiff2", {
  entry = { vnum = "100", dir = "запад", maxdiff = 3, num = 2, title = "СД2" },
  steps = { { dir = "юг", room = 102 } },
})
Bot.save_zone("cdiff3", {
  entry = { vnum = "100", dir = "запад", maxdiff = 2, num = 3, title = "СД3" },
  steps = { { dir = "юг", room = 103 } },
})
Bot.zones["cdiff1"], Bot.zones["cdiff2"], Bot.zones["cdiff3"] = nil, nil, nil
msdp.ROOM = { VNUM = 100, NAME = "Старт", AREA = "Старт", EXITS = {} }
Bot.on_msdp_room()

reset_diff_start_test()
Bot.command("старт", "cdiff1+1")
check(Bot.zone == "cdiff1" and Bot.state == "entry" and
  sent[#sent] == "гг !обл созда запад +1",
  "старт+сложность: +1 указан явно (получено " .. tostring(sent[#sent]) .. ")")
check(Bot.entryTryDiff == 1, "старт+сложность: попытка +1")
sent = {}
Bot.on_zone_diff_refused(1, 4)
check(Bot.state == "idle" and #sent == 0 and
  tostring(Bot.lastFail):find("сложность +1", 1, true) ~= nil,
  "старт+сложность: явный +1 при отказе — стоп без перебора ниже")

reset_diff_start_test()
Bot.command("старт", "cdiff1+0")
check(Bot.zone == "cdiff1" and Bot.state == "entry" and
  sent[#sent] == "гг !обл созда запад",
  "старт+сложность: +0 — обычная без +N (получено " .. tostring(sent[#sent]) .. ")")
check(Bot.entryTryDiff == 0, "старт+сложность: попытка 0")

reset_diff_start_test()
Bot.command("старт", "cdiff1+1 cdiff2+0 cdiff3")
check(Bot.zone == "cdiff1" and sent[#sent] == "гг !обл созда запад +1",
  "старт+сложность: очередь — первая зона с +1")
check(#Bot.queue == 2 and Bot.queue[1] == "cdiff2" and Bot.queue[2] == "cdiff3",
  "старт+сложность: остальные зоны в очереди")
Bot.next_zone()
check(Bot.zone == "cdiff2" and sent[#sent] == "гг !обл созда запад",
  "старт+сложность: вторая зона с +0 (получено " .. tostring(sent[#sent]) .. ")")
Bot.next_zone()
check(Bot.zone == "cdiff3" and sent[#sent] == "гг !обл созда запад +2",
  "старт+сложность: третья без суффикса — перебор от maxdiff +2")

Bot.save_zone("cdiffdep", {
  entry = { vnum = "100", dir = "север", maxdiff = 3, num = 4, title = "СДДеп" },
  steps = { { dir = "юг", room = 104 } },
})
Bot.save_zone("cdifftarget", {
  entry = { vnum = "200", dir = "запад", maxdiff = 2, num = 5, title = "СДЦель" },
  requires = { "cdiffdep" },
  steps = { { dir = "юг", room = 105 } },
})
Bot.zones["cdiffdep"], Bot.zones["cdifftarget"] = nil, nil
reset_diff_start_test()
Bot.command("старт", "cdifftarget+1")
check(Bot.zone == "cdiffdep" and sent[#sent] == "гг !обл созда север +3",
  "старт+сложность: зависимость не получает чужой +1 (получено " ..
  tostring(sent[#sent]) .. ")")
check(Bot.queue[1] == "cdifftarget",
  "старт+сложность: цель с +1 осталась в очереди")

reset_diff_start_test()
Bot.loop = { list = { "cdiff1" }, idx = 0, deleteAt = {}, diff = { cdiff1 = 1 } }
Bot.circle_start("cdiff1")
check(Bot.zone == "cdiff1" and sent[#sent] == "гг !обл созда запад +1",
  "круг: сложность +1 применяется при старте зоны (получено " ..
  tostring(sent[#sent]) .. ")")
reset_diff_start_test()
Bot.circle_start("cdiff1")
check(Bot.zone == "cdiff1" and sent[#sent] == "гг !обл созда запад +1",
  "круг: сложность +1 применяется повторно")
Bot.loop = { list = {}, idx = 0, deleteAt = {}, diff = {} }
reset_diff_start_test()

-- ===== 7e. действия из маршрута — как ввод из командной строки =====
expanded = {}
sent = {}
Bot.cast_reset()
check(Bot.run_action("оов шкаф") == true, "действие: отправлено")
check(expanded[#expanded] == "оов шкаф",
  "действие раскрывается через expandAlias (получено: " ..
  tostring(expanded[#expanded]) .. ")")
check(#sent == 0,
  "без каста действие не чистит очередь (не отменяет «взя все»)")
-- в кулдауне каста действие сначала снимает очередь
Bot.castUntil = NOW + 2
sent = {}
Bot.run_action("оов шкаф")
check(sent[1] == "очистить", "перед действием в каст уходит «очистить» (получено: " ..
  tostring(sent[1]) .. ")")
check(Bot.casting() == false, "после очистки окно каста сброшено")
Bot.config.clearBeforeAction = false
Bot.castUntil = NOW + 2
sent = {}
Bot.run_action("оов шкаф")
check(#sent == 0, "clearBeforeAction=false — очередь не чистим")
Bot.config.clearBeforeAction = true
Bot.cast_reset()
Bot.config.expandActions = false
expanded = {}
sent = {}
Bot.run_action("оов шкаф")
check(#expanded == 0 and sent[#sent] == "оов шкаф",
  "expandActions=false — прямой send")
Bot.config.expandActions = true
expanded = {}
sent = {}
sowvar.dir = nil
Bot.run_action("север")
check(#expanded == 0 and sent[#sent] == "север", "ход алиасом не раскрывается")
check(sowvar.dir == "север", "ход по-прежнему выставляет sowvar.dir для триггера двери")

-- шаг-действие в маршруте идёт через run_action
Bot.route = { steps = { { cmd = "оов шкаф", room = 700 } } }
Bot.i = 1
Bot.state = "walk"
Bot.expect, Bot.awaiting = nil, false
Bot.deadline, Bot.waitUntil = 0, 0
Bot.paused, Bot.battle = false, false
Bot.mobs = {}
Bot.doorAttempts = 0
Bot.walk_repair = nil
msdp.ROOM = { VNUM = 700, NAME = "Шкаф", EXITS = {} }
Bot.act_retry = 0
Bot.act_wait = nil
expanded = {}
sent = {}
Bot.walk.pulse()
check(expanded[#expanded] == "оов шкаф", "шаг-действие выполняется через алиасы")
Bot.state, Bot.route = "idle", nil

-- ===== 7f. ошибка в тике не останавливает бота =====
local realPanel = Bot.panelUpdate
Bot.lastError = ""
Bot.panelUpdate = function() error("тестовая ошибка из панели") end
local beforeTick = Bot.timers.tick
advance(1.5)
check(tostring(Bot.lastError):find("тестовая ошибка") ~= nil,
  "ошибка в тике видна в логе (получено: " .. tostring(Bot.lastError) .. ")")
check(Bot.timers.tick ~= beforeTick, "тик пере-планирован после ошибки")
Bot.panelUpdate = realPanel
Bot.lastError = ""

-- ===== 7g. ошибка колбэка Bot.later видна и не ломает бота =====
Bot.lastError = ""
Bot.later(0.1, "тест", function() error("бум в колбэке") end)
advance(0.2)
check(tostring(Bot.lastError):find("бум в колбэке") ~= nil,
  "ошибка колбэка попала в лог (получено: " .. tostring(Bot.lastError) .. ")")
Bot.lastError = ""

-- ===== 7h. бой: перед второй попыткой обновляем комнату =====
msdp.ROOM = { VNUM = 400, NAME = "Квест", EXITS = {} }
Bot.on_msdp_room()
Bot.noAttack = {}
Bot.mobs = { "Равнинный тролль стоит тут." }
Bot.playerInRoom = false
Bot.state = "walk"
Bot.route = { steps = { { dir = "юг", room = 401 } } }
Bot.i = 1
Bot.expect, Bot.awaiting = nil, false
Bot.deadline, Bot.waitUntil = 0, 0
Bot.paused, Bot.battle = false, false
Bot.doorAttempts = 0
Bot.walk_repair = nil
Bot.combat.room = "400"
Bot.combat.attempts = 1
Bot.combat.needRefresh = true
Bot.combat.refreshed = nil
Bot.combat.skipRoom = nil
Bot.combat.engagedAt = 0
Bot.combat.attacked = nil
sent = {}
Bot.combat.engage()
check(sent[#sent] == "look краткий",
  "бой: вместо слепого удара обновляем комнату (получено: " ..
  tostring(sent[#sent]) .. ")")
Bot.mobs = {}
Bot.combat.engagedAt = 0
Bot.combat.needRefresh = nil
sent = {}
check(Bot.combat.engage() == nil, "бой: свежая комната без мобов — не бьём")
Bot.state, Bot.route = "idle", nil

-- ===== 7i. добиваем всех мобов комнаты, а не один удар =====
Bot.state = "walk"
Bot.zone = nil
Bot.route = { steps = { { dir = "юг", room = 402 } } }
Bot.i = 1
Bot.expect, Bot.awaiting = nil, false
Bot.paused, Bot.battle = false, false
Bot.deadline, Bot.waitUntil = 0, 0
Bot.combat.room = nil
Bot.combat.attacked = nil
Bot.combat.attempts = 0
Bot.combat.needRefresh = nil
Bot.combat.lastCount = nil
Bot.combat.refreshed = nil
Bot.combat.skipRoom = nil
Bot.combat.engagedAt = 0
Bot.config.skipFightWithPlayer = false
msdp.ROOM = { VNUM = 402, NAME = "Зал", EXITS = {} }
Bot.on_msdp_room()
Bot.mobs = {
  "Равнинный тролль стоит тут.",
  "Маленький зайчик щиплет здесь травку.",
  "Олень перебирает здесь копытами.",
}
Bot.playerInRoom = false
Bot.combat.on_room_block()
sent = {}
check(Bot.combat.should_fight() == true, "добивание: есть цели — бой разрешён")
Bot.combat.engage()
check(sent[#sent] == "clear:" .. attack_cmd, "добивание: первый удар отправлен")
check(Bot.combat.attacked == true and Bot.combat.needRefresh == true,
  "добивание: после удара нужен свежий блок комнаты")
-- бой закончился, свежий look показывает двух оставшихся мобов
Bot.battle, Bot.combat.engagedAt = false, 0
Bot.combat.on_battle_end()
Bot.mobs = {
  "Маленький зайчик щиплет здесь травку.",
  "Олень перебирает здесь копытами.",
}
Bot.combat.on_room_block()
check(Bot.combat.needRefresh == nil, "добивание: свежий блок снял ожидание look")
check(Bot.combat.attempts == 0, "добивание: прогресс сбросил счётчик попыток")
check(Bot.combat.should_fight() == true,
  "добивание: в той же комнате остались мобы — бой снова разрешён")
sent = {}
Bot.combat.engage()
check(sent[#sent] == "clear:" .. attack_cmd,
  "добивание: второй удар по оставшимся мобам отправлен (получено: " ..
  tostring(sent[#sent]) .. ")")
-- бой закончился, свежий блок пуст — идём дальше
Bot.battle, Bot.combat.engagedAt = false, 0
Bot.combat.on_battle_end()
Bot.mobs = {}
Bot.combat.on_room_block()
check(Bot.combat.should_fight() == false,
  "добивание: свежий пустой блок — бой не нужен")
sent = {}
Bot.combat.engage()
check(#sent == 0, "добивание: повторный engage без целей ничего не шлёт")
-- в другой комнате снова можно
msdp.ROOM = { VNUM = 403, NAME = "Другая", EXITS = {} }
Bot.on_msdp_room()
Bot.mobs = { "Равнинный тролль стоит тут." }
Bot.combat.on_room_block()
check(Bot.combat.should_fight() == true,
  "добивание: в другой комнате бой снова разрешён")
Bot.mobs = {}
Bot.state, Bot.route = "idle", nil

-- ===== 7j. не убитые после лимита попыток мобы — идём дальше =====
Bot.state = "idle"
Bot.zone = nil
Bot.route = nil
Bot.mobs = { "Равнинный тролль стоит тут." }
Bot.playerInRoom = false
msdp.ROOM = { VNUM = 404, NAME = "Тупик", EXITS = {} }
Bot.on_msdp_room()
Bot.combat.room = "404"
Bot.combat.attempts = 0
Bot.combat.needRefresh = nil
Bot.combat.lastCount = nil
Bot.combat.refreshed = nil
Bot.combat.skipRoom = nil
Bot.combat.engagedAt = 0
Bot.combat.attacked = nil
Bot.battle = false
Bot.combat.on_room_block()
local unproductive = 0
for round = 1, 3 do
  sent = {}
  Bot.combat.needRefresh = nil
  Bot.combat.refreshed = nil
  Bot.combat.engagedAt = 0
  Bot.combat.engage()
  if sent[#sent] == "clear:" .. attack_cmd then unproductive = unproductive + 1 end
  -- блок комнаты пришёл, но число целей не изменилось
  Bot.combat.on_room_block()
end
check(unproductive == 3, "лимит: три неудачных удара отправлены (получено " ..
  tostring(unproductive) .. ")")
Bot.combat.engagedAt = 0
Bot.combat.needRefresh = nil
Bot.combat.engage()
check(Bot.combat.skipRoom == "404", "лимит: после 3 неудач комната пропущена")
check(Bot.combat.should_fight() == false, "лимит: в пропущенной комнате не бьём")
Bot.mobs = {}
Bot.state, Bot.route = "idle", nil

-- ===== 7k. mode=list: добиваем все цели комнаты до шага =====
Bot.state = "walk"
Bot.save_zone("killall_list", {
  mode = "list",
  kill = { ["Ученик магов"] = true, ["Пещерная тварь"] = true },
  steps = { { dir = "юг", room = 405 } },
})
Bot.zones["killall_list"] = nil
Bot.load_zone("killall_list")
Bot.zone = "killall_list"
Bot.route = { steps = { { dir = "юг", room = 405 } }, mode = "list",
  kill = { ["Ученик магов"] = true, ["Пещерная тварь"] = true } }
Bot.i = 1
Bot.expect, Bot.awaiting = nil, false
Bot.paused, Bot.battle = false, false
Bot.deadline, Bot.waitUntil = 0, 0
msdp.ROOM = { VNUM = 405, NAME = "Зал", EXITS = {} }
Bot.on_msdp_room()
Bot.mobs = {
  "Равнинный тролль стоит тут.",
  "Ученик магов бормочет заклинание.",
  "Пещерная тварь стоит здесь.",
}
Bot.playerInRoom = false
Bot.combat.room = nil
Bot.combat.attempts = 0
Bot.combat.needRefresh = nil
Bot.combat.lastCount = nil
Bot.combat.refreshed = nil
Bot.combat.skipRoom = nil
Bot.combat.engagedAt = 0
Bot.combat.attacked = nil
Bot.combat.on_room_block()
check(#Bot.combat.mobs() == 2, "list: в целях две цели (получено " ..
  tostring(#Bot.combat.mobs()) .. ")")
sent = {}
Bot.combat.engage()
check(#sent == 1, "list: первая цель атакована")
Bot.battle, Bot.combat.engagedAt = false, 0
Bot.combat.on_battle_end()
Bot.mobs = {
  "Равнинный тролль стоит тут.",
  "Пещерная тварь стоит здесь.",
}
Bot.combat.on_room_block()
check(Bot.combat.should_fight() == true, "list: осталась цель — бьём дальше")
Bot.combat.engagedAt = 0
sent = {}
Bot.combat.engage()
check(#sent == 1, "list: вторая цель атакована")
Bot.battle, Bot.combat.engagedAt = false, 0
Bot.combat.on_battle_end()
Bot.mobs = { "Равнинный тролль стоит тут." }
Bot.combat.on_room_block()
check(Bot.combat.should_fight() == false,
  "list: остался только не-целевой моб — идём дальше")
Bot.mobs = {}
Bot.zone = nil
Bot.zones["killall_list"] = nil
Bot.invalidate_rules("killall_list")
Bot.state, Bot.route = "idle", nil

-- ===== 7m. noattack и игрок не мешают добить остальных =====
Bot.state = "idle"
Bot.save_zone("allfilter", {
  mode = "all",
  noattack_all = { ["Мирный страж"] = true },
  steps = { { dir = "юг", room = 408 } },
})
Bot.zones["allfilter"] = nil
Bot.load_zone("allfilter")
Bot.zone = "allfilter"
Bot.mobs = {
  "Мирный страж стоит тут.",
  "Фаэри Мералион летает здесь.",
  "Злой орк стоит тут.",
}
sowvar.assist_who = { ["Мералион"] = "Мералион" }
Bot.playerInRoom = false
msdp.ROOM = { VNUM = 408, NAME = "Двор", EXITS = {} }
Bot.on_msdp_room()
Bot.combat.room = nil
Bot.combat.attempts = 0
Bot.combat.needRefresh = nil
Bot.combat.lastCount = nil
Bot.combat.refreshed = nil
Bot.combat.skipRoom = nil
Bot.combat.engagedAt = 0
Bot.combat.attacked = nil
Bot.battle = false
local filt = Bot.combat.mobs()
check(#filt == 1 and filt[1].name == "Злой орк стоит тут.",
  "фильтр: noattack и игрок исключены, цель одна (получено " ..
  tostring(#filt) .. ")")
check(Bot.combat.should_fight() == true, "фильтр: оставшаяся цель бьётся")
Bot.mobs = {
  "Мирный страж стоит тут.",
  "Фаэри Мералион летает здесь.",
}
Bot.combat.on_room_block()
check(Bot.combat.should_fight() == false,
  "фильтр: остались только noattack и игрок — идём дальше")
Bot.mobs = {}
sowvar.assist_who = nil
Bot.zone = nil
Bot.zones["allfilter"] = nil
Bot.invalidate_rules("allfilter")

-- ===== 7n. отказ атаки: следующая цель в той же комнате бьётся =====
Bot.state = "walk"
Bot.zone = nil
Bot.route = { steps = { { dir = "юг", room = 409 } } }
Bot.i = 1
Bot.expect, Bot.awaiting = nil, false
Bot.paused, Bot.battle = false, false
Bot.deadline, Bot.waitUntil = 0, 0
Bot.lookPending = nil
Bot.walk_repair = nil
msdp.ROOM = { VNUM = 409, NAME = "Лагерь", EXITS = {} }
Bot.on_msdp_room()
Bot.mobs = {
  "Захудалый старикашка сидит тут.",
  "Злой орк стоит тут.",
}
Bot.playerInRoom = false
Bot.combat.room = "409"
Bot.combat.attempts = 0
Bot.combat.needRefresh = nil
Bot.combat.lastCount = nil
Bot.combat.refreshed = nil
Bot.combat.skipRoom = nil
Bot.combat.engagedAt = 0
Bot.combat.attacked = nil
Bot.noAttack = {}
Bot.combat.on_room_block()
sent = {}
Bot.on_attack_refused()
check(Bot.is_noattack("Захудалый старикашка сидит тут.") == true,
  "отказ: первая цель помечена noattack")
local rest = Bot.combat.mobs()
check(#rest == 1 and rest[1].name == "Злой орк стоит тут.",
  "отказ: в целях осталась вторая цель (получено " .. tostring(#rest) .. ")")
check(sent[#sent] == "clear:" .. attack_cmd,
  "отказ: следующая цель в комнате атакована (получено: " ..
  tostring(sent[#sent]) .. ")")
Bot.mobs = {}
Bot.noAttack = {}
Bot.state, Bot.route = "idle", nil
Bot.i = 0

-- ===== 7n-1. отказ атаки при уже известном noattack (барьер) =====
Bot.state = "walk"
Bot.save_zone("noatkbarrier", {
  mode = "all",
  noattack_all = { ["Плотный магический барьер закрывает проход"] = true },
  steps = { { dir = "юг", room = 410 } },
})
Bot.zones["noatkbarrier"] = nil
Bot.load_zone("noatkbarrier")
Bot.zone = "noatkbarrier"
Bot.route = { steps = { { dir = "юг", room = 410 } } }
Bot.i = 1
Bot.expect, Bot.awaiting = nil, false
Bot.paused, Bot.battle = false, false
Bot.deadline, Bot.waitUntil = 0, 0
Bot.lookPending = nil
Bot.walk_repair = nil
Bot.cast_reset()
Bot.hp, Bot.hpMax, Bot.mv, Bot.mvMax = 1000, 1000, 1000, 1000
Bot.config.restBelow, Bot.config.lowHpPercent = 0, 0
msdp.ROOM = { VNUM = 410, NAME = "Стена", EXITS = {} }
Bot.on_msdp_room()
Bot.mobs = {
  "Рыцарь Дол Амрота стоит тут.",
  "Тяжеловооруженный воин-Нолдор стоит тут.",
  "Плотный магический барьер закрывает проход на юг и запад.",
}
Bot.playerInRoom = false
Bot.combat.room = "410"
Bot.combat.attempts = 0
Bot.combat.needRefresh = nil
Bot.combat.lastCount = nil
Bot.combat.refreshed = nil
Bot.combat.skipRoom = nil
Bot.combat.engagedAt = 0
Bot.combat.attacked = nil
Bot.noAttack = {}
Bot.combat.on_room_block()
sent = {}
Bot.on_attack_refused()
check(Bot.is_noattack("Плотный магический барьер закрывает проход на юг и запад.") == true,
  "барьер: уже в noattack")
check(Bot.is_noattack("Рыцарь Дол Амрота стоит тут.") == false and
  Bot.is_noattack("Тяжеловооруженный воин-Нолдор стоит тут.") == false,
  "барьер: отказ не добавил других мобов в noattack")
check(Bot.noAttack["410"] == nil and #Bot.combat.mobs() == 2,
  "барьер: цели комнаты не изменились")
check((function()
  local z = Bot.read_zone("noatkbarrier")
  return z and z.noattack and z.noattack["410"] == nil
end)(), "барьер: файл зоны не пополнился чужими noattack")
check(#sent == 0, "барьер: отказ не запускает следующую атаку")
Bot.mobs = {}
Bot.noAttack = {}
Bot.zone = nil
Bot.zones["noatkbarrier"] = nil
Bot.invalidate_rules("noatkbarrier")
Bot.state, Bot.route = "idle", nil
Bot.i = 0

-- ===== 7l. свежий блок комнаты: не уходим и не бьём по старому списку =====
Bot.state = "walk"
Bot.zone = nil
Bot.route = {
  steps = {
    { dir = "север", room = 406 },
    { dir = "восток", room = 407 },
  },
}
Bot.i = 1
Bot.expect, Bot.awaiting = nil, false
Bot.paused, Bot.battle = false, false
Bot.deadline, Bot.waitUntil = 0, 0
Bot.lookPending = nil
Bot.walk_repair = nil
Bot.blind = false
Bot.rest.active = false
Bot.set_room_fight(false)
Bot.mobs = {}
Bot.playerInRoom = false
Bot.lastRoomVnum = "405"
Bot.combat.room = nil
Bot.combat.attempts = 0
Bot.combat.needRefresh = nil
Bot.combat.lastCount = nil
Bot.combat.refreshed = nil
Bot.combat.skipRoom = nil
Bot.combat.engagedAt = 0
Bot.combat.attacked = nil
Bot.paused = false
msdp.ROOM = { VNUM = 405, NAME = "Старт", EXITS = {} }
Bot._roomBlockAuto = false
Bot.on_msdp_room()
Bot.roomBlockVnum, Bot.roomBlockAt = "405", Bot.now()
Bot.walk.roomWait = nil
sent = {}
Bot.tick(Bot.gen)
check(sent[#sent] == "север", "блок: ход север отправлен (получено: " ..
  tostring(sent[#sent]) .. ")")
-- пришли в 406: MSDP уже новый, но блока комнаты ещё нет
msdp.ROOM = { VNUM = 406, NAME = "Пустая", EXITS = {} }
Bot.on_msdp_room()
sent = {}
Bot.walk.pulse()
check(#sent == 0 and Bot.expect == nil,
  "блок: без блока новой комнаты дальше не идём (получено: " ..
  tostring(sent[#sent]) .. ")")
-- пришёл блок с мобом — бой начинается, а не следующий ход
Bot.config.mobSource = "text"
sent = {}
room_block("Пустая", { "Равнинный тролль стоит тут." })
prompt(PEACE)
check(sent[#sent] == "clear:" .. attack_cmd,
  "блок: после свежего блока с мобом сначала бой (получено: " ..
  tostring(sent[#sent]) .. ")")
-- после боя без lookAfterBattle бот сам запрашивает свежий блок, а не уходит
local realLookAfter = Bot.config.lookAfterBattle
Bot.config.lookAfterBattle = false
Bot.combat.engagedAt = 0
sent = {}
prompt(BATTLE)
prompt(PEACE)
check(sent[#sent] == "look краткий",
  "блок: после боя без свежего блока запрашиваем look (получено: " ..
  tostring(sent[#sent]) .. ")")
Bot.config.lookAfterBattle = realLookAfter
Bot.config.mobSource = "color"
Bot._roomBlockAuto = true
Bot.state, Bot.route = "idle", nil
Bot.i = 0
Bot.lookPending = nil
Bot.mobs = {}

-- ===== 8. блок: дубли мобов, служебные строки, события вне блока =====
Bot.state = "walk"
Bot.config.mobSource = "text"
Bot.mobs, Bot.segment.lines = {}, {}
Bot.block.open, Bot.block.lines = false, {}
feed("Олень ускакал на юг.")                 -- событие вне блока
check(#Bot.block.lines == 0, "событие вне блока не цель")
room_block("Тропинка в саду", {
  "Олень перебирает здесь копытами.",
  "Олень перебирает здесь копытами.",        -- два одинаковых моба
  "[Зона, на север: Затерянный остров, ур. 15-25]",
  "(mapper): Adding open door to the west",
  "+---+   +---+",
  "Маленький зайчик щиплет здесь травку.",
})
prompt(PEACE)
check(#Bot.mobs == 3, "в цели попали только строки содержимого (получено " ..
  tostring(#Bot.mobs) .. ")")
check(Bot.mobs[1] == Bot.mobs[2], "одинаковые строки мобов не схлопнулись")
check(Bot.block.open == false, "блок закрыт промптом")

-- ===== 9. отдых по выносливости =====
Bot.route = { steps = { { dir = "юг", room = 250 }, { dir = "юг", room = 251 } } }
Bot.i = 1
Bot.state = "walk"
Bot.expect, Bot.awaiting = nil, false
Bot.deadline, Bot.waitUntil = 0, 0
Bot.paused, Bot.battle = false, false
Bot.mobs, Bot.segment.lines = {}, {}
Bot.combat.engagedAt = 0
Bot.walk_repair = nil
Bot.config.restBelow = 500
Bot.config.restAbove = 0.85
Bot.mv, Bot.mvMax = 120, 2000
Bot.rest.active = false
sent = {}
Bot.walk.pulse()
check(sent[#sent] == "отдых", "при низкой выносливости шлём отдых (получено: " ..
  tostring(sent[#sent]) .. ")")
check(Bot.rest.active == true, "режим отдыха включён")
Bot.mv = 1800
check(Bot.rest_tick() == false, "отдых закончился при достижении цели")
check(sent[#sent] == "встать", "после отдыха встаём")
Bot.config.restBelow = 0

-- ===== 10. стоп по низкому HP =====
Bot.config.lowHpPercent = 0.3
Bot.hp, Bot.hpMax = 100, 1000
Bot.route = { steps = { { dir = "юг", room = 250 } } }
Bot.i = 1
Bot.state = "walk"
Bot.expect, Bot.awaiting = nil, false
Bot.waitUntil, Bot.deadline, Bot.battle = 0, 0, false
Bot.paused = false
Bot.mobs, Bot.segment.lines = {}, {}
Bot.combat.engagedAt = 0
Bot.rest.active = false
Bot.walk_repair = nil
sent = {}
Bot.walk.pulse()
check(Bot.state == "idle", "при низком HP бот останавливается")
check(Bot.lastFail:find("HP") ~= nil, "причина остановки — HP")
Bot.config.lowHpPercent = 0
Bot.hp, Bot.hpMax = 1000, 1000

-- ===== 11. рассинхрон карты: recovery не строится =====
Bot.route = { steps = { { dir = "юг", room = 401 } } }
Bot.i = 1
Bot.state = "walk"
Bot.expect, Bot.awaiting = nil, false
Bot.recover = { step = 0, count = 0, fails = 0 }
Bot.deadline, Bot.waitUntil = 0, 0
Bot.paused, Bot.battle = false, false
Bot.mobs, Bot.segment.lines = {}, {}
Bot.lastFail = ""
msdp.ROOM = { VNUM = 400, NAME = "Старт", EXITS = {} }
Bot.on_msdp_room()
map.currentRoom = 400
getRoomIDbyHash = function(h) return tonumber(h) end
getPath = function() speedWalkDir = { "север" } end
getRoomHashByID = function() return "999" end   -- карта стоит не там, где игрок
sent = {}
Bot.walk.pulse()
msdp.ROOM = { VNUM = 777, NAME = "Куда-то", EXITS = {} }
Bot.on_msdp_room()
check(Bot.state == "idle", "при рассинхроне карты бот останавливается")
check(Bot.lastFail:find("карта стоит") ~= nil,
  "сообщение про рассинхрон карты (получено: " .. tostring(Bot.lastFail) .. ")")

-- ===== 12. msdp.ROOM.EXITS как предпроверка хода =====
local function try_move(exits, dir, room)
  Bot.route = { steps = { { dir = dir, room = room } } }
  Bot.i = 1
  Bot.state = "walk"
  Bot.expect, Bot.awaiting = nil, false
  Bot.recover = { step = 0, count = 0, fails = 0 }
  Bot.deadline, Bot.waitUntil = 0, 0
  Bot.paused, Bot.battle = false, false
  Bot.mobs, Bot.segment.lines = {}, {}
  Bot.block.open, Bot.block.lines = false, {}
  Bot.combat.engagedAt = 0
  Bot.rest.active, Bot.walk_repair = false, nil
  Bot.config.restBelow, Bot.config.lowHpPercent = 0, 0
  Bot.lastFail = ""
  msdp.ROOM = { VNUM = 500, NAME = "Площадка", EXITS = exits }
  Bot.on_msdp_room()
  sent = {}
  Bot.walk.pulse()
  return sent[#sent]
end

check(try_move({ N = 501, S = 500 }, "север", 501) == "север",
  "EXITS: выход совпал с VNUM маршрута — идём")
check(Bot.expect == "501", "EXITS: ждём VNUM из маршрута")

try_move({ N = 999 }, "север", 501)
check(Bot.state == "idle" and tostring(Bot.lastFail):find("маршрут устарел") ~= nil,
  "EXITS: выход ведёт в другой VNUM — маршрут устарел (получено: " ..
  tostring(Bot.lastFail) .. ")")

check(try_move({ E = 505 }, "север", 501) == "север",
  "EXITS: выход не показан — пробуем всё равно")

-- ===== 12b. динамический выход: VNUM есть в маршруте — продолжаем с него =====
local djump = {
  steps = {
    { dir = "запад", room = 160017 },
    { dir = "запад", room = 160016 },
    { dir = "восток", room = 160017 },
    { dir = "восток", room = 160002 },
    { dir = "юг", room = 160016 },
    { dir = "восток", room = 160023 },
  },
}
local function dyn_move(i, vnum, exits)
  Bot.route = djump
  Bot.i = i
  Bot.state = "walk"
  Bot.expect, Bot.awaiting = nil, false
  Bot.recover = { step = 0, count = 0, fails = 0 }
  Bot.deadline, Bot.waitUntil = 0, 0
  Bot.paused, Bot.battle = false, false
  Bot.mobs = {}
  Bot.walk_repair, Bot.jump = nil, nil
  Bot.doorAttempts = 0
  Bot.combat.engagedAt = 0
  Bot.config.restBelow, Bot.config.lowHpPercent = 0, 0
  Bot.config.dynamicResyncLimit = 3
  Bot.lastFail = ""
  msdp.ROOM = { VNUM = vnum, NAME = "Комната", EXITS = exits or {} }
  Bot.on_msdp_room()
  sent = {}
  Bot.walk.pulse()
end

dyn_move(6, 160016, { ["восток"] = 160017 })
check(sent[#sent] == "восток", "динамический выход: ход всё равно отправлен")
check(Bot.expect == "160017", "динамический выход: ждём фактический VNUM")
check(Bot.jump ~= nil and Bot.jump.resume == 4,
  "динамический выход: сверка на шаг 4 (получено " ..
  tostring(Bot.jump and Bot.jump.resume) .. ")")
msdp.ROOM = { VNUM = 160017, NAME = "Комната", EXITS = {} }
Bot.on_msdp_room()
check(Bot.i == 4, "динамический выход: продолжаем с шага 4 (получено " ..
  tostring(Bot.i) .. ")")
check(Bot.jump == nil, "динамический выход: сверка сброшена")

-- тот же VNUM вне маршрута — стоп
dyn_move(6, 160016, { ["восток"] = 160099 })
check(Bot.state == "idle" and Bot.lastFail:find("160099") ~= nil,
  "динамический выход: VNUM нет в маршруте — стоп (получено: " ..
  tostring(Bot.lastFail) .. ")")

-- повторные сверки в тот же VNUM — стоп по лимиту
Bot.jumpCounts = {}
for n = 1, 3 do
  dyn_move(6, 160016, { ["восток"] = 160017 })
  check(Bot.state == "walk", "динамический выход: сверка " .. n .. "/3")
end
dyn_move(6, 160016, { ["восток"] = 160017 })
check(Bot.state == "idle" and Bot.lastFail:find("зациклилась") ~= nil,
  "динамический выход: после лимита — стоп (получено: " ..
  tostring(Bot.lastFail) .. ")")
Bot.jumpCounts, Bot.state = nil, "idle"

-- ===== 13. запись: очередь ходов, отложенные шаги, пауза =====
Bot.state = "idle"
Bot.config.waitAfterMove = 3
Bot.command("запись", "старт qzone")
check(Bot.state == "record", "запись qzone начата")

-- быстрый ввод: два хода до подтверждений
Bot.record_on_send("юг")
Bot.record_on_send("восток")
check(#Bot.record.queue == 2, "два хода в очереди (получено " ..
  tostring(#Bot.record.queue) .. ")")

-- действие, набранное до подтверждения ходов, откладывается
Bot.record_action("кзаб все")
check(#Bot.record.deferred == 1 and #Bot.record.steps == 0,
  "действие отложено до подтверждения ходов")

msdp.ROOM = { VNUM = 601, NAME = "A", EXITS = {} }
Bot.on_msdp_room()
check(#Bot.record.steps == 1 and Bot.record.steps[1].room == "601" and
  #Bot.record.queue == 1, "первый ход подтверждён, второй ждёт")
check(#Bot.record.deferred == 1, "действие ещё отложено")

msdp.ROOM = { VNUM = 602, NAME = "B", EXITS = {} }
Bot.on_msdp_room()
check(#Bot.record.steps == 3, "после очереди добавлено отложенное действие")
check(Bot.record.steps[3].cmd == "кзаб все" and Bot.record.steps[3].room == "602",
  "действие привязано к комнате 602")

Bot.record_wait(3)
check(#Bot.record.steps == 4 and Bot.record.steps[4].wait == 3,
  "пауза записана шагом { wait = 3 }")

Bot.record_solo()
check(#Bot.record.steps == 5 and Bot.record.steps[5].solo == true,
  "шаг .соло записан как { solo = true }")

Bot.command("запись", "стоп")
local qroute = Bot.load_zone("qzone")
check(qroute ~= nil and #qroute.steps == 5, "маршрут с паузой и .соло сохранён")
check(qroute ~= nil and qroute.steps[4].wait == 3, "wait сохранился в файле")
check(qroute ~= nil and qroute.steps[5].solo == true, "solo сохранился в файле")
check(Bot.step_desc(qroute.steps[5]) == "дальше один (без призыва)",
  "solo отображается в описании шага")

-- выполнение паузы при проходе
Bot.route, Bot.i = qroute, 4
Bot.state = "walk"
Bot.expect, Bot.awaiting = nil, false
Bot.deadline, Bot.waitUntil = 0, 0
Bot.paused, Bot.battle = false, false
Bot.mobs, Bot.segment.lines = {}, {}
Bot.combat.engagedAt = 0
Bot.walk_repair = nil
Bot.queue = {}
sent = {}
Bot.walk.pulse()
check(Bot.waiting() == true and #sent == 0,
  "шаг wait ставит паузу и не отправляет команд")
advance(3.5)
check(Bot.waiting() == false, "пауза завершилась по времени")

-- просроченный ход выбрасывается, следующее действие пишется уже в текущую комнату
Bot.state = "idle"
Bot.command("запись", "старт q2")
Bot.record_on_send("север")
advance(5)
Bot.record_expire()
check(#Bot.record.queue == 0 and Bot.record.drops == 1,
  "просроченный ход выброшен (drops=" .. tostring(Bot.record.drops) .. ")")
Bot.record_action("после")
check(#Bot.record.steps == 1 and Bot.record.steps[1].cmd == "после",
  "действие после сброса очереди записано сразу")
Bot.command("запись", "сброс")

-- ===== 14. стоп записи при неподтверждённом ходе =====
Bot.state = "idle"
Bot.command("запись", "старт q3")
Bot.record_on_send("запад")
Bot.record_wait(2)                 -- отложится: ход ещё в очереди
Bot.command("запись", "стоп")      -- не ждём подтверждения
local q3 = Bot.load_zone("q3")
check(q3 ~= nil and #q3.steps == 1, "при стопе неподтверждённый ход выброшен")
check(q3 ~= nil and q3.steps[1].wait == 2, "отложенная пауза зафиксирована")
check(Bot.record.drops >= 1, "потерянный ход посчитан")

-- ===== 15. способ атаки: всегда удар профиля =====
-- номер цели: я №1, дальше согрупники и петы
sowvar.group_count, sowvar.pet_count = 1, 0
check(Bot.target_number(1) == 2, "один в комнате: первый моб — №2 (получено " ..
  tostring(Bot.target_number(1)) .. ")")
sowvar.group_count, sowvar.pet_count = 14, 0
check(Bot.target_number(1) == 15, "группа 14: первый моб — №15")
check(Bot.target_number(3) == 17, "третий моб — №17")
sowvar.group_count, sowvar.pet_count = 14, 2
check(Bot.target_number(1) == 17, "петы тоже сдвигают номер (14+2+1)")
sowvar.group_count, sowvar.pet_count = 1, 0

-- удар по номеру: команду даёт профиль
sent = {}
check(Bot.attack_do() == true, "атака отправлена")
check(sent[#sent] == "clear:" .. attack_cmd,
  "удар профиля: команда ушла через sendWithClear (получено " ..
  tostring(sent[#sent]) .. ")")

-- в профиле нет getAttack/sendWithClear — запасной kill <номер>
local real_get, real_clear = sow.getAttack, sow.sendWithClear
sow.getAttack, sow.sendWithClear = nil, nil
sent = {}
local ok_fallback, what_fallback = Bot.attack_do(5)
sow.getAttack, sow.sendWithClear = real_get, real_clear
check(ok_fallback == true and what_fallback == "kill 5",
  "нет профильного удара — запасной kill <номер> (получено " ..
  tostring(what_fallback) .. ")")

-- пустая ротация/антибот профиля: команда не ушла
local real_get2 = sow.getAttack
sow.getAttack = function() return "" end
sent = {}
check(Bot.attack_do() == false and #sent == 0, "пустой getAttack — команда не отправлена")
sow.getAttack = real_get2

-- антибот: атаку не отправляем и ставим паузу
sowvar.antiBotLastSent = 5
sent, expanded = {}, {}
check(Bot.attack_do() == false, "антибот: атака не отправлена")
check(Bot.paused == true and #sent == 0 and #expanded == 0, "антибот: бот на паузе")
sowvar.antiBotLastSent = 0
Bot.paused = false

-- пауза бота: атаку не отправляем
Bot.paused = true
sent = {}
check(Bot.attack_do() == false and #sent == 0, "пауза: атака не отправляется")
Bot.paused = false

-- .бот бить — ручная атака
Bot.mobs = { "Равнинный тролль стоит тут." }
sowvar.assist_who = nil
Bot.playerInRoom = false
expanded = {}
sent = {}
check(Bot.combat.manual() == true, "бить: атака отправлена")
check(sent[#sent] == "clear:" .. attack_cmd,
  "бить: удар ушёл через sow.sendWithClear (получено: " .. tostring(sent[#sent]) .. ")")
Bot.mobs = {}

-- прежняя команда .бот атака удалена: не ломает бота и ничего не пишет
local ok_old = pcall(Bot.command, "атака", "")
check(ok_old, "устаревшая .бот атака не ломает бота")

-- ===== 16. .бот цель: имена, игроки и номера для боя =====
Bot.zone = nil
Bot.mobs = { "Равнинный тролль стоит тут.", "Маленький зайчик щиплет здесь травку." }
sowvar.group_count, sowvar.pet_count = 1, 0
local out = {}
local real_echo = Bot.echo
local function capture(fn)
  out = {}
  Bot.echo = function(msg) out[#out + 1] = tostring(msg) end
  fn()
  Bot.echo = real_echo
end
local function has(needle)
  for _, line in ipairs(out) do
    if line:find(needle, 1, true) then return true end
  end
  return false
end
capture(function() Bot.command("цель", "") end)
check(#out >= 4, "цель: заголовок, атака и мобы (получено " .. tostring(#out) .. ")")
check(has("мобов 2") and has("group_count 1"), "цель: заголовок с числами")
check(has("атака:") and has("удар профиля"), "цель: способ атаки")
check(not has("лор "), "цель: лор больше не упоминается")
check(has("№2") and has("Равнинный тролль стоит тут."),
  "цель: первый моб — строка как есть, №2 (group_count+pet_count+k)")
check(has("№3") and has("Маленький зайчик щиплет здесь травку."),
  "цель: второй моб — строка как есть, №3")

-- игроки — короткое имя (до глагола), мобы — строка с суффиксами
sowvar.assist_who = { ["Мералион"] = "Мералион" }
Bot.mobs = {
  "Фаэри Мералион летает здесь. (невидим)",
  "Стражник стоит здесь. ...огненный щит",
}
capture(function() Bot.command("цель", "") end)
check(has("игроки (не бьются)") and has("Фаэри Мералион"), "цель: игрок коротко")
check(not has("Фаэри Мералион летает"), "цель: у игрока нет хвоста действия")
check(has("№3") and has("Стражник стоит здесь. ...огненный щит"),
  "цель: моб показан как есть, с суффиксом (игрок в комнате занимает своё место)")
sowvar.assist_who = nil

sowvar.group_count = 13
capture(function() Bot.command("цель", "") end)
check(has("group_count 13"), "цель: group_count берётся из профиля")
check(has("№14"), "цель: в группе 13 первый моб — №14")
sowvar.group_count, sowvar.pet_count = 1, 0

-- ===== 17. источник мобов: только красные строки =====
Bot.config.mobSource = "color"
Bot.block.open = true
Bot.block.lines = { "Вы находитесь в главном холле башни." }
Bot.block.color_lines = { "Хмурого вида тип стоит тут." }
Bot.commit_packet()
check(#Bot.mobs == 1 and Bot.mobs[1] == "Хмурого вида тип стоит тут.",
  "цвет: описание комнаты не попало в цели")
check(Bot.mobSourceUsed == "color", "источник — цвет")

-- не красная строка (событие/проза) — не моб, боя нет
Bot.block.open = true
Bot.block.lines = { "Руна на стене вспыхнула, указывая на восток." }
Bot.block.color_lines = {}
Bot.commit_packet()
check(#Bot.mobs == 0 and Bot.mobSourceUsed == "color",
  "не красная строка — не моб (цвет-only)")
Bot.playerInRoom = false
Bot.combat.engagedAt = 0
Bot.combat.skipRoom = nil
Bot.paused, Bot.battle = false, false
check(Bot.combat.should_fight() == false, "не красный моб — боя нет")

-- предметы (жёлтые) считаем, но в цели не берём
Bot.block.open = true
Bot.block.lines = { "Вы находитесь в зале." }
Bot.block.color_lines = { "Хмурого вида тип стоит тут." }
Bot.block.items = 0
currentLine = "Острый гарпун лежит тут."
Bot.on_room_line("item")
check(Bot.block.items == 1, "предмет посчитан отдельно")
Bot.commit_packet()
check(#Bot.mobs == 1 and Bot.mobs[1] == "Хмурого вида тип стоит тут.",
  "предмет не попал в цели")
check(Bot.itemsSeen == 1, "itemsSeen запомнен")

Bot.config.mobSource = "text"
Bot.block.open = true
Bot.block.lines = { "Олень перебирает здесь копытами." }
Bot.block.color_lines = { "Хмурого вида тип стоит тут." }
Bot.commit_packet()
check(Bot.mobSourceUsed == "text" and Bot.mobs[1] == "Олень перебирает здесь копытами.",
  "принудительно text: берём текстовые строки")
Bot.config.mobSource = "color"

-- ===== 18. текстовый фильтр описания комнаты (цветов нет) =====
local desc = {
  "Тонкая деревянная перегородка отделяет вас от огромного склада на севере, в",
  "котором хранится множество интересных вещей. Здесь можно встретить кладовщика,",
  "постоянно занятого сортировкой имущества. На перегородке стоит маленький звонок,",
  "с помощью которого можно вызвать кладовщика из глубин склада.",
}
local real_mobs = {
  "Малыш Делг стоит здесь.",
  "Фаэри Арлиша летает здесь.",
  "Пещерный тролль Кофл стоит здесь.",
  "Человек Сателайза стоит здесь.",
  "Матушка Элсэри, море из нарисованных слез стоит здесь.",
  "Усатый кладовщик раскладывает какое-то имущество.",
}
Bot.zone = nil
Bot.config.mobSource = "text"
Bot.block.open = true
Bot.block.color_lines = {}
Bot.block.lines = {}
for _, line in ipairs(desc) do Bot.block.lines[#Bot.block.lines + 1] = line end
for _, line in ipairs(real_mobs) do Bot.block.lines[#Bot.block.lines + 1] = line end
Bot.commit_packet()
check(#Bot.mobs == #real_mobs, "описание отфильтровано, мобов " .. tostring(#Bot.mobs))
check(Bot.mobSourceUsed == "text", "источник — текст")
for i = 1, #real_mobs do
  check(Bot.mobs[i] == real_mobs[i], "моб " .. i .. " на месте: " .. tostring(Bot.mobs[i]))
end
check(Bot.looks_like_mob("Острый гарпун лежит тут.") == true,
  "предмет выглядит как моб (отсеет лор)")
check(Bot.looks_like_mob("с помощью которого можно вызвать кладовщика.") == false,
  "продолжение описания со строчной — не моб")
check(Bot.looks_like_mob("Вы находитесь в главном холле башни.") == false,
  "строка «Вы …» — не моб")

-- ===== 19. игроки того же цвета, что мобы: только assist_who =====
sowvar.assist_who = { ["Вася"] = "Вася" }
check(Bot.is_protected("Вася стоит тут.") == true, "is_protected по assist_who")
check(Bot.is_protected("Землекоп занят тут своей работой.") == false, "моб не защищён")

Bot.zone = nil
Bot.config.mobSource = "color"
Bot.playerInRoom = false
Bot.block.open = true
Bot.block.lines = {}
Bot.block.color_lines = { "Землекоп занят тут своей работой.", "Вася стоит тут." }
Bot.commit_packet()
check(Bot.playerInRoom == true, "игрок в комнате отмечен")
local creatures = Bot.combat.creatures()
check(#creatures == 2, "в комнате два существа")
local players = Bot.combat.players()
local plain_mobs = Bot.combat.mobs()
check(#players == 1 and players[1].name == "Вася стоит тут.",
  "игрок из assist_who отмечен как игрок")
check(#plain_mobs == 1 and plain_mobs[1].name == "Землекоп занят тут своей работой.",
  "моб не игрок")
check(Bot.target_number(1) == 2, "номер моба считается от group_count")
Bot.battle = false
Bot.combat.engagedAt = 0
Bot.combat.skipRoom = nil
Bot.combat.attacked = nil
check(Bot.combat.should_fight() == true, "в комнате есть моб — бой разрешён")

capture(function() Bot.command("цель", "") end)
check(has("игроки (не бьются)") and has("Вася"), "цель: игрок в разделе «не бьются»")
sowvar.assist_who = nil

-- ===== 20. assist_who: свои (группа и петы) не бьются =====
sowvar.assist_who = { ["Мералион"] = "Мералион", ["Элсэри"] = "Элсэри" }
check(Bot.assist_contains("Фаэри Мералион летает здесь.") == true,
  "assist: имя как отдельное слово")
check(Bot.assist_contains("Мералиончик летает здесь.") == false,
  "assist: часть слова не считается")
check(Bot.assist_contains("Матушка Элсэри, море из нарисованных слез стоит здесь.") == true,
  "assist: имя в середине строки")
check(Bot.is_protected("Фаэри Мералион") == true, "assist: защищён по имени")
check(Bot.assist_count() == 2, "assist: счётчик имён")

Bot.config.mobSource = "color"
Bot.playerInRoom = false
Bot.block.open = true
Bot.block.lines = {}
Bot.block.color_lines = { "Фаэри Мералион летает здесь.", "Землекоп занят тут своей работой." }
Bot.commit_packet()
check(Bot.playerInRoom == true, "assist: в комнате свой — игрок отмечен")
local assist_mobs = Bot.combat.mobs()
check(#assist_mobs == 1 and assist_mobs[1].name == "Землекоп занят тут своей работой.",
  "assist: свой не попал в мобы")
check(#Bot.combat.players() == 1, "assist: свой — игрок")

-- в группе бой разрешён: согрупники пропускаются по group_count
sowvar.group_count = 14
Bot.playerInRoom = false
Bot.block.open = true
Bot.block.lines = {}
Bot.block.color_lines = { "Фаэри Мералион летает здесь.", "Землекоп занят тут своей работой." }
Bot.commit_packet()
Bot.battle = false
Bot.combat.engagedAt = 0
Bot.combat.skipRoom = nil
Bot.combat.attacked = nil
check(Bot.combat.should_fight() == true,
  "в группе бой разрешён (skipFightWithPlayer=false)")
check(Bot.target_number(1) == 15, "первый моб в группе 14 — №15")

Bot.config.skipFightWithPlayer = true
check(Bot.combat.should_fight() == false, "skipFightWithPlayer=true блокирует бой")
Bot.config.skipFightWithPlayer = false
sowvar.group_count = 1
sowvar.assist_who = nil

-- ===== 21. цвет строки: моб/предмет/проза (getTextFormat → {r,g,b}) =====
check(Bot.color_kind(255, 0, 0) == "mob", "цвет: чистый красный — моб")
check(Bot.color_kind(255, 85, 85) == "mob", "цвет: светлый красный — моб")
check(Bot.color_kind(255, 255, 0) == "item", "цвет: чистый жёлтый — предмет")
check(Bot.color_kind(255, 255, 128) == "item", "цвет: светлый жёлтый — предмет")
check(Bot.color_kind(192, 192, 192) == nil, "цвет: серая проза — не моб")
check(Bot.color_kind(128, 255, 255) == nil, "цвет: светлый циан (заголовок) — не моб")
check(Bot.color_kind(0, 128, 0) == nil, "цвет: зелёный (промпт) — не моб")
check(Bot.color_kind({ 255, 0, 0 }) == "mob", "цвет: таблица {r,g,b} — моб")
check(Bot.color_kind(255) == "mob", "цвет: целое 0xBBGGRR (совместимость)")
check(Bot.color_kind(nil) == nil, "цвет: нет цвета — не моб")

-- цвет берётся из getTextFormat().foreground
setFmt(192, 192, 192)
local lr, lg, lb = Bot.line_rgb()
check(lr == 192 and lg == 192 and lb == 192, "line_rgb: серый из getTextFormat")
setFmt(nil)
check(Bot.line_rgb() == nil, "line_rgb: нет формата — nil")

Bot.config.mobSource = "color"
Bot.zone = nil
Bot.playerInRoom = false
Bot.block.open = true
Bot.block.title = "Пещера"
Bot.block.lines = {}
Bot.block.color_lines = {}
Bot.block.item_lines = {}
Bot.block.items = 0
setFmt(128, 255, 255)
feed("Пещера")
setFmt(192, 192, 192)
feed("исписаны непонятными рунами. Врата в царство мертвых призвать охранять огромный")
setFmt(255, 0, 0)
feed("Землекоп занят тут своей работой.")
setFmt(255, 255, 0)
feed("Острый гарпун лежит тут.")
setFmt(nil)
Bot.commit_packet()
check(#Bot.mobs == 1 and Bot.mobs[1] == "Землекоп занят тут своей работой.",
  "цвет: в мобы попала только красная строка")
check(Bot.mobSourceUsed == "color", "цвет: источник — цвет")
check(Bot.itemsSeen == 1, "цвет: жёлтая строка посчитана предметом")

-- текстовый резерв: заголовок и предметы мобами не становятся
Bot.config.mobSource = "text"
Bot.block.open = true
Bot.block.title = "Пещера"
Bot.block.lines = {}
Bot.block.color_lines = {}
Bot.block.item_lines = {}
Bot.block.items = 0
setFmt(128, 255, 255)
feed("Пещера")
setFmt(192, 192, 192)
feed("исписаны непонятными рунами. Врата в царство мертвых призвать охранять огромный")
setFmt(255, 255, 0)
feed("Труп Гарма лежит тут.")
setFmt(nil)
Bot.commit_packet()
check(#Bot.mobs == 0, "text: заголовок и предмет не стали мобами")
Bot.config.mobSource = "color"

-- строки ошибок Mudlet не становятся мобами
Bot.block.open = true
Bot.block.lines = {}
Bot.block.color_lines = {}
Bot.block.item_lines = {}
Bot.block.items = 0
feed("ERROR: invalid line number")
feed("Lua: getTextFormat: no character under cursor or selection in window 'main'")
Bot.commit_packet()
check(#Bot.mobs == 0, "строки «ERROR: …» и «Lua: …» от Mudlet игнорируются")

-- продолжение описания моба («...») не становится отдельной целью
Bot.config.mobSource = "color"
Bot.block.open = true
Bot.block.title = "Пещера"
Bot.block.lines = {}
Bot.block.color_lines = { "Безликая душа блуждает царством мертвых.", "...светится розовым сиянием." }
Bot.block.item_lines = {}
Bot.block.items = 0
setFmt(nil)
Bot.commit_packet()
check(#Bot.mobs == 1 and Bot.mobs[1] == "Безликая душа блуждает царством мертвых.",
  "цвет: строка-продолжение «...» не цель")

-- строка-аура без цвета («...вокруг летает маленький светящийся шарик.») не
-- закрывает блок: профильный триггер spam её удаляет, но бот видит её без
-- цвета, а до промпта после неё ещё идут мобы
for _, aura in ipairs({
  "...светится белым сиянием.",
  "...светится синим сиянием.",
  "...окружен огненным щитом.",
  "...окружена огненным щитом.",
  "...вокруг летает маленький светящийся шарик.",
  "...покрыт каменной кожей.",
  "...покрыта каменной кожей.",
  "...контуры расплывчаты и затуманены.",
}) do
  check(Bot.is_aura_line(aura), "аура в списке исключений: " .. aura)
end
check(not Bot.is_aura_line("Личный телохранитель короля попытался огреть Денара, но он уклонился."),
  "боевая строка не считается аурой")
Bot.config.mobSource = "color"
Bot.zone = nil
Bot.block.open = true
Bot.block.title = "Склад"
Bot.block.lines = {}
Bot.block.color_lines = {}
Bot.block.item_lines = {}
Bot.block.items = 0
Bot.block.has_color = false
Bot.playerInRoom = false
setFmt(255, 0, 0)
feed("Человек Сателайза стоит здесь.")
feed("Человек Олирон летает здесь.")
setFmt(nil)
feed("...вокруг летает маленький светящийся шарик.")
check(Bot.block.open == true, "аура без цвета не закрывает блок")
setFmt(255, 0, 0)
feed("Минотавр Мряка стоит здесь.")
feed("Дроу Штыра летает здесь.")
setFmt(nil)
Bot.commit_packet()
check(#Bot.mobs == 4 and Bot.mobs[4] == "Дроу Штыра летает здесь.",
  "аура без цвета: мобы после неё в целях (получено " .. #Bot.mobs .. ")")
Bot.mobs = {}

-- промпт приходит как обычная строка: HP/MV обновляются из неё, а бой — из
-- глобалов профильного триггера статусной строки (см. fake_prompt_trigger)
Bot.mobs = {}
Bot.battle = false
feed("1234H 567M 890V 50.0000%X 1000C Вых:СЮ> ")
check(Bot.hp == 1234 and Bot.mp == 567 and Bot.mv == 890, "промпт из строки: HP/MP/MV")
feed("1000H 500M 800V 50.0000%X 1000C [Варвар:1000] [Равнинный тролль:36] Вых:СЮ> ")
check(Bot.battle == true and Bot.target == "Равнинный тролль", "промпт из строки: бой и цель")
check(#Bot.mobs == 0, "строка промпта не попала в мобы")

-- ===== 22. тронный зал: игрок в «сражается с …», конец блока =====
sowvar.assist_who = { ["Съезо"] = "Съезо", ["Мряка"] = "Мряка" }
check(Bot.line_head("Личный телохранитель короля стоит здесь, сражается с Съезо!")
  == "Личный телохранитель короля", "line_head: имя до глагола")
check(Bot.is_protected("Личный телохранитель короля стоит здесь, сражается с Съезо!") == false,
  "упоминание игрока в «сражается с …» не делает моба игроком")
check(Bot.is_protected("Коррупция Съезо сидит здесь, сражается с личным телохранителем короля!")
  == true, "сам игрок по-прежнему защищён")

Bot.zone = nil
Bot.config.mobSource = "color"
Bot.block.open = true
Bot.block.title = "Тронный зал"
Bot.block.lines = {}
Bot.block.color_lines = {}
Bot.block.item_lines = {}
Bot.block.items = 0
Bot.block.has_color = false
Bot.playerInRoom = false
setFmt(255, 0, 0)
feed("Коррупция Съезо сидит здесь, сражается с личным телохранителем короля!")
feed("Личный телохранитель короля стоит здесь, сражается с Съезо!")
feed("Рохмар Каменный Кулак стоит здесь, сражается с Съезо!")
setFmt(192, 192, 192)
feed("Личный телохранитель короля попытался огреть Денара, но он уклонился.")
setFmt(255, 0, 0)
feed("Вы полетели на землю от мощного удара личного телохранителя короля! ...[14]")
setFmt(nil)
check(Bot.block.open == false, "тронный зал: блок закрыт на нецветной строке")
check(#Bot.mobs == 3, "тронный зал: в блоке 3 красные строки (получено " .. #Bot.mobs .. ")")
local throne_mobs = Bot.combat.mobs()
check(#throne_mobs == 2 and
  throne_mobs[1].name == "Личный телохранитель короля стоит здесь, сражается с Съезо!" and
  throne_mobs[2].name == "Рохмар Каменный Кулак стоит здесь, сражается с Съезо!",
  "тронный зал: мобы без игроков")
check(#Bot.combat.players() == 1, "тронный зал: игрок Съезо распознан")
sowvar.assist_who = nil
Bot.set_room_fight(false)   -- в блоке были «сражается …»: состояние комнаты сбрасываем

-- ===== 23. вход в зону: «обл и», клетка входа, «гг !обл созда» =====
local realGetRoom = getRoomIDbyHash
getRoomIDbyHash = function(h)
  if tostring(h) == "100051" then return 1716 end
  return realGetRoom(h)
end
Bot.mobs = {}
Bot.battle = false
Bot.paused = false

-- разбор ответа «обл и»
Bot.record.name = "фрегат"
Bot.record.entry = { vnum = "100051" }
Bot.probe_reset()
feed("Наличие смежных зон:")
feed("       На юге: [472] Королевский фрегат")
feed("               Сложность макс: 2, текущая: 0, прохождений: 0")
feed("")
check(Bot.record.entry.dir == "юг" and Bot.record.entry.maxdiff == 2 and
  Bot.record.entry.num == 472 and Bot.record.entry.title == "Королевский фрегат",
  "обл и: направление, [номер], название и сложность")
check(Bot.probe.open == false, "обл и: блок закрыт пустой строкой")

-- несколько смежных зон: выбираем по имени записи, сложность — из своей строки
Bot.record.entry = { vnum = "100051" }
Bot.probe_reset()
feed("Наличие смежных зон:")
feed("       На севере: [500] Снежные пещеры")
feed("               Сложность макс: 5, текущая: 1, прохождений: 2")
feed("       На юге: [472] Королевский фрегат")
feed("               Сложность макс: 3, текущая: 0, прохождений: 0")
feed("")
check(Bot.record.entry.dir == "юг" and Bot.record.entry.maxdiff == 3 and
  Bot.record.entry.num == 472, "обл и: несколько зон — выбрана по имени записи")

-- резерв: строка «[Зона, на восток: …]» в блоке комнаты
Bot.zoneHint = nil
feed("[Зона, на восток: Пиратский остров, ур. 40-45]")
check(Bot.zoneHint and Bot.zoneHint.dir == "восток" and
  Bot.zoneHint.title == "Пиратский остров", "подсказка направления из «[Зона, …]»")

-- запись: клетка входа — текущая комната, бот сам спрашивает «обл и»
Bot.record.name = nil
Bot.record.entry = nil
Bot.state = "idle"
msdp.ROOM = { VNUM = 100051, NAME = "Корабельный причал", EXITS = {} }
Bot.on_msdp_room()
sent = {}
Bot.command("запись", "старт фрегат")
check(Bot.record.entry ~= nil and Bot.record.entry.vnum == "100051",
  "запись: клетка входа запомнена")
check(sent[#sent] == "обл и", "запись: бот сам спросил «обл и» (получено " ..
  tostring(sent[#sent]) .. ")")
Bot.command("запись", "вход + юг 2")
check(Bot.record.entry.dir == "юг" and Bot.record.entry.maxdiff == 2,
  "запись: вход задан вручную")
Bot.command("запись", "стоп")
local saved = Bot.load_zone("фрегат")
check(saved ~= nil and saved.entry ~= nil and saved.entry.vnum == "100051" and
  saved.entry.dir == "юг" and saved.entry.maxdiff == 2,
  "запись: entry сохранён в файл маршрута")

-- для запуска нужен непустой маршрут
Bot.save_zone("фрегат", {
  entry = saved.entry,
  steps = { { dir = "юг", room = 472001 } },
})
Bot.zones["фрегат"] = nil

-- запуск: уже на клетке входа → сразу «гг !обл созда»
msdp.ROOM = { VNUM = 100051, NAME = "Корабельный причал", EXITS = {} }
Bot.on_msdp_room()
sent = {}
Bot.begin_zone("фрегат")
check(Bot.state == "entry", "старт: фаза entry (уже на клетке входа)")
check(sent[#sent] == "гг !обл созда юг +2", "старт: «!обл созда» отправлен (получено " ..
  tostring(sent[#sent]) .. ")")
check(Bot.entryTryDiff == 2, "старт: первая попытка сложности +2")
check(Bot.diff_arg(3) == "+3" and Bot.diff_arg("+3") == "+3" and
  Bot.diff_arg(-1) == "-1", "сложность в «!обл созда» — со знаком +")
Bot.save_zone("difftest", {
  entry = { vnum = "1", dir = "юг", maxdiff = 3 },
  steps = { { dir = "юг", room = 2 } },
})
Bot.zones["difftest"] = nil
local difftest = Bot.load_zone("difftest")
check(difftest and difftest.entry.maxdiff == 3, "файл: maxdiff читается числом")
Bot.on_zone_spawn("Королевский фрегат")
check(Bot.state == "walk", "старт: по «Создан экземпляр зоны» начинается проход")

-- запуск с другой клетки → бег через MudMapper (куп 2), затем «!обл созда»
Bot.zones["фрегат"] = nil
msdp.ROOM = { VNUM = 500000, NAME = "Склад", EXITS = {} }
Bot.on_msdp_room()
mudGoto = nil
sent = {}
Bot.begin_zone("фрегат")
check(Bot.state == "transit" and mudGoto ~= nil and mudGoto.vnum == "100051" and
  mudGoto.portal == "куп 2", "старт: бег к клетке входа (MudMapper, куп 2)")
msdp.ROOM = { VNUM = 100051, NAME = "Корабельный причал", EXITS = {} }
Bot.on_msdp_room()
check(Bot.state == "entry" and sent[#sent] == "гг !обл созда юг +2",
  "старт: на клетке входа — «!обл созда» (state=" .. tostring(Bot.state) ..
  ", sent=" .. table.concat(sent, " | ") .. ")")

-- таймаут ожидания создания зоны: всё равно начинаем проход
Bot.config.entryWait = -1
Bot.zones["фрегат"] = nil
Bot.begin_zone("фрегат")
check(Bot.state == "entry", "старт: ждём создания зоны")
Bot.tick(Bot.gen)
check(Bot.state == "walk", "старт: таймаут «Создан экземпляр зоны» — идём дальше")
Bot.config.entryWait = 5

-- маршрут без entry: сразу проход
Bot.save_zone("plain", { steps = { { dir = "юг", room = 1 } } })
Bot.zones["plain"] = nil
msdp.ROOM = { VNUM = 500000, NAME = "Склад", EXITS = {} }
Bot.on_msdp_room()
sent = {}
Bot.begin_zone("plain")
check(Bot.state == "walk", "маршрут без entry: сразу проход")

-- повторный бег к клетке входа после боя: аггро прерывает спидвок transit,
-- в бою сервер не двигает — после боя догоняем клетку входа заново
Bot.zones["фрегат"] = nil
msdp.ROOM = { VNUM = 500000, NAME = "Склад", EXITS = {} }
Bot.on_msdp_room()
Bot.paused, Bot.battle = false, false
Bot.lookPending = nil
mudGoto, mudGotoCount = nil, 0
sent = {}
Bot.begin_zone("фрегат")
check(Bot.state == "transit" and mudGotoCount == 1,
  "transit: первый бег к клетке входа (бегов " .. tostring(mudGotoCount) .. ")")
prompt(BATTLE)
check(Bot.battle == true, "transit: начался бой")
advance(0.6)
check(mudGotoCount == 1, "transit: пока бой идёт, повторно не бежим (бегов " ..
  tostring(mudGotoCount) .. ")")
prompt(PEACE)
advance(0.6)
check(mudGotoCount == 2 and Bot.state == "transit",
  "transit: после боя снова бежим к клетке входа (бегов " ..
  tostring(mudGotoCount) .. ", state=" .. tostring(Bot.state) .. ")")
-- прибытие на клетку входа всё равно стартует создание экземпляра
msdp.ROOM = { VNUM = 100051, NAME = "Корабельный причал", EXITS = {} }
Bot.on_msdp_room()
check(Bot.state == "entry", "transit: долетели до входа — создаём экземпляр")
Bot.state = "idle"
Bot.battle = false
Bot.lookPending = nil
Bot.transitReruns = nil
Bot.transitRerunAt = nil
Bot.entryTarget = nil

-- моб, который не пускает пройти: transit атакует его, после смерти бежит снова
Bot.zones["фрегат"] = nil
msdp.ROOM = { VNUM = 500000, NAME = "Склад", EXITS = {} }
Bot.on_msdp_room()
Bot.paused, Bot.battle = false, false
Bot.lookPending = nil
Bot.transitBlock = nil
Bot.transitFightRoom = nil
Bot.transitFightCount = 0
Bot.transitFightAt = 0
Bot.combat.attacked = false
Bot.combat.skipRoom = nil
mudGoto, mudGotoCount = nil, 0
sent = {}
Bot.begin_zone("фрегат")
check(Bot.state == "transit" and mudGotoCount == 1, "blocker: бег к клетке входа")
Bot.mobs = { "Магический голем преграждает вам дорогу на север." }
Bot.playerInRoom = false
local blockline = "Магический голем не пускает вас на север."
check(Bot.is_block_move_line(blockline), "blocker: распознали строку «не пускает»")
Bot.on_move_blocked()
check(Bot.transitBlock ~= nil, "blocker: запомнили, что не пускают")
Bot.tick(Bot.gen)
check(sent[#sent] == "clear:" .. attack_cmd,
  "blocker: transit атакует (получено " .. tostring(sent[#sent]) .. ")")
check(Bot.transitFightCount == 1, "blocker: попытка боя посчитана")
prompt(BATTLE)
prompt(PEACE)
advance(0.6)
check(mudGotoCount == 2 and Bot.state == "transit",
  "blocker: после смерти снова бежим к входу (бегов " .. tostring(mudGotoCount) ..
  ", state=" .. tostring(Bot.state) .. ")")
Bot.state = "idle"
Bot.battle = false
Bot.lookPending = nil
Bot.transitBlock = nil
Bot.transitFightRoom = nil
Bot.transitFightCount = nil
Bot.transitFightAt = nil
Bot.entryTarget = nil
Bot.mobs = {}

-- блокер умирает с одного удара без боя: бьём один раз, затем пробуем бежать
Bot.zones["фрегат"] = nil
msdp.ROOM = { VNUM = 500000, NAME = "Склад", EXITS = {} }
Bot.on_msdp_room()
Bot.paused, Bot.battle = false, false
Bot.lookPending = nil
Bot.transitBlock = nil
Bot.transitAttackPending = nil
Bot.transitFightRoom = nil
Bot.transitFightCount = 0
Bot.transitFightAt = 0
Bot.combat.attacked = false
Bot.combat.skipRoom = nil
mudGoto, mudGotoCount = nil, 0
sent = {}
Bot.begin_zone("фрегат")
Bot.mobs = { "Магический голем преграждает вам дорогу на север." }
Bot.playerInRoom = false
Bot.on_move_blocked()
Bot.transitFightAt = 0   -- окно троттлинга истекло
Bot.tick(Bot.gen)
check(sent[#sent] == "clear:" .. attack_cmd, "golem: атакуем блокера (" ..
  tostring(sent[#sent]) .. ")")
check(Bot.transitFightCount == 1, "golem: удар посчитан")
check(Bot.transitAttackPending == false, "golem: после удара переходим к бегу")
-- голем умер без боя; окно grace истекло — пробуем бежать, а не бить повторно
Bot.transitFightAt = 0
Bot.mobs = {}
Bot.tick(Bot.gen)
check(mudGotoCount == 2 and Bot.state == "transit",
  "golem: после удара снова бежим к входу (бегов " .. tostring(mudGotoCount) ..
  ", state=" .. tostring(Bot.state) .. ")")
Bot.state = "idle"
Bot.battle = false
Bot.lookPending = nil
Bot.transitBlock = nil
Bot.transitAttackPending = nil
Bot.transitFightRoom = nil
Bot.transitFightCount = nil
Bot.transitFightAt = nil
Bot.entryTarget = nil
Bot.mobs = {}

-- блокер: имя в «не пускает» не совпадает со строкой комнаты
-- («Ободранный пес» ↔ «Жалкого вида пес …») — всё равно бьём первого моба
Bot.zones["фрегат"] = nil
msdp.ROOM = { VNUM = 500000, NAME = "Склад", EXITS = {} }
Bot.on_msdp_room()
Bot.paused, Bot.battle = false, false
Bot.lookPending = nil
Bot.transitBlock = nil
Bot.transitAttackPending = nil
Bot.transitFightRoom = nil
Bot.transitFightCount = 0
Bot.transitFightAt = 0
Bot.combat.attacked = false
Bot.combat.skipRoom = nil
mudGoto, mudGotoCount = nil, 0
sent = {}
Bot.begin_zone("фрегат")
Bot.mobs = { "Жалкого вида пес с облезшей шерстью рычит на вас." }
Bot.playerInRoom = false
Bot.on_move_blocked()
Bot.transitFightAt = 0
Bot.tick(Bot.gen)
check(sent[#sent] == "clear:" .. attack_cmd,
  "dog: атакуем первого моба (имя в «не пускает» иное) (" .. tostring(sent[#sent]) .. ")")
check(Bot.transitFightCount == 1, "dog: удар посчитан")
Bot.state = "idle"
Bot.battle = false
Bot.lookPending = nil
Bot.transitBlock = nil
Bot.transitAttackPending = nil
Bot.transitFightRoom = nil
Bot.transitFightCount = nil
Bot.transitFightAt = nil
Bot.entryTarget = nil
Bot.mobs = {}

-- ===== 24. два типа зон: all/list, цели, агрессоры, миграция «не бить» =====
Bot.state = "idle"
Bot.record_reset()
Bot.record.entry = nil
Bot.zone = nil
msdp.ROOM = { VNUM = 600, NAME = "Зал", EXITS = {} }
Bot.on_msdp_room()
Bot.target = ""
Bot.battle = false

-- all: любое существо — цель
Bot.save_zone("zonemix", {
  mode = "all",
  steps = { { dir = "юг", room = 600 }, { dir = "восток", room = 601 } },
})
Bot.zones["zonemix"] = nil
local mix = Bot.load_zone("zonemix")
Bot.zone = "zonemix"
check(mix ~= nil and mix.mode == "all", "all: режим по умолчанию")
check(Bot.rule_target("Равнинный тролль стоит тут.") == true, "all: любое существо — цель")

-- list: бьём только kill ∪ aggro
mix.mode = "list"
mix.kill = { ["Ученик магов"] = true }
Bot.invalidate_rules("zonemix")
check(Bot.rule_target("Ученик магов бормочет заклинание.") == true, "list: цель бьётся")
check(Bot.rule_target("Равнинный тролль стоит тут.") == false, "list: не цель — мимо")
Bot.mobs = { "Ученик магов бормочет заклинание.", "Равнинный тролль стоит тут." }
local list_targets = Bot.combat.mobs()
check(#list_targets == 1 and list_targets[1].name == "Ученик магов бормочет заклинание.",
  "list: в авто-целях только список (получено " .. tostring(#list_targets) .. ")")
Bot.mobs = { "Равнинный тролль стоит тут." }
check(#Bot.combat.mobs() == 0, "list: чужой моб не атакуется")

-- агрессор: «напала на вас» учится и бьётся всегда
check(Bot.aggro_scan("Пещерная тварь напала на вас!") == true,
  "aggro: строка «напала на вас» выучена")
check(mix.aggro["Пещерная тварь"] == true, "aggro: записан в файл зоны")
Bot.mobs = { "Пещерная тварь стоит здесь." }
check(#Bot.combat.mobs() == 1, "aggro: агрессор бьётся и в режиме list")
check(Bot.aggro_scan("Вы ударили противника.") == false, "aggro: «Вы …» не агрессор")

-- номер цели: не-цель впереди занимает своё место в комнате
sowvar.group_count, sowvar.pet_count = 1, 0
Bot.combat.attempts, Bot.combat.engagedAt, Bot.combat.skipRoom = 0, 0, nil
Bot.mobs = { "Равнинный тролль стоит тут.", "Пещерная тварь стоит здесь." }
expanded, sent = {}, {}
Bot.combat.attack()
check(Bot.combat.target == "№3", "list: цель №3 (второй моб при group_count 1), получено " ..
  tostring(Bot.combat.target))

-- регистр и короткое имя из промпта: «Маленький зайчик» ↔ «зайчик»
mix.kill = { ["Маленький зайчик"] = true }
Bot.invalidate_rules("zonemix")
Bot.save_zone_rules("zonemix")
Bot.mobs = { "Маленький зайчик щиплет здесь травку." }
check(Bot.rule_target("Маленький зайчик щиплет здесь травку.") == true,
  "list: имя цели найдено по «имени до глагола»")
Bot.target = "зайчик"
check(Bot.rule_target("Маленький зайчик щиплет здесь травку.") == true,
  "list: короткое имя из промпта тоже цель")
Bot.target = ""

-- файл: mode/kill/aggro/noattack сохраняются и читаются
Bot.zones["zonemix"] = nil
local saved = Bot.load_zone("zonemix")
check(saved.mode == "list" and saved.kill["Маленький зайчик"] == true and
  saved.aggro["Пещерная тварь"] == true, "файл зоны: mode/kill/aggro на диске")
check(type(saved.noattack) == "table", "старый файл без noattack читается")

-- .бот бить при записи: цель попадает в record.kill и в файл зоны
Bot.zone = nil
Bot.state = "idle"
Bot.command("запись", "старт listzone список")
check(Bot.record.mode == "list", "запись: тип «список» принят")
Bot.mobs = { "Ученик магов бормочет заклинание." }
Bot.combat.manual()
check(Bot.record.kill["Ученик магов"] == true, "бить при записи: цель в record.kill")
Bot.mark_noattack("610", "Захудалый старикашка сидит тут.")
Bot.record_on_send("юг")
msdp.ROOM = { VNUM = 610, NAME = "Зал", EXITS = {} }
Bot.on_msdp_room()
Bot.record.entry = { vnum = "600", dir = "юг", maxdiff = 1 }
Bot.command("запись", "стоп")
Bot.zones["listzone"] = nil
local lz = Bot.load_zone("listzone")
check(lz ~= nil and lz.mode == "list", "запись: режим «список» сохранён")
check(lz and lz.kill["Ученик магов"] == true, "запись: цель сохранена в kill зоны")
check(lz and lz.noattack["610"] and lz.noattack["610"]["Захудалый старикашка"] == true,
  "запись: «не бить» сохранено в зоне")

-- повторная запись того же маршрута не теряет накопленные списки
Bot.zone = nil
Bot.state = "idle"
Bot.command("запись", "старт listzone список")
Bot.record.kill = { ["Второй ученик"] = true }
Bot.record.aggro = { ["Пещерная тварь"] = true }
Bot.record.entry = { vnum = "600", dir = "юг", maxdiff = 1 }
Bot.command("запись", "стоп")
Bot.zones["listzone"] = nil
local lz2 = Bot.load_zone("listzone")
check(lz2 and lz2.kill["Ученик магов"] and lz2.kill["Второй ученик"],
  "перезапись: старые и новые цели слились")
check(lz2 and lz2.aggro["Пещерная тварь"] and lz2.noattack["610"],
  "перезапись: агрессоры и «не бить» сохранились")

-- ключи имён: регистр, «имя до глагола», незнакомый глагол
check(Bot.fold("Пещерная ТВАРЬ") == "пещерная тварь", "fold: русский регистр")
check(Bot.fold("ЁЖИК В ТУМАНЕ") == "ёжик в тумане", "fold: Ё и кириллица")
check(Bot.fold("Привет MiXeD") == "привет mixed", "fold: латиница и кириллица")
check(Bot.has_word("Маленький зайчик щиплет травку.", "зайчик") == true,
  "has_word: короткое имя как отдельное слово")
check(Bot.mob_key("Захудалый старикашка сидит тут.") == "Захудалый старикашка",
  "mob_key: имя до известного глагола")
check(Bot.mob_key("Ученик магов бормочет заклинание.") == "Ученик магов",
  "mob_key: незнакомый глагол — режем по строчному слову с 3-го")
check(Bot.mob_key("Пещерная тварь") == "Пещерная тварь",
  "mob_key: два слова имени не режутся")

-- .бот режим переключает тип уже записанной зоны
Bot.zone = nil
Bot.command("режим", "zonemix все")
Bot.zones["zonemix"] = nil
check(Bot.load_zone("zonemix").mode == "all", "режим: all сохранён")
Bot.command("режим", "zonemix список")
Bot.zones["zonemix"] = nil
check(Bot.load_zone("zonemix").mode == "list", "режим: список сохранён")

-- .бот цель помечает цели и «мимо»
Bot.zone = "zonemix"
Bot.mobs = { "Равнинный тролль стоит тут.", "Пещерная тварь стоит здесь." }
capture(function() Bot.command("цель", "") end)
check(has("режим список, целей 1"), "цель: в list показано число целей")
check(has("(мимо — не цель)") and has("(цель)"), "цель: пометки «мимо» и «цель»")

Bot.mobs = {}
Bot.zone = nil
Bot.noAttack, Bot.noAttackWarned = {}, {}

-- ===== 25. строка триггера из matches[2], цвет по capture-группе =====
Bot.block.open = true
Bot.block.lines = {}
currentLine = "СОВСЕМ ДРУГАЯ СТРОКА"
Bot.on_text_line("Стражник стоит здесь.")
check(Bot.block.lines[1] == "Стражник стоит здесь.",
  "строка триггера берётся из аргумента, а не из getCurrentLine")
Bot.block.open, Bot.block.lines = false, {}
Bot.segment.lines = {}
Bot.on_text_line("ERROR: invalid line number")
check(#Bot.segment.lines == 0, "служебная строка Mudlet пропускается")

setFmt(255, 0, 0)
local cr, cg = Bot.line_rgb(2)
check(cr == 255 and cg == 0 and selectedCapture == 2,
  "line_rgb: цвет по selectCaptureGroup(2)")
local realCapture = selectCaptureGroup
selectCaptureGroup = function() return -1 end
setFmt(0, 255, 0)
local fr, fg2 = Bot.line_rgb(2)
check(fr == 0 and fg2 == 255, "line_rgb: fallback на selectCurrentLine без capture")
selectCaptureGroup = realCapture
setFmt(nil)
currentLine = ""

-- ===== 26. MapperEchoFix: map.echo/map.echon без getCurrentLine =====
map.echo = function() end
map.echon = function() end
dofile(BASE .. "mapperEchoFix.lua")
check(map.echo == MapperEchoFix.echo and map.echon == MapperEchoFix.echon,
  "MapperEchoFix: map.echo/map.echon подменены")
currentLine = "непустая"
check(MapperEchoFix.current_line() == "непустая",
  "MapperEchoFix: последняя строка читается через getLines")
local out = {}
local realDecho, realCecho, realEcho = decho, cecho, echo
decho = function(s) out[#out + 1] = tostring(s) end
cecho = function(s) out[#out + 1] = tostring(s) end
echo = function(s) out[#out + 1] = tostring(s) end
MapperEchoFix.print_one("тест")
decho, cecho, echo = realDecho, realCecho, realEcho
check(table.concat(out, ""):find("тест", 1, true) ~= nil,
  "MapperEchoFix: сообщение выводится без getCurrentLine")
currentLine = ""

-- debug-сообщения map.echo печатаются только при включённом map debug
local function capture_echo(fn)
  local buf = {}
  decho = function(s) buf[#buf + 1] = tostring(s) end
  cecho = function(s) buf[#buf + 1] = tostring(s) end
  echo = function(s) buf[#buf + 1] = tostring(s) end
  fn()
  decho, cecho, echo = realDecho, realCecho, realEcho
  return table.concat(buf, "")
end
map.configs = { debug = false }
local dbg_out = capture_echo(function() MapperEchoFix.echo("MudMapper: тест", true) end)
check(dbg_out == "", "MapperEchoFix: debug молчит при map debug off")
map.configs.debug = true
dbg_out = capture_echo(function() MapperEchoFix.echo("MudMapper: тест", true) end)
check(dbg_out:find("MudMapper: тест", 1, true) ~= nil,
  "MapperEchoFix: debug печатается при map debug on")
local plain_out = capture_echo(function() MapperEchoFix.echo("обычное", false) end)
check(plain_out:find("обычное", 1, true) ~= nil,
  "MapperEchoFix: обычные сообщения печатаются всегда")
map.configs.debug = false

-- ===== 27. .бот продолжить: остановка запоминает шаг =====
Bot.config.mobSource = "color"
Bot.state = "idle"
Bot.paused = false
Bot.resume = nil
Bot.hp, Bot.hpMax = 1000, 1000
Bot.mv, Bot.mvMax = 1800, 2000
Bot.config.restBelow = 0
Bot.config.lowHpPercent = 0
Bot.config.lookEveryCell = false
Bot.entryDone = false
Bot.save_zone("resumezone", {
  entry = { vnum = "700", dir = "юг", maxdiff = 1 },
  steps = {
    { dir = "юг", room = 701 },
    { dir = "восток", room = 702 },
    { dir = "север", room = 703 },
  },
})
Bot.zones["resumezone"] = nil
local rdata = Bot.load_zone("resumezone")
Bot.route, Bot.zone = rdata, "resumezone"
Bot.entry = rdata.entry
Bot.i = 2
msdp.ROOM = { VNUM = 701, NAME = "Зал", EXITS = {} }
Bot.on_msdp_room()
Bot.stop("тест")
check(Bot.resume ~= nil and Bot.resume.zone == "resumezone" and Bot.resume.i == 2,
  "стоп: точка продолжения сохранена")
check(Bot.route == nil and Bot.i == 0, "стоп: маршрут и шаг очищены")

sent = {}
Bot.mobs, Bot.battle, Bot.paused = {}, false, false
Bot.combat.engagedAt, Bot.combat.skipRoom = 0, nil
Bot.command("продолжить", "")
check(Bot.state == "walk" and Bot.i == 2, "продолжить: state=walk, шаг 2 (получено " ..
  tostring(Bot.i) .. ")")
check(Bot.entryDone == true, "продолжить: экземпляр зоны не создаём")
check(sent[#sent] == "восток", "продолжить: сразу идём шаг 2 (получено " ..
  tostring(sent[#sent]) .. ")")
Bot.state, Bot.resume = "idle", nil

-- стоим уже в комнате шага i → продолжаем со следующего
Bot.route, Bot.zone = rdata, "resumezone"
Bot.entry, Bot.i = rdata.entry, 2
msdp.ROOM = { VNUM = 702, NAME = "Ниша", EXITS = {} }
Bot.on_msdp_room()
Bot.stop("тест")
sent = {}
Bot.mobs, Bot.battle, Bot.paused = {}, false, false
Bot.combat.engagedAt, Bot.combat.skipRoom = 0, nil
Bot.command("продолжить", "")
check(Bot.state == "walk" and Bot.i == 3, "продолжить: уже в комнате шага — идём дальше")
Bot.state, Bot.resume = "idle", nil

-- чужая комната: продолжение отменяется, точка сохраняется
Bot.route, Bot.zone = rdata, "resumezone"
Bot.entry, Bot.i = rdata.entry, 2
msdp.ROOM = { VNUM = 999, NAME = "Куда-то", EXITS = {} }
Bot.on_msdp_room()
Bot.stop("тест")
Bot.command("продолжить", "")
check(Bot.state ~= "walk" and Bot.resume ~= nil,
  "продолжить: чужой VNUM — отмена, точка сохранена")

-- нового запуска/финиша точка не переживает
Bot.start({ "неттакой" })
check(Bot.resume == nil, "старт: точка продолжения очищена")
Bot.resume = { zone = "resumezone", i = 1 }
Bot.route, Bot.zone, Bot.i = rdata, "resumezone", 2
Bot.state, Bot.stats = "walk", nil
Bot.finish_zone("тест")
check(Bot.resume == nil, "конец зоны: точка продолжения очищена")
Bot.state = "idle"

-- ===== 28. «обл»: экземпляры зон и круг =====
Bot.instance_probe_reset()
Bot.instances = {}
Bot.instanceQuery = nil
check(Bot.instance_probe_line("Ваши экземпляры зон:") == true,
  "обл: блок открыт")
Bot.instance_probe_line(" Статус  Номер  Название    Лидер      Репоп  Таймер")
Bot.instance_probe_line(" активен  138   Муравейник  Игрок        60   1 минута 29 секунд")
Bot.instance_probe_line(" активен  466   Хельхейм    Другой      180   удалите вручную")
Bot.instance_probe_line("Использование:")
local mi = Bot.instances["муравейник"]
check(mi ~= nil, "обл: Муравейник разобран")
check(mi and mi.seconds == 89 and mi.repop == 60,
  "обл: 1м29с и период 60 (получено " .. tostring(mi and mi.seconds) .. "/" ..
  tostring(mi and mi.repop) .. ")")
check(Bot.instances["хельхейм"] and Bot.instances["хельхейм"].manual == true,
  "обл: «удалите вручную»")

-- имена: «Башня магов» ↔ файл башня_магов
Bot.instances["башня магов"] = { name = "Башня магов", seconds = 5 }
Bot.zones["башня_магов"] = { entry = { title = "Башня магов" }, steps = {} }
check(Bot.instance_for("башня_магов") ~= nil, "обл: имя с _ и пробелом совпадает")
Bot.zones["башня_магов"] = nil

-- .бот обл отправляет «обл»
sent = {}
Bot.instanceQuery = nil
Bot.paused = false
sowvar.antiBotLastSent = 0
Bot.command("обл", "")
check(sent[#sent] == "обл" and Bot.instanceQuery == "show", "обл: команда отправлена")
Bot.instanceQuery = nil

-- круг: активную зону пропускаем, свободную запускаем
local started
local realBegin = Bot.begin_zone
Bot.begin_zone = function(z) started = z end
Bot.state = "idle"
Bot.paused = false
sowvar.antiBotLastSent = 0
Bot.instanceQuery = nil
Bot.loop = { list = { "муравейник", "тоннель_бесов" }, idx = 0, deleteAt = {} }
Bot.instances = { ["муравейник"] = { seconds = 89, manual = false } }
Bot.instancesAt = Bot.now()
started = nil
local circle_started = Bot.circle_step()
check(circle_started == true and started == "тоннель_бесов" and Bot.loop.idx == 2,
  "круг: активную зону пропустил, свободную запустил")

-- все зоны заняты — ждём
Bot.loop = { list = { "муравейник" }, idx = 0, deleteAt = {} }
Bot.instances = { ["муравейник"] = { seconds = 89 } }
Bot.instancesAt = Bot.now()
started = nil
local circle_wait = Bot.circle_step()
check(circle_wait == false and started == nil, "круг: все зоны заняты — ждём (очередь идёт)")

-- «удалите вручную» — сначала обл удалить <направление>
Bot.loop = { list = { "хельхейм" }, idx = 0, deleteAt = {} }
Bot.instances = { ["хельхейм"] = { manual = true } }
Bot.instancesAt = Bot.now()
Bot.zones["хельхейм"] = { entry = { dir = "запад" }, steps = {} }
sent = {}
started = nil
local circle_deleted = Bot.circle_step()
check(sent[#sent] == "обл удалить запад" and Bot.circleDelete ~= nil and
  started == nil and circle_deleted == false,
  "круг: «удалите вручную» — удаляем и ждём проверку")
Bot.circleDelete = nil
Bot.instanceQuery = nil

-- после удаления зоны нет в «обл» — стартуем её
Bot.instances = {}
Bot.instancesAt = Bot.now()
Bot.loop.idx = 0
started = nil
Bot.circle_step()
check(started == "хельхейм", "круг: после удаления зона свободна — идём")

-- «обл» не ответил — идём без проверки кулдаунов
Bot.loop = { list = { "a", "b" }, idx = 1, deleteAt = {} }
started = nil
Bot.circle_fallback()
check(started == "b", "круг: нет ответа «обл» — идём в следующую зону")

-- тик круга сам запрашивает «обл»
Bot.loop = { list = { "a" }, idx = 0, deleteAt = {} }
Bot.state = "idle"
Bot.instanceQuery = nil
sent = {}
Bot.circle_tick()
check(sent[#sent] == "обл" and Bot.instanceQuery == "circle",
  "круг: тик спрашивает «обл»")
Bot.instanceQuery = nil

Bot.begin_zone = realBegin
Bot.zones["хельхейм"] = nil
Bot.instanceQuery = nil
Bot.circleDelete = nil
Bot.state = "idle"

-- ===== 29. старт/перезагрузка перечитывают файл зоны =====
Bot.save_zone("reloadzone", { steps = { { dir = "юг", room = 800 } } })
Bot.zones["reloadzone"] = { steps = {
  { dir = "юг", room = 801 }, { dir = "юг", room = 802 }, { dir = "юг", room = 803 },
} }
Bot.save_zone("reloadzone", { steps = {
  { dir = "восток", room = 810 }, { dir = "юг", room = 811 },
} })
local rl = Bot.reload_zone("reloadzone")
check(rl and #rl.steps == 2 and rl.steps[1].dir == "восток",
  "reload: файл перечитан, кэш заменён (шагов " .. tostring(rl and #rl.steps) .. ")")

-- .бот старт тоже берёт свежий файл, а не кэш
Bot.zones["reloadzone"] = { steps = { { dir = "юг", room = 801 } } }
Bot.state, Bot.paused = "idle", false
Bot.queue, Bot.resume = {}, nil
Bot.entryDone = false
Bot.hp, Bot.hpMax = 1000, 1000
Bot.mv, Bot.mvMax = 1800, 2000
Bot.config.restBelow, Bot.config.lowHpPercent = 0, 0
Bot.combat.engagedAt, Bot.combat.skipRoom, Bot.combat.attacked = 0, nil, nil
Bot.mobs, Bot.battle = {}, false
msdp.ROOM = { VNUM = 800, NAME = "Старт", EXITS = {} }
Bot.on_msdp_room()
sent = {}
Bot.begin_zone("reloadzone")
check(Bot.route and #Bot.route.steps == 2 and Bot.route.steps[1].dir == "восток",
  "старт: маршрут взят из свежего файла (шагов " ..
  tostring(Bot.route and #Bot.route.steps) .. ")")
Bot.state, Bot.route, Bot.i = "idle", nil, 0
Bot.resume = nil

-- .бот перезагрузить «зона»
Bot.zones["reloadzone"] = { steps = { { dir = "юг", room = 801 } } }
Bot.command("перезагрузить", "reloadzone")
check(Bot.zones["reloadzone"] and #Bot.zones["reloadzone"].steps == 2,
  "перезагрузить: кэш зоны обновлён")
Bot.zones["reloadzone"] = nil

-- ===== 30. .бот зоны: локальный список маршрутов =====
Bot.save_zone("listzone", {
  entry = { vnum = "1", dir = "запад", num = 7, title = "Тестовая зона", maxdiff = 2 },
  mode = "list",
  kill = { ["Моб"] = true },
  aggro = { ["Агрессор"] = true },
  steps = { { dir = "запад", room = 2 }, { cmd = "г помогу", room = 2 } },
})
Bot.zones["listzone"] = nil
local ignore = io.open(Bot.base_dir() .. "/zones/ignore.txt", "wb")
ignore:write("not lua\n")
ignore:close()
local broken = io.open(Bot.zone_path("brokenzone"), "wb")
broken:write("this is not lua\n")
broken:close()

Bot.loop = { list = { "listzone" }, idx = 0, deleteAt = {} }
Bot.zone, Bot.resume = nil, nil
Bot.state, Bot.paused = "idle", false
local files = Bot.zone_files()
local has_list, has_broken, has_ignore = false, false, false
for _, name in ipairs(files or {}) do
  if name == "listzone" then has_list = true end
  if name == "brokenzone" then has_broken = true end
  if name == "ignore" or name == "ignore.txt" then has_ignore = true end
end
check(has_list and has_broken and not has_ignore,
  "зоны: список файлов (lua есть, посторонние нет)")
check(Bot.zones["listzone"] == nil, "зоны: zone_files не заполняет кэш")
local lz = Bot.read_zone("listzone")
check(lz and #lz.steps == 2 and lz.mode == "list" and lz.entry.title == "Тестовая зона",
  "зоны: read_zone читает метаданные без кэша")
check(Bot.zones["listzone"] == nil, "зоны: read_zone не заполняет кэш")

local out = {}
local realEcho = Bot.echo
Bot.echo = function(msg) out[#out + 1] = tostring(msg) end
sent = {}
Bot.instanceQuery = nil
local ok_list, err_list = pcall(Bot.command, "зоны", "")
Bot.echo = realEcho
local text = table.concat(out, "\n")
check(ok_list, "зоны: команда без ошибок (" .. tostring(err_list) .. ")")
check(text:find("listzone", 1, true) ~= nil and text:find("Тестовая зона", 1, true) ~= nil,
  "зоны: вывод содержит имя и вход")
check(text:find("шагов", 1, true) ~= nil and text:find("целей", 1, true) ~= nil,
  "зоны: вывод содержит шаги и цели")
check(text:find("не читается", 1, true) ~= nil, "зоны: битый файл не ломает список")
check(text:find("[в круге]", 1, true) ~= nil, "зоны: отметка «в круге»")
check(#sent == 0 and Bot.instanceQuery == nil, "зоны: не отправляет «обл» на сервер")

sent = {}
Bot.instanceQuery = nil
sowvar.antiBotLastSent = 0
Bot.command("обл", "")
check(sent[#sent] == "обл" and Bot.instanceQuery == "show",
  "обл: команда по-прежнему запрашивает экземпляры зон")
Bot.instanceQuery = nil

-- ===== 31. замер: повтор хода без счёта попыток =====
timers = {}
Bot.config.holdRetryDelay = 0.1
Bot.state, Bot.paused = "walk", false
Bot.route = { steps = { { dir = "запад", room = 305 } } }
Bot.i, Bot.deadline = 1, 0
Bot.expect, Bot.awaiting = "305", false
Bot.walk_repair = nil
Bot.doorAttempts = 5
Bot.recover = { step = 0, count = 0, fails = 0 }
Bot.hold, Bot.holdWarned = nil, nil
Bot.lastRoomVnum, Bot.room.vnum = "304", "304"
Bot.battle, Bot.mobs = false, {}
Bot.hp, Bot.hpMax = 1000, 1000
Bot.mv, Bot.mvMax = 1800, 2000
Bot.config.restBelow, Bot.config.lowHpPercent = 0, 0
msdp.ROOM = { VNUM = "304", NAME = "Паутина", EXITS = { w = 305 } }
Bot.block.open, Bot.segment.lines, Bot.mobs = false, {}, {}
sent = {}
Bot.on_text_line("Вы замерли на месте, не в силах шевельнуться!")
check(Bot.hold == true, "замер: состояние распознано")
check(#Bot.segment.lines == 0 and #Bot.mobs == 0,
  "замер: строка не попала в содержимое комнаты")
check(Bot.doorAttempts == 5, "замер: счётчик попыток не увеличен")
check(Bot.recover.count == 0 and Bot.recover.fails == 0,
  "замер: recovery не тронут")
check(#sent == 0, "замер: команда сразу не отправляется")

Bot.walk.timeout()
check(sent[1] == "очистить" and #sent == 1,
  "замер: перед повтором очередь снята «очистить»")
check(Bot.state == "walk" and Bot.doorAttempts == 5,
  "замер: timeout не увеличил счётчик и не остановил бота")
advance(0.2)
check(sent[2] == "запад" and #sent == 2, "замер: ход повторён")
check(Bot.doorAttempts == 5 and Bot.state == "walk",
  "замер: повтор не израсходовал лимит")

Bot.walk.timeout()
check(sent[3] == "очистить" and #sent == 3,
  "замер: перед следующим повтором снова «очистить»")
advance(0.2)
check(sent[4] == "запад" and Bot.doorAttempts == 5,
  "замер: повтор продолжается без счёта")

-- освободились: смена комнаты снимает замер и обычные счётчики
Bot.expect = "305"
msdp.ROOM = { VNUM = "305", NAME = "Выбрались", EXITS = {} }
Bot.on_msdp_room()
check(Bot.hold == nil and Bot.holdWarned == nil,
  "замер: смена комнаты сняла состояние")
check(Bot.doorAttempts == 0 and Bot.i == 2,
  "замер: после освобождения шаг и счётчики обычные")

-- отказ хода во время замирания — тоже без счёта попыток
timers = {}
Bot.state, Bot.paused = "walk", false
Bot.route = { steps = { { dir = "запад", room = 305 } } }
Bot.i, Bot.deadline = 1, 0
Bot.expect, Bot.awaiting = "305", false
Bot.walk_repair = nil
Bot.doorAttempts = 5
Bot.recover = { step = 0, count = 0, fails = 0 }
Bot.hold, Bot.holdWarned = true, true
Bot.lastRoomVnum = "304"
sent = {}
Bot.on_blocked_move("направление")
check(Bot.state == "walk" and Bot.doorAttempts == 5,
  "замер: отказ хода не увеличил счётчик")
advance(0.2)
check(sent[#sent] == "запад", "замер: отказ хода тоже повторяет движение")

-- recovery во время замирания: повторяем последний ход без счётчика
timers = {}
Bot.state = "walk"
Bot.route = { steps = { { dir = "запад", room = 305 } } }
Bot.i, Bot.deadline = 1, 0
Bot.expect, Bot.awaiting = nil, false
Bot.doorAttempts = 5
Bot.recover = { step = 0, count = 0, fails = 0 }
Bot.walk_repair = { dirs = { "запад" }, target = "305", last = "запад" }
Bot.hold, Bot.holdWarned = true, true
sent = {}
Bot.walk.timeout()
check(sent[1] == "очистить" and #sent == 1,
  "замер: recovery перед повтором снимает очередь")
advance(0.2)
check(sent[2] == "запад" and #sent == 2 and Bot.doorAttempts == 5 and
  Bot.walk_repair ~= nil, "замер: recovery повторяет ход без счёта")

Bot.walk_repair = nil
Bot.hold, Bot.holdWarned = nil, nil
Bot.state, Bot.route, Bot.i = "idle", nil, 0

-- ===== 31b. каст и очередь команд =====
-- «Вы произнесли магические слова …» — персонаж занят кулдауном (2 с)
timers = {}
sowvar.antiBotLastSent = 0
Bot.state, Bot.paused = "idle", false
Bot.cast_reset()
Bot.block.open, Bot.segment.lines, Bot.mobs = false, {}, {}
Bot.room.vnum = "500"
msdp.ROOM = { VNUM = "500", NAME = "Зал", EXITS = {} }
Bot.on_text_line("Вы произнесли магические слова 'оковы тьмы'...")
check(Bot.casting() == true and Bot.busy() == true,
  "каст: строка успеха включает занятость")
check(#Bot.segment.lines == 0 and #Bot.mobs == 0,
  "каст: строка не попала в содержимое комнаты")
advance(2.5)
check(Bot.casting() == false, "каст: окно закрылось по castBusy")

-- отказ «занят» продлевает окно, пока каст ещё идёт
Bot.castUntil = NOW + 0.5
Bot.on_text_line("Вы не можете двигаться!")
check(Bot.casting() == true and Bot.castUntil > NOW + 1,
  "каст: отказ «занят» продлевает окно")
Bot.cast_reset()

-- ход во время каста: снимаем очередь «очистить» и идём сразу
timers = {}
Bot.state, Bot.paused = "walk", false
Bot.route = { steps = { { dir = "запад", room = 305 } } }
Bot.i, Bot.expect, Bot.awaiting = 1, nil, false
Bot.deadline, Bot.waitUntil = 0, 0
Bot.walk_repair, Bot.hold, Bot.blind = nil, nil, false
Bot.battle, Bot.mobs = false, {}
Bot.lastRoomVnum, Bot.room.vnum = "304", "304"
Bot.doorAttempts = 0
Bot.recover = { step = 0, count = 0, fails = 0 }
Bot.hp, Bot.hpMax = 1000, 1000
Bot.config.clearWhenBusy, Bot.config.clearOnMoveRetry = true, true
Bot.config.restBelow, Bot.config.lowHpPercent = 0, 0
msdp.ROOM = { VNUM = "304", NAME = "Паутина", EXITS = { w = 305 } }
Bot.castUntil = NOW + 2
sent = {}
Bot.walk.move(Bot.route.steps[1])
check(sent[1] == "очистить" and sent[2] == "запад",
  "каст: перед ходом очередь снимается «очистить» (получено: " ..
  tostring(sent[1]) .. ", " .. tostring(sent[2]) .. ")")
check(Bot.casting() == false and Bot.expect == "305",
  "каст: окно сброшено, ход ушёл в комнату 305")

-- очистка недоступна (антибот) — ход отложен, дубля нет
Bot.castUntil = NOW + 2
sowvar.antiBotLastSent = 1
sent = {}
Bot.expect, Bot.awaiting, Bot.deadline = nil, false, 0
Bot.walk.move(Bot.route.steps[1])
check(#sent == 0 and Bot.expect == nil and Bot.deadline == 0,
  "каст: без очистки ход отложен до конца окна")
sowvar.antiBotLastSent = 0
Bot.cast_reset()

-- таймаут во время каста: попытка не тратится, ход не дублируется
timers = {}
Bot.state = "walk"
Bot.expect, Bot.awaiting, Bot.deadline = "305", false, 0
Bot.doorAttempts = 0
Bot.castUntil = NOW + 2
sent = {}
Bot.walk.timeout()
check(sent[1] == "очистить" and #sent == 1,
  "каст: таймаут снимает очередь и не повторяет ход сразу")
check(Bot.doorAttempts == 0, "каст: таймаут не израсходовал попытку")
advance(0.5)
check(sent[#sent] == "запад",
  "каст: после «очистить» ход повторён (получено: " .. tostring(sent[#sent]) .. ")")

-- отказ хода во время каста — не расходуем лимит
timers = {}
Bot.castUntil = NOW + 2
Bot.expect = nil
sent = {}
Bot.on_blocked_move("направление")
check(Bot.doorAttempts == 0 and Bot.state == "walk",
  "каст: отказ хода не расходует попытку")
Bot.cast_reset()
advance(1.5)

-- после действия (портал «войти») ход ждёт смену комнаты, а не уходит вслепую
timers = {}
Bot.state, Bot.paused = "walk", false
Bot.route = { steps = {
  { cmd = "войти", room = 166055 },
  { dir = "восток", room = 166002 },
} }
Bot.i = 2
Bot.expect, Bot.awaiting = nil, false
Bot.deadline, Bot.waitUntil = 0, 0
Bot.walk_repair, Bot.hold, Bot.blind = nil, nil, false
Bot.battle, Bot.mobs = false, {}
Bot.doorAttempts = 0
Bot.recover = { step = 0, count = 0, fails = 0 }
Bot.config.cmdRoomWait = 2
Bot.room.vnum, Bot.lastRoomVnum = "166055", "166055"
Bot.actAt, Bot.actFrom = NOW, "166055"
msdp.ROOM = { VNUM = "166055", NAME = "Портальные врата", EXITS = { w = 166054 } }
sent = {}
Bot.walk.move(Bot.route.steps[2])
check(#sent == 0 and Bot.expect == nil,
  "действие: ход не уходит, пока комната не сменилась (портал в очереди)")

msdp.ROOM = { VNUM = "166080", NAME = "У лазуритовой башни", EXITS = { e = 166002 } }
Bot.on_msdp_room()
advance(0.5)
check(sent[#sent] == "восток" and Bot.expect == "166002",
  "действие: после смены комнаты ход уходит в нужную комнату (получено: " ..
  tostring(sent[#sent]) .. ")")

Bot.state, Bot.route, Bot.i = "idle", nil, 0
Bot.expect, Bot.awaiting, Bot.deadline = nil, false, 0
Bot.actAt, Bot.actFrom = 0, nil
Bot.config.cmdRoomWait = 2.0

-- ===== 31b2. таймаут хода: «очистить» перед повтором движения =====
timers = {}
sowvar.antiBotLastSent = 0
sowvar.clearDisabledUntil = 0
Bot.clearDisabledUntil = 0
Bot.state, Bot.paused = "walk", false
Bot.route = { steps = { { dir = "запад", room = 305 }, { dir = "юг", room = 306 } } }
Bot.i, Bot.expect, Bot.awaiting = 1, "305", false
Bot.deadline = NOW - 1
Bot.walk_repair, Bot.hold, Bot.blind = nil, nil, false
Bot.battle, Bot.mobs = false, {}
Bot.doorAttempts = 0
Bot.recover = { step = 0, count = 0, fails = 0 }
Bot.cast_reset()
Bot.config.clearOnMoveRetry = true
Bot.config.doorRetryDelay = 0.4
Bot.hp, Bot.hpMax = 1000, 1000
Bot.config.restBelow, Bot.config.lowHpPercent = 0, 0
msdp.ROOM = { VNUM = "304", NAME = "Паутина", EXITS = { w = 305 } }
sent = {}
Bot.walk.timeout()
check(sent[1] == "очистить" and #sent == 1,
  "таймаут: перед повтором движения очередь снята «очистить»")
check(Bot.doorAttempts == 1 and Bot.state == "walk",
  "таймаут: попытка повтора учтена один раз")
advance(0.5)
check(sent[2] == "запад" and Bot.expect == "305" and #sent == 2,
  "таймаут: после «очистить» ход повторён (получено: " .. tostring(sent[2]) .. ")")

-- если за время задержки пришёл ack и шаг сдвинулся, старый ход не повторяем
timers = {}
Bot.state, Bot.paused = "walk", false
Bot.route = { steps = { { dir = "запад", room = 305 }, { dir = "юг", room = 306 } } }
Bot.i, Bot.expect, Bot.awaiting, Bot.deadline = 1, "305", false, NOW - 1
Bot.walk_repair, Bot.hold, Bot.blind = nil, nil, false
Bot.battle, Bot.mobs = false, {}
Bot.doorAttempts = 0
Bot.recover = { step = 0, count = 0, fails = 0 }
Bot.cast_reset()
sent = {}
Bot.walk.timeout()
Bot.i, Bot.expect = 2, nil
advance(0.5)
check(sent[1] == "очистить" and #sent == 1,
  "таймаут: поздний ack отменил повторную отправку хода")

-- clearOnMoveRetry = false: старое поведение без «очистить»
timers = {}
Bot.state, Bot.paused = "walk", false
Bot.route = { steps = { { dir = "запад", room = 305 } } }
Bot.i, Bot.expect, Bot.awaiting, Bot.deadline = 1, "305", false, NOW - 1
Bot.walk_repair, Bot.hold, Bot.blind = nil, nil, false
Bot.battle, Bot.mobs = false, {}
Bot.doorAttempts = 0
Bot.recover = { step = 0, count = 0, fails = 0 }
Bot.cast_reset()
Bot.config.clearOnMoveRetry = false
sent = {}
Bot.walk.timeout()
check(#sent == 0, "таймаут: clearOnMoveRetry=false не шлёт «очистить»")
advance(0.5)
check(sent[1] == "запад" and #sent == 1,
  "таймаут: clearOnMoveRetry=false повторяет ход как раньше")
Bot.config.clearOnMoveRetry = true

-- очистка недоступна (disableClear): не повторяем вслепую, ждём
timers = {}
Bot.state, Bot.paused = "walk", false
Bot.route = { steps = { { dir = "запад", room = 305 } } }
Bot.i, Bot.expect, Bot.awaiting, Bot.deadline = 1, "305", false, NOW - 1
Bot.walk_repair, Bot.hold, Bot.blind = nil, nil, false
Bot.battle, Bot.mobs = false, {}
Bot.doorAttempts = 0
Bot.recover = { step = 0, count = 0, fails = 0 }
Bot.cast_reset()
sowvar.clearDisabledUntil = NOW + 2
Bot.clearDisabledUntil = NOW + 2
sent = {}
Bot.walk.timeout()
check(#sent == 0 and Bot.doorAttempts == 0,
  "таймаут: без доступной очистки ход не повторяется вслепую")
advance(0.5)
check(#sent == 0 and Bot.doorAttempts == 0,
  "таймаут: пока очистка недоступна, повтор отложен")
advance(2.0)
check(sent[1] == "очистить" and sent[2] == "запад" and Bot.doorAttempts == 1,
  "таймаут: после включения очистки ход повторён один раз")
sowvar.clearDisabledUntil = 0
Bot.clearDisabledUntil = 0

-- recovery по таймауту тоже снимает очередь перед повтором
timers = {}
Bot.state, Bot.paused = "walk", false
Bot.route = { steps = { { dir = "запад", room = 305 } } }
Bot.i, Bot.expect, Bot.awaiting, Bot.deadline = 1, nil, false, NOW + 3
Bot.walk_repair = { dirs = {}, target = "305", last = "запад" }
Bot.hold = nil
Bot.doorAttempts = 0
Bot.recover = { step = 0, count = 0, fails = 0 }
Bot.cast_reset()
Bot.room.vnum = "304"
msdp.ROOM = { VNUM = "304", NAME = "Паутина", EXITS = {} }
sent = {}
Bot.walk.timeout()
check(sent[1] == "очистить" and #sent == 1,
  "recovery: перед повтором хода очередь снята «очистить»")
check(Bot.walk_repair ~= nil and Bot.doorAttempts == 1,
  "recovery: попытка повтора учтена")
advance(0.5)
check(sent[2] == "запад" and #sent == 2,
  "recovery: после «очистить» ход повторён (получено: " .. tostring(sent[2]) .. ")")
Bot.walk_repair = nil
Bot.state, Bot.route, Bot.i = "idle", nil, 0
Bot.expect, Bot.awaiting, Bot.deadline = nil, false, 0

-- ===== 31c. рассинхрон карты: выравнивание и маршрут без recovery =====
-- карта отстала, но комната с нашим VNUM на карте есть — ставим маркер
local real_getId, real_getHash = getRoomIDbyHash, getRoomHashByID
local real_raise, real_center, real_path = raiseEvent, centerview, getPath
local real_map = map
local hash_of = { [111] = "100", [222] = "305" }
map = { currentRoom = 111 }
getRoomHashByID = function(id) return hash_of[id] or "" end
getRoomIDbyHash = function(h)
  if h == "305" then return 222 end
  if h == "100" then return 111 end
  return -1
end
raiseEvent = function(name, id)
  if name == "sysManualLocationSetEvent" then map.currentRoom = id end
end
centerview = function() end
getPath = function() speedWalkDir = { "запад" } end
Bot.room.vnum = "305"
msdp.ROOM = { VNUM = "305", NAME = "Цель", EXITS = {} }
local realign_dirs, realign_reason = Bot.walk.path_to("305")
check(realign_reason == nil and realign_dirs and realign_dirs[1] == "запад",
  "desync: карта выровнена по VNUM, путь построен")
check(hash_of[map.currentRoom] == "305", "desync: маркер карты на нашей комнате")

-- комнаты на карте нет (транзит портала), но msdp подтверждает выход шага —
-- идём по маршруту, а не падаем «карта стоит на 166055, а вы в 166080»
timers = {}
Bot.state, Bot.paused = "walk", false
Bot.route = { steps = { { dir = "восток", room = "166002" } } }
Bot.i = 1
Bot.expect, Bot.awaiting, Bot.deadline = nil, false, 0
Bot.walk_repair, Bot.hold, Bot.blind = nil, nil, false
Bot.battle, Bot.mobs = false, {}
Bot.doorAttempts = 0
Bot.hp, Bot.hpMax = 1000, 1000
Bot.recover = { step = 0, count = 0, fails = 0 }
Bot.cast_reset()
Bot.room.vnum = "166080"
msdp.ROOM = { VNUM = "166080", NAME = "У лазуритовой башни", EXITS = { e = 166002 } }
map = { currentRoom = 111 }
getRoomHashByID = function() return "166055" end
getRoomIDbyHash = function() return -1 end
raiseEvent = nil
centerview = nil
sent = {}
Bot.walk.recover("166002")
check(Bot.state == "walk" and Bot.lastFail == "",
  "desync: без карты маршрут объясняет выход — бот не остановлен")
advance(0.5)
check(sent[#sent] == "восток", "desync: пошли по маршруту без recovery")

Bot.state, Bot.route, Bot.i = "idle", nil, 0
Bot.expect, Bot.awaiting, Bot.deadline = nil, false, 0
getRoomIDbyHash, getRoomHashByID = real_getId, real_getHash
raiseEvent, centerview, getPath, map = real_raise, real_center, real_path, real_map
Bot.lastFail = ""

-- ===== 31d. автоцепочка кастов (nextFrag) =====
local nf_file = io.open(BASE .. "../triggers/caster/rotation/nextFrag.lua", "rb")
if not nf_file then
  fail("nextFrag: файл не найден")
else
  local nf_src = nf_file:read("*a")
  nf_file:close()
  local loader = loadstring or load
  local nf_chunk, nf_err = loader(nf_src, "=nextFrag")
  if not nf_chunk then
    fail("nextFrag: не компилируется: " .. tostring(nf_err))
  else
    local real_caster, real_assist = sow.caster, sowvar.auto_assist
    sow.caster = { rotator = { hasKey = function() return true end, next = function() end } }
    sowvar.auto_assist = true
    matches = { spell = "оковы тьмы" }
    Bot.zone, Bot.mobs = nil, {}

    -- nextFrag читает глобальный in_fight (его ставит триггер статусной строки),
    -- поэтому в стенде выставляем и его, а Bot.battle — для контекста остальных тестов
    Bot.state, Bot.battle, sowvar.is_fighting = "walk", false, false
    Bot.roomFight = nil
    sent = {}
    nf_chunk()
    check(#sent == 0, "nextFrag: на ходу вне боя цепочка не кастует")

    -- бой в комнате идёт (группа): бот не ходит, цепочка работает
    Bot.state, Bot.battle, Bot.roomFight = "walk", false, { at = NOW }
    sowvar.is_fighting = true
    Bot.config.groupFightWait = true
    Bot.config.groupFightRequireGroup = false
    Bot.mobs = { "Скелет воин стоит здесь." }
    sent = {}
    nf_chunk()
    check(sent[#sent] == "колд доминирование",
      "nextFrag: бой в комнате — цепочка продолжается")
    Bot.roomFight = nil

    Bot.state, Bot.battle, sowvar.is_fighting = "idle", true, true
    Bot.mobs = { "Скелет воин стоит здесь." }
    sent = {}
    nf_chunk()
    check(sent[#sent] == "колд доминирование",
      "nextFrag: в бою цепочка продолжается (получено: " .. tostring(sent[#sent]) .. ")")

    Bot.state, Bot.battle, Bot.mobs = "idle", false, {}
    sowvar.is_fighting = false
    sent = {}
    nf_chunk()
    check(#sent == 0, "nextFrag: без боя и без целей каст в пустоту не идёт")

    Bot.state = "idle"
    sow.caster, sowvar.auto_assist = real_caster, real_assist
  end
end

-- ===== 32. ход, отложенный из-за боя, не оставляет expect =====
timers = {}
Bot.state, Bot.paused = "walk", false
Bot.route = { steps = { { dir = "запад", room = 305 } } }
Bot.i, Bot.expect, Bot.awaiting = 1, "305", false
Bot.deadline, Bot.waitUntil = 0, 0
Bot.walk_repair = nil
Bot.battle, Bot.mobs = true, {}
Bot.combat.attacked, Bot.combat.engagedAt = true, 0
Bot.lastRoomVnum, Bot.room.vnum = "304", "304"
Bot.hold, Bot.holdWarned = nil, nil
msdp.ROOM = { VNUM = "304", NAME = "Паутина", EXITS = { w = 305 } }
local held_step = Bot.route.steps[Bot.i]
sent = {}
Bot.walk.move(held_step)
check(Bot.expect == nil and Bot.deadline == 0 and #sent == 0,
  "бой: отложенный ход снимает старый expect")
Bot.battle = false
Bot.walk.pulse()
check(sent[#sent] == "запад" and Bot.expect == "305",
  "бой: после боя pulse снова отправляет ход")
Bot.state, Bot.route, Bot.i = "idle", nil, 0
Bot.expect, Bot.awaiting, Bot.deadline = nil, false, 0
Bot.battle = false
Bot.config.holdRetryDelay = 1.0
Bot.recover = { step = 0, count = 0, fails = 0 }

-- ===== 33. final_steps: после маршрута, без проверки комнаты =====
Bot.save_zone("finalzone", {
  steps = { { dir = "юг", room = 900 } },
  final_steps = {
    { cmd = "гг !путь склад", room = 123 },
    { wait = 0.1 },
    { trigger = "готово" },
  },
})
local fz = Bot.read_zone("finalzone")
check(fz and #fz.final_steps == 3 and fz.final_steps[1].cmd == "гг !путь склад",
  "final: массив прочитан из файла")

local real_expand, real_act = Bot.config.expandActions, Bot.config.waitAfterAct
Bot.config.expandActions, Bot.config.waitAfterAct = false, 0
Bot.state, Bot.paused = "walk", false
Bot.zone = "finalzone"
Bot.route = fz
Bot.i = #fz.steps + 1
Bot.final_i = nil
Bot.expect, Bot.awaiting = nil, false
Bot.deadline, Bot.waitUntil = 0, 0
Bot.battle, Bot.mobs = false, {}
Bot.combat.attacked, Bot.combat.engagedAt = true, 0
Bot.walk_repair, Bot.trigger = nil, nil
Bot.hold, Bot.holdWarned = nil, nil
Bot.stats = { zone = "finalzone", t0 = Bot.now(), money0 = Bot.money, kills = 0 }
Bot.queue, Bot.loop = {}, { list = {}, idx = 0, deleteAt = {} }
Bot.lastRoomVnum, Bot.room.vnum = "999", "999"
sent = {}
Bot.walk.pulse()
check(sent[#sent] == "гг !путь склад" and Bot.final_i == 3 and Bot.waiting(),
  "final: команда выполнена без проверки room, затем пауза")
Bot.waitUntil = 0
Bot.walk.pulse()
check(Bot.trigger and Bot.trigger.final and Bot.final_i == 3,
  "final: trigger ждёт сообщение")
Bot.walk.trigger_line("готово")
check(Bot.final_i == 4, "final: trigger сдвинул финальный шаг")
Bot.walk.pulse()
check(Bot.state == "idle" and Bot.route == nil and Bot.final_i == nil,
  "final: после финальных действий зона завершена")
Bot.config.expandActions, Bot.config.waitAfterAct = real_expand, real_act
Bot.zones["finalzone"] = nil

-- уборка
getRoomIDbyHash = realGetRoom
Bot.record.name = nil
Bot.record.entry = nil
Bot.stop()
Bot.state = "idle"

-- эвристика имён и лор удалены (цели считаются номером, а не именем)
check(Bot.is_continuation_line("...светится розовым сиянием.") == true,
  "is_continuation_line: «...» — продолжение")
check(Bot.is_continuation_line("Безликая душа блуждает царством мертвых.") == false,
  "is_continuation_line: имя с заглавной — не продолжение")

-- ===== trigger: шаг «ждать сообщение» =====
-- В конце, чтобы сдвиг времени не влиял на чувствительный к тику recovery-тест
local function trigger_setup()
  Bot.route = { steps = {
    { trigger = "мост со скрипом опустился", room = 166076, timeout = 5 },
    { cmd = "войти", room = 166076 },
  } }
  Bot.zone = "testzone"
  Bot.i = 1
  Bot.state = "walk"
  Bot.expect, Bot.awaiting = nil, false
  Bot.recover = { step = 0, count = 0, fails = 0 }
  Bot.deadline, Bot.waitUntil = 0, 0
  Bot.paused, Bot.battle = false, false
  Bot.mobs, Bot.segment.lines = {}, {}
  Bot.walk_repair, Bot.jump = nil, nil
  Bot.jumpCounts = {}
  Bot.doorAttempts = 0
  Bot.act_retry = 0
  Bot.act_wait = nil
  Bot.trigger = nil
  Bot.triggerSeen = {}
  Bot.hold = nil
  Bot.combat.engagedAt = 0
  Bot.lastFail = ""
  msdp.ROOM = { VNUM = 166076, NAME = "Перед мостом", EXITS = {} }
  Bot.on_msdp_room()
end

trigger_setup()
expanded = {}
Bot.walk.pulse()
check(Bot.trigger ~= nil, "trigger: ожидание сообщения включено")
check(Bot.i == 1, "trigger: шаг не сдвинут без сообщения (Bot.i=" .. tostring(Bot.i) .. ")")

feed("Огромный подвесной мост со скрипом опустился на этот берег.")
check(Bot.trigger == nil and Bot.i == 2,
  "trigger: сообщение пришло — шаг сдвинут (Bot.i=" .. tostring(Bot.i) .. ")")
advance(0.2)
check(expanded[#expanded] == "войти",
  "trigger: после сообщения выполняем следующий шаг (получено: " ..
  tostring(expanded[#expanded]) .. ")")

-- таймаут: сообщение не пришло (форсируем дедлайн, не сдвигая общее время)
trigger_setup()
Bot.walk.pulse()
Bot.trigger.deadline = Bot.now() - 1
Bot.walk.pulse()
check(Bot.state == "idle" and tostring(Bot.lastFail):find("не дождался") ~= nil,
  "trigger: таймаут — останов (получено: " .. tostring(Bot.lastFail) .. ")")

-- ===== trigger: пред-взвод (сообщение пришло, пока шаг ещё не активен) =====
-- Воспроизводит случай «Астарот мертв»: строка-смерть приходит ВО ВРЕМЯ боя,
-- когда W.pulse ещё не доходит до шага { trigger = … } (in_battle выходит раньше).
-- Раньше такая строка терялась и бот падал с «не дождался сообщения». Теперь
-- W.prearm_line запоминает её, и шаг идёт дальше без ожидания.
local function trigger_race_setup()
  Bot.route = { steps = {
    { dir = "запад", room = 134057 },
    { trigger = "Астарот мертв", room = 134057, timeout = 5 },
    { cmd = "оов алтарь", room = 134057 },
  } }
  Bot.zone = "testrace"
  Bot.i = 2
  Bot.state = "walk"
  Bot.expect, Bot.awaiting = nil, false
  Bot.recover = { step = 0, count = 0, fails = 0 }
  Bot.deadline, Bot.waitUntil = 0, 0
  Bot.lookPending = nil
  Bot.paused, Bot.battle = false, false
  Bot.mobs, Bot.segment.lines = {}, {}
  Bot.walk_repair, Bot.jump = nil, nil
  Bot.jumpCounts = {}
  Bot.doorAttempts = 0
  Bot.act_retry = 0
  Bot.act_wait = nil
  Bot.trigger = nil
  Bot.triggerSeen = {}
  Bot.hold = nil
  Bot.roomFight = nil
  Bot.combat.engagedAt = 0
  Bot.combat.attacked = true    -- в комнате уже «били» — второй раз не бьём
  Bot.lastFail = ""
  msdp.ROOM = { VNUM = 134057, NAME = "Огромный черный алтарь", EXITS = {} }
  Bot.on_msdp_room()
end

-- основная раса: смерть Астарота пришла в бою и запомнена пред-взводом
trigger_race_setup()
Bot.battle = true
feed("Астарот мертв. R.I.P.")
check(Bot.triggerSeen[2] == true,
  "trigger: сообщение в бою запомнено пред-взводом")
check(Bot.i == 2,
  "trigger: в бою шаг не сдвинут (Bot.i=" .. tostring(Bot.i) .. ")")
-- бой окончился, мобов нет: шаг-триггер видит готовое сообщение и идёт дальше
Bot.battle = false
Bot.mobs = {}
expanded = {}
Bot.walk.pulse()
advance(0.2)
check(Bot.state == "walk" and tostring(Bot.lastFail) == "",
  "trigger: не остановился на уже пришедшем сообщении (lastFail=" ..
  tostring(Bot.lastFail) .. ")")
check(expanded[#expanded] == "оов алтарь",
  "trigger: после пред-взвода выполняется следующий шаг (получено: " ..
  tostring(expanded[#expanded]) .. ")")

-- окно «Bot.i ещё на dir-шаге, но комната уже целевая»: скан видит trigger вперёд
trigger_race_setup()
Bot.i = 1
feed("Астарот мертв. R.I.P.")
check(Bot.triggerSeen[2] == true,
  "trigger: пред-взвод находит шаг-триггер вперёд по маршруту (Bot.i=1)")

-- негатив: строка пришла В ДРУГОЙ комнате — шагу не засчитывается
trigger_race_setup()
msdp.ROOM.VNUM = "999999"
Bot.triggerSeen = {}
feed("Астарот мертв. R.I.P.")
check(Bot.triggerSeen[2] == nil,
  "trigger: сообщение из другой комнаты не засчитывается шагу")

-- ===== triggers: companion-файл зоны <зона>.trigger.lua =====
local function write_file(path, text)
  local f = assert(io.open(path, "wb"))
  f:write(text)
  f:close()
end

Bot.save_zone("trigzone", {
  entry = { vnum = "302049", dir = "юг", maxdiff = 3, title = "Логовище" },
  steps = { { cmd = "качнуть круг", room = 302050 } },
})
write_file(Bot.trigger_path("trigzone"), [==[
return {
  { regex = "^кольцо (?<n>.+)$", room = 302050,
    body = function(m) return "остановить " .. m.n end },
  { regex = "^сундук$", room = 302051,
    body = function(m) return "открыть сундук" end },
  { regex = "^мост$", send = "идти", once = true },
  { regex = "^эхо (?<n>.+)$", body = "return 'повтор ' .. matches.n" },
}
]==])
Bot.zones["trigzone"] = nil
local tz = Bot.read_zone("trigzone")
check(tz and type(tz.triggers) == "table" and #tz.triggers == 4 and
  type(tz.triggers[1].body) == "function",
  "триггеры: companion читается, body — функция")

Bot.route, Bot.zone = tz, "trigzone"
Bot.state, Bot.paused = "walk", false
Bot.hp, Bot.hpMax = 1000, 1000
Bot.config.dry = false
sowvar.antiBotLastSent = 0
msdp.ROOM = { VNUM = 302050, NAME = "Кольца", EXITS = {} }
Bot.arm_zone_triggers()
check(#Bot.zoneTriggers == 4, "триггеры: поставлены (получено " ..
  tostring(#Bot.zoneTriggers) .. ")")
local t1, t2 = Bot.zoneTriggers[1], Bot.zoneTriggers[2]
local t3, t4 = Bot.zoneTriggers[3], Bot.zoneTriggers[4]
sent = {}
fireTrigger(t1, { n = "пятое" })
check(sent[#sent] == "остановить пятое",
  "триггеры: body-функция вернула команду (получено " .. tostring(sent[#sent]) .. ")")
-- после команды триггера бот на паузе: атака идёт через «очистить» и сняла бы её
check(Bot.waiting() and Bot.waitUntil > Bot.now(),
  "триггеры: после команды бот ждёт (waitUntil=" .. tostring(Bot.waitUntil) .. ")")
Bot.waitUntil = 0

-- разные комнаты: правило 302050 молчит в 302051, правило 302051 — наоборот
fireTrigger(t2, {})
check(#sent == 1, "триггеры: правило другой комнаты не срабатывает")
msdp.ROOM = { VNUM = 302051, NAME = "Сокровищница", EXITS = {} }
sent = {}
fireTrigger(t2, {})
check(sent[#sent] == "открыть сундук",
  "триггеры: правило для 302051 срабатывает (получено " .. tostring(sent[#sent]) .. ")")
fireTrigger(t1, { n = "пятое" })
check(#sent == 1, "триггеры: правило 302050 молчит в 302051")

-- body-строка и once
msdp.ROOM = { VNUM = 302050, NAME = "Кольца", EXITS = {} }
sent = {}
fireTrigger(t4, { n = "гром" })
check(sent[#sent] == "повтор гром",
  "триггеры: body-строка работает (получено " .. tostring(sent[#sent]) .. ")")
fireTrigger(t3, {})
fireTrigger(t3, {})
check(#sent == 2 and sent[#sent] == "идти",
  "триггеры: once срабатывает один раз (получено " .. tostring(#sent) .. ")")

-- остановка снимает триггеры зоны
Bot.disarm_zone_triggers()
check(#Bot.zoneTriggers == 0 and tempTriggers[t1] == nil,
  "триггеры: сняты при остановке")
Bot.state = "idle"

-- walk_begin сам ставит триггеры зоны
Bot.route = { triggers = tz.triggers, steps = { { wait = 0.1 } } }
Bot.zone = "trigzone"
Bot.state, Bot.paused = "walk", false
Bot.i = 1
Bot.hp, Bot.hpMax = 1000, 1000
Bot.mv, Bot.mvMax = 1800, 2000
Bot.expect, Bot.awaiting = nil, false
Bot.deadline, Bot.waitUntil = 0, 0
Bot.battle, Bot.mobs = false, {}
Bot.config.restBelow, Bot.config.lowHpPercent = 0, 0
Bot.combat.engagedAt, Bot.combat.attacked = 0, nil
Bot.walk_repair, Bot.jump = nil, nil
Bot.queue = {}
Bot.walk_begin()
check(#Bot.zoneTriggers == 4, "триггеры: walk_begin ставит (получено " ..
  tostring(#Bot.zoneTriggers) .. ")")
Bot.disarm_zone_triggers()
Bot.state, Bot.route, Bot.zone, Bot.i = "idle", nil, nil, 0
advance(0.2)

-- ===== triggers: пауза после триггера не даёт боту сразу ударить =====
-- Атака и действия бота идут через sow.sendWithClear() и начинаются с
-- «очистить»: без паузы оно снимает команду триггера из очереди сервера.
Bot.save_zone("trigpause", { steps = { { dir = "юг", room = 401 } } })
write_file(Bot.trigger_path("trigpause"), [==[
return {
  { regex = "^мертвый тритон$", room = 500, send = "дать труп тритон" },
  { regex = "^сам$", room = 500, body = function() Bot.send("дать труп тритон") end },
}
]==])
Bot.zones["trigpause"] = nil
Bot.rulesCache["trigpause"] = nil
local pz = Bot.read_zone("trigpause")
Bot.route, Bot.zone = pz, "trigpause"
Bot.state, Bot.paused = "walk", false
Bot.i = 1
Bot.hp, Bot.hpMax = 1000, 1000
Bot.mv, Bot.mvMax = 1800, 2000
Bot.expect, Bot.awaiting = nil, false
Bot.deadline, Bot.waitUntil = 0, 0
Bot.lookPending, Bot.blind, Bot.hold = nil, nil, nil
Bot.battle, Bot.mobs = false, {}
Bot.playerInRoom = false
Bot.noAttack = {}
Bot.config.restBelow, Bot.config.lowHpPercent = 0, 0
Bot.config.skipFightWithPlayer = false
Bot.config.waitAfterTrigger = 1.0
Bot.combat.room, Bot.combat.attempts = nil, 0
Bot.combat.skipRoom, Bot.combat.refreshed, Bot.combat.attacked = nil, nil, nil
Bot.combat.engagedAt = 0
Bot.rest.active = false
Bot.castUntil = 0
Bot.walk_repair, Bot.jump = nil, nil
sowvar.antiBotLastSent = 0
sowvar.assist_who = {}
msdp.ROOM = { VNUM = 500, NAME = "Озеро", EXITS = {} }
Bot.on_msdp_room()
Bot.mobs = { "Сирена лежит на воде." }
Bot.arm_zone_triggers()
sent = {}
fireTrigger(Bot.zoneTriggers[1], {})
check(sent[#sent] == "дать труп тритон",
  "пауза: команда триггера ушла (получено " .. tostring(sent[#sent]) .. ")")
check(Bot.waiting(), "пауза: после триггера бот ждёт")
sent = {}
Bot.walk.pulse()
check(#sent == 0, "пауза: во время ожидания бот не бьёт и не идёт (получено " ..
  tostring(#sent) .. ")")
Bot.waitUntil = 0
Bot.walk.pulse()
check(sent[#sent] == "clear:" .. attack_cmd,
  "пауза: после ожидания бот бьёт (получено " .. tostring(sent[#sent]) .. ")")
-- pause у правила переопределяет настройку
Bot.waitUntil = 0
pz.triggers[1].pause = 0
fireTrigger(Bot.zoneTriggers[1], {})
check(not Bot.waiting(), "пауза: pause = 0 отключает ожидание")
Bot.waitUntil = 0
pz.triggers[1].pause = 2
fireTrigger(Bot.zoneTriggers[1], {})
check(Bot.waitUntil == Bot.now() + 2,
  "пауза: pause = 2 задаёт своё ожидание (получено " ..
  tostring(Bot.waitUntil - Bot.now()) .. ")")
pz.triggers[1].pause = nil
-- body, отправивший команду сам и вернувший nil, тоже включает паузу
Bot.waitUntil = 0
fireTrigger(Bot.zoneTriggers[2], {})
check(sent[#sent] == "дать труп тритон" and Bot.waiting(),
  "пауза: body с собственным Bot.send тоже ставит ожидание")
Bot.disarm_zone_triggers()
Bot.state, Bot.route, Bot.zone, Bot.i = "idle", nil, nil, 0
Bot.waitUntil, Bot.mobs = 0, {}
Bot.zones["trigpause"] = nil
Bot.rulesCache["trigpause"] = nil
advance(0.2)

-- companion не трогается перезаписью маршрута (.бот бить / повторная запись)
Bot.save_zone("trigzone", Bot.read_zone("trigzone"))
local tz2 = Bot.read_zone("trigzone")
check(tz2 and type(tz2.triggers) == "table" and #tz2.triggers == 4 and
  type(tz2.triggers[1].body) == "function",
  "триггеры: companion пережил перезапись зоны")

-- нет companion — ошибки нет
Bot.save_zone("notrig", { steps = {} })
local nt = Bot.read_zone("notrig")
check(nt and nt.triggers == nil, "триггеры: без companion загрузка без ошибок")

-- битый companion — понятная ошибка, но маршрут читается и запись не ломается
Bot.save_zone("badtrig", { steps = {} })
write_file(Bot.trigger_path("badtrig"), "return {")
local bz = Bot.read_zone("badtrig")
check(bz and type(bz.triggersError) == "string" and
  bz.triggersError:find("триггеры") ~= nil,
  "триггеры: битый companion — ошибка в triggersError (получено: " ..
  tostring(bz and bz.triggersError) .. ")")
Bot.state, Bot.zone, Bot.queue, Bot.paused = "idle", nil, {}, false
Bot.begin_zone("badtrig")
check(Bot.state == "idle" and Bot.zone == nil,
  "триггеры: битый companion не даёт стартовать зону")

-- .trigger.lua не считается отдельной зоной
local files = Bot.zone_files() or {}
local has_zone, has_trig = false, false
for _, name in ipairs(files) do
  if name == "trigzone" then has_zone = true end
  if name == "trigzone.trigger" then has_trig = true end
end
check(has_zone and not has_trig, "триггеры: .trigger.lua не попадает в список зон")
Bot.zones["trigzone"] = nil
Bot.zones["notrig"] = nil

-- ===== triggers: local-переменные файла переживают старт/продолжение =====
Bot.save_zone("localzone", { steps = { { wait = 0.1 } } })
local local_src = [==[
local shared = { flash = nil, count = 0 }
return {
  { regex = "^set (?<n>.+)$", room = 302050,
    body = function(m)
      shared.flash = m.n
      shared.count = shared.count + 1
      return "set " .. m.n .. "/" .. shared.count
    end },
  { regex = "^get$", room = 302050,
    body = function(m)
      if shared.flash then return "get " .. shared.flash .. "/" .. shared.count end
    end },
}
]==]
write_file(Bot.trigger_path("localzone"), local_src)

local function arm_localzone()
  Bot.route = Bot.read_zone("localzone")
  Bot.zone = "localzone"
  Bot.state, Bot.paused = "walk", false
  Bot.hp, Bot.hpMax = 1000, 1000
  Bot.config.dry = false
  sowvar.antiBotLastSent = 0
  msdp.ROOM = { VNUM = 302050, NAME = "Кольца", EXITS = {} }
  Bot.arm_zone_triggers()
end

arm_localzone()
sent = {}
fireTrigger(Bot.zoneTriggers[1], { n = "треть" })
fireTrigger(Bot.zoneTriggers[2], {})
check(sent[1] == "set треть/1" and sent[2] == "get треть/1",
  "local: переменная файла общая для body (получено " ..
  tostring(sent[1]) .. " / " .. tostring(sent[2]) .. ")")
Bot.disarm_zone_triggers()
Bot.state = "idle"

-- повторная загрузка того же файла (как .бот старт) — значение сохраняется
arm_localzone()
sent = {}
fireTrigger(Bot.zoneTriggers[2], {})
check(sent[1] == "get треть/1", "local: сохраняется между стартами (получено " ..
  tostring(sent[1]) .. ")")
Bot.disarm_zone_triggers()
Bot.state = "idle"

-- reload_zone (как .бот продолжить) — тоже сохраняет
Bot.zones["localzone"] = nil
Bot.reload_zone("localzone")
arm_localzone()
sent = {}
fireTrigger(Bot.zoneTriggers[2], {})
check(sent[1] == "get треть/1", "local: reload_zone сохраняет значения")
Bot.disarm_zone_triggers()
Bot.state = "idle"

-- правка trigger-файла = новый chunk, local начинаются заново
write_file(Bot.trigger_path("localzone"), local_src .. "\n-- правка\n")
arm_localzone()
sent = {}
fireTrigger(Bot.zoneTriggers[2], {})
check(#sent == 0, "local: правка trigger-файла сбрасывает значения")
Bot.disarm_zone_triggers()
Bot.state = "idle"

-- .бот перезагрузить сбрасывает и без изменения файла
arm_localzone()
sent = {}
fireTrigger(Bot.zoneTriggers[1], { n = "пят" })
check(sent[1] == "set пят/1", "local: значение снова установлено")
Bot.disarm_zone_triggers()
Bot.state = "idle"
Bot.command("перезагрузить", "localzone")
arm_localzone()
sent = {}
fireTrigger(Bot.zoneTriggers[2], {})
check(#sent == 0, "local: .бот перезагрузить сбрасывает значения")
Bot.disarm_zone_triggers()
Bot.state = "idle"

-- удаление companion снимает кеш модуля
os.remove(Bot.trigger_path("localzone"))
local lz_no = Bot.read_zone("localzone")
check(lz_no and lz_no.triggers == nil and Bot.triggerModules["localzone"] == nil,
  "local: удалённый companion снимает кеш")
Bot.zones["localzone"] = nil

-- ===== ход в бою не шлётся (регрессия «восток во время боя») =====
Bot.state = "walk"
Bot.route = { steps = { { dir = "восток", room = 500 } } }
Bot.i = 1
Bot.expect, Bot.awaiting = nil, false
Bot.deadline, Bot.waitUntil = 0, 0
Bot.paused, Bot.battle = false, false
Bot.walk_repair, Bot.jump = nil, nil
Bot.combat.engagedAt = 0
Bot.combat.attacked = nil
msdp.ROOM = { VNUM = 499, NAME = "Комната", EXITS = {} }
Bot.on_msdp_room()
sent = {}
Bot.battle = true
Bot.walk.move(Bot.route.steps[1])
check(#sent == 0 and Bot.expect == nil,
  "ход в бою не отправлен (получено: " .. tostring(sent[#sent]) .. ")")
Bot.battle = false
Bot.combat.engagedAt = Bot.now()
Bot.walk.move(Bot.route.steps[1])
check(#sent == 0, "ход во время ожидания боя не отправлен")
Bot.combat.engagedAt = 0
Bot.walk.move(Bot.route.steps[1])
check(sent[#sent] == "восток", "после боя ход отправлен (получено: " ..
  tostring(sent[#sent]) .. ")")
Bot.state = "idle"

-- ===== панель: выходы (VNUM или «-») =====
msdp.ROOM = { VNUM = 100, EXITS = { ["север"] = 101, ["e"] = 102, ["вниз"] = 104 } }
Bot.on_msdp_room()
local pex = Bot.panel_exits()
local function exv(label)
  for _, e in ipairs(pex) do
    if e:sub(1, #label + 1) == label .. ":" then return e:sub(#label + 2) end
  end
  return nil
end
check(exv("N") == "000101", "панель: север = 6 цифр (получено «" .. tostring(exv("N")) .. "»)")
check(exv("E") == "000102", "панель: восток = 6 цифр (получено «" .. tostring(exv("E")) .. "»)")
check(exv("D") == "000104", "панель: вниз = 6 цифр (получено «" .. tostring(exv("D")) .. "»)")
local up = exv("U")
check(up ~= nil and up:find("^[%- ]+$") ~= nil and up:find("%-") ~= nil,
  "панель: нет вверх — прочерк (получено «" .. tostring(up) .. "»)")

-- ===== панель: зона вне прогона — из MSDP AREA =====
Bot.zone, Bot.route, Bot.i = nil, nil, 0
Bot.state, Bot.paused, Bot.battle = "idle", false, false
msdp.ROOM = { VNUM = 100, NAME = "Зал", AREA = "Башня магов", EXITS = {} }
Bot.on_msdp_room()
local idle_panel = table.concat(Bot.panel_lines(), "|")
check(idle_panel:find("Башня магов", 1, true) ~= nil,
  "панель: вне прогона видно зону комнаты (получено: " .. idle_panel .. ")")
check(idle_panel:find("VNUM: 100", 1, true) ~= nil,
  "панель: VNUM на месте при зоне вне прогона (получено: " .. idle_panel .. ")")
local panel_left, panel_right = Bot.panel_split(Bot.panel_lines())
check(#panel_left == 3 and #panel_right == 2,
  "панель: строки делятся на блоки 3+2 (получено " .. #panel_left .. "+" .. #panel_right .. ")")
check(table.concat(panel_left, "|"):find("VNUM: 100", 1, true) ~= nil and
  table.concat(panel_right, "|"):find("N:", 1, true) ~= nil,
  "панель: слева режим/зона/VNUM, справа выходы")

local idle_key = Bot.panel_key()
msdp.ROOM = { VNUM = 100, NAME = "Зал", AREA = "Кладбище", EXITS = {} }
Bot.on_msdp_room()
check(Bot.panel_key() ~= idle_key,
  "панель: смена зоны в простое меняет ключ (плашка перерисуется)")
check(table.concat(Bot.panel_lines(), "|"):find("Кладбище", 1, true) ~= nil,
  "панель: новая зона комнаты попала в плашку")

-- в прогоне выводится зона маршрута, а зона комнаты не дублируется
Bot.zone, Bot.i = "testzone", 1
Bot.route = { steps = { { dir = "юг", room = 100 } } }
local walk_panel = table.concat(Bot.panel_lines(), "|")
check(walk_panel:find("testzone 1/1", 1, true) ~= nil,
  "панель: в прогоне видно зону маршрута (получено: " .. walk_panel .. ")")
check(walk_panel:find("Кладбище", 1, true) == nil,
  "панель: в прогоне зона комнаты не дублируется (получено: " .. walk_panel .. ")")
Bot.zone, Bot.route, Bot.i = nil, nil, 0
Bot.state = "idle"

-- ===== замер: строка моба не включает «замер» у игрока =====
Bot.state = "walk"
Bot.hold, Bot.holdWarned = nil, nil
Bot.on_text_line("Золотистый ядовитый муравей замер на месте, не в силах шевельнуться!")
check(Bot.hold == nil, "замер: строка моба НЕ включает замер (получено " ..
  tostring(Bot.hold) .. ")")
Bot.hold, Bot.holdWarned = nil, nil
Bot.on_text_line("Вы замерли на месте, не в силах шевельнуться!")
check(Bot.hold == true, "замер: строка игрока включает замер")
Bot.hold, Bot.holdWarned = nil, nil
Bot.state = "idle"

-- ===== 33. look после боя не пришёл: по lookWait продолжаем =====
timers = {}
Bot.state, Bot.paused = "walk", false
Bot.zone, Bot.route = "testzone", { steps = { { dir = "восток", room = 102 } } }
Bot.i, Bot.expect, Bot.awaiting = 1, nil, false
Bot.deadline, Bot.waitUntil = 0, 0
Bot.walk_repair, Bot.jump = nil, nil
Bot.recover = { step = 0, count = 0, fails = 0 }
Bot.doorAttempts, Bot.hold = 0, nil
Bot.combat.attacked, Bot.combat.engagedAt, Bot.combat.room = true, 0, "101"
Bot.mobs = {}
Bot.battle = false
Bot.hp, Bot.hpMax, Bot.mv, Bot.mvMax = 1000, 1000, 1000, 1000
Bot.config.restBelow, Bot.config.restAbove, Bot.config.lowHpPercent = 0, 0, 0
Bot.set_room_fight(false)
msdp.ROOM = { VNUM = "101", NAME = "Зал", EXITS = { e = 102 } }
Bot.room.vnum, Bot.lastRoomVnum = "101", "101"
sent = {}
Bot.lookPending = Bot.now() - 1     -- срок ожидания look истёк
Bot.tick(Bot.gen)
check(Bot.lookPending == nil, "look потерялся: ожидание снято по lookWait")
check(sent[#sent] == "восток", "look потерялся: маршрут продолжается (получено: " ..
  tostring(sent[#sent]) .. ")")

-- ===== 34. бой в комнате (группа): не уходим, пока кто-то сражается =====
local oldFight = {
  mobSource = Bot.config.mobSource,
  any = Bot.config.groupFightAny,
  wait = Bot.config.groupFightWait,
  probe = Bot.config.groupFightProbe,
  idle = Bot.config.groupFightIdle,
  timeout = Bot.config.groupFightTimeout,
}
timers = {}
sowvar.assist_who = nil
sowvar.group_count, sowvar.pet_count = "15", 0    -- как в живом профиле: строкой
Bot.config.mobSource = "text"
Bot.config.groupFightWait, Bot.config.groupFightAny = true, true
Bot.config.groupFightProbe, Bot.config.groupFightIdle = 10, 5
Bot.config.groupFightTimeout = 300
Bot.state, Bot.paused = "walk", false
Bot.zone = "testzone"
Bot.route = { steps = { { dir = "восток", room = 102 } } }
Bot.i, Bot.expect, Bot.awaiting = 1, nil, false
Bot.deadline, Bot.waitUntil, Bot.lookPending = 0, 0, nil
Bot.walk_repair, Bot.jump = nil, nil
Bot.recover = { step = 0, count = 0, fails = 0 }
Bot.doorAttempts, Bot.hold = 0, nil
Bot.combat.attacked, Bot.combat.engagedAt, Bot.combat.room = true, 0, "101"
Bot.combat.attempts, Bot.combat.refreshed, Bot.combat.skipRoom = 0, nil, nil
Bot.mobs = {}
Bot.battle = false
Bot.hp, Bot.hpMax, Bot.mv, Bot.mvMax = 1000, 1000, 1000, 1000
Bot.config.restBelow, Bot.config.restAbove, Bot.config.lowHpPercent = 0, 0, 0
Bot.set_room_fight(false)
msdp.ROOM = { VNUM = "101", NAME = "Ледяная пещера", EXITS = { e = 102 } }
Bot.room.vnum, Bot.room.name, Bot.lastRoomVnum = "101", "Ледяная пещера", "101"
Bot.segment.lines = {}
sent = {}

room_block("Ледяная пещера", {
  "Земляной страж стоит здесь, сражается с Тэйросом!",
  "Безмолвный Король Тэйрос сидит здесь, сражается с земляным стражем!",
})
prompt(PEACE)
check(Bot.roomFight == true, "бой в комнате распознан по «сражается»")
check(#sent == 0, "бой в комнате: ход не отправлен (получено: " ..
  tostring(sent[#sent]) .. ")")

-- после смерти моба профиль шлёт «встат/пом»; сервер отвечает, что помогать некому
Bot.on_text_line("Кому именно вы хотите помочь?")
check(Bot.roomFight == nil, "«пом» без цели: бой в комнате снят")
check(sent[#sent] == "look краткий", "после «пом» обновляем комнату (получено: " ..
  tostring(sent[#sent]) .. ")")
check(#Bot.segment.lines == 0, "«Кому именно…» не попало в содержимое комнаты")

room_block("Ледяная пещера", {})
prompt(PEACE)   -- ответ на look: комната пуста
check(sent[#sent] == "восток", "после боя группы маршрут продолжается (получено: " ..
  tostring(sent[#sent]) .. ")")
check(Bot.expect == "102", "после боя группы ожидаем VNUM 102")

-- fallback: «пом» без цели не приходит — перепроверяем look'ом
Bot.state = "walk"
Bot.i, Bot.expect, Bot.awaiting = 1, nil, false
Bot.deadline, Bot.lookPending = 0, nil
Bot.combat.attacked, Bot.combat.room = true, "101"
Bot.set_room_fight(true)
Bot.fightNoiseAt, Bot.roomFightProbeAt = 0, 0
sent = {}
Bot.tick(Bot.gen)
check(sent[#sent] == "look краткий", "fallback: пока бой идёт — look (получено: " ..
  tostring(sent[#sent]) .. ")")
sent = {}
Bot.tick(Bot.gen)
check(#sent == 0, "fallback: чаще groupFightProbe look не шлём")
Bot.lookPending = nil
Bot.roomFightProbeAt = 0
Bot.fightNoiseAt = Bot.now()
Bot.tick(Bot.gen)
check(#sent == 0, "fallback: пока комната шумит, look не шлём")

-- свежий блок без «сражается» снимает ожидание
Bot.lookPending = nil
Bot.set_room_fight(true)
room_block("Ледяная пещера", {})
prompt(PEACE)
check(Bot.roomFight == nil, "свежий блок без «сражается» снял бой")

-- «X вступил в бой на стороне Y» вне блока тоже взводит ожидание
Bot.set_room_fight(false)
Bot.on_text_line("Кейб вступил в бой на стороне Аниен.")
check(Bot.roomFight == true, "«вступил в бой» партнёра: ждём бой")
Bot.set_room_fight(false)
Bot.on_text_line("Вы вступили в бой на стороне Аниен.")
check(Bot.roomFight == nil, "свой «вступил в бой» ожидание не взводит (это Bot.battle)")

-- таймаут: бой «идёт» дольше groupFightTimeout — маршрут продолжается
Bot.state = "walk"
Bot.i, Bot.expect, Bot.awaiting = 1, nil, false
Bot.deadline, Bot.lookPending = 0, nil
Bot.set_room_fight(true)
Bot.roomFightUntil = Bot.now() - 1
Bot.roomFightWarned = nil
sent = {}
Bot.walk.pulse()
check(sent[#sent] == "восток", "таймаут боя в комнате: идём дальше (получено: " ..
  tostring(sent[#sent]) .. ")")
check(Bot.roomFightWarned == true, "таймаут боя в комнате: предупредили")

-- боткилл при входе в клетку не блокируется ожиданием боя
Bot.i, Bot.expect, Bot.awaiting = 1, nil, false
Bot.deadline, Bot.lookPending = 0, nil
Bot.combat.attacked, Bot.combat.attempts, Bot.combat.refreshed = false, 0, nil
Bot.combat.engagedAt = 0
Bot.mobs = { "Земляной страж стоит здесь, сражается с Тэйросом!" }
Bot.set_room_fight(true)
sent = {}
expanded = {}
Bot.walk.pulse()
check(sent[#sent] == "clear:" .. attack_cmd,
  "вход в клетку в бою: удар всё равно отправлен (получено: " .. tostring(sent[#sent]) .. ")")

-- вход в комнату, когда бой уже идёт (Bot.battle=true): бьём её цели один раз,
-- не дожидаясь конца боя, но ход/действия в бою не шлём
Bot.state, Bot.paused, Bot.battle = "walk", false, false
Bot.route = { steps = { { dir = "восток", room = 104 } } }
Bot.i, Bot.expect, Bot.awaiting = 1, nil, false
Bot.deadline, Bot.waitUntil, Bot.lookPending = 0, 0, nil
Bot.walk_repair, Bot.jump = nil, nil
Bot.lastRoomVnum, Bot.room.vnum = "101", "101"
Bot.combat.room = "101"
Bot.combat.attacked, Bot.combat.attempts = true, 0
Bot.combat.needRefresh, Bot.combat.refreshed, Bot.combat.skipRoom = nil, nil, nil
Bot.combat.engagedAt, Bot.combat.battleTryAt = 0, nil
Bot.mobs, Bot.playerInRoom = {}, false
Bot.segment.lines = {}
Bot.walk.roomWait = nil
Bot.set_room_fight(false)
Bot._roomBlockAuto = false
msdp.ROOM = { VNUM = "103", NAME = "Зал боя", EXITS = { e = 104 } }
Bot.on_msdp_room()
room_block("Зал боя", { "Равнинный тролль стоит здесь." })
sent = {}
expanded = {}
prompt(BATTLE)
check(Bot.battle == true and Bot.combat.attacked == true and
  sent[#sent] == "clear:" .. attack_cmd,
  "вход при уже идущем бое: удар отправлен (получено: " ..
  tostring(sent[#sent]) .. ")")
check(Bot.expect == nil, "вход при уже идущем бое: ход не отправлен")
-- повторно в том же бою не бьём и не шлём ход
sent = {}
Bot.circle_counter = 0
Bot.walk.pulse()
Bot.tick(Bot.gen)
check(#sent == 0,
  "бой на входе: повторный удар не спамится (получено: " .. tostring(sent[#sent]) .. ")")
-- тик в бою тоже запускает атаку (если её не сделал обработчик промпта)
Bot.combat.attacked = false
Bot.combat.needRefresh = nil
Bot.combat.battleTryAt = nil
Bot.combat.engagedAt = 0
Bot.mobs = { "Равнинный тролль стоит здесь." }
Bot.i, Bot.expect, Bot.awaiting = 1, nil, false
Bot.lookPending, Bot.deadline = nil, 0
sent = {}
Bot.circle_counter = 0
Bot.tick(Bot.gen)
check(sent[#sent] == "clear:" .. attack_cmd,
  "тик в бою: удар по цели комнаты отправлен (получено: " ..
  tostring(sent[#sent]) .. ")")
Bot.battle = false
Bot._roomBlockAuto = true

-- смена комнаты сбрасывает ожидание боя
Bot.state, Bot.i, Bot.expect, Bot.awaiting = "walk", 2, nil, false
Bot.lastRoomVnum = "101"
Bot.set_room_fight(true)
msdp.ROOM = { VNUM = "102", NAME = "Ниша", EXITS = {} }
Bot.on_msdp_room()
check(Bot.roomFight == nil, "смена комнаты сбросила бой в комнате")

Bot.state, Bot.route, Bot.i = "idle", nil, 0
Bot.expect, Bot.awaiting, Bot.deadline, Bot.lookPending = nil, false, 0, nil
Bot.set_room_fight(false)
sowvar.assist_who = nil
sowvar.group_count, sowvar.pet_count = 1, 0
Bot.config.mobSource = oldFight.mobSource
Bot.config.groupFightWait, Bot.config.groupFightAny = oldFight.wait, oldFight.any
Bot.config.groupFightProbe, Bot.config.groupFightIdle = oldFight.probe, oldFight.idle
Bot.config.groupFightTimeout = oldFight.timeout

-- ===== 35. «в группе?»: group_count > 1 или свой игрок в комнате =====
sowvar.group_count, sowvar.pet_count = 1, 0
sowvar.assist_who = nil
Bot.state, Bot.paused = "walk", false
Bot.zone = "testzone"
Bot.route = { steps = { { dir = "восток", room = 102 } } }
Bot.i, Bot.expect, Bot.awaiting = 1, nil, false
Bot.deadline, Bot.lookPending = 0, nil
Bot.combat.attacked, Bot.combat.engagedAt, Bot.combat.room = true, 0, "101"
Bot.mobs = {}
Bot.playerInRoom = false
Bot.battle = false
Bot.hp, Bot.hpMax, Bot.mv, Bot.mvMax = 1000, 1000, 1000, 1000
Bot.config.restBelow, Bot.config.restAbove, Bot.config.lowHpPercent = 0, 0, 0
Bot.config.groupFightWait, Bot.config.groupFightAny = true, true
Bot.config.groupFightRequireGroup = true
Bot.config.groupFightProbe, Bot.config.groupFightIdle = 10, 5
msdp.ROOM = { VNUM = "101", NAME = "Зал", EXITS = { e = 102 } }
Bot.room.vnum, Bot.lastRoomVnum = "101", "101"
Bot.set_room_fight(true)
Bot.fightNoiseAt, Bot.roomFightProbeAt = 0, 0
sent = {}
Bot.tick(Bot.gen)
check(Bot.in_group() == false, "соло: Bot.in_group() == false")
check(sent[#sent] == "восток", "соло: бой в комнате не ждём (получено: " ..
  tostring(sent[#sent]) .. ")")
check(Bot.room_fight_wait() == false, "соло: room_fight_wait() == false")

-- свой игрок из assist_who в комнате — уже считаем «в группе»
local oldMobSource35 = Bot.config.mobSource
Bot.config.mobSource = "text"
sowvar.assist_who = { ["Тэйрос"] = "Тэйрос" }
Bot.i, Bot.expect, Bot.awaiting = 1, nil, false
Bot.deadline, Bot.lookPending = 0, nil
Bot.playerInRoom = false
Bot.mobs = {}
Bot.set_room_fight(false)
room_block("Зал", { "Безмолвный Король Тэйрос сидит здесь, сражается с земляным стражем!" })
prompt(PEACE)
check(Bot.playerInRoom == true and Bot.in_group() == true,
  "свой в комнате: in_group() == true")
check(Bot.roomFight == true and Bot.room_fight_wait() == true,
  "свой в комнате: бой в комнате ждём")
sent = {}
Bot.walk.pulse()
check(#sent == 0, "свой в комнате: ход не отправлен (получено: " ..
  tostring(sent[#sent]) .. ")")

-- groupFightRequireGroup = false — ждём бой и соло
sowvar.assist_who = nil
Bot.playerInRoom = false
Bot.mobs = {}
Bot.config.groupFightRequireGroup = false
Bot.i, Bot.expect, Bot.awaiting = 1, nil, false
Bot.deadline = 0
Bot.set_room_fight(true)
sent = {}
Bot.walk.pulse()
check(#sent == 0, "groupFightRequireGroup=false: соло тоже ждёт бой")

-- nil group_count не ломает проверку
sowvar.group_count = nil
Bot.config.groupFightRequireGroup = true
Bot.set_room_fight(false)
check(Bot.in_group() == false, "group_count=nil: in_group() == false")

sowvar.group_count, sowvar.pet_count = 1, 0
sowvar.assist_who = nil
Bot.config.mobSource = oldMobSource35
Bot.config.groupFightRequireGroup = true
Bot.state, Bot.route, Bot.i = "idle", nil, 0
Bot.expect, Bot.awaiting, Bot.deadline, Bot.lookPending = nil, false, 0, nil
Bot.playerInRoom = false
Bot.set_room_fight(false)

-- ===== 36. слепота: ждём «Вы прозрели!», иначе пробуем снять =====
timers = {}
sowvar.assist_who = nil
sowvar.group_count, sowvar.pet_count = 1, 0
Bot.state, Bot.paused = "walk", false
Bot.zone = "testzone"
Bot.route = { steps = { { dir = "север", room = 100 }, { dir = "восток", room = 102 } } }
Bot.i, Bot.expect, Bot.awaiting = 2, nil, false
Bot.deadline, Bot.waitUntil, Bot.lookPending = 0, 0, nil
Bot.walk_repair, Bot.jump = nil, nil
Bot.recover = { step = 0, count = 0, fails = 0 }
Bot.doorAttempts, Bot.hold = 0, nil
Bot.combat.attacked, Bot.combat.engagedAt, Bot.combat.room = true, 0, "101"
Bot.combat.attempts, Bot.combat.refreshed, Bot.combat.skipRoom = 0, nil, nil
Bot.mobs = {}
Bot.playerInRoom = false
Bot.battle = false
Bot.hp, Bot.hpMax, Bot.mv, Bot.mvMax = 1000, 1000, 1000, 1000
Bot.config.restBelow, Bot.config.restAbove, Bot.config.lowHpPercent = 0, 0, 0
Bot.config.blindWait, Bot.config.blindCureEvery, Bot.config.blindTimeout = 5, 5, 60
Bot.config.blindCure = "к слово.св"
Bot.set_room_fight(false)
Bot.blind, Bot.blindAt, Bot.blindCureAt, Bot.blindWarned = false, 0, 0, nil
msdp.ROOM = { VNUM = "101", NAME = "Склад", EXITS = { e = 102 } }
Bot.room.vnum, Bot.room.name, Bot.lastRoomVnum = "101", "Склад", "101"
Bot.config.mobSource = "text"
sent = {}
expanded = {}

Bot.expect, Bot.awaiting, Bot.deadline = "100", false, Bot.now() + 3
Bot.on_text_line("Вы ослепли! -------------- [ СЛЕПА ]")
check(Bot.blind == true, "слепота: состояние включено")
check(Bot.expect == nil and Bot.awaiting == false, "слепота: ожидание хода снято")
Bot.walk.pulse()
check(#sent == 0, "слепота: ход не отправляется (получено: " .. tostring(sent[#sent]) .. ")")
Bot.tick(Bot.gen)
check(#sent == 0, "слепота: тик не шлёт ход")
check(#expanded == 0, "слепота: заклинание сразу не шлём (ждём blindWait)")

-- через blindWait пробуем снять слепоту сами
Bot.blindAt = Bot.now() - 6
Bot.tick(Bot.gen)
check(expanded[#expanded] == "к слово.св", "слепота: пробуем снять (получено: " ..
  tostring(expanded[#expanded]) .. ")")
local blind_cures = #expanded
Bot.tick(Bot.gen)
check(#expanded == blind_cures, "слепота: повтор снятия не чаще blindCureEvery")

-- «Здесь темно…» не подменяет список целей, пока слепы
Bot.mobs = { "Золотистый муравей сидит тут." }
room_block("Склад", { "Здесь темно..." })
prompt(PEACE)
check(Bot.blind == true, "слепота: тёмный блок не снимает состояние")
check(Bot.mobs[1] == "Золотистый муравей сидит тут.",
  "слепота: тёмный блок не затёр цели")

-- прозрели: обновляем комнату и продолжаем
Bot.on_text_line("Вы прозрели!")
check(Bot.blind == false, "прозрение: состояние снято")
check(sent[#sent] == "look краткий", "прозрение: обновляем комнату (получено: " ..
  tostring(sent[#sent]) .. ")")
room_block("Склад", {})
prompt(PEACE)
check(sent[#sent] == "восток", "прозрение: маршрут продолжается (получено: " ..
  tostring(sent[#sent]) .. ")")

-- таймаут: слепота не снимается — стоп
Bot.blind, Bot.blindAt, Bot.blindCureAt, Bot.blindWarned = true, Bot.now() - 61, 0, nil
Bot.state, Bot.paused = "walk", false
Bot.i, Bot.expect, Bot.awaiting = 2, nil, false
Bot.deadline, Bot.lookPending = 0, nil
Bot.lastFail = ""
Bot.tick(Bot.gen)
check(Bot.state == "idle" and Bot.lastFail:find("ослеп", 1, true) ~= nil,
  "слепота: по таймауту стоп (получили: " .. tostring(Bot.lastFail) .. ")")

-- бот не запущен: слепота только запоминается, без сообщений и команд
local saved_warn, saved_echo = Bot.warn, Bot.echo
local idle_warns, idle_echoes = 0, 0
Bot.warn = function(msg) idle_warns = idle_warns + 1; saved_warn(msg) end
Bot.echo = function(msg) idle_echoes = idle_echoes + 1; saved_echo(msg) end

Bot.state, Bot.paused = "idle", false
Bot.route = { steps = {} }
Bot.loop.list, Bot.loop.idx, Bot.loop.deleteAt = {}, 0, {}
Bot.circle_counter, Bot.instanceQuery = 0, nil
Bot.blind, Bot.blindAt, Bot.blindCureAt, Bot.blindWarned = false, 0, 0, nil
sent = {}
expanded = {}
Bot.on_text_line("Вы ослепли! -------------- [ СЛЕПА ]")
check(Bot.blind == true, "слепота без бота: состояние запоминается")
check(idle_warns == 0, "слепота без бота: сообщения нет (получено " .. idle_warns .. ")")
Bot.blindAt = Bot.now() - 30
Bot.tick(Bot.gen)
check(#sent == 0 and #expanded == 0, "слепота без бота: команд нет")
Bot.on_text_line("Вы прозрели!")
check(Bot.blind == false, "прозрение без бота: состояние снято")
check(idle_echoes == 0, "прозрение без бота: сообщения нет (получено " .. idle_echoes .. ")")

-- старт слепым: одно сообщение и отсчёт ожидания заново
Bot.state, Bot.route, Bot.i = "idle", { steps = {} }, 1
Bot.blind, Bot.blindAt, Bot.blindCureAt, Bot.blindWarned = true, Bot.now() - 600, 0, nil
local start_warns = idle_warns
Bot.walk_begin()
check(idle_warns == start_warns + 1,
  "старт слепым: одно предупреждение (получено " .. (idle_warns - start_warns) .. ")")
check(Bot.now() - (Bot.blindAt or 0) < 5, "старт слепым: отсчёт ожидания начат заново")

Bot.warn, Bot.echo = saved_warn, saved_echo

-- ===== 37. via/requires и авто-разделение маршрута по зонам =====
Bot.state, Bot.paused = "idle", false
Bot.record_reset()
Bot.loop.list, Bot.loop.idx, Bot.loop.deleteAt = {}, 0, {}
Bot.queue, Bot.requiresTried, Bot.depPending = {}, {}, false

-- via + requires сохраняются и дают команду портала
Bot.save_zone("viareq", {
  entry = { vnum = "113150", via = "портал", maxdiff = 3,
            num = 134, title = "Преисподняя" },
  requires = { "кладба" },
  steps = { { dir = "юг", room = 134002 } },
})
Bot.zones["viareq"] = nil
local vr = Bot.read_zone("viareq")
check(vr and vr.entry.via == "портал" and vr.entry.maxdiff == 3,
  "via: портал сохранён и прочитан")
check(vr and #vr.requires == 1 and vr.requires[1] == "кладба",
  "requires: зависимость сохранена и прочитана")
check(vr and Bot.entry_command(vr.entry, 3) == "гг !обл созда портал +3",
  "via: команда создания области через портал")

-- разбор «Через огненный портал» и запоминание смежной зоны
Bot.record.name = "кладба"
Bot.record.entry = { vnum = "113150", dir = "юг", maxdiff = 3,
                     num = 113, title = "Кладбище" }
Bot.record.steps = {}
Bot.probe_reset()
feed("Наличие смежных зон:")
feed(" Через огненный портал: [134] Преисподняя")
feed("                        Сложность макс: 3, текущая: 0, прохождений: 2")
feed("")
check(Bot.record.adjacent and #Bot.record.adjacent == 1 and
  Bot.record.adjacent[1].via == "портал" and
  Bot.record.adjacent[1].num == 134 and
  Bot.record.adjacent[1].maxdiff == 3,
  "обл и: портал, номер и сложность разобраны")
check(Bot.record.entry.dir == "юг" and Bot.record.entry.title == "Кладбище",
  "обл и: основной вход не перезаписан смежной зоной")

-- авто-разделение: кладба → преисподняя
Bot.record_reset()
Bot.save_zone("кладба", {
  steps = { { dir = "юг", room = 1 } },
  final_steps = { { cmd = "СТАРЫЙ_ФИНАЛ" } },
})
Bot.save_zone("преисподняя", {
  steps = { { dir = "север", room = 1 } },
  final_steps = { { cmd = "ФИНАЛ_ПРЕИСПОДНЕЙ" } },
})
Bot.zones["кладба"], Bot.zones["преисподняя"] = nil, nil
msdp.ROOM = { VNUM = 113150, NAME = "Трон Королей", AREA = "Кладбище", EXITS = {} }
Bot.on_msdp_room()
Bot.command("запись", "старт кладба")
-- запись начата уже в кладбище: основной вход задаём вручную
Bot.record.entry = { vnum = "113150", dir = "юг", maxdiff = 3,
                     num = 113, title = "Кладбище" }
Bot.record.mainEntered = true
Bot.record.area = "Кладбище"
Bot.record.prevVnum = "113150"

-- два шага в первой зоне
Bot.record_on_send("запад")
msdp.ROOM = { VNUM = 113149, NAME = "Скользкий коридорчик", AREA = "Кладбище", EXITS = {} }
Bot.on_msdp_room()
Bot.record_on_send("восток")
msdp.ROOM = { VNUM = 113150, NAME = "Трон Королей", AREA = "Кладбище", EXITS = {} }
Bot.on_msdp_room()
check(#Bot.record.steps == 2, "авто-разделение: шаги первой зоны записаны")

-- «обл и» на границе и переход порталом
Bot.probe_reset()
feed("Наличие смежных зон:")
feed(" Через огненный портал: [134] Преисподняя")
feed("                        Сложность макс: 3, текущая: 0, прохождений: 2")
feed("")
Bot.record_on_send("войти")
msdp.ROOM = { VNUM = 134001, NAME = "Дорога в преисподнюю", AREA = "Преисподняя", EXITS = {} }
Bot.on_msdp_room()
check(#Bot.record.pending == 1 and Bot.record.pending[1].name == "кладба",
  "авто-разделение: кладба отложена")
check(#Bot.record.pending == 1 and #Bot.record.pending[1].steps == 2,
  "авто-разделение: в кладбе остались только её шаги")
check(Bot.record.name == "преисподняя" and Bot.record.entry.via == "портал" and
  Bot.record.entry.maxdiff == 3,
  "авто-разделение: новая зона и вход через портал")
check(Bot.record.requires and Bot.record.requires[1] == "кладба",
  "авто-разделение: зависимость от кладбы записана")
check(#Bot.record.steps == 1 and Bot.record.steps[1].cmd == "войти" and
  tostring(Bot.record.steps[1].room) == "113150",
  "авто-разделение: войти — первый шаг преисподней")

-- дальнейшие шаги пишутся в новую запись
Bot.record_on_send("юг")
msdp.ROOM = { VNUM = 134002, NAME = "Зал суда", AREA = "Преисподняя", EXITS = {} }
Bot.on_msdp_room()
check(#Bot.record.steps == 2 and tostring(Bot.record.steps[2].room) == "134002",
  "авто-разделение: шаги преисподней пишутся отдельно")

-- сохраняем оба файла
Bot.command("запись", "стоп")
Bot.zones["кладба"], Bot.zones["преисподняя"] = nil, nil
local kz = Bot.read_zone("кладба")
local pz = Bot.read_zone("преисподняя")
check(kz and #kz.steps == 2 and kz.final_steps == nil,
  "авто-разделение: кладба сохранена без шагов преисподней")
check(pz and pz.entry and pz.entry.via == "портал" and pz.entry.maxdiff == 3 and
  pz.requires and pz.requires[1] == "кладба",
  "авто-разделение: преисподняя сохранена с порталом и зависимостью")
check(pz and pz.final_steps and pz.final_steps[1].cmd == "ФИНАЛ_ПРЕИСПОДНЕЙ",
  "авто-разделение: final_steps остались у последней зоны")
check(pz and #pz.steps == 2 and pz.steps[1].cmd == "войти" and
  tostring(pz.steps[2].room) == "134002",
  "авто-разделение: шаги преисподней сохранены")

-- авто-разделение направлением
Bot.record_reset()
Bot.zones["dirfirst"], Bot.zones["вторая"] = nil, nil
msdp.ROOM = { VNUM = 500010, NAME = "Первая", AREA = "Первая", EXITS = {} }
Bot.on_msdp_room()
Bot.command("запись", "старт dirfirst")
Bot.record.entry = { vnum = "500010", dir = "юг", maxdiff = 1,
                     num = 500, title = "Первая" }
Bot.record.mainEntered = true
Bot.record.area = "Первая"
Bot.record.prevVnum = "500010"
Bot.probe_reset()
feed("Наличие смежных зон:")
feed(" На востоке: [600] Вторая")
feed(" Сложность макс: 2, текущая: 0, прохождений: 0")
feed("")
Bot.record_on_send("восток")
msdp.ROOM = { VNUM = 600001, NAME = "Вторая", AREA = "Вторая", EXITS = {} }
Bot.on_msdp_room()
check(Bot.record.name == "вторая" and Bot.record.entry.dir == "восток" and
  Bot.record.entry.maxdiff == 2 and Bot.record.requires[1] == "dirfirst",
  "авто-разделение: направление и зависимость")
check(#Bot.record.steps == 1 and Bot.record.steps[1].dir == "восток" and
  tostring(Bot.record.steps[1].room) == "600001",
  "авто-разделение: ход остался первым шагом новой зоны")
Bot.command("запись", "стоп")
Bot.zones["dirfirst"], Bot.zones["вторая"] = nil, nil
local dz = Bot.read_zone("вторая")
check(dz and dz.entry.dir == "восток" and #dz.steps == 1,
  "авто-разделение: файл направления сохранён")

-- ===== 38. зависимости зон: преисподняя требует кладбу =====
Bot.state, Bot.zone, Bot.route, Bot.i = "idle", nil, nil, 0
Bot.paused = false
Bot.queue, Bot.requiresTried, Bot.depPending = {}, {}, false
Bot.save_zone("depbase", { steps = { { dir = "юг", room = 200 } } })
Bot.save_zone("deptarget", {
  entry = { vnum = "200", dir = "юг", maxdiff = 1, num = 200, title = "Цель" },
  requires = { "depbase" },
  steps = { { dir = "юг", room = 201 } },
})
Bot.zones["depbase"], Bot.zones["deptarget"] = nil, nil
msdp.ROOM = { VNUM = 100, NAME = "Старт", AREA = "Город", EXITS = {} }
Bot.on_msdp_room()
sent = {}
Bot.start({ "deptarget" })
check(Bot.zone == "depbase" and Bot.depPending == true,
  "зависимость: кладба поставлена перед преисподней")
check(#Bot.queue == 1 and Bot.queue[1] == "deptarget",
  "зависимость: цель ждёт в очереди")

-- после зависимости бот на клетке входа — цель стартует
Bot.zone, Bot.route = "depbase", { steps = { { dir = "юг", room = 200 } } }
Bot.i = 2
msdp.ROOM = { VNUM = 200, NAME = "Вход", AREA = "Вход", EXITS = {} }
Bot.on_msdp_room()
sent = {}
Bot.finish_zone("тест")
check(Bot.zone == "deptarget" and Bot.state == "entry",
  "зависимость: после кладбы стартует преисподняя")
check(sent[#sent] == "гг !обл созда юг +1",
  "зависимость: создаётся область цели (получено " .. tostring(sent[#sent]) .. ")")

-- уже на входе: зависимость не перезапускается
Bot.state, Bot.zone, Bot.route, Bot.i = "idle", nil, nil, 0
Bot.queue, Bot.requiresTried, Bot.depPending = {}, {}, false
Bot.zones["deptarget"] = nil
msdp.ROOM = { VNUM = 200, NAME = "Вход", AREA = "Вход", EXITS = {} }
Bot.on_msdp_room()
sent = {}
Bot.start({ "deptarget" })
check(Bot.zone == "deptarget" and Bot.state == "entry",
  "зависимость: на клетке входа цель стартует сразу")
check(#Bot.queue == 0 and Bot.depPending == false,
  "зависимость: кладба повторно не поставлена")

-- после зависимости не на входе — стоп с понятной ошибкой
Bot.state, Bot.zone, Bot.route, Bot.i = "idle", nil, nil, 0
Bot.queue, Bot.depPending = {}, false
Bot.requiresTried = { deptarget = true }
msdp.ROOM = { VNUM = 100, NAME = "Старт", AREA = "Город", EXITS = {} }
Bot.on_msdp_room()
Bot.lastFail = ""
Bot.begin_zone("deptarget")
check(Bot.state == "idle" and Bot.lastFail:find("не на входе", 1, true) ~= nil,
  "зависимость: после неё не на входе — стоп")

-- нет файла зависимости
Bot.save_zone("nodep", {
  requires = { "nope" }, steps = { { dir = "юг", room = 1 } },
})
Bot.zones["nodep"] = nil
Bot.state, Bot.lastFail = "idle", ""
Bot.begin_zone("nodep")
check(Bot.lastFail:find("нет файла зависимости", 1, true) ~= nil,
  "зависимость: нет файла — ошибка")

-- цикл зависимостей не зацикливает бота
Bot.save_zone("cyclea", {
  entry = { vnum = "900", dir = "юг", maxdiff = 1 },
  requires = { "cycleb" }, steps = { { dir = "юг", room = 1 } },
})
Bot.save_zone("cycleb", {
  entry = { vnum = "901", dir = "юг", maxdiff = 1 },
  requires = { "cyclea" }, steps = { { dir = "юг", room = 2 } },
})
Bot.zones["cyclea"], Bot.zones["cycleb"] = nil, nil
Bot.state, Bot.queue, Bot.requiresTried, Bot.depPending, Bot.lastFail =
  "idle", {}, {}, false, ""
msdp.ROOM = { VNUM = 50, NAME = "Старт", AREA = "Город", EXITS = {} }
Bot.on_msdp_room()
Bot.start({ "cyclea" })
check(Bot.lastFail ~= "" and (Bot.lastFail:find("не на входе", 1, true) ~= nil or
  Bot.lastFail:find("цикл", 1, true) ~= nil),
  "зависимость: цикл не зацикливает бота")

-- круг разворачивает зависимости
Bot.save_zone("circbase", { steps = { { dir = "юг", room = 1 } } })
Bot.save_zone("circtarget", { requires = { "circbase" }, steps = { { dir = "юг", room = 2 } } })
Bot.zones["circbase"], Bot.zones["circtarget"] = nil, nil
Bot.state = "walk"
Bot.loop = { list = {}, idx = 0, deleteAt = {} }
Bot.command("круг", "circtarget+1")
check(#Bot.loop.list == 2 and Bot.loop.list[1] == "circbase" and
  Bot.loop.list[2] == "circtarget", "круг: зависимости развёрнуты")
check(Bot.loop.diff.circtarget == 1 and Bot.loop.diff.circbase == nil,
  "круг: +N только у цели, зависимость без чужой сложности")
Bot.command("круг", "стоп")

-- .бот запись вход + портал
Bot.state, Bot.zone, Bot.route, Bot.i = "record", nil, nil, 0
Bot.record.name = "portalentry"
Bot.record.entry = { vnum = "113150" }
Bot.command("запись", "вход + портал 3")
check(Bot.record.entry.via == "портал" and Bot.record.entry.maxdiff == 3 and
  not Bot.record.entry.dir, "запись: вход через портал задан вручную")
Bot.record_reset()

-- миграция: кладба и преисподняя лежат раздельно
local kfile = dofile(BASE .. "zones/кладба.lua")
local pfile = dofile(BASE .. "zones/преисподняя.lua")
check(kfile and #kfile.steps > 0 and
  tostring(kfile.steps[#kfile.steps].room) == "113150" and
  kfile.final_steps == nil,
  "миграция: кладба заканчивается на 113150 без final_steps")
check(pfile and pfile.entry.via == "портал" and pfile.entry.maxdiff == 3 and
  pfile.requires and pfile.requires[1] == "кладба" and
  #pfile.steps > 0 and pfile.steps[1].cmd == "войти" and
  tostring(pfile.steps[1].room) == "113150",
  "миграция: преисподняя с порталом и зависимостью")
ku = dofile(BASE .. "zones/крепость_ужаса.lua")
du = dofile(BASE .. "zones/подземелье_ужаса.lua")
check(ku and ku.entry and ku.entry.num == 151 and ku.entry.maxdiff == 2 and
  #ku.steps == 70 and tostring(ku.steps[#ku.steps].room) == "151021",
  "миграция: крепость_ужаса заканчивается в 151021 (шагов " ..
  tostring(ku and #ku.steps or "?") .. ")")
check(not (function()
  for _, st in ipairs(ku and ku.steps or {}) do
    if st.cmd and tostring(st.cmd):find("!обл созда", 1, true) then return true end
  end
  return false
end)(), "миграция: ручные «гг !обл созда» убраны из крепости")
check(du and du.entry and du.entry.vnum == "151021" and du.entry.dir == "вниз" and
  du.entry.maxdiff == 3 and du.entry.num == 152 and
  du.entry.title == "Подземелье ужаса" and
  du.requires and du.requires[1] == "крепость_ужаса",
  "миграция: подземелье_ужаса — вход из 151021 вниз, maxdiff 3, requires крепость")
check(du and #du.steps == 160 and du.steps[1].dir == "вниз" and
  tostring(du.steps[1].room) == "152012" and
  tostring(du.steps[#du.steps].room) == "122043",
  "миграция: подземелье обходит 152, возвращается и добивает 151 до выхода")
check(ku and ku.noattack and ku.noattack["151037"] and
  du and du.noattack and du.noattack["151037"] and
  du.kill and du.kill["Речной зверь"],
  "миграция: правила noattack/kill сохранены в обоих файлах")

-- read_zone читает реальные файлы
local function copy_zone_file(name)
  local src = io.open(BASE .. "zones/" .. name .. ".lua", "rb")
  local body = src:read("*a")
  src:close()
  local dst = io.open(Bot.zone_path(name), "wb")
  dst:write(body)
  dst:close()
end
copy_zone_file("кладба")
copy_zone_file("преисподняя")
copy_zone_file("крепость_ужаса")
copy_zone_file("подземелье_ужаса")
Bot.zones["кладба"], Bot.zones["преисподняя"] = nil, nil
Bot.zones["крепость_ужаса"], Bot.zones["подземелье_ужаса"] = nil, nil
local mk = Bot.read_zone("кладба")
local mp = Bot.read_zone("преисподняя")
check(mk and #mk.steps == #kfile.steps and mk.final_steps == nil,
  "read_zone: кладба прочитана")
check(mp and mp.entry.via == "портал" and #mp.steps == #pfile.steps and
  mp.requires[1] == "кладба",
  "read_zone: преисподняя прочитана с via/requires")
mku = Bot.read_zone("крепость_ужаса")
mdu = Bot.read_zone("подземелье_ужаса")
check(mku and #mku.steps == #ku.steps and mdu and #mdu.steps == #du.steps and
  mdu.requires[1] == "крепость_ужаса",
  "read_zone: крепость_ужаса и подземелье_ужаса прочитаны")

-- реальный маршрут: на входе 113150 преисподняя создаёт область через портал
Bot.state, Bot.zone, Bot.route, Bot.i = "idle", nil, nil, 0
Bot.queue, Bot.requiresTried, Bot.depPending = {}, {}, false
msdp.ROOM = { VNUM = 113150, NAME = "Трон Королей", AREA = "Кладбище", EXITS = {} }
Bot.on_msdp_room()
sent = {}
Bot.start({ "преисподняя" })
check(Bot.zone == "преисподняя" and Bot.state == "entry" and
  sent[#sent] == "гг !обл созда портал +3",
  "реальный маршрут: преисподняя создаёт портал (получено " ..
  tostring(sent[#sent]) .. ")")
Bot.stop("тест")
Bot.state, Bot.zone, Bot.route, Bot.i = "idle", nil, nil, 0
Bot.queue, Bot.requiresTried, Bot.depPending = {}, {}, false

-- реальный requires: из города «преисподняя» сначала ставит кладбу
msdp.ROOM = { VNUM = 100, NAME = "Город", AREA = "Город", EXITS = {} }
Bot.on_msdp_room()
sent = {}
Bot.start({ "преисподняя" })
check(Bot.zone == "кладба" and Bot.depPending == true and
  #Bot.queue == 1 and Bot.queue[1] == "преисподняя",
  "реальный requires: сначала кладба, потом преисподняя")
Bot.stop("тест")
Bot.state, Bot.zone, Bot.route, Bot.i = "idle", nil, nil, 0
Bot.queue, Bot.requiresTried, Bot.depPending = {}, {}, false
Bot.expect, Bot.awaiting, Bot.deadline, Bot.lookPending = nil, false, 0, nil
Bot.blind, Bot.blindAt, Bot.blindCureAt, Bot.blindWarned = false, 0, 0, nil
Bot.playerInRoom = false
Bot.set_room_fight(false)
sowvar.assist_who = nil
sowvar.group_count, sowvar.pet_count = 1, 0

-- ===== 32. ожидание подъёма монет после «Кучка монет лежит здесь.» =====
timers = {}
sowvar.antiBotLastSent = 0
Bot.state, Bot.paused = "walk", false
Bot.route = { steps = { { dir = "юг", room = 502 } } }
Bot.i = 1
Bot.expect, Bot.awaiting, Bot.deadline = nil, false, 0
Bot.waitUntil, Bot.lookPending = 0, nil
Bot.walk_repair, Bot.hold, Bot.blind = nil, nil, false
Bot.battle, Bot.mobs = false, {}
Bot.cast_reset()
Bot.coinPending = nil
Bot.config.coinPickupWait = 2.0
Bot.room.vnum, msdp.ROOM = "501", { VNUM = "501", NAME = "Коридор", EXITS = {} }
Bot.walk.roomWait = nil
Bot.doorAttempts = 0
Bot.recover = { step = 0, count = 0, fails = 0 }
sent = {}
Bot.on_text_line("Кучка монет лежит здесь.")
check(Bot.coin_waiting() == true, "монеты: после строки о кучке ждём подтверждение подъёма")
Bot.walk.pulse()
check(#sent == 0, "монеты: пока ждём — ход не отправлен")
check(Bot.clear_queue("тест") == false and #sent == 0,
  "монеты: «очистить» не отменяет подъём монет")
check((function()
  local ok, why = Bot.run_action("взять мешок")
  return ok == false and why == "deferred" and #sent == 0
end)(), "монеты: действие отложено, пока ждём подъём")
check(Bot.attack_do(1) == false and #sent == 0,
  "монеты: атака с «очистить» не отправлена, пока ждём подъём")
check(Bot.send("юг") == false and #sent == 0,
  "монеты: прямые команды бота отложены, пока ждём подъём")
Bot.walk.timeout()
check(#sent == 0, "монеты: таймаут хода не шлёт повтор/«очистить» во время ожидания")
Bot.on_text_line("Вы взяли кучку монет, там было 1793 монеты.")
check(Bot.coin_waiting() == false, "монеты: строка «Вы взяли…» сняла ожидание")
advance(0.1)
check(sent[#sent] == "юг" and sent[1] == "юг",
  "монеты: после подтверждения бот пошёл дальше (получено " ..
  tostring(sent[1]) .. ")")

-- без подтверждения ждём не дольше coinPickupWait, потом идём дальше
timers = {}
Bot.state = "walk"
Bot.i = 1
Bot.expect, Bot.awaiting, Bot.deadline = nil, false, 0
Bot.waitUntil, Bot.lookPending = 0, nil
Bot.walk_repair, Bot.hold, Bot.blind = nil, nil, false
Bot.battle, Bot.mobs = false, {}
Bot.cast_reset()
Bot.coinPending = nil
Bot.room.vnum, msdp.ROOM = "501", { VNUM = "501", NAME = "Коридор", EXITS = {} }
Bot.walk.roomWait = nil
Bot.doorAttempts = 0
Bot.recover = { step = 0, count = 0, fails = 0 }
sent = {}
Bot.on_text_line("Кучка монет лежит здесь.")
Bot.walk.pulse()
check(#sent == 0 and Bot.coin_waiting() == true,
  "монеты: ждём подтверждение, ход стоит")
advance(Bot.config.coinPickupWait + 0.1)
Bot.tick(Bot.gen)
check(not Bot.coin_waiting() and Bot.coinPending == nil,
  "монеты: по таймауту ожидание сброшено")
check(sent[#sent] == "юг", "монеты: по таймауту бот продолжил маршрут")

-- coinPickupWait = 0 отключает ожидание
timers = {}
Bot.state = "walk"
Bot.i, Bot.expect, Bot.awaiting = 1, nil, false
Bot.coinPending = nil
Bot.config.coinPickupWait = 0
Bot.on_text_line("Кучка монет лежит здесь.")
check(Bot.coin_waiting() == false, "монеты: coinPickupWait=0 не включает ожидание")
Bot.config.coinPickupWait = 2.0
Bot.state, Bot.route, Bot.i = "idle", nil, 0
Bot.coinPending = nil


-- ===== 36. Группа: проверка согруппников после боя =====
;(function()
dofile(base .. "botGroup.lua")
check(Bot.groupCare ~= nil and type(Bot.groupCare.plan) == "function",
  "группа: модуль botGroup загружен")

local function grow(name, pos, on_letters, nearby)
  local effects = {
    { letter = "Р", name = "Рядом", value = (nearby == false) and "Н" or "Д", on = nearby ~= false },
  }
  for ch in tostring(on_letters or ""):gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    effects[#effects + 1] = { letter = ch, name = ch, value = "Д", on = true }
  end
  return { name = name, pos = pos, effects = effects }
end

local rows = {
  grow("Барг", "Сидит", "ПХМЯСФУЗ"),          -- себя не обрабатываем
  grow("Мряка", "Сидит", "ХСПФФ"),             -- Х/М, С, П, Ф
  grow("Дэзжи", "спит", "МЯУЗ"),               -- спит, М, Я, У, З
  grow("Далеко", "Сидит", "ПСЯ", false),       -- не Рядом — игнор
  { name = "Таймер", pos = "Стоит",
    effects = { { letter = "Р", on = true }, { letter = "Я", on = true, value = "0:52" } } },
}
local cmds = Bot.groupCare.plan(rows, "Барг")
local expected = {
  "гг !вст",
  "гг !проснут",
  "гг !к свобод.воля",
  "гг !к слов.жиз",
  "гг !к слов.све",
  "гг !к обряд.очищ",
  "сказ Мряка !осуш фляг.разру.закл",
  "сказ Дэзжи !осуш фляг.разру.закл",
}
local same = #cmds == #expected
if same then for i = 1, #expected do if cmds[i] ~= expected[i] then same = false end end end
check(same, "группа: команды и порядок (позиция→Х/М→Я→С→П→Ф/У/З), себя/не рядом игнор, сказ без дублей" ..
  (#cmds ~= #expected and (" (" .. #cmds .. " vs " .. #expected .. ")") or ""))

-- фильтр: только Рядом и не себя
local only_far = { grow("Барг", "Стоит", "П"), grow("Далеко", "Стоит", "П", false) }
check(#Bot.groupCare.plan(only_far, "Барг") == 0,
  "группа: свой персонаж и не-Рядом не дают команд")

-- gate: после боя, ждём свежую таблицу группы, отправляем, ждём исчезновения
sowui = sowui or {}
local G = { rows = {}, data_version = 1, refresh_count = 0 }
function G.refresh(force) G.refresh_count = G.refresh_count + 1 end
sowui.group = G
sowvar.char_name, sowvar.group_count = "Барг", 2
Bot.config.groupCare = true
Bot.config.groupCareTimeout, Bot.config.groupCareRepeat = 10, 3
Bot.config.groupCareRefreshDelay, Bot.config.groupCareRefreshEvery = 1.5, 2
Bot.state, Bot.paused = "walk", false
Bot.room.vnum, msdp.ROOM = "777", { VNUM = "777", NAME = "Зал", EXITS = {} }
Bot.cellFought = true
Bot.groupCare.reset()
G.rows = { grow("Барг", "Стоит", ""), grow("Мряка", "Стоит", "П") }
G.data_version = 1
G.refresh_count = 0
sent = {}
advance(0.1)
check(Bot.groupCare.gate() == false and G.refresh_count == 1 and #sent == 0,
  "группа: gate просит свежую таблицу и не пускает дальше")
G.data_version = 2
check(Bot.groupCare.gate() == false and #sent == 4 and
  sent[1] == "очистить" and sent[2] == "гг !очистить" and
  sent[3] == "гг !оде все" and sent[4] == "гг !к обряд.очищ",
  "группа: очистить, гг !очистить, гг !оде все и команда ушли разом без ожидания")
advance(1.6)
Bot.groupCare.gate()
check(G.refresh_count >= 2, "группа: после паузы запрошено обновление таблицы")
G.rows = { grow("Барг", "Стоит", ""), grow("Мряка", "Стоит", "") }
G.data_version = 3
check(Bot.groupCare.gate() == true,
  "группа: аффект спал в свежей таблице — маршрут отпущен")
check(Bot.groupCare.gate() == true, "группа: для этой клетки проверка уже выполнена")

-- только сказ (Ф/У/З): пакет с очисткой и гг !оде все всё равно уходит первым
Bot.groupCare.reset()
G.rows = { grow("Барг", "Стоит", ""), grow("Мряка", "Стоит", "Ф") }
G.data_version = 4
G.refresh_count = 0
sent = {}
check(Bot.groupCare.gate() == false, "группа: сказ — старт")
G.data_version = 5
Bot.groupCare.gate()
check(#sent == 4 and sent[1] == "очистить" and sent[2] == "гг !очистить" and
  sent[3] == "гг !оде все" and sent[4] == "сказ Мряка !осуш фляг.разру.закл",
  "группа: сказ — очистить, гг !очистить, гг !оде все и сказ")

-- повтор с паузой, пока аффект не спадает
Bot.groupCare.reset()
G.rows = { grow("Барг", "Стоит", ""), grow("Мряка", "Стоит", "П") }
G.data_version = 10
sent = {}
check(Bot.groupCare.gate() == false, "группа: повтор — старт")
G.data_version = 11
Bot.groupCare.gate()
check(#sent == 4 and sent[1] == "очистить" and sent[2] == "гг !очистить" and
  sent[3] == "гг !оде все" and sent[4] == "гг !к обряд.очищ",
  "группа: повтор — очистить + гг !очистить + гг !оде все + команда разом")
advance(1.6)
G.data_version = 12
Bot.groupCare.gate()
check(#sent == 4, "группа: повтор — раньше groupCareRepeat не повторяем")
advance(1.6)
G.data_version = 13
Bot.groupCare.gate()
check(#sent == 6 and sent[5] == "гг !очистить" and sent[6] == "гг !к обряд.очищ",
  "группа: повтор — локальную очистить и гг !оде все не шлём, сразу гг !очистить + команда")

-- аффектов лечить нечего: гг !оде все уходит после очистки, и ждать
-- обновления группы не нужно — маршрут отпускают сразу
Bot.groupCare.reset()
G.rows = { grow("Барг", "Стоит", ""), grow("Мряка", "Стоит", "") }
G.data_version = 30
sent = {}
check(Bot.groupCare.gate() == false, "группа: без аффектов — старт")
G.data_version = 31
check(Bot.groupCare.gate() == true and #sent == 3 and
  sent[1] == "очистить" and sent[2] == "гг !очистить" and sent[3] == "гг !оде все",
  "группа: без аффектов — очистить, гг !очистить, гг !оде все и сразу дальше")
check(Bot.groupCare.gate() == true and #sent == 3,
  "группа: без аффектов — для клетки проверка уже выполнена")

-- новый бой в той же клетке снова шлёт очистку и гг !оде все
Bot.groupCare.on_fight()
G.data_version = 33
sent = {}
check(Bot.groupCare.gate() == false and #sent == 0,
  "группа: новый бой в клетке — снова старт проверки")
G.data_version = 34
check(Bot.groupCare.gate() == true and #sent == 3 and
  sent[1] == "очистить" and sent[2] == "гг !очистить" and sent[3] == "гг !оде все",
  "группа: новый бой в клетке — очистить + гг !очистить + гг !оде все снова")

-- призыв отставших онлайн-игроков перед дебаффами
sow.GroupSummon.reset()
Bot.groupCare.reset()
G.rows = { grow("Барг", "Стоит", ""), grow("Цвахер", "Стоит", "", false) }
G.data_version = 40
sent = {}
check(Bot.groupCare.gate() == false, "группа: призыв — старт")
G.data_version = 41
check(Bot.groupCare.gate() == false and #sent == 4 and
  sent[1] == "очистить" and sent[2] == "гг !очистить" and
  sent[3] == "гг !оде все" and sent[4] == "к призыв Цвахер",
  "группа: после очистки и оде все призван онлайн не-рядом")
advance(1.6)
G.rows = { grow("Барг", "Стоит", ""), grow("Цвахер", "Стоит", "") }
G.data_version = 42
check(Bot.groupCare.gate() == true and #sent == 4,
  "группа: после призыва игрок рядом — маршрут отпущен")

-- ошибка призыва: игрок игнорируется, сразу уходят дебаффы без повтора призыва
sow.GroupSummon.reset()
Bot.groupCare.reset()
G.rows = {
  grow("Барг", "Стоит", ""),
  grow("Цвахер", "Стоит", "", false),
  grow("Мряка", "Стоит", "П"),
}
G.data_version = 50
sent = {}
check(Bot.groupCare.gate() == false, "группа: ошибка призыва — старт")
G.data_version = 51
Bot.groupCare.gate()
check(#sent == 4 and sent[4] == "к призыв Цвахер",
  "группа: перед дебаффами сначала призыв")
sow.GroupSummon.on_fail("Цвахера")
advance(1.6)
G.data_version = 52
Bot.groupCare.gate()
check(#sent == 6 and sent[5] == "гг !очистить" and sent[6] == "гг !к обряд.очищ",
  "группа: после «не можете призвать» игрок игнорируется и уходят дебаффы")
advance(1.6)
G.data_version = 53
Bot.groupCare.gate()
check(#sent == 6 and not (sent[#sent] == "к призыв Цвахер"),
  "группа: игнорируемого игрока больше не призываем")

-- фляга после дебаффов уходит один раз, даже если эффект остался в таблице
sow.GroupSummon.reset()
Bot.groupCare.reset()
G.rows = { grow("Барг", "Стоит", ""), grow("Мряка", "Стоит", "ПФ") }
G.data_version = 70
sent = {}
check(Bot.groupCare.gate() == false, "группа: фляга — старт")
G.data_version = 71
Bot.groupCare.gate()
check(#sent == 5 and sent[4] == "гг !к обряд.очищ" and
  sent[5] == "сказ Мряка !осуш фляг.разру.закл",
  "группа: фляга уходит после дебаффов")
advance(1.6)
G.data_version = 72
Bot.groupCare.gate()
check(#sent == 5, "группа: фляга не повторяется сразу")
advance(1.6)
G.data_version = 73
Bot.groupCare.gate()
check(#sent == 7 and sent[6] == "гг !очистить" and sent[7] == "гг !к обряд.очищ",
  "группа: повтор дебаффов без повторной фляги")
local flask_count = 0
for _, cmd in ipairs(sent) do
  if cmd:find("^сказ .* !осуш фляг%.разру%.закл$") then flask_count = flask_count + 1 end
end
check(flask_count == 1, "группа: фляга отправлена ровно один раз")
advance(1.6)
G.rows = { grow("Барг", "Стоит", ""), grow("Мряка", "Стоит", "") }
G.data_version = 74
check(Bot.groupCare.gate() == true, "группа: после фляги и дебаффов маршрут продолжается")

-- холд/молчи: команда отправляется один раз, без ретраев
sow.GroupSummon.reset()
Bot.groupCare.reset()
G.rows = { grow("Барг", "Стоит", ""), grow("Мряка", "Стоит", "Х") }
G.data_version = 80
sent = {}
Bot.paused = false
check(Bot.groupCare.gate() == false, "группа: холд — старт")
G.data_version = 81
Bot.groupCare.gate()
check(#sent == 4 and sent[4] == "гг !к свобод.воля",
  "группа: холд отправлен один раз")
advance(1.6)
G.data_version = 82
check(Bot.groupCare.gate() == true and #sent == 4,
  "группа: оставшийся холд не ретраится и не ставит на паузу")
check(Bot.paused == false, "группа: из-за холда паузы нет")

-- холд + другой дебафф: холд один раз, другой дебафф ретраится
Bot.groupCare.reset()
G.rows = { grow("Барг", "Стоит", ""), grow("Мряка", "Стоит", "ХП") }
G.data_version = 90
sent = {}
check(Bot.groupCare.gate() == false, "группа: холд+дебафф — старт")
G.data_version = 91
Bot.groupCare.gate()
check(#sent == 5 and sent[4] == "гг !к свобод.воля" and sent[5] == "гг !к обряд.очищ",
  "группа: холд и дебафф ушли вместе")
advance(1.6)
G.data_version = 92
Bot.groupCare.gate()
check(#sent == 5, "группа: до паузы повтор не уходит")
advance(1.6)
G.data_version = 93
Bot.groupCare.gate()
check(#sent == 7 and sent[6] == "гг !очистить" and sent[7] == "гг !к обряд.очищ",
  "группа: повтор только дебаффа, холд не повторяется")
local hold_count = 0
for _, cmd in ipairs(sent) do
  if cmd == "гг !к свобод.воля" then hold_count = hold_count + 1 end
end
check(hold_count == 1, "группа: холд отправлен ровно один раз")

-- новый бой в той же клетке снова даёт одну команду холда
Bot.groupCare.on_fight()
G.rows = { grow("Барг", "Стоит", ""), grow("Мряка", "Стоит", "М") }
G.data_version = 100
sent = {}
check(Bot.groupCare.gate() == false, "группа: новый бой с молчи — старт")
G.data_version = 101
Bot.groupCare.gate()
check(#sent == 4 and sent[4] == "гг !к свобод.воля",
  "группа: после нового боя молчи снова отправлено один раз")
advance(1.6)
G.data_version = 102
check(Bot.groupCare.gate() == true and #sent == 4,
  "группа: молчи после нового боя не ретраится")

-- шаг .соло: пока группа оставлена в другой комнате, призыв не вызывается;
-- вернулись в комнату-якорь — запрет снят
sow.GroupSummon.reset()
Bot.groupCare.reset()
Bot.cellFought = false
Bot.groupSoloRoom = nil
Bot.state = "idle"
Bot.room.vnum, msdp.ROOM = "900", { VNUM = "900", NAME = "Зал", EXITS = {} }
Bot.set_group_solo("900")
check(Bot.groupSoloRoom == "900" and not Bot.group_solo_active(),
  "соло: в комнате-якоре призыв разрешён")
msdp.ROOM = { VNUM = "901", NAME = "Коридор", EXITS = {} }
Bot.on_msdp_room()
check(Bot.groupSoloRoom == "900" and Bot.group_solo_active(),
  "соло: ушёл из комнаты-якоря — призыв отключён")
Bot.state = "walk"
Bot.cellFought = true
Bot.paused = false
G.rows = { grow("Барг", "Стоит", ""), grow("Цвахер", "Стоит", "", false) }
G.data_version = 60
sent = {}
Bot.groupCare.reset()
check(Bot.groupCare.gate() == false, "соло: проверка группы стартует")
G.data_version = 61
check(Bot.groupCare.gate() == true and #sent == 3 and
  sent[1] == "очистить" and sent[2] == "гг !очистить" and sent[3] == "гг !оде все",
  "соло: в чужой комнате сумм не вызывается, уходит только очистка и оде все")
msdp.ROOM = { VNUM = "900", NAME = "Зал", EXITS = {} }
Bot.on_msdp_room()
check(Bot.groupSoloRoom == nil and not Bot.group_solo_active(),
  "соло: возврат в комнату-якорь снимает запрет")
Bot.state = "walk"
Bot.cellFought = true

-- таймаут: поле не спало — бот на паузе (.бот пауза)
Bot.groupCare.reset()
Bot.paused = false
Bot.config.groupCareTimeout = 2
G.rows = { grow("Барг", "Стоит", ""), grow("Мряка", "Стоит", "П") }
G.data_version = 20
Bot.groupCare.gate()
G.data_version = 21
Bot.groupCare.gate()
advance(2.5)
Bot.groupCare.gate()
check(Bot.paused == true, "группа: по таймауту бот поставлен на паузу")
Bot.paused = false
Bot.config.groupCareTimeout = 10

-- без боя и в одиночку проверка не запускается
Bot.groupCare.reset()
G.rows = { grow("Барг", "Стоит", ""), grow("Мряка", "Стоит", "П") }
G.refresh_count = 0
Bot.cellFought = false
check(Bot.groupCare.gate() == true and G.refresh_count == 0,
  "группа: без боя в клетке проверка не запускается")
Bot.cellFought = true
G.rows = { grow("Барг", "Стоит", "П") }
sowvar.group_count = 1
Bot.groupCare.reset()
check(Bot.groupCare.gate() == true, "группа: один в группе — проверка не нужна")
sowvar.group_count = 2

-- флаг боя: старт боя в клетке и сброс при смене комнаты
Bot.state = "idle"
Bot.cellFought = false
Bot.apply_prompt({ battle = true, target = "моб" })
check(Bot.cellFought == true, "группа: старт боя отмечает клетку как боевую")
Bot.on_msdp_room()
Bot.room.vnum, msdp.ROOM = "777", { VNUM = "777", NAME = "Зал", EXITS = {} }
Bot.on_msdp_room()
msdp.ROOM = { VNUM = "778", NAME = "Сосед", EXITS = {} }
Bot.on_msdp_room()
check(Bot.cellFought == false, "группа: смена комнаты сбрасывает флаг боя")
end)()

;(function()
  local cp = string.char(0xEF, 0xF3, 0xF1, 0xF2, 0xEE, 0xF8, 0xE8)
  check(Bot.ansi_name_to_utf8(cp, 1251) == "пустоши",
    "windows: имя из CP1251 декодируется в UTF-8")
  check(Bot.decode_fs_name("уже_utf8") == "уже_utf8",
    "windows: валидный UTF-8 не меняется")
  local old_getcp = getWindowsCodepage
  local old_lfs = lfs
  local zone_name = "пустоши"
  local f = assert(io.open(Bot.zone_path(zone_name), "wb"))
  f:write("return { entry = { vnum = '1', dir = 'юг' }, steps = {} }\n")
  f:close()
  getWindowsCodepage = function() return 1251 end
  lfs = {
    dir = function()
      local list = { ".", "..", cp .. ".lua" }
      local i = 0
      return function()
        i = i + 1
        return list[i]
      end
    end,
  }
  local names = Bot.zone_files()
  local found = false
  for _, n in ipairs(names or {}) do if n == zone_name then found = true end end
  check(found, "windows: zone_files возвращает UTF-8 имя из CP1251 листинга")
  lfs = old_lfs
  getWindowsCodepage = old_getcp
  local data = found and Bot.read_zone(zone_name) or nil
  check(data ~= nil, "windows: зона читается по декодированному имени")
  pcall(os.remove, Bot.zone_path(zone_name))
end)()

io.write("\nИтог: ", errors == 0 and "все проверки пройдены" or (errors .. " ошибок"), "\n")
os.exit(errors == 0 and 0 or 1)

