-- SPDX-License-Identifier: Apache-2.0
-- Needs/Status bridge backed by FSX.status.adjust (thousandths of a point).

BS.Needs = BS.Needs or {}
local Needs = BS.Needs

local function adjustStatus(player, statusId, deltaPoints, reason)
    if not player or not player.actor then return false end
    local scale = (Config.Bridge and Config.Bridge.statusScale) or 1000
    local deltaMilli = math.floor((tonumber(deltaPoints) or 0) * scale + 0.5)
    if deltaMilli == 0 then return true end
    -- Clamp to FSX status range (-100000..100000 milli-units)
    if deltaMilli > 100000 then deltaMilli = 100000 end
    if deltaMilli < -100000 then deltaMilli = -100000 end

    local receipt = BS.FsxOps.RunDurable(player.actor, function(opId)
        return FSX.status.adjust(player.actor, {
            statusId = statusId,
            delta = deltaMilli,
            reason = BS.FsxOps.SanitizeReason(reason, 'bs19_needs'),
        }, opId)
    end)
    return BS.FsxOps.IsCommitted(receipt)
end

function Needs.SetNeeds(player, hunger, thirst, infection)
    if not player then return false end
    local curH = player.needs.hunger or 100.0
    local curT = player.needs.thirst or 100.0
    local curI = player.needs.infection or 0.0

    local newH = hunger ~= nil and BS.Util.Clamp(tonumber(hunger) or curH, 0.0, 100.0) or curH
    local newT = thirst ~= nil and BS.Util.Clamp(tonumber(thirst) or curT, 0.0, 100.0) or curT
    local newI = infection ~= nil and BS.Util.Clamp(tonumber(infection) or curI, 0.0, 100.0) or curI

    adjustStatus(player, 'hunger', newH - curH, 'bs19_set_hunger')
    adjustStatus(player, 'thirst', newT - curT, 'bs19_set_thirst')
    adjustStatus(player, 'infection', newI - curI, 'bs19_set_infection')

    player.needs.hunger = newH
    player.needs.thirst = newT
    player.needs.infection = newI
    TriggerClientEvent(BS.Events.PlayerNeeds, player.source, player.needs)
    return true
end

function BS.RestoreNeeds(src, hungerDelta, thirstDelta)
    local player = BS.GetPlayer(src)
    if not player then return false end
    return Needs.SetNeeds(
        player,
        (player.needs.hunger or 100.0) + (tonumber(hungerDelta) or 0),
        (player.needs.thirst or 100.0) + (tonumber(thirstDelta) or 0),
        nil
    )
end

function BS.ChangeInfection(src, delta)
    local player = BS.GetPlayer(src)
    if not player then return false end
    local nextVal = BS.Util.Clamp((player.needs.infection or 0.0) + (tonumber(delta) or 0), 0.0, 100.0)
    local ok = adjustStatus(player, 'infection', nextVal - (player.needs.infection or 0.0), 'bs19_infection')
    if ok then
        player.needs.infection = nextVal
        TriggerClientEvent('bs:needs:setInfection', src, nextVal)
        TriggerClientEvent(BS.Events.PlayerNeeds, src, player.needs)
        BS.Emit('player:infection', player, nextVal)
    end
    return ok
end

function Needs.CompensateCreatorTime(player, elapsedSec, isNew)
    if not player or not player.actor then return false end
    if isNew == true then
        adjustStatus(player, 'hunger', 100.0, 'bs19_creator_new')
        adjustStatus(player, 'thirst', 100.0, 'bs19_creator_new')
        adjustStatus(player, 'infection', -100.0, 'bs19_creator_new')
        player.needs.hunger = 100.0
        player.needs.thirst = 100.0
        player.needs.infection = 0.0
        TriggerClientEvent(BS.Events.PlayerNeeds, player.source, player.needs)
        return true
    end
    local elapsed = tonumber(elapsedSec)
    if elapsed and elapsed > 1 then
        local statuses = FSX.player(player.actor, 'status')
        local scale = (Config.Bridge and Config.Bridge.statusScale) or 1000
        if type(statuses) == 'table' then
            for _, key in ipairs({ 'hunger', 'thirst' }) do
                local st = statuses[key]
                if type(st) == 'table' and st.active == true and tonumber(st.decayPerHour) and tonumber(st.decayPerHour) > 0 then
                    local deltaPoints = (tonumber(st.decayPerHour) / scale) * (elapsed / 3600.0)
                    if deltaPoints > 0.001 then
                        adjustStatus(player, key, deltaPoints, 'bs19_creator_grace')
                    end
                end
            end
        end
        return true
    end
    return false
end
