-- Kill Team Picker: choose a kill team and, if it has several, a miniature set.
-- The whole set is spawned for Red or Blue at once together with the team's card
-- box, laid out by the box's own "KT table" placement. The scoreboard is told
-- which team each side plays.
--   Miniatures: LIBRARY_URL (index.json, teams/<slug>.json, model-script.lua).
--   Cards: Wen-Qualtu/kt-datacards, the same boxes the Kill Team Spawner uses.
--   Custom teams: custom/index.json of the library, the Kill Team Studio teams that
--   hold the Seal Of Approval, with miniatures if somebody shared a set. Pictures and
--   models are in Steam Cloud.
-- Nothing is downloaded until a player opens the picker. Models are spawned
-- with their script already inside, so this object never writes scripts.
LIBRARY_URL = "https://raw.githubusercontent.com/Journeymagne/tgtv-killteam-library/main/"
local CARDS_URL = "https://raw.githubusercontent.com/Wen-Qualtu/kt-datacards/refs/heads/main/output/team-urls.json"
local LOGO_URL = "https://raw.githubusercontent.com/Wen-Qualtu/kt-datacards/main/layers/integration/%s/artwork/icons/%s-icon-token-transparent.png"
local SCRIPT_MARK = "@KT_MODEL_SCRIPT@"
local INDEX_MAX_AGE = 300 -- s before the lists are read again

-- Miniatures go to the player's Setup Area, outside the strip next to the board
-- where the card box puts the datacards and tokens. `front` is the models'
-- rotation, `out` the direction from the board to the player's edge.
local SIDES = {
    Red = {front = 0, out = 1, box = {-37.5, 2, 24}, boxTurn = 0},
    Blue = {front = 180, out = -1, box = {-37.5, 2, -24}, boxTurn = 180},
}
-- Where a custom team's cards go: the places the card boxes use on this table.
local CARD_SLOTS = {
    Red = {
        strategy_ploys = {{-18.01, 27}, {-13.51, 27}, {-9.01, 27}, {-4.51, 27}},
        firefight_ploys = {{-17.95, 37.58}, {-13.45, 37.58}, {-8.95, 37.59}, {-4.45, 37.58}},
        faction_rules = {{1.27, 37.59}, {5.46, 37.56}, {9.66, 37.56}},
        equipment = {{0.73, 27.08}}, datacards = {{-26.5, 22.21}}, token_guide = {{-29.98, 25.45}},
        token_bag = {{-27.76, 26.15}}, operative_selection = {{-30.27, 22.32}}, dice_team = {{31, 12.25}},
    },
    Blue = {
        strategy_ploys = {{-18, -27}, {-13.23, -27.05}, {-8.73, -27.05}, {-4.23, -27.05}},
        firefight_ploys = {{-17.75, -37.69}, {-13.25, -37.69}, {-8.75, -37.69}, {-4.25, -37.69}},
        faction_rules = {{1.83, -37.63}, {5.61, -37.63}, {9.88, -37.63}},
        equipment = {{1.07, -27.04}}, datacards = {{-26.88, -22.71}}, token_guide = {{-28.41, -27.87}},
        token_bag = {{-26.41, -28.47}}, operative_selection = {{-31.18, -22.63}}, dice_team = {{31, -12.25}},
    },
}
local AREA_X, AREA_Z = {-46, -23}, {29.5, 42.5} -- z is mirrored for Blue
local AREA_WIDTH, AREA_DEPTH = AREA_X[2] - AREA_X[1], AREA_Z[2] - AREA_Z[1]
local PREVIEW_TAG = "KTPickerPreview"
local SCOREBOARD = "339b7f"
local ORANGE, DARK, LIGHT, OFF = "#E95208", "#1D1B1B", "#F0ECE8", "#3A3636"

local index, cards, modelScript, scriptVersion, checkedAt
local teamFiles = {}
local custom, customCheckedAt -- the list of custom teams
local source = "official" -- which list is shown: "official" or "custom"
local customNames = {} -- names of the custom teams spawned on this table, by slug
local screen, color, team = "start", "Red", nil
local session = 0
local spawned = {Red = {}, Blue = {}} -- guids of what the picker spawned for each side
local playing = {} -- the team last spawned for each side
-- What the players chose by hand on the scoreboard: {team = its name, seen = the
-- team the picker found for the side at that moment}.
local named = {Red = {}, Blue = {}}
local cardTeams = {} -- the team of each card seen so far, by guid
local showTeams
local shown, checking -- what the scoreboard was told; a check is already waiting
local armed, armedVersion -- the side whose Clear button was pressed once

local function esc(text)
    return (tostring(text or ""):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end
local function say(player, text, bad)
    if player and player.color then player.broadcast(text, bad and {1, 0.45, 0.3} or {1, 0.75, 0.3}) end
end
local function title(slug)
    if slug:find("^custom%-") then return customNames[slug] or "Custom team" end
    return (slug:gsub("%-", " "):gsub("(%a)(%w*)", function(a, b) return a:upper() .. b end):gsub("^Xv", "XV"))
end
local function decode(text)
    local ok, data = pcall(function() return JSON.decode(text) end)
    return ok and type(data) == "table" and data or nil
end
local function get(url, callback)
    WebRequest.get(url, function(req)
        local code = tonumber(req.response_code) or 0
        local good = not req.is_error and code < 400 and type(req.text) == "string" and req.text ~= ""
        callback(good and req.text or nil)
    end)
end

-- ---------------------------------------------------------------- drawing
local function box(x, y, w, h, attributes, tag, text)
    return string.format('<%s rectAlignment="UpperLeft" offsetXY="%d %d" width="%d" height="%d" %s>%s</%s>',
        tag, x, -y, w, h, attributes, text or "", tag)
end
local function button(id, handler, x, y, w, h, label, fill, ink, size)
    return box(x, y, w, h, string.format('id="%s" onClick="%s" fontSize="%d" fontStyle="Bold" color="%s" textColor="%s" '
        .. 'resizeTextForBestFit="true" resizeTextMinSize="12" resizeTextMaxSize="%d"',
        id, handler, size or 26, fill or OFF, ink or LIGHT, size or 26), "Button", esc(label))
end
local function label(x, y, w, h, text, size, align, ink)
    return box(x, y, w, h, string.format('fontSize="%d" alignment="%s" color="%s" raycastTarget="false" resizeTextForBestFit="true" '
        .. 'resizeTextMinSize="12" resizeTextMaxSize="%d"', size, align or "MiddleLeft", ink or LIGHT, size), "Text", esc(text))
end
-- The team's logo on a dark tile. Clicks go through to the button below it.
local function logo(slug, x, y, w, h)
    local high = h - 8
    local wide = slug:find("^custom%-") and high or math.floor(high * 1.115) -- the pictures are 438 x 393, custom ones square
    return box(x, y, w, h, 'color="' .. DARK .. '" raycastTarget="false"', "Image")
        .. box(x + math.floor((w - wide) / 2), y + 4, wide, high, 'image="logo_' .. slug .. '" raycastTarget="false"', "Image")
end
-- The board stretches its UI, so the panel is scaled back to even proportions.
local PANEL_POSITION, PANEL_SCALE = "-140 0 -60", "1 1.55 1"
local function render(parts)
    self.UI.setXml('<Panel position="' .. PANEL_POSITION .. '" rotation="0 0 -90" scale="' .. PANEL_SCALE
        .. '" width="1700" height="900">' .. table.concat(parts) .. "</Panel>")
end

local function colorButtons(parts, x)
    for i, name in ipairs({"Red", "Blue"}) do
        local fill = color == name and (name == "Red" and "#C22A22" or "#1F6FC4") or OFF
        parts[#parts + 1] = button("color_" .. name, "pickColor", x + (i - 1) * 170, 0, 160, 64, name, fill)
    end
end

local function clearButtons(parts, x, y, w, h)
    armed = nil
    for i, side in ipairs({"Red", "Blue"}) do
        parts[#parts + 1] = button("clear_" .. side, "clearSide", x + (i - 1) * (w + 10), y, w, h, "Clear " .. side,
            side == "Red" and "#7A1E19" or "#174B82")
    end
end

local draw = {}
function draw.start()
    local parts = {button("open", "openPicker", 550, 300, 600, 160, "Choose a kill team", ORANGE, LIGHT, 48)}
    clearButtons(parts, 550, 480, 295, 90)
    render(parts)
end
function draw.busy(text)
    render({label(0, 340, 1700, 160, text or "Loading...", 44, "MiddleCenter")})
end
function draw.teams()
    local isCustom = source == "custom"
    local parts = {
        button("source_official", "pickSource", 0, 0, 170, 64, "Official", isCustom and OFF or ORANGE),
        button("source_custom", "pickSource", 180, 0, 170, 64, "Custom", isCustom and ORANGE or OFF),
        label(365, 0, 375, 64, isCustom and "Custom teams with the Seal of Approval for " .. color .. ". Grey teams have no miniatures."
            or "Choose a kill team for " .. color .. ". Grey teams have cards only.", 24),
    }
    clearButtons(parts, 750, 0, 200, 64)
    colorButtons(parts, 1180)
    parts[#parts + 1] = button("close", "closePicker", 1540, 0, 160, 64, "Close")
    local list = isCustom and custom.teams or index.list
    local columns = 5
    local height = math.min(isCustom and 110 or 74, math.floor(820 / math.max(1, math.ceil(#list / columns))))
    for i, entry in ipairs(list) do
        local column, row = (i - 1) % columns, math.floor((i - 1) / columns)
        local x, y = column * 342, 84 + row * height
        local slug = isCustom and entry.slug or entry
        parts[#parts + 1] = button("team_" .. i, "pickTeam", x, y, 332, height - 8, "", (isCustom and entry.models or not isCustom and index.teams[slug]) and "#A83A06" or OFF)
        if not isCustom or entry.logo then parts[#parts + 1] = logo(slug, x, y, 78, height - 8) end
        parts[#parts + 1] = label(x + 86, y, 240, height - 8, isCustom and entry.name or title(slug), 24, "MiddleCenter")
    end
    render(parts)
end
-- Set lines and the model at the right end of each share one height, in panel units.
local function setLine(i)
    local step = math.min(200, 800 / #team.sets)
    return 100 + (i - 1) * step, step - 15
end
function draw.sets()
    local parts = {logo(team.slug, 0, 0, 78, 64), label(92, 0, 490, 64, title(team.slug) .. ": choose a set for " .. color, 34)}
    clearButtons(parts, 595, 0, 190, 64)
    colorButtons(parts, 1000)
    parts[#parts + 1] = button("back", "back", 1345, 0, 200, 64, "Back to teams")
    for i, entry in ipairs(team.sets) do
        local y, height = setLine(i)
        parts[#parts + 1] = button("set_" .. i, "pickSet", 0, y, 1480, height,
            i .. ".  " .. entry.name .. "  (" .. #entry.models .. " models)", "#A83A06", LIGHT, 36)
    end
    render(parts)
end
local function show(name, text)
    screen = name
    draw[name](text)
end

-- ---------------------------------------------------------------- downloads
local function loadLogos()
    local logos = {}
    for _, slug in ipairs(index and index.list or {}) do logos[#logos + 1] = {name = "logo_" .. slug, url = LOGO_URL:format(slug, slug)} end
    for _, entry in ipairs(custom and custom.teams or {}) do
        if entry.logo then logos[#logos + 1] = {name = "logo_" .. entry.slug, url = entry.logo} end
    end
    self.UI.setCustomAssets(logos)
end
local function loadCustom(done)
    if custom and customCheckedAt and os.time() - customCheckedAt < INDEX_MAX_AGE then return done(true) end
    get(LIBRARY_URL .. "custom/index.json?t=" .. os.time(), function(text)
        local list = text and decode(text)
        if not (list and list.schema == 1 and type(list.teams) == "table") then return done(custom ~= nil) end
        for _, entry in ipairs(list.teams) do entry.slug = "custom-" .. entry.id end
        custom, customCheckedAt = list, os.time()
        loadLogos()
        done(true)
    end)
end
local function loadLists(done)
    if index and checkedAt and os.time() - checkedAt < INDEX_MAX_AGE then return done(true) end
    get(LIBRARY_URL .. "index.json?t=" .. os.time(), function(text)
        local newIndex = text and decode(text)
        get(CARDS_URL .. "?t=" .. os.time(), function(cardText)
            local newCards = cardText and decode(cardText)
            if not (newIndex and newIndex.schema == 1 and type(newIndex.teams) == "table") then newIndex = nil end
            if not newIndex and not newCards and not index then return done(false) end
            index = newIndex or index or {teams = {}}
            cards = newCards or cards or {}
            checkedAt = newIndex and newCards and os.time() or nil
            local seen, list = {}, {}
            for _, source in ipairs({index.teams, cards}) do
                for slug in pairs(source) do
                    if not seen[slug] then seen[slug] = true; list[#list + 1] = slug end
                end
            end
            table.sort(list)
            index.list = list
            loadLogos()
            done(true)
        end)
    end)
end
local function loadScript(done)
    local entry = index.script
    if modelScript and entry and scriptVersion == entry.version then return done(true) end
    if not entry then return done(modelScript ~= nil) end
    get(LIBRARY_URL .. entry.file .. "?v=" .. entry.version, function(text)
        if text and not text:find("setLuaScript", 1, true) then
            modelScript, scriptVersion = JSON.encode(text):match('^%s*"(.*)"%s*$'), entry.version
        end
        done(modelScript ~= nil)
    end)
end
local function loadTeam(slug, done)
    local entry = index.teams[slug]
    if not entry then return done({slug = slug}) end
    local known = teamFiles[slug]
    if known and known.version == entry.version then return done(known) end
    get(LIBRARY_URL .. entry.file .. "?v=" .. entry.version, function(text)
        local data = text and decode(text)
        if not data or type(data.sets) ~= "table" then return done(nil) end
        data.slug, data.version = slug, entry.version
        teamFiles = {[slug] = data} -- one team at a time is enough
        done(data)
    end)
end

-- ---------------------------------------------------------------- previews
local function clearPreviews()
    for _, object in ipairs(getObjectsWithTag(PREVIEW_TAG)) do object.destruct() end
end
-- Places a locked copy without a script; it goes away when the player leaves the
-- list of sets. The pointer shows its name.
local function spawnPreview(model, position, enlarge, name)
    local version = session
    local text = model.json:gsub(SCRIPT_MARK, "")
    spawnObjectJSON({json = text, position = position, rotation = {0, 270, 0}, sound = false,
        callback_function = function(object)
            if version ~= session or screen ~= "sets" then object.destruct(); return end
            object.setTags({PREVIEW_TAG})
            object.setName(name)
            object.setDescription("")
            if enlarge ~= 1 then object.setScale(object.getScale():scale(enlarge)) end
            Wait.condition(function()
                if object ~= nil then object.setLock(true) end
            end, function() return object == nil or (not object.loading_custom and object.resting) end, 15)
        end})
end
-- One model at the right end of each set line, named after the set.
local UNIT = 17.5 / 1700 -- table inches in one panel unit
local function showSets()
    clearPreviews()
    local origin = self.getPosition()
    for i, entry in ipairs(team.sets) do
        local model = entry.models[entry.preview or 1]
        local y, height = setLine(i)
        local enlarge = math.min(1.5, height * UNIT / math.max(model.base[1], model.base[2]))
        spawnPreview(model, {origin.x + 3.6 - (y + height / 2) * UNIT, origin.y + 1.2, origin.z - 7.7}, enlarge, entry.name)
    end
end
-- ---------------------------------------------------------------- spawning
local function occupied(side, models, withCards)
    if #models > 0 then
        for _, object in ipairs(getObjectsWithTag("KTUIMini")) do
            local p = object.getPosition()
            local z = p.z * SIDES[side].out
            if p.x > AREA_X[1] - 1 and p.x < AREA_X[2] + 1 and z > AREA_Z[1] - 1 and z < AREA_Z[2] + 1 then
                return "miniatures in the Setup Area"
            end
        end
    end
    if withCards then
        for _, tag in ipairs({"KTCardsDatacard", "KTCardsStrategyPloy", "KTCardsFirefightPloy", "KTCardsFactionRule", "KTCardsEquipment"}) do
            for _, object in ipairs(getObjectsWithTag(tag)) do
                local p = object.getPosition()
                if p.x > -35 and p.x < 14 and p.z * SIDES[side].out > 20 then return "team cards on the table" end
            end
        end
    end
end

-- The team an object belongs to, read from its card, box, token or dice pictures.
local CARD_TYPES = {Card = true, Deck = true}
local TEAM_TYPES = {Card = true, Deck = true, Bag = true, Infinite = true, Dice = true, Tile = true, Generic = true}
local function teamOf(object)
    if not TEAM_TYPES[object.type] then return nil end
    for _, tag in ipairs(object.getTags()) do
        local id = tag:match("^KTCustom_(.+)$")
        if id then return "custom-" .. id end
    end
    local ok, slug = pcall(function() return JSON.encode(object.getCustomObject()):match("/kt%-datacards/.-/output/([%w%-]+)/") end)
    return ok and slug or nil
end
-- "ANGEL OF DEATH" (a model's tag) and "angels-of-death" (a team) give the same key.
local function teamKey(text)
    return (text:lower():gsub("[^%w]+", " "):gsub("(%w+)", function(word) return (word:gsub("s$", "")) end))
end
-- The side whose half beyond the board holds the point, if any.
local function areaOf(p)
    if p.x < -50 or p.x > 14 or math.abs(p.z) < 19 or math.abs(p.z) > 48 then return nil end
    return p.z > 0 and "Red" or "Blue"
end

-- Removes a side's miniatures, team cards, card box, tokens and dice. A team
-- belongs to the side with most of its cards. When both sides play the same
-- team, what the picker did not spawn is split by the middle of the board.
local function clearTable(side)
    local other = side == "Red" and "Blue" or "Red"
    local objects, teams, count = getAllObjects(), {}, {Red = {}, Blue = {}}
    for i, object in ipairs(objects) do
        local slug = teamOf(object)
        teams[i] = slug
        local area = slug and CARD_TYPES[object.type] and areaOf(object.getPosition())
        if area then count[area][slug] = (count[area][slug] or 0) + 1 end
    end
    local mine, shared, keys = {}, {}, {}
    for slug, n in pairs(count[side]) do
        local theirs = count[other][slug] or 0
        shared[slug] = n >= 4 and theirs >= 4
        mine[slug] = shared[slug] or n > theirs
        if mine[slug] and not shared[slug] then keys[teamKey(slug)] = true end
    end
    local minis, rest = 0, 0
    for i, object in ipairs(objects) do
        local guid, slug, p = object.getGUID(), teams[i], object.getPosition()
        local mini = object.hasTag("KTUIMini")
        local remove = spawned[side][guid]
        if not remove and not spawned[other][guid] then
            if mini then
                remove = areaOf(p) == side
                if not remove and areaOf(p) ~= other then
                    for _, tag in ipairs(object.getTags()) do remove = remove or keys[teamKey(tag)] end
                end
            elseif slug and mine[slug] then
                remove = not shared[slug] or p.z * SIDES[side].out > 0
            end
        end
        if remove then
            if mini then minis = minis + 1 else rest = rest + 1 end
            object.destruct()
        end
    end
    spawned[side] = {}
    playing[side], named[side] = nil, {}
    Wait.frames(showTeams, 2) -- the objects are gone by then
    return minis, rest
end
local function cardTeam(object)
    if not CARD_TYPES[object.type] then return false end
    local guid = object.getGUID()
    if cardTeams[guid] == nil then cardTeams[guid] = teamOf(object) or false end
    return cardTeams[guid]
end
-- The team each side plays, spawned here or found by its cards.
local function findTeams()
    local count, result = {Red = {}, Blue = {}}, {}
    for _, object in ipairs(getAllObjects()) do
        local slug = cardTeam(object)
        local area = slug and areaOf(object.getPosition())
        if area then count[area][slug] = (count[area][slug] or 0) + 1 end
    end
    for side, slugs in pairs(count) do
        local best = playing[side]
        for slug, n in pairs(slugs) do
            if not playing[side] and (not best or n > slugs[best]) then best = slug end
        end
        result[side] = best and title(best) or nil
    end
    return result
end
-- For the scoreboard and the KT Companion panel. A team chosen by hand counts
-- until another team comes to that side of the table.
function teamsOnTable()
    local result = findTeams()
    for side, hand in pairs(named) do
        if hand.team and result[side] and result[side] ~= hand.seen then named[side] = {} end
        result[side] = named[side].team or result[side]
    end
    return result
end

function showTeams()
    local teams = teamsOnTable()
    local text = (teams.Red or "") .. "|" .. (teams.Blue or "")
    local board = text ~= shown and getObjectFromGUID(SCOREBOARD)
    if board and pcall(function() board.call("setKillTeams", teams) end) then shown = text end
end
-- From the scoreboard and the KT Companion panel. Without a team the side goes
-- back to the one found on the table.
function nameTeam(params)
    if not named[params.side] then return false end
    named[params.side] = params.team and {team = params.team, seen = findTeams()[params.side]} or {}
    showTeams()
    return true
end
-- Cards of another spawner come and go too. Many changes at once are one check.
local function checkTeams(object)
    if checking or not CARD_TYPES[object.type] then return end
    checking = true
    Wait.time(function() checking = nil; showTeams() end, 2)
end
function onObjectSpawn(object) checkTeams(object) end
function onObjectDestroy(object) checkTeams(object) end

-- Rows of models, `gap` apart; nil when they don't fit the area.
local function rowsFor(models, gap)
    local rows, row, used, depth, total = {}, {}, 0, 0, 0
    local function close()
        rows[#rows + 1] = {models = row, width = used - gap, depth = depth}
        total = total + depth + gap
        row, used, depth = {}, 0, 0
    end
    for _, model in ipairs(models) do
        local size = math.max(model.base[1], model.base[2])
        if #row > 0 and used + size > AREA_WIDTH then close() end
        row[#row + 1] = {model = model, offset = used + size / 2}
        used, depth = used + size + gap, math.max(depth, size)
    end
    close()
    return total - gap <= AREA_DEPTH and rows or nil
end

-- Positions for the models: rows in the middle of the area, as wide apart as fits.
local function layout(models, side)
    local info = SIDES[side]
    local cx, cz = (AREA_X[1] + AREA_X[2]) / 2, (AREA_Z[1] + AREA_Z[2]) / 2 * info.out
    local rows, gap = nil, nil
    for _, try in ipairs({2, 1.5, 1.1, 0.8, 0.5, 0.2, 0.05}) do
        rows, gap = rowsFor(models, try), try
        if rows then break end
    end
    if not rows then return nil end
    local total = -gap
    for _, line in ipairs(rows) do total = total + line.depth + gap end
    local places, z = {}, -total / 2
    for _, line in ipairs(rows) do
        for _, item in ipairs(line.models) do
            places[#places + 1] = {model = item.model, position = {
                cx + (item.offset - line.width / 2) * -info.out, 1.5, cz + (z + line.depth / 2) * info.out}}
        end
        z = z + line.depth + gap
    end
    return places
end

local function spawnModels(models, side, player, done)
    local places, failed, waiting = layout(models, side), 0, 0
    if not places then return done(0, #models) end
    local owner = Player[side].seated and Player[side].steam_id or nil
    local function step(i)
        for k = i, math.min(i + 1, #places) do
            local place = places[k]
            local text = place.model.json:gsub(SCRIPT_MARK, function() return modelScript end)
            waiting = waiting + 1
            local ok, object = pcall(spawnObjectJSON, {json = text, position = place.position,
                rotation = {0, SIDES[side].front, 0}, sound = false,
                callback_function = function(model)
                    waiting = waiting - 1
                    spawned[side][model.getGUID()] = true
                    if owner and place.model.operative then
                        Wait.frames(function() if model ~= nil then pcall(function() model.call("setOwningPlayer", owner) end) end end, 2)
                    end
                end})
            if not ok or not object then failed, waiting = failed + 1, waiting - 1 end
        end
        if i + 2 <= #places then return Wait.frames(function() step(i + 2) end, 3) end
        local function finish() done(#places - failed, failed) end
        Wait.condition(finish, function() return waiting <= 0 end, 30, finish)
    end
    step(1)
end

-- The box is spawned unchanged except that its "KT table" button function also
-- takes the colour from a call; without that hook the player presses the button.
local PLACE = "function click_place_kt_table(obj, player_color, alt_click)"
local HOOK = " if type(obj) == 'table' and obj.pickerColor then player_color = obj.pickerColor end "
local function spawnCards(slug, side, player, done)
    local entry = cards[slug] and cards[slug].box
    if not entry or type(entry.url) ~= "string" then return done("No card box is published for this team.") end
    get(entry.url, function(text)
        local start = text and text:find("{", 1, true)
        if not start then return done("The card box could not be downloaded.") end
        local a, b = text:find(PLACE, start, true)
        text = text:sub(start, b or -1) .. (b and HOOK .. text:sub(b + 1) or "")
        local info = SIDES[side]
        local ok, object = pcall(spawnObjectJSON, {json = text, position = info.box, rotation = {0, info.boxTurn, 0}, sound = false})
        if not ok or not object then return done("The card box could not be spawned.") end
        Wait.frames(function() if object ~= nil then spawned[side][object.getGUID()] = true end end, 2)
        if not a then return done("Press \"KT table\" on the card box to lay the cards out.") end
        local function place()
            Wait.time(function()
                if object == nil then return done("The card box is gone.") end
                local placed = pcall(function() object.call("click_place_kt_table", {pickerColor = side}) end)
                done(not placed and "Press \"KT table\" on the card box to lay the cards out." or nil)
            end, 1)
        end
        Wait.condition(place, function() return object == nil or (not object.spawning and not object.loading_custom and object.resting) end, 20, place)
    end)
end

-- A custom team has no card box: its decks, cards, tokens and dice are put in their
-- places one by one.
local function spawnPieces(pieces, side, done)
    local failed, waiting, red = 0, 0, side == "Red"
    local function step(i)
        local piece = pieces[i]
        if not piece then
            local function finish() done(failed) end
            return Wait.condition(finish, function() return waiting <= 0 end, 30, finish)
        end
        local spots = CARD_SLOTS[side][piece.place]
        local spot = spots and spots[piece.slot]
        local rotation = {0, red and 0 or 180, 0}
        if piece.place == "token_bag" then rotation[2] = red and 90 or 270 end
        if piece.place == "dice_team" then rotation = {270, 0, 0} end
        waiting = waiting + 1
        local ok, object = pcall(spawnObjectJSON, {json = piece.json, position = spot and {spot[1], 1.2, spot[2]}, rotation = rotation, sound = false,
            callback_function = function(piece)
                waiting = waiting - 1
                spawned[side][piece.getGUID()] = true
            end})
        if not ok or not object then failed, waiting = failed + 1, waiting - 1 end
        Wait.frames(function() step(i + 1) end, 2)
    end
    step(1)
end
-- A custom team in the form of an official one, plus its cards and tokens (`pieces`).
local function loadCustomTeam(entry, done)
    get(LIBRARY_URL .. entry.file .. "?v=" .. entry.hash, function(text)
        local data = text and decode(text)
        if not data or type(data.pieces) ~= "table" then return done(nil) end
        customNames[entry.slug] = entry.name
        local result = {slug = entry.slug, pieces = data.pieces}
        if not entry.models then return done(result) end
        get(LIBRARY_URL .. entry.models.file .. "?v=" .. entry.models.hash, function(text)
            local models = text and decode(text)
            if not models or type(models.sets) ~= "table" then return done(nil) end
            result.sets = models.sets
            done(result)
        end)
    end)
end

-- ---------------------------------------------------------------- buttons
function openPicker(player)
    if screen ~= "start" then return end
    if SIDES[player.color] then color = player.color end
    source = "official"
    show("busy")
    loadLists(function(ok)
        if not ok then say(player, "The team list could not be downloaded. Try again.", true); return show("start") end
        show("teams")
    end)
end
function closePicker()
    session = session + 1
    clearPreviews()
    show("start")
end
-- Official teams or custom ones.
function pickSource(player, _, id)
    local name = id:match("^source_(%a+)$")
    if screen ~= "teams" or name == source then return end
    if name == "official" then source = name; return show("teams") end
    show("busy")
    loadCustom(function(ok)
        if ok then source = name else say(player, "The list of custom teams could not be downloaded. Try again.", true) end
        show("teams")
    end)
end
function pickColor(_, _, id)
    color = id:match("^color_(%a+)$") or color
    draw[screen]()
end
-- Spawns the whole set (or only the cards when the team has no set).
local function spawnTeam(player, set)
    local side, slug = color, team.slug
    local models, pieces = set and set.models or {}, team.pieces
    local withCards = pieces ~= nil or cards[slug] ~= nil
    local from = team.sets and #team.sets > 1 and "sets" or "teams"
    local taken = occupied(side, models, withCards)
    if taken then
        say(player, side .. " already has " .. taken .. ". Press Clear " .. side .. " first; nothing was changed.", true)
        if screen ~= from then show(from) end
        return
    end
    session = session + 1
    clearPreviews()
    show("busy", "Spawning " .. title(slug) .. " for " .. side .. "...")
    local function start()
        playing[side], named[side] = slug, {}
        showTeams()
    end
    local function finish(problem)
        if problem then say(player, problem, true) end
        show("start")
    end
    local function doCards(count, failed)
        if count > 0 then say(player, title(slug) .. ": " .. count .. " models ready for " .. side .. ".") end
        if failed > 0 then say(player, failed .. " models could not be spawned.", true) end
        if not withCards then return finish() end
        if pieces then
            return spawnPieces(pieces, side, function(lost)
                say(player, title(slug) .. ": cards and tokens ready for " .. side .. ".")
                finish(lost > 0 and lost .. " items could not be spawned." or nil)
            end)
        end
        spawnCards(slug, side, player, finish)
    end
    if #models == 0 then start(); return doCards(0, 0) end
    loadScript(function(ok)
        if not ok then
            say(player, "The model script could not be downloaded. Try again.", true)
            show(from)
            if from == "sets" then showSets() end
            return
        end
        start()
        spawnModels(models, side, player, doCards)
    end)
end
function pickTeam(player, _, id)
    if screen ~= "teams" then return end
    local number = tonumber(id:match("%d+"))
    local entry = source == "custom" and custom.teams[number]
    local slug = entry and entry.slug or source == "official" and index.list[number]
    if not slug then return end
    show("busy", "Loading " .. (entry and entry.name or title(slug)) .. "...")
    session = session + 1
    local version = session
    local function loaded(data)
        if version ~= session then return end
        if not data then say(player, "The team could not be downloaded. Try again.", true); return show("teams") end
        team = data
        if data.sets and #data.sets > 1 then
            show("sets")
            showSets()
        else -- nothing to choose between
            spawnTeam(player, data.sets and data.sets[1])
        end
    end
    if entry then loadCustomTeam(entry, loaded) else loadTeam(slug, loaded) end
end
function pickSet(player, _, id)
    if screen ~= "sets" then return end
    spawnTeam(player, team.sets[tonumber(id:match("%d+"))])
end
function back()
    session = session + 1
    clearPreviews()
    show("teams")
end
-- The first press asks, the second one within 5 seconds clears.
function clearSide(player, _, id)
    local side = id:match("^clear_(%a+)$")
    if not SIDES[side] or screen == "busy" then return end
    if armed ~= side then
        if armed then self.UI.setAttribute("clear_" .. armed, "text", "Clear " .. armed) end
        armed = side
        self.UI.setAttribute(id, "text", "Sure? " .. side)
        local version = {}
        armedVersion = version
        Wait.time(function()
            if armed ~= side or armedVersion ~= version then return end
            armed = nil
            self.UI.setAttribute(id, "text", "Clear " .. side)
        end, 5)
        return
    end
    armed = nil
    self.UI.setAttribute(id, "text", "Clear " .. side)
    local minis, rest = clearTable(side)
    if minis + rest == 0 then return say(player, side .. " has nothing to clear.") end
    say(player, side .. " cleared: " .. minis .. " miniatures, " .. rest .. " cards and other team items.")
end
function onSave()
    return JSON.encode({Red = spawned.Red, Blue = spawned.Blue, playing = playing, named = named, customNames = customNames})
end
function onLoad(state)
    local saved = state and state ~= "" and decode(state)
    if saved then
        spawned = {Red = saved.Red or {}, Blue = saved.Blue or {}}
        playing = saved.playing or {}
        customNames = saved.customNames or {}
        for side, hand in pairs(saved.named or {}) do named[side] = hand end
    end
    clearPreviews()
    show("start")
    Wait.time(showTeams, 3) -- the scoreboard is ready by then
end
