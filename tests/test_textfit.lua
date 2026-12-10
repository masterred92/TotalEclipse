-- N5: every text line fits the box at the default 280 px width (and shrinks back when the box grows).
-- Widths come from the FRIZQT 12 pt advance table scaled to the font size, so this checks real glyph widths.
package.path = "./tests/?.lua;" .. package.path
local M = require("mock_wow")
M.install()
require("mock_spec").install(M)
local W = dofile("tests/friz12_widths.lua")
local toc = io.popen("ls *.toc"):read("*l")
local ADDON = toc:gsub("%.toc$", "")
local fh = io.open("Spec.lua"); local spec = fh:read("*a"); fh:close()
M.class = spec:match('S%.class, S%.specSkillLine = "[^"]+", "[^"]+", "(%u+)"')
local skill = tonumber(spec:match('S%.class, S%.specSkillLine = "[^"]+", "[^"]+", "%u+", (%d+)'))
M.readable()
M.trees = { { skill, "Spec", 31 } }
if M.class == "MAGE" then M.castTimes[11366] = 6000
elseif M.class == "DRUID" then M.castTimes[2912] = 3500
elseif M.class == "PALADIN" then M.castTimes[635] = 2500 end
local ns = M.loadAddon(".", ADDON)
local S, E, UI = ns.SPEC, ns.E, ns.UI
local check = M.check
M.fire("PLAYER_LOGIN")

local function width12(s)
  s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
  local t = 0
  for c in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do t = t + (W[c] or 7) end
  return t
end
local function measure(f, base)
  f.size = base
  f.GetFont = function(self) return "Fonts\\FRIZQT__.TTF", self.size, "" end
  f.SetFont = function(self, _, sz) self.size = sz end
  f.GetStringWidth = function(self) return width12(self.text_ or "") * self.size / 12 end
end
local frame = UI.Frame()
measure(frame.head, 16)
for _, l in ipairs(frame.lines) do measure(l, 10) end

-- Worst case: three-digit counts, five-character best average, every meter group present.
local function loud(extra)
  local t = setmetatable(extra or {}, { __index = function() return 123 end })
  return t
end
local f = loud({ groups = {}, shares = {}, totals = { damage = 1, healing = 1 }, avg = 123400, bestAvg = 123400, inCombat = false })
for _, g in ipairs(S.meter.groups) do f.groups[g.key] = 1; f.shares[g.key] = 0.456 end
local sess = loud({ shares = f.shares, avg = 123400, bestAvg = 123400, fights = 12, byType = {} })
E.lastFight = f
E.SessionStats = function() return sess end

local function longest()
  UI.Refresh()
  local worst, worstText = 0, ""
  for _, l in ipairs(frame.lines) do
    local w = l:GetStringWidth()
    if w > worst then worst, worstText = w, l.text_ end
  end
  return worst, worstText
end

frame:SetSize(280, 176)
local w, txt = longest()
check(w <= 264, ADDON .. ": every line fits 264 px at 280 wide, worst " .. ("%.0f"):format(w) .. " px: " .. tostring(txt))
if os.getenv("TEXTFIT_REPORT") then
  for i, l in ipairs(frame.lines) do
    io.stdout:write(("%s line %d: natural %.0f px, shown at %.1f pt = %.0f px (box 264): %s"):format(ADDON, i,
      width12(l.text_) * 10 / 12, l.size, l:GetStringWidth(), (l.text_:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))) .. "\n")
  end
end
for i, l in ipairs(frame.lines) do
  check(l.size >= 8, ADDON .. ": line " .. i .. " stays readable (>= 8 pt), is " .. l.size)
end

-- Headlines at 16 pt: the longest the box can show.
local heads = { S.text.up, S.text.spent, S.text.wasted, S.text.waiting }
if (S.proc.max or 1) > 1 then heads[#heads + 1] = S.text.up .. ("  %d/%d  %ds"):format(S.proc.max, S.proc.max, 99) end
for _, h in ipairs(heads) do
  UI.FitText(frame.head, h, 264, 0.75)
  check(frame.head:GetStringWidth() <= 264, ADDON .. ": headline fits 264 px: " .. h)
end

-- A wider box puts the font back at full size; the minimum width box never errors.
frame:SetSize(480, 176)
longest()
for i, l in ipairs(frame.lines) do check(l.size == 10, ADDON .. ": line " .. i .. " back to full size at 480 wide") end
frame:SetSize(190, 176)
longest()
for i, l in ipairs(frame.lines) do check(l.size >= 8, ADDON .. ": line " .. i .. " never below the 80% floor at 190 wide") end

-- No font churn: re-rendering unchanged text (the 0.2 s live tick) calls SetFont zero times, even while shrunk.
local sets = 0
for _, l in ipairs(frame.lines) do
  local set = l.SetFont
  l.SetFont = function(self, ...) sets = sets + 1; return set(self, ...) end
end
longest()
sets = 0
longest(); longest()
check(sets == 0, ADDON .. ": unchanged lines do not call SetFont again, called " .. sets)
-- An over-long multibyte line at the narrowest box stops at the 80% floor and never errors.
local ml = frame.lines[1]
UI.FitText(ml, ("Überschallgeschwindigkeit é ü ß "):rep(6), 174, 0.8)
check(ml.size == 8, ADDON .. ": over-long multibyte text stops at the 80% floor, is " .. ml.size)
UI.FitText(ml, "", 174, 0.8)
check(ml.size == 10, ADDON .. ": empty text is back at full size")

-- SwingState S6: the "By weapon" line with two long weapon names and 4-5 digit counts fits at 280 wide.
if ADDON == "SwingState" then
  frame:SetSize(280, 176)
  for _, counts in ipairs({ { 1234, 1233 }, { 12345, 12344 } }) do
    E.ResetSession()
    E.BumpType("Two-Handed Sword", counts[1]); E.BumpType("One-Handed Sword", counts[2])
    local bw, btxt = longest()
    local found
    for _, l in ipairs(frame.lines) do
      if (l.text_ or ""):find("Two-Handed Sword " .. counts[1], 1, true) then found = l end
    end
    check(found ~= nil, ADDON .. ": By weapon line shows both weapons (" .. counts[1] .. ")")
    check(found and found:GetStringWidth() <= 264 and found.size >= 8 and bw <= 264,
      ADDON .. ": By weapon line fits 264 px, worst " .. ("%.0f"):format(bw) .. " px: " .. tostring(btxt))
  end
end

-- Hosts that cannot measure text keep the plain text.
local plain = M.frameObj()
UI.FitText(plain, "Session: 1 stacks", 100)
check(plain.text_ == "Session: 1 stacks", ADDON .. ": no measuring, text still set")
M.done("test_textfit (" .. ADDON .. ")")
