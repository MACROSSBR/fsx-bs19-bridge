-- SPDX-License-Identifier: Apache-2.0
-- Drop-in BS.DB layer backed by fsx_oxmysql_sqlite (provide 'oxmysql').

BS.DB = BS.DB or {}
local DB = BS.DB

local function call(method, sql, params)
    if GetResourceState('oxmysql') ~= 'started' then
        BS.Log.error('db', 'oxmysql (fsx_oxmysql_sqlite) is not started')
        return nil, 'oxmysql_unavailable'
    end
    local started = GetGameTimer()
    local ok, result = pcall(function()
        return exports.oxmysql[method](exports.oxmysql, sql, params or {})
    end)
    local took = GetGameTimer() - started
    if not ok then
        BS.Log.error('db', ('query failed (%s): %s'):format(method, tostring(result)))
        return nil, result
    end
    if took >= (Config.Database and Config.Database.slowQueryMs or 250) then
        BS.Log.warn('db', ('slow query %dms: %s'):format(took, tostring(sql):sub(1, 160)))
    end
    return result
end

function DB.Query(sql, params)   return call('query_async', sql, params) end
function DB.Single(sql, params)  return call('single_async', sql, params) end
function DB.Scalar(sql, params)  return call('scalar_async', sql, params) end
function DB.Insert(sql, params)  return call('insert_async', sql, params) end
function DB.Update(sql, params)  return call('update_async', sql, params) end
function DB.Prepare(sql, sets)   return call('prepare_async', sql, sets) end
function DB.Transaction(queries) return call('transaction_async', queries) end
function DB.Ping()
    local value = DB.Scalar('SELECT 1')
    return value ~= nil
end

function DB.Execute(rawSql)
    local statements = {}
    for statement in (rawSql .. '\n'):gmatch('(.-);%s*\n') do
        local trimmed = statement:gsub('^%s+', ''):gsub('%s+$', '')
        local meaningful = trimmed:gsub('%-%-[^\n]*', ''):gsub('%s+', '')
        if meaningful ~= '' then statements[#statements + 1] = trimmed end
    end
    for _, statement in ipairs(statements) do
        local _, err = DB.Query(statement)
        if err then return false, err end
    end
    return true, #statements
end

-- Fire-and-forget telemetry events preserved from upstream bs_core
AddEventHandler('bs:db:insert', function(sql, params)
    if type(sql) ~= 'string' then return end
    CreateThread(function()
        local _, err = DB.Insert(sql, params or {})
        if err then BS.Log.warn('db', ('telemetry insert failed: %s'):format(tostring(err))) end
    end)
end)

AddEventHandler('bs:db:update', function(sql, params)
    if type(sql) ~= 'string' then return end
    CreateThread(function()
        local _, err = DB.Update(sql, params or {})
        if err then BS.Log.warn('db', ('telemetry update failed: %s'):format(tostring(err))) end
    end)
end)
