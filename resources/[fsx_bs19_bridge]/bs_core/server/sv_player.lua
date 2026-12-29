-- SPDX-License-Identifier: Apache-2.0
-- Bridge BS.Players backed by FSX authoritative views (identity/money/status)
-- and SQLite bs_character_progression (BS19 RPG level/xp/class/skillPoints).

BS.Players = BS.Players or {}
local Player = {}
Player.__index = Player
BS.PlayerClass = Player

local function readAccountsFromFsx(actor)
    local out = { cash = 0, bank = 0 }
    local accts = actor and FSX.player(actor, 'accounts')
    if type(accts) == 'table' then
        out.cash = BSBridgeMoneyFromFsx(accts.cash or '0')
        out.bank = BSBridgeMoneyFromFsx(accts.bank or '0')
    end
    return out
end

local function readNeedsFromFsx(actor)
    local out = { hunger = 100.0, thirst = 100.0, infection = 0.0 }
    local statuses = actor and FSX.player(actor, 'status')
    if type(statuses) == 'table' then
        local scale = (Config.Bridge and Config.Bridge.statusScale) or 1000
        for _, key in ipairs({ 'hunger', 'thirst', 'infection' }) do
            local st = statuses[key]
            if type(st) == 'table' and st.value then
                out[key] = BS.Util.Clamp(tonumber(st.value) / scale, 0.0, 100.0)
            end
        end
    end
    return out
end

function BS.CreatePlayerFromFsx(src, actor)
    local profile = FSX.player(actor, 'profile') or {}
    local fsxCharId = profile.characterId
    local acctRef = FSX.accountRef(src) or ('src:' .. tostring(src))
    if not fsxCharId then return nil end

    local bsCharId = BS.Identity.EnsureCharMap(fsxCharId, acctRef, profile)
    if not bsCharId then
        BS.Log.error('player', ('failed to map fsxCharId=%s to bs_char_id'):format(tostring(fsxCharId)))
        return nil
    end

    local prog = BS.DB.Single('SELECT * FROM `bs_character_progression` WHERE `bs_char_id` = ? LIMIT 1', { bsCharId }) or {}
    local class, classId = Config.GetClass(prog.class or 'survivor')
    local session = FSX.player(actor, 'session') or {}
    local pos = session.position or Config.Session.defaultSpawn or { x = 1855.0, y = 3683.0, z = 34.27 }

    local firstName = profile.firstName or ''
    local lastName  = profile.lastName or ''
    local name = profile.displayName or ((firstName .. ' ' .. lastName):gsub('%s+$', ''))

    local self = setmetatable({
        source      = src,
        actor       = actor,
        fsxCharId   = fsxCharId,
        userId      = acctRef,
        identifier  = acctRef,
        charId      = bsCharId,
        name        = name,
        firstName   = firstName ~= '' and firstName or name,
        lastName    = lastName,
        gender      = profile.gender or 'male',
        dob         = profile.birthDate,
        classId     = classId,
        class       = class,

        level       = tonumber(prog.level) or Config.Progression.startingLevel or 1,
        xp          = tonumber(prog.xp) or 0,
        skillPoints = tonumber(prog.skill_points) or 0,
        playtime    = tonumber(prog.playtime) or 0,

        accounts    = readAccountsFromFsx(actor),
        needs       = readNeedsFromFsx(actor),
        hudSettings = BS.Util.Decode(prog.hud_settings, nil),
        position    = { x = pos.x, y = pos.y, z = pos.z, h = pos.heading or 0.0 },
        appearance  = BS.Util.Decode(prog.appearance, Config.DefaultAppearance(profile.gender or 'male')),
        metadata    = BS.Util.Decode(prog.metadata, {}),

        loadedAt    = BS.Util.Now(),
        lastSavedAt = BS.Util.Now(),
        dirty       = false,
    }, Player)

    BS.Players[src] = self
    return self
end

function BS.GetPlayer(src)          return BS.Players[tonumber(src)] end
function BS.GetPlayers()            return BS.Players end
function BS.GetPlayerCount()        return BS.Util.TableLength(BS.Players) end
function BS.GetPlayerByCharId(id)
    id = tonumber(id)
    if not id then return nil end
    for _, p in pairs(BS.Players) do
        if p.charId == id then return p end
    end
    return nil
end

function Player:Replicate(key, value)
    TriggerClientEvent(BS.Events.PlayerDataSet, self.source, key, value)
end

function Player:GetMoney(account)
    self.accounts = readAccountsFromFsx(self.actor)
    return self.accounts[account or 'cash'] or 0
end

function Player:AddMoney(account, amount, reason)
    return BS.Economy.AddMoney(self, account, amount, reason)
end

function Player:RemoveMoney(account, amount, reason)
    return BS.Economy.RemoveMoney(self, account, amount, reason)
end

function Player:SetMoney(account, amount, reason)
    return BS.Economy.SetMoney(self, account, amount, reason)
end

function Player:GetXPToNext()
    return Config.Progression.xpCurve(self.level)
end

function Player:AddXP(amount, reason)
    amount = math.floor(tonumber(amount) or 0)
    if amount <= 0 then return 0 end
    self.xp = self.xp + amount
    local gained = 0
    while self.level < Config.Progression.maxLevel do
        local needed = self:GetXPToNext()
        if self.xp < needed then break end
        self.xp = self.xp - needed
        self.level = self.level + 1
        self.skillPoints = self.skillPoints + (Config.Progression.skillPointsPerLevel or 1)
        gained = gained + 1
    end
    self.dirty = true
    TriggerClientEvent(BS.Events.PlayerXP, self.source, self.xp, self:GetXPToNext(), self.level, amount)
    if gained > 0 then
        TriggerClientEvent(BS.Events.PlayerLevelUp, self.source, self.level, self.skillPoints)
        BS.Emit('player:levelUp', self, self.level)
    end
    BS.Emit('player:xp', self, amount, reason)
    return gained
end

function Player:SpendXP(amount)
    amount = math.floor(tonumber(amount) or 0)
    if amount <= 0 then return true end
    if self.xp < amount then return false end
    self.xp = self.xp - amount
    self.dirty = true
    TriggerClientEvent(BS.Events.PlayerXP, self.source, self.xp, self:GetXPToNext(), self.level, -amount)
    BS.Emit('player:xp', self, -amount, 'spend')
    return true
end

function Player:SetNeeds(hunger, thirst, infection)
    return BS.Needs.SetNeeds(self, hunger, thirst, infection)
end

function Player:SetHudSettings(settings)
    if type(settings) ~= 'table' then return false end
    self.hudSettings = settings
    self.dirty = true
    return true
end

function Player:GetMeta(key, fallback)
    if key == nil then return self.metadata end
    local value = self.metadata[key]
    if value == nil then return fallback end
    return value
end

function Player:SetMeta(key, value)
    self.metadata[key] = value
    self.dirty = true
    self:Replicate('metadata', self.metadata)
end

function Player:SetPosition(x, y, z, h)
    self.position = { x = x, y = y, z = z, h = h or self.position.h or 0.0 }
    self.dirty = true
end

local function hasAnyAce(src, aces)
    for _, ace in ipairs(aces or {}) do
        if IsPlayerAceAllowed(src, ace) then return true end
    end
    return false
end

function Player:IsAdmin()
    return hasAnyAce(self.source, Config.Permissions.adminAces)
        or IsPlayerAceAllowed(self.source, 'fsx.staff.admin')
        or self:IsSuperAdmin()
end

function Player:IsSuperAdmin()
    return hasAnyAce(self.source, Config.Permissions.superAdminAces)
        or IsPlayerAceAllowed(self.source, 'fsx.staff.superadmin')
        or IsPlayerAceAllowed(self.source, 'fsx.staff.owner')
end

function Player:GetRole()
    if self:IsSuperAdmin() then return 'superadmin' end
    if self:IsAdmin() then return 'admin' end
    return 'player'
end

function Player:Save(force)
    if not force and not self.dirty then return false end
    local pos = self.position or {}
    local elapsed = math.max(0, BS.Util.Now() - (self.lastSavedAt or self.loadedAt))
    local res = BS.DB.Update([[
        UPDATE `bs_character_progression` SET
            `class` = ?, `level` = ?, `xp` = ?, `skill_points` = ?,
            `hud_settings` = ?, `appearance` = ?, `metadata` = ?,
            `pos_x` = ?, `pos_y` = ?, `pos_z` = ?, `heading` = ?,
            `playtime` = `playtime` + ?
        WHERE `bs_char_id` = ?
    ]], {
        self.classId, self.level, self.xp, self.skillPoints,
        self.hudSettings and BS.Util.Encode(self.hudSettings) or nil,
        BS.Util.Encode(self.appearance),
        BS.Util.Encode(self.metadata),
        pos.x, pos.y, pos.z, pos.h,
        elapsed,
        self.charId,
    })
    if res == nil then return false end
    self.playtime = (self.playtime or 0) + elapsed
    self.lastSavedAt = BS.Util.Now()
    self.dirty = false
    BS.Emit('player:saved', self)
    return true
end

function BS.UnloadPlayer(src, reason)
    local player = BS.Players[tonumber(src)]
    if not player then return end
    player:Save(true)
    BS.Emit('player:unloaded', player, reason)
    TriggerClientEvent(BS.Events.PlayerUnloaded, player.source, reason)
    BS.Players[tonumber(src)] = nil
    BS.Log.info('player', ('unloaded %s (%s)'):format(player.name, tostring(reason)))
end

-- Wire FSX lifecycle events -> BS19 lifecycle hooks
local pendingLoads = {}

local function isPlayerChoosing(src)
    local ok, state = pcall(function()
        local p = Player(src)
        return p and p.state and p.state['fsx:choosing'] == true
    end)
    return ok and state == true
end

local function finalizePlayerLoad(src, actor, opts)
    src = tonumber(src)
    opts = opts or {}
    if not src or not actor then return end

    local existing = BS.Players[src]
    if existing and existing.actor and existing.actor.sessionId == actor.sessionId then
        if opts.isNew or (opts.elapsedSec and opts.elapsedSec > 1) then
            BS.Needs.CompensateCreatorTime(existing, opts.elapsedSec or 0, opts.isNew == true)
            existing.needs = readNeedsFromFsx(actor)
            TriggerClientEvent(BS.Events.PlayerNeeds, src, existing.needs)
        end
        return
    end

    local p = BS.CreatePlayerFromFsx(src, actor)
    if not p then return end

    if opts.isNew or (opts.elapsedSec and opts.elapsedSec > 1) then
        BS.Needs.CompensateCreatorTime(p, opts.elapsedSec or 0, opts.isNew == true)
        if not opts.isNew then
            p.needs = readNeedsFromFsx(actor)
        end
    end

    -- Grant BS19 starter survival items once into native bs_inventory for newly created characters.
    if opts.isNew and not p:GetMeta('starterItemsGranted') and GetResourceState('bs_inventory') == 'started' then
        CreateThread(function()
            Wait(1000)
            if not BS.Players[src] or p:GetMeta('starterItemsGranted') then return end
            pcall(function()
                exports.bs_inventory:GiveItem(src, 'bandage', 2)
                exports.bs_inventory:GiveItem(src, 'water_bottle', 1)
                exports.bs_inventory:GiveItem(src, 'canned_food', 1)
            end)
            p:SetMeta('starterItemsGranted', true)
            p:Save(true)
        end)
    end

    TriggerEvent('bs_guard:allow', src, 'teleport', 20000)
    TriggerClientEvent(BS.Events.PlayerLoaded, src, {
        charId = p.charId, fsxCharId = p.fsxCharId, name = p.name,
        firstName = p.firstName, lastName = p.lastName, gender = p.gender,
        classId = p.classId, class = { id = p.classId, label = p.class.label, stats = p.class.stats },
        level = p.level, xp = p.xp, xpToNext = p:GetXPToNext(), skillPoints = p.skillPoints,
        accounts = p.accounts, needs = p.needs, hudSettings = p.hudSettings,
        metadata = p.metadata, position = p.position,
    })
    BS.Emit('player:loaded', p)
    BS.Emit('player:spawned', p)
    BS.Ready = true
end

FSX.on('player.loaded', function(e)
    local src = e and tonumber(e.source)
    local actor = e and e.actor
    if not src or not actor then return end
    if isPlayerChoosing(src) then
        pendingLoads[src] = { actor = actor, enteredAt = os.time() }
        return
    end
    CreateThread(function()
        finalizePlayerLoad(src, actor, { isNew = false, elapsedSec = 0 })
    end)
end)

AddEventHandler('fsx_characters:selected', function(src, character, _place)
    src = tonumber(src)
    if not src then return end
    local pending = pendingLoads[src]
    pendingLoads[src] = nil
    local actor = (pending and pending.actor) or (FSX and FSX.actor and FSX.actor(src))
    if not actor then return end
    local isNew = type(character) == 'table' and character.isNew == true
    local elapsedSec = pending and math.max(0, os.time() - (pending.enteredAt or os.time())) or 0
    CreateThread(function()
        finalizePlayerLoad(src, actor, { isNew = isNew, elapsedSec = elapsedSec })
    end)
end)

FSX.on('player.changed', function(e)
    local actor = e and e.actor
    local fields = e and e.fields or {}
    if not actor then return end
    for _, p in pairs(BS.Players) do
        if p.actor and p.actor.sessionId == actor.sessionId then
            for _, f in ipairs(fields) do
                if f == 'accounts' or f == 'balance' then
                    p.accounts = readAccountsFromFsx(actor)
                    p:Replicate('accounts', p.accounts)
                elseif f == 'status' then
                    p.needs = readNeedsFromFsx(actor)
                    TriggerClientEvent(BS.Events.PlayerNeeds, p.source, p.needs)
                end
            end
            break
        end
    end
end)

FSX.on('player.closed', function(e)
    if not e or not e.source then return end
    pendingLoads[tonumber(e.source)] = nil
    CreateThread(function()
        BS.UnloadPlayer(e.source, e.reason or 'fsx_closed')
    end)
end)

AddEventHandler('playerDropped', function()
    pendingLoads[tonumber(source)] = nil
end)

CreateThread(function()
    Wait(500)
    BS.Ready = true
    BS.Emit('core:ready')
end)
