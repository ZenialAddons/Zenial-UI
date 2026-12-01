local ADDON, ns = ...

local L, C = ns.L, ns.C
local KS = ns.KS

-- The sounds of the kill streak: the files in Media/Sounds, the announcer (one line per step) and own files below
-- Interface\ZenialSounds. Choices are saved as ids; the files and the ids never change with the language.
local S = {}
KS.Sounds = S

local ROOT = "Interface\\AddOns\\ZenialUI\\Media\\Sounds\\"
local CUSTOM_ROOT = "Interface\\ZenialSounds\\"
local RETRY, COOLDOWN = 30, 0.25
local MAX_FILES = 50

local FILES = {
    pop = "pop.wav", impact = "impact.wav", arcade = "arcade.wav", finisher = "finisher.wav", jackpot = "jackpot.wav",
    laser = "laser.wav", tada = "tada.wav", doom = "doom.wav", bonk = "bonk.wav", klong = "klong.wav", punch = "punch.wav",
    squeak = "squeak.wav", bruh = "bruh.wav", womp = "womp.wav", gameover = "gameover.wav", fall = "fall.wav",
    thunder = "thunder.mp3", meme_bonk = "meme_bonk.mp3", meme_bowomp = "meme_bowomp.mp3", meme_bruh = "meme_bruh.mp3",
    meme_oof = "meme_oof.mp3", blip = "blip.mp3", coin = "coin.mp3", surprised = "surprised.mp3", unlocked = "unlocked.mp3",
    victory = "victory.mp3", streak_double = "streak_double.mp3", streak_triple = "streak_triple.mp3",
    streak_ultra = "streak_ultra.mp3", streak_mega = "streak_mega.mp3", streak_monster = "streak_monster.mp3",
}
S.FILES = FILES

-- The announcer says the step: step 1 = double kill ... step 5 and higher = monster kill.
local ANNOUNCER = { "streak_double", "streak_triple", "streak_ultra", "streak_mega", "streak_monster" }

local ORDER = {
    "announcer",
    "pop", "impact", "arcade", "finisher", "jackpot", "laser", "tada", "doom", "bonk", "klong", "punch", "squeak", "bruh", "womp",
    "gameover", "fall", "thunder", "blip", "coin", "surprised", "unlocked", "victory",
    "meme_bonk", "meme_bowomp", "meme_bruh", "meme_oof",
    "streak_double", "streak_triple", "streak_ultra", "streak_mega", "streak_monster",
}
S.ORDER = ORDER
-- The list of choices holds at most every built-in choice plus every own file.
local MAX_IDS = #ORDER + MAX_FILES
S.MAX_IDS = MAX_IDS

-- Names that are words get a translation, the rest are names or sounds.
local function labels()
    return {
        announcer = L("Ansager (nach Stufe)", "Announcer (by step)"),
        pop = "Pop", impact = "Impact", arcade = "Arcade", finisher = "Finisher", jackpot = "Jackpot", laser = "Laser",
        tada = "Ta-da!", doom = "Doom", bonk = "Bonk", klong = "Klong", punch = L("Comic-Schlag", "Comic hit"),
        squeak = L("Quietschen", "Squeak"), bruh = "Bruh", womp = "Womp-womp", gameover = "Game over",
        fall = L("Fallen", "Falling"), thunder = L("Donner", "Thunder"), blip = "Blip", coin = L("Münze", "Coin"),
        surprised = L("Überrascht", "Surprised"), unlocked = L("Freigeschaltet", "Unlocked"), victory = L("Sieg", "Victory"),
        meme_bonk = "Bonk (Meme)", meme_bowomp = "Womp (Meme)", meme_bruh = "Bruh (Meme)", meme_oof = "Oof (Meme)",
        streak_double = L("Ansager: Double Kill", "Announcer: Double kill"),
        streak_triple = L("Ansager: Triple Kill", "Announcer: Triple kill"),
        streak_ultra = L("Ansager: Ultra Kill", "Announcer: Ultra kill"),
        streak_mega = L("Ansager: Mega Kill", "Announcer: Mega kill"),
        streak_monster = L("Ansager: Monster Kill", "Announcer: Monster kill"),
    }
end

-- A file name below Interface\ZenialSounds: relative, mp3, ogg or wav. Returns the cleaned name or nil.
function S.NormalizeFile(value)
    if type(value) ~= "string" then
        return nil
    end
    value = string.gsub(string.match(value, "^%s*(.-)%s*$"), "/", "\\")
    if value == "" or #value > 160 or string.find(value, ":", 1, true) or string.sub(value, 1, 1) == "\\"
        or string.find(value, "..", 1, true) or string.find(value, "[%c%*%?\"<>|]") then
        return nil
    end
    local ext = string.lower(string.match(value, "%.([^.\\]+)$") or "")
    if ext ~= "mp3" and ext ~= "ogg" and ext ~= "wav" then
        return nil
    end
    return value
end

-- The own files of the setting: names separated by commas, valid and unique, at most 50.
function S.CustomFiles(text)
    local out, seen = {}, {}
    if type(text) ~= "string" then
        return out
    end
    for part in string.gmatch(text, "[^,;\n]+") do
        local file = S.NormalizeFile(part)
        if file and not seen[file] then
            seen[file] = true
            out[#out + 1] = file
            if #out >= MAX_FILES then
                break
            end
        end
    end
    return out
end

-- True when the id is a built-in choice or one of the own files of the settings.
function S.IsKnown(cfg, id)
    if type(id) ~= "string" then
        return false
    end
    if id == "announcer" or FILES[id] then
        return true
    end
    local file = string.match(id, "^file:(.+)$")
    if file then
        for _, name in ipairs(S.CustomFiles(cfg and cfg.files)) do
            if name == file then
                return true
            end
        end
    end
    return false
end

-- The choices of the setting in order: known ones only, no duplicates, at most 30; nothing left gives the announcer.
function S.Ids(cfg)
    local out, seen = {}, {}
    local text = cfg and cfg.sounds
    if type(text) == "string" then
        for part in string.gmatch(text, "[^,]+") do
            local id = string.match(part, "^%s*(.-)%s*$")
            if not seen[id] and S.IsKnown(cfg, id) then
                seen[id] = true
                out[#out + 1] = id
                if #out >= MAX_IDS then
                    break
                end
            end
        end
    end
    if #out == 0 then
        out[1] = "announcer"
    end
    return out
end

function S.Label(id)
    local file = string.match(id or "", "^file:(.+)$")
    if file then
        return file
    end
    return labels()[id] or tostring(id)
end

-- Every choice: { id, label } for the select boxes.
function S.Catalog(cfg)
    local labelOf, out = labels(), {}
    for _, id in ipairs(ORDER) do
        out[#out + 1] = { id, labelOf[id] }
    end
    for _, file in ipairs(S.CustomFiles(cfg and cfg.files)) do
        out[#out + 1] = { "file:" .. file, file }
    end
    return out
end

-- The path of a choice and the id of what plays (the announcer plays the line of the step).
function S.Path(id, tier)
    if id == "announcer" then
        local step = type(tier) == "number" and tier == tier and tier >= 1 and math.floor(tier) or 1
        local picked = ANNOUNCER[math.min(step, #ANNOUNCER)]
        return ROOT .. FILES[picked], picked
    end
    if FILES[id] then
        return ROOT .. FILES[id], id
    end
    local file = string.match(id or "", "^file:(.+)$")
    if file then
        return CUSTOM_ROOT .. file, id
    end
end

function S.Channel(cfg)
    local value = cfg and cfg.soundChannel
    return (value == "SFX" or value == "Dialog") and value or "Master"
end

S.failed = {} -- path -> time of the failure
S.lastAt, S.lastId, S.handle = nil, nil, nil

-- The files that may play now, best first. single: the first choice only; random: all in random order, the one played last
-- not first. A file that failed less than 30 seconds ago is left out.
function S.Candidates(cfg, tier, now)
    local ids = S.Ids(cfg)
    if cfg.soundMode ~= "random" then
        ids = { ids[1] }
    elseif #ids > 1 then
        for i = #ids, 2, -1 do
            local j = math.random(i)
            ids[i], ids[j] = ids[j], ids[i]
        end
        if ids[1] == S.lastId then
            ids[1], ids[#ids] = ids[#ids], ids[1]
        end
    end
    local out = {}
    for _, id in ipairs(ids) do
        local path = S.Path(id, tier)
        local failedAt = path and S.failed[path]
        if path and not (failedAt and now - failedAt < RETRY) then
            out[#out + 1] = { id = id, path = path }
        end
    end
    return out
end

local function playFile(path, channel)
    if type(PlaySoundFile) ~= "function" then
        return false
    end
    local ok, willPlay, handle = pcall(PlaySoundFile, path, channel)
    if not ok or C.plain(willPlay) ~= true then
        return false
    end
    local plainHandle = C.plain(handle)
    S.handle = type(plainHandle) == "number" and plainHandle or nil
    return true
end

-- Plays the sound of a step. preview: no pause, and an earlier failure of the files is forgotten (the test button).
-- Returns true when a file started.
function S.Play(cfg, tier, preview)
    local now = GetTime()
    if not preview and S.lastAt and now >= S.lastAt and now - S.lastAt < COOLDOWN then
        return false
    end
    if preview then
        S.failed = {}
    end
    local list = S.Candidates(cfg, tier, now)
    if #list == 0 then
        return false
    end
    if S.handle and type(StopSound) == "function" then
        pcall(StopSound, S.handle)
        S.handle = nil
    end
    local channel = S.Channel(cfg)
    for _, candidate in ipairs(list) do
        if playFile(candidate.path, channel) then
            S.lastId, S.lastAt = candidate.id, now
            return true
        end
        S.failed[candidate.path] = now
    end
    return false
end

function S.Reset()
    S.failed, S.lastAt, S.lastId, S.handle = {}, nil, nil, nil
end
