-- Auto-learn: the real proc buff or cast is found by name and behaviour on the first proc, saved, used from then on and
-- forgotten by relearn. Runs in every addon; the built-in IDs are deliberately not the ones the "client" uses here.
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
local ns = M.loadAddon(".", ADDON)
local S, E = ns.SPEC, ns.E
local check, P = M.check, S.proc
M.fire("PLAYER_LOGIN")
local DB = _G[S.db]
local cmd = S.slash[1]

if P.auraNames then
  local name = next(P.auraNames)
  local REAL, DECOY, OTHER = 990001, 990002, 990003
  M.spellNames[REAL], M.spellNames[DECOY], M.spellNames[OTHER] = name, name, name
  M.spellNames[P.auras[1]] = name
  M.combatStart()
  -- a permanent aura of the same name (like Eclipse 441260) must not be learned
  M.auras[DECOY] = { spellId = DECOY, name = name, duration = 0, sourceUnit = "player", applications = 1 }
  M.fire("UNIT_AURA", "player", {})
  check(not (DB.learned and DB.learned.auraDone), "permanent same-name aura is ignored")
  -- the same name from another unit is ignored too
  M.auras[OTHER] = { spellId = OTHER, name = name, duration = P.seconds, sourceUnit = "party1", applications = 1 }
  M.advance(0.3); M.fire("UNIT_AURA", "player", {})
  check(not (DB.learned and DB.learned.auraDone), "aura applied by someone else is ignored")
  M.auras[OTHER] = nil
  -- the real one
  M.advance(0.3)
  M.buff(REAL, 1, P.seconds)
  check(DB.learned and DB.learned.auras[REAL] == name and DB.learned.auraDone, "real buff learned and saved: " .. name)
  check(E.AuraIDs()[1] == REAL and E.AuraIDs()[2] == P.auras[1], "learned ID first, built-in ID kept as fallback")
  check(E.mode == "aura" and E.fight.gained >= 1 and E.proc.up, "the first proc is counted through the learned ID")
  local lines = table.concat(E.StateLines(), "\n")
  check(lines:find(tostring(REAL), 1, true), "debug lists the learned ID")
  -- persistence: a saved ID is applied on the next load
  DB.learned = { auras = { [990009] = name }, casts = {} }
  E.ApplyLearned()
  check(E.AuraIDs()[1] == 990009, "saved ID applied at load")
  M.slash(cmd, "relearn")
  check(DB.learned == nil or next(DB.learned.auras) == nil or DB.learned.auras[990009] == nil, "relearn forgets the saved ID")
  check(E.AuraIDs()[1] ~= 990009, "relearn restores the built-in list")
  -- relearn scans straight away: the buff still on the player is learned again
  check(DB.learned and DB.learned.auras[REAL], "relearn finds the buff again when it is up")
end

if P.learnCast == "name" then
  local name = next(P.castNames)
  local REAL = 990101
  M.spellNames[REAL] = name
  M.combatStart()
  M.cast(990102)
  check(E.fight.gained == 0, "an unrelated cast is not learned")
  M.cast(REAL)
  check(DB.learned and DB.learned.casts[REAL] == name, "real proc cast learned by name")
  check(E.fight.gained == 1, "the first proc is counted")
  M.advance(1); M.cast(REAL)
  check(E.fight.gained == 2, "learned cast counted from then on")
  M.slash(cmd, "relearn")
  check(next(DB.learned and DB.learned.casts or {}) == nil, "relearn forgets it")
end

if P.learnCast == "after" then
  local TRIG = next(S.learnAfter)
  local trigName = "Lightning Bolt"
  local COPY, ODD = 990201, 990202
  M.spellNames[TRIG], M.spellNames[COPY], M.spellNames[ODD] = trigName, trigName, "Something Else"
  for id in pairs(S.learnAfter) do M.spellNames[id] = M.spellNames[id] or trigName end
  M.combatStart()
  M.cast(TRIG); M.cast(ODD)
  check(E.fight.gained == 0 and not next(DB.learned and DB.learned.casts or {}), "a differently named cast is not learned")
  M.advance(2); M.cast(COPY) -- a same-name cast with no bolt around it: held, not learned
  M.advance(2); M.cast(TRIG)
  check(not next(DB.learned and DB.learned.casts or {}), "stale same-name cast is not learned")
  M.cast(TRIG); M.cast(COPY)
  check(DB.learned.casts[COPY] == trigName, "copy right after your bolt learned")
  check(E.fight.gained == 1, "the first copy is counted")
  M.advance(1); M.cast(TRIG); M.cast(COPY)
  check(E.fight.gained == 2, "learned copy counted from then on")
  -- copy arriving just before its bolt
  M.slash(cmd, "relearn")
  M.advance(2); M.cast(COPY); M.cast(TRIG)
  check(DB.learned and DB.learned.casts[COPY] and E.fight.gained == 3, "copy that arrives just before its bolt is learned and counted")
  M.slash(cmd, "relearn")
  check(next(DB.learned and DB.learned.casts or {}) == nil, "relearn forgets it")
end
M.done("test_learn (" .. ADDON .. ")")
