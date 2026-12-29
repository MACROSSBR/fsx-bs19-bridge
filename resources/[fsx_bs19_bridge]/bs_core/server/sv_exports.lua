-- SPDX-License-Identifier: Apache-2.0
-- Complete upstream bs_core server export surface mapped to FSX + SQLite bridge.

exports('PrimaryIdentifier', function(src) return BS.Identity.GetPrimary(src) end)
exports('GetPlayer', BS.GetPlayer)
exports('GetPlayers', BS.GetPlayers)
exports('GetPlayerByCharId', BS.GetPlayerByCharId)

exports('GetPlayerSummary', function(src)
    local p = BS.Players[tonumber(src)]
    if not p then return nil end
    p.accounts = p.actor and (function()
        local a = FSX.player(p.actor, 'accounts') or {}
        return { cash = BSBridgeMoneyFromFsx(a.cash or '0'), bank = BSBridgeMoneyFromFsx(a.bank or '0') }
    end)() or p.accounts
    return {
        charId = p.charId, fsxCharId = p.fsxCharId, name = p.name,
        firstName = p.firstName, lastName = p.lastName, gender = p.gender,
        classId = p.classId, class = p.class and p.class.label or p.classId,
        stats = p.class and p.class.stats or {},
        level = p.level, xp = p.xp, xpToNext = p:GetXPToNext(),
        maxLevel = Config.Progression.maxLevel, skillPoints = p.skillPoints,
        accounts = { cash = p.accounts.cash, bank = p.accounts.bank },
        needs = { hunger = p.needs.hunger, thirst = p.needs.thirst, infection = p.needs.infection or 0.0 },
        playtime = (p.playtime or 0) + math.max(0, BS.Util.Now() - (p.loadedAt or BS.Util.Now())),
        role = p:GetRole(), admin = p:IsAdmin(),
    }
end)

exports('GetMoney', function(src, account)
    local p = BS.Players[tonumber(src)]
    return p and p:GetMoney(account or 'cash') or 0
end)
exports('AddMoney', function(src, account, amount, reason)
    local p = BS.Players[tonumber(src)]
    return p and p:AddMoney(account, amount, reason) or false
end)
exports('RemoveMoney', function(src, account, amount, reason)
    local p = BS.Players[tonumber(src)]
    return p and p:RemoveMoney(account, amount, reason) or false
end)

exports('AddXP', function(src, amount, reason)
    local p = BS.Players[tonumber(src)]
    if not p then return false end
    p:AddXP(amount, reason or 'export')
    return true
end)
exports('SpendXP', function(src, amount)
    local p = BS.Players[tonumber(src)]
    return p and p:SpendXP(amount) or false
end)
exports('SetLevel', function(src, level)
    local p = BS.Players[tonumber(src)]
    if not p then return false end
    level = math.max(1, math.min(math.floor(tonumber(level) or 1), Config.Progression.maxLevel))
    local gained = level - p.level
    p.level = level
    p.xp = 0
    if gained > 0 then p.skillPoints = p.skillPoints + (gained * (Config.Progression.skillPointsPerLevel or 1)) end
    p.dirty = true
    TriggerClientEvent(BS.Events.PlayerXP, p.source, p.xp, p:GetXPToNext(), p.level, 0)
    TriggerClientEvent(BS.Events.PlayerLevelUp, p.source, p.level, p.skillPoints)
    return true
end)
exports('SpendSkillPoints', function(src, amount)
    local p = BS.Players[tonumber(src)]
    amount = math.floor(tonumber(amount) or 0)
    if not p or amount <= 0 or (p.skillPoints or 0) < amount then return false end
    p.skillPoints = p.skillPoints - amount
    p.dirty = true
    p:Replicate('skillPoints', p.skillPoints)
    return true
end)
exports('GrantSkillPoints', function(src, amount)
    local p = BS.Players[tonumber(src)]
    if not p then return false end
    p.skillPoints = math.max(0, (p.skillPoints or 0) + math.floor(tonumber(amount) or 0))
    p.dirty = true
    p:Replicate('skillPoints', p.skillPoints)
    return true
end)
exports('GetSkillPoints', function(src)
    local p = BS.Players[tonumber(src)]
    return p and p.skillPoints or 0
end)

exports('RestoreNeeds', BS.RestoreNeeds)
exports('ChangeInfection', BS.ChangeInfection)
exports('SetNeedsFor', function(src, hunger, thirst, infection)
    local p = BS.Players[tonumber(src)]
    return p and p:SetNeeds(hunger, thirst, infection) or false
end)

exports('GetPlayerMeta', function(src, key, fallback)
    local p = BS.Players[tonumber(src)]
    if not p then return fallback end
    return p:GetMeta(key, fallback)
end)
exports('SetPlayerMeta', function(src, key, value)
    local p = BS.Players[tonumber(src)]
    if not p then return false end
    p:SetMeta(key, value)
    return true
end)
exports('SavePlayer', function(src, force)
    local p = BS.Players[tonumber(src)]
    return p and p:Save(force ~= false) or false
end)

exports('SetClass', function(src, classId)
    local p = BS.Players[tonumber(src)]
    if not p then return false, 'player not loaded' end
    if type(classId) ~= 'string' or not Config.Classes[classId] then return false, 'unknown class' end
    p.classId = classId
    p.class = Config.Classes[classId]
    p.dirty = true
    p:Save(true)
    p:Replicate('classId', classId)
    p:Replicate('class', { id = classId, label = p.class.label, stats = p.class.stats })
    BS.Emit('player:classChanged', p, classId)
    return true
end)
exports('ClassList', function() return Config.ClassList() end)

exports('AwardAction', BS.AwardAction)
exports('AwardActionTimes', function(src, actionId, times)
    times = math.max(1, math.floor(tonumber(times) or 1))
    local total = { xp = 0, money = 0 }
    for _ = 1, times do
        local r = BS.AwardAction(src, actionId)
        if r then total.xp = total.xp + r.xp; total.money = total.money + r.money end
    end
    return total
end)

exports('SecureContext', function(src, permission)
    local ctx = BS.Secure.Context(src, permission)
    if ctx.player then
        local p = ctx.player
        ctx.player = {
            source = p.source, charId = p.charId, userId = p.userId, identifier = p.identifier,
            name = p.name, firstName = p.firstName, lastName = p.lastName,
            classId = p.classId, level = p.level, role = p:GetRole(), admin = p:IsAdmin(),
        }
    end
    return ctx
end)
exports('SecureRecord', BS.Secure.Record)

exports('RegisterStat', function(id, def) return BS.Stats.Register(id, def, GetInvokingResource() or GetCurrentResourceName()) end)
exports('GetStat', BS.Stats.Get)
exports('SetStat', BS.Stats.Set)
exports('AddStat', BS.Stats.Add)
exports('GetStats', BS.Stats.All)
exports('GetStatDefs', function() return GlobalState.bsStatDefs or {} end)

-- Character management exports delegated to fsx_characters / FSX
exports('LogoutToSelect', function(src)
    local p = BS.Players[tonumber(src)]
    if p and p.actor then
        BS.UnloadPlayer(src, 'logout')
        FSX.character.logout(p.actor)
        return true
    end
    return false
end)
exports('ListCharacters', function(src)
    local acct = FSX.account(tonumber(src))
    if not acct then return {} end
    return FSX.character.list(acct) or {}
end)
exports('CreateCharacterFor', function() return false, 'managed_by_fsx_characters' end)
exports('SetCharacterOutfit', function(src, outfit)
    local p = BS.Players[tonumber(src)]
    if not p then return false end
    BS.DB.Update('UPDATE `bs_character_progression` SET `outfit` = ? WHERE `bs_char_id` = ?', { BS.Util.Encode(outfit), p.charId })
    return true
end)
exports('SetCharacterPendingEquip', function(src, data)
    local p = BS.Players[tonumber(src)]
    if not p then return false end
    BS.DB.Update('UPDATE `bs_character_progression` SET `pending_equip` = ? WHERE `bs_char_id` = ?', { BS.Util.Encode(data), p.charId })
    return true
end)
exports('AppearanceSchema', function() return {} end)
exports('SetCharacterAppearance', function(src, app)
    local p = BS.Players[tonumber(src)]
    if not p then return false end
    p.appearance = app
    p.dirty = true
    return true
end)

-- Safe stubs for survivor-link & config extension (completed in Wave 3)
exports('SetSessionDeadState', function(src, dead, lastStand)
    local p = BS.Players[tonumber(src)]
    if not p or not p.actor then return false end
    local receipt = BS.FsxOps.RunDurable(p.actor, function(opId)
        return FSX.session.setState(p.actor, {
            dead = dead == true,
            lastStand = lastStand == true,
        }, opId)
    end)
    return BS.FsxOps.IsCommitted(receipt)
end)
exports('GetRespawnPoint', function(src)
    if GetResourceState('bs_building') == 'started' then
        local ok, pt = pcall(function() return exports.bs_building:GetRespawnPoint(tonumber(src)) end)
        if ok and pt then return pt end
    end
    local pts = Config.Death and Config.Death.respawnPoints or {}
    return pts[1]
end)

-- Mirror BS19 faction membership into FSX.groups (gracefully skips dynamic player factions not yet in fsx.toml).
exports('SyncFactionMembership', function(src, factionId, grade)
    local p = BS.Players[tonumber(src)]
    if not p or not p.actor or not p.fsxCharId then return false end
    local cleanId = factionId and tostring(factionId):lower():gsub('[^a-z0-9._-]', '_') or nil
    if cleanId == '' then cleanId = nil end

    if not cleanId then
        pcall(function()
            local memberships = FSX.player(p.actor, 'groups') or {}
            local primaries = FSX.player(p.actor, 'primaries') or {}
            local primaryFaction = primaries.faction
            for _, m in ipairs(memberships) do
                if primaryFaction and m.groupId == primaryFaction then
                    local opId = FSX.operation.new(p.actor)
                    if opId then
                        FSX.groups.removeAny(p.fsxCharId, m.groupId, m.grade or 0, opId)
                    end
                end
            end
        end)
        return true
    end

    local targetGrade = math.max(0, math.min(255, math.floor(tonumber(grade) or 0)))
    local ok = pcall(function()
        local memberships = FSX.player(p.actor, 'groups') or {}
        local currentGrade = 'absent'
        for _, m in ipairs(memberships) do
            if m.groupId == cleanId then
                currentGrade = m.grade or 0
                break
            end
        end
        if currentGrade ~= targetGrade then
            local opId = FSX.operation.new(p.actor)
            if opId then
                FSX.groups.assignAny(p.fsxCharId, cleanId, targetGrade, currentGrade, opId)
            end
        end
        local opId2 = FSX.operation.new(p.actor)
        if opId2 then
            FSX.groups.setPrimaryAny(p.fsxCharId, cleanId, opId2)
        end
    end)
    return ok
end)

-- Mirror BS19 faction treasury deposit/withdraw into FSX.money.groupMove when group account exists.
exports('SyncFactionTreasury', function(src, factionId, direction, amount)
    local p = BS.Players[tonumber(src)]
    if not p or not p.actor then return false end
    local cleanId = tostring(factionId or ''):lower():gsub('[^a-z0-9._-]', '_')
    local dir = (direction == 'withdraw') and 'withdraw' or 'deposit'
    local amtStr = BSBridgeMoneyToFsx(amount)
    if cleanId == '' or tonumber(amtStr) <= 0 then return false end

    local ok, receipt = pcall(function()
        return BS.FsxOps.RunDurable(p.actor, function(opId)
            return FSX.money.groupMove(p.actor, {
                groupId = cleanId,
                direction = dir,
                amount = amtStr,
            }, opId)
        end)
    end)
    return ok and BS.FsxOps.IsCommitted(receipt) or false
end)

-- Moderation bridge: route BS19 bans/unbans/lists through FSX.moderation (zero bs_bans SQL).
exports('BanPlayer', function(staffSrc, targetSrc, reason, hours)
    local staff = BS.Players[tonumber(staffSrc)]
    local target = BS.Players[tonumber(targetSrc)]
    if not staff or not staff.actor then return { ok = false, error = 'staff_not_ready' } end
    local cleanReason = tostring(reason or 'Banned by staff'):sub(1, 200)
    local durationMin = math.max(0, math.floor((tonumber(hours) or 0) * 60))

    if target and target.fsxCharId then
        local receipt, err = BS.FsxOps.RunDurable(staff.actor, function(opId)
            return FSX.moderation.ban(staff.actor, {
                targetCharacterId = target.fsxCharId,
                reason = cleanReason,
                durationMinutes = durationMin > 0 and durationMin or nil,
            }, opId)
        end)
        if BS.FsxOps.IsCommitted(receipt) then
            DropPlayer(tonumber(targetSrc), ('Banned: %s'):format(cleanReason))
            return { ok = true, banId = receipt.result and receipt.result.banId, reason = cleanReason }
        end
        return { ok = false, error = (receipt and receipt.reason) or (err and err.code) or 'ban_failed' }
    end
    return { ok = false, error = 'target_not_loaded' }
end)

exports('UnbanAccount', function(staffSrc, banId, reason)
    local staff = BS.Players[tonumber(staffSrc)]
    if not staff or not staff.actor then return { ok = false, error = 'staff_not_ready' } end
    local receipt, err = BS.FsxOps.RunDurable(staff.actor, function(opId)
        return FSX.moderation.unban(staff.actor, {
            banId = tostring(banId),
            reason = tostring(reason or 'admin_unban'):sub(1, 120),
        }, opId)
    end)
    if BS.FsxOps.IsCommitted(receipt) then return { ok = true } end
    return { ok = false, error = (receipt and receipt.reason) or (err and err.code) or 'unban_failed' }
end)

exports('ListActiveBans', function(staffSrc)
    local staff = BS.Players[tonumber(staffSrc)]
    if not staff or not staff.actor then return {} end
    local ok, page = pcall(function()
        return FSX.moderation.bans(staff.actor, { active = true })
    end)
    if not ok or type(page) ~= 'table' or type(page.items) ~= 'table' then return {} end
    local out = {}
    for _, b in ipairs(page.items) do
        out[#out + 1] = {
            id = b.banId or b.id,
            reason = b.reason or '',
            by = b.issuedBy or 'staff',
            at = tonumber(b.createdAt) and math.floor(tonumber(b.createdAt) / 1000) or 0,
            expires = b.expiresAt and math.floor(tonumber(b.expiresAt) / 1000) or nil,
            active = true,
            name = b.accountRef or b.characterId or 'account',
        }
    end
    return out
end)
exports('LinkCharacter', function() return nil end)
exports('LinkRoster', function() return {} end)
exports('LinkSave', function() return false end)
exports('LinkSwitch', function() return false end)
exports('LinkRecover', function() return false end)
exports('ConfigExt', function() return {} end)
exports('SecureLog', function() return {} end)
exports('SecureEvent', function() return false end)

-- Persist HUD layout preferences from native bs_ui Settings / /hud command.
if BSB and BSB.RegisterCallback then
    BSB.RegisterCallback('core:saveHudSettings', function(src, settings)
        local p = BS.Players[tonumber(src)]
        if not p or type(settings) ~= 'table' then return { ok = false } end
        p:SetHudSettings(settings)
        p:Save(true)
        return { ok = true }
    end)
end
