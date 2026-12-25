-- regex: ^\[\s+(?<group>[А-ЯЁа-яё ]+)\]: (?<name>[^:]+): (?<msg>.+)$
-- name: clanChat
-- group: misc
-- order: 4
-- active: yes

local group_color = "<goldenrod>"
local group = matches.group
if matches.group == "Союзники" then
    group = "Союз"
    group_color = "<aquamarine>"
elseif matches.group == sowvar.clan_name then
    group = "Клан"
    group_color = "<turquoise>"
end

local line = group_color .. "[" .. group .. "]<reset> <white>" .. matches.name .. ":<reset> " .. matches.msg .. "\n"
demonnic.chat:cecho("Clan", line)
