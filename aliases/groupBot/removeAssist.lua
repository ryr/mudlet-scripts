-- regex: ^\-\- (?<char>[А-ЯЁа-яё]+)$
-- name: removeAssist
-- group: groupBot
-- order: 3
-- active: yes

sowvar.assist_who[matches.char] = nil

local names = ""
for k, v in pairs(sowvar.assist_who) do
  names = names .. " " .. v
end

echo("\r\nВы ассистите:" .. names)
send("")
