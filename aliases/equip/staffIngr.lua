-- regex: ^ип (?<name>.+)$
-- name: staffIngr
-- group: equip
-- order: 6
-- active: yes

sowvar.staff_ingr = matches.name

cecho("\n<cyan>Ингредиент для посоха теперь: " .. sowvar.staff_ingr .. "\n")
				
