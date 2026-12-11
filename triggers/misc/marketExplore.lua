-- regex: ^[\s|\*]+(?<item_id>\d+)\. \[\s*\d+\] \(\s*[0-9]+\) .+$
-- name: marketExplore
-- group: misc
-- order: 16
-- active: yes

if sowvar.exchange_detect then
  send("б х " .. matches.item_id)
end

if sowvar.lot_params ~= nil and sowvar.lot_table[sowvar.lot_params] and sowvar.lot_table[sowvar.lot_params][matches.item_id] then
  echo(" -- " .. sowvar.lot_table[sowvar.lot_params][matches.item_id])
end
				
