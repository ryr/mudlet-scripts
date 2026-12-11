-- regex: ^Вы можете больше не опасаться мести (?<target>.+)\.$
-- name: revangeRemoved
-- group: misc
-- order: 21
-- active: yes

send("гг минус месть " .. matches.target .. "!")
				
