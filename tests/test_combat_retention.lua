package.path = "./tests/?.lua;" .. package.path
local M = require("mock_wow"); M.install(); require("mock_spec").install(M)
local ADDON = io.popen("ls *.toc"):read("*l"):gsub("%.toc$", "")
local fh = io.open("Spec.lua"); local spec = fh:read("*a"); fh:close()
M.class = spec:match('S%.class, S%.specSkillLine = "[^"]+", "[^"]+", "(%u+)"')
local skill = tonumber(spec:match('S%.class, S%.specSkillLine = "[^"]+", "[^"]+", "%u+", (%d+)'))
M.readable(); M.trees = {{skill,"Spec",31}}
local ns = M.loadAddon(".", ADDON); local E,S=ns.E,ns.SPEC
M.fire("PLAYER_LOGIN")
local key = S.meter.avgOf; local main = S.meter.main
local function history() return #(E.DB().history or {}) end
local function meter(amount) return {[S.meter.type]={total=amount,groups={[main]=amount},rows={}}} end
M.combatStart(); E.Bump(key,2); M.combat=false; M.meterID = (M.meterID or 7) + 1; M.fire("DAMAGE_METER_COMBAT_SESSION_UPDATED", 0, M.meterID); M.fire("PLAYER_REGEN_ENABLED")
M.advance(0.1); M.combatStart(); E.Bump(key,2); M.combatEnd({},0)
M.check(history()==2, "rapid re-pull preserves first observed fight, not just second (history="..history()..")")
local prior = E.DB().history[1]
M.check(prior and prior.counters[key]==2 and prior.totals[S.meter.type]==nil,
  "interrupted reading retains observed count, leaves meter unknown")
if S.id == "OverloadBearing" then
  E.ResetSession(); M.combatStart(); M.cast(S.LB[1]); M.advance(0.1); M.cast(S.LB[1])
  M.combat=false; M.meterID = (M.meterID or 7) + 1; M.fire("DAMAGE_METER_COMBAT_SESSION_UPDATED", 0, M.meterID); M.fire("PLAYER_REGEN_ENABLED"); M.combatStart()
  local h=E.DB().history[history()]
  M.check(h.counters.dry==2, "trailing dry spell belongs to ending pull")
  M.combatEnd({},0)
end
if S.id == "NovaCharge" then
  E.ResetSession(); M.combatStart(); E.Bump(key,2); M.combat=false
  local read = E.ReadMeter
  E.ReadMeter = function(kind) if kind=="healing" then return meter(200).healing end end
  M.meterID = (M.meterID or 7) + 1; M.fire("DAMAGE_METER_COMBAT_SESSION_UPDATED", 0, M.meterID); M.fire("PLAYER_REGEN_ENABLED"); M.advance(0.6); M.combatStart()
  local h=E.DB().history[history()]
  M.check(h.groups[main]==200 and h.totals.damage==nil, "healing retained, unavailable damage remains unknown")
  E.ReadMeter=read; M.combatEnd({},0)
end
E.ResetSession()
local before = history()
M.combatStart(); E.Bump(key,2); M.combat=false; M.meterID = (M.meterID or 7) + 1; M.fire("DAMAGE_METER_COMBAT_SESSION_UPDATED", 0, M.meterID); M.fire("PLAYER_REGEN_ENABLED"); E.ResetSession(); M.advance(5)
M.check(E.Session().fights==0 and E.lastFight==nil, "session reset cannot be repopulated by old callback (fights="..E.Session().fights..")")
M.check(history()==before+1, "reset retains pending observed history")
E.ResetSession()
E.StartFight(); E.Bump(key,2); E.FinishFight(E.fight,meter(100))
E.StartFight(); E.FinishFight(E.fight,meter(900))
M.check(E.SessionStats().avg==50,"paired average 100/2 excludes unmatched 900 (reported "..tostring(E.SessionStats().avg)..")")
M.check(E.Session().groups[main]==1000, "all measured group totals retained")
-- Legacy aggregate fields are not a paired sample. The next known pair is valid on its own.
E.ResetSession()
E.Session().avgAmount, E.Session().avgCount = nil, nil
E.Session().groups[main], E.Session().measured = 900, 3
M.check(E.SessionStats().avg==nil, "legacy unpaired average marked unknown")
E.StartFight(); E.Bump(key,2); E.FinishFight(E.fight,meter(100))
M.check(E.SessionStats().avg==50 and E.Session().groups[main]==1000, "fresh paired sample preserves legacy totals")
-- An old, missing, or ambiguous session ID cannot supply the current fight.
M.fire("PLAYER_REGEN_DISABLED")
local previous = M.meterID or 7
M.fire("DAMAGE_METER_COMBAT_SESSION_UPDATED", 0, previous)
M.check(E.MeterSource("damage") == nil, "old session refused")
M.meterID = previous + 1
M.check(E.MeterSource("damage") == nil, "unobserved session refused")
M.fire("DAMAGE_METER_COMBAT_SESSION_UPDATED", 0, M.meterID)
M.check(E.MeterSource("damage") ~= nil, "observed new session is readable by ID")
M.fire("DAMAGE_METER_COMBAT_SESSION_UPDATED", 0, M.meterID + 1)
M.check(E.MeterSource("damage") == nil, "multiple possible session IDs refused")
M.fire("DAMAGE_METER_RESET")
M.check(E.MeterSource("damage") == nil, "reset invalidates attribution")
M.done(ADDON .. " regressions")
