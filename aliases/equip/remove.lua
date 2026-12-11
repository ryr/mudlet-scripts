-- regex: ^\-сет$
-- name: remove
-- group: equip
-- order: 2
-- active: yes

if sowvar.is_necromancer then
  sendAll(
    "взя все." .. sowvar.staff_ingr .. " " .. sowvar.bag,
    "сдать :ингр все." .. sowvar.staff_ingr,
    "сдать :ингр " .. sowvar.bag
  )
end

sendAll(
  "одеть все",
  "сдать все",
  "сня все",
  "сдать :сет все"
)
	
