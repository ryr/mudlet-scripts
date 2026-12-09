-- Стенд: заглушки Mudlet API + прогон тела триггера triggers/reconnect.lua.
-- Нужен только Lua 5.1+ (проверяются тайминги, а не Mudlet):
--   lua tests/reconnectHarness.lua
-- Возвращает 0 при успехе; при ошибке печатает FAIL и выходит с кодом 1.

local HERE = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
local BODY_PATH = HERE .. "/../triggers/reconnect.lua"

local NOW = 1000
local timers, nextTimerId = {}, 1
local sent, reconnects, output, alerts = {}, {}, {}, {}
local hostConnected = true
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
function getConnectionInfo() return "sowmud.ru", 4662, hostConnected end
function tempTimer(sec, fn)
  local id = nextTimerId
  nextTimerId = nextTimerId + 1
  timers[id] = { at = NOW + (tonumber(sec) or 0), fn = fn }
  return id
end
function killTimer(id) timers[id] = nil return true end
function send(cmd) sent[#sent + 1] = cmd end
function reconnect() reconnects[#reconnects + 1] = NOW end
function cecho(text) output[#output + 1] = tostring(text) end
-- тело триггера зовёт alert(10) перед реконнектом
function alert(seconds) alerts[#alerts + 1] = seconds end

-- ===== время =====
local function next_due(target)
  local bestAt, bestId
  for id, timer in pairs(timers) do
    if timer.at <= target and (bestAt == nil or timer.at < bestAt) then
      bestAt, bestId = timer.at, id
    end
  end
  return bestId, bestAt
end

-- прокручивает время вперёд, выполняя таймеры в порядке их срока
local function advance(dt)
  local target = NOW + dt
  while true do
    local id, at = next_due(target)
    if id == nil then break end
    NOW = at
    local fn = timers[id].fn
    timers[id] = nil
    local ok, err = pcall(fn)
    if not ok then fail("таймер упал: " .. tostring(err)) end
  end
  NOW = target
end

-- ===== триггер =====
local fire = assert(loadfile(BODY_PATH), "не смог загрузить " .. BODY_PATH)

-- одно срабатывание триггера = один промпт (или ответ на пустую строку)
local function prompt()
  local ok, err = pcall(fire)
  if not ok then fail("тело триггера упало: " .. tostring(err)) end
end

local function reset()
  NOW = 1000
  timers, nextTimerId = {}, 1
  sent, reconnects, output, alerts = {}, {}, {}, {}
  hostConnected = true
  promptWatchdog = nil
end

-- ===== 1. штатная шкала 20 с -> send("") -> 5 с -> reconnect() =====
reset()
prompt()
advance(19.9)
check(#sent == 0, "19.9 с тишины: ничего не отправлено")
advance(0.2)
check(#sent == 1 and sent[1] == "", "20.1 с тишины: одна пустая строка send(\"\")")
advance(4.8)
check(#reconnects == 0, "24.9 с: реконнекта ещё нет (ждём 5 с на ответ)")
advance(0.2)
check(#reconnects == 1, "25.1 с: реконнект вызван один раз")

-- ===== 2. без промптов реконнект не повторяется =====
advance(120)
check(#reconnects == 1 and #sent == 1,
  "120 с тишины после реконнекта: повторов нет (цепочка armится только промптом)")

-- ===== 3. промпт после реконнекта снова заряжает сторожа =====
prompt()
advance(20.1)
check(#sent == 2, "промпт после реконнекта снова зарядил сторожа")

-- ===== 4. ответ на пустую строку отменяет реконнект =====
reset()
prompt()
advance(20.1)
check(#sent == 1, "проверка: пустая строка ушла")
prompt()
advance(5.1)
check(#reconnects == 0, "сервер ответил промптом на пустую строку: реконнекта нет")
advance(15.0)
check(#sent == 2, "после ответа таймер заряжен заново")

-- ===== 5. выключатель enabled =====
reset()
prompt()
promptWatchdog.enabled = false
prompt()
advance(60)
check(#sent == 0 and #reconnects == 0, "enabled = false: сторож молчит")
promptWatchdog.enabled = true
prompt()
advance(20.1)
check(#sent == 1, "enabled = true: сторож снова работает")

-- ===== 6. профиль не подключён =====
reset()
hostConnected = false
prompt()
advance(60)
check(#sent == 0 and #reconnects == 0, "нет связи: ни send, ни reconnect")

-- ===== 7. связь упала между send("") и реконнектом =====
reset()
prompt()
advance(20.1)
check(#sent == 1, "проверка: пустая строка ушла")
hostConnected = false
advance(5.1)
check(#reconnects == 0, "связь уже упала: reconnect() не зовём — это дело Mudlet")

-- ===== 8. свои тайминги =====
reset()
prompt()
promptWatchdog.idle, promptWatchdog.probe = 3, 1
prompt()
advance(3.1)
check(#sent == 1, "idle = 3: пустая строка через 3 с")
advance(1.1)
check(#reconnects == 1, "probe = 1: реконнект через 1 с")

-- ===== 9. перезагрузка профиля (нет таблицы, старые id недействительны) =====
reset()
prompt()
local okKill = pcall(killTimer, 99999)
check(okKill, "killTimer с несуществующим id не падает")
-- Mudlet сносит temp-таймеры вместе с Lua-состоянием, глобальная таблица пропадает
promptWatchdog = nil
timers = {}
prompt()
advance(20.1)
check(#sent == 1, "после перезагрузки профиля сторож заряжается с нуля")

-- ===== 10. вывод в консоль =====
reset()
prompt()
advance(25.2)
check(#output >= 2, "verbose: срабатывания пишутся в консоль")
reset()
prompt()
promptWatchdog.verbose = false
prompt()
advance(25.2)
check(#output == 0, "verbose = false: консоль молчит")
check(#sent == 1 and #reconnects == 1,
  "verbose = false: сторож при этом работает (пустая строка + реконнект)")

io.write(string.format("\n%s: ошибок %d\n", errors == 0 and "OK" or "ПРОВАЛ", errors))
os.exit(errors == 0 and 0 or 1)
