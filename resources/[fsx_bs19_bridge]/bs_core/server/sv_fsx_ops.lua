-- SPDX-License-Identifier: Apache-2.0
-- Durable FSX operation helper: creates operation IDs, retries transient
-- backoff errors with the SAME ID, and settles OUTCOME_UNKNOWN via resolve.

BS.FsxOps = BS.FsxOps or {}
local Ops = BS.FsxOps

function Ops.RunDurable(actor, callFn, maxRetries)
    if not actor then
        return nil, { code = 'NOT_READY', message = 'No FSX actor handle' }
    end
    local opId, idErr = FSX.operation.new(actor)
    if not opId then return nil, idErr end

    local attempts = math.max(1, maxRetries or 2)
    for attempt = 1, attempts do
        local receipt, err = callFn(opId)
        if receipt then
            return receipt, nil
        end
        if not err then
            return nil, { code = 'UNAVAILABLE', message = 'Unknown FSX error' }
        end
        if err.code == 'OUTCOME_UNKNOWN' then
            local resolved, rErr = FSX.operation.resolve(actor, opId)
            if resolved then return resolved, nil end
            return nil, rErr or err
        end
        if err.retry == 'backoff' and attempt < attempts then
            Wait(math.min(1000, (err.retryAfterMs or 100) * attempt))
        else
            return nil, err
        end
    end
    return nil, { code = 'UNAVAILABLE', message = 'Exceeded durable retries' }
end

function Ops.IsCommitted(receipt)
    return type(receipt) == 'table' and receipt.status == 'committed'
end

function Ops.SanitizeReason(reason, fallback)
    local r = tostring(reason or fallback or 'bs19_bridge'):lower()
    r = r:gsub('[^a-z0-9._-]', '_'):sub(1, 48)
    if r == '' then return fallback or 'bs19_bridge' end
    return r
end
