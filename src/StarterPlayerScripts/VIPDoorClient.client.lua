-- Lets VIP pass owners walk through the VIP Lounge door (collision is changed only on this client).
-- The server also checks the lounge and sends anyone without VIP back outside.
local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local player = Players.LocalPlayer
local lounge = workspace:WaitForChild("VIPLounge")
local door = lounge:WaitForChild("VIPDoor")

local function hasVip()
	local ok, list = pcall(HttpService.JSONDecode, HttpService, player:GetAttribute("Passes") or "[]")
	if ok and type(list) == "table" then
		for _, key in list do
			if key == "VIP" then
				return true
			end
		end
	end
	return false
end

local function refresh()
	local vip = hasVip()
	door.CanCollide = not vip
	door.Transparency = vip and 0.6 or 0.2
	for _, gui in door:GetChildren() do
		if gui:IsA("SurfaceGui") then
			gui.TextLabel.Text = vip and "WELCOME VIP" or "VIP ONLY"
		end
	end
end

player:GetAttributeChangedSignal("Passes"):Connect(refresh)
refresh()
