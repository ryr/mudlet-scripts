-- name: uiLayout
-- group: (root)
-- order: 10
-- active: yes

-- =====================================================================
-- sowui поверх mudlet-base-ui: доки, колонки, секции, чат, карта, миникарта
-- =====================================================================
-- Исходник BaseUI не меняется. uiLayout создаёт наши секции и наполнение
-- (чат, плашки, миникарта), а baseui_compat перехватывает публичные функции
-- раскладки BaseUI. Настройки — в sowvar.sowui (только данные).
--
-- По умолчанию: правый док 25%, в нём шапка badges и колонка chat/map;
-- левый док пуст; миникарта плавает слева от правого дока у верхнего края.
-- Колонки/секции/ширины настраиваются командами `sowui ...`, разделителями
-- мыши или правкой sowvar.sowui.

sowui = sowui or {}

-- версия sowui до BaseUI оставляла анонимный обработчик sysWindowResizeEvent
-- (sowui.resizeHandler) и ссылки на свои контейнеры; после обновления пакета
-- его обработчик продолжает жить в профиле и мешает новой раскладке
if type(sowui.resizeHandler) == "number" then
  pcall(killAnonymousEventHandler, sowui.resizeHandler)
end
sowui.resizeHandler = nil
sowui.mapContainer, sowui.mapWidget, sowui.mapHeader = nil, nil, nil
sowui.minimapContainer, sowui.minimapHeader, sowui.minimapPane = nil, nil, nil
sowui.gen = nil

local L = sowui.layout
local C = sowui.baseui
local Chat = sowui.chat

-- остановить прошлую загрузку этого скрипта
if type(sowui.ui) == "table" and type(sowui.ui.cleanup) == "function" then
  pcall(sowui.ui.cleanup, sowui.ui)
end

local U = {}
sowui.ui = U
U.gen = ((U.gen or 0) + 1)
U.handlers = {}
U.timers = {}
U.sections = {}
U.sectionsByWindow = {}
U.ready = false
U.applying = false
U.warned = false
U.badgeLabels = {}
U.minimapMode = nil
U.minimapSection = nil
U.minimapFloat = nil
U.minimapPane = nil
U.minimapVisible = nil
U.minimapStage = nil

local px = function(v) return tostring(math.floor((tonumber(v) or 0) + 0.5)) .. "px" end

local function warn(msg)
  U.last_error = tostring(msg)
  if U.warned then return end
  U.warned = true
  pcall(cecho, "\n<red>sowui: " .. tostring(msg) .. "\n")
end

function U.getSettings()
  return U.settings
end

local function emit(text)
  pcall(cecho, "\n<cyan>" .. tostring(text) .. "<reset>\n")
end

local function delete_window(w)
  if not w then return end
  pcall(function() w:hide() end)
  pcall(function() w:delete() end)
end

local function delete_named(name)
  local w = Geyser and Geyser.windowList and Geyser.windowList[name]
  if w then delete_window(w) end
  local all = Adjustable and Adjustable.Container and Adjustable.Container.all
  if all and all[name] then
    local obj = all[name]
    if obj and not obj.deleted then delete_window(obj) end
    if all[name] == obj then all[name] = nil end
  end
end

local function walk_windows()
  local out, seen = {}, {}
  local function walk(cont)
    if type(cont) ~= "table" or seen[cont] then return end
    seen[cont] = true
    for name, w in pairs(cont.windowList or {}) do
      out[#out + 1] = { name = name, window = w }
      walk(w)
    end
  end
  pcall(walk, Geyser)
  local all = Adjustable and Adjustable.Container and Adjustable.Container.all
  if all then
    for name, w in pairs(all) do
      if w and not seen[w] then
        seen[w] = true
        out[#out + 1] = { name = name, window = w }
        pcall(walk, w)
      end
    end
  end
  return out
end

local function destroy_by_name(name)
  local seen = {}
  local objs = {}
  local function add(w)
    if w and type(w) == "table" and not seen[w] then
      seen[w] = true
      objs[#objs + 1] = w
    end
  end
  for _, item in ipairs(walk_windows()) do
    if item.name == name or (item.window and item.window.name == name) then
      add(item.window)
    end
  end
  add(Geyser.windowList and Geyser.windowList[name])
  local all = Adjustable and Adjustable.Container and Adjustable.Container.all
  add(all and all[name])
  for _, w in ipairs(objs) do
    pcall(function() if not w.deleted then w:hide() end end)
    pcall(function() if not w.deleted then w:delete() end end)
    pcall(function() if not w.deleted then w.deleted = true end end)
  end
  if Geyser.windowList then Geyser.windowList[name] = nil end
  if all then all[name] = nil end
end

local function delete_by_prefix(prefix)
  local seen, objs = {}, {}
  local function add(w)
    if w and type(w) == "table" and not seen[w] then
      seen[w] = true
      objs[#objs + 1] = w
    end
  end
  for _, item in ipairs(walk_windows()) do
    local n = item.name or (item.window and item.window.name)
    if type(n) == "string" and n:sub(1, #prefix) == prefix then add(item.window) end
  end
  local all = Adjustable and Adjustable.Container and Adjustable.Container.all
  if all then
    for name, w in pairs(all) do
      if type(name) == "string" and name:sub(1, #prefix) == prefix then add(w) end
    end
  end
  for _, w in ipairs(objs) do
    delete_window(w)
    if w.name and Geyser.windowList and Geyser.windowList[w.name] == w then
      Geyser.windowList[w.name] = nil
    end
    if w.name and all and all[w.name] == w then all[w.name] = nil end
  end
end

local function find_window_by_name(name)
  local all = Adjustable and Adjustable.Container and Adjustable.Container.all
  if all and all[name] then return all[name] end
  if Geyser.windowList and Geyser.windowList[name] then return Geyser.windowList[name] end
  for _, item in ipairs(walk_windows()) do
    if item.name == name or (item.window and item.window.name == name) then
      return item.window
    end
  end
  return nil
end

local function add_handler(event, fn)
  local id = registerAnonymousEventHandler(event, fn)
  U.handlers[#U.handlers + 1] = id
  return id
end

local function kill_handlers()
  for _, id in ipairs(U.handlers or {}) do pcall(killAnonymousEventHandler, id) end
  U.handlers = {}
end

local function kill_timers()
  for _, id in ipairs(U.timers or {}) do pcall(killTimer, id) end
  U.timers = {}
end

local function theme()
  return L.theme(type(BaseUI) == "table" and BaseUI.themeName or "midnight")
end

local function parse_hex(hex, alpha)
  if type(hex) ~= "string" then return 20, 23, 28, alpha or 255 end
  local r, g, b = hex:match("#(%x%x)(%x%x)(%x%x)")
  if not r then return 20, 23, 28, alpha or 255 end
  return tonumber(r, 16), tonumber(g, 16), tonumber(b, 16), alpha or 255
end

-- ------------------------------------------------------------- очистка

function U.cleanup()
  kill_handlers()
  kill_timers()
  if U.minimapTimer then pcall(killTimer, U.minimapTimer); U.minimapTimer = nil end
  if type(Chat.detach) == "function" then pcall(Chat.detach, Chat) end
  if type(sowui.group) == "table" then
    if type(sowui.group.stop) == "function" then pcall(sowui.group.stop) end
    if type(sowui.group.detach) == "function" then pcall(sowui.group.detach) end
  end
  destroy_by_name("SowUI_badges_section")
  destroy_by_name("SowUI_group_section")
  destroy_by_name("SowUI_minimap_section")
  destroy_by_name("SowGroupConsole")
  destroy_by_name("SowGroupRefresh")
  destroy_by_name("SowGroupAuto")
  destroy_by_name("SowGroupMV")
  destroy_by_name("SowGroupMap")
  destroy_by_name("SowMiniMapToggle")
  destroy_by_name("SowUILeftDock")
  destroy_by_name("SowMiniMap")
  destroy_by_name("SowMiniMapHeader")
  destroy_by_name("SowMiniMapPane")
  destroy_by_name("SowMiniMapConsole")
  destroy_by_name("SowMiniMapStage")
  -- старые контейнеры прежней версии sowui
  destroy_by_name("SowMapRight")
  destroy_by_name("SowMapRightHeader")
  destroy_by_name("SowMapRightPane")
  destroy_by_name("SowMapRightWidget")
  -- остатки EMCO/EMCOChat из прежней версии sowui
  destroy_by_name("EMCOPrebuiltChatContainer")
  if type(BaseUI) == "table" and BaseUI.sections then
    for _, key in ipairs({"badges", "group", "minimap"}) do
      local sec = BaseUI.sections[key]
      if sec and not sec.deleted then delete_window(sec) end
      BaseUI.sections[key] = nil
    end
  end
  U.handlers = {}
  U.timers = {}
  U.sections = {}
  U.sectionsByWindow = {}
  U.ready = false
  U.minimapMode = nil
  U.minimapSection = nil
  U.minimapFloat = nil
  U.minimapPane = nil
  U.minimapVisible = nil
  U.minimapStage = nil
  U.badgeLabels = {}
  U.badgesRaised = nil
end

function U.teardownUI()
  if type(Chat.detach) == "function" then pcall(Chat.detach, Chat) end
  if type(sowui.group) == "table" then
    if type(sowui.group.stop) == "function" then pcall(sowui.group.stop) end
    if type(sowui.group.detach) == "function" then pcall(sowui.group.detach) end
  end
  if type(BaseUI) == "table" and BaseUI.sections then
    for _, key in ipairs({"badges", "group", "minimap"}) do
      local sec = BaseUI.sections[key]
      if sec and not sec.deleted then delete_window(sec) end
      BaseUI.sections[key] = nil
    end
  end
  destroy_by_name("SowGroupConsole")
  destroy_by_name("SowGroupRefresh")
  destroy_by_name("SowGroupAuto")
  destroy_by_name("SowGroupMV")
  destroy_by_name("SowGroupMap")
  destroy_by_name("SowMiniMapToggle")
  destroy_by_name("SowUI_group_section")
  destroy_by_name("SowMiniMap")
  destroy_by_name("SowMiniMapPane")
  destroy_by_name("SowMiniMapConsole")
  destroy_by_name("SowMiniMapStage")
  U.sections = {}
  U.sectionsByWindow = {}
  U.ready = false
  U.minimapMode = nil
  U.minimapSection = nil
  U.minimapFloat = nil
  U.minimapPane = nil
  U.minimapVisible = nil
  U.minimapStage = nil
  U.badgesRaised = nil
end

function U.beforeUninstall()
  U.teardownUI()
end

-- ------------------------------------------------------------- настройки

local function load_settings()
  sowvar = sowvar or {}
  U.settings = L.normalize(sowvar.sowui)
  sowvar.sowui = U.settings
end

function U.persist()
  sowvar = sowvar or {}
  if U.settings then sowvar.sowui = U.settings end
end

-- ------------------------------------------------------------- секции

local ensure_badge_labels

local function make_section(key, title)
  if type(BaseUI) ~= "table" or not BaseUI.container then return nil end
  local existing = BaseUI.sections[key]
  local all = Adjustable and Adjustable.Container and Adjustable.Container.all
  if existing and existing.name == "SowUI_" .. key .. "_section" and not existing.deleted and
     (not all or all[existing.name] == existing) then
    return existing
  end
  if existing and existing.name == "BaseUI_" .. key .. "_section" then
    -- встроенную секцию не пересоздаём
    return existing
  end
  local name = "SowUI_" .. key .. "_section"
  local th = theme()
  local section = Adjustable.Container:new({
    name = name,
    x = "0%", y = "0%", width = "100%", height = "0%",
    dragOut = true,
    padding = 10,
    titleText = "&#9776; " .. (title or L.sectionTitles[key] or key),
    titleTxtColor = th.accent,
    titleFormat = "l8",
    autoLoad = false,
    autoSave = false,
  }, BaseUI.container)
  if not section then return nil end
  section.sowuiKey = key
  section.goInside = false
  local rule = Geyser.Label:new({
    name = name .. "_rule",
    x = 0, y = 19, width = "100%", height = 1,
    clickthrough = true,
  }, section)
  section.goInside = true
  section.headerRule = rule
  -- как BaseUI.trimSectionChrome: контент занимает место под заголовком
  pcall(function()
    section.Inside:move(0, 20)
    section.Inside:resize("100%", "100%-20")
  end)
  if type(section.newCustomItem) == "function" then
    section:newCustomItem("Back to the dock", function()
      if type(BaseUI) == "table" and BaseUI.dockSection then BaseUI.dockSection(key) end
    end)
  end
  C.styleSection(section, th)
  BaseUI.sections[key] = section
  U.sections[key] = section
  U.sectionsByWindow[name] = section
  return section
end

local function ensure_badges()
  local section = U.sections.badges
  local all = Adjustable and Adjustable.Container and Adjustable.Container.all
  if not section or section.deleted or (all and all[section.name] ~= section) then
    section = make_section("badges", "BADGES")
  end
  if not section then return nil end
  BaseUI.sections.badges = section
  U.sections.badges = section
  U.sectionsByWindow[section.name] = section
  ensure_badge_labels(section)
  return section
end

local function ensure_group()
  local section = U.sections.group
  local all = Adjustable and Adjustable.Container and Adjustable.Container.all
  if not section or section.deleted or (all and all[section.name] ~= section) then
    section = make_section("group", "GROUP")
  end
  if not section then return nil end
  BaseUI.sections.group = section
  U.sections.group = section
  U.sectionsByWindow[section.name] = section
  if type(sowui.group) == "table" and type(sowui.group.attach) == "function" then
    pcall(sowui.group.attach, section)
  end
  return section
end

function U.badgeLabelNames()
  return { "botPanel", "mapperLabel", "assistLabel" }
end

function U.collect_badge_labels(section)
  local labels = {}
  for _, name in ipairs(U.badgeLabelNames()) do
    local label = U.badgeLabels and U.badgeLabels[name]
    if label and label.deleted then label = nil end
    if not label then label = find_window_by_name(name) end
    if label and not label.deleted then
      labels[name] = label
      U.badgeLabels[name] = label
    end
  end
  return labels
end

ensure_badge_labels = function(section)
  if not section or not section.Inside then return end
  local labels = U.collect_badge_labels(section)
  for name, label in pairs(labels) do
    if label.container ~= section.Inside then
      pcall(function() label:changeContainer(section.Inside) end)
      U.badgesRaised = nil
    end
    U.badgeLabels[name] = label
  end
end

local function place_label(label, parent, x, y, w, h)
  if not label or not parent then return false end
  local ax = (parent:get_x() or 0) + x
  local ay = (parent:get_y() or 0) + y
  local changed = false
  if math.abs(label:get_x() - ax) > 0.6 or math.abs(label:get_y() - ay) > 0.6 then
    label:move(px(x), px(y))
    changed = true
  end
  if math.abs(label:get_width() - w) > 0.6 or math.abs(label:get_height() - h) > 0.6 then
    label:resize(px(w), px(h))
    changed = true
  end
  return changed
end

function U.badgesMetrics(insideW)
  local cfg = (U.settings and U.settings.badges) or {}
  local botMin = tonumber(cfg.bot_min_width) or 300
  local gap = tonumber(cfg.gap) or 6
  local mapW = tonumber(cfg.map_width) or 28
  local assistW = tonumber(cfg.assist_width) or 24
  local btnH = tonumber(cfg.button_height) or 24
  local labelsW = mapW + gap + assistW
  local single = (tonumber(insideW) or 0) >= botMin + gap + labelsW
  return single, botMin, gap, labelsW, mapW, assistW, btnH
end

function U.layoutHeaderSection(key, section, insideW, totalH)
  if key ~= "badges" or not section or not section.Inside then return end
  ensure_badge_labels(section)
  local labels = U.collect_badge_labels(section)
  local bot = labels.botPanel
  local mapLabel = labels.mapperLabel
  local assist = labels.assistLabel
  local parent = section.Inside
  local contentW = (parent and parent:get_width()) or insideW
  local contentH = (parent and parent:get_height()) or 68
  local _, botMin, gap, labelsW, mapW, assistW, btnH = U.badgesMetrics(insideW)
  -- фактический режим определяем по выданной высоте, чтобы не разойтись с
  -- sectionHeaderHeight на границе порога
  local single = contentH <= 45

  for _, label in pairs(labels) do
    if label.hidden then pcall(function() label:show() end) end
  end

  if single then
    -- inline-block: серый botPanel занимает остаток строки, но не меньше
    -- минимальной ширины; MAP и BOT стоят справа в той же строке
    local botW = math.max(botMin, contentW - gap - labelsW)
    if bot then place_label(bot, parent, 0, 0, botW, 40) end
    local x = botW + gap
    local y = math.max(0, math.floor((contentH - btnH) / 2 + 0.5))
    if mapLabel then place_label(mapLabel, parent, x, y, mapW, btnH) end
    if assist then place_label(assist, parent, x + mapW + gap, y, assistW, btnH) end
  else
    if bot then place_label(bot, parent, 0, 0, contentW, 40) end
    local y = math.max(42, contentH - btnH)
    local x0 = math.max(0, contentW - labelsW)
    if mapLabel then place_label(mapLabel, parent, x0, y, mapW, btnH) end
    if assist then place_label(assist, parent, x0 + mapW + gap, y, assistW, btnH) end
  end
  -- один раз выставляем z-order: родитель botPanel не должен оказаться поверх
  -- своих дочерних подписей botPanelLeft/botPanelRight
  if not U.badgesRaised then
    U.badgesRaised = true
    if bot then
      pcall(function() bot:raise() end)
      for _, child in pairs(bot.windowList or {}) do
        pcall(function() child:raise() end)
      end
    end
    if mapLabel then pcall(function() mapLabel:raise() end) end
    if assist then pcall(function() assist:raise() end) end
  end
end

function U.sectionHeaderHeight(key, insideW)
  if key == "badges" then
    local single, _, _, _, _, _, btnH = U.badgesMetrics(insideW)
    return 20 + (single and 40 or (40 + 4 + btnH))
  end
  if key == "minimap" then
    return 20 + (U.settings and U.settings.minimap.content_height or 230)
  end
  return 80
end

-- ------------------------------------------------------------- миникарта

local function delete_minimap_windows()
  destroy_by_name("SowMiniMap")
  destroy_by_name("SowMiniMapPane")
  destroy_by_name("SowMiniMapConsole")
  destroy_by_name("SowMiniMapStage")
  destroy_by_name("SowMiniMapToggle")
  U.minimapToggleButton = nil
  U.minimapFloat = nil
  U.minimapPane = nil
  U.minimapVisible = nil
  U.minimapStage = nil
  U.floatRaised = nil
  if U.minimapSection and not U.minimapSection.deleted then
    delete_window(U.minimapSection)
  end
  if type(BaseUI) == "table" and BaseUI.sections then BaseUI.sections.minimap = nil end
  U.sections.minimap = nil
  if U.minimapSection then
    U.sectionsByWindow[U.minimapSection.name] = nil
  end
  U.minimapSection = nil
end

function U.minimapFontSize()
  local ok, fs = pcall(getFontSize, "main")
  fs = ok and tonumber(fs) or 15
  return math.max(6, math.min(32, math.floor(fs - 2)))
end

function U.minimapFont()
  local ok, font = pcall(getFont, "main")
  if ok and type(font) == "string" and font ~= "" then return font end
  return "Ubuntu Mono"
end

function U.updateMinimapToggle()
  local btn = U.minimapToggleButton
  if not btn or btn.deleted then btn = find_window_by_name("SowMiniMapToggle") end
  if not btn or btn.deleted then return end
  local th = theme()
  local hidden = type(sowui.group) == "table"
    and type(sowui.group.hide_map) == "function" and sowui.group.hide_map()
  local css = string.format(
    "QLabel{ border: 1px solid %s; background-color: %s; border-radius: 4px; } QLabel::hover{ background-color: %s; }",
    hidden and th.accent or th.border, hidden and th.tabActive or th.bg, th.hover)
  pcall(function() btn:setStyleSheet(css) end)
  pcall(function() btn:echo(hidden and "Карта: скрыта" or "Карта: видна",
    hidden and th.accent or th.textDim, "c") end)
end

function U.minimapDockMinHeight()
  local fs = U.minimapFontSize()
  local lineH = fs
  if U.minimapVisible and not U.minimapVisible.deleted then
    local ok, _, fh = pcall(calcFontSize, U.minimapVisible.name, true)
    fh = ok and tonumber(fh) or nil
    if fh and fh > 0 then lineH = fh end
  end
  -- заголовок секции 20 + 15 строк карты + кнопка «Карта» 24 + запас 4
  return 20 + 15 * lineH + 28
end

local function create_minimap_content(container)
  local parent = container and (container.Inside or container)
  if not parent then return false end
  local mm = U.settings.minimap
  local fs = U.minimapFontSize()
  local mmFont = U.minimapFont()
  mm.font_size = fs
  local pane = Geyser.Container:new({
    name = "SowMiniMapPane",
    x = 0, y = 0, width = "100%", height = "100%-26",
  }, parent)
  if not pane then return false end
  local function make_console(name, hidden)
    local mc = Geyser.MiniConsole:new({
      name = name,
      x = 0, y = 0, width = "100%", height = "100%",
      fontSize = fs,
      wrapAt = 200,
      scrolling = false,
      scrollBar = false,
      color = theme().panel,
      hidden = hidden,
    }, pane)
    if not mc then error("не удалось создать MiniConsole " .. name) end
    local fontOk = false
    pcall(function() fontOk = mc:setFont(mmFont) end)
    if not fontOk then
      for _, fallback in ipairs({"Ubuntu Mono", "DejaVu Sans Mono", "Liberation Mono"}) do
        local okf, applied = pcall(function() return mc:setFont(fallback) end)
        if okf and applied then break end
      end
    end
    pcall(function() mc:setFontSize(fs) end)
    pcall(function() mc:setWrap(200) end)
    pcall(function() mc:disableScrollBar() end)
    pcall(function() mc:disableCommandLine() end)
    return mc
  end
  local visible, stage = make_console("SowMiniMapConsole", false), make_console("SowMiniMapStage", true)
  U.minimapPane, U.minimapVisible, U.minimapStage = pane, visible, stage
  local MM = sowui.minimap
  if MM and type(MM.attach) == "function" then
    MM.attach(container, nil, pane, visible, stage)
  end
  if MM then MM.remove_from_main = mm.remove_from_main == true end
  local toggle = Geyser.Label:new({
    name = "SowMiniMapToggle",
    x = 2, y = "100%-24", width = "100%-4", height = 22,
    fontSize = 9, format = "c",
  }, parent)
  if toggle then
    U.minimapToggleButton = toggle
    toggle:setClickCallback(function()
      if type(sowui.group) == "table" and type(sowui.group.toggle_hide_map) == "function" then
        sowui.group.toggle_hide_map()
      end
      U.updateMinimapToggle()
    end)
    U.updateMinimapToggle()
  end
  return true
end

function U.style_minimap_container(container, th, floating)
  if not container then return end
  th = th or theme()
  local css
  if floating then
    css = string.format(
      "background-color: %s; border: 1px solid %s; border-radius: 6px; padding-left: 2px; qproperty-alignment: 'AlignLeft | AlignTop';",
      th.bg, th.border)
  else
    css = "background-color: transparent; border: 0px; padding-left: 2px; qproperty-alignment: 'AlignLeft | AlignTop';"
  end
  local buttonCss = string.format(
    "QLabel{ border-color: %s; background-color: %s; } QLabel::hover{ background-color: %s; }",
    th.border, th.bg, th.hover)
  container.adjLabelstyle = css
  pcall(function() container.adjLabel:setStyleSheet(css) end)
  container.buttonstyle = buttonCss
  if container.exitLabel then pcall(function() container.exitLabel:setStyleSheet(buttonCss) end) end
  if container.minimizeLabel then pcall(function() container.minimizeLabel:setStyleSheet(buttonCss) end) end
  container.titleTxtColor = th.accent
  container.titleFormat = "l8"
  pcall(function() container:setTitle("&#9776; MINI MAP", th.accent, "l8") end)
  if container.headerRule then
    pcall(function() container.headerRule:setStyleSheet("background-color: " .. th.borderSoft .. "; border: 0px;") end)
  end
end

local function create_floating_minimap()
  delete_minimap_windows()
  local mm = U.settings.minimap
  local th = theme()
  local ok, cont = pcall(function()
    return Adjustable.Container:new({
      name = "SowMiniMap",
      x = "0px", y = "0px",
      width = px(mm.width), height = px(mm.height),
      padding = 10,
      titleText = "&#9776; MINI MAP",
      titleTxtColor = th.accent,
      titleFormat = "l8",
      autoLoad = false,
      autoSave = false,
    })
  end)
  if not ok or not cont then return false end
  U.minimapFloat = cont
  U.style_minimap_container(cont, th, true)
  -- Inside оставляем в штатных полях Adjustable (padding=10): по краям остаётся
  -- рамка, за которую окно можно тянуть мышкой для ресайза
  if not create_minimap_content(cont) then return false end
  return true
end

local function create_docked_minimap()
  delete_minimap_windows()
  local section = make_section("minimap", "MINI MAP")
  if not section then return false end
  U.minimapSection = section
  U.style_minimap_container(section, theme(), false)
  if not create_minimap_content(section) then return false end
  return true
end

function U.ensure_minimap_mode()
  local docked = L.minimapDocked(U.settings)
  local mode = docked and "dock" or "float"
  local adjAll = Adjustable and Adjustable.Container and Adjustable.Container.all
  local float_ok = U.minimapFloat and not U.minimapFloat.deleted and
    (not adjAll or adjAll["SowMiniMap"] == U.minimapFloat)
  local dock_ok = U.minimapSection and not U.minimapSection.deleted and
    (not adjAll or adjAll[U.minimapSection.name] == U.minimapSection)
  if U.minimapMode ~= mode or (mode == "float" and not float_ok) or
     (mode == "dock" and not dock_ok) then
    if mode == "float" then
      if not create_floating_minimap() then warn("не удалось создать плавающую миникарту") end
    else
      if not create_docked_minimap() then warn("не удалось создать секцию миникарты") end
    end
    U.minimapMode = mode
  end
  local MM = sowui.minimap
  if MM then MM.remove_from_main = U.settings.minimap.remove_from_main == true end
  if mode == "dock" and U.minimapSection and BaseUI and BaseUI.sections then
    BaseUI.sections.minimap = U.minimapSection
    U.sections.minimap = U.minimapSection
    U.sectionsByWindow[U.minimapSection.name] = U.minimapSection
  end
end

function U.syncFloatingMinimap(winW, winH, rightPx)
  if U.minimapMode ~= "float" or not U.minimapFloat or U.minimapFloat.deleted then return end
  local adjAll = Adjustable and Adjustable.Container and Adjustable.Container.all
  if adjAll and adjAll["SowMiniMap"] ~= U.minimapFloat then return end
  local mm = U.settings.minimap
  local width, height = mm.width, mm.height
  local f = U.minimapFloat
  if math.abs(f:get_width() - width) > 0.6 or math.abs(f:get_height() - height) > 0.6 then
    f:resize(px(width), px(height))
  end
  local x, y = L.anchorFloatingMinimap(winW, winH, rightPx or 0, width, height, mm.margin)
  if mm.anchored == false and tonumber(mm.x) and tonumber(mm.y) then
    x = math.max(0, math.min(math.max(0, (tonumber(winW) or 0) - width), tonumber(mm.x)))
    y = math.max(0, math.min(math.max(0, (tonumber(winH) or 0) - height), tonumber(mm.y)))
  end
  if math.abs(f:get_x() - x) > 0.6 or math.abs(f:get_y() - y) > 0.6 then
    f:move(px(x), px(y))
  end
  if f.hidden then f:show() end
  if not U.floatRaised then
    U.floatRaised = true
    pcall(function() f:raise() end)
  end
end

function U.hideFloating()
  if U.minimapFloat and not U.minimapFloat.deleted then
    pcall(function() U.minimapFloat:hide() end)
  end
end

-- ------------------------------------------------------------- секции и стиль

local function remove_vitals()
  if type(BaseUI) ~= "table" then return end
  local vitals = BaseUI.sections and BaseUI.sections.vitals
  if vitals then
    pcall(function() if type(vitals.deleteSaveFile) == "function" then vitals:deleteSaveFile() end end)
    delete_window(vitals)
    BaseUI.sections.vitals = nil
  end
  if BaseUI.gauges then
    for _, gauge in pairs(BaseUI.gauges) do
      if type(gauge) == "table" then
        delete_window(gauge.back)
        delete_window(gauge.text)
        delete_window(gauge)
      end
    end
    BaseUI.gauges = {}
  end
  BaseUI.usedGaugeSlots = 0
  BaseUI.placedGaugeSlots = 0
  U.sections.vitals = nil
end

local function replace_baseui_chat()
  if type(BaseUI) ~= "table" then return end
  pcall(disableTrigger, "Mudlet base UI chat capture")
  if BaseUI.chats then
    for _, console in pairs(BaseUI.chats) do delete_window(console) end
  end
  if BaseUI.chatTabLabels then
    for _, label in pairs(BaseUI.chatTabLabels) do delete_window(label) end
  end
  BaseUI.chats = {}
  BaseUI.chatTabLabels = {}
  BaseUI.chat = nil
  local section = BaseUI.sections and BaseUI.sections.chat
  if section and section.Inside then
    -- на случай если у секции остались чужие дети от BaseUI-чата
    local kids = {}
    for _, w in pairs(section.Inside.windowList or {}) do kids[#kids + 1] = w end
    for _, w in ipairs(kids) do
      local n = w.name or ""
      if n:match("^BaseUI_chat_") or n:match("^BaseUI_tab_") then
        delete_window(w)
      end
    end
  end
end

function U.styleAll()
  if type(BaseUI) ~= "table" then return end
  local th = theme()
  if U.sections.badges and not U.sections.badges.deleted then
    C.styleSection(U.sections.badges, th)
  end
  if U.sections.group and not U.sections.group.deleted then
    C.styleSection(U.sections.group, th)
  end
  if type(sowui.group) == "table" and type(sowui.group.style) == "function" then
    pcall(sowui.group.style, th)
  end
  if U.sections.minimap and not U.sections.minimap.deleted then
    C.styleSection(U.sections.minimap, th)
    U.style_minimap_container(U.sections.minimap, th, false)
  end
  if U.minimapFloat and not U.minimapFloat.deleted then
    U.style_minimap_container(U.minimapFloat, th, true)
  end
  if C.docks and C.docks.left and C.docks.left.container then
    C.styleDock(C.docks.left.container, th)
  end
  if Chat and type(Chat.style) == "function" then pcall(Chat.style, Chat, th) end
  if C and type(C.restyleSplitters) == "function" then pcall(C.restyleSplitters) end
  if Bot and type(Bot.panelUpdate) == "function" then pcall(Bot.panelUpdate, true) end
  local mmFs = U.minimapFontSize()
  local mmFont = U.minimapFont()
  if U.settings and U.settings.minimap and U.settings.minimap.font_size ~= mmFs then
    U.settings.minimap.font_size = mmFs
  end
  for _, name in ipairs({"SowMiniMapConsole", "SowMiniMapStage"}) do
    local w = find_window_by_name(name)
    if w then
      local r, g, b, a = parse_hex(th.panel, 255)
      pcall(function() setBackgroundColor(name, r, g, b, a) end)
      local curFont = nil
      pcall(function() curFont = getFont(name) end)
      if curFont ~= mmFont then pcall(function() w:setFont(mmFont) end) end
      local cur = nil
      pcall(function() cur = w:getFontSize() end)
      if tonumber(cur) ~= mmFs then pcall(function() w:setFontSize(mmFs) end) end
    end
  end
  U.updateMinimapToggle()
end

function U.refitSection(section)
  if not section then return false end
  for _, key in ipairs(L.sectionKeys) do
    if U.sections[key] == section or (BaseUI and BaseUI.sections and BaseUI.sections[key] == section) then
      return true
    end
  end
  return false
end

function U.columnForSection(key)
  local side, where, colIndex = L.findSection(U.settings, key)
  if not side then return nil end
  if where == "header" then return C.dockInside(side) end
  local col = U.settings[side].columns[colIndex]
  if not col then return nil end
  return C.columnTarget(side, col.id) or C.dockInside(side)
end

function U.ensure_sections()
  if type(BaseUI) ~= "table" or not BaseUI.container then return end
  U.sections.map = BaseUI.sections and BaseUI.sections.map
  U.sections.chat = BaseUI.sections and BaseUI.sections.chat
  if U.sections.map then U.sectionsByWindow[U.sections.map.name] = U.sections.map end
  if U.sections.chat then U.sectionsByWindow[U.sections.chat.name] = U.sections.chat end
  ensure_badges()
  ensure_group()
  U.ensure_minimap_mode()
end

function U.applyLayout()
  if U.applying then return end
  if type(BaseUI) ~= "table" or not BaseUI.container or not U.ready then return end
  U.applying = true
  local ok, err = pcall(function()
    U.ensure_sections()
    if C.attached then C.layout() end
  end)
  U.applying = false
  if type(sowui.group) == "table" and type(sowui.group.reflow) == "function" then
    pcall(sowui.group.reflow)
  end
  if Chat and type(Chat.relayout) == "function" then
    pcall(Chat.relayout, Chat)
  end
  local okw, w, h = pcall(getMainWindowSize)
  if okw and tonumber(w) and tonumber(h) then
    U.lastWinW, U.lastWinH = tonumber(w), tonumber(h)
  end
  if not ok then warn(err) end
end

function U.syncMainWrap()
  local ok, cols = pcall(getColumnCount, "main")
  cols = tonumber(cols)
  if not ok or not cols or cols <= 0 then return end
  -- один столбец — запас на округление ширины, ещё четыре — под вертикальный
  -- скроллбар основного вывода и его рамку, иначе текст заходит под него
  local reserved = 1
  local okb, visible = pcall(getScrollBarVisible, "main")
  if okb and visible then reserved = reserved + 5 end
  local wrap = math.max(40, cols - reserved)
  local ok2, cur = pcall(getWindowWrap, "main")
  if not ok2 or tonumber(cur) ~= wrap then
    pcall(setWindowWrap, "main", wrap)
  end
end

function U.raiseContent()
  if type(BaseUI) ~= "table" or not BaseUI.container then return end
  local c = BaseUI.container
  -- фон-заголовок дока уводим под контент, чтобы он не перехватывал мышь
  if c.adjLabel then pcall(function() c.adjLabel:raise() end) end
  for _, btn in ipairs({BaseUI.paletteButton, BaseUI.pictureButton, c.exitLabel, c.minimizeLabel}) do
    if btn and type(btn.raise) == "function" then pcall(function() btn:raise() end) end
  end
  if c.Inside and type(c.Inside.raiseAll) == "function" then
    pcall(function() c.Inside:raiseAll() end)
  end
  local l = C.docks and C.docks.left and C.docks.left.container
  if l and not l.deleted then
    if l.adjLabel then pcall(function() l.adjLabel:raise() end) end
    for _, btn in ipairs({l.exitLabel, l.minimizeLabel}) do
      if btn and type(btn.raise) == "function" then pcall(function() btn:raise() end) end
    end
    if l.Inside and type(l.Inside.raiseAll) == "function" then
      pcall(function() l.Inside:raiseAll() end)
    end
  end
  -- вытащенные наружу секции тоже поднимаем поверх
  for _, key in ipairs(L.sectionKeys) do
    local sec = U.sections[key]
    if sec and sec.draggedOut and not sec.deleted then
      pcall(function() sec:raiseAll() end)
    end
  end
end

function U.afterBuild()
  if type(BaseUI) ~= "table" or not BaseUI.container then return end
  if U.ready and U.attachedTo == BaseUI.container then
    U.applyLayout()
    return
  end
  U.attachedTo = BaseUI.container
  U.ready = true
  U.needRaise = true
  remove_vitals()
  replace_baseui_chat()
  U.sections.map = BaseUI.sections.map
  U.sections.chat = BaseUI.sections.chat
  if U.sections.map then U.sectionsByWindow[U.sections.map.name] = U.sections.map end
  if U.sections.chat then
    U.sectionsByWindow[U.sections.chat.name] = U.sections.chat
    if Chat and type(Chat.configure) == "function" then
      pcall(Chat.configure, Chat, U.settings.chat)
    end
    if Chat and type(Chat.attach) == "function" then
      pcall(Chat.attach, Chat, U.sections.chat)
    end
  end
  ensure_badges()
  U.ensure_minimap_mode()
  -- если у профиля собственный фон, BaseUI не красит его темой; один раз
  -- усыновляем текущий цвет и применяем текущую тему, дальше работает штатно
  if type(BaseUI) == "table" and type(BaseUI.consoleTintIsOurs) == "function"
     and not BaseUI.consoleTintIsOurs() then
    local r, g, b, a = getBackgroundColor("main")
    BaseUI.settings.consoleTint = { r or 0, g or 0, b or 0, a or 255 }
    if type(BaseUI.setTheme) == "function" then
      pcall(BaseUI.setTheme, BaseUI.themeName or "midnight", true)
    end
  end
  U.styleAll()
  U.applyLayout()
end

function U.beforeAttach()
  -- на случай если старые окна остались после перезагрузки
  replace_baseui_chat()
end

function U.onReposition(name, width, height, x, y)
  -- пользователь тянет за штатную рамку Adjustable.Container (заголовок дока):
  -- сохраняем новую ширину дока и сразу применяем раскладку, иначе следующий
  -- layout вернёт старую ширину и изменение «отскочит»
  if name == "BaseUI" or name == "SowUILeftDock" then
    local w = tonumber(width)
    if not w then return end
    local ok, winW = pcall(getMainWindowSize)
    winW = tonumber(winW) or 1458
    local frac = math.max(0.10, math.min(0.70, w / math.max(1, winW)))
    if name == "BaseUI" then
      U.settings.right_width = frac
    else
      U.settings.left_width = frac
    end
    U.persist()
    U.applyLayout()
    return
  end
  if name == "SowMiniMap" and U.minimapMode == "float" and U.minimapFloat then
    local w = tonumber(width) or U.minimapFloat:get_width()
    local h = tonumber(height) or U.minimapFloat:get_height()
    local mx, my = tonumber(x), tonumber(y)
    U.settings.minimap.width = math.max(120, math.min(800, math.floor((tonumber(w) or 248) + 0.5)))
    U.settings.minimap.height = math.max(80, math.min(800, math.floor((tonumber(h) or 260) + 0.5)))
    if mx and my then
      U.settings.minimap.anchored = false
      U.settings.minimap.x = math.floor(mx + 0.5)
      U.settings.minimap.y = math.floor(my + 0.5)
    end
    U.persist()
    U.applyLayout()
    return
  end
  if U.sectionsByWindow[name] then
    U.applyLayout()
  end
end

-- ------------------------------------------------------------- команды

local function remove_section_config(settings, key)
  for _, side in ipairs({"right", "left"}) do
    local dock = settings[side]
    for i = #dock.header, 1, -1 do
      if dock.header[i] == key then table.remove(dock.header, i) end
    end
    for ci = #dock.columns, 1, -1 do
      local col = dock.columns[ci]
      for i = #col.sections, 1, -1 do
        if col.sections[i].key == key then table.remove(col.sections, i) end
      end
      if #col.sections == 0 and #dock.columns > 1 then
        table.remove(dock.columns, ci)
      end
    end
    if #dock.columns == 0 and side == "right" then
      -- правый док не должен оставаться пустым: normalize вернёт chat/map
    end
  end
end

local function set_col_width(settings, side, index, percent)
  local dock = settings[side]
  local col = dock and dock.columns[index]
  if not col then return false end
  local w = math.max(10, math.min(90, tonumber(percent) or 50)) / 100
  local others = 0
  for i, c in ipairs(dock.columns) do
    if i ~= index then others = others + c.width end
  end
  if others <= 0 then
    col.width = 1
    return true
  end
  local remain = 1 - w
  col.width = w
  for i, c in ipairs(dock.columns) do
    if i ~= index then c.width = remain * c.width / others end
  end
  return true
end

function U.command(cmd, rest)
  cmd = tostring(cmd or ""):lower()
  rest = tostring(rest or ""):trim()
  if cmd == "" then
    local s = U.settings or L.normalize(nil)
    local parts = {}
    for _, side in ipairs({"right", "left"}) do
      local cols = {}
      for _, col in ipairs(s[side].columns) do
        local secs = {}
        for _, item in ipairs(col.sections) do secs[#secs + 1] = item.key end
        cols[#cols + 1] = col.id .. "[" .. table.concat(secs, ",") .. "]"
      end
      parts[#parts + 1] = string.format("%s %d%%: %s", side,
        math.floor(s[side == "right" and "right_width" or "left_width"] * 100 + 0.5),
        #s[side].columns > 0 and table.concat(cols, " | ") or "—")
    end
    emit("sowui: " .. table.concat(parts, "; ") .. "; minimap=" ..
      (L.minimapDocked(s) and "dock" or "float"))
    emit("<yellow>sowui reset<reset> | <yellow>sowui width right|left N<reset> | <yellow>sowui minimap float|anchor<reset> | " ..
      "<yellow>sowui minimap dock [right|left] [col]<reset>")
    emit("<yellow>sowui movecol right|left I left|right<reset> | <yellow>sowui move chat|map|group|badges|minimap right|left col|header<reset> | <yellow>sowui colwidth side I N<reset>")
    emit("<yellow>sowui newcol right|left section<reset> | <yellow>sowui delcol right|left I<reset> | <yellow>sowui reload<reset>")
    return
  end
  if cmd == "reset" then
    U.settings = L.normalize(L.defaults())
    U.persist()
    if Chat and type(Chat.configure) == "function" then pcall(Chat.configure, Chat, U.settings.chat) end
    if type(sowui.group) == "table" and type(sowui.group.configure) == "function" then
      pcall(sowui.group.configure, sowui.group)
    end
    U.applyLayout()
    emit("sowui: раскладка сброшена по умолчанию")
    return
  end
  if cmd == "reload" then
    local old = U.settings
    U.settings = L.normalize(sowvar and sowvar.sowui or old)
    U.persist()
    if Chat and type(Chat.configure) == "function" then pcall(Chat.configure, Chat, U.settings.chat) end
    if type(sowui.group) == "table" and type(sowui.group.configure) == "function" then
      pcall(sowui.group.configure, sowui.group)
    end
    U.applyLayout()
    emit("sowui: настройки перечитаны")
    return
  end
  if cmd == "width" then
    local side, pct = rest:match("^(%a+)%s+(%d+%.?%d*)%%?$")
    side = side and side:lower() or nil
    if not side or (side ~= "right" and side ~= "left") then
      emit("sowui width right|left N"); return
    end
    local frac = math.max(0.10, math.min(0.70, (tonumber(pct) or 25) / 100))
    U.settings[side == "right" and "right_width" or "left_width"] = frac
    U.persist()
    U.applyLayout()
    emit(string.format("sowui: ширина %s — %d%%", side, math.floor(frac * 100 + 0.5)))
    return
  end
  if cmd == "group" then
    local what, val = rest:lower():match("^(%a+)%s+(%a+)$")
    if what == "mv" then
      local on = (val == "on" or val == "1" or val == "true" or val == "вкл" or val == "да")
      if type(sowui.group) == "table" and type(sowui.group.set_mv) == "function" then
        pcall(sowui.group.set_mv, on)
      else
        U.settings.group.show_mv = on
        if type(sowvar) == "table" and type(sowvar.sowui) == "table" then
          sowvar.sowui.group = U.settings.group
        end
        U.persist()
      end
      emit("sowui: группа M/V — " .. (on and "вкл" or "выкл"))
    else
      emit("sowui group mv on|off")
    end
    return
  end
  if cmd == "minimap" then
    local action, a, b = rest:lower():match("^(%a+)%s*(%a*)%s*(%d*)$")
    if action == "float" then
      remove_section_config(U.settings, "minimap")
      U.settings = L.normalize(U.settings)
      U.settings.minimap.anchored = true
      U.persist()
      U.applyLayout()
      emit("sowui: миникарта плавает")
      return
    elseif action == "anchor" then
      U.settings.minimap.anchored = true
      U.settings.minimap.x = nil
      U.settings.minimap.y = nil
      U.persist()
      U.applyLayout()
      emit("sowui: миникарта прижата к правому доку")
      return
    elseif action == "dock" then
      local side = (a == "left") and "left" or "right"
      local colIndex = tonumber(b)
      remove_section_config(U.settings, "minimap")
      local dock = U.settings[side]
      if colIndex and dock.columns[colIndex] then
        local col = dock.columns[colIndex]
        col.sections[#col.sections + 1] = { key = "minimap", weight = 0.35 }
      else
        local id = "minimap"
        local n = 2
        local exists = true
        while exists do
          exists = false
          for _, c in ipairs(dock.columns) do
            if c.id == id then exists = true break end
          end
          if exists then id = "minimap_" .. n; n = n + 1 end
        end
        if #dock.columns == 0 then
          dock.columns[1] = {
            id = id, width = 1,
            sections = { { key = "minimap", weight = 1 } },
          }
        else
          -- встраиваем миникарту второй колонкой: при нехватке места
          -- расширяем док, чтобы мини-карта не сжалась ниже своей ширины
          local winW = 1458
          local okw, ww = pcall(getMainWindowSize)
          if okw and tonumber(ww) and tonumber(ww) > 0 then winW = tonumber(ww) end
          local widthKey = side == "right" and "right_width" or "left_width"
          local minMapW = U.settings.minimap.width
          local mainMin = 200
          local neededInner = minMapW + #dock.columns * mainMin
          local dockPx = U.settings[widthKey] * winW
          if dockPx - 20 < neededInner then
            dockPx = neededInner + 20
            U.settings[widthKey] = math.max(0.10, math.min(0.70, dockPx / winW))
          end
          local innerW = math.max(1, U.settings[widthKey] * winW - 20)
          local mapFrac = math.max(0.2, math.min(0.75, minMapW / innerW))
          local existingTotal = 0
          for _, c in ipairs(dock.columns) do existingTotal = existingTotal + c.width end
          if existingTotal <= 0 then existingTotal = #dock.columns end
          for _, c in ipairs(dock.columns) do
            c.width = (c.width / existingTotal) * (1 - mapFrac)
          end
          dock.columns[#dock.columns + 1] = {
            id = id, width = mapFrac,
            sections = { { key = "minimap", weight = 1 } },
          }
        end
      end
      U.settings = L.normalize(U.settings)
      U.persist()
      U.applyLayout()
      emit("sowui: миникарта встроена в " .. side .. " док")
      return
    else
      emit("sowui minimap float|dock [right|left] [col]")
      return
    end
  end
  if cmd == "movecol" then
    local side, idx, target = rest:lower():match("^(%a+)%s+(%d+)%s+(%a+)$")
    idx = tonumber(idx)
    if not side or not idx or not target or (target ~= "left" and target ~= "right") or target == side then
      emit("sowui movecol right|left I left|right"); return
    end
    if L.moveColumn(U.settings, side, idx, target) then
      -- если в целевом доке была только пустая заглушка, normalize упорядочит
      U.settings = L.normalize(U.settings)
      U.persist()
      U.applyLayout()
      emit("sowui: колонка перенесена")
    else
      emit("sowui: не удалось перенести колонку")
    end
    return
  end
  if cmd == "move" then
    local key, side, col = rest:lower():match("^(%a+)%s+(%a+)%s+(%w+)$")
    if not key or not side or not (side == "right" or side == "left") then
      emit("sowui move chat|map|group|badges|minimap right|left col|header"); return
    end
    local targetCol = col == "header" and "header" or tonumber(col)
    if targetCol ~= "header" and not targetCol then
      emit("sowui move ... col|header (номер колонки или header)"); return
    end
    if not L.moveSection(U.settings, key, side, targetCol) then
      emit("sowui: не удалось перенести секцию"); return
    end
    U.settings = L.normalize(U.settings)
    U.persist()
    U.applyLayout()
    emit("sowui: секция " .. key .. " перенесена")
    return
  end
  if cmd == "colwidth" then
    local side, idx, pct = rest:lower():match("^(%a+)%s+(%d+)%s+(%d+%.?%d*)%%?$")
    if not side or (side ~= "right" and side ~= "left") or not tonumber(idx) or
       not set_col_width(U.settings, side, tonumber(idx), tonumber(pct)) then
      emit("sowui colwidth right|left I N"); return
    end
    U.persist()
    U.applyLayout()
    emit("sowui: ширина колонки изменена")
    return
  end
  if cmd == "newcol" then
    local side, key = rest:lower():match("^(%a+)%s+(%a+)$")
    if not side or (side ~= "right" and side ~= "left") or not L.allowedSections[key] then
      emit("sowui newcol right|left chat|map|group|badges|minimap"); return
    end
    remove_section_config(U.settings, key)
    local dock = U.settings[side]
    local id, n, exists = key, 2, true
    while exists do
      exists = false
      for _, c in ipairs(dock.columns) do
        if c.id == id then exists = true break end
      end
      if exists then id = key .. "_" .. n; n = n + 1 end
    end
    if #dock.columns == 0 then
      dock.columns[1] = { id = id, width = 1, sections = { { key = key, weight = 1 } } }
    else
      for _, c in ipairs(dock.columns) do c.width = c.width * 0.6 end
      dock.columns[#dock.columns + 1] = {
        id = id, width = 0.4,
        sections = { { key = key, weight = 1 } },
      }
    end
    U.settings = L.normalize(U.settings)
    U.persist()
    U.applyLayout()
    emit("sowui: создана колонка " .. id .. " с секцией " .. key)
    return
  end
  if cmd == "delcol" then
    local side, idx = rest:lower():match("^(%a+)%s+(%d+)$")
    if not side or (side ~= "right" and side ~= "left") or not tonumber(idx) or
       not L.removeColumn(U.settings, side, tonumber(idx)) then
      emit("sowui delcol right|left I (в доке должна остаться хотя бы одна колонка)"); return
    end
    U.settings = L.normalize(U.settings)
    U.persist()
    U.applyLayout()
    emit("sowui: колонка удалена")
    return
  end
  emit("sowui: неизвестная команда '" .. cmd .. "' (sowui для справки)")
end

-- ------------------------------------------------------------- запуск

function U.tryAttach(attempt)
  if U.gen ~= sowui.ui.gen then return end
  if type(BaseUI) ~= "table" then
    if (attempt or 0) < 240 then
      local id
      id = tempTimer(0.25, function()
        U.timers[id] = nil
        U.tryAttach((attempt or 0) + 1)
      end)
      U.timers[id] = true
    end
    return
  end
  if U.ready and U.attachedTo == BaseUI.container and C.attached then
    U.applyLayout()
    return
  end
  local ok, err = pcall(C.install, U)
  if not ok then
    warn(err)
  end
  if not (U.ready and C.attached) and (attempt or 0) < 240 then
    -- BaseUI ещё не построил контейнер (ждёт данных) — заглянем позже
    local id
    id = tempTimer(0.5, function()
      U.timers[id] = nil
      U.tryAttach((attempt or 0) + 1)
    end)
    U.timers[id] = true
  end
end

function U.start()
  U.cleanup()
  load_settings()
  local okw, w, h = pcall(getMainWindowSize)
  if okw and tonumber(w) and tonumber(h) then
    U.lastWinW, U.lastWinH = tonumber(w), tonumber(h)
  end
  if Chat and type(Chat.configure) == "function" then
    pcall(Chat.configure, Chat, U.settings.chat)
  end
  if type(sowui.group) == "table" and type(sowui.group.configure) == "function" then
    pcall(sowui.group.configure, sowui.group)
  end
  -- до появления BaseUI прячем плашки, чтобы не висели в углу сами по себе
  if type(BaseUI) ~= "table" or not BaseUI.container then
    for _, name in ipairs(U.badgeLabelNames()) do
      local label = Geyser.windowList and Geyser.windowList[name]
      if label then pcall(function() label:hide() end) end
    end
  end
  add_handler("sysWindowResizeEvent", function()
    if not U.ready then return end
    -- setBorderRight/Left тоже поднимают sysWindowResizeEvent; при том же размере
    -- окна проверяем, не тянут ли пользователь штатную рамку дока (Adjustable)
    local ok, w, h = pcall(getMainWindowSize)
    w, h = tonumber(w), tonumber(h)
    if not (ok and w and h) then return end
    local sameWindow = (U.lastWinW == w and U.lastWinH == h)
    U.lastWinW, U.lastWinH = w, h
    if sameWindow then
      if U.applying or type(BaseUI) ~= "table" then return end
      local c = BaseUI.container
      if c and not c.hidden and not c.deleted then
        local dockW = c:get_width()
        local want = (U.settings.right_width or 0.25) * w
        if dockW and math.abs(dockW - want) > 1 then
          U.settings.right_width = math.max(0.10, math.min(0.70, dockW / math.max(1, w)))
          U.persist()
          U.applyLayout()
          return
        end
      end
      local l = C.docks.left and C.docks.left.container
      if l and not l.hidden and not l.deleted then
        local dockW = l:get_width()
        local want = (U.settings.left_width or 0.25) * w
        if dockW and math.abs(dockW - want) > 1 then
          U.settings.left_width = math.max(0.10, math.min(0.70, dockW / math.max(1, w)))
          U.persist()
          U.applyLayout()
        end
      end
      return
    end
    U.applyLayout()
  end)
  add_handler("AdjustableContainerRepositionFinish", function(_, name, width, height, x, y)
    U.onReposition(name, width, height, x, y)
  end)
  add_handler("sysLoadEvent", function()
    if U.ready then U.applyLayout() else U.tryAttach(0) end
  end)
  add_handler("sysInstallPackage", function(_, packageName)
    if packageName == "mudlet-base-ui" then
      U.teardownUI()
      if type(C.reset) == "function" then pcall(C.reset) end
      U.tryAttach(0)
    end
  end)
  add_handler("sysUninstallPackage", function(_, packageName)
    if packageName == "sowui" then
      if type(C.reset) == "function" then pcall(C.reset) end
      U.cleanup()
    end
  end)
  U.tryAttach(0)
end

U.start()
