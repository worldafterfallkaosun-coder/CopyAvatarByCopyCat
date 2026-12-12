-- Check for table that is shared between executions.
if not shared then
	return warn("No shared, no script.")
end

-- Module table.
local AvatarCopier = { connections = {}, gui = nil }

-- Constants.
local LOCAL_AVATAR_NAME = "LocalAvatar"
local LOCAL_AVATAR_PARENT = "Avatar"
local COPY_COOLDOWN = 0.5
local CLICK_RAY_LENGTH = 1000
local MAX_RECENT = 8
local MAX_TOASTS = 4
local TOAST_LIFETIME = 3
local CONFIG_FOLDER = "AvatarCopier"
local CONFIG_PATH = "AvatarCopier/config.json"
local VERSION = "v2.5"

-- Accessory stacking.
local MAX_STACK = math.huge -- No limit. Set a number (for example 10) if you want to cap the stack.
local VERIFY_TIMEOUT = 6 -- Seconds to wait for the server to show the accessories on the character.
local ROLIMONS_URLS = {
	"https://api.rolimons.com/items/v1/itemdetails",
	"https://www.rolimons.com/itemapi/itemdetails",
}
local CATALOG_SEARCH_URL = "https://catalog.roblox.com/v1/search/items/details?Limit=10&IncludeNotForSale=true&Keyword="

local ASSET_TYPE_TO_ACCESSORY = {
	[8] = Enum.AccessoryType.Hat,
	[41] = Enum.AccessoryType.Hair,
	[42] = Enum.AccessoryType.Face,
	[43] = Enum.AccessoryType.Neck,
	[44] = Enum.AccessoryType.Shoulder,
	[45] = Enum.AccessoryType.Front,
	[46] = Enum.AccessoryType.Back,
	[47] = Enum.AccessoryType.Waist,
}

-- Items from the stock list, in the same order as the picture.
-- `id` is optional: when it is nil the script looks the item up by name at runtime.
-- If an item shows "ID not found" in the UI, paste its asset id here (id = 123456).
-- `alt` = other spellings of the name to try during lookup.
local CATALOG = {
	{ name = "Fiery Horns of the Netherworld", id = 215718515 },
	{ name = "Frozen Horns of the Frigid Planes", id = 74891470 },
	{ name = "Poisoned Horns of the Toxic Wasteland", id = 1744060292 },
	{ name = "Pink Queen of the Night" },
	{ name = "Silver King of the Night", id = 439945661 },
	{ name = "Gold King of the Night" },
	{ name = "Blue Queen of the Night", id = 553970606 },
	{ name = "Green Queen of the Night" },
	{ name = "St Patrick's Day Fairy", alt = { "St. Patrick's Day Fairy", "St. Patrick's Fairy" } },
	{ name = "Winter Fairy" },
	{ name = "8-Bit Royal Crown" },
	{ name = "8-Bit HP Bar" },
	{ name = "8-Bit Tabby Cat" },
	{ name = "8-Bit Roblox Coin" },
	{ name = "8-Bit Extra Life" },
	{ name = "Fall Fairy" },
	{ name = "Queen's Winter Tiara - Mariah Carey", alt = { "Queen's Winter Tiara", "Queen's Winter Tiara Mariah Carey" } },
	{ name = "Blue Inferno Skull" },
	{ name = "Flaming Pink Horned Helmet" },
	{ name = "Verdant Crown" },
	-- Body parts: only this one part is swapped, the rest of the body stays yours.
	{ name = "Headless Horseman (head)", id = 134082579, part = "Head", assetType = 17 },
	{ name = "Korblox Deathspeaker (right leg)", id = 139607718, part = "RightLeg", assetType = 31 },
}

local WINDOW_WIDTH = 540
local WINDOW_HEIGHT = 390
local HEADER_HEIGHT = 40
local STATUS_HEIGHT = 26
local SIDEBAR_WIDTH = 132
local NAV_HEIGHT = 34
local NAV_GAP = 4
local NAV_TOP = 12
local MIN_SCALE = 0.7
local MAX_SCALE = 1.3

local TAB_NAMES = { "Players", "Username", "Accessories", "Settings" }

local ACCENT_PRESETS = {
	{ name = "Indigo", color = Color3.fromRGB(94, 106, 255) },
	{ name = "Violet", color = Color3.fromRGB(155, 89, 255) },
	{ name = "Cyan", color = Color3.fromRGB(0, 184, 217) },
	{ name = "Emerald", color = Color3.fromRGB(46, 204, 113) },
	{ name = "Rose", color = Color3.fromRGB(255, 85, 130) },
	{ name = "Amber", color = Color3.fromRGB(255, 170, 0) },
}

local THEME = {
	background = Color3.fromRGB(15, 15, 21),
	header = Color3.fromRGB(21, 21, 29),
	surface = Color3.fromRGB(29, 29, 39),
	surfaceHover = Color3.fromRGB(40, 40, 54),
	stroke = Color3.fromRGB(50, 50, 66),
	accent = ACCENT_PRESETS[1].color,
	text = Color3.fromRGB(236, 236, 242),
	subtext = Color3.fromRGB(138, 138, 158),
	success = Color3.fromRGB(67, 181, 129),
	danger = Color3.fromRGB(237, 66, 69),
}

-- Services.
local playersService = game:GetService("Players")
local userInputService = game:GetService("UserInputService")
local tweenService = game:GetService("TweenService")
local httpService = game:GetService("HttpService")
local marketplaceService = game:GetService("MarketplaceService")
local httpRequest = request or http_request or (syn and syn.request) or (http and http.request)

-- Persistent settings.
local settings = {
	accent = 1,
	scale = 1,
	keybind = "RightShift",
	notifications = true,
	recent = {},
	favorites = {},
	accessories = {},
	buttonPos = {},
}

-- State.
local localPlayer = playersService.LocalPlayer
local localAvatar = nil
local lastCopy = 0
local busy = false
local clickCopyEnabled = false
local windowVisible = true
local listeningForKey = false
local currentTab = "Players"
local toggleKey = Enum.KeyCode.RightShift
local toastOrder = 0
local accentRefreshers = {}
local catalogReady = false
local applyToken = 0
local injected = {}
local itemById = {}
local refreshAccessoryCards = nil

local mainFrame = nil
local uiScale = nil
local toastHolder = nil
local navIndicator = nil
local statusLabel = nil
local statusDot = nil
local countLabel = nil
local playerList = nil
local recentList = nil
local searchBox = nil
local keybindButton = nil
local scaleLabel = nil
local navButtons = {}
local tabPages = {}
local swatchStrokes = {}

---Tween helper.
---@param instance Instance
---@param duration number
---@param goal table
local function tween(instance, duration, goal)
	tweenService:Create(instance, TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), goal):Play()
end

---Set a property instantly or tween it.
---@param instance Instance
---@param property string
---@param value any
---@param duration number?
local function paint(instance, property, value, duration)
	if duration and duration > 0 then
		tween(instance, duration, { [property] = value })
		return
	end

	instance[property] = value
end

---Create an instance with properties.
---@param className string
---@param properties table
---@param parent Instance?
---@return Instance
local function create(className, properties, parent)
	local instance = Instance.new(className)

	for key, value in pairs(properties) do
		instance[key] = value
	end

	instance.Parent = parent
	return instance
end

---Add rounded corners.
---@param instance Instance
---@param radius number
local function addCorner(instance, radius)
	create("UICorner", { CornerRadius = UDim.new(0, radius) }, instance)
end

---Add an outline stroke.
---@param instance Instance
---@param color Color3
---@param thickness number?
---@return UIStroke
local function addStroke(instance, color, thickness)
	return create("UIStroke", {
		Color = color,
		Thickness = thickness or 1,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, instance)
end

---Register a callback that runs now and whenever the accent changes.
---@param callback function
local function onAccentChanged(callback)
	table.insert(accentRefreshers, callback)
	callback(0)
end

---Save settings to disk.
local function saveConfig()
	if not writefile then
		return
	end

	pcall(function()
		if not isfolder(CONFIG_FOLDER) then
			makefolder(CONFIG_FOLDER)
		end

		writefile(CONFIG_PATH, httpService:JSONEncode(settings))
	end)
end

---Load settings from disk.
local function loadConfig()
	if not (isfile and readfile) or not isfile(CONFIG_PATH) then
		return
	end

	local success, decoded = pcall(function()
		return httpService:JSONDecode(readfile(CONFIG_PATH))
	end)

	if not success or type(decoded) ~= "table" then
		return
	end

	for key, value in pairs(decoded) do
		if settings[key] ~= nil and type(value) == type(settings[key]) then
			settings[key] = value
		end
	end

	settings.accent = math.clamp(math.floor(settings.accent), 1, #ACCENT_PRESETS)
	settings.scale = math.clamp(settings.scale, MIN_SCALE, MAX_SCALE)
end

---Resolve a status kind to a color.
---@param kind string
---@return Color3
local function kindColor(kind)
	if kind == "success" then
		return THEME.success
	end

	if kind == "error" then
		return THEME.danger
	end

	return THEME.accent
end

---Find the game's LocalAvatar module by name and parent name.
---@return table?
local function findLocalAvatar()
	if localAvatar then
		return localAvatar
	end

	for _, module in ipairs(getloadedmodules()) do
		if module.Name ~= LOCAL_AVATAR_NAME then continue end
		if not module.Parent or module.Parent.Name ~= LOCAL_AVATAR_PARENT then continue end

		-- Drop identity so the game module cannot see our environment.
		setthreadidentity(2)
		local success, result = pcall(require, module)
		setthreadidentity(8)

		if success and type(result) == "table" and result.HumanoidDescriber then
			localAvatar = result
			return localAvatar
		end
	end

	return nil
end

---Register catalog entries so merging works even before name lookup finishes.
for index, item in ipairs(CATALOG) do
	local aliases = { item.name }

	for _, alt in ipairs(item.alt or {}) do
		table.insert(aliases, alt)
	end

	item.aliases = aliases
	item.order = index
	item.state = "loading"
	item.accessoryType = Enum.AccessoryType.Hat

	if item.id then
		itemById[item.id] = item
	end
end

---Lowercase a name and drop everything that is not a letter or digit.
---@param text string
---@return string
local function normalizeName(text)
	return (string.gsub(string.lower(text), "[^%w]", ""))
end

---Get our own humanoid.
---@return Humanoid?
local function getHumanoid()
	local character = localPlayer.Character
	return character and character:FindFirstChildOfClass("Humanoid")
end

local LEGACY_PROPERTY = {
	[Enum.AccessoryType.Hat] = "HatAccessory",
	[Enum.AccessoryType.Hair] = "HairAccessory",
	[Enum.AccessoryType.Face] = "FaceAccessory",
	[Enum.AccessoryType.Neck] = "NeckAccessory",
	[Enum.AccessoryType.Shoulder] = "ShouldersAccessory",
	[Enum.AccessoryType.Front] = "FrontAccessory",
	[Enum.AccessoryType.Back] = "BackAccessory",
	[Enum.AccessoryType.Waist] = "WaistAccessory",
}

---Short note about the last merge, shown when something fails.
local lastMerge = "no merge yet"

---What each body part was before we replaced it, so deselecting can put it back.
local bodyBackup = {}

---Swap a single body part (head, leg...) on the description.
---@param description HumanoidDescription
---@param item table
local function applyPart(description, item)
	local ok, current = pcall(function()
		return description[item.part]
	end)

	if not ok or current == item.id then
		return
	end

	bodyBackup[item.part] = current

	pcall(function()
		description[item.part] = item.id
	end)
end

---Put a swapped body part back to what it was.
---@param description HumanoidDescription
---@param item table
local function restorePart(description, item)
	local ok, current = pcall(function()
		return description[item.part]
	end)

	if ok and current == item.id then
		pcall(function()
			description[item.part] = bodyBackup[item.part] or 0
		end)
	end

	bodyBackup[item.part] = nil
end

---Add or remove an id in the legacy comma-separated accessory property.
---Many games only read these string properties, so they are kept in sync with the accessory list.
---@param description HumanoidDescription
---@param accessoryType EnumItem
---@param id number
---@param wanted boolean
local function syncLegacy(description, accessoryType, id, wanted)
	local property = LEGACY_PROPERTY[accessoryType]
	if not property then
		return
	end

	local readOk, current = pcall(function()
		return description[property]
	end)

	if not readOk or type(current) ~= "string" then
		return
	end

	local parts = {}
	local found = false

	for part in string.gmatch(current, "[^,]+") do
		local trimmed = string.gsub(part, "%s+", "")

		if tonumber(trimmed) == id then
			found = true

			if wanted then
				table.insert(parts, trimmed)
			end
		else
			table.insert(parts, trimmed)
		end
	end

	if wanted and not found then
		table.insert(parts, tostring(id))
	end

	if wanted == found then
		return
	end

	pcall(function()
		description[property] = table.concat(parts, ",")
	end)
end

---Stack the selected accessories on top of whatever the description already wears.
---Accessories we added earlier but that are no longer selected get removed again.
---@param description HumanoidDescription
---@return boolean
local function mergeAccessories(description)
	local selected = settings.accessories

	if #selected == 0 and next(injected) == nil then
		return true
	end

	local selectedSet = {}
	for _, id in ipairs(selected) do
		selectedSet[id] = true
	end

	local removals = {}
	local removedSet = {}
	for id in pairs(injected) do
		if not selectedSet[id] then
			table.insert(removals, id)
			removedSet[id] = true
		end
	end

	local readOk, list = pcall(description.GetAccessories, description, true)
	readOk = readOk and type(list) == "table"

	local result = {}
	local present = {}
	local highest = {}

	if readOk then
		for _, entry in ipairs(list) do
			if not removedSet[entry.AssetId] then
				table.insert(result, entry)
				present[entry.AssetId] = true
				highest[entry.AccessoryType] = math.max(highest[entry.AccessoryType] or 0, entry.Order or 0)
			end
		end
	end

	local additions = {}

	for _, id in ipairs(selected) do
		local item = itemById[id]

		if item and not item.part and not present[id] then
			local accessoryType = item.accessoryType or Enum.AccessoryType.Hat
			highest[accessoryType] = (highest[accessoryType] or 0) + 1

			table.insert(result, {
				AssetId = id,
				AccessoryType = accessoryType,
				Order = highest[accessoryType],
				IsLayered = false,
			})

			table.insert(additions, id)
		end
	end

	local setOk = false
	if readOk then
		setOk = (pcall(description.SetAccessories, description, result, true))
	end

	-- Belt and braces: mirror every change into the legacy string properties.
	for _, id in ipairs(selected) do
		local item = itemById[id]

		if item and item.part then
			applyPart(description, item)
			injected[id] = true
		elseif item then
			syncLegacy(description, item.accessoryType or Enum.AccessoryType.Hat, id, true)
			injected[id] = true
		end
	end

	for _, id in ipairs(removals) do
		local item = itemById[id]

		if item and item.part then
			restorePart(description, item)
		else
			syncLegacy(description, item and item.accessoryType or Enum.AccessoryType.Hat, id, false)
		end

		injected[id] = nil
	end

	lastMerge = string.format("list read=%s set=%s added=%d", tostring(readOk), tostring(setOk), #additions)
	return true
end

---Names of the accessories currently on our character.
---@return string[]
local function characterAccessoryNames()
	local names = {}
	local character = localPlayer.Character

	if character then
		for _, child in ipairs(character:GetChildren()) do
			if child:IsA("Accessory") then
				table.insert(names, child.Name)
			end
		end
	end

	return names
end

---Return the ids from `ids` that are not on our character yet, plus a short report.
---An id counts as present when the applied description lists it or a matching Accessory is on the character.
---@param ids number[]
---@return number[], string
local function missingFromAppearance(ids)
	local have = {}
	local descriptionCount = "n/a"

	local humanoid = getHumanoid()
	if humanoid then
		local ok, description = pcall(humanoid.GetAppliedDescription, humanoid)

		if ok and description then
			for _, id in ipairs(ids) do
				local item = itemById[id]

				if item and item.part then
					local valueOk, value = pcall(function()
						return description[item.part]
					end)

					if valueOk and value == id then
						have[id] = true
					end
				end
			end

			local listOk, list = pcall(description.GetAccessories, description, true)
			description:Destroy()

			if listOk and type(list) == "table" then
				descriptionCount = tostring(#list)

				for _, entry in ipairs(list) do
					have[entry.AssetId] = true
				end
			end
		end
	end

	local names = characterAccessoryNames()
	local normalizedNames = {}
	for _, name in ipairs(names) do
		table.insert(normalizedNames, normalizeName(name))
	end

	local missing = {}

	for _, id in ipairs(ids) do
		local found = have[id] == true
		local item = itemById[id]

		if not found and item and not item.part then
			for _, alias in ipairs(item.aliases) do
				local key = normalizeName(alias)

				for _, normalized in ipairs(normalizedNames) do
					if key ~= "" and string.find(normalized, key, 1, true) then
						found = true
					end
				end
			end
		end

		if not found then
			table.insert(missing, id)
		end
	end

	local report = string.format(
		"merge: %s | description has %s accessories | character has %d: %s",
		lastMerge,
		descriptionCount,
		#names,
		table.concat(names, ", ")
	)

	return missing, report
end

---Push a HumanoidDescription through the game's own avatar pipeline.
---@param description HumanoidDescription
---@return boolean, string
local function pushDescription(description)
	local avatar = findLocalAvatar()
	if not avatar then
		description:Destroy()
		return false, "LocalAvatar module not found"
	end

	if os.clock() - lastCopy < COPY_COOLDOWN then
		description:Destroy()
		return false, "Cooldown, try again"
	end

	lastCopy = os.clock()

	-- Keep the stacked accessories on top of whatever avatar we push.
	mergeAccessories(description)

	local success, errorMessage = pcall(function()
		avatar.HumanoidDescriber:ReadFromDescription(description)
		avatar:Apply(true)
	end)

	description:Destroy()

	if not success then
		return false, tostring(errorMessage)
	end

	return true, "Avatar copied"
end

---Copy the exact applied avatar of a player in the server.
---@param target Player
---@return boolean, string
local function copyAvatar(target)
	local character = target.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return false, "Target has no character"
	end

	local success, description = pcall(humanoid.GetAppliedDescription, humanoid)
	if not success or not description then
		return false, "Failed to read avatar"
	end

	return pushDescription(description)
end

---Copy an avatar by username (in-server first, then any Roblox user).
---@param name string
---@return boolean, string
local function copyByUsername(name)
	name = string.gsub(name, "%s+", "")
	if name == "" then
		return false, "Enter a username"
	end

	local lowered = string.lower(name)

	-- Exact match, then prefix match.
	for pass = 1, 2 do
		for _, player in ipairs(playersService:GetPlayers()) do
			if player == localPlayer then continue end

			local userName = string.lower(player.Name)
			local displayName = string.lower(player.DisplayName)
			local exact = userName == lowered or displayName == lowered
			local prefix = string.sub(userName, 1, #lowered) == lowered or string.sub(displayName, 1, #lowered) == lowered

			if (pass == 1 and exact) or (pass == 2 and prefix) then
				return copyAvatar(player)
			end
		end
	end

	-- Not in server, fetch the user's saved avatar.
	local foundId, userId = pcall(playersService.GetUserIdFromNameAsync, playersService, name)
	if not foundId then
		return false, "User not found"
	end

	local success, description = pcall(playersService.GetHumanoidDescriptionFromUserId, playersService, userId)
	if not success or not description then
		return false, "Failed to fetch avatar"
	end

	return pushDescription(description)
end

---Restore our own avatar.
---@return boolean, string
local function resetAvatar()
	local success, description = pcall(playersService.GetHumanoidDescriptionFromUserId, playersService, localPlayer.UserId)
	if not success or not description then
		return false, "Failed to fetch own avatar"
	end

	local previousSelection, previousInjected = settings.accessories, injected
	settings.accessories = {}
	injected = {}

	local pushed, message = pushDescription(description)

	if pushed then
		saveConfig()
	else
		settings.accessories, injected = previousSelection, previousInjected
	end

	if refreshAccessoryCards then
		refreshAccessoryCards()
	end

	return pushed, pushed and "Avatar reset" or message
end

---Set the status bar text and dot color.
---@param text string
---@param kind string
local function setStatus(text, kind)
	if not statusLabel then
		return
	end

	statusLabel.Text = text
	tween(statusDot, 0.2, { BackgroundColor3 = kindColor(kind) })
end

---Show a toast notification.
---@param text string
---@param kind string
local function showToast(text, kind)
	if not toastHolder then
		return
	end

	toastOrder = toastOrder + 1

	local toast = create("CanvasGroup", {
		Size = UDim2.new(1, 0, 0, 44),
		BackgroundColor3 = THEME.header,
		BorderSizePixel = 0,
		GroupTransparency = 1,
		LayoutOrder = toastOrder,
	}, toastHolder)
	addCorner(toast, 8)
	addStroke(toast, THEME.stroke)

	create("Frame", {
		Size = UDim2.new(0, 3, 1, 0),
		BackgroundColor3 = kindColor(kind),
		BorderSizePixel = 0,
	}, toast)

	create("TextLabel", {
		Size = UDim2.new(1, -26, 1, 0),
		Position = UDim2.new(0, 16, 0, 0),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = THEME.text,
		Text = text,
	}, toast)

	-- Drop the oldest toast when over the cap.
	local active = {}
	for _, child in ipairs(toastHolder:GetChildren()) do
		if child:IsA("CanvasGroup") then
			table.insert(active, child)
		end
	end

	if #active > MAX_TOASTS then
		table.sort(active, function(a, b)
			return a.LayoutOrder < b.LayoutOrder
		end)
		active[1]:Destroy()
	end

	tween(toast, 0.2, { GroupTransparency = 0 })

	task.delay(TOAST_LIFETIME, function()
		if not toast.Parent then
			return
		end

		tween(toast, 0.25, { GroupTransparency = 1 })
		task.wait(0.25)
		toast:Destroy()
	end)
end

---Update the status bar and optionally show a toast.
---@param text string
---@param kind string
local function notify(text, kind)
	setStatus(text, kind)

	if settings.notifications then
		showToast(text, kind)
	end
end

---Run a copy action once at a time.
---@param action function
---@param rememberName string?
local function runAction(action, rememberName)
	if busy then
		setStatus("Busy, please wait", "info")
		return false
	end

	busy = true
	setStatus("Working...", "info")

	local ok, success, message = pcall(action)
	busy = false

	if not ok then
		success, message = false, "Unexpected error"
	end

	notify(message, success and "success" or "error")
	return success, rememberName
end

---Check whether a player is pinned.
---@param player Player
---@return boolean
local function isPinned(player)
	return settings.favorites[tostring(player.UserId)] == true
end

---Create a styled button with hover feedback.
---@param parent Instance
---@param text string
---@param height number
---@param style string?
---@param static boolean?
---@return TextButton
local function createButton(parent, text, height, style, static)
	local hovered = false

	local function baseColor()
		if style == "accent" then
			return THEME.accent
		end

		if style == "danger" then
			return THEME.danger
		end

		return THEME.surface
	end

	local button = create("TextButton", {
		Size = UDim2.new(1, 0, 0, height),
		BackgroundColor3 = baseColor(),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		TextColor3 = THEME.text,
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		Text = text,
	}, parent)
	addCorner(button, 8)

	-- Resolve color for the current hover state.
	local function render(duration)
		local base = baseColor()
		local target = base

		if hovered then
			target = style and base:Lerp(Color3.new(1, 1, 1), 0.12) or THEME.surfaceHover
		end

		paint(button, "BackgroundColor3", target, duration)
	end

	button.MouseEnter:Connect(function()
		hovered = true
		render(0.15)
	end)

	button.MouseLeave:Connect(function()
		hovered = false
		render(0.15)
	end)

	if style == "accent" and not static then
		onAccentChanged(render)
	end

	return button
end

---Create a text input with focus highlight.
---@param parent Instance
---@param placeholder string
---@param size UDim2
---@return Frame, TextBox
local function createInput(parent, placeholder, size)
	local container = create("Frame", {
		Size = size,
		BackgroundColor3 = THEME.surface,
		BorderSizePixel = 0,
	}, parent)
	addCorner(container, 8)

	local stroke = addStroke(container, THEME.stroke)

	local box = create("TextBox", {
		Size = UDim2.new(1, -24, 1, 0),
		Position = UDim2.new(0, 12, 0, 0),
		BackgroundTransparency = 1,
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = THEME.text,
		PlaceholderColor3 = THEME.subtext,
		PlaceholderText = placeholder,
		ClearTextOnFocus = false,
		Text = "",
	}, container)

	box.Focused:Connect(function()
		tween(stroke, 0.15, { Color = THEME.accent })
	end)

	box.FocusLost:Connect(function()
		tween(stroke, 0.15, { Color = THEME.stroke })
	end)

	return container, box
end

---Create a section header label.
---@param parent Instance
---@param text string
local function createSectionLabel(parent, text)
	create("TextLabel", {
		Size = UDim2.new(1, 0, 0, 18),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = THEME.subtext,
		Text = string.upper(text),
	}, parent)
end

---Create a toggle row with a description.
---@param parent Instance
---@param text string
---@param description string
---@param default boolean
---@param callback function
local function createToggle(parent, text, description, default, callback)
	local state = default

	local row = create("TextButton", {
		Size = UDim2.new(1, -8, 0, 46),
		BackgroundColor3 = THEME.surface,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Text = "",
	}, parent)
	addCorner(row, 8)

	create("TextLabel", {
		Size = UDim2.new(1, -70, 0, 16),
		Position = UDim2.new(0, 12, 0, 7),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = THEME.text,
		Text = text,
	}, row)

	create("TextLabel", {
		Size = UDim2.new(1, -70, 0, 14),
		Position = UDim2.new(0, 12, 0, 24),
		BackgroundTransparency = 1,
		Font = Enum.Font.Gotham,
		TextSize = 11,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = THEME.subtext,
		Text = description,
	}, row)

	local track = create("Frame", {
		Size = UDim2.fromOffset(38, 20),
		Position = UDim2.new(1, -50, 0.5, -10),
		BackgroundColor3 = THEME.stroke,
		BorderSizePixel = 0,
	}, row)
	addCorner(track, 10)

	local knob = create("Frame", {
		Size = UDim2.fromOffset(14, 14),
		Position = UDim2.new(0, 3, 0.5, -7),
		BackgroundColor3 = THEME.text,
		BorderSizePixel = 0,
	}, track)
	addCorner(knob, 7)

	-- Sync visuals with state.
	local function render(duration)
		paint(track, "BackgroundColor3", state and THEME.accent or THEME.stroke, duration)
		paint(knob, "Position", state and UDim2.new(1, -17, 0.5, -7) or UDim2.new(0, 3, 0.5, -7), duration)
	end

	onAccentChanged(render)

	row.MouseButton1Click:Connect(function()
		state = not state
		render(0.15)
		callback(state)
	end)
end

---Rebuild the player list, applying search and pin sorting.
local function refreshList()
	if not playerList then
		return
	end

	for _, child in ipairs(playerList:GetChildren()) do
		if child:IsA("Frame") or child:IsA("TextLabel") then
			child:Destroy()
		end
	end

	local filter = string.lower(searchBox and searchBox.Text or "")
	local others = {}
	local visible = {}

	for _, player in ipairs(playersService:GetPlayers()) do
		if player == localPlayer then continue end

		table.insert(others, player)

		local matches = filter == ""
			or string.find(string.lower(player.Name), filter, 1, true)
			or string.find(string.lower(player.DisplayName), filter, 1, true)

		if matches then
			table.insert(visible, player)
		end
	end

	table.sort(visible, function(a, b)
		local pinnedA, pinnedB = isPinned(a), isPinned(b)
		if pinnedA ~= pinnedB then
			return pinnedA
		end

		return string.lower(a.DisplayName) < string.lower(b.DisplayName)
	end)

	if countLabel then
		countLabel.Text = #visible .. " / " .. #others .. " players"
	end

	if #visible == 0 then
		create("TextLabel", {
			Size = UDim2.new(1, -8, 0, 80),
			BackgroundTransparency = 1,
			Font = Enum.Font.Gotham,
			TextSize = 12,
			TextColor3 = THEME.subtext,
			Text = filter == "" and "No other players in this server" or "No players match your search",
		}, playerList)
		return
	end

	for index, player in ipairs(visible) do
		local pinned = isPinned(player)

		local row = create("Frame", {
			Size = UDim2.new(1, -8, 0, 46),
			BackgroundColor3 = THEME.surface,
			BorderSizePixel = 0,
			LayoutOrder = index,
		}, playerList)
		addCorner(row, 8)

		if pinned then
			addStroke(row, THEME.accent)
		end

		local icon = create("ImageLabel", {
			Size = UDim2.fromOffset(32, 32),
			Position = UDim2.new(0, 8, 0.5, -16),
			BackgroundColor3 = THEME.surfaceHover,
			BorderSizePixel = 0,
			Image = "rbxthumb://type=AvatarHeadShot&id=" .. player.UserId .. "&w=48&h=48",
		}, row)
		addCorner(icon, 16)

		create("TextLabel", {
			Size = UDim2.new(1, -168, 0, 16),
			Position = UDim2.new(0, 48, 0, 7),
			BackgroundTransparency = 1,
			Font = Enum.Font.GothamBold,
			TextSize = 13,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			TextColor3 = THEME.text,
			Text = player.DisplayName,
		}, row)

		create("TextLabel", {
			Size = UDim2.new(1, -168, 0, 14),
			Position = UDim2.new(0, 48, 0, 24),
			BackgroundTransparency = 1,
			Font = Enum.Font.Gotham,
			TextSize = 11,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			TextColor3 = THEME.subtext,
			Text = "@" .. player.Name,
		}, row)

		local pinButton = createButton(row, pinned and "Pinned" or "Pin", 26, pinned and "accent" or nil, true)
		pinButton.Size = UDim2.fromOffset(48, 26)
		pinButton.Position = UDim2.new(1, -118, 0.5, -13)

		pinButton.MouseButton1Click:Connect(function()
			local key = tostring(player.UserId)
			settings.favorites[key] = (not pinned) or nil
			saveConfig()
			refreshList()
		end)

		local copyButton = createButton(row, "Copy", 26, "accent", true)
		copyButton.Size = UDim2.fromOffset(54, 26)
		copyButton.Position = UDim2.new(1, -62, 0.5, -13)

		copyButton.MouseButton1Click:Connect(function()
			runAction(function()
				local success, message = copyAvatar(player)
				return success, message .. ": " .. player.Name
			end)
		end)

		row.MouseEnter:Connect(function()
			tween(row, 0.15, { BackgroundColor3 = THEME.surfaceHover })
		end)

		row.MouseLeave:Connect(function()
			tween(row, 0.15, { BackgroundColor3 = THEME.surface })
		end)
	end
end

---Rebuild the recent usernames list.
local function refreshRecent()
	if not recentList then
		return
	end

	for _, child in ipairs(recentList:GetChildren()) do
		if child:IsA("Frame") or child:IsA("TextLabel") then
			child:Destroy()
		end
	end

	if #settings.recent == 0 then
		create("TextLabel", {
			Size = UDim2.new(1, -8, 0, 60),
			BackgroundTransparency = 1,
			Font = Enum.Font.Gotham,
			TextSize = 12,
			TextColor3 = THEME.subtext,
			Text = "No recent usernames yet",
		}, recentList)
		return
	end

	for index, name in ipairs(settings.recent) do
		local row = create("Frame", {
			Size = UDim2.new(1, -8, 0, 32),
			BackgroundColor3 = THEME.surface,
			BorderSizePixel = 0,
			LayoutOrder = index,
		}, recentList)
		addCorner(row, 8)

		local nameButton = create("TextButton", {
			Size = UDim2.new(1, -40, 1, 0),
			BackgroundTransparency = 1,
			AutoButtonColor = false,
			Font = Enum.Font.GothamMedium,
			TextSize = 12,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = THEME.text,
			Text = name,
		}, row)
		create("UIPadding", { PaddingLeft = UDim.new(0, 12) }, nameButton)

		local removeButton = create("TextButton", {
			Size = UDim2.fromOffset(24, 24),
			Position = UDim2.new(1, -30, 0.5, -12),
			BackgroundColor3 = THEME.danger,
			BackgroundTransparency = 1,
			AutoButtonColor = false,
			Font = Enum.Font.GothamBold,
			TextSize = 12,
			TextColor3 = THEME.subtext,
			Text = "X",
		}, row)
		addCorner(removeButton, 6)

		nameButton.MouseButton1Click:Connect(function()
			runAction(function()
				local success, message = copyByUsername(name)
				return success, message .. ": " .. name
			end)
		end)

		removeButton.MouseButton1Click:Connect(function()
			table.remove(settings.recent, index)
			saveConfig()
			refreshRecent()
		end)

		removeButton.MouseEnter:Connect(function()
			tween(removeButton, 0.15, { BackgroundTransparency = 0, TextColor3 = THEME.text })
		end)

		removeButton.MouseLeave:Connect(function()
			tween(removeButton, 0.15, { BackgroundTransparency = 1, TextColor3 = THEME.subtext })
		end)

		row.MouseEnter:Connect(function()
			tween(row, 0.15, { BackgroundColor3 = THEME.surfaceHover })
		end)

		row.MouseLeave:Connect(function()
			tween(row, 0.15, { BackgroundColor3 = THEME.surface })
		end)
	end
end

---Remember a successfully copied username.
---@param name string
local function addRecent(name)
	for index, existing in ipairs(settings.recent) do
		if string.lower(existing) == string.lower(name) then
			table.remove(settings.recent, index)
			break
		end
	end

	table.insert(settings.recent, 1, name)

	while #settings.recent > MAX_RECENT do
		table.remove(settings.recent)
	end

	saveConfig()
	refreshRecent()
end

---Switch the visible tab and slide the indicator.
---@param name string
local function selectTab(name)
	currentTab = name

	for tabName, page in pairs(tabPages) do
		page.Visible = tabName == name
	end

	for tabName, button in pairs(navButtons) do
		local active = tabName == name
		tween(button, 0.15, {
			BackgroundTransparency = active and 0 or 1,
			TextColor3 = active and THEME.text or THEME.subtext,
		})
	end

	local index = table.find(TAB_NAMES, name) or 1
	tween(navIndicator, 0.2, {
		Position = UDim2.new(0, 0, 0, NAV_TOP + (index - 1) * (NAV_HEIGHT + NAV_GAP) + 6),
	})
end

---Show or hide the main window with an animation.
---@param visible boolean
local function setVisible(visible)
	windowVisible = visible

	if visible then
		mainFrame.Visible = true
		mainFrame.GroupTransparency = 1
		uiScale.Scale = settings.scale * 0.95
		tween(mainFrame, 0.2, { GroupTransparency = 0 })
		tween(uiScale, 0.2, { Scale = settings.scale })
		return
	end

	tween(mainFrame, 0.15, { GroupTransparency = 1 })
	tween(uiScale, 0.15, { Scale = settings.scale * 0.95 })

	task.delay(0.15, function()
		if not windowVisible and mainFrame.Parent then
			mainFrame.Visible = false
		end
	end)
end

---Apply an accent preset.
---@param index number
local function applyAccent(index)
	settings.accent = index
	THEME.accent = ACCENT_PRESETS[index].color
	saveConfig()

	for _, callback in ipairs(accentRefreshers) do
		callback(0.2)
	end

	for swatchIndex, stroke in pairs(swatchStrokes) do
		stroke.Transparency = swatchIndex == index and 0 or 1
	end

	selectTab(currentTab)
	refreshList()
end

---Apply a new interface scale.
---@param value number
local function applyScale(value)
	settings.scale = math.clamp(math.floor(value * 10 + 0.5) / 10, MIN_SCALE, MAX_SCALE)
	uiScale.Scale = settings.scale
	scaleLabel.Text = math.floor(settings.scale * 100 + 0.5) .. "%"
	saveConfig()
end

---Handle keybinds, key rebinding, and click-to-copy.
---@param input InputObject
---@param processed boolean
local function onInputBegan(input, processed)
	-- Capture the next key while rebinding.
	if listeningForKey then
		if input.UserInputType ~= Enum.UserInputType.Keyboard or input.KeyCode == Enum.KeyCode.Unknown then
			return
		end

		listeningForKey = false

		if input.KeyCode ~= Enum.KeyCode.Escape then
			toggleKey = input.KeyCode
			settings.keybind = input.KeyCode.Name
			saveConfig()
			notify("Toggle key set to " .. toggleKey.Name, "success")
		end

		keybindButton.Text = toggleKey.Name
		return
	end

	if processed then
		return
	end

	if input.KeyCode == toggleKey then
		setVisible(not windowVisible)
		return
	end

	if not clickCopyEnabled then
		return
	end

	local inputType = input.UserInputType
	if inputType ~= Enum.UserInputType.MouseButton1 and inputType ~= Enum.UserInputType.Touch then
		return
	end

	local camera = workspace.CurrentCamera
	if not camera then
		return
	end

	local ray = camera:ScreenPointToRay(input.Position.X, input.Position.Y)

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { localPlayer.Character }

	local result = workspace:Raycast(ray.Origin, ray.Direction * CLICK_RAY_LENGTH, params)
	if not result then
		return
	end

	local model = result.Instance:FindFirstAncestorOfClass("Model")
	local target = model and playersService:GetPlayerFromCharacter(model)
	if not target or target == localPlayer then
		return
	end

	runAction(function()
		local success, message = copyAvatar(target)
		return success, message .. ": " .. target.Name
	end)
end

---Make the header drag the main window.
---@param header Frame
---@param main Frame
local function makeDraggable(header, main)
	local dragging = false
	local dragStart = nil
	local startPosition = nil

	header.InputBegan:Connect(function(input)
		local inputType = input.UserInputType
		if inputType ~= Enum.UserInputType.MouseButton1 and inputType ~= Enum.UserInputType.Touch then
			return
		end

		dragging = true
		dragStart = input.Position
		startPosition = main.Position
	end)

	table.insert(AvatarCopier.connections, userInputService.InputChanged:Connect(function(input)
		if not dragging then
			return
		end

		local inputType = input.UserInputType
		if inputType ~= Enum.UserInputType.MouseMovement and inputType ~= Enum.UserInputType.Touch then
			return
		end

		local delta = input.Position - dragStart
		main.Position = UDim2.new(
			startPosition.X.Scale,
			startPosition.X.Offset + delta.X,
			startPosition.Y.Scale,
			startPosition.Y.Offset + delta.Y
		)
	end))

	table.insert(AvatarCopier.connections, userInputService.InputEnded:Connect(function(input)
		local inputType = input.UserInputType
		if inputType == Enum.UserInputType.MouseButton1 or inputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end))
end

---Build the players page.
---@param page Frame
local function buildPlayersPage(page)
	local searchContainer, box = createInput(page, "Search by name or display name...", UDim2.new(1, 0, 0, 32))
	searchBox = box
	searchBox.Size = UDim2.new(1, -48, 1, 0)

	local clearButton = create("TextButton", {
		Size = UDim2.fromOffset(22, 22),
		Position = UDim2.new(1, -28, 0.5, -11),
		BackgroundColor3 = THEME.surfaceHover,
		AutoButtonColor = false,
		Visible = false,
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = THEME.subtext,
		Text = "X",
	}, searchContainer)
	addCorner(clearButton, 6)

	clearButton.MouseButton1Click:Connect(function()
		searchBox.Text = ""
	end)

	table.insert(AvatarCopier.connections, searchBox:GetPropertyChangedSignal("Text"):Connect(function()
		clearButton.Visible = searchBox.Text ~= ""
		refreshList()
	end))

	playerList = create("ScrollingFrame", {
		Position = UDim2.new(0, 0, 0, 40),
		Size = UDim2.new(1, 0, 1, -40),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 3,
		ScrollBarImageColor3 = THEME.accent,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
	}, page)

	create("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, playerList)

	onAccentChanged(function(duration)
		paint(playerList, "ScrollBarImageColor3", THEME.accent, duration)
	end)
end

---Build the username page.
---@param page Frame
local function buildUsernamePage(page)
	create("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }, page)

	createSectionLabel(page, "Copy by username")

	local row = create("Frame", {
		Size = UDim2.new(1, 0, 0, 34),
		BackgroundTransparency = 1,
	}, page)

	local _, box = createInput(row, "Username or display name", UDim2.new(1, -96, 1, 0))

	local copyButton = createButton(row, "Copy", 34, "accent")
	copyButton.Size = UDim2.fromOffset(88, 34)
	copyButton.Position = UDim2.new(1, -88, 0, 0)

	local function submit()
		local name = string.gsub(box.Text, "%s+", "")
		local success = runAction(function()
			return copyByUsername(box.Text)
		end)

		if success and name ~= "" then
			addRecent(name)
		end
	end

	copyButton.MouseButton1Click:Connect(submit)

	table.insert(AvatarCopier.connections, box.FocusLost:Connect(function(enterPressed)
		if enterPressed then
			submit()
		end
	end))

	createSectionLabel(page, "Recent")

	recentList = create("ScrollingFrame", {
		Size = UDim2.new(1, 0, 1, -80),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 3,
		ScrollBarImageColor3 = THEME.accent,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
	}, page)

	create("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, recentList)

	onAccentChanged(function(duration)
		paint(recentList, "ScrollBarImageColor3", THEME.accent, duration)
	end)
end

---Fetch and decode a JSON url through the executor's request function.
---@param url string
---@return table?
local function fetchJson(url)
	if not httpRequest then
		return nil
	end

	local ok, response = pcall(httpRequest, { Url = url, Method = "GET" })
	if not ok or type(response) ~= "table" or type(response.Body) ~= "string" then
		return nil
	end

	if response.StatusCode and response.StatusCode ~= 200 then
		return nil
	end

	local decodeOk, data = pcall(httpService.JSONDecode, httpService, response.Body)
	if decodeOk and type(data) == "table" then
		return data
	end

	return nil
end

---Find missing asset ids by name, then check every id is really an accessory.
local function resolveCatalog()
	local needLookup = false

	for _, item in ipairs(CATALOG) do
		if not item.id then
			needLookup = true
		end
	end

	-- Pass 1: Rolimons name -> id table (one request covers every limited).
	if needLookup then
		local byName = {}

		for _, url in ipairs(ROLIMONS_URLS) do
			local data = fetchJson(url)

			if data and type(data.items) == "table" then
				for idText, row in pairs(data.items) do
					local id = tonumber(idText)

					if id and type(row) == "table" and type(row[1]) == "string" then
						local key = normalizeName(row[1])

						-- Lowest id = the original item, not a copycat.
						if not byName[key] or id < byName[key] then
							byName[key] = id
						end
					end
				end

				break
			end
		end

		for _, item in ipairs(CATALOG) do
			if not item.id then
				for _, alias in ipairs(item.aliases) do
					local found = byName[normalizeName(alias)]

					if found then
						item.id = found
						break
					end
				end
			end
		end
	end

	-- Pass 2: Roblox catalog search for anything still missing (exact name, made by Roblox).
	for _, item in ipairs(CATALOG) do
		if not item.id then
			local data = fetchJson(CATALOG_SEARCH_URL .. httpService:UrlEncode(item.name))

			if data and type(data.data) == "table" then
				for _, result in ipairs(data.data) do
					local byRoblox = result.creatorTargetId == 1 or result.creatorName == "Roblox"

					if byRoblox and type(result.name) == "string" and tonumber(result.id) then
						local resultKey = normalizeName(result.name)

						for _, alias in ipairs(item.aliases) do
							if resultKey == normalizeName(alias) then
								item.id = tonumber(result.id)
							end
						end
					end

					if item.id then
						break
					end
				end
			end
		end
	end

	-- Pass 3: confirm each id is an accessory and read its real accessory type.
	for _, item in ipairs(CATALOG) do
		if not item.id then
			item.state = "missing"
		else
			itemById[item.id] = item

			local ok, info = pcall(marketplaceService.GetProductInfo, marketplaceService, item.id, Enum.InfoType.Asset)

			if ok and type(info) == "table" then
				local accessoryType = ASSET_TYPE_TO_ACCESSORY[info.AssetTypeId]

				if item.part then
					accessoryType = true
				end

				if accessoryType then
					if not item.part then
						item.accessoryType = accessoryType
					end

					item.state = (item.part and info.AssetTypeId ~= item.assetType) and "unverified" or "ready"
				else
					item.state = "invalid"
					itemById[item.id] = nil
				end
			else
				-- Could not verify, keep the default Hat type and let the user try it.
				item.state = "unverified"
			end
		end
	end

	-- Drop saved selections that no longer exist.
	local kept = {}
	for _, id in ipairs(settings.accessories) do
		if itemById[id] then
			table.insert(kept, id)
		end
	end
	settings.accessories = kept

	catalogReady = true
end

---Put the selected stack on our character and confirm the server shows it.
---@return boolean, string
local function applyAccessories()
	local waited = 0
	while not catalogReady and waited < 12 do
		task.wait(0.25)
		waited += 0.25
	end

	local ids = {}
	for _, id in ipairs(settings.accessories) do
		if itemById[id] then
			table.insert(ids, id)
		end
	end

	local attempts = 0
	local missing = ids
	local report = ""

	repeat
		attempts += 1

		local remaining = COPY_COOLDOWN - (os.clock() - lastCopy)
		if remaining > 0 then
			task.wait(remaining + 0.05)
		end

		local humanoid = getHumanoid()
		if not humanoid then
			return false, "No character yet"
		end

		local ok, description = pcall(humanoid.GetAppliedDescription, humanoid)
		if not ok or not description then
			return false, "Failed to read avatar"
		end

		-- pushDescription merges the selected accessories itself.
		local pushed, message = pushDescription(description)
		if not pushed then
			return false, message
		end

		if #ids == 0 then
			return true, "Accessories cleared"
		end

		local deadline = os.clock() + VERIFY_TIMEOUT
		repeat
			task.wait(0.4)
			missing, report = missingFromAppearance(ids)
		until #missing == 0 or os.clock() >= deadline
	until #missing == 0 or attempts >= 2

	if #missing == 0 then
		return true, #ids .. " accessory layer(s) equipped"
	end

	local names = {}
	for _, id in ipairs(missing) do
		table.insert(names, itemById[id].name)
	end

	-- Full details go to the executor console so we can see what the game did.
	warn("[AvatarCopier] accessories not on character -> " .. report)

	return false, "Not on character: " .. table.concat(names, ", ") .. " (" .. lastMerge .. ")"
end

---Apply after the user stops clicking for a moment.
local function queueApply()
	applyToken += 1
	local token = applyToken

	task.delay(0.4, function()
		if token ~= applyToken or not AvatarCopier.gui then
			return
		end

		local waited = 0
		while busy and waited < 10 do
			task.wait(0.2)
			waited += 0.2
		end

		if token ~= applyToken or not AvatarCopier.gui then
			return
		end

		runAction(applyAccessories)
	end)
end

---Build the accessories page.
---@param page Frame
local function buildAccessoriesPage(page)
	local top = create("Frame", {
		Size = UDim2.new(1, 0, 0, 32),
		BackgroundTransparency = 1,
	}, page)

	local _, box = createInput(top, "Search accessories", UDim2.new(1, -138, 1, 0))

	local applyButton = createButton(top, "Apply", 32, "accent")
	applyButton.Size = UDim2.fromOffset(64, 32)
	applyButton.Position = UDim2.new(1, -130, 0, 0)

	local clearButton = createButton(top, "Clear", 32, "danger")
	clearButton.Size = UDim2.fromOffset(60, 32)
	clearButton.Position = UDim2.new(1, -60, 0, 0)

	local layersLabel = create("TextLabel", {
		Size = UDim2.new(1, 0, 0, 16),
		Position = UDim2.new(0, 0, 0, 38),
		BackgroundTransparency = 1,
		Font = Enum.Font.Gotham,
		TextSize = 11,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = THEME.subtext,
		Text = "",
	}, page)

	local grid = create("ScrollingFrame", {
		Position = UDim2.new(0, 0, 0, 58),
		Size = UDim2.new(1, 0, 1, -58),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 3,
		ScrollBarImageColor3 = THEME.accent,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
	}, page)

	create("UIGridLayout", {
		CellSize = UDim2.fromOffset(118, 108),
		CellPadding = UDim2.fromOffset(6, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, grid)

	create("UIPadding", {
		PaddingLeft = UDim.new(0, 2),
		PaddingTop = UDim.new(0, 2),
		PaddingRight = UDim.new(0, 6),
		PaddingBottom = UDim.new(0, 4),
	}, grid)

	local cards = {}
	local amber = Color3.fromRGB(255, 170, 0)

	local function stateColor(state)
		if state == "ready" then
			return THEME.success
		end

		if state == "unverified" then
			return amber
		end

		if state == "missing" or state == "invalid" then
			return THEME.danger
		end

		return THEME.subtext
	end

	refreshAccessoryCards = function()
		local query = string.lower(box.Text)
		local unresolved = 0

		for _, entry in ipairs(cards) do
			local item = entry.item
			local index = item.id and table.find(settings.accessories, item.id)
			local unusable = item.state == "missing" or item.state == "invalid"

			if unusable then
				unresolved += 1
			end

			if item.id and entry.image.Image == "" then
				entry.image.Image = "rbxthumb://type=Asset&id=" .. item.id .. "&w=150&h=150"
			end

			entry.stroke.Color = index and THEME.accent or THEME.stroke
			entry.stroke.Thickness = index and 2 or 1
			entry.badge.Visible = index ~= nil
			entry.badge.Text = index and tostring(index) or ""
			entry.badge.BackgroundColor3 = THEME.accent
			entry.image.ImageTransparency = unusable and 0.7 or 0
			entry.nameLabel.TextColor3 = unusable and THEME.subtext or THEME.text
			entry.dot.BackgroundColor3 = stateColor(item.state)
			entry.frame.Visible = query == "" or string.find(string.lower(item.name), query, 1, true) ~= nil
		end

		local text

		if MAX_STACK == math.huge then
			text = string.format("%d layers - tap a card to stack", #settings.accessories)
		else
			text = string.format("%d/%d layers - tap a card to stack", #settings.accessories, MAX_STACK)
		end

		if not catalogReady then
			text = text .. " - loading items..."
		elseif unresolved > 0 then
			text = text .. " - " .. unresolved .. " not found"
		end

		layersLabel.Text = text
		grid.ScrollBarImageColor3 = THEME.accent
	end

	local function toggleAccessory(item)
		if not item.id then
			notify(item.name .. (catalogReady and ": ID not found" or ": still loading"), "error")
			return
		end

		if item.state == "missing" or item.state == "invalid" then
			notify(item.name .. (item.state == "invalid" and ": not an accessory" or ": ID not found"), "error")
			return
		end

		local index = table.find(settings.accessories, item.id)

		if index then
			table.remove(settings.accessories, index)
		else
			if #settings.accessories >= MAX_STACK then
				notify("Max " .. MAX_STACK .. " layers", "error")
				return
			end

			table.insert(settings.accessories, item.id)
		end

		saveConfig()
		refreshAccessoryCards()
		queueApply()
	end

	for _, item in ipairs(CATALOG) do
		local frame = create("Frame", {
			BackgroundColor3 = THEME.surface,
			BorderSizePixel = 0,
			LayoutOrder = item.order,
		}, grid)
		addCorner(frame, 8)

		local stroke = addStroke(frame, THEME.stroke, 1)

		local image = create("ImageLabel", {
			Size = UDim2.fromOffset(64, 64),
			Position = UDim2.new(0.5, -32, 0, 8),
			BackgroundTransparency = 1,
			ScaleType = Enum.ScaleType.Fit,
			Image = "",
		}, frame)

		local nameLabel = create("TextLabel", {
			Size = UDim2.new(1, -10, 0, 28),
			Position = UDim2.new(0, 5, 0, 76),
			BackgroundTransparency = 1,
			Font = Enum.Font.GothamMedium,
			TextSize = 10,
			TextWrapped = true,
			TextTruncate = Enum.TextTruncate.AtEnd,
			TextYAlignment = Enum.TextYAlignment.Top,
			TextColor3 = THEME.text,
			Text = item.name,
		}, frame)

		local badge = create("TextLabel", {
			Size = UDim2.fromOffset(18, 18),
			Position = UDim2.fromOffset(6, 6),
			BackgroundColor3 = THEME.accent,
			BorderSizePixel = 0,
			Font = Enum.Font.GothamBold,
			TextSize = 10,
			TextColor3 = Color3.new(1, 1, 1),
			Text = "",
			Visible = false,
			ZIndex = 3,
		}, frame)
		addCorner(badge, 9)

		local dot = create("Frame", {
			Size = UDim2.fromOffset(8, 8),
			Position = UDim2.new(1, -14, 0, 6),
			BackgroundColor3 = THEME.subtext,
			BorderSizePixel = 0,
			ZIndex = 3,
		}, frame)
		addCorner(dot, 4)

		local button = create("TextButton", {
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Text = "",
			ZIndex = 4,
		}, frame)

		button.MouseEnter:Connect(function()
			tween(frame, 0.15, { BackgroundColor3 = THEME.surfaceHover })
		end)

		button.MouseLeave:Connect(function()
			tween(frame, 0.15, { BackgroundColor3 = THEME.surface })
		end)

		button.MouseButton1Click:Connect(function()
			toggleAccessory(item)
		end)

		table.insert(cards, {
			item = item,
			frame = frame,
			stroke = stroke,
			image = image,
			nameLabel = nameLabel,
			badge = badge,
			dot = dot,
		})
	end

	applyButton.MouseButton1Click:Connect(function()
		applyToken += 1
		runAction(applyAccessories)
	end)

	clearButton.MouseButton1Click:Connect(function()
		if #settings.accessories == 0 and next(injected) == nil then
			notify("No accessories equipped", "info")
			return
		end

		settings.accessories = {}
		saveConfig()
		refreshAccessoryCards()
		queueApply()
	end)

	table.insert(AvatarCopier.connections, box:GetPropertyChangedSignal("Text"):Connect(function()
		refreshAccessoryCards()
	end))

	onAccentChanged(function()
		refreshAccessoryCards()
	end)
end

---Look items up in the background, then refresh the cards and restore the saved stack.
local function startCatalog()
	task.spawn(function()
		resolveCatalog()

		if not AvatarCopier.gui then
			return
		end

		if refreshAccessoryCards then
			refreshAccessoryCards()
		end

		local unresolved = 0
		for _, item in ipairs(CATALOG) do
			if item.state == "missing" or item.state == "invalid" then
				unresolved += 1
			end
		end

		if unresolved > 0 then
			setStatus(unresolved .. " item(s) not found, see CATALOG in the script", "error")
		end

		if #settings.accessories > 0 then
			queueApply()
		end
	end)
end

---Build the settings page.
---@param page ScrollingFrame
local function buildSettingsPage(page)
	create("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, page)

	createSectionLabel(page, "Behavior")

	createToggle(page, "Click to copy", "Click a player in the world to copy", false, function(state)
		clickCopyEnabled = state
		setStatus(state and "Click copy enabled" or "Click copy disabled", "info")
	end)

	createToggle(page, "Notifications", "Show toast popups for results", settings.notifications, function(state)
		settings.notifications = state
		saveConfig()
	end)

	createSectionLabel(page, "Appearance")

	local appearance = create("Frame", {
		Size = UDim2.new(1, -8, 0, 84),
		BackgroundColor3 = THEME.surface,
		BorderSizePixel = 0,
	}, page)
	addCorner(appearance, 8)

	create("TextLabel", {
		Size = UDim2.new(1, -24, 0, 16),
		Position = UDim2.new(0, 12, 0, 8),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = THEME.text,
		Text = "Accent color",
	}, appearance)

	local swatchRow = create("Frame", {
		Size = UDim2.new(1, -24, 0, 24),
		Position = UDim2.new(0, 12, 0, 28),
		BackgroundTransparency = 1,
	}, appearance)
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		Padding = UDim.new(0, 10),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, swatchRow)

	for index, preset in ipairs(ACCENT_PRESETS) do
		local swatch = create("TextButton", {
			Size = UDim2.fromOffset(24, 24),
			BackgroundColor3 = preset.color,
			BorderSizePixel = 0,
			AutoButtonColor = false,
			Text = "",
			LayoutOrder = index,
		}, swatchRow)
		addCorner(swatch, 12)

		local stroke = addStroke(swatch, THEME.text, 2)
		stroke.Transparency = index == settings.accent and 0 or 1
		swatchStrokes[index] = stroke

		swatch.MouseButton1Click:Connect(function()
			applyAccent(index)
		end)
	end

	create("TextLabel", {
		Size = UDim2.new(1, -140, 0, 16),
		Position = UDim2.new(0, 12, 0, 60),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = THEME.text,
		Text = "Interface scale",
	}, appearance)

	local minusButton = createButton(appearance, "-", 22)
	minusButton.Size = UDim2.fromOffset(26, 22)
	minusButton.Position = UDim2.new(1, -110, 0, 57)
	minusButton.BackgroundColor3 = THEME.surfaceHover

	scaleLabel = create("TextLabel", {
		Size = UDim2.fromOffset(44, 22),
		Position = UDim2.new(1, -80, 0, 57),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = THEME.text,
		Text = math.floor(settings.scale * 100 + 0.5) .. "%",
	}, appearance)

	local plusButton = createButton(appearance, "+", 22)
	plusButton.Size = UDim2.fromOffset(26, 22)
	plusButton.Position = UDim2.new(1, -36, 0, 57)
	plusButton.BackgroundColor3 = THEME.surfaceHover

	minusButton.MouseButton1Click:Connect(function()
		applyScale(settings.scale - 0.1)
	end)

	plusButton.MouseButton1Click:Connect(function()
		applyScale(settings.scale + 0.1)
	end)

	createSectionLabel(page, "Controls")

	local keybindRow = create("Frame", {
		Size = UDim2.new(1, -8, 0, 38),
		BackgroundColor3 = THEME.surface,
		BorderSizePixel = 0,
	}, page)
	addCorner(keybindRow, 8)

	create("TextLabel", {
		Size = UDim2.new(1, -140, 1, 0),
		Position = UDim2.new(0, 12, 0, 0),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = THEME.text,
		Text = "Toggle window key",
	}, keybindRow)

	keybindButton = createButton(keybindRow, toggleKey.Name, 24)
	keybindButton.Size = UDim2.fromOffset(112, 24)
	keybindButton.Position = UDim2.new(1, -122, 0.5, -12)
	keybindButton.BackgroundColor3 = THEME.surfaceHover

	keybindButton.MouseButton1Click:Connect(function()
		listeningForKey = true
		keybindButton.Text = "Press a key..."
	end)

	createSectionLabel(page, "Actions")

	local resetButton = createButton(page, "Reset to my avatar", 34)
	resetButton.Size = UDim2.new(1, -8, 0, 34)
	resetButton.MouseButton1Click:Connect(function()
		runAction(resetAvatar)
	end)

	local refreshButton = createButton(page, "Refresh player list", 34)
	refreshButton.Size = UDim2.new(1, -8, 0, 34)
	refreshButton.MouseButton1Click:Connect(function()
		refreshList()
		setStatus("Player list refreshed", "info")
	end)

	local unloadButton = createButton(page, "Unload script", 34, "danger")
	unloadButton.Size = UDim2.new(1, -8, 0, 34)
	unloadButton.MouseButton1Click:Connect(function()
		AvatarCopier.detach()
	end)

	create("TextLabel", {
		Size = UDim2.new(1, -8, 0, 30),
		BackgroundTransparency = 1,
		Font = Enum.Font.Gotham,
		TextSize = 11,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		TextColor3 = THEME.subtext,
		Text = "Avatar Copier " .. VERSION .. "  |  Cooldown " .. COPY_COOLDOWN .. "s  |  Settings are saved automatically.",
	}, page)
end

---Cat logo (128x128 PNG, base64). It is written to disk once and shown with getcustomasset.
local LOGO_FILE = "AvatarCopier/copycat_logo_v2.png"
local LOGO_BASE64 = table.concat({
	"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",
})

---Decode a base64 string into raw bytes.
---@param data string
---@return string
local function decodeBase64(data)
	local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
	local lookup = {}

	for index = 1, #alphabet do
		lookup[string.byte(alphabet, index)] = index - 1
	end

	local out = {}
	local buffer = 0
	local bits = 0

	for index = 1, #data do
		local value = lookup[string.byte(data, index)]

		if value then
			buffer = buffer * 64 + value
			bits += 6

			if bits >= 8 then
				bits -= 8
				local divisor = 2 ^ bits
				table.insert(out, string.char(math.floor(buffer / divisor) % 256))
				buffer = buffer % divisor
			end
		end
	end

	return table.concat(out)
end

local logoAsset = nil

---Get the logo as an image asset (empty string when the executor cannot load local files).
---@return string
local function getLogo()
	if logoAsset then
		return logoAsset
	end

	local assetLoader = getcustomasset or getsynasset
	if not (writefile and isfile and assetLoader) then
		return ""
	end

	local ok, result = pcall(function()
		if not isfile(LOGO_FILE) then
			if not isfolder(CONFIG_FOLDER) then
				makefolder(CONFIG_FOLDER)
			end

			writefile(LOGO_FILE, decodeBase64(LOGO_BASE64))
		end

		return assetLoader(LOGO_FILE)
	end)

	if ok and type(result) == "string" and result ~= "" then
		logoAsset = result
		return result
	end

	return ""
end

---Build the sidebar navigation and profile card.
---@param sidebar Frame
local function buildSidebar(sidebar)
	navIndicator = create("Frame", {
		Size = UDim2.new(0, 3, 0, NAV_HEIGHT - 12),
		Position = UDim2.new(0, 0, 0, NAV_TOP + 6),
		BackgroundColor3 = THEME.accent,
		BorderSizePixel = 0,
	}, sidebar)
	addCorner(navIndicator, 2)

	onAccentChanged(function(duration)
		paint(navIndicator, "BackgroundColor3", THEME.accent, duration)
	end)

	for index, name in ipairs(TAB_NAMES) do
		local button = create("TextButton", {
			Size = UDim2.new(1, -20, 0, NAV_HEIGHT),
			Position = UDim2.new(0, 10, 0, NAV_TOP + (index - 1) * (NAV_HEIGHT + NAV_GAP)),
			BackgroundColor3 = THEME.surface,
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			AutoButtonColor = false,
			Font = Enum.Font.GothamMedium,
			TextSize = 13,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = THEME.subtext,
			Text = name,
		}, sidebar)
		addCorner(button, 8)
		create("UIPadding", { PaddingLeft = UDim.new(0, 14) }, button)

		button.MouseEnter:Connect(function()
			if currentTab ~= name then
				tween(button, 0.15, { BackgroundTransparency = 0.6 })
			end
		end)

		button.MouseLeave:Connect(function()
			if currentTab ~= name then
				tween(button, 0.15, { BackgroundTransparency = 1 })
			end
		end)

		button.MouseButton1Click:Connect(function()
			selectTab(name)
		end)

		navButtons[name] = button
	end

	-- Local player profile card.
	local card = create("Frame", {
		Size = UDim2.new(1, -20, 0, 48),
		Position = UDim2.new(0, 10, 1, -58),
		BackgroundColor3 = THEME.surface,
		BorderSizePixel = 0,
	}, sidebar)
	addCorner(card, 8)

	local avatarIcon = create("ImageLabel", {
		Size = UDim2.fromOffset(32, 32),
		Position = UDim2.new(0, 8, 0.5, -16),
		BackgroundColor3 = THEME.surfaceHover,
		BorderSizePixel = 0,
		Image = "rbxthumb://type=AvatarHeadShot&id=" .. localPlayer.UserId .. "&w=48&h=48",
	}, card)
	addCorner(avatarIcon, 16)

	create("TextLabel", {
		Size = UDim2.new(1, -50, 0, 16),
		Position = UDim2.new(0, 46, 0, 8),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextColor3 = THEME.text,
		Text = localPlayer.DisplayName,
	}, card)

	create("TextLabel", {
		Size = UDim2.new(1, -50, 0, 14),
		Position = UDim2.new(0, 46, 0, 25),
		BackgroundTransparency = 1,
		Font = Enum.Font.Gotham,
		TextSize = 10,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextColor3 = THEME.subtext,
		Text = "@" .. localPlayer.Name,
	}, card)

	-- Watermark.
	local watermark = create("Frame", {
		Size = UDim2.new(1, -20, 0, 34),
		Position = UDim2.new(0, 10, 1, -102),
		BackgroundTransparency = 1,
	}, sidebar)

	local markLogo = create("ImageLabel", {
		Size = UDim2.fromOffset(30, 30),
		Position = UDim2.new(0, 2, 0.5, -15),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BorderSizePixel = 0,
		Image = getLogo(),
	}, watermark)
	addCorner(markLogo, 15)

	create("TextLabel", {
		Size = UDim2.new(1, -42, 1, 0),
		Position = UDim2.new(0, 40, 0, 0),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = THEME.subtext,
		Text = "by CopyCat",
	}, watermark)
end

---Build the UI.
local function createGui()
	local gui = create("ScreenGui", { Name = "AvatarCopier", ResetOnSpawn = false }, gethui())

	-- Toast container.
	toastHolder = create("Frame", {
		AnchorPoint = Vector2.new(1, 1),
		Size = UDim2.fromOffset(260, 400),
		Position = UDim2.new(1, -16, 1, -16),
		BackgroundTransparency = 1,
	}, gui)

	create("UIListLayout", {
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
		VerticalAlignment = Enum.VerticalAlignment.Bottom,
		HorizontalAlignment = Enum.HorizontalAlignment.Right,
	}, toastHolder)

	-- Main window.
	mainFrame = create("CanvasGroup", {
		Size = UDim2.fromOffset(WINDOW_WIDTH, WINDOW_HEIGHT),
		Position = UDim2.new(0.5, -WINDOW_WIDTH / 2, 0.5, -WINDOW_HEIGHT / 2),
		BackgroundColor3 = THEME.background,
		BorderSizePixel = 0,
	}, gui)
	addCorner(mainFrame, 12)
	addStroke(mainFrame, THEME.stroke)

	uiScale = create("UIScale", { Scale = settings.scale }, mainFrame)

	-- Floating round open/close button. Tap to toggle, hold and drag to move it.
	local BUTTON_SIZE = 40
	local DRAG_THRESHOLD = 6

	local openButton = create("ImageButton", {
		Name = "OpenButton",
		Size = UDim2.fromOffset(BUTTON_SIZE, BUTTON_SIZE),
		Position = UDim2.new(0, 10, 0, 70),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Image = getLogo(),
		ZIndex = 10,
	}, gui)
	addCorner(openButton, BUTTON_SIZE / 2)

	local openStroke = addStroke(openButton, THEME.accent, 2)

	onAccentChanged(function(duration)
		paint(openStroke, "Color", THEME.accent, duration)
	end)

	-- Text fallback when the executor cannot show the logo.
	if openButton.Image == "" then
		create("TextLabel", {
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Font = Enum.Font.GothamBold,
			TextSize = 14,
			TextColor3 = THEME.text,
			Text = "=^.^=",
			ZIndex = 11,
		}, openButton)
	end

	-- Restore the saved position, kept on screen.
	local saved = settings.buttonPos
	if type(saved) == "table" and type(saved.x) == "number" and type(saved.y) == "number" then
		local camera = workspace.CurrentCamera
		local viewport = camera and camera.ViewportSize or Vector2.new(800, 600)

		openButton.Position = UDim2.fromOffset(
			math.clamp(saved.x, 0, math.max(viewport.X - BUTTON_SIZE, 0)),
			math.clamp(saved.y, 0, math.max(viewport.Y - BUTTON_SIZE, 0))
		)
	end

	local buttonDragging = false
	local buttonMoved = false
	local buttonDragStart = Vector3.zero
	local buttonStartPosition = openButton.Position

	openButton.InputBegan:Connect(function(input)
		if input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end

		buttonDragging = true
		buttonMoved = false
		buttonDragStart = input.Position
		buttonStartPosition = openButton.Position

		local changedConnection
		changedConnection = input.Changed:Connect(function()
			if input.UserInputState ~= Enum.UserInputState.End then
				return
			end

			changedConnection:Disconnect()
			buttonDragging = false

			if buttonMoved then
				settings.buttonPos = {
					x = openButton.Position.X.Offset,
					y = openButton.Position.Y.Offset,
				}
				saveConfig()
			else
				setVisible(not windowVisible)
			end
		end)
	end)

	table.insert(AvatarCopier.connections, userInputService.InputChanged:Connect(function(input)
		if not buttonDragging then
			return
		end

		if input.UserInputType ~= Enum.UserInputType.MouseMovement and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end

		local delta = input.Position - buttonDragStart

		if not buttonMoved and delta.Magnitude < DRAG_THRESHOLD then
			return
		end

		buttonMoved = true

		local size = gui.AbsoluteSize
		openButton.Position = UDim2.fromOffset(
			math.clamp(buttonStartPosition.X.Offset + delta.X, 0, math.max(size.X - BUTTON_SIZE, 0)),
			math.clamp(buttonStartPosition.Y.Offset + delta.Y, 0, math.max(size.Y - BUTTON_SIZE, 0))
		)
	end))

	-- Header.
	local header = create("Frame", {
		Size = UDim2.new(1, 0, 0, HEADER_HEIGHT),
		BackgroundColor3 = THEME.header,
		BorderSizePixel = 0,
	}, mainFrame)

	create("Frame", {
		Size = UDim2.new(1, 0, 0, 1),
		Position = UDim2.new(0, 0, 1, -1),
		BackgroundColor3 = THEME.stroke,
		BorderSizePixel = 0,
	}, header)

	local logo = create("ImageLabel", {
		Size = UDim2.fromOffset(24, 24),
		Position = UDim2.new(0, 10, 0.5, -12),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BorderSizePixel = 0,
		Image = getLogo(),
	}, header)
	addCorner(logo, 12)

	local logoStroke = addStroke(logo, THEME.accent, 1)

	onAccentChanged(function(duration)
		paint(logoStroke, "Color", THEME.accent, duration)
	end)

	create("TextLabel", {
		Size = UDim2.new(0, 120, 1, 0),
		Position = UDim2.new(0, 42, 0, 0),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = THEME.text,
		Text = "Avatar Copier",
	}, header)

	create("TextLabel", {
		Size = UDim2.new(0, 60, 1, 0),
		Position = UDim2.new(0, 144, 0, 1),
		BackgroundTransparency = 1,
		Font = Enum.Font.Gotham,
		TextSize = 11,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = THEME.subtext,
		Text = VERSION,
	}, header)

	create("TextLabel", {
		Size = UDim2.new(0, 80, 1, 0),
		Position = UDim2.new(0, 184, 0, 1),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = THEME.text,
		Text = "by CopyCat",
	}, header)

	local body = create("Frame", {
		Position = UDim2.new(0, 0, 0, HEADER_HEIGHT),
		Size = UDim2.new(1, 0, 1, -HEADER_HEIGHT),
		BackgroundTransparency = 1,
	}, mainFrame)

	-- Window controls.
	local minimizeButton = createButton(header, "-", 24)
	minimizeButton.Size = UDim2.fromOffset(24, 24)
	minimizeButton.Position = UDim2.new(1, -64, 0.5, -12)

	local minimized = false
	minimizeButton.MouseButton1Click:Connect(function()
		minimized = not minimized

		if minimized then
			tween(mainFrame, 0.2, { Size = UDim2.fromOffset(WINDOW_WIDTH, HEADER_HEIGHT) })
			task.delay(0.2, function()
				if minimized then
					body.Visible = false
				end
			end)
			return
		end

		body.Visible = true
		tween(mainFrame, 0.2, { Size = UDim2.fromOffset(WINDOW_WIDTH, WINDOW_HEIGHT) })
	end)

	local closeButton = createButton(header, "X", 24, "danger")
	closeButton.Size = UDim2.fromOffset(24, 24)
	closeButton.Position = UDim2.new(1, -34, 0.5, -12)
	closeButton.MouseButton1Click:Connect(function()
		setVisible(false)
	end)

	makeDraggable(header, mainFrame)

	-- Sidebar.
	local sidebar = create("Frame", {
		Size = UDim2.new(0, SIDEBAR_WIDTH, 1, -STATUS_HEIGHT),
		BackgroundColor3 = THEME.header,
		BorderSizePixel = 0,
	}, body)

	create("Frame", {
		Size = UDim2.new(0, 1, 1, 0),
		Position = UDim2.new(1, -1, 0, 0),
		BackgroundColor3 = THEME.stroke,
		BorderSizePixel = 0,
	}, sidebar)

	buildSidebar(sidebar)

	-- Pages.
	local content = create("Frame", {
		Position = UDim2.new(0, SIDEBAR_WIDTH, 0, 0),
		Size = UDim2.new(1, -SIDEBAR_WIDTH, 1, -STATUS_HEIGHT),
		BackgroundTransparency = 1,
	}, body)

	for _, name in ipairs(TAB_NAMES) do
		local className = name == "Settings" and "ScrollingFrame" or "Frame"

		local page = create(className, {
			Position = UDim2.new(0, 12, 0, 12),
			Size = UDim2.new(1, -24, 1, -24),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Visible = false,
		}, content)

		if name == "Settings" then
			page.ScrollBarThickness = 3
			page.AutomaticCanvasSize = Enum.AutomaticSize.Y
			page.CanvasSize = UDim2.new()

			onAccentChanged(function(duration)
				paint(page, "ScrollBarImageColor3", THEME.accent, duration)
			end)
		end

		tabPages[name] = page
	end

	buildPlayersPage(tabPages.Players)
	buildUsernamePage(tabPages.Username)
	buildAccessoriesPage(tabPages.Accessories)
	buildSettingsPage(tabPages.Settings)

	-- Status bar.
	local statusBar = create("Frame", {
		Position = UDim2.new(0, 0, 1, -STATUS_HEIGHT),
		Size = UDim2.new(1, 0, 0, STATUS_HEIGHT),
		BackgroundColor3 = THEME.header,
		BorderSizePixel = 0,
	}, body)

	create("Frame", {
		Size = UDim2.new(1, 0, 0, 1),
		BackgroundColor3 = THEME.stroke,
		BorderSizePixel = 0,
	}, statusBar)

	statusDot = create("Frame", {
		Size = UDim2.fromOffset(8, 8),
		Position = UDim2.new(0, 12, 0.5, -4),
		BackgroundColor3 = THEME.accent,
		BorderSizePixel = 0,
	}, statusBar)
	addCorner(statusDot, 4)

	statusLabel = create("TextLabel", {
		Size = UDim2.new(1, -170, 1, 0),
		Position = UDim2.new(0, 28, 0, 0),
		BackgroundTransparency = 1,
		Font = Enum.Font.Gotham,
		TextSize = 11,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextColor3 = THEME.subtext,
		Text = "Ready",
	}, statusBar)

	countLabel = create("TextLabel", {
		Size = UDim2.fromOffset(130, STATUS_HEIGHT),
		Position = UDim2.new(1, -142, 0, 0),
		BackgroundTransparency = 1,
		Font = Enum.Font.Gotham,
		TextSize = 11,
		TextXAlignment = Enum.TextXAlignment.Right,
		TextColor3 = THEME.subtext,
		Text = "",
	}, statusBar)

	AvatarCopier.gui = gui
end

---Disconnect everything and remove the UI.
function AvatarCopier.detach()
	for _, connection in ipairs(AvatarCopier.connections) do
		connection:Disconnect()
	end

	AvatarCopier.connections = {}
	accentRefreshers = {}
	applyToken += 1

	if AvatarCopier.gui then
		AvatarCopier.gui:Destroy()
		AvatarCopier.gui = nil
	end
end

---Initialize the script.
function AvatarCopier.init()
	loadConfig()

	local cleanSelection = {}
	for _, id in ipairs(settings.accessories) do
		if type(id) == "number" and not table.find(cleanSelection, id) and #cleanSelection < MAX_STACK then
			table.insert(cleanSelection, id)
		end
	end
	settings.accessories = cleanSelection

	THEME.accent = ACCENT_PRESETS[settings.accent].color

	local keyOk, keyCode = pcall(function()
		return Enum.KeyCode[settings.keybind]
	end)
	toggleKey = keyOk and keyCode or Enum.KeyCode.RightShift

	createGui()
	selectTab("Players")
	applyAccent(settings.accent)
	refreshList()
	refreshRecent()
	setVisible(true)

	table.insert(AvatarCopier.connections, playersService.PlayerAdded:Connect(refreshList))
	table.insert(AvatarCopier.connections, playersService.PlayerRemoving:Connect(function()
		task.defer(refreshList)
	end))
	table.insert(AvatarCopier.connections, userInputService.InputBegan:Connect(onInputBegan))

	-- After a respawn, put the stack back if the game dropped it.
	table.insert(AvatarCopier.connections, localPlayer.CharacterAdded:Connect(function()
		task.delay(3, function()
			if not AvatarCopier.gui or not catalogReady or #settings.accessories == 0 then
				return
			end

			local ids = {}
			for _, id in ipairs(settings.accessories) do
				if itemById[id] then
					table.insert(ids, id)
				end
			end

			if #missingFromAppearance(ids) > 0 then
				queueApply()
			end
		end)
	end))

	startCatalog()
end

-- Detach previous instance before re-init.
if shared.AvatarCopier then
	shared.AvatarCopier.detach()
end

shared.AvatarCopier = AvatarCopier
shared.AvatarCopier.init()
