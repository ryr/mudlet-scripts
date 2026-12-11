-- regex: ^   Метка (?<num>.+)(?<postfix>ого|его) кольца остановилась на .+ и вспыхнула\.$
-- name: кольца
-- group: zones/Логовище орды
-- order: 1
-- active: no

local ending = ""
if matches.postfix == "ого" then
  ending = "ое"
else
  ending = "е"
end

send("остановить " .. matches.num .. ending .. " кольцо")
