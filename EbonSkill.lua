-- EbonSkill: bulk-press infinite skill-tree nodes for Project Ebonhold.
--
-- "/inf endless harvest 500" clicks the Endless Harvest node 500 times for you, exactly
-- as if you clicked it by hand: it goes through the game's own node OnClick, so the game
-- checks the cost and your pool every single rank. Nothing is sent to the server -- the
-- ranks stay PENDING until YOU press Apply Changes (or Revert to drop them all).
--
-- It stops early, on its own, the moment a click is refused (you cannot afford the next
-- rank), and tells you how many ranks it actually added.
--
-- Only infinite nodes (the golden "wells", e.g. Endless Harvest) are targeted. The node
-- must already be unlocked/active on your tree -- unlock it with one manual click first if
-- it is still locked.

local F = CreateFrame("Frame", "EbonSkillFrame")

local PER_FRAME = 8        -- clicks attempted per frame, so the client never freezes
local MAX_CLICKS = 100000  -- safety cap for a single command (just run it again for more)

local function say(msg)
  DEFAULT_CHAT_FRAME:AddMessage("|cff66ccff[EbonSkill]|r " .. msg)
end

local function fmt(n)
  local s = tostring(math.floor((n or 0) + 0.5))
  local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
  return (out:gsub("^,", ""))
end

-- ------------------------------------------------------------------ tree access
local function treeOpen()
  local f = _G.skillTreeFrame
  return f and f:IsVisible()
end

-- Every infinite node currently on the canvas.
local function infiniteNodes()
  local canvas = _G.skillTreeCanvas
  local list = {}
  if not canvas then return list end
  for _, b in ipairs({ canvas:GetChildren() }) do
    if b.id and b.spells and b.soulPointsCosts and b.infinite then
      list[#list + 1] = b
    end
  end
  return list
end

-- The game's own search matches a node by the GetSpellInfo name of each of its spells.
-- We do the same: a lowercased blob to match against, plus a proper-case name to show.
local function namesOf(btn)
  local blob, display = {}, nil
  for _, spellId in ipairs(btn.spells or {}) do
    local name = GetSpellInfo(spellId)
    if name then
      blob[#blob + 1] = string.lower(name)
      if not display then display = name end
    end
  end
  return table.concat(blob, "\n"), (display or ("node " .. tostring(btn.id)))
end

-- A snapshot of all four currency pools as shown on the pools bar. A successful buy always
-- lowers a pool (the costs are never abbreviated on screen), so a changed snapshot == a rank
-- was bought; an unchanged snapshot == the game refused the click (cannot afford / combat).
local function poolSnapshot()
  local f = _G.skillTreeFrame
  if not f or not f.poolTexts then return nil end
  local parts = {}
  for i = 1, #f.poolTexts do
    local t = f.poolTexts[i]
    parts[#parts + 1] = (t and t:GetText()) or ""
  end
  return table.concat(parts, "|")
end

-- ------------------------------------------------------------------ the run
local run -- active job, nil when idle

local function finish(reason)
  F:SetScript("OnUpdate", nil)
  local r = run
  run = nil
  if not r then return end
  if r.added > 0 then
    say(string.format("Added |cff00ff00%s|r rank%s to |cffffd100%s|r.",
      fmt(r.added), r.added == 1 and "" or "s", r.display))
  else
    say("No ranks added to |cffffd100" .. r.display .. "|r.")
  end
  if reason then say(reason) end
  if r.added > 0 then
    say("|cffffd100Nothing is applied yet.|r Look it over, then press |cff00ff00Apply Changes|r (or Revert to undo it).")
  end
end

local function step()
  if not treeOpen() then return finish("Stopped: the skill tree window closed.") end
  if UnitAffectingCombat("player") then return finish("Stopped: you entered combat.") end

  for _ = 1, PER_FRAME do
    if run.added >= run.want then return finish() end
    if run.clicks >= MAX_CLICKS then return finish("Hit the safety limit; run the command again to add more.") end

    local before = poolSnapshot()
    local onClick = run.btn:GetScript("OnClick")
    if not onClick then return finish("Stopped: the node is no longer clickable.") end
    onClick(run.btn, "LeftButton")
    run.clicks = run.clicks + 1

    if poolSnapshot() == before then
      -- the game refused the click: you cannot afford the next rank
      return finish(string.format("Stopped after %s rank%s: not enough to buy the next one.",
        fmt(run.added), run.added == 1 and "" or "s"))
    end
    run.added = run.added + 1
  end
end

-- ------------------------------------------------------------------ command
local function listNodes()
  local nodes = infiniteNodes()
  if #nodes == 0 then
    say("No infinite nodes are on the tree right now.")
    return
  end
  say("Infinite nodes you can press:")
  for _, b in ipairs(nodes) do
    local _, display = namesOf(b)
    local locked = (b.state == "locked") and " |cffff6060(locked - click it once first)|r" or ""
    say("  - " .. display .. locked)
  end
end

local function start(query, want)
  if run then say("Already pressing a node; let it finish."); return end
  if not treeOpen() then
    say("Open the skill tree first, then run the command again.")
    return
  end

  local nodes = infiniteNodes()
  if #nodes == 0 then
    say("No infinite nodes are on the tree right now.")
    return
  end

  -- match query (empty query = every infinite node is a candidate)
  local matches = {}
  if query == "" then
    matches = nodes
  else
    for _, b in ipairs(nodes) do
      local blob = namesOf(b)
      if blob:find(query, 1, true) then matches[#matches + 1] = b end
    end
  end

  if #matches == 0 then
    say("No infinite node matches \"" .. query .. "\". Try |cffffd100/inf list|r.")
    return
  elseif #matches > 1 then
    say("That matches several nodes -- be more specific:")
    for _, b in ipairs(matches) do
      local _, display = namesOf(b)
      say("  - " .. display)
    end
    return
  end

  local btn = matches[1]
  local _, display = namesOf(btn)

  if btn.state == "locked" then
    say("|cffffd100" .. display .. "|r is still locked. Click it once by hand to unlock it, then run this again.")
    return
  end
  if not want or want < 1 then
    say("How many? e.g. |cffffd100/inf " .. (query ~= "" and query or display:lower()) .. " 500|r")
    return
  end

  want = math.min(want, MAX_CLICKS)
  run = { btn = btn, display = display, want = want, added = 0, clicks = 0 }
  say(string.format("Pressing |cffffd100%s|r up to %s time%s... (stops early if you run out)",
    display, fmt(want), want == 1 and "" or "s"))
  F:SetScript("OnUpdate", step)
end

local function usage()
  say("Bulk-press an infinite skill-tree node (nothing is applied until you press Apply Changes):")
  say("  |cffffd100/inf <name> <count>|r  e.g. /inf endless harvest 500")
  say("  |cffffd100/inf list|r  - show the infinite nodes on your tree")
  say("The count can go before or after the name. It stops on its own when you cannot afford more.")
end

SLASH_EBONINFINITE1 = "/inf"
SLASH_EBONINFINITE2 = "/infinite"
SlashCmdList["EBONINFINITE"] = function(msg)
  msg = (msg or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local low = msg:lower()
  if low == "" or low == "help" then return usage() end
  if low == "list" then return listNodes() end

  -- pull the count out (last or first standalone integer); the rest is the name query
  local want
  local query = (" " .. msg .. " "):gsub("%s(%d+)%s", function(n)
    want = tonumber(n)
    return " "
  end)
  query = query:gsub("^%s+", ""):gsub("%s+$", ""):lower()
  start(query, want)
end

F:RegisterEvent("PLAYER_LOGIN")
F:SetScript("OnEvent", function()
  say("loaded. Open the skill tree and try |cffffd100/inf list|r, then |cffffd100/inf <name> <count>|r.")
end)
