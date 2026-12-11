-- regex: Информация о лоте #(?<lot>\d+):$
-- name: marketInfo
-- group: misc
-- order: 18
-- active: yes

if sowvar.lot == "" or sowvar.lot == nil then
	sowvar.lot = matches.lot
end
				
