-- Total Eclipse: Eclipse / Starfire counter for Balance Druids on WoW: Forever. Written from scratch (MIT).
--
-- Forever's talent (wowforeverbuilder, client text): Wrath cuts the cast time of your next 2 Starfires by 0.17/0.33/0.50
-- sec, stores up to 4 charges and lasts 15 sec. Client data (wago.tools db2, build 1.60.1.71037): talent 408248, the
-- charge buff 408255 (stacks to 4, 15 sec; 408248 is the talent). Starfire ranks 2912, 8949-8951, 9875, 9876, 25298;
-- Wrath 5176-5180, 6780, 8905, 9912. (441260, also named Eclipse, never expires and is not the charge buff.)
--
-- What it counts: charges gained, Starfires cast on a charge, Wraths cast at 4 charges (capped: that charge is lost)
-- and charges left when Eclipse runs out. When the buff is hidden in combat, a Starfire is "on a charge" when its
-- cast time is shorter than the normal one the addon learns from your own casts ("speed" mode).
local _, ns = ...
local L = ns.Core.L
local S = {}
ns.SPEC = S

S.id, S.title, S.class, S.specSkillLine = "TotalEclipse", "Total Eclipse", "DRUID", 574
S.global, S.db = "KennyTotalEclipse", "KennyTotalEclipseDB"
S.slash = { "/eclipse", "/totaleclipse" }
S.frameIcon = "Interface\\Icons\\Spell_Arcane_StarFire"
S.STARFIRE = { 2912, 8949, 8950, 8951, 9875, 9876, 25298 }
S.WRATH = { 5176, 5177, 5178, 5179, 5180, 6780, 8905, 9912 }
S.proc = { auras = { 408255 }, auraNames = { ["Eclipse"] = true }, max = 4, seconds = 15, consumeAll = false }
S.speedMode = "speed"
S.counters = { "starfires", "fast", "slow", "wraths" }
S.meter = { type = "damage", main = "starfire", avgOf = "starfires", mainName = L["Starfire"],
  groups = { { key = "starfire", label = L["Starfire"], ids = S.STARFIRE },
             { key = "wrath", label = L["Wrath"], ids = S.WRATH, show = true },
             { key = "moonfire", label = L["Moonfire"], ids = { 8921, 8924, 8925, 8926, 8927, 8928, 8929, 9833, 9834, 9835 }, show = true } } }
S.text = { up = L["ECLIPSE!"], spent = L["FAST STARFIRE!"], wasted = L["CHARGES LOST"], waiting = L["Waiting for Eclipse..."],
  gainedL = L["charges"], spentL = L["fast"], classOnly = L["this box only shows on a Druid."],
  noLine = L["No Starfire meter line: counting procs only."] }
S.sounds = { starfire = 568008, moonfire = 569023, nature = 569708 }
S.theme = { frame = "5E6FD0", title = "E2E6FF", accent = "B9C6FF", bg = { 0.02, 0.02, 0.07 }, sound = 568008, order = { 574, 134, 573 },
  trees = { [574] = { accent = "B9C6FF", sound = 568008 }, [134] = { accent = "FFB347", sound = 569315 },
            [573] = { accent = "6FE08A", sound = 569708 } } }

local SF, WR = {}, {}
for _, id in ipairs(S.STARFIRE) do SF[id] = true end
for _, id in ipairs(S.WRATH) do WR[id] = true end
local function isStar(E, id) return SF[id] or E.Like(id, 2912) end
local function isWrath(E, id) return WR[id] or E.Like(id, 5176) end
local pending = {}
local FAST_MS = 150 -- a Starfire at least this much shorter than normal was on a charge (rank 1 is 170 ms; 150 ms leaves a little room when haste cannot be read)

function S.OnCastStart(E, spellID, guid)
  if not isStar(E, spellID) then return end
  local ct = E.CastTime(spellID)
  E.NoteBase("starfire", ct)
  local base = E.ExpectedBase("starfire")
  if E.mode == "aura" then pending[guid or "?"] = E.proc.up
  elseif ct and base then pending[guid or "?"] = ct <= base - FAST_MS end
end

function S.OnCast(E, spellID, guid)
  if isWrath(E, spellID) then
    E.Bump("wraths")
    return
  end
  if not isStar(E, spellID) then return end
  local fast = pending[guid or "?"]
  pending[guid or "?"] = nil
  E.Bump("starfires")
  if fast == nil and E.mode == "aura" then fast = E.proc.up end
  if fast == nil then return end
  if fast then E.Bump("fast"); E.Spend(1) else E.Bump("slow") end
end

function S.OnCastCancel(_, guid) pending[guid or "?"] = nil end

function S.OnLogin(E) E.NoteBase("starfire", E.CastTime(2912)) end

function S.FightLine(_, f)
  return ("|cffffd100%s:|r %d %s, %d %s  |cffffd100%s:|r %d"):format(L["Starfire"], f.fast or 0, L["fast"], f.slow or 0, L["slow"],
    L["Wraths"], f.wraths or 0)
end
function S.StateLines(E) return { ("Starfire normal cast time learned: %s ms"):format(tostring(E.Base("starfire"))) } end
