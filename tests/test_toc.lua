return function(ns)
  local toc = py_read("GPSForever.toc")
  local listed = {}
  for line in toc:gmatch("[^\r\n]+") do
    if line:match("%.lua$") and not line:match("^#") then listed[(line:gsub("\\", "/"))] = true end
  end
  it("the .toc lists every addon Lua file", function()
    for _, f in ipairs(py_addon_files()) do
      assert_true(listed[f], f .. " missing from GPSForever.toc")
    end
  end)
  it("every .toc file exists", function()
    for f in pairs(listed) do
      assert_true(pcall(py_read, f), f .. " listed but missing")
    end
  end)
end
