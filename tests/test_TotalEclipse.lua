-- Total Eclipse: one charge per fast Starfire, Wraths at the 4-charge cap, charges lost when Eclipse runs out, and the
-- cast-time read when the buff is hidden.
package.path = "./tests/?.lua;" .. package.path
local M = require("mock_wow")
M.install()
require("mock_spec").install(M)
local check = M.check
M.class = "DRUID"; M.className = "Druid"; M.trees = { { 574, "Balance", 31 } }
M.castTimes[2912] = 3500
M.readable()
local ns = M.loadAddon(".", "TotalEclipse"); local E = ns.E
M.fire("PLAYER_LOGIN")
M.combatStart()
M.cast(5176); M.buff(441260, 2, 15)
M.cast(2912, "sf1", true); M.buff(441260, 1, 15)
check(E.fight.fast == 1 and E.proc.stacks == 1 and E.fight.wasted == 0, "fast Starfire uses one charge, one left")
M.buff(441260, 4, 15); M.advance(1); M.cast(5176); M.buff(441260, 4, 15)
check(E.fight.capped == 1 and E.fight.wraths == 2, "a Wrath at 4 charges: 1 charge capped")
M.advance(15); M.unbuff(441260); M.advance(0.5)
check(E.fight.expired == 4, "Eclipse ran out with 4 charges: 4 wasted")
M.cast(2912, "sf2", true)
check(E.fight.slow == 1, "Starfire without Eclipse: slow")
M.combatEnd({ { 2912, 1500 }, { 5176, 500 } }, 2000)
check(E.lastFight.groups.starfire == 1500 and E.lastFight.avg == 750, "Starfire share and average")
M.hidden(); E.EvaluateMode(); M.combatStart()
M.castTimes[2912] = 3000; M.cast(2912, "h1", true)
M.castTimes[2912] = 3500; M.cast(2912, "h2", true)
check(E.mode == "speed" and E.fight.fast == 1 and E.fight.slow == 1, "hidden buff: a 3.0s Starfire is fast, 3.5s is not")
M.done("test_TotalEclipse")
