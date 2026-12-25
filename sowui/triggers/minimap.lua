-- regex: ^ {29}$
-- regex: ^(?=.*[+|:])[ +|:~/@mMGRO%=$"#?_!\].>v^-]{29}$
-- name: minimap
-- group: minimap
-- order: 10
-- active: yes

-- Строки миникарты из игры («реж карт да»): 29 символов из MAPCH или
-- пустая строка из 29 пробелов. Захват и скрытие — в sowui/minimap.lua.
local MM = sowui and sowui.minimap
if not MM then return end
local line = getCurrentLine() or ""
if line:match("^ +$") then
  MM.on_blank_line()
else
  MM.on_map_line()
end
