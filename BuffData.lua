local _, NS = ...

-- Shared file: the canonical copy is _dev/shared/BuffData.lua, ZenialUtility and ZenialUI each carry a byte-identical copy (sync_shared.py).
-- Every spell ID here exists in the 1.60.1.70790 game tables. `ranks` lists rank chains in learning
-- order; several chains mean "any one of these" (armors, aspects, blessings). `also` are spells that
-- count as covering the buff without being a rank of it (the group version of a buff).
-- `def`: on without asking once the warning system is on. Consumables stay opt-in.
-- `blessings`, `blessingOrder` and `groupReagents` (below `families`) are for buffing a whole group; the reminders do not read them.
NS.BuffData = {
    classes = {
        PRIEST = {
            {key = "priest_fort", bar = "combat", def = true, group = true, ranks = {{1243, 1244, 1245, 2791, 10937, 10938}}, also = {21562, 21564}},
            {key = "priest_spirit", bar = "combat", def = true, group = true, ranks = {{14752, 14818, 14819, 27841}}, also = {27681}},
            {key = "priest_shadow", bar = "combat", group = true, ranks = {{976, 10957, 10958}}, also = {27683}},
            {key = "priest_inner", bar = "combat", def = true, ranks = {{588, 602, 1006, 7128, 10951, 10952}}},
        },
        MAGE = {
            {key = "mage_int", bar = "combat", def = true, group = true, ranks = {{1459, 1460, 1461, 10156, 10157}}, also = {23028}},
            {key = "mage_armor", bar = "combat", def = true, de = "Rüstungszauber", en = "Armor spell",
                ranks = {{168, 7300, 7301}, {7302, 7320, 10219, 10220}, {6117, 22782, 22783}}},
        },
        DRUID = {
            {key = "druid_wild", bar = "combat", def = true, group = true, ranks = {{1126, 5232, 6756, 5234, 8907, 9884, 9885}}, also = {21849, 21850}},
            {key = "druid_thorns", bar = "combat", ranks = {{467, 782, 1075, 8914, 9756, 9910}}},
        },
        PALADIN = {
            {key = "pala_blessing", bar = "combat", def = true, de = "Segen", en = "Blessing",
                ranks = {{19740, 19834, 19835, 19836, 19837, 19838, 25291}, {19742, 19850, 19852, 19853, 19854, 25290}, {20217}},
                also = {25782, 25916, 25894, 25918, 25898}},
            {key = "pala_fury", bar = "combat", ranks = {{25780}}},
        },
        WARRIOR = {
            {key = "war_shout", bar = "combat", def = true, ranks = {{6673, 5242, 6192, 11549, 11550, 11551, 25289}}},
        },
        HUNTER = {
            {key = "hunt_aspect", bar = "combat", def = true, de = "Aspekt", en = "Aspect",
                ranks = {{13165, 14318, 14319, 14320, 14321, 14322, 25296}, {5118}, {13163}, {13159}, {20043, 20190}, {13161}}},
            {key = "hunt_trueshot", bar = "combat", ranks = {{19506, 20905, 20906}}},
        },
        WARLOCK = {
            {key = "lock_armor", bar = "combat", def = true, de = "Dämonenrüstung", en = "Demon armor", ranks = {{687, 696}, {706, 1086, 11733, 11734, 11735}}},
            {key = "lock_stone", bar = "consumables", kind = "weapon", slot = "main", de = "Feuerstein oder Zauberstein", en = "Firestone or Spellstone",
                learn = {6366, 17951, 17952, 17953, 2362, 17727, 17728}},
        },
        SHAMAN = {
            {key = "sham_shield", bar = "combat", def = true, charges = true, de = "Blitz- oder Wasserschild", en = "Lightning or Water Shield",
                ranks = {{324, 325, 905, 945, 8134, 10431, 10432}, {408510}}},
            {key = "sham_main", bar = "combat", kind = "weapon", slot = "main", de = "Waffenverzauberung (Waffenhand)", en = "Weapon imbue (main hand)", learn = {8017, 8024, 8033, 8232}},
            {key = "sham_off", bar = "combat", kind = "weapon", slot = "off", de = "Waffenverzauberung (Schildhand)", en = "Weapon imbue (off hand)", learn = {8017, 8024, 8033, 8232}},
        },
        ROGUE = {
            {key = "rogue_main", bar = "combat", def = true, kind = "weapon", slot = "main", de = "Gift (Waffenhand)", en = "Poison (main hand)", learn = {2842}},
            {key = "rogue_off", bar = "combat", def = true, kind = "weapon", slot = "off", de = "Gift (Schildhand)", en = "Poison (off hand)", learn = {2842}},
        },
    },
    -- Rank chains of spells that are no reminder entry of their own (ZenialUI learns them from the player's casts: weapon imbues and
    -- long self-buffs). Same format as `ranks` above, one chain per spell, lowest rank first; the data order is the Classic Era
    -- rank order (wago.tools SpellName and SpellLevels of build 1.60.1.70938). Not used for reminders of ZenialUtility.
    families = {
        MAGE = {
            {key = "mage_amplify", ranks = {{1008, 8455, 10169, 10170}}},
            {key = "mage_dampen", ranks = {{604, 8450, 8451, 10173, 10174}}},
        },
        SHAMAN = {
            {key = "sham_rockbiter", ranks = {{8017, 8018, 8019, 10399, 16314, 16315, 16316}}},
            {key = "sham_flametongue", ranks = {{8024, 8027, 8030, 16339, 16341, 16342}}},
            {key = "sham_frostbrand", ranks = {{8033, 8038, 10456, 16355, 16356}}},
            {key = "sham_windfury", ranks = {{8232, 8235, 10486, 16362}}},
        },
    },
    -- The paladin's lasting blessings one by one (the entry pala_blessing above takes them as one buff): `ranks` the single version,
    -- `also` the greater version, which reaches every member of the target's class; lowest rank first. Light, Salvation and
    -- Sanctuary are missing on purpose: their spells do not exist in WoW Forever (game tables 1.60.1.70790 to 1.60.1.71542).
    blessings = {
        {key = "might", ranks = {{19740, 19834, 19835, 19836, 19837, 19838, 25291}}, also = {25782, 25916}},
        {key = "wisdom", ranks = {{19742, 19850, 19852, 19853, 19854, 25290}}, also = {25894, 25918}},
        {key = "kings", ranks = {{20217}}, also = {25898}},
    },
    -- Which blessing a member gets without a choice of the player, best first. A role goes before the class: TANK for every class,
    -- HEALER for the classes that can heal or fight. A blessing that lowers threat never belongs in here. Hunters: Might only raises
    -- melee attack power in this version.
    blessingOrder = {
        TANK = {"kings", "might"},
        HEALER = {"wisdom", "kings"},
        WARRIOR = {"might", "kings"},
        ROGUE = {"might", "kings"},
        HUNTER = {"kings", "wisdom", "might"},
        SHAMAN = {"might", "kings", "wisdom"},
        DRUID = {"might", "kings", "wisdom"},
        PALADIN = {"might", "kings", "wisdom"},
        PRIEST = {"wisdom", "kings"},
        MAGE = {"wisdom", "kings"},
        WARLOCK = {"wisdom", "kings"},
    },
    -- Group version of a buff -> the item one cast uses up (SpellReagents 1.60.1.71542). Every `also` spell of a group buff and of a
    -- blessing is in here.
    groupReagents = {
        [21562] = 17028, [21564] = 17029, [27681] = 17029, [27683] = 17029,
        [23028] = 17020,
        [21849] = 17021, [21850] = 17026,
        [25782] = 21177, [25916] = 21177, [25894] = 21177, [25918] = 21177, [25898] = 21177,
    },
    -- For every class. Gathering only asks for abilities the character has learned.
    general = {
        {key = "gather_nodes", bar = "general", kind = "tracking", de = "Kräuter oder Erze suchen", en = "Find Herbs or Minerals", tracking = {2383, 8387, 2580, 8388}},
        {key = "gather_treasure", bar = "general", kind = "tracking", de = "Schätze suchen", en = "Find Treasure", tracking = {2481}},
        {key = "camp", bar = "general", exact = true, de = "Lagerboni", en = "Camp Benefits", ranks = {{1229741}}},
    },
    -- Nothing here is on until chosen or used once. Matched by exact spell ID, because many names are generic.
    -- `one`: only one of its kind can be active, so any of them answers for all. One entry holds all strengths of an elixir.
    -- `more`: on the settings page only after the first use, so the page stays short.
    consumables = {
        {key = "food", free = true, de = "Satt (Essen)", en = "Well Fed (food)", ranks = {{19705}}},
        {key = "flask_titans", one = "flask", exact = true, ranks = {{17626}}},
        {key = "flask_wisdom", one = "flask", exact = true, ranks = {{17627}}},
        {key = "flask_power", one = "flask", exact = true, ranks = {{17628}}},
        {key = "flask_chromatic", one = "flask", exact = true, ranks = {{17629}}},
        {key = "flask_accuracy", one = "flask", exact = true, ranks = {{1293740}}},
        {key = "flask_aggression", one = "flask", exact = true, ranks = {{1293741}}},
        {key = "flask_precision", one = "flask", exact = true, ranks = {{1293742}}},
        {key = "flask_swiftness", one = "flask", exact = true, ranks = {{1293743}}},
        {key = "elixir_mongoose", exact = true, ranks = {{17538}}},
        {key = "elixir_giants", exact = true, de = "Elixier der Stärke", en = "Elixir of Strength", ranks = {{2367, 3164, 1250984, 11405}}},
        {key = "elixir_agility", exact = true, de = "Elixier der Beweglichkeit", en = "Elixir of Agility", ranks = {{2374, 3160, 11328, 11334}}},
        {key = "elixir_fortitude", exact = true, de = "Elixier der Seelenstärke", en = "Elixir of Fortitude", ranks = {{2378, 3593, 1250928, 1250931}}},
        {key = "elixir_defense", exact = true, de = "Elixier der Verteidigung", en = "Elixir of Defense", ranks = {{673, 3220, 11349, 11348}}},
        {key = "elixir_arcane", exact = true, de = "Arkanes Elixier", en = "Arcane Elixir", ranks = {{1245244, 1250971, 11390, 17539}}},
        {key = "elixir_fire", exact = true, de = "Elixier der Feuermacht", en = "Elixir of Fire Power", ranks = {{7844, 26276}}},
        {key = "elixir_shadow", exact = true, ranks = {{11474}}},
        {key = "elixir_frost", exact = true, ranks = {{21920}}},
        {key = "elixir_sages", exact = true, de = "Elixier der Weisen", en = "Elixir of the Sages", ranks = {{17535, 1250941}}},
        {key = "elixir_intellect", more = true, exact = true, de = "Elixier der Intelligenz", en = "Elixir of Intellect", ranks = {{3166, 1250988, 1250989, 11396}}},
        {key = "elixir_spirit", more = true, exact = true, de = "Elixier der Willenskraft", en = "Elixir of Spirit", ranks = {{1250974, 1250976, 1250978, 1250979}}},
        {key = "elixir_troll", more = true, exact = true, de = "Trollblutelixier", en = "Troll's Blood Elixir", ranks = {{3219, 3222, 3223, 24361}}},
        {key = "elixir_mageblood", more = true, exact = true, de = "Magierblutelixier", en = "Mageblood Elixir", ranks = {{1250942, 1250944, 24363, 1250948}}},
        {key = "elixir_cleric", more = true, exact = true, de = "Klerikerelixier", en = "Cleric's Elixir", ranks = {{1250922, 1250924, 1250925, 1250926}}},
        {key = "elixir_holy", more = true, exact = true, de = "Elixier der heiligen Kraft", en = "Elixir of Holy Power", ranks = {{1310077}}},
        {key = "elixir_nature", more = true, exact = true, de = "Elixier der Naturmacht", en = "Elixir of Nature Power", ranks = {{1250972}}},
        {key = "elixir_force", more = true, exact = true, de = "Elixier der schwachen Gewalt", en = "Elixir of Minor Force", ranks = {{1245249}}},
        {key = "elixir_brute", more = true, exact = true, de = "Elixier der rohen Gewalt", en = "Elixir of Brute Force", ranks = {{17537}}},
        {key = "elixir_cunning", more = true, exact = true, de = "Elixier der Gerissenheit", en = "Elixir of Cunning", ranks = {{1250918}}},
        {key = "elixir_ferocity", more = true, exact = true, de = "Elixier der Wildheit", en = "Elixir of Ferocity", ranks = {{1250985}}},
        {key = "elixir_grizzly", more = true, exact = true, de = "Elixier des Grizzlybären", en = "Elixir of the Grizzly", ranks = {{1250986}}},
        {key = "elixir_phalanx", more = true, exact = true, de = "Elixier der Phalanx", en = "Elixir of the Phalanx", ranks = {{1250920}}},
        {key = "elixir_regeneration", more = true, exact = true, de = "Elixier der bösartigen Regeneration", en = "Elixir of Wicked Regeneration", ranks = {{1250932}}},
        {key = "elixir_owl", more = true, exact = true, de = "Elixier der Eule", en = "Elixir of the Owl", ranks = {{1250940}}},
        {key = "elixir_whale", more = true, exact = true, de = "Elixier des Wals", en = "Elixir of the Whale", ranks = {{1250981}}},
        {key = "endless_intellect", more = true, exact = true, de = "Elixier der endlosen Intelligenz", en = "Elixir of Endless Intellect", ranks = {{1327736}}},
        {key = "endless_power", more = true, exact = true, de = "Elixier der endlosen Macht", en = "Elixir of Endless Power", ranks = {{1327737}}},
        {key = "endless_healing", more = true, exact = true, de = "Elixier der endlosen Heilung", en = "Elixir of Endless Healing", ranks = {{1327738}}},
        {key = "endless_rapidity", more = true, exact = true, de = "Elixier der endlosen Schnelligkeit", en = "Elixir of Endless Rapidity", ranks = {{1327751}}},
        {key = "endless_opportunity", more = true, exact = true, de = "Elixier der endlosen Möglichkeit", en = "Elixir of Endless Opportunity", ranks = {{1327753}}},
        {key = "endless_mana", more = true, exact = true, de = "Elixier des endlosen Mana", en = "Elixir of Endless Mana", ranks = {{1328032}}},
        {key = "endless_experience", more = true, exact = true, de = "Elixier der endlosen Erfahrung", en = "Elixir of Endless Experience", ranks = {{1328127}}},
        {key = "firewater", more = true, exact = true, de = "Feuerwasser der Winterfelle", en = "Winterfall Firewater", ranks = {{17038}}},
        {key = "arthas", more = true, exact = true, de = "Arthas' Gabe", en = "Gift of Arthas", ranks = {{11371}}},
        {key = "zanza_spirit", more = true, one = "zanza", exact = true, de = "Zanzas Geist", en = "Spirit of Zanza", ranks = {{24382, 30336}}},
        {key = "zanza_sheen", more = true, one = "zanza", exact = true, de = "Zanzas Glanz", en = "Sheen of Zanza", ranks = {{24417, 30331}}},
        {key = "zanza_swiftness", more = true, one = "zanza", exact = true, de = "Zanzas Schnelligkeit", en = "Swiftness of Zanza", ranks = {{24383, 30338}}},
        {key = "blasted_strength", more = true, one = "blasted", exact = true, de = "R.O.I.D.S.", en = "R.O.I.D.S.", ranks = {{10667}}},
        {key = "blasted_stamina", more = true, one = "blasted", exact = true, de = "Lungensaft-Cocktail", en = "Lung Juice Cocktail", ranks = {{10668}}},
        {key = "blasted_agility", more = true, one = "blasted", exact = true, de = "Gemahlene Skorpokinhaltsstoffprobe", en = "Ground Scorpok Assay", ranks = {{10669}}},
        {key = "blasted_intellect", more = true, one = "blasted", exact = true, de = "Zerebralkortexverbund", en = "Cerebral Cortex Compound", ranks = {{10692}}},
        {key = "blasted_spirit", more = true, one = "blasted", exact = true, de = "Muskelmagen-Kaugummi", en = "Gizzard Gum", ranks = {{10693}}},
        {key = "weapon_main", kind = "weapon", slot = "main", de = "Öl oder Stein (Waffenhand)", en = "Oil or stone (main hand)"},
        {key = "weapon_off", kind = "weapon", slot = "off", de = "Öl oder Stein (Schildhand)", en = "Oil or stone (off hand)"},
    },
    -- The spells of sharpening stones, weightstones and weapon oils (items with a temporary enchant in the game tables of build
    -- 1.60.1.71427, without poisons and fishing lures).
    weaponItems = {
        2828, 2829, 2830, 9900, 16138, 22756, 28891, -- sharpening stones
        3112, 3113, 3114, 9903, 16622, -- weightstones
        3594, 3595, 25117, 25118, 25119, 25120, 25121, 25122, 25123, 28898, -- oils
    },
    -- Finished poisons (items): a usable one in the bags lets the poison reminder speak instead of the stone or oil; enough of
    -- them stops the ingredient purchase of ZENIAL Utility.
    poisonItems = {6947, 6949, 6950, 8926, 8927, 8928, 2892, 2893, 8984, 8985, 20844, 3775, 3776, 5237, 6951, 9186, 10918, 10920, 10921, 10922,
        226374, 234444, 217345, 217346, 217347},
    icons = {
        weapon = "Interface\\Icons\\INV_Stone_SharpeningStone_05",
        durability = "Interface\\Icons\\Trade_BlackSmithing",
        bags = "Interface\\Icons\\INV_Misc_Bag_08",
        ammo = "Interface\\Icons\\INV_Ammo_Arrow_02",
        tracking = "Interface\\Icons\\INV_Misc_Spyglass_02",
    },
}
