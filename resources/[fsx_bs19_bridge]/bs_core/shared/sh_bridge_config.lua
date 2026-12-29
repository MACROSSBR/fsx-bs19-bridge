-- SPDX-License-Identifier: Apache-2.0
-- Bridge configuration for running BS19 on top of FSX Framework (100% SQLite).

Config = Config or {}

Config.Bridge = {
    -- Matches [economy].minor_digits in fsx-server/fsx.toml (0 -> scale 1, 2 -> scale 100).
    moneyScale = tonumber(GetConvar('fsx_bs19_money_scale', '1')) or 1,
    -- FSX status values are stored in thousandths (1.0 point = 1000 milli-units).
    statusScale = 1000,
    -- Default routing bucket for survival world.
    defaultBucket = 0,
    -- Maximum JSON size allowed in FSX item_instances metadata.
    maxItemMetadataBytes = 1024,
    -- Native bs_ui handles bs:ui:notify directly with BS19 styling and audio (no duplicate fsx_lib toasts).
    useFsxLibNotify = false,
    -- Data namespace used by BS19 metadata keys on FSX character_data.
    metaNamespace = 'bs_core',
}

-- Helper to convert integer BS19 money -> canonical FSX minor-unit string.
function BSBridgeMoneyToFsx(amount)
    local scale = (Config.Bridge and Config.Bridge.moneyScale) or 1
    local minor = math.floor((tonumber(amount) or 0) * scale + 0.5)
    if minor < 0 then minor = 0 end
    return string.format('%.0f', minor)
end

-- Helper to convert FSX minor-unit decimal string -> BS19 integer money.
function BSBridgeMoneyFromFsx(str)
    local scale = (Config.Bridge and Config.Bridge.moneyScale) or 1
    local n = tonumber(str) or 0
    if scale <= 1 then return math.floor(n) end
    return math.floor(n / scale)
end
