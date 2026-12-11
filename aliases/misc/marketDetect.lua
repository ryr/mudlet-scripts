-- regex: ^бх (?<params>.+)$
-- name: marketDetect
-- group: misc
-- order: 3
-- active: yes

sowvar.exchange_detect = true
sowvar.lot_params = matches.params
sowvar.lot_table[sowvar.lot_params] = {}

send("бирж " .. matches.params)
