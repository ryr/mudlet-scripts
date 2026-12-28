-- name: botPanel
-- group: (root)
-- order: 2
-- active: yes
-- =====================================================================
-- BotPanel — плашка состояния бота (Geyser)
-- =====================================================================
-- Показывает режим, зону, шаг/всего, VNUM комнаты, выходы (VNUM соседей или «-»), бой и паузу.
-- Вне прогона (Bot.zone = nil) вместо зоны маршрута выводится зона текущей
-- комнаты из MSDP (Bot.room.area): видно, где персонаж, даже без запуска бота.
-- Обновляется из Bot.panelUpdate(), которую зовёт BotCore (раз в секунду
-- и по событиям). Позиция настраивается в BotPanelConfig.
--
-- Размер 300×40 и две колонки: слева первые 3 строки (режим, зона, VNUM),
-- справа оставшиеся (выходы; при паузе добавляется «.бот пауза 0»).
-- Позиционирует плашку в правой колонке sowui/uiLayout.lua.
-- =====================================================================

Bot = Bot or {}

BotPanelConfig = BotPanelConfig or {
  x = "-625px",
  y = "44px",
  width = "300px",
  height = "40px",
}

-- миграция старой высоты по умолчанию (36/38) в уже загруженном профиле
if BotPanelConfig.width == "300px" and
   (BotPanelConfig.height == "36px" or BotPanelConfig.height == "38px") then
  BotPanelConfig.height = "40px"
end
-- шрифт по умолчанию 9 (миграция старых 7/8)
if tonumber(BotPanelConfig.fontSize) == 7 or tonumber(BotPanelConfig.fontSize) == 8 then
  BotPanelConfig.fontSize = 9
end
BotPanelConfig.x = BotPanelConfig.x or "-625px"
BotPanelConfig.y = BotPanelConfig.y or "44px"
BotPanelConfig.width = BotPanelConfig.width or "300px"
BotPanelConfig.height = BotPanelConfig.height or "40px"
BotPanelConfig.fontSize = tonumber(BotPanelConfig.fontSize) or 9
-- цвет текста как дефолтный цвет текста в основном выводе игры
BotPanelConfig.textColor = BotPanelConfig.textColor or "#c0c0c0"

-- При перезагрузке скрипта пересоздаём плашку, чтобы не остались старые дети/размеры.
local old_bot = botPanel
if not old_bot and sowui and sowui.ui and sowui.ui.badgeLabels then
  old_bot = sowui.ui.badgeLabels["botPanel"]
end
if old_bot then
  pcall(function() old_bot:delete() end)
end

botPanel = Geyser.Label:new({
  name = "botPanel",
  x = BotPanelConfig.x,
  y = BotPanelConfig.y,
  width = BotPanelConfig.width,
  height = BotPanelConfig.height,
})

local panelLeft = Geyser.Label:new({
  name = "botPanelLeft",
  x = 0,
  y = 0,
  width = "46%",
  height = "100%",
  fontSize = BotPanelConfig.fontSize,
  fillBg = 0,
}, botPanel)

local panelRight = Geyser.Label:new({
  name = "botPanelRight",
  x = "46%",
  y = 0,
  width = "54%",
  height = "100%",
  fontSize = BotPanelConfig.fontSize,
  fillBg = 0,
}, botPanel)

pcall(function()
  panelLeft:setStyleSheet(
    "background-color: transparent; border: 0px; border-radius: 0px; padding: 0px; margin: 0px;")
  panelRight:setStyleSheet(
    "background-color: transparent; border: 0px; border-radius: 0px; padding: 0px; margin: 0px;")
end)

local stateColors = {
  -- idle берётся из фона основного вывода (меняется вместе с темой BaseUI)
  record = "rgb(180, 120, 0)",
  transit = "rgb(0, 120, 180)",
  entry = "rgb(0, 90, 160)",
  walk = "rgb(0, 140, 60)",
  pause = "rgb(150, 60, 0)",
  battle = "rgb(170, 0, 0)",
}

local lastPanelKey = nil

-- выходы из текущей клетки: для каждого направления VNUM соседней комнаты или «-»
local exitDirs = {
  { "n", "N" }, { "e", "E" }, { "u", "U" },
  { "s", "S" }, { "w", "W" }, { "d", "D" },
}

function Bot.panel_exits()
  local out = {}
  for _, d in ipairs(exitDirs) do
    local v = Bot.exit_vnum and Bot.exit_vnum(d[1]) or nil
    local n = tonumber(v)
    -- VNUM всегда 6 цифр; нет выхода — прочерк в 6-символьном поле (та же ширина)
    local cell = n and string.format("%06d", n) or "--------"
    out[#out + 1] = d[2] .. ":" .. cell
  end
  return out
end

function Bot.panel_key()
  local ex = Bot.panel_exits()
  return table.concat({
    tostring(Bot.state), tostring(Bot.zone), tostring(Bot.room.area),
    tostring(Bot.zone_rules and Bot.zone_rules().mode or "all"), tostring(Bot.i),
    tostring(#((Bot.route or {}).steps or {})),
    tostring(Bot.room.vnum), tostring(Bot.battle), tostring(Bot.paused),
    tostring(Bot.waiting and Bot.waiting()), table.concat(ex, ","),
  }, "|")
end

function Bot.panel_main_bg()
  local ok, r, g, b, a = pcall(getBackgroundColor, "main")
  if ok and tonumber(r) and tonumber(g) and tonumber(b) then
    local alpha = tonumber(a) or 255
    return string.format("rgb(%d, %d, %d)", math.floor(r + 0.5), math.floor(g + 0.5), math.floor(b + 0.5))
  end
  return "rgb(0, 0, 0)"
end

function Bot.panel_text_color()
  return BotPanelConfig.textColor or "#c0c0c0"
end

function Bot.panel_color()
  if Bot.paused then return stateColors.pause end
  if Bot.battle then return stateColors.battle end
  return stateColors[Bot.state or "idle"] or Bot.panel_main_bg()
end

function Bot.panel_lines()
  local mode = Bot.state or "idle"
  if Bot.paused then mode = "ПАУЗА" end
  if Bot.battle then mode = "БОЙ" end

  local lines = {}
  local wait = Bot.waiting and Bot.waiting()
  lines[#lines + 1] = string.format("<b>%s</b>", tostring(mode):upper()) ..
    (wait and " ждём" or "")
  if Bot.zone then
    local mark = (Bot.zone_rules and Bot.zone_rules().mode == "list") and " [L]" or ""
    lines[#lines + 1] = string.format("%s%s %d/%d", tostring(Bot.zone), mark,
      tonumber(Bot.i) or 0, #((Bot.route or {}).steps or {}))
  elseif Bot.room.area and Bot.room.area ~= "" then
    -- вне прогона Bot.zone = nil: показываем зону, в которой стоит персонаж
    lines[#lines + 1] = tostring(Bot.room.area)
  end
  lines[#lines + 1] = string.format("VNUM: %s", tostring(Bot.room.vnum or "-"))
  -- выходы: VNUM соседней комнаты по каждому направлению, «-» если выхода нет
  local ex = Bot.panel_exits()
  lines[#lines + 1] = table.concat({ ex[1], ex[2], ex[3] }, " ")
  lines[#lines + 1] = table.concat({ ex[4], ex[5], ex[6] }, " ")
  if Bot.paused then lines[#lines + 1] = ".бот пауза 0" end
  return lines
end

-- делим строки на два блока: слева первые 3, справа остальные (обычно 2)
function Bot.panel_split(lines)
  lines = lines or Bot.panel_lines()
  local left, right = {}, {}
  for i = 1, math.min(3, #lines) do left[#left + 1] = lines[i] end
  for i = 4, #lines do right[#right + 1] = lines[i] end
  return left, right
end

function Bot.panelUpdate(force)
  if not botPanel then return end
  local key = Bot.panel_key()
  if not force and key == lastPanelKey then return end
  lastPanelKey = key

  local left, right = Bot.panel_split(Bot.panel_lines())
  local textColor = Bot.panel_text_color()
  if panelLeft then panelLeft:echo(table.concat(left, "<br>"), textColor, "c") end
  if panelRight then panelRight:echo(table.concat(right, "<br>"), textColor, "c") end
  pcall(function() botPanel:echo("") end)
  botPanel:setStyleSheet(string.format([[
    background-color: %s;
    border: 0px;
    border-radius: 0px;
    padding: 0px;
    margin: 0px;
  ]], Bot.panel_color()))
end

tempTimer(1, function() Bot.panelUpdate(true) end)
