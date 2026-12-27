-- Стенд: заглушки Mudlet API + прогон sowui/minimap.lua.
-- Нужен только Lua 5.1+ (проверяются захват без удаления из основного окна,
-- пустые строки-поля карты, порог 5 строк самой карты и переключение
-- скрытого/видимого MiniConsole, а не GUI):
--   lua tests/minimapHarness.lua
-- Возвращает 0 при успехе; при ошибке печатает FAIL и выходит с кодом 1.

local HERE = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
local MODULE_PATH = HERE .. "/../sowui/minimap.lua"

local errors = 0
local function fail(msg)
  errors = errors + 1
  io.write("FAIL: ", msg, "\n")
end
local function check(cond, msg)
  if cond then io.write("ok: ", msg, "\n") else fail(msg) end
end

-- ===== Mudlet API + имитация консолей =====
local consoles = {}
local clipboard = nil
local current_line = ""
local deleted_lines = 0
local timers, next_timer_id = {}, 1

function getCurrentLine() return current_line end
function selectCurrentLine() end
function deselect() end
function resetFormat() end
function copy() clipboard = current_line end
function deleteLine()
  deleted_lines = deleted_lines + 1
  clipboard = nil
  return true
end
function clearWindow(name)
  local c = consoles[name]
  if c then c.lines = {} end
end
function tempTimer(sec, fn)
  local id = next_timer_id
  next_timer_id = next_timer_id + 1
  timers[id] = { sec = sec, fn = fn }
  return id
end
function killTimer(id) timers[id] = nil end

local function new_console(name, hidden)
  local c = {
    name = name,
    deleted = false,
    hidden = hidden,
    lines = {},
  }
  function c:hide() self.hidden = true end
  function c:show() self.hidden = false end
  function c:appendBuffer()
    if not clipboard then error("appendBuffer без copy()") end
    self.lines[#self.lines + 1] = clipboard
  end
  consoles[name] = c
  return c
end

local function fire_timers()
  local pending = timers
  timers = {}
  for _, t in pairs(pending) do t.fn() end
end

-- Как триггер: пустая строка из пробелов уходит в on_blank_line.
local function feed(MM, lines)
  for _, text in ipairs(lines) do
    current_line = text
    if text:match("^ +$") then
      MM.on_blank_line()
    else
      MM.on_map_line()
    end
  end
end

local function same_lines(a, b)
  if #a ~= #b then return false end
  for i = 1, #a do
    if a[i] ~= b[i] then return false end
  end
  return true
end

-- ===== загрузка модуля =====
sowui = {}
assert(loadfile(MODULE_PATH))()
local MM = sowui.minimap
check(MM ~= nil, "модуль sowui.minimap загружен")

local visible = new_console("SowMiniMapConsole", false)
local stage = new_console("SowMiniMapStage", true)
MM.attach({}, {}, {}, visible, stage)

local BLANK = string.rep(" ", 29)
local block1 = {
  BLANK, BLANK, BLANK, BLANK,
  "                +---+---+    ",
  '                |m% :m" |    ',
  "            +---+- -+- -+--^+",
  "            | @ :   :@=@:   |",
  "            +v--+- -+- -+---+",
  "                | RO:   |    ",
  "                +---+---+    ",
  BLANK, BLANK, BLANK, BLANK,
}

-- ===== 1. блок 15×29 с пустыми полями: пустые строки сохраняются =====
feed(MM, { BLANK, BLANK, BLANK, BLANK })
check(MM.block_len == 4 and MM.map_lines == 0,
  "ведущие пустые строки карты попали в накопленный блок")
check(#MM.visible.lines == 0, "до конца блока видимая карта не обновляется")
feed(MM, { block1[5] })
check(MM.block_len == 5 and MM.map_lines == 1, "строка карты продолжила блок")
feed(MM, { block1[6], block1[7], block1[8], block1[9], block1[10], block1[11] })
feed(MM, { BLANK, BLANK, BLANK, BLANK })
check(MM.block_len == 15 and MM.map_lines == 7,
  "15 строк блока: 7 строк карты и 8 пустых полей")
check(#MM.visible.lines == 0, "до таймера видимая карта не обновляется")
check(same_lines(MM.stage.lines, block1), "строки карты и пустые поля как есть в скрытом буфере")
check(deleted_lines == 0, "15 строк блока остались в основном выводе игры")
check(timers[next_timer_id - 1] ~= nil, "взведён таймер завершения блока")

fire_timers()
check(MM.block_len == 0 and MM.map_lines == 0, "таймер завершил блок")
check(not MM.visible.hidden and same_lines(MM.visible.lines, block1),
  "блок от 5 строк карты показан целиком, пустые поля на местах")
check(MM.visible.lines[1] == BLANK and MM.visible.lines[15] == BLANK,
  "пустые строки сверху и снизу отрисованы")
check(MM.stage.hidden and #MM.stage.lines == 0,
  "старый видимый буфер скрыт и очищен под следующий блок")

-- ===== 2. короткий блок (<5 строк всего) не затирает прошлую карту =====
feed(MM, { block1[5], block1[6], block1[7], block1[8] })
fire_timers()
check(same_lines(MM.visible.lines, block1) and not MM.visible.hidden,
  "блок из 4 строк оставил прошлую карту")
check(#MM.stage.lines == 0 and MM.stage.hidden,
  "короткий блок очищен, скрытый буфер пуст")

-- ===== 2b. маленькая карта из 3 строк с пустыми полями (15 строк) показывается =====
local small_block = {
  BLANK, BLANK, BLANK, BLANK, BLANK, BLANK,
  "            +--^+            ",
  "            | @ |            ",
  "            +---+            ",
  BLANK, BLANK, BLANK, BLANK, BLANK, BLANK,
}
feed(MM, small_block)
check(MM.block_len == 15 and MM.map_lines == 3,
  "маленькая карта: 15 строк блока, 3 непустых строки")
fire_timers()
check(same_lines(MM.visible.lines, small_block) and not MM.visible.hidden,
  "маленькая карта из 3 строк отрисована с пустыми полями")

-- ===== 3. новый полный блок заменяет карту и начинается с чистого буфера =====
local block2 = {
  BLANK,
  "            +---+---+        ",
  '            |m% :@"@|        ',
  "        +---+- -+- -+--^+    ",
  "        |   :   :@=@:   |    ",
  "        +v--+- -+- -+---+    ",
  "            | @O:   |        ",
  "            +---+---+        ",
  BLANK,
}
feed(MM, block2)
check(MM.block_len == 9 and MM.map_lines == 7, "новый блок накоплен в чистом скрытом буфере")
fire_timers()
check(same_lines(MM.visible.lines, block2) and not MM.visible.hidden,
  "новый блок заменил видимую карту, пустые строки сохранены")
check(same_lines(MM.stage.lines, {}) and MM.stage.hidden,
  "прошлая карта ушла в скрытый буфер и очищена")

-- ===== 4. одиночная пустая строка вне карты не затирает карту =====
local before = #MM.visible.lines
local deleted_before = deleted_lines
feed(MM, { BLANK })
check(deleted_lines == deleted_before, "одиночная пустая строка осталась в основном выводе игры")
check(#MM.stage.lines == 1 and MM.map_lines == 0, "она попала в скрытый буфер и ждёт таймера")
fire_timers()
check(#MM.visible.lines == before and same_lines(MM.visible.lines, block2),
  "одиночная пустая строка не тронула карту")
check(#MM.stage.lines == 0 and MM.stage.hidden, "скрытый буфер после неё очищен")

-- ===== 5. без пустых полей блок из 5 строк карты тоже показывается =====
local block3 = {
  "        +---+---+            ",
  "        |@%m:@@@|            ",
  "    +---+- -+- -+--^+        ",
  "    |   :   :@=m:   |        ",
  "    +v--+- -+- -+---+        ",
}
feed(MM, block3)
check(MM.block_len == 5 and MM.map_lines == 5, "5 строк карты накоплены без пустых полей")
fire_timers()
check(same_lines(MM.visible.lines, block3) and not MM.visible.hidden,
  "таймер показал блок из 5 строк карты")
check(#MM.stage.lines == 0 and MM.stage.hidden, "скрытый буфер очищен")

-- ===== 5b. строка вне карты завершает блок сразу, без ожидания таймера =====
feed(MM, block3)
check(MM.block_len == 5 and MM.map_lines == 5, "блок накоплен перед строкой вне карты")
MM.finish()  -- так его закрывает триггер minimapEnd
check(MM.block_len == 0 and same_lines(MM.visible.lines, block3) and not MM.visible.hidden,
  "строка вне карты показала карту сразу, без таймера")
check(#MM.stage.lines == 0 and MM.stage.hidden, "скрытый буфер очищен сразу")

-- ===== 6. переменная remove_from_main: false — не удалять, true — удалять =====
check(MM.remove_from_main == false, "по умолчанию строки карты из main не удаляются")
MM.remove_from_main = true
local del0 = deleted_lines
feed(MM, { block1[5], BLANK })
check(deleted_lines == del0 + 2, "remove_from_main=true удаляет строку карты и пустое поле")
MM.remove_from_main = false
del0 = deleted_lines
feed(MM, { block1[5], BLANK })
check(deleted_lines == del0, "remove_from_main=false оставляет строки в основном выводе")

-- ===== 7. без консолей строки карты не удаляются при remove_from_main=false =====
MM.detach()
local del_before = deleted_lines
feed(MM, { block1[5], BLANK })
check(deleted_lines == del_before, "без UI строки карты остаются в основном выводе")

-- при remove_from_main=true удаление работает и без консолей
MM.remove_from_main = true
feed(MM, { block1[5], BLANK })
check(deleted_lines == del_before + 2, "без UI remove_from_main=true удаляет строки карты")

-- ===== 8. перезагрузка скрипта в том же профиле =====
MM.attach({}, {}, {}, visible, stage)
feed(MM, { block1[5] })
local gen_before, timer_before = MM.gen, MM.timer
assert(loadfile(MODULE_PATH))()
local MM2 = sowui.minimap
check(MM2 and MM2.gen == gen_before + 1,
  "перезагрузка: поколение модуля увеличено")
check(MM2.timer == nil and timers[timer_before] == nil,
  "перезагрузка: старый таймер снят")
check(MM2.remove_from_main == true,
  "перезагрузка: настройка remove_from_main сохранена")
check(MM2.block_len == 0 and MM2.map_lines == 0 and
  MM2.visible == nil and MM2.stage == nil,
  "перезагрузка: транзиентное состояние и ссылки на окна сброшены")

if errors > 0 then
  io.write("FAILED: ", errors, "\n")
  os.exit(1)
end
io.write("OK\n")
