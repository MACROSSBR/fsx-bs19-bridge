-- SPDX-License-Identifier: Apache-2.0
-- Custom player/vehicle stats bridge (backed by player metadata + bs_vehicle_stats).

BS.Stats = BS.Stats or {}
local Stats = BS.Stats
local defs = {}
local vehicles = {}

local function cleanPlate(p)
    if type(p) ~= 'string' then return nil end
    p = p:gsub('%s+', ''):upper()
    return (p ~= '' and #p <= 12) and p or nil
end

function Stats.Register(id, def, resource)
    if type(id) ~= 'string' or type(def) ~= 'table' then return false, 'bad args' end
    defs[id] = {
        id = id, scope = def.scope or 'player',
        min = tonumber(def.min) or 0.0, max = tonumber(def.max) or 100.0,
        default = tonumber(def.default) or tonumber(def.max) or 100.0,
        drain = tonumber(def.drain) or 0.0, gauge = def.gauge, order = def.order or 100,
        resource = resource or GetCurrentResourceName(),
    }
    GlobalState.bsStatDefs = defs
    return true
end

function Stats.Get(target, id)
    local def = defs[id]
    if not def then return nil end
    if def.scope == 'player' then
        local p = BS.Players[tonumber(target)]
        if not p then return nil end
        p.metadata.stats = p.metadata.stats or {}
        return p.metadata.stats[id] ~= nil and p.metadata.stats[id] or def.default
    end
    local plate = cleanPlate(type(target) == 'number' and GetVehicleNumberPlateText(target) or target)
    if not plate then return nil end
    return (vehicles[plate] and vehicles[plate][id]) or def.default
end

function Stats.Set(target, id, value)
    local def = defs[id]
    if not def then return nil end
    value = BS.Util.Clamp(tonumber(value) or def.default, def.min, def.max)
    if def.scope == 'player' then
        local p = BS.Players[tonumber(target)]
        if not p then return nil end
        p.metadata.stats = p.metadata.stats or {}
        p.metadata.stats[id] = value
        p.dirty = true
        TriggerClientEvent('bs:stats:set', p.source, id, value)
        return value
    end
    local plate = cleanPlate(type(target) == 'number' and GetVehicleNumberPlateText(target) or target)
    if not plate then return nil end
    vehicles[plate] = vehicles[plate] or {}
    vehicles[plate][id] = value
    BS.DB.Update(
        'INSERT INTO `bs_vehicle_stats` (`plate`, `stats`) VALUES (?, ?) ON DUPLICATE KEY UPDATE `stats` = VALUES(`stats`)',
        { plate, BS.Util.Encode(vehicles[plate]) }
    )
    return value
end

function Stats.Add(target, id, delta)
    local cur = Stats.Get(target, id)
    if cur == nil then return nil end
    return Stats.Set(target, id, cur + (tonumber(delta) or 0))
end

function Stats.All(target, scope)
    local out = {}
    for id, def in pairs(defs) do
        if def.scope == (scope or 'player') then out[id] = Stats.Get(target, id) end
    end
    return out
end
