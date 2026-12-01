-- Shared engine checks, run in every addon of the family against its own Spec.lua: load, theme, slash commands,
-- the proc lifecycle (gain, spend, waste) and the after-combat meter read.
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
M.trees = { { skill, "Spec", 31 }, { 1, "Other", 5 }, { 2, "Other2", 0 } }
local ns = M.loadAddon(".", ADDON)
local S, E, UI = ns.SPEC, ns.E, ns.UI
local check = M.check
M.fire("PLAYER_LOGIN")
check(_G[S.db] and _G[S.db].session, "saved variables " .. S.db .. " set up")
check(_G[S.global] == E, "global " .. S.global)
check(UI.Frame() and UI.Frame():IsShown(), "box built and shown for the right class")
check(E.theme and E.theme.sound == S.theme.trees[skill].sound, "spec theme and its alert sound")
check(E.DEFAULTS.width == 280, "default width 280")
for _, cmd in ipairs(S.slash) do
  local found = false
  for k in pairs(SlashCmdList) do for i = 1, 5 do if _G["SLASH_" .. k .. i] == cmd then found = true end end end
  check(found, "slash command " .. cmd)
end
for _, sub in ipairs({ "", "debug", "learn", "learn show", "learn", "test", "report", "sound spend", "sound every", "compact", "compact", "meter" }) do
  local ok, err = pcall(M.slash, S.slash[1], sub)
  check(ok, "slash '" .. sub .. "' runs" .. (ok and "" or (": " .. tostring(err))))
end
UI.StopPreview()
check(E.mode == ((S.proc.auras and "aura") or (_G[S.db].castSeen and "cast") or S.speedMode or "none"), "detection mode " .. tostring(E.mode))

M.combatStart()
local P = S.proc
if P.instant then
  M.cast(P.casts[1]); M.advance(0.1); M.cast(P.casts[1])
  check(E.fight.gained == 2 and E.mode == "cast", "two instant procs counted, cast mode")
  check(UI.Frame().head:GetText():find(S.text.up, 1, true), "flash text " .. S.text.up)
else
  local id = P.auras[1]
  M.buff(id, 1, P.seconds)
  check(E.fight.gained == 1 and E.proc.up, "proc buff counted once")
  check(UI.Frame().head:GetText():find(S.text.up, 1, true), "headline " .. S.text.up)
  M.advance(P.seconds); M.unbuff(id); M.advance(0.5)
  check(E.fight.expired >= 1 and E.fight.wasted >= 1, "buff ran out unused: wasted")
end
local main
for _, g in ipairs(S.meter.groups) do if g.key == S.meter.main then main = g end end
M.combatEnd({ { main.ids[1], 600 }, { 99999, 400 } }, 1000)
local f = E.lastFight
check(f and f.groups[S.meter.main] == 600, "after combat: main meter line read")
check(f and math.abs(f.shares[S.meter.main] - 0.6) < 1e-9, "after combat: share 60%")
check(_G[S.db].session.fights == 1, "session counts the fight")
local lines = UI.Lines()
check(type(lines) == "table" and #lines >= 3, "box shows its lines")
for _, l in ipairs(lines) do check(not l:find("nil", 1, true), "no nil in box line: " .. l) end
local history = _G[S.db].history
check(history and #history == 1 and history[1].groups[S.meter.main] == 600, "measured fight history")
check(history[1].counters.gained == f.gained and history[1].mode == E.mode, "observed counters and mode")
E.FinishFight(E.fight, nil)
check(#history == 1, "duplicate finish ignored")
E.ResetSession()
check(_G[S.db].session.fights == 0 and #history == 1, "reset clears only session, retains history")
M.slash(S.slash[1], "history")
check(M.printed("observed gains"), "history slash reports observations")
M.done("test_engine (" .. ADDON .. ")")
