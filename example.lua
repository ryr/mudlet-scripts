-- пример скрипта вне профиля sow

-- не собираем зеленые субстанции с пола
sowvar.loot_ingrs = false

-- пример того, как можно задать свои заклинания для ротации
registerAnonymousEventHandler("sysLoadEvent", function()
  local ok, err = sow.caster.set_rotation({
    { num = 1, key = "гроза", value = "гроза" },
  }, "1")
  if not ok then cecho("<red>ротация: " .. tostring(err) .. "\n") end
end)
