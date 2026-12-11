-- name: functions
-- group: (root)
-- order: 2
-- active: yes

-- ^(\d+H \d+M \d+V \d+\.\d+%X \d+C( \[([^:]+):.+\](\-\[([^:]+):.+\])? \[([^:]+):.+\])? (Ч\d+ )?Вых:[СЮВЗv^\(\)]*> )?

function sow.digit_fmt(num)
  local s = tostring(num)
  local result = ""
  local len = #s
  
  for i = 1, len do
    result = result .. s:sub(i, i)
    if (len - i) % 3 == 0 and i < len then
      result = result .. "."
    end
  end
  
  return result
end

function sow.sendClear()
  if sowvar.antiBotLastSent == 0 then
    send("очистить")
  end
end

function sow.isAssister(name)
  local short_name = utf8.sub(name, 1, -3)
  
  for k, v in pairs(sowvar.assist_who) do
    local short_v1 = utf8.sub(v, 1, -2)
    local short_v2 = utf8.sub(v, 1, -3)
    
    if short_name == short_v1 or short_name == short_v2 then
      return true
    end
  end
  
  return false
end
	
