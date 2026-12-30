-- Poop Tycoon settings. Change prices, odds, values, IDs and codes here.
local Config = {}

----------------------------------------------------------------
-- Monetization IDs (created off sale on 2026-12-12; turn them on sale in Creator Hub > Monetization)
----------------------------------------------------------------
Config.Passes = {
	DoubleCash = { Id = 2120853474, Name = "2x Cash", Price = 199, Desc = "Double cash from every poop, forever." },
	AutoPlunge = { Id = 2121783356, Name = "Auto-Plunge", Price = 99, Desc = "Your toilets never clog." },
	VIP = { Id = 2122269460, ProductId = 3744770193, Name = "VIP Golden Throne", Price = 299, Desc = "+10% cash, VIP Lounge access (Cash Fountain + Lucky Throne), a golden throne and a VIP tag." },
	Luck = { Id = 2121639471, Name = "Extra Rare Luck", Price = 249, Desc = "Rare poops drop twice as often." },
	FastConveyors = { Id = 2122167349, Name = "Fast Conveyors", Price = 99, Desc = "Conveyors 2x faster and toilets drop 25% faster." },
}
Config.Products = {
	SmallCash = { Id = 3744772834, OldId = 3743904071, Name = "Small Cash Pack", Price = 49 },
	BigCash = { Id = 3744773573, OldId = 3743904082, Name = "Large Cash Pack", Price = 199 },
	Laxative = { Id = 3743904093, Name = "Instant Laxative Boost", Price = 25, Desc = "2x drop speed for 10 minutes." },
	Egg = { Id = 3743904201, Name = "Rare Poop Egg", Price = 49, Desc = "Drops one random rare-or-better poop on your conveyor." },
	Nuke = { Id = 3743904210, Name = "Nuke Flush", Price = 99, Desc = "Poop rain for the WHOLE server, with a shoutout to you." },
}
-- Rare Poop Egg odds (shown to players before they buy; must add to 100)
Config.EggOdds = { { "Golden Poop", 70 }, { "Rainbow Poop", 25 }, { "Skibidi Poop", 4 }, { "Tung Tung Tung Sahur Poop", 1 } }

Config.GroupId = 0 -- your Roblox group ID; members get +10% cash
Config.GroupBonus = 0.10

-- Codes (case-insensitive). Types: Cash (Amount), Laxative (Minutes), Luck (Minutes)
Config.Codes = {
	SIGMAFLUSH = { Type = "Laxative", Minutes = 10 },
	POOPTYCOON = { Type = "Cash", Amount = 250 },
	SKIBIDI = { Type = "Luck", Minutes = 10 },
}

----------------------------------------------------------------
-- Economy
----------------------------------------------------------------
Config.MaxDropsPerPlot = 70
Config.PoopLifetime = 45
Config.AutosaveInterval = 60
Config.RebirthBonus = 0.25 -- +25% cash per rebirth
Config.ClogChance = 0.006 -- chance per drop that a toilet clogs
Config.PlungeReward = 15 -- a plunge pays this many of that toilet's poops
Config.SepticMaxHours = 8
Config.SepticEfficiency = 0.5
Config.StealMinRarity = 3 -- Golden and up can be stolen

-- Build order (linear). ButtonPos is local to the plot.
local NEXT = Vector3.new(-10, 0, 18)
Config.Items = {
	{ Id = "Toilet1", Name = "Broken Porta-Potty", Price = 0 },
	{ Id = "Conveyor", Name = "Wooden Conveyor", Price = 25, Requires = "Toilet1", ButtonPos = NEXT },
	{ Id = "Toilet2", Name = "2nd Toilet", Price = 100, Requires = "Conveyor", ButtonPos = NEXT },
	{ Id = "Toilet3", Name = "3rd Toilet", Price = 250, Requires = "Toilet2", ButtonPos = NEXT },
	{ Id = "Squisher", Name = "Poop Squisher (x1.5)", Price = 500, Requires = "Toilet3", ButtonPos = NEXT },
	{ Id = "Walls", Name = "Walls + Floor + Door", Price = 800, Requires = "Squisher", ButtonPos = NEXT },
	{ Id = "GoldToilet", Name = "Gold Toilet (x3 poop)", Price = 2000, Requires = "Walls", ButtonPos = NEXT },
	{ Id = "Fertilizer", Name = "Fertilizer Factory (x2)", Price = 5000, Requires = "GoldToilet", ButtonPos = NEXT },
	{ Id = "Upstairs", Name = "Upstairs + VIP Bathroom", Price = 12000, Requires = "Fertilizer", ButtonPos = NEXT },
	{ Id = "Septic", Name = "Septic Tank (offline cash)", Price = 25000, Requires = "Upstairs", ButtonPos = NEXT },
	{ Id = "Rocket", Name = "Rocket Toilet (x5)", Price = 100000, Requires = "Septic", ButtonPos = NEXT },
	{ Id = "SigmaSewer", Name = "THE SIGMA SEWER (unlocks Rebirth)", Price = 500000, Requires = "Rocket", ButtonPos = NEXT },
}

-- Rarities, most common first. Weight = % chance (adds to 100). Luck multiplies every weight after the first.
Config.Poops = {
	{ Name = "Regular Turd", Rarity = "Common", Value = 1, Weight = 84.6, Color = Color3.fromRGB(110, 70, 35), Material = Enum.Material.SmoothPlastic },
	{ Name = "Corn Poop", Rarity = "Uncommon", Value = 5, Weight = 12, Color = Color3.fromRGB(140, 95, 40), Material = Enum.Material.Pebble, Spots = Color3.fromRGB(245, 210, 60) },
	{ Name = "Golden Poop", Rarity = "Rare", Value = 50, Weight = 2.7, Color = Color3.fromRGB(255, 200, 40), Material = Enum.Material.Foil, Sparkle = true },
	{ Name = "Rainbow Poop", Rarity = "Epic", Value = 250, Weight = 0.6, Color = Color3.fromRGB(255, 100, 200), Material = Enum.Material.Neon, Sparkle = true, Rainbow = true },
	{ Name = "Skibidi Poop", Rarity = "Legendary", Value = 1000, Weight = 0.08, Color = Color3.fromRGB(235, 235, 245), Material = Enum.Material.Glass, Sparkle = true, Sings = true },
	{ Name = "Tung Tung Tung Sahur Poop", Rarity = "Mythic", Value = 5000, Weight = 0.0199, Color = Color3.fromRGB(160, 110, 60), Material = Enum.Material.Wood, Sparkle = true, Bonks = true },
	{ Name = "Ohio Poop", Rarity = "Secret", Value = 1000000, Weight = 0.0001, Color = Color3.fromRGB(20, 20, 20), Material = Enum.Material.Neon, Sparkle = true, Glitch = true },
}
Config.RarityColors = {
	Common = Color3.fromRGB(190, 160, 120), Uncommon = Color3.fromRGB(120, 230, 120), Rare = Color3.fromRGB(90, 170, 255),
	Epic = Color3.fromRGB(200, 110, 255), Legendary = Color3.fromRGB(255, 200, 40), Mythic = Color3.fromRGB(255, 70, 70), Secret = Color3.fromRGB(40, 255, 220),
}

-- Poop Index rows: collect every poop in a row for a permanent cash bonus
Config.IndexRows = {
	{ Name = "Basic Brown", Poops = { "Regular Turd", "Corn Poop", "Golden Poop" }, Bonus = 0.10 },
	{ Name = "Fancy Flush", Poops = { "Rainbow Poop", "Skibidi Poop" }, Bonus = 0.20 },
	{ Name = "Brainrot Royalty", Poops = { "Tung Tung Tung Sahur Poop", "Ohio Poop" }, Bonus = 0.50 },
}

-- Plot themes unlocked by rebirths
Config.Themes = {
	{ Rebirths = 0, Name = "Empty Lot", Floor = Color3.fromRGB(150, 150, 140), FloorMat = Enum.Material.Concrete, Wall = Color3.fromRGB(235, 225, 205), WallMat = Enum.Material.Brick },
	{ Rebirths = 1, Name = "Gas Station Bathroom", Floor = Color3.fromRGB(190, 195, 150), FloorMat = Enum.Material.Pebble, Wall = Color3.fromRGB(170, 175, 120), WallMat = Enum.Material.Pebble },
	{ Rebirths = 3, Name = "Fancy Hotel Restroom", Floor = Color3.fromRGB(245, 240, 230), FloorMat = Enum.Material.Marble, Wall = Color3.fromRGB(230, 200, 120), WallMat = Enum.Material.Marble },
	{ Rebirths = 5, Name = "Sewer Kingdom", Floor = Color3.fromRGB(60, 80, 60), FloorMat = Enum.Material.Slate, Wall = Color3.fromRGB(70, 90, 70), WallMat = Enum.Material.Cobblestone },
	{ Rebirths = 10, Name = "Space Toilet Station", Floor = Color3.fromRGB(40, 45, 70), FloorMat = Enum.Material.DiamondPlate, Wall = Color3.fromRGB(70, 80, 120), WallMat = Enum.Material.Metal },
	{ Rebirths = 20, Name = "Brainrot Dimension", Floor = Color3.fromRGB(150, 60, 255), FloorMat = Enum.Material.Neon, Wall = Color3.fromRGB(255, 80, 200), WallMat = Enum.Material.Foil },
}

-- Daily Flush spin rewards (Weight = % chance)
Config.DailyRewards = {
	{ Type = "Cash", Label = "Cash pile", Weight = 50 },
	{ Type = "Laxative", Label = "Laxative Boost (10 min)", Minutes = 10, Weight = 30 },
	{ Type = "Luck", Label = "Rare Luck (10 min)", Minutes = 10, Weight = 15 },
	{ Type = "BigCash", Label = "MEGA cash pile", Weight = 5 },
}

-- Server events
Config.EventInterval = 15 * 60
Config.Events = {
	{ Id = "PoopRain", Name = "POOP RAIN", Desc = "Poop is falling at the hub! Click it for cash!", Duration = 60 },
	{ Id = "GoldenHour", Name = "GOLDEN HOUR", Desc = "Rare poops are 3x more likely!", Duration = 300 },
	{ Id = "Overflow", Name = "SEWER OVERFLOW", Desc = "All poop sells for 2x!", Duration = 180 },
}

-- Sounds (Roblox audio asset IDs)
Config.Sounds = {
	Fart = { "rbxassetid://140185787227440", "rbxassetid://138132180123464", "rbxassetid://140335089989960" },
	Flush = "rbxassetid://116759736098379",
	Buy = "rbxassetid://106979530295524",
	Bonk = "rbxassetid://132937320140224",
	Fanfare = "rbxassetid://9067124098",
	Music = { "rbxassetid://1839886142", "rbxassetid://1841004684" },
}

----------------------------------------------------------------
function Config.GetItem(id)
	for i, item in Config.Items do
		if item.Id == id then
			return item, i
		end
	end
	return nil
end

function Config.GetPoop(name)
	for i, p in Config.Poops do
		if p.Name == name then
			return p, i
		end
	end
	return nil
end

function Config.ThemeFor(rebirths)
	local best = Config.Themes[1]
	for _, t in Config.Themes do
		if rebirths >= t.Rebirths then
			best = t
		end
	end
	return best
end

function Config.FormatCash(n)
	n = math.floor(n)
	local suffixes = { "", "K", "M", "B", "T", "Qd" }
	if n >= 1e6 then
		local i = 1
		local v = n
		while v >= 1000 and i < #suffixes do
			v /= 1000
			i += 1
		end
		return string.format("$%.2f%s", v, suffixes[i])
	end
	local s = tostring(n)
	local formatted = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	if formatted:sub(1, 1) == "," then
		formatted = formatted:sub(2)
	end
	return "$" .. formatted
end

function Config.FormatOdds(pct)
	if pct >= 1 then
		return string.format("%.1f%%", pct)
	elseif pct >= 0.01 then
		return string.format("%.2f%%", pct)
	end
	return "1 in " .. math.floor(100 / pct + 0.5)
end

-- Wall colors players can pick from the Paint menu (index 0 = theme default)
Config.WallColors = {
	{ Name = "Cherry", Color = Color3.fromRGB(220, 50, 60) },
	{ Name = "Orange", Color = Color3.fromRGB(255, 140, 30) },
	{ Name = "Sunny", Color = Color3.fromRGB(255, 215, 50) },
	{ Name = "Lime", Color = Color3.fromRGB(120, 220, 60) },
	{ Name = "Mint", Color = Color3.fromRGB(90, 230, 180) },
	{ Name = "Sky", Color = Color3.fromRGB(80, 180, 255) },
	{ Name = "Royal", Color = Color3.fromRGB(60, 80, 220) },
	{ Name = "Grape", Color = Color3.fromRGB(150, 70, 230) },
	{ Name = "Bubblegum", Color = Color3.fromRGB(255, 120, 200) },
	{ Name = "Chocolate", Color = Color3.fromRGB(110, 70, 40) },
	{ Name = "Snow", Color = Color3.fromRGB(245, 245, 250) },
	{ Name = "Midnight", Color = Color3.fromRGB(35, 35, 45) },
}

-- Workers you hire with in-game cash (kept through rebirth)
Config.Workers = {
	{ Id = "Janitor", Name = "Janitor", Price = 15000, Desc = "Plunges clogged toilets for you.", Color = Color3.fromRGB(80, 140, 255) },
	{ Id = "Scooper", Name = "Poop Scooper", Price = 40000, Desc = "Sells poop that gets stuck or falls off the belt.", Color = Color3.fromRGB(120, 200, 80) },
	{ Id = "Mechanic", Name = "Toilet Mechanic", Price = 150000, Desc = "Toilets drop 20% faster.", Color = Color3.fromRGB(255, 150, 40) },
	{ Id = "Manager", Name = "Sales Manager", Price = 500000, Desc = "+15% cash from every sale.", Color = Color3.fromRGB(60, 60, 70) },
	{ Id = "Plumber", Name = "Lucky Plumber", Price = 1500000, Desc = "+50% luck for rare poops.", Color = Color3.fromRGB(220, 50, 60) },
}
-- Poop Bag and Auction House
Config.BagMinRarity = 3 -- Golden or better goes in your bag when you click it
Config.BagMax = 50
Config.AuctionMaxListings = 5
Config.AuctionFee = 0.05
Config.QuickSellMult = 10 -- quick sell pays rarity value x this x your cash multiplier

return Config
