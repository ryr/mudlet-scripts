-- regex: ^([^ ]+) сказал(а|о|и)? (?<whom>[^ ]+): "(?<text>.+)"$
-- name: privateChat
-- group: misc
-- order: 5
-- active: yes

if matches.whom == "группе" then
					demonnic.chat:append("Group")
					elseif matches.whom == "всем" then
					demonnic.chat:append("City")
					else
					demonnic.chat:append("Tells")
					end

					if matches.whom == "вам" and matches.text == "тут?" then
					alert(10)
					end
