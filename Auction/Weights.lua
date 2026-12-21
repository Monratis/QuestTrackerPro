-- Quest Tracker Pro, upgrades: the stat weights of our own scale (the "QTP" engine in Score.lua), per class and
-- spec. Crit, hit, haste, expertise, dodge, parry and block are per 1%; dps = melee weapon damage per second,
-- ranged = bows, guns, thrown weapons and wands.
-- hitCap: hit counts up to this percent, what misses against Onyxia (a level 63 boss): 8 for attacks, 16 for
-- spells. Healers have none.
-- Values for the stats GearQuest also weighs follow its shipped sheet (ScoringWeights.generated.lua); spell damage per
-- school, off hand and feral keys are our own.
-- Warriors and rogues: a bow, gun or thrown weapon is a stat stick, so its damage counts for little (without a
-- `ranged` of their own it would weigh as much as their melee damage).
-- Ours too: Survival (Melee), which the sheet has not; Protection warrior crit and hit (the sheet's 42 and 25 made
-- any item with them a huge upgrade); Protection paladin armour (the sheet's 0.2 did the same).
local _, ns = ...

ns.Auction.Weights = {
    WARRIOR = {
        { id = "ARMS", name = "Arms", hitCap = 8,
            w = {
                agi = 0.35, ap = 0.5, armor = 0.02, crit = 8.4, dps = 7, expertise = 4.5, haste = 4, hit = 6.75,
                ranged = 1, sta = 0.25, str = 1,
            } },
        { id = "FURY", name = "Fury", hitCap = 8,
            w = {
                agi = 0.4, ap = 0.55, armor = 0.02, crit = 9.1, dps = 3.41, expertise = 5, haste = 4.5, hit = 7.25,
                offhand = 2.042, ranged = 1, sta = 0.25, str = 1,
            } },
        { id = "PROT", name = "Protection", hitCap = 8,
            w = {
                agi = 0.6, ap = 0.48, armor = 0.06, blockRating = 0.6, blockValue = 0.7, crit = 9, defense = 0.85,
                dodge = 7.8, dps = 1.75, expertise = 3, haste = 1.7, health = 0.1, hit = 10, parry = 9, ranged = 1, sta = 0.9,
                str = 1,
            } },
    },
    PALADIN = {
        { id = "HOLY", name = "Holy",
            w = {
                armor = 0.004, crit = 11.2, dps = 0.086, haste = 5, heal = 1, int = 0.85, mp5 = 1.1, sp = 0.15,
                spi = 0.3, sta = 0.3,
            } },
        { id = "PROT", name = "Protection", hitCap = 8,
            w = {
                agi = 0.4, ap = 0.15, armor = 0.06, blockRating = 0.8, blockValue = 0.45, crit = 4.9, defense = 0.85,
                dodge = 7.8, dps = 0.5, expertise = 1, haste = 2.5, health = 0.091, hit = 3.25, int = 0.2,
                mp5 = 0.2, parry = 9, sp = 0.27, spHoly = 0.19, spi = 0.05, sta = 1, str = 0.3,
            } },
        { id = "RET", name = "Retribution", hitCap = 8,
            w = {
                agi = 0.35, ap = 0.5, armor = 0.015, crit = 7.98, dps = 4.31, expertise = 1.4, haste = 4.7,
                hit = 6.85, int = 0.35, mp5 = 0.35, sp = 0.39, spHoly = 0.419, spi = 0.05, sta = 0.25, str = 1,
            } },
    },
    HUNTER = {
        { id = "BM", name = "Beast Mastery", hitCap = 8,
            w = {
                agi = 1, ap = 0.4, armor = 0.005, crit = 10.92, expertise = 0.4, haste = 6.5, hit = 11, int = 0.15,
                mp5 = 0.05, ranged = 14, rap = 0.4, spi = 0.02, sta = 0.1,
            } },
        { id = "MM", name = "Marksmanship", hitCap = 8,
            w = {
                agi = 1, ap = 0.38, armor = 0.005, crit = 11.9, haste = 6.5, hit = 11.75, int = 0.4, mp5 = 0.05,
                ranged = 14, rap = 0.38, spi = 0.02, sta = 0.1,
            } },
        { id = "SV", name = "Survival", hitCap = 8,
            w = {
                agi = 1, ap = 0.34, armor = 0.005, crit = 11.2, dps = 10, expertise = 1.2, haste = 6.5, hit = 11,
                int = 0.15, mp5 = 0.05, ranged = 6, rap = 0.34, spi = 0.02, sta = 0.1, str = 0.7,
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
                agi = 1, ap = 0.4, armor = 0.005, crit = 12.6, dps = 15, expertise = 1.9, haste = 8.5, hit = 9.25,
                offhand = 2.353, ranged = 1, sta = 0.1, str = 0.35,
            } },
        { id = "COMBAT", name = "Combat", hitCap = 8,
            w = {
                agi = 1, ap = 0.35, armor = 0.005, crit = 11.9, dps = 15, expertise = 1.6, haste = 6.5, hit = 10,
                offhand = 2.679, ranged = 1, sta = 0.1, str = 0.35,
            } },
        { id = "SUB", name = "Subtlety", hitCap = 8,
            w = {
                agi = 1, ap = 0.35, armor = 0.005, crit = 14, dps = 15, expertise = 1.6, haste = 6, hit = 9.25,
                offhand = 1.643, ranged = 1, sta = 0.1, str = 0.35,
            } },
    },
    PRIEST = {
        { id = "DISC", name = "Discipline",
            w = {
                armor = 0.004, crit = 4.9, haste = 4, heal = 1, int = 0.58, mp5 = 2.35, ranged = 7, sp = 0.15,
                spi = 0.55, sta = 0.08,
            } },
        { id = "HOLY", name = "Holy",
            w = {
                armor = 0.004, crit = 5.6, haste = 4, heal = 1, int = 0.55, mp5 = 2.2, ranged = 7, sp = 0.15,
                spi = 0.65, sta = 0.08,
            } },
        { id = "SHADOW", name = "Shadow", hitCap = 16,
            w = {
                armor = 0.004, crit = 9.8, haste = 6, hit = 6.25, int = 0.4, mp5 = 0.3, ranged = 7, sp = 1,
                spShadow = 1, spi = 0.2, sta = 0.1,
            } },
    },
    SHAMAN = {
        { id = "ELE", name = "Elemental", hitCap = 16,
            w = {
                armor = 0.005, crit = 10.5, haste = 6, hit = 6.25, int = 0.45, mp5 = 0.35, sp = 1, spFire = 0.31,
                spNature = 0.69, spi = 0.1, sta = 0.1,
            } },
        { id = "ENH", name = "Enhancement", hitCap = 8,
            w = {
                agi = 0.6, ap = 0.55, armor = 0.005, crit = 11.9, dps = 18, expertise = 1.4, haste = 5.5, hit = 7,
                int = 0.75, mp5 = 0.05, sp = 0.241, spNature = 0.372, sta = 0.15, str = 1.1,
            } },
        { id = "RESTO", name = "Restoration",
            w = {
                armor = 0.005, crit = 4.9, haste = 4, heal = 1, int = 0.55, mp5 = 2.1, sp = 0.15, spi = 0.35,
                sta = 0.1,
            } },
    },
    MAGE = {
        { id = "ARCANE", name = "Arcane", hitCap = 16,
            w = {
                armor = 0.004, crit = 9.8, haste = 5.5, hit = 6.25, int = 0.5, mp5 = 0.3, ranged = 7, sp = 1,
                spArcane = 0.6, spFire = 0.3, spFrost = 0.4, spi = 0.1, sta = 0.1,
            } },
        { id = "FIRE", name = "Fire", hitCap = 16,
            w = {
                armor = 0.004, crit = 11.9, haste = 5.5, hit = 6.25, int = 0.45, mp5 = 0.3, ranged = 7, sp = 1,
                spFire = 1, spi = 0.1, sta = 0.1,
            } },
        { id = "FROST", name = "Frost", hitCap = 16,
            w = {
                armor = 0.004, crit = 9.1, haste = 5.5, hit = 6.25, int = 0.45, mp5 = 0.3, ranged = 7, sp = 1,
                spFrost = 1, spi = 0.1, sta = 0.1,
            } },
    },
    WARLOCK = {
        { id = "AFFLI", name = "Affliction", hitCap = 16,
            w = {
                armor = 0.004, crit = 9.8, haste = 5, hit = 6.25, int = 0.4, mp5 = 0.3, ranged = 7, sp = 1,
                spShadow = 1, spi = 0.28, sta = 0.18,
            } },
        { id = "DEMO", name = "Demonology", hitCap = 16,
            w = {
                armor = 0.004, crit = 9.1, haste = 5, hit = 6.25, int = 0.4, mp5 = 0.3, ranged = 7, sp = 1,
                spFire = 0.2, spShadow = 0.9, spi = 0.15, sta = 0.2,
            } },
        { id = "DESTRO", name = "Destruction", hitCap = 16,
            w = {
                armor = 0.004, crit = 13.3, haste = 5, hit = 6.25, int = 0.4, mp5 = 0.3, ranged = 7, sp = 1,
                spFire = 0.5, spShadow = 0.8, spi = 0.15, sta = 0.18,
            } },
    },
    DRUID = {
        { id = "BALANCE", name = "Balance", hitCap = 16,
            w = {
                armor = 0.004, crit = 9.8, haste = 6, hit = 6, int = 0.4, mp5 = 0.3, sp = 1, spArcane = 0.68,
                spNature = 0.32, spi = 0.1, sta = 0.1,
            } },
        { id = "CAT", name = "Feral (Cat)", hitCap = 8,
            w = {
                agi = 1, ap = 0.35, armor = 0.006, crit = 11.9, dps = 4.9, expertise = 1.3, feralAp = 0.477,
                haste = 6, hit = 6.5, sta = 0.12, str = 0.7,
            } },
        { id = "BEAR", name = "Feral (Bear)", hitCap = 8,
            w = {
                agi = 0.55, ap = 0.18, armor = 0.1, crit = 8.12, defense = 0.85, dodge = 8.4, dps = 4.9,
                expertise = 1.2, feralAp = 0.229, haste = 1, health = 0.083, hit = 4.4, sta = 0.72, str = 0.35,
            } },
        { id = "RESTO", name = "Restoration",
            w = {
                armor = 0.004, crit = 4.9, haste = 4, heal = 1, int = 0.55, mp5 = 2.2, sp = 0.15, spi = 0.4,
                sta = 0.08,
            } },
    },
}
