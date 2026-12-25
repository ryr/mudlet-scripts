-- regex: ^л\-\- (?<char>[А-ЯЁа-яё]+)$
-- name: removeLeader
-- group: groupBot
-- order: 5
-- active: yes

sowvar.leader_table[matches.char] = nil

local names = ""
for k, v in pairs(sowvar.leader_table) do
  names = names .. " " .. v
end

echo("\r\nВами управляют:" .. names)
send("")
