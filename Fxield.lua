-- =========================================================================
-- Fxield - Combined Single-File Script (main.lua)
-- Merged from FXield_Source.zip (20 Lua scripts)
-- Naming normalized to: Fxield
-- Note: Original scripts were split into Shared, Server, and Client modules.
-- =========================================================================


-- -------------------------------------------------------------------------
-- MODULE: Fxield/Shared/Config.lua
-- -------------------------------------------------------------------------
-- Fxield by FxplayzOfficial | Config (shared; server is authoritative for every value here)
return {
	Brand = "Fxield",
	Author = "FxplayzOfficial",
	Version = "1.0.0",

	-- Permissions ---------------------------------------------------------
	AdminUserIds = { 0 },        -- REPLACE 0 with your UserId (FxplayzOfficial). Add more ids as needed.
	CreatorIsAdmin = true,       -- game.CreatorId counts as admin (user-owned places)
	StudioAllAdmins = false,     -- true = everyone is admin inside Studio Play tests ONLY (never in live servers)

	-- Persistence ---------------------------------------------------------
	DataStorePrefix = "Fxield_v1",
	AutosaveSeconds = 60,

	-- Test currency (Fxield's own ledger; never touches the game's real economy)
	CurrencyName = "FX Credits",
	StartingBalance = 0,
	MaxBalance = 1e12,
	MaxLogEntries = 200,

	-- Bulk purchasing -----------------------------------------------------
	MaxQueueEntries = 40,        -- distinct items per batch
	MaxQuantityPerEntry = 100,
	MaxUnitsPerBatch = 500,
	PurchaseChunk = 10,          -- entries processed per progress tick

	-- Placement -----------------------------------------------------------
	MaxPlacedPerBase = 1000,
	MaxPlaceBatch = 50,
	MaxBuildHeight = 200,        -- studs above the base plate
	AnchorPlaced = true,
	MaxBuildSlots = 20,

	-- Bases ---------------------------------------------------------------
	BaseCount = 8,
	BaseSize = Vector3.new(120, 2, 120),
	BaseOrigin = Vector3.new(0, 300, 0),   -- where the base row is generated if you have no FxieldBases folder
	BaseSpacing = 40,

	-- Wires ---------------------------------------------------------------
	MaxWires = 300,
	MaxLabelLength = 40,
	WireTypes = {
		Power  = { Color = Color3.fromRGB(255, 196, 0),  MaxLength = 80 },
		Signal = { Color = Color3.fromRGB(0, 200, 255),  MaxLength = 120 },
		Logic  = { Color = Color3.fromRGB(180, 90, 255), MaxLength = 120 },
	},
	MinWireWidth = 0.1,
	MaxWireWidth = 1.0,

	-- Images --------------------------------------------------------------
	-- Non-admins may only use these asset ids. Admins may add more at runtime (saved).
	AllowedImages = {},
	MaxImageConfigs = 20,

	-- Rate limits: [action] = { perSecond, burst }
	RateDefault = { 5, 10 },
	RateLimits = {
		Purchase_Batch = { 1, 3 },
		Place_Many = { 1, 3 },
		Build_Save = { 0.5, 2 },
		Build_Load = { 0.5, 2 },
		Admin_SetBalance = { 2, 5 },
		Admin_AddBalance = { 2, 5 },
		Image_Validate = { 1, 4 },
	},
}


-- -------------------------------------------------------------------------
-- MODULE: Fxield/Shared/Util.lua
-- -------------------------------------------------------------------------
local Util = {}

function Util.isFiniteNumber(n)
	return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

function Util.isInt(n)
	return Util.isFiniteNumber(n) and n % 1 == 0
end

function Util.packCF(cf)
	local c = { cf:GetComponents() }
	for i, v in ipairs(c) do c[i] = math.round(v * 100000) / 100000 end
	return c
end

-- returns CFrame or nil when the table is not a valid 12-number array
function Util.unpackCF(t)
	if type(t) ~= "table" or #t ~= 12 then return nil end
	for i = 1, 12 do
		if not Util.isFiniteNumber(t[i]) then return nil end
		if math.abs(t[i]) > 1e5 then return nil end
	end
	return CFrame.new(table.unpack(t))
end

function Util.cleanString(s, maxLen)
	if type(s) ~= "string" then return nil end
	s = s:gsub("[%c]", ""):gsub("^%s+", ""):gsub("%s+$", "")
	if #s == 0 or #s > maxLen then return nil end
	return s
end

function Util.formatNumber(n)
	local s = tostring(math.floor(n))
	local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
	return out
end

return Util


-- -------------------------------------------------------------------------
-- MODULE: Fxield/Server/Bases.lua
-- -------------------------------------------------------------------------
-- Base slots: generation, ownership, trust (permission) list, bounds checks.
local Players = game:GetService("Players")
local Config = require(game.ReplicatedStorage.FxieldShared.Config)
local Store = require(script.Parent.Store)
local Logger = require(script.Parent.Logger)

local Bases = { slots = {}, byOwner = {} }
Bases.onClaim = nil     -- function(slot, player)    set by Builds
Bases.onRelease = nil   -- function(slot, player)    set by Builds (runs BEFORE the slot is cleared)

local function makeLabel(part)
	local gui = Instance.new("SurfaceGui")
	gui.Name = "FXOwnerLabel"; gui.Face = Enum.NormalId.Top; gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 20
	local t = Instance.new("TextLabel")
	t.Name = "Text"; t.Size = UDim2.fromScale(1, 1); t.BackgroundTransparency = 1
	t.TextScaled = true; t.Font = Enum.Font.GothamBold; t.TextColor3 = Color3.new(1, 1, 1)
	t.Text = "Fxield base (free)"
	t.Parent = gui; gui.Parent = part
	return t
end

function Bases.init()
	local root = workspace:FindFirstChild("FxieldBases")
	if not root then
		root = Instance.new("Folder"); root.Name = "FxieldBases"; root.Parent = workspace
	end
	local size = Config.BaseSize
	for i = 1, Config.BaseCount do
		local part = root:FindFirstChild("Base_" .. i)
		if not part then
			part = Instance.new("Part")
			part.Name = "Base_" .. i
			part.Size = size
			part.Anchored = true
			part.Material = Enum.Material.SmoothPlastic
			part.Color = Color3.fromRGB(40, 44, 52)
			local x = (i - 1 - (Config.BaseCount - 1) / 2) * (size.X + Config.BaseSpacing)
			part.Position = Config.BaseOrigin + Vector3.new(x, 0, 0)
			part.Parent = root
		end
		local folder = root:FindFirstChild("Slot_" .. i)
		if not folder then folder = Instance.new("Folder"); folder.Name = "Slot_" .. i; folder.Parent = root end
		local placed = folder:FindFirstChild("Placed") or Instance.new("Folder")
		placed.Name = "Placed"; placed.Parent = folder
		local wires = folder:FindFirstChild("Wires") or Instance.new("Folder")
		wires.Name = "Wires"; wires.Parent = folder
		local label = part:FindFirstChild("FXOwnerLabel")
		label = label and label:FindFirstChild("Text") or makeLabel(part)
		part:SetAttribute("SlotId", i)
		Bases.slots[i] = {
			id = i, part = part, folder = folder, placed = placed, wiresFolder = wires, label = label,
			ownerId = nil, ownerName = nil, items = {}, wires = {}, nextItem = 1, nextWire = 1, itemCount = 0, wireCount = 0,
		}
	end
	Logger.info("Bases", Config.BaseCount .. " base slots ready")
end

function Bases.slotOf(player) return Bases.byOwner[player.UserId] end
function Bases.get(id) return Bases.slots[id] end

function Bases.isTrusted(player, slot)
	local prof = Store.get(slot.ownerId)
	return prof ~= nil and prof.Trusted[tostring(player.UserId)] == "build"
end

function Bases.canBuild(player, slot)
	return slot ~= nil and slot.ownerId ~= nil and (slot.ownerId == player.UserId or Bases.isTrusted(player, slot))
end

function Bases.isOwner(player, slot)
	return slot ~= nil and slot.ownerId == player.UserId
end

function Bases.inside(slot, pos)
	local rel = slot.part.CFrame:PointToObjectSpace(pos)
	local half = slot.part.Size / 2
	return math.abs(rel.X) <= half.X and math.abs(rel.Z) <= half.Z
		and rel.Y >= half.Y - 2 and rel.Y <= half.Y + Config.MaxBuildHeight
end

function Bases.claim(player, id)
	if Bases.byOwner[player.UserId] then return false, "you already own a base" end
	local slot = Bases.slots[id]
	if not slot then return false, "invalid slot" end
	if slot.ownerId then return false, "slot taken" end
	slot.ownerId, slot.ownerName = player.UserId, player.Name
	Bases.byOwner[player.UserId] = slot
	slot.part:SetAttribute("OwnerUserId", player.UserId)
	slot.label.Text = player.DisplayName .. "'s base"
	Logger.info("Bases", player.Name .. " claimed slot " .. id)
	if Bases.onClaim then Bases.onClaim(slot, player) end
	local char = player.Character
	if char then char:PivotTo(slot.part.CFrame + Vector3.new(0, slot.part.Size.Y / 2 + 6, 0)) end
	return true, slot
end

function Bases.release(player)
	local slot = Bases.byOwner[player.UserId]
	if not slot then return false, "you do not own a base" end
	if Bases.onRelease then Bases.onRelease(slot, player) end
	Bases.byOwner[player.UserId] = nil
	slot.ownerId, slot.ownerName = nil, nil
	slot.part:SetAttribute("OwnerUserId", nil)
	slot.label.Text = "Fxield base (free)"
	Logger.info("Bases", player.Name .. " released slot " .. slot.id)
	return true
end

function Bases.setTrust(owner, targetUserId, enabled)
	local prof = Store.get(owner.UserId)
	if not prof then return false, "no profile" end
	if type(targetUserId) ~= "number" or targetUserId % 1 ~= 0 or targetUserId == owner.UserId then return false, "invalid user" end
	if enabled then
		local n = 0
		for _ in pairs(prof.Trusted) do n += 1 end
		if n >= 20 and not prof.Trusted[tostring(targetUserId)] then return false, "trust list full (20)" end
		prof.Trusted[tostring(targetUserId)] = "build"
	else
		prof.Trusted[tostring(targetUserId)] = nil
	end
	Store.markDirty(owner.UserId)
	return true
end

function Bases.summary()
	local out = {}
	for i, s in ipairs(Bases.slots) do
		out[i] = { id = i, ownerId = s.ownerId, ownerName = s.ownerName, items = s.itemCount, wires = s.wireCount }
	end
	return out
end

return Bases


-- -------------------------------------------------------------------------
-- MODULE: Fxield/Server/Builds.lua
-- -------------------------------------------------------------------------
-- Save / restore builds (items + images + wires). Stored in the owner's profile.
local Config = require(game.ReplicatedStorage.FxieldShared.Config)
local Util = require(game.ReplicatedStorage.FxieldShared.Util)
local Store = require(script.Parent.Store)
local Bases = require(script.Parent.Bases)
local Placement = require(script.Parent.Placement)
local Wires = require(script.Parent.Wires)
local Images = require(script.Parent.Images)
local Logger = require(script.Parent.Logger)

local Builds = {}

function Builds.serialize(slot)
	local ids = {}
	for id in pairs(slot.items) do table.insert(ids, id) end
	table.sort(ids)
	local idx, items = {}, {}
	for i, id in ipairs(ids) do
		local m = slot.items[id]
		idx[id] = i
		items[i] = { k = m:GetAttribute("FXKey"), cf = Util.packCF(m:GetPivot()), im = Images.collect(m) }
	end
	local wires = {}
	for _, w in pairs(slot.wires) do
		if idx[w.a] and idx[w.b] then
			table.insert(wires, { a = idx[w.a], b = idx[w.b], t = w.type, l = w.label, w = w.width, pa = w.pa, pb = w.pb })
		end
	end
	return { v = 1, items = items, wires = wires, t = os.time() }
end

-- consume=false: items were already paid for (autosave restore)
function Builds.restore(slot, owner, data, consume)
	local report = { placed = 0, missing = {}, imagesSkipped = 0, wiresSkipped = 0 }
	local map = {}
	for i, it in ipairs(data.items or {}) do
		local cf = Util.unpackCF(it.cf)
		if cf then
			local ok, res = Placement.place(slot, owner, it.k, cf, consume)
			if ok then
				map[i] = res
				report.placed += 1
				for _, im in ipairs(it.im or {}) do
					local iok = Images.apply(owner, slot, res, im.p, im.f, im.a)
					if not iok then report.imagesSkipped += 1 end
				end
			else
				report.missing[it.k] = (report.missing[it.k] or 0) + 1
			end
		end
	end
	for _, w in ipairs(data.wires or {}) do
		local a, b = map[w.a], map[w.b]
		local ok = false
		if a and b then
			ok = Wires.connect(slot, owner, { a = a, b = b, type = w.t, label = w.l, width = w.w, pa = w.pa, pb = w.pb }, true)
		end
		if not ok then report.wiresSkipped += 1 end
	end
	return report
end

local function nameOk(name) return Util.cleanString(name, 30) end

function Builds.save(player, name)
	local slot = Bases.slotOf(player)
	if not slot then return false, "claim a base first" end
	name = nameOk(name)
	if not name then return false, "invalid name (1-30 chars)" end
	local prof = Store.get(player.UserId)
	local count = 0
	for k in pairs(prof.Builds) do if k ~= name then count += 1 end end
	if count >= Config.MaxBuildSlots then return false, "build slot limit reached (" .. Config.MaxBuildSlots .. ")" end
	prof.Builds[name] = Builds.serialize(slot)
	Store.markDirty(player.UserId)
	Store.save(player.UserId)
	Logger.info("Builds", player.Name .. " saved build '" .. name .. "'")
	return true, #prof.Builds[name].items
end

-- loading clears the base (items go back to inventory), then places what the inventory can afford
function Builds.load(player, name)
	local slot = Bases.slotOf(player)
	if not slot then return false, "claim a base first" end
	local prof = Store.get(player.UserId)
	local data = prof.Builds[nameOk(name) or ""]
	if not data then return false, "no such build" end
	Placement.clear(slot, true)
	local report = Builds.restore(slot, player, data, true)
	Logger.info("Builds", player.Name .. " loaded '" .. name .. "' placed=" .. report.placed)
	return true, report
end

function Builds.delete(player, name)
	local prof = Store.get(player.UserId)
	name = nameOk(name)
	if not name or not prof.Builds[name] then return false, "no such build" end
	prof.Builds[name] = nil
	Store.markDirty(player.UserId)
	return true
end

function Builds.list(player)
	local prof = Store.get(player.UserId)
	local out = {}
	for name, b in pairs(prof.Builds) do table.insert(out, { name = name, items = #b.items, wires = #b.wires, t = b.t }) end
	table.sort(out, function(a, b) return a.name < b.name end)
	return out
end

-- hooks: autosave on release, restore on claim (items already paid for => consume=false)
function Builds.hook()
	Bases.onRelease = function(slot, player)
		local prof = Store.get(player.UserId)
		if prof then
			prof.Autosave = Builds.serialize(slot)
			Store.markDirty(player.UserId)
		end
		Placement.clear(slot, false)
	end
	Bases.onClaim = function(slot, player)
		local prof = Store.get(player.UserId)
		if prof and prof.Autosave then
			local report = Builds.restore(slot, player, prof.Autosave, false)
			Logger.info("Builds", string.format("%s autosave restored: %d items", player.Name, report.placed))
		end
	end
end

return Builds


-- -------------------------------------------------------------------------
-- MODULE: Fxield/Server/Catalog.lua
-- -------------------------------------------------------------------------
-- Indexes every purchasable in Workspace.Purchasables (folders that hold ItemName + Price + Model).
local Catalog = {}
local entries, byKey, list = {}, {}, {}

local function relPath(inst, root)
	local parts = {}
	while inst and inst ~= root do
		table.insert(parts, 1, inst.Name)
		inst = inst.Parent
	end
	return table.concat(parts, "/")
end

function Catalog.build()
	entries, byKey, list = {}, {}, {}
	local root = workspace:WaitForChild("Purchasables", 30)
	if not root then warn("[Fxield] Workspace.Purchasables not found; catalogue is empty") return 0 end
	for _, inst in ipairs(root:GetDescendants()) do
		if inst:IsA("Folder") then
			local name, price, model = inst:FindFirstChild("ItemName"), inst:FindFirstChild("Price"), inst:FindFirstChild("Model")
			if name and name:IsA("StringValue") and price and price:IsA("IntValue") and model and model:IsA("Model") then
				local typ, desc = inst:FindFirstChild("Type"), inst:FindFirstChild("Description")
				local key = relPath(inst, root)
				local e = {
					key = key, name = name.Value, price = price.Value,
					category = inst.Parent and inst.Parent.Name or "Misc",
					itemType = typ and typ.Value or "",
					description = desc and desc.Value or "",
					model = model,
				}
				byKey[key] = e
				table.insert(entries, e)
			end
		end
	end
	table.sort(entries, function(a, b) return a.name:lower() < b.name:lower() end)
	for _, e in ipairs(entries) do
		table.insert(list, { key = e.key, name = e.name, price = e.price, category = e.category, itemType = e.itemType, description = e.description })
	end
	return #entries
end

function Catalog.get(key) return byKey[key] end
function Catalog.list() return list end  -- client-safe (no instances)

return Catalog


-- -------------------------------------------------------------------------
-- MODULE: Fxield/Server/Images.lua
-- -------------------------------------------------------------------------
-- Custom images: allowlist + asset-type validation, applied as Decals on placed items.
local MarketplaceService = game:GetService("MarketplaceService")
local Config = require(game.ReplicatedStorage.FxieldShared.Config)
local Util = require(game.ReplicatedStorage.FxieldShared.Util)
local Store = require(script.Parent.Store)
local Permissions = require(script.Parent.Permissions)
local Logger = require(script.Parent.Logger)

local Images = {}
local validated = {}   -- [assetId] = true/false
local FACES = { Front = true, Back = true, Top = true, Bottom = true, Left = true, Right = true }
local MAX_DECALS_PER_ITEM = 6

local function inList(id)
	for _, v in ipairs(Config.AllowedImages) do if v == id then return true end end
	for _, v in ipairs(Store.global().AllowedImages) do if v == id then return true end end
	return false
end

function Images.isAllowed(player, id)
	return Permissions.isAdmin(player) or inList(id)
end

-- asset must exist and be an Image (1) or Decal (13)
function Images.validate(id)
	if not Util.isInt(id) or id <= 0 or id > 1e14 then return false, "invalid asset id" end
	if validated[id] ~= nil then return validated[id], validated[id] and nil or "not an image asset" end
	local ok, res = pcall(function() return MarketplaceService:GetProductInfo(id, Enum.InfoType.Asset) end)
	if not ok then return false, "asset lookup failed" end
	local good = res.AssetTypeId == 1 or res.AssetTypeId == 13
	validated[id] = good
	return good, good and nil or "not an image asset"
end

function Images.apply(player, slot, itemId, partName, face, assetId, skipAllowCheck)
	local model = slot.items[itemId]
	if not model then return false, "no such item" end
	if type(face) ~= "string" or not FACES[face] then return false, "invalid face" end
	if not skipAllowCheck and not Images.isAllowed(player, assetId) then return false, "image not on the allowed list" end
	local okv, err = Images.validate(assetId)
	if not okv then return false, err end
	local part
	if partName then
		if type(partName) ~= "string" then return false, "invalid part" end
		part = model:FindFirstChild(partName, true)
	else
		part = model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart", true)
	end
	if not part or not part:IsA("BasePart") then return false, "no such part" end
	local existing = part:FindFirstChild("FXImage_" .. face)
	if not existing then
		local count = 0
		for _, d in ipairs(model:GetDescendants()) do
			if d:IsA("Decal") and d.Name:sub(1, 8) == "FXImage_" then count += 1 end
		end
		if count >= MAX_DECALS_PER_ITEM then return false, "image limit per item reached" end
		existing = Instance.new("Decal")
		existing.Name = "FXImage_" .. face
		existing.Face = Enum.NormalId[face]
		existing.Parent = part
	end
	existing.Texture = "rbxassetid://" .. assetId
	existing:SetAttribute("AssetId", assetId)
	Logger.info("Images", string.format("%s applied %d to item %d (%s)", player.Name, assetId, itemId, face))
	return true
end

function Images.clear(slot, itemId, face)
	local model = slot.items[itemId]
	if not model then return false, "no such item" end
	local n = 0
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("Decal") and d.Name:sub(1, 8) == "FXImage_" and (face == nil or d.Name == "FXImage_" .. face) then
			d:Destroy(); n += 1
		end
	end
	return true, n
end

-- list of {p=partName, f=face, a=assetId} for serialization
function Images.collect(model)
	local out = {}
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("Decal") and d.Name:sub(1, 8) == "FXImage_" then
			table.insert(out, { p = d.Parent.Name, f = d.Name:sub(9), a = d:GetAttribute("AssetId") })
		end
	end
	return out
end

-- named presets (profile-saved)
function Images.saveConfig(player, name, assetId)
	local prof = Store.get(player.UserId)
	if not prof then return false, "no profile" end
	name = Util.cleanString(name, 24)
	if not name then return false, "invalid name" end
	if not Images.isAllowed(player, assetId) then return false, "image not on the allowed list" end
	local okv, err = Images.validate(assetId)
	if not okv then return false, err end
	local n = 0
	for k in pairs(prof.Images) do if k ~= name then n += 1 end end
	if n >= Config.MaxImageConfigs then return false, "image preset limit reached" end
	prof.Images[name] = assetId
	Store.markDirty(player.UserId)
	return true
end

function Images.configs(player)
	local prof = Store.get(player.UserId)
	return prof and prof.Images or {}
end

function Images.adminAllow(player, assetId)
	if not Permissions.isAdmin(player) then return false, "admin only" end
	local okv, err = Images.validate(assetId)
	if not okv then return false, err end
	local list = Store.global().AllowedImages
	if not inList(assetId) then
		if #list >= 200 then return false, "allowlist full" end
		table.insert(list, assetId)
		Store.saveGlobal()
	end
	Logger.info("Images", player.Name .. " allowlisted " .. assetId)
	return true
end

return Images


-- -------------------------------------------------------------------------
-- MODULE: Fxield/Server/Inventory.lua
-- -------------------------------------------------------------------------
-- Owned-but-unplaced items, stored on the base owner's profile.
local Store = require(script.Parent.Store)
local Inventory = {}

function Inventory.count(userId, key)
	local p = Store.get(userId)
	return p and (p.Inventory[key] or 0) or 0
end

function Inventory.add(userId, key, n)
	local p = Store.get(userId)
	if not p then return false end
	p.Inventory[key] = (p.Inventory[key] or 0) + n
	Store.markDirty(userId)
	return true
end

function Inventory.take(userId, key, n)
	local p = Store.get(userId)
	if not p or (p.Inventory[key] or 0) < n then return false end
	local left = p.Inventory[key] - n
	p.Inventory[key] = left > 0 and left or nil
	Store.markDirty(userId)
	return true
end

function Inventory.all(userId)
	local p = Store.get(userId)
	local out = {}
	if p then for k, v in pairs(p.Inventory) do out[k] = v end end
	return out
end

return Inventory


-- -------------------------------------------------------------------------
-- MODULE: Fxield/Server/Logger.lua
-- -------------------------------------------------------------------------
local Logger = {}
local buffer, MAX = {}, 300

local function push(level, cat, msg, data)
	local e = { t = os.time(), level = level, cat = cat, msg = msg, data = data }
	table.insert(buffer, e)
	if #buffer > MAX then table.remove(buffer, 1) end
	local line = string.format("[Fxield][%s][%s] %s", level, cat, tostring(msg))
	if level == "ERROR" or level == "WARN" then warn(line) else print(line) end
end

function Logger.info(cat, msg, data) push("INFO", cat, msg, data) end
function Logger.warn(cat, msg, data) push("WARN", cat, msg, data) end
function Logger.error(cat, msg, data) push("ERROR", cat, msg, data) end

function Logger.recent(n)
	local out, start = {}, math.max(1, #buffer - (n or 50) + 1)
	for i = start, #buffer do
		local e = buffer[i]
		table.insert(out, { t = e.t, level = e.level, cat = e.cat, msg = e.msg })
	end
	return out
end

return Logger


-- -------------------------------------------------------------------------
-- MODULE: Fxield/Server/Net.lua
-- -------------------------------------------------------------------------
-- Single validated entry point: RemoteFunction "Call"(action, payload) + RemoteEvent "Push"(event, data).
-- Every action: rate limited, pcall-wrapped, admin-gated where needed, inputs validated on the server.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local Config = require(RS.FxieldShared.Config)
local Util = require(RS.FxieldShared.Util)
local Logger = require(script.Parent.Logger)
local RateLimiter = require(script.Parent.RateLimiter)
local Permissions = require(script.Parent.Permissions)
local Store = require(script.Parent.Store)
local Wallet = require(script.Parent.Wallet)
local Catalog = require(script.Parent.Catalog)
local Inventory = require(script.Parent.Inventory)
local Purchasing = require(script.Parent.Purchasing)
local Bases = require(script.Parent.Bases)
local Placement = require(script.Parent.Placement)
local Builds = require(script.Parent.Builds)
local Wires = require(script.Parent.Wires)
local Images = require(script.Parent.Images)

local Net = {}
local actions = {}
local Call, Push

local function ok(t) t = t or {}; t.ok = true; return t end
local function fail(msg) return { ok = false, err = msg } end

local function def(name, adminOnly, fn) actions[name] = { admin = adminOnly, fn = fn } end

local function targetSlot(player, p)
	local slot
	if p.slot ~= nil then
		if not Util.isInt(p.slot) then return nil, "invalid slot" end
		slot = Bases.get(p.slot)
	else
		slot = Bases.slotOf(player)
	end
	if not slot or not Bases.canBuild(player, slot) then return nil, "no build permission for that base" end
	return slot
end

-- owners may touch anything in their base; trusted builders only what they placed
local function mayTouch(player, slot, itemId)
	local m = slot.items[itemId]
	if not m then return false, "no such item" end
	if Bases.isOwner(player, slot) or m:GetAttribute("FXPlacedBy") == player.UserId then return true end
	return false, "you can only change items you placed"
end

-- Session --------------------------------------------------------------------
def("Init", false, function(player)
	local wt = {}
	for name, c in pairs(Config.WireTypes) do wt[name] = { Color = c.Color, MaxLength = c.MaxLength } end
	local slot = Bases.slotOf(player)
	return ok({
		brand = Config.Brand, author = Config.Author, version = Config.Version,
		isAdmin = Permissions.isAdmin(player), balance = Wallet.balance(player.UserId), currency = Config.CurrencyName,
		inventory = Inventory.all(player.UserId), slotId = slot and slot.id or nil,
		persistent = Store.isPersistent(player.UserId), wireTypes = wt,
		limits = { maxQueue = Config.MaxQueueEntries, maxQty = Config.MaxQuantityPerEntry, maxLabel = Config.MaxLabelLength,
			minWidth = Config.MinWireWidth, maxWidth = Config.MaxWireWidth, maxPlaceBatch = Config.MaxPlaceBatch },
	})
end)

def("Catalog_List", false, function() return ok({ items = Catalog.list() }) end)
def("Inventory_Get", false, function(player) return ok({ inventory = Inventory.all(player.UserId), balance = Wallet.balance(player.UserId) }) end)

-- Purchasing -----------------------------------------------------------------
def("Purchase_Batch", false, function(player, p)
	local good, res = Purchasing.batch(player, p.entries, function(done, total)
		Push:FireClient(player, "PurchaseProgress", { done = done, total = total })
	end)
	if not good then return fail(res) end
	res.balance = Wallet.balance(player.UserId)
	res.inventory = Inventory.all(player.UserId)
	return ok(res)
end)

-- Bases ----------------------------------------------------------------------
def("Base_List", false, function(player)
	local mine = Bases.slotOf(player)
	local prof = Store.get(player.UserId)
	return ok({ slots = Bases.summary(), mine = mine and mine.id or nil, trusted = prof.Trusted })
end)
def("Base_Claim", false, function(player, p)
	if not Util.isInt(p.slot) then return fail("invalid slot") end
	local good, res = Bases.claim(player, p.slot)
	if not good then return fail(res) end
	return ok({ slotId = res.id, inventory = Inventory.all(player.UserId) })
end)
def("Base_Release", false, function(player)
	local good, err = Bases.release(player)
	if not good then return fail(err) end
	return ok({ inventory = Inventory.all(player.UserId) })
end)
def("Base_Trust", false, function(player, p)
	if not Bases.slotOf(player) then return fail("claim a base first") end
	local good, err = Bases.setTrust(player, p.userId, p.enabled == true)
	if not good then return fail(err) end
	return ok()
end)
def("Base_Items", false, function(player, p)
	local slot, err = targetSlot(player, p)
	if not slot then return fail(err) end
	return ok({ items = Placement.list(slot), wires = Wires.list(slot) })
end)

-- Placement ------------------------------------------------------------------
def("Place_Item", false, function(player, p)
	local slot, err = targetSlot(player, p)
	if not slot then return fail(err) end
	local cf = Util.unpackCF(p.cf)
	if not cf then return fail("invalid transform") end
	local good, res = Placement.place(slot, player, p.key, cf, true)
	if not good then return fail(res) end
	return ok({ id = res, inventory = Inventory.all(slot.ownerId) })
end)
def("Place_Many", false, function(player, p)
	local slot, err = targetSlot(player, p)
	if not slot then return fail(err) end
	if type(p.items) ~= "table" or #p.items < 1 or #p.items > Config.MaxPlaceBatch then return fail("1-" .. Config.MaxPlaceBatch .. " items per batch") end
	local results, placed = Placement.placeMany(slot, player, p.items)
	return ok({ results = results, placed = placed, inventory = Inventory.all(slot.ownerId) })
end)
def("Place_Move", false, function(player, p)
	local slot, err = targetSlot(player, p)
	if not slot then return fail(err) end
	if not Util.isInt(p.id) then return fail("invalid item") end
	local may, why = mayTouch(player, slot, p.id)
	if not may then return fail(why) end
	local cf = Util.unpackCF(p.cf)
	if not cf then return fail("invalid transform") end
	local good, e2 = Placement.move(slot, p.id, cf)
	if not good then return fail(e2) end
	return ok()
end)
def("Place_Remove", false, function(player, p)
	local slot, err = targetSlot(player, p)
	if not slot then return fail(err) end
	if type(p.ids) ~= "table" or #p.ids < 1 or #p.ids > Config.MaxPlaceBatch then return fail("invalid ids") end
	local removed = 0
	for _, id in ipairs(p.ids) do
		if Util.isInt(id) and mayTouch(player, slot, id) and Placement.remove(slot, id) then removed += 1 end
	end
	return ok({ removed = removed, inventory = Inventory.all(slot.ownerId) })
end)
def("Place_Clear", false, function(player)
	local slot = Bases.slotOf(player)
	if not slot then return fail("claim a base first") end
	local n = Placement.clear(slot, true)
	return ok({ removed = n, inventory = Inventory.all(player.UserId) })
end)

-- Builds ---------------------------------------------------------------------
def("Build_Save", false, function(player, p)
	local good, res = Builds.save(player, p.name)
	if not good then return fail(res) end
	return ok({ items = res, builds = Builds.list(player) })
end)
def("Build_Load", false, function(player, p)
	local good, res = Builds.load(player, p.name)
	if not good then return fail(res) end
	return ok({ report = res, inventory = Inventory.all(player.UserId) })
end)
def("Build_Delete", false, function(player, p)
	local good, res = Builds.delete(player, p.name)
	if not good then return fail(res) end
	return ok({ builds = Builds.list(player) })
end)
def("Build_List", false, function(player) return ok({ builds = Builds.list(player) }) end)

-- Wires ----------------------------------------------------------------------
def("Wire_Connect", false, function(player, p)
	local slot, err = targetSlot(player, p)
	if not slot then return fail(err) end
	if not Util.isInt(p.a) or not Util.isInt(p.b) or type(p.type) ~= "string" then return fail("invalid wire") end
	if p.label ~= nil and type(p.label) ~= "string" then return fail("invalid label") end
	local good, res = Wires.connect(slot, player, { a = p.a, b = p.b, type = p.type, label = p.label, width = p.width, pa = p.pa, pb = p.pb }, false)
	if not good then return fail(res) end
	return ok({ wire = res })
end)
def("Wire_Remove", false, function(player, p)
	local slot, err = targetSlot(player, p)
	if not slot then return fail(err) end
	if not Util.isInt(p.id) then return fail("invalid wire") end
	local good, e2 = Wires.remove(slot, p.id)
	if not good then return fail(e2) end
	return ok()
end)

-- Images ---------------------------------------------------------------------
def("Image_Validate", false, function(player, p)
	if not Util.isInt(p.assetId) then return fail("invalid asset id") end
	local allowed = Images.isAllowed(player, p.assetId)
	local good, err = Images.validate(p.assetId)
	return ok({ valid = good, allowed = allowed, reason = err })
end)
def("Image_Apply", false, function(player, p)
	local slot, err = targetSlot(player, p)
	if not slot then return fail(err) end
	if not Util.isInt(p.id) or not Util.isInt(p.assetId) then return fail("invalid request") end
	local may, why = mayTouch(player, slot, p.id)
	if not may then return fail(why) end
	local good, e2 = Images.apply(player, slot, p.id, p.part, p.face, p.assetId)
	if not good then return fail(e2) end
	return ok()
end)
def("Image_Clear", false, function(player, p)
	local slot, err = targetSlot(player, p)
	if not slot then return fail(err) end
	if not Util.isInt(p.id) then return fail("invalid item") end
	local may, why = mayTouch(player, slot, p.id)
	if not may then return fail(why) end
	local good, n = Images.clear(slot, p.id, type(p.face) == "string" and p.face or nil)
	if not good then return fail(n) end
	return ok({ cleared = n })
end)
def("Image_SaveConfig", false, function(player, p)
	if not Util.isInt(p.assetId) then return fail("invalid asset id") end
	local good, err = Images.saveConfig(player, p.name, p.assetId)
	if not good then return fail(err) end
	return ok({ configs = Images.configs(player) })
end)
def("Image_Configs", false, function(player) return ok({ configs = Images.configs(player) }) end)

-- Money / Admin --------------------------------------------------------------
def("Wallet_Get", false, function(player) return ok({ balance = Wallet.balance(player.UserId) }) end)
def("Wallet_Log", false, function(player) return ok({ log = Wallet.log(player.UserId, 40) }) end)

def("Admin_Players", true, function()
	local out = {}
	for _, pl in ipairs(Players:GetPlayers()) do
		if Store.get(pl.UserId) then table.insert(out, { userId = pl.UserId, name = pl.Name, balance = Wallet.balance(pl.UserId) }) end
	end
	return ok({ players = out })
end)
def("Admin_SetBalance", true, function(player, p)
	local target = Util.isInt(p.userId) and Players:GetPlayerByUserId(p.userId)
	if not target then return fail("target player is not in this server") end
	local reason = Util.cleanString(p.reason or "admin set", 80) or "admin set"
	local good, res = Wallet.adminSet(player.UserId, target.UserId, p.amount, reason)
	if not good then return fail(res) end
	return ok({ balance = res })
end)
def("Admin_AddBalance", true, function(player, p)
	local target = Util.isInt(p.userId) and Players:GetPlayerByUserId(p.userId)
	if not target then return fail("target player is not in this server") end
	local reason = Util.cleanString(p.reason or "admin add", 80) or "admin add"
	local good, res = Wallet.adminAdd(player.UserId, target.UserId, p.amount, reason)
	if not good then return fail(res) end
	return ok({ balance = res })
end)
def("Admin_TargetLog", true, function(player, p)
	if not Util.isInt(p.userId) or not Store.get(p.userId) then return fail("target not in this server") end
	return ok({ log = Wallet.log(p.userId, 60) })
end)
def("Admin_Logs", true, function() return ok({ logs = Logger.recent(80) }) end)
def("Admin_AllowImage", true, function(player, p)
	if not Util.isInt(p.assetId) then return fail("invalid asset id") end
	local good, err = Images.adminAllow(player, p.assetId)
	if not good then return fail(err) end
	return ok()
end)

function Net.start()
	local folder = Instance.new("Folder")
	folder.Name = "FxieldRemotes"
	Call = Instance.new("RemoteFunction"); Call.Name = "Call"; Call.Parent = folder
	Push = Instance.new("RemoteEvent"); Push.Name = "Push"; Push.Parent = folder
	folder.Parent = RS

	Call.OnServerInvoke = function(player, action, payload)
		if type(action) ~= "string" then return fail("bad request") end
		local a = actions[action]
		if not a then return fail("unknown action") end
		if type(payload) ~= "table" then payload = {} end
		local rl = Config.RateLimits[action] or Config.RateDefault
		if not RateLimiter.allow(player, action, rl[1], rl[2]) then return fail("slow down (rate limited)") end
		if a.admin and not Permissions.isAdmin(player) then
			Logger.warn("Net", string.format("%s (%d) attempted admin action %s", player.Name, player.UserId, action))
			return fail("administrators only")
		end
		if not Store.get(player.UserId) then return fail("your data is still loading") end
		local good, res = pcall(a.fn, player, payload)
		if not good then
			Logger.error("Net", action .. " failed for " .. player.Name .. ": " .. tostring(res))
			return fail("internal error")
		end
		return res
	end

	Wallet.Changed.Event:Connect(function(userId, balance)
		local pl = Players:GetPlayerByUserId(userId)
		if pl then Push:FireClient(pl, "Balance", { balance = balance }) end
	end)
end

return Net


-- -------------------------------------------------------------------------
-- MODULE: Fxield/Server/Permissions.lua
-- -------------------------------------------------------------------------
local RunService = game:GetService("RunService")
local Config = require(game.ReplicatedStorage:WaitForChild("FxieldShared"):WaitForChild("Config"))

local Permissions = {}
local adminSet = {}
for _, id in ipairs(Config.AdminUserIds) do if id ~= 0 then adminSet[id] = true end end

function Permissions.isAdmin(player)
	if adminSet[player.UserId] then return true end
	if Config.CreatorIsAdmin and game.CreatorType == Enum.CreatorType.User and game.CreatorId == player.UserId then
		return true
	end
	if Config.StudioAllAdmins and RunService:IsStudio() then return true end
	return false
end

return Permissions


-- -------------------------------------------------------------------------
-- MODULE: Fxield/Server/Placement.lua
-- -------------------------------------------------------------------------
-- Server-authoritative placement. Items are spent from the BASE OWNER's inventory (builders use the owner's stock).
local Config = require(game.ReplicatedStorage.FxieldShared.Config)
local Util = require(game.ReplicatedStorage.FxieldShared.Util)
local Catalog = require(script.Parent.Catalog)
local Bases = require(script.Parent.Bases)
local Inventory = require(script.Parent.Inventory)
local Wires = require(script.Parent.Wires)
local Logger = require(script.Parent.Logger)

local Placement = {}

local function validateCF(slot, cf)
	if typeof(cf) ~= "CFrame" then return false, "invalid transform" end
	if not Bases.inside(slot, cf.Position) then return false, "outside your base" end
	return true
end

-- consume=false is used when restoring items that were already paid for (autosave)
function Placement.place(slot, placer, key, cf, consume)
	if type(key) ~= "string" then return false, "invalid item" end
	local entry = Catalog.get(key)
	if not entry then return false, "unknown item" end
	local ok, err = validateCF(slot, cf)
	if not ok then return false, err end
	if slot.itemCount >= Config.MaxPlacedPerBase then return false, "base item limit reached" end
	if consume ~= false and not Inventory.take(slot.ownerId, key, 1) then return false, "none left in inventory: " .. entry.name end

	local model = entry.model:Clone()
	model.Name = entry.name
	local id = slot.nextItem
	slot.nextItem += 1
	model:SetAttribute("FXItemId", id)
	model:SetAttribute("FXKey", key)
	model:SetAttribute("FXPlacedBy", placer and placer.UserId or slot.ownerId)
	if Config.AnchorPlaced then
		for _, d in ipairs(model:GetDescendants()) do
			if d:IsA("BasePart") then d.Anchored = true end
		end
	end
	model:PivotTo(cf)
	model.Parent = slot.placed
	slot.items[id] = model
	slot.itemCount += 1
	model.Destroying:Once(function()
		if slot.items[id] == model then
			slot.items[id] = nil
			slot.itemCount -= 1
		end
	end)
	return true, id
end

function Placement.placeMany(slot, placer, list)
	local results, placed = {}, 0
	for i, e in ipairs(list) do
		local cf = Util.unpackCF(e.cf)
		local ok, res = false, "invalid transform"
		if cf then ok, res = Placement.place(slot, placer, e.key, cf, true) end
		results[i] = { ok = ok, id = ok and res or nil, err = (not ok) and res or nil }
		if ok then placed += 1 end
	end
	return results, placed
end

function Placement.move(slot, itemId, cf)
	local model = slot.items[itemId]
	if not model then return false, "no such item" end
	local ok, err = validateCF(slot, cf)
	if not ok then return false, err end
	model:PivotTo(cf)
	Wires.refreshForItem(slot, itemId)
	return true
end

-- returns the item to the OWNER's inventory
function Placement.remove(slot, itemId)
	local model = slot.items[itemId]
	if not model then return false, "no such item" end
	Wires.removeForItem(slot, itemId)
	local key = model:GetAttribute("FXKey")
	slot.items[itemId] = nil
	slot.itemCount -= 1
	model:Destroy()
	Inventory.add(slot.ownerId, key, 1)
	return true
end

function Placement.clear(slot, refund)
	local ids = {}
	for id in pairs(slot.items) do table.insert(ids, id) end
	for _, id in ipairs(ids) do
		local model = slot.items[id]
		if model then
			Wires.removeForItem(slot, id)
			local key = model:GetAttribute("FXKey")
			slot.items[id] = nil
			slot.itemCount -= 1
			model:Destroy()
			if refund then Inventory.add(slot.ownerId, key, 1) end
		end
	end
	slot.nextItem = 1
	slot.nextWire = 1
	return #ids
end

function Placement.list(slot)
	local out = {}
	for id, m in pairs(slot.items) do
		table.insert(out, { id = id, key = m:GetAttribute("FXKey"), name = m.Name, cf = Util.packCF(m:GetPivot()), by = m:GetAttribute("FXPlacedBy") })
	end
	table.sort(out, function(a, b) return a.id < b.id end)
	return out
end

return Placement


-- -------------------------------------------------------------------------
-- MODULE: Fxield/Server/Purchasing.lua
-- -------------------------------------------------------------------------
-- Bulk purchasing: validated batches, charged per entry from the FX ledger, granted to inventory.
local Config = require(game.ReplicatedStorage.FxieldShared.Config)
local Util = require(game.ReplicatedStorage.FxieldShared.Util)
local Catalog = require(script.Parent.Catalog)
local Wallet = require(script.Parent.Wallet)
local Inventory = require(script.Parent.Inventory)
local Logger = require(script.Parent.Logger)

local Purchasing = {}
local busy = {}

-- entries: { {key=string, qty=int}, ... }; progress(done, total) is optional
function Purchasing.batch(player, entries, progress)
	if busy[player] then return false, "a purchase is already in progress" end
	if type(entries) ~= "table" or #entries < 1 or #entries > Config.MaxQueueEntries then
		return false, "queue must have 1-" .. Config.MaxQueueEntries .. " entries"
	end
	local merged, order, units = {}, {}, 0
	for _, e in ipairs(entries) do
		if type(e) ~= "table" or type(e.key) ~= "string" or not Util.isInt(e.qty) or e.qty < 1 or e.qty > Config.MaxQuantityPerEntry then
			return false, "invalid queue entry"
		end
		if not Catalog.get(e.key) then return false, "unknown item in queue" end
		if not merged[e.key] then merged[e.key] = 0; table.insert(order, e.key) end
		merged[e.key] += e.qty
		units += e.qty
	end
	if units > Config.MaxUnitsPerBatch then return false, "too many units (max " .. Config.MaxUnitsPerBatch .. ")" end

	busy[player] = true
	local results, spent, bought = {}, 0, 0
	local ok, err = pcall(function()
		for i, key in ipairs(order) do
			local entry, qty = Catalog.get(key), merged[key]
			local cost = entry.price * qty
			local paid, res = Wallet.apply(player.UserId, -cost, "PURCHASE", entry.name .. " x" .. qty, player.UserId)
			if paid then
				Inventory.add(player.UserId, key, qty)
				spent += cost; bought += qty
				results[i] = { key = key, name = entry.name, qty = qty, cost = cost, ok = true }
			else
				results[i] = { key = key, name = entry.name, qty = qty, cost = cost, ok = false, err = res }
			end
			if progress and (i % Config.PurchaseChunk == 0 or i == #order) then
				progress(i, #order)
				task.wait()
			end
		end
	end)
	busy[player] = nil
	if not ok then
		Logger.error("Purchasing", "batch crashed for " .. player.Name .. ": " .. tostring(err))
		return false, "internal error (partial results may have applied; check your log)"
	end
	Logger.info("Purchasing", string.format("%s batch: %d units, %d spent", player.Name, bought, spent))
	return true, { results = results, spent = spent, units = bought }
end

function Purchasing.release(player) busy[player] = nil end

return Purchasing


-- -------------------------------------------------------------------------
-- MODULE: Fxield/Server/RateLimiter.lua
-- -------------------------------------------------------------------------
local RateLimiter = {}
local buckets = {}

-- token bucket: refills `rate` tokens/second up to `burst`
function RateLimiter.allow(player, key, rate, burst)
	local b = buckets[player]
	if not b then b = {}; buckets[player] = b end
	local now = os.clock()
	local k = b[key]
	if not k then k = { tokens = burst, t = now }; b[key] = k end
	k.tokens = math.min(burst, k.tokens + (now - k.t) * rate)
	k.t = now
	if k.tokens >= 1 then
		k.tokens -= 1
		return true
	end
	return false
end

function RateLimiter.clear(player) buckets[player] = nil end

return RateLimiter


-- -------------------------------------------------------------------------
-- MODULE: Fxield/Server/Store.lua
-- -------------------------------------------------------------------------
-- DataStore persistence with retries, autosave, and a "volatile" fallback that never overwrites saved data.
local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local Config = require(game.ReplicatedStorage.FxieldShared.Config)
local Logger = require(script.Parent.Logger)

local Store = {}
local profiles = {}        -- [userId] = profile
local globalData = { AllowedImages = {} }
local globalVolatile = false

local profileDS, globalDS
pcall(function()
	profileDS = DataStoreService:GetDataStore(Config.DataStorePrefix .. "_Profiles")
	globalDS = DataStoreService:GetDataStore(Config.DataStorePrefix .. "_Global")
end)

local function retry(fn)
	local lastErr
	for i = 1, 3 do
		local ok, res = pcall(fn)
		if ok then return true, res end
		lastErr = res
		task.wait(i)
	end
	return false, lastErr
end

local function defaultProfile()
	return {
		V = 1,
		Balance = Config.StartingBalance,
		Log = {},
		TxCounter = 0,
		Inventory = {},   -- [catalogKey] = count of owned-but-unplaced items
		Trusted = {},     -- [tostring(userId)] = "build"
		Builds = {},      -- [name] = build table
		Autosave = nil,   -- build table saved when the owner leaves
		Images = {},      -- [configName] = assetId
	}
end

local function merge(base, saved)
	for k, v in pairs(saved) do base[k] = v end
	return base
end

function Store.load(userId)
	if profiles[userId] then return profiles[userId] end
	local profile = defaultProfile()
	profile.Volatile = false
	if not profileDS then
		profile.Volatile = true
		Logger.warn("Store", "DataStore unavailable; profile for " .. userId .. " is NOT persistent")
	else
		local ok, res = retry(function() return profileDS:GetAsync("u_" .. userId) end)
		if ok then
			if res then merge(profile, res) end
		else
			profile.Volatile = true   -- do not save: we could not read, so saving could erase real data
			Logger.error("Store", "Load failed for " .. userId .. ": " .. tostring(res))
		end
	end
	profile.Dirty = false
	profiles[userId] = profile
	return profile
end

function Store.get(userId) return profiles[userId] end

function Store.markDirty(userId)
	local p = profiles[userId]
	if p then p.Dirty = true end
end

local function serialize(profile)
	local copy = {}
	for k, v in pairs(profile) do
		if k ~= "Volatile" and k ~= "Dirty" then copy[k] = v end
	end
	return copy
end

function Store.save(userId)
	local p = profiles[userId]
	if not p or p.Volatile or not profileDS then return false end
	local snapshot = serialize(p)
	local ok, err = retry(function()
		return profileDS:UpdateAsync("u_" .. userId, function() return snapshot end)
	end)
	if ok then p.Dirty = false else Logger.error("Store", "Save failed for " .. userId .. ": " .. tostring(err)) end
	return ok
end

function Store.release(userId)
	Store.save(userId)
	profiles[userId] = nil
end

-- Global data (admin-approved image allowlist) ------------------------------
function Store.loadGlobal()
	if not globalDS then globalVolatile = true; return end
	local ok, res = retry(function() return globalDS:GetAsync("global") end)
	if ok and res then globalData = merge(globalData, res) elseif not ok then globalVolatile = true end
end

function Store.global() return globalData end

function Store.saveGlobal()
	if globalVolatile or not globalDS then return false end
	local snapshot = globalData
	local ok = retry(function() return globalDS:UpdateAsync("global", function() return snapshot end) end)
	return ok
end

function Store.start()
	Store.loadGlobal()
	task.spawn(function()
		while true do
			task.wait(Config.AutosaveSeconds)
			for userId, p in pairs(profiles) do
				if p.Dirty then Store.save(userId) end
			end
		end
	end)
	game:BindToClose(function()
		for userId in pairs(profiles) do Store.save(userId) end
		Store.saveGlobal()
	end)
end

function Store.isPersistent(userId)
	local p = profiles[userId]
	return p ~= nil and not p.Volatile
end

return Store


-- -------------------------------------------------------------------------
-- MODULE: Fxield/Server/Wallet.lua
-- -------------------------------------------------------------------------
-- Test-currency ledger. Every mutation is validated here, on the server, and written to the transaction log.
local Config = require(game.ReplicatedStorage.FxieldShared.Config)
local Util = require(game.ReplicatedStorage.FxieldShared.Util)
local Store = require(script.Parent.Store)
local Logger = require(script.Parent.Logger)

local Wallet = {}
Wallet.Changed = Instance.new("BindableEvent")

local function profile(userId) return Store.get(userId) end

function Wallet.balance(userId)
	local p = profile(userId)
	return p and p.Balance or 0
end

local function record(p, kind, delta, reason, actor)
	p.TxCounter += 1
	table.insert(p.Log, {
		id = p.TxCounter, t = os.time(), kind = kind, delta = delta,
		bal = p.Balance, reason = reason, actor = actor,
	})
	while #p.Log > Config.MaxLogEntries do table.remove(p.Log, 1) end
end

-- delta may be negative. Returns ok, errOrNewBalance
function Wallet.apply(userId, delta, kind, reason, actor)
	local p = profile(userId)
	if not p then return false, "no profile" end
	if not Util.isInt(delta) then return false, "invalid amount" end
	local newBal = p.Balance + delta
	if newBal < 0 then return false, "insufficient funds" end
	if newBal > Config.MaxBalance then return false, "exceeds max balance" end
	p.Balance = newBal
	record(p, kind, delta, reason or "", actor or 0)
	Store.markDirty(userId)
	Logger.info("Wallet", string.format("%s user=%d delta=%d bal=%d (%s)", kind, userId, delta, newBal, reason or ""))
	Wallet.Changed:Fire(userId, newBal)
	return true, newBal
end

-- Admin-only entry points; caller (Net) has already checked Permissions.isAdmin
function Wallet.adminSet(actorId, targetId, amount, reason)
	local p = profile(targetId)
	if not p then return false, "target not in server" end
	if not Util.isInt(amount) or amount < 0 or amount > Config.MaxBalance then return false, "invalid amount" end
	local delta = amount - p.Balance
	p.Balance = amount
	record(p, "ADMIN_SET", delta, reason or "", actorId)
	Store.markDirty(targetId)
	Logger.info("Wallet", string.format("ADMIN_SET actor=%d target=%d -> %d (%s)", actorId, targetId, amount, reason or ""))
	Wallet.Changed:Fire(targetId, amount)
	return true, amount
end

function Wallet.adminAdd(actorId, targetId, delta, reason)
	if not Util.isInt(delta) then return false, "invalid amount" end
	return Wallet.apply(targetId, delta, "ADMIN_ADD", reason, actorId)
end

function Wallet.log(userId, n)
	local p = profile(userId)
	if not p then return {} end
	local out, start = {}, math.max(1, #p.Log - (n or 30) + 1)
	for i = #p.Log, start, -1 do table.insert(out, p.Log[i]) end
	return out
end

return Wallet


-- -------------------------------------------------------------------------
-- MODULE: Fxield/Server/Wires.lua
-- -------------------------------------------------------------------------
-- Wire system: typed, labelled connections between placed items. Beams are the visuals; slot.wires is the graph.
local TextService = game:GetService("TextService")
local Config = require(game.ReplicatedStorage.FxieldShared.Config)
local Util = require(game.ReplicatedStorage.FxieldShared.Util)
local Logger = require(script.Parent.Logger)

local Wires = {}
Wires.ConnectionChanged = Instance.new("BindableEvent") -- (slotId, "added"|"removed", wireInfo) for your game logic

local function anyPart(model)
	return model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart", true)
end

local function endpoint(model, port, wireId, tag)
	if port then
		local a = model:FindFirstChild(port, true)
		if a and a:IsA("Attachment") then return a, false end
	end
	local part = anyPart(model)
	if not part then return nil end
	local att = Instance.new("Attachment")
	att.Name = "FXWire_" .. wireId .. "_" .. tag
	att.WorldPosition = select(1, model:GetBoundingBox()).Position
	att.Parent = part
	return att, true
end

local function placeMid(w)
	if not w.mid then return end
	w.mid.Position = (w.attA.WorldPosition + w.attB.WorldPosition) / 2
end

local function info(w)
	return { id = w.id, a = w.a, b = w.b, type = w.type, label = w.label, width = w.width, pa = w.pa, pb = w.pb }
end

local function filterLabel(player, label)
	local ok, res = pcall(function()
		local r = TextService:FilterStringAsync(label, player.UserId, Enum.TextFilterContext.PublicChat)
		return r:GetNonChatStringForBroadcastAsync()
	end)
	if ok then return res end
	return nil
end

-- opts: {a, b, type, label, width, pa, pb}; trustedLabel skips filtering (labels already filtered when first saved)
function Wires.connect(slot, actor, opts, trustedLabel)
	local cfg = Config.WireTypes[opts.type]
	if not cfg then return false, "unknown wire type" end
	if slot.wireCount >= Config.MaxWires then return false, "wire limit reached" end
	local ma, mb = slot.items[opts.a], slot.items[opts.b]
	if not ma or not mb or opts.a == opts.b then return false, "invalid endpoints" end
	for _, w in pairs(slot.wires) do
		if w.type == opts.type and ((w.a == opts.a and w.b == opts.b) or (w.a == opts.b and w.b == opts.a)) and w.pa == opts.pa and w.pb == opts.pb then
			return false, "already connected"
		end
	end
	local width = opts.width
	if width == nil then width = 0.3 end
	if not Util.isFiniteNumber(width) then return false, "invalid width" end
	width = math.clamp(width, Config.MinWireWidth, Config.MaxWireWidth)
	local label = ""
	if opts.label ~= nil and opts.label ~= "" then
		label = Util.cleanString(opts.label, Config.MaxLabelLength)
		if not label then return false, "invalid label" end
		if not trustedLabel then
			label = filterLabel(actor, label)
			if not label then return false, "label could not be filtered" end
		end
	end
	if (opts.pa ~= nil and type(opts.pa) ~= "string") or (opts.pb ~= nil and type(opts.pb) ~= "string") then return false, "invalid port" end

	local id = slot.nextWire
	local attA, newA = endpoint(ma, opts.pa, id, "A")
	local attB, newB = endpoint(mb, opts.pb, id, "B")
	if not attA or not attB then
		if attA and newA then attA:Destroy() end
		if attB and newB then attB:Destroy() end
		return false, "items have no connectable part"
	end
	if (attA.WorldPosition - attB.WorldPosition).Magnitude > cfg.MaxLength then
		if newA then attA:Destroy() end
		if newB then attB:Destroy() end
		return false, "wire too long (max " .. cfg.MaxLength .. " studs for " .. opts.type .. ")"
	end
	slot.nextWire += 1

	local beam = Instance.new("Beam")
	beam.Name = "FXWire_" .. id
	beam.Attachment0, beam.Attachment1 = attA, attB
	beam.Width0, beam.Width1 = width, width
	beam.Color = ColorSequence.new(cfg.Color)
	beam.LightEmission = 0.6
	beam.FaceCamera = true
	beam.Segments = 8
	beam.Parent = slot.wiresFolder
	beam:SetAttribute("WireType", opts.type)

	local w = { id = id, a = opts.a, b = opts.b, type = opts.type, label = label, width = width,
		pa = opts.pa, pb = opts.pb, beam = beam, attA = attA, attB = attB, ownA = newA, ownB = newB }
	if label ~= "" then
		local mid = Instance.new("Part")
		mid.Name = "FXWireLabel_" .. id
		mid.Size = Vector3.new(0.2, 0.2, 0.2); mid.Transparency = 1; mid.Anchored = true
		mid.CanCollide = false; mid.CanQuery = false; mid.CanTouch = false
		local bb = Instance.new("BillboardGui")
		bb.Size = UDim2.fromOffset(140, 26); bb.AlwaysOnTop = true; bb.MaxDistance = 120
		local t = Instance.new("TextLabel")
		t.Size = UDim2.fromScale(1, 1); t.BackgroundColor3 = Color3.new(0, 0, 0); t.BackgroundTransparency = 0.35
		t.TextColor3 = cfg.Color; t.Font = Enum.Font.GothamBold; t.TextScaled = true; t.Text = label
		t.Parent = bb; bb.Parent = mid; mid.Parent = slot.wiresFolder
		w.mid = mid
		placeMid(w)
	end
	slot.wires[id] = w
	slot.wireCount += 1
	Wires.ConnectionChanged:Fire(slot.id, "added", info(w))
	Logger.info("Wires", string.format("slot %d wire %d %s %d<->%d", slot.id, id, opts.type, opts.a, opts.b))
	return true, info(w)
end

function Wires.remove(slot, wireId)
	local w = slot.wires[wireId]
	if not w then return false, "no such wire" end
	slot.wires[wireId] = nil
	slot.wireCount -= 1
	if w.beam then w.beam:Destroy() end
	if w.mid then w.mid:Destroy() end
	if w.ownA and w.attA then w.attA:Destroy() end
	if w.ownB and w.attB then w.attB:Destroy() end
	Wires.ConnectionChanged:Fire(slot.id, "removed", info(w))
	return true
end

function Wires.removeForItem(slot, itemId)
	local ids = {}
	for id, w in pairs(slot.wires) do
		if w.a == itemId or w.b == itemId then table.insert(ids, id) end
	end
	for _, id in ipairs(ids) do Wires.remove(slot, id) end
end

function Wires.refreshForItem(slot, itemId)
	for _, w in pairs(slot.wires) do
		if w.a == itemId or w.b == itemId then placeMid(w) end
	end
end

function Wires.list(slot)
	local out = {}
	for _, w in pairs(slot.wires) do table.insert(out, info(w)) end
	table.sort(out, function(x, y) return x.id < y.id end)
	return out
end

return Wires


-- -------------------------------------------------------------------------
-- MODULE: Fxield/Main.server.lua
-- -------------------------------------------------------------------------
-- Fxield by FxplayzOfficial | bootstrap. Drop the whole "Fxield" folder into ServerScriptService.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local root = script.Parent

-- shared modules must live in ReplicatedStorage so the client can require them
root.Shared.Name = "FxieldShared"
root.FxieldShared.Parent = RS

local S = root.Server
local Logger = require(S.Logger)
local Store = require(S.Store)
local Bases = require(S.Bases)
local Catalog = require(S.Catalog)
local Builds = require(S.Builds)
local Purchasing = require(S.Purchasing)
local RateLimiter = require(S.RateLimiter)
local Net = require(S.Net)

Logger.info("Boot", "Fxield " .. require(RS.FxieldShared.Config).Version .. " starting")
Store.start()
local count = Catalog.build()
Logger.info("Boot", "catalogue indexed: " .. count .. " items")
Bases.init()
Builds.hook()
Net.start()

local function setup(player)
	Store.load(player.UserId)
	if not player.Parent then return end   -- left while loading
	local client = root.Client:Clone()
	client.Name = "FxieldClient"
	client.Parent = player:WaitForChild("PlayerGui")
end

Players.PlayerAdded:Connect(function(p) task.spawn(setup, p) end)
for _, p in ipairs(Players:GetPlayers()) do task.spawn(setup, p) end

Players.PlayerRemoving:Connect(function(player)
	Bases.release(player)            -- autosaves the build, clears the slot
	Purchasing.release(player)
	RateLimiter.clear(player)
	if Store.get(player.UserId) then Store.release(player.UserId) end
end)


-- -------------------------------------------------------------------------
-- MODULE: Fxield/Client/Boot.client.lua
-- -------------------------------------------------------------------------
-- Fxield client bootstrap (cloned into PlayerGui by the server once the player's profile is loaded)
local Net = require(script.Parent.Net)
local UI = require(script.Parent.UI)
local init = Net.call("Init")
if not init.ok then warn("[Fxield] init failed: " .. tostring(init.err)) return end
UI.start(init)


-- -------------------------------------------------------------------------
-- MODULE: Fxield/Client/Net.lua
-- -------------------------------------------------------------------------
local RS = game:GetService("ReplicatedStorage")
local remotes = RS:WaitForChild("FxieldRemotes")
local Call, Push = remotes:WaitForChild("Call"), remotes:WaitForChild("Push")

local Net = {}
local handlers = {}

function Net.call(action, payload)
	local ok, res = pcall(function() return Call:InvokeServer(action, payload or {}) end)
	if not ok or type(res) ~= "table" then return { ok = false, err = "network error" } end
	return res
end

function Net.on(event, fn) handlers[event] = fn end

Push.OnClientEvent:Connect(function(event, data)
	local h = handlers[event]
	if h then h(data) end
end)

return Net


-- -------------------------------------------------------------------------
-- MODULE: Fxield/Client/UI.lua
-- -------------------------------------------------------------------------
-- Fxield UI + client controllers (catalogue/queue, placement preview, wire preview, images, bases, money).
-- The client only REQUESTS; the server validates and applies everything.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local Net = require(script.Parent.Net)
local Util = require(RS:WaitForChild("FxieldShared").Util)

local player = Players.LocalPlayer
local mouse = player:GetMouse()
local UI = {}

local T = {
	bg = Color3.fromRGB(20, 22, 28), panel = Color3.fromRGB(32, 35, 44), row = Color3.fromRGB(42, 46, 58),
	accent = Color3.fromRGB(0, 200, 255), text = Color3.new(1, 1, 1), dim = Color3.fromRGB(165, 170, 185),
	bad = Color3.fromRGB(255, 100, 100), good = Color3.fromRGB(90, 225, 150),
}

local S = { init = nil, catalog = {}, byKey = {}, queue = {}, inventory = {}, balance = 0, slotId = nil }
local statusLabel, balanceLabel

local function mk(class, props, parent)
	local i = Instance.new(class)
	for k, v in pairs(props or {}) do i[k] = v end
	i.Parent = parent
	return i
end
local function round(i, r) mk("UICorner", { CornerRadius = UDim.new(0, r or 8) }, i) return i end
local function lbl(parent, text, props)
	props = props or {}
	props.Text = text; props.BackgroundTransparency = 1; props.TextColor3 = props.TextColor3 or T.text
	props.Font = props.Font or Enum.Font.Gotham; props.TextSize = props.TextSize or 14
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	props.Size = props.Size or UDim2.new(1, 0, 0, 22)
	return mk("TextLabel", props, parent)
end
local function btn(parent, text, cb, props)
	props = props or {}
	props.Text = text; props.BackgroundColor3 = props.BackgroundColor3 or T.accent
	props.TextColor3 = props.TextColor3 or Color3.new(0, 0, 0); props.Font = Enum.Font.GothamBold
	props.TextSize = props.TextSize or 14; props.Size = props.Size or UDim2.new(0, 90, 0, 32); props.AutoButtonColor = true
	local b = round(mk("TextButton", props, parent))
	b.Activated:Connect(function() task.spawn(cb) end)
	return b
end
local function box(parent, placeholder, props)
	props = props or {}
	props.PlaceholderText = placeholder; props.Text = props.Text or ""; props.ClearTextOnFocus = false
	props.BackgroundColor3 = T.row; props.TextColor3 = T.text; props.PlaceholderColor3 = T.dim
	props.Font = Enum.Font.Gotham; props.TextSize = 14; props.Size = props.Size or UDim2.new(1, 0, 0, 32)
	return round(mk("TextBox", props, parent))
end
local function stack(parent, props)
	props = props or {}
	props.BackgroundColor3 = props.BackgroundColor3 or T.panel
	local f = mk("ScrollingFrame", props, parent)
	f.ScrollBarThickness = 4; f.AutomaticCanvasSize = Enum.AutomaticSize.Y; f.CanvasSize = UDim2.new()
	mk("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, f)
	mk("UIPadding", { PaddingLeft = UDim.new(0, 4), PaddingRight = UDim.new(0, 4), PaddingTop = UDim.new(0, 4), PaddingBottom = UDim.new(0, 4) }, f)
	return round(f)
end
local function rowFrame(parent, h)
	local r = round(mk("Frame", { Size = UDim2.new(1, -8, 0, h or 34), BackgroundColor3 = T.row }, parent))
	return r
end
local function clearChildren(f)
	for _, c in ipairs(f:GetChildren()) do
		if not c:IsA("UIListLayout") and not c:IsA("UIPadding") then c:Destroy() end
	end
end
local function status(msg, bad)
	if statusLabel then statusLabel.Text = msg; statusLabel.TextColor3 = bad and T.bad or T.good end
end
local function fmt(n) return Util.formatNumber(n) end
local function setBalance(b)
	S.balance = b
	if balanceLabel then balanceLabel.Text = fmt(b) .. " " .. (S.init and S.init.currency or "FX") end
end
local function setInventory(inv) if inv then S.inventory = inv end end

-- Shared helpers -----------------------------------------------------------------
local function modelForKey(key)
	local cur = workspace:FindFirstChild("Purchasables")
	for part in string.gmatch(key, "[^/]+") do
		cur = cur and cur:FindFirstChild(part)
	end
	return cur and cur:FindFirstChild("Model")
end

local function itemFromTarget(inst)
	while inst and inst ~= workspace do
		if inst:IsA("Model") and inst:GetAttribute("FXItemId") then return inst end
		inst = inst.Parent
	end
end
local function slotOfItem(model)
	local f = model.Parent and model.Parent.Parent
	return f and tonumber(string.match(f.Name, "^Slot_(%d+)$"))
end

local selectCB, selectHint
UIS.InputBegan:Connect(function(input, processed)
	if processed or not selectCB then return end
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		local m = itemFromTarget(mouse.Target)
		if m then selectCB(m) end
	end
end)

-- Placement controller ------------------------------------------------------------
local P = { key = nil, ghost = nil, rot = 0, rotStep = 45, grid = 1, yOffset = 0, multi = false, pending = {}, active = false, lift = 0, valid = false }
local ghostFolder = mk("Folder", { Name = "FXGhost" }, workspace)
mouse.TargetFilter = ghostFolder

local function stripGhost(m)
	for _, d in ipairs(m:GetDescendants()) do
		if d:IsA("BaseScript") or d:IsA("Sound") then d:Destroy()
		elseif d:IsA("BasePart") then d.Anchored = true; d.CanCollide = false; d.CanQuery = false; d.CanTouch = false; d.Transparency = math.max(d.Transparency, 0.55)
		end
	end
end
local function makeGhost(key)
	local src = modelForKey(key)
	if not src then return nil end
	local g = src:Clone()
	stripGhost(g)
	g.Parent = ghostFolder
	local bbCF, bbSize = g:GetBoundingBox()
	P.lift = g:GetPivot().Position.Y - (bbCF.Position.Y - bbSize.Y / 2)
	return g
end
local function stopPlacing()
	P.active = false
	if P.ghost then P.ghost:Destroy(); P.ghost = nil end
	for _, p in ipairs(P.pending) do p.ghost:Destroy() end
	P.pending = {}
end
local function startPlacing(key)
	stopPlacing()
	P.key = key
	P.ghost = makeGhost(key)
	P.active = P.ghost ~= nil
	if not P.active then status("Cannot preview that item", true) end
end
local function snap(v, s) return math.round(v / s) * s end
local function baseFor(slotId) local f = workspace:FindFirstChild("FxieldBases"); return f and f:FindFirstChild("Base_" .. tostring(slotId)) end
local function insideBase(pos)
	local base = baseFor(S.slotId)
	if not base then return false end
	local rel = base.CFrame:PointToObjectSpace(pos)
	local h = base.Size / 2
	return math.abs(rel.X) <= h.X and math.abs(rel.Z) <= h.Z and rel.Y >= h.Y - 2
end
RunService.RenderStepped:Connect(function()
	if not (P.active and P.ghost) then return end
	local hit = mouse.Hit.Position
	local pos = Vector3.new(snap(hit.X, P.grid), hit.Y + P.lift + P.yOffset, snap(hit.Z, P.grid))
	local cf = CFrame.new(pos) * CFrame.Angles(0, math.rad(P.rot), 0)
	P.ghost:PivotTo(cf)
	P.valid = insideBase(pos)
	local color = P.valid and T.good or T.bad
	for _, d in ipairs(P.ghost:GetDescendants()) do
		if d:IsA("BasePart") then d.Color = color end
	end
end)
local function currentCF() return P.ghost and P.ghost:GetPivot() end

-- Wire preview ---------------------------------------------------------------------
local W = { a = nil, b = nil, type = nil, width = 0.3, label = "" }
local previewLine = mk("Part", { Name = "FXWirePreview", Anchored = true, CanCollide = false, CanQuery = false, CanTouch = false, Material = Enum.Material.Neon, Transparency = 0.2, Size = Vector3.new(0.2, 0.2, 0.2) }, nil)
local function updateWirePreview()
	if W.a and W.b and W.a.Parent and W.b.Parent and W.type then
		local pa, pb = W.a:GetBoundingBox().Position, W.b:GetBoundingBox().Position
		local len = (pb - pa).Magnitude
		previewLine.Size = Vector3.new(W.width, W.width, math.max(len, 0.1))
		previewLine.CFrame = CFrame.lookAt((pa + pb) / 2, pb)
		previewLine.Color = S.init.wireTypes[W.type].Color
		previewLine.Parent = ghostFolder
	else
		previewLine.Parent = nil
	end
end

-- Tabs -------------------------------------------------------------------------------
local pages, tabButtons = {}, {}
local builders = {}

local function showTab(name)
	for n, p in pairs(pages) do p.Visible = (n == name) end
	for n, b in pairs(tabButtons) do b.BackgroundColor3 = (n == name) and T.accent or T.row; b.TextColor3 = (n == name) and Color3.new(0, 0, 0) or T.text end
	if builders[name] and builders[name].refresh then task.spawn(builders[name].refresh) end
	if name ~= "Place" then stopPlacing() end
	if name ~= "Wires" and name ~= "Images" then selectCB = nil end
	if name ~= "Wires" then W.a, W.b = nil, nil; updateWirePreview() end
end

-- SHOP ----------------------------------------------------------------------------------
local function buildShop(page)
	local search = box(page, "Search catalogue (name or category)", { LayoutOrder = 1 })
	local results = stack(page, { Size = UDim2.new(1, 0, 0, 170), LayoutOrder = 2 })
	lbl(page, "Purchase queue", { LayoutOrder = 3, Font = Enum.Font.GothamBold })
	local queue = stack(page, { Size = UDim2.new(1, 0, 0, 110), LayoutOrder = 4 })
	local total = lbl(page, "Total: 0", { LayoutOrder = 5 })
	local actions = mk("Frame", { Size = UDim2.new(1, 0, 0, 34), BackgroundTransparency = 1, LayoutOrder = 6 }, page)
	mk("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6) }, actions)
	local progress = lbl(page, "", { LayoutOrder = 7 })
	local report = stack(page, { Size = UDim2.new(1, 0, 0, 90), LayoutOrder = 8 })

	local function renderQueue()
		clearChildren(queue)
		local sum = 0
		for i, q in ipairs(S.queue) do
			local e = S.byKey[q.key]
			sum += e.price * q.qty
			local r = rowFrame(queue)
			lbl(r, e.name .. " x" .. q.qty, { Size = UDim2.new(1, -150, 1, 0), Position = UDim2.fromOffset(6, 0), TextTruncate = Enum.TextTruncate.AtEnd })
			lbl(r, fmt(e.price * q.qty), { Size = UDim2.fromOffset(60, 34), Position = UDim2.new(1, -140, 0, 0), TextColor3 = T.dim })
			btn(r, "X", function() table.remove(S.queue, i); renderQueue() end, { Size = UDim2.fromOffset(30, 26), Position = UDim2.new(1, -36, 0, 4), BackgroundColor3 = T.bad })
		end
		total.Text = "Total: " .. fmt(sum) .. "   |   Balance: " .. fmt(S.balance)
	end
	local function renderResults()
		clearChildren(results)
		local q = string.lower(search.Text)
		local shown = 0
		for _, e in ipairs(S.catalog) do
			if q == "" or string.find(string.lower(e.name), q, 1, true) or string.find(string.lower(e.category), q, 1, true) then
				shown += 1
				if shown > 60 then break end
				local r = rowFrame(results)
				lbl(r, e.name, { Size = UDim2.new(1, -190, 1, 0), Position = UDim2.fromOffset(6, 0), TextTruncate = Enum.TextTruncate.AtEnd })
				lbl(r, fmt(e.price), { Size = UDim2.fromOffset(56, 34), Position = UDim2.new(1, -184, 0, 0), TextColor3 = T.dim })
				local qty = box(r, "1", { Text = "1", Size = UDim2.fromOffset(40, 26), Position = UDim2.new(1, -124, 0, 4) })
				btn(r, "Queue", function()
					local n = tonumber(qty.Text)
					if not n or n % 1 ~= 0 or n < 1 or n > S.init.limits.maxQty then status("Quantity must be 1-" .. S.init.limits.maxQty, true) return end
					for _, x in ipairs(S.queue) do if x.key == e.key then x.qty = math.min(S.init.limits.maxQty, x.qty + n); renderQueue() return end end
					if #S.queue >= S.init.limits.maxQueue then status("Queue is full", true) return end
					table.insert(S.queue, { key = e.key, qty = n }); renderQueue()
				end, { Size = UDim2.fromOffset(76, 26), Position = UDim2.new(1, -80, 0, 4) })
			end
		end
	end
	search:GetPropertyChangedSignal("Text"):Connect(renderResults)
	btn(actions, "Buy all", function()
		if #S.queue == 0 then status("Queue is empty", true) return end
		progress.Text = "Purchasing..."
		local res = Net.call("Purchase_Batch", { entries = S.queue })
		if not res.ok then progress.Text = ""; status(res.err, true) return end
		clearChildren(report)
		local okN = 0
		for _, r in ipairs(res.results) do
			if r.ok then okN += 1 end
			local row = rowFrame(report, 26)
			lbl(row, (r.ok and "OK  " or "FAIL  ") .. r.name .. " x" .. r.qty .. (r.ok and ("  -" .. fmt(r.cost)) or ("  (" .. tostring(r.err) .. ")")),
				{ Size = UDim2.new(1, -8, 1, 0), Position = UDim2.fromOffset(6, 0), TextColor3 = r.ok and T.good or T.bad, TextTruncate = Enum.TextTruncate.AtEnd })
		end
		-- keep only failed entries in the queue so a retry is one tap
		local keep = {}
		for i, r in ipairs(res.results) do if not r.ok then table.insert(keep, { key = r.key, qty = r.qty }) end end
		S.queue = keep
		setBalance(res.balance); setInventory(res.inventory); renderQueue()
		progress.Text = string.format("Done: %d/%d entries bought, %s spent", okN, #res.results, fmt(res.spent))
		status("Purchase finished", okN < #res.results)
	end, { Size = UDim2.fromOffset(110, 32) })
	btn(actions, "Clear queue", function() S.queue = {}; renderQueue() end, { Size = UDim2.fromOffset(110, 32), BackgroundColor3 = T.row, TextColor3 = T.text })
	Net.on("PurchaseProgress", function(d) progress.Text = string.format("Purchasing... %d/%d", d.done, d.total) end)
	builders.Shop = { refresh = function()
		if #S.catalog == 0 then
			local r = Net.call("Catalog_List")
			if r.ok then
				S.catalog = r.items
				for _, e in ipairs(r.items) do S.byKey[e.key] = e end
			else status(r.err, true) end
		end
		renderResults(); renderQueue()
	end }
end

-- PLACE ---------------------------------------------------------------------------------
local function buildPlace(page)
	local info = lbl(page, "Pick an item you own, aim, then Place.", { LayoutOrder = 1 })
	local inv = stack(page, { Size = UDim2.new(1, 0, 0, 120), LayoutOrder = 2 })
	local controls = mk("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, LayoutOrder = 3 }, page)
	mk("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Wraps = true, Padding = UDim.new(0, 4) }, controls)
	local function b(text, cb, w) return btn(controls, text, cb, { Size = UDim2.fromOffset(w or 84, 30), BackgroundColor3 = T.row, TextColor3 = T.text }) end
	local settings = lbl(page, "", { LayoutOrder = 4, TextColor3 = T.dim })
	local function upd() settings.Text = string.format("Rot %d  step %d  grid %s  height %+.2f  multi:%s  queued:%d", P.rot % 360, P.rotStep, tostring(P.grid), P.yOffset, tostring(P.multi), #P.pending) end
	local rotSteps, gridSteps = { 15, 45, 90 }, { 0.25, 0.5, 1, 2, 4 }
	b("Rot -", function() P.rot -= P.rotStep; upd() end)
	b("Rot +", function() P.rot += P.rotStep; upd() end)
	b("Step", function() local i = table.find(rotSteps, P.rotStep) or 1; P.rotStep = rotSteps[i % #rotSteps + 1]; upd() end)
	b("Grid", function() local i = table.find(gridSteps, P.grid) or 1; P.grid = gridSteps[i % #gridSteps + 1]; upd() end)
	b("Up", function() P.yOffset += P.grid; upd() end)
	b("Down", function() P.yOffset -= P.grid; upd() end)
	b("Multi", function() P.multi = not P.multi; upd() end)
	b("Cancel", function() stopPlacing(); info.Text = "Placement cancelled"; upd() end)
	local act = mk("Frame", { Size = UDim2.new(1, 0, 0, 34), BackgroundTransparency = 1, LayoutOrder = 5 }, page)
	mk("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6) }, act)

	local function renderInv()
		clearChildren(inv)
		for key, n in pairs(S.inventory) do
			local e = S.byKey[key]
			local r = rowFrame(inv)
			lbl(r, (e and e.name or key) .. "  x" .. n, { Size = UDim2.new(1, -90, 1, 0), Position = UDim2.fromOffset(6, 0), TextTruncate = Enum.TextTruncate.AtEnd })
			btn(r, "Select", function() startPlacing(key); info.Text = "Aim and tap Place. Selected: " .. (e and e.name or key); upd() end, { Size = UDim2.fromOffset(70, 26), Position = UDim2.new(1, -76, 0, 4) })
		end
	end
	btn(act, "Place", function()
		if not (P.active and P.ghost) then status("Select an item first", true) return end
		if not S.slotId then status("Claim a base first (Base tab)", true) return end
		local cf = currentCF()
		if P.multi then
			local g = P.ghost:Clone(); g.Parent = ghostFolder
			table.insert(P.pending, { key = P.key, cf = Util.packCF(cf), ghost = g }); upd(); return
		end
		local r = Net.call("Place_Item", { key = P.key, cf = Util.packCF(cf) })
		if r.ok then setInventory(r.inventory); renderInv(); status("Placed") if (S.inventory[P.key] or 0) <= 0 then stopPlacing() end
		else status(r.err, true) end
	end, { Size = UDim2.fromOffset(90, 32) })
	btn(act, "Commit multi", function()
		if #P.pending == 0 then status("Nothing queued", true) return end
		local items = {}
		for i, p in ipairs(P.pending) do items[i] = { key = p.key, cf = p.cf } end
		local r = Net.call("Place_Many", { items = items })
		if not r.ok then status(r.err, true) return end
		for _, p in ipairs(P.pending) do p.ghost:Destroy() end
		P.pending = {}
		setInventory(r.inventory); renderInv(); upd()
		status(string.format("Placed %d/%d", r.placed, #items), r.placed < #items)
	end, { Size = UDim2.fromOffset(120, 32) })
	btn(act, "Move/Remove", function()
		stopPlacing()
		status("Tap a placed item")
		selectCB = function(m)
			selectCB = nil
			local id, slot = m:GetAttribute("FXItemId"), slotOfItem(m)
			local cf = Util.packCF(m:GetPivot())
			info.Text = "Selected " .. m.Name .. " (#" .. id .. "). Use Move here / Remove."
			P.moveTarget = { id = id, slot = slot }
		end
	end, { Size = UDim2.fromOffset(110, 32), BackgroundColor3 = T.row, TextColor3 = T.text })
	local act2 = mk("Frame", { Size = UDim2.new(1, 0, 0, 34), BackgroundTransparency = 1, LayoutOrder = 6 }, page)
	mk("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6) }, act2)
	btn(act2, "Move here", function()
		local t = P.moveTarget
		if not t then status("Select an item first", true) return end
		local hit = mouse.Hit.Position
		local m = workspace.FxieldBases["Slot_" .. t.slot].Placed:GetChildren()
		local target
		for _, x in ipairs(m) do if x:GetAttribute("FXItemId") == t.id then target = x end end
		if not target then status("Item no longer exists", true) return end
		local cur = target:GetPivot()
		local cf = CFrame.new(snap(hit.X, P.grid), hit.Y + P.yOffset + 2, snap(hit.Z, P.grid)) * (cur - cur.Position) * CFrame.Angles(0, math.rad(P.rot), 0)
		local r = Net.call("Place_Move", { id = t.id, slot = t.slot, cf = Util.packCF(cf) })
		status(r.ok and "Moved" or r.err, not r.ok)
	end, { Size = UDim2.fromOffset(100, 32) })
	btn(act2, "Remove", function()
		local t = P.moveTarget
		if not t then status("Select an item first", true) return end
		local r = Net.call("Place_Remove", { ids = { t.id }, slot = t.slot })
		if r.ok then setInventory(r.inventory); renderInv(); P.moveTarget = nil; status("Removed " .. r.removed .. " (returned to inventory)") else status(r.err, true) end
	end, { Size = UDim2.fromOffset(90, 32), BackgroundColor3 = T.bad })
	upd()
	builders.Place = { refresh = function()
		if #S.catalog == 0 then local r = Net.call("Catalog_List"); if r.ok then S.catalog = r.items; for _, e in ipairs(r.items) do S.byKey[e.key] = e end end end
		local r = Net.call("Inventory_Get"); if r.ok then setInventory(r.inventory); setBalance(r.balance) end
		renderInv()
	end }
end

-- WIRES ---------------------------------------------------------------------------------
local function buildWires(page)
	local info = lbl(page, "1) pick type  2) Select A / Select B  3) Connect", { LayoutOrder = 1, TextWrapped = true, Size = UDim2.new(1, 0, 0, 36) })
	local types = mk("Frame", { Size = UDim2.new(1, 0, 0, 32), BackgroundTransparency = 1, LayoutOrder = 2 }, page)
	mk("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6) }, types)
	for name, cfg in pairs(S.init.wireTypes) do
		btn(types, name, function() W.type = name; info.Text = "Type: " .. name .. " (max " .. cfg.MaxLength .. " studs)"; updateWirePreview() end,
			{ Size = UDim2.fromOffset(84, 30), BackgroundColor3 = cfg.Color })
	end
	local label = box(page, "Label (optional, max " .. S.init.limits.maxLabel .. ")", { LayoutOrder = 3 })
	local width = box(page, "Width " .. S.init.limits.minWidth .. "-" .. S.init.limits.maxWidth, { LayoutOrder = 4, Text = "0.3" })
	local sel = mk("Frame", { Size = UDim2.new(1, 0, 0, 34), BackgroundTransparency = 1, LayoutOrder = 5 }, page)
	mk("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6) }, sel)
	local list = stack(page, { Size = UDim2.new(1, 0, 0, 130), LayoutOrder = 7 })

	local function pick(which)
		status("Tap an item to set " .. which)
		selectCB = function(m)
			selectCB = nil
			W[string.lower(which)] = m
			info.Text = which .. " = " .. m.Name .. " #" .. m:GetAttribute("FXItemId")
			updateWirePreview()
		end
	end
	local function refreshList()
		clearChildren(list)
		local slot = S.slotId
		if not slot then return end
		local r = Net.call("Base_Items", { slot = slot })
		if not r.ok then status(r.err, true) return end
		for _, w in ipairs(r.wires) do
			local row = rowFrame(list)
			lbl(row, string.format("#%d %s %d-%d %s", w.id, w.type, w.a, w.b, w.label), { Size = UDim2.new(1, -60, 1, 0), Position = UDim2.fromOffset(6, 0), TextTruncate = Enum.TextTruncate.AtEnd })
			btn(row, "Del", function()
				local rr = Net.call("Wire_Remove", { id = w.id, slot = slot })
				status(rr.ok and "Wire removed" or rr.err, not rr.ok)
				refreshList()
			end, { Size = UDim2.fromOffset(46, 26), Position = UDim2.new(1, -52, 0, 4), BackgroundColor3 = T.bad })
		end
	end
	btn(sel, "Select A", function() pick("A") end, { BackgroundColor3 = T.row, TextColor3 = T.text })
	btn(sel, "Select B", function() pick("B") end, { BackgroundColor3 = T.row, TextColor3 = T.text })
	btn(sel, "Connect", function()
		if not (W.a and W.b and W.type) then status("Choose a type and both endpoints", true) return end
		local w = tonumber(width.Text)
		local r = Net.call("Wire_Connect", { a = W.a:GetAttribute("FXItemId"), b = W.b:GetAttribute("FXItemId"), slot = slotOfItem(W.a), type = W.type, label = label.Text, width = w })
		if r.ok then status("Connected"); W.a, W.b = nil, nil; updateWirePreview(); refreshList() else status(r.err, true) end
	end)
	width:GetPropertyChangedSignal("Text"):Connect(function() W.width = math.clamp(tonumber(width.Text) or 0.3, S.init.limits.minWidth, S.init.limits.maxWidth); updateWirePreview() end)
	lbl(page, "Existing wires (saved with your builds, restored on reload)", { LayoutOrder = 6, TextColor3 = T.dim })
	builders.Wires = { refresh = refreshList }
end

-- IMAGES --------------------------------------------------------------------------------
local function buildImages(page)
	local id = box(page, "Image asset id", { LayoutOrder = 1 })
	local preview = round(mk("ImageLabel", { Size = UDim2.new(1, 0, 0, 120), BackgroundColor3 = T.row, ScaleType = Enum.ScaleType.Fit, LayoutOrder = 2 }, page))
	local msg = lbl(page, "", { LayoutOrder = 3, TextColor3 = T.dim })
	local faces = { "Front", "Back", "Top", "Bottom", "Left", "Right" }
	local face = 1
	local row = mk("Frame", { Size = UDim2.new(1, 0, 0, 34), BackgroundTransparency = 1, LayoutOrder = 4 }, page)
	mk("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), Wraps = true }, row)
	local target
	local presets = stack(page, { Size = UDim2.new(1, 0, 0, 90), LayoutOrder = 6 })
	local name = box(page, "Preset name", { LayoutOrder = 5 })
	local function assetId() return tonumber(id.Text) end
	local function previewIt()
		local a = assetId()
		if not a or a % 1 ~= 0 then msg.Text = "Enter a numeric asset id"; return false end
		preview.Image = "rbxassetid://" .. a
		local r = Net.call("Image_Validate", { assetId = a })
		if not r.ok then msg.Text = r.err; return false end
		msg.Text = r.valid and (r.allowed and "Valid image - allowed" or "Valid image but NOT on the allowed list") or ("Rejected: " .. tostring(r.reason))
		msg.TextColor3 = (r.valid and r.allowed) and T.good or T.bad
		return r.valid and r.allowed
	end
	local function b(text, cb) return btn(row, text, cb, { Size = UDim2.fromOffset(88, 30), BackgroundColor3 = T.row, TextColor3 = T.text }) end
	b("Preview", previewIt)
	b("Target", function() status("Tap an item"); selectCB = function(m) selectCB = nil; target = m; msg.Text = "Target: " .. m.Name; msg.TextColor3 = T.text end end)
	local faceBtn = b("Face: Front", function() end)
	faceBtn.Activated:Connect(function() face = face % #faces + 1; faceBtn.Text = "Face: " .. faces[face] end)
	b("Apply", function()
		if not target or not target.Parent then status("Pick a target item", true) return end
		local r = Net.call("Image_Apply", { id = target:GetAttribute("FXItemId"), slot = slotOfItem(target), face = faces[face], assetId = assetId() })
		status(r.ok and "Image applied" or r.err, not r.ok)
	end)
	b("Clear face", function()
		if not target or not target.Parent then status("Pick a target item", true) return end
		local r = Net.call("Image_Clear", { id = target:GetAttribute("FXItemId"), slot = slotOfItem(target), face = faces[face] })
		status(r.ok and "Cleared" or r.err, not r.ok)
	end)
	local function refreshPresets()
		clearChildren(presets)
		local r = Net.call("Image_Configs")
		if not r.ok then return end
		for n, a in pairs(r.configs) do
			local rw = rowFrame(presets)
			lbl(rw, n .. "  (" .. a .. ")", { Size = UDim2.new(1, -70, 1, 0), Position = UDim2.fromOffset(6, 0) })
			btn(rw, "Use", function() id.Text = tostring(a); previewIt() end, { Size = UDim2.fromOffset(56, 26), Position = UDim2.new(1, -62, 0, 4) })
		end
	end
	b("Save preset", function()
		local r = Net.call("Image_SaveConfig", { name = name.Text, assetId = assetId() })
		status(r.ok and "Preset saved" or r.err, not r.ok)
		refreshPresets()
	end)
	if S.init.isAdmin then
		b("Allow (admin)", function()
			local r = Net.call("Admin_AllowImage", { assetId = assetId() })
			status(r.ok and "Added to allowlist" or r.err, not r.ok)
		end)
	end
	builders.Images = { refresh = refreshPresets }
end

-- BASE ----------------------------------------------------------------------------------
local function buildBase(page)
	local slots = stack(page, { Size = UDim2.new(1, 0, 0, 150), LayoutOrder = 1 })
	local trustRow = mk("Frame", { Size = UDim2.new(1, 0, 0, 34), BackgroundTransparency = 1, LayoutOrder = 2 }, page)
	mk("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6) }, trustRow)
	local trustBox = box(trustRow, "UserId to allow building", { Size = UDim2.new(0, 170, 0, 32) })
	local buildName = box(page, "Build name", { LayoutOrder = 4 })
	local buildRow = mk("Frame", { Size = UDim2.new(1, 0, 0, 34), BackgroundTransparency = 1, LayoutOrder = 5 }, page)
	mk("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6) }, buildRow)
	local builds = stack(page, { Size = UDim2.new(1, 0, 0, 120), LayoutOrder = 6 })
	local trustedLbl = lbl(page, "", { LayoutOrder = 3, TextColor3 = T.dim, TextWrapped = true, Size = UDim2.new(1, 0, 0, 30) })

	local refresh
	local function refreshBuilds()
		clearChildren(builds)
		local r = Net.call("Build_List")
		if not r.ok then return end
		for _, bd in ipairs(r.builds) do
			local row = rowFrame(builds)
			lbl(row, string.format("%s  (%d items, %d wires)", bd.name, bd.items, bd.wires), { Size = UDim2.new(1, -130, 1, 0), Position = UDim2.fromOffset(6, 0), TextTruncate = Enum.TextTruncate.AtEnd })
			btn(row, "Load", function()
				local rr = Net.call("Build_Load", { name = bd.name })
				if rr.ok then
					setInventory(rr.inventory)
					local miss = 0
					for _, n in pairs(rr.report.missing) do miss += n end
					status(string.format("Loaded: %d placed, %d missing from inventory, %d wires skipped", rr.report.placed, miss, rr.report.wiresSkipped), miss > 0)
				else status(rr.err, true) end
			end, { Size = UDim2.fromOffset(46, 26), Position = UDim2.new(1, -124, 0, 4) })
			btn(row, "Del", function() local rr = Net.call("Build_Delete", { name = bd.name }); status(rr.ok and "Deleted" or rr.err, not rr.ok); refreshBuilds() end,
				{ Size = UDim2.fromOffset(46, 26), Position = UDim2.new(1, -52, 0, 4), BackgroundColor3 = T.bad })
		end
	end
	refresh = function()
		clearChildren(slots)
		local r = Net.call("Base_List")
		if not r.ok then status(r.err, true) return end
		S.slotId = r.mine
		local t = {}
		for k in pairs(r.trusted) do table.insert(t, k) end
		trustedLbl.Text = "Allowed builders: " .. (#t > 0 and table.concat(t, ", ") or "none")
		for _, s in ipairs(r.slots) do
			local row = rowFrame(slots)
			local owner = s.ownerName and (s.ownerName .. " | " .. s.items .. " items, " .. s.wires .. " wires") or "free"
			lbl(row, "Base " .. s.id .. ": " .. owner, { Size = UDim2.new(1, -90, 1, 0), Position = UDim2.fromOffset(6, 0), TextTruncate = Enum.TextTruncate.AtEnd })
			if not s.ownerId and not r.mine then
				btn(row, "Claim", function()
					local rr = Net.call("Base_Claim", { slot = s.id })
					status(rr.ok and "Base claimed (autosave restored if any)" or rr.err, not rr.ok); if rr.ok then setInventory(rr.inventory) end
					refresh()
				end, { Size = UDim2.fromOffset(60, 26), Position = UDim2.new(1, -66, 0, 4) })
			elseif s.id == r.mine then
				btn(row, "Release", function()
					local rr = Net.call("Base_Release"); status(rr.ok and "Base released (build autosaved)" or rr.err, not rr.ok); refresh()
				end, { Size = UDim2.fromOffset(70, 26), Position = UDim2.new(1, -76, 0, 4), BackgroundColor3 = T.bad })
			end
		end
		refreshBuilds()
	end
	btn(trustRow, "Allow", function() local rr = Net.call("Base_Trust", { userId = tonumber(trustBox.Text), enabled = true }); status(rr.ok and "Builder allowed" or rr.err, not rr.ok); refresh() end, { Size = UDim2.fromOffset(60, 32) })
	btn(trustRow, "Revoke", function() local rr = Net.call("Base_Trust", { userId = tonumber(trustBox.Text), enabled = false }); status(rr.ok and "Builder revoked" or rr.err, not rr.ok); refresh() end, { Size = UDim2.fromOffset(66, 32), BackgroundColor3 = T.bad })
	btn(buildRow, "Save build", function() local rr = Net.call("Build_Save", { name = buildName.Text }); status(rr.ok and ("Saved (" .. rr.items .. " items)") or rr.err, not rr.ok); refreshBuilds() end, { Size = UDim2.fromOffset(100, 32) })
	btn(buildRow, "Clear base", function() local rr = Net.call("Place_Clear"); if rr.ok then setInventory(rr.inventory); status("Cleared " .. rr.removed .. " items (returned to inventory)") else status(rr.err, true) end end, { Size = UDim2.fromOffset(100, 32), BackgroundColor3 = T.bad })
	builders.Base = { refresh = refresh }
end

-- MONEY / LOGS --------------------------------------------------------------------------
local function buildMoney(page)
	local bal = lbl(page, "", { LayoutOrder = 1, Font = Enum.Font.GothamBold, TextSize = 18, Size = UDim2.new(1, 0, 0, 28) })
	local log = stack(page, { Size = UDim2.new(1, 0, 0, 130), LayoutOrder = 2 })
	local selectedUser
	local playersList, amount, reason
	local function showLog(entries)
		clearChildren(log)
		for _, e in ipairs(entries) do
			local row = rowFrame(log, 26)
			lbl(row, string.format("#%d %s %+d -> %d %s", e.id, e.kind, e.delta, e.bal, e.reason or ""), { Size = UDim2.new(1, -8, 1, 0), Position = UDim2.fromOffset(6, 0), TextSize = 12, TextTruncate = Enum.TextTruncate.AtEnd })
		end
	end
	local function refreshAdmin()
		if not playersList then return end
		clearChildren(playersList)
		local r = Net.call("Admin_Players")
		if not r.ok then status(r.err, true) return end
		for _, p in ipairs(r.players) do
			local row = rowFrame(playersList)
			lbl(row, p.name .. "  " .. fmt(p.balance), { Size = UDim2.new(1, -70, 1, 0), Position = UDim2.fromOffset(6, 0) })
			btn(row, "Pick", function() selectedUser = p.userId; status("Selected " .. p.name)
				local lr = Net.call("Admin_TargetLog", { userId = p.userId }); if lr.ok then showLog(lr.log) end
			end, { Size = UDim2.fromOffset(56, 26), Position = UDim2.new(1, -62, 0, 4) })
		end
	end
	if S.init.isAdmin then
		lbl(page, "ADMIN: test currency editor (server validated + logged)", { LayoutOrder = 3, TextColor3 = T.accent, Font = Enum.Font.GothamBold })
		playersList = stack(page, { Size = UDim2.new(1, 0, 0, 100), LayoutOrder = 4 })
		amount = box(page, "Amount (whole number)", { LayoutOrder = 5 })
		reason = box(page, "Reason (logged)", { LayoutOrder = 6 })
		local row = mk("Frame", { Size = UDim2.new(1, 0, 0, 34), BackgroundTransparency = 1, LayoutOrder = 7 }, page)
		mk("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6) }, row)
		local function go(action)
			if not selectedUser then status("Pick a player", true) return end
			local r = Net.call(action, { userId = selectedUser, amount = tonumber(amount.Text), reason = reason.Text })
			status(r.ok and ("Balance now " .. fmt(r.balance)) or r.err, not r.ok)
			refreshAdmin()
		end
		btn(row, "Set balance", function() go("Admin_SetBalance") end, { Size = UDim2.fromOffset(100, 32) })
		btn(row, "Add / subtract", function() go("Admin_AddBalance") end, { Size = UDim2.fromOffset(110, 32), BackgroundColor3 = T.row, TextColor3 = T.text })
		btn(row, "Server log", function()
			local r = Net.call("Admin_Logs")
			if not r.ok then status(r.err, true) return end
			clearChildren(log)
			for _, e in ipairs(r.logs) do
				local rw = rowFrame(log, 26)
				lbl(rw, string.format("[%s] %s: %s", e.level, e.cat, e.msg), { Size = UDim2.new(1, -8, 1, 0), Position = UDim2.fromOffset(6, 0), TextSize = 12, TextTruncate = Enum.TextTruncate.AtEnd })
			end
		end, { Size = UDim2.fromOffset(90, 32), BackgroundColor3 = T.row, TextColor3 = T.text })
	end
	builders.Money = { refresh = function()
		local r = Net.call("Wallet_Get"); if r.ok then setBalance(r.balance); bal.Text = "Balance: " .. fmt(r.balance) .. " " .. S.init.currency end
		local lr = Net.call("Wallet_Log"); if lr.ok then showLog(lr.log) end
		refreshAdmin()
	end }
end

-- Window ---------------------------------------------------------------------------------
function UI.start(init)
	S.init, S.slotId = init, init.slotId
	S.inventory = init.inventory
	local gui = mk("ScreenGui", { Name = "Fxield", ResetOnSpawn = false, DisplayOrder = 50, IgnoreGuiInset = false }, player.PlayerGui)
	local open = mk("TextButton", { Text = "FX", Size = UDim2.fromOffset(44, 44), Position = UDim2.new(0, 8, 0.5, -22), BackgroundColor3 = T.accent, TextColor3 = Color3.new(0, 0, 0), Font = Enum.Font.GothamBlack, TextSize = 18 }, gui)
	round(open, 22)
	local win = round(mk("Frame", { Size = UDim2.new(0.94, 0, 0.78, 0), Position = UDim2.fromScale(0.5, 0.5), AnchorPoint = Vector2.new(0.5, 0.5), BackgroundColor3 = T.bg, Visible = false }, gui), 12)
	mk("UISizeConstraint", { MaxSize = Vector2.new(620, 520) }, win)
	local title = lbl(win, "Fxield  |  by " .. init.author .. "  v" .. init.version, { Position = UDim2.fromOffset(10, 4), Size = UDim2.new(1, -120, 0, 26), Font = Enum.Font.GothamBlack, TextSize = 16, TextColor3 = T.accent })
	balanceLabel = lbl(win, "", { Position = UDim2.new(1, -230, 0, 4), Size = UDim2.fromOffset(190, 26), TextXAlignment = Enum.TextXAlignment.Right, Font = Enum.Font.GothamBold })
	btn(win, "X", function() win.Visible = false; stopPlacing(); selectCB = nil end, { Size = UDim2.fromOffset(30, 26), Position = UDim2.new(1, -36, 0, 4), BackgroundColor3 = T.bad })
	local tabBar = mk("ScrollingFrame", { Size = UDim2.new(1, -12, 0, 34), Position = UDim2.fromOffset(6, 32), BackgroundTransparency = 1, ScrollBarThickness = 0, AutomaticCanvasSize = Enum.AutomaticSize.X, CanvasSize = UDim2.new() }, win)
	mk("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 4) }, tabBar)
	statusLabel = lbl(win, init.persistent and "Ready" or "Ready (DataStore unavailable: this session will NOT save)", { Position = UDim2.new(0, 10, 1, -26), Size = UDim2.new(1, -20, 0, 22), TextSize = 13, TextColor3 = init.persistent and T.good or T.bad })
	local content = mk("Frame", { Size = UDim2.new(1, -12, 1, -100), Position = UDim2.fromOffset(6, 68), BackgroundTransparency = 1 }, win)

	local order = { { "Shop", buildShop }, { "Place", buildPlace }, { "Wires", buildWires }, { "Images", buildImages }, { "Base", buildBase }, { "Money", buildMoney } }
	for _, t in ipairs(order) do
		local name = t[1]
		local page = mk("ScrollingFrame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Visible = false, ScrollBarThickness = 4, AutomaticCanvasSize = Enum.AutomaticSize.Y, CanvasSize = UDim2.new() }, content)
		mk("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, page)
		pages[name] = page
		tabButtons[name] = btn(tabBar, name, function() showTab(name) end, { Size = UDim2.fromOffset(78, 30), BackgroundColor3 = T.row, TextColor3 = T.text })
		t[2](page)
	end
	setBalance(init.balance)
	open.Activated:Connect(function() win.Visible = not win.Visible; if win.Visible then showTab("Shop") end end)
	Net.on("Balance", function(d) setBalance(d.balance) end)
	UIS.InputBegan:Connect(function(i, gp) if not gp and i.KeyCode == Enum.KeyCode.F4 then open:Activate() end end)
end

return UI
