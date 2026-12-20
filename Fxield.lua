-- FXIELD INSTALLER
-- Run this ONCE from the Roblox Studio Command Bar while editing your own experience.
-- It creates the server Script and client LocalScript in their correct locations.
-- Enable Game Settings > Security > Allow HTTP Requests.

local ServerScriptService = game:GetService("ServerScriptService")
local StarterPlayer = game:GetService("StarterPlayer")

local SERVER_SOURCE = [====[
-- =========================================================
-- SECTION 1 — SERVER SCRIPT
-- Copy this section into a Script in ServerScriptService.
-- =========================================================

local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local SERVICE_ID = 40810
local HOSTS = {
    "https://api.platoboost.com",
    "https://api.platoboost.net",
}

local function makeIdentifier(player)
    return "roblox_" .. tostring(player.UserId)
end

local remotes = ReplicatedStorage:FindFirstChild("FxieldRemotes")
if not remotes then
    remotes = Instance.new("Folder")
    remotes.Name = "FxieldRemotes"
    remotes.Parent = ReplicatedStorage
end

local remote = remotes:FindFirstChild("PlatoBoostRequest")
if not remote then
    remote = Instance.new("RemoteFunction")
    remote.Name = "PlatoBoostRequest"
    remote.Parent = remotes
end

local lastRequest = {}

local function apiRequest(path, method, body)
    local lastError = "PlatoBoost request failed"

    for _, host in ipairs(HOSTS) do
        local options = {
            Url = host .. path,
            Method = method,
            Headers = { ["Content-Type"] = "application/json" },
        }

        if body then
            options.Body = HttpService:JSONEncode(body)
        end

        local ok, response = pcall(function()
            return HttpService:RequestAsync(options)
        end)

        if ok and response then
            if response.StatusCode == 429 then
                return nil, "PlatoBoost rate limit. Please wait and retry."
            end

            if response.Success then
                local decodeOk, decoded = pcall(function()
                    return HttpService:JSONDecode(response.Body)
                end)

                if decodeOk and type(decoded) == "table" then
                    return decoded
                end
                lastError = "PlatoBoost returned invalid JSON"
            else
                lastError = "PlatoBoost HTTP " .. tostring(response.StatusCode)
            end
        else
            lastError = "Could not connect to PlatoBoost"
        end
    end

    return nil, lastError
end

local function getKeyLink(player)
    local data, err = apiRequest("/public/start", "POST", {
        service = SERVICE_ID,
        identifier = makeIdentifier(player),
    })

    if not data then
        return false, err
    end

    if data.success == true and data.data and type(data.data.url) == "string" then
        return true, data.data.url
    end

    return false, data.message or "Could not generate a key link"
end

local function verifyKey(player, key)
    if type(key) ~= "string" then
        return false, "Enter a key."
    end

    key = key:match("^%s*(.-)%s*$")
    if #key < 4 or #key > 200 then
        return false, "Key length is invalid."
    end

    local query = "?identifier=" .. HttpService:UrlEncode(makeIdentifier(player))
        .. "&key=" .. HttpService:UrlEncode(key)

    local data, err = apiRequest(
        "/public/whitelist/" .. tostring(SERVICE_ID) .. query,
        "GET"
    )

    if not data then
        return false, err
    end

    if data.success == true and data.data and data.data.valid == true then
        player:SetAttribute("FxieldVerified", true)
        return true, "Key verified."
    end

    return false, data.message or "Invalid or expired key."
end

remote.OnServerInvoke = function(player, action, key)
    local now = os.clock()
    if lastRequest[player.UserId] and now - lastRequest[player.UserId] < 2 then
        return false, "Please wait a moment before trying again."
    end
    lastRequest[player.UserId] = now

    if action == "GetLink" then
        return getKeyLink(player)
    elseif action == "Verify" then
        return verifyKey(player, key)
    end

    return false, "Unknown request."
end

Players.PlayerRemoving:Connect(function(player)
    lastRequest[player.UserId] = nil
end)
]====]

local CLIENT_SOURCE = [====[
-- =========================================================
-- SECTION 2 — CLIENT UI
-- Copy this section into a LocalScript in StarterPlayerScripts.
-- =========================================================

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local GuiService = game:GetService("GuiService")

local player = Players.LocalPlayer
local remote = ReplicatedStorage:WaitForChild("FxieldRemotes"):WaitForChild("PlatoBoostRequest")

if player:GetAttribute("FxieldVerified") == true then
    return
end

local gui = Instance.new("ScreenGui")
gui.Name = "FxieldKeyUI"
gui.ResetOnSpawn = false
gui.DisplayOrder = 100
gui.Parent = player:WaitForChild("PlayerGui")

local frame = Instance.new("Frame")
frame.Size = UDim2.fromOffset(340, 230)
frame.Position = UDim2.new(0.5, -170, 0.5, -115)
frame.BackgroundColor3 = Color3.fromRGB(19, 23, 34)
frame.BorderSizePixel = 0
frame.Parent = gui
Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 12)

local function makeLabel(text, size, position, parent)
    local obj = Instance.new("TextLabel")
    obj.Size = size
    obj.Position = position
    obj.BackgroundTransparency = 1
    obj.Text = text
    obj.TextColor3 = Color3.fromRGB(240, 243, 255)
    obj.Font = Enum.Font.GothamMedium
    obj.TextSize = 14
    obj.Parent = parent
    return obj
end

local heading = makeLabel("FXIELD", UDim2.new(1, -30, 0, 35), UDim2.fromOffset(15, 12), frame)
heading.TextSize = 23
heading.Font = Enum.Font.GothamBold

local sub = makeLabel("PLATOBOOST VERIFICATION", UDim2.new(1, -30, 0, 20), UDim2.fromOffset(15, 48), frame)
sub.TextColor3 = Color3.fromRGB(125, 165, 255)

local keyBox = Instance.new("TextBox")
keyBox.Size = UDim2.new(1, -36, 0, 40)
keyBox.Position = UDim2.fromOffset(18, 82)
keyBox.BackgroundColor3 = Color3.fromRGB(32, 38, 53)
keyBox.PlaceholderText = "Enter your key..."
keyBox.Text = ""
keyBox.TextColor3 = Color3.new(1, 1, 1)
keyBox.PlaceholderColor3 = Color3.fromRGB(145, 150, 165)
keyBox.Font = Enum.Font.Gotham
keyBox.TextSize = 14
keyBox.ClearTextOnFocus = false
keyBox.Parent = frame
Instance.new("UICorner", keyBox).CornerRadius = UDim.new(0, 7)

local function makeButton(text, position)
    local button = Instance.new("TextButton")
    button.Size = UDim2.new(0.5, -24, 0, 36)
    button.Position = position
    button.BackgroundColor3 = Color3.fromRGB(55, 105, 220)
    button.TextColor3 = Color3.new(1, 1, 1)
    button.Text = text
    button.Font = Enum.Font.GothamBold
    button.TextSize = 13
    button.Parent = frame
    Instance.new("UICorner", button).CornerRadius = UDim.new(0, 7)
    return button
end

local getButton = makeButton("GET KEY", UDim2.fromOffset(18, 137))
local verifyButton = makeButton("VERIFY", UDim2.new(0.5, 6, 0, 137))

local status = makeLabel("Waiting for verification...", UDim2.new(1, -30, 0, 30), UDim2.fromOffset(15, 182), frame)
status.TextColor3 = Color3.fromRGB(170, 180, 200)
status.TextSize = 12

local busy = false

local function invoke(action, key)
    if busy then
        return false, "Please wait."
    end

    busy = true
    status.Text = "Contacting PlatoBoost..."

    local callOk, accepted, message = pcall(function()
        return remote:InvokeServer(action, key)
    end)

    busy = false

    if not callOk then
        status.Text = "Connection error. Please retry."
        return false, status.Text
    end

    if accepted then
        return true, message
    end

    status.Text = tostring(message or "Request failed.")
    return false, status.Text
end

getButton.MouseButton1Click:Connect(function()
    local ok, link = invoke("GetLink")
    if not ok then
        return
    end

    if type(link) ~= "string" then
        status.Text = "The key link was not returned."
        return
    end

    local opened = pcall(function()
        GuiService:OpenBrowserWindow(link)
    end)

    status.Text = opened and "Key page opened in browser." or "Open this link in your browser: " .. link
end)

verifyButton.MouseButton1Click:Connect(function()
    local ok = invoke("Verify", keyBox.Text)
    if ok then
        status.Text = "Verified! Fxield access enabled."
        status.TextColor3 = Color3.fromRGB(100, 230, 150)
        task.wait(0.8)
        gui:Destroy()
    end
end)
]====]

local oldServer = ServerScriptService:FindFirstChild("FxieldPlatoBoost")
if oldServer then
    oldServer:Destroy()
end

local oldClient = StarterPlayer.StarterPlayerScripts:FindFirstChild("FxieldKeyUI")
if oldClient then
    oldClient:Destroy()
end

local serverScript = Instance.new("Script")
serverScript.Name = "FxieldPlatoBoost"
serverScript.Source = SERVER_SOURCE
serverScript.Parent = ServerScriptService

local clientScript = Instance.new("LocalScript")
clientScript.Name = "FxieldKeyUI"
clientScript.Source = CLIENT_SOURCE
clientScript.Parent = StarterPlayer.StarterPlayerScripts

print("[Fxield] Installed server and client scripts successfully.")
print("[Fxield] Confirm HTTP requests are enabled and your PlatoBoost identifier format matches roblox_<UserId>.")
