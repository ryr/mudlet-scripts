-- regex: ^[^:",]+ (?<char>[^ ]+)(, .+)? (стоит|сидит|летает) здесь, сражается с .+!( \(невидим(а|о)?\))?
-- name: assist
-- group: groupBot
-- order: 3
-- active: yes

if sowvar.auto_assist then
  local names = ""
  for k, v in pairs(sowvar.assist_who) do
    if matches.char == v then
      echo(" ----------------------------- FIGHT!")
      sow.sendUnique("пом")
      return
    end
  end
end
