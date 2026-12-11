-- regex: ^Вы не смогли удержать (.+) и выронили е(е|го) на землю\.$
-- name: disarm
-- group: affects
-- order: 4
-- active: yes

echo(" ------------- [ DISARM ]")

sow.sendWithClear(
  "взят " .. sowvar.weapon,
  "взят " .. sowvar.hold,
  "оде все",
  "пом"
)
sow.disableClear()
