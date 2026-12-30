-- Poop Tycoon server: plots, droppers, processing, selling, rebirth, index, clogs, boosts,
-- steal mode, daily spin, codes, events, monetization, saving and global leaderboards.
local Players = game:GetService("Players")
local DataStoreService = game:GetService("DataStoreService")
local MarketplaceService = game:GetService("MarketplaceService")
local PolicyService = game:GetService("PolicyService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local TweenService = game:GetService("TweenService")
local HttpService = game:GetService("HttpService")
local Debris = game:GetService("Debris")

local Config = require(ReplicatedStorage:WaitForChild("PoopTycoonConfig"))
local Remotes = ReplicatedStorage:WaitForChild("PoopRemotes")
local Templates = ServerStorage:WaitForChild("TycoonItems")
local PlungerTemplate = ServerStorage:WaitForChild("Plunger")
local Tycoons = workspace:WaitForChild("Tycoons")
local Hub = workspace:WaitForChild("PoopHub")
local RainDrops = workspace:WaitForChild("RainDrops")

local store = DataStoreService:GetDataStore("PoopTycoon_v1")
local boards = {
	Poop = DataStoreService:GetOrderedDataStore("PoopTycoon_PoopSold_v1"),
	Rebirths = DataStoreService:GetOrderedDataStore("PoopTycoon_Rebirths_v1"),
	Rarest = DataStoreService:GetOrderedDataStore("PoopTycoon_Rarest_v1"),
	ObbyWins = DataStoreService:GetOrderedDataStore("PoopTycoon_ObbyWins_v1"),
	ObbyTime = DataStoreService:GetOrderedDataStore("PoopTycoon_ObbyTime_v1"), -- tenths of a second, lowest wins
}

local profiles = {} -- [Player] = profile table
local plotOf = {} -- [Player] = plot
local refreshWorkers -- defined in the Workers section
local refreshFarm -- defined in the Animal Farm section
local setCustomSign -- defined in the VIP sign section
local returnAuctionListings -- defined in the Auction section
local passes = {} -- [Player] = { DoubleCash = true, ... }
local inGroup = {} -- [Player] = true
local currentEvent = nil -- { Id, Ends }
local rng = Random.new()

local function keyFor(userId)
	return "User_" .. userId
end

local function notify(target, text, color)
	local msg = { Text = text, Color = color }
	if target == "all" then
		Remotes.Notify:FireAllClients(msg)
	elseif target then
		Remotes.Notify:FireClient(target, msg)
	end
end

local function sfx(player, name)
	if player then
		Remotes.Sfx:FireClient(player, name)
	end
end

local function ownerOf(plot)
	local id = plot:GetAttribute("OwnerId")
	return id and id ~= 0 and Players:GetPlayerByUserId(id) or nil
end

----------------------------------------------------------------
-- Multipliers
----------------------------------------------------------------
local function eventActive(id)
	return currentEvent and currentEvent.Id == id and os.time() < currentEvent.Ends
end

local function indexBonus(prof)
	local bonus = 0
	for _, row in Config.IndexRows do
		local complete = true
		for _, name in row.Poops do
			if not prof.Index[name] then
				complete = false
				break
			end
		end
		if complete then
			bonus += row.Bonus
		end
	end
	return bonus
end

-- Territory: land expansions and home tiers are permanent (kept through rebirth)
local Territory = {
	Land = {
		{ Name = "Backyard", Price = 10000, Bonus = 0.05 },
		{ Name = "Garden", Price = 250000, Bonus = 0.05 },
		{ Name = "Poolside", Price = 2500000, Bonus = 0.05 },
	},
	Home = {
		{ Name = "Tent", Price = 5000, Bonus = 0.05, NeedsLand = 1 },
		{ Name = "Cabin", Price = 50000, Bonus = 0.10, NeedsLand = 1 },
		{ Name = "House", Price = 750000, Bonus = 0.20, NeedsLand = 2 },
		{ Name = "Mansion", Price = 5000000, Bonus = 0.40, NeedsLand = 3 },
	},
}

-- Kept poops in your inventory boost your cash (capped)
local COLLECT_BONUS = { 0, 0, 0.005, 0.01, 0.03, 0.08, 0.5 }
local function collectionBonus(prof)
	local b = 0
	for i, c in prof.Bag or {} do
		b += (COLLECT_BONUS[i] or 0) * c
	end
	return math.min(b, 1)
end

local function territoryBonus(prof)
	local b = 0
	for i = 1, prof.Land or 0 do
		b += Territory.Land[i].Bonus
	end
	local home = Territory.Home[prof.Home or 0]
	if home then
		b += home.Bonus
	end
	return b
end

local function cashMult(player)
	local prof = profiles[player]
	if not prof then
		return 1
	end
	local m = 1 + prof.Rebirths * Config.RebirthBonus
	local p = passes[player] or {}
	if p.DoubleCash then
		m *= 2
	end
	if p.VIP then
		m *= 1.1
	end
	if inGroup[player] then
		m *= 1 + Config.GroupBonus
	end
	m *= 1 + indexBonus(prof)
	m *= 1 + territoryBonus(prof)
	if prof.Workers and prof.Workers.Manager then
		m *= 1.15
	end
	m *= 1 + collectionBonus(prof)
	if eventActive("Overflow") then
		m *= 2
	end
	return m
end

local function dropSpeedMult(player)
	local prof = profiles[player]
	local m = 1
	if prof and os.time() < prof.LaxativeUntil then
		m *= 2
	end
	if passes[player] and passes[player].FastConveyors then
		m *= 1.25
	end
	if prof and prof.Workers and prof.Workers.Mechanic then
		m *= 1.2
	end
	return m
end

local function luckMult(player)
	local m = 1
	local prof = player and profiles[player]
	if prof and os.time() < prof.LuckUntil then
		m *= 2
	end
	if player and passes[player] and passes[player].Luck then
		m *= 2
	end
	if prof and prof.Workers and prof.Workers.Plumber then
		m *= 1.5
	end
	if eventActive("GoldenHour") then
		m *= 3
	end
	return m
end

local function nextItemPrice(player)
	local prof = profiles[player]
	for _, item in Config.Items do
		if prof and not prof.Items[item.Id] and item.Price > 0 then
			return item.Price
		end
	end
	return 500000
end

local function packAmounts(player)
	local price = nextItemPrice(player)
	return math.max(500, math.floor(price * 0.5)), math.max(5000, math.floor(price * 3))
end

----------------------------------------------------------------
-- Stats replicated to the client
----------------------------------------------------------------
local refreshButtons -- forward

local function updateStats(player)
	local prof = profiles[player]
	local ls = player:FindFirstChild("leaderstats")
	if not prof or not ls then
		return
	end
	ls.Cash.Value = math.floor(prof.Cash)
	ls.Poop.Value = prof.PoopsSold
	ls.Rebirths.Value = prof.Rebirths
	local rarest = Config.Poops[prof.Rarest]
	ls.Rarest.Value = rarest and rarest.Name or "-"
	player:SetAttribute("Cash", prof.Cash)
	player:SetAttribute("Rebirths", prof.Rebirths)
	player:SetAttribute("WallColor", prof.WallColor or 0)
	local workers = {}
	for k in prof.Workers or {} do
		table.insert(workers, k)
	end
	player:SetAttribute("Workers", HttpService:JSONEncode(workers))
	player:SetAttribute("Bag", HttpService:JSONEncode(prof.Bag or {}))
	player:SetAttribute("CashMult", cashMult(player))
	player:SetAttribute("LaxativeUntil", prof.LaxativeUntil)
	player:SetAttribute("LuckUntil", prof.LuckUntil)
	player:SetAttribute("NextDaily", prof.LastDaily + 86400)
	player:SetAttribute("CanRebirth", prof.Items.SigmaSewer == true)
	local found = {}
	for name in prof.Index do
		table.insert(found, name)
	end
	player:SetAttribute("Index", HttpService:JSONEncode(found))
	player:SetAttribute("Settings", HttpService:JSONEncode(prof.Settings))
	local owned = {}
	for k in passes[player] or {} do
		table.insert(owned, k)
	end
	player:SetAttribute("Passes", HttpService:JSONEncode(owned))
	local small, big = packAmounts(player)
	player:SetAttribute("SmallPack", small)

	player:SetAttribute("BigPack", big)
end

local function addCash(player, amount, isPoopSale)
	local prof = profiles[player]
	if not prof then
		return 0
	end
	amount *= cashMult(player)
	prof.Cash += amount
	prof.TotalEarned += amount
	if isPoopSale then
		prof.PoopsSold += 1
	end
	updateStats(player)
	if plotOf[player] then
		refreshButtons(player)
	end
	return amount
end

local function grantCash(player, amount) -- flat amount, no multipliers (packs, codes, spins)
	local prof = profiles[player]
	if not prof then
		return
	end
	prof.Cash += amount
	updateStats(player)
	if plotOf[player] then
		refreshButtons(player)
	end
end

local function discover(player, poopName)
	local prof = profiles[player]
	if not prof then
		return
	end
	local poop, idx = Config.GetPoop(poopName)
	if not poop then
		return
	end
	if idx > prof.Rarest then
		prof.Rarest = idx
	end
	if not prof.Index[poopName] then
		prof.Index[poopName] = true
		notify(player, "NEW in your Poop Index: " .. poopName .. "!", Config.RarityColors[poop.Rarity])
		for _, row in Config.IndexRows do
			local complete, hasIt = true, false
			for _, n in row.Poops do
				if n == poopName then
					hasIt = true
				end
				if not prof.Index[n] then
					complete = false
				end
			end
			if hasIt and complete then
				notify(player, "Index row complete: " .. row.Name .. "! +" .. math.floor(row.Bonus * 100) .. "% cash forever", Color3.fromRGB(255, 220, 80))
				sfx(player, "Fanfare")
			end
		end
	end
	updateStats(player)
end

----------------------------------------------------------------
-- Popups
----------------------------------------------------------------
local function popup(position, text, color)
	local anchor = Instance.new("Part")
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.CanTouch = false
	anchor.Transparency = 1
	anchor.Size = Vector3.new(0.2, 0.2, 0.2)
	anchor.CFrame = CFrame.new(position)
	local bb = Instance.new("BillboardGui")
	bb.Size = UDim2.new(5, 0, 1.6, 0)
	bb.AlwaysOnTop = true
	bb.MaxDistance = 70
	local t = Instance.new("TextLabel")
	t.Size = UDim2.fromScale(1, 1)
	t.BackgroundTransparency = 1
	t.Font = Enum.Font.FredokaOne
	t.TextScaled = true
	t.TextStrokeTransparency = 0
	t.TextColor3 = color or Color3.fromRGB(120, 255, 120)
	t.Text = text
	t.Parent = bb
	bb.Parent = anchor
	anchor.Parent = workspace
	TweenService:Create(anchor, TweenInfo.new(1.3), { CFrame = anchor.CFrame + Vector3.new(0, 4, 0) }):Play()
	TweenService:Create(t, TweenInfo.new(1.3), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
	Debris:AddItem(anchor, 1.4)
end

local function moneyText(n)
	if n >= 1000 then
		return "+" .. Config.FormatCash(n)
	elseif n == math.floor(n) then
		return "+$" .. n
	end
	return string.format("+$%.1f", n)
end

----------------------------------------------------------------
-- Poop models
----------------------------------------------------------------
local function rollRarity(luck)
	local total = 0
	local weights = {}
	for i, p in Config.Poops do
		local w = p.Weight * (i > 1 and luck or 1)
		weights[i] = w
		total += w
	end
	local r = rng:NextNumber() * total
	for i, p in Config.Poops do
		r -= weights[i]
		if r <= 0 then
			return p, i
		end
	end
	return Config.Poops[1], 1
end

local bouncy = PhysicalProperties.new(0.7, 0.6, 0.2, 1, 1)

local function ball(name, size, color, material)
	local b = Instance.new("Part")
	b.Name = name
	b.Shape = Enum.PartType.Ball
	b.Size = Vector3.new(size, size, size)
	b.Color = color
	b.Material = material
	b.TopSurface = Enum.SurfaceType.Smooth
	b.BottomSurface = Enum.SurfaceType.Smooth
	b.CustomPhysicalProperties = bouncy
	return b
end

local function weld(a, b)
	local w = Instance.new("WeldConstraint")
	w.Part0 = a
	w.Part1 = b
	w.Parent = a
end

local function makePoop(rarity, position, scale)
	scale = scale or 1
	local model = Instance.new("Model")
	model.Name = rarity.Name
	local root = ball("PoopRoot", 1.5 * scale, rarity.Color, rarity.Material)
	root.CFrame = CFrame.new(position)
	root:SetAttribute("Rarity", rarity.Name)
	root.Parent = model
	local mid = ball("Mid", 1.1 * scale, rarity.Color, rarity.Material)
	mid.CFrame = root.CFrame * CFrame.new(0, 0.6 * scale, 0)
	local tip = ball("Tip", 0.6 * scale, rarity.Color, rarity.Material)
	tip.CFrame = root.CFrame * CFrame.new(0.15 * scale, 1.1 * scale, 0)
	for _, p in { mid, tip } do
		p.CanTouch = false
		p.Massless = true
		p.Parent = model
		weld(root, p)
	end
	if rarity.Spots then
		for i = 1, 4 do
			local corn = Instance.new("Part")
			corn.Size = Vector3.new(0.25, 0.25, 0.25) * scale
			corn.Color = rarity.Spots
			corn.CanCollide = false
			corn.CanTouch = false
			corn.CanQuery = false
			corn.Massless = true
			local a = i * math.pi / 2
			corn.CFrame = root.CFrame * CFrame.new(math.cos(a) * 0.7 * scale, (0.1 + (i % 2) * 0.5) * scale, math.sin(a) * 0.7 * scale)
			corn.Parent = model
			weld(root, corn)
		end
	end
	if rarity.Rainbow then
		mid.Color = Color3.fromRGB(100, 200, 255)
		tip.Color = Color3.fromRGB(255, 240, 80)
	end
	if rarity.Sings then
		-- skibidi: a little head with eyes sticking out
		for _, x in { -0.25, 0.25 } do
			local eye = Instance.new("Part")
			eye.Shape = Enum.PartType.Ball
			eye.Size = Vector3.new(0.3, 0.3, 0.3) * scale
			eye.Color = Color3.new(0, 0, 0)
			eye.CanCollide = false
			eye.CanTouch = false
			eye.CanQuery = false
			eye.Massless = true
			eye.CFrame = mid.CFrame * CFrame.new(x * scale, 0.15 * scale, -0.5 * scale)
			eye.Parent = model
			weld(root, eye)
		end
	end
	if rarity.Bonks then
		local bat = Instance.new("Part")
		bat.Size = Vector3.new(0.3, 1.8, 0.3) * scale
		bat.Color = Color3.fromRGB(120, 80, 40)
		bat.Material = Enum.Material.Wood
		bat.CanCollide = false
		bat.CanTouch = false
		bat.CanQuery = false
		bat.Massless = true
		bat.CFrame = root.CFrame * CFrame.new(0.9 * scale, 0.8 * scale, 0) * CFrame.Angles(0, 0, math.rad(-30))
		bat.Parent = model
		weld(root, bat)
	end
	if rarity.Sparkle then
		local pe = Instance.new("ParticleEmitter")
		pe.Texture = "rbxasset://textures/particles/sparkles_main.dds"
		pe.Rate = 12
		pe.Lifetime = NumberRange.new(0.5, 1)
		pe.Speed = NumberRange.new(1, 3)
		pe.SpreadAngle = Vector2.new(180, 180)
		pe.Size = NumberSequence.new(0.4, 0)
		pe.LightEmission = 1
		if rarity.Rainbow or rarity.Glitch then
			pe.Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 0, 0)),
				ColorSequenceKeypoint.new(0.25, Color3.fromRGB(255, 220, 0)),
				ColorSequenceKeypoint.new(0.5, Color3.fromRGB(0, 255, 100)),
				ColorSequenceKeypoint.new(0.75, Color3.fromRGB(0, 150, 255)),
				ColorSequenceKeypoint.new(1, Color3.fromRGB(200, 0, 255)),
			})
		else
			pe.Color = ColorSequence.new(rarity.Color)
		end
		pe.Parent = root
		local light = Instance.new("PointLight")
		light.Color = rarity.Color
		light.Range = 8
		light.Brightness = 2
		light.Parent = root
	end
	if rarity.Glitch then
		task.spawn(function()
			local parts = model:GetDescendants()
			while model.Parent do
				for _, p in parts do
					if p:IsA("BasePart") then
						p.Color = Color3.fromHSV(rng:NextNumber(), 1, rng:NextNumber() > 0.5 and 1 or 0.1)
						p.Transparency = rng:NextNumber() > 0.8 and 0.7 or 0
					end
				end
				task.wait(0.08)
			end
		end)
	end
	-- keep the poop upright: a rolling ball only moves at ~2/7 of the belt speed
	local att = Instance.new("Attachment")
	att.Parent = root
	local upright = Instance.new("AlignOrientation")
	upright.Mode = Enum.OrientationAlignmentMode.OneAttachment
	upright.Attachment0 = att
	upright.RigidityEnabled = true
	upright.CFrame = CFrame.Angles(0, rng:NextNumber() * math.pi * 2, 0)
	upright.Parent = root
	model.PrimaryPart = root
	return model, root
end

----------------------------------------------------------------
-- Steal mode
----------------------------------------------------------------
local function clearCarry(thief)
	thief:SetAttribute("Carrying", nil)
	thief:SetAttribute("CarryValue", nil)
	thief:SetAttribute("CarryFrom", nil)
	local char = thief.Character
	local held = char and char:FindFirstChild("StolenPoop", true)
	if held then
		held:Destroy()
	end
end

local function steal(thief, poopModel, plot)
	if thief:GetAttribute("Carrying") or not thief.Character then
		return
	end
	local head = thief.Character:FindFirstChild("Head")
	local root = poopModel.PrimaryPart
	if not head or not root then
		return
	end
	poopModel:SetAttribute("Sold", true)
	local rarityName = root:GetAttribute("Rarity")
	local rarity = Config.GetPoop(rarityName)
	thief:SetAttribute("Carrying", rarityName)
	thief:SetAttribute("CarryValue", root:GetAttribute("Value"))
	thief:SetAttribute("CarryFrom", plot:GetAttribute("OwnerId"))
	poopModel:Destroy()
	local held = makePoop(rarity, head.Position + Vector3.new(0, 1.8, 0), 0.9)
	held.Name = "StolenPoop"
	for _, p in held:GetDescendants() do
		if p:IsA("BasePart") then
			p.CanCollide = false
			p.Massless = true
		elseif p:IsA("AlignOrientation") then
			p:Destroy()
		end
	end
	weld(head, held.PrimaryPart)
	held.Parent = thief.Character
	local owner = ownerOf(plot)
	notify(owner, thief.DisplayName .. " stole your " .. rarityName .. "! Whack them with your Plunger before they reach the hub!", Color3.fromRGB(255, 90, 90))
	notify(thief, "You stole a " .. rarityName .. "! Run it back to the hub to cash in!", Color3.fromRGB(255, 220, 80))
end

Hub:WaitForChild("HubFloor").Touched:Connect(function(hit)
	local thief = Players:GetPlayerFromCharacter(hit.Parent)
	if thief and thief:GetAttribute("Carrying") then
		local value = thief:GetAttribute("CarryValue") or 0
		clearCarry(thief)
		local got = addCash(thief, value, false)
		notify(thief, "Heist complete! " .. moneyText(got), Color3.fromRGB(120, 255, 120))
		sfx(thief, "Buy")
	end
end)

local function onPlunger(owner, tool)
	local char = owner.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart")
	if not hrp then
		return
	end
	sfx(owner, "Bonk")
	for _, other in Players:GetPlayers() do
		local oc = other.Character
		local ohrp = oc and oc:FindFirstChild("HumanoidRootPart")
		if other ~= owner and ohrp and (ohrp.Position - hrp.Position).Magnitude < 9 and other:GetAttribute("CarryFrom") == owner.UserId then
			local value = other:GetAttribute("CarryValue") or 0
			clearCarry(other)
			ohrp.AssemblyLinearVelocity = (ohrp.Position - hrp.Position).Unit * 80 + Vector3.new(0, 60, 0)
			local got = addCash(owner, value, false)
			notify(owner, "PLUNGED! You got your poop back: " .. moneyText(got), Color3.fromRGB(120, 255, 120))
			notify(other, owner.DisplayName .. " plunged you! The poop is gone.", Color3.fromRGB(255, 90, 90))
			sfx(other, "Bonk")
		end
	end
end

local function givePlunger(player)
	local bp = player:FindFirstChild("Backpack")
	if not bp or bp:FindFirstChild("Plunger") or (player.Character and player.Character:FindFirstChild("Plunger")) then
		return
	end
	local tool = PlungerTemplate:Clone()
	local last = 0
	tool.Activated:Connect(function()
		if os.clock() - last > 0.6 then
			last = os.clock()
			onPlunger(player, tool)
		end
	end)
	tool.Parent = bp
end

----------------------------------------------------------------
-- Dropping poop on plots
----------------------------------------------------------------
local function bagCount(prof)
	local n = 0
	for _, c in prof.Bag do
		n += c
	end
	return n
end

local pendingChoices = {}

local function collectPoop(poopModel, clicker, plot, noBag)
	local root = poopModel.PrimaryPart
	if not root or poopModel:GetAttribute("Sold") then
		return
	end
	local prof = profiles[clicker]
	local rarity, idx = Config.GetPoop(root:GetAttribute("Rarity"))
	if not noBag and prof and idx and idx >= Config.BagMinRarity then
		-- rare poop: let the player choose to sell now or keep it in their inventory
		if poopModel:GetAttribute("Pending") then
			-- clicked again while waiting: show the Sell / Keep popup again
			local pc = pendingChoices[poopModel:GetAttribute("ChoiceId") or ""]
			if pc and pc.payload and pc.player == clicker then
				Remotes.PoopChoice:FireClient(clicker, pc.payload)
			end
			return
		end
		poopModel:SetAttribute("Pending", true)
		root.Anchored = true
		local id = HttpService:GenerateGUID(false)
		poopModel:SetAttribute("ChoiceId", id)
		local payload = {
			Id = id,
			Name = rarity.Name,
			Rarity = rarity.Rarity,
			Sell = math.floor((root:GetAttribute("Value") or rarity.Value) * cashMult(clicker)),
			Bonus = COLLECT_BONUS[idx] or 0,
			Full = bagCount(prof) >= Config.BagMax,
		}
		pendingChoices[id] = { player = clicker, model = poopModel, plot = plot, payload = payload }
		Remotes.PoopChoice:FireClient(clicker, payload)
		task.delay(30, function()
			if pendingChoices[id] then
				pendingChoices[id] = nil
				if poopModel.Parent then
					collectPoop(poopModel, clicker, plot, true)
				end
			end
		end)
		return
	end
	poopModel:SetAttribute("Sold", true)
	local got = addCash(clicker, root:GetAttribute("Value"), true)
	discover(clicker, root:GetAttribute("Rarity"))
	popup(root.Position + Vector3.new(0, 2, 0), moneyText(got))
	poopModel:Destroy()
end

local function startBonking(model, plot)
	task.spawn(function()
		while model.Parent do
			local root = model.PrimaryPart
			if not root then
				break
			end
			local bonked = false
			for _, other in plot.Drops:GetChildren() do
				local r = other.PrimaryPart
				if other ~= model and r and not r:GetAttribute("Bonked") and (r.Position - root.Position).Magnitude < 7 then
					r:SetAttribute("Bonked", true)
					r:SetAttribute("Value", r:GetAttribute("Value") * 2)
					popup(r.Position + Vector3.new(0, 2, 0), "BONK x2", Color3.fromRGB(255, 150, 60))
					bonked = true
				end
			end
			if bonked then
				sfx(ownerOf(plot), "Bonk")
			end
			task.wait(1)
		end
	end)
end

local function spawnPoop(plot, position, valueMult, forced)
	local drops = plot.Drops
	if #drops:GetChildren() >= Config.MaxDropsPerPlot and not forced then
		return
	end
	local owner = ownerOf(plot)
	local rarity, idx
	if forced then
		rarity, idx = Config.GetPoop(forced)
	else
		rarity, idx = rollRarity(luckMult(owner))
	end
	local model, root = makePoop(rarity, position)
	root:SetAttribute("Value", rarity.Value * (valueMult or 1))
	root:SetAttribute("Plot", plot.Name)
	local cd = Instance.new("ClickDetector")
	cd.MaxActivationDistance = 24
	cd.Parent = root
	cd.MouseClick:Connect(function(clicker)
		if clicker.UserId == plot:GetAttribute("OwnerId") then
			collectPoop(model, clicker, plot)
		elseif idx >= Config.StealMinRarity and not model:GetAttribute("Sold") and not model:GetAttribute("Pending") then
			steal(clicker, model, plot)
		end
	end)
	model.Parent = drops
	root:SetNetworkOwner(nil)
	root.AssemblyLinearVelocity = Vector3.new(0, -5, 0)
	Debris:AddItem(model, Config.PoopLifetime)
	if rarity.Bonks then
		startBonking(model, plot)
	end
	if owner and idx >= Config.BagMinRarity then
		local waiting = 0
		for _, pc in pendingChoices do
			if pc.player == owner then
				waiting += 1
			end
		end
		if waiting < 3 then
			task.delay(0.6, function()
				if model.Parent and not model:GetAttribute("Sold") then
					local hl = Instance.new("Highlight")
					hl.FillColor = rarity.Color
					hl.OutlineColor = Color3.fromRGB(255, 240, 120)
					hl.FillTransparency = 0.5
					hl.Parent = model
					collectPoop(model, owner, plot)
				end
			end)
		end
	end
	if owner then
		if idx >= 3 then
			popup(position + Vector3.new(0, 3, 0), rarity.Name .. "!", rarity.Color)
		end
		if idx >= 5 then
			sfx(owner, "Fanfare")
			notify("all", owner.DisplayName .. " dropped a " .. rarity.Rarity:upper() .. " " .. rarity.Name .. "!", Config.RarityColors[rarity.Rarity])
		end
	end
	return model
end

local function poopFromHit(hit, plot)
	if hit.Name ~= "PoopRoot" or hit:GetAttribute("Plot") ~= plot.Name then
		return nil
	end
	local model = hit.Parent
	if not model or model:GetAttribute("Sold") then
		return nil
	end
	return model
end

----------------------------------------------------------------
-- Clogs
----------------------------------------------------------------
local function mainPart(model)
	return model:FindFirstChild("Body") or model:FindFirstChild("Tank") or model:FindFirstChildWhichIsA("BasePart")
end

local function clog(plot, model, valueMult)
	model:SetAttribute("Clogged", true)
	local part = mainPart(model)
	local bb = Instance.new("BillboardGui")
	bb.Name = "ClogLabel"
	bb.Size = UDim2.new(7, 0, 1.6, 0)
	bb.StudsOffset = Vector3.new(0, 5, 0)
	bb.AlwaysOnTop = true
	bb.MaxDistance = 90
	local t = Instance.new("TextLabel")
	t.Size = UDim2.fromScale(1, 1)
	t.BackgroundTransparency = 1
	t.Font = Enum.Font.FredokaOne
	t.TextScaled = true
	t.TextStrokeTransparency = 0
	t.TextColor3 = Color3.fromRGB(255, 80, 80)
	t.Text = "CLOGGED! Click to plunge"
	t.Parent = bb
	bb.Parent = part
	local cd = Instance.new("ClickDetector")
	cd.Name = "PlungeClick"
	cd.MaxActivationDistance = 40
	cd.Parent = part
	cd.MouseClick:Connect(function(clicker)
		if clicker.UserId ~= plot:GetAttribute("OwnerId") or not model:GetAttribute("Clogged") then
			return
		end
		model:SetAttribute("Clogged", false)
		bb:Destroy()
		cd:Destroy()
		local got = addCash(clicker, Config.PlungeReward * (valueMult or 1) * 2, false)
		popup(part.Position + Vector3.new(0, 5, 0), "PLUNGED! " .. moneyText(got), Color3.fromRGB(120, 220, 255))
		sfx(clicker, "Flush")
	end)
	sfx(ownerOf(plot), "Bonk")
	local owner = ownerOf(plot)
	if owner and profiles[owner] and profiles[owner].Workers.Janitor then
		task.delay(4, function()
			if model.Parent and model:GetAttribute("Clogged") then
				model:SetAttribute("Clogged", false)
				bb:Destroy()
				cd:Destroy()
				popup(part.Position + Vector3.new(0, 5, 0), "Janitor plunged it!", Color3.fromRGB(120, 200, 255))
			end
		end)
	end
end

----------------------------------------------------------------
-- Items
----------------------------------------------------------------
local function applyBeltSpeed(plot)
	local owner = ownerOf(plot)
	local conveyor = plot.Items:FindFirstChild("Conveyor")
	local belt = conveyor and conveyor:FindFirstChild("Belt")
	if belt then
		local speed = belt:GetAttribute("Speed") or 8
		if owner and passes[owner] and passes[owner].FastConveyors then
			speed *= 2
		end
		belt.AssemblyLinearVelocity = belt.CFrame.RightVector * speed
	end
end

local function applyTheme(plot, rebirths)
	local theme = Config.ThemeFor(rebirths or 0)
	plot.Floor.Color = theme.Floor
	plot.Floor.Material = theme.FloorMat
	local custom = plot:GetAttribute("WallColor")
	local territory = plot:FindFirstChild("Territory")
	local homeWalls = territory and territory:FindFirstChild("Home") and territory.Home:FindFirstChild("Walls")
	if homeWalls and custom then
		homeWalls.Color = custom
	end
	for _, d in plot.Items:GetDescendants() do
		if d:IsA("BasePart") then
			if d:GetAttribute("Theme") == "Wall" then
				d.Color = custom or theme.Wall
				d.Material = theme.WallMat
			elseif d.Name == "ThemeFloor" or d:GetAttribute("Theme") == "Floor" then
				d.Color = theme.Floor
				d.Material = theme.FloorMat
			end
		end
	end
end

local function setupItem(plot, model)
	local drop = model:FindFirstChild("Drop")
	if drop then
		local interval = drop:GetAttribute("Interval") or 2
		local valueMult = drop:GetAttribute("ValueMult") or 1
		task.spawn(function()
			task.wait(rng:NextNumber() * interval)
			while model.Parent do
				if not model:GetAttribute("Clogged") then
					spawnPoop(plot, drop.Position, valueMult)
					local owner = ownerOf(plot)
					if rng:NextNumber() < Config.ClogChance and not (owner and passes[owner] and passes[owner].AutoPlunge) then
						clog(plot, model, valueMult)
					end
					task.wait(interval / dropSpeedMult(owner))
				else
					task.wait(0.5)
				end
			end
		end)
	end

	if model:FindFirstChild("Belt") then
		task.defer(applyBeltSpeed, plot)
	end

	local zone = model:FindFirstChild("Zone")
	if zone then
		local mult = zone:GetAttribute("Multiplier") or 1.5
		local tag = zone:GetAttribute("Tag") or "Squished"
		zone.Touched:Connect(function(hit)
			local poop = poopFromHit(hit, plot)
			if poop and not hit:GetAttribute(tag) then
				hit:SetAttribute(tag, true)
				hit:SetAttribute("Value", hit:GetAttribute("Value") * mult)
				if tag == "Squished" then
					poop:ScaleTo(0.8)
				elseif tag == "Rocketed" then
					local pe = Instance.new("Fire")
					pe.Size = 2
					pe.Heat = 4
					pe.Parent = hit
				end
			end
		end)
		local press = model:FindFirstChild("Press")
		if press then
			TweenService:Create(press, TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.In, -1, true, 0.15), {
				CFrame = press.CFrame * CFrame.new(0, -2.2, 0),
			}):Play()
		end
	end

	local door = model:FindFirstChild("OwnerDoor")
	if door then
		door.Touched:Connect(function(hit)
			local who = Players:GetPlayerFromCharacter(hit.Parent)
			if who and who.UserId ~= plot:GetAttribute("OwnerId") then
				local hrp = who.Character:FindFirstChild("HumanoidRootPart")
				if hrp then
					hrp.CFrame = door.CFrame * CFrame.new(0, 0, 6)
					hrp.AssemblyLinearVelocity = Vector3.zero
				end
			end
		end)
	end
end

local function buildItem(plot, id)
	local template = Templates:FindFirstChild(id)
	if not template or plot.Items:FindFirstChild(id) then
		return
	end
	local model = template:Clone()
	model:PivotTo(plot.Origin.CFrame)
	model.Parent = plot.Items
	setupItem(plot, model)
	local owner = ownerOf(plot)
	applyTheme(plot, owner and profiles[owner] and profiles[owner].Rebirths or 0)
end

local function buildVipThrone(plot)
	if plot.Items:FindFirstChild("VIPThrone") then
		return
	end
	local m = Instance.new("Model")
	m.Name = "VIPThrone"
	local cf = plot.Origin.CFrame * CFrame.new(-24, 0, 24) * CFrame.Angles(0, math.rad(180), 0)
	local gold = Color3.fromRGB(255, 200, 40)
	local function part(name, size, offset)
		local p = Instance.new("Part")
		p.Name = name
		p.Anchored = true
		p.Size = size
		p.CFrame = cf * offset
		p.Color = gold
		p.Material = Enum.Material.Foil
		p.Parent = m
		return p
	end
	part("Step", Vector3.new(6, 1, 6), CFrame.new(0, 0.5, 0))
	part("Seat", Vector3.new(3, 1, 3), CFrame.new(0, 2.5, 0))
	part("Back", Vector3.new(3, 5, 0.6), CFrame.new(0, 4.5, 1.5))
	local top = part("Crown", Vector3.new(3.6, 0.8, 0.8), CFrame.new(0, 7.2, 1.5))
	local bb = Instance.new("BillboardGui")
	bb.Size = UDim2.new(6, 0, 1.4, 0)
	bb.StudsOffset = Vector3.new(0, 2, 0)
	local t = Instance.new("TextLabel")
	t.Size = UDim2.fromScale(1, 1)
	t.BackgroundTransparency = 1
	t.Font = Enum.Font.FredokaOne
	t.TextScaled = true
	t.TextColor3 = gold
	t.TextStrokeTransparency = 0
	t.Text = "VIP GOLDEN THRONE"
	t.Parent = bb
	bb.Parent = top
	m.Parent = plot.Items
end

local function setVipTag(player)
	local char = player.Character
	local head = char and char:FindFirstChild("Head")
	if not head or head:FindFirstChild("VIPTag") or not (passes[player] and passes[player].VIP) then
		return
	end
	local bb = Instance.new("BillboardGui")
	bb.Name = "VIPTag"
	bb.Size = UDim2.new(3, 0, 0.8, 0)
	bb.StudsOffset = Vector3.new(0, 2.2, 0)
	local t = Instance.new("TextLabel")
	t.Size = UDim2.fromScale(1, 1)
	t.BackgroundTransparency = 1
	t.Font = Enum.Font.FredokaOne
	t.TextScaled = true
	t.TextColor3 = Color3.fromRGB(255, 200, 40)
	t.TextStrokeTransparency = 0
	t.Text = "VIP"
	t.Parent = bb
	bb.Parent = head
end

----------------------------------------------------------------
-- Buy pads
----------------------------------------------------------------
local GREEN = Color3.fromRGB(60, 220, 90)
local RED = Color3.fromRGB(220, 60, 60)

local function makePad(plot, name, localPos, title, priceText, color)
	local pad = Instance.new("Part")
	pad.Name = name
	pad.Anchored = true
	pad.Size = Vector3.new(6, 0.4, 6)
	pad.Material = Enum.Material.Neon
	pad.Color = color
	pad.CFrame = plot.Origin.CFrame * CFrame.new(localPos + Vector3.new(0, 0.3, 0))
	local bb = Instance.new("BillboardGui")
	bb.Name = "Label"
	bb.Size = UDim2.new(9, 0, 2.6, 0)
	bb.StudsOffset = Vector3.new(0, 3.2, 0)
	bb.MaxDistance = 80
	bb.LightInfluence = 0
	local t = Instance.new("TextLabel")
	t.Name = "Text"
	t.Size = UDim2.fromScale(1, 1)
	t.BackgroundTransparency = 1
	t.Font = Enum.Font.FredokaOne
	t.TextScaled = true
	t.TextStrokeTransparency = 0
	t.TextColor3 = Color3.new(1, 1, 1)
	t.Text = title .. "\n" .. priceText
	t.Parent = bb
	bb.Parent = pad
	pad.Parent = plot.Buttons
	return pad
end

local function buy(player, item)
	local prof = profiles[player]
	local plot = plotOf[player]
	if not prof or not plot or prof.Items[item.Id] then
		return
	end
	if item.Requires and not prof.Items[item.Requires] then
		return
	end
	if prof.Cash < item.Price then
		return
	end
	prof.Cash -= item.Price
	prof.Items[item.Id] = true
	updateStats(player)
	buildItem(plot, item.Id)
	refreshButtons(player)
	sfx(player, "Buy")
	if item.Id == "SigmaSewer" then
		notify("all", player.DisplayName .. " built THE SIGMA SEWER!", Color3.fromRGB(120, 255, 140))
		notify(player, "Rebirth is unlocked! Open the Rebirth button for +" .. math.floor(Config.RebirthBonus * 100) .. "% cash forever.", Color3.fromRGB(255, 220, 80))
	end
end

----------------------------------------------------------------
-- Territory: buy land behind your plot and upgrade your home
----------------------------------------------------------------
local LAND_DEPTH = 20

local function landCenterZ(k)
	return -32 - LAND_DEPTH * (k - 0.5)
end

local function territoryFolder(plot)
	local f = plot:FindFirstChild("Territory")
	if not f then
		f = Instance.new("Folder")
		f.Name = "Territory"
		f.Parent = plot
	end
	return f
end

local function tPart(parent, plot, name, size, localCf, color, material, class)
	local p = Instance.new(class or "Part")
	p.Name = name
	p.Size = size
	p.CFrame = plot.Origin.CFrame * localCf
	p.Anchored = true
	p.Color = color
	p.Material = material or Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local function floatingLabel(part, text, color, height)
	local bb = Instance.new("BillboardGui")
	bb.Size = UDim2.fromOffset(240, 50)
	bb.StudsOffsetWorldSpace = Vector3.new(0, height, 0)
	bb.MaxDistance = 120
	bb.LightInfluence = 0
	local t = Instance.new("TextLabel")
	t.Size = UDim2.fromScale(1, 1)
	t.BackgroundTransparency = 1
	t.Font = Enum.Font.FredokaOne
	t.TextScaled = true
	t.TextStrokeTransparency = 0
	t.TextColor3 = color
	t.Text = text
	t.Parent = bb
	bb.Parent = part
end

local function tree(parent, plot, x, z, palm)
	tPart(parent, plot, "Trunk", Vector3.new(1.4, 8, 1.4), CFrame.new(x, 4, z), Color3.fromRGB(120, 80, 45), Enum.Material.Wood)
	local leaves = tPart(parent, plot, "Leaves", palm and Vector3.new(8, 2, 8) or Vector3.new(7, 7, 7), CFrame.new(x, palm and 8.5 or 9, z),
		Color3.fromRGB(60, 160, 60), Enum.Material.Grass)
	if not palm then
		leaves.Shape = Enum.PartType.Ball
	end
end

local function buildLand(plot, k, folder)
	local m = Instance.new("Model")
	m.Name = "Land" .. k
	local z = landCenterZ(k)
	tPart(m, plot, "Floor", Vector3.new(80, 1, LAND_DEPTH), CFrame.new(0, -0.5, z), Color3.fromRGB(100, 190, 75), Enum.Material.Grass)
	local info = Territory.Land[k]
	if k == 1 then
		for i = -3, 3 do
			tPart(m, plot, "Flower", Vector3.new(1, 1, 1), CFrame.new(-26, 0.5, z - 6 + i * 2), Color3.fromHSV((i + 3) / 7, 0.8, 1), Enum.Material.Neon).Shape = Enum.PartType.Ball
		end
	elseif k == 2 then
		tree(m, plot, -26, z - 6)
		tree(m, plot, 26, z + 6)
		tree(m, plot, 26, z - 6)
		tPart(m, plot, "Hedge", Vector3.new(2, 2.5, 14), CFrame.new(-29, 1.25, z), Color3.fromRGB(50, 140, 50), Enum.Material.Grass)
	elseif k == 3 then
		tPart(m, plot, "PoolEdge", Vector3.new(18, 0.6, 12), CFrame.new(-18, 0.3, z), Color3.fromRGB(235, 235, 240), Enum.Material.Marble)
		local water = tPart(m, plot, "Water", Vector3.new(16, 0.7, 10), CFrame.new(-18, 0.35, z), Color3.fromRGB(60, 180, 255), Enum.Material.Glass)
		water.Transparency = 0.2
		water.CanCollide = false
		tree(m, plot, 26, z - 6, true)
		tree(m, plot, 26, z + 6, true)
	end
	local sign = tPart(m, plot, "LandSign", Vector3.new(0.4, 0.4, 0.4), CFrame.new(-26, 0, z + 8), Color3.new(1, 1, 1))
	sign.Transparency = 1
	sign.CanCollide = false
	floatingLabel(sign, info.Name .. " (+" .. math.floor(info.Bonus * 100) .. "% cash)", Color3.fromRGB(200, 255, 170), 3)
	m.Parent = folder
end

local function buildFences(plot, land, folder)
	local old = folder:FindFirstChild("Fence")
	if old then
		old:Destroy()
	end
	if land < 1 then
		return
	end
	local m = Instance.new("Model")
	m.Name = "Fence"
	local depth = LAND_DEPTH * land
	local white = Color3.fromRGB(245, 245, 245)
	local zMid = -32 - depth / 2
	for _, x in { -39.7, 39.7 } do
		tPart(m, plot, "Rail", Vector3.new(0.4, 0.5, depth), CFrame.new(x, 2, zMid), white, Enum.Material.WoodPlanks)
		tPart(m, plot, "Rail", Vector3.new(0.4, 0.5, depth), CFrame.new(x, 1, zMid), white, Enum.Material.WoodPlanks)
	end
	tPart(m, plot, "Rail", Vector3.new(80, 0.5, 0.4), CFrame.new(0, 2, -32 - depth + 0.3), white, Enum.Material.WoodPlanks)
	tPart(m, plot, "Rail", Vector3.new(80, 0.5, 0.4), CFrame.new(0, 1, -32 - depth + 0.3), white, Enum.Material.WoodPlanks)
	for z = -32, -32 - depth, -4 do
		for _, x in { -39.7, 39.7 } do
			tPart(m, plot, "Post", Vector3.new(0.6, 2.8, 0.6), CFrame.new(x, 1.4, z), white, Enum.Material.WoodPlanks)
		end
	end
	m.Parent = folder
end

local function house(m, plot, center, w, h, d, wallColor, wallMat, roofColor, roofMat)
	local cx, cz = center.X, center.Z
	tPart(m, plot, "Walls", Vector3.new(w, h, d), CFrame.new(cx, h / 2, cz), wallColor, wallMat)
	local roofH = h * 0.5
	-- two wedges meeting at the ridge (ridge runs along X)
	tPart(m, plot, "Roof", Vector3.new(w + 1, roofH, d / 2 + 0.5), CFrame.new(cx, h + roofH / 2, cz + d / 4 + 0.25), roofColor, roofMat, "WedgePart")
	tPart(m, plot, "Roof", Vector3.new(w + 1, roofH, d / 2 + 0.5), CFrame.new(cx, h + roofH / 2, cz - d / 4 - 0.25) * CFrame.Angles(0, math.pi, 0), roofColor, roofMat, "WedgePart")
	-- door and windows on the side facing the plot (+Z)
	local front = cz + d / 2 + 0.05
	tPart(m, plot, "Door", Vector3.new(math.min(4, w / 4), math.min(7, h * 0.7), 0.2), CFrame.new(cx, math.min(7, h * 0.7) / 2, front), Color3.fromRGB(110, 60, 30), Enum.Material.Wood)
	local winY = h * 0.6
	for _, wx in { -w / 3, w / 3 } do
		tPart(m, plot, "Window", Vector3.new(w / 6, h / 5, 0.2), CFrame.new(cx + wx, winY, front), Color3.fromRGB(255, 240, 160), Enum.Material.Neon)
	end
end

local function buildHome(plot, tier, folder)
	local old = folder:FindFirstChild("Home")
	if old then
		old:Destroy()
	end
	if tier < 1 then
		return
	end
	local m = Instance.new("Model")
	m.Name = "Home"
	local info = Territory.Home[tier]
	local labelPart
	if tier == 1 then
		local z = landCenterZ(1)
		tPart(m, plot, "Tent", Vector3.new(8, 5, 4), CFrame.new(14, 2.5, z + 2), Color3.fromRGB(230, 120, 40), Enum.Material.Fabric, "WedgePart")
		labelPart = tPart(m, plot, "Tent", Vector3.new(8, 5, 4), CFrame.new(14, 2.5, z - 2) * CFrame.Angles(0, math.pi, 0), Color3.fromRGB(230, 120, 40), Enum.Material.Fabric, "WedgePart")
		tPart(m, plot, "Campfire", Vector3.new(1.5, 0.6, 1.5), CFrame.new(14, 0.3, z + 7), Color3.fromRGB(255, 120, 30), Enum.Material.Neon)
	elseif tier == 2 then
		house(m, plot, Vector3.new(14, 0, landCenterZ(1) - 1), 12, 8, 10, Color3.fromRGB(150, 95, 55), Enum.Material.WoodPlanks, Color3.fromRGB(90, 50, 30), Enum.Material.Wood)
	elseif tier == 3 then
		house(m, plot, Vector3.new(12, 0, -52), 22, 11, 16, Color3.fromRGB(200, 90, 70), Enum.Material.Brick, Color3.fromRGB(60, 60, 75), Enum.Material.Slate)
	else
		house(m, plot, Vector3.new(6, 0, -62), 36, 16, 26, Color3.fromRGB(245, 245, 250), Enum.Material.Marble, Color3.fromRGB(255, 200, 40), Enum.Material.Foil)
		for _, x in { -8, -2, 14, 20 } do
			tPart(m, plot, "Column", Vector3.new(1.6, 16, 1.6), CFrame.new(x, 8, -62 + 13 + 1.5), Color3.fromRGB(255, 255, 255), Enum.Material.Marble)
		end
		tPart(m, plot, "Porch", Vector3.new(34, 0.6, 4), CFrame.new(6, 0.3, -62 + 13 + 2), Color3.fromRGB(230, 230, 235), Enum.Material.Marble)
	end
	labelPart = labelPart or m:FindFirstChild("Walls")
	if labelPart then
		floatingLabel(labelPart, "🏠 " .. info.Name .. " (+" .. math.floor(info.Bonus * 100) .. "% cash)", Color3.fromRGB(255, 230, 140), labelPart.Size.Y / 2 + 8)
	end
	m:SetAttribute("Tier", tier)
	m.Parent = folder
end

local function territoryPad(player, plot, folder, name, target, localPos, title, price, onBuy)
	local pads = folder:FindFirstChild("Pads")
	if not pads then
		pads = Instance.new("Folder")
		pads.Name = "Pads"
		pads.Parent = folder
	end
	local pad = pads:FindFirstChild(name)
	if pad and pad:GetAttribute("Target") ~= target then
		pad:Destroy()
		pad = nil
	end
	if not target then
		return
	end
	if not pad then
		pad = makePad(plot, name, localPos, title, Config.FormatCash(price), GREEN)
		pad:SetAttribute("Target", target)
		pad.Parent = pads
		local debounce = false
		pad.Touched:Connect(function(hit)
			if debounce then
				return
			end
			local toucher = Players:GetPlayerFromCharacter(hit.Parent)
			if toucher == player then
				debounce = true
				onBuy()
				task.wait(0.5)
				debounce = false
			end
		end)
	end
	local prof = profiles[player]
	pad.Color = prof and prof.Cash >= price and GREEN or RED
end

local refreshTerritory

local function buyTerritory(player, kind)
	local prof = profiles[player]
	local plot = plotOf[player]
	if not prof or not plot then
		return
	end
	local list = Territory[kind]
	local nextTier = (prof[kind] or 0) + 1
	local info = list[nextTier]
	if not info or prof.Cash < info.Price then
		return
	end
	if kind == "Home" and prof.Land < info.NeedsLand then
		return
	end
	prof.Cash -= info.Price
	prof[kind] = nextTier
	updateStats(player)
	refreshButtons(player)
	sfx(player, "Buy")
	local verb = kind == "Land" and "expanded their territory with the " or "built a "
	notify("all", player.DisplayName .. " " .. verb .. info.Name .. "!", Color3.fromRGB(170, 255, 140))
end

function refreshTerritory(player)
	local prof = profiles[player]
	local plot = plotOf[player]
	if not prof or not plot then
		return
	end
	local folder = territoryFolder(plot)
	for k = 1, prof.Land do
		if not folder:FindFirstChild("Land" .. k) then
			buildLand(plot, k, folder)
		end
	end
	if folder:GetAttribute("FenceLand") ~= prof.Land then
		folder:SetAttribute("FenceLand", prof.Land)
		buildFences(plot, prof.Land, folder)
	end
	-- open the back of the plot onto the new land
	if prof.Land >= 1 then
		plot.CurbBack.Transparency = 1
		plot.CurbBack.CanCollide = false
		local walls = plot.Items:FindFirstChild("Walls")
		local back = walls and walls:FindFirstChild("WallBack", true)
		if back then
			back.Transparency = 1
			back.CanCollide = false
		end
	end
	local home = folder:FindFirstChild("Home")
	if (home and home:GetAttribute("Tier") or 0) ~= prof.Home then
		buildHome(plot, prof.Home, folder)
		applyTheme(plot, prof.Rebirths)
	end
	refreshWorkers(player, plot, folder)
	refreshFarm(player, plot, folder)
	-- next land pad sits on the grass just past your current edge
	local nextLand = prof.Land + 1
	local landInfo = Territory.Land[nextLand]
	territoryPad(player, plot, folder, "LandPad", landInfo and ("Land" .. nextLand),
		Vector3.new(0, -1, -32 - LAND_DEPTH * prof.Land - 4),
		landInfo and ("Buy " .. landInfo.Name .. " Land") or "", landInfo and landInfo.Price or 0, function()
			buyTerritory(player, "Land")
		end)
	-- next home tier pad sits on your backyard once you own enough land
	local nextHome = prof.Home + 1
	local homeInfo = Territory.Home[nextHome]
	local canHome = homeInfo and prof.Land >= homeInfo.NeedsLand
	territoryPad(player, plot, folder, "HomePad", canHome and ("Home" .. nextHome) or nil,
		Vector3.new(-14, 0, landCenterZ(1)),
		homeInfo and ((prof.Home == 0 and "Build a " or "Upgrade to ") .. homeInfo.Name) or "", homeInfo and homeInfo.Price or 0, function()
			buyTerritory(player, "Home")
		end)
end

----------------------------------------------------------------
-- Animal Farm: a pen beside your plot. Buy animals with cash; each one
-- wanders around and poops its own kind of poop. Walk over a fresh poop
-- for 2x, or it gets scooped for 1x after a few seconds.
----------------------------------------------------------------
do -- own scope (the script is near Luau's 200 top-level locals limit)
local ANIMALS = {
	{ Id = "Chicken", Name = "Chicken", Price = 2500, Poop = "Chicken Poop", Color = Color3.fromRGB(245, 240, 225) },
	{ Id = "Pig", Name = "Pig", Price = 25000, Poop = "Pig Poop", Color = Color3.fromRGB(255, 160, 175) },
	{ Id = "Sheep", Name = "Sheep", Price = 150000, Poop = "Sheep Poop", Color = Color3.fromRGB(230, 210, 170) },
	{ Id = "Cow", Name = "Cow", Price = 750000, Poop = "Cow Poop", Color = Color3.fromRGB(110, 70, 35) },
	{ Id = "Bear", Name = "Bear", Price = 5000000, Poop = "Bear Poop", Color = Color3.fromRGB(70, 40, 20) },
	{ Id = "Elephant", Name = "Elephant", Price = 40000000, Poop = "Elephant Poop", Color = Color3.fromRGB(130, 130, 140) },
	{ Id = "Unicorn", Name = "Unicorn", Price = 300000000, Poop = "Unicorn Poop", Color = Color3.fromRGB(255, 120, 230) },
	{ Id = "Dragon", Name = "Dragon", Price = 2500000000, Poop = "Dragon Poop", Color = Color3.fromRGB(255, 110, 30) },
}
local ANIMAL_MAX = 3 -- each animal can be bought 3 times; each copy costs 2.5x more
local ANIMAL_COST_STEP = 2.5
local FARM_CENTER = Vector3.new(64, 0, -2) -- local to plot.Origin, on the plot's right side
local FARM_SIZE = Vector2.new(38, 54)
local farms = {} -- [plot] = { owner, folder, animals = { {model, root, info, nextMove, nextPoop} } }

local function animalInfo(id)
	for i, a in ANIMALS do
		if a.Id == id then
			return a, i
		end
	end
end

local function animalPrice(info, owned)
	return math.floor(info.Price * ANIMAL_COST_STEP ^ owned)
end

local function animalPoopValue(player, info)
	-- about 10 minutes to pay back the first one, boosted by your cash multiplier
	return math.max(5, math.floor(info.Price / 100 * cashMult(player)))
end

local function buildAnimalModel(id, scaleMult)
	local m = Instance.new("Model")
	m.Name = id
	local root = Instance.new("Part")
	root.Name = "Root"
	root.Size = Vector3.new(1, 1, 1)
	root.Transparency = 1
	root.Anchored = true
	root.CanCollide = false
	root.CanQuery = false
	root.CanTouch = false
	root.Parent = m
	m.PrimaryPart = root
	local S = ({ Chicken = 0.6, Pig = 0.9, Sheep = 1, Cow = 1.3, Bear = 1.4, Elephant = 2, Unicorn = 1.4, Dragon = 1.8 })[id] * (scaleMult or 1)
	local function p(name, size, cf, color, mat, shape)
		local part = Instance.new("Part")
		part.Name = name
		part.Size = size * S
		part.CFrame = root.CFrame * CFrame.new(cf.Position * S) * (cf - cf.Position)
		part.Color = color
		part.Material = mat or Enum.Material.SmoothPlastic
		part.TopSurface = Enum.SurfaceType.Smooth
		part.BottomSurface = Enum.SurfaceType.Smooth
		if shape then
			part.Shape = shape
		end
		part.Anchored = false
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.Massless = true
		local w = Instance.new("WeldConstraint")
		w.Part0 = root
		w.Part1 = part
		w.Parent = part
		part.Parent = m
		return part
	end
	local black = Color3.fromRGB(20, 20, 20)
	local function eyes(z, y, x)
		p("Eye", Vector3.new(0.18, 0.18, 0.05), CFrame.new(-x, y, z), black)
		p("Eye", Vector3.new(0.18, 0.18, 0.05), CFrame.new(x, y, z), black)
	end
	local function legs(col, w, h, l)
		for _, xz in { { -w, -l }, { w, -l }, { -w, l }, { w, l } } do
			p("Leg", Vector3.new(0.35, h, 0.35), CFrame.new(xz[1], h / 2, xz[2]), col)
		end
	end
	if id == "Chicken" then
		local white = Color3.fromRGB(250, 250, 245)
		p("Body", Vector3.new(1.4, 1.4, 1.6), CFrame.new(0, 1.5, 0), white, nil, Enum.PartType.Ball)
		p("Head", Vector3.new(0.9, 0.9, 0.9), CFrame.new(0, 2.5, -0.7), white, nil, Enum.PartType.Ball)
		p("Comb", Vector3.new(0.2, 0.4, 0.6), CFrame.new(0, 3.05, -0.7), Color3.fromRGB(230, 30, 30))
		p("Beak", Vector3.new(0.3, 0.2, 0.4), CFrame.new(0, 2.45, -1.25), Color3.fromRGB(255, 180, 30))
		eyes(-1.12, 2.65, 0.22)
		for _, x in { -0.3, 0.3 } do
			p("Leg", Vector3.new(0.15, 0.9, 0.15), CFrame.new(x, 0.45, 0), Color3.fromRGB(255, 180, 30))
		end
	elseif id == "Pig" then
		local pink = Color3.fromRGB(255, 165, 180)
		p("Body", Vector3.new(1.6, 1.3, 2.2), CFrame.new(0, 1.35, 0), pink)
		p("Head", Vector3.new(1.2, 1.1, 1), CFrame.new(0, 1.6, -1.5), pink)
		p("Snout", Vector3.new(0.6, 0.45, 0.25), CFrame.new(0, 1.45, -2.1), Color3.fromRGB(240, 120, 145))
		for _, x in { -0.4, 0.4 } do
			p("Ear", Vector3.new(0.3, 0.3, 0.15), CFrame.new(x, 2.25, -1.4), pink)
		end
		eyes(-2.01, 1.85, 0.3)
		legs(pink, 0.55, 0.7, 0.75)
	elseif id == "Sheep" then
		local wool = Color3.fromRGB(250, 250, 250)
		p("Body", Vector3.new(1.9, 1.6, 2.4), CFrame.new(0, 1.5, 0), wool, Enum.Material.Fabric, Enum.PartType.Ball)
		p("Head", Vector3.new(0.8, 0.9, 0.9), CFrame.new(0, 1.9, -1.4), Color3.fromRGB(50, 45, 45))
		eyes(-1.86, 2.05, 0.2)
		legs(Color3.fromRGB(50, 45, 45), 0.5, 0.8, 0.7)
	elseif id == "Cow" then
		local white = Color3.fromRGB(245, 245, 245)
		p("Body", Vector3.new(1.6, 1.3, 2.6), CFrame.new(0, 1.75, 0), white)
		for _, sp in { { 0.81, 1.9, 0.4 }, { -0.81, 1.6, -0.5 }, { 0.3, 2.41, -0.6 } } do
			p("Spot", Vector3.new(0.05, 0.6, 0.7), CFrame.new(sp[1], sp[2], sp[3]) * (sp[2] > 2.3 and CFrame.Angles(0, 0, math.rad(90)) or CFrame.new()), black)
		end
		p("Head", Vector3.new(1, 1, 1), CFrame.new(0, 2.1, -1.7), white)
		p("Nose", Vector3.new(0.8, 0.45, 0.3), CFrame.new(0, 1.8, -2.3), Color3.fromRGB(255, 180, 190))
		for _, x in { -0.45, 0.45 } do
			p("Horn", Vector3.new(0.15, 0.4, 0.15), CFrame.new(x, 2.75, -1.6), Color3.fromRGB(240, 230, 200))
		end
		eyes(-2.21, 2.35, 0.25)
		legs(white, 0.55, 1.1, 0.9)
	elseif id == "Bear" then
		local brown = Color3.fromRGB(110, 70, 40)
		p("Body", Vector3.new(1.8, 1.6, 2.4), CFrame.new(0, 1.6, 0), brown, Enum.Material.Fabric)
		p("Head", Vector3.new(1.3, 1.2, 1.1), CFrame.new(0, 2.2, -1.5), brown, Enum.Material.Fabric)
		p("Muzzle", Vector3.new(0.6, 0.45, 0.3), CFrame.new(0, 2, -2.15), Color3.fromRGB(200, 160, 110))
		for _, x in { -0.5, 0.5 } do
			p("Ear", Vector3.new(0.4, 0.4, 0.3), CFrame.new(x, 2.9, -1.4), brown, nil, Enum.PartType.Ball)
		end
		eyes(-2.06, 2.45, 0.3)
		legs(brown, 0.6, 0.9, 0.8)
	elseif id == "Elephant" then
		local grey = Color3.fromRGB(150, 150, 160)
		p("Body", Vector3.new(2, 1.7, 2.6), CFrame.new(0, 2.1, 0), grey)
		p("Head", Vector3.new(1.3, 1.3, 1), CFrame.new(0, 2.6, -1.7), grey)
		p("Trunk", Vector3.new(0.35, 1.5, 0.35), CFrame.new(0, 1.7, -2.3), grey)
		for _, x in { -1, 1 } do
			p("Ear", Vector3.new(0.15, 1.2, 1), CFrame.new(x, 2.6, -1.4), Color3.fromRGB(170, 160, 170))
			p("Tusk", Vector3.new(0.12, 0.12, 0.6), CFrame.new(x * 0.35, 2.1, -2.3), Color3.fromRGB(250, 245, 230))
		end
		eyes(-2.21, 2.9, 0.35)
		legs(grey, 0.6, 1.3, 0.9)
	elseif id == "Unicorn" then
		local white = Color3.fromRGB(250, 250, 255)
		p("Body", Vector3.new(1.3, 1.2, 2.4), CFrame.new(0, 2, 0), white)
		p("Neck", Vector3.new(0.6, 1.2, 0.6), CFrame.new(0, 2.8, -1.1) * CFrame.Angles(math.rad(-25), 0, 0), white)
		p("Head", Vector3.new(0.7, 0.7, 1.1), CFrame.new(0, 3.4, -1.6), white)
		p("Horn", Vector3.new(0.15, 0.9, 0.15), CFrame.new(0, 4.1, -1.7), Color3.fromRGB(255, 210, 60), Enum.Material.Neon)
		p("Mane", Vector3.new(0.2, 1.3, 0.9), CFrame.new(0, 3.2, -0.9), Color3.fromRGB(255, 120, 230), Enum.Material.Neon)
		p("Tail", Vector3.new(0.2, 1, 0.3), CFrame.new(0, 1.8, 1.3), Color3.fromRGB(140, 200, 255), Enum.Material.Neon)
		eyes(-2.16, 3.5, 0.2)
		legs(white, 0.45, 1.4, 0.9)
	elseif id == "Dragon" then
		local red = Color3.fromRGB(200, 40, 30)
		p("Body", Vector3.new(1.5, 1.3, 2.6), CFrame.new(0, 1.8, 0), red)
		p("Head", Vector3.new(1, 0.9, 1.3), CFrame.new(0, 2.6, -1.8), red)
		p("Tail", Vector3.new(0.5, 0.5, 2), CFrame.new(0, 1.5, 2.1), red)
		for _, x in { -1, 1 } do
			p("Wing", Vector3.new(1.8, 0.1, 1.4), CFrame.new(x * 1.5, 2.8, 0) * CFrame.Angles(0, 0, math.rad(x * 25)), Color3.fromRGB(255, 140, 30))
			p("Horn", Vector3.new(0.15, 0.5, 0.15), CFrame.new(x * 0.3, 3.2, -1.6), Color3.fromRGB(255, 220, 120))
		end
		eyes(-2.46, 2.8, 0.25)
		legs(red, 0.55, 1, 0.9)
		local fire = Instance.new("Fire")
		fire.Size = 3
		fire.Heat = 2
		fire.Parent = m:FindFirstChild("Head")
	end
	return m, root
end

local function farmCf(plot, x, y, z)
	return plot.Origin.CFrame * CFrame.new(FARM_CENTER + Vector3.new(x, y, z))
end

local function randomPenCf(plot)
	local x = (math.random() - 0.5) * (FARM_SIZE.X - 8)
	local z = (math.random() - 0.5) * (FARM_SIZE.Y - 16) - 2
	return farmCf(plot, x, 0.6, z)
end

local function buildFarmPen(plot, folder)
	local m = Instance.new("Model")
	m.Name = "Farm"
	local W, D = FARM_SIZE.X, FARM_SIZE.Y
	local wood = Color3.fromRGB(150, 100, 55)
	local function fp(name, size, x, y, z, color, mat, props)
		local part = Instance.new("Part")
		part.Name = name
		part.Size = size
		part.CFrame = farmCf(plot, x, y, z)
		part.Anchored = true
		part.Color = color
		part.Material = mat or Enum.Material.SmoothPlastic
		part.TopSurface = Enum.SurfaceType.Smooth
		part.BottomSurface = Enum.SurfaceType.Smooth
		for k, v in props or {} do
			part[k] = v
		end
		part.Parent = m
		return part
	end
	fp("Grass", Vector3.new(W, 0.4, D), 0, 0.2, 0, Color3.fromRGB(110, 190, 80), Enum.Material.Grass)
	fp("Mud", Vector3.new(10, 0.1, 8), -6, 0.45, 4, Color3.fromRGB(110, 75, 45), Enum.Material.Mud)
	-- fence, with a wide gate on the side facing your plot
	local function rail(len, x, z, alongX)
		for _, y in { 1.2, 2.4 } do
			fp("Rail", alongX and Vector3.new(len, 0.4, 0.4) or Vector3.new(0.4, 0.4, len), x, y, z, wood, Enum.Material.WoodPlanks)
		end
	end
	rail(W, 0, D / 2, true)
	rail(W, 0, -D / 2, true)
	rail(D, W / 2, 0, false)
	local gate = 14
	local seg = (D - gate) / 2
	rail(seg, -W / 2, D / 2 - seg / 2, false)
	rail(seg, -W / 2, -D / 2 + seg / 2, false)
	for _, c in { { -W / 2, D / 2 }, { W / 2, D / 2 }, { -W / 2, -D / 2 }, { W / 2, -D / 2 }, { -W / 2, gate / 2 }, { -W / 2, -gate / 2 } } do
		fp("Post", Vector3.new(0.8, 3.2, 0.8), c[1], 1.6, c[2], wood, Enum.Material.Wood)
	end
	-- red barn at the back
	local red = Color3.fromRGB(190, 40, 35)
	fp("Barn", Vector3.new(16, 9, 8), 8, 4.9, -D / 2 + 5, red, Enum.Material.WoodPlanks)
	fp("BarnDoor", Vector3.new(6, 6, 0.3), 8, 3.4, -D / 2 + 9.1, Color3.fromRGB(245, 245, 245), Enum.Material.WoodPlanks)
	local roof = fp("BarnRoof", Vector3.new(17, 1, 10), 8, 10, -D / 2 + 5, Color3.fromRGB(90, 60, 40), Enum.Material.WoodPlanks)
	local sign = fp("FarmSign", Vector3.new(12, 3, 0.4), 8, 12.2, -D / 2 + 9.2, Color3.fromRGB(255, 240, 200), Enum.Material.WoodPlanks)
	local bb = Instance.new("BillboardGui")
	bb.Size = UDim2.fromOffset(260, 60)
	bb.StudsOffset = Vector3.new(0, 1, 0)
	bb.MaxDistance = 120
	bb.LightInfluence = 0
	local t = Instance.new("TextLabel")
	t.Size = UDim2.fromScale(1, 1)
	t.BackgroundTransparency = 1
	t.Font = Enum.Font.FredokaOne
	t.TextScaled = true
	t.TextStrokeTransparency = 0
	t.TextColor3 = Color3.fromRGB(255, 230, 120)
	t.Text = "🐄 ANIMAL FARM 🐔\nAnimals make poop = cash!"
	t.Parent = bb
	bb.Parent = sign
	-- trough + hay
	fp("Trough", Vector3.new(8, 1.2, 2), -10, 0.9, -D / 2 + 4, wood, Enum.Material.WoodPlanks)
	fp("Hay", Vector3.new(7.5, 0.4, 1.6), -10, 1.4, -D / 2 + 4, Color3.fromRGB(235, 200, 90), Enum.Material.Grass)
	for _, xz in { { -15, -12 }, { 15, 10 } } do
		fp("HayBale", Vector3.new(3, 2, 2), xz[1], 1.4, xz[2], Color3.fromRGB(230, 195, 90), Enum.Material.Grass)
	end
	local poops = Instance.new("Folder")
	poops.Name = "FarmPoops"
	poops.Parent = m
	local animals = Instance.new("Folder")
	animals.Name = "Animals"
	animals.Parent = m
	local shop = Instance.new("Folder")
	shop.Name = "Shop"
	shop.Parent = m
	m.Parent = folder
	return m
end

local buyAnimal

local function refreshShopPedestal(player, plot, farmModel, info, i)
	local prof = profiles[player]
	local owned = prof and prof.Animals[info.Id] or 0
	local ped = farmModel.Shop:FindFirstChild(info.Id)
	local spacing = FARM_SIZE.X / #ANIMALS
	local x = -FARM_SIZE.X / 2 + spacing * (i - 0.5)
	local z = FARM_SIZE.Y / 2 + 3.5
	if not ped then
		ped = Instance.new("Part")
		ped.Name = info.Id
		ped.Size = Vector3.new(spacing - 0.6, 2, 4)
		ped.CFrame = farmCf(plot, x, 1, z)
		ped.Anchored = true
		ped.Material = Enum.Material.WoodPlanks
		ped.Color = Color3.fromRGB(240, 220, 170)
		ped.Parent = farmModel.Shop
		local mini, mroot = buildAnimalModel(info.Id, 0.55)
		mini:PivotTo(farmCf(plot, x, 2, z) * CFrame.Angles(0, math.pi, 0))
		mini.Parent = ped
		local bb = Instance.new("BillboardGui")
		bb.Name = "Tag"
		bb.Size = UDim2.fromOffset(110, 62)
		bb.StudsOffset = Vector3.new(0, 4.6, 0)
		bb.MaxDistance = 45
		bb.LightInfluence = 0
		local t = Instance.new("TextLabel")
		t.Name = "Text"
		t.Size = UDim2.fromScale(1, 1)
		t.BackgroundTransparency = 1
		t.Font = Enum.Font.FredokaOne
		t.TextScaled = true
		t.TextStrokeTransparency = 0
		t.Parent = bb
		bb.Parent = ped
		local pr = Instance.new("ProximityPrompt")
		pr.Name = "BuyPrompt"
		pr.HoldDuration = 0.3
		pr.MaxActivationDistance = 9
		pr.RequiresLineOfSight = false
		pr.Parent = ped
		pr.Triggered:Connect(function(who)
			if who ~= player then
				notify(who, "This is " .. player.DisplayName .. "'s farm. Buy animals at your own plot!", Color3.fromRGB(255, 200, 120))
				return
			end
			buyAnimal(player, info.Id)
		end)
	end
	local t = ped.Tag.Text
	local pr = ped.BuyPrompt
	if owned >= ANIMAL_MAX then
		t.Text = info.Name .. "\nMAXED " .. owned .. "/" .. ANIMAL_MAX
		t.TextColor3 = Color3.fromRGB(255, 220, 90)
		pr.Enabled = false
	else
		local price = animalPrice(info, owned)
		t.Text = info.Name .. " " .. owned .. "/" .. ANIMAL_MAX .. "\n" .. Config.FormatCash(price)
		t.TextColor3 = prof and prof.Cash >= price and Color3.fromRGB(140, 255, 140) or Color3.fromRGB(255, 130, 130)
		pr.ActionText = "Buy " .. info.Name
		pr.ObjectText = Config.FormatCash(price)
		pr.Enabled = true
	end
end

local function spawnAnimal(plot, farm, info)
	local model, root = buildAnimalModel(info.Id)
	model:PivotTo(randomPenCf(plot))
	model.Parent = farm.model.Animals
	table.insert(farm.animals, {
		model = model,
		root = root,
		info = info,
		nextMove = os.clock() + math.random() * 3,
		nextPoop = os.clock() + 3 + math.random() * 5,
	})
end

refreshFarm = function(player, plot, territory)
	local prof = profiles[player]
	if not prof then
		return
	end
	local farm = farms[plot]
	if not farm or farm.owner ~= player or not farm.model.Parent then
		local old = territory:FindFirstChild("Farm")
		if old then
			old:Destroy()
		end
		farm = { owner = player, model = buildFarmPen(plot, territory), animals = {} }
		farms[plot] = farm
	end
	-- spawn any animals you own that aren't in the pen yet
	local have = {}
	for _, a in farm.animals do
		have[a.info.Id] = (have[a.info.Id] or 0) + 1
	end
	for i, info in ANIMALS do
		for _ = (have[info.Id] or 0) + 1, math.min(ANIMAL_MAX, prof.Animals[info.Id] or 0) do
			spawnAnimal(plot, farm, info)
		end
		refreshShopPedestal(player, plot, farm.model, info, i)
	end
end

buyAnimal = function(player, id)
	local prof = profiles[player]
	local plot = plotOf[player]
	local info = animalInfo(id)
	if not prof or not plot or not info then
		return
	end
	local owned = prof.Animals[id] or 0
	if owned >= ANIMAL_MAX then
		return
	end
	local price = animalPrice(info, owned)
	if prof.Cash < price then
		notify(player, "You need " .. Config.FormatCash(price) .. " for a " .. info.Name .. ".", Color3.fromRGB(255, 130, 130))
		return
	end
	prof.Cash -= price
	prof.Animals[id] = owned + 1
	updateStats(player)
	refreshButtons(player)
	sfx(player, "Buy")
	notify(player, "🐾 You bought a " .. info.Name .. "! It poops " .. info.Poop .. " worth " .. Config.FormatCash(animalPoopValue(player, info)) .. ".", Color3.fromRGB(170, 255, 140))
	if info.Price >= 5000000 and owned == 0 then
		notify("all", player.DisplayName .. " got a " .. info.Name .. " for their farm!", Color3.fromRGB(255, 220, 120))
	end
	refreshTerritory(player)
end

local function collectFarmPoop(poop, player, bonus)
	if poop:GetAttribute("Done") then
		return
	end
	poop:SetAttribute("Done", true)
	local info = animalInfo(poop:GetAttribute("Animal"))
	if info and profiles[player] then
		local amount = animalPoopValue(player, info) * bonus
		grantCash(player, amount)
		local prof = profiles[player]
		prof.TotalEarned += amount
		popup(poop:GetPivot().Position + Vector3.new(0, 2, 0), "+" .. Config.FormatCash(amount) .. (bonus > 1 and " FRESH!" or ""), info.Color)
	end
	poop:Destroy()
end

local function dropFarmPoop(plot, farm, a)
	local folder = farm.model:FindFirstChild("FarmPoops")
	if not folder or #folder:GetChildren() >= 40 then
		return
	end
	local info = a.info
	local m = Instance.new("Model")
	m.Name = info.Poop
	m:SetAttribute("Animal", info.Id)
	local size = ({ Chicken = 0.6, Pig = 0.8, Sheep = 0.8, Cow = 1.1, Bear = 1.1, Elephant = 1.6, Unicorn = 1.1, Dragon = 1.3 })[info.Id]
	local behind = a.root.CFrame * CFrame.new(0, 0, 1.5 * size)
	local base = CFrame.new(behind.Position.X, a.root.Position.Y - 0.3, behind.Position.Z)
	local neon = info.Id == "Unicorn" or info.Id == "Dragon"
	local first
	for k, d in { { 1.4, 0.35 }, { 1.05, 0.85 }, { 0.65, 1.25 } } do
		local part = Instance.new("Part")
		part.Shape = Enum.PartType.Ball
		part.Size = Vector3.one * d[1] * size
		part.CFrame = base * CFrame.new(0, d[2] * size, 0)
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.Color = info.Color
		part.Material = neon and Enum.Material.Neon or Enum.Material.SmoothPlastic
		part.Parent = m
		first = first or part
		part.Touched:Connect(function(hit)
			local who = Players:GetPlayerFromCharacter(hit.Parent)
			if who and who == farm.owner then
				collectFarmPoop(m, who, 2)
			end
		end)
	end
	m.PrimaryPart = first
	m.Parent = folder
	task.delay(10, function()
		if m.Parent and farm.owner.Parent then
			collectFarmPoop(m, farm.owner, 1)
		end
	end)
end

task.spawn(function()
	while true do
		local now = os.clock()
		for plot, farm in farms do
			if not farm.model.Parent or plotOf[farm.owner] ~= plot then
				farms[plot] = nil
			else
				for _, a in farm.animals do
					if a.root.Parent then
						if now >= a.nextMove then
							a.nextMove = now + 3 + math.random() * 4
							local target = randomPenCf(plot)
							local from = a.root.Position
							local dist = (target.Position - from).Magnitude
							local face = CFrame.lookAt(from, Vector3.new(target.Position.X, from.Y, target.Position.Z))
							a.root.CFrame = face
							TweenService:Create(a.root, TweenInfo.new(math.clamp(dist / 5, 1, 4), Enum.EasingStyle.Linear), { CFrame = face - face.Position + target.Position }):Play()
						end
						if now >= a.nextPoop then
							a.nextPoop = now + 5 + math.random() * 3
							dropFarmPoop(plot, farm, a)
						end
					end
				end
			end
		end
		task.wait(0.25)
	end
end)

-- keep pedestal prices green/red as your cash changes
task.spawn(function()
	while true do
		task.wait(2)
		for plot, farm in farms do
			if farm.model.Parent and profiles[farm.owner] then
				for i, info in ANIMALS do
					refreshShopPedestal(farm.owner, plot, farm.model, info, i)
				end
			end
		end
	end
end)

end -- Animal Farm

----------------------------------------------------------------
-- Workers: hire with in-game cash, they stand on your plot and help
----------------------------------------------------------------
local function workerInfo(id)
	for i, w in Config.Workers do
		if w.Id == id then
			return w, i
		end
	end
end

local function buildWorkerNpc(plot, folder, w, i)
	local m = Instance.new("Model")
	m.Name = w.Id
	local base = plot.Origin.CFrame * CFrame.new(-35, 0, -22 + (i - 1) * 9) * CFrame.Angles(0, math.rad(-90), 0)
	local function p(name, size, cf, color, mat)
		local part = Instance.new("Part")
		part.Name = name
		part.Size = size
		part.CFrame = base * cf
		part.Anchored = true
		part.Color = color
		part.Material = mat or Enum.Material.SmoothPlastic
		part.TopSurface = Enum.SurfaceType.Smooth
		part.BottomSurface = Enum.SurfaceType.Smooth
		part.Parent = m
		return part
	end
	local skin = Color3.fromRGB(255, 205, 150)
	p("LegL", Vector3.new(0.9, 2, 0.9), CFrame.new(-0.5, 1, 0), Color3.fromRGB(40, 50, 90))
	p("LegR", Vector3.new(0.9, 2, 0.9), CFrame.new(0.5, 1, 0), Color3.fromRGB(40, 50, 90))
	p("Torso", Vector3.new(2, 2, 1), CFrame.new(0, 3, 0), w.Color)
	p("ArmL", Vector3.new(0.8, 2, 0.8), CFrame.new(-1.4, 3, 0), skin)
	p("ArmR", Vector3.new(0.8, 2, 0.8), CFrame.new(1.4, 3, 0), skin)
	local head = p("Head", Vector3.new(1.2, 1.2, 1.2), CFrame.new(0, 4.6, 0), skin)
	p("Hat", Vector3.new(1.4, 0.5, 1.4), CFrame.new(0, 5.4, 0), w.Color, Enum.Material.Fabric)
	local tool = p("Tool", Vector3.new(0.3, 2.6, 0.3), CFrame.new(1.4, 3.2, -0.8) * CFrame.Angles(math.rad(30), 0, 0), Color3.fromRGB(150, 100, 60), Enum.Material.Wood)
	tool.CanCollide = false
	local bb = Instance.new("BillboardGui")
	bb.Size = UDim2.fromOffset(160, 36)
	bb.StudsOffset = Vector3.new(0, 1.8, 0)
	bb.MaxDistance = 60
	local t = Instance.new("TextLabel")
	t.Size = UDim2.fromScale(1, 1)
	t.BackgroundTransparency = 1
	t.Font = Enum.Font.FredokaOne
	t.TextScaled = true
	t.TextStrokeTransparency = 0
	t.TextColor3 = Color3.new(1, 1, 1)
	t.Text = w.Name
	t.Parent = bb
	bb.Parent = head
	m.Parent = folder
end

refreshWorkers = function(player, plot, territory)
	local prof = profiles[player]
	local folder = territory:FindFirstChild("Workers")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "Workers"
		folder.Parent = territory
	end
	for id in prof.Workers do
		local w, i = workerInfo(id)
		if w and not folder:FindFirstChild(id) then
			buildWorkerNpc(plot, folder, w, i)
		end
	end
end

local function hireWorker(player, id)
	local prof = profiles[player]
	local w = workerInfo(id)
	if not prof or not w then
		return { ok = false, msg = "Unknown worker." }
	end
	if prof.Workers[id] then
		return { ok = false, msg = "Already hired!" }
	end
	if prof.Cash < w.Price then
		return { ok = false, msg = "Not enough cash." }
	end
	prof.Cash -= w.Price
	prof.Workers[id] = true
	updateStats(player)
	refreshButtons(player)
	sfx(player, "Buy")
	notify(player, "You hired a " .. w.Name .. "! " .. w.Desc, w.Color)
	return { ok = true }
end

-- Poop Scooper: sells poop that has sat still on your plot for a while
local scoopSeen = setmetatable({}, { __mode = "k" })
task.spawn(function()
	while true do
		task.wait(3)
		for player, plot in plotOf do
			local prof = profiles[player]
			if prof and prof.Workers.Scooper then
				for _, model in plot.Drops:GetChildren() do
					local root = model.PrimaryPart
					if root and not model:GetAttribute("Sold") and not model:GetAttribute("Carried") and not model:GetAttribute("Pending") then
						local seen = scoopSeen[model]
						if root.AssemblyLinearVelocity.Magnitude > 1 then
							scoopSeen[model] = nil
						elseif not seen then
							scoopSeen[model] = os.clock()
						elseif os.clock() - seen > 8 then
							collectPoop(model, player, plot, true)
						end
					end
				end
			end
		end
	end
end)

function refreshButtons(player)
	local prof = profiles[player]
	local plot = plotOf[player]
	if not prof or not plot then
		return
	end
	local wanted = {}
	for _, item in Config.Items do
		if not prof.Items[item.Id] and item.ButtonPos and (not item.Requires or prof.Items[item.Requires]) then
			wanted[item.Id] = item
		end
	end
	for _, pad in plot.Buttons:GetChildren() do
		if not wanted[pad.Name] then
			pad:Destroy()
		end
	end
	for id, item in wanted do
		local pad = plot.Buttons:FindFirstChild(id)
		if not pad then
			pad = makePad(plot, id, item.ButtonPos, item.Name, Config.FormatCash(item.Price), GREEN)
			local debounce = false
			pad.Touched:Connect(function(hit)
				if debounce then
					return
				end
				local toucher = Players:GetPlayerFromCharacter(hit.Parent)
				if toucher and toucher == player then
					debounce = true
					buy(player, item)
					task.wait(0.5)
					debounce = false
				end
			end)
		end
		pad.Color = prof.Cash >= item.Price and GREEN or RED
	end
	refreshTerritory(player)
end

----------------------------------------------------------------
-- Plots
----------------------------------------------------------------
local function setSign(plot, text)
	plot.OwnerSign.Label.Text.Text = text
	local bb = plot:FindFirstChild("NameBillboard")
	if bb then
		for _, gui in bb.Board:GetChildren() do
			if gui:IsA("SurfaceGui") then
				gui.Text.Text = text == "Unclaimed Plot" and "UNCLAIMED PLOT" or text
			end
		end
	end
end

local function setClaimPadVisible(plot, visible)
	local pad = plot.ClaimPad
	pad.Transparency = visible and 0 or 1
	pad.CanTouch = visible
	pad.CanCollide = visible
	pad.Label.Enabled = visible
end

local function estimateIncomePerSecond(player)
	local prof = profiles[player]
	local ev = 0
	for _, p in Config.Poops do
		ev += p.Weight / 100 * p.Value
	end
	local proc = 1
	for _, id in { "Squisher", "Fertilizer", "Rocket" } do
		local t = prof.Items[id] and Templates[id]:FindFirstChild("Zone")
		if t then
			proc *= t:GetAttribute("Multiplier")
		end
	end
	local total = 0
	for id in prof.Items do
		local t = Templates:FindFirstChild(id)
		local drop = t and t:FindFirstChild("Drop")
		if drop then
			total += ev * (drop:GetAttribute("ValueMult") or 1) / (drop:GetAttribute("Interval") or 2)
		end
	end
	if not prof.Items.Conveyor then
		proc = 0.2 -- without a conveyor, poop only sells by clicking
	end
	return total * proc
end

local function claim(player, plot)
	local prof = profiles[player]
	if plotOf[player] or plot:GetAttribute("OwnerId") ~= 0 or not prof or not prof.Loaded then
		return
	end
	plotOf[player] = plot
	plot:SetAttribute("OwnerId", player.UserId)
	player:SetAttribute("Plot", plot.Name)
	local wc = (passes[player] and passes[player].VIP) and Config.WallColors[prof.WallColor or 0] or nil
	plot:SetAttribute("WallColor", wc and wc.Color or nil)
	setSign(plot, player.DisplayName .. "'s Poop Tycoon")
	setClaimPadVisible(plot, false)
	prof.Items.Toilet1 = true
	for _, item in Config.Items do
		if prof.Items[item.Id] then
			buildItem(plot, item.Id)
		end
	end
	if passes[player] and passes[player].VIP then
		buildVipThrone(plot)
	end
	applyTheme(plot, prof.Rebirths)
	refreshButtons(player)
	givePlunger(player)
	-- Septic Tank: offline earnings
	if prof.Items.Septic and prof.LastOnline > 0 and not prof.SepticPaid then
		prof.SepticPaid = true
		local secs = math.clamp(os.time() - prof.LastOnline, 0, Config.SepticMaxHours * 3600)
		local amount = estimateIncomePerSecond(player) * secs * Config.SepticEfficiency
		if amount >= 1 then
			local got = addCash(player, amount, false)
			notify(player, "Your Septic Tank collected " .. Config.FormatCash(got) .. " while you were away!", Color3.fromRGB(170, 255, 140))
			sfx(player, "Flush")
		end
	end
end

local function unclaim(player)
	local plot = plotOf[player]
	if not plot then
		return
	end
	plotOf[player] = nil
	player:SetAttribute("Plot", nil)
	for _, folder in { plot.Items, plot.Buttons, plot.Drops } do
		folder:ClearAllChildren()
	end
	local tf = plot:FindFirstChild("Territory")
	if tf then
		tf:Destroy()
	end
	plot.CurbBack.Transparency = 0
	plot.CurbBack.CanCollide = true
	plot:SetAttribute("OwnerId", 0)
	plot:SetAttribute("WallColor", nil)
	setSign(plot, "Unclaimed Plot")
	setClaimPadVisible(plot, true)
	applyTheme(plot, 0)
end

local function rebirth(player)
	local prof = profiles[player]
	local plot = plotOf[player]
	if not prof or not prof.Items.SigmaSewer then
		return false, "Build THE SIGMA SEWER first."
	end
	prof.Rebirths += 1
	prof.Cash = 0
	prof.Items = { Toilet1 = true }
	if plot then
		for _, folder in { plot.Items, plot.Buttons, plot.Drops } do
			folder:ClearAllChildren()
		end
		buildItem(plot, "Toilet1")
		if passes[player] and passes[player].VIP then
			buildVipThrone(plot)
		end
		applyTheme(plot, prof.Rebirths)
		refreshButtons(player)
	end
	updateStats(player)
	local theme = Config.ThemeFor(prof.Rebirths)
	notify("all", player.DisplayName .. " REBIRTHED! (Rebirth " .. prof.Rebirths .. ")", Color3.fromRGB(255, 220, 80))
	for _, t in Config.Themes do
		if t.Rebirths == prof.Rebirths then
			notify(player, "New plot theme unlocked: " .. theme.Name .. "!", Color3.fromRGB(200, 150, 255))
		end
	end
	sfx(player, "Fanfare")
	return true
end

for _, plot in Tycoons:GetChildren() do
	plot:SetAttribute("OwnerId", 0)
	plot.SellPipe.SellZone.Touched:Connect(function(hit)
		local poop = poopFromHit(hit, plot)
		if not poop then
			return
		end
		poop:SetAttribute("Sold", true)
		local owner = ownerOf(plot)
		if owner then
			local got = addCash(owner, hit:GetAttribute("Value"), true)
			discover(owner, hit:GetAttribute("Rarity"))
			popup(plot.SellPipe.Pipe.Position + Vector3.new(0, 4, 0), moneyText(got))
		end
		poop:Destroy()
	end)
	plot.ClaimPad.Touched:Connect(function(hit)
		local player = Players:GetPlayerFromCharacter(hit.Parent)
		if player then
			claim(player, plot)
		end
	end)
end

----------------------------------------------------------------
-- Boosts, daily spin, codes
----------------------------------------------------------------
local function addBoost(player, field, minutes)
	local prof = profiles[player]
	prof[field] = math.max(prof[field], os.time()) + minutes * 60
	updateStats(player)
end

local function dailySpin(player)
	local prof = profiles[player]
	if not prof or not prof.Loaded then
		return { ok = false, msg = "Still loading..." }
	end
	if os.time() - prof.LastDaily < 86400 then
		return { ok = false, msg = "Come back later for your next Daily Flush!" }
	end
	prof.LastDaily = os.time()
	local total = 0
	for _, r in Config.DailyRewards do
		total += r.Weight
	end
	local roll = rng:NextNumber() * total
	local reward, index = Config.DailyRewards[1], 1
	for i, r in Config.DailyRewards do
		roll -= r.Weight
		if roll <= 0 then
			reward, index = r, i
			break
		end
	end
	local text = reward.Label
	local price = nextItemPrice(player)
	if reward.Type == "Cash" then
		local amount = math.max(100, math.floor(price * 0.3))
		grantCash(player, amount)
		text = Config.FormatCash(amount) .. " cash!"
	elseif reward.Type == "BigCash" then
		local amount = math.max(1000, math.floor(price * 1.5))
		grantCash(player, amount)
		text = "MEGA " .. Config.FormatCash(amount) .. "!"
	elseif reward.Type == "Laxative" then
		addBoost(player, "LaxativeUntil", reward.Minutes)
	elseif reward.Type == "Luck" then
		addBoost(player, "LuckUntil", reward.Minutes)
	end
	updateStats(player)
	sfx(player, "Flush")
	return { ok = true, index = index, msg = text }
end

local function redeem(player, code)
	local prof = profiles[player]
	if not prof or not prof.Loaded or typeof(code) ~= "string" then
		return { ok = false, msg = "Try again in a moment." }
	end
	code = code:upper():gsub("%s", "")
	local c = Config.Codes[code]
	if not c then
		return { ok = false, msg = "That code doesn't exist." }
	end
	if prof.Codes[code] then
		return { ok = false, msg = "You already used that code." }
	end
	prof.Codes[code] = true
	if c.Type == "Cash" then
		grantCash(player, c.Amount)
		return { ok = true, msg = "+" .. Config.FormatCash(c.Amount) .. "!" }
	elseif c.Type == "Laxative" then
		addBoost(player, "LaxativeUntil", c.Minutes)
		return { ok = true, msg = "Laxative Boost for " .. c.Minutes .. " minutes!" }
	elseif c.Type == "Luck" then
		addBoost(player, "LuckUntil", c.Minutes)
		return { ok = true, msg = "Rare Luck for " .. c.Minutes .. " minutes!" }
	end
	return { ok = true, msg = "Redeemed!" }
end

----------------------------------------------------------------
-- Server events
----------------------------------------------------------------
local function spawnRainPoop()
	local rarity = rollRarity(2)
	local pos = Vector3.new(rng:NextNumber(-18, 18), 45, rng:NextNumber(-18, 18))
	local model, root = makePoop(rarity, pos, 1.3)
	root:SetAttribute("Value", rarity.Value * 10)
	local att = root:FindFirstChildWhichIsA("AlignOrientation")
	if att then
		att:Destroy()
	end
	local cd = Instance.new("ClickDetector")
	cd.MaxActivationDistance = 40
	cd.Parent = root
	cd.MouseClick:Connect(function(clicker)
		if model:GetAttribute("Sold") then
			return
		end
		model:SetAttribute("Sold", true)
		local got = addCash(clicker, root:GetAttribute("Value"), true)
		discover(clicker, rarity.Name)
		popup(root.Position + Vector3.new(0, 2, 0), moneyText(got))
		sfx(clicker, "Buy")
		model:Destroy()
	end)
	model.Parent = RainDrops
	Debris:AddItem(model, 25)
end

local function startEvent(id)
	local ev
	for _, e in Config.Events do
		if e.Id == id then
			ev = e
		end
	end
	if not ev then
		return
	end
	currentEvent = { Id = ev.Id, Ends = os.time() + ev.Duration }
	workspace:SetAttribute("Event", ev.Name)
	workspace:SetAttribute("EventDesc", ev.Desc)
	workspace:SetAttribute("EventEnds", currentEvent.Ends)
	notify("all", ev.Name .. "! " .. ev.Desc, Color3.fromRGB(255, 220, 80))
	for _, p in Players:GetPlayers() do
		updateStats(p)
	end
	local mine = currentEvent
	task.spawn(function()
		while currentEvent == mine and os.time() < mine.Ends do
			if ev.Id == "PoopRain" then
				spawnRainPoop()
				task.wait(0.3)
			else
				task.wait(1)
			end
		end
		if currentEvent == mine then
			currentEvent = nil
			workspace:SetAttribute("Event", nil)
			workspace:SetAttribute("EventDesc", nil)
			workspace:SetAttribute("EventEnds", nil)
			for _, p in Players:GetPlayers() do
				updateStats(p)
			end
		end
	end)
end

-- Studio-only test hook: ServerScriptService.DebugStartEvent:Invoke("PoopRain")
if game:GetService("RunService"):IsStudio() then
	local bf = Instance.new("BindableFunction")
	bf.Name = "DebugStartEvent"
	bf.OnInvoke = function(id)
		startEvent(id)
		return true
	end
	bf.Parent = script.Parent
	local pf = Instance.new("BindableFunction")
	pf.Name = "DebugSetPass"
	pf.OnInvoke = function(player, key, value)
		passes[player] = passes[player] or {}
		passes[player][key] = value or nil
		updateStats(player)
		return true
	end
	pf.Parent = script.Parent
	local cf = Instance.new("BindableFunction")
	cf.Name = "DebugGrantCash"
	cf.OnInvoke = function(player, amount)
		grantCash(player, amount)
		return profiles[player] and profiles[player].Cash
	end
	cf.Parent = script.Parent
end

task.spawn(function()
	while true do
		task.wait(Config.EventInterval)
		local ev = Config.Events[rng:NextInteger(1, #Config.Events)]
		startEvent(ev.Id)
	end
end)

----------------------------------------------------------------
-- VIP Lounge (hub): only VIP pass owners can enter; perks inside
----------------------------------------------------------------
local VipLounge = workspace:WaitForChild("VIPLounge")
local VIP_CASH_COOLDOWN = 600 -- seconds between Cash Fountain claims
local VIP_LUCK_COOLDOWN = 1800 -- seconds between Lucky Throne claims
local vipPromptAt = {} -- [Player] = os.clock() of last purchase prompt

local function isVip(player)
	return passes[player] ~= nil and passes[player].VIP == true
end

local function promptVip(player, cooldown)
	if os.clock() - (vipPromptAt[player] or 0) < (cooldown or 6) then
		return
	end
	vipPromptAt[player] = os.clock()
	notify(player, "The VIP Lounge is for VIP Golden Throne owners!", Color3.fromRGB(255, 200, 40))
	-- VIP is sold as the "VIP Pass" developer product (one-time, saved forever)
	if Config.Passes.VIP.ProductId then
		MarketplaceService:PromptProductPurchase(player, Config.Passes.VIP.ProductId)
	elseif Config.Passes.VIP.Id ~= 0 then
		MarketplaceService:PromptGamePassPurchase(player, Config.Passes.VIP.Id)
	end
end

local function charPlayer(hit)
	local model = hit:FindFirstAncestorOfClass("Model")
	return model and Players:GetPlayerFromCharacter(model)
end

VipLounge.VIPDoor.Touched:Connect(function(hit)
	local player = charPlayer(hit)
	if player and not isVip(player) then
		promptVip(player)
	end
end)

-- VIP booths beside the stairs: press E at the counter or step on the gold pad
local function boothBuy(player)
	if isVip(player) then
		notify(player, "You're already VIP! Head up the stairs to the lounge.", Color3.fromRGB(255, 220, 80))
	else
		promptVip(player, 1.5)
	end
end
for _, booth in VipLounge:GetChildren() do
	if booth.Name == "VIPBooth" then
		booth.Counter.ProximityPrompt.Triggered:Connect(boothBuy)
		booth.BoothPad.Touched:Connect(function(hit)
			local player = charPlayer(hit)
			if player and not isVip(player) then
				promptVip(player, 8)
			end
		end)
	end
end
-- walking up to the foot of the stairs offers VIP too (not too often)
VipLounge.Path.Touched:Connect(function(hit)
	local player = charPlayer(hit)
	if player and not isVip(player) then
		promptVip(player, 30)
	end
end)

local function vipPad(pad, cooldownField, cooldown, reward)
	local busy = {}
	pad.Touched:Connect(function(hit)
		local player = charPlayer(hit)
		local prof = player and profiles[player]
		if not prof or busy[player] then
			return
		end
		busy[player] = true
		task.delay(2, function()
			busy[player] = nil
		end)
		if not isVip(player) then
			promptVip(player)
			return
		end
		local left = (prof[cooldownField] or 0) - os.time()
		if left > 0 then
			notify(player, string.format("Ready again in %d:%02d", left // 60, left % 60), Color3.fromRGB(200, 200, 200))
			return
		end
		prof[cooldownField] = os.time() + cooldown
		reward(player, prof)
	end)
end

vipPad(VipLounge.CashFountain, "VipCashAt", VIP_CASH_COOLDOWN, function(player, prof)
	-- worth about 3 minutes of income, never less than $500
	local amount = math.floor(math.max(500, estimateIncomePerSecond(player) * cashMult(player) * 180))
	grantCash(player, amount)
	notify(player, "VIP Cash Fountain: +" .. Config.FormatCash(amount), Color3.fromRGB(80, 255, 120))
	sfx(player, "Buy")
end)

vipPad(VipLounge.LuckyThrone, "VipLuckAt", VIP_LUCK_COOLDOWN, function(player, prof)
	addBoost(player, "LuckUntil", 5)
	notify(player, "Lucky Throne: Luck x2 for 5 minutes!", Color3.fromRGB(190, 140, 255))
	sfx(player, "Fanfare")
end)

-- VIP Poop Machine: a giant gold toilet that drops poop (3x luck) into a tray; VIPs touch poops for cash
local VIP_MACHINE_INTERVAL = 2
local VIP_MACHINE_MAX = 10
local VIP_RARITY_MULT = { 1, 2, 4, 8, 15, 30, 100 }
local vipMachine = VipLounge:FindFirstChild("VIPPoopMachine")
if vipMachine then
	local machinePoops = Instance.new("Folder")
	machinePoops.Name = "MachinePoops"
	machinePoops.Parent = vipMachine
	local function collectVipPoop(player, model, rarity, idx)
		if model:GetAttribute("Collected") then
			return
		end
		model:SetAttribute("Collected", true)
		local base = math.max(150, estimateIncomePerSecond(player) * cashMult(player) * 6)
		local amount = math.floor(base * (VIP_RARITY_MULT[idx] or 1))
		grantCash(player, amount)
		discover(player, rarity.Name)
		popup(model:GetPivot().Position + Vector3.new(0, 3, 0), "+" .. Config.FormatCash(amount), rarity.Color)
		sfx(player, idx >= 3 and "Fanfare" or "Buy")
		if idx >= 3 then
			notify(player, "VIP Machine: " .. rarity.Name .. " poop! +" .. Config.FormatCash(amount), rarity.Color)
		end
		model:Destroy()
	end
	local function sellAll(player)
		for _, model in machinePoops:GetChildren() do
			local idx = model:GetAttribute("Idx")
			if idx then
				collectVipPoop(player, model, Config.Poops[idx], idx)
			end
		end
	end
	-- conveyor into the VIP sell pipe: each poop pays every VIP standing in the lounge
	local vipPipe = vipMachine:FindFirstChild("VIPSellPipe")
	if vipPipe then
		vipPipe.SellZone.Touched:Connect(function(hit)
			local model = hit.Parent
			if not model or model.Parent ~= machinePoops or model:GetAttribute("Collected") then
				return
			end
			local idx = model:GetAttribute("Idx")
			if not idx then
				return
			end
			model:SetAttribute("Collected", true)
			local zone = VipLounge.Zone
			local rarity = Config.Poops[idx]
			for _, p in Players:GetPlayers() do
				local root = p.Character and p.Character:FindFirstChild("HumanoidRootPart")
				if root and isVip(p) and profiles[p] then
					local lp = zone.CFrame:PointToObjectSpace(root.Position)
					if math.abs(lp.X) <= zone.Size.X / 2 and math.abs(lp.Z) <= zone.Size.Z / 2 and math.abs(lp.Y) <= zone.Size.Y / 2 then
						local base = math.max(150, estimateIncomePerSecond(p) * cashMult(p) * 6)
						local amount = math.floor(base * (VIP_RARITY_MULT[idx] or 1))
						grantCash(p, amount)
						discover(p, rarity.Name)
						if idx >= 3 then
							notify(p, "VIP Pipe: " .. rarity.Name .. "! +" .. Config.FormatCash(amount), rarity.Color)
						end
					end
				end
			end
			popup(vipPipe.Pipe.Position + Vector3.new(0, 5, 0), rarity.Name .. " SOLD!", rarity.Color)
			model:Destroy()
		end)
	end
	local padCd = {}
	vipMachine.CollectPad.Touched:Connect(function(hit)
		local player = charPlayer(hit)
		if not player or (padCd[player] and os.clock() - padCd[player] < 1) then
			return
		end
		padCd[player] = os.clock()
		if isVip(player) then
			sellAll(player)
		else
			promptVip(player)
		end
	end)
	task.spawn(function()
		while true do
			task.wait(VIP_MACHINE_INTERVAL)
			if #machinePoops:GetChildren() < VIP_MACHINE_MAX then
				local rarity, idx = rollRarity(3)
				local jitter = Vector3.new(rng:NextNumber(-2.5, 2.5), 0, rng:NextNumber(-1, 1))
				local model = makePoop(rarity, vipMachine.Drop.Position + jitter, 1)
				local root = model:FindFirstChild("PoopRoot")
				model.Parent = machinePoops
				Debris:AddItem(model, 90)
				model:SetAttribute("Idx", idx)
				if root then
					local function tryCollect(player)
						if not player then
							return
						end
						if isVip(player) then
							collectVipPoop(player, model, rarity, idx)
						else
							promptVip(player)
						end
					end
					root.Touched:Connect(function(hit)
						tryCollect(charPlayer(hit))
					end)
					local cd = Instance.new("ClickDetector")
					cd.MaxActivationDistance = 30
					cd.Parent = root
					cd.MouseClick:Connect(tryCollect)
				end
			end
		end
	end)
end

-- VIP Wall of Fame: every VIP owner's name, saved across servers (newest 32)
local vipWallGui = VipLounge:FindFirstChild("Annex") and VipLounge.Annex:FindFirstChild("VIPWall")
vipWallGui = vipWallGui and vipWallGui.Board:FindFirstChild("WallGui")
if vipWallGui then
	local wallStore = game:GetService("DataStoreService"):GetDataStore("PoopTycoon_VIPWall_v1")
	local wallList = {}
	local recorded = {}
	local function renderWall()
		local names = vipWallGui.Names
		for _, c in names:GetChildren() do
			if c:IsA("TextLabel") then
				c:Destroy()
			end
		end
		local online = {}
		for _, p in Players:GetPlayers() do
			online[p.UserId] = true
		end
		for k, e in wallList do
			local t = Instance.new("TextLabel")
			t.LayoutOrder = k
			t.BackgroundColor3 = online[e.Id] and Color3.fromRGB(255, 200, 40) or Color3.fromRGB(80, 40, 120)
			t.BackgroundTransparency = 0.2
			t.Font = Enum.Font.FredokaOne
			t.TextScaled = true
			t.TextColor3 = online[e.Id] and Color3.fromRGB(60, 30, 0) or Color3.new(1, 1, 1)
			t.Text = "👑 " .. e.Name
			local c = Instance.new("UICorner")
			c.Parent = t
			t.Parent = names
		end
		if #wallList == 0 then
			local t = Instance.new("TextLabel")
			t.BackgroundTransparency = 1
			t.Font = Enum.Font.FredokaOne
			t.TextScaled = true
			t.TextColor3 = Color3.new(1, 1, 1)
			t.Text = "Be the first VIP!"
			t.Parent = vipWallGui.Names
		end
	end
	task.spawn(function()
		local ok, data = pcall(function()
			return wallStore:GetAsync("Names")
		end)
		if ok and typeof(data) == "table" then
			wallList = data
		end
		renderWall()
		while true do
			for _, p in Players:GetPlayers() do
				if isVip(p) and not recorded[p.UserId] then
					recorded[p.UserId] = true
					local entry = { Id = p.UserId, Name = p.DisplayName }
					pcall(function()
						wallStore:UpdateAsync("Names", function(old)
							local list = typeof(old) == "table" and old or {}
							for k = #list, 1, -1 do
								if list[k].Id == entry.Id then
									table.remove(list, k)
								end
							end
							table.insert(list, 1, entry)
							while #list > 21 do
								table.remove(list)
							end
							wallList = list
							return list
						end)
					end)
				end
			end
			renderWall()
			task.wait(20)
		end
	end)
end

-- VIP custom plot sign: VIPs pick their own billboard text (filtered by Roblox)
do
	local TextService = game:GetService("TextService")
	local SIGN_MAX = 24
	local function signFor(player)
		local prof = profiles[player]
		if prof and isVip(player) and prof.SignText ~= "" then
			return prof.SignText
		end
		return player.DisplayName .. "'s Poop Tycoon"
	end
	local function applySign(player)
		local plot = plotOf[player]
		local bb = plot and plot:FindFirstChild("NameBillboard")
		if not bb then
			return
		end
		local text = signFor(player)
		for _, gui in bb.Board:GetChildren() do
			if gui:IsA("SurfaceGui") and gui.Text.Text ~= text then
				gui.Text.Text = text
			end
		end
	end
	setCustomSign = function(player, text)
		local prof = profiles[player]
		if not prof then
			return { ok = false }
		end
		if not isVip(player) then
			promptVip(player, 0)
			return { ok = false, msg = "Custom signs are a VIP perk!" }
		end
		text = typeof(text) == "string" and text:gsub("[%c]", ""):gsub("^%s+", ""):gsub("%s+$", "") or ""
		if utf8.len(text) == nil then
			return { ok = false, msg = "That text isn't allowed." }
		end
		if utf8.len(text) > SIGN_MAX then
			return { ok = false, msg = "Max " .. SIGN_MAX .. " letters." }
		end
		if text ~= "" then
			local ok, filtered = pcall(function()
				return TextService:FilterStringAsync(text, player.UserId, Enum.TextFilterContext.PublicChat):GetNonChatStringForBroadcastAsync()
			end)
			if not ok then
				return { ok = false, msg = "Couldn't check that text right now. Try again!" }
			end
			text = filtered
		end
		prof.SignText = text
		applySign(player)
		return { ok = true, msg = text == "" and "Sign reset to your name." or "Sign updated!", text = text }
	end
	for _, plot in workspace.Tycoons:GetChildren() do
		local kiosk = plot:FindFirstChild("NameBillboard") and plot.NameBillboard:FindFirstChild("SignKiosk")
		if kiosk then
			kiosk.EditPrompt.Triggered:Connect(function(player)
				if plotOf[player] ~= plot then
					notify(player, "That's not your plot's sign.", Color3.fromRGB(255, 200, 120))
					return
				end
				if not isVip(player) then
					promptVip(player, 0)
					notify(player, "👑 Custom plot signs are a VIP perk!", Color3.fromRGB(255, 220, 90))
					return
				end
				Remotes.OpenSignEdit:FireClient(player, profiles[player] and profiles[player].SignText or "")
			end)
		end
	end
	-- keep owned signs right (VIP bought mid-game, plot claimed, etc.)
	task.spawn(function()
		while true do
			task.wait(3)
			for _, p in Players:GetPlayers() do
				applySign(p)
			end
		end
	end)
end

-- Giant toilet: sit prompt (the seat is too high to jump onto)
do
	local giant = workspace:FindFirstChild("PoopHub") and workspace.PoopHub:FindFirstChild("GiantToilet")
	local seat = giant and giant:FindFirstChild("SitSeat")
	local prompt = giant and giant.Pedestal:FindFirstChild("SitPrompt")
	if seat and prompt then
		prompt.Triggered:Connect(function(player)
			local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
			if hum and not seat.Occupant then
				seat:Sit(hum)
			end
		end)
		local pad = giant:FindFirstChild("SitPad")
		local padCd = {}
		if pad then
			pad.Touched:Connect(function(hit)
				local player = Players:GetPlayerFromCharacter(hit.Parent)
				local hum = player and hit.Parent:FindFirstChildOfClass("Humanoid")
				if hum and not seat.Occupant and hum.Sit == false and (padCd[player] or 0) < os.clock() then
					padCd[player] = os.clock() + 4 -- time to walk off after jumping out
					seat:Sit(hum)
				end
			end)
		end
	end
end

-- Anyone inside without VIP (glitching over a wall, etc.) is sent back outside the door
local zone = VipLounge.Zone
local outside = VipLounge.Path.CFrame * CFrame.new(0, 3, -2)
local zoneParams = OverlapParams.new()
zoneParams.FilterType = Enum.RaycastFilterType.Include
task.spawn(function()
	while true do
		task.wait(0.5)
		local chars = {}
		for _, p in Players:GetPlayers() do
			if p.Character then
				table.insert(chars, p.Character)
			end
		end
		zoneParams.FilterDescendantsInstances = chars
		local seen = {}
		for _, part in workspace:GetPartBoundsInBox(zone.CFrame, zone.Size, zoneParams) do
			local p = charPlayer(part)
			if p and not seen[p] then
				seen[p] = true
				if not isVip(p) then
					local root = p.Character:FindFirstChild("HumanoidRootPart")
					if root then
						root.CFrame = outside
					end
					promptVip(p)
				end
			end
		end
	end
end)

Players.PlayerRemoving:Connect(function(player)
	vipPromptAt[player] = nil
end)

----------------------------------------------------------------
-- Poop Inventory, Market and scheduled Auctions
----------------------------------------------------------------
local AuctionHouse = workspace:WaitForChild("AuctionHouse")
local AUCTION_INTERVAL = 600 -- a live auction every 10 minutes
local AUCTION_LENGTH = 60
local AUCTION_SNIPE = 10 -- a bid in the last 10s pushes the end back to 10s
local SELL_SECONDS = { 1, 2, 10, 30, 120, 600, 3600 } -- quick-sell = this many seconds of your income
local auctionData = ReplicatedStorage:FindFirstChild("AuctionData") or Instance.new("Folder")
auctionData.Name = "AuctionData"
auctionData.Parent = ReplicatedStorage
local function dataValue(name)
	local v = auctionData:FindFirstChild(name) or Instance.new("StringValue")
	v.Name = name
	v.Parent = auctionData
	return v
end
local marketValue, liveValue = dataValue("Market"), dataValue("Live")

local function inAuctionHouse(player)
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	if not root then
		return false
	end
	local zone = AuctionHouse.Zone
	local lp = zone.CFrame:PointToObjectSpace(root.Position)
	return math.abs(lp.X) <= zone.Size.X / 2 + 2 and math.abs(lp.Z) <= zone.Size.Z / 2 + 2 and lp.Y < zone.Size.Y
end

local function quickSellValue(player, idx)
	local inc = math.max(estimateIncomePerSecond(player) * cashMult(player), 20)
	return math.floor(inc * (SELL_SECONDS[idx] or 1))
end

local function addToBag(player, idx, force)
	local prof = profiles[player]
	if not prof or (not force and bagCount(prof) >= Config.BagMax) then
		return false
	end
	prof.Bag[idx] = (prof.Bag[idx] or 0) + 1
	discover(player, Config.Poops[idx].Name)
	updateStats(player)
	return true
end

local function takeFromBag(player, idx)
	local prof = profiles[player]
	if not prof or typeof(idx) ~= "number" or not Config.Poops[idx] or (prof.Bag[idx] or 0) < 1 then
		return false
	end
	prof.Bag[idx] -= 1
	updateStats(player)
	return true
end

local function validPrice(n)
	return typeof(n) == "number" and n == n and n >= 1 and n <= 1e15
end

-- fixed-price market: players list poops, others buy them with cash
local listings = {} -- [id] = { Id, Seller (Player), SellerName, Idx, Price, At }
local function publishMarket()
	local out = {}
	for _, l in listings do
		table.insert(out, { Id = l.Id, SellerId = l.Seller.UserId, SellerName = l.SellerName, Idx = l.Idx, Price = l.Price })
	end
	table.sort(out, function(a, b)
		return a.Idx > b.Idx or (a.Idx == b.Idx and a.Price < b.Price)
	end)
	marketValue.Value = HttpService:JSONEncode(out)
end
publishMarket()

local function countListings(player)
	local n = 0
	for _, l in listings do
		if l.Seller == player then
			n += 1
		end
	end
	return n
end

local function marketList(player, arg)
	if typeof(arg) ~= "table" then
		return { ok = false }
	end
	local idx, price = tonumber(arg.Idx), tonumber(arg.Price)
	if not inAuctionHouse(player) then
		return { ok = false, msg = "Go to the Auction House to list poops." }
	end
	if not validPrice(price) then
		return { ok = false, msg = "Enter a price." }
	end
	price = math.floor(price)
	if countListings(player) >= Config.AuctionMaxListings then
		return { ok = false, msg = "You can only have " .. Config.AuctionMaxListings .. " listings." }
	end
	if not takeFromBag(player, idx) then
		return { ok = false, msg = "You don't have that poop." }
	end
	local id = HttpService:GenerateGUID(false)
	listings[id] = { Id = id, Seller = player, SellerName = player.DisplayName, Idx = idx, Price = price }
	publishMarket()
	notify("all", "🔨 " .. player.DisplayName .. " listed a " .. Config.Poops[idx].Name .. " for " .. Config.FormatCash(price) .. " at the Auction House!", Config.RarityColors[Config.Poops[idx].Rarity])
	return { ok = true }
end

local function marketBuy(player, id)
	local l = typeof(id) == "string" and listings[id]
	local prof = profiles[player]
	if not l or not prof then
		return { ok = false, msg = "That listing is gone." }
	end
	if l.Seller == player then
		return { ok = false, msg = "That's your own listing." }
	end
	if not inAuctionHouse(player) then
		return { ok = false, msg = "Go to the Auction House to buy." }
	end
	if prof.Cash < l.Price then
		return { ok = false, msg = "Not enough cash." }
	end
	if bagCount(prof) >= Config.BagMax then
		return { ok = false, msg = "Your inventory is full." }
	end
	listings[id] = nil -- claim it first so two buyers can't both get it
	prof.Cash -= l.Price
	addToBag(player, l.Idx, true)
	local payout = math.floor(l.Price * (1 - Config.AuctionFee))
	if l.Seller.Parent and profiles[l.Seller] then
		grantCash(l.Seller, payout)
		notify(l.Seller, player.DisplayName .. " bought your " .. Config.Poops[l.Idx].Name .. "! +" .. Config.FormatCash(payout), Color3.fromRGB(120, 255, 120))
		sfx(l.Seller, "Fanfare")
	end
	publishMarket()
	sfx(player, "Buy")
	notify(player, "You bought a " .. Config.Poops[l.Idx].Name .. "!", Color3.fromRGB(255, 220, 90))
	return { ok = true }
end

local function marketCancel(player, id)
	local l = typeof(id) == "string" and listings[id]
	if not l or l.Seller ~= player then
		return { ok = false }
	end
	listings[id] = nil
	addToBag(player, l.Idx, true)
	publishMarket()
	return { ok = true }
end

-- scheduled live auction
local auction = { Phase = "Waiting", NextAt = os.time() + 120 } -- first one 2 minutes after the server starts
local consignQueue = {} -- { Seller, SellerName, Idx, Start }

local function publishLive()
	local a = auction
	local high = a.Bids and a.Bids[#a.Bids]
	liveValue.Value = HttpService:JSONEncode({
		Phase = a.Phase,
		NextAt = a.NextAt,
		EndsAt = a.EndsAt,
		Idx = a.Idx,
		Seller = a.SellerName,
		Start = a.Start,
		High = high and high.Amount,
		HighName = high and high.Name,
		HighId = high and high.Player.UserId,
		Bids = a.Bids and #a.Bids or 0,
		Queue = #consignQueue,
		Winner = a.WinnerName,
		WinAmount = a.WinAmount,
	})
end

local function minBid()
	local high = auction.Bids and auction.Bids[#auction.Bids]
	if not high then
		return auction.Start
	end
	return math.floor(high.Amount * 1.1) + 1
end

local function placeBid(player, amount)
	local prof = profiles[player]
	amount = tonumber(amount)
	if auction.Phase ~= "Live" or not prof then
		return { ok = false, msg = "No auction is running right now." }
	end
	if not inAuctionHouse(player) then
		return { ok = false, msg = "Go to the Auction House to bid!" }
	end
	if auction.Seller == player then
		return { ok = false, msg = "You can't bid on your own poop." }
	end
	if not validPrice(amount) then
		return { ok = false }
	end
	amount = math.floor(amount)
	local need = minBid()
	if amount < need then
		return { ok = false, msg = "Bid at least " .. Config.FormatCash(need) .. "." }
	end
	if prof.Cash < amount then
		return { ok = false, msg = "You don't have that much cash." }
	end
	table.insert(auction.Bids, { Player = player, Name = player.DisplayName, Amount = amount })
	if auction.EndsAt - os.time() < AUCTION_SNIPE then
		auction.EndsAt = os.time() + AUCTION_SNIPE
	end
	publishLive()
	for _, p in Players:GetPlayers() do
		if inAuctionHouse(p) then
			sfx(p, "Buy")
		end
	end
	notify("all", "🔨 " .. player.DisplayName .. " bids " .. Config.FormatCash(amount) .. "!", Color3.fromRGB(255, 220, 90))
	return { ok = true }
end

local function startAuction()
	local lot = table.remove(consignQueue, 1)
	if lot and not lot.Seller.Parent then
		lot = nil
	end
	if lot then
		auction.Seller, auction.SellerName, auction.Idx, auction.Start = lot.Seller, lot.SellerName, lot.Idx, lot.Start
	else
		-- house lot: a rare poop, priced from the richest player in the server
		local idx = 4
		local r = rng:NextNumber()
		if r < 0.02 then
			idx = 6
		elseif r < 0.25 then
			idx = 5
		end
		local top = 20
		for _, p in Players:GetPlayers() do
			if profiles[p] then
				top = math.max(top, estimateIncomePerSecond(p) * cashMult(p))
			end
		end
		auction.Seller, auction.SellerName, auction.Idx = nil, "The House", idx
		auction.Start = math.max(1000, math.floor(top * SELL_SECONDS[idx] * 0.6))
	end
	auction.Phase = "Live"
	auction.Bids = {}
	auction.EndsAt = os.time() + AUCTION_LENGTH
	auction.WinnerName, auction.WinAmount = nil, nil
	-- show the lot on the pedestal
	local spot = AuctionHouse:FindFirstChild("LotSpot")
	local oldLot = AuctionHouse:FindFirstChild("LotPoop")
	if oldLot then
		oldLot:Destroy()
	end
	if spot then
		local model, lroot = makePoop(Config.Poops[auction.Idx], spot.Position, 1.6)
		model.Name = "LotPoop"
		for _, d in model:GetDescendants() do
			if d:IsA("BasePart") then
				d.Anchored = true
				d.CanCollide = false
			end
		end
		model.Parent = AuctionHouse
	end
	local rar = Config.Poops[auction.Idx]
	notify("all", "🔨 LIVE AUCTION! A " .. rar.Rarity:upper() .. " " .. rar.Name .. " is up for bids at the Auction House! Starts at " .. Config.FormatCash(auction.Start), Config.RarityColors[rar.Rarity])
	for _, p in Players:GetPlayers() do
		sfx(p, "Fanfare")
	end
	publishLive()
end

local function endAuction()
	local rar = Config.Poops[auction.Idx]
	local winner
	-- highest bidder who is still here and can still pay wins
	for k = #auction.Bids, 1, -1 do
		local b = auction.Bids[k]
		local prof = b.Player.Parent and profiles[b.Player]
		if prof and prof.Cash >= b.Amount then
			winner = b
			break
		end
	end
	if winner then
		profiles[winner.Player].Cash -= winner.Amount
		addToBag(winner.Player, auction.Idx, true)
		sfx(winner.Player, "Fanfare")
		if auction.Seller and auction.Seller.Parent and profiles[auction.Seller] then
			local payout = math.floor(winner.Amount * (1 - Config.AuctionFee))
			grantCash(auction.Seller, payout)
			notify(auction.Seller, "Your " .. rar.Name .. " sold for " .. Config.FormatCash(winner.Amount) .. "! +" .. Config.FormatCash(payout), Color3.fromRGB(120, 255, 120))
		end
		notify("all", "🔨 SOLD! " .. winner.Name .. " won the " .. rar.Name .. " for " .. Config.FormatCash(winner.Amount) .. "!", Config.RarityColors[rar.Rarity])
		auction.WinnerName, auction.WinAmount = winner.Name, winner.Amount
	else
		if auction.Seller and auction.Seller.Parent then
			addToBag(auction.Seller, auction.Idx, true)
			notify(auction.Seller, "No one bid on your " .. rar.Name .. ", so it's back in your inventory.", Color3.fromRGB(255, 200, 120))
		end
		notify("all", "🔨 The " .. rar.Name .. " auction ended with no bids.", Color3.fromRGB(255, 200, 120))
		auction.WinnerName = nil
	end
	local lot = AuctionHouse:FindFirstChild("LotPoop")
	if lot then
		lot:Destroy()
	end
	auction.Phase = "Waiting"
	auction.Seller = nil
	auction.Bids = nil
	auction.NextAt = os.time() + AUCTION_INTERVAL - AUCTION_LENGTH
	publishLive()
end

local function consign(player, arg)
	if typeof(arg) ~= "table" then
		return { ok = false }
	end
	local idx, start = tonumber(arg.Idx), tonumber(arg.Start)
	if not inAuctionHouse(player) then
		return { ok = false, msg = "Go to the Auction House to enter an auction." }
	end
	if not validPrice(start) then
		return { ok = false, msg = "Enter a starting bid." }
	end
	for _, q in consignQueue do
		if q.Seller == player then
			return { ok = false, msg = "You already have a poop waiting for the next auction." }
		end
	end
	if #consignQueue >= 5 then
		return { ok = false, msg = "The auction queue is full, try again later." }
	end
	if not takeFromBag(player, idx) then
		return { ok = false, msg = "You don't have that poop." }
	end
	table.insert(consignQueue, { Seller = player, SellerName = player.DisplayName, Idx = idx, Start = math.floor(start) })
	publishLive()
	return { ok = true, msg = "Entered! It will be auctioned in a coming live auction (#" .. #consignQueue .. " in line)." }
end

-- give back everything a leaving player had on sale
returnAuctionListings = function(player)
	local prof = profiles[player]
	if not prof then
		return
	end
	local changed = false
	for id, l in listings do
		if l.Seller == player then
			listings[id] = nil
			prof.Bag[l.Idx] = (prof.Bag[l.Idx] or 0) + 1
			changed = true
		end
	end
	for k = #consignQueue, 1, -1 do
		if consignQueue[k].Seller == player then
			local q = table.remove(consignQueue, k)
			prof.Bag[q.Idx] = (prof.Bag[q.Idx] or 0) + 1
		end
	end
	if auction.Phase == "Live" and auction.Seller == player then
		-- their lot keeps selling as a house lot, but they keep the poop
		prof.Bag[auction.Idx] = (prof.Bag[auction.Idx] or 0) + 1
		auction.Seller, auction.SellerName = nil, "The House"
	end
	if auction.Bids then
		for k = #auction.Bids, 1, -1 do
			if auction.Bids[k].Player == player then
				table.remove(auction.Bids, k)
			end
		end
	end
	if changed then
		publishMarket()
	end
	publishLive()
end

if game:GetService("RunService"):IsStudio() then
	local dbg = Instance.new("BindableFunction")
	dbg.Name = "DebugAuction"
	dbg.OnInvoke = function(what, p, x)
		if what == "start" then
			auction.NextAt = os.time()
		elseif what == "end" then
			auction.EndsAt = os.time()
		elseif what == "bag" then
			addToBag(p, x, true)
		elseif what == "state" then
			return liveValue.Value, marketValue.Value
		end
	end
	dbg.Parent = game.ServerScriptService
end

-- auction clock + big screen
local screenText = AuctionHouse:FindFirstChild("Screen") and AuctionHouse.Screen:FindFirstChildWhichIsA("SurfaceGui")
screenText = screenText and screenText:FindFirstChild("Text")
local warned = false
task.spawn(function()
	publishLive()
	while true do
		task.wait(1)
		local now = os.time()
		if auction.Phase == "Waiting" then
			local left = auction.NextAt - now
			if left <= 60 and not warned then
				warned = true
				notify("all", "🔨 A live auction starts in 1 minute at the Auction House!", Color3.fromRGB(255, 220, 90))
			end
			if left <= 0 then
				warned = false
				startAuction()
			end
			if screenText then
				screenText.Text = string.format("NEXT LIVE AUCTION IN %d:%02d", math.max(left, 0) // 60, math.max(left, 0) % 60)
					.. (auction.WinnerName and ("\nLast winner: " .. auction.WinnerName .. " (" .. Config.FormatCash(auction.WinAmount) .. ")") or "\nList poops at the desks!")
			end
		elseif auction.Phase == "Live" then
			local left = auction.EndsAt - now
			if left <= 0 then
				endAuction()
			elseif screenText then
				local high = auction.Bids[#auction.Bids]
				screenText.Text = "🔨 " .. Config.Poops[auction.Idx].Name:upper() .. "  •  0:" .. string.format("%02d", left)
					.. "\n" .. (high and ("TOP BID " .. Config.FormatCash(high.Amount) .. " by " .. high.Name) or ("STARTS AT " .. Config.FormatCash(auction.Start)))
			end
		end
	end
end)

----------------------------------------------------------------
-- Arcade: vending machines + free skill mini games (in-game cash only)
----------------------------------------------------------------
local Arcade = workspace:WaitForChild("Arcade")
local function incomeUnit(player, secs)
	return math.max(50, math.floor(estimateIncomePerSecond(player) * cashMult(player) * secs))
end
local function onCooldown(store, player, secs)
	local t = store[player]
	if t and os.clock() - t < secs then
		return math.ceil(secs - (os.clock() - t))
	end
	store[player] = os.clock()
	return nil
end
local function winLuck(player, minutes, why, where)
	addBoost(player, "LuckUntil", minutes)
	sfx(player, "Fanfare")
	local label = minutes >= 1 and (math.floor(minutes * 10 + 0.5) / 10 .. " min") or (math.floor(minutes * 60 + 0.5) .. "s")
	notify(player, why .. " +" .. label .. " of 2x LUCK! 🍀", Color3.fromRGB(150, 255, 150))
	if where then
		popup(where + Vector3.new(0, 3, 0), "🍀 +" .. label .. " LUCK", Color3.fromRGB(150, 255, 150))
	end
end

local function winCash(player, amount, why, where)
	grantCash(player, amount)
	sfx(player, "Fanfare")
	notify(player, why .. " +" .. Config.FormatCash(amount), Color3.fromRGB(120, 255, 120))
	if where then
		popup(where + Vector3.new(0, 3, 0), "+" .. Config.FormatCash(amount), Color3.fromRGB(120, 255, 120))
	end
end

-- vending machines
local VEND = {
	SpeedSoda = { Secs = 10, Name = "Speed Soda" },
	JumpJuice = { Secs = 10, Name = "Jump Juice" },
	LuckyCandy = { Secs = 90, Name = "Lucky Candy" },
	LaxGummies = { Secs = 90, Name = "Laxative Gummies" },
}
local vendCd = {}
for _, mm in Arcade.VendingMachines:GetChildren() do
	local item = VEND[mm.Name]
	mm.Body.VendPrompt.Triggered:Connect(function(player)
		local prof = profiles[player]
		if not prof or not item or onCooldown(vendCd, player, 1) then
			return
		end
		local price = incomeUnit(player, item.Secs)
		if prof.Cash < price then
			notify(player, item.Name .. " costs " .. Config.FormatCash(price) .. ". Not enough cash!", Color3.fromRGB(255, 120, 120))
			return
		end
		prof.Cash -= price
		updateStats(player)
		sfx(player, "Buy")
		local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
		if mm.Name == "SpeedSoda" and hum then
			hum.WalkSpeed = 30
			task.delay(60, function()
				if hum.Parent then
					hum.WalkSpeed = 16
				end
			end)
		elseif mm.Name == "JumpJuice" and hum then
			hum.UseJumpPower = false
			hum.JumpHeight = 16
			task.delay(60, function()
				if hum.Parent then
					hum.JumpHeight = 7.2
				end
			end)
		elseif mm.Name == "LuckyCandy" then
			addBoost(player, "LuckUntil", 2)
		elseif mm.Name == "LaxGummies" then
			addBoost(player, "LaxativeUntil", 2)
		end
		notify(player, "You bought " .. item.Name .. " for " .. Config.FormatCash(price) .. "!", Color3.fromRGB(255, 220, 90))
	end)
end

-- Toilet Toss: the toilet slides left/right; press E when it's on the green
local toss = Arcade.ToiletToss
local tossBin, tossZone = toss.Bin, toss.TargetZone
local tossBase = tossBin.CFrame
local tossOffset = 0
task.spawn(function()
	local t = 0
	while true do
		t += task.wait()
		tossOffset = math.sin(t * 2.2) * 5
		tossBin.CFrame = CFrame.new((tossZone.CFrame * CFrame.new(tossOffset, 1.25, 0)).Position) * (tossBase - tossBase.Position)
	end
end)
local tossCd = {}
toss.TossStand.TossPrompt.Triggered:Connect(function(player)
	local wait = onCooldown(tossCd, player, 4)
	if wait then
		notify(player, "Wait " .. wait .. "s before tossing again.", Color3.fromRGB(255, 200, 120))
		return
	end
	local off = tossOffset
	-- flying poop for show
	local rarity = Config.Poops[1]
	local model = makePoop(rarity, toss.TossStand.Position + Vector3.new(0, 3, 0), 0.8)
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
		end
	end
	model.Parent = toss
	local from = toss.TossStand.Position + Vector3.new(0, 3, 0)
	local to = tossBin.Position + Vector3.new(0, 1.5, 0)
	task.spawn(function()
		for k = 1, 20 do
			local a = k / 20
			model:PivotTo(CFrame.new(from:Lerp(to, a) + Vector3.new(0, math.sin(a * math.pi) * 6, 0)))
			task.wait(0.025)
		end
		model:Destroy()
	end)
	if math.abs(off) <= 1.3 then
		winLuck(player, 1, "🚽 Toilet Toss: BULLSEYE!", tossBin.Position)
		sfx(player, "Flush")
	else
		notify(player, "🚽 Missed! Wait for the toilet to reach the green.", Color3.fromRGB(255, 200, 120))
	end
end)

-- Plunger Whack: 20-second round, click the clogged (glowing) toilets
local whack = Arcade.PlungerWhack
local whackScreen = whack.Sign:FindFirstChildWhichIsA("SurfaceGui").Text
local whackPlayer, whackScore, whackLit = nil, 0, nil
local whackCd = {}
local function setLit(t, on)
	t.Glow.Color = on and Color3.fromRGB(140, 90, 40) or Color3.fromRGB(80, 80, 80)
	t.Glow.Size = on and Vector3.new(2.2, 1.2, 2.4) or Vector3.new(2.2, 0.3, 2.4)
end
for _, t in whack.Toilets:GetChildren() do
	local function hit(player)
		if player == whackPlayer and whackLit == t then
			whackLit = nil
			setLit(t, false)
			whackScore += 1
			sfx(player, "Flush")
			popup(t.Bowl.Position + Vector3.new(0, 2, 0), "PLUNGED!", Color3.fromRGB(120, 220, 255))
		end
	end
	for _, cd in t:GetDescendants() do
		if cd:IsA("ClickDetector") then
			cd.MouseClick:Connect(hit)
		end
	end
end
whack.StartButton.WhackPrompt.Triggered:Connect(function(player)
	if whackPlayer then
		notify(player, whackPlayer.DisplayName .. " is playing. Wait your turn!", Color3.fromRGB(255, 200, 120))
		return
	end
	local wait = onCooldown(whackCd, player, 30)
	if wait then
		notify(player, "Plunger Whack: play again in " .. wait .. "s.", Color3.fromRGB(255, 200, 120))
		return
	end
	whackPlayer, whackScore = player, 0
	local toilets = whack.Toilets:GetChildren()
	task.spawn(function()
		for c = 3, 1, -1 do
			whackScreen.Text = "🪠 " .. player.DisplayName .. "\nGet ready... " .. c
			task.wait(1)
		end
		local ends = os.clock() + 20
		while os.clock() < ends and player.Parent do
			if whackLit then
				setLit(whackLit, false)
			end
			whackLit = toilets[rng:NextInteger(1, #toilets)]
			setLit(whackLit, true)
			whackScreen.Text = string.format("🪠 %s  •  %d hits\n%ds left: click the clogged toilet!", player.DisplayName, whackScore, math.ceil(ends - os.clock()))
			task.wait(math.max(0.55, 1.1 - whackScore * 0.03))
		end
		if whackLit then
			setLit(whackLit, false)
			whackLit = nil
		end
		if player.Parent and whackScore > 0 then
			winLuck(player, math.min(3, whackScore * 0.15), "🪠 Plunger Whack: " .. whackScore .. " toilets plunged!", whack.StartButton.Position)
		end
		whackScreen.Text = "🪠 PLUNGER WHACK\nLast: " .. player.DisplayName .. " (" .. whackScore .. " hits). Press E to start!"
		whackPlayer = nil
	end)
end)

-- Claw Machine: the claw slides; stop it over the gold ball
local claw = Arcade.ClawMachine
local clawPart = claw.Claw
local prizeParts = {}
for k = 1, 5 do
	prizeParts[k] = claw.Prizes["Prize" .. k]
end
local clawX = 0
local clawBusy = false
local clawRest = clawPart.CFrame
task.spawn(function()
	local t = 0
	while true do
		local dt = task.wait()
		if not clawBusy then
			t += dt
			clawX = math.sin(t * 1.8) * 4.2
			clawPart.CFrame = clawRest * CFrame.new(4 + clawX, 0, 0)
		end
	end
end)
local clawCd = {}
claw.Controls.ClawPrompt.Triggered:Connect(function(player)
	if clawBusy then
		return
	end
	local wait = onCooldown(clawCd, player, 20)
	if wait then
		notify(player, "Claw Machine: play again in " .. wait .. "s.", Color3.fromRGB(255, 200, 120))
		return
	end
	clawBusy = true
	local x = clawX
	local slot = math.clamp(math.floor((x + 4) / 2 + 0.5) + 1, 1, 5)
	local close = math.abs(x - (slot - 3) * 2) <= 0.6
	local start = clawPart.CFrame
	for k = 1, 10 do
		clawPart.CFrame = start * CFrame.new(0, -0.5 * k, 0)
		task.wait(0.04)
	end
	task.wait(0.3)
	for k = 10, 1, -1 do
		clawPart.CFrame = start * CFrame.new(0, -0.5 * k, 0)
		task.wait(0.04)
	end
	clawPart.CFrame = start
	if close and slot == 3 then
		winLuck(player, 3, "🦾 GOLD BALL!", claw.Controls.Position)
	elseif close then
		winLuck(player, 1, "🦾 Claw grabbed a prize!", claw.Controls.Position)
	else
		notify(player, "🦾 The claw slipped! Stop it right over a ball.", Color3.fromRGB(255, 200, 120))
	end
	clawBusy = false
end)

-- Poop Obby: 5 stages with checkpoints; sewage and brown bricks send you back to your checkpoint
local obby = workspace:WaitForChild("PoopObby")
local obbyCp = {} -- [player] = checkpoint number
local obbyCd = {}
local function obbyRespawn(player)
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	if not root then
		return
	end
	local n = obbyCp[player]
	local cp = n and obby.Checkpoints:FindFirstChild("Checkpoint" .. n)
	root.AssemblyLinearVelocity = Vector3.zero
	root.CFrame = (cp or obby.StartPad).CFrame * CFrame.new(0, 3, 0)
end
local backCd = {}
local function sendBack(hit)
	local player = charPlayer(hit)
	if player and not onCooldown(backCd, player, 0.5) then
		obbyRespawn(player)
	end
end
obby.Sewage.Touched:Connect(sendBack)
for _, k in obby.Hazards:GetChildren() do
	if k:IsA("BasePart") then
		k.Touched:Connect(sendBack)
	end
end
for _, cp in obby.Checkpoints:GetChildren() do
	local n = cp:GetAttribute("Stage")
	if n then
		cp.Touched:Connect(function(hit)
			local player = charPlayer(hit)
			if player and (obbyCp[player] or 0) < n then
				obbyCp[player] = n
				sfx(player, "Buy")
				notify(player, "🚩 Checkpoint! Stage " .. (n + 1) .. " of 5", Color3.fromRGB(120, 255, 120))
			end
		end)
	end
end
-- Obby extras: vanishing tiles, bobbing poop balls, spinning plunger bars
do
	local RunService = game:GetService("RunService")
	local bobbers, spinners, vanishers = {}, {}, {}
	for _, p in obby.Stages:GetChildren() do
		local kind = p:GetAttribute("Obby")
		if kind == "Bob" then
			table.insert(bobbers, { part = p, base = p.Position, phase = #bobbers * 1.3 })
		elseif kind == "Vanish" then
			local entry = { part = p, busy = false }
			table.insert(vanishers, entry)
			local baseT = p.Transparency
			entry.trigger = function()
				if entry.busy then
					return
				end
				entry.busy = true
				for k = 1, 5 do
					p.Transparency = baseT + (1 - baseT) * k / 6
					task.wait(0.15)
				end
				p.Transparency = 1
				p.CanCollide = false
				task.wait(2.5)
				p.Transparency = baseT
				p.CanCollide = true
				entry.busy = false
			end
		end
	end
	local spinFolder = obby.Hazards:FindFirstChild("Spinners")
	if spinFolder then
		for _, bar in spinFolder:GetChildren() do
			if bar.Name == "SpinBar" then
				table.insert(spinners, { part = bar, center = bar:GetAttribute("Center"), speed = math.rad(bar:GetAttribute("Speed")) })
			end
		end
	end
	-- moving parts don't fire Touched reliably, so check with spatial queries
	local qp = OverlapParams.new()
	qp.FilterType = Enum.RaycastFilterType.Include
	task.spawn(function()
		while true do
			task.wait(0.1)
			local chars = {}
			for _, pl in Players:GetPlayers() do
				if pl.Character then
					table.insert(chars, pl.Character)
				end
			end
			if #chars > 0 then
				qp.FilterDescendantsInstances = chars
				for _, sp in spinners do
					for _, hit in workspace:GetPartsInPart(sp.part, qp) do
						sendBack(hit)
						break
					end
				end
				for _, v in vanishers do
					if not v.busy then
						local p = v.part
						local top = p.CFrame * CFrame.new(0, p.Size.Y / 2 + 1.5, 0)
						if #workspace:GetPartBoundsInBox(top, Vector3.new(p.Size.X, 3, p.Size.Z), qp) > 0 then
							task.spawn(v.trigger)
						end
					end
				end
			end
		end
	end)
	local t = 0
	RunService.Heartbeat:Connect(function(dt)
		t += dt
		for _, b in bobbers do
			b.part.CFrame = CFrame.new(b.base + Vector3.new(0, math.sin(t * 2.2 + b.phase) * 2.5, 0)) * (b.part.CFrame - b.part.Position)
		end
		for _, sp in spinners do
			sp.part.CFrame = CFrame.new(sp.center) * CFrame.Angles(0, t * sp.speed, 0)
		end
	end)
end
local obbyStart = {} -- [player] = os.clock() when the run started
local function fmtTime(sec)
	return string.format("%d:%04.1f", sec // 60, sec % 60)
end
-- walking away from the obby cancels your run timer
task.spawn(function()
	local center = Vector3.new(130, 0, -130)
	while true do
		task.wait(1)
		for player in obbyStart do
			local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
			local flat = root and (root.Position - center) * Vector3.new(1, 0, 1)
			if not root or flat.Magnitude > 125 then
				obbyStart[player] = nil
				if player.Parent then
					player:SetAttribute("ObbyStart", nil)
				end
			end
		end
	end
end)
obby.StartPad.Touched:Connect(function(hit)
	local player = charPlayer(hit)
	if player then
		-- restart the clock each time you stand on the start pad
		obbyStart[player] = os.clock()
		obbyCp[player] = nil
		player:SetAttribute("ObbyStart", workspace:GetServerTimeNow())
	end
end)
obby.FinishPad.Touched:Connect(function(hit)
	local player = charPlayer(hit)
	if not player then
		return
	end
	local started = obbyStart[player]
	local cpReached = obbyCp[player] or 0
	obbyStart[player] = nil
	player:SetAttribute("ObbyStart", nil)
	local prof = profiles[player]
	if started and prof and cpReached >= 4 then
		local t = math.floor((os.clock() - started) * 10 + 0.5) / 10
		prof.ObbyWins += 1
		local best = prof.ObbyBest == 0 or t < prof.ObbyBest
		if best then
			prof.ObbyBest = t
		end
		notify(player, "⏱️ Obby time: " .. fmtTime(t) .. (best and "  NEW PERSONAL BEST!" or ("  (best " .. fmtTime(prof.ObbyBest) .. ")")), Color3.fromRGB(140, 220, 255))
		popup(obby.FinishPad.Position + Vector3.new(0, 6, 0), "⏱️ " .. fmtTime(t), Color3.fromRGB(140, 220, 255))
		local key = keyFor(player.UserId)
		local wins, bestT = prof.ObbyWins, math.floor(prof.ObbyBest * 10 + 0.5)
		task.spawn(function()
			pcall(function()
				boards.ObbyWins:SetAsync(key, wins)
			end)
			pcall(function()
				boards.ObbyTime:SetAsync(key, bestT)
			end)
		end)
	end
	local wait = onCooldown(obbyCd, player, 600)
	obbyCp[player] = nil
	if wait then
		if wait < 595 then
			notify(player, "Obby prize ready again in " .. math.ceil(wait / 60) .. " min.", Color3.fromRGB(255, 200, 120))
		end
		return
	end
	winLuck(player, 10, "💩 POOP OBBY COMPLETE!", obby.FinishPad.Position)
	notify("all", "🏆 " .. player.DisplayName .. " beat the Poop Obby!", Color3.fromRGB(255, 220, 90))
end)
Players.PlayerRemoving:Connect(function(player)
	obbyCp[player] = nil
	obbyStart[player] = nil
end)

-- Flush Race: ride the pipe up, the gate opens, race down the slides
local race = Arcade.FlushRace
local raceText = race.RaceSign:FindFirstChildWhichIsA("SurfaceGui").Text
local racers, finished, raceOn = {}, {}, false
local RACE_PRIZE = { 3, 2, 1 }
local elevCd = {}
race.ElevatorPad.Touched:Connect(function(hit)
	local player = charPlayer(hit)
	local root = player and player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	if root and not onCooldown(elevCd, player, 2) then
		root.CFrame = race.TopSpawn.CFrame
	end
end)
local function inWaitZone(player)
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	if not root then
		return false
	end
	local z = race.WaitZone
	local lp = z.CFrame:PointToObjectSpace(root.Position)
	return math.abs(lp.X) <= z.Size.X / 2 and math.abs(lp.Y) <= z.Size.Y / 2 + 2 and math.abs(lp.Z) <= z.Size.Z / 2 + 1
end
race.FinishLine.Touched:Connect(function(hit)
	local player = charPlayer(hit)
	if not player or not raceOn or not racers[player] or finished[player] then
		return
	end
	table.insert(finished, player)
	finished[player] = #finished
	local place = #finished
	winLuck(player, RACE_PRIZE[place] or 0.5, "🚀 Flush Race: place #" .. place .. "!", race.FinishLine.Position)
	if place == 1 then
		notify("all", "🚀 " .. player.DisplayName .. " won the Flush Race!", Color3.fromRGB(120, 220, 255))
	end
end)
task.spawn(function()
	while true do
		task.wait(1)
		local waiting = {}
		for _, p in Players:GetPlayers() do
			if inWaitZone(p) then
				table.insert(waiting, p)
			end
		end
		if #waiting == 0 then
			raceText.Text = "🚀 FLUSH RACE\nStep in the green pipe to ride up!"
		else
			for c = 10, 1, -1 do
				raceText.Text = "🚀 FLUSH RACE starts in " .. c .. "\nHop in the pipe to join!"
				task.wait(1)
			end
			racers, finished = {}, {}
			local n = 0
			for _, p in Players:GetPlayers() do
				if inWaitZone(p) then
					racers[p] = true
					n += 1
				end
			end
			if n > 0 then
				raceOn = true
				race.Gate.CanCollide = false
				race.Gate.Transparency = 1
				raceText.Text = "🚀 GO GO GO! " .. n .. " racer(s)"
				task.wait(6)
				race.Gate.CanCollide = true
				race.Gate.Transparency = 0
				task.wait(14)
				raceOn = false
			end
		end
	end
end)

----------------------------------------------------------------
-- Monetization
----------------------------------------------------------------
local function passKeyFromId(id)
	for key, p in Config.Passes do
		if p.Id ~= 0 and p.Id == id then
			return key
		end
	end
	return nil
end

local function grantPass(player, key)
	passes[player] = passes[player] or {}
	passes[player][key] = true
	local plot = plotOf[player]
	if key == "FastConveyors" and plot then
		applyBeltSpeed(plot)
	elseif key == "VIP" then
		setVipTag(player)
		if plot then
			buildVipThrone(plot)
		end
	end
	updateStats(player)
end

MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(player, passId, purchased)
	local key = passKeyFromId(passId)
	if purchased and key then
		grantPass(player, key)
		notify(player, "Thanks for buying " .. Config.Passes[key].Name .. "!", Color3.fromRGB(255, 220, 80))
		sfx(player, "Fanfare")
	end
end)

local function paidRandomRestricted(player)
	local ok, info = pcall(function()
		return PolicyService:GetPolicyInfoForPlayerAsync(player)
	end)
	return not ok or (info and info.ArePaidRandomItemsRestricted) or false
end

local function eggReward(player)
	if paidRandomRestricted(player) then
		return "Golden Poop" -- fixed reward where paid random items aren't allowed
	end
	local total = 0
	for _, o in Config.EggOdds do
		total += o[2]
	end
	local r = rng:NextNumber() * total
	for _, o in Config.EggOdds do
		r -= o[2]
		if r <= 0 then
			return o[1]
		end
	end
	return Config.EggOdds[1][1]
end

local productHandlers = {
	SmallCash = function(player)
		local small = packAmounts(player)
		grantCash(player, small)
		notify(player, "+" .. Config.FormatCash(small) .. " cash!", Color3.fromRGB(120, 255, 120))
	end,
	BigCash = function(player)
		local _, big = packAmounts(player)
		grantCash(player, big)
		notify(player, "+" .. Config.FormatCash(big) .. " cash!", Color3.fromRGB(120, 255, 120))
	end,
	Laxative = function(player)
		addBoost(player, "LaxativeUntil", 10)
		notify(player, "Laxative Boost! 2x drop speed for 10 minutes.", Color3.fromRGB(150, 255, 150))
	end,
	Egg = function(player)
		local name = eggReward(player)
		local plot = plotOf[player]
		local dropper = plot and plot.Items:FindFirstChild("Toilet1")
		if dropper and dropper:FindFirstChild("Drop") then
			spawnPoop(plot, dropper.Drop.Position, 1, name)
		else
			local poop = Config.GetPoop(name)
			addCash(player, poop.Value, true)
			discover(player, name)
		end
		notify(player, "Your Rare Poop Egg hatched a " .. name .. "!", Color3.fromRGB(255, 220, 80))
	end,
	Nuke = function(player)
		notify("all", player.DisplayName .. " NUKE FLUSHED THE SERVER! Thank them for the poop rain!", Color3.fromRGB(255, 120, 60))
		startEvent("PoopRain")
	end,
}

MarketplaceService.ProcessReceipt = function(receipt)
	local player = Players:GetPlayerByUserId(receipt.PlayerId)
	local prof = player and profiles[player]
	if not prof or not prof.Loaded then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	if prof.Receipts[receipt.PurchaseId] then
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end
	if receipt.ProductId == Config.Passes.VIP.ProductId then
		prof.VipBought = true
		grantPass(player, "VIP")
		prof.Receipts[receipt.PurchaseId] = os.time()
		notify(player, "👑 Welcome to VIP! Thanks for your support!", Color3.fromRGB(255, 220, 80))
		sfx(player, "Fanfare")
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end
	local handler
	for key, p in Config.Products do
		if p.Id ~= 0 and (p.Id == receipt.ProductId or p.OldId == receipt.ProductId) then
			handler = productHandlers[key]
		end
	end
	if not handler then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	local ok, err = pcall(handler, player)
	if not ok then
		warn("[PoopTycoon] Product grant failed: " .. tostring(err))
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	prof.Receipts[receipt.PurchaseId] = os.time()
	sfx(player, "Fanfare")
	return Enum.ProductPurchaseDecision.PurchaseGranted
end

----------------------------------------------------------------
-- Client requests
----------------------------------------------------------------
local lastRequest = {}
Remotes.Request.OnServerInvoke = function(player, action, arg)
	if action ~= "InvInfo" and action ~= "MinBid" and lastRequest[player] and os.clock() - lastRequest[player] < 0.25 then
		return { ok = false, msg = "Slow down!" }
	end
	lastRequest[player] = os.clock()
	local prof = profiles[player]
	if action == "WallColor" then
		local idx = tonumber(arg)
		if not prof or not idx or idx ~= math.floor(idx) or idx < 0 or idx > #Config.WallColors then
			return { ok = false }
		end
		if idx > 0 and not isVip(player) then
			promptVip(player, 1.5)
			return { ok = false, msg = "Painting walls is a VIP perk!" }
		end
		prof.WallColor = idx
		updateStats(player)
		local plot = plotOf[player]
		if plot then
			local wc = Config.WallColors[idx]
			plot:SetAttribute("WallColor", wc and wc.Color or nil)
			applyTheme(plot, prof.Rebirths)
		end
		return { ok = true }
	elseif action == "Daily" then
		return dailySpin(player)
	elseif action == "Redeem" then
		return redeem(player, arg)
	elseif action == "Rebirth" then
		local ok, msg = rebirth(player)
		return { ok = ok, msg = msg }
	elseif action == "Settings" and prof and typeof(arg) == "table" then
		prof.Settings.MuteFarts = arg.MuteFarts == true
		prof.Settings.MuteMusic = arg.MuteMusic == true
		updateStats(player)
		return { ok = true }
	elseif action == "BuyPass" and typeof(arg) == "string" and Config.Passes[arg] then
		local id = Config.Passes[arg].Id
		if Config.Passes[arg].ProductId then
			MarketplaceService:PromptProductPurchase(player, Config.Passes[arg].ProductId)
			return { ok = true }
		end
		if id == 0 then
			return { ok = false, msg = "Coming soon!" }
		end
		MarketplaceService:PromptGamePassPurchase(player, id)
		return { ok = true }
	elseif action == "BuyProduct" and typeof(arg) == "string" and Config.Products[arg] then
		local id = Config.Products[arg].Id
		if id == 0 then
			return { ok = false, msg = "Coming soon!" }
		end
		MarketplaceService:PromptProductPurchase(player, id)
		return { ok = true }
	elseif action == "Hire" then
		return hireWorker(player, arg)
	elseif action == "PoopChoice" and typeof(arg) == "table" then
		local pc = pendingChoices[arg.Id]
		if not pc or pc.player ~= player then
			return { ok = false }
		end
		pendingChoices[arg.Id] = nil
		if not pc.model.Parent then
			return { ok = false, msg = "That poop is gone." }
		end
		local root = pc.model.PrimaryPart
		local _, idx = Config.GetPoop(root and root:GetAttribute("Rarity"))
		if arg.Keep and idx and addToBag(player, idx) then
			pc.model:SetAttribute("Sold", true)
			popup(root.Position + Vector3.new(0, 2, 0), "KEPT!", Color3.fromRGB(255, 220, 90))
			sfx(player, "Buy")
			pc.model:Destroy()
			return { ok = true, kept = true }
		end
		collectPoop(pc.model, player, pc.plot, true)
		return { ok = true, kept = false, msg = arg.Keep and "Inventory full, so it was sold." or nil }
	elseif action == "InvSell" then
		local idx = tonumber(arg)
		if idx and takeFromBag(player, idx) then
			local amount = quickSellValue(player, idx)
			grantCash(player, amount)
			sfx(player, "Buy")
			return { ok = true, msg = "Sold for " .. Config.FormatCash(amount) }
		end
		return { ok = false, msg = "You don't have that poop." }
	elseif action == "InvInfo" then
		local prices = {}
		for k = 1, #Config.Poops do
			prices[k] = quickSellValue(player, k)
		end
		return { ok = true, prices = prices, bonus = collectionBonus(prof) }
	elseif action == "MarketList" then
		return marketList(player, arg)
	elseif action == "MarketBuy" then
		return marketBuy(player, arg)
	elseif action == "MarketCancel" then
		return marketCancel(player, arg)
	elseif action == "Bid" then
		return placeBid(player, arg)
	elseif action == "MinBid" then
		return { ok = auction.Phase == "Live", min = auction.Phase == "Live" and minBid() or 0, now = os.time() }
	elseif action == "Consign" then
		return consign(player, arg)
	elseif action == "SetSign" then
		return setCustomSign(player, arg)
	elseif action == "EggPolicy" then
		return { ok = true, restricted = paidRandomRestricted(player) }
	end
	return { ok = false }
end

----------------------------------------------------------------
-- Saving
----------------------------------------------------------------
local function setToList(set)
	local list = {}
	for k in set do
		table.insert(list, k)
	end
	return list
end

local function listToSet(list)
	local set = {}
	for _, k in list or {} do
		set[k] = true
	end
	return set
end

local function save(player, leaving)
	if leaving then
		returnAuctionListings(player)
	end
	local prof = profiles[player]
	if not prof or not prof.Loaded or prof.LoadFailed then
		return -- never overwrite real data with an empty profile
	end
	-- keep only the newest 50 receipts
	local receipts = {}
	for id, t in prof.Receipts do
		table.insert(receipts, { id, t })
	end
	table.sort(receipts, function(a, b)
		return a[2] > b[2]
	end)
	local keptReceipts = {}
	for i = 1, math.min(50, #receipts) do
		keptReceipts[receipts[i][1]] = receipts[i][2]
	end
	prof.Receipts = keptReceipts
	local payload = {
		Cash = prof.Cash,
		Items = setToList(prof.Items),
		TotalEarned = prof.TotalEarned,
		PoopsSold = prof.PoopsSold,
		Rebirths = prof.Rebirths,
		Index = setToList(prof.Index),
		Rarest = prof.Rarest,
		LastDaily = prof.LastDaily,
		LastOnline = os.time(),
		Codes = setToList(prof.Codes),
		Receipts = keptReceipts,
		Settings = prof.Settings,
		LaxativeUntil = prof.LaxativeUntil,
		LuckUntil = prof.LuckUntil,
		Land = prof.Land,
		Home = prof.Home,
		WallColor = prof.WallColor,
		Workers = setToList(prof.Workers),
		Bag = prof.Bag,
		Animals = prof.Animals,
		ObbyWins = prof.ObbyWins,
		ObbyBest = prof.ObbyBest,
		SignText = prof.SignText,
		VipBought = prof.VipBought,
	}
	local userIds = { player.UserId }
	local ok, err = pcall(function()
		store:UpdateAsync(keyFor(player.UserId), function()
			return payload, userIds
		end)
	end)
	if not ok then
		warn("[PoopTycoon] Save failed for " .. player.Name .. ": " .. tostring(err))
	end
	local key = keyFor(player.UserId)
	pcall(function()
		boards.Poop:SetAsync(key, prof.PoopsSold)
	end)
	pcall(function()
		boards.Rebirths:SetAsync(key, prof.Rebirths)
	end)
	pcall(function()
		boards.Rarest:SetAsync(key, prof.Rarest)
	end)
end

local function load(player)
	local prof = {
		Cash = 0, Items = {}, TotalEarned = 0, PoopsSold = 0, Rebirths = 0, Index = {}, Rarest = 0,
		LastDaily = 0, LastOnline = 0, Codes = {}, Receipts = {}, Settings = { MuteFarts = false, MuteMusic = false },
		LaxativeUntil = 0, LuckUntil = 0, Land = 0, Home = 0, WallColor = 0, Workers = {}, Animals = {}, ObbyWins = 0, ObbyBest = 0, SignText = "", Bag = { 0, 0, 0, 0, 0, 0, 0 }, Loaded = false, LoadFailed = false,
	}
	profiles[player] = prof
	passes[player] = {}

	local ls = Instance.new("Folder")
	ls.Name = "leaderstats"
	for _, n in { "Cash", "Poop", "Rebirths" } do
		local v = Instance.new("IntValue")
		v.Name = n
		v.Parent = ls
	end
	local rarest = Instance.new("StringValue")
	rarest.Name = "Rarest"
	rarest.Value = "-"
	rarest.Parent = ls
	ls.Parent = player

	local data, ok, err
	for attempt = 1, 3 do
		ok, err = pcall(function()
			data = store:GetAsync(keyFor(player.UserId))
		end)
		if ok then
			break
		end
		task.wait(attempt)
	end
	if not ok then
		warn("[PoopTycoon] Couldn't load data for " .. player.Name .. " (progress this session won't save): " .. tostring(err))
		prof.LoadFailed = true
	elseif data then
		prof.Cash = data.Cash or 0
		prof.Items = listToSet(data.Items)
		prof.TotalEarned = data.TotalEarned or 0
		prof.PoopsSold = data.PoopsSold or 0
		prof.Rebirths = data.Rebirths or 0
		prof.Index = listToSet(data.Index)
		prof.Rarest = data.Rarest or 0
		prof.LastDaily = data.LastDaily or 0
		prof.LastOnline = data.LastOnline or 0
		prof.Codes = listToSet(data.Codes)
		prof.Receipts = data.Receipts or {}
		prof.Settings = data.Settings or prof.Settings
		prof.LaxativeUntil = data.LaxativeUntil or 0
		prof.LuckUntil = data.LuckUntil or 0
		prof.Land = data.Land or 0
		prof.Home = data.Home or 0
		prof.WallColor = data.WallColor or 0
		prof.Workers = listToSet(data.Workers)
		prof.Animals = typeof(data.Animals) == "table" and data.Animals or {}
		prof.ObbyWins = tonumber(data.ObbyWins) or 0
		prof.ObbyBest = tonumber(data.ObbyBest) or 0
		prof.SignText = typeof(data.SignText) == "string" and data.SignText or ""
		prof.VipBought = data.VipBought == true
		for i = 1, #Config.Poops do
			prof.Bag[i] = data.Bag and tonumber(data.Bag[i]) or 0
		end
	end
	if not profiles[player] then
		return -- left while loading
	end
	prof.Loaded = true

	for key, p in Config.Passes do
		if p.Id ~= 0 then
			local owns = false
			pcall(function()
				owns = MarketplaceService:UserOwnsGamePassAsync(player.UserId, p.Id)
			end)
			if owns then
				passes[player][key] = true
			end
		end
	end
	if prof.VipBought then
		passes[player].VIP = true
	end
	if Config.GroupId ~= 0 then
		pcall(function()
			inGroup[player] = player:IsInGroup(Config.GroupId) or nil
		end)
	end
	updateStats(player)
	if passes[player].VIP then
		setVipTag(player)
	end
end

Players.PlayerAdded:Connect(function(player)
	player.CharacterAdded:Connect(function()
		task.wait(1)
		clearCarry(player)
		setVipTag(player)
		if plotOf[player] then
			givePlunger(player)
		end
	end)
	load(player)
end)
for _, p in Players:GetPlayers() do
	task.spawn(load, p)
end

Players.PlayerRemoving:Connect(function(player)
	save(player, true)
	unclaim(player)
	profiles[player] = nil
	passes[player] = nil
	inGroup[player] = nil
	lastRequest[player] = nil
end)

task.spawn(function()
	while true do
		task.wait(Config.AutosaveInterval)
		for player in profiles do
			task.spawn(save, player)
		end
	end
end)

-- boost timers ending: refresh client stats every few seconds
task.spawn(function()
	while true do
		task.wait(5)
		for player in profiles do
			updateStats(player)
		end
	end
end)

game:BindToClose(function()
	local pending = 0
	for player in profiles do
		pending += 1
		task.spawn(function()
			save(player, true)
			pending -= 1
		end)
	end
	local start = os.clock()
	while pending > 0 and os.clock() - start < 25 do
		task.wait(0.1)
	end
end)

----------------------------------------------------------------
-- Hub: odds sign and global leaderboards
----------------------------------------------------------------
do
	local lines = { "POOP DROP ODDS" }
	for _, p in Config.Poops do
		local c = Config.RarityColors[p.Rarity]
		table.insert(lines, string.format("<font color='#%s'>%s</font> %s (%s)", c:ToHex(), p.Name, Config.FormatOdds(p.Weight), Config.FormatCash(p.Value)))
	end
	Hub.OddsSign.Odds.Text.Text = table.concat(lines, "\n")
end

local nameCache = {}
local function nameFor(userId)
	if nameCache[userId] then
		return nameCache[userId]
	end
	local ok, name = pcall(function()
		return Players:GetNameFromUserIdAsync(userId)
	end)
	nameCache[userId] = ok and name or ("Player " .. userId)
	return nameCache[userId]
end

local function refreshBoard(boardPart, ds, format, ascending)
	local ok, pages = pcall(function()
		return ds:GetSortedAsync(ascending == true, 10)
	end)
	local list = boardPart.Board.List
	if not ok then
		list.Text = "Leaderboard is offline right now."
		return
	end
	local lines = {}
	for rank, entry in pages:GetCurrentPage() do
		local id = tonumber(tostring(entry.key):match("%d+"))
		if id then
			table.insert(lines, rank .. ". " .. nameFor(id) .. "  " .. format(entry.value))
		end
	end
	list.Text = #lines > 0 and table.concat(lines, "\n") or "No one yet. Be first!"
end

task.spawn(function()
	while true do
		refreshBoard(Hub.BoardPoop, boards.Poop, function(v)
			return tostring(v)
		end)
		refreshBoard(Hub.BoardRebirths, boards.Rebirths, function(v)
			return tostring(v)
		end)
		refreshBoard(Hub.BoardRarest, boards.Rarest, function(v)
			local p = Config.Poops[v]
			return p and p.Name or "-"
		end)
		refreshBoard(Hub.BoardObbyWins, boards.ObbyWins, function(v)
			return tostring(v) .. " wins"
		end)
		refreshBoard(Hub.BoardObbyTime, boards.ObbyTime, function(v)
			local sec = v / 10
			return string.format("%d:%04.1f", sec // 60, sec % 60)
		end, true)
		task.wait(120)
	end
end)
