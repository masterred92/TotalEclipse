-- The box: a small themed frame in the Shadow Count / Gale Count style. Blizzard textures and fonts only.
-- In combat the meter's numbers are secret, so the meter line waits for the fight to end and never guesses.
local _, ns = ...
local C, Core = ns.Compat, ns.Core
local L = Core.L
local E, S = ns.E, ns.SPEC

local UI = {}
ns.UI = UI
local frame, db, settings
local flash = nil   -- { text = , untilT = } a short headline after a spend or a waste
local preview = nil -- { left = seconds } while the test preview runs
local hovering = false
local function mustWait()
  if C.InCombat() and frame and frame:IsProtected() then UI.layoutPending = true return true end
  return false
end
local BAR = "Interface\\TargetingFrame\\UI-StatusBar"
local GRIP = "Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up"
local LOCKED, UNLOCKED = "Interface\\Buttons\\LockButton-Locked-Up", "Interface\\Buttons\\LockButton-Unlocked-Up"
local GOLD = "|cffffd100"
local BG, EDGE = "Interface\\Tooltips\\UI-Tooltip-Background", "Interface\\Tooltips\\UI-Tooltip-Border"
local MIN_W, MIN_H, MAX_W, MAX_H = 190, 130, 480, 320
local FADE_ALPHA, COMPACT_H, FLASH_SECONDS = 0.35, 60, 2
UI.DEFAULT_POINT = { "CENTER", 0, -210 }

local function fs(parent, font)
  local f = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
  f:SetJustifyH("LEFT")
  return f
end
-- N5 text fit: a line that is wider than its box shrinks its font (never below FIT_FLOOR of its normal size) so the
-- figures at the end stay visible; anything still too wide ends in "..." as before. Font and text changes on this
-- plain frame are safe in combat. Hosts that cannot measure text (no GetFont/GetStringWidth numbers) keep the old behaviour.
local FIT_FLOOR, HEAD_FLOOR = 0.8, 0.75
local fitBase = setmetatable({}, { __mode = "k" })
local fitLast = setmetatable({}, { __mode = "k" }) -- last { text, avail, floor, size } per FontString
local function fitText(f, text, avail, floor)
  local path, size, flags = f:GetFont()
  local last = fitLast[f]
  -- The live box re-renders every 0.2 s: same text, same room and the size we set last time means nothing to do.
  if last and last[1] == text and last[2] == avail and last[3] == floor and last[4] == size then return end
  f:SetText(text)
  if not (path and tonumber(size)) then return end
  fitBase[f] = fitBase[f] or size
  local base = fitBase[f]
  local min, s = base * floor, base
  local w = f:GetStringWidth()
  if type(w) == "number" and type(avail) == "number" and avail > 0 and size > 0 then
    local need = w * base / size -- width at the normal size; text width scales with the font size
    if need > avail then s = math.max(min, math.floor(base * avail / need * 2) / 2) end
  end
  -- SetFont only when the size really changes, then step down while the client still measures it too wide.
  if s ~= size then f:SetFont(path, s, flags) end
  if s ~= base then
    while s > min and f:GetStringWidth() > avail do
      s = math.max(min, s - 0.5)
      f:SetFont(path, s, flags)
    end
  end
  last = last or {}
  last[1], last[2], last[3], last[4] = text, avail, floor, s
  fitLast[f] = last
end
function UI.FitText(f, text, avail, floor) return fitText(f, text, avail, floor or FIT_FLOOR) end
local function label(text) return GOLD .. text .. ":|r " end
local function clock() return C.Clock() end

function UI.Place()
  if not frame or mustWait() then return end
  frame:ClearAllPoints()
  local p = db.point
  if p then frame:SetPoint(p[1], UIParent, p[1], p[2], p[3])
  else frame:SetPoint(UI.DEFAULT_POINT[1], UIParent, UI.DEFAULT_POINT[1], UI.DEFAULT_POINT[2], UI.DEFAULT_POINT[3]) end
end

function UI.ApplyTheme(th)
  if not frame or not th then return end
  frame:SetBackdropBorderColor(th.frame[1], th.frame[2], th.frame[3], 1)
  frame.title:SetTextColor(th.title[1], th.title[2], th.title[3])
  frame.rule:SetColorTexture(th.accent[1], th.accent[2], th.accent[3], 0.6)
  frame.bar:SetStatusBarColor(th.accent[1], th.accent[2], th.accent[3])
  frame.glow:SetColorTexture(th.accent[1], th.accent[2], th.accent[3], 0.18)
  frame.tree:SetText(th.tree or "")
  UI.ColorHead()
  UI.Refresh()
end

function UI.ClickThroughActive() return settings.locked == true and settings.clickThrough == true end
function UI.UpdateMouse() if frame and not mustWait() then frame:EnableMouse(not UI.ClickThroughActive()) end end
function UI.UpdateLock()
  frame.lock.icon:SetTexture(settings.locked and LOCKED or UNLOCKED)
  frame.grip:SetShown(not settings.locked and not settings.compact)
  UI.UpdateMouse()
end

function UI.ApplyLayout()
  if not frame or mustWait() then return false end
  UI.layoutPending = false
  frame:SetScale(settings.scale or 1)
  local compact = settings.compact == true
  frame:SetSize(settings.width, compact and COMPACT_H or settings.height)
  for _, l in ipairs(frame.lines) do l:SetShown(not compact) end
  frame.title:SetShown(not compact)
  frame.tree:SetShown(not compact)
  frame.icon:SetShown(not compact)
  frame.count:SetShown(compact)
  frame.head:ClearAllPoints()
  if compact then frame.head:SetPoint("TOPLEFT", 8, -10) else frame.head:SetPoint("TOPLEFT", 8, -34) end
  frame.head:SetPoint("RIGHT", compact and frame.count or frame, compact and "LEFT" or "RIGHT", compact and -4 or -8, 0)
  UI.UpdateLock()
end

local function inFight() return C.InCombat() or (E.fight and E.fight.inCombat) end
function UI.TargetAlpha()
  if not settings.fade or inFight() or hovering or preview or E.proc.up then return 1 end
  return FADE_ALPHA
end
function UI.UpdateAlpha() if frame then frame:SetAlpha(UI.TargetAlpha()) end end
local function hoverCheck() hovering = frame and frame:IsMouseOver() or false; UI.UpdateAlpha() end

function UI.UpdateVisibility()
  if not frame or mustWait() then return end
  frame:SetShown(settings.shown and E.ClassMatches())
end

function UI.Build(database, s)
  db, settings = database, s
  frame = CreateFrame("Frame", "Kenny" .. S.id .. "Frame", UIParent, "BackdropTemplate")
  frame:SetFrameStrata("MEDIUM")
  frame:SetClampedToScreen(true)
  frame:SetBackdrop({ bgFile = BG, edgeFile = EDGE, edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
  local bg = S.theme.bg or { 0.04, 0.04, 0.06 }
  frame:SetBackdropColor(bg[1], bg[2], bg[3], 0.9)
  frame:EnableMouse(true)
  frame:SetMovable(true)
  frame:SetResizable(true)
  frame:SetResizeBounds(MIN_W, MIN_H, MAX_W, MAX_H)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnEnter", function() hovering = true; UI.UpdateAlpha() end)
  frame:SetScript("OnLeave", hoverCheck)
  frame:SetScript("OnMouseUp", function(self, button) if button == "RightButton" then UI.OpenMenu(self) end end)
  frame:SetScript("OnDragStart", function(self) if not settings.locked and not C.InCombat() then self:StartMoving() end end)
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local p, _, _, x, y = self:GetPoint()
    if p then db.point = { p, x, y } end
  end)

  frame.glow = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
  frame.glow:SetPoint("TOPLEFT", 4, -4)
  frame.glow:SetPoint("BOTTOMRIGHT", -4, 4)
  frame.glow:Hide()
  frame.icon = frame:CreateTexture(nil, "ARTWORK")
  frame.icon:SetTexture(S.frameIcon)
  frame.icon:SetSize(18, 18)
  frame.icon:SetPoint("TOPLEFT", 8, -7)
  frame.title = fs(frame, "GameFontNormal")
  frame.title:SetPoint("LEFT", frame.icon, "RIGHT", 5, 0)
  frame.title:SetText(S.title)
  frame.title:SetWordWrap(false)
  local lock = CreateFrame("Button", nil, frame)
  lock:SetSize(16, 16)
  lock:SetPoint("TOPRIGHT", -7, -8)
  lock.icon = lock:CreateTexture(nil, "ARTWORK")
  lock.icon:SetAllPoints()
  lock.icon:SetTexCoord(6 / 32, 25 / 32, 7 / 32, 25 / 32)
  lock:SetScript("OnClick", function() UI.SetLocked(not settings.locked) end)
  lock:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOPRIGHT")
    GameTooltip:SetText(settings.locked and L["Box locked"] or L["Box unlocked"])
    GameTooltip:AddLine(settings.locked and L["Click to unlock it."] or L["Drag the box to move it. Click to lock it."], 1, 1, 1, true)
    GameTooltip:AddLine(L["Right-click the box for quick options."], 1, 1, 1, true)
    GameTooltip:Show()
  end)
  lock:SetScript("OnLeave", function() GameTooltip:Hide(); hoverCheck() end)
  frame.lock = lock
  frame.tree = fs(frame, "GameFontDisableSmall")
  frame.tree:SetPoint("RIGHT", lock, "LEFT", -2, 0)
  frame.tree:SetJustifyH("RIGHT")
  frame.title:SetPoint("RIGHT", frame.tree, "LEFT", -4, 0)
  frame.rule = frame:CreateTexture(nil, "ARTWORK")
  frame.rule:SetHeight(1)
  frame.rule:SetPoint("TOPLEFT", 8, -28)
  frame.rule:SetPoint("TOPRIGHT", -8, -28)
  frame.count = fs(frame, "GameFontHighlight")
  frame.count:SetPoint("RIGHT", lock, "LEFT", -6, 0)
  frame.count:SetJustifyH("RIGHT")
  frame.head = fs(frame, "GameFontNormalLarge")
  frame.head:SetWordWrap(false)
  frame.lines = {}
  local prev = frame.head
  for i = 1, 4 do
    local l = fs(frame)
    l:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, i == 1 and -6 or -3)
    l:SetPoint("RIGHT", frame, "RIGHT", -8, 0)
    l:SetWordWrap(false)
    frame.lines[i] = l
    prev = l
  end
  frame.bar = CreateFrame("StatusBar", nil, frame)
  frame.bar:SetStatusBarTexture(BAR)
  frame.bar:SetMinMaxValues(0, 1)
  frame.bar:SetValue(0)
  frame.bar:SetHeight(8)
  frame.bar:SetPoint("BOTTOMLEFT", 8, 8)
  frame.bar:SetPoint("BOTTOMRIGHT", -22, 8)
  local grip = CreateFrame("Button", nil, frame)
  grip:SetSize(14, 14)
  grip:SetPoint("BOTTOMRIGHT", -4, 4)
  grip:SetNormalTexture(GRIP)
  grip:SetScript("OnMouseDown", function() if not settings.locked and not C.InCombat() then frame:StartSizing("BOTTOMRIGHT") end end)
  grip:SetScript("OnMouseUp", function()
    frame:StopMovingOrSizing()
    settings.width = math.floor(frame:GetWidth() + 0.5)
    settings.height = math.floor(frame:GetHeight() + 0.5)
  end)
  frame.grip = grip
  frame:SetScript("OnSizeChanged", function() UI.Refresh() end)
  UI.Place()
  UI.ApplyLayout()
  UI.ApplyTheme(E.theme)
  UI.UpdateVisibility()
  UI.UpdateAlpha()
end
function UI.Frame() return frame end

-- ---------- headline ----------
function UI.TimeLeft()
  local t = E.proc.untilT
  if not (E.proc.up and t) then return nil end
  return math.max(0, math.ceil(t - clock()))
end

function UI.Headline()
  if preview then return S.text.up .. (S.proc.max and S.proc.max > 1 and ("  %d/%d"):format(S.proc.max, S.proc.max) or "") .. "  " .. preview.left .. "s" end
  if flash and clock() < flash.untilT then return flash.text end
  if E.proc.up then
    local h = S.text.up
    if (S.proc.max or 1) > 1 then h = h .. ("  %d/%d"):format(E.proc.stacks, S.proc.max) end
    local left = UI.TimeLeft()
    if left then h = h .. ("  %ds"):format(left) end
    return h
  end
  return S.text.waiting
end

local tickAcc = 0
local function onUpdate(_, elapsed) UI.Tick(elapsed) end
local function syncTicker()
  if not frame then return end
  if E.proc.up or preview ~= nil or flash ~= nil then
    if not frame:GetScript("OnUpdate") then
      tickAcc = 0
      frame:SetScript("OnUpdate", onUpdate)
    end
  elseif frame:GetScript("OnUpdate") then
    frame:SetScript("OnUpdate", nil)
  end
end
function UI.Tick(elapsed)
  tickAcc = tickAcc + (elapsed or 0)
  if tickAcc < 0.2 then return end
  tickAcc = 0
  if preview then
    preview.acc = (preview.acc or 0) + 1
    if preview.acc >= 5 then preview.acc = 0; preview.left = preview.left - 1 end
    if preview.left <= 0 then UI.StopPreview() end
  end
  if flash and clock() >= flash.untilT then flash = nil end
  UI.RenderLive()
  syncTicker()
end

function UI.OnProc(up)
  if not frame then return end
  frame.glow:SetShown(up or preview ~= nil)
  UI.UpdateAlpha()
  UI.RenderLive()
  syncTicker()
end
function UI.OnInstant()
  flash = { text = S.text.up, untilT = clock() + FLASH_SECONDS }
  if frame then frame.glow:Show(); C_Timer.After(FLASH_SECONDS, function() if frame and not E.proc.up and not preview then frame.glow:Hide() end end) end
  UI.UpdateAlpha()
  UI.RenderLive()
  syncTicker()
end
function UI.OnSpent()
  flash = { text = S.text.spent, untilT = clock() + FLASH_SECONDS }
  UI.RenderLive()
  syncTicker()
end
function UI.OnWaste(kind, n)
  local word = kind == "capped" and L["capped"] or (kind == "overwritten" and L["overwritten"] or L["expired"])
  local title = (settings.compact and (S.text.wastedShort or L["LOST"])) or S.text.wasted
  flash = { text = ("%s  -%d %s"):format(title, n, word), untilT = clock() + FLASH_SECONDS, waste = true }
  UI.RenderLive()
  syncTicker()
end
function UI.OnCombat()
  if C.InCombat() then
    if preview then UI.StopPreview() end
    if frame then frame:StopMovingOrSizing() end
  elseif UI.layoutPending then
    UI.ApplyLayout()
    UI.Place()
    UI.UpdateVisibility()
  end
  UI.UpdateAlpha()
  UI.Refresh()
  syncTicker()
end

function UI.StartPreview()
  if C.InCombat() or not frame then return false end
  preview = { left = 10 }
  frame.glow:Show()
  E.Play()
  UI.UpdateAlpha()
  UI.RenderLive()
  syncTicker()
  return true
end
function UI.StopPreview()
  preview = nil
  if frame then frame.glow:SetShown(E.proc.up) end
  UI.UpdateAlpha()
  UI.Refresh()
  syncTicker()
end
function UI.PreviewActive() return preview ~= nil end

-- ---------- text lines ----------
local function counts(t)
  if S.CountsLine then return S.CountsLine(E, t) end
  return ("%d %s, %d %s, %d %s"):format(t.gained or 0, S.text.gainedL, t.spent or 0, S.text.spentL, t.wasted or 0, L["wasted"])
end

function UI.MeterLine()
  local f = E.lastFight
  if inFight() then return label(S.meter.mainName) .. L["share after combat"] end
  if not f then return label(S.meter.mainName) .. L["No fights yet."] end
  if not f.groups[S.meter.main] then
    if next(f.totals) == nil then return label(S.meter.mainName) .. L["no readable meter data"] end
    return S.text.noLine
  end
  local parts = { label(S.meter.mainName) .. E.Pct(f.shares[S.meter.main]) }
  if f.avg then parts[#parts + 1] = L["avg"] .. " " .. E.Short(f.avg) end
  for _, g in ipairs(S.meter.groups) do
    if g.key ~= S.meter.main and g.show and f.shares[g.key] then parts[#parts + 1] = g.label .. " " .. E.Pct(f.shares[g.key]) end
  end
  return table.concat(parts, "  ")
end

function UI.Lines()
  local f = E.fight.inCombat and E.fight or (E.lastFight or E.fight)
  local s = E.SessionStats() or {}
  local extra = S.FightLine and S.FightLine(E, f) or ""
  local sess = label(L["Session"]) .. counts(s)
  if s.avg then sess = sess .. ", " .. L["best"] .. " " .. E.Short(s.bestAvg) end
  return { label(L["Fight"]) .. counts(f), extra, UI.MeterLine(), sess }
end

function UI.RenderShareBar()
  local f = E.lastFight
  local v = (not inFight() and f and f.shares[S.meter.main]) or 0
  frame.bar:SetValue(v)
end

function UI.CountText()
  local f = E.fight.inCombat and E.fight or (E.lastFight or E.fight)
  if S.CountText then return S.CountText(E, f) end
  return ("%d/%d"):format(f.spent or 0, f.gained or 0)
end

function UI.ColorHead()
  if not frame then return end
  if flash and clock() < flash.untilT and flash.waste then
    frame.head:SetTextColor(1, 0.35, 0.2)
  elseif E.theme and E.theme.accent then
    local a = E.theme.accent
    frame.head:SetTextColor(a[1], a[2], a[3])
  end
end

function UI.RenderLive()
  if not frame then return end
  local compact = settings.compact == true
  local hw = compact and tonumber(frame.head:GetWidth()) or 0
  fitText(frame.head, UI.Headline(), hw > 0 and hw or ((tonumber(frame:GetWidth()) or 0) - 16), HEAD_FLOOR)
  frame.count:SetText(UI.CountText())
  UI.ColorHead()
end

function UI.Refresh()
  if not frame then return end
  local lines = UI.Lines()
  local avail = (tonumber(frame:GetWidth()) or 0) - 16
  for i, l in ipairs(frame.lines) do fitText(l, lines[i] or "", avail, FIT_FLOOR) end
  UI.RenderShareBar()
  UI.RenderLive()
end

function UI.SetLocked(v)
  settings.locked = v and true or false
  UI.UpdateLock()
  Core.Print(settings.locked and L["frame locked."] or L["frame unlocked."])
end

local function onOff(v) return v and L["on"] or L["off"] end

-- ---------- slash command ----------
local function help()
  local c = ns.SLASH[1]
  local files = {}
  for k in pairs(S.sounds) do files[#files + 1] = k end
  table.sort(files)
  Core.Print(c .. " show | hide | lock | unlock | resetpos | scale 0.5-2 | size [w] [h] | reset | test")
  Core.Print(c .. " sound every|spend|record|off  |  soundfile theme|" .. table.concat(files, "|"))
  Core.Print(c .. " fade | compact | clickthrough | menu")
  Core.Print(c .. " learn | learn show | learn clear  (" .. L["records spell IDs, buffs and meter lines for the in-game check"] .. ")")
  Core.Print(c .. " meter | history | theme | debug | report | relearn  (" .. L["forget the auto-learned spell IDs"] .. ")")
end

local function handle(msg)
  if not (db and frame) then return end
  local cmd, a, b = (msg or ""):lower():match("^(%S*)%s*(%S*)%s*(%S*)")
  if cmd == "show" then
    settings.shown = true
    if not E.ClassMatches() then Core.Print(S.text.classOnly) end
    UI.UpdateVisibility(); UI.Refresh()
  elseif cmd == "hide" then settings.shown = false; UI.UpdateVisibility()
  elseif cmd == "lock" then UI.SetLocked(true)
  elseif cmd == "unlock" then UI.SetLocked(false)
  elseif cmd == "resetpos" then
    db.point = nil; settings.width, settings.height, settings.scale = E.DEFAULTS.width, E.DEFAULTS.height, 1
    UI.ApplyLayout(); UI.Place(); Core.Print(L["frame moved back to its default spot and size."])
  elseif cmd == "scale" and tonumber(a) then
    settings.scale = math.max(0.5, math.min(2, tonumber(a))); UI.ApplyLayout()
  elseif cmd == "size" and tonumber(a) and tonumber(b) then
    settings.width = math.max(MIN_W, math.min(MAX_W, math.floor(tonumber(a))))
    settings.height = math.max(MIN_H, math.min(MAX_H, math.floor(tonumber(b))))
    UI.ApplyLayout()
  elseif cmd == "reset" then E.ResetSession(); Core.Print(L["session reset."])
  elseif cmd == "sound" and E.SOUND_MODES[a] then settings.sound = a; Core.Print(L["sound:"] .. " " .. a)
  elseif cmd == "soundfile" and (a == "theme" or S.sounds[a]) then settings.soundFile = a; E.Play()
  elseif cmd == "fade" then settings.fade = not settings.fade; UI.UpdateAlpha(); Core.Print(L["idle fade:"] .. " " .. onOff(settings.fade))
  elseif cmd == "compact" then
    settings.compact = not settings.compact; UI.ApplyLayout(); UI.Refresh()
    Core.Print(L["compact mode:"] .. " " .. onOff(settings.compact))
  elseif cmd == "clickthrough" then
    settings.clickThrough = not settings.clickThrough; UI.UpdateMouse()
    Core.Print(L["click-through when locked:"] .. " " .. onOff(settings.clickThrough))
  elseif cmd == "menu" then
    if not UI.OpenMenu(frame) and C.InCombat() then Core.Print(L["not in combat."]) end
  elseif cmd == "test" then
    if not UI.StartPreview() then Core.Print(L["not in combat."]) end
  elseif cmd == "learn" then
    if a == "show" then
      if C.InCombat() then Core.Print(L["not in combat."])
      else Core.ShowText(S.id .. "Learn", S.title .. " - " .. L["learn mode"], table.concat(E.LearnLines(), "\n")) end
    elseif a == "clear" then db.learn = nil; Core.Print(L["learn mode records cleared."])
    else settings.learn = not settings.learn; Core.Print(L["learn mode:"] .. " " .. onOff(settings.learn)) end
  elseif cmd == "relearn" then
    E.Relearn(); Core.Print(L["forgot the learned spell IDs; they are detected again on the next proc."])
  elseif cmd == "theme" then
    local th = E.UpdateTheme()
    Core.Print(L["theme"] .. ": " .. tostring(th.tree or L["class default"]))
  elseif cmd == "meter" then
    if C.InCombat() then Core.Print(L["not in combat."]) return end
    for _, kind in ipairs(E.Kinds()) do
      local r, why = E.ReadMeter(kind)
      if not r then Core.Print(L["no readable meter data"] .. " (" .. tostring(why) .. ")")
      else
        Core.Print(("%s %s"):format(kind == "healing" and L["your healing:"] or L["your damage:"], E.Short(r.total)))
        for i = 1, math.min(8, #r.rows) do
          local row = r.rows[i]
          local tag = ""
          for _, g in ipairs(S.meter.groups) do
            if (g.type or S.meter.type) == kind and E.InGroup(g, row.spellID) then tag = "  <- " .. g.label break end
          end
          Core.Print(("  %d  %s  %s%s"):format(row.spellID, tostring(E.SpellName(row.spellID)), E.Short(row.amount), tag))
        end
      end
    end
  elseif cmd == "history" then
    Core.Print("Recent fights: observed counts only; unavailable meter values are unknown.")
    for _, line in ipairs(E.HistoryLines()) do Core.Print(line) end
  elseif cmd == "debug" then Core.PrintDebug()
  elseif cmd == "report" then if C.InCombat() then Core.Print(L["not in combat."]) else Core.ShowReport(E.StateLines()) end
  else help() end
end
UI.Handle = handle

local KEY = "KENNY" .. S.id:upper()
for i, cmd in ipairs(ns.SLASH) do _G["SLASH_" .. KEY .. i] = cmd end
SlashCmdList[KEY] = handle

-- ---------- right-click quick menu (Blizzard's MenuUtil; out of combat only) ----------
local function act(msg) return function() if not C.InCombat() then handle(msg) end end end

function UI.BuildMenu(_, root)
  root:CreateTitle(S.title)
  local sound = root:CreateButton(L["Sound"])
  for _, m in ipairs({ { "every", L["Every proc"] }, { "spend", L["Every spend"] }, { "record", L["New best average only"] }, { "off", L["Off"] } }) do
    sound:CreateRadio(m[2], function() return settings.sound == m[1] end, act("sound " .. m[1]))
  end
  root:CreateDivider()
  root:CreateCheckbox(L["Idle fade out of combat"], function() return settings.fade == true end, act("fade"))
  root:CreateCheckbox(L["Compact mode"], function() return settings.compact == true end, act("compact"))
  root:CreateCheckbox(L["Locked"], function() return settings.locked == true end,
    function() if not C.InCombat() then handle(settings.locked and "unlock" or "lock") end end)
  root:CreateCheckbox(L["Click-through when locked"], function() return settings.clickThrough == true end, act("clickthrough"))
  root:CreateCheckbox(L["Learn mode"], function() return settings.learn == true end, act("learn"))
  root:CreateDivider()
  root:CreateButton(L["Test preview"], act("test"))
  root:CreateButton(L["Reset session"], act("reset"))
  root:CreateButton(L["Reset position"], act("resetpos"))
end

function UI.OpenMenu(owner)
  if not frame or C.InCombat() then return false end
  if not (MenuUtil and MenuUtil.CreateContextMenu) then
    Core.Print(L["no quick menu on this client; type"] .. " " .. ns.SLASH[1] .. " " .. L["for the commands."])
    return false
  end
  return (Core.SafeCall("menu", MenuUtil.CreateContextMenu, owner or frame, UI.BuildMenu))
end
