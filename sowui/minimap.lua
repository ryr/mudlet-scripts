-- name: minimap
-- group: (root)
-- order: 5
-- active: yes

-- =====================================================================
-- Миникарта из игры («реж карт да») в отдельном MiniConsole
-- =====================================================================
-- Игра печатает карту блоком ANSI-строк шириной 29 символов (обычно 15
-- строк: пустые строки-поля из 29 пробелов + сама карта). Триггер
-- sowui/triggers/minimap.lua перехватывает и такие строки, и пустые
-- строки шириной 29 пробелов: копирует их как есть (с цветами и пустыми
-- строками) в скрытый MiniConsole. Удалять ли строки карты из основного
-- вывода игры, задаёт переменная remove_from_main (true — удалять,
-- false — оставлять). Блок
-- завершается сразу на первой строке вне карты (триггер minimapEnd), а
-- короткий таймер после последней 29-символьной строки — запасной вариант:
-- если в нём не меньше 5 строк самой карты, он показывается в видимом
-- MiniConsole (пустые строки остаются на своих местах), короткие обрывки
-- не затирают прошлую карту. Сами окна создаёт uiLayout.lua (SowMiniMap).

sowui = sowui or {}
local old = sowui.minimap
if old and type(old.timer) == "number" then pcall(killTimer, old.timer) end

local MM = {
  gen = ((old and old.gen) or 0) + 1,
  delay = 0.25,          -- блок закрывается после паузы в 29-символьных строках
  min_lines = 5,         -- минимум строк самой карты (как finish_map в pogonyaem-lysogo)
  block_len = 0,         -- всего строк блока, включая пустые поля карты
  map_lines = 0,         -- строк самой карты (не пустых)
  timer = nil,
  container = nil,
  header = nil,
  pane = nil,
  visible = nil,
  stage = nil,
  remove_from_main = old and old.remove_from_main or false, -- true: удалять строки карты из main
}
sowui.minimap = MM

local function valid_window(w)
  return type(w) == "table" and not w.deleted and w.name ~= nil
end

local function stop_timer()
  if type(MM.timer) == "number" then
    pcall(killTimer, MM.timer)
  end
  MM.timer = nil
end

function MM.detach()
  stop_timer()
  MM.block_len = 0
  MM.map_lines = 0
  MM.container, MM.header, MM.pane = nil, nil, nil
  MM.visible, MM.stage = nil, nil
end

function MM.attach(container, header, pane, visible, stage)
  stop_timer()
  MM.block_len = 0
  MM.map_lines = 0
  MM.container, MM.header, MM.pane = container, header, pane
  MM.visible, MM.stage = visible, stage
end

-- Завершить накопленный блок. Если строк самой карты достаточно — показать
-- блок целиком (пустые поля на местах), иначе оставить прошлую карту и
-- очистить скрытый буфер.
function MM.finish()
  stop_timer()
  local total = MM.block_len or 0
  local n = MM.map_lines or 0
  MM.block_len = 0
  MM.map_lines = 0
  local stage = MM.stage
  if not valid_window(stage) then return false end

  if total > 0 and n >= MM.min_lines and valid_window(MM.visible) then
    local visible = MM.visible
    pcall(function() visible:hide() end)
    pcall(function() stage:show() end)
    MM.visible, MM.stage = stage, visible
    pcall(function() clearWindow(MM.stage.name) end)
    pcall(function() MM.stage:hide() end)
    return true
  end

  pcall(function() clearWindow(stage.name) end)
  return false
end

local function arm_timer()
  stop_timer()
  local gen = MM.gen
  MM.timer = tempTimer(MM.delay, function()
    if sowui.minimap ~= MM or MM.gen ~= gen then return end
    MM.timer = nil
    MM.finish()
  end)
end

-- Скопировать текущую строку main как есть в скрытый MiniConsole.
local function append_current_line()
  local stage = MM.stage
  if not valid_window(stage) then return false end
  if (MM.block_len or 0) == 0 then
    pcall(clearWindow, stage.name)
  end
  local ok = pcall(function()
    selectCurrentLine()
    copy()
    deselect()
    resetFormat()
    stage:appendBuffer()
  end)
  if not ok then return false end
  MM.block_len = (MM.block_len or 0) + 1
  arm_timer()
  return true
end

-- Строка карты (29 символов, не пустая): скопировать как есть и, если
-- remove_from_main, удалить из основного вывода игры.
function MM.on_map_line()
  if append_current_line() then
    MM.map_lines = (MM.map_lines or 0) + 1
  end
  if MM.remove_from_main then pcall(deleteLine) end
  return true
end

-- Пустая строка карты (29 пробелов): это строка-поле внутри блока карты
-- (сверху/снизу или между рядами). Копируем её на место, чтобы карта не
-- съезжала к верху; при remove_from_main удаляем из основного вывода.
function MM.on_blank_line()
  append_current_line()
  if MM.remove_from_main then pcall(deleteLine) end
  return true
end
