-- name: autoAttack
-- group: (root)
-- order: 4
-- active: yes

sowvar.target_table = {}
sowvar.target_count = sowvar.target_count or 3

sowvar.attackSkill = ""
if sowvar.is_ranger then
  sowvar.attackSkill = "метк"
end

function sow.getAttack()
  if sowvar.antiBotLastSent ~= 0 then
    return ""
  end

  if sowvar.is_necromancer then
    return sow.necrAttack()
  elseif sowvar.is_ranger then
    return sow.rangerAttack()
  end

  return ""
end

function sow.necrAttack()
  sowvar.is_spell_rotating = true
  return "колд " .. sow.caster.rotator.current()
end

function sow.rangerAttack()
  return "отступ;" .. sow.targetShot(sowvar.attackSkill)
end

function sow.targetShot(attack)
  local incoming_targets = ""
  for i = 1, sowvar.target_count do
    incoming_targets = incoming_targets .. " " .. i
  end

  return attack .. sow.getTargets() .. ";" .. attack .. incoming_targets
end

function sow.setTargets(args_str)
  local index = 1
  for word in args_str:gmatch("%S+") do
    if index > 3 then break end

    sowvar.target_table[index] = word
    index = index + 1
  end

  send("гг Заданы цели:" .. sow.getTargets())
end

function sow.getTargets()
  local targets = ""
  
  -- Проверяем, пуста ли таблица (нет первого элемента)
  if sowvar.target_table[1] == nil then
    for i = 1, sowvar.target_count do
      local default_target = sowvar.group_count + sowvar.pet_count + i
      targets = targets .. " " .. default_target
    end
  else
    -- Если цели есть, собираем их как обычно
    for i, v in ipairs(sowvar.target_table) do
      targets = targets .. " " .. v
    end
  end

  return targets
end
