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

-- кол-во игроков/петов в группе
sowvar.group_count = sowvar.group_count or 1
sowvar.pet_count = sowvar.pet_count or 0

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

cecho("<green>[sowvar]<reset> таблица и значения по умолчанию загружены.\n")

