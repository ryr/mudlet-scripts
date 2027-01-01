-- Стенд: разбор таблицы группы sowui/group.lua и скрытие её строк из main.
-- Нужен только Lua 5.1+:
--   lua tests/groupHarness.lua

local HERE = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
local MODULE_PATH = HERE .. "/../sowui/group.lua"

local errors = 0
local function fail(msg)
  errors = errors + 1
  io.write("FAIL: ", msg, "\n")
end
local function check(cond, msg)
  if cond then io.write("ok: ", msg, "\n") else fail(msg) end
end

-- ===== заглушки Mudlet API =====
local deleted_lines = 0
local sent = {}
local timers, next_timer = {}, 1
local handlers = {}
local next_handler = 1
local sel_calls = {}
function deleteLine() deleted_lines = deleted_lines + 1 return true end
function selectSection(pos, len) sel_calls[#sel_calls + 1] = { pos = pos, len = len } return true end
function deselect() end
function getTextFormat() return { foreground = { 12, 34, 56 } } end
function send(cmd) sent[#sent + 1] = cmd end
function getConnectionInfo() return "sowmud.ru", 5555, true end
function getEpoch() return 100.0 end
function tempTimer(sec, fn, repeating)
  local id = next_timer
  next_timer = next_timer + 1
  timers[id] = { sec = sec, fn = fn, repeating = repeating }
  return id
end
function killTimer(id) timers[id] = nil end
function registerAnonymousEventHandler(ev, fn)
  local id = next_handler
  next_handler = next_handler + 1
  handlers[id] = { ev = ev, fn = fn }
  return id
end
function killAnonymousEventHandler(id) handlers[id] = nil end

sowui = {}
assert(loadfile(MODULE_PATH))()
local G = sowui.group
check(type(G) == "table", "модуль sowui.group загружен")
check(G.COMMAND == "пгр номер здор мана энер позиц рядом холд молч слеп яд бол полим прокл украс забв",
  "команда запроса длинная (пгр номер здор мана …)")

local HEADER = "   Имя              N   H      М      V    Позиция   Рядом Холд Молч Слеп Яд  Болезнь Пол Прокл Укр Забв"
local DASH = "---------------------------------------------------------------------------------------------------------"
local ROW1 = " 1 Барг             1 #####  #####  #####  Стоит       Д     Н   Н    Н    Н     Н     Н    Н    Н   Н  "
-- вторая строка: номер 17, N пустой, Рядом = Н, Холд = Д
local ROW2 = "17 Тадия              #####  #####  #####  Стоит       Н     Д   Н    Н    Н     Н     Н    Н    Н   Н  "
local PROMPT = "12348H 20279M 2311V 20.1927%X 169398C Вых:ЮЗ> "
local ECHO = PROMPT .. "пгр номер здор мана энер позиц рядом холд молч слеп яд бол полим прокл украс забв"

local function feed(line)
  return G.on_line(line)
end

-- ===== 1. заголовок / разделитель / строки прячутся, данные разбираются =====
check(G.parse_header(HEADER) ~= nil, "заголовок с N/H/М/V/Позиция распознан")
check(G.parse_header("   Имя              H      М      V    Позиция   Рядом") == nil,
  "таблица «гр» без N не распознана как наша")
check(G.parse_header("   Имя              Рядом") == nil,
  "таблица «пгруп рядом» не распознана как наша")

local d0 = deleted_lines
feed(HEADER)
feed(DASH)
feed(ROW1)
check(deleted_lines == d0 + 3, "заголовок, разделитель и строка удалены из main")
check(G.collecting == true, "блок ещё собирается до строки вне таблицы")
feed("")
feed(PROMPT)
check(deleted_lines == d0 + 5, "пустая строка и приглашение после таблицы тоже скрыты")
check(G.collecting == false and #G.rows == 1, "таблица закрыта и отрисована")
local r = G.rows[1]
check(r.n == "1" and r.name == "Барг", "N и имя разобраны: 1 Барг")
check(r.h.text == "#####" and r.m.text == "#####" and r.v.text == "#####",
  "H/M/V сохранены как #####")
check(type(r.h.colors) == "table" and #r.h.colors == 5 and r.h.colors[1].r == 12,
  "цвета символов H сохранены (selectSection + getTextFormat)")
check(r.pos == "Стоит", "позиция разобрана")
check(type(r.pos_colors) == "table" and #r.pos_colors == 5 and r.pos_colors[1].r == 12,
  "цвета позиции сохранены из строки игры")
local letters = {}
for _, ef in ipairs(r.effects) do letters[#letters + 1] = ef.letter end
check(table.concat(letters) == "РХМСЯБФПУЗ", "буквы аффектов: Р Х М С Я Б Ф П У З (Пол -> Ф)")
check(r.effects[1].on == true and r.effects[2].on == false,
  "Д/Н превращены в признак on")

-- ===== 2. N пустой / двузначный, выравнивание в 2 символа =====
check(G.format_n("") == "  " and G.format_n("1") == " 1" and G.format_n("17") == "17",
  "N выровнен в 2 символа: '  ', ' 1', '17'")
check(G.bar_pad("###") == "  " and G.bar_pad("##") == "   " and G.bar_pad("#####") == "",
  "полоски короче 5 символов дополняются пробелами слева")
local d1 = deleted_lines
feed(HEADER)
feed(DASH)
feed(ROW2)
feed(PROMPT)
feed("")
check(deleted_lines == d1 + 5, "вторая таблица с приглашением и пустой строкой тоже скрыта из main")
check(#G.rows == 1, "новая таблица заменила прошлую")
r = G.rows[1]
check(r.n == "" and r.name == "Тадия", "пустой N и имя Тадия разобраны")
check(r.effects[1].on == false and r.effects[2].on == true,
  "Рядом=Н и Холд=Д разобраны как false/true")

-- ===== 2b. строка с «*» вплотную к имени (обрыв связи) =====
local LDROW = " *Дэзжи              #####  #####  #####  Стоит       Н     Н   Н    Н    Н     Н     Н    Н    Н   Н  "
local dld = deleted_lines
feed(HEADER)
feed(DASH)
feed(LDROW)
feed(PROMPT)
check(deleted_lines == dld + 4, "строка с * у имени перехвачена и скрыта")
check(#G.rows == 1 and G.rows[1].name == "Дэзжи" and G.rows[1].ld == true,
  "имя с * разобрано: Дэзжи, признак ЛД")
check(G.rows[1].n == "" and G.rows[1].h and G.rows[1].h.text == "#####",
  "строка ЛД: N пуст, полоска H на месте")

-- ===== 3. эхо нашей команды прячется, чужие таблицы не трогаем =====
local d2 = deleted_lines
feed(ECHO)
check(deleted_lines == d2 + 1, "эхо команды пгр удалено из main")
local kept = G.on_line(" 1 Иван  1 #  ## #####  Стоит  Д Н Н Н Н Н Н Н Н Н")
check(kept == false and deleted_lines == d2 + 1, "строка вне собираемой таблицы не удаляется")

-- ===== 3b. активность аффекта: Д, таймер, число =====
check(G.effect_active("Д") == true, "эффект Д активен")
check(G.effect_active("Н") == false and G.effect_active("") == false, "Н/пусто не активны")
check(G.effect_active("0:52") == true, "таймер 0:52 считается активным аффектом")
check(G.effect_active("1:00:00") == true, "таймер 1:00:00 активен")
check(G.effect_active("0:00") == false, "нулевой таймер не активен")
check(G.effect_active("3") == true and G.effect_active("0") == false, "число: >0 активно, 0 нет")

-- ===== 4. цвета букв аффектов =====
local rr, rg, rb = G.effect_rgb("Рядом", true)
check(rr == 0 and rg == 255 and rb == 0, "Рядом=Д -> green")
rr, rg, rb = G.effect_rgb("Рядом", false)
check(rr == 255 and rg == 0 and rb == 0, "Рядом=Н -> red")
rr, rg, rb = G.effect_rgb("Холд", true)
check(rr == 255 and rg == 0 and rb == 0, "Холд=Д -> red")
rr, rg, rb = G.effect_rgb("Холд", false)
check(rr == 112 and rg == 128 and rb == 144, "Холд=Н -> slate_grey")

-- ===== 5. настройка show_mv =====
sowvar = { sowui = { group = { show_mv = false } } }
check(G.show_mv() == false, "по умолчанию M и V скрыты (show_mv=false)")
sowvar.sowui.group.show_mv = true
check(G.show_mv() == true, "show_mv=true показывает M и V")
G.set_mv(false)
check(G.show_mv() == false and sowvar.sowui.group.show_mv == false, "set_mv(false) выключает M/V")
G.toggle_mv()
check(G.show_mv() == true and sowvar.sowui.group.show_mv == true, "toggle_mv включает M/V")
sowvar.sowui.minimap = { remove_from_main = false }
sowui.minimap = { remove_from_main = false }
check(G.hide_map() == false, "по умолчанию карта в main видна")
G.toggle_hide_map()
check(G.hide_map() == true and sowvar.sowui.minimap.remove_from_main == true
  and sowui.minimap.remove_from_main == true, "toggle_hide_map скрывает карту в main")
G.toggle_hide_map()
check(G.hide_map() == false and sowvar.sowui.minimap.remove_from_main == false,
  "повторное нажатие возвращает карту в main")

-- ===== 6. автообновление: команда и интервал =====
sowvar.sowui.group.auto_refresh = true
sowvar.sowui.group.refresh_interval = 2.5
G.configure()
check(G.timer ~= nil and timers[G.timer] ~= nil and timers[G.timer].repeating == true,
  "автообновление ставит повторяющийся таймер 2.5 с")
check(#sent == 1 and sent[1] == G.COMMAND, "при подключении сразу ушла команда пгр")
G.last_request_at = 0
G.refresh(true)
check(#sent == 2, "ручное обновление отправляет команду")
G.stop()
check(G.timer == nil and G.handler == nil, "stop снимает таймер и обработчик подключения")

-- ===== 6b. многословное имя и подсчёт игроков/петов =====
local PETROW = " 1 Дух мироздания     #####  #####  #####  Стоит       Д     Н   Н    Н    Н     Н     Н    Н    Н   Н  "
local petHeader = G.parse_header(HEADER)
local petRow = G.parse_row(PETROW, petHeader, 0)
check(petRow ~= nil and petRow.name == "Дух мироздания" and petRow.n == "",
  "многословное имя в таблице разобрано целиком")
check(petRow and petRow.h and petRow.h.text == "#####" and petRow.pos == "Стоит",
  "многословное имя: H и позиция на месте")

local petList = { "носферату", "кракен", "дух мироздания", "грозовой гигант", "драколич" }
local crow = {
  { name = "Барг", effects = { { letter = "Р", on = true } } },
  { name = "Мряка", effects = { { letter = "Р", on = true } } },
  { name = "Дух мироздания", effects = { { letter = "Р", on = true } } },
  { name = "Кракен", effects = { { letter = "Р", on = true } } },
  { name = "Грозовой   гигант", effects = { { letter = "Р", on = true } } },
  { name = "носферату", effects = { { letter = "Р", on = false } } },
  { name = "Далеко", effects = { { letter = "Р", on = false } } },
  { name = "Драколич", effects = { { letter = "Р", on = true } } },
}
local pcount, petc = G.counts(crow, petList)
check(pcount == 2 and petc == 4,
  "counts: только Рядом; игроки с собой = 2, петы = 4 (включая Драколич), регистр/пробелы учтены (" ..
  tostring(pcount) .. "/" .. tostring(petc) .. ")")
local p0, pet0 = G.counts({ { name = "Далеко", effects = { { letter = "Р", on = false } } },
  { name = "носферату", effects = { { letter = "Р", on = false } } } }, petList)
check(p0 == 1 and pet0 == 0, "counts: своих рядом нет — group_count всё равно 1")

sowvar = { pet_names = petList, group_count = 99, pet_count = 99 }
G.rows = crow
G.update_counts()
check(sowvar.group_count == 2 and sowvar.pet_count == 4,
  "update_counts записывает числа в sowvar.group_count/pet_count")

-- ===== 6c. полиморф: настоящее имя, кэш в группе, жёлтый цвет =====
G.known_names = {}
local plain_rows = {
  { name = "Мряка", n = "", effects = { { name = "Рядом", letter = "Р", on = true } } },
}
G.resolve_names(plain_rows)
check(plain_rows[1].name == "Мряка" and plain_rows[1].polymorph == false,
  "полиморф: обычное имя запоминается, признак не выставлен")

local poly_rows = {
  { name = "ёжик", n = "", effects = {
      { name = "Рядом", letter = "Р", on = true },
      { name = "Полим", letter = "Ф", on = true },
    } },
}
G.resolve_names(poly_rows)
check(poly_rows[1].name == "Мряка" and poly_rows[1].polymorph == true,
  "полиморф: животное заменено настоящим именем с того же места, polymorph=true")

local poly2 = {
  { name = "лось", n = "", effects = {
      { name = "Рядом", letter = "Р", on = true },
      { name = "Полиморф", letter = "Ф", on = true },
    } },
}
G.resolve_names(poly2)
check(poly2[1].name == "Мряка" and poly2[1].polymorph == true,
  "полиморф: повторное обновление с другим животным оставляет настоящее имя")

local after_rows = {
  { name = "Мряка", n = "", effects = {
      { name = "Рядом", letter = "Р", on = true },
      { name = "Полим", letter = "Ф", on = false },
    } },
}
G.resolve_names(after_rows)
check(after_rows[1].name == "Мряка" and after_rows[1].polymorph == false,
  "полиморф: после снятия эффекта имя обычное, признак сброшен")

G.known_names = {}
local no_cache = {
  { name = "ёжик", n = "", effects = {
      { name = "Рядом", letter = "Р", on = true },
      { name = "Полим", letter = "Ф", on = true },
    } },
}
G.resolve_names(no_cache)
check(no_cache[1].name == "ёжик" and no_cache[1].polymorph == true,
  "полиморф: без кэша остаётся имя из таблицы")

local rendered = {}
decho = function(name, text) rendered[#rendered + 1] = text end
clearWindow = function() end
getFont = function() return "Ubuntu Mono" end
getFontSize = function() return 12 end
local old_console, old_rows = G.console, G.rows
G.console = { name = "SowGroupConsole", deleted = false, get_width = function() return 300 end }
G.rows = { {
  name = "Мряка", n = "", polymorph = true,
  effects = {
    { name = "Рядом", letter = "Р", on = true },
    { name = "Полим", letter = "Ф", on = true },
  },
} }
G.render()
check(rendered[#rendered] and rendered[#rendered]:find("<255,255,0>Мряка", 1, true) ~= nil,
  "полиморф: в панели имя настоящего игрока жёлтым")
G.console, G.rows = old_console, old_rows

-- ===== 7. перезагрузка модуля =====
local gen_before, rows_before = G.gen, #G.rows
assert(loadfile(MODULE_PATH))()
local G2 = sowui.group
check(G2.gen == gen_before + 1, "перезагрузка: поколение увеличено")
check(#G2.rows == rows_before and G2.collecting == false and G2.timer == nil,
  "перезагрузка: данные сохранены, транзиентное состояние сброшено")

if errors > 0 then
  io.write("FAILED: ", errors, "\n")
  os.exit(1)
end
io.write("OK\n")
