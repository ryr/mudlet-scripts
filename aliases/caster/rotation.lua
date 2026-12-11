-- regex: ^рот(?:\s+(?<rotation>.+))?$
-- name: rotation
-- group: caster
-- order: 1
-- active: yes

-- ^рот(?:\s+(?<rotation>.+))?$

-- рот 3 1 2  — задать порядок ротации (num из spell_rotation_table)
-- рот        — показать текущую ротацию и следующий каст
-- вся логика — в setSpellRotation (autoAttackCaster.lua)

sow.setSpellRotation(matches.rotation, true)
