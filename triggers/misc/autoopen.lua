-- regex: ^(\d+H \d+M \d+V \d+\.\d+%X \d+C( \[([^:]+):.+\](\-\[(?<victim>[^:]+):.+\])? \[(?<target>[^:]+):.+\])? (Ч\d+ )?Вых:[СЮВЗv^\(\)]*> )?Попробуйте сначала открыть (?<door>.+)\.
-- name: autoopen
-- group: misc
-- order: 3
-- active: yes

local door = matches.door
					local first, second = door:match("^(%S+)%s+(%S+)")

					local function chop2(s)
					local t = {}
					for c in s:gmatch(".[\128-\191]*") do t[#t+1] = c end
					t[#t] = nil; t[#t] = nil
					return table.concat(t)
					end

					if second then
					first = chop2(first)
					second = chop2(second)
					door = first .. "." .. second
					else
					door = chop2(door)
					end

					send("отпер " .. door .. " " .. sowvar.dir)
					send("откры " .. door .. " " .. sowvar.dir)
