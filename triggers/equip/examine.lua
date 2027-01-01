-- regex: [^"]?Предмет '(?<equip>[^\[*<]+?)(?:\s+[* <>]+)?(?:\s+\[[^\]]+\])?', Тип предмета: [^\s]+( \[Триггер\])?$
-- name: examine
-- group: equip
-- order: 3
-- active: yes

if matches.equip ~= "-" then
  sowvar.item = matches.equip:gsub(" ", ".")
end
