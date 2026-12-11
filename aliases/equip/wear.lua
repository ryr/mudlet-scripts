-- regex: ^\+сет$
-- name: wear
-- group: equip
-- order: 1
-- active: yes

sendAll(
  "сня все",
  "забра :сет все",
  "одеть все",
  "забра все4.фля.разру.зак",
  "забра все5.охран.свит",
  "забра все7.осво",
  "забра все5.панац",
  "забра все5.закл.камн"
)

if sowvar.is_necromancer then
  sendAll(
    "забра :ингр " .. sowvar.bag,
    "забра :ингр все20." .. sowvar.staff_ingr,
    "полож все." .. sowvar.staff_ingr .. " " .. sowvar.bag
  )
end
				
