-- regex: ^ассист$
-- name: autoAssist
-- group: groupBot
-- order: 1
-- active: yes

if sowvar.auto_assist == true then
  sowvar.auto_assist = false
  echo("\r\nФулл-контрол выключен")
else
  sowvar.auto_assist = true
  echo("\r\nФулл-контрол включен")
end

sow.updateAssistLabel()
send("")
