-- regex: ^бяку\s*(?<item>.*)$
-- name: summon
-- group: pet
-- order: 4
-- active: yes

sowvar.spell = "к призва.жив"
if sowvar.is_necromancer then
  sowvar.spell = "к подня.нежи"
end

sowvar.item = sowvar.pet_ingr
if matches.item ~= "" then
  sowvar.item = matches.item
end

sendAll(
  "взя " .. sowvar.item .. " " .. sowvar.bag,
  "снять " .. sowvar.hold,
  "держа " .. sowvar.item,
  sowvar.spell,
  "снять " .. sowvar.item,
  "полож " .. sowvar.item .. " " .. sowvar.bag,
  "оде " .. sowvar.hold
)
