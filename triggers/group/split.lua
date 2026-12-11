-- regex: ^(?<name>[^": ]+) неожиданно появил(ся|ась|ось).
-- name: split
-- group: group
-- order: 2
-- active: yes

if sowvar.is_ranger then
  sow.sendUnique("раздел 1")
end
