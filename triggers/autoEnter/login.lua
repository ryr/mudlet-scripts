-- exact: Введите имя своего пользователя, или "новый" для создания нового: 
-- command: ${MUD_ACCOUNT};${MUD_PASSWORD}
-- name: login
-- group: autoEnter
-- order: 2
-- active: yes

if not table.contains(demonnic.chat.consoles, "Clan") then
  demonnic.chat:addTab("Clan")
end
demonnic.chat:switchTab("All")
