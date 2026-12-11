-- regex: ^\s<(?<slot>[^>]+)>\s+(?<equip>[^\[*<]+?)(?:\s+[* <> ]+)?(?:\s+\[[^\]]+\])?(?:\s+\.\.\..+)?$
-- name: equipDetect
-- group: equip
-- order: 1
-- active: yes

if sowvar.status_reached then
  return
end

if matches.equip ~= "-" then
  local equip = matches.equip:gsub(" ", ".")
  if matches.slot == "в левой руке" then
    sowvar.hold = equip
  elseif matches.slot == "в правой руке" or matches.slot == "в обеих руках" then
    sowvar.weapon = equip
  end
  
  table.insert(sowvar.equip_table, equip)
  if sowvar.set_timer_table[equip] then
    echo(" -- [ " .. sowvar.set_timer_table[equip] .. " ]")
  end
end
