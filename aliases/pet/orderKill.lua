-- regex: ^уу (.+)$
-- name: orderKill
-- group: pet
-- order: 3
-- active: yes

local target = matches[2]
send("прик все у " .. target)
