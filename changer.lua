-- Rivals client-side Unlock All. Every cosmetic shows as owned on your screen only.
-- Load: loadstring(game:HttpGet("<raw url of this file>"))()
-- Names confirmed on PlaceVersion 1112: ReplicatedStorage.Modules.CosmeticLibrary,
-- ReplicatedStorage.Remotes.Data.EquipCosmetic / PlayerDataChanged, PlayerScripts.Controllers.PlayerDataController.

local OWNERSHIP_FNS = { "OwnsCosmetic", "OwnsCosmeticNormally", "OwnsCosmeticUniversally",
	"OwnsCosmeticForWeapon", "OwnsCosmeticForSomething" }
local TOGGLE_KEY = Enum.KeyCode.RightShift
local DEBUG_FILE = "rivals_equip_debug.txt"

local env = getgenv()
if env.RivalsUnlock then pcall(env.RivalsUnlock.Unload) end

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")
local lp = Players.LocalPlayer

local active = true
local connections = {}
local function connect(signal, fn)
	local c = signal:Connect(fn)
	connections[#connections + 1] = c
	return c
end

local function find(root, ...)
	local cur = root
	for _, name in { ... } do
		cur = cur and cur:FindFirstChild(name)
	end
	return cur
end

----------------------------------------------------------------------------------------------------
-- Unlock: force the ownership checks to true; originals restored on toggle off / unload
local hooks = {}
local function lock()
	for i = #hooks, 1, -1 do
		pcall(hookfunction, hooks[i].f, hooks[i].orig)
		hooks[i] = nil
	end
end
local function unlock()
	if #hooks > 0 then return true end
	if not hookfunction then return false, "executor has no hookfunction" end
	local mod = find(RS, "Modules", "CosmeticLibrary")
	if not (mod and mod:IsA("ModuleScript")) then return false, "CosmeticLibrary not found (game updated?)" end
	local ok, lib = pcall(require, mod)
	if not ok or type(lib) ~= "table" then return false, "CosmeticLibrary failed to load" end
	for _, name in OWNERSHIP_FNS do
		local f = lib[name]
		if type(f) ~= "function" then
			lock()
			return false, name .. " missing (game updated?)"
		end
		local okH, orig = pcall(hookfunction, f, function() return true end)
		if not okH then
			lock()
			return false, "hook failed: " .. tostring(orig)
		end
		hooks[#hooks + 1] = { f = f, orig = orig }
	end
	return true
end

----------------------------------------------------------------------------------------------------
-- Equip remote: blocked while unlocked (the server never sees you equip something you don't own).
-- While unlock is OFF, a normal equip passes through and the server's reply is saved once to DEBUG_FILE:
-- that reply is what's needed to make locked cosmetics apply when equipped.
local equipRemote = find(RS, "Remotes", "Data", "EquipCosmetic")
local dataChanged = find(RS, "Remotes", "Data", "PlayerDataChanged")
local pendingEquip, debugSaved = nil, false
local hint -- panel status label, created with the GUI below
local function notify(text)
	if hint then hint.Text = text end
	print("[unlock] " .. text)
end

local function dump(v, depth, seen)
	seen = seen or {}
	if type(v) == "string" then return string.format("%q", v) end
	if typeof(v) == "Instance" then return "<" .. v:GetFullName() .. ">" end
	if type(v) ~= "table" then return tostring(v) end
	if seen[v] then return "<cycle>" end
	if depth <= 0 then return "{...}" end
	seen[v] = true
	local parts, n = {}, 0
	for k, val in v do
		n += 1
		if n > 40 then parts[#parts + 1] = "..." break end
		parts[#parts + 1] = tostring(k) .. "=" .. dump(val, depth - 1, seen)
	end
	seen[v] = nil
	return "{" .. table.concat(parts, ", ") .. "}"
end

-- appended across runs: re-executing after a teleport or rejoin must not wipe what was captured
local lines = {}
if isfile and readfile and isfile(DEBUG_FILE) then
	local okR, old = pcall(readfile, DEBUG_FILE)
	if okR and type(old) == "string" and #old < 500000 then lines[1] = old end
end
lines[#lines + 1] = ("--- run at %s, PlaceId %d, PlaceVersion %d"):format(os.date("%H:%M:%S"), game.PlaceId, game.PlaceVersion)
local function flushDebug()
	if writefile then pcall(writefile, DEBUG_FILE, table.concat(lines, "\n")) end
end

local function saveDebug(replyArgs)
	debugSaved = true
	lines[#lines + 1] = "EquipCosmetic " .. dump(pendingEquip, 3)
	notify("Equip captured (1/2). Now play a match.")
	for i = 1, replyArgs.n do lines[#lines + 1] = ("PlayerDataChanged arg%d = %s"):format(i, dump(replyArgs[i], 5)) end
	local pdcMod = find(lp, "PlayerScripts", "Controllers", "PlayerDataController")
	local okP, pdc = pcall(require, pdcMod)
	local data = okP and type(pdc) == "table" and pdc.CurrentData
	local probe = pendingEquip[3]
	if type(data) == "table" and type(probe) == "string" then
		local seen = {}
		local function walk(t, path, depth)
			if depth > 8 or seen[t] then return end
			seen[t] = true
			for k, v in t do
				local p = path .. "[" .. dump(k, 0) .. "]"
				if v == probe then
					lines[#lines + 1] = "PATH " .. p .. "  parent = " .. dump(t, 2)
				elseif type(v) == "table" then
					walk(v, p, depth + 1)
				end
			end
		end
		walk(data, "CurrentData", 0)
	end
	flushDebug()
end

-- In a match the weapon model is built by the client item classes, not the inventory menu. These pass-through
-- hooks log their first calls (args and results) so the in-match skin/wrap can be overridden next version.
local spies = {}
local function spy(module, fnName)
	local okR, lib = pcall(require, module)
	local f = okR and type(lib) == "table" and lib[fnName]
	if type(f) ~= "function" or not hookfunction then
		lines[#lines + 1] = "SPY skipped " .. module.Name .. "." .. fnName
		return
	end
	local calls, orig = 0, nil
	orig = hookfunction(f, function(...)
		local r = table.pack(orig(...))
		if calls < 3 and active then
			calls += 1
			local a = table.pack(...)
			local parts = {}
			for i = 1, a.n do parts[i] = dump(a[i], i == 1 and 1 or 2) end
			local rets = {}
			for i = 1, r.n do rets[i] = dump(r[i], 2) end
			lines[#lines + 1] = ("CALL %s.%s(%s) -> %s"):format(module.Name, fnName, table.concat(parts, ", "),
				table.concat(rets, ", "))
			task.defer(flushDebug)
			if calls == 1 then notify("Match data captured (2/2). Send rivals_equip_debug.txt") end
		end
		return table.unpack(r, 1, r.n)
	end)
	spies[#spies + 1] = { f = f, orig = orig }
end
do
	local item = find(lp, "PlayerScripts", "Modules", "ClientReplicatedClasses", "ClientFighter", "ClientItem")
	local vm = item and item:FindFirstChild("ClientViewModel")
	if item then
		spy(item, "GetViewModelDetails")
		spy(item, "GetWrap")
	end
	if vm then
		spy(vm, "new")
		spy(vm, "GetWrap")
	end
	flushDebug()
end

if dataChanged then
	connect(dataChanged.OnClientEvent, function(...)
		if pendingEquip and not debugSaved and active then
			local args = table.pack(...)
			task.spawn(saveDebug, args)
		end
	end)
end

if equipRemote and hookmetamethod and getnamecallmethod and checkcaller and newcclosure then
	local old
	old = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
		if active and self == equipRemote and not checkcaller() and getnamecallmethod() == "FireServer" then
			if #hooks > 0 then return nil end
			if not debugSaved then
				pendingEquip = table.pack(...)
				-- fallback if no PlayerDataChanged reply arrives: still save the data paths
				task.delay(3, function()
					if not debugSaved and active then saveDebug(table.pack()) end
				end)
			end
		end
		return old(self, ...)
	end))
	-- can't be removed on every executor; with active=false it only passes calls through
end

----------------------------------------------------------------------------------------------------
-- GUI
local function new(class, props, children)
	local inst = Instance.new(class)
	for k, v in props do
		if k ~= "Parent" then inst[k] = v end
	end
	for _, ch in children or {} do ch.Parent = inst end
	inst.Parent = props.Parent
	return inst
end
local function corner(r) return new("UICorner", { CornerRadius = UDim.new(0, r) }) end

local BG, BTN, ON, TEXT, DIM, BAD =
	Color3.fromRGB(18, 18, 24), Color3.fromRGB(38, 38, 50), Color3.fromRGB(90, 190, 120),
	Color3.fromRGB(235, 235, 245), Color3.fromRGB(150, 150, 165), Color3.fromRGB(220, 85, 85)

local screen = new("ScreenGui", { Name = game:GetService("HttpService"):GenerateGUID(false), ResetOnSpawn = false,
	Parent = (gethui and gethui()) or game:GetService("CoreGui") })

local main = new("Frame", { Size = UDim2.fromOffset(240, 150), Position = UDim2.new(0.5, -120, 0.5, -75),
	BackgroundColor3 = BG, BorderSizePixel = 0, Active = true, Parent = screen }, { corner(8),
	new("UIStroke", { Color = BTN, Thickness = 1 }) })

local title = new("TextLabel", { Size = UDim2.new(1, 0, 0, 32), BackgroundTransparency = 1, Text = "Rivals Unlock All",
	TextColor3 = TEXT, Font = Enum.Font.GothamBold, TextSize = 14, Parent = main })

local function makeButton(text, y, color)
	return new("TextButton", { Size = UDim2.new(1, -24, 0, 32), Position = UDim2.fromOffset(12, y), Text = text,
		BackgroundColor3 = BTN, TextColor3 = color or TEXT, Font = Enum.Font.GothamMedium, TextSize = 13,
		AutoButtonColor = true, Parent = main }, { corner(6) })
end
local unlockBtn = makeButton("Unlock All: OFF", 36)
local unloadBtn = makeButton("Unload", 74, BAD)
hint = new("TextLabel", { Size = UDim2.new(1, -24, 0, 30), Position = UDim2.fromOffset(12, 112),
	BackgroundTransparency = 1, Text = TOGGLE_KEY.Name .. " to show / hide", TextColor3 = DIM,
	Font = Enum.Font.Gotham, TextSize = 12, TextWrapped = true, Parent = main })

local function render()
	local on = #hooks > 0
	unlockBtn.Text = "Unlock All: " .. (on and "ON" or "OFF")
	unlockBtn.BackgroundColor3 = on and ON or BTN
end

connect(unlockBtn.MouseButton1Click, function()
	if #hooks > 0 then
		lock()
		hint.Text = "Unlock off. " .. TOGGLE_KEY.Name .. " to show / hide"
	else
		local ok, err = unlock()
		hint.Text = ok and "Unlocked. Reopen the inventory to refresh." or ("Failed: " .. err)
	end
	render()
end)

do -- drag by the title
	local dragging, startPos, startInput
	connect(title.InputBegan, function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
			dragging, startPos, startInput = true, main.Position, i.Position
		end
	end)
	connect(UIS.InputChanged, function(i)
		if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
			local d = i.Position - startInput
			main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
		end
	end)
	connect(UIS.InputEnded, function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end)
end

connect(UIS.InputBegan, function(i, processed)
	if not processed and i.KeyCode == TOGGLE_KEY then main.Visible = not main.Visible end
end)

local function unloadAll()
	if not active then return end
	active = false
	lock()
	for _, h in spies do pcall(hookfunction, h.f, h.orig) end
	for _, c in connections do c:Disconnect() end
	table.clear(connections)
	screen:Destroy()
	env.RivalsUnlock = nil
end
connect(unloadBtn.MouseButton1Click, unloadAll)

env.RivalsUnlock = { Unload = unloadAll }
render()
