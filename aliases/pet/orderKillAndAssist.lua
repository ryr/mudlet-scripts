-- regex: ^пп (.+)$
-- name: orderKillAndAssist
-- group: pet
-- order: 2
-- active: yes

local target = matches[2]
send("прик все у " .. target)
send("пом")
