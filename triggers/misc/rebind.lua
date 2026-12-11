-- regex: ^(?<hp>\d+)H \d+M \d+V \d+\.\d+%X (\d+)C( \[([^:]+):.+\](\-\[([^:]+):.+\])? \[([^:]+):.+\])? (Ч\d+ )?Вых:[СЮВЗv^\(\)]*>
-- name: rebind
-- group: misc
-- order: 25
-- active: yes

-- Создайте триггер:
-- name: rebind
-- type: Регулярное выражение (regex)
-- pattern: строка «regex:» из шапки этого файла
-- body: всё, что ниже этой строки
--
-- =====================================================================
-- rebind — «перевяз», когда HP в строке состояния ниже порога
-- =====================================================================
-- Строка состояния приходит на каждый ход, поэтому триггер срабатывает
-- очень часто. Без ограничения «перевяз» уходил бы на каждый промпт, пока
-- HP ниже порога: дедупликация внутри sendWithClear этому не мешает — она
-- сбрасывается на каждой строке состояния (триггер статусной строки для
-- sendClear.lua выставляет status_reached = true), то есть одна и та же
-- команда считается новой. Поэтому кулдаун живёт здесь:
--
--   промпт с низким HP ──> не чаще одной «перевязи» в interval секунд
--
-- Кулдаун считается по getEpoch() от момента отправки, а не таймером:
-- getEpoch() — реальное время, поэтому «залипнуть» после перезагрузки
-- профиля кулдаун не может (таймер бы умер, а флаг остался). После
-- перезагрузки getEpoch() уже далеко впереди lastAt, и первая «перевязь»
-- уходит сразу. Побочный эффект: пока HP ниже порога, новая отправка —
-- не раньше interval секунд после предыдущей.
--
-- Порядок вызовов важен: sendWithClear идёт ДО disableClear, поэтому сама
-- «перевязь» уходит с префиксом «очистить», а следующие clearOff секунд
-- префикс не добавляется — чтобы очередь боевых команд не забивала чат
-- повторными «очистить».
--
-- Настройка (поля таблицы rebindWatch, глобальные — живут между
-- срабатываниями триггера):
--   rebindWatch.hpLimit  = 1000      -- порог: HP строго ниже → «перевязь»
--   rebindWatch.interval = 10        -- сек между отправками «перевязи»
--   rebindWatch.command  = "перевяз" -- что отправляем
--   rebindWatch.clearOff = 5         -- на сколько сек отключить «очистить»
--   rebindWatch.verbose  = true      -- писать в консоль о срабатываниях
--   rebindWatch.enabled  = false     -- выключить реакцию целиком
-- Пример из командной строки Mudlet: rebindWatch.hpLimit = 1500
--
-- Требования: загружен sendClear.lua (sendWithClear/disableClear) и есть
-- getEpoch(). Ставьте отдельным триггером с тем же паттерном, что и
-- триггер статусной строки для sendClear.lua (там тело —
-- «status_reached = true»): смешивать их в одном теле не надо.

sowvar.rebindWatch = sowvar.rebindWatch or {}
local R = sowvar.rebindWatch

if R.hpLimit == nil then R.hpLimit = 1000 end       -- порог HP
if R.interval == nil then R.interval = 10 end       -- сек между отправками
if R.command == nil then R.command = "перевяз" end  -- что отправляем
if R.clearOff == nil then R.clearOff = 5 end        -- сек без «очистить»
if R.verbose == nil then R.verbose = true end

-- числа могут прийти строками (переменные из редактора профиля) — приводим
R.hpLimit = tonumber(R.hpLimit) or 1000
R.interval = tonumber(R.interval) or 10
R.clearOff = tonumber(R.clearOff) or 5

if R.enabled == false then return end

local hp = tonumber(matches.hp)
-- hp == nil: в строке не разобралась группа hp (паттерн без (?<hp>…))
if hp == nil or hp >= R.hpLimit then return end

-- Кулдаун: не чаще одной отправки в interval секунд. getEpoch() считает
-- секундами, поэтому фактический интервал — interval..interval+1 с.
local now = getEpoch()
if R.lastAt and now - R.lastAt < R.interval then return end

-- sendClear.lua не загружен — ругаемся один раз на срабатывание, а не падаем
if type(sow.sendWithClear) ~= "function" then
  cecho("<red>[перевяз]<reset> нет sendWithClear — не загружен sendClear.lua\n")
  return
end

R.lastAt = now
sow.sendWithClear(R.command)
sow.disableClear(R.clearOff)

if R.verbose then
  cecho(string.format("<orange>[перевяз]<reset> %dH < %d — %s, «очистить» off %d с\n",
    hp, R.hpLimit, R.command, R.clearOff))
end
