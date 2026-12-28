-- name: mapperLabel
-- group: (root)
-- order: 4
-- active: yes

-- Создайте скрипт:
-- name: MapperLabel
-- body:
-- =====================================================================
-- MapperLabel — кликабельная плашка-переключатель маппинга generic_mapper
-- =====================================================================
-- Управляет флагом map.mapping (тем же, что включает/выключает обычный
-- "mapping mode" generic_mapper: создание новых комнат по ходу движения).
-- Плашка ставится справа от плашки BOT и меняет цвет/текст по состоянию.
--
-- Требования: пакет generic_mapper (глобальный объект map).
-- Установка: отдельный скрипт Mudlet, имя скрипта любое (например MapperLabel),
-- в тело скрипта вставляется всё, что ниже. Порядок загрузки с MudMapper
-- не важен: плашка сама ждёт появления map.

-- Создаем плашку для маппинга (generic_mapper), справа от BOT.
-- BOT-плашка занимает x = -540..-480, поэтому тут отступ ~15px.
-- Плашка нужна только этому скрипту, поэтому держим её локально (в sowvar не кладём).
sow = sow or {}
sowvar = sowvar or {}
-- При перезагрузке скрипта убираем старую плашку с тем же именем.
local old_mapper = Geyser.windowList and Geyser.windowList["mapperLabel"]
if not old_mapper and sowui and sowui.ui and sowui.ui.badgeLabels then
  old_mapper = sowui.ui.badgeLabels["mapperLabel"]
end
if old_mapper then pcall(function() old_mapper:delete() end) end

local mapperLabel = Geyser.Label:new({
  name = "mapperLabel",
  x = "-620px",
  y = "10px",
  width = "28px",
  height = "24px",
})

-- кэш последнего отрисованного состояния (чтобы не перерисовывать без нужды)
local mapperLabelLastState = nil

-- Запись состояния маппинга. Нужна только этой плашке — держим локально.
-- В generic_mapper поле map.mapping защищено метатаблицей, поэтому пишем
-- через map.set("mapping", ...) — так же, как MudMapper.set_mapping().
local function setMapperState(on)
  if not map then return false end
  if map.set then
    map.set("mapping", on)
  else
    map.mapping = on   -- fallback, если generic_mapper ещё не настроил метатаблицу
  end
  return true
end

-- Функция для обновления текста и цвета
function sow.updateMapperLabel()
  local on = map and (map.mapping == true)
  if on == mapperLabelLastState then return end   -- состояние не менялось — ничего не делаем
  mapperLabelLastState = on

  mapperLabel:echo("<center><b>M</b></center>", on and "black" or "white")
  if on then
    mapperLabel:setStyleSheet([[
      background-color: rgb(0, 160, 255);
      border: 2px solid darkblue;
      border-radius: 4px;
      padding: 0px;
      margin: 0px;
    ]])
    pcall(function() mapperLabel:setToolTip("MAP: ON", 3) end)
  else
    mapperLabel:setStyleSheet([[
      background-color: rgb(120, 120, 120);
      border: 2px solid #444444;
      border-radius: 4px;
      padding: 0px;
      margin: 0px;
    ]])
    pcall(function() mapperLabel:setToolTip("MAP: OFF", 3) end)
  end
end

-- Функция переключения. Нужна только этой плашке — локальная.
local function toggleMapper()
  if not map then return end
  local on = not (map.mapping == true)
  setMapperState(on)
  sow.updateMapperLabel()
  cecho("<cyan>[MAP]<reset> маппинг: " ..
    (on and "включён" or "выключен") .. "\n")
end

-- Привязываем клик к функции. Передаём саму функцию, а не строку "toggleMapper":
-- строку Mudlet компилирует в глобальном окружении (`return toggleMapper(...)`)
-- — получилось бы attempt to call a nil value.
mapperLabel:setClickCallback(toggleMapper)

-- Фоновый опрос: плашка отражает ЛЮБОЕ изменение map.mapping —
-- клик по плашке, спидвок, а также ручные "start mapping"/"stop mapping"
-- generic_mapper. Пока map ещё не загружен, updateMapperLabel() просто
-- ничего не рисует и ждёт.
-- Поколение (mapperLabelPollGen) не даёт размножиться цепочкам таймеров
-- при перезапуске скрипта в Mudlet.
sowvar.mapperLabelPollGen = (sowvar.mapperLabelPollGen or 0) + 1
local mapperLabelPollGeneration = sowvar.mapperLabelPollGen
local function mapperLabelPoll()
  if mapperLabelPollGeneration ~= sowvar.mapperLabelPollGen then return end
  sow.updateMapperLabel()
  tempTimer(0.5, mapperLabelPoll)
end
tempTimer(0.5, mapperLabelPoll)

-- отрисовать актуальное состояние сразу, если map уже доступен
sow.updateMapperLabel()

-- Программные переключения маппинга (временное выключение на время спидвока
-- в MudMapper.start_walk/end_walk) обновляют плашку мгновенно: mapper.lua
-- вызывает updateMapperLabel(), если она определена.
