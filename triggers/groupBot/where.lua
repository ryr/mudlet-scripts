-- regex: ^([^\["]*)Сейчас вы находитесь в зоне "(?<location>.+)"\.
-- regex: ^\[ Северная Стая\]: (?<name>[^:]+): где$
-- name: where
-- group: groupBot
-- order: 6
-- active: yes

local name = false
if matches.name then
  for k, v in pairs(sowvar.leader_table) do
    if matches.name == v then
      name = v
    end
  end
end

if name then
  sowvar.send_location = true
  send("где")
else
  sowvar.where_location = matches.location
  if sowvar.send_location then
    send("кг я в \"" .. sowvar.where_location .. "\"")
    sowvar.send_location = false
  end
end
