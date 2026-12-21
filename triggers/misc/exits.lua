-- regex: ^\[ Exits: (?<exits>[NESWUD\(\)\s]+|None!) \]$
-- name: exits
-- group: misc
-- order: 24
-- active: yes

if not msdp then return end

local room = msdp.ROOM

local exits = ""
for dir, vnum in pairs(room.EXITS or {}) do
  exits = exits .. dir .. ":" .. vnum .. " "
end
if exits == "" then
  exits = "None! "
end

cecho("\n<green>[ " .. room.AREA .. ", Vnum: " .. room.VNUM .. ", Exits: " .. exits .. "]")
