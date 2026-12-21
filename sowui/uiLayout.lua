-- name: uiLayout
-- group: (root)
-- order: 10
-- active: yes

-- =====================================================================
-- sowui: правая колонка — плашки, EMCO-чат и mapper
-- =====================================================================
-- В пакете sowui лежат и сами панели: botPanel.lua, autoAssistLabel.lua,
-- mapperLabel.lua; этот скрипт только раскладывает их в правой колонке.
-- Закрепляет в правой части главного окна:
--   сверху — строку плашек: botPanel слева, mapperLabel и assistLabel справа;
--   ниже — существующий EMCO-чат (demonnic.container);
--   внизу — встроенный Geyser.Mapper в Adjustable.Container.
-- Ширина колонки — как у EMCO-чата (~31%), контейнеры прикреплены к правому
-- борту и заблокированы. Плашки не пересоздаются: их клики сохраняются.
-- Скрипт идемпотентен: переживает перезагрузку/переустановку пакета и ждёт
-- появления чужих объектов (EMCO-чат, плашки), не завися от порядка загрузки.

sowui = sowui or {}

local CFG = {
  chat_ratio = 0.3117, -- ширина правой колонки от ширины окна (как у EMCO-чата)
  header_top = 0,      -- без верхнего отступа у блока плашек
  header_gap = 0,      -- без отступа от блока плашек до чата
  gap = 0,             -- минимальный отступ между чатом и картой
  chat_part = 0.58,    -- доля чата в оставшейся высоте (после плашек и зазоров)
  bot_h = 40,          -- высота botPanel (под шрифт 9)
  map_w = 75, map_h = 30,
  assist_w = 60, assist_h = 30,
  panel_margin = 0,    -- без полей строки плашек внутри правой колонки
  panel_gap = 6,       -- зазор между botPanel и плашками
  labels_gap = 6,      -- зазор между mapperLabel и assistLabel
}

local function kill_handler(id)
  if type(id) == "number" and id > 0 then
    pcall(killAnonymousEventHandler, id)
  end
end

-- остановить прошлую загрузку скрипта (переустановка пакета в том же профиле)
kill_handler(sowui.resizeHandler)
sowui.resizeHandler = nil
sowui.gen = (sowui.gen or 0) + 1
local gen = sowui.gen
sowui.applying = false
-- при перезагрузке скрипта контейнер карты пересоздаём заново (с актуальной плашкой)
sowui.mapContainer, sowui.mapWidget, sowui.mapHeader = nil, nil, nil

local function warn_once(err)
  if sowui.warned then return end
  sowui.warned = true
  pcall(cecho, "\n<red>sowui: " .. tostring(err) .. "\n")
end

local function drop(w)
  if not w then return end
  pcall(function() w:hide() end)
  pcall(function() w:delete() end)
end

local function drop_map()
  local all = Adjustable and Adjustable.Container and Adjustable.Container.all or {}
  local old = all["SowMapRight"]
  if old then
    drop(old)
    if Adjustable.Container.all["SowMapRight"] == old then
      Adjustable.Container.all["SowMapRight"] = nil
    end
  else
    local w = Geyser and Geyser.windowList and Geyser.windowList["SowMapRightWidget"]
    if w then drop(w) end
  end
  sowui.mapContainer, sowui.mapWidget, sowui.mapHeader = nil, nil, nil
end

local function metrics()
  local winW, winH = getMainWindowSize()
  winW = tonumber(winW) or 1459
  winH = tonumber(winH) or 799
  local W = math.floor(winW * CFG.chat_ratio + 0.5)
  if W < 240 then W = 240 end
  if W > winW - 200 then W = math.max(240, winW - 200) end
  local headerH = CFG.header_top + CFG.bot_h + CFG.header_gap
  local rest = math.max(120, winH - headerH - CFG.gap)
  local chatH = math.floor(rest * CFG.chat_part + 0.5)
  return {
    winW = winW, winH = winH, W = W,
    headerH = headerH,
    chatY = headerH, chatH = chatH,
    mapY = headerH + chatH + CFG.gap, mapH = rest - chatH,
  }
end

local function px(v)
  return tostring(math.floor(v + 0.5)) .. "px"
end

-- поставить окно (Geyser.Label или контейнер) с отступом right_offset от правого края
local function place(w, M, right_offset, y, width, height)
  local want_x = M.winW - right_offset
  local ok = false
  pcall(function()
    local cx, cy = w:get_x(), w:get_y()
    local cw, ch = w:get_width(), w:get_height()
    local need_pos = math.abs(cx - want_x) > 0 or math.abs(cy - y) > 0
    local need_size = math.abs(cw - width) > 0 or math.abs(ch - height) > 0
    if need_pos then w:move("-" .. tostring(math.floor(right_offset + 0.5)) .. "px", px(y)) end
    if need_size then w:resize(px(width), px(height)) end
    ok = true
  end)
  return ok
end

local function get_label(name)
  return Geyser and Geyser.windowList and Geyser.windowList[name] or nil
end

-- Убрать панель ввода у EMCO-чата: скрываем её у всех вкладок и запрещаем
-- EMCO создавать её заново (новые вкладки берут флаг chat.commandLine).
local function disable_chat_commandline()
  local chat = demonnic and demonnic.chat
  if not chat then return false end
  chat.commandLine = false
  local consoles = type(chat.consoles) == "table" and chat.consoles or {}
  for _, tab in ipairs(consoles) do
    local w = chat.mc and chat.mc[tab]
    if w then
      if type(w.disableCommandLine) == "function" then
        pcall(function() w:disableCommandLine() end)
        w.commandLine = false
      elseif type(chat.disableCmdLine) == "function" then
        pcall(function() chat:disableCmdLine(tab) end)
      end
    end
  end
  return true
end

local function apply_labels(M)
  local margin = CFG.panel_margin
  local badges = CFG.map_w + CFG.labels_gap + CFG.assist_w
  -- ширину botPanel считаем как остаток колонки, чтобы все плашки влезали в строку
  local bot_w = M.W - margin * 2 - badges - CFG.panel_gap
  if bot_w < 120 then bot_w = 120 end
  local left = margin
  local smallY = CFG.header_top + math.floor((CFG.bot_h - CFG.map_h) / 2)
  local mapOff = left + bot_w + CFG.panel_gap
  local assistOff = mapOff + CFG.map_w + CFG.labels_gap

  local bot = get_label("botPanel")
  local map = get_label("mapperLabel")
  local assist = get_label("assistLabel")
  if bot then place(bot, M, M.W - left, CFG.header_top, bot_w, CFG.bot_h) end
  if map then place(map, M, M.W - mapOff, smallY, CFG.map_w, CFG.map_h) end
  if assist then place(assist, M, M.W - assistOff, smallY, CFG.assist_w, CFG.assist_h) end
  return bot ~= nil and map ~= nil and assist ~= nil
end

local function apply_chat(M)
  local c = demonnic and demonnic.container
  if not c or c.deleted then return false end
  place(c, M, M.W, M.chatY, M.W, M.chatH)
  if c.attached ~= "right" then
    pcall(function() c:attachToBorder("right") end)
  end
  pcall(function() c:lockContainer("standard") end)
  pcall(disable_chat_commandline)
  return true
end

local function ensure_map(M)
  local all = Adjustable and Adjustable.Container and Adjustable.Container.all or {}
  local c = sowui.mapContainer
  if sowui.mapWidget and sowui.mapHeader and c and all["SowMapRight"] == c and not c.deleted then
    place(c, M, M.W, M.mapY, M.W, M.mapH)
    if c.attached ~= "right" then
      pcall(function() c:attachToBorder("right") end)
    end
    pcall(function() c:lockContainer("standard") end)
    return true
  end

  -- generic_mapper инициализирует map.configs на sysLoadEvent; до этого
  -- создавать Geyser.Mapper нельзя — mapOpenEvent упадёт на map.configs == nil
  if type(map) == "table" and type(map.eventHandler) == "function" and
     map.configs == nil then
    return false
  end

  drop_map()
  if not (Adjustable and Adjustable.Container and Geyser and Geyser.Mapper) then
    return false
  end

  local ok, res = pcall(function()
    local cont = Adjustable.Container:new({
      name = "SowMapRight",
      autoSave = false,
      autoLoad = false,
      padding = 2,
      attachedMargin = 5,
      titleText = "Map",
      x = "-" .. tostring(M.W) .. "px",
      y = px(M.mapY),
      width = px(M.W),
      height = px(M.mapH),
    })
    pcall(function() cont:attachToBorder("right") end)
    pcall(function() cont:lockContainer("standard") end)
    -- плашка MAP над картой — как PhoenixMapHeader из PhoenixMUD
    local header = Geyser.Label:new({
      name = "SowMapRightHeader",
      x = 4, y = 0, width = "-8", height = 16,
      fontSize = 10, color = "#0C0907",
    }, cont)
    pcall(function() header:setBold(true) end)
    pcall(function() header:echo("MAP", "#E8842A", "b") end)
    header:setStyleSheet([[
  background-color: #0C0907;
  color: #E8842A;
  letter-spacing: 2px;
  qproperty-alignment: AlignLeft;
]])
    local pane = Geyser.Container:new({
      name = "SowMapRightPane",
      x = 4, y = 18, width = "-8", height = "-2",
    }, cont)
    local widget = Geyser.Mapper:new({
      name = "SowMapRightWidget",
      embedded = true,
      x = 0, y = 0, width = "100%", height = "100%",
    }, pane)
    pcall(function() setConfig("mapperPanelVisible", false) end)
    sowui.mapContainer, sowui.mapWidget, sowui.mapHeader = cont, widget, header
    return true
  end)
  if not ok or not res then
    if not ok then warn_once(res) end
    return false
  end
  pcall(function() sowui.mapContainer:attachToBorder("right") end)
  pcall(function() sowui.mapContainer:lockContainer("standard") end)
  return true
end

-- основной консоль занимает ширину окна минус правый борт; подгоняем перенос
-- строк под фактическое число колонок, иначе текст уходит под чат/карту
local function sync_main_wrap()
  local ok, cols = pcall(getColumnCount, "main")
  cols = tonumber(cols)
  if not ok or not cols or cols <= 0 then return end
  local wrap = math.max(40, cols - 1)
  local ok2, cur = pcall(getWindowWrap, "main")
  if not ok2 or tonumber(cur) ~= wrap then
    pcall(setWindowWrap, "main", wrap)
  end
end

local function apply_all()
  local M = metrics()
  local labelsOk = apply_labels(M)
  local chatOk = apply_chat(M)
  local mapOk = ensure_map(M)
  sync_main_wrap()
  return labelsOk and chatOk and mapOk
end

local function run_apply()
  if sowui.applying then return true end
  sowui.applying = true
  local ok, res = pcall(apply_all)
  sowui.applying = false
  if not ok then
    warn_once(res)
    return false
  end
  return res
end

local function start(attempt)
  if gen ~= sowui.gen then return end
  local ready = run_apply()
  if not ready and attempt < 240 then
    tempTimer(0.25, function()
      if gen ~= sowui.gen then return end
      start(attempt + 1)
    end)
  end
end

sowui.resizeHandler = registerAnonymousEventHandler("sysWindowResizeEvent", function()
  if gen ~= sowui.gen then return end
  run_apply()
end)

start(0)
