-- name: autoAssistLabel
-- group: (root)
-- order: 3
-- active: yes

-- Плашка BOT: ON/OFF (пакет sowui, отдельно от sow/sowbot).
sow = sow or {}
sowvar = sowvar or {}
-- Инициализация переменной (дефолт совпадает с scripts/sow.lua)
if sowvar.auto_assist == nil then sowvar.auto_assist = true end

-- При перезагрузке скрипта убираем старую плашку с тем же именем.
local old_assist = Geyser.windowList and Geyser.windowList["assistLabel"]
if old_assist then pcall(function() old_assist:delete() end) end

-- Создаем контейнер в правом верхнем углу (шириной 120px и высотой 30px)
-- Отступ справа: "-200px" (минус означает отсчет от правой границы)
-- Отступ сверху: "10px"
-- Плашка нужна только этому скрипту, поэтому держим её локально (в sowvar не кладём)
local assistLabel = Geyser.Label:new({
  name = "assistLabel",
  x = "-540px",
  y = "10px",
  width = "60px",
  height = "30px",
})

-- Функция для обновления текста и цвета
function sow.updateAssistLabel()
  if sowvar.auto_assist then
    assistLabel:echo("<center><font color='black'><b>BOT: ON</b></font></center>")
    assistLabel:setStyleSheet([[
      background-color: rgb(0, 220, 0);
      border: 2px solid darkgreen;
      border-radius: 5px;
    ]])
  else
    assistLabel:echo("<center><font color='white'><b>BOT: OFF</b></font></center>")
    assistLabel:setStyleSheet([[
      background-color: rgb(200, 0, 0);
      border: 2px solid darkred;
      border-radius: 5px;
    ]])
  end
end

-- Функция переключения. Нужна только этой плашке, поэтому локальная: в sow её
-- держать незачем (внешних вызовов нет)
local function toggleAutoAssist()
  sowvar.auto_assist = not sowvar.auto_assist
  sow.updateAssistLabel()
end

-- Привязываем клик к функции. Передаём саму функцию, а не строку "toggleAutoAssist":
-- строку Mudlet компилирует в глобальном окружении (`return toggleAutoAssist(...)`)
-- — получилось бы attempt to call a nil value.
assistLabel:setClickCallback(toggleAutoAssist)

-- Отображаем начальное состояние
sow.updateAssistLabel()
	
