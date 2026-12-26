-- SPDX-License-Identifier: Apache-2.0
-- Money bridge: zero dual-write. All cash/bank mutations execute durably via
-- FSX.money.pay / FSX.money.charge using FSX.operation.new().

BS.Economy = BS.Economy or {}
local Economy = BS.Economy

local function normAccount(account)
    return (account == 'bank') and 'bank' or 'cash'
end

function Economy.AddMoney(player, account, amount, reason)
    account = normAccount(account)
    amount = math.floor(tonumber(amount) or 0)
    if not player or not player.actor or amount <= 0 then return false end

    local amtStr = BSBridgeMoneyToFsx(amount)
    local cleanReason = BS.FsxOps.SanitizeReason(reason, 'bs19_add_money')
    local receipt, err = BS.FsxOps.RunDurable(player.actor, function(opId)
        return FSX.money.pay(player.actor, {
            kind = account,
            amount = amtStr,
            reason = cleanReason,
        }, opId)
    end)

    if not BS.FsxOps.IsCommitted(receipt) then
        BS.Log.warn('economy', ('AddMoney declined (%s %s): %s'):format(
            account, amtStr, tostring((receipt and receipt.reason) or (err and err.code) or 'unknown')))
        return false
    end

    player.accounts[account] = (player.accounts[account] or 0) + amount
    player:Replicate('accounts', player.accounts)
    TriggerClientEvent(BS.Events.PlayerMoney, player.source, account, player.accounts[account], amount)
    BS.Emit('player:money', player, account, amount, cleanReason)
    return true
end

function Economy.RemoveMoney(player, account, amount, reason)
    account = normAccount(account)
    amount = math.floor(tonumber(amount) or 0)
    if not player or not player.actor or amount <= 0 then return false end

    local amtStr = BSBridgeMoneyToFsx(amount)
    local cleanReason = BS.FsxOps.SanitizeReason(reason, 'bs19_remove_money')
    local receipt, err = BS.FsxOps.RunDurable(player.actor, function(opId)
        return FSX.money.charge(player.actor, {
            kind = account,
            amount = amtStr,
            reason = cleanReason,
        }, opId)
    end)

    if not BS.FsxOps.IsCommitted(receipt) then
        BS.Log.warn('economy', ('RemoveMoney declined (%s %s): %s'):format(
            account, amtStr, tostring((receipt and receipt.reason) or (err and err.code) or 'unknown')))
        return false
    end

    player.accounts[account] = math.max(0, (player.accounts[account] or 0) - amount)
    player:Replicate('accounts', player.accounts)
    TriggerClientEvent(BS.Events.PlayerMoney, player.source, account, player.accounts[account], -amount)
    BS.Emit('player:money', player, account, -amount, cleanReason)
    return true
end

function Economy.SetMoney(player, account, targetAmount, reason)
    account = normAccount(account)
    targetAmount = math.max(0, math.floor(tonumber(targetAmount) or 0))
    if not player then return false end
    local current = player:GetMoney(account)
    local delta = targetAmount - current
    if delta == 0 then return true end
    if delta > 0 then return Economy.AddMoney(player, account, delta, reason or 'bs19_set_money') end
    return Economy.RemoveMoney(player, account, -delta, reason or 'bs19_set_money')
end

-- No-op append helper kept for signature parity; FSX ledger is the audit trail.
function BS.LogTransaction() end
