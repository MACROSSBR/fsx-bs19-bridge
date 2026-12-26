-- SPDX-License-Identifier: Apache-2.0
-- Hybrid bs_vehicles server adapter -> FSX.vehicles + bs_vehicle_dayz_state (SQLite).

local function cleanPlate(plate)
    if type(plate) ~= 'string' then return nil end
    local p = plate:gsub('%s+', ''):upper()
    return p ~= '' and p or nil
end

local function loadDayzState(plate)
    plate = cleanPlate(plate)
    if not plate then return nil end
    return exports.oxmysql:single_async(
        'SELECT * FROM `bs_vehicle_dayz_state` WHERE `plate` = ? LIMIT 1',
        { plate }
    )
end

local function saveDayzState(plate, fields)
    plate = cleanPlate(plate)
    if not plate then return false end
    fields = fields or {}
    exports.oxmysql:update_async([[
        INSERT INTO `bs_vehicle_dayz_state` (`plate`, `fsx_vehicle_id`, `fuel`, `body_health`, `engine_health`, `tank_health`, `parts`, `missing`, `mods`, `tyres_burst`, `props`, `position`, `locked`, `scrapped`, `world_spawn`)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON DUPLICATE KEY UPDATE
            `fsx_vehicle_id` = COALESCE(VALUES(`fsx_vehicle_id`), `fsx_vehicle_id`),
            `fuel` = VALUES(`fuel`),
            `body_health` = VALUES(`body_health`),
            `engine_health` = VALUES(`engine_health`),
            `tank_health` = VALUES(`tank_health`),
            `parts` = COALESCE(VALUES(`parts`), `parts`),
            `missing` = COALESCE(VALUES(`missing`), `missing`),
            `mods` = COALESCE(VALUES(`mods`), `mods`),
            `tyres_burst` = COALESCE(VALUES(`tyres_burst`), `tyres_burst`),
            `props` = COALESCE(VALUES(`props`), `props`),
            `position` = COALESCE(VALUES(`position`), `position`),
            `locked` = VALUES(`locked`),
            `scrapped` = VALUES(`scrapped`),
            `world_spawn` = VALUES(`world_spawn`)
    ]], {
        plate, fields.fsxVehicleId,
        tonumber(fields.fuel) or 100.0,
        tonumber(fields.bodyHealth) or 1000.0,
        tonumber(fields.engineHealth) or 1000.0,
        tonumber(fields.tankHealth) or 1000.0,
        fields.parts and json.encode(fields.parts) or nil,
        fields.missing and json.encode(fields.missing) or nil,
        fields.mods and json.encode(fields.mods) or nil,
        fields.tyresBurst and json.encode(fields.tyresBurst) or nil,
        fields.props and json.encode(fields.props) or nil,
        fields.position and json.encode(fields.position) or nil,
        fields.locked and 1 or 0,
        fields.scrapped and 1 or 0,
        fields.worldSpawn and 1 or 0,
    })
    return true
end

local function generatePlate()
    local letters = 'ABCDEFGHJKLMNPRSTUVWXYZ'
    local function randChar()
        local i = math.random(1, #letters)
        return letters:sub(i, i)
    end
    return ('BS%02d %s%s%s'):format(math.random(0, 99), randChar(), randChar(), randChar())
end

exports('GeneratePlate', generatePlate)

exports('Get', function(plate)
    local p = cleanPlate(plate)
    if not p then return nil end
    local dayz = loadDayzState(p) or {}
    return {
        plate = p,
        fsxVehicleId = dayz.fsx_vehicle_id,
        fuel = tonumber(dayz.fuel) or 100.0,
        bodyHealth = tonumber(dayz.body_health) or 1000.0,
        engineHealth = tonumber(dayz.engine_health) or 1000.0,
        tankHealth = tonumber(dayz.tank_health) or 1000.0,
        locked = dayz.locked == true or dayz.locked == 1,
        scrapped = dayz.scrapped == true or dayz.scrapped == 1,
        worldSpawn = dayz.world_spawn == true or dayz.world_spawn == 1,
    }
end)

exports('HasKey', function(src, plate)
    local actor = FSX.actor(tonumber(src))
    local p = cleanPlate(plate)
    if not actor or not p then return false end
    local list = FSX.vehicles.list(actor)
    for _, v in ipairs((list and list.items) or {}) do
        if cleanPlate(v.plate) == p then return true end
    end
    return false
end)

exports('Fuel', function(plate, newFuel)
    local p = cleanPlate(plate)
    if not p then return 0 end
    local dayz = loadDayzState(p)
    if newFuel ~= nil then
        local clamped = math.max(0.0, math.min(100.0, tonumber(newFuel) or 0.0))
        saveDayzState(p, { fuel = clamped, fsxVehicleId = dayz and dayz.fsx_vehicle_id })
        return clamped
    end
    return dayz and tonumber(dayz.fuel) or 100.0
end)

exports('AdminRepair', function(plate)
    local p = cleanPlate(plate)
    if not p then return false end
    local dayz = loadDayzState(p)
    return saveDayzState(p, {
        fsxVehicleId = dayz and dayz.fsx_vehicle_id,
        fuel = 100.0, bodyHealth = 1000.0, engineHealth = 1000.0, tankHealth = 1000.0,
        missing = {}, tyresBurst = {},
    })
end)

-- Safe Wave 0 stubs for secondary vehicle workflows (wired in Waves 1-2)
exports('AdminRemove', function() return false end)
exports('AdminDelete', function() return false end)
exports('AdminUnstore', function() return false end)
exports('IsWreckNear', function() return false end)
exports('SalvageWreck', function() return false end)
exports('JobInfo', function() return nil end)
exports('JobMergeMods', function() return false end)
exports('JobChop', function() return false end)
exports('JobTakeFuel', function() return 0 end)
exports('TesterRegister', function() return false end)
exports('TesterRestore', function() return false end)
exports('TesterPool', function() return {} end)
exports('PortableChargingPower', function() return 0 end)
exports('WorkshopBays', function() return {} end)
exports('PumpPoweredAt', function() return true end)
exports('PumpDeliver', function() return true end)
exports('PumpStations', function() return {} end)
exports('PumpSetFuel', function() return true end)
exports('PreviewWorldCars', function() return {} end)
exports('ManageWorldCars', function() return false end)
exports('GetWorldCars', function() return {} end)
exports('ResetWorldCars', function() return false end)
