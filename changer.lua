-- Rivals client-side Unlock All + Locked Look. Everything is visual and on your screen only.
-- Load: loadstring(game:HttpGet("<raw url of this file>"))()
-- Put the same line in your executor's auto-execute folder so the look follows you to every server.
-- Names confirmed on PlaceVersion 1112: ReplicatedStorage.Modules.CosmeticLibrary / ItemLibrary,
-- ReplicatedStorage.Remotes.Data.EquipCosmetic (weapon, type, name, options),
-- PlayerScripts.Modules.ClientReplicatedClasses.ClientFighter.ClientItem(.ClientViewModel).

local OWNERSHIP_FNS = { "OwnsCosmetic", "OwnsCosmeticNormally", "OwnsCosmeticUniversally",
	"OwnsCosmeticForWeapon", "OwnsCosmeticForSomething" }
local TOGGLE_KEY = Enum.KeyCode.RightShift
local SAVE_FILE = "rivals_cosmetics.json"
local DEBUG_FILE = "rivals_equip_debug.txt"
local MODEL_TYPES = { "Skin", "Wrap", "Charm" } -- applied to your weapon model

local env = getgenv()
if env.RivalsUnlock then pcall(env.RivalsUnlock.Unload) end

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")
local Http = game:GetService("HttpService")
local lp = Players.LocalPlayer

local active = true
local connections, restores = {}, {}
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
local function requireAt(root, ...)
	local m = find(root, ...)
	if not (m and m:IsA("ModuleScript")) then return nil end
	local ok, lib = pcall(require, m)
	return ok and type(lib) == "table" and lib or nil
end

local hint -- panel status line, created with the GUI
local function notify(text)
	if hint then hint.Text = text end
	print("[rivals] " .. text)
end

----------------------------------------------------------------------------------------------------
-- Saved look: picks[weapon][type] = cosmetic name
local state = { Unlock = false, Picks = {} }
if isfile and readfile and isfile(SAVE_FILE) then
	local ok, data = pcall(Http.JSONDecode, Http, readfile(SAVE_FILE))
	if ok and type(data) == "table" and type(data.Picks) == "table" then
		state.Picks = data.Picks
		state.Unlock = data.Unlock == true
	end
end
local function saveState()
	if not writefile then return false end
	return pcall(writefile, SAVE_FILE, Http:JSONEncode(state))
end
local function countPicks()
	local n = 0
	for _, types in state.Picks do
		for _ in types do n += 1 end
	end
	return n
end

----------------------------------------------------------------------------------------------------
-- Unlock: ownership checks forced to true
local CosmeticLibrary = requireAt(RS, "Modules", "CosmeticLibrary")
local ItemLibrary = requireAt(RS, "Modules", "ItemLibrary")
local ownHooks = {}
local function lock()
	for i = #ownHooks, 1, -1 do
		pcall(hookfunction, ownHooks[i].f, ownHooks[i].orig)
		ownHooks[i] = nil
	end
end
local function unlock()
	if #ownHooks > 0 then return true end
	if not hookfunction then return false, "executor has no hookfunction" end
	if not CosmeticLibrary then return false, "CosmeticLibrary not found (game updated?)" end
	for _, name in OWNERSHIP_FNS do
		local f = CosmeticLibrary[name]
		if type(f) ~= "function" then
			lock()
			return false, name .. " missing (game updated?)"
		end
		local ok, orig = pcall(hookfunction, f, function() return true end)
		if not ok then
			lock()
			return false, "hook failed: " .. tostring(orig)
		end
		ownHooks[#ownHooks + 1] = { f = f, orig = orig }
	end
	return true
end

----------------------------------------------------------------------------------------------------
-- Debug capture (kept so the look hooks can be made exact if your build differs)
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
local debugLines = {}
if isfile and readfile and isfile(DEBUG_FILE) then
	local ok, old = pcall(readfile, DEBUG_FILE)
	if ok and type(old) == "string" and #old < 500000 then debugLines[1] = old end
end
debugLines[#debugLines + 1] = ("--- run %s PlaceId %d PlaceVersion %d"):format(os.date("%H:%M:%S"), game.PlaceId,
	game.PlaceVersion)
local function debugLog(line)
	debugLines[#debugLines + 1] = line
	if writefile then pcall(writefile, DEBUG_FILE, table.concat(debugLines, "\n")) end
end

----------------------------------------------------------------------------------------------------
-- Look hooks.
-- shortcut: the in-match model functions' exact formats are unconfirmed, so overrides are adaptive:
-- only a string that is a known weapon/cosmetic name, or a Skin/Wrap/Charm field holding one, is replaced.
-- Anything else passes through untouched. Replace with exact overrides once DEBUG_FILE shows the formats.
local weaponNames, cosmeticNames = {}, {}
if ItemLibrary and type(ItemLibrary.Items) == "table" then
	for name in ItemLibrary.Items do
		if type(name) == "string" then weaponNames[name] = true end
	end
end
if CosmeticLibrary and type(CosmeticLibrary.Cosmetics) == "table" then
	for name in CosmeticLibrary.Cosmetics do
		if type(name) == "string" then cosmeticNames[name] = true end
	end
end

-- weapon this object belongs to: a field (2 levels deep) holding a weapon name
local function weaponOf(obj, depth, seen)
	if type(obj) ~= "table" then return nil end
	seen = seen or {}
	if seen[obj] then return nil end
	seen[obj] = true
	for _, v in obj do
		if type(v) == "string" and weaponNames[v] then return v end
	end
	if (depth or 2) > 1 then
		for _, v in obj do
			local w = type(v) == "table" and weaponOf(v, 1, seen)
			if w then return w end
		end
	end
	return nil
end

local function pickFor(weapon, kind)
	local p = weapon and state.Picks[weapon]
	return p and p[kind]
end

-- swap a returned/passed value for the picked look of `weapon`
local function override(value, weapon, kind)
	if not weapon then return value end
	if type(value) == "string" then
		local pick = pickFor(weapon, kind)
		if pick and (value == weapon or cosmeticNames[value]) then return pick end
		return value
	end
	if type(value) == "table" then
		local copy
		for _, t in MODEL_TYPES do
			local pick = pickFor(weapon, t)
			local cur = value[t]
			if pick and (cur == nil or type(cur) == "string") and rawget(value, t) ~= nil then
				copy = copy or table.clone(value)
				copy[t] = pick
			end
		end
		return copy or value
	end
	return value
end

local captured = {}
local function lookHook(lib, fnName, kind, mode)
	local f = lib and lib[fnName]
	if type(f) ~= "function" or not hookfunction then
		debugLog("LOOK skipped " .. fnName)
		return
	end
	local orig
	orig = hookfunction(f, function(...)
		local args = table.pack(...)
		local weapon = weaponOf(args[1])
		if active and #ownHooks > 0 and mode == "args" then
			for i = 2, args.n do
				if type(args[i]) == "string" and (weaponNames[args[i]] or cosmeticNames[args[i]]) then
					weapon = weapon or (weaponNames[args[i]] and args[i])
					args[i] = override(args[i], weapon, kind)
				end
			end
		end
		local r = table.pack(orig(table.unpack(args, 1, args.n)))
		if (captured[fnName] or 0) < 3 then
			captured[fnName] = (captured[fnName] or 0) + 1
			local parts, rets = {}, {}
			for i = 1, args.n do parts[i] = dump(args[i], i == 1 and 1 or 2) end
			for i = 1, r.n do rets[i] = dump(r[i], 2) end
			task.defer(debugLog, ("CALL %s(%s) -> %s"):format(fnName, table.concat(parts, ", "), table.concat(rets, ", ")))
		end
		if active and #ownHooks > 0 and mode == "result" then
			for i = 1, r.n do r[i] = override(r[i], weapon, kind) end
		end
		return table.unpack(r, 1, r.n)
	end)
	restores[#restores + 1] = function() hookfunction(f, orig) end
end

do
	local itemMod = find(lp, "PlayerScripts", "Modules", "ClientReplicatedClasses", "ClientFighter", "ClientItem")
	local vmMod = itemMod and itemMod:FindFirstChild("ClientViewModel")
	local okI, ClientItem = pcall(require, itemMod)
	local okV, ClientViewModel = pcall(require, vmMod)
	ClientItem = okI and type(ClientItem) == "table" and ClientItem or nil
	ClientViewModel = okV and type(ClientViewModel) == "table" and ClientViewModel or nil
	-- view models are first-person, so these only shape what you hold
	lookHook(ClientViewModel, "new", "Skin", "args")
	lookHook(ClientViewModel, "GetWrap", "Wrap", "result")
	lookHook(ClientItem, "GetViewModelDetails", "Skin", "result")
	lookHook(ClientItem, "GetWrap", "Wrap", "result")
end

----------------------------------------------------------------------------------------------------
-- Equip from the game's own menu: while Unlock is ON the equip stays local and becomes your locked look
local equipRemote = find(RS, "Remotes", "Data", "EquipCosmetic")
if equipRemote and hookmetamethod and getnamecallmethod and checkcaller and newcclosure then
	local old
	old = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
		if active and #ownHooks > 0 and self == equipRemote and not checkcaller()
			and getnamecallmethod() == "FireServer" then
			local weapon, kind, name = ...
			if type(weapon) == "string" and type(kind) == "string" and type(name) == "string" then
				task.spawn(function()
					state.Picks[weapon] = state.Picks[weapon] or {}
					state.Picks[weapon][kind] = name
					notify(("%s %s: %s (switch weapon or respawn)"):format(weapon, kind, name))
				end)
			end
			return nil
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

local screen = new("ScreenGui", { Name = Http:GenerateGUID(false), ResetOnSpawn = false,
	Parent = (gethui and gethui()) or game:GetService("CoreGui") })
local main = new("Frame", { Size = UDim2.fromOffset(250, 230), Position = UDim2.new(0.5, -125, 0.5, -115),
	BackgroundColor3 = BG, BorderSizePixel = 0, Active = true, Parent = screen }, { corner(8),
	new("UIStroke", { Color = BTN, Thickness = 1 }) })
local title = new("TextLabel", { Size = UDim2.new(1, 0, 0, 32), BackgroundTransparency = 1, Text = "Rivals Cosmetics",
	TextColor3 = TEXT, Font = Enum.Font.GothamBold, TextSize = 14, Parent = main })

local function makeButton(text, y, color)
	return new("TextButton", { Size = UDim2.new(1, -24, 0, 32), Position = UDim2.fromOffset(12, y), Text = text,
		BackgroundColor3 = BTN, TextColor3 = color or TEXT, Font = Enum.Font.GothamMedium, TextSize = 13,
		AutoButtonColor = true, Parent = main }, { corner(6) })
end
local unlockBtn = makeButton("Unlock All: OFF", 36)
local saveBtn = makeButton("Save Cosmetics", 74)
local clearBtn = makeButton("Clear Saved", 112)
local unloadBtn = makeButton("Unload", 150, BAD)
hint = new("TextLabel", { Size = UDim2.new(1, -24, 0, 36), Position = UDim2.fromOffset(12, 188),
	BackgroundTransparency = 1, Text = TOGGLE_KEY.Name .. " to show / hide", TextColor3 = DIM,
	Font = Enum.Font.Gotham, TextSize = 12, TextWrapped = true, Parent = main })

local function render()
	local on = #ownHooks > 0
	unlockBtn.Text = "Unlock All: " .. (on and "ON" or "OFF")
	unlockBtn.BackgroundColor3 = on and ON or BTN
end

connect(unlockBtn.MouseButton1Click, function()
	if #ownHooks > 0 then
		lock()
		state.Unlock = false
		notify("Unlock off. Your saved look is paused.")
	else
		local ok, err = unlock()
		state.Unlock = ok
		notify(ok and "Unlocked. Equip anything in the game's menu." or ("Failed: " .. err))
	end
	render()
end)
connect(saveBtn.MouseButton1Click, function()
	notify(saveState() and ("Saved %d cosmetic(s). Loads automatically next time."):format(countPicks())
		or "Save failed: executor has no writefile")
end)
connect(clearBtn.MouseButton1Click, function()
	table.clear(state.Picks)
	saveState()
	notify("Saved look cleared. Switch weapon or respawn.")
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
	for _, r in restores do pcall(r) end
	for _, c in connections do c:Disconnect() end
	table.clear(connections)
	screen:Destroy()
	env.RivalsUnlock = nil
end
connect(unloadBtn.MouseButton1Click, unloadAll)
env.RivalsUnlock = { Unload = unloadAll }

if state.Unlock then
	local ok, err = unlock()
	notify(ok and ("Loaded saved look: %d cosmetic(s)."):format(countPicks()) or ("Saved unlock failed: " .. err))
end
render()
