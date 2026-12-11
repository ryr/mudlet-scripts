-- name: autoAttackCaster
-- group: (root)
-- order: 5
-- active: yes

-- Ротатор заклинаний.
-- list     — таблица вида { { num = 1, key = "доминирование", value = "доминирование" }, ... }
-- rotation — порядок шагов по полю num: строка "2 1 3" (разделители любые),
--            таблица чисел {2, 1, 3} или nil (тогда идём по порядку list).
--            Номера, которых нет в list, пропускаются (rotator.unknownNums).
-- Своя ротация из скрипта игрока — см. Caster.set_rotation ниже.
function sow.createRotator(list, rotation)
    local total = #list

    -- индекс по полю num: byNum[num] = элемент таблицы
    local byNum = {}
    for i = 1, total do
        local item = list[i]
        if item.num ~= nil then
            byNum[item.num] = item
        end
    end

    -- разбор последовательности в массив элементов таблицы
    local function buildSequence(rotationSpec)
        local sequence = {}
        local unknownNums = {}

        local function addNum(rawNum)
            local num = tonumber(rawNum)
            if num == nil then return end
            local item = byNum[num]
            if item == nil then
                unknownNums[#unknownNums + 1] = num
                return
            end
            sequence[#sequence + 1] = item
        end

        if type(rotationSpec) == "table" then
            for i = 1, #rotationSpec do
                addNum(rotationSpec[i])
            end
        elseif rotationSpec ~= nil then
            for token in tostring(rotationSpec):gmatch("%d+") do
                addNum(token)
            end
        end

        return sequence, unknownNums
    end

    local sequence, unknownNums = buildSequence(rotation)

    -- нет валидной ротации — работаем по порядку таблицы (как раньше)
    if #sequence == 0 then
        sequence = {}
        for i = 1, total do
            sequence[i] = list[i]
        end
    end

    local count = #sequence

    local rotator = {
        index = 1,
        unknownNums = unknownNums,
    }

    -- 1. Следующий элемент (по кругу, в порядке ротации)
    function rotator.next()
        if count == 0 then return nil end
        rotator.index = rotator.index % count + 1
        local item = sequence[rotator.index]
        return item.value
    end

    -- 2. Текущий элемент (или первый, если еще не шагали)
    function rotator.current()
        if count == 0 then return nil end
        local currentIndex = rotator.index
        if currentIndex < 1 or currentIndex > count then currentIndex = 1 end
        local item = sequence[currentIndex]
        return item.value
    end

    -- 3. Сброс
    function rotator.reset()
        rotator.index = 1
    end

    -- 4. Перезадать ротацию (строка "3 1 2" или таблица {3, 1, 2}).
    --    Если валидных номеров нет, текущая ротация не меняется.
    --    Возвращает ok, unknownNums.
    function rotator.setRotation(newRotation)
        local newSequence, newUnknownNums = buildSequence(newRotation)
        if #newSequence == 0 then
            return false, newUnknownNums
        end

        sequence = newSequence
        count = #sequence
        rotator.unknownNums = newUnknownNums
        rotator.index = 1
        return true, newUnknownNums
    end

    -- 5. Количество шагов в ротации
    function rotator.size()
        return count
    end

    -- 6. Текущая ротация: массив шагов { num, key, value } в порядке кастов
    function rotator.steps()
        local steps = {}
        for i = 1, count do
            local item = sequence[i]
            steps[i] = { num = item.num, key = item.key, value = item.value }
        end
        return steps
    end

    -- 7. Все доступные для ротации заклинания (в порядке таблицы)
    function rotator.available()
        local items = {}
        for i = 1, total do
            local item = list[i]
            items[i] = { num = item.num, key = item.key, value = item.value }
        end
        return items
    end

    -- 8. Проверка, есть ли ключ в ротации (только шаги ротации)
    function rotator.hasKey(searchKey)
        for i = 1, count do
            if sequence[i].key == searchKey then
                return true
            end
        end
        return false
    end

    return rotator
end

-- Ротатор — объект с методами, к нему обращаются несколько файлов
-- (autoAttack.lua, triggers/caster/rotation/*), поэтому живёт в модуле `caster`
-- (в sowvar он не попадает, как и любой другой код).
local Caster = sow.module("caster")

-- Пересобрать ротатор, если в профиле остался объект прежней версии createRotator
-- (без steps/setRotation) — бывает после перезагрузки одного autoAttackCaster.lua.
-- Создаёт ротатор и с нуля: значения по умолчанию и таблица ротации заданы в
-- scripts/sow.lua (order 1), который грузится раньше этого скрипта.
local function ensureSpellRotator()
    if type(Caster.rotator) == "table"
        and type(Caster.rotator.setRotation) == "function"
        and type(Caster.rotator.steps) == "function"
        and type(Caster.rotator.available) == "function" then
        return true
    end

    local rotationTable = sowvar.spell_rotation_table or sowvar.necr_rotation_table
    if type(rotationTable) ~= "table" then
        return false
    end

    Caster.rotator = sow.createRotator(rotationTable, sowvar.spell_rotation or sowvar.default_necr_rotation)
    return true
end

-- создаём ротатор сразу: без него бой и алиасы ротации не работают
ensureSpellRotator()

-- рот [номера] — задать порядок ротации по num из spell_rotation_table;
-- без номеров — показать текущую ротацию (алиас "рот" в aliases/caster/rotation.lua).
-- for_group = true → сообщения уходят в группу (send("гг ...")), иначе в консоль (cecho).
function sow.setSpellRotation(rotation, for_group)
  local function notify(kind, msg)
    if for_group then
      send("гг " .. msg)
      return
    end

    local color = "<green>"
    if kind == "error" then
      color = "<red>"
    elseif kind == "warn" then
      color = "<orange>"
    end
    cecho(color .. "[Ротация]<reset> " .. msg .. "\n")
  end

  if not ensureSpellRotator() then
    notify("error", "ротатор не загружен — перезагрузите scripts/sow.lua")
    return
  end

  -- "1.доминирование 2.оковы тьмы ..." — шаги с названиями
  local function rotationLabel(steps)
    local parts = {}
    for i = 1, #steps do
      parts[i] = tostring(steps[i].num) .. "." .. steps[i].key
    end
    return table.concat(parts, " ")
  end

  if rotation == nil or rotation == "" then
    notify("info", "текущая ротация: " .. rotationLabel(Caster.rotator.steps()))
    notify("info", "доступные заклинания: " .. rotationLabel(Caster.rotator.available()))
    return
  end

  local ok, unknown = Caster.rotator.setRotation(rotation)
  if not ok then
    notify("error", "нет известных заклинаний в \"" .. tostring(rotation) .. "\"")
    return
  end

  sowvar.spell_rotation = tostring(rotation)
  if #unknown > 0 then
    notify("warn", "неизвестные номера: " .. table.concat(unknown, ", "))
  end
  notify("info", "ротация: " .. rotationLabel(Caster.rotator.steps()))
end

-- Своя ротация: пересобрать ротатор из явной таблицы (для скриптов игрока).
--   sow.caster.set_rotation({
--     { num = 1, key = "гроза", value = "гроза" },
--   }, "1")
-- list     — { { num, key, value }, … }:
--            key   — как заклинание приходит в «Вы произнесли магические слова '…'»
--                    (по нему nextFrag понимает, что каст прошёл, и берёт следующий шаг),
--            value — что уходит после «колд »,
--            num   — номер шага для порядка rotation;
-- rotation — "1 2 3", { 1, 2, 3 } или nil (тогда порядок таблицы).
-- Профиль не меняется: держится до перезапуска профиля или до нового вызова.
-- Возвращает ok, unknownNums (при ошибке — false, текст).
function Caster.set_rotation(list, rotation)
  if type(list) ~= "table" then
    return false, "ожидалась таблица { { num, key, value }, … }"
  end
  local rotator = sow.createRotator(list, rotation)
  if rotator.size() == 0 then
    return false, "пустая ротация"
  end
  Caster.rotator = rotator
  return true, rotator.unknownNums
end

-- =====================================================================
-- СБРОС РОТАЦИИ ПРИ СМЕНЕ КОМНАТЫ
-- =====================================================================
-- msdp.ROOM приходит на каждую смену комнаты, но может повториться и для той
-- же комнаты (look/повторный REPORT), поэтому сбрасываем только когда реально
-- сменился VNUM — иначе ротация обнулялась бы посреди боя.

-- id обработчика живёт в модуле, а не в профиле: id умирают вместе с Lua-состоянием,
-- а сохранённый в данных старый id после перезагрузки указывает на чужой обработчик
if Caster.roomHandlerID then
    killAnonymousEventHandler(Caster.roomHandlerID)
    Caster.roomHandlerID = nil
end

Caster.roomHandlerID = registerAnonymousEventHandler("msdp.ROOM", function()
    if not Caster.rotator then return end            -- sow.lua ещё не загружен

    local room = msdp and msdp.ROOM
    local vnum = room and room.VNUM
    if vnum ~= nil then
        vnum = tostring(vnum)
        if vnum == sowvar.casterLastRoomVnum then return end
        sowvar.casterLastRoomVnum = vnum
    end

    sowvar.is_spell_rotating = false
    Caster.rotator.reset()
end)
