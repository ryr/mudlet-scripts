-- regex: ^(?<char>[^ ]+) сказал(а|о)?: "след"
-- name: follow
-- group: groupBot
-- order: 2
-- active: yes

if not sowvar.auto_assist then
  return
end

for k, v in pairs(sowvar.leader_table) do
	if matches.char == v then
  	send("след " .. v)
	end
end
				
