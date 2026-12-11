-- name: sendClear
-- group: (root)
-- order: 6
-- active: yes

-- Создайте триггер с паттерном (Регулярное выражение):
-- ^\d+H \d+M \d+V \d+\.\d+%X \d+C( \[(?<char>[^:]+):.+\](\-\[(?<victim>[^:]+):.+\])? \[(?<target>[^:]+):.+\])? (Ч\d+ )?Вых:[СЮВЗv^\(\)]*>
-- Содержимое:
-- status_reached = true

-- =====================================================================
-- sendClear — отправка команд без дублей и с префиксом «очистить»
-- =====================================================================
--   sendWithClear(...) — sendAll с префиксом «очистить», если нет проверки на
--     бота (antiBotLastSent == 0) и очистка не отключена временно; иначе
--     команда уходит как есть, а в консоль печатается маркер
--     «[ ПРОВЕРКА НА БОТА !!! ]»;
--   sendUnique(...) — без «очистить»: когда вызывающий сам управляет командой;
--   disableClear(seconds) — отключить префикс на время (по умолчанию 10 с),
--     выставляет sowvar.clearDisabledUntil = getEpoch() + seconds; включается
--     само, повторный вызов продлевает срок;
--   isDuplicate(...) — локальная: не даёт отправить тот же набор аргументов
--     дважды, пока не придёт новая строка состояния (status_reached), поэтому
--     одна и та же реакция не срабатывает из нескольких триггеров.

-- Переменные состояния (сохраняются между вызовами триггеров и алиасов)
local last_call_key = nil

-- Метка времени (epoch), до которой вставка "очистить" отключена. 0 = очистка включена.
sowvar.clearDisabledUntil = sowvar.clearDisabledUntil or 0

-- Внутренняя функция для проверки уникальности (убирает дублирование кода)
local function isDuplicate(...)
  local count = select('#', ...)
  local key_parts = { "count:" .. count }
  for i = 1, count do
    key_parts[#key_parts + 1] = tostring(select(i, ...))
  end
  local current_call_key = table.concat(key_parts, "|")
  
  -- Проверяем: старые ли это аргументы при status_reached == false
  if current_call_key == last_call_key and not sowvar.status_reached then
    return true -- Это дубликат, нужно выйти (return)
  end

  -- Обновляем состояние, если проверка пройдена
  sowvar.status_reached = false
  last_call_key = current_call_key
  return false
end

-- Временно отключает добавление "очистить" на seconds секунд (по умолчанию 10).
-- Пример: disableClear() — выключить очистку на 10 секунд, disableClear(5) — на 5.
-- Очистка включается автоматически, как только getEpoch() >= clearDisabledUntil.
function sow.disableClear(seconds)
  local sec = tonumber(seconds) or 10
  sowvar.clearDisabledUntil = getEpoch() + sec
  cecho("\n\n\n<yellow>⏳ Очистка отключена на " .. tostring(sec) .. " секунд!\n\n\n")
end

function sow.enableClear(seconds)
  sowvar.clearDisabledUntil = getEpoch()
end

-- 1. Функция с условным добавлением "очистить"
function sow.sendWithClear(...)
  if isDuplicate(...) then return end
  
  local args = {...}
  -- Проверяем анти-бота и временное отключение очистки
  if sowvar.antiBotLastSent == 0 and getEpoch() >= sowvar.clearDisabledUntil then
    table.insert(args, 1, "очистить")
  elseif sowvar.antiBotLastSent ~= 0 then
    echo(" ----------------------------- [ ПРОВЕРКА НА БОТА !!! ]")
  end

  sendAll(unpack(args, 1, #args))
end

-- 2. Функция, которая отправляет ТОЛЬКО уникальные аргументы БЕЗ "очистить"
function sow.sendUnique(...)
  if isDuplicate(...) then return end
  
  sendAll(...)
end
