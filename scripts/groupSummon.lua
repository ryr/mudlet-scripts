-- name: groupSummon
-- group: (root)
-- order: 9
-- active: yes
-- =====================================================================
-- groupSummon — призыв членов группы, которые не «Рядом»
-- =====================================================================
-- Используется алиасом «сумм» и ботом (botGroup) после боя.
-- Идёт по sowui.group.rows снизу вверх и отправляет «к призыв <имя>»
-- только для игроков группы:
--   * не себя (sowvar.char_name);
--   * онлайн (без «*» — row.ld == false);
--   * не «Рядом»;
--   * не петы из sowvar.pet_names;
--   * не временно игнорируемых после строки
--     «Вы не можете сейчас призвать <имя>.»
-- =====================================================================

sow = sow or {}
sow.GroupSummon = type(sow.GroupSummon) == "table" and sow.GroupSummon or {}
local M = sow.GroupSummon

M.ignore_seconds = tonumber(M.ignore_seconds) or 120
M.failed = type(M.failed) == "table" and M.failed or {}

local function trim(s)
  return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function lower_text(s)
  local t = trim(s or ""):gsub("%s+", " ")
  local out, i, n = {}, 1, #t
  while i <= n do
    local b = t:byte(i)
    if b >= 65 and b <= 90 then
      out[#out + 1] = string.char(b + 32)
      i = i + 1
    elseif b == 0xD0 and i + 1 <= n then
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
    else
      out[#out + 1] = string.char(b)
      i = i + 1
    end
  end
  return table.concat(out)
end

local function now_time()
  if type(getEpoch) == "function" then
    local ok, v = pcall(getEpoch)
    if ok and tonumber(v) then return tonumber(v) end
  end
  return os.time()
end

-- основа имени без русского окончания (Цвахер/Цвахера, Мряка/Мряку)
local ENDINGS = { "а", "я", "у", "ю", "ы", "и", "е", "ё", "о", "ь" }
local function name_stem(s)
  local t = lower_text(s)
  for _, suffix in ipairs(ENDINGS) do
    if t:sub(-#suffix) == suffix then
      local stripped = t:sub(1, -#suffix - 1)
      return stripped ~= "" and stripped or t
    end
  end
  return t
end

local function row_nearby(row)
  for _, ef in ipairs((type(row) == "table" and row.effects) or {}) do
    if ef.on == true then
      if ef.letter == "Р" or ef.name == "Рядом" or ef.name == "Ряд" then
        return true
      end
    end
  end
  return false
end

local function pet_set()
  local set = {}
  local state = rawget(_G, "sowvar")
  local names = type(state) == "table" and state.pet_names or {}
  for _, name in ipairs(type(names) == "table" and names or {}) do
    local key = lower_text(name)
    if key ~= "" then set[key] = true end
  end
  return set
end

local function clean_failed(now)
  for key, until_at in pairs(M.failed) do
    if tonumber(until_at) and tonumber(until_at) <= now then
      M.failed[key] = nil
    end
  end
end

function M.reset()
  M.failed = {}
end

function M.is_ignored(name, now)
  now = tonumber(now) or now_time()
  clean_failed(now)
  local key = lower_text(name)
  return key ~= "" and M.failed[key] ~= nil
end

local function current_rows()
  local sw = rawget(_G, "sowui")
  local G = type(sw) == "table" and sw.group or nil
  if type(G) == "table" and type(G.rows) == "table" then return G.rows end
  return {}
end

-- сопоставить склонённое имя из сообщения со строкой группы
local function find_row_name(raw, rows)
  local r = lower_text(raw)
  if r == "" then return nil end
  local exact, prefix, stem
  for _, row in ipairs(rows or {}) do
    if type(row) == "table" then
      local name = trim(row.name or "")
      local key = lower_text(name)
      if key ~= "" then
        if key == r then
          exact = name
        elseif r:sub(1, #key) == key or key:sub(1, #r) == r then
          prefix = prefix or name
        elseif name_stem(key) == name_stem(r) then
          stem = stem or name
        end
      end
    end
  end
  return exact or prefix or stem
end

-- запомнить игрока, которого нельзя призвать сейчас
function M.on_fail(raw_name)
  raw_name = trim(raw_name)
  if raw_name == "" then return nil end
  local rows = current_rows()
  local name = find_row_name(raw_name, rows) or raw_name
  local key = lower_text(name)
  if key == "" then return nil end
  local now = now_time()
  clean_failed(now)
  M.failed[key] = now + M.ignore_seconds
  return name
end

-- список имён для призыва в порядке снизу вверх (чистая функция)
function M.eligible(rows, char_name, now)
  rows = type(rows) == "table" and rows or current_rows()
  now = tonumber(now) or now_time()
  clean_failed(now)
  local state = rawget(_G, "sowvar")
  local self_key = lower_text(type(state) == "table" and state.char_name or "")
  if (self_key == nil or self_key == "") and char_name ~= nil then
    self_key = lower_text(char_name)
  elseif char_name ~= nil and lower_text(char_name) ~= "" then
    self_key = lower_text(char_name)
  end
  local pets = pet_set()
  local names, seen = {}, {}
  for i = #rows, 1, -1 do
    local row = rows[i]
    if type(row) == "table" then
      local name = trim(row.name or "")
      local key = lower_text(name)
      if key ~= "" and not seen[key] then
        local skip = false
        if self_key ~= "" and key == self_key then skip = true end
        if row.ld == true then skip = true end
        if row_nearby(row) then skip = true end
        if pets[key] then skip = true end
        if M.failed[key] ~= nil then skip = true end
        if not skip then
          seen[key] = true
          names[#names + 1] = name
        end
      end
    end
  end
  return names
end

function M.commands(rows, char_name, now)
  local cmds = {}
  for _, name in ipairs(M.eligible(rows, char_name, now)) do
    cmds[#cmds + 1] = "к призыв " .. name
  end
  return cmds
end

-- отправить «к призыв <имя>» подходящим игрокам; send_fn — функция отправки
function M.run(opts)
  opts = type(opts) == "table" and opts or {}
  local rows = opts.rows or current_rows()
  local char_name = opts.char_name
  if char_name == nil then
    local state = rawget(_G, "sowvar")
    char_name = type(state) == "table" and state.char_name or ""
  end
  local sender = opts.send or send
  local names = M.eligible(rows, char_name, opts.now)
  local sent = {}
  for _, name in ipairs(names) do
    local cmd = "к призыв " .. name
    local ok = true
    if type(sender) == "function" then
      ok = sender(cmd)
    end
    if ok == false then break end
    sent[#sent + 1] = cmd
  end
  M.last_sent = sent
  return sent
end

return M
