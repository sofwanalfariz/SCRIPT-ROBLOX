-- AutoColor for Paint Pop! / ColorMatching (Solo, Winter, Daily, Duels, 60s Rush)
-- Requires: ReplicatedStorage.PaintLibrary + PlayerGui.ColorMatching

local env = (getgenv and getgenv()) or _G
if env._AutoColorCleanup then
	pcall(env._AutoColorCleanup)
end

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local VirtualInputManager = game:GetService("VirtualInputManager")

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
local PaintLibrary = require(ReplicatedStorage:WaitForChild("PaintLibrary"))

local ColorMatchingGui = PlayerGui:WaitForChild("ColorMatching")
local RootFrame = ColorMatchingGui:WaitForChild("Frame")
local Pigment1 = RootFrame:FindFirstChild("Pigment1", true)
local tWait = os.clock()
while not Pigment1 and (os.clock() - tWait) < 15 do
	task.wait(0.1)
	Pigment1 = RootFrame:FindFirstChild("Pigment1", true)
end
if not Pigment1 then
	warn("[AutoColor] Pigment1 not found")
	return
end
local Root = Pigment1.Parent

-- Locate existing game UI references cleanly
local Pigments = {}
for i = 1, 9 do
	Pigments[i] = Root:FindFirstChild("Pigment" .. i)
end

local PaintSurface = Root:FindFirstChild("PaintSurface", true)
local BtnClear = Root:FindFirstChild("Clear", true)
local BtnDone = Root:FindFirstChild("✓   Done!", true)
local BtnRush = Root:FindFirstChild("60s Rush", true)
local BtnNext = Root:FindFirstChild("Next   ▶", true)
local BtnPlayAgain = Root:FindFirstChild("Play again", true)
local ExactRecipe = Root:FindFirstChild("ExactRecipe", true)

local ResultScreen = BtnNext and BtnNext.Parent
local Controls = BtnDone and BtnDone.Parent
local Banner = BtnRush and BtnRush.Parent
local RushFinish = BtnPlayAgain and BtnPlayAgain.Parent and BtnPlayAgain.Parent.Parent

local MakeLabel
for _, d in ipairs(Root:GetDescendants()) do
	if d:IsA("TextLabel") and d.Text == "MAKE THIS COLOR" then
		MakeLabel = d
		break
	end
end
local HeadCard = MakeLabel and MakeLabel.Parent
local TargetNameLabel, TargetHexLabel
if HeadCard then
	for _, c in ipairs(HeadCard:GetChildren()) do
		if c:IsA("TextLabel") then
			if c.Position.Y.Offset == 23 then
				TargetNameLabel = c
			elseif c.Position.Y.Offset == 50 then
				TargetHexLabel = c
			end
		end
	end
end

local TipLabel
for _, d in ipairs(Root:GetDescendants()) do
	if d:IsA("TextLabel") and d.Text == "COLORS MASTERED" and d.Parent then
		for _, c in ipairs(d.Parent:GetChildren()) do
			if c:IsA("TextLabel") and c.TextWrapped then
				TipLabel = c
				break
			end
		end
		break
	end
end

-- Precompute palette signatures for instant O(1)-style 60s Rush palette detection
-- renderPigment at (40, 56): v300=0, v301=18/34, s=0 (< 1e-13)
local RENDER_F = 1 - (18 / 34) * 0.39 - ((18 / 34) ^ 5) * 0.36 + math.sin(math.pi / 2 + (18 / 34) * 12) * 0.12
local TARGET_COUNT = #PaintLibrary.targets

local PaletteCache = {} -- [id] = { s = {Vector3...}, q = {r1,g1,b1,...} }
local HexToIds = {}     -- ["RRGGBB"] = { id1, ... }

local function hexToRgb(hex)
	local c = Color3.fromHex(hex)
	return c.R * 255, c.G * 255, c.B * 255
end

local function indexPalette(id)
	local pal = PaintLibrary.palette(id)
	if not pal then return end
	local sVecs = table.create(9)
	local qBytes = table.create(21)
	for i = 1, 9 do
		local r, g, b = hexToRgb(pal[i])
		sVecs[i] = Vector3.new(math.sqrt(r), math.sqrt(g), math.sqrt(b))
		if i <= 7 then
			local base = (i - 1) * 3
			qBytes[base + 1] = math.floor(math.clamp((r / 255) * 235 * RENDER_F, 0, 255))
			qBytes[base + 2] = math.floor(math.clamp((g / 255) * 235 * RENDER_F, 0, 255))
			qBytes[base + 3] = math.floor(math.clamp((b / 255) * 235 * RENDER_F, 0, 255))
		end
	end
	PaletteCache[id] = { s = sVecs, q = qBytes, hexes = pal }
end

for id = 1, TARGET_COUNT do
	indexPalette(id)
	local tHex = PaintLibrary.targets[id][2]
	local list = HexToIds[tHex]
	if not list then
		list = {}
		HexToIds[tHex] = list
	end
	list[#list + 1] = id
end

for id, entry in pairs(PaintLibrary.winter) do
	indexPalette(id)
	local tHex = entry[2]
	local list = HexToIds[tHex]
	if not list then
		list = {}
		HexToIds[tHex] = list
	end
	list[#list + 1] = id
end

-- Identify active paletteId from Pigment1..7 EditableImage (works for ALL modes including 60s Rush)
local function detectPaletteFromPixels()
	local obs = table.create(21)
	for i = 1, 7 do
		local pig = Pigments[i]
		local img = pig and pig:FindFirstChildOfClass("ImageLabel")
		local ei = img and img.ImageContent and img.ImageContent.Object
		if not ei then return nil end
		local ok, buf = pcall(function()
			return ei:ReadPixelsBuffer(Vector2.new(40, 56), Vector2.new(1, 1))
		end)
		if not ok or not buf then return nil end
		local base = (i - 1) * 3
		obs[base + 1] = buffer.readu8(buf, 0)
		obs[base + 2] = buffer.readu8(buf, 1)
		obs[base + 3] = buffer.readu8(buf, 2)
	end

	local bestId, bestErr = 1, 1e9
	for id = 1, TARGET_COUNT do
		local q = PaletteCache[id].q
		local err = 0
		for k = 1, 21 do
			err = err + math.abs(obs[k] - q[k])
			if err >= bestErr then break end
		end
		if err < bestErr then
			bestErr = err
			bestId = id
			if err == 0 then return bestId end
		end
	end
	return bestErr <= 14 and bestId or nil
end

local function detectPaletteId(targetName, targetHex)
	-- Fast check: non-Rush targets have fixed names & hexes
	local isRush = BtnRush and BtnRush:FindFirstChildOfClass("TextLabel") and BtnRush:FindFirstChildOfClass("TextLabel").Text == "End rush"
	if not isRush then
		local ids = HexToIds[targetHex]
		if ids then
			if #ids == 1 then return ids[1] end
			local cleanName = targetName:gsub("^❄%s+", "")
			for _, id in ipairs(ids) do
				local info = PaintLibrary.targets[id] or PaintLibrary.winter[id]
				if info and info[1] == cleanName then
					return id
				end
			end
			return ids[1]
		end
	end

	local pixId = detectPaletteFromPixels()
	if pixId then return pixId end

	-- Fallback: getgc RushChallenge run table if ReadPixelsBuffer unavailable
	if getgc then
		for _, v in ipairs(getgc(true)) do
			if type(v) == "table" and rawget(v, "shade") == targetHex and type(rawget(v, "id")) == "number" then
				return v.id
			end
		end
	end
	return nil
end

-- Optimal solver: 1-4 pigment barycentric projection in sqrt(RGB) + integer iterative deepening
local SolveCache = {}

local function solveColor(targetHex, paletteId, maxDrops)
	maxDrops = maxDrops or 25
	local cacheKey = paletteId .. ":" .. targetHex
	if SolveCache[cacheKey] then
		return SolveCache[cacheKey]
	end

	local entry = PaletteCache[paletteId]
	if not entry then
		indexPalette(paletteId)
		entry = PaletteCache[paletteId]
	end
	local s = entry.s

	local tr, tg, tb = hexToRgb(targetHex)
	local ts = Vector3.new(math.sqrt(tr), math.sqrt(tg), math.sqrt(tb))

	local function wdist2(rgb)
		local dx = rgb.X - tr
		local dy = rgb.Y - tg
		local dz = rgb.Z - tb
		return 0.3 * dx * dx + 0.52 * dy * dy + 0.18 * dz * dz
	end

	local cands = {}
	local function pushCand(idxs, ws)
		local sum = 0
		local pos = table.create(#ws)
		for m = 1, #ws do
			local w = ws[m] > 0 and ws[m] or 0
			pos[m] = w
			sum = sum + w
		end
		if sum <= 1e-9 then return end
		local mixS = Vector3.new(0, 0, 0)
		for m = 1, #ws do
			pos[m] = pos[m] / sum
			mixS = mixS + s[idxs[m]] * pos[m]
		end
		cands[#cands + 1] = { err = wdist2(mixS * mixS), idxs = idxs, ws = pos }
	end

	-- 1 pigment
	for i = 1, 9 do
		pushCand({ i }, { 1 })
	end

	-- 2 pigments
	for i = 1, 8 do
		local si = s[i]
		for j = i + 1, 9 do
			local d = s[j] - si
			local denom = d:Dot(d)
			if denom > 1e-9 then
				local u = (ts - si):Dot(d) / denom
				if u >= -0.05 and u <= 1.05 then
					pushCand({ i, j }, { 1 - u, u })
				end
			end
		end
	end

	-- 3 pigments
	for i = 1, 7 do
		local si = s[i]
		for j = i + 1, 8 do
			local a = s[j] - si
			local a11 = a:Dot(a)
			for k = j + 1, 9 do
				local b = s[k] - si
				local a12 = a:Dot(b)
				local a22 = b:Dot(b)
				local det = a11 * a22 - a12 * a12
				if math.abs(det) > 1e-9 then
					local r = ts - si
					local b1 = a:Dot(r)
					local b2 = b:Dot(r)
					local u = (b1 * a22 - b2 * a12) / det
					local v = (a11 * b2 - a12 * b1) / det
					local w0 = 1 - u - v
					if math.min(w0, u, v) >= -0.05 then
						pushCand({ i, j, k }, { w0, u, v })
					end
				end
			end
		end
	end

	-- 4 pigments
	for i = 1, 6 do
		local si = s[i]
		for j = i + 1, 7 do
			local a = s[j] - si
			for k = j + 1, 8 do
				local b = s[k] - si
				local bxc = nil
				for l = k + 1, 9 do
					local c = s[l] - si
					bxc = b:Cross(c)
					local det = a:Dot(bxc)
					if math.abs(det) > 1e-9 then
						local r = ts - si
						local u = r:Dot(bxc) / det
						local v = a:Dot(r:Cross(c)) / det
						local q = a:Dot(b:Cross(r)) / det
						local w0 = 1 - u - v - q
						if math.min(w0, u, v, q) >= -0.05 then
							pushCand({ i, j, k, l }, { w0, u, v, q })
						end
					end
				end
			end
		end
	end

	table.sort(cands, function(x, y) return x.err < y.err end)
	local topCount = math.min(30, #cands)

	local bestDrops, bestGrade, bestTot = nil, -1, 0
	for tot = 1, maxDrops do
		for c = 1, topCount do
			local cand = cands[c]
			local idxs, ws = cand.idxs, cand.ws
			local d = table.create(9, 0)
			local rem = tot
			local frac = table.create(#idxs)
			for m = 1, #idxs do
				local exact = ws[m] * tot
				local fl = math.floor(exact)
				d[idxs[m]] = fl
				rem = rem - fl
				frac[m] = { r = exact - fl, idx = idxs[m] }
			end
			if rem > 0 then
				table.sort(frac, function(x, y) return x.r > y.r end)
				for m = 1, rem do
					d[frac[m].idx] = d[frac[m].idx] + 1
				end
			end

			local g = PaintLibrary.grade(PaintLibrary.mix(d, paletteId), targetHex)
			if g > bestGrade then
				bestGrade = g
				bestDrops = d
				bestTot = tot
			end
			if g == 100 then
				local res = { drops = d, total = tot, grade = 100 }
				SolveCache[cacheKey] = res
				return res
			end
		end
	end

	local res = { drops = bestDrops or table.create(9, 0), total = bestTot, grade = bestGrade }
	SolveCache[cacheKey] = res
	return res
end

-- Input helpers (firesignal -> getconnections -> VirtualInputManager)
local yCalib = 0
local calibrated = false

local function toScreenPos(guiObj, nx, ny)
	local p, s = guiObj.AbsolutePosition, guiObj.AbsoluteSize
	return p.X + s.X * nx, p.Y + s.Y * ny + yCalib
end

local function calibrateIfNeeded()
	if calibrated or not PaintSurface then return end
	local p, s = PaintSurface.AbsolutePosition, PaintSurface.AbsoluteSize
	local rawX = p.X + s.X * (205 / 540)
	local rawY = p.Y + s.Y * (123 / 348)
	local conn
	conn = PaintSurface.InputBegan:Once(function(inp)
		yCalib = rawY - inp.Position.Y
		calibrated = true
	end)
	VirtualInputManager:SendMouseMoveEvent(rawX, rawY, game)
	VirtualInputManager:SendMouseButtonEvent(rawX, rawY, 0, true, game, 0)
	VirtualInputManager:SendMouseButtonEvent(rawX, rawY, 0, false, game, 0)
	task.wait()
	if conn.Connected then conn:Disconnect() end
end

local function fireBtn(btn)
	if not btn or not btn.Visible then return false end
	if firesignal then
		firesignal(btn.Activated)
		return true
	end
	if getconnections then
		local conns = getconnections(btn.Activated)
		if #conns > 0 then
			for _, c in ipairs(conns) do
				c:Fire()
			end
			return true
		end
	end
	calibrateIfNeeded()
	local x, y = toScreenPos(btn, 0.5, 0.5)
	VirtualInputManager:SendMouseButtonEvent(x, y, 0, true, game, 0)
	VirtualInputManager:SendMouseButtonEvent(x, y, 0, false, game, 0)
	return true
end

local function readCurrentDrops()
	local cur = table.create(9, 0)
	local dirty = false
	for i = 1, 9 do
		local pig = Pigments[i]
		local badge = pig and pig:FindFirstChildOfClass("Frame")
		local lbl = badge and badge:FindFirstChildOfClass("TextLabel")
		if badge and badge.Visible and lbl then
			if lbl.Text:find("<") then
				dirty = true
			else
				local n = tonumber(lbl.Text:match("[%d%.]+"))
				if not n or n % 1 ~= 0 then
					dirty = true
				else
					cur[i] = n
				end
			end
		end
	end
	return cur, dirty
end

local function isDuelBlocked()
	local ds = PlayerGui:FindFirstChild("DuelStage")
	if not ds or not ds.Enabled then return false end
	for _, c in ipairs(ds:GetChildren()) do
		if c:IsA("GuiObject") and c.Visible and c.AbsoluteSize.Y > 120 then
			return true
		end
	end
	return false
end

local function isRoundReady()
	if not (HeadCard and HeadCard.Visible and Controls and Controls.Visible) then return false end
	if Banner and not Banner.Visible then return false end
	if ExactRecipe and ExactRecipe.Visible then return false end
	if RushFinish and RushFinish.Visible then return false end
	if isDuelBlocked() then return false end
	return true
end

local function stirPaint(aliveCheck)
	if not PaintSurface then return end
	calibrateIfNeeded()

	local sx, sy = toScreenPos(PaintSurface, 205 / 540, 123 / 348)
	VirtualInputManager:SendMouseMoveEvent(sx, sy, game)
	RunService.RenderStepped:Wait()
	VirtualInputManager:SendMouseButtonEvent(sx, sy, 0, true, game, 0)

	local angle = 0
	local t0 = os.clock()
	while aliveCheck() and TipLabel and TipLabel.Text == "Drag through the paint" and (os.clock() - t0) < 2.2 do
		angle = angle + 0.85
		local vx = 205 + math.cos(angle) * 24
		local vy = 123 + math.sin(angle) * 24
		sx, sy = toScreenPos(PaintSurface, vx / 540, vy / 348)
		VirtualInputManager:SendMouseMoveEvent(sx, sy, game)
		RunService.RenderStepped:Wait()
	end

	VirtualInputManager:SendMouseButtonEvent(sx, sy, 0, false, game, 0)
	RunService.RenderStepped:Wait()
end

-- State & GUI
local State = {
	autoLoop = false,
	autoNext = false,
	busy = false,
	running = true,
	lastSolvedKey = nil,
}

local function formatRecipe(drops)
	local parts = {}
	for i = 1, 9 do
		if drops[i] > 0 then
			parts[#parts + 1] = "P" .. i .. "×" .. drops[i]
		end
	end
	return table.concat(parts, "  ")
end

-- Build compact floating GUI
local GuiParent = (gethui and gethui()) or game:GetService("CoreGui") or PlayerGui
local Screen = Instance.new("ScreenGui")
Screen.Name = "AutoColorGUI"
Screen.ResetOnSpawn = false
Screen.DisplayOrder = 100
if not pcall(function() Screen.Parent = GuiParent end) then
	Screen.Parent = PlayerGui
end

local Panel = Instance.new("Frame")
Panel.Size = UDim2.fromOffset(236, 194)
Panel.Position = UDim2.new(1, -252, 0, 16)
Panel.BackgroundColor3 = Color3.fromRGB(24, 23, 29)
Panel.BorderSizePixel = 0
Panel.Active = true
Panel.Parent = Screen
Instance.new("UICorner", Panel).CornerRadius = UDim.new(0, 12)
local Stroke = Instance.new("UIStroke", Panel)
Stroke.Color = Color3.fromRGB(64, 60, 78)
Stroke.Thickness = 1

local TopBar = Instance.new("Frame")
TopBar.Size = UDim2.new(1, 0, 0, 30)
TopBar.BackgroundColor3 = Color3.fromRGB(34, 32, 42)
TopBar.BorderSizePixel = 0
TopBar.Parent = Panel
Instance.new("UICorner", TopBar).CornerRadius = UDim.new(0, 12)

local Title = Instance.new("TextLabel")
Title.Size = UDim2.new(1, -56, 1, 0)
Title.Position = UDim2.fromOffset(10, 0)
Title.BackgroundTransparency = 1
Title.Font = Enum.Font.GothamBold
Title.Text = "Auto Color"
Title.TextColor3 = Color3.fromRGB(245, 244, 250)
Title.TextSize = 13
Title.TextXAlignment = Enum.TextXAlignment.Left
Title.Parent = TopBar

local function makeTopBtn(txt, xOff, col)
	local b = Instance.new("TextButton")
	b.Size = UDim2.fromOffset(22, 22)
	b.Position = UDim2.new(1, xOff, 0, 4)
	b.BackgroundColor3 = col
	b.Font = Enum.Font.GothamBold
	b.Text = txt
	b.TextColor3 = Color3.fromRGB(240, 240, 245)
	b.TextSize = 12
	b.Parent = TopBar
	Instance.new("UICorner", b).CornerRadius = UDim.new(0, 6)
	return b
end

local MinBtn = makeTopBtn("-", -50, Color3.fromRGB(55, 52, 68))
local CloseBtn = makeTopBtn("×", -25, Color3.fromRGB(165, 55, 68))

local Body = Instance.new("Frame")
Body.Size = UDim2.new(1, -16, 1, -38)
Body.Position = UDim2.fromOffset(8, 34)
Body.BackgroundTransparency = 1
Body.Parent = Panel

local InfoLabel = Instance.new("TextLabel")
InfoLabel.Size = UDim2.new(1, 0, 0, 34)
InfoLabel.BackgroundColor3 = Color3.fromRGB(32, 30, 39)
InfoLabel.Font = Enum.Font.GothamMedium
InfoLabel.Text = "Waiting for round..."
InfoLabel.TextColor3 = Color3.fromRGB(215, 212, 228)
InfoLabel.TextSize = 11
InfoLabel.TextWrapped = true
InfoLabel.Parent = Body
Instance.new("UICorner", InfoLabel).CornerRadius = UDim.new(0, 8)

local RecipeLabel = Instance.new("TextLabel")
RecipeLabel.Size = UDim2.new(1, 0, 0, 28)
RecipeLabel.Position = UDim2.fromOffset(0, 38)
RecipeLabel.BackgroundTransparency = 1
RecipeLabel.Font = Enum.Font.GothamBold
RecipeLabel.Text = "-"
RecipeLabel.TextColor3 = Color3.fromRGB(130, 235, 175)
RecipeLabel.TextSize = 11
RecipeLabel.TextWrapped = true
RecipeLabel.Parent = Body

local function makeActionBtn(txt, x, y, w, h, bg)
	local b = Instance.new("TextButton")
	b.Size = UDim2.fromOffset(w, h)
	b.Position = UDim2.fromOffset(x, y)
	b.BackgroundColor3 = bg
	b.Font = Enum.Font.GothamBold
	b.Text = txt
	b.TextColor3 = Color3.fromRGB(255, 255, 255)
	b.TextSize = 12
	b.Parent = Body
	Instance.new("UICorner", b).CornerRadius = UDim.new(0, 8)
	return b
end

local SolveBtn = makeActionBtn("Solve Now", 0, 72, 108, 34, Color3.fromRGB(72, 118, 225))
local RushBtn = makeActionBtn("60s Rush", 112, 72, 108, 34, Color3.fromRGB(122, 78, 225))
local LoopBtn = makeActionBtn("Auto Loop: OFF", 0, 112, 108, 34, Color3.fromRGB(58, 56, 70))
local NextBtn = makeActionBtn("Auto Next: OFF", 112, 112, 108, 34, Color3.fromRGB(58, 56, 70))

-- Dragging support
local Conns = {}
local dragging, dragStart, startPos
Conns[#Conns + 1] = TopBar.InputBegan:Connect(function(inp)
	if inp.UserInputType == Enum.UserInputType.MouseButton1 or inp.UserInputType == Enum.UserInputType.Touch then
		dragging = true
		dragStart = inp.Position
		startPos = Panel.Position
	end
end)
Conns[#Conns + 1] = UserInputService.InputChanged:Connect(function(inp)
	if dragging and (inp.UserInputType == Enum.UserInputType.MouseMovement or inp.UserInputType == Enum.UserInputType.Touch) then
		local delta = inp.Position - dragStart
		Panel.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
	end
end)
Conns[#Conns + 1] = UserInputService.InputEnded:Connect(function(inp)
	if inp.UserInputType == Enum.UserInputType.MouseButton1 or inp.UserInputType == Enum.UserInputType.Touch then
		dragging = false
	end
end)

local minimized = false
Conns[#Conns + 1] = MinBtn.Activated:Connect(function()
	minimized = not minimized
	Body.Visible = not minimized
	Panel.Size = minimized and UDim2.fromOffset(236, 30) or UDim2.fromOffset(236, 194)
	MinBtn.Text = minimized and "+" or "-"
end)

local function cleanup()
	State.running = false
	State.autoLoop = false
	State.autoNext = false
	for _, c in ipairs(Conns) do
		pcall(function() c:Disconnect() end)
	end
	if Screen then Screen:Destroy() end
	env._AutoColorCleanup = nil
end
env._AutoColorCleanup = cleanup
Conns[#Conns + 1] = CloseBtn.Activated:Connect(cleanup)

-- Solve current active round
local function executeSolve()
	if State.busy or not isRoundReady() then return false end
	if not (TargetNameLabel and TargetHexLabel) then return false end

	local hexRaw = TargetHexLabel.Text:match("#([0-9A-Fa-f]+)")
	if not hexRaw or #hexRaw ~= 6 then return false end
	local hex = hexRaw:upper()
	local title = TargetNameLabel.Text

	local palId = detectPaletteId(title, hex)
	if not palId then
		InfoLabel.Text = "Palette detect failed for #" .. hex
		return false
	end

	local sol = solveColor(hex, palId, 25)
	if not sol or sol.total == 0 then return false end

	InfoLabel.Text = string.format("%s (#%s)  •  %.1f%%", title, hex, sol.grade)
	RecipeLabel.Text = formatRecipe(sol.drops) .. string.format("  (%d)", sol.total)

	State.busy = true
	local ok, err = pcall(function()
		local cur, dirty = readCurrentDrops()
		local needClear = dirty
		if not needClear then
			for i = 1, 9 do
				if cur[i] > sol.drops[i] then
					needClear = true
					break
				end
			end
		end

		if needClear and BtnClear then
			fireBtn(BtnClear)
			task.wait()
			cur = table.create(9, 0)
		end

		for i = 1, 9 do
			local add = sol.drops[i] - cur[i]
			if add > 0 and Pigments[i] then
				for _ = 1, add do
					if not isRoundReady() or not State.running then return end
					fireBtn(Pigments[i])
				end
			end
		end

		RunService.RenderStepped:Wait()
		stirPaint(function()
			return State.running and isRoundReady()
		end)

		if State.running and isRoundReady() and BtnDone then
			fireBtn(BtnDone)
			if TipLabel and TipLabel.Text == "Stir it around!" then
				stirPaint(function()
					return State.running and isRoundReady()
				end)
				if State.running and isRoundReady() then
					fireBtn(BtnDone)
				end
			end
		end
	end)
	State.busy = false

	if not ok then
		warn("[AutoColor] Solve error:", err)
		return false
	end
	return true
end

Conns[#Conns + 1] = SolveBtn.Activated:Connect(function()
	task.spawn(executeSolve)
end)

Conns[#Conns + 1] = RushBtn.Activated:Connect(function()
	if BtnRush then fireBtn(BtnRush) end
end)

Conns[#Conns + 1] = LoopBtn.Activated:Connect(function()
	State.autoLoop = not State.autoLoop
	LoopBtn.Text = State.autoLoop and "Auto Loop: ON" or "Auto Loop: OFF"
	LoopBtn.BackgroundColor3 = State.autoLoop and Color3.fromRGB(32, 165, 108) or Color3.fromRGB(58, 56, 70)
	State.lastSolvedKey = nil
end)

Conns[#Conns + 1] = NextBtn.Activated:Connect(function()
	State.autoNext = not State.autoNext
	NextBtn.Text = State.autoNext and "Auto Next: ON" or "Auto Next: OFF"
	NextBtn.BackgroundColor3 = State.autoNext and Color3.fromRGB(32, 165, 108) or Color3.fromRGB(58, 56, 70)
end)

-- Main loop: updates preview & drives Auto Loop / Auto Next
task.spawn(function()
	local lastPreviewKey = nil
	while State.running do
		if RushBtn and BtnRush then
			local rl = BtnRush:FindFirstChildOfClass("TextLabel")
			RushBtn.Text = (rl and rl.Text == "End rush") and "End Rush" or "60s Rush"
		end

		if isRoundReady() and TargetNameLabel and TargetHexLabel then
			local hexRaw = TargetHexLabel.Text:match("#([0-9A-Fa-f]+)")
			if hexRaw and #hexRaw == 6 then
				local hex = hexRaw:upper()
				local title = TargetNameLabel.Text
				local key = title .. ":" .. hex

				if key ~= lastPreviewKey and not State.busy then
					local palId = detectPaletteId(title, hex)
					if palId then
						lastPreviewKey = key
						local sol = solveColor(hex, palId, 25)
						InfoLabel.Text = string.format("%s (#%s)  •  %.1f%%", title, hex, sol.grade)
						RecipeLabel.Text = formatRecipe(sol.drops) .. string.format("  (%d)", sol.total)
					end
				end

				local tip = TipLabel and TipLabel.Text or ""
				local retryNeeded = tip:find("Try again") or tip:find("Stir it around")
				if State.autoLoop and not State.busy and (key ~= State.lastSolvedKey or retryNeeded) then
					if executeSolve() then
						State.lastSolvedKey = key
					end
				end
			end
		else
			State.lastSolvedKey = nil
			if State.autoNext and ResultScreen and ResultScreen.Visible and BtnNext and not State.busy then
				task.wait(0.25)
				if State.autoNext and ResultScreen.Visible then
					fireBtn(BtnNext)
				end
			end
		end

		RunService.Heartbeat:Wait()
	end
end)
