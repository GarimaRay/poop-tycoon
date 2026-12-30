-- Poop Tycoon client: HUD, menus (shop, index, daily flush, codes, rebirth, settings),
-- notifications, event banner and sound.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local HttpService = game:GetService("HttpService")

local Config = require(ReplicatedStorage:WaitForChild("PoopTycoonConfig"))
local Remotes = ReplicatedStorage:WaitForChild("PoopRemotes")
local player = Players.LocalPlayer

local BROWN = Color3.fromRGB(90, 55, 25)
local DARK = Color3.fromRGB(45, 30, 15)
local CREAM = Color3.fromRGB(255, 240, 210)
local GREEN = Color3.fromRGB(70, 200, 90)
local FONT = Enum.Font.FredokaOne

local function decode(attr, default)
	local s = player:GetAttribute(attr)
	if not s then
		return default
	end
	local ok, v = pcall(HttpService.JSONDecode, HttpService, s)
	return ok and v or default
end

local function new(class, props, children)
	local o = Instance.new(class)
	for k, v in props or {} do
		o[k] = v
	end
	for _, c in children or {} do
		c.Parent = o
	end
	return o
end
local function corner(r)
	return new("UICorner", { CornerRadius = UDim.new(0, r or 12) })
end
local function stroke(c, t)
	return new("UIStroke", { Color = c or DARK, Thickness = t or 3, ApplyStrokeMode = Enum.ApplyStrokeMode.Border })
end
local function label(props)
	props.BackgroundTransparency = props.BackgroundTransparency or 1
	props.Font = FONT
	props.TextScaled = props.TextScaled ~= false
	props.TextColor3 = props.TextColor3 or Color3.new(1, 1, 1)
	props.TextStrokeTransparency = props.TextStrokeTransparency or 0.4
	return new("TextLabel", props)
end
local function button(props)
	props.Font = FONT
	props.TextScaled = true
	props.TextColor3 = props.TextColor3 or Color3.new(1, 1, 1)
	props.BackgroundColor3 = props.BackgroundColor3 or GREEN
	props.AutoButtonColor = true
	props.TextStrokeTransparency = 0.4
	local b = new("TextButton", props, { corner(10), stroke(DARK, 2) })
	return b
end

local gui = new("ScreenGui", { Name = "PoopTycoonHUD", ResetOnSpawn = false, IgnoreGuiInset = false })

----------------------------------------------------------------
-- Sound (Audio API: AudioPlayer -> Wire -> AudioDeviceOutput)
----------------------------------------------------------------
local output = new("AudioDeviceOutput", { Name = "PoopTycoonOutput", Parent = SoundService })
local function makePlayer(asset, volume)
	local ap = new("AudioPlayer", { Asset = asset, Volume = volume or 0.6, Parent = SoundService })
	new("Wire", { SourceInstance = ap, TargetInstance = output, Parent = ap })
	return ap
end
local sfxPlayers = {}
local function playSfx(asset, volume, speed)
	sfxPlayers[asset] = sfxPlayers[asset] or {}
	local pool = sfxPlayers[asset]
	local ap
	for _, p in pool do
		if not p.IsPlaying then
			ap = p
			break
		end
	end
	if not ap then
		if #pool >= 4 then
			return
		end
		ap = makePlayer(asset, volume)
		table.insert(pool, ap)
	end
	ap.Volume = volume or 0.6
	ap.PlaybackSpeed = speed or 1
	ap.TimePosition = 0
	ap:Play()
end

local function settings()
	return decode("Settings", { MuteFarts = false, MuteMusic = false })
end

local namedSounds = {
	Flush = function() playSfx(Config.Sounds.Flush, 0.5) end,
	Buy = function() playSfx(Config.Sounds.Buy, 0.6) end,
	Bonk = function() playSfx(Config.Sounds.Bonk, 0.7) end,
	Fanfare = function() playSfx(Config.Sounds.Fanfare, 0.6) end,
}
Remotes.Sfx.OnClientEvent:Connect(function(name)
	if namedSounds[name] then
		namedSounds[name]()
	end
end)

-- music: two tracks alternating; gets faster (more chaotic) with rebirths
local trackIndex = 1
local music = makePlayer(Config.Sounds.Music[1], 0.25)
local function playMusic()
	music.Asset = Config.Sounds.Music[trackIndex]
	music.PlaybackSpeed = 1 + math.min(player:GetAttribute("Rebirths") or 0, 20) * 0.025
	music.Volume = settings().MuteMusic and 0 or 0.25
	music:Play()
end
music.Ended:Connect(function()
	trackIndex = trackIndex % #Config.Sounds.Music + 1
	playMusic()
end)
task.delay(2, playMusic)

-- farts for every poop your own toilets drop
local lastFart = 0
local fartConn
local function watchPlot()
	if fartConn then
		fartConn:Disconnect()
		fartConn = nil
	end
	local plotName = player:GetAttribute("Plot")
	local plot = plotName and workspace.Tycoons:FindFirstChild(plotName)
	if not plot then
		return
	end
	fartConn = plot:WaitForChild("Drops").ChildAdded:Connect(function()
		if settings().MuteFarts or os.clock() - lastFart < 0.2 then
			return
		end
		lastFart = os.clock()
		local list = Config.Sounds.Fart
		playSfx(list[math.random(1, #list)], 0.35, 0.9 + math.random() * 0.3)
	end)
end
player:GetAttributeChangedSignal("Plot"):Connect(watchPlot)
watchPlot()

----------------------------------------------------------------
-- Top bar: cash, multiplier, boosts, event
----------------------------------------------------------------
local top = new("Frame", {
	AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 8), Size = UDim2.fromOffset(300, 92),
	BackgroundTransparency = 1, Parent = gui,
})
local cashLabel = label({
	Size = UDim2.new(1, 0, 0, 52), BackgroundTransparency = 0.1, BackgroundColor3 = BROWN,
	TextColor3 = Color3.fromRGB(140, 255, 140), Text = "$0", Parent = top,
})
corner(14).Parent = cashLabel
stroke(DARK, 3).Parent = cashLabel
new("UIPadding", { PaddingTop = UDim.new(0, 6), PaddingBottom = UDim.new(0, 6), Parent = cashLabel })
local multLabel = label({ Position = UDim2.new(0, 0, 0, 54), Size = UDim2.new(1, 0, 0, 18), Text = "", TextColor3 = CREAM, Parent = top })
local boostLabel = label({ Position = UDim2.new(0, 0, 0, 72), Size = UDim2.new(1, 0, 0, 18), Text = "", TextColor3 = Color3.fromRGB(170, 255, 170), Parent = top })

local eventBanner = label({
	AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 104), Size = UDim2.fromOffset(460, 34),
	BackgroundTransparency = 0.15, BackgroundColor3 = Color3.fromRGB(180, 60, 160), Text = "", Visible = false, Parent = gui,
})
corner(10).Parent = eventBanner

local function fmtTime(s)
	s = math.max(0, math.floor(s))
	if s >= 3600 then
		return string.format("%dh %02dm", s // 3600, (s % 3600) // 60)
	end
	return string.format("%d:%02d", s // 60, s % 60)
end

local function refreshTop()
	cashLabel.Text = Config.FormatCash(player:GetAttribute("Cash") or 0)
	local m = player:GetAttribute("CashMult") or 1
	local r = player:GetAttribute("Rebirths") or 0
	multLabel.Text = string.format("x%.2f cash", m) .. (r > 0 and ("  |  Rebirth " .. r) or "")
	local now = os.time()
	local boosts = {}
	local lax = (player:GetAttribute("LaxativeUntil") or 0) - now
	if lax > 0 then
		table.insert(boosts, "Laxative " .. fmtTime(lax))
	end
	local luck = (player:GetAttribute("LuckUntil") or 0) - now
	if luck > 0 then
		table.insert(boosts, "Luck " .. fmtTime(luck))
	end
	boostLabel.Text = table.concat(boosts, "  |  ")
	local ev = workspace:GetAttribute("Event")
	if ev then
		eventBanner.Visible = true
		eventBanner.Text = ev .. "  " .. fmtTime((workspace:GetAttribute("EventEnds") or now) - now) .. "  " .. (workspace:GetAttribute("EventDesc") or "")
	else
		eventBanner.Visible = false
	end
end
player:GetAttributeChangedSignal("Cash"):Connect(refreshTop)
task.spawn(function()
	while true do
		refreshTop()
		task.wait(1)
	end
end)

----------------------------------------------------------------
-- Notifications
----------------------------------------------------------------
local toastHolder = new("Frame", {
	AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 144), Size = UDim2.fromOffset(560, 200),
	BackgroundTransparency = 1, Parent = gui,
}, { new("UIListLayout", { Padding = UDim.new(0, 4), HorizontalAlignment = Enum.HorizontalAlignment.Center }) })
local function toast(text, color)
	local t = label({
		Size = UDim2.fromOffset(540, 30), BackgroundTransparency = 0.25, BackgroundColor3 = DARK,
		Text = text, TextColor3 = color or Color3.new(1, 1, 1), Parent = toastHolder,
	})
	corner(8).Parent = t
	task.delay(5, function()
		TweenService:Create(t, TweenInfo.new(0.5), { TextTransparency = 1, BackgroundTransparency = 1, TextStrokeTransparency = 1 }):Play()
		task.wait(0.5)
		t:Destroy()
	end)
	local kids = toastHolder:GetChildren()
	if #kids > 6 then
		for _, k in kids do
			if k:IsA("TextLabel") then
				k:Destroy()
				break
			end
		end
	end
end
Remotes.Notify.OnClientEvent:Connect(function(msg)
	toast(msg.Text, msg.Color)
end)

local hint = label({
	AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -110), Size = UDim2.fromOffset(560, 32),
	Text = "Find an empty plot and step on the green pad to claim it!", Parent = gui,
})
local function refreshHint()
	if player:GetAttribute("Plot") then
		hint.Text = "Click poop or let the conveyor carry it to the Sell Pipe. Step on the pad to buy upgrades!"
		task.delay(12, function()
			if player:GetAttribute("Plot") then
				hint.Visible = false
			end
		end)
	else
		hint.Visible = true
		hint.Text = "Find an empty plot and step on the green pad to claim it!"
	end
end
player:GetAttributeChangedSignal("Plot"):Connect(refreshHint)
refreshHint()

----------------------------------------------------------------
-- Panels
----------------------------------------------------------------
local panel = new("Frame", {
	AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.52), Size = UDim2.fromOffset(560, 420),
	BackgroundColor3 = BROWN, Visible = false, Parent = gui,
}, { corner(18), stroke(DARK, 4), new("UISizeConstraint", { MaxSize = Vector2.new(560, 420) }) })
local panelTitle = label({ Position = UDim2.fromOffset(16, 8), Size = UDim2.new(1, -80, 0, 40), Text = "", TextColor3 = Color3.fromRGB(255, 220, 80), TextXAlignment = Enum.TextXAlignment.Left, Parent = panel })
local closeBtn = button({ AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -10, 0, 10), Size = UDim2.fromOffset(40, 40), Text = "X", BackgroundColor3 = Color3.fromRGB(210, 60, 60), Parent = panel })
local body = new("ScrollingFrame", {
	Position = UDim2.fromOffset(12, 58), Size = UDim2.new(1, -24, 1, -70), BackgroundTransparency = 1,
	ScrollBarThickness = 8, AutomaticCanvasSize = Enum.AutomaticSize.Y, CanvasSize = UDim2.new(), Parent = panel,
})
local current
closeBtn.MouseButton1Click:Connect(function()
	panel.Visible = false
	current = nil
end)

local function clearBody()
	for _, c in body:GetChildren() do
		c:Destroy()
	end
	new("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder, Parent = body })
end

local function row(height, color)
	local f = new("Frame", { Size = UDim2.new(1, -10, 0, height), BackgroundColor3 = color or DARK, BackgroundTransparency = 0.2, Parent = body }, { corner(10) })
	return f
end

local function request(action, arg)
	local ok, res = pcall(function()
		return Remotes.Request:InvokeServer(action, arg)
	end)
	if not ok then
		return { ok = false, msg = "Couldn't reach the server." }
	end
	return res or { ok = false }
end

local builders = {}

builders.Shop = function()
	panelTitle.Text = "SHOP"
	clearBody()
	local owned = {}
	for _, k in decode("Passes", {}) do
		owned[k] = true
	end
	label({ Size = UDim2.new(1, -10, 0, 26), Text = "GAMEPASSES (forever)", TextColor3 = CREAM, Parent = body })
	for _, key in { "DoubleCash", "AutoPlunge", "VIP", "Luck", "FastConveyors" } do
		local p = Config.Passes[key]
		local f = row(64)
		label({ Position = UDim2.fromOffset(10, 4), Size = UDim2.new(1, -150, 0, 28), Text = p.Name, TextXAlignment = Enum.TextXAlignment.Left, Parent = f })
		label({ Position = UDim2.fromOffset(10, 32), Size = UDim2.new(1, -150, 0, 26), Text = p.Desc, TextColor3 = CREAM, TextXAlignment = Enum.TextXAlignment.Left, Parent = f })
		local b = button({ AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -10, 0.5, 0), Size = UDim2.fromOffset(120, 44), Parent = f })
		if owned[key] then
			b.Text = "OWNED"
			b.BackgroundColor3 = Color3.fromRGB(120, 120, 120)
		else
			b.Text = "R$ " .. p.Price
			b.MouseButton1Click:Connect(function()
				local res = request("BuyPass", key)
				if not res.ok and res.msg then
					toast(res.msg)
				end
			end)
		end
	end
	label({ Size = UDim2.new(1, -10, 0, 26), Text = "BOOSTS & PACKS", TextColor3 = CREAM, Parent = body })
	local policy = request("EggPolicy")
	local eggDesc = Config.Products.Egg.Desc .. " Odds: "
	local odds = {}
	for _, o in Config.EggOdds do
		table.insert(odds, o[1] .. " " .. o[2] .. "%")
	end
	eggDesc ..= table.concat(odds, ", ")
	if policy.restricted then
		eggDesc = "Guaranteed Golden Poop on your conveyor."
	end
	local descs = {
		SmallCash = "Get " .. Config.FormatCash(player:GetAttribute("SmallPack") or 500) .. " cash.",
		BigCash = "Get " .. Config.FormatCash(player:GetAttribute("BigPack") or 5000) .. " cash.",
		Laxative = Config.Products.Laxative.Desc,
		Egg = eggDesc,
		Nuke = Config.Products.Nuke.Desc,
	}
	for _, key in { "SmallCash", "BigCash", "Laxative", "Egg", "Nuke" } do
		local p = Config.Products[key]
		local f = row(key == "Egg" and 84 or 64)
		label({ Position = UDim2.fromOffset(10, 4), Size = UDim2.new(1, -150, 0, 28), Text = p.Name, TextXAlignment = Enum.TextXAlignment.Left, Parent = f })
		label({ Position = UDim2.fromOffset(10, 32), Size = UDim2.new(1, -150, 1, -36), Text = descs[key], TextColor3 = CREAM, TextXAlignment = Enum.TextXAlignment.Left, TextWrapped = true, Parent = f })
		local b = button({ AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -10, 0.5, 0), Size = UDim2.fromOffset(120, 44), Text = "R$ " .. p.Price, Parent = f })
		b.MouseButton1Click:Connect(function()
			local res = request("BuyProduct", key)
			if not res.ok and res.msg then
				toast(res.msg)
			end
		end)
	end
end

builders.Index = function()
	panelTitle.Text = "POOP INDEX"
	clearBody()
	local found = {}
	for _, n in decode("Index", {}) do
		found[n] = true
	end
	for _, r in Config.IndexRows do
		local complete = true
		for _, n in r.Poops do
			if not found[n] then
				complete = false
			end
		end
		local f = row(118, complete and Color3.fromRGB(60, 110, 50) or DARK)
		label({
			Position = UDim2.fromOffset(10, 4), Size = UDim2.new(1, -20, 0, 26), TextXAlignment = Enum.TextXAlignment.Left,
			Text = r.Name .. "  (+" .. math.floor(r.Bonus * 100) .. "% cash)" .. (complete and "  COMPLETE!" or ""),
			TextColor3 = complete and Color3.fromRGB(180, 255, 150) or CREAM, Parent = f,
		})
		local holder = new("Frame", { Position = UDim2.fromOffset(10, 34), Size = UDim2.new(1, -20, 0, 78), BackgroundTransparency = 1, Parent = f }, {
			new("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 8) }),
		})
		for _, n in r.Poops do
			local poop = Config.GetPoop(n)
			local has = found[n]
			local cell = new("Frame", { Size = UDim2.fromOffset(160, 78), BackgroundColor3 = has and Config.RarityColors[poop.Rarity] or Color3.fromRGB(70, 60, 50), Parent = holder }, { corner(10), stroke(DARK, 2) })
			label({ Position = UDim2.fromOffset(6, 4), Size = UDim2.new(1, -12, 0, 44), Text = has and n or "???", TextWrapped = true, Parent = cell })
			label({ Position = UDim2.fromOffset(6, 50), Size = UDim2.new(1, -12, 0, 22), Text = poop.Rarity .. " · " .. Config.FormatOdds(poop.Weight), TextColor3 = CREAM, Parent = cell })
		end
	end
end

builders.Daily = function()
	panelTitle.Text = "DAILY FLUSH"
	clearBody()
	local list = {}
	for _, r in Config.DailyRewards do
		table.insert(list, r.Label .. "  " .. r.Weight .. "%")
	end
	label({ Size = UDim2.new(1, -10, 0, 120), Text = "Spin once a day for a free reward!\n" .. table.concat(list, "\n"), TextWrapped = true, Parent = body })
	local result = label({ Size = UDim2.new(1, -10, 0, 40), Text = "", TextColor3 = Color3.fromRGB(255, 220, 80), Parent = body })
	local spin = button({ Size = UDim2.new(1, -10, 0, 56), Text = "FLUSH!", Parent = body })
	local function refresh()
		local left = (player:GetAttribute("NextDaily") or 0) - os.time()
		if left > 0 then
			spin.Text = "Next flush in " .. fmtTime(left)
			spin.BackgroundColor3 = Color3.fromRGB(120, 120, 120)
		else
			spin.Text = "FLUSH!"
			spin.BackgroundColor3 = GREEN
		end
	end
	refresh()
	task.spawn(function()
		while spin.Parent and current == "Daily" do
			refresh()
			task.wait(1)
		end
	end)
	spin.MouseButton1Click:Connect(function()
		local labels = {}
		for _, r in Config.DailyRewards do
			table.insert(labels, r.Label)
		end
		local res = request("Daily")
		if res.ok then
			for i = 1, 12 do
				result.Text = labels[(i % #labels) + 1]
				task.wait(0.06 + i * 0.01)
			end
		end
		result.Text = res.msg or ""
		refresh()
	end)
end

builders.Codes = function()
	panelTitle.Text = "CODES"
	clearBody()
	label({ Size = UDim2.new(1, -10, 0, 50), Text = "Find codes on our TikTok and YouTube!", TextColor3 = CREAM, Parent = body })
	local box = new("TextBox", {
		Size = UDim2.new(1, -10, 0, 56), PlaceholderText = "Type a code...", Text = "", Font = FONT, TextScaled = true,
		BackgroundColor3 = CREAM, TextColor3 = DARK, ClearTextOnFocus = false, Parent = body,
	}, { corner(10) })
	local result = label({ Size = UDim2.new(1, -10, 0, 40), Text = "", Parent = body })
	local go = button({ Size = UDim2.new(1, -10, 0, 56), Text = "REDEEM", Parent = body })
	go.MouseButton1Click:Connect(function()
		local res = request("Redeem", box.Text)
		result.Text = res.msg or ""
		result.TextColor3 = res.ok and Color3.fromRGB(140, 255, 140) or Color3.fromRGB(255, 120, 120)
	end)
end

builders.Rebirth = function()
	panelTitle.Text = "REBIRTH"
	clearBody()
	local r = player:GetAttribute("Rebirths") or 0
	local nextTheme
	for _, t in Config.Themes do
		if t.Rebirths > r then
			nextTheme = t
			break
		end
	end
	label({
		Size = UDim2.new(1, -10, 0, 150), TextWrapped = true,
		Text = "Rebirth resets your cash and buildings, but gives +" .. math.floor(Config.RebirthBonus * 100) .. "% cash FOREVER.\n"
			.. "Rebirths: " .. r .. "  ->  " .. (r + 1) .. "\n"
			.. "Current theme: " .. Config.ThemeFor(r).Name
			.. (nextTheme and ("\nNext theme at rebirth " .. nextTheme.Rebirths .. ": " .. nextTheme.Name) or ""),
		Parent = body,
	})
	local can = player:GetAttribute("CanRebirth")
	local b = button({ Size = UDim2.new(1, -10, 0, 60), Text = can and "REBIRTH NOW" or "Build THE SIGMA SEWER to rebirth", BackgroundColor3 = can and Color3.fromRGB(200, 120, 255) or Color3.fromRGB(120, 120, 120), Parent = body })
	b.MouseButton1Click:Connect(function()
		if not player:GetAttribute("CanRebirth") then
			return
		end
		if b.Text ~= "Are you sure? Click again" then
			b.Text = "Are you sure? Click again"
			return
		end
		local res = request("Rebirth")
		if res.ok then
			panel.Visible = false
			current = nil
		elseif res.msg then
			toast(res.msg)
		end
	end)
end

builders.Settings = function()
	panelTitle.Text = "SETTINGS"
	clearBody()
	local s = settings()
	local function toggle(text, key)
		local b = button({ Size = UDim2.new(1, -10, 0, 56), Parent = body })
		local function paint()
			b.Text = text .. ": " .. (s[key] and "OFF" or "ON")
			b.BackgroundColor3 = s[key] and Color3.fromRGB(150, 70, 70) or GREEN
		end
		paint()
		b.MouseButton1Click:Connect(function()
			s[key] = not s[key]
			paint()
			if key == "MuteMusic" then
				music.Volume = s[key] and 0 or 0.25
			end
			request("Settings", s)
		end)
	end
	toggle("Fart sounds", "MuteFarts")
	toggle("Music", "MuteMusic")
end

builders.Paint = function()
	panelTitle.Text = "PAINT YOUR WALLS"
	clearBody()
	local vip = false
	for _, k in decode("Passes", {}) do
		if k == "VIP" then
			vip = true
		end
	end
	if not vip then
		label({ Size = UDim2.new(1, -10, 0, 40), Text = "👑 Painting walls is a VIP perk!", TextColor3 = Color3.fromRGB(255, 220, 80), Parent = body })
		label({ Size = UDim2.new(1, -10, 0, 50), Text = "Get VIP Golden Throne to pick any of 12 colors for your walls and home, plus the VIP Lounge and +10% cash.", TextColor3 = CREAM, TextWrapped = true, Parent = body })
		local buy = button({ Size = UDim2.new(1, -10, 0, 56), Text = "👑 GET VIP  R$ " .. Config.Passes.VIP.Price, BackgroundColor3 = Color3.fromRGB(200, 150, 30), Parent = body })
		buy.MouseButton1Click:Connect(function()
			local res = request("BuyPass", "VIP")
			if not res.ok and res.msg then
				toast(res.msg)
			end
		end)
		return
	end
	label({ Size = UDim2.new(1, -10, 0, 40), Text = "👑 VIP: pick a color for your plot walls and home!", TextColor3 = CREAM, Parent = body })
	local grid = new("Frame", { Size = UDim2.new(1, -10, 0, 145), BackgroundTransparency = 1, Parent = body }, {
		new("UIGridLayout", { CellSize = UDim2.fromOffset(62, 62), CellPadding = UDim2.fromOffset(8, 8), HorizontalAlignment = Enum.HorizontalAlignment.Center }),
	})
	local chosen = player:GetAttribute("WallColor") or 0
	for i, c in Config.WallColors do
		local sw = new("TextButton", {
			Text = "", BackgroundColor3 = c.Color, AutoButtonColor = true, LayoutOrder = i, Parent = grid,
		}, { corner(12), new("UIStroke", { Thickness = i == chosen and 4 or 1.5, Color = i == chosen and Color3.new(1, 1, 1) or DARK }) })
		sw.MouseButton1Click:Connect(function()
			local res = request("WallColor", i)
			if res and res.ok then
				toast("Walls painted " .. c.Name .. "!")
				builders.Paint()
			elseif res and res.msg then
				toast(res.msg)
			end
		end)
	end
	local reset = button({ Size = UDim2.new(1, -10, 0, 50), Text = "Use theme color", BackgroundColor3 = Color3.fromRGB(120, 120, 120), Parent = body })
	reset.MouseButton1Click:Connect(function()
		local res = request("WallColor", 0)
		if res and res.ok then
			builders.Paint()
		end
	end)
	label({ Size = UDim2.new(1, -10, 0, 34), Text = "Tip: buy the Walls upgrade to see them!", TextColor3 = Color3.fromRGB(200, 200, 200), Parent = body })
end

local GOLD = Color3.fromRGB(255, 220, 80)
local function rarityColor(idx)
	local p = Config.Poops[idx]
	return p and Config.RarityColors[p.Rarity] or Color3.new(1, 1, 1)
end
local function now()
	return math.floor(workspace:GetServerTimeNow())
end
-- "5m", "2.5k", "1b" -> number
local function parseCash(t)
	t = (t or ""):lower():gsub("[%$,%s]", "")
	local n, suf = t:match("^([%d%.]+)(%a*)$")
	n = tonumber(n)
	if not n then
		return nil
	end
	local mult = ({ [""] = 1, k = 1e3, m = 1e6, b = 1e9, t = 1e12, qd = 1e15 })[suf]
	return mult and math.floor(n * mult) or nil
end
local function box(props)
	props.Font = FONT
	props.TextScaled = true
	props.TextColor3 = Color3.new(1, 1, 1)
	props.PlaceholderColor3 = Color3.fromRGB(180, 170, 150)
	props.BackgroundColor3 = Color3.fromRGB(30, 20, 10)
	props.ClearTextOnFocus = false
	props.Text = props.Text or ""
	return new("TextBox", props, { corner(8), stroke(GOLD, 1) })
end
local function bagList()
	local bag = decode("Bag", {})
	local out = {}
	for i = #Config.Poops, 1, -1 do
		if (bag[i] or 0) > 0 then
			table.insert(out, { Idx = i, Count = bag[i] })
		end
	end
	return out
end

builders.Workers = function()
	panelTitle.Text = "HIRE WORKERS"
	clearBody()
	local hired = {}
	for _, k in decode("Workers", {}) do
		hired[k] = true
	end
	label({ Size = UDim2.new(1, -10, 0, 26), Text = "Workers stand on your plot and help you forever.", TextColor3 = CREAM, Parent = body })
	for _, w in Config.Workers do
		local f = row(64)
		new("Frame", { Position = UDim2.fromOffset(8, 12), Size = UDim2.fromOffset(40, 40), BackgroundColor3 = w.Color, Parent = f }, { corner(20), stroke(DARK, 2) })
		label({ Position = UDim2.fromOffset(56, 4), Size = UDim2.new(1, -200, 0, 28), Text = w.Name, TextXAlignment = Enum.TextXAlignment.Left, Parent = f })
		label({ Position = UDim2.fromOffset(56, 32), Size = UDim2.new(1, -200, 0, 26), Text = w.Desc, TextColor3 = CREAM, TextXAlignment = Enum.TextXAlignment.Left, Parent = f })
		local b = button({ AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -10, 0.5, 0), Size = UDim2.fromOffset(130, 44), Parent = f })
		if hired[w.Id] then
			b.Text = "HIRED"
			b.BackgroundColor3 = Color3.fromRGB(120, 120, 120)
		else
			b.Text = Config.FormatCash(w.Price)
			b.MouseButton1Click:Connect(function()
				local res = request("Hire", w.Id)
				if not res.ok and res.msg then
					toast(res.msg)
				end
			end)
		end
	end
end

builders.Inventory = function()
	panelTitle.Text = "POOP INVENTORY"
	clearBody()
	local info = request("InvInfo")
	local items = bagList()
	local total = 0
	for _, it in items do
		total += it.Count
	end
	label({ Size = UDim2.new(1, -10, 0, 26), Text = string.format("%d / %d poops  •  Collection bonus +%.1f%% cash", total, Config.BagMax, (info.bonus or 0) * 100), TextColor3 = GOLD, Parent = body })
	label({ Size = UDim2.new(1, -10, 0, 22), Text = "Click a rare poop on your plot to keep it. Sell or auction it at the Auction House!", TextColor3 = CREAM, Parent = body })
	if #items == 0 then
		label({ Size = UDim2.new(1, -10, 0, 40), Text = "Empty! Golden poops and rarer can be kept.", TextColor3 = Color3.fromRGB(200, 200, 200), Parent = body })
	end
	for _, it in items do
		local p = Config.Poops[it.Idx]
		local f = row(56)
		label({ Position = UDim2.fromOffset(10, 4), Size = UDim2.new(1, -170, 0, 28), Text = p.Name .. "  x" .. it.Count, TextColor3 = rarityColor(it.Idx), TextXAlignment = Enum.TextXAlignment.Left, Parent = f })
		label({ Position = UDim2.fromOffset(10, 30), Size = UDim2.new(1, -170, 0, 22), Text = p.Rarity .. "  •  quick sell " .. Config.FormatCash(info.prices and info.prices[it.Idx] or 0), TextColor3 = CREAM, TextXAlignment = Enum.TextXAlignment.Left, Parent = f })
		local b = button({ AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -10, 0.5, 0), Size = UDim2.fromOffset(140, 40), Text = "QUICK SELL", BackgroundColor3 = Color3.fromRGB(220, 150, 40), Parent = f })
		b.MouseButton1Click:Connect(function()
			local res = request("InvSell", it.Idx)
			if res.msg then
				toast(res.msg)
			end
		end)
	end
end

-- Auction House panel (opened at the desks inside the Auction House)
local AuctionData = ReplicatedStorage:WaitForChild("AuctionData")
local function liveState()
	local ok, v = pcall(HttpService.JSONDecode, HttpService, AuctionData:WaitForChild("Live").Value)
	return ok and v or {}
end
local function marketState()
	local ok, v = pcall(HttpService.JSONDecode, HttpService, AuctionData:WaitForChild("Market").Value)
	return ok and v or {}
end
local liveLabels -- { title, info, bidBox }
local function updateLiveLabels()
	if not liveLabels or not liveLabels.title.Parent then
		return
	end
	local L = liveState()
	if L.Phase == "Live" and L.Idx then
		local p = Config.Poops[L.Idx]
		liveLabels.title.Text = "🔨 LIVE: " .. p.Rarity:upper() .. " " .. p.Name .. "  •  0:" .. string.format("%02d", math.max((L.EndsAt or 0) - now(), 0))
		liveLabels.title.TextColor3 = rarityColor(L.Idx)
		liveLabels.info.Text = "Seller: " .. (L.Seller or "?") .. "  •  " .. (L.High and ("Top bid " .. Config.FormatCash(L.High) .. " by " .. L.HighName) or ("Starts at " .. Config.FormatCash(L.Start or 0)))
		liveLabels.bidRow.Visible = true
		local min = L.High and (math.floor(L.High * 1.1) + 1) or L.Start or 0
		liveLabels.bidBox.PlaceholderText = "min " .. Config.FormatCash(min)
		liveLabels.min = min
	else
		local left = math.max((L.NextAt or now()) - now(), 0)
		liveLabels.title.Text = string.format("Next live auction in %d:%02d", left // 60, left % 60)
		liveLabels.title.TextColor3 = GOLD
		liveLabels.info.Text = (L.Winner and ("Last winner: " .. L.Winner .. " (" .. Config.FormatCash(L.WinAmount or 0) .. ")  •  ") or "") .. (L.Queue or 0) .. " player poop(s) waiting"
		liveLabels.bidRow.Visible = false
	end
end

builders.Auction = function()
	panelTitle.Text = "🔨 AUCTION HOUSE"
	clearBody()
	-- live auction
	local lf = row(132, Color3.fromRGB(70, 20, 60))
	local title = label({ Position = UDim2.fromOffset(10, 4), Size = UDim2.new(1, -20, 0, 32), Text = "", Parent = lf })
	local info = label({ Position = UDim2.fromOffset(10, 38), Size = UDim2.new(1, -20, 0, 24), Text = "", TextColor3 = CREAM, Parent = lf })
	local bidRow = new("Frame", { Position = UDim2.fromOffset(10, 70), Size = UDim2.new(1, -20, 0, 52), BackgroundTransparency = 1, Parent = lf })
	local bidBox = box({ Size = UDim2.new(0.45, 0, 1, -8), Position = UDim2.fromOffset(0, 4), PlaceholderText = "amount (e.g. 5m)", Parent = bidRow })
	local minBtn = button({ Position = UDim2.new(0.47, 0, 0, 4), Size = UDim2.new(0.25, 0, 1, -8), Text = "BID MIN", BackgroundColor3 = Color3.fromRGB(220, 150, 40), Parent = bidRow })
	local bidBtn = button({ Position = UDim2.new(0.74, 0, 0, 4), Size = UDim2.new(0.26, 0, 1, -8), Text = "BID", Parent = bidRow })
	liveLabels = { title = title, info = info, bidBox = bidBox, bidRow = bidRow }
	local function bid(amount)
		if not amount then
			toast("Type an amount like 250k or 5m")
			return
		end
		local res = request("Bid", amount)
		if res.msg then
			toast(res.msg)
		elseif res.ok then
			toast("Bid placed: " .. Config.FormatCash(amount), GOLD)
			bidBox.Text = ""
		end
	end
	minBtn.MouseButton1Click:Connect(function()
		bid(liveLabels.min)
	end)
	bidBtn.MouseButton1Click:Connect(function()
		bid(parseCash(bidBox.Text))
	end)
	updateLiveLabels()

	-- market
	label({ Size = UDim2.new(1, -10, 0, 26), Text = "POOPS FOR SALE (buy instantly)", TextColor3 = GOLD, Parent = body })
	local market = marketState()
	if #market == 0 then
		label({ Size = UDim2.new(1, -10, 0, 26), Text = "Nothing for sale yet. Be the first to list a poop!", TextColor3 = Color3.fromRGB(200, 200, 200), Parent = body })
	end
	for _, l in market do
		local p = Config.Poops[l.Idx]
		local f = row(52)
		label({ Position = UDim2.fromOffset(10, 2), Size = UDim2.new(1, -170, 0, 28), Text = p.Name, TextColor3 = rarityColor(l.Idx), TextXAlignment = Enum.TextXAlignment.Left, Parent = f })
		label({ Position = UDim2.fromOffset(10, 28), Size = UDim2.new(1, -170, 0, 20), Text = "by " .. l.SellerName, TextColor3 = CREAM, TextXAlignment = Enum.TextXAlignment.Left, Parent = f })
		local mine = l.SellerId == player.UserId
		local b = button({ AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -10, 0.5, 0), Size = UDim2.fromOffset(150, 40), Parent = f,
			Text = mine and "CANCEL" or ("BUY " .. Config.FormatCash(l.Price)), BackgroundColor3 = mine and Color3.fromRGB(200, 70, 70) or GREEN })
		b.MouseButton1Click:Connect(function()
			local res = request(mine and "MarketCancel" or "MarketBuy", l.Id)
			if res.msg then
				toast(res.msg)
			end
		end)
	end

	-- your poops
	label({ Size = UDim2.new(1, -10, 0, 26), Text = "YOUR POOPS: set a price, then SELL or AUCTION", TextColor3 = GOLD, Parent = body })
	local items = bagList()
	if #items == 0 then
		label({ Size = UDim2.new(1, -10, 0, 26), Text = "Your inventory is empty. Keep rare poops from your plot!", TextColor3 = Color3.fromRGB(200, 200, 200), Parent = body })
	end
	for _, it in items do
		local p = Config.Poops[it.Idx]
		local f = row(56)
		label({ Position = UDim2.fromOffset(10, 4), Size = UDim2.new(0.36, 0, 0, 26), Text = p.Name .. " x" .. it.Count, TextColor3 = rarityColor(it.Idx), TextXAlignment = Enum.TextXAlignment.Left, Parent = f })
		label({ Position = UDim2.fromOffset(10, 30), Size = UDim2.new(0.36, 0, 0, 20), Text = p.Rarity, TextColor3 = CREAM, TextXAlignment = Enum.TextXAlignment.Left, Parent = f })
		local pb = box({ Position = UDim2.new(0.38, 0, 0, 8), Size = UDim2.new(0.24, 0, 0, 40), PlaceholderText = "price", Parent = f })
		local sell = button({ Position = UDim2.new(0.64, 0, 0, 8), Size = UDim2.new(0.16, 0, 0, 40), Text = "SELL", Parent = f })
		local auc = button({ Position = UDim2.new(0.82, 0, 0, 8), Size = UDim2.new(0.16, 0, 0, 40), Text = "AUCTION", BackgroundColor3 = Color3.fromRGB(170, 70, 200), Parent = f })
		sell.MouseButton1Click:Connect(function()
			local price = parseCash(pb.Text)
			if not price then
				toast("Type a price like 500k or 2m")
				return
			end
			local res = request("MarketList", { Idx = it.Idx, Price = price })
			toast(res.msg or (res.ok and "Listed for " .. Config.FormatCash(price) or "Couldn't list it."), res.ok and GOLD or nil)
		end)
		auc.MouseButton1Click:Connect(function()
			local price = parseCash(pb.Text)
			if not price then
				toast("Type a starting bid like 500k")
				return
			end
			local res = request("Consign", { Idx = it.Idx, Start = price })
			toast(res.msg or "Couldn't enter the auction.", res.ok and GOLD or nil)
		end)
	end
	label({ Size = UDim2.new(1, -10, 0, 22), Text = "A " .. math.floor(Config.AuctionFee * 100) .. "% fee is taken from every sale. Live auctions run every 10 minutes.", TextColor3 = Color3.fromRGB(200, 200, 200), Parent = body })
end

local function open(name)
	if current == name and panel.Visible then
		panel.Visible = false
		current = nil
		return
	end
	current = name
	panel.Visible = true
	builders[name]()
end

-- side buttons
local side = new("Frame", {
	AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 10, 0.5, 0), Size = UDim2.fromOffset(110, 9 * 52),
	BackgroundTransparency = 1, Parent = gui,
}, { new("UIListLayout", { Padding = UDim.new(0, 6) }) })
local sideColors = {
	Shop = Color3.fromRGB(255, 180, 30), Index = Color3.fromRGB(90, 160, 255), Daily = Color3.fromRGB(70, 200, 90),
	Codes = Color3.fromRGB(230, 90, 200), Rebirth = Color3.fromRGB(170, 100, 255), Settings = Color3.fromRGB(140, 140, 140),
	Paint = Color3.fromRGB(255, 110, 80), Workers = Color3.fromRGB(60, 130, 230), Inventory = Color3.fromRGB(200, 150, 40),
}
local rebirthBtn
for _, name in { "Shop", "Workers", "Inventory", "Index", "Daily", "Codes", "Rebirth", "Paint", "Settings" } do
	local b = button({ Size = UDim2.fromOffset(110, 46), Text = name, BackgroundColor3 = sideColors[name], Parent = side })
	b.MouseButton1Click:Connect(function()
		open(name)
	end)
	if name == "Rebirth" then
		rebirthBtn = b
	end
end
-- pulse the rebirth button when it's ready
task.spawn(function()
	while true do
		if player:GetAttribute("CanRebirth") then
			rebirthBtn.Text = "REBIRTH!"
			TweenService:Create(rebirthBtn, TweenInfo.new(0.5), { Size = UDim2.fromOffset(118, 50) }):Play()
			task.wait(0.5)
			TweenService:Create(rebirthBtn, TweenInfo.new(0.5), { Size = UDim2.fromOffset(110, 46) }):Play()
			task.wait(0.5)
		else
			rebirthBtn.Text = "Rebirth"
			task.wait(1)
		end
	end
end)
-- refresh open panel when data changes
for _, attr in { "Index", "Passes", "CanRebirth", "Rebirths", "Workers", "Bag" } do
	player:GetAttributeChangedSignal(attr):Connect(function()
		if current and panel.Visible and current ~= "Daily" and current ~= "Codes" then
			builders[current]()
		end
	end)
end
player:GetAttributeChangedSignal("Rebirths"):Connect(function()
	music.PlaybackSpeed = 1 + math.min(player:GetAttribute("Rebirths") or 0, 20) * 0.025
end)

-- auction desks open the Auction House panel
game:GetService("ProximityPromptService").PromptTriggered:Connect(function(prompt)
	if prompt.Name == "AuctionPrompt" then
		current = nil
		open("Auction")
	end
end)
AuctionData:WaitForChild("Market").Changed:Connect(function()
	if current == "Auction" and panel.Visible then
		builders.Auction()
	end
end)
AuctionData:WaitForChild("Live").Changed:Connect(updateLiveLabels)

-- live auction banner
local auctionBanner = button({
	AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 142), Size = UDim2.fromOffset(520, 36),
	BackgroundColor3 = Color3.fromRGB(120, 40, 150), Text = "", Visible = false, Parent = gui,
})
auctionBanner.MouseButton1Click:Connect(function()
	toast("Follow the purple carpet from the middle to the Auction House!", GOLD)
end)
task.spawn(function()
	while true do
		local L = liveState()
		if L.Phase == "Live" and L.Idx then
			auctionBanner.Visible = true
			auctionBanner.Text = "🔨 LIVE AUCTION: " .. Config.Poops[L.Idx].Name .. "  0:" .. string.format("%02d", math.max((L.EndsAt or 0) - now(), 0))
				.. "  •  " .. (L.High and ("top " .. Config.FormatCash(L.High)) or ("from " .. Config.FormatCash(L.Start or 0)))
		elseif L.NextAt and L.NextAt - now() <= 60 and L.NextAt - now() > 0 then
			auctionBanner.Visible = true
			auctionBanner.Text = "🔨 Live auction starts in 0:" .. string.format("%02d", L.NextAt - now()) .. " at the Auction House!"
		else
			auctionBanner.Visible = false
		end
		updateLiveLabels()
		task.wait(1)
	end
end)

-- rare poop: sell now or keep?
local choiceFrame = new("Frame", {
	AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -110), Size = UDim2.fromOffset(440, 150),
	BackgroundColor3 = BROWN, Visible = false, Parent = gui,
}, { corner(16), stroke(GOLD, 3) })
local choiceTitle = label({ Position = UDim2.fromOffset(10, 6), Size = UDim2.new(1, -20, 0, 34), Text = "", Parent = choiceFrame })
local choiceInfo = label({ Position = UDim2.fromOffset(10, 40), Size = UDim2.new(1, -20, 0, 22), Text = "", TextColor3 = CREAM, Parent = choiceFrame })
local sellBtn = button({ Position = UDim2.fromOffset(14, 72), Size = UDim2.new(0.5, -21, 0, 64), Text = "", Parent = choiceFrame })
local keepBtn = button({ Position = UDim2.new(0.5, 7, 0, 72), Size = UDim2.new(0.5, -21, 0, 64), Text = "", BackgroundColor3 = Color3.fromRGB(220, 160, 30), Parent = choiceFrame })
local choiceQueue = {}
local showing
local function showNextChoice()
	showing = table.remove(choiceQueue, 1)
	if not showing then
		choiceFrame.Visible = false
		return
	end
	local c = showing
	choiceTitle.Text = "✨ " .. c.Rarity:upper() .. " " .. c.Name .. "!"
	choiceTitle.TextColor3 = Config.RarityColors[c.Rarity] or GOLD
	choiceInfo.Text = c.Full and "Your inventory is full! Sell it or free up space." or "Sell it now, or keep it to sell later at the Auction House."
	sellBtn.Text = "SELL NOW\n" .. Config.FormatCash(c.Sell)
	keepBtn.Text = c.Full and "FULL" or string.format("KEEP\n+%.1f%% cash", c.Bonus * 100)
	choiceFrame.Visible = true
	choiceFrame.Size = UDim2.fromOffset(380, 130)
	game:GetService("TweenService"):Create(choiceFrame, TweenInfo.new(0.25, Enum.EasingStyle.Back), { Size = UDim2.fromOffset(440, 150) }):Play()
	task.delay(28, function()
		if showing == c then
			showNextChoice()
		end
	end)
end
local function choose(keep)
	local c = showing
	if not c then
		return
	end
	local res = request("PoopChoice", { Id = c.Id, Keep = keep })
	if res.msg then
		toast(res.msg)
	elseif res.kept then
		toast(c.Name .. " added to your inventory!", GOLD)
	end
	showNextChoice()
end
sellBtn.MouseButton1Click:Connect(function()
	choose(false)
end)
keepBtn.MouseButton1Click:Connect(function()
	choose(true)
end)
Remotes:WaitForChild("PoopChoice").OnClientEvent:Connect(function(c)
	if showing and showing.Id == c.Id then
		return
	end
	for _, q in choiceQueue do
		if q.Id == c.Id then
			return
		end
	end
	table.insert(choiceQueue, c)
	if not showing then
		showNextChoice()
	end
end)

-- phones & tablets: landscape only, and shrink the whole HUD to fit small screens
local playerGui = player:WaitForChild("PlayerGui")
playerGui.ScreenOrientation = Enum.ScreenOrientation.LandscapeSensor
local uiScale = new("UIScale", { Parent = gui })
local function fitScreen()
	local vp = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(1280, 720)
	-- the HUD was laid out for about 1280x720; scale down on smaller screens
	uiScale.Scale = math.clamp(math.min(vp.X / 1280, vp.Y / 720), 0.55, 1)
end
fitScreen()
workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(fitScreen)
workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
	fitScreen()
	workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(fitScreen)
end)

gui.Parent = playerGui

-- Obby run timer (shown while you're doing the Poop Obby)
do
	local timerLabel = Instance.new("TextLabel")
	timerLabel.Name = "ObbyTimer"
	timerLabel.AnchorPoint = Vector2.new(0.5, 0)
	timerLabel.Position = UDim2.new(0.5, 0, 0, 210)
	timerLabel.Size = UDim2.fromOffset(220, 46)
	timerLabel.BackgroundColor3 = Color3.fromRGB(40, 90, 50)
	timerLabel.BackgroundTransparency = 0.15
	timerLabel.Font = Enum.Font.FredokaOne
	timerLabel.TextScaled = true
	timerLabel.TextColor3 = Color3.new(1, 1, 1)
	timerLabel.TextStrokeTransparency = 0.4
	timerLabel.Visible = false
	Instance.new("UICorner", timerLabel).CornerRadius = UDim.new(0, 12)
	timerLabel.Parent = gui
	game:GetService("RunService").Heartbeat:Connect(function()
		local start = player:GetAttribute("ObbyStart")
		if start then
			local sec = math.max(0, workspace:GetServerTimeNow() - start)
			timerLabel.Text = string.format("⏱️ %d:%04.1f", sec // 60, sec % 60)
			timerLabel.Visible = true
		else
			timerLabel.Visible = false
		end
	end)
end

-- VIP sign editor (opened from the gold kiosk under your plot's billboard)
do
	local PINK, BLUE, NAVY = Color3.fromRGB(255, 190, 220), Color3.fromRGB(170, 215, 255), Color3.fromRGB(45, 40, 90)
	local box = new("Frame", {
		Name = "SignEditor", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(440, 230), BackgroundColor3 = Color3.new(1, 1, 1), Visible = false, ZIndex = 50, Parent = gui,
	}, { corner(18), stroke(Color3.fromRGB(255, 200, 40), 4), new("UIGradient", { Color = ColorSequence.new(PINK, BLUE), Rotation = 90 }) })
	new("TextLabel", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 10), Size = UDim2.new(1, 0, 0, 40), Font = Enum.Font.FredokaOne,
		TextScaled = true, TextColor3 = Color3.new(1, 1, 1), TextStrokeColor3 = NAVY, TextStrokeTransparency = 0, ZIndex = 51,
		Text = "👑 EDIT YOUR PLOT SIGN", Parent = box,
	})
	local input = new("TextBox", {
		Position = UDim2.fromOffset(24, 62), Size = UDim2.new(1, -48, 0, 50), BackgroundColor3 = Color3.new(1, 1, 1),
		Font = Enum.Font.FredokaOne, TextSize = 26, TextColor3 = NAVY, PlaceholderText = "Type your sign (max 24)", ClearTextOnFocus = false,
		Text = "", ZIndex = 51, Parent = box,
	}, { corner(12), stroke(NAVY, 2) })
	local status = new("TextLabel", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(24, 116), Size = UDim2.new(1, -48, 0, 26), Font = Enum.Font.FredokaOne,
		TextScaled = true, TextColor3 = NAVY, Text = "Leave empty to show your name.", ZIndex = 51, Parent = box,
	})
	local function btn(text, x, color)
		return new("TextButton", {
			Position = UDim2.new(x, 0, 1, -70), Size = UDim2.new(0.28, 0, 0, 50), BackgroundColor3 = color, Font = Enum.Font.FredokaOne,
			TextScaled = true, TextColor3 = Color3.new(1, 1, 1), TextStrokeTransparency = 0.3, Text = text, ZIndex = 51, Parent = box,
		}, { corner(12), stroke(NAVY, 2) })
	end
	local save = btn("SAVE", 0.05, Color3.fromRGB(80, 200, 110))
	local reset = btn("RESET", 0.36, Color3.fromRGB(150, 150, 220))
	local close = btn("CLOSE", 0.67, Color3.fromRGB(240, 110, 130))
	input:GetPropertyChangedSignal("Text"):Connect(function()
		if utf8.len(input.Text) and utf8.len(input.Text) > 24 then
			input.Text = input.Text:sub(1, utf8.offset(input.Text, 25) - 1)
		end
	end)
	local function send(text)
		status.Text = "Checking..."
		local res = request("SetSign", text)
		status.Text = res.msg or (res.ok and "Saved!" or "Couldn't save.")
		if res.ok then
			input.Text = res.text or ""
			task.delay(1.2, function()
				box.Visible = false
			end)
		end
	end
	save.Activated:Connect(function()
		send(input.Text)
	end)
	reset.Activated:Connect(function()
		send("")
	end)
	close.Activated:Connect(function()
		box.Visible = false
	end)
	Remotes:WaitForChild("OpenSignEdit").OnClientEvent:Connect(function(current)
		input.Text = current or ""
		status.Text = "Leave empty to show your name."
		box.Visible = true
	end)
end

-- "+ BUY CASH" button next to the cash bar: opens the Shop at the cash packs
do
	local buyCash = button({
		AnchorPoint = Vector2.new(0, 0), Position = UDim2.new(1, 8, 0, 6), Size = UDim2.fromOffset(64, 40),
		Text = "+$", BackgroundColor3 = Color3.fromRGB(80, 200, 110), Parent = top,
	})
	buyCash.MouseButton1Click:Connect(function()
		open("Shop")
		task.defer(function()
			-- scroll down to the cash packs
			for _, d in body:GetChildren() do
				if d:IsA("TextLabel") and d.Text == "BOOSTS & PACKS" and body:IsA("ScrollingFrame") then
					body.CanvasPosition = Vector2.new(0, math.max(0, d.AbsolutePosition.Y - body.AbsolutePosition.Y + body.CanvasPosition.Y - 6))
				end
			end
		end)
	end)
end
