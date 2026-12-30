-- name: layout
-- group: (root)
-- order: 1
-- active: yes

-- =====================================================================
-- sowui/layout — раскладка sowui поверх mudlet-base-ui
-- =====================================================================
-- Чистые данные и математика без Mudlet API: их можно проверять отдельным
-- стендом. Настройки раскладки лежат в sowvar.sowui (только числа, строки,
-- булевы значения и таблицы — без функций).
--
-- Модель:
--   * док (right/left) прикреплён к борту главного окна;
--   * в доке сверху секция-шапка (по умолчанию badges на всю ширину);
--   * ниже — одна или несколько колонок, у каждой свой список секций;
--   * секции: chat, map, badges, minimap; vitals отключён;
--   * миникарта по умолчанию плавает и прижата к левому краю правого дока
--     (правый верхний угол основного вывода), либо встраивается колонкой.

sowui = sowui or {}
local L = type(sowui.layout) == "table" and sowui.layout or {}
sowui.layout = L

-- Палитра тем BaseUI 1.9.2. Держим копию у себя: тема BaseUI читается через
-- BaseUI.themeName, а локальная таблица theme внутри BaseUI недоступна.
L.themes = {
  midnight = {
    label = "Midnight",
    accent = "#4fc1e9", bg = "#1b1e23", panel = "#14171c",
    border = "#3a4149", borderSoft = "#2b3138",
    text = "#e8eef4", textDim = "#96a0ab", font = "Ubuntu",
    hover = "rgba(90,100,110,50%)",
    tabActive = "#2b323b", tabInactive = "#1f242a",
    console = nil,
  },
  ember = {
    label = "Ember",
    accent = "#e2703a", bg = "#191310", panel = "#0f0b09",
    border = "#4a3527", borderSoft = "#2e231b",
    text = "#ddd3c6", textDim = "#8d7f70", font = "Bitstream Vera Serif",
    hover = "rgba(226,112,58,22%)",
    tabActive = "#2a201a", tabInactive = "#17120f",
    console = { 18, 13, 11 },
  },
  hardlight = {
    label = "Hardlight",
    accent = "#8f7bff", bg = "#111420", panel = "#090b12",
    border = "#2f3559", borderSoft = "#1d2236",
    text = "#e6ebff", textDim = "#8a93b8", font = "Ubuntu Condensed",
    hover = "rgba(143,123,255,22%)",
    tabActive = "#1d2236", tabInactive = "#12151f",
    console = { 9, 11, 20 },
  },
}

function L.theme(name)
  return L.themes[name] or L.themes.midnight
end

L.sectionKeys = { "badges", "chat", "group", "map", "minimap" }
L.sectionTitles = { badges = "BADGES", chat = "CHAT", group = "GROUP", map = "MAP", minimap = "MINI MAP" }
L.allowedSections = { badges = true, chat = true, group = true, map = true, minimap = true }

local function clone(v)
  if type(v) ~= "table" then return v end
  local out = {}
  for k, value in pairs(v) do
    out[clone(k)] = clone(value)
  end
  return out
end
L.clone = clone

local function num(v, default)
  v = tonumber(v)
  if v == nil or v ~= v then return default end
  return v
end

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

local function contains(list, value)
  for _, item in ipairs(list or {}) do
    if item == value then return true end
  end
  return false
end

function L.defaults()
  return {
    version = 2,
    right_width = 0.25,
    left_width = 0.25,
    right = {
      header = { "badges" },
      columns = {
        {
          id = "main",
          width = 1,
          sections = {
            { key = "chat", weight = 0.58 },
            { key = "map", weight = 0.42 },
          },
        },
      },
    },
    left = {
      header = {},
      columns = {
        {
          id = "group",
          width = 1,
          sections = {
            { key = "group", weight = 0.65 },
            { key = "minimap", weight = 0.35 },
          },
        },
      },
    },
    minimap = {
      width = 248,
      height = 260,
      content_height = 230,
      header_height = 18,
      margin = 6,
      font_size = 13,
      remove_from_main = false,
      anchored = true,
      x = nil,
      y = nil,
    },
    badges = {
      bot_min_width = 300,
      gap = 6,
      map_width = 28,
      assist_width = 24,
      button_height = 24,
    },
    chat = {
      tabs = { "All", "Info", "City", "OOC", "Tells", "Group", "Clan" },
      all_tab = "All",
      timestamp = true,
      timestamp_format = "HH:mm:ss",
      font_size = 14,
      wrap_at = 200,
      scrollbar = true,
      scrollbar_width = 4,
      buffer_size = 5000,
      buffer_batch = 500,
    },
    group = {
      show_mv = false,
      auto_refresh = true,
      refresh_interval = 2.5,
    },
  }
end

local function normDock(dock, label, used)
  local out = { header = {}, columns = {} }
  dock = type(dock) == "table" and dock or {}
  if type(dock.header) == "table" then
    for _, key in ipairs(dock.header) do
      -- в шапке дока живёт только badges; остальные секции — в колонках
      if key == "badges" and not used[key] then
        used[key] = true
        out.header[#out.header + 1] = key
      end
    end
  end
  local seenIds = {}
  local columns = type(dock.columns) == "table" and dock.columns or {}
  for index, col in ipairs(columns) do
    if type(col) == "table" then
      local id = tostring(col.id or ("col" .. index))
      id = id:gsub("[^%w_%-]", "_")
      if id == "" then id = "col" .. index end
      local base, suffix = id, 2
      while seenIds[id] do
        id = base .. "_" .. suffix
        suffix = suffix + 1
      end
      seenIds[id] = true
      local sections, total = {}, 0
      for _, item in ipairs(type(col.sections) == "table" and col.sections or {}) do
        local key, weight
        if type(item) == "string" then
          key, weight = item, 1
        elseif type(item) == "table" then
          key, weight = item.key, num(item.weight, 1)
        end
        if L.allowedSections[key] and not used[key] and weight and weight > 0 then
          used[key] = true
          sections[#sections + 1] = { key = key, weight = weight }
          total = total + weight
        end
      end
      if #sections > 0 then
        for _, item in ipairs(sections) do
          item.weight = item.weight / total
        end
        out.columns[#out.columns + 1] = {
          id = id,
          width = math.max(0.05, num(col.width, 1)),
          sections = sections,
        }
      end
    end
  end
  local total = 0
  for _, col in ipairs(out.columns) do total = total + col.width end
  if total > 0 then
    for _, col in ipairs(out.columns) do col.width = col.width / total end
  end
  out.label = label
  return out
end

-- Привести пользовательские настройки к безопасному виду.
function L.normalize(raw)
  local d = L.defaults()
  raw = type(raw) == "table" and raw or {}
  local incomingVersion = tonumber(raw.version) or 1
  local out = clone(d)
  out.right_width = clamp(num(raw.right_width, d.right_width), 0.10, 0.70)
  out.left_width = clamp(num(raw.left_width, d.left_width), 0.10, 0.70)

  local used = {}
  -- если пользователь перенёс секцию в другую колонку/док, она уже не должна
  -- оставаться в шапке; порядок разбора: шапки, затем колонки
  local rawRight = type(raw.right) == "table" and raw.right or d.right
  local rawLeft = type(raw.left) == "table" and raw.left or d.left
  out.right = normDock(rawRight, "right", used)
  out.left = normDock(rawLeft, "left", used)

  -- group — секция левого дока по умолчанию: старые профили (без неё)
  -- получают её при загрузке; перенос пользователем сохраняется
  if not used.group then
    used.group = true
    if #out.left.columns == 0 then
      out.left.columns[1] = {
        id = "group", width = 1, sections = { { key = "group", weight = 1 } },
      }
    else
      local col = out.left.columns[1]
      col.sections[#col.sections + 1] = { key = "group", weight = 1 }
      local total = 0
      for _, item in ipairs(col.sections) do total = total + item.weight end
      if total > 0 then
        for _, item in ipairs(col.sections) do item.weight = item.weight / total end
      end
    end
  end

  -- версия 2: миникарта по умолчанию встроена в левый док под группой.
  -- Миграция только со старых настроек (version < 2): после явного
  -- «sowui minimap float» версия уже 2 и миникарта остаётся плавающей.
  if incomingVersion < 2 and not used.minimap then
    used.minimap = true
    local col
    for _, c in ipairs(out.left.columns) do
      for _, item in ipairs(c.sections) do
        if item.key == "group" then col = c break end
      end
      if col then break end
    end
    if not col then
      if #out.left.columns == 0 then
        out.left.columns[1] = { id = "minimap", width = 1, sections = {} }
      end
      col = out.left.columns[1]
    end
    col.sections[#col.sections + 1] = { key = "minimap", weight = 0.35 }
    local has_group = false
    for _, item in ipairs(col.sections) do
      if item.key == "group" then has_group = true end
    end
    if has_group and #col.sections == 2 then
      for _, item in ipairs(col.sections) do
        item.weight = (item.key == "group") and 0.65 or 0.35
      end
    else
      local total = 0
      for _, item in ipairs(col.sections) do total = total + item.weight end
      if total > 0 then
        for _, item in ipairs(col.sections) do item.weight = item.weight / total end
      end
    end
  end

  -- badges — отдельная секция-шапка по умолчанию: если её нигде нет,
  -- возвращаем в шапку правого дока; map/chat обязательны
  if not used.badges then
    table.insert(out.right.header, 1, "badges")
    used.badges = true
  end
  for _, key in ipairs({ "chat", "map" }) do
    if not used[key] then
      if #out.right.columns == 0 then
        out.right.columns[1] = {
          id = "main", width = 1, sections = {},
        }
      end
      local col = out.right.columns[1]
      local weight = (key == "chat") and 0.58 or 0.42
      col.sections[#col.sections + 1] = { key = key, weight = weight }
      used[key] = true
      local total = 0
      for _, item in ipairs(col.sections) do total = total + item.weight end
      for _, item in ipairs(col.sections) do item.weight = item.weight / total end
    end
  end

  local minRaw = type(raw.minimap) == "table" and raw.minimap or {}
  local anchored = minRaw.anchored ~= false
  local mx = tonumber(minRaw.x)
  local my = tonumber(minRaw.y)
  if mx then mx = math.floor(mx + 0.5) end
  if my then my = math.floor(my + 0.5) end
  out.minimap = {
    width = clamp(num(minRaw.width, d.minimap.width), 120, 800),
    height = clamp(num(minRaw.height, d.minimap.height), 80, 800),
    content_height = clamp(num(minRaw.content_height, d.minimap.content_height), 40, 700),
    header_height = clamp(num(minRaw.header_height, d.minimap.header_height), 12, 60),
    margin = clamp(num(minRaw.margin, d.minimap.margin), 0, 80),
    font_size = clamp(num(minRaw.font_size, d.minimap.font_size), 6, 32),
    remove_from_main = minRaw.remove_from_main == true,
    anchored = anchored,
    x = mx,
    y = my,
  }

  local badgesRaw = type(raw.badges) == "table" and raw.badges or {}
  out.badges = {
    bot_min_width = clamp(num(badgesRaw.bot_min_width, d.badges.bot_min_width), 160, 800),
    gap = clamp(num(badgesRaw.gap, d.badges.gap), 0, 40),
    map_width = clamp(num(badgesRaw.map_width, d.badges.map_width), 14, 80),
    assist_width = clamp(num(badgesRaw.assist_width, d.badges.assist_width), 14, 80),
    button_height = clamp(num(badgesRaw.button_height, d.badges.button_height), 14, 60),
  }

  local chatRaw = type(raw.chat) == "table" and raw.chat or {}
  local tabs = {}
  for _, name in ipairs(type(chatRaw.tabs) == "table" and chatRaw.tabs or d.chat.tabs) do
    name = tostring(name)
    -- миграция старого названия вкладки Local -> Info
    if name == "Local" then name = "Info" end
    if name ~= "" and not contains(tabs, name) then tabs[#tabs + 1] = name end
  end
  if #tabs == 0 then tabs = clone(d.chat.tabs) end
  local buffer_size = clamp(num(chatRaw.buffer_size, d.chat.buffer_size), 100, 100000)
  out.chat = {
    tabs = tabs,
    all_tab = tostring(chatRaw.all_tab or d.chat.all_tab),
    timestamp = chatRaw.timestamp ~= false,
    timestamp_format = tostring(chatRaw.timestamp_format or d.chat.timestamp_format),
    font_size = clamp(num(chatRaw.font_size, d.chat.font_size), 6, 24),
    wrap_at = clamp(num(chatRaw.wrap_at, d.chat.wrap_at), 40, 500),
    scrollbar = chatRaw.scrollbar ~= false,
    scrollbar_width = clamp(num(chatRaw.scrollbar_width, d.chat.scrollbar_width), 4, 15),
    buffer_size = buffer_size,
    buffer_batch = clamp(num(chatRaw.buffer_batch, d.chat.buffer_batch), 1, math.min(5000, buffer_size)),
  }

  local groupRaw = type(raw.group) == "table" and raw.group or {}
  out.group = {
    show_mv = groupRaw.show_mv == true,
    auto_refresh = groupRaw.auto_refresh ~= false,
    refresh_interval = clamp(num(groupRaw.refresh_interval, d.group.refresh_interval), 0.5, 30),
  }
  return out
end

function L.minimapDocked(settings, side, colIndex)
  local sides = {"right", "left"}
  for _, s in ipairs(sides) do
    for ci, col in ipairs(settings[s].columns or {}) do
      for _, item in ipairs(col.sections) do
        if item.key == "minimap" then
          if side and (s ~= side or ci ~= colIndex) then
            return false
          end
          return true, s, ci
        end
      end
    end
  end
  return false
end

function L.findSection(settings, key)
  for _, side in ipairs({"right", "left"}) do
    local dock = settings[side]
    for _, headerKey in ipairs(dock.header) do
      if headerKey == key then return side, "header", 0 end
    end
    for ci, col in ipairs(dock.columns) do
      for _, item in ipairs(col.sections) do
        if item.key == key then return side, "column", ci end
      end
    end
  end
  return nil
end

-- Массив пиксельных размеров по весам/долям.
function L.splitPixels(total, items, key, minSize)
  local sum = 0
  for _, item in ipairs(items) do sum = sum + (tonumber(item[key]) or 0) end
  local out = {}
  if sum <= 0 or total <= 0 then return out end
  local used = 0
  for i, item in ipairs(items) do
    local value = total * (tonumber(item[key]) or 0) / sum
    if minSize and value < minSize then value = minSize end
    if i == #items and total - used > 0 then
      value = total - used
    end
    if value < 1 then value = 1 end
    if i == #items and value < 1 then value = 1 end
    out[i] = value
    used = used + value
  end
  return out
end

function L.anchorFloatingMinimap(winW, winH, rightPx, width, height, margin)
  winW = tonumber(winW) or 0
  winH = tonumber(winH) or 0
  rightPx = tonumber(rightPx) or 0
  width = tonumber(width) or 248
  height = tonumber(height) or 252
  margin = tonumber(margin) or 6
  local x = winW - rightPx - width - margin
  if x < margin then x = margin end
  local y = margin
  if y + height > winH - margin then
    y = math.max(0, winH - height - margin)
  end
  return math.floor(x + 0.5), math.floor(y + 0.5)
end

function L.addColumn(settings, side, id)
  local dock = settings[side]
  if not dock then return false end
  id = tostring(id or "")
  if id == "" then
    local n = #dock.columns + 1
    repeat
      id = "col" .. n
      n = n + 1
    until not (function()
      for _, col in ipairs(dock.columns) do if col.id == id then return true end end
      return false
    end)()
  end
  for _, col in ipairs(dock.columns) do
    if col.id == id then return false end
  end
  dock.columns[#dock.columns + 1] = { id = id, width = 0.35, sections = {} }
  local total = 0
  for _, col in ipairs(dock.columns) do total = total + col.width end
  for _, col in ipairs(dock.columns) do col.width = col.width / total end
  return id
end

function L.removeColumn(settings, side, index)
  local dock = settings[side]
  if not dock then return false end
  local col = dock.columns[index]
  if not col or #dock.columns <= 1 then return false end
  -- если в колонке есть секции, переносим их в первую оставшуюся
  local target = dock.columns[index == 1 and 2 or 1]
  for _, item in ipairs(col.sections) do
    table.insert(target.sections, item)
  end
  table.remove(dock.columns, index)
  local total = 0
  for _, c in ipairs(dock.columns) do total = total + c.width end
  for _, c in ipairs(dock.columns) do c.width = c.width / total end
  for _, c in ipairs(dock.columns) do
    local sum = 0
    for _, item in ipairs(c.sections) do sum = sum + item.weight end
    if sum > 0 then for _, item in ipairs(c.sections) do item.weight = item.weight / sum end end
  end
  return true
end

-- Перенести колонку целиком в другой док.
function L.moveColumn(settings, fromSide, index, toSide)
  local from, to = settings[fromSide], settings[toSide]
  if not from or not to then return false end
  local col = from.columns[index]
  if not col then return false end
  table.remove(from.columns, index)
  local id = col.id
  local n = 2
  while (function()
    for _, c in ipairs(to.columns) do if c.id == id then return true end end
    return false
  end)() do
    id = col.id .. "_" .. n
    n = n + 1
  end
  col.id = id
  to.columns[#to.columns + 1] = col
  for _, side in ipairs({ fromSide, toSide }) do
    local dock = settings[side]
    local total = 0
    for _, c in ipairs(dock.columns) do total = total + c.width end
    if total > 0 then
      for _, c in ipairs(dock.columns) do c.width = c.width / total end
    end
  end
  return true
end

-- Переместить секцию в шапку или колонку дока.
function L.moveSection(settings, key, toSide, toColIndex)
  if not L.allowedSections[key] then return false end
  local fromSide, where, fromCol = L.findSection(settings, key)
  if not fromSide then return false end
  local toDock = settings[toSide]
  if not toDock then return false end
  -- забрать из старого места
  local fromDock = settings[fromSide]
  if where == "header" then
    for i, k in ipairs(fromDock.header) do
      if k == key then table.remove(fromDock.header, i) break end
    end
  else
    local col = fromDock.columns[fromCol]
    for i, item in ipairs(col.sections) do
      if item.key == key then table.remove(col.sections, i) break end
    end
    -- пустую колонку удаляем, если это не единственная
    if #col.sections == 0 and #fromDock.columns > 1 then
      table.remove(fromDock.columns, fromCol)
    end
  end
  local item = { key = key, weight = 1 }
  if toColIndex == "header" then
    table.insert(toDock.header, item.key)
  else
    local ci = tonumber(toColIndex)
    if not ci or not toDock.columns[ci] then
      if #toDock.columns == 0 then
        toDock.columns[1] = { id = "main", width = 1, sections = {} }
      end
      ci = 1
    end
    local col = toDock.columns[ci]
    table.insert(col.sections, item)
    local sum = 0
    for _, it in ipairs(col.sections) do sum = sum + it.weight end
    if sum > 0 then for _, it in ipairs(col.sections) do it.weight = it.weight / sum end end
  end
  -- нормализуем веса/ширины
  for _, side in ipairs({"right", "left"}) do
    local dock = settings[side]
    local total = 0
    for _, c in ipairs(dock.columns) do total = total + c.width end
    if total > 0 then for _, c in ipairs(dock.columns) do c.width = c.width / total end end
  end
  return true
end

return L
