-- Стенд: заглушки Mudlet API + прогон scripts/affects.lua.
-- Нужен только Lua 5.1+ (проверяются расшифровка, сравнение снимков и формат
-- сообщений, а не Mudlet):
--   lua tests/affectsHarness.lua
-- Возвращает 0 при успехе; при ошибке печатает FAIL и выходит с кодом 1.

local HERE = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
local BODY_PATH = HERE .. "/../scripts/affects.lua"

local errors = 0
local output, handlers, next_handler = {}, {}, 1
local killed = {}
local console = {}

local function fail(msg)
  errors = errors + 1
  io.write("FAIL: ", msg, "\n")
end
local function check(cond, msg)
  if cond then io.write("ok: ", msg, "\n") else fail(msg) end
end

sow = {}
function sow.module(name)
  sow[name] = sow[name] or {}
  return sow[name]
end

msdp = {
  AFFECTS = { ["якеонрю"] = { VAL = "-1", TIME = "0" } },
  LAG = "0",
}

function registerAnonymousEventHandler(event, fn)
  local id = next_handler
  next_handler = next_handler + 1
  handlers[id] = { event = event, fn = fn }
  return id
end
function killAnonymousEventHandler(id)
  killed[#killed + 1] = id
  handlers[id] = nil
end

function echo(text)
  console[#console + 1] = tostring(text)
end

sowui = {
  chat = {
    cecho = function(self, tab, line)
      output[#output + 1] = { tab = tab, line = line }
    end,
  },
}

local function load_affects()
  local chunk, err = loadfile(BODY_PATH)
  if not chunk then error("не смог загрузить " .. BODY_PATH .. ": " .. tostring(err)) end
  chunk()
  return sow.Affects
end

local function fire(event)
  event = event or "msdp.AFFECTS"
  local found
  for _, h in pairs(handlers) do
    if h.event == event then found = h break end
  end
  if not found then error("обработчик " .. tostring(event) .. " не зарегистрирован") end
  found.fn()
end

local function reset_output()
  output = {}
  killed = {}
end

local A = load_affects()

-- ===== 1. расшифровка известных названий =====
local known = {
  ["акюцнякнбкемхе"] = "благословление",
  ["бмхлюрекэмнярэ"] = "внимательность",
  ["всбярбнбюрэ_фхгмэ"] = "чувствовать_жизнь",
  ["гюыхрю"] = "защита",
  ["гюыхрю_нр_гелкх"] = "защита_от_земли",
  ["гюыхрю_нр_пюгслю"] = "защита_от_разума",
  ["гюыхрю_нр_юярпюкю"] = "защита_от_астрала",
  ["гюыхрю_нр_ялепрх"] = "защита_от_смерти",
  ["кедъмюъ_апнмъ"] = "ледяная_броня",
  ["мебхдхлнярэ"] = "невидимость",
  ["нйняремемхе"] = "окостенение",
  ["нцмеммши_ыхр"] = "огненный_щит",
  ["онкер"] = "полет",
  ["сбекхвемхе"] = "увеличение",
  ["сяйнпемхе"] = "ускорение",
  ["ыхр_люмш"] = "щит_маны",
  ["яхкю"] = "сила",
}
for cipher, plain in pairs(known) do
  check(A.decode(cipher) == plain, "расшифровка: " .. cipher .. " -> " .. plain)
end

-- ===== 2. неизвестные буквы =====
check(A.decode("юж") == "аЖ", "частичная расшифровка: известная строчная, неизвестная капсом")
check(A.decode("жж") == "ЖЖ", "нет известных букв: имя остаётся как есть капсом")
check(A.decode("якеонрю") == "слепота", "живой пример: якеонрю -> слепота")

-- ===== 3. стартовый снимок не печатает текущие аффекты =====
reset_output()
check(#output == 0, "загрузка: текущие аффекты не выводятся")

-- ===== 4. новое событие без изменений молчит =====
fire()
check(#output == 0, "без изменений: тишина")

-- ===== 5. добавление аффекта =====
msdp.AFFECTS = {
  ["якеонрю"] = { VAL = "-1", TIME = "0" },  -- без изменений
  ["гюыхрю"] = { VAL = "2", TIME = "0" },
}
reset_output()
fire()
check(#output == 1, "добавление: одна строка")
check(output[1] and output[1].tab == "OOC", "добавление: вкладка OOC")
check(output[1] and output[1].line ==
  "<magenta>[Аффекты] <white>защита<reset> [<gold>2<reset>]: 0\n",
  "добавление: точный формат и цвета")

-- ===== 6. изменение VAL/TIME =====
msdp.AFFECTS["гюыхрю"] = { VAL = "2", TIME = "6050" }
reset_output()
fire()
check(#output == 1 and output[1].line ==
  "<magenta>[Аффекты] <white>защита<reset> [<gold>2<reset>]: 10:05\n",
  "изменение: VAL и TIME в строке (TIME в мин:сек)")

-- ===== 7. настоящее снятие: VAL = -1 =====
msdp.AFFECTS["гюыхрю"] = { VAL = "-1", TIME = "6050" }
reset_output()
fire()
check(#output == 1 and output[1].line ==
  "<magenta>[Аффекты] <white>защита<reset> <slate_grey>(снято)<reset>\n",
  "VAL=-1: (снято) серым, без VAL и TIME")

-- ===== 8. пропажа из списка AFFECTS — не снятие =====
reset_output()
msdp.AFFECTS["гюыхрю"] = nil
fire()
check(#output == 0, "запись убрана из AFFECTS: не логируется")

-- активный аффект тоже просто убрали из списка — молчим
msdp.AFFECTS["гюыхрю"] = { VAL = "2", TIME = "100" }
fire()
reset_output()
msdp.AFFECTS["гюыхрю"] = nil
fire()
check(#output == 0, "активный аффект убран из AFFECTS: не логируется")

-- ===== 8b. фильтр аффектов: не выводим в чат =====
msdp.AFFECTS["нлнкнфемхе"] = { VAL = "3", TIME = "100" }
msdp.AFFECTS["янопнрхбкъелнярэ_бнгдсус"] = { VAL = "2", TIME = "200" }
msdp.AFFECTS["янопнрхбкъелнярэ_гелке"] = { VAL = "2", TIME = "300" }
reset_output()
fire()
check(#output == 0, "фильтр: три скрытых аффекта не выводятся")
check(A.filtered("нлнкнфемхе") and A.filtered("янопнрхбкъелнярэ_бнгдсус") and
  A.filtered("янопнрхбкъелнярэ_гелке"),
  "фильтр: имена распознаны")
check(A.filtered("гюыхрю") == false, "фильтр: обычный аффект не скрыт")

msdp.AFFECTS["гюыхрю"] = { VAL = "2", TIME = "100" }
reset_output()
fire()
check(#output == 1 and output[1].line:find("защита", 1, true),
  "фильтр: обычный аффект выводится")

msdp.AFFECTS["нлнкнфемхе"] = { VAL = "-1", TIME = "0" }
reset_output()
fire()
check(#output == 0, "фильтр: снятие скрытого аффекта тоже не выводится")

local filtered_list = A.format_list(msdp.AFFECTS)
check(filtered_list:find("омоложение", 1, true) and
  filtered_list:find("сопротивляемость_воздуху", 1, true) and
  filtered_list:find("сопротивляемость_земле", 1, true),
  "фильтр: ааф показывает скрытые аффекты")

-- ===== 9. несколько изменений сортируются по расшифрованному имени =====
msdp.AFFECTS = {
  ["якеонрю"] = { VAL = "-1", TIME = "0" },  -- без изменений
  ["онкер"] = { VAL = "2", TIME = "0" },
  ["яхкю"] = { VAL = "1", TIME = "0" },
  ["гюыхрю"] = { VAL = "1", TIME = "0" },
}
reset_output()
fire()
check(#output == 3, "несколько изменений: три строки")
check(output[1] and output[1].line:find("защита", 1, true) and
  output[2] and output[2].line:find("полет", 1, true) and
  output[3] and output[3].line:find("сила", 1, true),
  "несколько изменений: порядок по расшифрованным именам")

-- ===== 9. скалярные msdp.LAG и msdp.HOLD =====
reset_output()
fire("msdp.LAG")
check(#output == 0, "LAG без изменений: тишина")

msdp.LAG = "1"
reset_output()
fire("msdp.LAG")
check(#output == 1 and output[1].tab == "OOC" and output[1].line ==
  "<dodger_blue>[Аффекты] <white>Lag<reset>: 1\n",
  "LAG изменение: точный формат")

msdp.HOLD = "0"
reset_output()
fire("msdp.HOLD")
check(#output == 1 and output[1].tab == "OOC" and output[1].line ==
  "<dodger_blue>[Аффекты] <white>Hold<reset>: 0\n",
  "HOLD изменение: точный формат")

msdp.HOLD = "2"
reset_output()
fire("msdp.HOLD")
check(#output == 1 and output[1].line ==
  "<dodger_blue>[Аффекты] <white>Hold<reset>: 2\n",
  "HOLD новое значение")

reset_output()
fire("msdp.HOLD")
check(#output == 0, "HOLD без изменений: тишина")

msdp.LAG = nil
reset_output()
fire("msdp.LAG")
check(#output == 1 and output[1].line ==
  "<dodger_blue>[Аффекты] <white>Lag<reset>: 1 <slate_grey>(снято)<reset>\n",
  "LAG исчез: строка с пометкой")

-- ===== 10. список аффектов для алиаса «ааф» =====
local list = A.format_list({
  ["гюыхрю"] = { VAL = "2", TIME = "6680" },
  ["онкер"] = { VAL = "2", TIME = "650" },
  ["яхкю"] = { VAL = "-1", TIME = "0" },
  ["якеонрю"] = { VAL = "-1", TIME = "80" },
})
check(list == table.concat({
  "Аффекты:",
  "   защита  [2]  11:08",
  "   полет  [2]  01:05",
  "   сила  (снято)",
  "   слепота  (снято)",
}, "\n") .. "\n", "ааф: формат списка, VAL/TIME и сортировка")
check(A.format_list({}) == "Аффекты:\n", "ааф: пустой список")
check(A.format_time(6680) == "11:08" and A.format_time(80) == "00:08" and
  A.format_time(650) == "01:05" and A.format_time(6050) == "10:05" and
  A.format_time(0) == "0",
  "TIME в десятых секунды → минуты:секунды, 0 остаётся 0")

msdp.AFFECTS = { ["яхкю"] = { VAL = "-1", TIME = "0" } }
console = {}
A.print_list()
check(#console == 1 and console[1] == "Аффекты:\n   сила  (снято)\n",
  "ааф: вывод в основное окно через echo")

-- ===== 11. перезагрузка снимает старые обработчики =====
local old_ids = A.handlerIDs
local before = #killed
A = load_affects()
check(#killed == before + #old_ids, "перезагрузка: старые обработчики сняты")
local killed_ok = true
for _, id in ipairs(old_ids) do
  if handlers[id] then killed_ok = false end
end
check(killed_ok, "перезагрузка: старых обработчиков больше нет")

local events = {}
for _, id in ipairs(A.handlerIDs) do
  local h = handlers[id]
  if h then events[h.event] = true end
end
check(#A.handlerIDs == 3 and events["msdp.AFFECTS"] and
  events["msdp.LAG"] and events["msdp.HOLD"],
  "перезагрузка: зарегистрированы AFFECTS, LAG и HOLD")

reset_output()
fire("msdp.AFFECTS")
fire("msdp.HOLD")
check(#output == 0, "перезагрузка: текущие значения не дублируются")

if errors > 0 then
  io.write("FAIL: ", errors, " проверок не прошло\n")
  os.exit(1)
end
io.write("OK\n")
