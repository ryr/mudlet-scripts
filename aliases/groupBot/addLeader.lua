-- regex: ^л\+\+ (?<char>[А-ЯЁа-яё]+)$
-- name: addLeader
-- group: groupBot
-- order: 4
-- active: yes

sowvar.leader_table[matches.char] = matches.char

local names = ""
for k, v in pairs(sowvar.leader_table) do
  names = names .. " " .. v
end

echo("\r\nВами управляют:" .. names)
send("")
