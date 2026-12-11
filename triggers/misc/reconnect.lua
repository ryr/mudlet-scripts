-- regex: ^\d+H \d+M \d+V \d+\.\d+%X (\d+)C( \[([^:]+):.+\](\-\[([^:]+):.+\])? \[([^:]+):.+\])? (Ч\d+ )?Вых:[СЮВЗv^\(\)]*>
-- name: reconnect
-- group: misc
-- order: 26
-- active: yes

-- Создайте триггер:
-- name: Reconnect
-- type: Регулярное выражение (regex)
-- pattern: строка «regex:» из шапки этого файла
-- body: всё, что ниже этой строки
--
-- =====================================================================
-- PromptWatchdog — реконнект, когда строка состояния перестала приходить
-- =====================================================================
-- Соединение с сервером иногда «зависает»: сокет считает себя живым, а
-- данных нет. Mudlet узнаёт об этом очень поздно (и только по таймауту
-- стека), поэтому ждать его disconnect/autoreconnect бессмысленно — нужен
-- свой сторож на промпте:
--
--   промпт ──20 с тишины──> send("") ──5 с тишины──> reconnect()
--
-- Каждый промпт перезаряжает один одноразовый таймер: промпт пришёл — таймер
-- убит и заведён заново. Тишина 20 с — посылаем пустую строку (для сервера
-- это Enter, ответ — обычный промпт). Если и на неё ничего не пришло за 5 с,
-- зовём штатный reconnect(): он рвёт сокеты и подключается заново к тому же
-- хосту с сохранёнными логином/паролем.
--
-- Почему это не зацикливается: цепочку таймеров armит ТОЛЬКО промпт. После
-- реконнекта (или если сервер лежит и промптов нет) таймеров не остаётся —
-- повторный реконнект вызовет лишь следующий промпт, то есть живая связь.
--
-- Ложное срабатывание на лаге/простое стоит одного Enter: сервер ответит
-- промптом на пустую строку, и сторож перезарядится, ничего не разрывая.
--
-- Настройка (поля таблицы promptWatchdog, глобальные — живут между
-- срабатываниями триггера):
--   promptWatchdog.idle    = 20    -- сек тишины до проверки
--   promptWatchdog.probe   = 5     -- сек ожидания промпта после send("")
--   promptWatchdog.verbose = true  -- писать в консоль о срабатываниях
--   promptWatchdog.enabled = false -- выключить сторожа целиком
-- Пример из командной строки Mudlet: promptWatchdog.idle = 5
--
-- Требования: Mudlet с getConnectionInfo() (возвращает host, port, connected)
-- и reconnect() — есть в Mudlet 4.15+/5.
--
-- Не совмещайте этот код с триггером статусной строки для sendClear.lua
-- (там тело — «status_reached = true») в одном теле: при
-- promptWatchdog.enabled = false ранний return ниже съест строки после него.
-- Проще завести отдельный триггер с тем же паттерном.

sowvar.promptWatchdog = sowvar.promptWatchdog or {}
local W = sowvar.promptWatchdog

if W.idle == nil then W.idle = 30 end        -- сек тишины до проверки
if W.probe == nil then W.probe = 5 end       -- сек ожидания промпта после send("")
if W.verbose == nil then W.verbose = true end

-- killTimer на неизвестный id просто вернёт false: протухшие id (например,
-- после перезагрузки профиля) безопасны
local function kill(id)
  if id then killTimer(id) end
  return nil
end

local function say(text)
  if W.verbose then cecho(string.format("<orange>[сторож]<reset> %s\n", text)) end
end

-- связь уже разорвана — этим занимается сам Mudlet, нас туда не пускаем
local function connected()
  local _, _, ok = getConnectionInfo()
  return ok ~= false
end

-- Единственный вход: сюда приходит и промпт, и ответ на пустую строку.
-- Прошлые таймеры убиваем всегда — даже когда сторож выключен.
W.idleTimer = kill(W.idleTimer)
W.probeTimer = kill(W.probeTimer)
if W.enabled == false then return end

W.lastPromptAt = getEpoch()

W.idleTimer = tempTimer(W.idle, function()
  W.idleTimer = nil
  if not connected() then return end
  say(string.format("нет строки состояния %d с — посылаю пустую строку", W.idle))
  send("")
  W.probeTimer = tempTimer(W.probe, function()
    W.probeTimer = nil
    if not connected() then return end
    say(string.format("ответа нет %d с — реконнект", W.probe))
    alert(10)
    reconnect()
  end)
end)
