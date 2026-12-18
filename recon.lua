-- Rivals cosmetics recon. Run once, then equip a cosmetic you OWN within SPY_SECONDS.
-- Output: workspace/rivals_recon.txt in your executor folder.
local SPY_SECONDS = 60
local KEYWORDS = { "cosmetic", "skin", "wrap", "charm", "finisher", "killeffect", "kill effect",
	"inventory", "owned", "owns", "unlock", "equip", "playerdata", "item" }

assert(writefile and getgc and hookmetamethod and getnamecallmethod and checkcaller,
	"executor lacks writefile/getgc/hookmetamethod/getnamecallmethod/checkcaller")

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local lp = Players.LocalPlayer
local playerScripts = lp:WaitForChild("PlayerScripts", 10)

local lines = {}
local function log(...)
	local t = table.pack(...)
	for i = 1, t.n do t[i] = tostring(t[i]) end
	lines[#lines + 1] = table.concat(t, " ")
end
local function flush() writefile("rivals_recon.txt", table.concat(lines, "\n")) end

local function matches(s)
	s = string.lower(tostring(s))
	for _, k in KEYWORDS do
		if string.find(s, k, 1, true) then return true end
	end
	return false
end

log("PlaceId", game.PlaceId, "PlaceVersion", game.PlaceVersion, "JobId", game.JobId)

-- 1. Modules and remotes whose path mentions a keyword
log("\n== INSTANCES ==")
local modules = {}
for _, root in { RS, playerScripts } do
	if root then
		for _, inst in root:GetDescendants() do
			local isMod = inst:IsA("ModuleScript")
			local isRemote = inst:IsA("RemoteEvent") or inst:IsA("RemoteFunction") or inst:IsA("UnreliableRemoteEvent")
			if (isMod or isRemote) and matches(inst:GetFullName()) then
				log(inst.ClassName, inst:GetFullName())
				if isMod then modules[#modules + 1] = inst end
			end
		end
	end
end

-- 2. Top-level keys of matching modules (require returns the cached table the game already uses)
log("\n== MODULE KEYS ==")
for _, mod in modules do
	local ok, res = pcall(require, mod)
	log("--", mod:GetFullName(), ok and typeof(res) or ("require failed: " .. tostring(res)))
	if ok and type(res) == "table" then
		local n = 0
		for k, v in res do
			n += 1
			if n > 400 then log("   ...truncated") break end
			log("  ", tostring(k), typeof(v))
		end
	end
end

-- 3. Live Lua functions from game scripts with a keyword in their name
log("\n== GC FUNCTIONS ==")
local seen = 0
for _, v in getgc(false) do
	if type(v) == "function" and islclosure and islclosure(v) then
		local src, name = debug.info(v, "sn")
		if name and name ~= "" and matches(name) and src and not string.find(src, "^=") then
			log(src, name)
			seen += 1
			if seen > 2000 then log("...truncated") break end
		end
	end
end
flush()

-- 4. Remote spy: equip an owned skin / wrap / charm / kill effect now
log("\n== REMOTE SPY (" .. SPY_SECONDS .. "s) ==")
local spying = true
local old
old = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
	if spying and not checkcaller() then
		local m = getnamecallmethod()
		if m == "FireServer" or m == "InvokeServer" then
			local args = table.pack(...)
			local parts = {}
			for i = 1, args.n do
				local a = args[i]
				parts[i] = typeof(a) == "Instance" and a:GetFullName() or (typeof(a) .. ":" .. tostring(a))
			end
			task.spawn(function()
				log(m, self:GetFullName(), table.concat(parts, " | "))
				flush()
			end)
		end
	end
	return old(self, ...)
end))

print("[recon] equip an OWNED cosmetic now; spying for " .. SPY_SECONDS .. "s")
task.delay(SPY_SECONDS, function()
	spying = false -- hook stays installed but inert; rejoin to fully remove
	flush()
	print("[recon] done -> rivals_recon.txt")
end)
