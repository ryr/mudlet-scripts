-- regex: ^(?<name>Вы) отравлены\.$
-- regex: ^(?<name>[^:" ]+) забил(ись|ся|ась|ось) в судорогах\.  \.\.\.\[\d+\]$
-- name: poison
-- group: affects
-- order: 8
-- active: yes

echo(" ------------- [ POISON ]")

if matches.name == "Вы" then
  sow.sendWithClear("колд слово.жизн", "пом")
  return
end

if sowvar.auto_assist then
  return
end

if matches.name then
  for k, v in pairs(sowvar.assist_who) do
    if matches.name == v then
      sow.sendWithClear("колд слово.жизн", "пом")
      return
    end
  end
end
