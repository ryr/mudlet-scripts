-- regex: ^\s\s(?<name>[а-я]+(?:\s+[а-я]+)*)\s+\(\s*(?<exp>\d+)%\)(\s\[(?<insight>\d+)\])?(\s(?<symbol>[\+\-])(?<exp_add>\d+))?(\s*\[(?<hh>\d+) час(а|ов)? (?<mm>\d+) минут(а|ы)?\])?\s*$
-- name: gradation2
-- group: misc
-- order: 12
-- active: yes

local exp = matches.exp
if matches.exp_add then
  if matches.symbol == "-" then
    exp = exp - matches.exp_add
  else
    exp = exp + matches.exp_add
  end
end
local gr = math.ceil((math.max(exp, 79) - 79) / 20) + 1

echo(" [ " .. string.format("%3s", exp) .. " | " .. gr .. " ]")

if matches.hh and matches.hh ~= "" then
  send("гг кулдаун: " .. matches.name .. " " .. matches.hh .. ":" .. matches.mm)
end
