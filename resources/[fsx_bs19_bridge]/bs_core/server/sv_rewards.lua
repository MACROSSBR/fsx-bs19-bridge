-- SPDX-License-Identifier: Apache-2.0
-- Action reward bridge (XP in SQLite progression + cash via FSX.money.pay).

function BS.AwardAction(src, actionId, multiplier)
    local player = BS.GetPlayer(src)
    if not player then return nil end
    local reward = Config.Rewards and Config.Rewards[actionId]
    if not reward then return nil end

    multiplier = tonumber(multiplier) or 1.0
    local xp    = math.floor((reward.xp or 0) * multiplier)
    local money = math.floor((reward.money or 0) * multiplier)

    if xp > 0 then player:AddXP(xp, actionId) end
    if money > 0 then player:AddMoney('cash', money, actionId) end

    if reward.skill and reward.skillXp and GetResourceState('bs_skills') == 'started' then
        pcall(function()
            exports.bs_skills:AddSkillXP(src, reward.skill, math.floor(reward.skillXp * multiplier))
        end)
    end

    BS.Emit('player:action', player, actionId, { xp = xp, money = money })
    return { xp = xp, money = money, skill = reward.skill }
end
