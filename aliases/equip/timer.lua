-- regex: ^оосм$
-- name: timer
-- group: equip
-- order: 4
-- active: yes

for _, item in pairs(sowvar.equip_table) do
  send("осм " .. item)
end
