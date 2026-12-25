-- SPDX-License-Identifier: MIT
local check = require("./check")
local Work = require("../lib/work")

local checkpoints = 0
local job = Work.new(function(pause)
  for _ = 1, 100 do
    checkpoints += 1
    pause()
  end
  return "done", "detail"
end)
local complete, result, detail
repeat
  complete, result, detail = job.step()
until complete
check.eq(result, "done", "job result")
check.eq(detail, "detail", "job secondary result")
check.eq(checkpoints, 100, "all checkpoints run")

local failed = Work.new(function(pause)
  pause()
  error("bad catalogue", 0)
end)
repeat
  complete, result, detail = failed.step()
until complete
check.eq(result, nil, "failed job has no result")
check.eq(detail, "bad catalogue", "failure reaches caller")

for _, count in ipairs({ 0, 1, 2, 3, 31, 32, 33, 257, 2048 }) do
  local items, expected = {}, {}
  for i = 1, count do
    items[i] = (i * 37) % 53
    expected[i] = items[i]
  end
  table.sort(expected)
  Work.sort(items, function(a, b)
    return a < b
  end, function() end)
  check.eq(table.concat(items, ","), table.concat(expected, ","), "sort " .. count .. " items")
end
check.done("work")
