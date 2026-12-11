-- regex: ^Вы приняты в группу .+\.
-- name: reset
-- group: caster/rotation
-- order: 2
-- active: yes

sow.caster.rotator.setRotation(sowvar.spell_rotation)
sow.setSpellRotation(nil, true)
send("гг пример: сказ " .. sowvar.char_name .. " !рот 6 1 2 5, инфо по ротации: гг !рот")
