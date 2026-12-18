-- Rivals client-side cosmetics changer with GUI. Local visuals only; the server never sees an equip.
-- Load: loadstring(game:HttpGet("<raw url of this file>"))()
-- Every game-specific value is UNSET until filled from the Setup tab's report (rivals_recon.txt).
-- Nothing risky runs at load: module requires and hooks only happen when a button is clicked.

local CONFIG = {
	PlaceId = 17625359962, -- from Setup report
	PlaceVersion = 1112,   -- build the names below were read from; mismatch only warns

	-- Module names to locate by name under ReplicatedStorage / PlayerScripts.
	-- All four confirmed present by the Setup report (build 1112).
	ModuleNames = { "PlayerDataController", "CosmeticLibrary", "WrapController", "ItemLibrary" },

	-- Ownership checks forced true for "Unlock all".
	-- { module = "<ModuleName from ModuleNames>", fn = "<FunctionName>", ret = true }
	-- Names confirmed in CosmeticLibrary (build 1112); return type assumed boolean.
	Ownership = {
		{ module = "CosmeticLibrary", fn = "OwnsCosmetic", ret = true },
		{ module = "CosmeticLibrary", fn = "OwnsCosmeticNormally", ret = true },
		{ module = "CosmeticLibrary", fn = "OwnsCosmeticUniversally", ret = true },
		{ module = "CosmeticLibrary", fn = "OwnsCosmeticForWeapon", ret = true },
		{ module = "CosmeticLibrary", fn = "OwnsCosmeticForSomething", ret = true },
	},

	-- Optional: swallow the game's own equip remote so equipping from the normal menu stays local.
	-- Confirmed in the Step 3 log: FireServer(weapon, type, cosmeticName, optionsTable). Swallowed only while Unlock all is ON.
	EquipRemote = { "ReplicatedStorage", "Remotes", "Data", "EquipCosmetic" },
	EquipReturn = nil,  -- what InvokeServer should appear to return

	-- Adapters. ctx = { Modules = {name = required table}, LocalPlayer = Player }
	-- GetWeapons(ctx) -> { "WeaponName", ... }
	-- GetItems(ctx, category, weapon) -> { "ItemName", ... }  category: "Skin" | "Wrap" | "Charm" | "Finisher"
	-- EquipLocal(ctx, category, weapon, item)  -- weapon is nil for "Finisher"
	-- OnEquipRemote(ctx, ...)                  -- receives swallowed equip remote args
	-- ItemLibrary.Items is confirmed a table; assumed keyed by weapon name (Step 4 prints one entry).
	GetWeapons = function(ctx)
		local out = {}
		for name in ctx.Modules.ItemLibrary.Items do
			if type(name) == "string" then out[#out + 1] = name end
		end
		table.sort(out)
		return out
	end,
	-- shortcut: matches entries by any field equal to the type / weapon name, replace once Step 4 shows the entry layout
	GetItems = function(ctx, category, weapon)
		local function has(entry, value)
			for _, v in entry do
				if v == value then return true end
			end
			return false
		end
		local out = {}
		for name, entry in ctx.Modules.CosmeticLibrary.Cosmetics do
			if type(name) == "string" and type(entry) == "table" and has(entry, category)
				and (category ~= "Skin" or has(entry, weapon)) then
				out[#out + 1] = name
			end
		end
		table.sort(out)
		return out
	end,
	-- shortcut: GUESSED slot search in CurrentData (unique table under the weapon's key holding a string at [category]);
	-- replace with the exact path once Step 4 prints it.
	EquipLocal = function(ctx, category, weapon, item)
		local data = ctx.Modules.PlayerDataController.CurrentData
		assert(type(data) == "table", "CurrentData not loaded yet")
		local found, seen = {}, {}
		local function walk(t, underWeapon, depth)
			if depth > 7 or seen[t] then return end
			seen[t] = true
			local v = t[category]
			if underWeapon and (type(v) == "string" or (type(v) == "table" and type(v.Name) == "string")) then
				found[#found + 1] = t
			end
			for k, child in t do
				if type(child) == "table" then walk(child, underWeapon or k == weapon, depth + 1) end
			end
		end
		walk(data, false, 0)
		assert(#found == 1, ("found %d slot(s) for %s/%s; run Setup Step 4 and send the report"):format(#found, weapon, category))
		local slot = found[1]
		if type(slot[category]) == "table" then slot[category].Name = item else slot[category] = item end
	end,
	OnEquipRemote = function(ctx, weapon, category, item)
		local ok, e = pcall(ctx.EquipLocal, ctx, category, weapon, item)
		if not ok then warn("[cosmetics] local equip failed:", e) end
	end,

	ToggleKey = Enum.KeyCode.RightShift,
	SaveFile = "rivals_cosmetics.json",
}

----------------------------------------------------------------------------------------------------
local env = getgenv()
if env.RivalsCosmetics then pcall(env.RivalsCosmetics.Unload) end

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")
local HttpService = game:GetService("HttpService")
local lp = Players.LocalPlayer

if CONFIG.PlaceId and game.PlaceId ~= CONFIG.PlaceId then
	error(("[cosmetics] wrong place %d, expected %d"):format(game.PlaceId, CONFIG.PlaceId))
end
local versionWarning = CONFIG.PlaceVersion and game.PlaceVersion ~= CONFIG.PlaceVersion
	and ("PlaceVersion %d, config built for %d: re-run recon if broken"):format(game.PlaceVersion, CONFIG.PlaceVersion)

local cleanup = {}   -- run in reverse on unload
local active = true
local function onCleanup(fn) cleanup[#cleanup + 1] = fn end
local function connect(signal, fn)
	local c = signal:Connect(fn)
	onCleanup(function() c:Disconnect() end)
	return c
end

----------------------------------------------------------------------------------------------------
-- Module discovery
local ctx = { Modules = {}, LocalPlayer = lp, EquipLocal = CONFIG.EquipLocal }
local moduleStatus = {}
local discovered = false
local function discoverModules()
	if discovered then return end
	discovered = true
	local roots = { RS, lp:FindFirstChild("PlayerScripts") }
	for _, name in CONFIG.ModuleNames do
		local found
		for _, root in roots do
			if root then
				for _, d in root:GetDescendants() do
					if d.Name == name and d:IsA("ModuleScript") then found = d break end
				end
			end
			if found then break end
		end
		if found then
			local ok, lib = pcall(require, found)
			if ok and type(lib) == "table" then
				ctx.Modules[name] = lib
				moduleStatus[#moduleStatus + 1] = ("found  %s"):format(found:GetFullName())
			else
				moduleStatus[#moduleStatus + 1] = ("require failed  %s: %s"):format(found:GetFullName(), tostring(lib))
			end
		else
			moduleStatus[#moduleStatus + 1] = ("missing  %s"):format(name)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Ownership hooks (installed/removed by the Unlock toggle)
local ownershipHooks = {}
local function removeOwnership()
	for i = #ownershipHooks, 1, -1 do
		local h = ownershipHooks[i]
		pcall(hookfunction, h.f, h.orig)
		ownershipHooks[i] = nil
	end
end
local function installOwnership()
	if #ownershipHooks > 0 then return true end
	if #CONFIG.Ownership == 0 then return false, "CONFIG.Ownership is empty (UNSET)" end
	if not hookfunction then return false, "executor has no hookfunction" end
	discoverModules()
	for _, e in CONFIG.Ownership do
		local lib = ctx.Modules[e.module]
		local f = lib and lib[e.fn]
		if type(f) ~= "function" then
			removeOwnership()
			return false, ("%s.%s not found"):format(tostring(e.module), tostring(e.fn))
		end
		local ret = e.ret == nil and true or e.ret
		local ok, orig = pcall(hookfunction, f, function() return ret end)
		if not ok then
			removeOwnership()
			return false, ("hook %s.%s failed: %s"):format(e.module, e.fn, tostring(orig))
		end
		ownershipHooks[#ownershipHooks + 1] = { f = f, orig = orig }
	end
	return true
end
onCleanup(removeOwnership)

----------------------------------------------------------------------------------------------------
-- Equip remote interception
local remoteStatus = "off (EquipRemote unset)"
if CONFIG.EquipRemote and hookmetamethod and getnamecallmethod and checkcaller and newcclosure then
	local cur = game
	for i, name in CONFIG.EquipRemote do
		cur = cur and ((i == 1) and game:GetService(name) or cur:WaitForChild(name, 10))
	end
	if cur and (cur:IsA("RemoteEvent") or cur:IsA("RemoteFunction")) and type(CONFIG.OnEquipRemote) == "function" then
		local remote = cur
		local old
		old = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
			if active and #ownershipHooks > 0 and self == remote and not checkcaller() then
				local m = getnamecallmethod()
				if m == "FireServer" or m == "InvokeServer" then
					local args = table.pack(...)
					task.spawn(function()
						local ok, e = pcall(CONFIG.OnEquipRemote, ctx, table.unpack(args, 1, args.n))
						if not ok then warn("[cosmetics] OnEquipRemote:", e) end
					end)
					return CONFIG.EquipReturn
				end
			end
			return old(self, ...)
		end))
		-- the hook can't be removed on every executor; active=false turns it into pass-through
		remoteStatus = "on  " .. remote:GetFullName()
	else
		remoteStatus = "error: remote not found or OnEquipRemote unset"
	end
end

----------------------------------------------------------------------------------------------------
-- Saved selections: { Skin = {[weapon]=item}, Wrap = {...}, Charm = {...}, Finisher = {_ = item}, Unlock = bool }
local save = { Skin = {}, Wrap = {}, Charm = {}, Finisher = {}, Unlock = false }
if isfile and readfile and isfile(CONFIG.SaveFile) then
	local ok, data = pcall(HttpService.JSONDecode, HttpService, readfile(CONFIG.SaveFile))
	if ok and type(data) == "table" then
		for k in save do
			if type(data[k]) == type(save[k]) then save[k] = data[k] end
		end
	end
end
local function persist()
	if writefile then pcall(writefile, CONFIG.SaveFile, HttpService:JSONEncode(save)) end
end

local listsReady = type(CONFIG.GetItems) == "function" and type(CONFIG.GetWeapons) == "function"
local adaptersReady = listsReady and type(CONFIG.EquipLocal) == "function"

local function equip(category, weapon, item)
	if not adaptersReady then return false, "local equip not built yet (needs Setup report)" end
	discoverModules()
	local ok, e = pcall(CONFIG.EquipLocal, ctx, category, weapon, item)
	if not ok then return false, tostring(e) end
	save[category][weapon or "_"] = item
	persist()
	return true
end

----------------------------------------------------------------------------------------------------
-- GUI
local C = {
	bg = Color3.fromRGB(18, 18, 24), panel = Color3.fromRGB(26, 26, 34), item = Color3.fromRGB(34, 34, 44),
	hover = Color3.fromRGB(44, 44, 58), accent = Color3.fromRGB(120, 140, 255), text = Color3.fromRGB(235, 235, 245),
	dim = Color3.fromRGB(150, 150, 165), good = Color3.fromRGB(90, 200, 120), bad = Color3.fromRGB(230, 90, 90),
}

local function new(class, props, children)
	local inst = Instance.new(class)
	for k, v in props do
		if k ~= "Parent" then inst[k] = v end
	end
	for _, ch in children or {} do ch.Parent = inst end
	inst.Parent = props.Parent
	return inst
end
local function corner(r) return new("UICorner", { CornerRadius = UDim.new(0, r or 6) }) end
local function label(text, props)
	props = props or {}
	props.Text = text
	props.BackgroundTransparency = 1
	props.TextColor3 = props.TextColor3 or C.text
	props.Font = props.Font or Enum.Font.Gotham
	props.TextSize = props.TextSize or 13
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	return new("TextLabel", props)
end
local function button(text, props)
	props = props or {}
	props.Text = text
	props.AutoButtonColor = false
	props.BackgroundColor3 = props.BackgroundColor3 or C.item
	props.TextColor3 = props.TextColor3 or C.text
	props.Font = props.Font or Enum.Font.GothamMedium
	props.TextSize = props.TextSize or 13
	local b = new("TextButton", props, { corner(5) })
	local base = props.BackgroundColor3
	connect(b.MouseEnter, function() if b:GetAttribute("sel") ~= true then b.BackgroundColor3 = C.hover end end)
	connect(b.MouseLeave, function() if b:GetAttribute("sel") ~= true then b.BackgroundColor3 = base end end)
	return b
end

local guiParent = (gethui and gethui()) or game:GetService("CoreGui")
local screen = new("ScreenGui", { Name = HttpService:GenerateGUID(false), ResetOnSpawn = false,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling, Parent = guiParent })
onCleanup(function() screen:Destroy() end)

local main = new("Frame", { Size = UDim2.fromOffset(520, 380), Position = UDim2.new(0.5, -260, 0.5, -190),
	BackgroundColor3 = C.bg, BorderSizePixel = 0, Parent = screen }, { corner(8),
	new("UIStroke", { Color = C.hover, Thickness = 1 }) })

local title = new("Frame", { Size = UDim2.new(1, 0, 0, 34), BackgroundTransparency = 1, Parent = main })
label("Rivals Cosmetics  (client-side)", { Size = UDim2.new(1, -80, 1, 0), Position = UDim2.fromOffset(12, 0),
	Font = Enum.Font.GothamBold, TextSize = 14, Parent = title })
local closeBtn = button("X", { Size = UDim2.fromOffset(26, 22), Position = UDim2.new(1, -32, 0, 6), Parent = title })
local minBtn = button("–", { Size = UDim2.fromOffset(26, 22), Position = UDim2.new(1, -62, 0, 6), Parent = title })

do -- dragging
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

local tabBar = new("Frame", { Size = UDim2.new(1, -24, 0, 28), Position = UDim2.fromOffset(12, 36),
	BackgroundTransparency = 1, Parent = main }, {
	new("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6) }) })
local body = new("Frame", { Size = UDim2.new(1, -24, 1, -104), Position = UDim2.fromOffset(12, 70),
	BackgroundTransparency = 1, Parent = main })
local statusBar = label("", { Size = UDim2.new(1, -24, 0, 22), Position = UDim2.new(0, 12, 1, -28),
	TextColor3 = C.dim, TextSize = 12, Parent = main })
local function status(text, color)
	statusBar.Text = text
	statusBar.TextColor3 = color or C.dim
end

local function scrollList(parent, props)
	props.Parent = parent
	props.BackgroundColor3 = C.panel
	props.BorderSizePixel = 0
	props.ScrollBarThickness = 4
	props.CanvasSize = UDim2.new()
	props.AutomaticCanvasSize = Enum.AutomaticSize.Y
	return new("ScrollingFrame", props, { corner(6),
		new("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }),
		new("UIPadding", { PaddingTop = UDim.new(0, 6), PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 10),
			PaddingBottom = UDim.new(0, 6) }) })
end
local function clearList(list)
	for _, ch in list:GetChildren() do
		if ch:IsA("GuiButton") or ch:IsA("TextLabel") then ch:Destroy() end
	end
end
local function setSelected(btn, on)
	btn:SetAttribute("sel", on)
	btn.BackgroundColor3 = on and C.accent or C.item
end

local pages, tabButtons = {}, {}
local function showTab(name)
	for n, p in pages do p.Visible = (n == name) end
	for n, b in tabButtons do setSelected(b, n == name) end
end
local function addTab(name)
	local page = new("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Visible = false, Parent = body })
	pages[name] = page
	local b = button(name, { Size = UDim2.fromOffset(88, 26), Parent = tabBar })
	tabButtons[name] = b
	connect(b.MouseButton1Click, function() showTab(name) end)
	return page
end

local function safeList(fn, ...)
	local ok, res = pcall(fn, ctx, ...)
	if ok and type(res) == "table" then return res end
	return {}, ok and "adapter returned non-table" or tostring(res)
end

local function cosmeticPage(tabName, category, perWeapon)
	local page = addTab(tabName)
	local weaponList, currentWeapon
	if perWeapon then
		weaponList = scrollList(page, { Size = UDim2.new(0, 150, 1, 0) })
	end
	local x = perWeapon and 158 or 0
	local search = new("TextBox", { Size = UDim2.new(1, -x, 0, 28), Position = UDim2.fromOffset(x, 0),
		BackgroundColor3 = C.panel, TextColor3 = C.text, PlaceholderText = "Search " .. string.lower(tabName) .. "...",
		PlaceholderColor3 = C.dim, Text = "", Font = Enum.Font.Gotham, TextSize = 13, ClearTextOnFocus = false,
		Parent = page }, { corner(6), new("UIPadding", { PaddingLeft = UDim.new(0, 8) }) })
	local itemList = scrollList(page, { Size = UDim2.new(1, -x, 1, -34), Position = UDim2.fromOffset(x, 34) })

	local function renderItems()
		clearList(itemList)
		if not listsReady then
			label("Lists UNSET.",
				{ Size = UDim2.new(1, 0, 0, 40), TextColor3 = C.dim, TextWrapped = true, Parent = itemList })
			return
		end
		if perWeapon and not currentWeapon then
			label("Pick a weapon.", { Size = UDim2.new(1, 0, 0, 20), TextColor3 = C.dim, Parent = itemList })
			return
		end
		discoverModules()
		local items, err = safeList(CONFIG.GetItems, category, currentWeapon)
		if err then status("GetItems: " .. err, C.bad) end
		local filter = string.lower(search.Text)
		local key = currentWeapon or "_"
		for i, item in items do
			if i > 2000 then break end
			local name = tostring(item)
			if filter == "" or string.find(string.lower(name), filter, 1, true) then
				local b = button(name, { Size = UDim2.new(1, 0, 0, 26), TextXAlignment = Enum.TextXAlignment.Left,
					LayoutOrder = i, Parent = itemList }, nil)
				new("UIPadding", { PaddingLeft = UDim.new(0, 8), Parent = b })
				if save[category][key] == name then setSelected(b, true) end
				connect(b.MouseButton1Click, function()
					local ok, e = equip(category, currentWeapon, name)
					if ok then
						for _, other in itemList:GetChildren() do
							if other:IsA("GuiButton") then setSelected(other, other == b) end
						end
						status(("Equipped %s%s"):format(name, currentWeapon and (" on " .. currentWeapon) or ""), C.good)
					else
						status("Equip failed: " .. e, C.bad)
					end
				end)
			end
		end
	end
	connect(search:GetPropertyChangedSignal("Text"), renderItems)

	local function renderWeapons()
		if not weaponList then return end
		clearList(weaponList)
		if not listsReady then return end
		discoverModules()
		local weapons, err = safeList(CONFIG.GetWeapons)
		if err then status("GetWeapons: " .. err, C.bad) end
		for i, w in weapons do
			local name = tostring(w)
			local b = button(name, { Size = UDim2.new(1, 0, 0, 26), LayoutOrder = i, Parent = weaponList })
			connect(b.MouseButton1Click, function()
				currentWeapon = name
				for _, other in weaponList:GetChildren() do
					if other:IsA("GuiButton") then setSelected(other, other == b) end
				end
				renderItems()
			end)
		end
	end

	renderWeapons()
	renderItems()
	return { refresh = function() renderWeapons() renderItems() end }
end

local cosmeticPages = {
	cosmeticPage("Skins", "Skin", true),
	cosmeticPage("Wraps", "Wrap", true),
	cosmeticPage("Charms", "Charm", true),
	cosmeticPage("Kill Effects", "Finisher", true),
}

-- Settings page
local settings = addTab("Settings")
local settingsList = scrollList(settings, { Size = UDim2.fromScale(1, 1) })

local unlockBtn = button("", { Size = UDim2.new(1, 0, 0, 30), LayoutOrder = 1, Parent = settingsList })
local function renderUnlock()
	unlockBtn.Text = "Unlock all (visual): " .. (#ownershipHooks > 0 and "ON" or "OFF")
	setSelected(unlockBtn, #ownershipHooks > 0)
end
connect(unlockBtn.MouseButton1Click, function()
	if #ownershipHooks > 0 then
		removeOwnership()
		save.Unlock = false
		status("Unlock all disabled")
	else
		local ok, e = installOwnership()
		save.Unlock = ok
		status(ok and "Unlock all enabled" or ("Unlock failed: " .. e), ok and C.good or C.bad)
	end
	persist()
	renderUnlock()
end)

local reapplyBtn = button("Re-apply saved cosmetics", { Size = UDim2.new(1, 0, 0, 30), LayoutOrder = 2, Parent = settingsList })
local refreshBtn = button("Refresh lists", { Size = UDim2.new(1, 0, 0, 30), LayoutOrder = 3, Parent = settingsList })
local unloadBtn = button("Unload", { Size = UDim2.new(1, 0, 0, 30), LayoutOrder = 4, TextColor3 = C.bad, Parent = settingsList })

local info = {
	("Toggle menu: %s"):format(CONFIG.ToggleKey.Name),
	("Place %d  version %d"):format(game.PlaceId, game.PlaceVersion),
	"Equip remote: " .. remoteStatus,
	"Adapters: " .. (adaptersReady and "set" or "UNSET"),
	("Ownership entries: %d"):format(#CONFIG.Ownership),
}
if versionWarning then info[#info + 1] = "WARNING: " .. versionWarning end
for i, s in info do
	label(s, { Size = UDim2.new(1, 0, 0, 18), LayoutOrder = 10 + i, TextColor3 = C.dim, TextSize = 12,
		TextTruncate = Enum.TextTruncate.AtEnd, Parent = settingsList })
end

local function reapply()
	if not adaptersReady then return status("Adapters UNSET, nothing to re-apply", C.bad) end
	local n, fails = 0, 0
	for category, map in save do
		if type(map) == "table" then
			for weapon, item in map do
				local ok = pcall(CONFIG.EquipLocal, ctx, category, weapon ~= "_" and weapon or nil, item)
				if ok then n += 1 else fails += 1 end
			end
		end
	end
	status(("Re-applied %d, failed %d"):format(n, fails), fails == 0 and C.good or C.bad)
end
connect(reapplyBtn.MouseButton1Click, reapply)
connect(refreshBtn.MouseButton1Click, function()
	for _, p in cosmeticPages do p.refresh() end
	status("Lists refreshed")
end)

----------------------------------------------------------------------------------------------------
-- Setup tab: recon, one step per button so a crash points at the step that caused it
local REPORT_FILE = "rivals_recon.txt"
local KEYWORDS = { "cosmetic", "skin", "wrap", "charm", "finisher", "killeffect", "inventory", "owned",
	"unlock", "equip", "playerdata", "item" }
local report = {}
local busy = false
local scannedModules = {}

local function matches(s)
	s = string.lower(tostring(s))
	for _, k in KEYWORDS do
		if string.find(s, k, 1, true) then return true end
	end
	return false
end
local function flushReport()
	if writefile then pcall(writefile, REPORT_FILE, table.concat(report, "\n")) end
end
local function log(line)
	report[#report + 1] = line
end
-- compact, cycle-safe, size-capped dump of any value
local function dump(v, depth, seen)
	depth = depth or 3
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
local lastEquip -- args of the last EquipCosmetic seen in Step 3

local setup = addTab("Setup")
local setupList = scrollList(setup, { Size = UDim2.fromScale(1, 1) })
label("Do Step 3, then Step 4, then click Copy report and paste it to me.",
	{ Size = UDim2.new(1, 0, 0, 18), LayoutOrder = 1, TextColor3 = C.dim, TextSize = 12, Parent = setupList })
local step1 = button("Step 1: Scan game (safe)", { Size = UDim2.new(1, 0, 0, 30), LayoutOrder = 2, Parent = setupList })
local step2 = button("Step 2: Read cosmetic modules", { Size = UDim2.new(1, 0, 0, 30), LayoutOrder = 3, Parent = setupList })
local step3 = button("Step 3: Watch equips for 60s", { Size = UDim2.new(1, 0, 0, 30), LayoutOrder = 4, Parent = setupList })
local step4 = button("Step 4: Dump player data (after Step 3)", { Size = UDim2.new(1, 0, 0, 30), LayoutOrder = 5, Parent = setupList })
local copyBtn = button("Copy report to clipboard", { Size = UDim2.new(1, 0, 0, 30), LayoutOrder = 7, Parent = setupList })
label("Step 3: after clicking, equip a skin, wrap, charm and kill effect you OWN.",
	{ Size = UDim2.new(1, 0, 0, 18), LayoutOrder = 8, TextColor3 = C.dim, TextSize = 12, Parent = setupList })

local function runStep(name, fn)
	if busy then return status("Wait, a step is still running", C.bad) end
	busy = true
	status(name .. ": running...")
	log("\n== " .. name .. " (started) ==")
	flushReport() -- on disk before the risky part: after a crash the file ends at the step that caused it
	task.spawn(function()
		local ok, e = pcall(fn)
		busy = false
		flushReport()
		if ok then
			log("== " .. name .. " (finished) ==")
			status(name .. ": done (" .. #report .. " lines)", C.good)
		else
			log("== " .. name .. " FAILED: " .. tostring(e))
			status(name .. " failed: " .. tostring(e), C.bad)
		end
	end)
end

connect(step1.MouseButton1Click, function()
	runStep("STEP 1 SCAN", function()
		table.clear(scannedModules)
		log(("PlaceId %d  PlaceVersion %d"):format(game.PlaceId, game.PlaceVersion))
		log("Executor: " .. tostring(identifyexecutor and select(1, identifyexecutor()) or "unknown"))
		local caps = {}
		for _, n in { "hookfunction", "hookmetamethod", "getnamecallmethod", "checkcaller", "newcclosure",
			"writefile", "setclipboard", "gethui" } do
			caps[#caps + 1] = n .. "=" .. tostring(getgenv()[n] ~= nil)
		end
		log("Capabilities: " .. table.concat(caps, " "))
		local nRemotes = 0
		for _, root in { RS, lp:FindFirstChild("PlayerScripts") } do
			if root then
				for i, inst in root:GetDescendants() do
					if i % 2000 == 0 then task.wait() end
					local isRemote = inst:IsA("RemoteEvent") or inst:IsA("RemoteFunction")
					if isRemote and nRemotes < 1500 then
						nRemotes += 1
						log(inst.ClassName .. " " .. inst:GetFullName())
					elseif inst:IsA("ModuleScript") and matches(inst:GetFullName()) then
						scannedModules[#scannedModules + 1] = inst
						log("ModuleScript " .. inst:GetFullName())
					end
				end
			end
		end
		log(("%d remotes, %d cosmetic-related modules"):format(nRemotes, #scannedModules))
	end)
end)

connect(step2.MouseButton1Click, function()
	runStep("STEP 2 MODULES", function()
		assert(#scannedModules > 0, "run Step 1 first")
		for _, mod in scannedModules do
			log("-- requiring " .. mod:GetFullName())
			flushReport() -- last line on disk names the module if require crashes
			task.wait()
			local ok, lib = pcall(require, mod)
			if not ok then
				log("   require failed: " .. tostring(lib))
			elseif type(lib) ~= "table" then
				log("   returns " .. typeof(lib))
			else
				local n = 0
				for k, v in lib do
					n += 1
					if n > 300 then log("   ...truncated") break end
					if type(v) == "function" then
						local okA, argc, vararg = pcall(debug.info, v, "a")
						log(("   %s  function(%s%s)"):format(tostring(k), okA and tostring(argc) or "?",
							okA and vararg and ", ..." or ""))
					else
						log(("   %s  %s"):format(tostring(k), typeof(v)))
					end
				end
			end
		end
		discoverModules()
		for _, s in moduleStatus do log("Lead " .. s) end
	end)
end)

local spying = false
local spyHooked = false
connect(step3.MouseButton1Click, function()
	runStep("STEP 3 EQUIP WATCH", function()
		assert(hookmetamethod and getnamecallmethod and checkcaller and newcclosure,
			"executor lacks hookmetamethod/getnamecallmethod/checkcaller/newcclosure")
		if not spyHooked then
			spyHooked = true
			local old
			old = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
				if spying and active and not checkcaller() then
					local m = getnamecallmethod()
					if m == "FireServer" or m == "InvokeServer" then
						local args = table.pack(...)
						task.spawn(function()
							local parts = {}
							for i = 1, args.n do
								local a = args[i]
								parts[i] = dump(a, 3)
							end
							if self.Name == "EquipCosmetic" then lastEquip = args end
							log(m .. " " .. self:GetFullName() .. "  " .. table.concat(parts, " | "))
							flushReport()
						end)
					end
				end
				return old(self, ...)
			end))
		end
		local dataRemotes = RS:FindFirstChild("Remotes") and RS.Remotes:FindFirstChild("Data")
		local listeners = {}
		for _, name in { "PlayerDataChanged", "PlayerDataAdded" } do
			local r = dataRemotes and dataRemotes:FindFirstChild(name)
			if r and r:IsA("RemoteEvent") then
				listeners[#listeners + 1] = r.OnClientEvent:Connect(function(...)
					local a = table.pack(...)
					local parts = {}
					for i = 1, a.n do parts[i] = dump(a[i], 4) end
					log("OnClientEvent " .. name .. "  " .. table.concat(parts, " | "))
					flushReport()
				end)
			end
		end
		spying = true
		for left = 60, 1, -1 do
			if not active then break end
			status(("Watching equips: %ds left. Equip owned cosmetics now."):format(left))
			task.wait(1)
		end
		spying = false -- hook stays installed but inert
		for _, c in listeners do c:Disconnect() end
	end)
end)

connect(step4.MouseButton1Click, function()
	runStep("STEP 4 DATA", function()
		discoverModules()
		local lib, items = ctx.Modules.CosmeticLibrary, ctx.Modules.ItemLibrary
		local pdc = ctx.Modules.PlayerDataController
		assert(lib and items and pdc, "a module is missing, see Lead lines")
		log("CosmeticLibrary.Types = " .. dump(lib.Types, 2))
		local n = 0
		for name, entry in lib.Cosmetics do
			n += 1
			if n <= 3 then log("Cosmetics[" .. tostring(name) .. "] = " .. dump(entry, 2)) end
		end
		log("Cosmetics count " .. n)
		local probe = lastEquip and lastEquip[3]
		if type(probe) == "string" and lib.Cosmetics[probe] then
			log("Cosmetics[" .. probe .. "] = " .. dump(lib.Cosmetics[probe], 2))
		end
		local wname = lastEquip and lastEquip[1]
		if type(wname) == "string" and items.Items[wname] then
			log("Items[" .. wname .. "] = " .. dump(items.Items[wname], 1))
		end
		log("CurrentData = " .. dump(pdc.CurrentData, 2))
		-- every path in CurrentData whose value is the cosmetic equipped in Step 3
		if type(probe) == "string" then
			local seen, hits = {}, 0
			local function walk(t, path, depth)
				if depth > 8 or seen[t] or hits > 20 then return end
				seen[t] = true
				for k, v in t do
					local p = path .. "[" .. dump(k, 0) .. "]"
					if v == probe then
						hits += 1
						log("PATH " .. p)
					elseif type(v) == "table" then
						walk(v, p, depth + 1)
					end
				end
			end
			walk(pdc.CurrentData, "CurrentData", 0)
			log(("%d path(s) hold %q"):format(hits, probe))
		else
			log("no EquipCosmetic seen yet: run Step 3 and equip something first")
		end
		log("PlayerDataController keys: " .. dump(pdc, 1))
	end)
end)

connect(copyBtn.MouseButton1Click, function()
	if not setclipboard then return status("Executor has no setclipboard; open " .. REPORT_FILE, C.bad) end
	setclipboard(table.concat(report, "\n"))
	status(("Copied %d lines. Paste them to me."):format(#report), C.good)
end)

----------------------------------------------------------------------------------------------------
-- Lifecycle
local function unload()
	if not active then return end
	active = false
	for i = #cleanup, 1, -1 do pcall(cleanup[i]) end
	table.clear(cleanup)
	env.RivalsCosmetics = nil
end
connect(unloadBtn.MouseButton1Click, unload)
connect(closeBtn.MouseButton1Click, unload)
connect(minBtn.MouseButton1Click, function() main.Visible = false end)
connect(UIS.InputBegan, function(i, processed)
	if not processed and i.KeyCode == CONFIG.ToggleKey then main.Visible = not main.Visible end
end)

env.RivalsCosmetics = { Unload = unload, Context = ctx }

if save.Unlock then
	local ok, e = installOwnership()
	if not ok then status("Saved unlock failed: " .. e, C.bad) end
end
renderUnlock()
if adaptersReady then discoverModules() reapply() end
showTab("Setup")
if not adaptersReady then
	status("Loaded. Unlock works; local equip needs Setup steps 3 and 4.", C.bad)
elseif versionWarning then
	status(versionWarning, C.bad)
else
	status("Loaded. " .. CONFIG.ToggleKey.Name .. " toggles the menu.", C.good)
end
