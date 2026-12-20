-- Quest Tracker Pro, upgrades: the stat weights of our own scale (the "QTP" engine in Score.lua), per class and
-- spec. Crit, hit, haste, expertise, dodge, parry and block are per 1%; dps = melee weapon damage per second,
-- ranged = bows, guns, thrown weapons and wands.
-- hitCap: hit counts up to this percent, what misses against Onyxia (a level 63 boss): 8 for attacks, 16 for
-- spells. Healers have none.
local _, ns = ...

ns.Auction.Weights = {
    WARRIOR = {
        { id = "ARMS", name = "Arms", hitCap = 8,
            w = {
                agi = 0.747, ap = 0.5, armor = 0.01, crit = 14.866, dps = 7.548, expertise = 6.94, haste = 3.863,
                hit = 12.427, ranged = 0.2, sta = 0.2, str = 1,
            } },
        { id = "FURY", name = "Fury", hitCap = 8,
            w = {
                agi = 0.908, ap = 0.5, armor = 0.01, crit = 7.525, dps = 4.313, expertise = 8.564, haste = 3.896,
                hit = 6.298, offhand = 2.042, ranged = 0.2, sta = 0.2, str = 1,
            } },
        { id = "PROT", name = "Protection", hitCap = 8,
            w = {
                agi = 0.425, ap = 0.15, armor = 0.031, blockRating = 2.37, blockValue = 0.473, crit = 3.333,
                defense = 0.504, dodge = 4.278, dps = 1.045, expertise = 10.602, haste = 2.045, health = 0.1,
                hit = 5.137, parry = 4.413, ranged = 0.2, sta = 1, str = 0.324,
            } },
    },
    PALADIN = {
        { id = "HOLY", name = "Holy",
            w = {
                armor = 0.005, crit = 7.715, dps = 0.3, haste = 8.625, heal = 1, int = 1.253, mp5 = 1.963, sp = 0.15,
                spi = 0.368, sta = 0.15,
            } },
        { id = "PROT", name = "Protection", hitCap = 8,
            w = {
                agi = 0.518, ap = 0.075, armor = 0.032, blockRating = 3.496, blockValue = 0.204, crit = 2.389,
                defense = 0.931, dodge = 5.495, dps = 1.049, expertise = 6.775, haste = 1.27, health = 0.091,
                hit = 4.896, int = 0.33, mp5 = 0.306, parry = 5.772, sp = 0.27, spHoly = 0.19, spi = 0.108, sta = 1,
                str = 0.188,
            } },
        { id = "RET", name = "Retribution", hitCap = 8,
            w = {
                agi = 0.629, ap = 0.455, armor = 0.01, crit = 13.553, dps = 6.515, expertise = 4.78, haste = 4.08,
                hit = 7.364, int = 0.62, mp5 = 1.089, sp = 0.39, spHoly = 0.419, spi = 0.05, sta = 0.2, str = 1,
            } },
    },
    HUNTER = {
        { id = "BM", name = "Beast Mastery", hitCap = 8,
            w = {
                agi = 1, ap = 0.383, armor = 0.01, crit = 12.455, expertise = 0.434, haste = 4.545, hit = 12.523,
                int = 0.375, mp5 = 0.965, ranged = 4.5, rap = 0.383, spi = 0.035, sta = 0.1,
            } },
        { id = "MM", name = "Marksmanship", hitCap = 8,
            w = {
                agi = 1, ap = 0.382, armor = 0.01, crit = 12.319, haste = 5.378, hit = 11.104, int = 0.413,
                mp5 = 0.981, ranged = 4.5, rap = 0.382, spi = 0.035, sta = 0.1,
            } },
        { id = "SV", name = "Survival", hitCap = 8,
            w = {
                agi = 1, ap = 0.412, armor = 0.01, crit = 11.676, dps = 5.5, expertise = 0.834, haste = 4.856,
                hit = 10.19, int = 0.461, mp5 = 1.16, ranged = 4.5, rap = 0.24, spi = 0.035, sta = 0.1, str = 0.375,
            } },
        { id = "SVMELEE", name = "Survival (Melee)",
            w = {
                agi = 1, ap = 0.578, armor = 0.01, crit = 14.49, dps = 3.76, expertise = 15.619, haste = 5.926,
                hit = 11.182, int = 0.631, mp5 = 1.33, offhand = 1.853, ranged = 0.883, rap = 0.164, spi = 0.4,
                sta = 0.2, str = 0.414,
            } },
    },
    ROGUE = {
        { id = "ASSA", name = "Assassination", hitCap = 8,
            w = {
                agi = 1, ap = 0.593, armor = 0.01, crit = 11.651, dps = 4.6, expertise = 7.714, haste = 4.2,
                hit = 8.392, offhand = 2.353, ranged = 0.3, sta = 0.1, str = 0.593,
            } },
        { id = "COMBAT", name = "Combat", hitCap = 8,
            w = {
                agi = 1, ap = 0.657, armor = 0.01, crit = 9.84, dps = 5.624, expertise = 7.381, haste = 7.959,
                hit = 7.974, offhand = 2.679, ranged = 0.3, sta = 0.1, str = 0.657,
            } },
        { id = "SUB", name = "Subtlety", hitCap = 8,
            w = {
                agi = 1, ap = 0.637, armor = 0.01, crit = 10.672, dps = 5.046, expertise = 6.585, haste = 4.525,
                hit = 8.844, offhand = 1.643, ranged = 0.3, sta = 0.1, str = 0.637,
            } },
    },
    PRIEST = {
        { id = "DISC", name = "Discipline",
            w = {
                armor = 0.002, crit = 4.228, haste = 5.179, heal = 1, int = 0.984, mp5 = 3.784, ranged = 1.1, sp = 0.15,
                spi = 1.183, sta = 0.15,
            } },
        { id = "HOLY", name = "Holy",
            w = {
                armor = 0.002, crit = 6.447, haste = 4.974, heal = 1, int = 0.892, mp5 = 2.447, ranged = 1.1, sp = 0.15,
                spi = 1.016, sta = 0.15,
            } },
        { id = "SHADOW", name = "Shadow", hitCap = 16,
            w = {
                armor = 0.01, crit = 10.924, haste = 11.132, hit = 11.305, int = 0.239, mp5 = 0.65, ranged = 1.1,
                sp = 1, spShadow = 1, spi = 0.205, sta = 0.1,
            } },
    },
    SHAMAN = {
        { id = "ELE", name = "Elemental", hitCap = 16,
            w = {
                armor = 0.01, crit = 6.409, dps = 0.3, haste = 6.614, hit = 12.116, int = 0.38, mp5 = 0.948, sp = 1,
                spFire = 0.31, spNature = 0.69, spi = 0.095, sta = 0.1,
            } },
        { id = "ENH", name = "Enhancement", hitCap = 8,
            w = {
                agi = 0.472, ap = 0.5, armor = 0.01, crit = 14.443, dps = 6.45, expertise = 12.674, haste = 8.407,
                hit = 6.324, int = 0.778, mp5 = 0.523, sp = 0.241, spNature = 0.372, spi = 0.4, sta = 0.2, str = 1,
            } },
        { id = "RESTO", name = "Restoration",
            w = {
                armor = 0.005, crit = 4.583, dps = 0.3, haste = 9.753, heal = 1, int = 0.831, mp5 = 2.349, sp = 0.15,
                spi = 0.734, sta = 0.15,
            } },
    },
    MAGE = {
        { id = "ARCANE", name = "Arcane", hitCap = 16,
            w = {
                armor = 0.002, crit = 9.098, haste = 5.119, hit = 6.605, int = 0.61, mp5 = 0.612, ranged = 1.1,
                sp = 1, spArcane = 0.6, spFire = 0.3, spFrost = 0.4, spi = 0.4, sta = 0.1,
            } },
        { id = "FIRE", name = "Fire", hitCap = 16,
            w = {
                armor = 0.002, crit = 8.768, haste = 6.042, hit = 6.845, int = 0.445, mp5 = 0.617, ranged = 1.1,
                sp = 1, spFire = 1, spi = 0.083, sta = 0.1,
            } },
        { id = "FROST", name = "Frost", hitCap = 16,
            w = {
                armor = 0.002, crit = 7.865, haste = 5.967, hit = 13.563, int = 0.41, mp5 = 0.661, ranged = 1.1,
                sp = 1, spFrost = 1, spi = 0.08, sta = 0.1,
            } },
    },
    WARLOCK = {
        { id = "AFFLI", name = "Affliction", hitCap = 16,
            w = {
                armor = 0.002, crit = 7.745, haste = 6.137, hit = 6.23, int = 0.4, mp5 = 1.256, ranged = 1.1, sp = 1,
                spShadow = 1, spi = 0.288, sta = 0.14,
            } },
        { id = "DEMO", name = "Demonology", hitCap = 16,
            w = {
                armor = 0.002, crit = 5.685, haste = 3.564, hit = 8.951, int = 0.4, mp5 = 0.65, ranged = 1.1, sp = 1,
                spFire = 0.2, spShadow = 0.9, spi = 0.4, sta = 0.15,
            } },
        { id = "DESTRO", name = "Destruction", hitCap = 16,
            w = {
                armor = 0.002, crit = 6.854, haste = 7.117, hit = 8.333, int = 0.37, mp5 = 0.475, ranged = 1.1,
                sp = 1, spFire = 0.5, spShadow = 0.8, spi = 0.2, sta = 0.14,
            } },
    },
    DRUID = {
        { id = "BALANCE", name = "Balance", hitCap = 16,
            w = {
                armor = 0.01, crit = 9.094, haste = 8.758, hit = 10.858, int = 0.39, mp5 = 0.733, sp = 1,
                spArcane = 0.68, spNature = 0.32, spi = 0.4, sta = 0.1,
            } },
        { id = "CAT", name = "Feral (Cat)", hitCap = 8,
            w = {
                agi = 1, ap = 0.477, armor = 0.01, crit = 10.685, dps = 3.722, expertise = 6.182, feralAp = 0.477,
                haste = 5.103, hit = 6.182, sta = 0.2, str = 1.048,
            } },
        { id = "BEAR", name = "Feral (Bear)", hitCap = 8,
            w = {
                agi = 0.585, ap = 0.229, armor = 0.172, crit = 4.925, defense = 0.981, dodge = 5.151, dps = 3.201,
                expertise = 10.332, feralAp = 0.229, haste = 7.259, health = 0.083, hit = 4.043, sta = 1, str = 0.457,
            } },
        { id = "RESTO", name = "Restoration",
            w = {
                armor = 0.005, crit = 3.874, haste = 3.626, heal = 1, int = 0.688, mp5 = 2.5, sp = 0.15, spi = 0.899, sta = 0.15,
            } },
    },
}
