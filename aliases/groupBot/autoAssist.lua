-- regex: ^ассист$
-- name: autoAssist
-- group: groupBot
-- order: 1
-- active: yes

if sowvar.auto_assist == true then
  sowvar.auto_assist = false
  echo("\r\nАвто ассист выключен")
else
  sowvar.auto_assist = true
  echo("\r\nАвто ассист включен")
end

sow.updateAssistLabel()
send("")
