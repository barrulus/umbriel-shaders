-- SPDX-License-Identifier: MIT
-- Run by the native harness: real JSON decoding and real 25 ms callback budgets.
local Json = require("./lib/json.luau")
local Catalogue = require("./lib/catalogue.luau")
local originalChunkBytes = Json.chunkBytes
local function same(a, b)
  assert(noctalia.json.encode(a) == noctalia.json.encode(b), "decoded value mismatch")
end

function decoderTests()
  -- A tiny bound exercises recursive splitting with small, readable examples.
  Json.chunkBytes = 32
  local samples = {
    "null",
    "false",
    "123",
    "-1.25e+4",
    '"hi"',
    "{}",
    "[]",
    '{"x":[1,2,3,null,false],"y":{"nested":"{}[]"}}',
    '{"escaped":"\\"\\\\\\n","unicode":"\\u263a","pair":"\\ud83d\\ude00"}',
    '{"duplicate":1,"duplicate":null,"arr":[null,1,null,2]}',
    '{"a":' .. string.rep(" ", 10000) .. "[true,false,null]}",
    "[" .. string.rep("1,", 1000) .. "2]",
    '{"x":{' .. string.rep('"y":1,', 1000) .. '"z":false}}',
  }
  local pauses, largest = 0, 0
  for _, raw in ipairs(samples) do
    local actual = Json.decode(raw, function()
      pauses += 1
    end, function(chunk)
      largest = math.max(largest, #chunk)
      return noctalia.json.decode(chunk)
    end)
    same(actual, noctalia.json.decode(raw))
  end
  assert(pauses > 10 and largest <= 32, "decoder must split and yield")
  for _, raw in ipairs({
    "",
    "true false",
    '{"x":1,}',
    "[1,]",
    '{"x" 1}',
    "[1 2]",
    '"unterminated',
    '{"x":"bad\\q"}',
    "[01]",
    '{"x":' .. string.rep(" ", 40) .. "[1,]}",
    "[" .. string.rep(" ", 40) .. "1,]",
    "{" .. string.rep(" ", 40) .. '"x":1,}',
    '"' .. string.rep("x", 33) .. '"',
    string.rep("[", 65) .. "0" .. string.rep("]", 65),
  }) do
    assert(not pcall(Json.decode, raw, function() end), "invalid JSON accepted: " .. raw)
  end
  local seed = 17
  local function random(n)
    seed = (seed * 16807) % 2147483647
    return seed % n
  end
  local function generated(depth)
    if depth == 0 then
      return ({ false, true, 12.5, 'quotes" and \\ slash', "☃" })[random(5) + 1]
    end
    local out = {}
    for i = 1, random(5) + 1 do
      local key = depth % 2 == 0 and ("key" .. i) or i
      out[key] = generated(depth - 1)
    end
    return out
  end
  for _ = 1, 50 do
    local bytes = noctalia.json.encode(generated(4))
    same(Json.decode(bytes, function() end), noctalia.json.decode(bytes))
  end
  local maxBytes = Json.maxBytes
  Json.maxBytes = 2
  assert(not pcall(Json.decode, "true", function() end), "size limit must be checked")
  Json.maxBytes = maxBytes
  Json.chunkBytes = originalChunkBytes
end

local raw, expected, actual, job
function prepare()
  raw = assert(noctalia.readFile(noctalia.getenv("CATALOGUE_TEST_FILE")))
  expected = assert(Catalogue.index(noctalia.json.decode(raw)))
end

function begin()
  job = Catalogue.load(raw)
  step = function()
    local complete, result, err = job.step()
    if complete then
      actual = assert(result, err)
      step = nil
    end
  end
end

function verify()
  same(actual, expected)
end

-- Mocks only the transport and panel surface; catalogue jobs still use real JSON.
local cacheRead, httpReply, cache, stale, networkStarts, writes
local displayed, frames
Catalogue.readCache = function(_, cb)
  cacheRead = cb
end
Catalogue.fetch = function(cb)
  networkStarts += 1
  httpReply = cb
end
Catalogue.writeCache = function(_, bytes)
  writes += 1
  cache = bytes
end
Catalogue.isStale = function()
  return stale
end
local Config = require("./lib/config.luau")
Config.paths = function()
  return { config = "/tmp/unused", shaders = "/tmp/unused" }
end
Config.includeState = function()
  return "present"
end
local Selection = require("./lib/selection.luau")
Selection.load = Selection.empty

testNoctalia = table.clone(noctalia)
testNoctalia.pluginDataDir = function()
  return "/tmp/unused"
end
testNoctalia.commandExists = function()
  return true
end
testNoctalia.readFile = function()
  return nil
end
testNoctalia.tr = function(key)
  return key
end
testPanel = {
  render = function(tree)
    displayed = tree
  end,
  setNeedsFrameTick = function(value)
    frames = value
  end,
}

local function find(node, text)
  if node.props.text == text or node.props.tooltip == text then
    return node
  end
  for _, child in ipairs(node.children) do
    local found = find(child, text)
    if found then
      return found
    end
  end
end
local function click(text)
  local node = assert(find(displayed, text), "missing control: " .. text)
  assert(node.props.enabled ~= false, "disabled control: " .. text)
  node.props.onClick()
end
local scenario, phase
function startPanelScenario(which)
  scenario, phase = which, 0
  cacheRead, httpReply, displayed, frames = nil, nil, nil, false
  cache, stale, networkStarts, writes = nil, which == "stale", 0, 0
  -- Restore these after transport tests so every scenario is isolated.
  Catalogue.readCache = function(_, cb)
    cacheRead = cb
  end
  Catalogue.fetch = function(cb)
    networkStarts += 1
    httpReply = cb
  end
end

function panelOpenTest()
  onOpen()
  assert(displayed and find(displayed, "title"), "first frame must precede loading")
  assert(cacheRead and networkStarts == 0, "read cache before network")
  if scenario == "warm" or scenario == "stale" then
    cacheRead(raw)
  elseif scenario == "corrupt" then
    cacheRead("not json")
  else
    cacheRead(nil)
  end
  if scenario == "closed" then
    onClose()
  end
  if scenario == "browse" then
    local Files = require("./lib/files.luau")
    Files.download = function(_, cb)
      cb("offline")
    end
    click("tabs.browse")
  end
end

function panelStep()
  if frames then
    if scenario == "paused" and phase == 0 then
      onClose()
      assert(not frames)
      onOpen()
      assert(frames, "reopen must resume a partly decoded catalogue")
      phase = 1
    end
    onFrameTick()
  end
  if scenario == "closed" and phase == 0 then
    assert(httpReply, "cold cache should fetch")
    local cb = httpReply
    httpReply = nil
    cb(raw)
    assert(not frames, "closed panel must not request ticks")
    onOpen()
    assert(frames, "reopen resumes queued work")
    phase = 1
  elseif httpReply then
    local cb = httpReply
    httpReply = nil
    if scenario == "stale" then
      cb(nil, "offline")
    elseif scenario == "retry" and phase == 0 then
      cb("not json")
      phase = 1
    elseif scenario == "network" and phase == 0 then
      cb(nil, "HTTP 503")
      phase = 1
    else
      cb(raw)
    end
  elseif not frames then
    if (scenario == "retry" or scenario == "network") and phase == 1 then
      click("header.refresh")
      phase = 2
    else
      assert(not find(displayed, "banner.catalogue_error"), "unexpected catalogue error")
      assert(find(displayed, "header.refresh").props.enabled, "refresh must recover")
      if scenario == "warm" then
        assert(networkStarts == 0 and writes == 0)
      elseif scenario == "stale" then
        assert(networkStarts == 1 and writes == 0 and find(displayed, "banner.offline"))
      else
        assert(writes == 1 and cache == raw)
      end
      -- Reopening a completed fresh catalogue must not re-read or refetch it.
      stale = false
      local starts = networkStarts
      cacheRead = nil
      onClose()
      onOpen()
      assert(not frames and not cacheRead and networkStarts == starts)
      panelStep = nil
    end
  end
end
