-- Стенд: triggers/groupBot/fullControl.lua — своё «!очистить» не выполняется,
-- чужие лидеры выполняют; остальные свои команды работают.
local HERE = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
local SRC = HERE .. "/../triggers/groupBot/fullControl.lua"

local errors = 0
local function fail(msg) errors = errors + 1; io.write("FAIL: ", msg, "\n") end
local function check(cond, msg)
  if cond then io.write("ok: ", msg, "\n") else fail(msg) end
end

local sent, expanded, cleared, alerts = {}, {}, 0, 0
function send(cmd) sent[#sent + 1] = cmd end
function expandAlias(cmd) expanded[#expanded + 1] = cmd end
function alert() alerts = alerts + 1 end
function echo() end
sow = {
  sendClear = function() cleared = cleared + 1 end,
  sendWithClear = function(cmd) sent[#sent + 1] = "clear:" .. tostring(cmd) end,
}
sowvar = { auto_assist = true, leader_table = { Leader = "Leader" } }

local function run(char, command, auto)
  sent, expanded, cleared, alerts = {}, {}, 0, 0
  sowvar.auto_assist = auto ~= false
  matches = { char = char, command = command }
  assert(loadfile(SRC))()
end

run("Вы", "очистить")
check(#sent == 0 and cleared == 0, "своё !очистить не выполняется")
run("Вы", "  очистить  ")
check(#sent == 0 and cleared == 0, "своё !очистить с пробелами не выполняется")
run("Вы", "вст")
check(#sent == 1 and sent[1] == "вст", "своя команда !вст выполняется")
run("Leader", "очистить")
check(cleared == 1 and #sent == 0, "чужой лидер !очистить вызывает sendClear")
run("Leader", "вст")
check(#sent == 1 and sent[1] == "вст", "чужой лидер !вст выполняется")
run("Посторонний", "очистить")
check(#sent == 0 and cleared == 0, "посторонний !очистить игнорируется")
run("Leader", "очистить", false)
check(#sent == 0 and cleared == 0, "fullControl выключен: !очистить игнорируется")

if errors > 0 then
  io.write("FAILED: ", errors, "\n")
  os.exit(1)
end
io.write("OK\n")
