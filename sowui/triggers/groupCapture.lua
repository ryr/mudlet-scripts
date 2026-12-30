-- regex: ^(.*)$
-- name: groupCapture
-- group: sowuiGroup
-- order: 10
-- active: yes

-- Каждая строка основного вывода: модуль sowui.group сам решает, наша ли
-- это таблица «пгр номер здор …», и удаляет её строки из main.
local G = sowui and sowui.group
if G and type(G.on_line) == "function" then
  G.on_line(matches[1] or "")
end
