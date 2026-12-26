-- SPDX-License-Identifier: Apache-2.0
-- Sanitizes BS19 item metadata to obey FSX item_instances rules:
--   * Keys: 1-32 chars of [a-z0-9_]
--   * Values: string, non-negative integer, boolean, or 1-level array/object of those
--   * No floats, no negatives, no nulls
--   * Canonical JSON <= 1024 bytes

BSInvMeta = BSInvMeta or {}
local MAX_BYTES = 1024

local function cleanKey(k)
    local s = tostring(k or ''):lower():gsub('[^a-z0-9_]', '_')
    if s == '' then return nil end
    return s:sub(1, 32)
end

local function cleanScalar(v)
    local t = type(v)
    if t == 'boolean' then return v end
    if t == 'string' then return v:sub(1, 256) end
    if t == 'number' then
        if v ~= v or v == math.huge or v == -math.huge then return nil end
        local n = math.floor(v + 0.5)
        if n < 0 then n = 0 end
        return n
    end
    return nil
end

function BSInvMeta.Sanitize(raw)
    if type(raw) ~= 'table' then return {} end
    local out = {}
    for k, v in pairs(raw) do
        local ck = cleanKey(k)
        if ck then
            if type(v) == 'table' then
                local isArr = true
                local maxIdx = 0
                for tk in pairs(v) do
                    if type(tk) ~= 'number' or tk ~= math.floor(tk) or tk < 1 then
                        isArr = false
                        break
                    end
                    if tk > maxIdx then maxIdx = tk end
                end
                if isArr and maxIdx > 0 then
                    local arr = {}
                    for i = 1, math.min(maxIdx, 16) do
                        local sv = cleanScalar(v[i])
                        if sv ~= nil then arr[#arr + 1] = sv end
                    end
                    if #arr > 0 then out[ck] = arr end
                else
                    local inner = {}
                    for ik, iv in pairs(v) do
                        local cik = cleanKey(ik)
                        local sv = cleanScalar(iv)
                        if cik and sv ~= nil then inner[cik] = sv end
                    end
                    if next(inner) then out[ck] = inner end
                end
            else
                local sv = cleanScalar(v)
                if sv ~= nil then out[ck] = sv end
            end
        end
    end

    -- Enforce <= 1024 bytes by dropping longest keys if needed
    local encoded = json.encode(out)
    while #encoded > MAX_BYTES and next(out) do
        local dropKey, dropLen = nil, -1
        for k, v in pairs(out) do
            local l = #json.encode({ [k] = v })
            if l > dropLen then dropKey, dropLen = k, l end
        end
        if not dropKey then break end
        out[dropKey] = nil
        encoded = json.encode(out)
    end
    return out
end
