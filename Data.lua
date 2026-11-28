-- Waylaid Crates: fill one with any ONE of its bundles, seal it, and hand it in at your faction's trade camp
-- (Three Corners in Redridge / outside the Crossroads) for Merchant's Favor. Raw goods (herbs, ore, textiles,
-- curiosities) seal as a common crate; made goods (fabrics, ingots, parts) as an uncommon one, which pays double.
-- Item IDs, bundles and favor from FojjiCore: Professions (Data/Favor.lua). favor = nil: not known yet; the addon
-- then guesses 20 (raw) or 40 (made) and marks it, until you set the real value with /waylaid favor.
local _, ns = ...
ns.Crates = {
    { id = 248682, name = "Apprentice Herbs", tier = "Apprentice", made = false, favor = 5, level = 10, bundles = { { 2447, 20 }, { 765, 20 }, { 2449, 10 }, { 785, 10 }, { 2450, 10 } } },
    { id = 248683, name = "Apprentice Ore", tier = "Apprentice", made = false, favor = 5, level = 10, bundles = { { 2770, 20 }, { 2771, 20 } } },
    { id = 248684, name = "Apprentice Textiles", tier = "Apprentice", made = false, favor = 5, level = 10, bundles = { { 2589, 40 }, { 2318, 20 } } },
    { id = 248685, name = "Apprentice Curiosities", tier = "Apprentice", made = false, favor = 5, level = 10, bundles = { { 10940, 20 }, { 10939, 4 }, { 10978, 6 }, { 11084, 2 } } },
    { id = 248686, name = "Journeyman Herbs", tier = "Journeyman", made = false, favor = 10, level = 10, bundles = { { 3820, 10 }, { 2453, 10 }, { 3355, 10 }, { 3369, 10 }, { 3356, 10 } } },
    { id = 248687, name = "Journeyman Ore", tier = "Journeyman", made = false, favor = 10, level = 10, bundles = { { 2775, 10 }, { 2772, 20 } } },
    { id = 248688, name = "Journeyman Textiles", tier = "Journeyman", made = false, favor = 10, level = 10, bundles = { { 2592, 20 }, { 4306, 40 }, { 2319, 20 } } },
    { id = 248689, name = "Journeyman Curiosities", tier = "Journeyman", made = false, favor = 10, level = 10, bundles = { { 11083, 20 }, { 11082, 4 }, { 11138, 6 }, { 11139, 2 } } },
    { id = 248690, name = "Earthly Expert Herbs", tier = "Expert", made = false, favor = 15, level = 20, bundles = { { 3357, 20 }, { 3818, 10 }, { 3821, 10 }, { 3358, 10 } } },
    { id = 248691, name = "Flowering Expert Herbs", tier = "Expert", made = false, favor = 15, level = 20, bundles = { { 3819, 10 }, { 4625, 10 }, { 8831, 20 }, { 8836, 10 } } },
    { id = 248692, name = "Expert Ore", tier = "Expert", made = false, favor = 15, level = 20, bundles = { { 2776, 10 }, { 3858, 20 } } },
    { id = 248693, name = "Expert Textiles", tier = "Expert", made = false, favor = 15, level = 20, bundles = { { 4338, 40 }, { 4234, 20 } } },
    { id = 248694, name = "Expert Curiosities", tier = "Expert", made = false, favor = 15, level = 20, bundles = { { 11137, 20 }, { 11135, 4 }, { 11177, 6 }, { 11178, 2 } } },
    { id = 248695, name = "Earthly Artisan Herbs", tier = "Artisan", made = false, favor = nil, level = 35, bundles = { { 13464, 10 }, { 8838, 20 }, { 8839, 10 }, { 8845, 10 }, { 8846, 10 } } },
    { id = 248696, name = "Flowering Artisan Herbs", tier = "Artisan", made = false, favor = nil, level = 35, bundles = { { 13463, 20 }, { 13465, 20 }, { 13466, 20 }, { 13467, 20 } } },
    { id = 248697, name = "Artisan Ore", tier = "Artisan", made = false, favor = nil, level = 35, bundles = { { 7911, 10 }, { 10620, 20 }, { 11370, 20 } } },
    { id = 248698, name = "Artisan Textiles", tier = "Artisan", made = false, favor = nil, level = 35, bundles = { { 14047, 40 }, { 4304, 20 }, { 8170, 20 } } },
    { id = 248699, name = "Artisan Curiosities", tier = "Artisan", made = false, favor = nil, level = 35, bundles = { { 11176, 20 }, { 11175, 4 }, { 14343, 6 }, { 14344, 2 } } },
    { id = 248702, name = "Apprentice Fabrics", tier = "Apprentice", made = true, favor = 10, level = 10, bundles = { { 4231, 2 }, { 2996, 20 } } },
    { id = 248703, name = "Apprentice Ingots", tier = "Apprentice", made = true, favor = 10, level = 10, bundles = { { 2840, 20 }, { 3576, 20 }, { 2841, 10 } } },
    { id = 248704, name = "Apprentice Parts", tier = "Apprentice", made = true, favor = 10, level = 10, bundles = { { 4359, 16 }, { 4361, 16 }, { 4363, 4 } } },
    { id = 248705, name = "Journeyman Fabrics", tier = "Journeyman", made = true, favor = 20, level = 10, bundles = { { 2997, 6 }, { 4305, 10 }, { 4233, 2 } } },
    { id = 248706, name = "Journeyman Ingots", tier = "Journeyman", made = true, favor = 20, level = 10, bundles = { { 2842, 10 }, { 3575, 20 } } },
    { id = 248707, name = "Journeyman Parts", tier = "Journeyman", made = true, favor = 20, level = 10, bundles = { { 4371, 8 }, { 4375, 7 }, { 4382, 4 }, { 10558, 45 } } },
    { id = 248708, name = "Expert Fabrics", tier = "Expert", made = true, favor = 30, level = 20, bundles = { { 4339, 8 }, { 4236, 2 } } },
    { id = 248709, name = "Expert Ingots", tier = "Expert", made = true, favor = 30, level = 20, bundles = { { 3860, 20 }, { 3859, 15 }, { 3577, 10 } } },
    { id = 248710, name = "Expert Parts", tier = "Expert", made = true, favor = 30, level = 20, bundles = { { 4387, 8 }, { 10559, 5 }, { 10560, 12 }, { 10561, 5 } } },
    { id = 248711, name = "Artisan Fabrics", tier = "Artisan", made = true, favor = nil, level = 35, bundles = { { 14048, 8 }, { 8172, 2 } } },
    { id = 248712, name = "Artisan Ingots", tier = "Artisan", made = true, favor = nil, level = 35, bundles = { { 11371, 2 }, { 6037, 10 }, { 12359, 20 } } },
    { id = 248713, name = "Artisan Parts", tier = "Artisan", made = true, favor = nil, level = 35, bundles = { { 15994, 5 }, { 18631, 5 }, { 16000, 2 } } },
}
