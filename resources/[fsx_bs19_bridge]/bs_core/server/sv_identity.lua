-- SPDX-License-Identifier: Apache-2.0
-- Canonical identity bridge: FSX characterId (TEXT) <-> BS19 charId (INTEGER).
-- Also propagates FSX `character.deleted` -> DELETE FROM bs_fsx_char_map so
-- SQLite ON DELETE CASCADE cleans up all BS19 survival rows automatically.

BS.Identity = BS.Identity or {}
local Identity = BS.Identity

local CharIdByFsx = {}  -- [fsx_char_id] = integer bs_char_id
local FsxByCharId = {}  -- [bs_char_id]  = fsx_char_id

function Identity.GetPrimary(src)
    src = tonumber(src)
    if not src then return nil end
    local acctRef = FSX.accountRef(src)
    if acctRef then return acctRef end
    for _, id in ipairs(GetPlayerIdentifiers(src) or {}) do
        if id:sub(1, 9) == 'license2:' or id:sub(1, 8) == 'license:' then
            return id
        end
    end
    return nil
end

function Identity.EnsureCharMap(fsxCharId, fsxAccountId, profile)
    if type(fsxCharId) ~= 'string' or fsxCharId == '' then return nil end
    local cached = CharIdByFsx[fsxCharId]
    local firstName = (profile and profile.firstName) or ''
    local lastName  = (profile and profile.lastName) or ''
    local gender    = (profile and profile.gender == 'female') and 'female' or 'male'
    local dob       = (profile and profile.birthDate) or nil

    if firstName == '' and profile and profile.displayName then
        local a, b = tostring(profile.displayName):match('^(%S+)%s*(.*)$')
        firstName = a or profile.displayName
        lastName = b or ''
    end

    if cached then
        BS.DB.Update(
            'UPDATE `bs_fsx_char_map` SET `first_name` = ?, `last_name` = ?, `gender` = ?, `dob` = ?, `last_played` = CURRENT_TIMESTAMP WHERE `bs_char_id` = ?',
            { firstName, lastName, gender, dob, cached }
        )
        return cached
    end

    BS.DB.Update(
        'INSERT OR IGNORE INTO `bs_fsx_char_map` (`fsx_char_id`, `fsx_account_id`, `first_name`, `last_name`, `gender`, `dob`, `last_played`) VALUES (?, ?, ?, ?, ?, ?, CURRENT_TIMESTAMP)',
        { fsxCharId, tostring(fsxAccountId or 'unknown'), firstName, lastName, gender, dob }
    )
    local row = BS.DB.Single('SELECT `bs_char_id` FROM `bs_fsx_char_map` WHERE `fsx_char_id` = ? LIMIT 1', { fsxCharId })
    if not row or not row.bs_char_id then return nil end

    local bsCharId = math.floor(tonumber(row.bs_char_id))
    CharIdByFsx[fsxCharId] = bsCharId
    FsxByCharId[bsCharId] = fsxCharId

    -- Ensure companion progression row exists
    BS.DB.Update(
        'INSERT OR IGNORE INTO `bs_character_progression` (`bs_char_id`, `class`, `level`, `xp`, `skill_points`) VALUES (?, ?, ?, ?, ?)',
        { bsCharId, 'survivor', Config.Progression.startingLevel or 1, 0, 0 }
    )
    return bsCharId
end

function Identity.BsCharIdOf(fsxCharId)
    if CharIdByFsx[fsxCharId] then return CharIdByFsx[fsxCharId] end
    local row = BS.DB.Single('SELECT `bs_char_id` FROM `bs_fsx_char_map` WHERE `fsx_char_id` = ? LIMIT 1', { fsxCharId })
    if row and row.bs_char_id then
        local cid = math.floor(tonumber(row.bs_char_id))
        CharIdByFsx[fsxCharId] = cid
        FsxByCharId[cid] = fsxCharId
        return cid
    end
    return nil
end

function Identity.FsxCharIdOf(bsCharId)
    bsCharId = tonumber(bsCharId)
    if not bsCharId then return nil end
    if FsxByCharId[bsCharId] then return FsxByCharId[bsCharId] end
    local row = BS.DB.Single('SELECT `fsx_char_id` FROM `bs_fsx_char_map` WHERE `bs_char_id` = ? LIMIT 1', { bsCharId })
    if row and row.fsx_char_id then
        FsxByCharId[bsCharId] = row.fsx_char_id
        CharIdByFsx[row.fsx_char_id] = bsCharId
        return row.fsx_char_id
    end
    return nil
end

-- Cascade delete BS19 character data when FSX permanently deletes a character.
FSX.on('character.deleted', function(e)
    local fsxCharId = e and e.characterId
    if not fsxCharId then return end
    CreateThread(function()
        local bsCharId = Identity.BsCharIdOf(fsxCharId)
        if bsCharId then
            BS.DB.Update("DELETE FROM `bs_inventory_items` WHERE `inventory_id` IN (SELECT `id` FROM `bs_inventories` WHERE `owner_type` = 'character' AND `owner_id` = ?)", { tostring(bsCharId) })
            BS.DB.Update("DELETE FROM `bs_inventories` WHERE `owner_type` = 'character' AND `owner_id` = ?", { tostring(bsCharId) })
            BS.DB.Update('DELETE FROM `bs_fsx_char_map` WHERE `bs_char_id` = ?', { bsCharId })
            CharIdByFsx[fsxCharId] = nil
            FsxByCharId[bsCharId] = nil
            BS.Log.info('identity', ('cascaded BS19 delete for fsxCharId=%s (bsCharId=%d)'):format(fsxCharId, bsCharId))
        end
    end)
end)
