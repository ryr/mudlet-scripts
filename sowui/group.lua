-- name: group
-- group: (root)
-- order: 7
-- active: yes

-- =====================================================================
-- sowui/group — панель группы по выводу «пгр номер здор мана энер ...»
-- =====================================================================
-- Команда запроса уходит в игру как есть:
--   пгр номер здор мана энер позиц рядом холд молч слеп яд бол полим прокл украс забв
-- Триггер sowui/triggers/groupCapture.lua передаёт сюда каждую строку
-- основного вывода. Таблица распознаётся по заголовку с N/H/М/V/Позиция
-- (таблицы «гр» и «пгруп» не затрагиваются), строки таблицы всегда
-- удаляются из main и складываются в sowui.group.rows. Отрисовка — в
-- секции GROUP левого дока; настройки — в sowvar.sowui.group:
--   show_mv       = false  -- показывать ли M и V (по умолчанию только H)
--   auto_refresh  = true   -- запрашивать каждые refresh_interval секунд
--   refresh_interval = 2.5

sowui = sowui or {}
local Group = type(sowui.group) == "table" and sowui.group or {}
if type(Group.handler) == "number" and type(killAnonymousEventHandler) == "function" then
  pcall(killAnonymousEventHandler, Group.handler)
end
if Group.timer and type(killTimer) == "function" then pcall(killTimer, Group.timer) end

Group.gen = (Group.gen or 0) + 1
Group.data_version = tonumber(Group.data_version) or 0
Group.handler = nil
Group.timer = nil
Group.section = nil
Group.console = nil
Group.btnRefresh = nil
Group.btnAuto = nil
Group.btnMV = nil
Group.collecting = false
Group.suppress_prompt = false
Group.suppress_blank = false
Group.header = nil
Group.block_rows = {}
Group.rows = type(Group.rows) == "table" and Group.rows or {}
-- кэш настоящих имён по месту строки в таблице: [ключ] = имя; при полиморфе
-- сервер заменяет имя на животное, строка остаётся на том же месте
Group.known_names = type(Group.known_names) == "table" and Group.known_names or {}
Group.last_request_at = 0
Group.min_interval = 1.2
Group.COMMAND = "пгр номер здор мана энер позиц рядом холд молч слеп яд бол полим прокл украс забв"
Group.command = Group.COMMAND
sowui.group = Group

local UTF8_CHAR = "[%z\1-\127\194-\244][\128-\191]*"

local function split_chars(s)
  local chars = {}
  for ch in tostring(s or ""):gmatch(UTF8_CHAR) do
    chars[#chars + 1] = ch
  end
  return chars
end

local function utf16_len_chars(chars)
  local n = 0
  for _, ch in ipairs(chars) do
    n = n + (#ch == 4 and 2 or 1)
  end
  return n
end

local function utf16_len(s)
  return utf16_len_chars(split_chars(s))
end

local function trim(s)
  return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function tokenize(s)
  local chars = split_chars(s)
  local tokens = {}
  local i, n = 1, #chars
  while i <= n do
    if chars[i] == " " or chars[i] == "\t" then
      i = i + 1
    else
      local start = i
      while i <= n and chars[i] ~= " " and chars[i] ~= "\t" do i = i + 1 end
      tokens[#tokens + 1] = {
        text = table.concat(chars, "", start, i - 1),
        start = start - 1,          -- 0-based индекс символа
        ["end"] = i - 1,            -- 0-based, не включительно
      }
    end
  end
  return chars, tokens
end

local function token_center(tok)
  return (tok.start + tok["end"]) / 2
end

local function nearest(tok, cols)
  local best, best_dist
  for _, col in ipairs(cols) do
    local d = math.abs(token_center(tok) - token_center(col.token))
    if not best_dist or d < best_dist then
      best, best_dist = col, d
    end
  end
  return best, best_dist
end

local function settings_table()
  local U = sowui.ui
  if U and type(U.settings) == "table" and type(U.settings.group) == "table" then
    return U.settings.group
  end
  if type(sowvar) == "table" and type(sowvar.sowui) == "table"
     and type(sowvar.sowui.group) == "table" then
    return sowvar.sowui.group
  end
  return { show_mv = false, auto_refresh = true, refresh_interval = 2.5 }
end

function Group.show_mv()
  return settings_table().show_mv == true
end

function Group.auto_refresh()
  return settings_table().auto_refresh ~= false
end

function Group.interval()
  local v = tonumber(settings_table().refresh_interval)
  if not v or v < 0.5 then v = 2.5 end
  return v
end

local function minimap_settings()
  local U = sowui.ui
  if U and type(U.settings) == "table" and type(U.settings.minimap) == "table" then
    return U.settings.minimap
  end
  if type(sowvar) == "table" and type(sowvar.sowui) == "table"
     and type(sowvar.sowui.minimap) == "table" then
    return sowvar.sowui.minimap
  end
  return { remove_from_main = false }
end

function Group.hide_map()
  return minimap_settings().remove_from_main == true
end

function Group.toggle_hide_map()
  local mm = minimap_settings()
  local new = not (mm.remove_from_main == true)
  mm.remove_from_main = new
  if type(sowvar) == "table" and type(sowvar.sowui) == "table"
     and type(sowvar.sowui.minimap) == "table" then
    sowvar.sowui.minimap.remove_from_main = new
  end
  local U = sowui.ui
  if U and type(U.settings) == "table" and type(U.settings.minimap) == "table" then
    U.settings.minimap.remove_from_main = new
  end
  if U and type(U.persist) == "function" then pcall(U.persist) end
  if type(sowui.minimap) == "table" then
    sowui.minimap.remove_from_main = new
  end
  Group.refresh_labels()
  local U = sowui.ui
  if U and type(U.updateMinimapToggle) == "function" then
    pcall(U.updateMinimapToggle)
  end
  return new
end

-- Буква аффекта: названия сокращаем до первой буквы, Пол -> Ф (чтобы не
-- путать с Прокл). Неизвестный столбец — первая буква названия.
Group.effect_map = {
  ["Рядом"] = "Р", ["Ряд"] = "Р",
  ["Холд"] = "Х",
  ["Молч"] = "М", ["Молчание"] = "М",
  ["Слеп"] = "С",
  ["Яд"] = "Я",
  ["Бол"] = "Б", ["Болезнь"] = "Б",
  ["Пол"] = "Ф", ["Полим"] = "Ф",
  ["Прокл"] = "П", ["Проклятие"] = "П",
  ["Укр"] = "У", ["Украс"] = "У",
  ["Забв"] = "З", ["Забвение"] = "З",
}

-- Значение столбца аффекта: «Д», таймер «0:52», число > 0 — аффект активен;
-- «Н», пусто, «-», «0:00» — нет.
function Group.effect_active(value)
  local v = trim(value)
  if v == "" or v == "Н" or v == "-" then return false end
  if v == "Д" then return true end
  local h, m, sec = v:match("^(%d+):(%d%d):(%d%d)$")
  if h then
    return (tonumber(h) or 0) > 0 or (tonumber(m) or 0) > 0 or (tonumber(sec) or 0) > 0
  end
  local mm, ss = v:match("^(%d+):(%d%d)$")
  if mm then
    return (tonumber(mm) or 0) > 0 or (tonumber(ss) or 0) > 0
  end
  if v:match("^%d+$") then
    return (tonumber(v) or 0) > 0
  end
  return false
end

function Group.effect_letter(name)
  local key = trim(name)
  if Group.effect_map[key] then return Group.effect_map[key] end
  return key:match(UTF8_CHAR) or "?"
end

-- Цвет буквы аффекта (RGB для decho):
--   Рядом: Д -> green, иначе red;
--   остальные: Д -> red, иначе slate_grey.
function Group.format_n(n)
  return string.format("%2s", tostring(n or ""))
end

-- Полоска H/M/V занимает 5 символов: если игра прислала меньше (### и т.п.),
-- дополняем пробелами слева, чтобы столбцы не съезжали
function Group.bar_pad(text)
  local n = utf16_len(text or "")
  return string.rep(" ", math.max(0, 5 - n))
end

function Group.effect_rgb(name, on)
  if trim(name) == "Рядом" or trim(name) == "Ряд" then
    if on then return 0, 255, 0 end
    return 255, 0, 0
  end
  if on then return 255, 0, 0 end
  return 112, 128, 144
end

-- Разобрать заголовок таблицы. Возвращает nil, если это не наша таблица.
function Group.parse_header(line)
  local chars, tokens = tokenize(line)
  if #tokens < 6 then return nil end
  local by = {}
  for idx, tok in ipairs(tokens) do
    if not by[tok.text] then by[tok.text] = idx end
  end
  local i_imya = by["Имя"]
  local i_n = by["N"] or by["№"]
  local i_h = by["H"]
  local i_m = by["М"] or by["M"]
  local i_v = by["V"]
  local i_pos = by["Позиция"] or by["Позиц"]
  if not (i_imya and i_n and i_h and i_m and i_v and i_pos) then return nil end
  if not (i_imya < i_n and i_n < i_h and i_h < i_m and i_m < i_v and i_v < i_pos) then
    return nil
  end
  local effects = {}
  for idx = i_pos + 1, #tokens do
    local tok = tokens[idx]
    effects[#effects + 1] = {
      name = tok.text,
      letter = Group.effect_letter(tok.text),
      start = tok.start,
      ["end"] = tok["end"],
    }
  end
  if #effects == 0 then return nil end
  return {
    chars = chars,
    tokens = tokens,
    imya = tokens[i_imya],
    n = tokens[i_n],
    h = tokens[i_h],
    m = tokens[i_m],
    v = tokens[i_v],
    pos = tokens[i_pos],
    effects = effects,
  }
end

-- Цвета каждого символа участка строки (UTF-16 позиции для selectSection).
local function capture_colors(base, chars, start_idx, end_idx)
  if type(selectSection) ~= "function" or type(getTextFormat) ~= "function" then
    return nil
  end
  local out = {}
  local pos = base or 0
  for i = 1, start_idx do
    pos = pos + (#chars[i] == 4 and 2 or 1)
  end
  for i = start_idx + 1, end_idx do
    local ok = pcall(selectSection, pos, 1)
    if not ok then pcall(deselect); return nil end
    local okf, fmt = pcall(getTextFormat)
    if not okf or type(fmt) ~= "table" then pcall(deselect); return nil end
    local fg = fmt.foreground
    local r, g, b
    if type(fg) == "table" then
      r = fg[1] or fg.r
      g = fg[2] or fg.g
      b = fg[3] or fg.b
    end
    r, g, b = tonumber(r), tonumber(g), tonumber(b)
    if not (r and g and b) then pcall(deselect); return nil end
    out[#out + 1] = { char = chars[i], r = r, g = g, b = b }
    pos = pos + (#chars[i] == 4 and 2 or 1)
  end
  pcall(deselect)
  return out
end

local function lower_text(s)
  local t = trim(s or ""):gsub("%s+", " ")
  if type(utf8) == "table" and type(utf8.lower) == "function" then
    local ok, res = pcall(utf8.lower, t)
    if ok and type(res) == "string" then return res end
  end
  -- запасной вариант для Lua без luautf8: кириллица А-Я/Ё -> а-я/ё
  local out, i, n = {}, 1, #t
  while i <= n do
    local b = t:byte(i)
    if b == 0xD0 and i + 1 <= n then
      local b2 = t:byte(i + 1)
      if b2 >= 0x90 and b2 <= 0x9F then
        out[#out + 1] = string.char(0xD0, b2 + 0x20)
      elseif b2 == 0x81 then
        out[#out + 1] = string.char(0xD1, 0x91)
      elseif b2 >= 0xA0 and b2 <= 0xAF then
        out[#out + 1] = string.char(0xD1, b2 - 0x20)
      else
        out[#out + 1] = t:sub(i, i + 1)
      end
      i = i + 2
    elseif b == 0xD1 and i + 1 <= n then
      local b2 = t:byte(i + 1)
      if b2 >= 0x80 and b2 <= 0x8F then
        out[#out + 1] = string.char(0xD1, b2 + 0x20)
      elseif b2 == 0x91 then
        out[#out + 1] = string.char(0xD0, 0xB1)
      else
        out[#out + 1] = t:sub(i, i + 1)
      end
      i = i + 2
    else
      out[#out + 1] = string.char(b):lower()
      i = i + 1
    end
  end
  return table.concat(out)
end

local function row_nearby(row)
  for _, ef in ipairs((type(row) == "table" and row.effects) or {}) do
    if ef.on == true then
      if ef.letter == "Р" or ef.name == "Рядом" or ef.name == "Ряд" then return true end
    end
  end
  return false
end

-- Полиморф: в таблице группы активен эффект «Полим»/«Полиморф» (буква Ф).
function Group.row_polymorphed(row)
  if type(row) ~= "table" then return false end
  for _, ef in ipairs(row.effects or {}) do
    if ef.on == true then
      local name = lower_text(ef.name or "")
      if ef.letter == "Ф" or name:find("полим", 1, true) then return true end
    end
  end
  return false
end

local function row_name_key(row, idx)
  local n = trim(row and row.n or "")
  if n ~= "" then return "n:" .. n end
  return "i:" .. tostring(idx)
end

-- Подставить настоящие имена полиморфлённым игрокам (по месту в таблице).
-- Имя-животное не запоминается; без записи в кэше остаётся имя из таблицы.
function Group.resolve_names(rows)
  local cache = Group.known_names
  if type(cache) ~= "table" then cache = {}; Group.known_names = cache end
  for idx, row in ipairs(rows or {}) do
    if type(row) == "table" then
      local raw = trim(row.name or "")
      local key = row_name_key(row, idx)
      local poly = Group.row_polymorphed(row)
      row.polymorph = poly
      if poly then
        local real = cache[key]
        if type(real) == "string" and real ~= "" then row.name = real
        else row.name = raw end
      else
        row.name = raw
        if raw ~= "" then cache[key] = raw end
      end
    end
  end
  return rows
end

-- Посчитать игроков и петов по строкам таблицы: только Рядом; петы — по
-- именам из sowvar.pet_names (регистр/лишние пробелы не важны).
function Group.counts(rows, pet_names)
  local pets = {}
  for _, name in ipairs(type(pet_names) == "table" and pet_names or {}) do
    local key = lower_text(name)
    if key ~= "" then pets[key] = true end
  end
  local players, pet_count = 0, 0
  for _, row in ipairs(rows or {}) do
    if type(row) == "table" and row_nearby(row) then
      local key = lower_text(row.name or "")
      if pets[key] then
        pet_count = pet_count + 1
      else
        players = players + 1
      end
    end
  end
  if players < 1 then players = 1 end
  return players, pet_count
end

function Group.update_counts()
  local rows = Group.rows or {}
  if #rows == 0 then return false end
  sowvar = type(sowvar) == "table" and sowvar or {}
  local players, pets = Group.counts(rows, sowvar.pet_names)
  sowvar.group_count = players
  sowvar.pet_count = pets
  return true
end

-- Разобрать строку участника по колонкам заголовка. Возвращает nil, если
-- строка не похожа на строку нашей таблицы (нет полоски H).
function Group.parse_row(line, header, base)
  if not header then return nil end
  local chars, tokens = tokenize(line)
  if #tokens == 0 then return nil end

  local bar_cols = {
    { key = "h", token = header.h },
    { key = "m", token = header.m },
    { key = "v", token = header.v },
  }
  local bars = {}
  for _, tok in ipairs(tokens) do
    if tok.text:match("^[#¦]+$") then
      local col, dist = nearest(tok, bar_cols)
      if col and dist <= 5 and not bars[col.key] then
        bars[col.key] = tok
      end
    end
  end
  if not bars.h then return nil end

  -- имя: весь текст до N/H (может быть многословным, с «*» ЛД вплотную или
  -- отдельно и с номером строки перед ним)
  local ld = false
  local name_start, name_end
  local n = ""
  for _, tok in ipairs(tokens) do
    if tok.start >= bars.h.start then break end
    if not name_start then
      if tok.text == "*" then
        ld = true
      elseif tok.text:match("^%d+$") then
        -- номер строки перед именем
      else
        local t = tok.text
        if t:sub(1, 1) == "*" then
          ld = true
          name_start = tok.start + 1
          name_end = tok["end"]
        else
          name_start = tok.start
          name_end = tok["end"]
        end
      end
    else
      if tok.text:match("^%d+$") then
        n = tok.text
        break
      elseif tok.text == "*" then
        -- не часть имени
      else
        name_end = tok["end"]
      end
    end
  end
  if not name_start or not name_end or name_end <= name_start then return nil end
  local name = trim(table.concat(chars, "", name_start + 1, name_end))
  if name == "" then return nil end

  local function make_bar(key)
    local tok = bars[key]
    if not tok then return nil end
    return {
      text = tok.text,
      colors = capture_colors(base, chars, tok.start, tok["end"]),
    }
  end

  local last_bar_end = 0
  for _, key in ipairs({ "h", "m", "v" }) do
    if bars[key] and bars[key]["end"] > last_bar_end then
      last_bar_end = bars[key]["end"]
    end
  end

  local pos_cols = { { key = "pos", token = header.pos } }
  local eff_cols = {}
  for i, ef in ipairs(header.effects) do
    eff_cols[i] = { key = i, token = { start = ef.start, ["end"] = ef["end"] } }
  end

  local pos_parts = {}
  local pos_toks = {}
  local eff_vals = {}
  for _, tok in ipairs(tokens) do
    if tok.start >= last_bar_end then
      local pcol, pd = nearest(tok, pos_cols)
      local ecol, ed = nearest(tok, eff_cols)
      local use_eff = ecol and (not pcol or ed < pd) and ed <= 12
      if use_eff then
        if eff_vals[ecol.key] == nil then eff_vals[ecol.key] = tok.text end
      elseif pcol and pd <= 12 then
        pos_parts[#pos_parts + 1] = tok.text
        pos_toks[#pos_toks + 1] = tok
      end
    end
  end
  local pos_colors = nil
  if #pos_toks > 0 then
    pos_colors = capture_colors(base, chars, pos_toks[1].start, pos_toks[#pos_toks]["end"])
  end

  local effects = {}
  for i, ef in ipairs(header.effects) do
    local val = eff_vals[i] or ""
    effects[#effects + 1] = {
      name = ef.name,
      letter = ef.letter,
      value = val,
      on = Group.effect_active(val),
    }
  end

  return {
    n = n,
    name = name,
    ld = ld,
    h = make_bar("h"),
    m = make_bar("m"),
    v = make_bar("v"),
    pos = table.concat(pos_parts, " "),
    pos_colors = pos_colors,
    effects = effects,
  }
end

function Group.finish()
  if not Group.collecting then return false end
  Group.collecting = false
  local rows = Group.block_rows or {}
  Group.block_rows = {}
  Group.header = nil
  if #rows > 0 then
    Group.resolve_names(rows)
    Group.rows = rows
    Group.data_version = (Group.data_version or 0) + 1
    Group.updated_at = os.time and os.time() or 0
    Group.update_counts()
    Group.render()
    return true
  end
  return false
end

local function strip_prompt(line)
  local p = line:match("^(%d+H %d+M %d+V [%d%.]+%%X %d+C.-Вых:[^>]*>%s*)")
  if p then
    return line:sub(#p + 1), utf16_len(p)
  end
  return line, 0
end

local function is_prompt_line(line)
  return tostring(line):match("^%d+H %d+M %d+V [%d%.]+%%X %d+C.-Вых:[^>]*>%s*$") ~= nil
end

local function hide_current_line()
  if type(deleteLine) == "function" then pcall(deleteLine) end
end

-- Вызывается триггером groupCapture на каждую строку основного вывода.
function Group.on_line(line)
  line = tostring(line or "")

  -- после закрытия нашей таблицы прячем связанное с ней приглашение и
  -- пустую строку (порядок у игры может быть «пустая → промпт» или
  -- «промпт → пустая»)
  if not Group.collecting then
    if Group.suppress_prompt then
      if is_prompt_line(line) then
        Group.suppress_prompt, Group.suppress_blank = false, false
        hide_current_line()
        return true
      end
      Group.suppress_prompt = false
    end
    if Group.suppress_blank then
      if line:match("^%s*$") then
        Group.suppress_blank = false
        hide_current_line()
        return true
      end
      Group.suppress_blank = false
    end
  end

  local body, base = strip_prompt(line)

  -- эхо нашей команды (в т.ч. после приглашения) прячем
  if body:find("пгр%s+номер%s+здор%s+мана", 1) and not body:match("^%s+Имя") then
    if Group.collecting then Group.finish() end
    hide_current_line()
    return true
  end

  local header = Group.parse_header(body)
  if header then
    if Group.collecting then Group.finish() end
    Group.header = header
    Group.block_rows = {}
    Group.collecting = true
    hide_current_line()
    return true
  end

  if not Group.collecting then return false end

  -- приглашение, пришедшее сразу после таблицы: закрывает блок и скрывается
  if is_prompt_line(line) then
    Group.finish()
    hide_current_line()
    Group.suppress_blank = true
    return true
  end

  -- пустая строка после таблицы: закрывает блок и скрывается; следом
  -- приходит приглашение — его тоже спрячем
  if body:match("^%s*$") then
    Group.finish()
    hide_current_line()
    Group.suppress_prompt = true
    return true
  end

  if body:match("^%-%-%-+%s*$") then
    hide_current_line()
    return true
  end

  local row = Group.parse_row(body, Group.header, base)
  if row then
    Group.block_rows[#Group.block_rows + 1] = row
    hide_current_line()
    return true
  end

  Group.finish()
  return false
end

-- ------------------------------------------------------------- отрисовка

local function theme()
  local L = sowui.layout
  local name = type(BaseUI) == "table" and BaseUI.themeName or "midnight"
  if L and type(L.theme) == "function" then return L.theme(name) end
  return { bg = "#1b1e23", text = "#e8eef4", textDim = "#96a0ab", accent = "#4fc1e9",
           border = "#3a4149", tabActive = "#2b323b", hover = "rgba(90,100,110,50%)" }
end

local function parse_hex(hex)
  local r, g, b = tostring(hex or ""):match("#(%x%x)(%x%x)(%x%x)")
  if not r then return 27, 30, 35 end
  return tonumber(r, 16), tonumber(g, 16), tonumber(b, 16)
end

local function main_font()
  local ok, f = pcall(getFont, "main")
  if ok and type(f) == "string" and f ~= "" then return f end
  return "Ubuntu Mono"
end

local function main_font_size()
  local ok, fs = pcall(getFontSize, "main")
  fs = ok and tonumber(fs) or 15
  return math.max(6, math.min(32, math.floor(fs - 2)))
end

local function connect_check()
  if type(getConnectionInfo) == "function" then
    local ok, _, _, con = pcall(getConnectionInfo)
    if ok and con == false then return false end
  end
  return true
end

local function now_seconds()
  if type(getEpoch) == "function" then
    local ok, t = pcall(getEpoch)
    t = ok and tonumber(t) or nil
    if t then return t end
  end
  return os.time()
end

function Group.refresh(force)
  local now = now_seconds()
  if not force and now - (Group.last_request_at or 0) < Group.min_interval then
    return false
  end
  if not connect_check() then return false end
  if type(send) ~= "function" then return false end
  Group.last_request_at = now
  -- false: не печатать эхо команды в основном выводе (иначе длинная строка
  -- каждые 2.5 с засоряет main)
  pcall(send, Group.COMMAND, false)
  return true
end

function Group.refresh_labels()
  local th = theme()
  local on = Group.auto_refresh()
  if Group.btnRefresh and not Group.btnRefresh.deleted then
    local css = string.format(
      "QLabel{ border: 1px solid %s; background-color: %s; border-radius: 4px; } QLabel::hover{ background-color: %s; }",
      th.border, th.tabActive, th.hover)
    pcall(function() Group.btnRefresh:setStyleSheet(css) end)
    pcall(function() Group.btnRefresh:echo("Обновить", th.text, "c") end)
  end
  if Group.btnAuto and not Group.btnAuto.deleted then
    local css = string.format(
      "QLabel{ border: 1px solid %s; background-color: %s; border-radius: 4px; } QLabel::hover{ background-color: %s; }",
      on and th.accent or th.border, on and th.tabActive or th.bg, th.hover)
    pcall(function() Group.btnAuto:setStyleSheet(css) end)
    pcall(function() Group.btnAuto:echo(on and "Авто: вкл" or "Авто: выкл",
      on and th.accent or th.textDim, "c") end)
  end
  if Group.btnMV and not Group.btnMV.deleted then
    local mv = Group.show_mv()
    local css = string.format(
      "QLabel{ border: 1px solid %s; background-color: %s; border-radius: 4px; } QLabel::hover{ background-color: %s; }",
      mv and th.accent or th.border, mv and th.tabActive or th.bg, th.hover)
    pcall(function() Group.btnMV:setStyleSheet(css) end)
    pcall(function() Group.btnMV:echo(mv and "M/V: вкл" or "M/V: выкл",
      mv and th.accent or th.textDim, "c") end)
  end
end

function Group.style(th)
  th = th or theme()
  local console = Group.console
  if console and not console.deleted then
    local r, g, b = parse_hex(th.bg)
    pcall(function() setBackgroundColor(console.name, r, g, b, 255) end)
    local font, fs = main_font(), main_font_size()
    local okF, curF = pcall(getFont, console.name)
    if not okF or curF ~= font then pcall(function() console:setFont(font) end) end
    local okS, curS = pcall(getFontSize, console.name)
    if not okS or tonumber(curS) ~= fs then pcall(function() console:setFontSize(fs) end) end
  end
  Group.refresh_labels()
  Group.render()
end

local function text_len(s)
  return utf16_len(s or "")
end

local function console_columns(console)
  -- ширина считается по реальной ширине символа шрифта этой консоли
  -- (calcFontSize с averageWidth=true даёт ширину колонки, как в
  -- Geyser.MiniConsole:resetAutoWrap), а не по getColumnCount(): тот
  -- округляет вверх и может завышать число видимых столбцов
  local w = tonumber(console:get_width()) or 0
  local ok, fw = pcall(calcFontSize, console.name, true)
  fw = ok and tonumber(fw) or nil
  if fw and fw > 0 then
    local avail = w
    if console.scrollBar then avail = avail - 15 end
    return math.max(1, math.floor(math.max(0, avail - 1) / fw))
  end
  local okc, cc = pcall(getColumnCount, console.name)
  cc = okc and tonumber(cc) or nil
  if cc and cc > 0 then return math.max(1, cc - 1) end
  local fs = main_font_size()
  return math.max(1, math.floor(w / math.max(1, fs * 0.5)) - 1)
end

function Group.render()
  local console = Group.console
  if not console or console.deleted then return end
  pcall(clearWindow, console.name)
  local th = theme()
  local dr, dg, db = parse_hex(th.text)
  local cols = console_columns(console)
  Group.last_render_w = tonumber(console:get_width()) or 0
  Group.last_render_fs = main_font_size()
  Group.last_render_cols = cols
  if #Group.rows == 0 then
    local msg = "<" .. dr .. "," .. dg .. "," .. db .. ">Нет данных — нажмите «Обновить»<r>"
    pcall(decho, console.name, msg .. "\n")
    return
  end
  local show_mv = Group.show_mv()
  -- ширина колонки имени: не меньше 14 символов и по самому длинному
  -- имени в группе; хвостовые пробелы выравнивают жизни остальных строк
  local name_width = 14
  local any_n = false
  for _, row in ipairs(Group.rows) do
    local len = text_len(row.name or "")
    if len > name_width then name_width = len end
    if row.n and row.n ~= "" then any_n = true end
  end
  local lines = {}
  for _, row in ipairs(Group.rows) do
    local default_tag = "<" .. dr .. "," .. dg .. "," .. db .. ">"
    local name = tostring(row.name or "")
    local name_pad = math.max(0, name_width - text_len(name))
    -- если N пуст у всех участников, колонку N не закладываем вовсе
    local n_prefix = any_n and (Group.format_n(row.n) .. " ") or ""
    local name_left = n_prefix .. name
    local name_field = name_left .. string.rep(" ", name_pad)
    local name_left_len = text_len(name_left)
    local name_field_len = text_len(name_field)
    -- полиморф — имя настоящего игрока жёлтым; ЛД (обрыв связи, «*») — красным
    local name_color = ""
    if row.polymorph then name_color = "<255,255,0>"
    elseif row.ld then name_color = "<255,0,0>" end
    local name_buf = default_tag .. n_prefix .. name_color .. name
    local name_left_buf = name_buf .. default_tag
    local name_field_buf = name_left_buf .. string.rep(" ", name_pad)

    local bars_buf = ""
    local bars_len = 0
    local function add_bar(bar)
      if not bar or not bar.text or bar.text == "" then return end
      local blen = text_len(bar.text)
      local pad = Group.bar_pad(bar.text)
      bars_buf = bars_buf .. default_tag .. " " .. pad
      bars_len = bars_len + 1 + math.max(5, blen)
      if bar.colors and #bar.colors > 0 then
        for _, ch in ipairs(bar.colors) do
          bars_buf = bars_buf .. "<" .. ch.r .. "," .. ch.g .. "," .. ch.b .. ">" .. (ch.char or "")
        end
      else
        bars_buf = bars_buf .. default_tag .. bar.text
      end
    end
    add_bar(row.h)
    if show_mv then
      add_bar(row.m)
      add_bar(row.v)
    end

    local pos_buf = ""
    local pos_len = 0
    if row.pos and row.pos ~= "" then
      pos_buf = default_tag .. " "
      pos_len = 1 + text_len(row.pos)
      if row.pos_colors and #row.pos_colors > 0 then
        for _, ch in ipairs(row.pos_colors) do
          pos_buf = pos_buf .. "<" .. ch.r .. "," .. ch.g .. "," .. ch.b .. ">" .. (ch.char or "")
        end
      else
        pos_buf = pos_buf .. default_tag .. row.pos
      end
    end

    local eff_buf = ""
    local eff_len = 0
    for _, ef in ipairs(row.effects or {}) do
      local r, g, b = Group.effect_rgb(ef.name, ef.on == true)
      eff_buf = eff_buf .. " <" .. r .. "," .. g .. "," .. b .. ">" .. (ef.letter or "?")
      eff_len = eff_len + 2 -- пробел + буква
    end

    local tail_len = pos_len + eff_len
    local full_len = name_field_len + bars_len + tail_len

    if full_len <= cols or (bars_len == 0 and tail_len == 0) then
      lines[#lines + 1] = name_field_buf .. bars_buf .. pos_buf .. eff_buf .. "<r>"
    else
      -- строка не влезает: имя слева, H/M/V при необходимости прижимаем
      -- к правому краю, позицию и аффекты переносим на следующую строку
      if bars_len > 0 and name_field_len + bars_len > cols then
        local gap = cols - name_left_len - bars_len
        if gap >= 1 then
          lines[#lines + 1] = name_left_buf .. string.rep(" ", gap) .. bars_buf .. "<r>"
        else
          lines[#lines + 1] = name_left_buf .. "<r>"
          local pad = math.max(0, cols - bars_len)
          lines[#lines + 1] = string.rep(" ", pad) .. default_tag .. bars_buf .. "<r>"
        end
      else
        lines[#lines + 1] = name_field_buf .. bars_buf .. "<r>"
      end
      if tail_len > 0 then
        local pad = math.max(0, cols - tail_len)
        lines[#lines + 1] = string.rep(" ", pad) .. default_tag .. pos_buf .. eff_buf .. "<r>"
      end
    end
  end
  pcall(decho, console.name, table.concat(lines, "\n") .. "\n")
end

-- Перерисовать при изменении ширины/шрифта панели (ресайз левого дока).
function Group.reflow()
  local console = Group.console
  if not console or console.deleted then return false end
  local w = tonumber(console:get_width()) or 0
  local fs = main_font_size()
  local cols = console_columns(console)
  if Group.last_render_w == w and Group.last_render_fs == fs
     and Group.last_render_cols == cols then
    return false
  end
  Group.render()
  return true
end

function Group.attach(section)
  if not section or not section.Inside then return false end
  if Group.section == section and Group.console and not Group.console.deleted
     and Group.console.container == section.Inside then
    return true
  end
  Group.section = section
  Group.console, Group.btnRefresh, Group.btnAuto, Group.btnMV = nil, nil, nil, nil
  local parent = section.Inside
  local th = theme()
  local fs = main_font_size()
  local console = Geyser.MiniConsole:new({
    name = "SowGroupConsole",
    x = 1, y = 0, width = "100%-2", height = "100%-26",
    fontSize = fs,
    wrapAt = 300,
    scrolling = false,
    scrollBar = false,
    color = th.bg,
  }, parent)
  if not console then return false end
  Group.console = console
  pcall(function() console:setFont(main_font()) end)
  pcall(function() console:setFontSize(fs) end)
  pcall(function() console:setWrap(300) end)
  pcall(function() console:disableScrollBar() end)
  pcall(function() console:disableCommandLine() end)

  local btn = Geyser.Label:new({
    name = "SowGroupRefresh",
    x = 2, y = "100%-25", width = "24%", height = 22,
    fontSize = 9, format = "c",
  }, parent)
  if btn then
    Group.btnRefresh = btn
    btn:setClickCallback(function() Group.refresh(true) end)
  end
  local auto = Geyser.Label:new({
    name = "SowGroupAuto",
    x = "26%", y = "100%-25", width = "34%", height = 22,
    fontSize = 9, format = "c",
  }, parent)
  if auto then
    Group.btnAuto = auto
    auto:setClickCallback(function() Group.toggle_auto() end)
  end
  local mv = Geyser.Label:new({
    name = "SowGroupMV",
    x = "62%", y = "100%-25", width = "37%", height = 22,
    fontSize = 9, format = "c",
  }, parent)
  if mv then
    Group.btnMV = mv
    mv:setClickCallback(function() Group.toggle_mv() end)
  end
  Group.style(th)
  return true
end

function Group.detach()
  Group.section = nil
  Group.console = nil
  Group.btnRefresh = nil
  Group.btnAuto = nil
  Group.btnMV = nil
end

function Group.set_mv(on)
  on = on == true
  local st = settings_table()
  st.show_mv = on
  if type(sowvar) == "table" and type(sowvar.sowui) == "table" then
    if type(sowvar.sowui.group) == "table" then
      sowvar.sowui.group.show_mv = on
    end
  end
  local U = sowui.ui
  if U and type(U.settings) == "table" and type(U.settings.group) == "table" then
    U.settings.group.show_mv = on
  end
  if U and type(U.persist) == "function" then pcall(U.persist) end
  Group.refresh_labels()
  Group.render()
  return on
end

function Group.toggle_mv()
  return Group.set_mv(not Group.show_mv())
end

function Group.stop_timer()
  if Group.timer and type(killTimer) == "function" then pcall(killTimer, Group.timer) end
  Group.timer = nil
end

function Group.start_timer()
  Group.stop_timer()
  if not Group.auto_refresh() or type(tempTimer) ~= "function" then return end
  local gen = Group.gen
  Group.timer = tempTimer(Group.interval(), function()
    if sowui.group ~= Group or Group.gen ~= gen then return end
    if not Group.auto_refresh() then
      Group.stop_timer()
      return
    end
    Group.refresh(false)
  end, true)
end

function Group.stop()
  Group.stop_timer()
  if Group.handler and type(killAnonymousEventHandler) == "function" then
    pcall(killAnonymousEventHandler, Group.handler)
  end
  Group.handler = nil
end

function Group.configure()
  Group.stop()
  if type(registerAnonymousEventHandler) == "function" then
    Group.handler = registerAnonymousEventHandler("sysConnectionEvent", function()
      if Group.auto_refresh() then Group.refresh(false) end
    end)
  end
  if Group.auto_refresh() then
    Group.start_timer()
    Group.refresh(false)
  end
  Group.refresh_labels()
end

function Group.toggle_auto()
  local st = settings_table()
  local new = not (st.auto_refresh ~= false)
  st.auto_refresh = new
  if type(sowvar) == "table" and type(sowvar.sowui) == "table"
     and type(sowvar.sowui.group) == "table" then
    sowvar.sowui.group.auto_refresh = new
  end
  local U = sowui.ui
  if U and type(U.persist) == "function" then pcall(U.persist) end
  if new then
    Group.start_timer()
    Group.refresh(false)
  else
    Group.stop_timer()
  end
  Group.refresh_labels()
end

function Group.on_rip()
  if not Group.auto_refresh() then return end
  local gen = Group.gen
  tempTimer(0.3, function()
    if sowui.group ~= Group or Group.gen ~= gen then return end
    if Group.auto_refresh() then Group.refresh(false) end
  end)
end

return Group
