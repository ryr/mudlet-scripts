-- name: affects
-- group: (root)
-- order: 8
-- active: yes

-- =====================================================================
-- Изменения аффектов из MSDP → вкладка OOC чата sowui
-- =====================================================================
-- Сервер присылает msdp.AFFECTS таблицей: имя аффекта (в подстановочном
-- шифре) → { VAL = "...", TIME = "..." }. На каждое изменение Mudlet поднимает
-- событие msdp.AFFECTS. Сравниваем новый снимок с предыдущим и печатаем в
-- OOC только добавившиеся/изменившиеся/исчезнувшие записи.
--
-- Названия расшифровываем известными парами букв; неизвестные буквы оставляем
-- как есть и пишем капсом — остаток можно дорасшифровать вручную. Таблица кода
-- и транзиентный снимок живут в sow, а не в sowvar.
--
-- Отдельно отслеживаем скалярные msdp.LAG и msdp.HOLD и печатаем их изменения
-- в том же OOC: [Аффекты] Lag/Hold: значение.

local Affects = sow.module("Affects")

-- шифр → открытая буква (только подтверждённые пары; новые можно дописывать)
Affects.letters = {
  ["а"] = "б",
  ["б"] = "в",
  ["в"] = "ч",
  ["г"] = "з",
  ["д"] = "д",
  ["е"] = "е",
  ["ф"] = "ж",
  ["и"] = "й",
  ["й"] = "к",
  ["к"] = "л",
  ["л"] = "м",
  ["м"] = "н",
  ["н"] = "о",
  ["о"] = "п",
  ["п"] = "р",
  ["р"] = "т",
  ["с"] = "у",
  ["т"] = "ф",
  ["у"] = "х",
  ["х"] = "и",
  ["ч"] = "ю",
  ["ц"] = "г",
  ["ш"] = "ы",
  ["ъ"] = "я",
  ["ы"] = "щ",
  ["ь"] = "ш",
  ["э"] = "ь",
  ["ю"] = "а",
  ["я"] = "с",
}

-- верхний регистр кириллицы: string.upper в Lua 5.1 не знает UTF-8
Affects.upper = {
  ["а"] = "А", ["б"] = "Б", ["в"] = "В", ["г"] = "Г", ["д"] = "Д",
  ["е"] = "Е", ["ё"] = "Ё", ["ж"] = "Ж", ["з"] = "З", ["и"] = "И",
  ["й"] = "Й", ["к"] = "К", ["л"] = "Л", ["м"] = "М", ["н"] = "Н",
  ["о"] = "О", ["п"] = "П", ["р"] = "Р", ["с"] = "С", ["т"] = "Т",
  ["у"] = "У", ["ф"] = "Ф", ["х"] = "Х", ["ц"] = "Ц", ["ч"] = "Ч",
  ["ш"] = "Ш", ["щ"] = "Щ", ["ъ"] = "Ъ", ["ы"] = "Ы", ["ь"] = "Ь",
  ["э"] = "Э", ["ю"] = "Ю", ["я"] = "Я",
}

-- расшифровать имя аффекта; расшифрованные буквы — строчные, неизвестные
-- остаются как есть и пишутся капсом, чтобы их было видно для дорасшифровки
function Affects.decode(name)
  local s = tostring(name or "")
  return (s:gsub("[%z\1-\127\194-\244][\128-\191]*", function(ch)
    local plain = Affects.letters[ch]
    if plain then return plain end
    local up = Affects.upper[ch]
    if not up and #ch == 1 and ch:match("[a-z]") then up = string.upper(ch) end
    return up or ch
  end))
end

-- снимок msdp.AFFECTS: имя → { val, time } (только строки, без ссылок на таблицы Mudlet)
function Affects.snapshot(src)
  local out = {}
  if type(src) ~= "table" then return out end
  for name, raw in pairs(src) do
    local val, time = "", ""
    if type(raw) == "table" then
      if raw.VAL ~= nil then val = tostring(raw.VAL) end
      if raw.TIME ~= nil then time = tostring(raw.TIME) end
    elseif raw ~= nil then
      val = tostring(raw)
    end
    out[tostring(name)] = { val = val, time = time }
  end
  return out
end

-- изменения между снимками. Пропажа записи из AFFECTS — не снятие аффекта,
-- её не логируем; настоящее снятие приходит записью с VAL = -1.
function Affects.changes(old, new)
  local names, seen = {}, {}
  for name in pairs(old or {}) do
    if not seen[name] then seen[name] = true; names[#names + 1] = name end
  end
  for name in pairs(new or {}) do
    if not seen[name] then seen[name] = true; names[#names + 1] = name end
  end
  table.sort(names, function(a, b)
    return Affects.decode(a) < Affects.decode(b)
  end)

  local list = {}
  for _, name in ipairs(names) do
    local before, after = (old or {})[name], (new or {})[name]
    if not after then
      -- запись просто убрали из списка — не событие
    elseif after.val == "-1" then
      if not before or before.val ~= "-1" then
        list[#list + 1] = { name = name, val = after.val, time = after.time, removed = true }
      end
    elseif not before or before.val ~= after.val or before.time ~= after.time then
      list[#list + 1] = { name = name, val = after.val, time = after.time }
    end
  end
  return list
end

-- аффекты, которые не выводим в чат (сравнение по расшифрованному имени);
-- в списке «ааф» они остаются
Affects.filter = {
  ["гнев"] = true,
  ["омоложение"] = true,
  ["сопротивляемость_воздуху"] = true,
  ["сопротивляемость_земле"] = true,
  ["сопротивляемость_воде"] = true,
  ["сопротивляемость_огню"] = true,
}

function Affects.filtered(name)
  return Affects.filter[Affects.decode(name)] == true
end

-- строка для OOC: обычное изменение — [Аффекты] ИМЯ [VAL]: ММ:СС;
-- снятие — [Аффекты] ИМЯ (снято) серым, без VAL и TIME
function Affects.line(name, val, time, removed)
  if removed or tostring(val) == "-1" then
    return "<magenta>[Аффекты] <white>" .. Affects.decode(name) ..
      "<reset> <slate_grey>(снято)<reset>\n"
  end
  return "<magenta>[Аффекты] <white>" .. Affects.decode(name) ..
    "<reset> [<gold>" .. tostring(val) .. "<reset>]: " ..
    Affects.format_time(time) .. "\n"
end

function Affects.emit(line)
  if sowui and sowui.chat and sowui.chat.cecho then
    sowui.chat:cecho("OOC", line)
  end
end

-- TIME приходит в десятых долях секунды (секунды × 10) → минуты:секунды;
-- TIME = 0 не выводится
function Affects.format_time(tenths)
  local value = tonumber(tenths) or 0
  if value <= 0 then return "0" end
  local total = math.floor(value / 10)
  return string.format("%02d:%02d", math.floor(total / 60), total % 60)
end

-- список текущих аффектов для команды «ааф»: данные только из msdp.AFFECTS
function Affects.format_list(src)
  local snap = Affects.snapshot(src)
  local names = {}
  for name in pairs(snap) do names[#names + 1] = name end
  table.sort(names, function(a, b)
    return Affects.decode(a) < Affects.decode(b)
  end)

  local lines = { "Аффекты:" }
  for _, name in ipairs(names) do
    local item = snap[name]
    local line = "   " .. Affects.decode(name)
    if item.val == "-1" then
      line = line .. "  (снято)"
    else
      if item.val ~= "" then
        line = line .. "  [" .. item.val .. "]"
      end
      local tenths = tonumber(item.time) or 0
      if tenths > 0 then
        line = line .. "  " .. Affects.format_time(tenths)
      end
    end
    lines[#lines + 1] = line
  end
  return table.concat(lines, "\n") .. "\n"
end

function Affects.print_list()
  echo(Affects.format_list(msdp and msdp.AFFECTS))
end

-- скалярные MSDP-поля: имя события → подпись в OOC
Affects.scalars = {
  LAG = "Lag",
  HOLD = "Hold",
}

function Affects.scalar_line(label, value, removed)
  local s = "<dodger_blue>[Аффекты] <white>" .. label ..
    "<reset>: " .. tostring(value)
  if removed then s = s .. " <slate_grey>(снято)<reset>" end
  return s .. "\n"
end

function Affects.on_scalar(field)
  local conf = Affects.scalars[field]
  if not conf then return end
  local now = msdp and msdp[field]
  if now ~= nil then now = tostring(now) end
  local before = Affects.scalarLast[field]
  if now == before then return end
  Affects.scalarLast[field] = now
  local value = now
  local removed = false
  if now == nil then
    value = before
    removed = true
  end
  Affects.emit(Affects.scalar_line(conf, value, removed))
end

function Affects.on_event()
  local current = Affects.snapshot(msdp and msdp.AFFECTS)
  local list = Affects.changes(Affects.last, current)
  Affects.last = current
  for _, item in ipairs(list) do
    if not Affects.filtered(item.name) then
      Affects.emit(Affects.line(item.name, item.val, item.time, item.removed))
    end
  end
end

-- перезагрузка скрипта не должна оставлять старые обработчики
if Affects.handlerIDs then
  for _, id in pairs(Affects.handlerIDs) do
    killAnonymousEventHandler(id)
  end
end
Affects.handlerIDs = nil

-- начальные снимки без вывода: при перезагрузке не дублируем текущие значения
Affects.last = Affects.snapshot(msdp and msdp.AFFECTS)
Affects.scalarLast = {}
for field in pairs(Affects.scalars) do
  local value = msdp and msdp[field]
  if value ~= nil then Affects.scalarLast[field] = tostring(value) end
end

Affects.handlerIDs = {
  registerAnonymousEventHandler("msdp.AFFECTS", function()
    Affects.on_event()
  end),
  registerAnonymousEventHandler("msdp.LAG", function()
    Affects.on_scalar("LAG")
  end),
  registerAnonymousEventHandler("msdp.HOLD", function()
    Affects.on_scalar("HOLD")
  end),
}
