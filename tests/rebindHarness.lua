-- Стенд: заглушки Mudlet API + sendClear.lua и прогон тела триггера
-- triggers/misc/rebind.lua. Нужен только Lua 5.1+ (проверяются логика и кулдаун,
-- а не Mudlet):
--   lua tests/rebindHarness.lua
-- Возвращает 0 при успехе; при ошибке печатает FAIL и выходит с кодом 1.

local HERE = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
local BODY_PATH = HERE .. "/../triggers/misc/rebind.lua"

local NOW = 1000
local sent, output = {}, {}
local errors = 0

local function fail(msg)
  errors = errors + 1
  io.write("FAIL: ", msg, "\n")
end

local function check(cond, msg)
  if cond then io.write("ok: ", msg, "\n") else fail(msg) end
end

-- ===== Mudlet API + sendClear.lua =====
sowvar = {}
sow = {}
sowvar.antiBotLastSent = 0
sowvar.clearDisabledUntil = 0

function getEpoch() return NOW end
function cecho(text) output[#output + 1] = tostring(text) end

-- как в sendClear.lua: «очистить» первым аргументом, если очистка не отключена
function sow.sendWithClear(cmd)
  if sowvar.antiBotLastSent == 0 and getEpoch() >= sowvar.clearDisabledUntil then
    sent[#sent + 1] = "очистить"
  end
  sent[#sent + 1] = cmd
end

-- как в sendClear.lua: clearDisabledUntil = getEpoch() + seconds
function sow.disableClear(seconds)
  sowvar.clearDisabledUntil = getEpoch() + (tonumber(seconds) or 10)
end

-- ===== триггер =====
local fire = assert(loadfile(BODY_PATH), "не смог загрузить " .. BODY_PATH)

-- одно срабатывание триггера = одна строка состояния с заданным HP
-- (matches — глобал Mudlet, поэтому присваиваем именно глобальную переменную)
local function prompt(hp)
  matches = { hp = tostring(hp) }
  local ok, err = pcall(fire)
  if not ok then fail("тело триггера упало: " .. tostring(err)) end
end

local function reset()
  NOW = 1000
  sent, output = {}, {}
  sowvar.clearDisabledUntil = 0
  sowvar.rebindWatch = nil
  matches = nil
end

-- сколько раз ушла конкретная команда
local function count(word)
  local n = 0
  for _, cmd in ipairs(sent) do
    if cmd == word then n = n + 1 end
  end
  return n
end

-- ===== 1. порог: строго ниже hpLimit =====
reset()
prompt(1500)
check(#sent == 0, "1500H > 1000: ничего не отправлено")
prompt(1000)
check(#sent == 0, "1000H: порог строгий — тишина")
prompt(999)
check(#sent == 2 and sent[1] == "очистить" and sent[2] == "перевяз",
  "999H: «очистить» + «перевяз» (sendWithClear идёт до disableClear)")
check(sowvar.clearDisabledUntil == NOW + 5, "disableClear(5): очистка отключена на 5 с")

-- ===== 2. кулдаун 10 с =====
NOW = NOW + 9
prompt(999)
check(count("перевяз") == 1, "через 9 с: кулдаун держит, повтора нет")
check(#sent == 2, "через 9 с: в чат ничего не добавлено")
NOW = NOW + 1
prompt(999)
check(count("перевяз") == 2, "через 10 с: «перевязь» снова ушла")
check(#sent == 4 and sent[3] == "очистить" and sent[4] == "перевяз",
  "очистка уже истекла: снова «очистить» + «перевяз»")

-- ===== 3. серия промптов раз в секунду за 30 с: 4 отправки =====
reset()
for _ = 0, 30 do
  prompt(800)
  NOW = NOW + 1
end
check(count("перевяз") == 4,
  "31 промпт раз в секунду за 30 с: ровно 4 перевязи (t, t+10, t+20, t+30)")

-- ===== 4. HP восстановилось и снова упало внутри кулдауна =====
reset()
prompt(900)
check(count("перевяз") == 1, "900H: перевязь ушла")
NOW = NOW + 3
prompt(1200)
check(count("перевяз") == 1, "1200H: HP в норме — тишина")
NOW = NOW + 3
prompt(700)
check(count("перевяз") == 1, "HP снова низко через 6 с: кулдаун всё ещё держит")
NOW = NOW + 4
prompt(700)
check(count("перевяз") == 2, "через 10 с от прошлой отправки: перевязь снова ушла")

-- ===== 5. выключатель enabled =====
reset()
prompt(900)
check(count("перевяз") == 1, "enabled по умолчанию: работает")
sowvar.rebindWatch.enabled = false
NOW = NOW + 60
prompt(900)
check(count("перевяз") == 1, "enabled = false: молчит даже через минуту")
sowvar.rebindWatch.enabled = true
prompt(900)
check(count("перевяз") == 2, "enabled = true: снова работает")

-- ===== 6. свои настройки =====
reset()
sowvar.rebindWatch = { hpLimit = 2000, interval = 3, command = "бинт", clearOff = 2 }
prompt(1900)
check(count("бинт") == 1, "hpLimit = 2000, command = «бинт»: команда ушла")
check(sowvar.clearDisabledUntil == NOW + 2, "clearOff = 2: очистка отключена на 2 с")
NOW = NOW + 3
prompt(1900)
check(count("бинт") == 2, "interval = 3: через 3 с отправка повторилась")
prompt(2500)
check(count("бинт") == 2, "2500H > hpLimit 2000: тишина")

-- настройки, пришедшие строками (переменные из редактора профиля)
reset()
sowvar.rebindWatch = { hpLimit = "1200", interval = "2", clearOff = "3" }
prompt(1100)
check(count("перевяз") == 1, "hpLimit строкой \"1200\": 1100H — перевязь ушла")
check(sowvar.clearDisabledUntil == NOW + 3, "clearOff строкой \"3\": очистка отключена на 3 с")
NOW = NOW + 2
prompt(1100)
check(count("перевяз") == 2, "interval строкой \"2\": через 2 с отправка повторилась")

-- ===== 7. перезагрузка профиля: кулдаун не «залипает» =====
reset()
prompt(800)
check(count("перевяз") == 1, "800H: перевязь ушла")
-- Mudlet сносит Lua-состояние: глобальная таблица пропала, время идёт дальше
sowvar.rebindWatch = nil
NOW = NOW + 1
prompt(800)
check(count("перевяз") == 2, "после перезагрузки профиля перевязь уходит сразу")
check(sowvar.rebindWatch.hpLimit == 1000 and sowvar.rebindWatch.interval == 10 and sowvar.rebindWatch.clearOff == 5,
  "после перезагрузки профиля дефолты восстановились")

-- ===== 8. кривые входные данные =====
reset()
matches = { hp = "abc" }
local okBad, errBad = pcall(fire)
check(okBad, "matches.hp не число: тело не падает")
check(#sent == 0, "matches.hp не число: ничего не отправлено")
matches = {}
okBad = pcall(fire)
check(okBad and #sent == 0, "нет группы hp: тело не падает и молчит")

reset()
local savedSendWithClear = sow.sendWithClear
sow.sendWithClear = nil
prompt(800)
check(#sent == 0, "без sendClear.lua: отправки нет")
check(#output == 1 and output[1]:find("нет sendWithClear", 1, true) ~= nil,
  "без sendClear.lua: в консоль ушла ошибка про sendWithClear")
sow.sendWithClear = savedSendWithClear

-- ===== 9. вывод в консоль =====
reset()
prompt(900)
check(#output == 1 and output[1]:find("перевяз", 1, true) ~= nil,
  "verbose по умолчанию: срабатывание пишется в консоль")
reset()
sowvar.rebindWatch = { verbose = false }
prompt(900)
check(#output == 0, "verbose = false: консоль молчит")
check(count("перевяз") == 1, "verbose = false: перевязь при этом уходит")

io.write(string.format("\n%s: ошибок %d\n", errors == 0 and "OK" or "ПРОВАЛ", errors))
os.exit(errors == 0 and 0 or 1)
