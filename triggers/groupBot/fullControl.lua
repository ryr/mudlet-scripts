-- regex: ^(\d+H \d+M \d+V \d+\.\d+%X \d+C( \[([^:]+):.+\](\-\[(?<victim>[^:]+):.+\])? \[(?<target>[^:]+):.+\])? (Ч\d+ )?Вых:[СЮВЗv^\(\)]*> )?(?<char>[^:"\s]+) сказал(а|и|о)? группе: "\!(?<command>.+)"$
-- regex: ^(\d+H \d+M \d+V \d+\.\d+%X \d+C( \[([^:]+):.+\](\-\[([^:]+):.+\])? \[([^:]+):.+\])? (Ч\d+ )?Вых:[СЮВЗv^\(\)]*> )?(?<char>[^:"]+) сказал(а|и|о)? группе: "(Кэлбо|Барг) (?<command>.+)"$
-- regex: ^(\d+H \d+M \d+V \d+\.\d+%X \d+C( \[([^:]+):.+\](\-\[([^:]+):.+\])? \[([^:]+):.+\])? (Ч\d+ )?Вых:[СЮВЗv^\(\)]*> )?(?<char>[^:"]+) сказал(а|и|о)? вам: "\!(?<command>.+)"$
-- regex: ^\[\s+(Северная Стая|Союзники)\]: (?<char>[^:]+): \!(?<command>.+)$

if auto_assist == false then
  return
end

local function sendCommand(cmd)
  if cmd == "очистить" then
    sendClear()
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
    sendWithClear("пом")
  elseif cmd:find("^ц ") then
    expandAlias(cmd)
  elseif cmd:find("^рот") then
    expandAlias(cmd)
  elseif cmd:find("^бяку") then
    expandAlias(cmd)
  elseif cmd:find("^разд") then
    echo(" ----------------------- [ ДЕЛЕЖКА !!! ]")
    demonnic.chat:append("Local")
    alert(10)
  else
    send(cmd)
  end
end

if matches.char == "Вы" then
  sendCommand(matches.command)
  return
end

for k, v in pairs(leader_table) do
  if matches.char == v then
    sendCommand(matches.command)
    return
  end
end
