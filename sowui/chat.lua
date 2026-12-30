-- name: chat
-- group: (root)
-- order: 6
-- active: yes

-- =====================================================================
-- sowui/chat — вкладчатый чат sowui внутри секции BaseUI
-- =====================================================================
-- Заменяет EMCO/demonnic.chat: API совместим по смыслу с прежними вызовами
-- (append копирует текущую строку, cecho/echo/decho/hecho пишут текст), но
-- реализован на Geyser.MiniConsole внутри секции CHAT BaseUI.
--
-- Вкладка All («all_tab») агрегирует всё, что пишется в остальные вкладки,
-- если не передан excludeAll. Строки принимает только явная маршрутизация
-- из наших триггеров — встроенный чат-захват BaseUI отключён в compat-слое.

sowui = sowui or {}
local L = sowui.layout
local Chat = type(sowui.chat) == "table" and sowui.chat or {}

-- при перезагрузке пакета старые окна SowUI_chat_* не удаляем:
-- Chat:attach() найдёт и переиспользует их, сохраняя историю
local prevTab = Chat.currentTab
if Chat.windows and Chat.detach then pcall(Chat.detach, Chat) end

local TAB_H = 22
local TAB_GAP = 2
local TAB_BOTTOM = 4   -- запас снизу под скроллбаром

Chat.section = nil
Chat.consoles = {}
Chat.labels = {}
Chat.tabs = {}
Chat.unread = {}
Chat.currentTab = nil
Chat.previousTab = prevTab
Chat.allTab = "All"
Chat.opts = {
  timestamp = true,
  timestamp_format = "HH:mm:ss",
  font_size = 10,
  wrap_at = 200,
  scrollbar = true,
  scrollbar_width = 4,
  buffer_size = 5000,
  buffer_batch = 500,
}
Chat.pending = {}

local function contains(list, value)
  for _, item in ipairs(list or {}) do
    if item == value then return true end
  end
  return false
end

local function sanitize(name)
  local key = tostring(name):gsub("[^%w_]", "_")
  if key == "" then key = "tab" end
  return key
end

function Chat:tabKey(name)
  if not Chat.keys then Chat.keys = {} end
  if Chat.keys[name] then return Chat.keys[name] end
  local base = sanitize(name)
  local key = base
  local n = 2
  local used = {}
  for _, k in pairs(Chat.keys) do used[k] = true end
  while used[key] do
    key = base .. "_" .. n
    n = n + 1
  end
  Chat.keys[name] = key
  return key
end

function Chat:mainFont()
  local ok, font = pcall(getFont, "main")
  if ok and type(font) == "string" and font ~= "" then return font end
  return "Ubuntu Mono"
end

function Chat:mainFontSize()
  local ok, fs = pcall(getFontSize, "main")
  fs = ok and tonumber(fs) or 15
  return math.max(6, math.min(32, math.floor(fs - 1)))
end

function Chat:configure(opts)
  opts = type(opts) == "table" and opts or {}
  Chat.opts.timestamp = opts.timestamp ~= false
  Chat.opts.timestamp_format = tostring(opts.timestamp_format or "HH:mm:ss")
  Chat.opts.font = Chat:mainFont()
  Chat.opts.font_size = Chat:mainFontSize()
  opts.font = Chat.opts.font
  opts.font_size = Chat.opts.font_size
  Chat.opts.wrap_at = tonumber(opts.wrap_at) or 200
  Chat.opts.scrollbar = opts.scrollbar ~= false
  Chat.opts.scrollbar_width = tonumber(opts.scrollbar_width) or 4
  Chat.opts.buffer_size = tonumber(opts.buffer_size) or 5000
  Chat.opts.buffer_batch = tonumber(opts.buffer_batch) or 500
  Chat.allTab = tostring(opts.all_tab or "All")
  local tabs = {}
  for _, name in ipairs(type(opts.tabs) == "table" and opts.tabs or {}) do
    name = tostring(name)
    if name ~= "" and not contains(tabs, name) then tabs[#tabs + 1] = name end
  end
  if not contains(tabs, Chat.allTab) then table.insert(tabs, 1, Chat.allTab) end
  Chat.tabs = tabs
  for _, name in ipairs(tabs) do Chat.unread[name] = Chat.unread[name] or 0 end
  if (not Chat.currentTab or not contains(tabs, Chat.currentTab)) and
     Chat.previousTab and contains(tabs, Chat.previousTab) then
    Chat.currentTab = Chat.previousTab
  end
  Chat.previousTab = nil
  if not Chat.currentTab or not contains(tabs, Chat.currentTab) then
    Chat.currentTab = Chat.allTab
  end
  if Chat.section then
    Chat:attach(Chat.section, true)
  end
end

function Chat:hasTab(name)
  return contains(Chat.tabs, name)
end

local function tab_window_names(name)
  local key = Chat:tabKey(name)
  return "SowUI_chat_" .. key, "SowUI_chat_tab_" .. key
end

local function walk_find(cont, name, seen)
  if type(cont) ~= "table" or seen[cont] then return nil end
  seen[cont] = true
  local list = cont.windowList or {}
  if list[name] then return list[name] end
  for _, w in pairs(list) do
    local found = walk_find(w, name, seen)
    if found then return found end
  end
  return nil
end

local function find_existing(name)
  local found = walk_find(Geyser, name, {})
  if found then return found end
  local all = Adjustable and Adjustable.Container and Adjustable.Container.all
  if all and all[name] then return all[name] end
  return nil
end

local function collect_existing(prefix)
  local out, seen, added = {}, {}, {}
  local function walk(cont)
    if type(cont) ~= "table" or seen[cont] then return end
    seen[cont] = true
    for n, w in pairs(cont.windowList or {}) do
      local wn = type(w) == "table" and w.name or n
      if type(wn) == "string" and wn:sub(1, #prefix) == prefix and not added[w] then
        added[w] = true
        out[#out + 1] = w
      end
      walk(w)
    end
  end
  pcall(walk, Geyser)
  local all = Adjustable and Adjustable.Container and Adjustable.Container.all
  if all then
    for n, w in pairs(all) do
      if type(w) == "table" and not added[w] and type(w.name) == "string" and
         w.name:sub(1, #prefix) == prefix then
        added[w] = true
        out[#out + 1] = w
      end
    end
  end
  return out
end

local function apply_console_settings(console)
  if not console or console.deleted then return end
  pcall(function() console:setFont(Chat.opts.font) end)
  pcall(function() console:setFontSize(Chat.opts.font_size) end)
  pcall(function() console:disableCommandLine() end)
  pcall(function() console:disableHorizontalScrollBar() end)
  -- колесо мыши и история: без enableScrolling колесо не листает
  pcall(function() console:enableScrolling() end)
  if Chat.opts.scrollbar ~= false then
    pcall(function() console:enableScrollBar() end)
  else
    pcall(function() console:disableScrollBar() end)
  end
  -- у Geyser.MiniConsole:setBufferSize два аргумента; без второго
  -- setConsoleBufferSize падает и лимит истории не выставляется
  pcall(function()
    console:setBufferSize(Chat.opts.buffer_size or 5000, Chat.opts.buffer_batch or 500)
  end)
  -- авто-перенос по ширине консоли (с учётом полосы прокрутки)
  pcall(function() console:enableAutoWrap() end)
end

local function adopt_console(console)
  if not console then return end
  -- буфер и позицию прокрутки не трогаем: история сохраняется между
  -- переустановками пакета
  apply_console_settings(console)
end

local function create_console(name)
  local console = Geyser.MiniConsole:new({
    name = name,
    x = 0, y = TAB_H + TAB_GAP, width = "100%", height = "100%-" .. (TAB_H + TAB_GAP + TAB_BOTTOM),
    autoWrap = true,
    font = Chat.opts.font,
    fontSize = Chat.opts.font_size,
    wrapAt = Chat.opts.wrap_at,
    scrolling = true,
    scrollBar = Chat.opts.scrollbar ~= false,
    hidden = true,
  }, Chat.section and Chat.section.Inside)
  if not console then return nil end
  apply_console_settings(console)
  return console
end

local function scrollbar_stylesheet()
  if Chat.opts.scrollbar == false then return nil end
  if type(setProfileStyleSheet) ~= "function" then return nil end
  local names = {}
  for _, console in pairs(Chat.consoles or {}) do
    if console and console.name then names[#names + 1] = console.name end
  end
  if #names == 0 then return nil end
  table.sort(names)
  local w = math.max(4, math.min(15, tonumber(Chat.opts.scrollbar_width) or 4))
  local lineH = tonumber(Chat.opts.font_size) or 14
  do
    local ok, fw, fh = pcall(calcFontSize, names[1], true)
    if ok and tonumber(fh) and tonumber(fh) > 0 then lineH = tonumber(fh) end
  end
  local lowerH = 6 * lineH
  local profile = ""
  if type(getProfileName) == "function" then
    local ok, p = pcall(getProfileName)
    if ok and p then profile = tostring(p) end
  end
  profile = profile:gsub("\\", "\\\\"):gsub('"', '\\"')
  local blocks = {}
  for _, name in ipairs(names) do
    local id = "#" .. name
    blocks[#blocks + 1] = string.format(
      "%s QScrollBar:vertical { width: %dpx; min-width: %dpx; max-width: %dpx; background: transparent; margin: 0px; }\n" ..
      "%s QScrollBar::handle:vertical { background: rgba(150,160,171,150); border-radius: 3px; min-height: 18px; }\n" ..
      "%s QScrollBar::add-line:vertical, %s QScrollBar::sub-line:vertical { height: 0px; }\n" ..
      "%s QScrollBar::add-page:vertical, %s QScrollBar::sub-page:vertical { background: transparent; }\n" ..
      "%s QSplitter::handle { height: 0px; background: transparent; }",
      id, w, w, w, id, id, id, id, id, id)
    if profile ~= "" then
      -- нижняя панель (новые сообщения при прокрутке) фиксированной высоты,
      -- кратной строке: тогда и верх, и низ делят высоту на целые строки и
      -- текст не смещается на пиксели при появлении панели
      blocks[#blocks + 1] = string.format(
        '%s QWidget[objectName="lowerPane_%s_%s"] { min-height: %dpx; max-height: %dpx; height: %dpx; }',
        id, profile, name, lowerH, lowerH, lowerH)
    end
  end
  -- такой же тонкий скроллбар и у основного вывода (его TConsole лежит в
  -- QWidget#layer); чат-консоли уже покрыты отдельными правилами выше
  blocks[#blocks + 1] = string.format(
    "QWidget#layer QScrollBar:vertical { width: %dpx; min-width: %dpx; max-width: %dpx; background: transparent; margin: 0px; }\n" ..
    "QWidget#layer QScrollBar::handle:vertical { background: rgba(150,160,171,150); border-radius: 3px; min-height: 18px; }\n" ..
    "QWidget#layer QScrollBar::add-line:vertical, QWidget#layer QScrollBar::sub-line:vertical { height: 0px; }\n" ..
    "QWidget#layer QScrollBar::add-page:vertical, QWidget#layer QScrollBar::sub-page:vertical { background: transparent; }",
    w, w, w, w)
  return table.concat(blocks, "\n")
end

function Chat:applyScrollbarStyle(force)
  local css = scrollbar_stylesheet()
  if not css then return false end
  if not force and Chat._scrollbar_css == css then return true end
  local ok = pcall(setProfileStyleSheet, css)
  if ok then Chat._scrollbar_css = css end
  return ok
end

local function create_label(name, tabName)
  local label = Geyser.Label:new({
    name = name,
    x = 0, y = 0, width = "14%", height = TAB_H,
    font = Chat.opts.font or (L.theme(BaseUI and BaseUI.themeName or "midnight")).font,
    fontSize = 8,
    format = "c",
  }, Chat.section and Chat.section.Inside)
  if not label then return nil end
  label:setClickCallback(function() Chat:switchTab(tabName) end)
  return label
end

function Chat:relayout()
  if not Chat.section then return end
  local count = #Chat.tabs
  if count == 0 then return end
  local width = string.format("%.4f%%", 100 / count)
  local inside = Chat.section.Inside
  local insideH = inside and tonumber(inside:get_height()) or 0
  local minTop = TAB_H + 1
  local x = 0
  for _, name in ipairs(Chat.tabs) do
    local label = Chat.labels[name]
    local console = Chat.consoles[name]
    if label then
      label:move(string.format("%.4f%%", x), "0px")
      label:resize(width, TAB_H .. "px")
    end
    if console then
      local placed = false
      if insideH > minTop + TAB_BOTTOM then
        -- высота консоли кратна высоте строки шрифта: иначе при изменении
        -- зазора/высоты на 1px пропадает целая строка и текст «прыгает»
        local lineH = 0
        local ok, fw, fh = pcall(calcFontSize, console.name, true)
        if ok and tonumber(fh) and tonumber(fh) > 0 then lineH = tonumber(fh) end
        if lineH > 0 then
          local maxH = insideH - minTop - TAB_BOTTOM
          local rows = math.floor(maxH / lineH)
          local height = rows * lineH
          if height > 0 then
            local top = insideH - TAB_BOTTOM - height
            console:move("0px", top .. "px")
            console:resize("100%", height .. "px")
            placed = true
          end
        end
      end
      if not placed then
        console:move("0px", (TAB_H + TAB_GAP) .. "px")
        console:resize("100%", "100%-" .. (TAB_H + TAB_GAP + TAB_BOTTOM))
      end
    end
    x = x + 100 / count
  end
end

function Chat:refreshLabels()
  local theme = L.theme(BaseUI and BaseUI.themeName or "midnight")
  local activeCss = string.format(
    "background-color: %s; border: 1px solid %s; border-bottom: 2px solid %s; border-top-left-radius: 4px; border-top-right-radius: 4px;",
    theme.tabActive, theme.border, theme.accent)
  local inactiveCss = string.format(
    "background-color: %s; border: 1px solid %s; border-bottom: 2px solid %s; border-top-left-radius: 4px; border-top-right-radius: 4px;",
    theme.tabInactive, theme.borderSoft, theme.borderSoft)
  for _, name in ipairs(Chat.tabs) do
    local label = Chat.labels[name]
    if label then
      local active = (name == Chat.currentTab)
      local unread = Chat.unread[name] or 0
      local text = name
      if unread > 0 and not active then
        text = string.format("%s (%d)", name, math.min(unread, 99))
      end
      pcall(function() label:setStyleSheet(active and activeCss or inactiveCss) end)
      pcall(function() label:setFont(Chat.opts.font or theme.font) end)
      pcall(function() label:echo(text, active and theme.accent or theme.textDim, "c") end)
    end
  end
end

function Chat:style(theme)
  if not Chat.section then return end
  -- фон консолей держим как у основного вывода, чтобы скопированные строки
  -- с фоном не выглядели прямоугольниками
  local r, g, b, a = 0, 0, 0, 255
  pcall(function() r, g, b, a = getBackgroundColor("main") end)
  r, g, b, a = r or 0, g or 0, b or 0, a or 255
  local wantFont = Chat:mainFont()
  local wantSize = Chat:mainFontSize()
  Chat.opts.font = wantFont
  Chat.opts.font_size = wantSize
  for _, console in pairs(Chat.consoles) do
    pcall(function() setBackgroundColor(console.name, r, g, b, a) end)
    local curFont, curSize = getFont(console.name), getFontSize(console.name)
    if curFont ~= wantFont then pcall(function() console:setFont(wantFont) end) end
    if tonumber(curSize) ~= wantSize then pcall(function() console:setFontSize(wantSize) end) end
    pcall(function() console:resetAutoWrap() end)
  end
  Chat:refreshLabels()
  Chat:applyScrollbarStyle()
end

local function remove_windows()
  for _, label in pairs(Chat.labels) do
    pcall(function() label:delete() end)
  end
  for _, console in pairs(Chat.consoles) do
    pcall(function() console:delete() end)
  end
  Chat.labels, Chat.consoles = {}, {}
end

function Chat:detach(delete_windows)
  if delete_windows == true then
    remove_windows()
  else
    -- окна остаются в секции CHAT: после переустановки пакета Chat:attach
    -- найдёт их по именам и продолжит использовать с сохранением истории
    Chat.labels, Chat.consoles = {}, {}
  end
  Chat.section = nil
  Chat.pending = {}
end

local function switch_visibility()
  for name, console in pairs(Chat.consoles) do
    if name == Chat.currentTab then console:show() else console:hide() end
  end
end

local function flush_pending()
  local pending = Chat.pending
  Chat.pending = {}
  for _, entry in ipairs(pending) do
    local fn = Chat[entry.kind]
    if type(fn) == "function" then
      pcall(fn, Chat, entry.tab, entry.message, entry.excludeAll)
    end
  end
end

function Chat:attach(section, keep)
  if not section or not section.Inside then return false end
  Chat.section = section
  -- заново вычисляем стабильные имена окон для текущего набора вкладок
  Chat.keys = {}
  local desired = {}
  for _, name in ipairs(Chat.tabs) do
    local consoleName, labelName = tab_window_names(name)
    desired[consoleName] = true
    desired[labelName] = true
  end

  local old_consoles, old_labels = Chat.consoles or {}, Chat.labels or {}
  Chat.consoles, Chat.labels = {}, {}
  for _, name in ipairs(Chat.tabs) do
    local consoleName, labelName = tab_window_names(name)
    local console = find_existing(consoleName) or old_consoles[name]
    local label = find_existing(labelName) or old_labels[name]
    if console and console.deleted then console = nil end
    if label and label.deleted then label = nil end
    if console then
      if console.container ~= section.Inside then
        pcall(function() console:changeContainer(section.Inside) end)
      end
      adopt_console(console)
      Chat.consoles[name] = console
    else
      console = create_console(consoleName)
      if console then Chat.consoles[name] = console end
    end
    if label then
      if label.container ~= section.Inside then
        pcall(function() label:changeContainer(section.Inside) end)
      end
      pcall(function() label:setClickCallback(function() Chat:switchTab(name) end) end)
      Chat.labels[name] = label
    else
      label = create_label(labelName, name)
      if label then Chat.labels[name] = label end
    end
  end
  -- удаляем только лишние старые окна чата, которых нет в текущем наборе вкладок
  for _, w in ipairs(collect_existing("SowUI_chat_")) do
    local n = w.name
    if n and not desired[n] and not w.deleted then
      pcall(function() w:delete() end)
    end
  end
  Chat:relayout()
  switch_visibility()
  Chat:style()
  Chat:applyScrollbarStyle()
  flush_pending()
  if sowui.ui then sowui.ui.needRaise = true end
  return true
end

function Chat:addTab(name, position)
  name = tostring(name or "")
  if name == "" then return false end
  if Chat:hasTab(name) then return false end
  local tabs = Chat.tabs
  if position and tonumber(position) then
    table.insert(tabs, math.max(1, math.min(#tabs + 1, tonumber(position))), name)
  else
    tabs[#tabs + 1] = name
  end
  Chat.unread[name] = 0
  if Chat.section then
    local consoleName, labelName = tab_window_names(name)
    local console = create_console(consoleName)
    local label = create_label(labelName, name)
    if console then
      Chat.consoles[name] = console
      if name ~= Chat.currentTab then console:hide() end
    end
    if label then Chat.labels[name] = label end
    Chat:relayout()
    Chat:style()
    Chat:applyScrollbarStyle()
    if sowui.ui then sowui.ui.needRaise = true end
  end
  return true
end

function Chat:removeTab(name)
  if name == Chat.allTab or not Chat:hasTab(name) then return false end
  local console = Chat.consoles[name]
  local label = Chat.labels[name]
  if console then pcall(function() console:delete() end) end
  if label then pcall(function() label:delete() end) end
  Chat.consoles[name] = nil
  Chat.labels[name] = nil
  Chat.unread[name] = nil
  for i, tab in ipairs(Chat.tabs) do
    if tab == name then table.remove(Chat.tabs, i) break end
  end
  if Chat.currentTab == name then Chat.currentTab = Chat.allTab end
  if Chat.section then
    switch_visibility()
    Chat:relayout()
    Chat:style()
    Chat:applyScrollbarStyle()
  end
  return true
end

function Chat:switchTab(name)
  if not Chat:hasTab(name) then return false end
  Chat.currentTab = name
  Chat.unread[name] = 0
  switch_visibility()
  Chat:refreshLabels()
  return true
end

local function note(tabName)
  if not tabName then return end
  if not Chat:hasTab(tabName) then return end
  if tabName ~= Chat.currentTab then
    Chat.unread[tabName] = (Chat.unread[tabName] or 0) + 1
    Chat:refreshLabels()
  end
end

local function ensure_tab(tabName)
  tabName = tabName or Chat.currentTab or Chat.allTab
  if Chat:hasTab(tabName) then return tabName end
  if Chat.section then
    Chat:addTab(tabName)
    return tabName
  end
  return Chat.allTab
end

local function timestamp_text()
  if not Chat.opts.timestamp then return "" end
  local ok, stamp = pcall(getTime, true, Chat.opts.timestamp_format)
  if not ok or not stamp then return "" end
  return tostring(stamp)
end

local function timestamp_prefix()
  local text = timestamp_text()
  if text == "" then return "" end
  return "<dim_grey>" .. text .. "<reset> "
end

-- Вставить метку времени после ведущих переводов строк, чтобы она не
-- приклеивалась к концу предыдущей строки.
local function stamped(message, markup)
  local ts = markup and timestamp_prefix() or timestamp_text()
  if ts == "" then return message end
  if not markup then ts = ts .. " " end
  local lead, rest = tostring(message):match("^(%s*)(.*)$")
  if not lead then return ts .. tostring(message) end
  return lead .. ts .. rest
end

local function write_message(kind, tabName, message, excludeAll)
  tabName = ensure_tab(tabName)
  if not Chat.consoles[tabName] then
    if #Chat.pending < 400 then
      Chat.pending[#Chat.pending + 1] = {
        kind = kind, tab = tabName, message = message, excludeAll = excludeAll,
      }
    end
    return
  end
  local text = (kind == "cecho") and stamped(message, true) or stamped(message, false)
  local target = Chat.consoles[tabName]
  local all = Chat.consoles[Chat.allTab]
  local mirror = (not excludeAll) and tabName ~= Chat.allTab and all
  if kind == "append" then
    -- appendBuffer берёт скопированную текущую строку из main
    local prefix = timestamp_prefix()
    if prefix ~= "" then pcall(function() target:cecho(prefix) end) end
    pcall(function() target:appendBuffer() end)
    if mirror then
      if prefix ~= "" then pcall(function() mirror:cecho(prefix) end) end
      pcall(function() mirror:appendBuffer() end)
    end
  else
    pcall(function() target[kind](target, text) end)
    if mirror then pcall(function() mirror[kind](mirror, text) end) end
  end
  note(tabName)
  if mirror then note(Chat.allTab) end
end

function Chat:append(tabName, excludeAll)
  if not Chat.consoles[tabName] and Chat.section then
    tabName = ensure_tab(tabName)
  end
  if not Chat.consoles[tabName or ""] then return false end
  -- скопировать текущую строку один раз; appendBuffer использует буфер
  local ok = pcall(function()
    selectCurrentLine()
    copy()
    deselect()
    resetFormat()
  end)
  if ok then
    write_message("append", tabName, "", excludeAll)
    return true
  end
  return false
end

function Chat:cecho(tabName, message, excludeAll)
  write_message("cecho", tabName, message, excludeAll)
end

function Chat:echo(tabName, message, excludeAll)
  write_message("echo", tabName, message, excludeAll)
end

function Chat:decho(tabName, message, excludeAll)
  write_message("decho", tabName, message, excludeAll)
end

function Chat:hecho(tabName, message, excludeAll)
  write_message("hecho", tabName, message, excludeAll)
end

-- Совместимость с прежним чтением списка вкладок
function Chat:listTabs()
  return Chat.tabs
end

sowui.chat = Chat
return Chat
