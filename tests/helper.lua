-- Test helpers. Lua 5.1.
local results

function it(name, fn)
  local ok, err = pcall(fn)
  if ok then
    results.pass = results.pass + 1
    results.out[#results.out + 1] = "  PASS " .. name
  else
    results.fail = results.fail + 1
    results.out[#results.out + 1] = "  FAIL " .. name .. ": " .. tostring(err)
  end
end

local function show(v)
  if type(v) == "table" then
    local parts = {}
    for k, x in pairs(v) do parts[#parts + 1] = tostring(k) .. "=" .. tostring(x) end
    return "{" .. table.concat(parts, ",") .. "}"
  end
  return tostring(v)
end

function assert_eq(a, b, msg)
  if a ~= b then error((msg and msg .. ": " or "") .. "expected " .. show(b) .. ", got " .. show(a), 2) end
end

function assert_near(a, b, eps, msg)
  eps = eps or 1e-6
  if type(a) ~= "number" or math.abs(a - b) > eps then
    error((msg and msg .. ": " or "") .. "expected ~" .. tostring(b) .. ", got " .. tostring(a), 2)
  end
end

function assert_true(v, msg)
  if not v then error(msg or "expected true", 2) end
end

-- load addon files (paths relative to the addon root) into ns, like the game does
function load_addon(ns, files)
  for _, f in ipairs(files) do
    local chunk, err = loadstring(py_read(f), "@" .. f)
    if not chunk then error(err, 2) end
    chunk("GPSForever", ns)
  end
  return ns
end

function run_test_file(rel)
  results = { pass = 0, fail = 0, out = { rel } }
  local chunk, err = loadstring(py_read(rel), "@" .. rel)
  if not chunk then
    return 0, 1, rel .. "\n  LOAD ERROR " .. tostring(err) .. "\n"
  end
  local ok, e = pcall(function() chunk()({}) end)
  if not ok then
    results.fail = results.fail + 1
    results.out[#results.out + 1] = "  ERROR " .. tostring(e)
  end
  return results.pass, results.fail, table.concat(results.out, "\n") .. "\n"
end
