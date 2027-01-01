-- Стенд: scripts/groupSummon.lua + алиас «сумм» + триггер ошибки призыва.
-- Нужен только Lua 5.1+:
--   lua tests/groupSummonHarness.lua

local HERE = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
local BASE = HERE .. "/.."

local errors = 0
local function fail(msg) errors = errors + 1; io.write("FAIL: ", msg, "\n") end
local function check(cond, msg)
  if cond then io.write("ok: ", msg, "\n") else fail(msg) end
end

local NOW = 1000
function getEpoch() return NOW end
local sent = {}
function send(cmd) sent[#sent + 1] = cmd end
sow = {}
sowvar = {
  char_name = "Барг",
  pet_names = { "носферату", "кракен", "дух мироздания", "грозовый гигант", "драколич" },
}
sowui = {}

assert(loadfile(BASE .. "/scripts/groupSummon.lua"))()
local M = sow.GroupSummon
check(type(M) == "table" and type(M.eligible) == "function", "модуль sow.GroupSummon загружен")

local function row(name, nearby, ld)
  return {
    name = name,
    ld = ld == true,
    effects = {
      { letter = "Р", name = "Рядом", value = nearby and "Д" or "Н", on = nearby == true },
    },
  }
end

local rows = {
  row("Барг", true),                 -- себя пропускаем
  row("Кракен", false),              -- пет, не призываем
  row("Оффлайн", false, true),       -- «*» — офлайн
  row("Рядом", true),                -- уже рядом
  row("Цвахер", false),
  row("Мряка", false),
}
sowui = { group = { rows = rows } }

local names = M.eligible(rows, "Барг", NOW)
check(#names == 2 and names[1] == "Мряка" and names[2] == "Цвахер",
  "сумм: снизу вверх, без себя/пета/офлайн/рядом (получено " .. table.concat(names, ", ") .. ")")

sent = {}
local cmds = M.run({ rows = rows, char_name = "Барг", send = send, now = NOW })
check(#cmds == 2 and cmds[1] == "к призыв Мряка" and cmds[2] == "к призыв Цвахер",
  "сумм: команды к призыв в порядке снизу вверх")
check(#sent == 2 and sent[1] == "к призыв Мряка" and sent[2] == "к призыв Цвахер",
  "сумм: отправка через send")

-- ошибка призыва приходит в склонённой форме
local matched = M.on_fail("Цвахера")
check(matched == "Цвахер" and M.is_ignored("Цвахер", NOW),
  "сумм: «Цвахера» сопоставлен с Цвахер и игнорируется")
names = M.eligible(rows, "Барг", NOW)
check(#names == 1 and names[1] == "Мряка",
  "сумм: игнорируемый Цвахер не предлагается снова")

matched = M.on_fail("Мряку")
check(matched == "Мряка" and M.is_ignored("Мряка", NOW),
  "сумм: «Мряку» сопоставлен с Мряка")
names = M.eligible(rows, "Барг", NOW)
check(#names == 0, "сумм: когда все игнорируются — призывать некого")

NOW = NOW + (M.ignore_seconds or 120) + 1
names = M.eligible(rows, "Барг", NOW)
check(#names == 2, "сумм: после TTL игнор сбрасывается")

-- алиас «сумм»
M.reset()
sent = {}
matches = {}
assert(loadfile(BASE .. "/aliases/groupBot/summ.lua"))()
check(#sent == 2 and sent[1] == "к призыв Мряка" and sent[2] == "к призыв Цвахер",
  "алиас сумм: вызывает призыв подходящих игроков")

-- триггер «Вы не можете сейчас призвать …»
M.reset()
matches = { name = "Цвахера" }
assert(loadfile(BASE .. "/triggers/groupBot/summonFail.lua"))()
check(M.is_ignored("Цвахер", NOW + 1),
  "триггер summonFail: запоминает игрока, которого нельзя призвать")

if errors > 0 then
  io.write("FAILED: ", errors, "\n")
  os.exit(1)
end
io.write("OK\n")
