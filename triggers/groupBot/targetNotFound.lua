-- regex: ^Вы не видите здесь '(?<target>[^']+)'\.$
-- name: targetNotFound
-- group: groupBot
-- order: 7
-- active: yes

-- Переводим в число. Если там есть буквы или точки (как в "1.цель"), tonumber вернет nil
local target_num = tonumber(matches.target)

if target_num then
  if target_num == sowvar.group_count + sowvar.pet_count + 1 then
    sow.sendUnique(sowvar.attackSkill)
    return
  end
else
  for i = 1, sowvar.target_count do
    if sowvar.target_table[i] == matches.target then
      table.remove(sowvar.target_table, i)
      break
    end
  end
end
				
