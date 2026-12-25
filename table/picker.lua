-- Kill Team Picker: choose a kill team, a miniature set and the models, then
-- spawn them for Red or Blue together with the team's card box, laid out by the
-- box's own "KT table" placement.
--   Miniatures: LIBRARY_URL (index.json, teams/<slug>.json, model-script.lua).
--   Cards: Wen-Qualtu/kt-datacards, the same boxes the Kill Team Spawner uses.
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
local AREA_X, AREA_Z = {-46, -23}, {29.5, 42.5} -- z is mirrored for Blue
local AREA_WIDTH, AREA_DEPTH = AREA_X[2] - AREA_X[1], AREA_Z[2] - AREA_Z[1]
local PREVIEW_TAG = "KTPickerPreview"
local PER_PAGE = 30
local SAMPLES, SAMPLE_SCALE, SAMPLE_WIDTH = 3, 2, 3.6 -- models, their enlargement, the widest base
local ORANGE, DARK, LIGHT, OFF = "#E95208", "#1D1B1B", "#F0ECE8", "#3A3636"

local index, cards, modelScript, scriptVersion, checkedAt
local teamFiles = {}
local screen, color, team, set, picked, page, withCards = "start", "Red", nil, nil, {}, 1, true
local samples = {} -- the models that show what a set looks like
local session = 0
local spawned = {Red = {}, Blue = {}} -- guids of what the picker spawned for each side
local armed, armedVersion -- the side whose Clear button was pressed once

local function esc(text)
    return (tostring(text or ""):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end
local function say(player, text, bad)
    if player and player.color then player.broadcast(text, bad and {1, 0.45, 0.3} or {1, 0.75, 0.3}) end
end
local function title(slug)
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
    local wide = math.floor(high * 1.115) -- the pictures are 438 x 393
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
    local parts = {label(0, 0, 720, 64, "Choose a kill team. Grey teams have cards only.", 30)}
    clearButtons(parts, 750, 0, 200, 64)
    colorButtons(parts, 1180)
    parts[#parts + 1] = button("close", "closePicker", 1540, 0, 160, 64, "Close")
    local columns = 5
    local height = math.min(74, math.floor(820 / math.ceil(#index.list / columns)))
    for i, slug in ipairs(index.list) do
        local column, row = (i - 1) % columns, math.floor((i - 1) / columns)
        local x, y = column * 342, 84 + row * height
        parts[#parts + 1] = button("team_" .. i, "pickTeam", x, y, 332, height - 8, "", index.teams[slug] and "#A83A06" or OFF)
        parts[#parts + 1] = logo(slug, x, y, 78, height - 8)
        parts[#parts + 1] = label(x + 86, y, 240, height - 8, title(slug), 24, "MiddleCenter")
    end
    render(parts)
end
-- Set lines and the model at the right end of each share one height, in panel units.
local function setLine(i)
    local step = math.min(200, 800 / #team.sets)
    return 100 + (i - 1) * step, step - 15
end
function draw.sets()
    local parts = {logo(team.slug, 0, 0, 78, 64), label(92, 0, 490, 64, title(team.slug) .. ": choose a miniature set", 34)}
    clearButtons(parts, 595, 0, 190, 64)
    colorButtons(parts, 1000)
    parts[#parts + 1] = button("back", "back", 1360, 0, 340, 64, "Back to teams")
    for i, entry in ipairs(team.sets) do
        local y, height = setLine(i)
        parts[#parts + 1] = button("set_" .. i, "pickSet", 0, y, 1480, height,
            i .. ".  " .. entry.name .. "  (" .. #entry.models .. " models)", "#A83A06", LIGHT, 36)
    end
    render(parts)
end
-- Three models of the set stand on the tablet between the title and the buttons.
function draw.preview()
    local parts = {logo(team.slug, 0, 0, 78, 64), label(92, 0, 490, 64, title(team.slug) .. ": " .. set.name, 34)}
    clearButtons(parts, 595, 0, 190, 64)
    colorButtons(parts, 1370)
    parts[#parts + 1] = button("back", "back", 0, 815, 420, 80, "Back to sets", OFF, LIGHT, 34)
    for i, model in ipairs(samples) do
        local x = math.floor(1700 * (i - 0.5) / #samples) - 270
        parts[#parts + 1] = label(x, 690, 540, 44, model.name, 30, "MiddleCenter")
        parts[#parts + 1] = label(x, 734, 540, 34, model.gear, 20, "MiddleCenter", "#D0C8C0")
    end
    parts[#parts + 1] = button("choose", "chooseModels", 440, 815, 1260, 80, "Choose operatives (" .. #set.models .. " models)", ORANGE, LIGHT, 34)
    render(parts)
end
local function pickedCount()
    local n = 0
    for _ in pairs(picked) do n = n + 1 end
    return n
end
local function spawnLabel()
    local n = pickedCount()
    if n == 0 and not withCards then return "Nothing selected" end
    return "Spawn for " .. color .. ": " .. (n > 0 and n .. " model" .. (n > 1 and "s" or "") or "")
        .. (n > 0 and withCards and " + " or "") .. (withCards and "cards" or "")
end
function draw.models()
    local models = set and set.models or {}
    local pages = math.max(1, math.ceil(#models / PER_PAGE))
    local parts = {logo(team.slug, 0, 0, 78, 64), label(92, 0, 490, 64, title(team.slug) .. (set and ": " .. set.name or ": no miniatures yet, cards only"), 32)}
    clearButtons(parts, 595, 0, 190, 64)
    colorButtons(parts, 1000)
    parts[#parts + 1] = button("back", "back", 1360, 0, 340, 64, team.sets and #team.sets > 1 and "Back to sets" or "Back to teams")
    for i = (page - 1) * PER_PAGE + 1, math.min(#models, page * PER_PAGE) do
        local slot = i - (page - 1) * PER_PAGE - 1
        local x, y = math.floor(slot / 10) * 570, 80 + (slot % 10) * 72
        local model = models[i]
        parts[#parts + 1] = button("model_" .. i, "toggleModel", x, y, 560, 66, "", picked[i] and "#A83A06" or OFF)
        parts[#parts + 1] = label(x + 14, y + 2, 532, 34, model.name, 24)
        parts[#parts + 1] = label(x + 14, y + 35, 532, 26, model.gear, 17, nil, "#D0C8C0")
    end
    if #models > 0 then parts[#parts + 1] = button("all", "toggleAll", 0, 815, 300, 80, "Whole set", OFF, LIGHT, 30) end
    parts[#parts + 1] = button("cards", "toggleCards", 310, 815, 300, 80, withCards and "Cards: on" or "Cards: off",
        withCards and "#A83A06" or OFF, LIGHT, 30)
    if pages > 1 then
        parts[#parts + 1] = button("page", "nextPage", 620, 815, 300, 80, "Page " .. page .. " of " .. pages, OFF, LIGHT, 30)
    end
    parts[#parts + 1] = button("spawn", "spawnTeam", 1000, 815, 700, 80, spawnLabel(), ORANGE, LIGHT, 34)
    render(parts)
end
local function show(name, text)
    screen = name
    draw[name](text)
end

-- ---------------------------------------------------------------- downloads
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
            local logos = {}
            for i, slug in ipairs(list) do logos[i] = {name = "logo_" .. slug, url = LOGO_URL:format(slug, slug)} end
            self.UI.setCustomAssets(logos)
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
-- Places a locked copy without a script; it goes away when the player leaves `on`.
-- With `hover` the pointer shows its name.
local function spawnPreview(model, on, position, enlarge, name, hover)
    local version = session
    local text = model.json:gsub(SCRIPT_MARK, "")
    spawnObjectJSON({json = text, position = position, rotation = {0, 270, 0}, sound = false,
        callback_function = function(object)
            if version ~= session or screen ~= on then object.destruct(); return end
            object.setTags({PREVIEW_TAG})
            object.setName(name)
            object.setDescription("")
            if enlarge ~= 1 then object.setScale(object.getScale():scale(enlarge)) end
            Wait.condition(function()
                if object ~= nil then object.setLock(true); object.interactable = hover == true end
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
        spawnPreview(model, "sets", {origin.x + 3.9 - (y + height / 2) * UNIT, origin.y + 1.2, origin.z - 7.7}, enlarge, entry.name, true)
    end
end
-- Random operatives of the set, different ones as far as it has them.
local function chooseSamples()
    local pool, names, repeats = {}, {}, {}
    for _, model in ipairs(set.models) do
        if model.operative then table.insert(pool, math.random(#pool + 1), model) end
    end
    if #pool == 0 then pool = set.models end
    samples = {}
    for _, model in ipairs(pool) do
        if names[model.name] then repeats[#repeats + 1] = model else samples[#samples + 1] = model end
        names[model.name] = true
        if #samples == SAMPLES then return end
    end
    for _, model in ipairs(repeats) do
        if #samples < SAMPLES then samples[#samples + 1] = model end
    end
end
local function showSamples()
    clearPreviews()
    session = session + 1
    chooseSamples()
    show("preview")
    local origin = self.getPosition()
    for i, model in ipairs(samples) do
        local enlarge = math.max(1, math.min(SAMPLE_SCALE, SAMPLE_WIDTH / math.max(model.base[1], model.base[2])))
        local z = origin.z + 17.5 * (0.5 - (i - 0.5) / #samples)
        spawnPreview(model, "preview", {origin.x - 1.5, origin.y + 1.2, z}, enlarge, model.name)
    end
end

-- ---------------------------------------------------------------- spawning
local function occupied(side)
    if pickedCount() > 0 then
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
    return minis, rest
end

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
    local rows, gap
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

-- ---------------------------------------------------------------- buttons
function openPicker(player)
    if screen ~= "start" then return end
    if SIDES[player.color] then color = player.color end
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
function pickColor(_, _, id)
    color = id:match("^color_(%a+)$") or color
    draw[screen]()
end
local function openModels()
    clearPreviews()
    picked, page = {}, 1
    show("models")
end
function pickTeam(player, _, id)
    local slug = screen == "teams" and index.list[tonumber(id:match("%d+"))]
    if not slug then return end
    show("busy", "Loading " .. title(slug) .. "...")
    session = session + 1
    local version = session
    loadTeam(slug, function(data)
        if version ~= session then return end
        if not data then say(player, "The miniatures could not be downloaded. Try again.", true); return show("teams") end
        team, withCards = data, cards[slug] ~= nil
        set = data.sets and #data.sets == 1 and data.sets[1] or nil
        if data.sets and #data.sets > 1 then
            show("sets")
            showSets()
        else -- nothing to choose between
            openModels()
        end
    end)
end
function pickSet(_, _, id)
    if screen ~= "sets" then return end
    set = team.sets[tonumber(id:match("%d+"))]
    showSamples()
end
function chooseModels()
    if screen ~= "preview" then return end
    openModels()
end
function back()
    session = session + 1
    clearPreviews()
    if (screen == "models" or screen == "preview") and team.sets and #team.sets > 1 then
        show("sets")
        return showSets()
    end
    show("teams")
end
function toggleModel(_, _, id)
    local i = tonumber(id:match("%d+"))
    picked[i] = not picked[i] or nil
    self.UI.setAttribute(id, "color", picked[i] and "#A83A06" or OFF)
    self.UI.setAttribute("spawn", "text", spawnLabel())
end
function toggleAll()
    local all = pickedCount() == #set.models
    picked = {}
    if not all then for i = 1, #set.models do picked[i] = true end end
    draw.models()
end
function toggleCards()
    withCards = not withCards and cards[team.slug] ~= nil
    draw.models()
end
function nextPage()
    page = page % math.ceil(#set.models / PER_PAGE) + 1
    draw.models()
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
function spawnTeam(player)
    if screen ~= "models" then return end
    local models = {}
    for i, model in ipairs(set and set.models or {}) do
        if picked[i] then models[#models + 1] = model end
    end
    if #models == 0 and not withCards then return say(player, "Select models or turn the cards on.", true) end
    local side, slug, taken = color, team.slug, occupied(color)
    if taken then return say(player, side .. " already has " .. taken .. ". Press Clear " .. side .. " first; nothing was changed.", true) end
    show("busy", "Spawning " .. title(slug) .. " for " .. side .. "...")
    local function finish(problem)
        if problem then say(player, problem, true) end
        show("start")
    end
    local function doCards(count, failed)
        if count > 0 then say(player, title(slug) .. ": " .. count .. " models ready for " .. side .. ".") end
        if failed > 0 then say(player, failed .. " models could not be spawned.", true) end
        if not withCards then return finish() end
        spawnCards(slug, side, player, finish)
    end
    if #models == 0 then return doCards(0, 0) end
    loadScript(function(ok)
        if not ok then
            say(player, "The model script could not be downloaded. Try again.", true)
            return show("models")
        end
        spawnModels(models, side, player, doCards)
    end)
end

function onSave()
    return JSON.encode(spawned)
end
function onLoad(state)
    local saved = state and state ~= "" and decode(state)
    if saved then spawned = {Red = saved.Red or {}, Blue = saved.Blue or {}} end
    clearPreviews()
    show("start")
end
