-- regex: ^сумка (?<name>.+)$
-- name: bag
-- group: equip
-- order: 5
-- active: yes

sowvar.bag = matches.name

cecho("\n<cyan>Сумка для ингредиентов теперь: " .. sowvar.bag .. "\n")
				
