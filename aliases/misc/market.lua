-- regex: ^б (?<params>.+)$
-- name: market
-- group: misc
-- order: 2
-- active: yes

sowvar.lot_params = matches.params

send("бирж " .. matches.params)
			
