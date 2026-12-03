-- Extra client stand-ins the spec counters need on top of mock_wow.lua (cast times, spell costs, equipped weapons,
-- secret rules). Every function faked here exists in Forever's API docs (tests/test_blizzard_docs.lua checks that
-- for mock_wow; these are listed there too).
local X = {}
function X.install(M)
  M.castTimes, M.costs, M.items, M.itemInfo, M.spellNames = {}, {}, {}, {}, {}
  C_Spell.GetSpellInfo = function(id) return { spellID = id, name = "Spell " .. id, castTime = M.castTimes[id] or 0 } end
  C_Spell.GetSpellPowerCost = function(id) local c = M.costs[id]; if c == nil then return {} end; return { { type = 0, cost = c } } end
  C_UnitAuras.GetAuraDataByIndex = function(_, i)
    local n = 0
    for id, a in pairs(M.auras) do n = n + 1; if n == i then return type(a) == "table" and a or { spellId = id } end end
  end
  C_Item = C_Item or {}
  C_Item.GetItemInfoInstant = function(id) local v = M.itemInfo[id]; if v then return id, "", "", "", 0, v[1], v[2] end end
  GetInventoryItemID = function(_, slot) return M.items[slot] end
  M.readable = function() C_Secrets = { HasSecretRestrictions = function() return false end, GetSpellAuraSecrecy = function() return 0 end } end
  M.hidden = function() C_Secrets = { HasSecretRestrictions = function() return true end, GetSpellAuraSecrecy = function() return 2 end } end
  -- put a proc buff on the player and tell the addon
  M.buff = function(id, stacks, seconds)
    M.auras[id] = { spellId = id, applications = stacks or 1, expirationTime = M.clock + (seconds or 15), duration = seconds or 15,
      name = M.spellNames and M.spellNames[id], sourceUnit = "player" }
    M.fire("UNIT_AURA", "player", {})
  end
  M.unbuff = function(id) M.auras[id] = nil; M.fire("UNIT_AURA", "player", {}) end
  M.cast = function(id, guid, startToo)
    guid = guid or ("g" .. tostring(math.random(1, 1e9)))
    if startToo then M.fire("UNIT_SPELLCAST_START", "player", guid, id) end
    M.fire("UNIT_SPELLCAST_SUCCEEDED", "player", guid, id)
  end
  M.combatStart = function() M.combat = true; M.fire("PLAYER_REGEN_DISABLED") end
  M.combatEnd = function(rows, total)
    M.meter = { total = total or 0, rows = rows or {} }
    M.combat = false; M.meterID = (M.meterID or 7) + 1; M.fire("DAMAGE_METER_COMBAT_SESSION_UPDATED", 0, M.meterID); M.fire("PLAYER_REGEN_ENABLED"); M.advance(1)
  end
end
return X
