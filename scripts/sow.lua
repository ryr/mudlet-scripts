-- name: sow
-- group: (root)
-- order: 1
-- active: yes

-- sowvar  — ТОЛЬКО данные профиля: sowvar.group_count, sowvar.assist_who, sowvar.is_necromancer…
--         Сохраняются Mudlet'ом как группа переменных `sowvar` (видно и правится в Variables).
-- sow     — ТОЛЬКО код: функции (sow.sendWithClear, sow.getAttack, …) и модули
--         (sow.MudMapper, sow.GroupEquipmentLook, sow.caster с ротатором).
--         В профиль не попадает: это обычная глобальная таблица в памяти.
--
-- Разделение обязательно, а не стилистика: одна функция внутри сохраняемой таблицы
-- делает недостоверной всю глобальную переменную (LuaInterface: «one member the save
-- cannot carry makes all of it untrustworthy»), и тогда перестают сохраняться новые
-- поля. Пока код не кладут в `sowvar`, всё сохраняется само.
--
-- Грузится первой (order 1), поэтому обе таблицы существуют до остальных скриптов;
-- здесь же задаются значения по умолчанию. Корень `sowvar` в профиле заводит установка
-- пакета (`make install-package`): без него Mudlet не пишет поля sowvar.* — он сохраняет
-- только переменные из своей модели.
-- `sow = sow or {}` — глобал, поэтому код и состояние модулей переживают перезагрузку
-- скриптов (например `make install-package`) без всяких переносов.

sowvar = sowvar or {}
sow = sow or {}

-- Модуль: таблица с методами и её состоянием (sow.MudMapper, sow.GroupEquipmentLook, sow.caster).
-- Кладём именно в sow: попади она в `sowvar` — сломала бы сохранение (см. выше).
function sow.module(name)
  sow[name] = sow[name] or {}
  return sow[name]
end

-- =====================================================================
-- Значения по умолчанию. `sowvar.x = sowvar.x or <default>` — профиль главнее: если
-- значение уже есть, оно не затирается. Ротатор заклинаний создаётся в
-- autoAttackCaster.lua (там определён sow.createRotator и он грузится позже).
-- =====================================================================

sowvar.char_name = sowvar.char_name or ""
sowvar.clan_name = sowvar.clan_name or ""
-- лидеры/ассисты по умолчанию — из сохранённых значений профиля; если в
-- профиле уже есть таблица, она остаётся главнее
sowvar.leader_table = sowvar.leader_table or {
    ["Денар"] = "Денар",
    ["Дэзжи"] = "Дэзжи",
    ["Карис"] = "Карис",
    ["Кевлин"] = "Кевлин",
    ["Лианель"] = "Лианель",
    ["Мералион"] = "Мералион",
    ["Мряка"] = "Мряка",
    ["Мэлирена"] = "Мэлирена",
    ["Олирон"] = "Олирон",
    ["Стоуэр"] = "Стоуэр",
    ["Съезо"] = "Съезо",
    ["Сьерон"] = "Сьерон",
    ["Тадия"] = "Тадия",
    ["Штыра"] = "Штыра",
    ["Элронг"] = "Элронг",
    ["Эригон"] = "Эригон",
}
sowvar.assist_who = sowvar.assist_who or {
    ["Аниен"] = "Аниен",
    ["Арлиша"] = "Арлиша",
    ["Дакус"] = "Дакус",
    ["Далэрис"] = "Далэрис",
    ["Делг"] = "Делг",
    ["Денар"] = "Денар",
    ["Дэзжи"] = "Дэзжи",
    ["Зорон"] = "Зорон",
    ["Карис"] = "Карис",
    ["Кевлин"] = "Кевлин",
    ["Кейб"] = "Кейб",
    ["Кофл"] = "Кофл",
    ["Крайс"] = "Крайс",
    ["Кэлбо"] = "Кэлбо",
    ["Лианель"] = "Лианель",
    ["Мералион"] = "Мералион",
    ["Мряка"] = "Мряка",
    ["Муувен"] = "Муувен",
    ["Мэлирена"] = "Мэлирена",
    ["Наала"] = "Наала",
    ["Олирон"] = "Олирон",
    ["Ранго"] = "Ранго",
    ["Рильнар"] = "Рильнар",
    ["Сателайза"] = "Сателайза",
    ["Стоуэр"] = "Стоуэр",
    ["Съезо"] = "Съезо",
    ["Сьерон"] = "Сьерон",
    ["Тадия"] = "Тадия",
    ["Тэйрос"] = "Тэйрос",
    ["Цвахер"] = "Цвахер",
    ["Штыра"] = "Штыра",
    ["Элронг"] = "Элронг",
    ["Элсэри"] = "Элсэри",
}
sowvar.target_table = sowvar.target_table or {}
sowvar.auto_assist = sowvar.auto_assist or true

-- класс персонажа и флаги классов: их выставляет триггер autoEnter/character
-- по карте из .env (MUD_CHARS=Имя:класс), проверка идёт по sowvar.char_class
sowvar.char_class = sowvar.char_class or ""
sowvar.is_warrior = sowvar.is_warrior or false
sowvar.is_barbarian = sowvar.is_barbarian or false
sowvar.is_ranger = sowvar.is_ranger or false
sowvar.is_thief = sowvar.is_thief or false
sowvar.is_paladin = sowvar.is_paladin or false
sowvar.is_dk = sowvar.is_dk or false
sowvar.is_mage = sowvar.is_mage or false
sowvar.is_druid = sowvar.is_druid or false
sowvar.is_healer = sowvar.is_healer or false
sowvar.is_necromancer = sowvar.is_necromancer or false

-- контейнер для ингридиентов
sowvar.bag = sowvar.bag or "ххх"

-- кол-во игроков/петов в группе (считается по таблице sowui.group)
sowvar.group_count = sowvar.group_count or 1
sowvar.pet_count = sowvar.pet_count or 0
-- имена петов: список всегда задаётся кодом (для подсчёта по таблице группы,
-- только Рядом)
sowvar.pet_names = {
  "носферату", "кракен", "дух мироздания", "грозовой гигант", "драколич", "огненный дракон",
  "смертельный вихрь", "ожившая скала", "дух дракона", "дракон", "водяной змей",
}

-- ингредиент для посоха
sowvar.staff_ingr = sowvar.staff_ingr or "ххх"
-- признак зарядки посоха
sowvar.is_staff_loading = false
-- признак проверки уже заряженного посоха
sowvar.staff_affect_checked = false

sowvar.pet_ingr = ""
if sowvar.is_necromancer then
  sowvar.pet_ingr = sowvar.staff_ingr
end

sowvar.loot_ingrs = sowvar.loot_ingrs or false

-- ротация заклинаний
sowvar.necr_rotation_table = {
  { num = 1, key = "доминирование",   value = "доминирование" },
  { num = 2, key = "оковы тьмы",      value = "оковы.тьмы" },
  { num = 3, key = "облако яда",      value = "облако.яда" },
  { num = 4, key = "оковы безмолвия", value = "оковы.безмолвия" },
  { num = 5, key = "массовый вред",   value = "масс.вред" },
  { num = 6, key = "волна ужаса",     value = "волна.ужаса" },
}
sowvar.default_necr_rotation = "1 2 3 4 5"

-- текущая ротация заклов
sowvar.spell_rotation_table = sowvar.necr_rotation_table
sowvar.spell_rotation = sowvar.default_necr_rotation
-- признак того идет сейчас ротация или нет
sowvar.is_spell_rotating = sowvar.is_spell_rotating or false

-- признак окончания текстового блока (вывод статусной строки)
sowvar.status_reached = false

-- признак проверки на аффект "украсть душу"
sowvar.check_soul_stealer = false

cecho("<green>[sowvar]<reset> таблица и значения по умолчанию загружены.\n")

local flags = {}
if sowvar.is_mage       then flags[#flags+1] = "маг" end
if sowvar.is_dk         then flags[#flags+1] = "дк" end
if sowvar.is_necromancer then flags[#flags+1] = "некромант" end
if sowvar.is_ranger     then flags[#flags+1] = "следопыт" end
if sowvar.is_thief      then flags[#flags+1] = "вор" end
if sowvar.is_warrior    then flags[#flags+1] = "воин" end
if sowvar.is_barbarian  then flags[#flags+1] = "варвар" end
if sowvar.is_paladin    then flags[#flags+1] = "паладин" end
if sowvar.is_druid      then flags[#flags+1] = "друид" end
if sowvar.is_healer     then flags[#flags+1] = "лекарь" end

-- 4. Собираем имена из таблиц
local function names(tbl)
    local list = {}
    for k, _ in pairs(tbl) do
        list[#list+1] = tostring(k)
    end
    table.sort(list)
    return list
end

local leaders = names(sowvar.leader_table)
local assists = names(sowvar.assist_who)

cecho("<green>[sow]<reset> Имя: " .. tostring(sowvar.char_name or "(не задано)") .. "\n")
cecho("<green>[sow]<reset> Класс: " .. (sowvar.char_class ~= "" and sowvar.char_class or "(не определён)") .. "\n")
if #flags > 0 then
    cecho("<green>[sow]<reset> Флаги: " .. table.concat(flags, ", ") .. "\n")
else
    cecho("<green>[sow]<reset> <yellow>Флаги не установлены — класс не определён!\n")
end
cecho("<green>[sow]<reset> group_count: " .. tostring(sowvar.group_count) .. ", pet_count: " .. tostring(sowvar.pet_count) .. "\n")
cecho("<green>[sow]<reset> auto_assist: " .. tostring(sowvar.auto_assist) .. "\n")

if #leaders > 0 then
    cecho("<green>[sow]<reset> Лидеры (" .. #leaders .. "): " .. table.concat(leaders, ", ") .. "\n")
else
    cecho("<green>[sow]<reset> Лидеры: (пусто)\n")
end

if #assists > 0 then
    cecho("<green>[sow]<reset> Ассист (" .. #assists .. "): " .. table.concat(assists, ", ") .. "\n")
else
    cecho("<green>[sow]<reset> Ассист: (пусто)\n")
end

if sow.getAttack then
    local ok, atk = pcall(sow.getAttack)
    if ok then
        cecho("<green>[sow]<reset> getAttack(): " .. (atk ~= "" and atk or "(пусто)") .. "\n")
    else
        cecho("<green>[sow]<reset> <yellow>getAttack() ошибка: " .. tostring(atk) .. "\n")
    end
end
