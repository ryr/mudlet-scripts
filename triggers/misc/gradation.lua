-- regex: ^([а-яёA-Za-z ]+)\s+\(\s*(\d+)%\)(?:\s([\+\-])(\d+))?\s+(\d+M?)\s+(\d+M?)$
-- name: gradation
-- group: misc
-- order: 11
-- active: yes

-- Вспомогательные функции выравнивания UTF-8
local function padRightUTF8(str, len)
  local clen = utf8.len(str) or #str
  return str .. string.rep(" ", math.max(0, len - clen))
end

local function padLeftUTF8(str, len)
  local clen = utf8.len(str) or #str
  return string.rep(" ", math.max(0, len - clen)) .. str
end

-- Разбираем элементы строки из совпадений триггера
local skill    = matches[2] or ""
local exp_base = matches[3] or "0"
local exp_used = matches[6] or "0"
local exp_need = matches[7] or "0"

-- Очищаем имя от лишних пробелов по краям
skill = skill:gsub("^%s+", ""):gsub("%s+$", "")

-- 1. Считаем группу напрямую из базового процента
local exp = tonumber(exp_base) or 0
local gr = math.ceil((math.max(exp, 79) - 79) / 20) + 1

-- === НАСТРОЙКА ЦВЕТА И ВЫРАВНИВАНИЯ ЦИФР ВНУТРИ СКОБОК ===
local color_tag = "<white>"
if exp == 0 then
  color_tag = "<red>"
end

-- Выравниваем само число внутри скобок до 3 символов (чтобы "0" превратился в "  0")
local padded_exp = padLeftUTF8(exp_base, 3)

-- Собираем колонку: скобки остаются стандартными, а внутренность выровнена и раскрашена
local col_perc = "(" .. color_tag .. padded_exp .. "%<reset>)"
-- ==========================================================

-- 2. Прогоняем числа через вашу функцию digit_fmt
local u_num, u_m = exp_used:match("(%d+)(M?)")
u_num = u_num or "0"
local f_used = sow.digit_fmt(u_num) .. (u_m or "")

local n_num, n_m = exp_need:match("(%d+)(M?)")
n_num = n_num or "0"
local f_need = sow.digit_fmt(n_num) .. (n_m or "")

-- 3. Полностью стираем оригинальную некрасивую строку сервера
deleteLine()

-- 4. Форматируем остальные колонки до фиксированной ширины
local col_skill = padRightUTF8("  " .. skill, 32)   -- Отступ 2 пробела, ширина 32
local col_used  = padLeftUTF8(f_used, 11)           -- Ширина 11
local col_need  = padLeftUTF8(f_need, 11)           -- Ширина 11
local col_tail  = " [ " .. string.format("%3s", exp) .. " | " .. gr .. " ]"

-- 5. Выводим красивую ровную строку взамен старой
cecho("\n" .. col_skill .. col_perc .. " " .. col_used .. " " .. col_need .. col_tail)
			
