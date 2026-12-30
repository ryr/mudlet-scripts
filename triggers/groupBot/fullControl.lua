-- regex: ^(\d+H \d+M \d+V \d+\.\d+%X \d+C( \[([^:]+):.+\](\-\[([^:]+):.+\])? \[([^:]+):.+\])? (Ч\d+ )?Вых:[СЮВЗv^\(\)]*> )?(?<char>[^:"\s]+) сказал(а|и|о)? группе: "\!(?<command>.+)"$
-- regex: ^(\d+H \d+M \d+V \d+\.\d+%X \d+C( \[([^:]+):.+\](\-\[([^:]+):.+\])? \[([^:]+):.+\])? (Ч\d+ )?Вых:[СЮВЗv^\(\)]*> )?(?<char>[^:"]+) сказал(а|и|о)? группе: "(${MUD_CHAR_СЛЕДОПЫТ_1}|${MUD_CHAR_НЕКРОМАНТ_1}) (?<command>.+)"$
-- regex: ^(\d+H \d+M \d+V \d+\.\d+%X \d+C( \[([^:]+):.+\](\-\[([^:]+):.+\])? \[([^:]+):.+\])? (Ч\d+ )?Вых:[СЮВЗv^\(\)]*> )?(?<char>[^:"]+) сказал(а|и|о)? вам: "\!(?<command>.+)"$
-- regex: ^\[\s+(Северная Стая|Союзники)\]: (?<char>[^:]+): \!(?<command>.+)$
-- name: fullControl
-- group: groupBot
-- order: 1
-- active: yes

if sowvar.auto_assist == false then
  return
end

local function sendCommand(cmd)
  if cmd == "очистить" then
    sow.sendClear()
  elseif cmd == "-сет" then
    expandAlias(cmd)
  elseif cmd == "+сет" then
    expandAlias(cmd)
    alert(10)
  elseif cmd == "заряжай" then
    expandAlias(cmd)
  elseif cmd == "чекстаф" then
    expandAlias(cmd)
  elseif cmd == "фраг" then
    sow.sendWithClear("пом")
  elseif cmd:find("^ц ") then
    expandAlias(cmd)
  elseif cmd:find("^рот") then
    expandAlias(cmd)
  elseif cmd:find("^бяку") then
    expandAlias(cmd)
  elseif cmd:find("^разд") then
    echo(" ----------------------- [ ДЕЛЕЖКА !!! ]")
    alert(10)
  else
    send(cmd)
  end
end

if matches.char == "Вы" then
  -- своё «!очистить» не выполняем: иначе локальный «очистить» снимает из
  -- очереди следующие команды, отправленные вместе с «гг !очистить»
  if tostring(matches.command or ""):match("^%s*очистить%s*$") then
    return
  end
  sendCommand(matches.command)
  return
end

for k, v in pairs(sowvar.leader_table) do
  if matches.char == v then
    sendCommand(matches.command)
    return
  end
end
