-- regex: ^Вы произнесли магические слова '(?<spell>.+)'( \( сила \d+% \))?\.\.\.
-- name: nextFrag
-- group: caster/rotation
-- order: 1
-- active: yes

if sow.caster.rotator.hasKey(matches.spell) then
  sow.caster.rotator.next()
end

if not sowvar.is_fighting then
  return
end

if sowvar.auto_assist and sow.caster.rotator.hasKey(matches.spell) then
  send(sow.getAttack())
end
