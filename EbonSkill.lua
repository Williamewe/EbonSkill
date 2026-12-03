-- EbonSkill: bulk-press infinite skill-tree nodes for Project Ebonhold.
--
-- A menu docks next to the skill tree: pick an endless node, type how many ranks you want,
-- press Go. "/inf endless harvest 500" does the same from chat.
--
-- Every rank goes through the game's own node OnClick, exactly as if you clicked it by hand,
-- so the game checks the cost and your pool for every single rank. Nothing is sent to the
-- server -- the ranks stay PENDING until YOU press Apply Changes (or Revert to drop them).
--
-- It stops early, on its own, the moment a click is refused (you cannot afford the next
-- rank), and tells you how many ranks it actually added.
--
-- Listed: Endless Vitality, Growth, Bastion and Harvest, plus the endless class nodes of the
-- class picked in the drop-down. Nodes the game locks (a manual first click, every Soul Ash
-- milestone, class level 90, linked nodes at rank 50) show why and can't be pressed.

local PER_FRAME = 8        -- clicks attempted per frame, so the client never freezes
local MAX_CLICKS = 100000  -- safety cap for a single run (just run it again for more)
local PANEL_W = 236
local ROW_H = 24
local CLASS_BAR_H = 30

local menu            -- the panel, built on first need
local run             -- active job, nil when idle
local note            -- after a run: { id, rank } to tell when it was applied / reverted

local function db()
  EbonSkillDB = EbonSkillDB or {}
  return EbonSkillDB
end

local function say(msg)
  DEFAULT_CHAT_FRAME:AddMessage("|cff66ccff[EbonSkill]|r " .. msg)
end

local function fmt(n)
  local s = tostring(math.floor((n or 0) + 0.5))
  local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
  return (out:gsub("^,", ""))
end

local function plural(n) return n == 1 and "" or "s" end

-- ------------------------------------------------------------------ tree access
local function treeOpen()
  local f = _G.skillTreeFrame
  return f and f:IsVisible()
end

-- The game's own helpers (rank, cost, pool, currency icon). Optional: without them the menu
-- still works, it just can't show ranks and costs.
local function bridge()
  local pe = _G.ProjectEbonhold
  return pe and pe.SkillTree and pe.SkillTree.RebuildBridge
end

local function rankOf(btn)
  local b = bridge()
  if not (b and b.Rank) then return nil end
  local ok, r = pcall(b.Rank, btn.id)
  return ok and r or nil
end

-- The endless nodes worth bulk-buying: the four general wells, then the class nodes of one class
-- (picked in the menu's drop-down; your own class by default). The capped rings around the Soul
-- Ash Well (Stamina/Main Stat on Gear, Critical Damage... 50 ranks each) and Endless
-- Craftsmanship are left out on purpose.
local CORE_IDS = { 2000, 2002, 30000, 30112 }   -- Endless Vitality, Growth, Bastion, Harvest
-- class nodes 32010-32039 (3 per class, one per spec): node id -> class id. The game's own table
-- (ProjectEbonhold.SkillTree.InfiniteTiers.CLASS_NODE) wins when it exists.
local CLASS_NODE_FALLBACK = {}
do
  local classes = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 11 }
  for i, cid in ipairs(classes) do
    for s = 0, 2 do CLASS_NODE_FALLBACK[32010 + (i - 1) * 3 + s] = cid end
  end
end
local CLASS_TOKEN = { [1] = "WARRIOR", [2] = "PALADIN", [3] = "HUNTER", [4] = "ROGUE", [5] = "PRIEST",
  [6] = "DEATHKNIGHT", [7] = "SHAMAN", [8] = "MAGE", [9] = "WARLOCK", [11] = "DRUID" }
local CLASS_ORDER = { 6, 11, 3, 8, 2, 5, 4, 7, 9, 1 }   -- alphabetical in English

local function tiers()
  local pe = _G.ProjectEbonhold
  return pe and pe.SkillTree and pe.SkillTree.InfiniteTiers
end

local function classNodeMap()
  local it = tiers()
  return (it and it.CLASS_NODE) or CLASS_NODE_FALLBACK
end

local function className(cid)
  local token = CLASS_TOKEN[cid]
  return (token and LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[token]) or token or ("class " .. tostring(cid))
end

local function playerClassId()
  local _, token = UnitClass("player")
  for cid, t in pairs(CLASS_TOKEN) do if t == token then return cid end end
  return 1
end

local function chosenClass()
  local c = db().class
  if not (c and CLASS_TOKEN[c]) then c = playerClassId() end
  return c
end

-- Every endless node button on the canvas, by node id.
local function buttonsById()
  local canvas = _G.skillTreeCanvas
  local map = {}
  if not canvas then return map end
  for _, b in ipairs({ canvas:GetChildren() }) do
    if b.id and b.spells and b.soulPointsCosts and b.infinite then map[b.id] = b end
  end
  return map
end

-- The nodes the menu lists, in order: the four wells, then the chosen class's nodes.
-- Returns the list and how many of them are core (the rest are class nodes).
local function infiniteNodes()
  local map, list = buttonsById(), {}
  for _, id in ipairs(CORE_IDS) do
    if map[id] then list[#list + 1] = map[id] end
  end
  local core = #list
  local cid, classIds = chosenClass(), {}
  for id, c in pairs(classNodeMap()) do
    if c == cid and map[id] then classIds[#classIds + 1] = id end
  end
  table.sort(classIds)
  for _, id in ipairs(classIds) do list[#list + 1] = map[id] end
  return list, core
end

local function nodeById(id)
  for _, b in ipairs((infiniteNodes())) do if b.id == id then return b end end
end

-- Why the next rank can't be bought, or nil. "locked" = the tree's own lock (click it once by
-- hand); the rest come from the game's infinite-node tiers: "milestones" (every Soul Ash
-- milestone first), "classlevel" (class level 90 in that class tree), "parents" (linked nodes at 50).
local function blockOf(btn)
  if btn.state == "locked" then return "locked" end
  local it, b = tiers(), bridge()
  if it and it.BlockReason and b and b.Rank then
    local ok, reason = pcall(it.BlockReason, btn.id, (b.Rank(btn.id) or 0) + 1, b.Rank)
    if ok then return reason end
  end
  return btn.infiniteBlock
end

local SHORT_BLOCK = { locked = "locked", milestones = "locked", classlevel = "class 90", parents = "needs 50" }

local function blockText(btn, reason, display)
  if reason == "locked" then
    return display .. " is still locked. Click it once on the tree to unlock it."
  end
  local it, b = tiers(), bridge()
  local txt
  if it and it.BlockText then
    local ok, t = pcall(it.BlockText, reason, btn.id, b and b.Rank)
    if ok then txt = t end
  end
  return display .. ": " .. (txt or "locked by the game.")
end

-- The game's own search matches a node by the GetSpellInfo name of each of its spells.
-- We do the same: a lowercased blob to match against, plus a proper-case name and icon to show.
local function namesOf(btn)
  local blob, display, icon = {}, nil, nil
  for _, spellId in ipairs(btn.spells or {}) do
    local name, _, tex = GetSpellInfo(spellId)
    if name then
      blob[#blob + 1] = string.lower(name)
      if not display then display, icon = name, tex end
    end
  end
  return table.concat(blob, "\n"), (display or ("node " .. tostring(btn.id))), icon
end

-- Next rank's cost, and how many more ranks the current pool pays for (nil when unknown).
local function costInfo(btn)
  local b = bridge()
  if not (b and b.Cost and b.Pool and b.Currency) then return nil end
  local ok, res = pcall(function()
    local rank = b.Rank(btn.id) or 0
    local currency = b.Currency(btn)
    local pool = b.Pool(currency) or 0
    local nextCost = b.Cost(btn, rank + 1)
    local it = tiers()
    local cap = it and it.MaxRank and it.MaxRank(btn.id)   -- 50 on capped tiers, nil = no cap
    local limit = cap and math.max(cap - rank, 0) or MAX_CLICKS
    local n, spent = 0, 0
    while n < limit do
      local c = b.Cost(btn, rank + n + 1)
      if c < 1 and n > 50 then break end   -- never spin on free ranks
      if spent + c > pool then break end
      spent = spent + c
      n = n + 1
    end
    local icon = b.CurrencyIcon and b.CurrencyIcon(currency) or ""
    return { rank = rank, nextCost = nextCost, afford = n, pool = pool, icon = icon }
  end)
  return ok and res or nil
end

-- A snapshot of all currency pools as shown on the pools bar. A successful buy always lowers
-- a pool (the costs are never abbreviated on screen), so a changed snapshot == a rank was
-- bought. Used only when the game's rank helper is missing.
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
local runner = CreateFrame("Frame", "EbonSkillFrame")
local RefreshMenu, SetStatus  -- defined with the menu

local function finish(reason)
  runner:SetScript("OnUpdate", nil)
  local r = run
  run = nil
  if not r then return end
  local lines = {}
  if r.added > 0 then
    say(string.format("Added |cff00ff00%s|r rank%s to |cffffd100%s|r.", fmt(r.added), plural(r.added), r.display))
    lines[#lines + 1] = string.format("|cff00ff00Added %s rank%s|r to %s.", fmt(r.added), plural(r.added), r.display)
  else
    say("No ranks added to |cffffd100" .. r.display .. "|r.")
    lines[#lines + 1] = "|cffff6060No ranks added|r to " .. r.display .. "."
  end
  if reason then say(reason); lines[#lines + 1] = reason end
  if r.added > 0 then
    say("|cffffd100Nothing is applied yet.|r Look it over, then press |cff00ff00Apply Changes|r (or Revert to undo it).")
    lines[#lines + 1] = "|cffffd100Now press Apply Changes|r to keep them (or Revert to undo)."
    local rk = rankOf(r.btn)
    note = rk and { id = r.btn.id, rank = rk } or nil
  end
  if SetStatus then SetStatus(table.concat(lines, "\n")) end
  if RefreshMenu then RefreshMenu() end
end

local function step()
  if not treeOpen() then return finish("Stopped: the skill tree window closed.") end
  if UnitAffectingCombat("player") then return finish("Stopped: you entered combat.") end

  for _ = 1, PER_FRAME do
    if run.added >= run.want then return finish() end
    if run.clicks >= MAX_CLICKS then return finish("Hit the safety limit; run it again to add more.") end

    local beforeRank = rankOf(run.btn)
    local before = beforeRank or poolSnapshot()
    local onClick = run.btn:GetScript("OnClick")
    if not onClick then return finish("Stopped: the node is no longer clickable.") end
    onClick(run.btn, "LeftButton")
    run.clicks = run.clicks + 1

    local after = beforeRank and rankOf(run.btn) or poolSnapshot()
    if after == before then
      -- the game refused the click: a lock on the next rank, its cap, or not enough currency
      local reason = blockOf(run.btn)
      if reason then return finish("Stopped: " .. blockText(run.btn, reason, run.display)) end
      return finish("Stopped: out of currency for the next rank (or the node is at its cap).")
    end
    run.added = run.added + 1
  end
  if menu then   -- text only: a full repaint every frame would be wasted work
    menu.status:SetText(string.format("Adding ranks to %s...  %s / %s", run.display, fmt(run.added), fmt(run.want)))
  end
end

-- Start pressing btn up to want times. Returns an error text, or nil when it started.
local function startOn(btn, want)
  if run then return "Already pressing a node; let it finish." end
  if not treeOpen() then return "Open the skill tree first." end
  local _, display = namesOf(btn)
  local reason = blockOf(btn)
  if reason then return blockText(btn, reason, display) end
  if UnitAffectingCombat("player") then return "You can't do this in combat." end
  if not want or want < 1 then return "Type how many ranks you want." end

  want = math.min(want, MAX_CLICKS)
  note = nil
  run = { btn = btn, display = display, want = want, added = 0, clicks = 0 }
  say(string.format("Pressing |cffffd100%s|r up to %s time%s... (stops early if you run out)",
    display, fmt(want), plural(want)))
  if SetStatus then SetStatus("Adding ranks to " .. display .. "...") end
  runner:SetScript("OnUpdate", step)
  if RefreshMenu then RefreshMenu() end
end

-- ------------------------------------------------------------------ the menu
local function tooltip(frame, title, ...)
  local lines = { ... }
  frame:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(title)
    for _, l in ipairs(lines) do GameTooltip:AddLine(l, 1, 1, 1, true) end
    GameTooltip:Show()
  end)
  frame:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function makeMenu()
  local m = CreateFrame("Frame", "EbonSkillMenu", UIParent)
  m:Hide()
  m:SetClampedToScreen(true)
  m:SetWidth(PANEL_W)
  m:SetHeight(200)   -- real height comes from RefreshMenu; never start at 0 (invisible)
  m:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                  tile = true, tileSize = 16, edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
  m:SetBackdropColor(0, 0, 0, 0.9)
  m:SetBackdropBorderColor(0.6, 0.45, 0.9, 1)
  m:EnableMouse(true)
  -- the skill tree is HIGH; this sits above it
  m:SetFrameStrata("DIALOG")
  m:SetFrameLevel(10)

  local title = m:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("TOPLEFT", 10, -9)
  title:SetText("EbonSkill")

  local fold = CreateFrame("Button", "EbonSkillMenuFold", m, "UIPanelButtonTemplate")
  fold:SetSize(22, 18)
  fold:SetPoint("TOPRIGHT", -6, -6)
  fold:SetScript("OnClick", function() db().menuCollapsed = not db().menuCollapsed; RefreshMenu() end)
  m.fold = fold

  -- a full rect (top AND bottom): a frame with no height draws none of its children on this client
  local body = CreateFrame("Frame", nil, m)
  body:SetPoint("TOPLEFT", 0, -28)
  body:SetPoint("BOTTOMRIGHT", 0, 0)
  m.body = body

  local header = body:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  header:SetPoint("TOPLEFT", 10, -2)
  header:SetText("Endless nodes")

  m.empty = body:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  m.empty:SetPoint("TOPLEFT", 12, -20)
  m.empty:SetWidth(PANEL_W - 24)
  m.empty:SetJustifyH("LEFT")
  m.empty:SetText("No endless nodes on your tree yet.")

  m.rows = {}

  -- class section: a label and a class drop-down, placed under the four wells by RefreshMenu
  local classBar = CreateFrame("Frame", nil, body)
  classBar:SetSize(PANEL_W, CLASS_BAR_H)
  m.classBar = classBar
  local classLabel = classBar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  classLabel:SetPoint("LEFT", 10, 0)
  classLabel:SetText("Class nodes:")
  local drop = CreateFrame("Frame", "EbonSkillClassDrop", classBar, "UIDropDownMenuTemplate")
  drop:SetPoint("LEFT", classLabel, "RIGHT", -8, -2)
  UIDropDownMenu_SetWidth(drop, 110)
  UIDropDownMenu_Initialize(drop, function()
    for _, cid in ipairs(CLASS_ORDER) do
      local info = UIDropDownMenu_CreateInfo()
      info.text = className(cid)
      info.checked = (cid == chosenClass())
      info.func = function()
        if run then return end
        db().class = cid
        db().selected = nil
        UIDropDownMenu_SetText(drop, className(cid))
        RefreshMenu()
      end
      UIDropDownMenu_AddButton(info)
    end
  end)
  UIDropDownMenu_SetText(drop, className(chosenClass()))
  m.drop = drop

  -- everything below the list hangs off this anchor, which moves with the list's length
  local lower = CreateFrame("Frame", nil, body)
  lower:SetSize(PANEL_W, 150)
  m.lower = lower

  m.info = lower:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  m.info:SetPoint("TOPLEFT", 12, 0)
  m.info:SetWidth(PANEL_W - 24)
  m.info:SetJustifyH("LEFT")

  local amountLabel = lower:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  amountLabel:SetPoint("TOPLEFT", 12, -38)
  amountLabel:SetText("Ranks to add:")

  local box = CreateFrame("EditBox", "EbonSkillAmount", lower, "InputBoxTemplate")
  box:SetSize(70, 20)
  box:SetPoint("LEFT", amountLabel, "RIGHT", 10, 0)
  box:SetAutoFocus(false)
  box:SetNumeric(true)
  box:SetMaxLetters(6)
  box:SetText(tostring(db().amount or 10))
  box:SetScript("OnEnterPressed", function(self) self:ClearFocus(); m.go:Click() end)
  box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  box:SetScript("OnTextChanged", function(self) db().amount = tonumber(self:GetText()) end)
  m.box = box

  local max = CreateFrame("Button", "EbonSkillMax", lower, "UIPanelButtonTemplate")
  max:SetSize(44, 20)
  max:SetPoint("LEFT", box, "RIGHT", 4, 0)
  max:SetText("Max")
  max:SetScript("OnClick", function()
    local btn = db().selected and nodeById(db().selected)
    local ci = btn and costInfo(btn)
    if ci then box:SetText(tostring(math.max(ci.afford, 0))) end
  end)
  tooltip(max, "Max", "Fill in as many ranks as your currency pays for right now.")
  m.max = max

  local go = CreateFrame("Button", "EbonSkillGo", lower, "UIPanelButtonTemplate")
  go:SetSize(PANEL_W - 20, 22)
  go:SetPoint("TOP", lower, "TOP", 0, -64)
  go:SetScript("OnClick", function()
    if run then return finish("Stopped by you.") end
    local btn = db().selected and nodeById(db().selected)
    if not btn then return SetStatus("|cffff6060Pick an endless node first.|r") end
    local err = startOn(btn, tonumber(box:GetText()))
    if err then SetStatus("|cffff6060" .. err .. "|r") end
  end)
  tooltip(go, "Go", "Buys ranks in the picked node, one at a time, through the game's own click.",
    "It stops at the amount you typed, or sooner when you run out of currency.",
    "Nothing is applied until you press Apply Changes.")
  m.go = go

  m.status = lower:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  m.status:SetPoint("TOPLEFT", 12, -94)
  m.status:SetWidth(PANEL_W - 24)
  m.status:SetJustifyH("LEFT")
  m.status:SetText("")
  return m
end

local function getRow(i)
  local row = menu.rows[i]
  if row then return row end
  row = CreateFrame("Button", nil, menu.body)
  row:SetSize(PANEL_W - 16, ROW_H - 2)   -- placed by RefreshMenu (the class bar sits between)
  row:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                    edgeSize = 10, insets = { left = 2, right = 2, top = 2, bottom = 2 } })
  row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
  row.icon = row:CreateTexture(nil, "ARTWORK")
  row.icon:SetSize(16, 16)
  row.icon:SetPoint("LEFT", 5, 0)
  row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.name:SetPoint("LEFT", row.icon, "RIGHT", 5, 0)
  row.name:SetPoint("RIGHT", -64, 0)
  row.name:SetJustifyH("LEFT")
  row.rank = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  row.rank:SetPoint("RIGHT", -6, 0)
  row.rank:SetJustifyH("RIGHT")
  row:SetScript("OnClick", function(self)
    if run then return end
    db().selected = self.nodeId
    RefreshMenu()
  end)
  menu.rows[i] = row
  return row
end

function SetStatus(text)
  if menu then menu.status:SetText(text or "") end
  if RefreshMenu then RefreshMenu() end
end

function RefreshMenu()
  local m = menu
  if not m then return end
  local folded = db().menuCollapsed
  m.fold:SetText(folded and "+" or "-")
  if folded then
    m.body:Hide()
    m:SetHeight(30)
    return
  end
  m.body:Show()

  local nodes, core = infiniteNodes()
  local selected = db().selected and nodeById(db().selected)
  if not selected and nodes[1] then
    -- default to the first node that isn't locked
    for _, b in ipairs(nodes) do if not blockOf(b) then selected = b; break end end
    selected = selected or nodes[1]
    db().selected = selected.id
  end

  -- layout: wells, then the class bar, then the class rows
  local y = -18
  local barPlaced = false
  local function placeBar()
    m.classBar:ClearAllPoints()
    m.classBar:SetPoint("TOPLEFT", m.body, "TOPLEFT", 0, y - 2)
    y = y - CLASS_BAR_H
    barPlaced = true
  end
  UIDropDownMenu_SetText(m.drop, className(chosenClass()))

  for i, btn in ipairs(nodes) do
    if i == core + 1 then placeBar() end
    local row = getRow(i)
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", m.body, "TOPLEFT", 8, y)
    y = y - ROW_H
    local _, display, icon = namesOf(btn)
    row.nodeId = btn.id
    row.icon:SetTexture(icon or "Interface\\Icons\\INV_Misc_QuestionMark")
    row.name:SetText(display)
    local block = blockOf(btn)
    local locked = block ~= nil
    local rk = rankOf(btn)
    if locked then
      row.rank:SetText("|cffff6060" .. (SHORT_BLOCK[block] or "locked") .. "|r")
    else
      row.rank:SetText(rk and ("rank " .. fmt(rk)) or "")
    end
    row.icon:SetDesaturated(locked and 1 or nil)
    row.name:SetTextColor(locked and 0.55 or 1, locked and 0.55 or 1, locked and 0.55 or 1)
    if selected and btn.id == selected.id then
      row:SetBackdropColor(0.35, 0.25, 0.55, 0.7)
      row:SetBackdropBorderColor(0.2, 1, 0.2, 1)
    else
      row:SetBackdropColor(0, 0, 0, 0.5)
      row:SetBackdropBorderColor(0.4, 0.4, 0.4, 0.8)
    end
    row:Show()
  end
  for i = #nodes + 1, #m.rows do m.rows[i]:Hide() end
  if #nodes == 0 then m.empty:Show(); y = y - ROW_H else m.empty:Hide() end
  if not barPlaced then placeBar() end   -- no class rows (or no nodes): the bar still shows

  local listH = -y + 8
  m.lower:ClearAllPoints()
  m.lower:SetPoint("TOPLEFT", m.body, "TOPLEFT", 0, -listH)

  -- info on the picked node
  local info = ""
  local selBlock = selected and blockOf(selected)
  if selected then
    local _, display = namesOf(selected)
    if selBlock then
      info = "|cffff6060" .. blockText(selected, selBlock, display) .. "|r"
    else
      local ci = costInfo(selected)
      if ci then
        info = string.format("Next rank costs %s %s\nYou can afford |cff00ff00%s|r more right now.",
          fmt(ci.nextCost), ci.icon, fmt(ci.afford))
      else
        info = display
      end
    end
  end
  m.info:SetText(info)

  local busy = run ~= nil
  m.go:SetText(busy and "Stop" or "Go")
  local canGo = busy or (selected and not selBlock)
  if canGo then m.go:Enable() else m.go:Disable() end
  if busy then m.max:Disable() else m.max:Enable() end

  local statusH = math.max(m.status:GetHeight() or 0, 0)
  if (m.status:GetText() or "") == "" then statusH = 0 end
  m:SetHeight(28 + listH + 94 + statusH + 10)
end

-- Dock beside the skill tree: outside on the right if there's room, else outside on the left,
-- else (the tree fills the screen, e.g. maximized) inside the tree's top-right corner.
-- Edges are compared in screen pixels: the tree may have a different scale than UIParent.
local function dock()
  local tree = _G.skillTreeFrame
  local ts, us = tree:GetEffectiveScale(), UIParent:GetEffectiveScale()
  local screenW = UIParent:GetWidth() * us
  local need = (PANEL_W + 12) * us
  local right, left = (tree:GetRight() or 0) * ts, (tree:GetLeft() or 0) * ts
  menu:ClearAllPoints()
  if screenW - right >= need then
    menu:SetPoint("TOPLEFT", tree, "TOPRIGHT", 6, -24)
  elseif left >= need then
    menu:SetPoint("TOPRIGHT", tree, "TOPLEFT", -6, -24)
  else
    menu:SetPoint("TOPRIGHT", tree, "TOPRIGHT", -14, -100)
  end
end

-- show/hide with the tree, and keep ranks/costs current while it's up
local watcher = CreateFrame("Frame")
local acc = 0
local lastErr
local function watch()
  if treeOpen() then
    menu = menu or makeMenu()
    if not menu:IsShown() then
      dock()
      menu:Show()
    end
    -- after a run: notice Apply Changes / Revert and clear the reminder
    if note and not run then
      local b = bridge()
      local validated = b and b.ValidatedRanks and b.ValidatedRanks()
      local btn = nodeById(note.id)
      local rk = btn and rankOf(btn)
      if validated and rk then
        if (validated[note.id] or 0) >= note.rank then
          note = nil; menu.status:SetText("|cff00ff00Applied.|r")
        elseif rk < note.rank then
          note = nil; menu.status:SetText("Reverted.")
        end
      end
    end
    if not run then RefreshMenu() end
  elseif menu and menu:IsShown() then
    menu:Hide()
  end
end
watcher:SetScript("OnUpdate", function(_, elapsed)
  acc = acc + elapsed
  if acc < 0.25 then return end
  acc = 0
  local ok, err = pcall(watch)
  if not ok and err ~= lastErr then   -- report each distinct error once, don't spam
    lastErr = err
    say("|cffff6060menu error:|r " .. tostring(err))
  end
end)

-- re-dock when the tree is resized (maximize button)
local docked = CreateFrame("Frame")
docked:RegisterEvent("PLAYER_LOGIN")
docked:SetScript("OnEvent", function()
  say("loaded. Open the skill tree for the menu, or type |cffffd100/inf help|r.")
  local tree = _G.skillTreeFrame
  if tree and tree.HookScript then
    tree:HookScript("OnSizeChanged", function() if menu and menu:IsShown() then dock() end end)
  end
end)

-- ------------------------------------------------------------------ chat command
local function listNodes()
  local nodes = infiniteNodes()
  if #nodes == 0 then
    say("No infinite nodes are on the tree right now.")
    return
  end
  say("Endless nodes you can press (class nodes: " .. className(chosenClass()) .. ", change it in the menu):")
  for _, b in ipairs(nodes) do
    local _, display = namesOf(b)
    local block = blockOf(b)
    say("  - " .. display .. (block and (" |cffff6060(" .. blockText(b, block, display) .. ")|r") or ""))
  end
end

local function start(query, want)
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
  if not want or want < 1 then
    local _, display = namesOf(btn)
    say("How many? e.g. |cffffd100/inf " .. (query ~= "" and query or display:lower()) .. " 500|r")
    return
  end
  db().selected = btn.id
  local err = startOn(btn, want)
  if err then say(err) end
end

local function usage()
  say("Bulk-press an infinite skill-tree node (nothing is applied until you press Apply Changes):")
  say("  Use the EbonSkill menu next to the skill tree, or:")
  say("  |cffffd100/inf <name> <count>|r  e.g. /inf endless harvest 500")
  say("  |cffffd100/inf list|r  - show the infinite nodes on your tree")
  say("  |cffffd100/inf stop|r  - stop a run")
  say("The count can go before or after the name. It stops on its own when you cannot afford more.")
end

SLASH_EBONSKILL1 = "/inf"
SLASH_EBONSKILL2 = "/infinite"
SLASH_EBONSKILL3 = "/ebonskill"
SlashCmdList["EBONSKILL"] = function(msg)
  msg = (msg or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local low = msg:lower()
  if low == "" or low == "help" then return usage() end
  if low == "list" then return listNodes() end
  if low == "stop" then
    if run then finish("Stopped by you.") else say("Nothing is running.") end
    return
  end

  -- pull the count out (last or first standalone integer); the rest is the name query
  local want
  local query = (" " .. msg .. " "):gsub("%s(%d+)%s", function(n)
    want = tonumber(n)
    return " "
  end)
  query = query:gsub("^%s+", ""):gsub("%s+$", ""):lower()
  start(query, want)
end
