-- exact: Введите имя своего пользователя, или "новый" для создания нового: 
-- command: ${MUD_ACCOUNT};${MUD_PASSWORD}
-- name: login
-- group: autoEnter
-- order: 2
-- active: yes

if not sowui.chat:hasTab("Clan") then
  sowui.chat:addTab("Clan")
end
sowui.chat:switchTab("All")
