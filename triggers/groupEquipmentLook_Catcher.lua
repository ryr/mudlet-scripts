-- regex: ^(.*)$
-- name: groupEquipmentLook_Catcher
-- group: (root)
-- order: 1
-- active: yes

local line = matches[1]
if line and line ~= "" and sow.GroupEquipmentLook then
  sow.GroupEquipmentLook.onIncoming(line)
end
