-- regex: ^#(\d+) (.+)$
-- name: repeater
-- group: misc
-- order: 1
-- active: yes

local count = tonumber(matches[2])
local command = matches[3]

for i = 1, count do
  send(command)
end
			
