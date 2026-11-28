-- Checks for the release-review should-fix items S2-S4 (right class).
package.path = "./tests/?.lua;" .. package.path
local M = require("mock_wow")
M.install()
require("mock_spec").install(M)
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

-- S2: PLAYER_REGEN_DISABLED fires before lockdown; treat E.fight.inCombat as in combat.
M.combat = false
M.fire("PLAYER_REGEN_DISABLED")
check(E.fight.inCombat == true, "S2: fight flagged in combat")
check(M.combat == false, "S2: lockdown still off (the bug case)")
check(UI.TargetAlpha() == 1, "S2: box at full alpha at the pull before lockdown")
check(UI.MeterLine():find("share after combat", 1, true), "S2: meter line waits at the pull before lockdown")
UI.RenderShareBar()
check((UI.Frame().bar.value or 0) == 0, "S2: share bar hidden at the pull before lockdown")
M.combat = true
M.combatEnd({}, 0)

-- S3: a talent change out of combat re-seeds the learned normal cast time.
if S.OnLogin and (M.class == "MAGE" or M.class == "DRUID" or M.class == "PALADIN") then
  local key = (M.class == "MAGE" and "pyro") or (M.class == "DRUID" and "starfire") or "light"
  check(E.Base(key) ~= nil, "S3: baseline present after login")
  M.fire("PLAYER_TALENT_UPDATE")
  check(E.Base(key) ~= nil, "S3: baseline re-seeded after a talent change")
end

-- S4: compact count for instant procs is gained, not 0/gained.
if S.proc.instant then
  M.combatStart()
  M.cast(S.proc.casts[1]); M.advance(0.1); M.cast(S.proc.casts[1]); M.advance(0.1); M.cast(S.proc.casts[1])
  check(E.fight.gained == 3, "S4: three instant procs")
  check(UI.CountText() == "3", "S4: compact count is gained, not 0/3")
  check(UI.CountText() ~= "0/3", "S4: compact count is not spent/gained")
end
M.done("test_fixes S2-S4 (" .. ADDON .. ")")
