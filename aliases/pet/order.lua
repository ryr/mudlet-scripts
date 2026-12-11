-- regex: ^п (.+)$
-- name: order
-- group: pet
-- order: 1
-- active: yes

local target = matches[2]
send("прик все " .. target)
				
