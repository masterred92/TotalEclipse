-- 1.1.2: history shows spent/wasted only where a proc can be spent or wasted; help lists history and size [w] [h].
package.path = "./tests/?.lua;" .. package.path
local M = require("mock_wow")
M.install()
require("mock_spec").install(M)
local toc = io.popen("ls *.toc"):read("*l")
local ADDON = toc:gsub("%.toc$", "")
local ns = M.loadAddon(".", ADDON)
local S, E = ns.SPEC, ns.E
local check = M.check
M.fire("PLAYER_LOGIN")

_G[S.db].history = { { at = 0, duration = 30, mode = "aura", counters = { gained = 3, spent = 0, wasted = 0 },
  totals = {}, groups = { [S.meter.main] = 1000 } } }
local line = E.HistoryLines()[1]
check(line:find("observed gains 3", 1, true) ~= nil, ADDON .. ": history shows gains: " .. line)
if S.proc.instant then
  check(not line:find("spent", 1, true) and not line:find("wasted", 1, true), ADDON .. ": instant procs show no spent/wasted: " .. line)
else
  check(line:find("spent 0, wasted 0", 1, true) ~= nil, ADDON .. ": history shows spent and wasted: " .. line)
end

M.prints = {}
SlashCmdList[next(SlashCmdList)]("help")
local all = table.concat(M.prints, "\n")
check(all:find("history", 1, true) ~= nil, ADDON .. ": help lists history")
check(all:find("size [w] [h]", 1, true) ~= nil and not all:find("<w>", 1, true), ADDON .. ": help shows size [w] [h]")
M.done("test_history_help (" .. ADDON .. ")")
