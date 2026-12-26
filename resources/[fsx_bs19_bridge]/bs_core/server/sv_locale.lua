-- SPDX-License-Identifier: Apache-2.0
-- Locale helper synchronized with FSX ConVar fsx_locale.

BS.Locale = BS.Locale or {}
local defaultLang = GetConvar('fsx_locale', GetConvar('bs_defaultLanguage', 'en'))
if BSLocale and BSLocale.IsValid and not BSLocale.IsValid(defaultLang) then defaultLang = 'en' end
GlobalState.bs_defaultLang = defaultLang

exports('GetLanguage', function(src)
    return (BSLocale and BSLocale.LangOf and BSLocale.LangOf(src)) or GlobalState.bs_defaultLang or 'en'
end)
exports('Tr', function(src, key, vars)
    return (Lp and Lp(src, key, vars)) or key
end)
