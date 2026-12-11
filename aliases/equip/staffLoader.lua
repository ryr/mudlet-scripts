-- regex: ^заряжай$
-- name: staffLoader
-- group: equip
-- order: 7
-- active: yes

sowvar.is_staff_loading = true

send("аф")

local delay = 0.5
tempTimer(delay, function()
  if sowvar.is_staff_loading then
    sow.sendUnique(
      "сня " .. sowvar.hold,
      "взя " .. sowvar.staff_ingr .. " " .. sowvar.bag,
      "оде " .. sowvar.staff_ingr,
      "посох",
      "сня " .. sowvar.staff_ingr,
      "поло " .. sowvar.staff_ingr .. " " .. sowvar.bag,
      "оде " .. sowvar.hold
    )
  end
end)
