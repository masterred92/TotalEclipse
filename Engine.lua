-- Shared counter engine for Kenny's spec counters on WoW: Forever (same file in every addon of the family; the
-- addon's own Spec.lua says which proc, which spender and which meter lines). Written from scratch (MIT).
--
-- How it counts (the Shadow Count / Gale Count rules):
--   * Gains are counted only when the client lets us see them. In combat buffs can be secret, so the mode is picked
--     at runtime (login, each fight start, debug): "aura" when the proc's buff can be read (C_Secrets says it is never
--     secret, or the client has no secret restrictions); "cast" once the proc's own cast event has been seen;
--     "speed" when the spec can tell a spent proc from the spender's shorter cast time; otherwise "none".
--   * A buff read that returns nothing while auras are hidden means "unknown", never "the proc is gone".
--   * Wasted = stacks lost to the cap, procs overwritten by a new proc, and procs that ran out unused. A proc that
--     disappears early with no spend seen is "consumed" and never counted as wasted.
--   * Damage and healing come from Blizzard's own meter (C_DamageMeter) after combat. Its numbers are secret in
--     combat, so nothing here adds or compares them before the fight ends, and no number is ever guessed.
local ADDON, ns = ...
local C, Core = ns.Compat, ns.Core
local L = Core.L
local S = ns.SPEC
ns.SLASH = S.slash

local E = {}
_G[S.global] = E
ns.E = E
E.S = S

local SCHEMA = 1
local DEDUPE = 0.25 -- seconds: a proc's cast event and its buff appearing are one gain, not two
local DROP_WAIT = 0.4 -- seconds to wait for a spender after a buff disappears before judging it

E.SOUND_MODES = { every = true, spend = true, record = true, off = true }
E.DEFAULTS = {
  shown = true, locked = false, scale = 1, width = 280, height = 176, sound = "every", soundFile = "theme",
  fade = true,          -- out of combat the box rests at 35% alpha
  compact = false,      -- one slim strip: headline, count and bar
  clickThrough = false, -- while locked, clicks pass through the box
  learn = false,        -- learn mode: records spell IDs, buffs and meter lines for the in-game check
}
E.BOOL_SETTINGS = { "shown", "locked", "fade", "compact", "clickThrough", "learn" }
E.BASE = { "gained", "spent", "wasted", "expired", "overwritten", "capped" }

local db, settings
local migrations = {} -- schema 1 is the first release
E.migrations = migrations

local function now() return C.Clock() end
function E.Set(list) local t = {}; for i, id in ipairs(list or {}) do t[id] = i end; return t end

local function newCounts()
  local t = {}
  for _, k in ipairs(E.BASE) do t[k] = 0 end
  for _, k in ipairs(S.counters or {}) do t[k] = 0 end
  return t
end
local function newFight() local f = newCounts(); f.start = now(); return f end
local function newSession()
  local s = newCounts()
  s.fights, s.measured, s.bestAvg, s.since = 0, 0, 0, C.Now()
  s.totals, s.groups, s.byType = {}, {}, {}
  s.avgAmount, s.avgCount = 0, 0
  return s
end
E.NewSession = newSession

E.fight = newFight()
E.lastFight = nil
E.proc = { up = false, stacks = 0 }

function E.DB() return db end
function E.Settings() return settings end
function E.Session() return db and db.session end
function E.ClassFile() return C.Safe(UnitClass and select(2, UnitClass("player"))) end
function E.ClassMatches() return E.ClassFile() == S.class end

-- Add to a fight counter and the session's.
function E.Bump(key, n)
  n = n or 1
  E.fight[key] = (E.fight[key] or 0) + n
  if db then db.session[key] = (db.session[key] or 0) + n end
end
function E.BumpType(name, n)
  if not (db and name) then return end
  db.session.byType[name] = (db.session.byType[name] or 0) + (n or 1)
  E.fight.byType = E.fight.byType or {}
  E.fight.byType[name] = (E.fight.byType[name] or 0) + (n or 1)
end

function E.Play(kind)
  local mode = settings and settings.sound or E.DEFAULTS.sound
  if kind and mode ~= kind then return false end -- every = each proc, spend = each spend, record = new best
  local pick = settings and settings.soundFile or "theme"
  local id = (pick == "theme" and E.theme and E.theme.sound) or S.sounds[pick] or E.theme.sound
  local ok, willPlay = pcall(PlaySoundFile, id, "Master")
  return ok and willPlay ~= false
end

local function call(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, v = pcall(fn, ...)
  if not ok or C.IsSecret(v) then return nil end
  return v
end
E.Call = call

-- Cast time in milliseconds the client reports for a spell right now (it includes your talents and procs).
function E.CastTime(spellID)
  if not (C_Spell and C_Spell.GetSpellInfo) then return nil end
  local info = call(C_Spell.GetSpellInfo, spellID)
  if type(info) ~= "table" then return nil end
  local ok, ct = pcall(function() return info.castTime end)
  return ok and C.SafeNumber(ct) or nil
end

-- ---------- detection mode ----------
local P = S.proc
local DEFAULT_AURAS, DEFAULT_CASTS = P.auras or {}, P.casts or {}
local AURAS = {}            -- proc buff IDs in use: learned ones first, then the built-in ones (rebuilt by E.ApplyLearned)
local PROC_CASTS = {}       -- proc cast IDs in use (same idea)
E.PROC_CASTS = PROC_CASTS
function E.AuraIDs() return AURAS end
E.mode, E.restricted, E.secrecy, E.auraReadable, E.castsSeen = "none", nil, nil, false, 0

function E.EvaluateMode()
  local Sec = C_Secrets
  E.restricted = Sec and call(Sec.HasSecretRestrictions)
  if E.restricted == nil and type(Sec) ~= "table" and issecretvalue == nil then E.restricted = false end
  E.secrecy = nil
  for _, id in ipairs(AURAS) do
    local level = Sec and call(Sec.GetSpellAuraSecrecy, id)
    if type(level) == "number" and (E.secrecy == nil or level < E.secrecy) then E.secrecy = level end
  end
  E.auraReadable = #AURAS > 0 and (E.restricted == false or E.secrecy == 0) and C_UnitAuras ~= nil
    and type(C_UnitAuras.GetPlayerAuraBySpellID) == "function"
  if E.auraReadable then E.mode = "aura"
  elseif db and db.castSeen then E.mode = "cast"
  elseif S.speedMode then E.mode = S.speedMode -- "speed" (spender cast time) or "cost" (spender costs nothing)
  else E.mode = "none" end
  if E.SyncCostEvents then E.SyncCostEvents() end
  return E.mode
end

-- The proc buff: true, stacks, expirationTime / false when it is not on you / nil when it can't be read.
function E.ReadAura()
  if not E.auraReadable then return nil end
  for _, id in ipairs(AURAS) do
    local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, id)
    if not ok or C.IsSecret(aura) then return nil end
    if type(aura) == "table" then
      local ok2, n, exp = pcall(function() return aura.applications, aura.expirationTime end)
      n = ok2 and C.SafeNumber(n) or 1
      return true, math.max(1, n), ok2 and C.SafeNumber(exp) or nil, id
    end
  end
  return false
end

-- ---------- proc state ----------
local expiryTimer, lastGain, lastSpend, judge
local function stopTimer() if expiryTimer then expiryTimer:Cancel(); expiryTimer = nil end end

local function setProc(up, stacks, untilT)
  local p = E.proc
  p.up, p.stacks = up, up and (stacks or p.stacks) or 0
  if not up then p.untilT = nil; stopTimer() end
  if up and untilT then p.untilT = untilT end
  if ns.UI then ns.UI.OnProc(up) end
end

function E.Waste(kind, n)
  n = n or 1
  if n <= 0 then return end
  E.Bump("wasted", n)
  E.Bump(kind, n)
  if ns.UI then ns.UI.OnWaste(kind, n) end
  if S.OnWaste then S.OnWaste(E, kind, n) end
end

-- Timer-based end of a proc (cast mode, or a buff we can't read again): unused stacks are wasted.
local function startTimer(seconds)
  stopTimer()
  if not seconds or seconds <= 0 then return end
  E.proc.untilT = now() + seconds
  expiryTimer = C_Timer.NewTimer(seconds, function()
    expiryTimer = nil
    if E.proc.up then local n = E.proc.stacks; setProc(false); E.Waste("expired", n) end
  end)
end

-- A proc we actually saw (its buff, or its cast event). n = stacks gained. Never called on a guess.
function E.Gain(n, source, untilT)
  n = n or 1
  local t = now()
  if source == "cast" and not P.instant then -- instant procs have no buff to dedupe against; chained ones are real
    if E.mode == "aura" then return false end -- the buff is the authority when it can be read
    if lastGain and t - lastGain < DEDUPE then return false end
  end
  lastGain = t
  if P.instant then -- a one-off proc (an extra bolt or swing): count and flash, nothing stays up
    E.Bump("gained", n)
    if S.OnGain then S.OnGain(E, n) end
    if ns.UI then ns.UI.OnInstant() end
    E.Play("every")
    return true
  end
  local max, p = P.max or 1, E.proc
  E.Bump("gained", n)
  if max == 1 then
    if p.up and P.overwrite then E.Waste("overwritten", 1) end
    setProc(true, 1, untilT)
  else
    local add = math.min(n, max - p.stacks)
    if add < n then E.Waste("capped", n - add) end
    setProc(true, p.stacks + math.max(0, add), untilT)
  end
  if source ~= "aura" or not untilT then startTimer(P.seconds) elseif untilT then stopTimer() end
  if S.OnGain then S.OnGain(E, n) end
  E.Play("every")
  return true
end

-- The spender went off while the proc was up (or the spec could tell from its cast time). stacks = stacks used.
function E.Spend(stacks)
  lastSpend = now()
  E.Bump("spent", 1)
  local p = E.proc
  local left = P.consumeAll ~= false and 0 or math.max(0, p.stacks - (stacks or 1))
  if left > 0 then setProc(true, left) else setProc(false) end
  if ns.UI then ns.UI.OnSpent() end
  E.Play("spend")
  return true
end
function E.LastSpend() return lastSpend end

-- UNIT_AURA on the player: only "aura" mode reads anything (the payload itself is secret in combat).
function E.OnAura(unit)
  if unit ~= "player" then return end
  if settings and settings.learn and not C.InCombat() then E.LearnAuras() end
  E.AutoLearnAura()
  local up, stacks, exp = E.ReadAura()
  local p = E.proc
  if up == true then
    if not p.up then E.Gain(stacks, "aura", exp)
    elseif stacks > p.stacks then E.Gain(stacks - p.stacks, "aura", exp)
    elseif stacks < p.stacks then setProc(true, stacks, exp)
    elseif exp and p.untilT and exp > p.untilT + 0.5 then
      -- refreshed with no new stack: a new proc landed on top of a full or single-stack buff
      E.Gain(1, "aura", exp)
    end
    if exp then p.untilT = exp end
  elseif up == false and p.up then
    local lost, dropT, endT = p.stacks, now(), p.untilT
    setProc(false)
    judge = dropT
    C_Timer.After(DROP_WAIT, function()
      if judge ~= dropT then return end
      judge = nil
      if lastSpend and lastSpend >= dropT - DROP_WAIT then return end
      if not endT or dropT >= endT - 1 then E.Waste("expired", lost) end -- ran out; else consumed by something we can't see
    end)
  end
end

-- Normal cast time of a spender, learned from what the client reports (the longest seen wins, so a proc or a haste
-- buff never makes the normal cast look short). Cleared when talents change.
function E.SpellHaste()
  -- UnitSpellHaste returns a percent (PaperDoll formats it as "%.1f%%"). Secret when unit stats are restricted.
  if not UnitSpellHaste then return nil end
  return C.SafeNumber(call(UnitSpellHaste, "player"))
end

function E.NoteBase(key, ct)
  if not db then return nil end
  db.base = type(db.base) == "table" and db.base or {}
  db.baseHaste = type(db.baseHaste) == "table" and db.baseHaste or {}
  if ct and ct > 0 and (not db.base[key] or ct > db.base[key]) then
    db.base[key] = ct
    db.baseHaste[key] = E.SpellHaste()
  end
  return db.base[key]
end
function E.Base(key) return db and type(db.base) == "table" and db.base[key] or nil end
-- The learned normal cast time, scaled by the change in spell haste since it was stored. nil if no baseline yet.
-- Returns the raw baseline when haste can't be read (it is often hidden in combat).
function E.ExpectedBase(key)
  local base = E.Base(key)
  if not base then return nil end
  local hasteNow = E.SpellHaste()
  local thenH = db and type(db.baseHaste) == "table" and db.baseHaste[key]
  if hasteNow == nil or thenH == nil then return base end
  return base * (1 + thenH / 100) / (1 + hasteNow / 100)
end

-- ---------- auto-learn ----------
-- The first time the proc really happens the addon finds its true spell ID by name plus behaviour and saves it in
-- db.learned, so a wrong or missing built-in ID never needs a player to do anything. The built-in IDs stay as fallbacks.
--   buff procs: a helpful aura on the player with the proc's name (in the player's language, taken from the built-in
--     ID), applied by the player, with a real duration close to the proc's (a permanent aura of the same name is ignored).
--   cast procs: a cast event of the proc's name; for copies of your own spell (Overload) it must come within 0.6 sec
--     of that spell, with the same name and an ID not on the known list.
local nameCache = {}
local function nameOf(id)
  if nameCache[id] == nil then
    local n = C_Spell and C_Spell.GetSpellName and call(C_Spell.GetSpellName, id)
    nameCache[id] = type(n) == "string" and n or false
  end
  return nameCache[id] or nil
end
E.NameOf = nameOf
-- Does spell id have the same name as the reference spell? Catches ranks and hotfix IDs a built-in list lacks.
function E.Like(id, refID)
  local a = nameOf(id)
  return a ~= nil and a == nameOf(refID)
end

local function learnedBook2()
  db.learned = type(db.learned) == "table" and db.learned or {}
  local l = db.learned
  l.auras, l.casts = type(l.auras) == "table" and l.auras or {}, type(l.casts) == "table" and l.casts or {}
  return l
end

-- Rebuild the aura and cast lists: learned IDs first, built-in ones after.
function E.ApplyLearned()
  for i = #AURAS, 1, -1 do AURAS[i] = nil end
  for k in pairs(PROC_CASTS) do PROC_CASTS[k] = nil end
  local l = db and type(db.learned) == "table" and db.learned or nil
  local seen = {}
  local function addAura(id) if type(id) == "number" and not seen[id] then seen[id] = true; AURAS[#AURAS + 1] = id end end
  if l and type(l.auras) == "table" then
    local ids = {}
    for id in pairs(l.auras) do if type(id) == "number" then ids[#ids + 1] = id end end
    table.sort(ids)
    for _, id in ipairs(ids) do addAura(id) end
  end
  for _, id in ipairs(DEFAULT_AURAS) do addAura(id) end
  for i, id in ipairs(DEFAULT_CASTS) do PROC_CASTS[id] = i end
  if l and type(l.casts) == "table" then for id in pairs(l.casts) do if type(id) == "number" then PROC_CASTS[id] = 0 end end end
end

local function isDefault(list, id) for _, v in ipairs(list) do if v == id then return true end end return false end

-- Names the proc buff goes by: English text from the Spec plus the client's own name for the built-in IDs.
local function procNames(ids, extra)
  local set = {}
  for n in pairs(extra or {}) do set[n] = true end
  for _, id in ipairs(ids) do local n = nameOf(id); if n then set[n] = true end end
  return set
end

local lastScan = 0
function E.AutoLearnAura(force)
  if not (db and P.auraNames and C_UnitAuras and C_UnitAuras.GetAuraDataByIndex) then return end
  local l = learnedBook2()
  if l.auraDone then return end
  local t = now()
  if not force and t - lastScan < 0.25 then return end
  lastScan = t
  local names = procNames(DEFAULT_AURAS, P.auraNames)
  for i = 1, 40 do
    local aura = call(C_UnitAuras.GetAuraDataByIndex, "player", i, "HELPFUL")
    if type(aura) ~= "table" or C.IsSecret(aura) then break end
    local ok, id, name, dur, src = pcall(function() return aura.spellId, aura.name, aura.duration, aura.sourceUnit end)
    if ok then
      id, name, dur, src = C.SafeNumber(id), C.Safe(name), C.SafeNumber(dur), C.Safe(src)
      local seconds = P.seconds
      if id and names[name] and (src == nil or src == "player") and dur and dur > 0
        and (not seconds or math.abs(dur - seconds) <= 2.5) then
        l.auras[id], l.auraDone = name, true
        E.ApplyLearned()
        E.EvaluateMode()
        if not isDefault(DEFAULT_AURAS, id) then
          Core.Print((L["learned the %s buff (ID %d); saved."]):format(tostring(name), id))
        end
        return id
      end
    end
  end
end

local triggerNames
function E.TriggerNames()
  if not triggerNames then
    triggerNames = {}
    for id in pairs(S.learnAfter or {}) do local n = nameOf(id); if n then triggerNames[n] = true end end
  end
  return triggerNames
end
local lastTrigger, pendingCopy -- { t, name } of your last watched cast; an unknown same-name cast seen just before it
local COPY_WINDOW = 0.6
local function learnCast(id, name)
  local l = learnedBook2()
  l.casts[id] = name
  PROC_CASTS[id] = 0
  if not isDefault(DEFAULT_CASTS, id) then Core.Print((L["learned the %s cast (ID %d); saved."]):format(tostring(name), id)) end
end

-- Called for every player cast before the proc check. Returns true when it just learned this ID.
function E.AutoLearnCast(id)
  if not (db and P.learnCast) or PROC_CASTS[id] then return false end
  local t, name = now(), nameOf(id)
  if P.learnCast == "name" then
    if name and procNames(DEFAULT_CASTS, P.castNames)[name] and C.InCombat() then learnCast(id, name) return true end
    return false
  end
  -- "after": a copy of one of your own watched spells (Lightning Overload)
  if S.learnAfter and S.learnAfter[id] then
    lastTrigger = { t = t, name = name }
    if pendingCopy and t - pendingCopy.t <= 0.3 and pendingCopy.name == name then
      local cand = pendingCopy; pendingCopy = nil
      learnCast(cand.id, cand.name)
      E.OnSpellcast("player", nil, cand.id) -- the copy that came first still counts
    end
    return false
  end
  if name and not (S.known and S.known[id]) then
    if lastTrigger and lastTrigger.name == name and t - lastTrigger.t <= COPY_WINDOW then
      lastTrigger = nil
      learnCast(id, name)
      return true
    elseif E.TriggerNames()[name] then
      pendingCopy = { id = id, name = name, t = t } -- the copy can arrive just before the cast that caused it
    end
  end
  return false
end

function E.Relearn()
  if not db then return end
  db.learned = nil
  lastTrigger, pendingCopy = nil, nil
  E.ApplyLearned()
  E.EvaluateMode()
  E.AutoLearnAura(true)
end

function E.LearnedLines()
  local l = db and db.learned
  local a, c = {}, {}
  if type(l) == "table" then
    for id, n in pairs(l.auras or {}) do a[#a + 1] = ("%d (%s)"):format(id, tostring(n)) end
    for id, n in pairs(l.casts or {}) do c[#c + 1] = ("%d (%s)"):format(id, tostring(n)) end
  end
  table.sort(a); table.sort(c)
  return { "auto-learned buff: " .. (#a > 0 and table.concat(a, ", ") or "none yet") .. "; cast: " .. (#c > 0 and table.concat(c, ", ") or "none yet") }
end

-- ---------- spellcasts ----------
function E.OnCastStart(unit, castGUID, spellID)
  if unit ~= "player" or C.IsSecret(spellID) then return end
  if S.OnCastStart then S.OnCastStart(E, spellID, C.Safe(castGUID)) end
end

local learnAfter -- clock time of the last "learn after" trigger cast
function E.OnSpellcast(unit, castGUID, spellID)
  if unit ~= "player" or C.IsSecret(spellID) then return end
  if settings and settings.learn then E.LearnCast(spellID) end
  if db and P.learnCast and not PROC_CASTS[spellID] then E.AutoLearnCast(spellID) end
  if PROC_CASTS[spellID] then
    E.castsSeen = E.castsSeen + 1
    if db and not db.castSeen then db.castSeen = true end
    if E.mode ~= "aura" then E.mode = "cast" end
    if S.OnProcCast then S.OnProcCast(E, spellID, C.Safe(castGUID)) else E.Gain(1, "cast") end
  end
  if S.OnCast then S.OnCast(E, spellID, C.Safe(castGUID)) end
end

-- ---------- learn mode (for the in-game check) ----------
local function learnBook()
  db.learn = type(db.learn) == "table" and db.learn or {}
  local b = db.learn
  b.casts, b.after, b.auras, b.meter = b.casts or {}, b.after or {}, b.auras or {}, b.meter or {}
  return b
end
local function spellName(id) return C_Spell and C_Spell.GetSpellName and call(C_Spell.GetSpellName, id) or "?" end
E.SpellName = spellName

function E.LearnCast(id)
  if not db then return end
  local b, t = learnBook(), now()
  b.casts[id] = (b.casts[id] or 0) + 1
  if S.learnAfter and S.learnAfter[id] then learnAfter = t
  elseif learnAfter and t - learnAfter <= 1.5 and not (S.known and S.known[id]) then
    b.after[id] = (b.after[id] or 0) + 1 -- a cast right after a watched spell: candidate proc copy
  end
end

function E.LearnAuras()
  if not (db and C_UnitAuras and C_UnitAuras.GetAuraDataByIndex) then return end
  local b = learnBook()
  for i = 1, 40 do
    local aura = call(C_UnitAuras.GetAuraDataByIndex, "player", i, "HELPFUL")
    if type(aura) ~= "table" then break end
    local ok, id, dur = pcall(function() return aura.spellId, aura.duration end)
    id = ok and C.SafeNumber(id)
    if id then b.auras[id] = C.SafeNumber(dur) or b.auras[id] or 0 end
  end
end

function E.LearnMeter(r)
  if not (db and r) then return end
  local b = learnBook()
  for _, row in ipairs(r.rows) do b.meter[row.spellID] = (b.meter[row.spellID] or 0) + row.amount end
end

function E.LearnLines()
  local b = db and db.learn
  if type(b) ~= "table" then return { L["Learn mode has nothing recorded yet."] } end
  local out = {}
  local function top(map, title, max)
    local rows = {}
    for id, n in pairs(map or {}) do rows[#rows + 1] = { id, n } end
    table.sort(rows, function(a, c) return a[2] > c[2] end)
    out[#out + 1] = title
    for i = 1, math.min(max, #rows) do
      out[#out + 1] = ("  %d  %s  %s"):format(rows[i][1], tostring(spellName(rows[i][1])), E.Short(rows[i][2]))
    end
  end
  top(b.after, L["Casts right after a watched spell (candidate proc copies):"], 8)
  top(b.auras, L["Buffs seen out of combat (ID, name, duration):"], 12)
  top(b.meter, L["Meter lines seen after fights (ID, name, amount):"], 12)
  top(b.casts, L["Your casts (ID, name, count):"], 12)
  return out
end

-- ---------- Blizzard's damage meter ----------
local function playerGUID() return UnitGUID and UnitGUID("player") end
local TYPE = { damage = "DamageDone", healing = "HealingDone" }
local TYPE_FALLBACK = { damage = 0, healing = 2 }
local function meterType(kind)
  local key = TYPE[kind or "damage"]
  return Enum and Enum.DamageMeterType and Enum.DamageMeterType[key] or TYPE_FALLBACK[kind or "damage"]
end

function E.MeterAvailable()
  if not (C_DamageMeter and C_DamageMeter.IsDamageMeterAvailable) then return false, "no C_DamageMeter" end
  local ok, avail, why = pcall(C_DamageMeter.IsDamageMeterAvailable)
  if not ok then return false, tostring(avail) end
  return avail == true, why
end

local function sessionIDs()
  local api = C_DamageMeter and C_DamageMeter.GetAvailableCombatSessions
  if not api then return nil end
  local ok, sessions = pcall(api)
  if not ok or type(sessions) ~= "table" or C.IsSecret(sessions) then return nil end
  local ids = {}
  for _, entry in ipairs(sessions) do
    local id = C.SafeNumber(entry.sessionID)
    if not id then return nil end
    ids[id] = true
  end
  return ids
end

local function observeSession(_, sessionID)
  local f = E.fight
  local id = C.SafeNumber(sessionID)
  if not f or f.done or not (f.inCombat or f.ended) or not f.previousIDs or not id or f.previousIDs[id] then return end
  if f.meterID and f.meterID ~= id then f.ambiguous = true; f.reads = {} end
  f.meterID = id
end

function E.MeterSource(kind)
  if not C_DamageMeter then return nil end
  local guid, mtype = playerGUID(), meterType(kind)
  local f = E.fight
  local ids = f and f.meterID and not f.ambiguous and sessionIDs()
  if not ids or not ids[f.meterID] or not C_DamageMeter.GetCombatSessionSourceFromID then return nil end
  for id in pairs(ids) do
    if id ~= f.meterID and not f.previousIDs[id] then return nil end
  end
  local ok, src = pcall(C_DamageMeter.GetCombatSessionSourceFromID, f.meterID, mtype, guid)
  if ok and type(src) == "table" and not C.IsSecret(src) then return src end
end

-- Meter groups match a spell by ID, or by the client's own name for the group's first IDs (covers ranks and copies
-- the client names the same way, in any language).
local names = {}
local function groupNames(g)
  if names[g.key] then return names[g.key] end
  local set = {}
  for i = 1, math.min(2, #g.ids) do local n = spellName(g.ids[i]); if n and n ~= "?" then set[n] = true end end
  if next(set) then names[g.key] = set end
  return set
end
local idSets = {}
local function inGroup(g, id)
  idSets[g.key] = idSets[g.key] or E.Set(g.ids)
  if idSets[g.key][id] then return true end
  -- IDs learned at runtime (Overload copies, extra swings) belong on the main proc line, not a same-name spender line
  if S.meter and g.key == S.meter.main and PROC_CASTS[id] then return true end
  if g.byName == false then return false end
  local n = spellName(id)
  return n ~= "?" and groupNames(g)[n] == true
end
E.InGroup = inGroup

-- Plain-number summary for one meter type: { total, groups = { key = amount }, split = { key = true }, rows }.
-- nil while anything is secret.
function E.ReadMeter(kind, src)
  src = src or E.MeterSource(kind)
  if type(src) ~= "table" then return nil, "no meter data" end
  local total = C.SafeNumber(src.totalAmount)
  if not total then return nil, "secret" end
  local out = { kind = kind or "damage", total = total, groups = {}, split = {}, rows = {} }
  for _, sp in ipairs(type(src.combatSpells) == "table" and src.combatSpells or {}) do
    local id, amount = C.SafeNumber(sp.spellID), C.SafeNumber(sp.totalAmount)
    if not (id and amount) then return nil, "secret" end
    out.rows[#out.rows + 1] = { spellID = id, amount = amount }
    for _, g in ipairs(S.meter.groups) do
      if (g.type or S.meter.type) == out.kind and inGroup(g, id) then
        out.groups[g.key] = (out.groups[g.key] or 0) + amount
        out.split[g.key] = true
        break -- first matching group wins, so a spell is never counted twice
      end
    end
  end
  table.sort(out.rows, function(a, b) return a.amount > b.amount end)
  return out
end

local function kinds()
  local seen, list = {}, {}
  for _, g in ipairs(S.meter.groups) do
    local k = g.type or S.meter.type
    if not seen[k] then seen[k] = true; list[#list + 1] = k end
  end
  return list
end
E.Kinds = kinds

-- ---------- fights ----------
local function finishPending()
  local f = E.fight
  if f.ended and not f.done then E.FinishFight(f, f.reads) end
end

function E.StartFight()
  -- A new pull cannot safely supply meter data for the older fight.
  finishPending()
  E.fight = newFight()
  E.fight.previousIDs = sessionIDs()
  E.fight.inCombat = true
  if S.OnFightStart then S.OnFightStart(E) end
  if ns.UI then ns.UI.OnCombat(true) end
end

function E.EndFight()
  local f = E.fight
  if f.ended or f.done then return end
  f.ended, f.mode, f.reads = true, E.mode, {}
  f.inCombat = false
  f.duration = math.max(0, now() - f.start)
  if ns.UI then ns.UI.OnCombat(false) end
  local tries = 0
  local function attempt()
    tries = tries + 1
    if E.fight ~= f or f.done then return end
    if C.InCombat() then E.FinishFight(f, f.reads) return end
    local reads, ok = f.reads, true
    for _, k in ipairs(kinds()) do
      if not reads[k] then reads[k] = E.ReadMeter(k) end
      if not reads[k] then ok = false end
    end
    if ok or tries >= 4 then E.FinishFight(f, reads) return end
    C_Timer.After(1, attempt)
  end
  C_Timer.After(0.5, attempt)
end

local function active(f)
  for _, k in ipairs(E.BASE) do if (f[k] or 0) > 0 then return true end end
  for _, k in ipairs(S.counters or {}) do if (f[k] or 0) > 0 then return true end end
  return false
end

function E.FinishFight(f, reads)
  if f.done then return E.lastFight end
  f.done = true
  if S.OnFightClosing then S.OnFightClosing(E, f) end
  reads = reads or {}
  local res = { duration = f.duration or 0, totals = {}, groups = {}, shares = {}, byType = f.byType }
  for _, k in ipairs(E.BASE) do res[k] = f[k] end
  for _, k in ipairs(S.counters or {}) do res[k] = f[k] end
  for k, r in pairs(reads) do
    res.totals[k] = r.total
    E.LearnMeter(settings and settings.learn and r or nil)
    for gk, amount in pairs(r.groups) do
      res.groups[gk] = amount
      res.shares[gk] = r.total > 0 and amount / r.total or 0
    end
  end
  local main, avgKey = S.meter.main, S.meter.avgOf
  local mainRead = reads[S.meter.type]
  local count = avgKey and f[avgKey] or 0
  if res.groups[main] and count > 0 then res.avg = res.groups[main] / count end
  E.lastFight = res
  if db and (active(f) or (mainRead and mainRead.total > 0)) then
    db.history = type(db.history) == "table" and db.history or {}
    local entry = { at = C.Now(), duration = res.duration, mode = f.mode or E.mode, counters = {}, totals = {}, groups = {} }
    for _, k in ipairs(E.BASE) do entry.counters[k] = res[k] end
    for _, k in ipairs(S.counters or {}) do entry.counters[k] = res[k] end
    for k, v in pairs(res.totals) do entry.totals[k] = v end
    for k, v in pairs(res.groups) do entry.groups[k] = v end
    db.history[#db.history + 1] = entry
    while #db.history > 100 do table.remove(db.history, 1) end
    local s = db.session
    s.fights = s.fights + 1
    for k, total in pairs(res.totals) do s.totals[k] = (s.totals[k] or 0) + total end
    for gk, amount in pairs(res.groups) do s.groups[gk] = (s.groups[gk] or 0) + amount end
    if count > 0 and mainRead then db.meterSplits = res.groups[main] ~= nil end
    if res.avg then
      s.measured = s.measured + count
      -- Keep prior totals intact; legacy sessions cannot reconstruct paired samples.
      s.avgCount = (s.avgCount or 0) + count
      s.avgAmount = (s.avgAmount or 0) + res.groups[main]
      if res.avg > s.bestAvg and count >= 2 then
        local beaten = s.bestAvg > 0
        s.bestAvg = res.avg
        res.record = beaten
        if beaten then E.Play("record") end
      end
    end
  end
  if S.OnFightEnd then S.OnFightEnd(E, f, res) end
  if ns.UI then ns.UI.Refresh() end
  return res
end

function E.HistoryLines()
  local lines, history = {}, db and db.history or {}
  for i = #history, math.max(1, #history - 19), -1 do
    local h = history[i]
    local counts = h.counters
    -- Instant procs (Overload, extra swings) are never spent or wasted, so only their gains are shown.
    local observed = S.proc.instant and ("observed gains %d"):format(counts.gained or 0)
      or ("observed gains %d, spent %d, wasted %d"):format(counts.gained or 0, counts.spent or 0, counts.wasted or 0)
    lines[#lines + 1] = ("%s | %ds | %s | %s | main meter %s"):format(
      date("%d %b %H:%M", h.at), math.floor(h.duration), h.mode or "unknown", observed, E.Short(h.groups[S.meter.main]))
  end
  if #lines == 0 then lines[1] = "No recorded fights yet." end
  return lines
end

function E.ResetSession()
  if not db then return end
  finishPending()
  db.session = newSession()
  E.lastFight = nil
  if ns.UI then ns.UI.Refresh() end
end

function E.SessionStats()
  local s = db and db.session
  if not s then return nil end
  local out = { fights = s.fights, bestAvg = s.bestAvg, shares = {}, s = s }
  for _, k in ipairs(E.BASE) do out[k] = s[k] end
  for _, k in ipairs(S.counters or {}) do out[k] = s[k] end
  for _, g in ipairs(S.meter.groups) do
    local total = s.totals[g.type or S.meter.type]
    if total and total > 0 and s.groups[g.key] then out.shares[g.key] = s.groups[g.key] / total end
  end
  if s.avgCount and s.avgCount > 0 and s.avgAmount then out.avg = s.avgAmount / s.avgCount end
  return out
end

-- ---------- theme: class colours, then the talent tree with the most points ----------
local function hex(h)
  h = tostring(h or "FFFFFF")
  return tonumber(h:sub(1, 2), 16) / 255, tonumber(h:sub(3, 4), 16) / 255, tonumber(h:sub(5, 6), 16) / 255
end
E.Hex = hex

function E.TreePoints()
  if not (C_ClassTalents and C_ClassTalents.GetActiveConfigID and C_Traits and C_Traits.GetConfigInfo
    and C_Traits.GetGroupDisplayInfoByTreeID and C_Traits.GetGroupCurrencyInfo) then return nil end
  local ok, configID = pcall(C_ClassTalents.GetActiveConfigID)
  configID = ok and C.SafeNumber(configID)
  if not configID then return nil end
  local ok2, cfg = pcall(C_Traits.GetConfigInfo, configID)
  local treeID = ok2 and type(cfg) == "table" and type(cfg.treeIDs) == "table" and C.SafeNumber(cfg.treeIDs[1])
  if not treeID then return nil end
  local ok3, displays = pcall(C_Traits.GetGroupDisplayInfoByTreeID, treeID)
  if not ok3 or type(displays) ~= "table" or #displays == 0 then return nil end
  local ids = {}
  for i, d in ipairs(displays) do ids[i] = d.groupID end
  local ok4, groups = pcall(C_Traits.GetGroupCurrencyInfo, configID, ids)
  if not ok4 or type(groups) ~= "table" then return nil end
  local spentBy = {}
  for _, g in ipairs(groups) do
    local cur = type(g.currencyInfos) == "table" and g.currencyInfos[1]
    local id = C.SafeNumber(g.traitNodeGroupID)
    if id and cur then spentBy[id] = C.SafeNumber(cur.spent) end
  end
  local out = {}
  for _, d in ipairs(displays) do
    out[#out + 1] = { skillLine = C.SafeNumber(d.skillLineID), order = C.SafeNumber(d.orderIndex) or #out,
      name = C.Safe(d.displayName), spent = spentBy[C.SafeNumber(d.groupID) or -1] or 0 }
  end
  table.sort(out, function(a, b) return a.order < b.order end)
  return out
end

function E.PickTree(classTheme, points)
  if type(points) ~= "table" or not classTheme then return nil end
  local best, bestPos, second = nil, nil, -1
  for pos, t in ipairs(points) do
    if not best or t.spent > best.spent then
      if best then second = best.spent end
      best, bestPos = t, pos
    elseif t.spent > second then second = t.spent end
  end
  if not best or best.spent <= 0 or best.spent == second then return nil end
  local trees = classTheme.trees or {}
  if best.skillLine and trees[best.skillLine] then return trees[best.skillLine], best end
  local byOrder = classTheme.order and classTheme.order[bestPos]
  if byOrder and trees[byOrder] then return trees[byOrder], best end
  return nil
end

function E.ResolveTheme(points)
  local base = S.theme
  local tree, info = E.PickTree(base, points)
  local th = { tree = info and info.name, skillLine = info and info.skillLine, sound = tree and tree.sound or base.sound }
  th.frame = { hex(base.frame) }
  th.accent = { hex(tree and tree.accent or base.accent) }
  th.title = { hex(base.title or base.frame) }
  th.onSpec = info ~= nil and info.skillLine == S.specSkillLine
  return th
end

function E.UpdateTheme()
  E.theme = E.ResolveTheme(E.TreePoints())
  if ns.UI and ns.UI.ApplyTheme then ns.UI.ApplyTheme(E.theme) end
  return E.theme
end
E.theme = E.ResolveTheme(nil)

-- ---------- text helpers ----------
function E.Short(n)
  n = C.SafeNumber(n)
  if not n then return "?" end
  if n >= 1e6 then return ("%.1fM"):format(n / 1e6) end
  if n >= 1e4 then return ("%.1fK"):format(n / 1e3) end
  return tostring(math.floor(n + 0.5))
end
function E.Pct(x) return x and ("%d%%"):format(math.floor(x * 100 + 0.5)) or "-" end

function E.DetectionLines()
  E.EvaluateMode()
  local Sec = C_Secrets
  local up, stacks = E.ReadAura()
  local ids = {}
  for _, id in ipairs(AURAS) do ids[#ids + 1] = tostring(id) end
  return {
    ("detection mode: %s  (aura = buff read, cast = cast event, speed = spender cast time, none = gains hidden)"):format(E.mode),
    ("secret restrictions: %s, auras secret now: %s, in combat: %s"):format(tostring(E.restricted),
      tostring(Sec and call(Sec.ShouldAurasBeSecret)), tostring(C.InCombat())),
    ("proc buff %s: secrecy %s (0 = never secret), aura %s, stacks %s, up: %s"):format(table.concat(ids, "/"),
      tostring(E.secrecy), up == nil and "unknown" or (up and "up" or "not up"), tostring(stacks or 0), tostring(E.proc.up)),
    ("proc cast events seen: %d this session, ever: %s"):format(E.castsSeen, tostring(db and db.castSeen or false)),
  }
end

function E.StateLines()
  local s = E.SessionStats() or {}
  local avail, why = E.MeterAvailable()
  local f = E.lastFight
  local out = {
    "settings: sound=" .. tostring(settings and settings.sound) .. " file=" .. tostring(settings and settings.soundFile)
      .. " learn=" .. tostring(settings and settings.learn),
    "class: " .. tostring(E.ClassFile()) .. " / tree: " .. tostring(E.theme and E.theme.tree or "class default"),
    "damage meter available: " .. tostring(avail) .. (why and why ~= "" and (" (" .. tostring(why) .. ")") or ""),
    "meter lists " .. S.meter.mainName .. ": " .. tostring(db and db.meterSplits),
    ("session: %s gained, %s spent, %s wasted (%s expired, %s overwritten, %s capped), %s fights"):format(tostring(s.gained),
      tostring(s.spent), tostring(s.wasted), tostring(s.expired), tostring(s.overwritten), tostring(s.capped), tostring(s.fights)),
    "last fight: " .. (f and ("%d gained, %d spent, %d wasted"):format(f.gained, f.spent, f.wasted) or "none"),
  }
  for _, l in ipairs(E.DetectionLines()) do out[#out + 1] = l end
  for _, l in ipairs(E.LearnedLines()) do out[#out + 1] = l end
  if S.StateLines then for _, l in ipairs(S.StateLines(E)) do out[#out + 1] = l end end
  return out
end

-- ---------- events ----------
local ev = CreateFrame("Frame")
ev:RegisterEvent("ADDON_LOADED")
ev:RegisterEvent("DAMAGE_METER_COMBAT_SESSION_UPDATED")
ev:RegisterEvent("DAMAGE_METER_RESET")
ev:RegisterEvent("PLAYER_REGEN_DISABLED")
ev:RegisterEvent("PLAYER_REGEN_ENABLED")
ev:RegisterUnitEvent("UNIT_SPELLCAST_START", "player")
ev:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
ev:RegisterUnitEvent("UNIT_SPELLCAST_STOP", "player")
ev:RegisterUnitEvent("UNIT_SPELLCAST_FAILED", "player")
ev:RegisterUnitEvent("UNIT_SPELLCAST_INTERRUPTED", "player")
ev:RegisterUnitEvent("UNIT_AURA", "player")
for _, e in ipairs({ "PLAYER_LOGIN", "TRAIT_CONFIG_UPDATED", "ACTIVE_TALENT_GROUP_CHANGED", "PLAYER_TALENT_UPDATE" }) do ev:RegisterEvent(e) end
for _, e in ipairs(S.events or {}) do ev:RegisterEvent(e) end
-- S.costEvents (e.g. SPELL_UPDATE_USABLE) are registered only while the detection mode is "cost"
function E.SyncCostEvents()
  for _, e in ipairs(S.costEvents or {}) do
    if E.mode == "cost" then ev:RegisterEvent(e) else ev:UnregisterEvent(e) end
  end
end

local handlers = {
  DAMAGE_METER_COMBAT_SESSION_UPDATED = observeSession,
  DAMAGE_METER_RESET = function() if E.fight then E.fight.ambiguous = true; E.fight.reads = {} end end,
  PLAYER_REGEN_DISABLED = function() E.EvaluateMode(); E.StartFight() end,
  PLAYER_REGEN_ENABLED = function()
    E.EndFight()
    -- a buff the game hid in combat is readable again now (it usually outlasts the fight by a few seconds)
    C_Timer.After(0.3, function() E.AutoLearnAura(true) end)
    C_Timer.After(2, function() E.AutoLearnAura(true) end)
    if E.themeStale then E.themeStale = false; E.UpdateTheme() end
    if E.baseStale then E.baseStale = false; if S.OnLogin then S.OnLogin(E) end end
  end,
  UNIT_SPELLCAST_START = E.OnCastStart,
  UNIT_SPELLCAST_SUCCEEDED = E.OnSpellcast,
  UNIT_SPELLCAST_FAILED = function(unit, guid) if S.OnCastCancel and unit == "player" then S.OnCastCancel(E, C.Safe(guid)) end end,
  UNIT_SPELLCAST_INTERRUPTED = function(unit, guid) if S.OnCastCancel and unit == "player" then S.OnCastCancel(E, C.Safe(guid)) end end,
  -- STOP also fires after a finished cast, just before or after SUCCEEDED; wait so the spender can read pending first
  UNIT_SPELLCAST_STOP = function(unit, guid)
    if unit ~= "player" or not S.OnCastCancel then return end
    local g = C.Safe(guid)
    C_Timer.After(0.3, function() S.OnCastCancel(E, g) end)
  end,
  UNIT_AURA = E.OnAura,
  PLAYER_LOGIN = function()
    E.AutoLearnAura(true)
    E.EvaluateMode()
    E.UpdateTheme()
    if S.OnLogin then S.OnLogin(E) end
    if ns.UI then ns.UI.UpdateVisibility() end
  end,
}
E.ApplyLearned()
local function talentsChanged()
  if db then db.base, db.baseHaste = nil, nil end -- a new cast-time talent changes the normal cast time
  if C.InCombat() then
    E.themeStale, E.baseStale = true, true
  else
    E.UpdateTheme()
    if S.OnLogin then S.OnLogin(E) end -- re-seed the normal cast time now that the baseline was cleared
  end
end
handlers.TRAIT_CONFIG_UPDATED, handlers.ACTIVE_TALENT_GROUP_CHANGED, handlers.PLAYER_TALENT_UPDATE = talentsChanged, talentsChanged, talentsChanged
for _, e in ipairs(S.events or {}) do handlers[e] = function(...) if S.OnEvent then S.OnEvent(E, e, ...) end end end
for _, e in ipairs(S.costEvents or {}) do handlers[e] = function(...) if S.OnEvent then S.OnEvent(E, e, ...) end end end

ev:SetScript("OnEvent", function(_, event, ...)
  if event == "ADDON_LOADED" then
    if ... ~= ADDON then return end
    db = Core.Migrate(_G[S.db], migrations, SCHEMA)
    db.session = db.session or newSession()
    _G[S.db] = db
    settings = Core.Settings(db.settings, E.DEFAULTS)
    E.ApplyLearned()
    if ns.UI then Core.SafeCall("build", ns.UI.Build, db, settings) end
    return
  end
  -- Other classes must not write fights, meter totals, learned IDs or sounds into the account-wide saved variables.
  local class = E.ClassFile()
  if class and class ~= S.class then ev:UnregisterAllEvents(); return end
  local h = handlers[event]
  if h and db then Core.SafeCall(event, h, ...) end
end)

Core.Setup({ cmd = ns.SLASH[1],
  required = { "C_DamageMeter.GetCombatSessionSourceFromType", "C_DamageMeter.GetAvailableCombatSessions",
    "C_DamageMeter.GetCombatSessionSourceFromID", "PlaySoundFile", "C_Timer.After", "C_Timer.NewTimer", "UnitGUID" },
  optional = { "C_UnitAuras.GetPlayerAuraBySpellID", "C_UnitAuras.GetAuraDataByIndex", "C_Secrets.HasSecretRestrictions",
    "C_Secrets.GetSpellAuraSecrecy", "C_Secrets.ShouldAurasBeSecret", "C_DamageMeter.IsDamageMeterAvailable",
    "C_Spell.GetSpellInfo", "C_Spell.GetSpellName", "AbbreviateNumbers", "C_ClassTalents.GetActiveConfigID",
    "C_Traits.GetGroupDisplayInfoByTreeID", "C_Traits.GetGroupCurrencyInfo", "UnitSpellHaste" },
  db = function() return db end,
  firstRun = { (L["%s ready. Drag the box to move it; type %s for options."]):format(S.title, ns.SLASH[1]) },
  debugLines = function() return E.StateLines() end })
