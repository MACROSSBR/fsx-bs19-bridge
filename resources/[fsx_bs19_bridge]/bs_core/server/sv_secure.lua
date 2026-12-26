-- SPDX-License-Identifier: Apache-2.0
-- SecureEvent context & ring-buffer monitor compatible with BS19 BSB.SecureEvent.

BS.Secure = BS.Secure or {}
local S = BS.Secure
local buffer = {}

local function isDead(src)
    local st = Player(src).state
    return st.bsDead == true or (st.bsDowned ~= nil and st.bsDowned ~= false)
end
S.IsDead = isDead

function S.HasPermission(player, permission)
    if type(permission) == 'table' then
        for _, one in ipairs(permission) do
            if S.HasPermission(player, one) then return true end
        end
        return false
    end
    if permission == 'admin' then return player:IsAdmin() end
    if permission == 'superadmin' then return player:IsSuperAdmin() end
    if type(permission) == 'string' then return IsPlayerAceAllowed(player.source, permission) end
    return false
end

function S.Context(src, permission)
    src = tonumber(src)
    local player = src and BS.Players[src]
    if not player then return { loaded = false, dead = false, allowed = false } end
    return {
        loaded  = true,
        dead    = isDead(src),
        allowed = permission == nil or S.HasPermission(player, permission),
        player  = player,
    }
end

function S.Record(event, resource, src, kind, reason, ms)
    buffer[#buffer + 1] = { event = event, resource = resource, src = src, kind = kind, reason = reason, ms = ms or 0, at = os.time() }
    if #buffer > 500 then table.remove(buffer, 1) end
end
