-- regex: ^Вы вступили в бой на стороне .+\.$
-- exact: Вы уже сражаетесь.
-- name: attack
-- group: groupBot
-- order: 4
-- active: yes

if sowvar.auto_assist then
  sow.sendWithClear(sow.getAttack())
end
