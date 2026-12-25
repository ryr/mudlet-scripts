-- regex: ^\+\+ (?<char>[А-ЯЁа-яё]+)$
-- name: addAssist
-- group: groupBot
-- order: 2
-- active: yes

sowvar.assist_who[matches.char] = matches.char

local names = ""
for k, v in pairs(sowvar.assist_who) do
  names = names .. " " .. v
end

echo("\r\nВы ассистите:" .. names)
send("")
