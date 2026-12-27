return {
  {
    regex = "Увидев, что ни один голем не задействован, гоблин механик направил свой пульт",
    body = function(matches)
      send("look краткий")
      return "у голем"
    end,
  },
}
