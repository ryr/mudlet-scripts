-- regex: ^(?<name>[^ ]+) сказал(а|о|и)? (?<whom>[^ ]+): "(?<msg>.+)"$
-- name: privateChat
-- group: misc
-- order: 5
-- active: yes

local chat = "Tells"
local group = "Личка"
local group_color = "<purple>"
if matches.whom == "группе" then
  chat = "Group"
  group = "Группа"
  group_color = "<spring_green>"
elseif matches.whom == "всем" then
  chat = "City"
  group = "Всем"
  group_color = "<orange>"
end

local name = matches.name
if matches.whom == "вам" then
  name = matches.name .. " -> вам"
  if matches.text == "тут?" then
    alert(10)
  end
elseif matches.name == "Вы" and matches.whom ~= "всем" and matches.whom ~= "группе" then
  name = matches.name .. " -> " .. matches.whom
end

local line = group_color .. "[" .. group .. "]<reset> <white>" .. name .. ":<reset> " .. matches.msg .. "\n"
demonnic.chat:cecho(chat, line)

