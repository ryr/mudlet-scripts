-- Стенд: чистая логика sowui/layout.lua (настройки, колонки, секции, якорь
-- миникарты). Нужен только Lua 5.1+:
--   lua tests/sowuiLayoutHarness.lua
-- Возвращает 0 при успехе; при ошибке печатает FAIL и выходит с кодом 1.

local HERE = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
local MODULE_PATH = HERE .. "/../sowui/layout.lua"

local errors = 0
local function fail(msg)
  errors = errors + 1
  io.write("FAIL: ", msg, "\n")
end
local function check(cond, msg)
  if cond then io.write("ok: ", msg, "\n") else fail(msg) end
end

sowui = {}
assert(loadfile(MODULE_PATH))()
local L = sowui.layout
check(type(L) == "table", "модуль sowui.layout загружен")

local function contains(list, value)
  for _, item in ipairs(list or {}) do if item == value then return true end end
  return false
end

-- 1. дефолты: правый док 25%, badges в шапке, chat/map в одной колонке,
-- в левом доке — группа, миникарта плавает
local s = L.normalize(nil)
check(math.abs(s.right_width - 0.25) < 1e-9, "дефолт: правая колонка 25%")
check(math.abs(s.left_width - 0.25) < 1e-9, "дефолт: ширина левого дока 25%")
check(s.right.header[1] == "badges" and #s.right.header == 1, "дефолт: badges в шапке правого дока")
check(#s.right.columns == 1 and s.right.columns[1].id == "main", "дефолт: одна колонка main")
check(#s.right.columns[1].sections == 2 and
  s.right.columns[1].sections[1].key == "chat" and
  s.right.columns[1].sections[2].key == "map", "дефолт: chat и map в колонке")
check(#s.left.columns == 1 and #s.left.header == 0 and
  s.left.columns[1].id == "group" and
  #s.left.columns[1].sections == 2 and
  s.left.columns[1].sections[1].key == "group" and
  s.left.columns[1].sections[2].key == "minimap",
  "дефолт: в левом доке group, под ней minimap")
check(s.group.show_mv == false and s.group.auto_refresh == true and
  math.abs(s.group.refresh_interval - 2.5) < 1e-9,
  "дефолт: group.show_mv=false, auto_refresh=true, interval=2.5")
check(L.minimapDocked(s) and L.minimapDocked(s, "left", 1),
  "дефолт: миникарта встроена в левый док")
check(s.chat.tabs[1] == "All" and contains(s.chat.tabs, "Clan") and contains(s.chat.tabs, "OOC"),
  "дефолт: вкладки чата")
check(s.minimap.remove_from_main == false, "дефолт: миникарта не удаляет строки из main")
check(s.minimap.anchored == true, "дефолт: миникарта прижата к правому доку")
check(contains(s.chat.tabs, "Info") and not contains(s.chat.tabs, "Local"), "дефолт: вкладка Info вместо Local")
check(s.chat.scrollbar == true and s.chat.scrollbar_width == 4 and
  s.chat.buffer_size == 5000 and s.chat.buffer_batch == 500,
  "дефолт: чат со скроллбаром 4px, буфер 5000/500")
check(s.badges.bot_min_width == 300 and s.badges.gap == 6, "дефолт: badges bot_min_width=300 gap=6")

-- 2. якорь плавающей миникарты слева от правого дока
local x, y = L.anchorFloatingMinimap(1458, 803, 365, 248, 252, 6)
check(x == 839 and y == 6, "якорь миникарты: слева от правого дока (839,6)")
x, y = L.anchorFloatingMinimap(1458, 803, 0, 248, 252, 6)
check(x == 1204 and y == 6, "якорь миникарты: без дока — у правого края")

-- 3. нормализация: неизвестные/дубли/устаревшие секции и граничные ширины
local raw = {
  right_width = 2, left_width = 0,
  right = {
    header = { "badges", "badges", "vitals", "map" },
    columns = {
      { id = "main", width = 1, sections = { { key = "chat", weight = 1 }, { key = "vitals" } } },
      { id = "extra", width = 1, sections = { { key = "map", weight = 1 }, { key = "minimap", weight = 1 } } },
    },
  },
  left = { header = {}, columns = {} },
  minimap = { width = 1, height = 9999, font_size = 100 },
  chat = { tabs = { "All", "All", "" } },
}
local n = L.normalize(raw)
check(n.right_width == 0.70 and n.left_width == 0.10, "normalize: ширины зажаты в 10..70%")
check(#n.right.header == 1 and n.right.header[1] == "badges", "normalize: дубли/лишние убраны из шапки")
check(#n.right.columns == 2 and n.right.columns[2].sections[1].key == "map" and
  n.right.columns[2].sections[2].key == "minimap", "normalize: map и minimap в колонке extra")
check(math.abs(n.right.columns[1].width + n.right.columns[2].width - 1) < 1e-9,
  "normalize: ширины колонок в сумме 100%")
check(contains(n.chat.tabs, "All") and #n.chat.tabs >= 1, "normalize: вкладки очищены")
check(L.minimapDocked(n), "normalize: миникарта распознана как встроенная")
check(#n.left.columns == 1 and n.left.columns[1].sections[1].key == "group",
  "normalize: старый профиль без group получает секцию в левом доке")
local ccfg = L.normalize({ chat = { scrollbar = false, scrollbar_width = 99, buffer_size = 50, buffer_batch = 9999 } })
check(ccfg.chat.scrollbar == false and ccfg.chat.scrollbar_width == 15 and
  ccfg.chat.buffer_size == 100 and ccfg.chat.buffer_batch == 100,
  "normalize: настройки скролла/буфера чата читаются и зажимаются")
local gcfg = L.normalize({ group = { show_mv = true, auto_refresh = false, refresh_interval = 100 } })
check(gcfg.group.show_mv == true and gcfg.group.auto_refresh == false and
  gcfg.group.refresh_interval == 30, "normalize: настройки group читаются и зажимаются")
local old = L.normalize({
  version = 1,
  left = { columns = { { id = "group", width = 1, sections = { { key = "group", weight = 1 } } } } },
  minimap = { anchored = true },
})
check(#old.left.columns == 1 and #old.left.columns[1].sections == 2 and
  old.left.columns[1].sections[1].key == "group" and
  old.left.columns[1].sections[2].key == "minimap" and
  old.version == 2, "normalize: миграция v1 — minimap под group в левом доке")
local floatv2 = L.normalize({ version = 2, left = { columns = {
  { id = "group", width = 1, sections = { { key = "group", weight = 1 } } } } } })
check(not L.minimapDocked(floatv2), "normalize: v2 без minimap остаётся плавающей")
local free = L.normalize({ version = 2, minimap = { anchored = false, x = "123.4", y = "56.7", width = 300, height = 280 } })
check(free.minimap.anchored == false and free.minimap.x == 123 and free.minimap.y == 57,
  "normalize: свободная позиция миникарты сохраняется")

-- 4. перенос колонки в левый док и обратно
local m = L.normalize(nil)
m.left.columns[1].sections = { { key = "group", weight = 1 } }
m.right.columns[2] = { id = "minimap", width = 0.4, sections = { { key = "minimap", weight = 1 } } }
local total = 0
for _, c in ipairs(m.right.columns) do total = total + c.width end
for _, c in ipairs(m.right.columns) do c.width = c.width / total end
check(L.moveColumn(m, "right", 2, "left"), "moveColumn: колонка перенесена влево")
check(#m.left.columns == 2 and m.left.columns[2].sections[1].key == "minimap" and
  m.left.columns[1].sections[1].key == "group", "moveColumn: в левом доке minimap и group")
check(#m.right.columns == 1, "moveColumn: в правом доке осталась одна колонка")
check(L.moveColumn(m, "left", 2, "right"), "moveColumn: колонка возвращена вправо")
check(#m.left.columns == 1 and #m.right.columns == 2, "moveColumn: итог обратного переноса")

-- 5. перенос секции в шапку/колонку/левый док
local mv = L.normalize(nil)
check(L.moveSection(mv, "badges", "left", 1), "moveSection: badges перенесены в левый док")
check(#mv.right.header == 0 and #mv.left.columns == 1 and
  mv.left.columns[1].sections[1].key == "group" and
  mv.left.columns[1].sections[2].key == "minimap" and
  mv.left.columns[1].sections[3].key == "badges",
  "moveSection: badges в левой колонке рядом с group и minimap")
mv = L.normalize(mv)
check(#mv.left.columns == 1 and mv.left.columns[1].sections[1].key == "group" and
  mv.left.columns[1].sections[2].key == "minimap" and
  mv.left.columns[1].sections[3].key == "badges", "moveSection: normalize сохранил перенос")
check(L.moveSection(mv, "badges", "right", "header"), "moveSection: badges возвращены в шапку")
mv = L.normalize(mv)
check(mv.right.header[1] == "badges", "moveSection: normalize вернул badges в шапку")

-- 6. splitPixels: доли и сумма
local px = L.splitPixels(400, { { weight = 0.6 }, { weight = 0.4 } }, "weight")
check(#px == 2 and math.abs(px[1] - 240) < 1e-6 and math.abs(px[2] - 160) < 1e-6,
  "splitPixels: веса 60/40 от 400")

-- 7. темы
local migrated = L.normalize({ chat = { tabs = { "All", "Local", "Local", "Info", "OOC" } } })
check(migrated.chat.tabs[2] == "Info" and not contains(migrated.chat.tabs, "Local"),
  "normalize: Local мигрирует в Info без дублей")
check(L.theme("midnight").accent == "#4fc1e9", "тема midnight доступна")
check(L.theme("unknown").accent == "#4fc1e9", "неизвестная тема падает на midnight")

if errors > 0 then
  io.write("FAILED: ", errors, "\n")
  os.exit(1)
end
io.write("OK\n")
