-- regex: ^(?<name>[А-ЯЁа-яё]+) вступил(а)? в бой на стороне [А-ЯЁа-яё]+\.$
-- regex: ^(?<name>[А-ЯЁа-яё]+) завалил(а)? .+ на землю сокрушающим ударом!  \.\.\.\[\d+\]
-- name: assist
-- group: group
-- order: 4
-- active: yes

if sowvar.is_fighting == true then
  return
end

for _, v in pairs(sowvar.assist_who) do
  if matches.name == v then
    sow.sendUnique("встат", "пом")
    return
  end
end
