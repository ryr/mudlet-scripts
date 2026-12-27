-- regex: ^аа(?!\s*ф\s*$)\s*(.*)$
-- name: skillAttack
-- group: misc
-- order: 5
-- active: yes

-- алиас для меткого выстрела
local target = matches[2]
send(sowvar.attackSkill .. " " .. target)
