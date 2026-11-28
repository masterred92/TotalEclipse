-- Checks for the release-review should-fix items S1-S4.
package.path = "./tests/?.lua;" .. package.path
local M = require("mock_wow")
M.install()
require("mock_spec").install(M)
local toc = io.popen("ls *.toc"):read("*l")
local ADDON = toc:gsub("%.toc$", "")
local fh = io.open("Spec.lua"); local spec = fh:read("*a"); fh:close()
local right = spec:match('S%.class, S%.specSkillLine = "[^"]+", "[^"]+", "(%u+)"')
local skill = tonumber(spec:match('S%.class, S%.specSkillLine = "[^"]+", "[^"]+", "%u+", (%d+)'))
local check = M.check

-- S1: a different class must not record fights into the account-wide saved variables,
-- and must not name-learn a proc (SwingState).
M.class = (right == "WARRIOR") and "MAGE" or "WARRIOR"
M.className = "Other"
M.readable()
M.trees = { { skill or 1, "Spec", 31 } }
local ns = M.loadAddon(".", ADDON)
local S, E, UI = ns.SPEC, ns.E, ns.UI
M.fire("PLAYER_LOGIN")
check(not (UI.Frame() and UI.Frame():IsShown()), "S1: box hidden on the wrong class")
M.combatStart()
if S.proc.instant and S.proc.casts then M.cast(S.proc.casts[1])
elseif S.proc.auras then M.buff(S.proc.auras[1], 1, S.proc.seconds or 15) end
M.combatEnd({ { (S.meter.groups[1].ids[1]), 500 } }, 1000)
check((_G[S.db].session.fights or 0) == 0, "S1: wrong class does not count a fight")
check((E.fight.gained or 0) == 0, "S1: wrong class does not count a proc")
if S.proc.learnCast == "name" then
  local name = next(S.proc.castNames)
  M.spellNames[990501] = name
  M.cast(990501)
  check(not (_G[S.db].learned and _G[S.db].learned.casts and _G[S.db].learned.casts[990501]),
    "S1: wrong class does not auto-learn a named proc")
end
M.done("test_fixes S1 (" .. ADDON .. ")")
