-- Daylight Shift Count: a number on each druid form's stance button saying how
-- many times your mana lets you shift into that form (mana / the form's cost).
--
-- Mana is a secret value in combat on this client, so it can't be divided there.
-- Out of combat the count is plain maths. In combat the client works it out
-- itself: UnitPowerPercent runs the mana fraction through a stepped curve whose
-- steps sit at 1x, 2x, 3x... the form's cost, and the (secret) result goes
-- straight to SetText / SetAlpha, which accept secrets.

local NAME = "DaylightShiftCount"

local API = DaylightUI and DaylightUI.API
if not API or API.major ~= 1 then return end

local MANA = (Enum and Enum.PowerType and Enum.PowerType.Mana) or 0
local CAP = 9            -- with "Cap at 9+" on, 10 and up reads 9+
local MAX_BUTTONS = 10

local DEFAULTS = {
    enabled = true,
    capStyle = "super",      -- 10 or more: "super" (9 and a small raised +), "inline" (9+), "hide", "full"
    onlyLow = false,         -- only show a form's number once it's down to lowAt shifts or fewer
    lowAt = 3,
    forms = { bear = true, aquatic = true, cat = true, travel = true, moonkin = true },
    dimUnusable = true,
    dimAlpha = 35,           -- % opacity of a form's number while you can't use the form
    font = "general",
    size = 20,
    outline = "OUTLINE",
    shadow = true,
    position = "CENTER",
    offsetX = 0,
    offsetY = 0,
    colorMode = "class",
    color = { 1, 1, 1 },
    warn = true,
    zeroColor = { 1, 0.25, 0.25 },
    oneColor = { 1, 0.82, 0.2 },
}

---------------------------------------------------------------------------
-- Settings and small helpers
---------------------------------------------------------------------------

local function isSecret(v) return issecretvalue ~= nil and issecretvalue(v) end
local function plain(v)
    if isSecret(v) or type(v) ~= "number" then return nil end
    return v
end

local function get(key)
    local v = API.GetSetting(NAME, key)
    if v == nil then return DEFAULTS[key] end
    return v
end

local function rgb(c, fallback)
    if type(c) ~= "table" then c = fallback end
    return c[1] or c.r or 1, c[2] or c.g or 1, c[3] or c.b or 1
end

local function mainColor()
    local mode = get("colorMode")
    if mode == "accent" then return API.Accent() end
    if mode == "class" then return API.ClassColor("DRUID") end
    return rgb(get("color"), DEFAULTS.color)
end

local function isDruid()
    local _, class = UnitClass("player")
    return not isSecret(class) and class == "DRUID"
end

-- Each form's spell -> its key in the "forms" settings. Forms not listed always show.
local FORM_KEYS = {
    [5487] = "bear", [9634] = "bear",   -- Bear Form, Dire Bear Form
    [1066] = "aquatic",
    [768] = "cat",
    [783] = "travel",
    [24858] = "moonkin",
}

local function formOn(spellID)
    local key = FORM_KEYS[spellID]
    if not key then return true end
    local v = API.GetSetting(NAME, "forms." .. key)
    return v ~= false
end

---------------------------------------------------------------------------
-- Form costs (read when plain, kept while they're unreadable in combat)
---------------------------------------------------------------------------

local costs = {}   -- spellID -> mana cost

local function readCost(spellID)
    if C_Spell and C_Spell.GetSpellPowerCost then
        local ok, list = pcall(C_Spell.GetSpellPowerCost, spellID)
        if ok and not isSecret(list) and type(list) == "table" then
            local found = 0
            for _, c in ipairs(list) do
                if plain(c.type) == MANA then
                    found = plain(c.cost)   -- nil when secret: keep the old value
                    break
                end
            end
            if found ~= nil then costs[spellID] = found end
        end
    end
    return costs[spellID]
end

---------------------------------------------------------------------------
-- Curves for the in-combat count (one set per cost, max mana and cap)
---------------------------------------------------------------------------

local curveSets = {}

local function stepCurve(points)
    local ok, c = pcall(C_CurveUtil.CreateCurve)
    if not ok or not c then return nil end
    if Enum.LuaCurveType and c.SetType then pcall(c.SetType, c, Enum.LuaCurveType.Step) end
    for _, p in ipairs(points) do c:AddPoint(p[1], p[2]) end
    return c
end

local function curvesFor(cost, max, style, lowAt)
    local key = cost .. ":" .. max .. ":" .. style .. ":" .. tostring(lowAt)
    if curveSets[key] ~= nil then return curveSets[key] or nil end
    curveSets[key] = false
    if not (C_CurveUtil and C_CurveUtil.CreateCurve and UnitPowerPercent) then return nil end

    -- Mana is a whole number, so "mana >= k * cost" is "fraction > (k * cost - 0.5) / max".
    local function at(k) return (k * cost - 0.5) / max end

    local count = { { 0, 0 } }
    for k = 1, math.floor(max / cost) do
        count[#count + 1] = { at(k), style ~= "full" and math.min(k, CAP) or k }
    end
    local set = {
        count = stepCurve(count),
        zero = stepCurve({ { 0, 1 }, { at(1), 0 } }),
        one = stepCurve({ { 0, 0 }, { at(1), 1 }, { at(2), 0 } }),
        plus = stepCurve({ { 0, 0 }, { at(CAP + 1), 1 } }),
    }
    if style == "hide" then
        -- Plenty of mana: the number fades out from 10 shifts up.
        set.many = stepCurve({ { 0, 0 }, { at(2), 1 }, { at(CAP + 1), 0 } })
        set.manyAll = stepCurve({ { 0, 1 }, { at(CAP + 1), 0 } })
    else
        set.many = stepCurve({ { 0, 0 }, { at(2), 1 } })
    end
    for _, c in pairs({ "count", "zero", "one", "many", "plus" }) do
        if not set[c] then return nil end
    end
    if style == "hide" and not set.manyAll then return nil end
    if lowAt then
        -- "Only show when low": shown up to lowAt shifts, gone above.
        set.low = stepCurve({ { 0, 1 }, { at(lowAt + 1), 0 } })
        if not set.low then return nil end
    end
    curveSets[key] = set
    return set
end

-- Hands a curve's (maybe secret) result to a setter without ever testing it.
local function feed(curve, fn, obj, fmt)
    local ok, v = pcall(UnitPowerPercent, "player", MANA, false, curve)
    if not ok then return false end
    if fmt then
        return (pcall(fn, obj, fmt, v))
    end
    return (pcall(fn, obj, v))
end

---------------------------------------------------------------------------
-- The numbers
---------------------------------------------------------------------------

local bar          -- Daylight UI's stance bar holder
local layer        -- API.Attach(bar): our plain frame above it
local widgets = {} -- button index -> { frame, layers = { zero, one, many }, plus }
local lastMax      -- the last plain max mana

local function anchorText(fs, w)
    fs:ClearAllPoints()
    local pos, x, y = get("position"), get("offsetX") or 0, get("offsetY") or 0
    if pos == "ABOVE" then
        fs:SetPoint("BOTTOM", w, "TOP", x, y + 1)
    elseif pos == "BELOW" then
        fs:SetPoint("TOP", w, "BOTTOM", x, y - 1)
    else
        local ix = pos:find("LEFT") and 2 or pos:find("RIGHT") and -2 or 0
        local iy = pos:find("TOP") and -2 or pos:find("BOTTOM") and 2 or 0
        fs:SetPoint(pos, w, pos, x + ix, y + iy)
    end
end

local function styleWidget(w)
    local file = API.FontFile(get("font")) or API.Font()
    local size = get("size") or DEFAULTS.size
    local outline = get("outline")
    if outline == "NONE" then outline = "" end
    local shadow = get("shadow") and 1 or 0

    local r, g, b = mainColor()
    local colors = {
        zero = { rgb(get("zeroColor"), DEFAULTS.zeroColor) },
        one = { rgb(get("oneColor"), DEFAULTS.oneColor) },
        many = { r, g, b },
    }
    for key, fs in pairs(w.layers) do
        if not fs:SetFont(file, size, outline) then fs:SetFont(STANDARD_TEXT_FONT, size, outline) end
        fs:SetShadowOffset(1, -1)
        fs:SetShadowColor(0, 0, 0, shadow)
        fs:SetTextColor(unpack(colors[key]))
        anchorText(fs, w.frame)
    end
    local super = get("capStyle") ~= "inline"
    local plusSize = math.max(6, math.floor(size * (super and 0.55 or 0.7)))
    if not w.plus:SetFont(file, plusSize, outline) then w.plus:SetFont(STANDARD_TEXT_FONT, plusSize, outline) end
    w.plus:SetShadowOffset(1, -1)
    w.plus:SetShadowColor(0, 0, 0, shadow)
    w.plus:SetTextColor(r, g, b)
    w.plus:ClearAllPoints()
    if super then
        w.plus:SetPoint("TOPLEFT", w.layers.many, "TOPRIGHT", 0, 0)   -- raised, like an exponent
    else
        w.plus:SetPoint("LEFT", w.layers.many, "RIGHT", 0, 0)
    end
end

local function widget(i)
    local w = widgets[i]
    if w then return w end
    local f = CreateFrame("Frame", nil, layer)
    -- Two frames, so two fades stack: frame = dimmed when the form is unusable,
    -- show = hidden by "Only show when low" (which may come from a secret curve).
    local show = CreateFrame("Frame", nil, f)
    show:SetAllPoints(f)
    w = { frame = f, show = show, layers = {} }
    -- Each font string starts with the game's font, so it can never be without one.
    for _, key in ipairs({ "zero", "one", "many" }) do
        w.layers[key] = show:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    end
    w.plus = show:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    widgets[i] = w
    styleWidget(w)
    w.plus:SetText("+")
    return w
end

-- Out of combat: plain maths.
local function paintPlain(w, n)
    local style, warn = get("capStyle"), get("warn")
    local over = n > CAP
    local txt = tostring((style ~= "full" and over) and CAP or n)
    for _, fs in pairs(w.layers) do fs:SetText(txt) end
    w.layers.zero:SetAlpha((warn and n == 0) and 1 or 0)
    w.layers.one:SetAlpha((warn and n == 1) and 1 or 0)
    w.layers.many:SetAlpha(((not warn or n >= 2) and not (style == "hide" and over)) and 1 or 0)
    w.plus:SetAlpha(((style == "super" or style == "inline") and over) and 1 or 0)
    w.show:SetAlpha((get("onlyLow") and n > (get("lowAt") or 3)) and 0 or 1)
end

-- In combat: the client counts, through the curves.
local function paintSecret(w, set)
    for _, fs in pairs(w.layers) do feed(set.count, fs.SetFormattedText, fs, "%.0f") end
    if get("warn") then
        feed(set.zero, w.layers.zero.SetAlpha, w.layers.zero)
        feed(set.one, w.layers.one.SetAlpha, w.layers.one)
        feed(set.many, w.layers.many.SetAlpha, w.layers.many)
    else
        w.layers.zero:SetAlpha(0)
        w.layers.one:SetAlpha(0)
        if set.manyAll then
            feed(set.manyAll, w.layers.many.SetAlpha, w.layers.many)
        else
            w.layers.many:SetAlpha(1)
        end
    end
    local style = get("capStyle")
    if style == "super" or style == "inline" then
        feed(set.plus, w.plus.SetAlpha, w.plus)
    else
        w.plus:SetAlpha(0)
    end
    if set.low then
        feed(set.low, w.show.SetAlpha, w.show)
    else
        w.show:SetAlpha(1)
    end
end

local function hideAll()
    for _, w in pairs(widgets) do w.frame:Hide() end
end

local function refresh()
    if not (layer and get("enabled") and isDruid()) then
        hideAll()
        return
    end
    local forms = plain(GetNumShapeshiftForms and GetNumShapeshiftForms()) or 0
    local max = plain(UnitPowerMax("player", MANA))
    if max and max > 0 then lastMax = max end
    local mana = plain(UnitPower("player", MANA))
    local placing = not InCombatLockdown()

    for i = 1, MAX_BUTTONS do
        local btn = _G["StanceButton" .. i]
        local cost, unusable, spellID
        -- Buttons Daylight UI isn't showing are parked elsewhere: skip those.
        if i <= forms and btn and btn:GetParent() == bar then
            local _, _, castable
            _, _, castable, spellID = GetShapeshiftFormInfo(i)
            spellID = plain(spellID)
            cost = spellID and readCost(spellID)
            -- Greyed out on the bar (Aquatic on land, Travel indoors...). A secret reads as usable.
            unusable = not isSecret(castable) and castable == false
        end
        local w = widgets[i]
        if cost and cost > 0 and formOn(spellID) then
            w = widget(i)
            if placing then
                -- Anchors are only set outside combat (the layout can't change in one).
                w.frame:ClearAllPoints()
                w.frame:SetAllPoints(btn)
                -- The game's stance buttons can sit in a higher strata than the bar's
                -- holder; match theirs so the numbers draw on top of the icons.
                w.frame:SetFrameStrata(btn:GetFrameStrata())
                w.frame:SetFrameLevel(btn:GetFrameLevel() + 10)
            end
            w.frame:SetAlpha((unusable and get("dimUnusable")) and (get("dimAlpha") or 35) / 100 or 1)
            w.frame:Show()
            if mana then
                paintPlain(w, math.floor(mana / cost))
            elseif lastMax then
                local set = curvesFor(cost, lastMax, get("capStyle") or "super",
                    get("onlyLow") and (get("lowAt") or 3) or nil)
                if set then paintSecret(w, set) end
            end
        elseif w then
            w.frame:Hide()
        end
    end
end

local function restyle()
    for _, w in pairs(widgets) do styleWidget(w) end
    refresh()
end

---------------------------------------------------------------------------
-- Hooking up to Daylight UI and the game
---------------------------------------------------------------------------

local function useBar(frame)
    bar = frame
    layer = API.Attach(frame)
    refresh()
end

local events = CreateFrame("Frame")
events:RegisterUnitEvent("UNIT_POWER_FREQUENT", "player")
events:RegisterUnitEvent("UNIT_MAXPOWER", "player")
for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED", "PLAYER_LEVEL_UP",
    "SPELLS_CHANGED", "UPDATE_SHAPESHIFT_FORM", "UPDATE_SHAPESHIFT_FORMS",
    "UPDATE_SHAPESHIFT_USABLE", "SPELL_UPDATE_USABLE" }) do
    events:RegisterEvent(e)
end
events:SetScript("OnEvent", function(_, event, _, token)
    if event == "UNIT_POWER_FREQUENT" and not isSecret(token) and token ~= "MANA" then return end
    refresh()
end)

API.On("FrameMade", function(kind, frame, unit, isPreview)
    if kind == "actionbar" and unit == "stance" and not isPreview then useBar(frame) end
end, NAME)
API.On("FrameStyled", function(kind, _, unit, isPreview)
    if kind == "actionbar" and unit == "stance" and not isPreview then refresh() end
end, NAME)
API.On("SettingChanged", function(scope)
    if scope == NAME then restyle() end
end, NAME)
API.On("StyleChanged", restyle, NAME)
API.On("Login", refresh, NAME)

-- /shiftcount: prints what the addon sees, for troubleshooting.
SLASH_DAYLIGHTSHIFTCOUNT1 = "/shiftcount"
SlashCmdList.DAYLIGHTSHIFTCOUNT = function()
    local function p(...) print("|cffff7d0aShiftCount|r", ...) end
    local ok, err = pcall(refresh)
    if not ok then p("refresh error:", tostring(err)) end
    p("enabled:", tostring(get("enabled")), "druid:", tostring(isDruid()),
      "bar:", tostring(bar ~= nil), "layer:", tostring(layer ~= nil),
      "barShown:", tostring(bar and bar:IsVisible()))
    p("forms:", tostring(GetNumShapeshiftForms()), "mana:", tostring(plain(UnitPower("player", MANA))),
      "max:", tostring(plain(UnitPowerMax("player", MANA))), "font:", tostring(API.FontFile(get("font"))))
    for i = 1, (plain(GetNumShapeshiftForms()) or 0) do
        local btn = _G["StanceButton" .. i]
        local spellID = plain(select(4, GetShapeshiftFormInfo(i)))
        local raw = "?"
        if spellID and C_Spell and C_Spell.GetSpellPowerCost then
            local list = C_Spell.GetSpellPowerCost(spellID)
            if type(list) == "table" then
                local parts = {}
                for _, c in ipairs(list) do
                    parts[#parts + 1] = tostring(c.type) .. "=" .. tostring(c.cost) .. "/" .. tostring(c.costPercent)
                end
                raw = #parts > 0 and table.concat(parts, ",") or "empty"
            else
                raw = type(list)
            end
        end
        local w = widgets[i]
        p(i, "spell:", tostring(spellID), "cost:", tostring(costs[spellID or 0]), "raw:", raw,
          "onBar:", tostring(btn and btn:GetParent() == bar),
          "btn:", btn and (btn:GetFrameStrata() .. "/" .. btn:GetFrameLevel()) or "none",
          "num:", w and (tostring(w.frame:IsVisible()) .. " '" .. tostring(w.layers.many:GetText()) .. "' a="
              .. tostring(w.layers.many:GetAlpha()) .. " " .. w.frame:GetFrameStrata() .. "/" .. w.frame:GetFrameLevel())
              or "none")
    end
end

---------------------------------------------------------------------------
-- Plugin registration and the options page (/dui > Plugins > Shift Count)
---------------------------------------------------------------------------

local function notWarn(get_) return not get_("warn") end

DaylightUI:RegisterPlugin(NAME, {
    needs = { 1, 23 },
    color = "ff7d0a",
    short = "Shifts",
    blurb = "How many times your mana lets you shift into each form.",
})

DaylightUI:RegisterModule(NAME, {
    plugin = NAME,
    label = "Shift Count",
    defaults = DEFAULTS,
    options = { pages = {
        { id = "main", label = "Shift Count",
          desc = "A number on each form's stance button: how many times your mana lets you shift into it.",
          groups = {
            { label = "General", items = {
                { type = "toggle", key = "enabled", label = "Show shift counts",
                  desc = "The numbers on the stance bar. Druids only." },
                { type = "dropdown", key = "capStyle", label = "10 or more shifts",
                  desc = "How the number reads when your mana covers 10 or more shifts.",
                  values = { super = "9 with a small raised +", inline = "9+", hide = "Hide the number",
                             full = "Full number" },
                  order = { "super", "inline", "hide", "full" } },
                { type = "toggle", key = "onlyLow", label = "Only show when low",
                  desc = "Hides a form's number until your mana covers only a few more shifts into it." },
                { type = "slider", key = "lowAt", label = "Show at or below", min = 1, max = 9, step = 1,
                  disabled = function(g) return not g("onlyLow") end },
                { type = "toggle", key = "dimUnusable", label = "Dim forms you can't use",
                  desc = "Fades the number on a form the game has greyed out, like Aquatic Form on land." },
                { type = "slider", key = "dimAlpha", label = "Dimmed opacity", min = 0, max = 100, step = 5,
                  unit = "%", disabled = function(g) return not g("dimUnusable") end },
            } },
            { label = "Forms", items = {
                { type = "text", label = "Which forms get a number." },
                { type = "toggle", key = "forms.bear", label = "Bear Form" },
                { type = "toggle", key = "forms.cat", label = "Cat Form" },
                { type = "toggle", key = "forms.travel", label = "Travel Form" },
                { type = "toggle", key = "forms.aquatic", label = "Aquatic Form" },
                { type = "toggle", key = "forms.moonkin", label = "Moonkin Form" },
            } },
            { label = "Text", items = {
                API.FontRow("font", "Font", "The font of the numbers."),
                { type = "slider", key = "size", label = "Size", min = 8, max = 40, step = 1, unit = "px" },
                { type = "dropdown", key = "outline", label = "Outline",
                  values = { NONE = "None", OUTLINE = "Thin", THICKOUTLINE = "Thick" },
                  order = { "NONE", "OUTLINE", "THICKOUTLINE" } },
                { type = "toggle", key = "shadow", label = "Shadow" },
            } },
            { label = "Position", items = {
                { type = "dropdown", key = "position", label = "Position",
                  desc = "Where on the button the number sits.",
                  values = { CENTER = "Centre", TOP = "Top", BOTTOM = "Bottom",
                             TOPLEFT = "Top left", TOPRIGHT = "Top right",
                             BOTTOMLEFT = "Bottom left", BOTTOMRIGHT = "Bottom right",
                             ABOVE = "Above the button", BELOW = "Below the button" },
                  order = { "CENTER", "TOP", "BOTTOM", "TOPLEFT", "TOPRIGHT",
                            "BOTTOMLEFT", "BOTTOMRIGHT", "ABOVE", "BELOW" } },
                { type = "slider", key = "offsetX", label = "Nudge sideways", min = -30, max = 30, step = 1, unit = "px" },
                { type = "slider", key = "offsetY", label = "Nudge up or down", min = -30, max = 30, step = 1, unit = "px" },
            } },
            { label = "Colors", items = {
                { type = "dropdown", key = "colorMode", label = "Number color",
                  values = { class = "Class color", accent = "Daylight accent", custom = "Custom" },
                  order = { "class", "accent", "custom" } },
                { type = "color", key = "color", label = "Custom color",
                  hidden = function(g) return g("colorMode") ~= "custom" end },
                { type = "toggle", key = "warn", label = "Warn when low",
                  desc = "Its own color at 0 shifts left and at 1." },
                { type = "color", key = "zeroColor", label = "No shifts left", disabled = notWarn },
                { type = "color", key = "oneColor", label = "One shift left", disabled = notWarn },
            } },
          } },
    } },
})
