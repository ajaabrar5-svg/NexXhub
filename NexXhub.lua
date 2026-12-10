local originalPrint = print
local function logQuiet(...) end
local CoreGui = game:GetService("CoreGui")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local Lighting = game:GetService("Lighting")
local HttpService = game:GetService("HttpService")
local MarketplaceService = game:GetService("MarketplaceService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local VirtualInputManager = game:GetService("VirtualInputManager")
local LocalPlayer = Players.LocalPlayer

local NexXhubState = getgenv().NexXhubState or {}
getgenv().NexXhubState = NexXhubState
NexXhubState.AutoCrouch = NexXhubState.AutoCrouch == true

-- Track synthetic touch coordinates so End is sent at the same point as Begin.
-- Sending End at (0, 0) can leave a touch pointer stuck on some mobile executors.
local NexXhubSyntheticTouches = {}
NexXhubState.BeginSyntheticTouch = function(touchId, x, y)
    local ok = pcall(function()
        game:GetService("VirtualInputManager"):SendTouchEvent(
            touchId, Enum.UserInputState.Begin.Value, x, y
        )
    end)
    if ok then NexXhubSyntheticTouches[touchId] = { x = x, y = y } end
    return ok
end
NexXhubState.EndSyntheticTouch = function(touchId, x, y)
    local last = NexXhubSyntheticTouches[touchId]
    x = x or (last and last.x) or 0
    y = y or (last and last.y) or 0
    pcall(function()
        game:GetService("VirtualInputManager"):SendTouchEvent(
            touchId, Enum.UserInputState.End.Value, x, y
        )
    end)
    NexXhubSyntheticTouches[touchId] = nil
end
NexXhubState.ReleaseSyntheticInputs = function()
    pcall(function()
        game:GetService("VirtualInputManager"):SendKeyEvent(false, Enum.KeyCode.Space, false, game)
    end)
    for _, touchId in ipairs({ 8830, 8822 }) do
        NexXhubState.EndSyntheticTouch(touchId)
    end
end
pcall(NexXhubState.ReleaseSyntheticInputs)

_G.NexxMotionUpdate = function(tr, pos, now, eng)
    local buf = tr.buf
    if not buf then buf = {}; tr.buf = buf end
    buf[#buf + 1] = { t = now, p = Vector3.new(pos.X, 0, pos.Z) }
    while #buf > 2 and now - buf[1].t > 0.4 do table.remove(buf, 1) end
    local n = #buf
    local newest = buf[n]
    local function sampleAt(age)
        local best = buf[1]
        for i = 1, n do
            if now - buf[i].t >= age then best = buf[i] else break end
        end
        return best
    end
    local function velOver(age)
        local sm = sampleAt(age)
        local dt = newest.t - sm.t
        if dt < 0.015 then return nil end
        return (newest.p - sm.p) / dt
    end

    local vRecent = velOver(0.06)
    local vMid = velOver(0.15)
    local sOld, sMid = sampleAt(0.20), sampleAt(0.06)
    local vPrev
    if sMid.t - sOld.t > 0.04 then vPrev = (sMid.p - sOld.p) / (sMid.t - sOld.t) end

    if (not vRecent or vRecent.Magnitude < 2) and eng and eng.Magnitude >= 4 then vRecent = eng end
    if not vRecent then return tr.ema or Vector3.zero, 0.5 end

    local oldest = buf[1]
    if newest.t - oldest.t > 0.25 and (newest.p - oldest.p).Magnitude < 1.2 then
        tr.moving = false
        tr.ema = Vector3.zero
        return Vector3.zero, 1
    end

    local spd = vRecent.Magnitude
    if tr.moving then
        if spd < 2 then tr.moving = false end
    elseif spd > 4 then
        tr.moving = true
    end
    if not tr.moving then
        tr.ema = Vector3.zero
        return Vector3.zero, 1
    end

    local target = vMid or vRecent
    if not tr.ema or tr.ema.Magnitude < 1 then tr.ema = target end
    local dtm = math.clamp(now - (tr.emaT or now), 0, 0.1)
    tr.emaT = now

    if vPrev and vPrev.Magnitude > 3 and vRecent.Magnitude > 3
        and vRecent.Unit:Dot(vPrev.Unit) < 0.75
        and now - (tr.changeAt or -10) > 0.5 then
        tr.changeAt = now
        tr.ema = vRecent
    else
        tr.ema = tr.ema:Lerp(target, 1 - math.exp(-dtm * 10))
    end

    local since = now - (tr.changeAt or -10)
    local conf = since < 0.3 and (0.4 + 0.6 * (since / 0.3)) or 1
    return tr.ema, conf
end

pcall(function() if cleardrawcache then cleardrawcache() end end)

pcall(function()
    if _G.NexxConns then
        for _, c in pairs(_G.NexxConns) do pcall(function() c:Disconnect() end) end
    end
    _G.NexxConns = {}
end)

-- NexXhub fix: status survivor (hooked/carried/downed) + recovery setelah unhook
NexXhubState.IsLocked = function()
    local c = LocalPlayer.Character
    if not c then return true end
    local st = c:GetAttribute("State")
    return c:GetAttribute("IsHooked") == true or c:GetAttribute("IsCarried") == true
        or c:GetAttribute("Knocked") == true or st == "Downed" or st == "Dead"
        or LocalPlayer:GetAttribute("IsHooked") == true or LocalPlayer:GetAttribute("IsCarried") == true
end
NexXhubState.Recover = function()
    local c = LocalPlayer.Character
    if not c then return end
    local hum = c:FindFirstChildOfClass("Humanoid")
    local hrp = c:FindFirstChild("HumanoidRootPart")
    pcall(function() if c:GetAttribute("Crouching") == true then c:SetAttribute("Crouching", false) end end)
    pcall(function()
        if hum then
            hum.AutoRotate = true
            if hum.PlatformStand then hum.PlatformStand = false end
            for _, t in ipairs(hum:GetPlayingAnimationTracks()) do
                local id = tostring(t.Animation and t.Animation.AnimationId or "")
                if string.find(id, "92960319113695", 1, true) then t:Stop() end
            end
        end
        if hrp and hrp.Anchored then hrp.Anchored = false end
    end)
    pcall(function()
        local r = ReplicatedStorage:FindFirstChild("Remotes")
        local m = r and r:FindFirstChild("Mechanics")
        local ca = m and m:FindFirstChild("ChangeAttribute")
        if ca then ca:FireServer("Crouchingserver", false) end
    end)
end
do
    local function watch(c)
        if not c then return end
        for _, a in ipairs({ "IsHooked", "IsCarried", "Knocked" }) do
            table.insert(_G.NexxConns, c:GetAttributeChangedSignal(a):Connect(function()
                if c:GetAttribute(a) ~= true and not NexXhubState.IsLocked() then
                    task.delay(0.15, NexXhubState.Recover)
                    task.delay(1.0, NexXhubState.Recover)
                end
            end))
        end
    end
    watch(LocalPlayer.Character)
    table.insert(_G.NexxConns, LocalPlayer.CharacterAdded:Connect(watch))
end
pcall(function()
    for _, plr in ipairs(game:GetService("Players"):GetPlayers()) do
        local ch = plr.Character
        if ch then
            for _, n in ipairs({ "NexXhub_PlayerESP", "NexXhub_PlayerTag", "NexXhub_ItemESP" }) do
                local o = ch:FindFirstChild(n)
                if o then o:Destroy() end
            end
        end
    end
end)

if CoreGui:FindFirstChild("NexXhubUI") then
    CoreGui.NexXhubUI:Destroy()
end

local Splash = { Set = function() end, Close = function() end }

local UI = { controls = {}, pages = {} }
-- ===== NEXXHUB UI =====
local Z = {}
local ScreenGui, ShowToast, ToggleRegistry, corner
do

local Lucide = nil -- Offline UI preview: no remote icon library.

for _, n in ipairs({"NexXhubUI"}) do
    local old = CoreGui:FindFirstChild(n)
    if old then old:Destroy() end
end

local C = {
    Bg        = Color3.fromRGB(0, 0, 0),
    Panel     = Color3.fromRGB(18, 18, 18),
    Card      = Color3.fromRGB(38, 38, 38),
    CardHover = Color3.fromRGB(52, 52, 52),
    Line      = Color3.fromRGB(58, 58, 58),
    Text      = Color3.fromRGB(245, 245, 245),
    TextDim   = Color3.fromRGB(155, 155, 155),
    TextSub   = Color3.fromRGB(115, 115, 115),
    Active    = Color3.fromRGB(255, 255, 255),
    ActiveTxt = Color3.fromRGB(0, 0, 0),
    Overlay   = Color3.fromRGB(0, 0, 0),
    IconOff   = Color3.fromRGB(58, 58, 58),
}

local VERSION = "v12.0"
local RADIUS = 2
local LOGO_ID = "rbxthumb://type=Asset&id=123214647088939&w=420&h=420"

corner = function(parent, r)
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, r or RADIUS)
    c.Parent = parent
    return c
end

ToggleRegistry = {}
local SliderRegistry = {}
local ShowConfirm


local function BuildUI()
local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local CoreGui = game:GetService("CoreGui")
local ContentProvider = game:GetService("ContentProvider")
local LocalPlayer = Players.LocalPlayer

local ASSETS = {
    LogoId = "",
    FloatLogoId = "",

    BackgroundId = "rbxassetid://100059826386314",
    BackgroundTransparency = 0,
}

local Callbacks = {}
local Live = {}
local Values = {}                                                                         
local RowRegistry = {}                                                    
local SectionOpeners = {}                                                   

local Theme = {
    Background = Color3.fromRGB(5, 5, 7),
    Panel = Color3.fromRGB(8, 8, 10),
    Section = Color3.fromRGB(13, 13, 16),
    Inner = Color3.fromRGB(6, 6, 8),
    Control = Color3.fromRGB(19, 19, 22),
    Hover = Color3.fromRGB(32, 32, 36),
    Stroke = Color3.fromRGB(66, 66, 72),
    Text = Color3.fromRGB(245, 245, 248),
    Muted = Color3.fromRGB(160, 160, 169),
    Accent = Color3.fromRGB(238, 238, 242),
    Red = Color3.fromRGB(238, 238, 242),
    LedBright = Color3.fromRGB(255, 255, 255),
    Off = Color3.fromRGB(43, 43, 48),
    On = Color3.fromRGB(242, 242, 246),
}

local uiConns, pageConns = {}, {}
local function bindTo(list, signal, fn)
    local connection = signal:Connect(fn)
    list[#list + 1] = connection
    return connection
end
local function bindGlobal(signal, fn) return bindTo(uiConns, signal, fn) end
local function bind(signal, fn) return bindTo(pageConns, signal, fn) end
local function disconnectList(list)
    for _, connection in ipairs(list) do pcall(function() connection:Disconnect() end) end
    table.clear(list)
end

local function make(className, properties, parent)
    local object = Instance.new(className)
    for property, value in pairs(properties or {}) do
        object[property] = value
    end
    object.Parent = parent
    return object
end

local function corner(parent, radius)
    return make("UICorner", { CornerRadius = UDim.new(0, radius or 8) }, parent)
end

local function stroke(parent, color, thickness, transparency)
    return make("UIStroke", {
        Color = color or Theme.Stroke,
        Thickness = thickness or 1,
        Transparency = transparency or 0,
        ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
    }, parent)
end

local function pad(parent, left, right, top, bottom)
    return make("UIPadding", {
        PaddingLeft = UDim.new(0, left or 0),
        PaddingRight = UDim.new(0, right or 0),
        PaddingTop = UDim.new(0, top or 0),
        PaddingBottom = UDim.new(0, bottom or 0),
    }, parent)
end

local function listLayout(parent, direction, gap, horizontalAlignment)
    return make("UIListLayout", {
        FillDirection = direction or Enum.FillDirection.Vertical,
        SortOrder = Enum.SortOrder.LayoutOrder,
        Padding = UDim.new(0, gap or 0),
        HorizontalAlignment = horizontalAlignment or Enum.HorizontalAlignment.Left,
    }, parent)
end

local function tween(object, properties, duration)
    TweenService:Create(object, TweenInfo.new(duration or 0.16, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), properties):Play()
end

local function resolveAsset(assetId)
    if type(assetId) == "number" and assetId > 0 then
        return "rbxassetid://" .. tostring(assetId)
    end
    if type(assetId) == "string" and assetId ~= "" then
        return assetId
    end
    return nil
end

local PlayerName = LocalPlayer.DisplayName or LocalPlayer.Name
local Privacy = { Hidden = false }
local function maskText(text)
    return string.rep("*", math.clamp(#text, 3, 16))
end
local function shownPlayerName()
    return Privacy.Hidden and maskText(PlayerName) or PlayerName
end
local function shownUsername()
    return "@" .. (Privacy.Hidden and maskText(LocalPlayer.Name) or LocalPlayer.Name)
end

local LogoImage = resolveAsset(ASSETS.LogoId, ASSETS.LogoFile)

-- Background is intentionally disabled in the UI-only build.
local BackgroundImage = nil

local function addIcon(parent, iconName, size, color, position, anchor)
    size = size or 22
    if Lucide and type(Lucide.ImageLabel) == "function" then
        local ok, icon = pcall(function()
            return Lucide.ImageLabel(iconName, size, {
                BackgroundTransparency = 1,
                ImageColor3 = color or Theme.Muted,
                Size = UDim2.fromOffset(size, size),
                Position = position or UDim2.new(),
                AnchorPoint = anchor or Vector2.zero,
                Parent = parent,
            })
        end)
        if ok and icon then
            icon.Name = "Icon"
            icon.ImageColor3 = color or Theme.Muted
            return icon
        end
    end

    local glyphs = {
        info = "i", music = "♪", users = "♙", skull = "☠", eye = "◉", settings = "⚙",
        search = "⌕", x = "×", minus = "−", crown = "♛", home = "⌂",
        zap = "ϟ", shield = "◇", sparkles = "✦", crosshair = "⊙", wrench = "⌁",
        globe = "◎", user = "♙", save = "▣", ["chevron-down"] = "⌄", ["eye-off"] = "◉",
    }
    return make("TextLabel", {
        Name = "Icon",
        BackgroundTransparency = 1,
        Size = UDim2.fromOffset(size, size),
        Position = position or UDim2.new(),
        AnchorPoint = anchor or Vector2.zero,
        Text = glyphs[tostring(iconName)] or "•",
        TextColor3 = color or Theme.Muted,
        TextSize = math.max(10, size - 2),
        Font = Enum.Font.GothamBold,
        TextXAlignment = Enum.TextXAlignment.Center,
        TextYAlignment = Enum.TextYAlignment.Center,
    }, parent)
end

local function setIconColor(icon, color)
    if not icon then return end
    if icon:IsA("ImageLabel") then icon.ImageColor3 = color
    elseif icon:IsA("TextLabel") then icon.TextColor3 = color end
end

local function logoSources()
    local list = {}
    if LogoImage then list[#list + 1] = LogoImage end
    local number = string.match(tostring(ASSETS.LogoId or ""), "%d+")
    if number then
        list[#list + 1] = "rbxthumb://type=Asset&id=" .. number .. "&w=420&h=420"
    end
    local localFile = resolveAsset("", ASSETS.LogoFile)
    if localFile then list[#list + 1] = localFile end
    return list
end

local LogoState = { source = nil, failed = false }

local function addLogo(parent, width, height, onLoaded)
    local logoZIndex = 2
    pcall(function() logoZIndex = parent.ZIndex + 1 end)
    local letter = make("TextLabel", {
        Name = "LogoFallback",
        BackgroundTransparency = 1,
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.fromOffset(width, height),
        Text = "NX",
        TextColor3 = Theme.Text,
        TextSize = math.floor(height * 0.58),
        Font = Enum.Font.GothamBlack,
        TextXAlignment = Enum.TextXAlignment.Center,
        TextYAlignment = Enum.TextYAlignment.Center,
        ZIndex = logoZIndex,
        Visible = false,
    }, parent)
    local sources = logoSources()
    if #sources == 0 then
        letter.Visible = true
        return letter
    end
    local image = make("ImageLabel", {
        Name = "Logo",
        BackgroundTransparency = 1,
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.fromOffset(width, height),
        Image = "",
        ImageTransparency = 0,
        ScaleType = Enum.ScaleType.Fit,
        ZIndex = logoZIndex,
        Visible = true,
    }, parent)
    task.spawn(function()
        for _, source in ipairs(sources) do
            image.Image = source
            local finished = false
            task.spawn(function()
                pcall(function() ContentProvider:PreloadAsync({ image }) end)
                finished = true
            end)
            local waited = 0
            while not finished and waited < 6 do
                task.wait(0.1)
                waited = waited + 0.1
            end
            if not image.Parent then return end
            if image.IsLoaded then
                LogoState.source = source
                if onLoaded then pcall(onLoaded, image) end
                return
            end
        end
        LogoState.failed = true
        warn("[NexXhub] Logo gagal dimuat dari ID " .. tostring(ASSETS.LogoId) .. ". Pastikan itu ID Image (bukan Decal) dan sudah lolos moderasi.")
        image.Visible = false
        letter.Visible = true
    end)
    return image
end

local function invokeCallback(key, value)
    Values[key] = value
    local callback = Callbacks[key]
    if typeof(callback) == "function" then
        task.spawn(function()
            local ok, err = pcall(callback, value)
            if not ok then warn("Callback error:", err) end
        end)
    end
end

local function initial(key, default)
    local stored = Values[key]
    if stored ~= nil then return stored end
    return default
end

local GUIParent
pcall(function() GUIParent = CoreGui end)
if not GUIParent then
    GUIParent = LocalPlayer:WaitForChild("PlayerGui")
end

local old = GUIParent:FindFirstChild("NexXhubUI")
if old then old:Destroy() end

ScreenGui = make("ScreenGui", {
    Name = "NexXhubUI",
    ResetOnSpawn = false,
    IgnoreGuiInset = true,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
}, GUIParent)

local function getScreenSize()
    local size = ScreenGui.AbsoluteSize
    if size.X < 50 or size.Y < 50 then
        local cam = workspace.CurrentCamera
        size = cam and cam.ViewportSize or Vector2.new(1280, 720)
    end
    return size
end

local viewport = getScreenSize()
local baseWidth, baseHeight = 880, 500
local fitX = math.max(1, viewport.X - 32) / baseWidth
local fitY = math.max(1, viewport.Y - 56) / baseHeight
local scaleFactor = math.clamp(math.min(fitX, fitY, 0.84), 0.34, 0.84)
local UIScale = make("UIScale", { Scale = scaleFactor }, nil)

local function targetScale()
    return scaleFactor * (tonumber(Values["Info / UI Scale"]) or 100) / 100
end

local Main = make("Frame", {
    Name = "Main",
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromScale(0.5, 0.5),
    Size = UDim2.fromOffset(baseWidth, baseHeight),
    BackgroundColor3 = Theme.Background,
    BorderSizePixel = 0,
    ClipsDescendants = true,
}, ScreenGui)
UIScale.Parent = Main
corner(Main, 18)
local MainStroke = stroke(Main, Theme.LedBright, 3, 0)


if BackgroundImage then
    local bg = make("ImageLabel", {
        Name = "Background",
        BackgroundTransparency = 1,
        Size = UDim2.fromScale(1, 1),
        Image = BackgroundImage,
        ScaleType = Enum.ScaleType.Crop,
        ImageTransparency = ASSETS.BackgroundTransparency or 0,
        ZIndex = 0,
    }, Main)
    corner(bg, 18)
end

local EdgeGlow = make("Frame", {
    Name = "EdgeGlow",
    BackgroundTransparency = 1,
    Position = UDim2.fromOffset(12, 12),
    Size = UDim2.new(1, -24, 1, -24),
    ZIndex = 0,
}, Main)
corner(EdgeGlow, 12)
stroke(EdgeGlow, Color3.fromRGB(255, 255, 255), 12, 0.9)

local InnerLine = make("Frame", {
    Name = "InnerLine",
    BackgroundTransparency = 1,
    Position = UDim2.fromOffset(6, 6),
    Size = UDim2.new(1, -12, 1, -12),
    ZIndex = 0,
}, Main)
corner(InnerLine, 14)
stroke(InnerLine, Color3.fromRGB(255, 255, 255), 1, 0.65)

local HEADER_H = 72
local Header = make("Frame", {
    Name = "Header",
    BackgroundTransparency = 1,
    Size = UDim2.new(1, 0, 0, HEADER_H),
}, Main)

local LogoTile = make("Frame", {
    Name = "LogoTile",
    Position = UDim2.fromOffset(18, 12),
    Size = UDim2.fromOffset(132, 52),
    BackgroundColor3 = Color3.fromRGB(10, 10, 12),
    BackgroundTransparency = 0,
    BorderSizePixel = 0,
}, Header)
corner(LogoTile, 12)
stroke(LogoTile, Theme.Stroke, 1.5, 0.2)
local HEADER_RESERVE = 230
local HeaderLogo = addLogo(LogoTile, 132, 52, function(img)
    local ok, content = pcall(function() return img.ContentImageSize end)
    if not (ok and content and content.X > 0 and content.Y > 0) then return end
    local h = 52
    local w = math.clamp(math.floor(h * content.X / content.Y + 0.5), 52, 180)
    LogoTile.Size = UDim2.fromOffset(w, h)
    local left = 18 + w + 14
    local title = Header:FindFirstChild("Title")
    local subtitle = Header:FindFirstChild("Subtitle")
    if title then
        title.Position = UDim2.fromOffset(left, 14)
        title.Size = UDim2.new(1, -(left + HEADER_RESERVE), 0, 24)
    end
    if subtitle then
        subtitle.Position = UDim2.fromOffset(left, 39)
        subtitle.Size = UDim2.new(1, -(left + HEADER_RESERVE), 0, 16)
    end
end)
if HeaderLogo and HeaderLogo:IsA("ImageLabel") then
    HeaderLogo.AnchorPoint = Vector2.zero
    HeaderLogo.Position = UDim2.fromScale(0, 0)
    HeaderLogo.Size = UDim2.fromScale(1, 1)
    corner(HeaderLogo, 12)
end

local HEADER_RIGHT = 104 + 112 + 14
make("TextLabel", {
    Name = "Title",
    BackgroundTransparency = 1,
    Position = UDim2.fromOffset(164, 14),
    Size = UDim2.new(1, -(164 + HEADER_RIGHT), 0, 24),
    Text = "NexXhub",
    TextColor3 = Theme.Text,
    TextSize = 20,
    Font = Enum.Font.GothamBold,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextTruncate = Enum.TextTruncate.AtEnd,
}, Header)
make("TextLabel", {
    Name = "Subtitle",
    BackgroundTransparency = 1,
    Position = UDim2.fromOffset(164, 39),
    Size = UDim2.new(1, -(164 + HEADER_RIGHT), 0, 16),
    Text = "Control Center",
    TextColor3 = Theme.Muted,
    TextSize = 11,
    Font = Enum.Font.Gotham,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextTruncate = Enum.TextTruncate.AtEnd,
}, Header)

local Badge = make("Frame", {
    Name = "Badge",
    AnchorPoint = Vector2.new(1, 0.5),
    Position = UDim2.new(1, -104, 0.5, 0),
    Size = UDim2.fromOffset(112, 38),
    BackgroundColor3 = Color3.fromRGB(10, 10, 12),
    BackgroundTransparency = 0.15,
    BorderSizePixel = 0,
}, Header)
corner(Badge, 99)
stroke(Badge, Color3.fromRGB(235, 235, 240), 1.2, 0.2)
local CrownIcon = addIcon(Badge, "crown", 18, Theme.Text, UDim2.fromOffset(10, 10))
if CrownIcon:IsA("Frame") then
    CrownIcon:Destroy()
    make("TextLabel", {
        Name = "CrownFallback",
        BackgroundTransparency = 1,
        Position = UDim2.fromOffset(8, 0),
        Size = UDim2.fromOffset(22, 38),
        Text = "♛",
        TextColor3 = Theme.Text,
        TextSize = 20,
        Font = Enum.Font.GothamBold,
        TextXAlignment = Enum.TextXAlignment.Center,
        TextYAlignment = Enum.TextYAlignment.Center,
    }, Badge)
end
make("TextLabel", {
    Name = "BadgeTitle",
    BackgroundTransparency = 1,
    Position = UDim2.fromOffset(36, 0),
    Size = UDim2.new(1, -44, 1, 0),
    Text = "NexXhub",
    TextColor3 = Theme.Text,
    TextSize = 13,
    Font = Enum.Font.GothamSemibold,
    TextXAlignment = Enum.TextXAlignment.Left,
}, Badge)

local function headerButton(name, iconName, rightOffset, baseColor, hoverColor)
    local button = make("TextButton", {
        Name = name,
        AutoButtonColor = false,
        BackgroundColor3 = baseColor,
        BackgroundTransparency = 0,
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, rightOffset, 0.5, 0),
        Size = UDim2.fromOffset(38, 38),
        Text = "",
    }, Header)
    corner(button, 9)
    stroke(button, Color3.fromRGB(150, 150, 160), 1, 0.25)
    addIcon(button, iconName, 18, Theme.Text, UDim2.fromScale(0.5, 0.5), Vector2.new(0.5, 0.5))
    button.MouseEnter:Connect(function()
        tween(button, { BackgroundColor3 = hoverColor }, 0.12)
    end)
    button.MouseLeave:Connect(function()
        tween(button, { BackgroundColor3 = baseColor }, 0.12)
    end)
    return button
end
local Minimize = headerButton("Minimize", "minus", -58, Color3.fromRGB(52, 52, 58), Color3.fromRGB(82, 82, 90))
local Close = headerButton("Close", "x", -14, Color3.fromRGB(70, 70, 78), Color3.fromRGB(104, 104, 114))

local Body = make("Frame", {
    Name = "Body",
    BackgroundTransparency = 1,
    Position = UDim2.fromOffset(0, HEADER_H),
    Size = UDim2.new(1, 0, 1, -HEADER_H),
}, Main)

local Sidebar = make("Frame", {
    Name = "Sidebar",
    BackgroundTransparency = 1,
    Position = UDim2.fromOffset(12, 0),
    Size = UDim2.new(0, 180, 1, -12),
}, Body)

local function divider(parent, vertical, position, size)
    local line = make("Frame", {
        BackgroundColor3 = Color3.fromRGB(150, 150, 160),
        BackgroundTransparency = 0.35,
        BorderSizePixel = 0,
        Position = position,
        Size = size,
    }, parent)
    make("UIGradient", {
        Rotation = vertical and 90 or 0,
        Transparency = NumberSequence.new({
            NumberSequenceKeypoint.new(0, 1),
            NumberSequenceKeypoint.new(0.12, 0.15),
            NumberSequenceKeypoint.new(0.88, 0.15),
            NumberSequenceKeypoint.new(1, 1),
        }),
    }, line)
    return line
end
divider(Body, true, UDim2.fromOffset(198, 4), UDim2.new(0, 1, 1, -20))

local SearchBox = make("Frame", {
    Name = "SearchBox",
    Size = UDim2.new(1, 0, 0, 38),
    BackgroundColor3 = Theme.Control,
    BackgroundTransparency = 0.15,
    BorderSizePixel = 0,
}, Sidebar)
corner(SearchBox, 10)
stroke(SearchBox, Theme.Stroke, 1, 0.3)
addIcon(SearchBox, "search", 17, Theme.Muted, UDim2.fromOffset(12, 10))
local SearchInput = make("TextBox", {
    Name = "SearchInput",
    BackgroundTransparency = 1,
    Position = UDim2.fromOffset(38, 0),
    Size = UDim2.new(1, -70, 1, 0),
    ClearTextOnFocus = false,
    PlaceholderText = "Search features",
    PlaceholderColor3 = Theme.Muted,
    Text = "",
    TextColor3 = Theme.Text,
    TextSize = 13,
    Font = Enum.Font.Gotham,
    TextXAlignment = Enum.TextXAlignment.Left,
}, SearchBox)
local SearchClear = make("TextButton", {
    Name = "SearchClear",
    AutoButtonColor = false,
    BackgroundTransparency = 1,
    AnchorPoint = Vector2.new(1, 0.5),
    Position = UDim2.new(1, -6, 0.5, 0),
    Size = UDim2.fromOffset(24, 24),
    Text = "",
    Visible = false,
}, SearchBox)
addIcon(SearchClear, "x", 14, Theme.Muted, UDim2.fromScale(0.5, 0.5), Vector2.new(0.5, 0.5))
SearchClear.MouseButton1Click:Connect(function() SearchInput.Text = "" end)

divider(Sidebar, false, UDim2.fromOffset(0, 42), UDim2.new(1, 0, 0, 1))

local NavScroll = make("ScrollingFrame", {
    Name = "Navigation",
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    Position = UDim2.fromOffset(0, 46),
    Size = UDim2.new(1, 0, 1, -108),
    ScrollBarThickness = 2,
    ScrollBarImageColor3 = Theme.Stroke,
    CanvasSize = UDim2.new(),
    AutomaticCanvasSize = Enum.AutomaticSize.Y,
}, Sidebar)
listLayout(NavScroll, Enum.FillDirection.Vertical, 5)
pad(NavScroll, 3, 5, 3, 3)

local Profile = make("Frame", {
    Name = "Profile",
    AnchorPoint = Vector2.new(0, 1),
    Position = UDim2.new(0, 0, 1, 0),
    Size = UDim2.new(1, 0, 0, 56),
    BackgroundColor3 = Color3.fromRGB(16, 16, 19),
    BackgroundTransparency = 0.12,
    BorderSizePixel = 0,
}, Sidebar)
corner(Profile, 14)
stroke(Profile, Theme.Stroke, 1, 0.3)
local Avatar = make("ImageLabel", {
    BackgroundColor3 = Theme.Control,
    Size = UDim2.fromOffset(40, 40),
    Position = UDim2.fromOffset(8, 8),
    Image = "",
    ScaleType = Enum.ScaleType.Crop,
}, Profile)
corner(Avatar, 10)
make("TextLabel", {
    Name = "AvatarMonogram",
    BackgroundTransparency = 1,
    Size = UDim2.fromScale(1, 1),
    Text = string.upper(string.sub(PlayerName, 1, 1)),
    TextColor3 = Theme.Text,
    TextSize = 18,
    Font = Enum.Font.GothamBold,
    TextXAlignment = Enum.TextXAlignment.Center,
    TextYAlignment = Enum.TextYAlignment.Center,
}, Avatar)
local NameLabel = make("TextLabel", {
    BackgroundTransparency = 1,
    Position = UDim2.fromOffset(56, 9),
    Size = UDim2.new(1, -98, 0, 18),
    Text = shownPlayerName(),
    TextColor3 = Theme.Text,
    TextSize = 13,
    Font = Enum.Font.GothamBold,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextTruncate = Enum.TextTruncate.AtEnd,
}, Profile)
local UserLabel = make("TextLabel", {
    BackgroundTransparency = 1,
    Position = UDim2.fromOffset(56, 28),
    Size = UDim2.new(1, -98, 0, 16),
    Text = shownUsername(),
    TextColor3 = Theme.Muted,
    TextSize = 10,
    Font = Enum.Font.Gotham,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextTruncate = Enum.TextTruncate.AtEnd,
}, Profile)

local EyeButton = make("TextButton", {
    Name = "EyeButton",
    AutoButtonColor = false,
    BackgroundTransparency = 1,
    AnchorPoint = Vector2.new(1, 0.5),
    Position = UDim2.new(1, -8, 0.5, 0),
    Size = UDim2.fromOffset(30, 30),
    Text = "",
}, Profile)
local function eyeIconNew(name, color)
    return addIcon(EyeButton, name, 18, color, UDim2.fromScale(0.5, 0.5), Vector2.new(0.5, 0.5))
end
local function setIconAlpha(icon, value)
    if icon:IsA("ImageLabel") then icon.ImageTransparency = value end
end
local function fadeIcon(icon, value, duration)
    if icon:IsA("ImageLabel") then tween(icon, { ImageTransparency = value }, duration) end
end
local eyeIcon = eyeIconNew("eye", Theme.Text)
local eyeBusy = false
EyeButton.MouseButton1Click:Connect(function()
    if eyeBusy then return end
    eyeBusy = true
    Privacy.Hidden = not Privacy.Hidden
    fadeIcon(eyeIcon, 1, 0.12)
    tween(NameLabel, { TextTransparency = 1 }, 0.12)
    tween(UserLabel, { TextTransparency = 1 }, 0.12)
    task.delay(0.14, function()
        if not EyeButton.Parent then return end
        eyeIcon:Destroy()
        eyeIcon = eyeIconNew(Privacy.Hidden and "eye-off" or "eye", Privacy.Hidden and Theme.Muted or Theme.Text)
        setIconAlpha(eyeIcon, 1)
        fadeIcon(eyeIcon, 0, 0.16)
        NameLabel.Text = shownPlayerName()
        UserLabel.Text = shownUsername()
        tween(NameLabel, { TextTransparency = 0 }, 0.16)
        tween(UserLabel, { TextTransparency = 0 }, 0.16)
        task.delay(0.18, function() eyeBusy = false end)
    end)
end)

local Panel = make("Frame", {
    Name = "Panel",
    BackgroundColor3 = Theme.Panel,
    BackgroundTransparency = 0.22,
    BorderSizePixel = 0,
    Position = UDim2.fromOffset(204, 0),
    Size = UDim2.new(1, -216, 1, -12),
}, Body)
corner(Panel, 16)
stroke(Panel, Theme.Stroke, 1, 0.28)

local PageHeader = make("Frame", {
    BackgroundTransparency = 1,
    Position = UDim2.fromOffset(16, 6),
    Size = UDim2.new(1, -32, 0, 52),
}, Panel)
local PageTitleIcon = make("Frame", {
    BackgroundTransparency = 1,
    Position = UDim2.fromOffset(0, 11),
    Size = UDim2.fromOffset(28, 28),
}, PageHeader)
local PageTitle = make("TextLabel", {
    BackgroundTransparency = 1,
    Position = UDim2.fromOffset(42, 5),
    Size = UDim2.new(1, -42, 0, 24),
    Text = "ESP",
    TextColor3 = Theme.Text,
    TextSize = 21,
    Font = Enum.Font.GothamBold,
    TextXAlignment = Enum.TextXAlignment.Left,
}, PageHeader)
local PageSubtitle = make("TextLabel", {
    BackgroundTransparency = 1,
    Position = UDim2.fromOffset(42, 29),
    Size = UDim2.new(1, -42, 0, 16),
    Text = "",
    TextColor3 = Theme.Muted,
    TextSize = 12,
    Font = Enum.Font.Gotham,
    TextXAlignment = Enum.TextXAlignment.Left,
}, PageHeader)
make("Frame", {
    BackgroundColor3 = Theme.Stroke,
    BackgroundTransparency = 0.5,
    BorderSizePixel = 0,
    Position = UDim2.new(0, 0, 1, 0),
    Size = UDim2.new(1, 0, 0, 1),
}, PageHeader)

local CONTENT_TOP = 66
local CONTENT_BOTTOM = 30
local Columns = make("Frame", {
    Name = "Columns",
    BackgroundTransparency = 1,
    Position = UDim2.fromOffset(16, CONTENT_TOP),
    Size = UDim2.new(1, -32, 1, -(CONTENT_TOP + CONTENT_BOTTOM)),
}, Panel)
make("UIListLayout", {
    FillDirection = Enum.FillDirection.Horizontal,
    SortOrder = Enum.SortOrder.LayoutOrder,
    Padding = UDim.new(0, 12),
}, Columns)

make("TextLabel", {
    Name = "Footer",
    BackgroundTransparency = 1,
    AnchorPoint = Vector2.new(1, 1),
    Position = UDim2.new(1, -12, 1, -8),
    Size = UDim2.fromOffset(190, 16),
    Text = "Powered by NexXhub",
    TextColor3 = Theme.Muted,
    TextSize = 10,
    Font = Enum.Font.GothamMedium,
    TextXAlignment = Enum.TextXAlignment.Right,
}, Panel)

local function createColumn(parent, order)
    local column = make("ScrollingFrame", {
        Name = "Column" .. order,
        LayoutOrder = order,
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        Size = UDim2.new(0.5, -6, 1, 0),
        CanvasSize = UDim2.new(),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollBarThickness = 3,
        ScrollBarImageColor3 = Theme.Stroke,
    }, parent)
    pad(column, 3, 6, 3, 8)
    listLayout(column, Enum.FillDirection.Vertical, 10)
    return column
end

local LeftColumn = createColumn(Columns, 1)
local RightColumn = createColumn(Columns, 2)

local openDropdowns = {}                        

local function closeAllDropdowns(exceptRow)
    for row, closeFn in pairs(openDropdowns) do
        if row ~= exceptRow then closeFn() end
    end
end

local function section(parent, titleText, iconName, openByDefault)
    local startOpen = openByDefault ~= false
    local outer = make("Frame", {
        Name = "Section_" .. (titleText:gsub("%W", "")),
        BackgroundColor3 = Theme.Section,
        BackgroundTransparency = 0.18,
        BorderSizePixel = 0,
        Size = UDim2.new(1, -4, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        ClipsDescendants = true,
    }, parent)
    corner(outer, 14)
    stroke(outer, Color3.fromRGB(125, 125, 135), 1.2, 0.1)
    listLayout(outer, Enum.FillDirection.Vertical, 0)

    local header = make("TextButton", {
        Name = "SectionHeader",
        AutoButtonColor = false,
        BackgroundTransparency = 1,
        Size = UDim2.new(1, 0, 0, 46),
        Text = "",
        LayoutOrder = 1,
    }, outer)
    local titleX = 16
    if iconName then
        addIcon(header, iconName, 22, Theme.Text, UDim2.fromOffset(14, 12))
        titleX = 48
    end
    make("TextLabel", {
        BackgroundTransparency = 1,
        Position = UDim2.fromOffset(titleX, 0),
        Size = UDim2.new(1, -(titleX + 40), 1, 0),
        Text = titleText,
        TextColor3 = Theme.Text,
        TextSize = 15,
        Font = Enum.Font.GothamBold,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
    }, header)
    local arrow = addIcon(header, "chevron-down", 18, Theme.Muted, UDim2.new(1, -24, 0.5, 0), Vector2.new(0.5, 0.5))
    arrow.Rotation = startOpen and 0 or -90

    local content = make("Frame", {
        Name = "SectionContent",
        BackgroundTransparency = 1,
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        Visible = startOpen,
        LayoutOrder = 2,
    }, outer)
    pad(content, 8, 8, 0, 8)

    local inner = make("Frame", {
        Name = "Rows",
        BackgroundColor3 = Theme.Inner,
        BackgroundTransparency = 0.12,
        BorderSizePixel = 0,
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
    }, content)
    corner(inner, 12)
    pad(inner, 14, 14, 2, 2)
    listLayout(inner, Enum.FillDirection.Vertical, 0)

    local expanded = startOpen
    local function setExpanded(state)
        expanded = state
        content.Visible = expanded
        tween(arrow, { Rotation = expanded and 0 or -90 }, 0.16)
    end
    bind(header.MouseButton1Click, function() setExpanded(not expanded) end)
    return inner, setExpanded
end

local function newRow(parent, height, key)
    local row = make("Frame", {
        BackgroundColor3 = Color3.new(1, 1, 1),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        Size = UDim2.new(1, 0, 0, height),
    }, parent)
    corner(row, 6)
    make("Frame", {
        Name = "Divider",
        BackgroundColor3 = Theme.Stroke,
        BackgroundTransparency = 0.65,
        BorderSizePixel = 0,
        Position = UDim2.new(0, 0, 1, -1),
        Size = UDim2.new(1, 0, 0, 1),
    }, row)
    if key then RowRegistry[key] = row end
    return row
end

local function rowLabel(parent, text, widthOffset)
    return make("TextLabel", {
        BackgroundTransparency = 1,
        Size = UDim2.new(1, -(widthOffset or 64), 1, 0),
        Text = text,
        TextColor3 = Theme.Text,
        TextSize = 14,
        Font = Enum.Font.GothamMedium,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
    }, parent)
end

local function addToggle(parent, label, defaultValue, key)
    key = key or label
    local state = initial(key, defaultValue) == true
    local row = newRow(parent, 40, key)
    rowLabel(row, label, 64)
    local button = make("TextButton", {
        AutoButtonColor = false,
        BackgroundColor3 = state and Theme.On or Theme.Off,
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, 0, 0.5, 0),
        Size = UDim2.fromOffset(48, 25),
        Text = "",
    }, row)
    corner(button, 99)
    local knob = make("Frame", {
        BackgroundColor3 = state and Theme.Background or Theme.Text,
        Position = state and UDim2.new(1, -22, 0.5, 0) or UDim2.new(0, 3, 0.5, 0),
        AnchorPoint = Vector2.new(0, 0.5),
        Size = UDim2.fromOffset(19, 19),
    }, button)
    corner(knob, 99)

    local function visual(value)
        state = value == true
        tween(button, { BackgroundColor3 = state and Theme.On or Theme.Off }, 0.16)
        tween(knob, {
            Position = state and UDim2.new(1, -22, 0.5, 0) or UDim2.new(0, 3, 0.5, 0),
            BackgroundColor3 = state and Theme.Background or Theme.Text,
        }, 0.16)
    end
    Live[key] = visual
    local function setValue(value)
        visual(value)
        invokeCallback(key, state)
    end
    bind(button.MouseButton1Click, function() setValue(not state) end)
    return { Set = setValue, Get = function() return state end, Instance = row }
end

local function addSlider(parent, label, minimum, maximum, defaultValue, suffix, key, precision)
    local sMult = 10 ^ (precision or 0)
    key = key or label
    local minValue, maxValue = minimum or 0, maximum or 100
    local value = math.clamp(initial(key, defaultValue or minValue), minValue, maxValue)
    local row = newRow(parent, 60, key)
    rowLabel(row, label, 70).Size = UDim2.new(1, -70, 0, 32)
    local valueLabel = make("TextLabel", {
        BackgroundTransparency = 1,
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, 0, 0, 0),
        Size = UDim2.fromOffset(66, 32),
        Text = tostring(value) .. (suffix or ""),
        TextColor3 = Theme.Muted,
        TextSize = 12,
        Font = Enum.Font.Gotham,
        TextXAlignment = Enum.TextXAlignment.Right,
    }, row)

    local hit = make("TextButton", {
        AutoButtonColor = false,
        Text = "",
        BackgroundTransparency = 1,
        Position = UDim2.fromOffset(0, 29),
        Size = UDim2.new(1, -8, 0, 28),
    }, row)
    local bar = make("Frame", {
        BackgroundColor3 = Theme.Off,
        BorderSizePixel = 0,
        AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.new(0, 0, 0.5, 0),
        Size = UDim2.new(1, 0, 0, 5),
    }, hit)
    corner(bar, 99)
    local progress0 = (value - minValue) / math.max(1e-6, maxValue - minValue)
    local fill = make("Frame", {
        BackgroundColor3 = Color3.fromRGB(225, 225, 230),
        BorderSizePixel = 0,
        Size = UDim2.new(progress0, 0, 1, 0),
    }, bar)
    corner(fill, 99)
    local dot = make("Frame", {
        BackgroundColor3 = Color3.fromRGB(248, 248, 250),
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(progress0, 0, 0.5, 0),
        Size = UDim2.fromOffset(16, 16),
    }, bar)
    corner(dot, 99)

    local dragging = false
    local function setFromX(x)
        local alpha = math.clamp((x - bar.AbsolutePosition.X) / math.max(1, bar.AbsoluteSize.X), 0, 1)
        local raw = minValue + (maxValue - minValue) * alpha
        value = math.clamp(math.floor(raw * sMult + 0.5) / sMult, minValue, maxValue)
        local progress = (value - minValue) / math.max(1e-6, maxValue - minValue)
        fill.Size = UDim2.new(progress, 0, 1, 0)
        dot.Position = UDim2.new(progress, 0, 0.5, 0)
        valueLabel.Text = tostring(value) .. (suffix or "")
        invokeCallback(key, value)
    end
    Live[key] = function(v)
        value = v
        local progress = (value - minValue) / math.max(1e-6, maxValue - minValue)
        fill.Size = UDim2.new(progress, 0, 1, 0)
        dot.Position = UDim2.new(progress, 0, 0.5, 0)
        valueLabel.Text = tostring(value) .. (suffix or "")
    end
    bind(hit.InputBegan, function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            setFromX(input.Position.X)
        end
    end)
    bind(UserInputService.InputChanged, function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
            setFromX(input.Position.X)
        end
    end)
    bind(UserInputService.InputEnded, function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end)
    return row
end

local function addDropdown(parent, label, options, defaultOption, key)
    key = key or label
    local function getOptions()
        if type(options) == "function" then
            local ok, r = pcall(options)
            return (ok and type(r) == "table") and r or {}
        end
        return options or {}
    end
    local opts = getOptions()
    local selected = initial(key, defaultOption or opts[1] or "Select")
    local TOP_H = 44
    local listH = math.min(#opts, 5) * 31 + 8
    local row = newRow(parent, TOP_H, key)
    local top = make("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, TOP_H) }, row)
    rowLabel(top, label, 0).Size = UDim2.new(0.43, -3, 1, 0)
    local choose = make("TextButton", {
        AutoButtonColor = false,
        BackgroundColor3 = Theme.Control,
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, 0, 0.5, 0),
        Size = UDim2.new(0.57, 0, 0, 32),
        Text = "",
    }, top)
    corner(choose, 8)
    stroke(choose, Theme.Stroke, 1, 0.4)
    local selectedText = make("TextLabel", {
        BackgroundTransparency = 1,
        Position = UDim2.fromOffset(10, 0),
        Size = UDim2.new(1, -34, 1, 0),
        Text = tostring(selected),
        TextColor3 = Theme.Text,
        TextSize = 12,
        Font = Enum.Font.Gotham,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
    }, choose)
    local chevron = addIcon(choose, "chevron-down", 14, Theme.Muted, UDim2.new(1, -17, 0.5, 0), Vector2.new(0.5, 0.5))

    -- popup melayang ala Kinon (tanpa titik putih): header, batang kiri + centang untuk pilihan aktif
    local POP_H = 32
    local popup, popConns
    local isOpen = false
    local setOpen

    local function closePopup()
        if popConns then
            for _, c in ipairs(popConns) do pcall(function() c:Disconnect() end) end
            popConns = nil
        end
        if popup then pcall(function() popup:Destroy() end) popup = nil end
    end

    setOpen = function(state)
        if state == isOpen then return end
        isOpen = state
        tween(chevron, { Rotation = state and 180 or 0 }, 0.14)
        if not state then
            closePopup()
            openDropdowns[row] = nil
            return
        end
        openDropdowns[row] = function() setOpen(false) end
        opts = getOptions()
        if #opts == 0 then isOpen = false openDropdowns[row] = nil return end
        local scale = UIScale.Scale
        local shown = math.min(#opts, 6)
        local HEAD = 28
        local h = HEAD + shown * POP_H + math.max(shown - 1, 0) * 3 + 12

        popup = make("Frame", {
            Name = "NexXhubDropdown",
            BackgroundColor3 = Theme.Panel,
            BorderSizePixel = 0,
            Active = true,
            ZIndex = 300,
        }, ScreenGui)
        local popScale = make("UIScale", { Scale = scale * 0.9 }, popup)
        corner(popup, 10)
        stroke(popup, Theme.Stroke, 1.2, 0.1)
        tween(popScale, { Scale = scale }, 0.14)
        make("TextLabel", {
            BackgroundTransparency = 1,
            Position = UDim2.fromOffset(12, 0),
            Size = UDim2.new(1, -24, 0, HEAD),
            Font = Enum.Font.GothamBold,
            Text = string.upper(tostring(label)),
            TextColor3 = Theme.Muted,
            TextSize = 11,
            TextXAlignment = Enum.TextXAlignment.Left,
            ZIndex = 301,
        }, popup)
        make("Frame", {
            Position = UDim2.fromOffset(10, HEAD - 1),
            Size = UDim2.new(1, -20, 0, 1),
            BackgroundColor3 = Theme.Stroke,
            BackgroundTransparency = 0.4,
            BorderSizePixel = 0,
            ZIndex = 301,
        }, popup)
        local scroll = make("ScrollingFrame", {
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            Position = UDim2.fromOffset(0, HEAD),
            Size = UDim2.new(1, 0, 1, -HEAD),
            ScrollBarThickness = 3,
            ScrollBarImageColor3 = Theme.Stroke,
            CanvasSize = UDim2.new(),
            AutomaticCanvasSize = Enum.AutomaticSize.Y,
            ZIndex = 301,
        }, popup)
        pad(scroll, 6, 6, 6, 6)
        listLayout(scroll, Enum.FillDirection.Vertical, 3)

        for _, option in ipairs(opts) do
            local isSel = option == selected
            local b = make("TextButton", {
                AutoButtonColor = false,
                BackgroundColor3 = isSel and Theme.Hover or Theme.Control,
                BackgroundTransparency = isSel and 0 or 0.35,
                BorderSizePixel = 0,
                Size = UDim2.new(1, 0, 0, POP_H),
                Text = tostring(option),
                TextColor3 = isSel and Theme.Text or Theme.Muted,
                TextSize = 12,
                Font = Enum.Font.GothamMedium,
                TextXAlignment = Enum.TextXAlignment.Left,
                ZIndex = 302,
            }, scroll)
            pad(b, 12, 28, 0, 0)
            corner(b, 7)
            if isSel then
                local bar = make("Frame", {
                    BackgroundColor3 = Theme.Text, BorderSizePixel = 0,
                    AnchorPoint = Vector2.new(0, 0.5),
                    Position = UDim2.new(0, -8, 0.5, 0),
                    Size = UDim2.fromOffset(3, 16), ZIndex = 303,
                }, b)
                corner(bar, 2)
                make("TextLabel", {
                    BackgroundTransparency = 1,
                    AnchorPoint = Vector2.new(1, 0.5),
                    Position = UDim2.new(1, 22, 0.5, 0),
                    Size = UDim2.fromOffset(16, 16),
                    Font = Enum.Font.GothamBold, Text = "\u{2713}",
                    TextColor3 = Theme.Text, TextSize = 14, ZIndex = 303,
                }, b)
            end
            b.MouseEnter:Connect(function()
                if option ~= selected then b.BackgroundColor3 = Theme.Hover b.BackgroundTransparency = 0.1 b.TextColor3 = Theme.Text end
            end)
            b.MouseLeave:Connect(function()
                if option ~= selected then b.BackgroundColor3 = Theme.Control b.BackgroundTransparency = 0.35 b.TextColor3 = Theme.Muted end
            end)
            b.MouseButton1Click:Connect(function()
                selected = option
                selectedText.Text = tostring(option)
                setOpen(false)
                invokeCallback(key, selected)
            end)
        end

        local function place()
            if not popup then return end
            local ap, as = choose.AbsolutePosition, choose.AbsoluteSize
            local w = math.max(as.X, 150 * scale)
            popup.Size = UDim2.fromOffset(w / scale, h)
            local y = ap.Y + as.Y + 4
            if y + h * scale > ScreenGui.AbsoluteSize.Y then y = ap.Y - h * scale - 4 end
            popup.Position = UDim2.fromOffset(ap.X + as.X - w, y)
        end
        place()
        local UIS = game:GetService("UserInputService")
        popConns = {}
        popConns[#popConns + 1] = RunService.RenderStepped:Connect(function()
            if not choose:IsDescendantOf(ScreenGui) or not Main.Visible then setOpen(false) return end
            local mp, ms2 = Main.AbsolutePosition, Main.AbsoluteSize
            local bp, bs = choose.AbsolutePosition, choose.AbsoluteSize
            if bp.Y < mp.Y or bp.Y + bs.Y > mp.Y + ms2.Y then setOpen(false) return end
            place()
        end)
        popConns[#popConns + 1] = UIS.InputBegan:Connect(function(input)
            if input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch then return end
            local pt = Vector2.new(input.Position.X, input.Position.Y)
            local function inside(f)
                local fp, fs = f.AbsolutePosition, f.AbsoluteSize
                return pt.X >= fp.X and pt.X <= fp.X + fs.X and pt.Y >= fp.Y and pt.Y <= fp.Y + fs.Y
            end
            if popup and not inside(popup) and not inside(choose) then setOpen(false) end
        end)
    end

    Live[key] = function(v)
        selected = v
        selectedText.Text = tostring(v)
    end

    bind(choose.MouseButton1Click, function()
        if isOpen then
            setOpen(false)
        else
            closeAllDropdowns(row)
            setOpen(true)
        end
    end)
    return row
end

local function addColorPicker(parent, label, defaultColor, key)
    key = key or label
    local color = initial(key, defaultColor or Color3.fromRGB(255, 255, 255))
    local hue, saturation, brightness = color:ToHSV()
    local row = newRow(parent, 44, key)
    local top = make("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 44) }, row)
    rowLabel(top, label, 70)
    local swatch = make("TextButton", {
        AutoButtonColor = false,
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, 0, 0.5, 0),
        Size = UDim2.fromOffset(58, 28),
        BackgroundColor3 = color,
        Text = "",
    }, top)
    corner(swatch, 7)
    stroke(swatch, Color3.fromRGB(100, 100, 110), 1, 0.3)

    local picker = make("Frame", {
        BackgroundColor3 = Theme.Control,
        BorderSizePixel = 0,
        Position = UDim2.fromOffset(0, 48),
        Size = UDim2.new(1, 0, 0, 139),
        Visible = false,
    }, row)
    corner(picker, 10)
    stroke(picker, Theme.Stroke, 1, 0.4)
    pad(picker, 9, 9, 9, 9)

    local sv = make("TextButton", {
        AutoButtonColor = false,
        Text = "",
        BackgroundColor3 = Color3.fromHSV(hue, 1, 1),
        Size = UDim2.new(1, -65, 0, 88),
        ClipsDescendants = true,
    }, picker)
    corner(sv, 6)
    local whiteLayer = make("Frame", { BackgroundColor3 = Color3.new(1, 1, 1), Size = UDim2.fromScale(1, 1), BorderSizePixel = 0 }, sv)
    make("UIGradient", {
        Rotation = 0,
        Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(1, 1) }),
    }, whiteLayer)
    local blackLayer = make("Frame", { BackgroundColor3 = Color3.new(0, 0, 0), Size = UDim2.fromScale(1, 1), BorderSizePixel = 0, BackgroundTransparency = 0 }, sv)
    make("UIGradient", {
        Rotation = 90,
        Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(1, 0) }),
    }, blackLayer)
    local selector = make("Frame", {
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(saturation, 0, 1 - brightness, 0),
        Size = UDim2.fromOffset(10, 10),
    }, sv)
    corner(selector, 99)
    stroke(selector, Color3.new(1, 1, 1), 2)

    local hueBar = make("TextButton", {
        AutoButtonColor = false,
        Text = "",
        BackgroundColor3 = Color3.new(1, 1, 1),
        Position = UDim2.new(1, -53, 0, 0),
        Size = UDim2.fromOffset(16, 88),
    }, picker)
    corner(hueBar, 6)
    make("UIGradient", {
        Rotation = 90,
        Color = ColorSequence.new({
            ColorSequenceKeypoint.new(0.00, Color3.fromRGB(255, 0, 0)),
            ColorSequenceKeypoint.new(0.17, Color3.fromRGB(255, 255, 0)),
            ColorSequenceKeypoint.new(0.33, Color3.fromRGB(0, 255, 0)),
            ColorSequenceKeypoint.new(0.50, Color3.fromRGB(0, 255, 255)),
            ColorSequenceKeypoint.new(0.67, Color3.fromRGB(0, 0, 255)),
            ColorSequenceKeypoint.new(0.83, Color3.fromRGB(255, 0, 255)),
            ColorSequenceKeypoint.new(1.00, Color3.fromRGB(255, 0, 0)),
        }),
    }, hueBar)
    local hueMark = make("Frame", {
        BackgroundColor3 = Color3.new(1, 1, 1),
        BorderSizePixel = 0,
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, hue, 0),
        Size = UDim2.new(1, 6, 0, 3),
    }, hueBar)
    stroke(hueMark, Color3.fromRGB(20, 20, 20), 1)

    local hexText = make("TextLabel", {
        BackgroundTransparency = 1,
        Position = UDim2.new(0, 0, 0, 94),
        Size = UDim2.new(1, 0, 0, 28),
        Text = "#" .. color:ToHex():upper(),
        TextColor3 = Theme.Muted,
        TextSize = 11,
        Font = Enum.Font.GothamMedium,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, picker)

    local function refresh()
        color = Color3.fromHSV(hue, saturation, brightness)
        sv.BackgroundColor3 = Color3.fromHSV(hue, 1, 1)
        selector.Position = UDim2.new(saturation, 0, 1 - brightness, 0)
        hueMark.Position = UDim2.new(0.5, 0, hue, 0)
        swatch.BackgroundColor3 = color
        hexText.Text = "#" .. color:ToHex():upper()
        invokeCallback(key, color)
    end
    local draggingSV, draggingHue = false, false
    local function setSV(inputPosition)
        saturation = math.clamp((inputPosition.X - sv.AbsolutePosition.X) / math.max(1, sv.AbsoluteSize.X), 0, 1)
        brightness = 1 - math.clamp((inputPosition.Y - sv.AbsolutePosition.Y) / math.max(1, sv.AbsoluteSize.Y), 0, 1)
        refresh()
    end
    local function setHue(inputPosition)
        hue = math.clamp((inputPosition.Y - hueBar.AbsolutePosition.Y) / math.max(1, hueBar.AbsoluteSize.Y), 0, 1)
        refresh()
    end
    bind(sv.InputBegan, function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            draggingSV = true
            setSV(input.Position)
        end
    end)
    bind(hueBar.InputBegan, function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            draggingHue = true
            setHue(input.Position)
        end
    end)
    bind(UserInputService.InputChanged, function(input)
        if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
            if draggingSV then setSV(input.Position) end
            if draggingHue then setHue(input.Position) end
        end
    end)
    bind(UserInputService.InputEnded, function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            draggingSV, draggingHue = false, false
        end
    end)
    bind(swatch.MouseButton1Click, function()
        picker.Visible = not picker.Visible
        row.Size = UDim2.new(1, 0, 0, picker.Visible and 196 or 44)
    end)
    return row
end

local function addButton(parent, label, run, key)
    local row = newRow(parent, 42, key)
    local btn = make("TextButton", {
        AutoButtonColor = false,
        BackgroundColor3 = Theme.Control,
        AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.new(0, 0, 0.5, 0),
        Size = UDim2.new(1, 0, 0, 32),
        Text = label,
        TextColor3 = Theme.Text,
        TextSize = 13,
        Font = Enum.Font.GothamMedium,
    }, row)
    corner(btn, 8)
    stroke(btn, Theme.Stroke, 1, 0.4)
    bind(btn.MouseEnter, function() tween(btn, { BackgroundColor3 = Theme.Hover }, 0.1) end)
    bind(btn.MouseLeave, function() tween(btn, { BackgroundColor3 = Theme.Control }, 0.1) end)
    bind(btn.MouseButton1Click, function()
        if run then task.spawn(run) end
    end)
    return row
end

local function addInput(parent, label, placeholder, key)
    local row = newRow(parent, 44, key)
    rowLabel(row, label, 0).Size = UDim2.new(0.38, -3, 1, 0)
    local holder = make("Frame", {
        BackgroundColor3 = Theme.Control,
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, 0, 0.5, 0),
        Size = UDim2.new(0.62, 0, 0, 32),
    }, row)
    corner(holder, 8)
    stroke(holder, Theme.Stroke, 1, 0.4)
    local box = make("TextBox", {
        BackgroundTransparency = 1,
        Position = UDim2.fromOffset(10, 0),
        Size = UDim2.new(1, -20, 1, 0),
        Text = tostring(initial(key, "")),
        PlaceholderText = placeholder or "",
        PlaceholderColor3 = Theme.Muted,
        TextColor3 = Theme.Text,
        TextSize = 12,
        Font = Enum.Font.Gotham,
        TextXAlignment = Enum.TextXAlignment.Left,
        ClearTextOnFocus = false,
        ClipsDescendants = true,
    }, holder)
    bind(box:GetPropertyChangedSignal("Text"), function()
        invokeCallback(key, box.Text)
    end)
    Live[key] = function(v) box.Text = tostring(v or "") end
    return row
end

local function addStat(parent, label, getFn)
    local row = newRow(parent, 36)
    rowLabel(row, label, 120).Size = UDim2.new(0.5, 0, 1, 0)
    local val = make("TextLabel", {
        BackgroundTransparency = 1,
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, 0, 0, 0),
        Size = UDim2.new(0.5, 0, 1, 0),
        Text = "-",
        TextColor3 = Theme.Muted,
        TextSize = 13,
        Font = Enum.Font.GothamMedium,
        TextXAlignment = Enum.TextXAlignment.Right,
        TextTruncate = Enum.TextTruncate.AtEnd,
    }, row)
    task.spawn(function()
        while row.Parent do
            local ok, v = pcall(getFn)
            if ok then val.Text = tostring(v) end
            task.wait(0.5)
        end
    end)
    return row
end

local function addNote(parent, text)
    local row = newRow(parent, 26)
    make("TextLabel", {
        BackgroundTransparency = 1,
        Size = UDim2.new(1, 0, 1, 0),
        Text = string.upper(text),
        TextColor3 = Theme.Muted,
        TextSize = 10,
        Font = Enum.Font.GothamBold,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, row)
    return row
end

local function addStatsDashboard(parent, item)
    local root = make("Frame", {
        Name = "LiveExecutionsDashboardPreview",
        BackgroundTransparency = 1,
        Size = UDim2.new(1, 0, 0, 390),
    }, parent)
    listLayout(root, Enum.FillDirection.Vertical, 8)

    local function label(target, text, position, size, color, textSize, font, xAlign)
        return make("TextLabel", {
            BackgroundTransparency = 1,
            Position = position,
            Size = size,
            Text = text,
            TextColor3 = color or Theme.Text,
            TextSize = textSize or 12,
            Font = font or Enum.Font.Gotham,
            TextXAlignment = xAlign or Enum.TextXAlignment.Left,
            TextYAlignment = Enum.TextYAlignment.Center,
            TextTruncate = Enum.TextTruncate.AtEnd,
        }, target)
    end

    local hero = make("Frame", {
        Name = "ExecutionsHero",
        Size = UDim2.new(1, 0, 0, 78),
        LayoutOrder = 1,
        BackgroundColor3 = Color3.fromRGB(13, 13, 16),
        BorderSizePixel = 0,
    }, root)
    corner(hero, 12)
    stroke(hero, Theme.Stroke, 1, 0.12)
    label(hero, "EXECUTIONS BY SCRIPT", UDim2.fromOffset(14, 7), UDim2.new(0.64, -14, 0, 17), Theme.Text, 12, Enum.Font.GothamSemibold)
    label(hero, "UI PREVIEW", UDim2.new(1, -112, 0, 7), UDim2.fromOffset(98, 17), Theme.Muted, 10, Enum.Font.Gotham, Enum.TextXAlignment.Right)
    label(hero, "--", UDim2.fromOffset(14, 25), UDim2.new(0.58, -14, 0, 43), Theme.Text, 30, Enum.Font.GothamBold)
    label(hero, "total executions", UDim2.new(0, 72, 0, 34), UDim2.new(0.42, -82, 0, 22), Theme.Muted, 12, Enum.Font.Gotham)

    local onlinePill = make("Frame", {
        Name = "OnlinePill",
        AnchorPoint = Vector2.new(1, 1),
        Position = UDim2.new(1, -12, 1, -11),
        Size = UDim2.fromOffset(142, 27),
        BackgroundColor3 = Color3.fromRGB(27, 27, 31),
        BorderSizePixel = 0,
    }, hero)
    corner(onlinePill, 99)
    stroke(onlinePill, Color3.fromRGB(90, 90, 98), 1, 0.25)
    local onlineDot = make("Frame", {
        AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.new(0, 10, 0.5, 0),
        Size = UDim2.fromOffset(7, 7),
        BackgroundColor3 = Color3.fromRGB(170, 170, 178),
        BorderSizePixel = 0,
    }, onlinePill)
    corner(onlineDot, 99)
    label(onlinePill, "LIVE DATA OFF", UDim2.fromOffset(23, 0), UDim2.new(1, -28, 1, 0), Theme.Text, 9, Enum.Font.GothamBold)

    local metrics = make("Frame", {
        Name = "LiveMetrics",
        LayoutOrder = 2,
        BackgroundTransparency = 1,
        Size = UDim2.new(1, 0, 0, 64),
    }, root)
    listLayout(metrics, Enum.FillDirection.Horizontal, 8)

    local function metricCard(name, valueText, order)
        local card = make("Frame", {
            LayoutOrder = order,
            BackgroundColor3 = Color3.fromRGB(13, 13, 16),
            BorderSizePixel = 0,
            Size = UDim2.new(1/3, -6, 1, 0),
        }, metrics)
        corner(card, 10)
        stroke(card, Theme.Stroke, 1, 0.22)
        label(card, name, UDim2.fromOffset(11, 7), UDim2.new(1, -22, 0, 16), Theme.Muted, 10, Enum.Font.GothamMedium)
        label(card, valueText, UDim2.fromOffset(11, 25), UDim2.new(1, -22, 0, 27), Theme.Text, 17, Enum.Font.GothamBold)
    end
    metricCard("LIVE PLAYERS", "--", 1)
    metricCard("MOST USED EXECUTOR", "--", 2)
    metricCard("EXECUTOR SESSIONS", "--", 3)

    local rangeBar = make("Frame", {
        Name = "RangeSelector",
        LayoutOrder = 3,
        BackgroundColor3 = Color3.fromRGB(17, 17, 20),
        BorderSizePixel = 0,
        Size = UDim2.new(1, 0, 0, 32),
    }, root)
    corner(rangeBar, 9)
    stroke(rangeBar, Theme.Stroke, 1, 0.3)
    local activeRange = "7d"
    local rangeButtons = {}
    local function rangeButton(key, order)
        local button = make("TextButton", {
            Name = "Range_" .. key,
            AutoButtonColor = false,
            BackgroundColor3 = key == activeRange and Color3.fromRGB(238, 238, 242) or Color3.fromRGB(17, 17, 20),
            BorderSizePixel = 0,
            Size = UDim2.new(1/3, -4, 1, -6),
            Position = UDim2.new((order - 1)/3, 2, 0, 3),
            Text = key,
            TextColor3 = key == activeRange and Color3.fromRGB(12, 12, 14) or Theme.Muted,
            TextSize = 12,
            Font = Enum.Font.GothamBold,
        }, rangeBar)
        corner(button, 7)
        rangeButtons[key] = button
        button.MouseButton1Click:Connect(function()
            activeRange = key
            for name, itemButton in pairs(rangeButtons) do
                local selected = name == activeRange
                itemButton.BackgroundColor3 = selected and Color3.fromRGB(238, 238, 242) or Color3.fromRGB(17, 17, 20)
                itemButton.TextColor3 = selected and Color3.fromRGB(12, 12, 14) or Theme.Muted
            end
        end)
    end
    rangeButton("24h", 1)
    rangeButton("7d", 2)
    rangeButton("30d", 3)

    local chartCard = make("Frame", {
        Name = "ExecutionsChartPreview",
        LayoutOrder = 4,
        BackgroundColor3 = Color3.fromRGB(13, 13, 16),
        BorderSizePixel = 0,
        Size = UDim2.new(1, 0, 0, 190),
    }, root)
    corner(chartCard, 12)
    stroke(chartCard, Theme.Stroke, 1, 0.18)
    label(chartCard, "All scripts", UDim2.fromOffset(13, 7), UDim2.new(0.55, -13, 0, 19), Theme.Text, 12, Enum.Font.GothamSemibold)
    label(chartCard, "per day", UDim2.new(0, 91, 0, 7), UDim2.new(0.4, -100, 0, 19), Theme.Muted, 11, Enum.Font.Gotham)
    label(chartCard, "PREVIEW", UDim2.new(1, -78, 0, 7), UDim2.fromOffset(65, 19), Theme.Muted, 9, Enum.Font.GothamMedium, Enum.TextXAlignment.Right)

    local plot = make("Frame", {
        Name = "Plot",
        BackgroundTransparency = 1,
        Position = UDim2.fromOffset(34, 32),
        Size = UDim2.new(1, -46, 0, 116),
        ClipsDescendants = true,
    }, chartCard)
    for i = 0, 3 do
        make("Frame", {
            BackgroundColor3 = Theme.Stroke,
            BackgroundTransparency = 0.55,
            BorderSizePixel = 0,
            Position = UDim2.new(0, 0, i/3, 0),
            Size = UDim2.new(1, 0, 0, 1),
        }, plot)
    end
    local barsHolder = make("Frame", {
        Name = "Bars",
        BackgroundTransparency = 1,
        Size = UDim2.fromScale(1, 1),
    }, plot)
    listLayout(barsHolder, Enum.FillDirection.Horizontal, 3, Enum.HorizontalAlignment.Center)
    local values = {72, 84, 96, 68, 54, 55, 20}
    local axis = {"Sen", "Sel", "Rab", "Kam", "Jum", "Sab", "Min"}
    for index, value in ipairs(values) do
        local slot = make("Frame", {
            Name = "PreviewBar" .. index,
            BackgroundTransparency = 1,
            LayoutOrder = index,
            Size = UDim2.new(1/#values, -3, 1, 0),
        }, barsHolder)
        local bar = make("Frame", {
            Name = "Bar",
            AnchorPoint = Vector2.new(0.5, 1),
            Position = UDim2.new(0.5, 0, 1, 0),
            Size = UDim2.new(0.52, 0, 0, value),
            BackgroundColor3 = Color3.fromRGB(225, 225, 232),
            BorderSizePixel = 0,
        }, slot)
        corner(bar, 4)
        local axisSlot = make("Frame", {
            BackgroundTransparency = 1,
            LayoutOrder = index,
            Size = UDim2.new(1/#axis, -3, 0, 19),
        }, chartCard)
        axisSlot.Position = UDim2.new((index - 1)/#axis, 34, 0, 150)
        label(axisSlot, axis[index], UDim2.new(), UDim2.fromScale(1, 1), Theme.Muted, 9, Enum.Font.Gotham)
    end
    label(chartCard, "STATIC UI PREVIEW · NO STATISTICS API CONNECTED", UDim2.new(0, 13, 1, -17), UDim2.new(1, -26, 0, 12), Theme.Muted, 8, Enum.Font.Gotham)
    return root
end

local function clearColumns()
    disconnectList(pageConns)
    table.clear(Live)
    table.clear(openDropdowns)
    table.clear(RowRegistry)
    table.clear(SectionOpeners)
    for _, holder in ipairs({ LeftColumn, RightColumn }) do
        for _, child in ipairs(holder:GetChildren()) do
            if child:IsA("GuiObject") then child:Destroy() end
        end
    end
end

local function itemKey(pageName, item)
    return item.Key or (pageName .. " / " .. tostring(item.Label))
end

local function buildFromSpec(pageName, columns)
    local targets = { LeftColumn, RightColumn }
    for columnIndex, sections in ipairs(columns) do
        for _, sec in ipairs(sections) do
            local rows, setExpanded = section(targets[columnIndex], sec.Title, sec.Icon, sec.Open)
            for _, item in ipairs(sec.Items) do
                local key = itemKey(pageName, item)
                SectionOpeners[key] = setExpanded
                local t = item.Type
                if t == "toggle" then
                    addToggle(rows, item.Label, item.Default, key)
                elseif t == "slider" then
                    addSlider(rows, item.Label, item.Min, item.Max, item.Default, item.Suffix, key, item.Precision)
                elseif t == "dropdown" then
                    addDropdown(rows, item.Label, item.Options, item.Default, key)
                elseif t == "color" then
                    addColorPicker(rows, item.Label, item.Default, key)
                elseif t == "button" then
                    addButton(rows, item.Label, item.Run, key)
                elseif t == "input" then
                    addInput(rows, item.Label, item.Placeholder, key)
                elseif t == "stat" then
                    addStat(rows, item.Label, item.Get)
                elseif t == "dashboard" then
                    addStatsDashboard(rows, item)
                elseif t == "label" then
                    addNote(rows, item.Label)
                end
            end
        end
    end
end

local PageData = {}
local showPage                          

local SearchIndex = {}
local function buildSearchIndex()
    table.clear(SearchIndex)
    for _, pageData in ipairs(PageData) do
        if pageData.Spec then
            for _, sections in ipairs(pageData.Spec) do
                for _, sec in ipairs(sections) do
                    for _, item in ipairs(sec.Items) do
                      if item.Type ~= "label" then
                        local labelLower = string.lower(item.Label)
                        SearchIndex[#SearchIndex + 1] = {
                            Label = item.Label,
                            LabelLower = labelLower,
                            Type = item.Type,
                            Page = pageData,
                            Section = sec.Title,
                            Key = itemKey(pageData.Name, item),
                            Haystack = labelLower .. " " .. string.lower(sec.Title) .. " " .. string.lower(pageData.Name),
                            Order = #SearchIndex + 1,
                        }
                      end
                    end
                end
            end
        end
    end
end

local TYPE_CHIP = { toggle = "Toggle", slider = "Slider", color = "Color", dropdown = "Dropdown", button = "Button", input = "Input", stat = "Info", dashboard = "Stats" }

local function goToFeature(entry)
    SearchInput.Text = ""
    SearchInput:ReleaseFocus()
    showPage(entry.Page, entry.Key)
end

local function setupSearch()
    local POPUP_W = 340
    local popup = make("ScrollingFrame", {
        Name = "SearchResults",
        BackgroundColor3 = Color3.fromRGB(14, 14, 17),
        BackgroundTransparency = 0.03,
        BorderSizePixel = 0,
        Position = UDim2.fromOffset(12, 56),
        Size = UDim2.fromOffset(POPUP_W, 60),
        Visible = false,
        ZIndex = 30,
        CanvasSize = UDim2.new(),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollBarThickness = 3,
        ScrollBarImageColor3 = Theme.Stroke,
    }, Body)
    corner(popup, 12)
    stroke(popup, Theme.Stroke, 1, 0.2)
    pad(popup, 8, 8, 8, 8)
    listLayout(popup, Enum.FillDirection.Vertical, 6)

    local function note(text)
        make("TextLabel", {
            BackgroundTransparency = 1,
            Size = UDim2.new(1, 0, 0, 22),
            Text = text,
            TextColor3 = Theme.Muted,
            TextSize = 11,
            Font = Enum.Font.Gotham,
            TextXAlignment = Enum.TextXAlignment.Left,
            TextTruncate = Enum.TextTruncate.AtEnd,
        }, popup)
    end

    local function render()
        SearchClear.Visible = SearchInput.Text ~= ""
        for _, child in ipairs(popup:GetChildren()) do
            if child:IsA("GuiObject") then child:Destroy() end
        end
        local query = string.lower(SearchInput.Text)
        query = string.gsub(query, "^%s+", "")
        query = string.gsub(query, "%s+$", "")
        if query == "" then
            popup.Visible = false
            return
        end

        local words = {}
        for word in string.gmatch(query, "%S+") do words[#words + 1] = word end
        local matches = {}
        for _, entry in ipairs(SearchIndex) do
            local ok, score = true, 0
            for _, word in ipairs(words) do
                if not string.find(entry.Haystack, word, 1, true) then ok = false break end
                local at = string.find(entry.LabelLower, word, 1, true)
                if at == 1 then score = score + 2 elseif at then score = score + 1 end
            end
            if ok then matches[#matches + 1] = { Entry = entry, Score = score } end
        end
        table.sort(matches, function(a, b)
            if a.Score ~= b.Score then return a.Score > b.Score end
            return a.Entry.Order < b.Entry.Order
        end)

        popup.Visible = true
        if #matches == 0 then
            note("Tidak ada fitur yang cocok")
            popup.Size = UDim2.fromOffset(POPUP_W, 16 + 22)
            return
        end
        note(#matches .. " fitur ditemukan")
        local shown = math.min(#matches, 40)
        for index = 1, shown do
            local entry = matches[index].Entry
            local item = make("TextButton", {
                AutoButtonColor = false,
                BackgroundColor3 = Theme.Control,
                BackgroundTransparency = 0.25,
                BorderSizePixel = 0,
                Size = UDim2.new(1, 0, 0, 50),
                Text = "",
            }, popup)
            corner(item, 10)
            stroke(item, Theme.Stroke, 1, 0.5)
            make("TextLabel", {
                BackgroundTransparency = 1,
                Position = UDim2.fromOffset(12, 7),
                Size = UDim2.new(1, -120, 0, 18),
                Text = entry.Label,
                TextColor3 = Theme.Text,
                TextSize = 13,
                Font = Enum.Font.GothamSemibold,
                TextXAlignment = Enum.TextXAlignment.Left,
                TextTruncate = Enum.TextTruncate.AtEnd,
            }, item)
            make("TextLabel", {
                BackgroundTransparency = 1,
                Position = UDim2.fromOffset(12, 26),
                Size = UDim2.new(1, -120, 0, 16),
                Text = entry.Page.Name .. ", " .. entry.Section,
                TextColor3 = Theme.Muted,
                TextSize = 10,
                Font = Enum.Font.Gotham,
                TextXAlignment = Enum.TextXAlignment.Left,
                TextTruncate = Enum.TextTruncate.AtEnd,
            }, item)
            local chip = make("TextLabel", {
                AnchorPoint = Vector2.new(1, 0.5),
                Position = UDim2.new(1, -30, 0.5, 0),
                Size = UDim2.fromOffset(64, 22),
                BackgroundColor3 = Color3.fromRGB(10, 10, 12),
                BackgroundTransparency = 0.2,
                Text = TYPE_CHIP[entry.Type] or entry.Type,
                TextColor3 = Theme.Muted,
                TextSize = 10,
                Font = Enum.Font.GothamMedium,
            }, item)
            corner(chip, 99)
            addIcon(item, "chevron-right", 16, Theme.Muted, UDim2.new(1, -16, 0.5, 0), Vector2.new(0.5, 0.5))
            item.MouseEnter:Connect(function() tween(item, { BackgroundColor3 = Theme.Hover }, 0.1) end)
            item.MouseLeave:Connect(function() tween(item, { BackgroundColor3 = Theme.Control }, 0.1) end)
            item.MouseButton1Click:Connect(function() goToFeature(entry) end)
        end
        popup.Size = UDim2.fromOffset(POPUP_W, math.min(16 + 22 + shown * 56, 290))
    end

    bindGlobal(SearchInput:GetPropertyChangedSignal("Text"), render)
    bindGlobal(SearchInput.Focused, render)
end

local navButtons = {}
local NAV_ON_TEXT = Theme.LedBright
local NAV_OFF_TEXT = Theme.Muted
local NAV_BG_OFF = Color3.fromRGB(10, 10, 12)
local NAV_BG_ON = Color3.fromRGB(42, 42, 47)

local function focusFeature(key)
    task.spawn(function()
        task.wait(0.08)
        local opener = SectionOpeners[key]
        if opener then
            opener(true)
            task.wait(0.12)
        end
        local row = RowRegistry[key]
        if not row or not row.Parent then return end
        local column = row:FindFirstAncestorOfClass("ScrollingFrame")
        if column then
            local scale = math.max(UIScale.Scale, 0.01)
            local y = (row.AbsolutePosition.Y - column.AbsolutePosition.Y) / scale + column.CanvasPosition.Y - 70
            column.CanvasPosition = Vector2.new(0, math.max(0, y))
        end
        row.BackgroundColor3 = Color3.new(1, 1, 1)
        row.BackgroundTransparency = 0.78
        tween(row, { BackgroundTransparency = 1 }, 1.6)
    end)
end

showPage = function(pageData, focusKey)
    SearchInput.Text = ""
    PageTitle.Text = pageData.Name
    PageSubtitle.Text = pageData.Subtitle or ""
    for _, child in ipairs(PageTitleIcon:GetChildren()) do child:Destroy() end
    addIcon(PageTitleIcon, pageData.Icon, 28, Theme.Text, UDim2.fromScale(0.5, 0.5), Vector2.new(0.5, 0.5))

    for name, button in pairs(navButtons) do
        local selected = name == pageData.Name
        button.BackgroundColor3 = selected and NAV_BG_ON or NAV_BG_OFF
        local navStroke = button:FindFirstChild("NavStroke")
        if navStroke then
            navStroke.Color = selected and Theme.Text or Color3.fromRGB(105, 105, 115)
            navStroke.Transparency = selected and 0.05 or 0.2
        end
        local marker = button:FindFirstChild("ActiveMarker")
        if marker then marker.Visible = selected end
        local label = button:FindFirstChild("NavLabel")
        if label then label.TextColor3 = selected and NAV_ON_TEXT or NAV_OFF_TEXT end
        setIconColor(button:FindFirstChild("Icon"), selected and NAV_ON_TEXT or NAV_OFF_TEXT)
    end

    clearColumns()
    if pageData.FullWidth then
        LeftColumn.Size = UDim2.new(1, 0, 1, 0)
        RightColumn.Visible = false
    else
        LeftColumn.Size = UDim2.new(0.5, -6, 1, 0)
        RightColumn.Size = UDim2.new(0.5, -6, 1, 0)
        RightColumn.Visible = true
    end
    if pageData.Build then
        pageData.Build()
    elseif pageData.Spec then
        buildFromSpec(pageData.Name, pageData.Spec)
    end
    LeftColumn.CanvasPosition = Vector2.zero
    RightColumn.CanvasPosition = Vector2.zero
    if focusKey then focusFeature(focusKey) end
end

local function buildNav()
for index, pageData in ipairs(PageData) do
    local button = make("TextButton", {
        Name = "Nav_" .. pageData.Name,
        AutoButtonColor = false,
        BackgroundColor3 = NAV_BG_OFF,
        BackgroundTransparency = 0,
        BorderSizePixel = 0,
        Size = UDim2.new(1, 0, 0, 46),
        Text = "",
        LayoutOrder = index,
    }, NavScroll)
    corner(button, 9)
    local navStroke = stroke(button, Color3.fromRGB(105, 105, 115), 1.2, 0.2)
    navStroke.Name = "NavStroke"
    local marker = make("Frame", {
        Name = "ActiveMarker",
        BackgroundColor3 = Theme.Text,
        BorderSizePixel = 0,
        Position = UDim2.new(0, 0, 0.24, 0),
        Size = UDim2.new(0, 3, 0.52, 0),
        Visible = false,
    }, button)
    corner(marker, 4)
    addIcon(button, pageData.Icon, 18, NAV_OFF_TEXT, UDim2.fromOffset(14, 11))
    make("TextLabel", {
        Name = "NavLabel",
        BackgroundTransparency = 1,
        Position = UDim2.fromOffset(43, 0),
        Size = UDim2.new(1, -49, 1, 0),
        Text = pageData.Name,
        TextColor3 = NAV_OFF_TEXT,
        TextSize = 14,
        Font = Enum.Font.GothamSemibold,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, button)
    button.MouseButton1Click:Connect(function() showPage(pageData) end)
    navButtons[pageData.Name] = button
end
end

local ResizeGrip = make("TextButton", {
    Name = "ResizeGrip",
    AutoButtonColor = false,
    BackgroundTransparency = 1,
    AnchorPoint = Vector2.new(1, 1),
    Position = UDim2.new(1, -5, 1, -5),
    Size = UDim2.fromOffset(18, 18),
    Text = "",
    ZIndex = 20,
}, Main)
for _, dot in ipairs({ {14, 14}, {8, 14}, {14, 8}, {2, 14}, {8, 8}, {14, 2} }) do
    local d = make("Frame", {
        BackgroundColor3 = Theme.Text,
        BackgroundTransparency = 0.25,
        BorderSizePixel = 0,
        Position = UDim2.fromOffset(dot[1], dot[2]),
        Size = UDim2.fromOffset(3, 3),
        ZIndex = 21,
    }, ResizeGrip)
    corner(d, 99)
end

local resizing = false
local resizeStart, sizeStart
ResizeGrip.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        resizing = true
        resizeStart = input.Position
        sizeStart = Vector2.new(Main.Size.X.Offset, Main.Size.Y.Offset)
    end
end)
bindGlobal(UserInputService.InputChanged, function(input)
    if resizing and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
        local delta = input.Position - resizeStart
        local logicalDelta = delta / math.max(UIScale.Scale, 0.01)
        local newWidth = math.clamp(sizeStart.X + logicalDelta.X, 700, 1200)
        local newHeight = math.clamp(sizeStart.Y + logicalDelta.Y, 420, 800)
        Main.Size = UDim2.fromOffset(newWidth, newHeight)
    end
end)
bindGlobal(UserInputService.InputEnded, function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        resizing = false
    end
end)

local dragging = false
local dragStart, positionStart
Header.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        dragging = true
        dragStart = input.Position
        positionStart = Main.Position
    end
end)
bindGlobal(UserInputService.InputChanged, function(input)
    if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
        local delta = input.Position - dragStart
        Main.Position = UDim2.new(
            positionStart.X.Scale, positionStart.X.Offset + delta.X,
            positionStart.Y.Scale, positionStart.Y.Offset + delta.Y
        )
    end
end)
bindGlobal(UserInputService.InputEnded, function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        dragging = false
    end
end)

local FLOAT_SIZE = 48
local FLOAT_MARGIN = 8

local function clampFloatPosition(x, y)
    local screen = getScreenSize()
    local half = FLOAT_SIZE / 2
    return
        math.clamp(x, half + FLOAT_MARGIN, math.max(half + FLOAT_MARGIN, screen.X - half - FLOAT_MARGIN)),
        math.clamp(y, half + FLOAT_MARGIN, math.max(half + FLOAT_MARGIN, screen.Y - half - FLOAT_MARGIN))
end

local startX, startY = clampFloatPosition(FLOAT_SIZE / 2 + 14, getScreenSize().Y / 2)
local FloatButton = make("TextButton", {
    Name = "FloatingRestoreButton",
    AutoButtonColor = false,
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromOffset(startX, startY),
    Size = UDim2.fromOffset(FLOAT_SIZE, FLOAT_SIZE),
    BackgroundColor3 = Color3.fromRGB(12, 12, 14),
    Text = "",
    Visible = false,
    ZIndex = 50,
}, ScreenGui)
corner(FloatButton, 13)
local floatStroke = stroke(FloatButton, Color3.fromRGB(235, 235, 240), 1.2, 0.1)
local FloatLogo = make("ImageLabel", {
    Name = "Logo",
    BackgroundTransparency = 1,
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromScale(0.5, 0.5),
    Size = UDim2.fromOffset(34, 34),
    Image = ASSETS.FloatLogoId,
    ScaleType = Enum.ScaleType.Fit,
    ZIndex = FloatButton.ZIndex + 1,
}, FloatButton)
local FloatLetter = make("TextLabel", {
    Name = "LogoFallback",
    BackgroundTransparency = 1,
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromScale(0.5, 0.5),
    Size = UDim2.fromOffset(34, 34),
    Text = "NX",
    TextColor3 = Theme.Text,
    TextSize = 19,
    Font = Enum.Font.GothamBlack,
    Visible = false,
    ZIndex = FloatButton.ZIndex + 1,
}, FloatButton)

local floatLogoChecked = false
local function verifyFloatLogo()
    if floatLogoChecked then return end
    floatLogoChecked = true
    task.spawn(function()
        local number = string.match(tostring(ASSETS.FloatLogoId), "%d+")
        local sources = { ASSETS.FloatLogoId }
        if number then
            sources[#sources + 1] = "rbxthumb://type=Asset&id=" .. number .. "&w=420&h=420"
        end
        for _, src in ipairs(sources) do
            if not FloatLogo.Parent then return end
            FloatLogo.Image = src
            local waited = 0
            while waited < 4 and not FloatLogo.IsLoaded do
                task.wait(0.1)
                waited = waited + 0.1
            end
            if FloatLogo.IsLoaded then
                FloatLogo.Visible = true
                FloatLetter.Visible = false
                return
            end
        end
        if FloatLogo.Parent then
            FloatLogo.Visible = false
            FloatLetter.Visible = true
        end
    end)
end

local floatDrag = { active = false, moved = false, input = nil, startInput = nil, startPos = nil }

local fullSize = Main.Size
local animating = false

local function minimizeToFloat()
    if animating or not Main.Visible then return end
    animating = true
    closeAllDropdowns()
    fullSize = Main.Size
    local base = targetScale()
    tween(UIScale, { Scale = base * 0.88 }, 0.14)
    task.delay(0.15, function()
        Main.Visible = false
        UIScale.Scale = base
        local x, y = clampFloatPosition(FloatButton.Position.X.Offset, FloatButton.Position.Y.Offset)
        FloatButton.Position = UDim2.fromOffset(x, y)
        FloatButton.Size = UDim2.fromOffset(FLOAT_SIZE * 0.7, FLOAT_SIZE * 0.7)
        FloatButton.Visible = true
        verifyFloatLogo()
        tween(FloatButton, { Size = UDim2.fromOffset(FLOAT_SIZE, FLOAT_SIZE) }, 0.18)
        animating = false
    end)
end

local function restoreFromFloat()
    if animating or Main.Visible then return end
    animating = true
    local base = targetScale()
    Main.Size = fullSize
    UIScale.Scale = base * 0.88
    Main.Visible = true
    FloatButton.Visible = false
    tween(UIScale, { Scale = base }, 0.18)
    task.delay(0.2, function() animating = false end)
end

FloatButton.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        floatDrag.active = true
        floatDrag.moved = false
        floatDrag.input = input
        floatDrag.startInput = Vector2.new(input.Position.X, input.Position.Y)
        floatDrag.startPos = Vector2.new(FloatButton.Position.X.Offset, FloatButton.Position.Y.Offset)
        tween(floatStroke, { Transparency = 0 }, 0.1)
    end
end)
bindGlobal(UserInputService.InputChanged, function(input)
    if not floatDrag.active or not floatDrag.input then return end
    local tracking = input == floatDrag.input
        or (input.UserInputType == Enum.UserInputType.MouseMovement
            and floatDrag.input.UserInputType == Enum.UserInputType.MouseButton1)
    if not tracking then return end
    local delta = Vector2.new(input.Position.X, input.Position.Y) - floatDrag.startInput
    if not floatDrag.moved and delta.Magnitude > 8 then floatDrag.moved = true end
    if floatDrag.moved then
        local x, y = clampFloatPosition(floatDrag.startPos.X + delta.X, floatDrag.startPos.Y + delta.Y)
        FloatButton.Position = UDim2.fromOffset(x, y)
    end
end)
bindGlobal(UserInputService.InputEnded, function(input)
    if not floatDrag.active or not floatDrag.input then return end
    local released = input == floatDrag.input
        or (input.UserInputType == Enum.UserInputType.MouseButton1
            and floatDrag.input.UserInputType == Enum.UserInputType.MouseButton1)
    if released then
        floatDrag.active = false
        tween(floatStroke, { Transparency = 0.1 }, 0.1)
        if not floatDrag.moved then restoreFromFloat() end
    end
end)

Minimize.MouseButton1Click:Connect(minimizeToFloat)

local function destroyUI()
    pcall(function() if UI.disableAll then UI.disableAll() end end)
    disconnectList(pageConns)
    disconnectList(uiConns)
    pcall(function() ScreenGui:Destroy() end)
end
local ConfirmOverlay = make("TextButton", {
    Name = "ConfirmOverlay",
    AutoButtonColor = false,
    Text = "",
    BackgroundColor3 = Color3.fromRGB(0, 0, 0),
    BackgroundTransparency = 0.4,
    BorderSizePixel = 0,
    Size = UDim2.fromScale(1, 1),
    Visible = false,
    ZIndex = 100,
}, Main)
corner(ConfirmOverlay, 18)

local ConfirmCard = make("Frame", {
    Name = "Card",
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromScale(0.5, 0.5),
    Size = UDim2.fromOffset(320, 156),
    BackgroundColor3 = Color3.fromRGB(12, 12, 15),
    BorderSizePixel = 0,
    ZIndex = 101,
}, ConfirmOverlay)
corner(ConfirmCard, 14)
stroke(ConfirmCard, Color3.fromRGB(200, 200, 208), 1.5, 0.2)
local ConfirmScale = make("UIScale", { Scale = 1 }, ConfirmCard)

local ConfirmTitle = make("TextLabel", {
    BackgroundTransparency = 1,
    Position = UDim2.fromOffset(20, 18),
    Size = UDim2.new(1, -40, 0, 24),
    Text = "Close NexXhub?",
    TextColor3 = Theme.Text,
    TextSize = 17,
    Font = Enum.Font.GothamBold,
    TextXAlignment = Enum.TextXAlignment.Left,
    ZIndex = 102,
}, ConfirmCard)
local ConfirmBody = make("TextLabel", {
    BackgroundTransparency = 1,
    Position = UDim2.fromOffset(20, 46),
    Size = UDim2.new(1, -40, 0, 40),
    Text = "Are you sure you want to close this UI?",
    TextColor3 = Theme.Muted,
    TextSize = 13,
    Font = Enum.Font.Gotham,
    TextWrapped = true,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextYAlignment = Enum.TextYAlignment.Top,
    ZIndex = 102,
}, ConfirmCard)

local function confirmButton(text, xOffset, bg, fg)
    local b = make("TextButton", {
        AutoButtonColor = false,
        BackgroundColor3 = bg,
        Position = UDim2.new(0, xOffset, 1, -52),
        Size = UDim2.fromOffset(134, 36),
        Text = text,
        TextColor3 = fg,
        TextSize = 13,
        Font = Enum.Font.GothamBold,
        ZIndex = 102,
    }, ConfirmCard)
    corner(b, 9)
    return b
end
local CancelBtn = confirmButton("Cancel", 20, Color3.fromRGB(44, 44, 50), Theme.Text)
local YesBtn = confirmButton("Yes, Close", 166, Color3.fromRGB(240, 240, 245), Color3.fromRGB(10, 10, 12))
stroke(CancelBtn, Color3.fromRGB(150, 150, 160), 1, 0.3)

CancelBtn.MouseEnter:Connect(function() tween(CancelBtn, { BackgroundColor3 = Color3.fromRGB(66, 66, 74) }, 0.1) end)
CancelBtn.MouseLeave:Connect(function() tween(CancelBtn, { BackgroundColor3 = Color3.fromRGB(44, 44, 50) }, 0.1) end)
YesBtn.MouseEnter:Connect(function() tween(YesBtn, { BackgroundColor3 = Color3.fromRGB(255, 255, 255) }, 0.1) end)
YesBtn.MouseLeave:Connect(function() tween(YesBtn, { BackgroundColor3 = Color3.fromRGB(240, 240, 245) }, 0.1) end)

local function showConfirm(state)
    if state then
        closeAllDropdowns()
        ConfirmScale.Scale = 0.9
        ConfirmOverlay.Visible = true
        tween(ConfirmScale, { Scale = 1 }, 0.16)
    else
        ConfirmOverlay.Visible = false
    end
end

local confirmYes, confirmNo
ShowConfirm = function(title, message, onYes, onNo, yesText)
    ConfirmTitle.Text = title or "Confirm"
    ConfirmBody.Text = message or ""
    YesBtn.Text = yesText or "Yes"
    confirmYes, confirmNo = onYes, onNo
    showConfirm(true)
end

Close.MouseButton1Click:Connect(function()
    ShowConfirm("Close NexXhub?", "Are you sure you want to close this UI?", destroyUI, nil, "Yes, Close")
end)
CancelBtn.MouseButton1Click:Connect(function()
    showConfirm(false)
    local f = confirmNo
    confirmYes, confirmNo = nil, nil
    if f then task.spawn(pcall, f) end
end)
YesBtn.MouseButton1Click:Connect(function()
    showConfirm(false)
    local f = confirmYes
    confirmYes, confirmNo = nil, nil
    if f then task.spawn(pcall, f) end
end)


local function iconFor(title)
    local t = string.lower(title)
    local map = {
        { "skill", "zap" }, { "parry", "shield" }, { "twist", "sparkles" }, { "spear", "crosshair" },
        { "util", "wrench" }, { "esp", "eye" }, { "world", "globe" }, { "avatar", "user" },
        { "save", "save" }, { "config", "settings" }, { "auto", "settings" }, { "player", "users" },
        { "general", "info" }, { "interface", "sparkles" }, { "camera", "eye" },
    }
    for _, m in ipairs(map) do
        if string.find(t, m[1], 1, true) then return m[2] end
    end
    return "sparkles"
end

local function titleCase(s)
    s = string.lower(s)
    return (string.gsub(s, "(%a)([%w_']*)", function(a, b) return string.upper(a) .. b end))
end

Z.Tab = function(name, icon, subtitle)
    local p = { Name = name, Icon = icon, Subtitle = subtitle or "", Sections = {} }
    PageData[#PageData + 1] = p
    return p
end

Z.Section = function(page, title, open)
    local s = { Title = titleCase(title), Icon = iconFor(title), Open = true, Items = {} }
    page.Sections[#page.Sections + 1] = s
    return s
end

local function addItem(sec, item)
    sec.Items[#sec.Items + 1] = item
    return item
end

local function idOf(name)
    return (string.lower((string.gsub(name, "%s+", "_"))))
end

local function warnErr(name, err)
    warn("NexXhub: " .. tostring(name) .. " - " .. tostring(err))
end

local function makeToggleEntry(key, name, state0, apply)
    local state = state0 == true
    Values[key] = state
    local entry = { name = name }
    entry.getState = function() return state end
    entry.setState = function(v, silent)
        state = v == true
        Values[key] = state
        local live = Live[key]
        if live then pcall(live, state) end
        apply(state)
        if not silent then ShowToast(name, state and "Enabled" or "Disabled") end
    end
    return entry
end

Z.Toggle = function(sec, name, default, callback, uniq)
    local id = idOf(name)
    local key = "t:" .. (uniq or id)
    local entry = makeToggleEntry(key, name, default, function(v)
        if callback then
            local ok, err = pcall(callback, v)
            if not ok then warnErr(name, err) end
        end
    end)
    Callbacks[key] = function(v) entry.setState(v, false) end
    ToggleRegistry[id] = entry
    addItem(sec, { Type = "toggle", Label = name, Default = entry.getState(), Key = key })
    return entry
end

Z.Slider = function(sec, name, minVal, maxVal, defaultVal, suffix, callback, precision, uniq)
    local id = idOf(name)
    local key = "s:" .. (uniq or id)
    local mult = 10 ^ (precision or 0)
    local current = math.clamp(defaultVal or minVal, minVal, maxVal)
    Values[key] = current
    local function setValue(v)
        v = math.clamp(math.floor(v * mult + 0.5) / mult, minVal, maxVal)
        current = v
        Values[key] = v
        local live = Live[key]
        if live then pcall(live, v) end
        if callback then
            local ok, err = pcall(callback, v)
            if not ok then warnErr(name, err) end
        end
    end
    Callbacks[key] = function(v) setValue(v) end
    SliderRegistry[id] = {
        name = name, default = defaultVal,
        getValue = function() return current end,
        setValue = setValue,
    }
    addItem(sec, { Type = "slider", Label = name, Min = minVal, Max = maxVal, Default = current, Suffix = suffix or "", Key = key, Precision = precision })
end

Z.Button = function(sec, name, callback, silent)
    addItem(sec, {
        Type = "button", Label = name,
        Run = function()
            if callback then
                local ok, err = pcall(callback)
                if not ok then ShowToast(name, "Error: " .. tostring(err)) return end
            end
            if not silent then ShowToast(name, "Done") end
        end,
    })
end

Z.Input = function(sec, label, placeholder, onChange, key)
    key = key or ("i:" .. sec.Title .. ":" .. label)
    if Values[key] == nil then Values[key] = "" end
    Callbacks[key] = function(v) if onChange then onChange(v) end end
    addItem(sec, { Type = "input", Label = label, Placeholder = placeholder, Key = key })
    return key
end

Z.Stat = function(sec, label, getFn)
    addItem(sec, { Type = "stat", Label = label, Get = getFn })
end

Z.Raw = function(sec, item)
    return addItem(sec, item)
end

Z.Dropdown = function(sec, label, options, default, onChange, key)
    key = key or ("d:" .. sec.Title .. ":" .. label)
    if Values[key] == nil and default ~= nil then Values[key] = default end
    Callbacks[key] = function(v) if onChange then onChange(v) end end
    addItem(sec, { Type = "dropdown", Label = label, Options = options, Default = default, Key = key })
    return key
end

Z.Get = function(key) return Values[key] end
Z.Set = function(key, v)
    Values[key] = v
    local live = Live[key]
    if live then pcall(live, v) end
end
Z.OnChange = function(key, fn) Callbacks[key] = fn end
Z.Fire = function(key, v) invokeCallback(key, v) end

Z.Multi = function(sec, titleText, items, settings, onChange, idPrefix, exclusive, noRegister)
    idPrefix = idPrefix or "dd"
    local function apply(k, value)
        value = value == true
        if exclusive then
            if not value then return end
            for _, it in ipairs(items) do settings[it[1]] = false end
            settings[k] = true
        else
            settings[k] = value
        end
        if onChange then
            local ok, err = pcall(onChange, k, settings[k])
            if not ok then warnErr(titleText, err) end
        end
    end

    if exclusive then
        local key = "x:" .. idPrefix .. ":" .. titleText
        local function selectedLabel()
            for _, it in ipairs(items) do
                if settings[it[1]] == true then return it[2] end
            end
            return items[1] and items[1][2] or "Select"
        end
        Values[key] = selectedLabel()
        Callbacks[key] = function(v)
            for _, it in ipairs(items) do
                if it[2] == v then apply(it[1], true) break end
            end
        end
        addItem(sec, {
            Type = "dropdown", Label = titleText, Key = key,
            Options = function()
                local t = {}
                for _, it in ipairs(items) do t[#t + 1] = it[2] end
                return t
            end,
            Default = Values[key],
        })
        if not noRegister then
            for _, it in ipairs(items) do
                local k, lbl = it[1], it[2]
                ToggleRegistry[idPrefix .. "_" .. string.lower(k)] = {
                    name = titleText .. " - " .. lbl,
                    getState = function() return settings[k] == true end,
                    setState = function(v)
                        if v ~= true then return end
                        apply(k, true)
                        Values[key] = lbl
                        local live = Live[key]
                        if live then pcall(live, lbl) end
                    end,
                }
            end
        end
    else
        addItem(sec, { Type = "label", Label = titleText })
        for _, it in ipairs(items) do
            local k = it[1]
            local key = "m:" .. idPrefix .. "_" .. string.lower(k)
            Values[key] = settings[k] == true
            Callbacks[key] = function(v)
                Values[key] = v == true
                apply(k, v)
            end
            if not noRegister then
                ToggleRegistry[idPrefix .. "_" .. string.lower(k)] = {
                    name = titleText .. " - " .. it[2],
                    getState = function() return settings[k] == true end,
                    setState = function(v)
                        apply(k, v)
                        Values[key] = settings[k] == true
                        local live = Live[key]
                        if live then pcall(live, Values[key]) end
                    end,
                }
            end
            addItem(sec, { Type = "toggle", Label = it[2], Default = Values[key], Key = key })
        end
    end
end

local function itemWeight(item)
    local t = item.Type
    if t == "dashboard" then return 410 end
    if t == "slider" then return 60 elseif t == "dropdown" then return 44
    elseif t == "button" then return 42 elseif t == "input" then return 44
    elseif t == "label" then return 26 elseif t == "stat" then return 36 end
    return 40
end

Z.Finish = function()
    for _, page in ipairs(PageData) do
        local cols, heights = { {}, {} }, { 0, 0 }
        for _, sec in ipairs(page.Sections) do
            local w = 46
            for _, it in ipairs(sec.Items) do w = w + itemWeight(it) end
            local c = heights[1] <= heights[2] and 1 or 2
            cols[c][#cols[c] + 1] = sec
            heights[c] = heights[c] + w + 12
        end
        page.Spec = cols
    end
    buildSearchIndex()
    Callbacks["Info / UI Scale"] = function()
        tween(UIScale, { Scale = targetScale() }, 0.1)
    end
    buildNav()
    setupSearch()
    showPage(PageData[1])
end

end
BuildUI()

local ToastHolder = Instance.new("Frame")
ToastHolder.Parent = ScreenGui
ToastHolder.BackgroundTransparency = 1
ToastHolder.AnchorPoint = Vector2.new(1, 1)
ToastHolder.Position = UDim2.new(1, -10, 1, -10)
ToastHolder.Size = UDim2.new(0, 220, 1, -20)
ToastHolder.ZIndex = 200

local ToastLayout = Instance.new("UIListLayout")
ToastLayout.Parent = ToastHolder
ToastLayout.SortOrder = Enum.SortOrder.LayoutOrder
ToastLayout.VerticalAlignment = Enum.VerticalAlignment.Bottom
ToastLayout.Padding = UDim.new(0, 5)

local toastCounter = 0
local activeToasts = {}
local MAX_TOASTS = 4

local function dismissToast(slot)
    if not slot or not slot.Parent then return end
    for i, v in ipairs(activeToasts) do
        if v == slot then
            table.remove(activeToasts, i)
            break
        end
    end
    local toast = slot:FindFirstChild("Toast")
    if toast then
        TweenService:Create(toast, TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
            Position = UDim2.new(1, 20, 0, 0)
        }):Play()
    end
    task.delay(0.22, function()
        if slot and slot.Parent then slot:Destroy() end
    end)
end

function ShowToast(title, message)
    while #activeToasts >= MAX_TOASTS do
        local oldest = table.remove(activeToasts, 1)
        if oldest and oldest.Parent then oldest:Destroy() end
    end

    toastCounter = toastCounter + 1

    local Slot = Instance.new("Frame")
    Slot.Name = "Slot"
    Slot.Parent = ToastHolder
    Slot.BackgroundTransparency = 1
    Slot.Size = UDim2.new(1, 0, 0, 40)
    Slot.LayoutOrder = toastCounter
    Slot.ZIndex = 200

    local Toast = Instance.new("Frame")
    Toast.Name = "Toast"
    Toast.Parent = Slot
    Toast.BackgroundColor3 = C.Panel
    Toast.Position = UDim2.new(1, 240, 0, 0)
    Toast.Size = UDim2.new(1, 0, 1, 0)
    Toast.BorderSizePixel = 0
    Toast.ZIndex = 201
    corner(Toast, RADIUS)

    local TStroke = Instance.new("UIStroke", Toast)
    TStroke.Color = C.Line
    TStroke.Thickness = 1

    local TLogoBox = Instance.new("Frame")
    TLogoBox.Parent = Toast
    TLogoBox.BackgroundColor3 = C.Card
    TLogoBox.Position = UDim2.new(0, 7, 0.5, -12)
    TLogoBox.Size = UDim2.new(0, 24, 0, 24)
    TLogoBox.BorderSizePixel = 0
    TLogoBox.ZIndex = 202
    corner(TLogoBox, 2)

    local TLogo = Instance.new("ImageLabel")
    TLogo.Parent = TLogoBox
    TLogo.BackgroundTransparency = 1
    TLogo.Size = UDim2.new(1, -4, 1, -4)
    TLogo.Position = UDim2.new(0, 2, 0, 2)
    TLogo.Image = LOGO_ID
    TLogo.ZIndex = 203
    corner(TLogo, 2)

    local TTitle = Instance.new("TextLabel")
    TTitle.Parent = Toast
    TTitle.BackgroundTransparency = 1
    TTitle.Position = UDim2.new(0, 38, 0, 5)
    TTitle.Size = UDim2.new(1, -44, 0, 14)
    TTitle.Font = Enum.Font.GothamBold
    TTitle.Text = title
    TTitle.TextColor3 = C.Text
    TTitle.TextSize = 11
    TTitle.TextXAlignment = Enum.TextXAlignment.Left
    TTitle.TextTruncate = Enum.TextTruncate.AtEnd
    TTitle.ZIndex = 202

    local TMsg = Instance.new("TextLabel")
    TMsg.Parent = Toast
    TMsg.BackgroundTransparency = 1
    TMsg.Position = UDim2.new(0, 38, 0, 20)
    TMsg.Size = UDim2.new(1, -44, 0, 14)
    TMsg.Font = Enum.Font.Gotham
    TMsg.Text = message
    TMsg.TextColor3 = C.TextDim
    TMsg.TextSize = 9
    TMsg.TextXAlignment = Enum.TextXAlignment.Left
    TMsg.TextTruncate = Enum.TextTruncate.AtEnd
    TMsg.ZIndex = 202

    table.insert(activeToasts, Slot)

    TweenService:Create(Toast, TweenInfo.new(0.28, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
        Position = UDim2.new(0, 0, 0, 0)
    }):Play()

    task.delay(2.5, function()
        dismissToast(Slot)
    end)
end


end


-- ============================================================
-- NEXXHUB UI ADAPTER
-- Semua fitur NexXhub memanggil API lama (CreateSection/CreateToggle/...)
-- dan di sini disambungkan ke komponen UI NexXhub.
-- ============================================================
UI.gui = ScreenGui
UI.toast = function(message)
    pcall(ShowToast, "NexXhub", tostring(message))
end
local StreamerHidden = false
UI.setStreamer = function(on) StreamerHidden = on and true or false end


local BodyInfo = setmetatable({}, { __mode = "k" })
local CardList = {}
-- NexXhub: Roblox hanya merender sekitar 31 Highlight sekaligus, sisanya tidak tampil.
-- ESP objek memakai gabungan: objek TERDEKAT (maks HL_BUDGET) pakai Highlight berbentuk asli,
-- sisanya otomatis pakai SelectionBox (kotak) supaya semua objek tetap kelihatan.
-- Objeknya meniru properti Highlight supaya kode ESP lain tidak perlu diubah.
do
    local HL_BUDGET = 20
    local live = setmetatable({}, { __mode = "k" })
    UI.newBoxHL = function()
        local hl = Instance.new("Highlight")
        hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
        hl.Enabled = false
        local boxes = {}
        local st = { Enabled = true, mode = "box", adornee = nil, parent = nil }
        local function clearBoxes()
            for _, box in ipairs(boxes) do pcall(function() box:Destroy() end) end
            table.clear(boxes)
        end
        local function makeBox(part)
            local sb = Instance.new("SelectionBox")
            sb.LineThickness = 0.03
            sb.SurfaceTransparency = 0.7
            sb.Transparency = 0
            sb.Adornee = part
            sb.Parent = st.parent
            sb.Visible = st.Enabled and st.mode ~= "hl"
            table.insert(boxes, sb)
            return sb
        end
        local function refresh()
            local useHl = st.Enabled and st.mode == "hl"
            hl.Enabled = useHl
            for _, sb in ipairs(boxes) do sb.Visible = st.Enabled and not useHl end
        end
        st.refresh = refresh
        local proxy = {}
        live[proxy] = st
        local setters = {
            FillColor = function(v)
                hl.FillColor = v
                for _, sb in ipairs(boxes) do sb.SurfaceColor3 = v end
            end,
            OutlineColor = function(v)
                hl.OutlineColor = v
                for _, sb in ipairs(boxes) do sb.Color3 = v end
            end,
            FillTransparency = function(v)
                hl.FillTransparency = v
                for _, sb in ipairs(boxes) do sb.SurfaceTransparency = v end
            end,
            OutlineTransparency = function(v)
                hl.OutlineTransparency = v
                for _, sb in ipairs(boxes) do sb.Transparency = v end
            end,
            Adornee = function(v)
                st.adornee = v
                hl.Adornee = v
                clearBoxes()
                if v then
                    if v:IsA("BasePart") then
                        makeBox(v)
                    elseif v:IsA("Model") then
                        for _, part in ipairs(v:GetDescendants()) do
                            if part:IsA("BasePart") then makeBox(part) end
                        end
                        if #boxes == 0 and v.PrimaryPart then makeBox(v.PrimaryPart) end
                    end
                end
                refresh()
            end,
            Parent = function(v)
                st.parent = v
                hl.Parent = v
                for _, sb in ipairs(boxes) do sb.Parent = v end
            end,
            Name = function(v)
                hl.Name = v
                for _, sb in ipairs(boxes) do sb.Name = v end
            end,
            Enabled = function(v)
                st.Enabled = v and true or false
                refresh()
            end,
        }
        return setmetatable(proxy, {
            __index = function(_, key)
                if key == "Destroy" then
                    return function()
                        live[proxy] = nil
                        pcall(function() hl:Destroy() end)
                        clearBoxes()
                    end
                end
                if key == "Enabled" then return st.Enabled end
                if key == "Parent" then return st.parent end
                if key == "Adornee" then return st.adornee end
                if key == "FillTransparency" then return hl.FillTransparency end
                if key == "FillColor" then return hl.FillColor end
                return nil
            end,
            __newindex = function(_, key, value)
                local set = setters[key]
                if set then set(value) end
            end,
        })
    end

    task.spawn(function()
        while task.wait(0.4) do
            if not (UI.gui and UI.gui.Parent) then break end
            local cam = workspace.CurrentCamera
            if cam then
                local origin = cam.CFrame.Position
                local list = {}
                for _, st in pairs(live) do
                    local a = st.adornee
                    if st.Enabled and a and a.Parent then
                        local pos
                        if a:IsA("Model") then
                            local ok, cf = pcall(a.GetPivot, a)
                            if ok then pos = cf.Position end
                        elseif a:IsA("BasePart") then
                            pos = a.Position
                        end
                        if pos then list[#list + 1] = { st, (pos - origin).Magnitude } end
                    end
                end
                table.sort(list, function(x, y) return x[2] < y[2] end)
                for i, e in ipairs(list) do
                    local mode = i <= HL_BUDGET and "hl" or "box"
                    if e[1].mode ~= mode then
                        e[1].mode = mode
                        e[1].refresh()
                    end
                end
            end
        end
    end)
end


-- ============================================================
-- PLACE: penempatan section lama ke tab baru
-- ============================================================
local function P(tab, card, list)
    local t = {}
    for _, n in ipairs(list) do t[n] = { tab, card } end
    return t
end
local PLACE = {}
local function addPlace(t) for k, v in pairs(t) do PLACE[k] = v end end

addPlace(P("Main", "MOVEMENT", { "MOONWALK" }))
addPlace(P("Main", "CAMERA SETTINGS", { "FIELD OF VIEW", "CAMERA STRETCH", "CAMERA STIFFNESS" }))
addPlace(P("Main", "WEATHER & SKY", { "WEATHER & SKY", "DBD SKY" }))
addPlace(P("Main", "SKIP CUTSCENE", { "SKIP CUTSCENE" }))
addPlace(P("Main", "STREAMER MODE", { "STREAMER MODE" }))
addPlace(P("Main", "FAKE AVATAR", { "FAKE AVATAR" }))
addPlace(P("Main", "FAKE AKSESORIS 8BIT", { "Fake Aksesoris 8Bit" }))
addPlace(P("Main", "LIGHTING", { "LIGHTING" }))
addPlace(P("Main", "CONTRAST", { "CONTRAST" }))
addPlace(P("Main", "TREE & GRASS", { "TREE & GRASS" }))
addPlace(P("Main", "EMOTE WHEEL", { "EMOTE WHEEL" }))

addPlace(P("Survivor", "AUTO PARRY", { "AUTO PARRY", "PARRY RADIUS", "FACE SENSITIVITY", "ESP RANGE" }))
addPlace(P("Survivor", "TWIST OF FATE", { "TWIST OF FATE" }))
addPlace(P("Survivor", "SURVIVAL", { "GOD MODE", "ANTI FALL DAMAGE", "AUTO DODGE CROUCH", "AUTO DODGE SPEAR" }))
addPlace(P("Survivor", "AUTO SKILL CHECK", { "AUTO SKILL CHECK" }))
addPlace(P("Survivor", "AUTO SKILL CHECK TRAP", { "AUTO SKILL CHECK TRAP" }))
addPlace(P("Survivor", "ANTI SLOW VAULT", { "VAULT", "ANTI SLOW VAULT" }))
addPlace(P("Survivor", "FAKE PERKS", { "QUICK RECOVERY", "PERFECT LANDING", "ADRENALINE RUSH", "PERK COOLDOWN" }))
addPlace(P("Survivor", "FLOWSTATE", { "FLOWSTATE" }))
addPlace(P("Survivor", "FLASHLIGHT", { "SILENT FLASHLIGHT" }))
addPlace(P("Survivor", "SILENT FLASHLIGHT", { "SILENT FLASHLIGHT" }))
addPlace(P("Killer", "KILLER COMBAT", {
    "KILLER COMBAT", "COUNTER AUTO PARRY", "ANTI BLIND", "AUTO HOOK",
    "UNLOCK SKILL WHILE CARRYING", "DESTROY PALLET"
}))
addPlace(P("Killer", "KILLER ATTACK", {
    "KILLER ATTACK", "AIMLOCK ATTACK", "BREAK SPEED", "INFINITE LUNGE"
}))
addPlace(P("Survivor", "SILENT AIM TOF", { "SILENT AIM TOF" }))
addPlace(P("ESP", "PLAYER ESP", { "PLAYER ESP" }))
addPlace(P("ESP", "KILLER ESP", { "KILLER ESP" }))
addPlace(P("ESP", "OBJECT ESP", { "GENERATOR ESP" }))
addPlace(P("ESP", "OBJECT ESP", { "OBJECT ESP" }))
addPlace(P("ESP", "INFORMATION", { "KILLER CD HUD", "NEXT MAP", "NEXT KILLER", "KILLER PERKS", "SPECTATOR COUNTER" }))
addPlace(P("ESP", "INFORMATION", { "STUN INDICATOR" }))
addPlace(P("ESP", "HIT AREA", { "HIT AREA" }))
addPlace(P("Music", "MUSIC LIBRARY", { "MUSIC LIBRARY" }))
addPlace(P("Music", "CUSTOM SOUND ID", { "CUSTOM SOUND ID" }))
addPlace(P("Music", "PLAYBACK", { "PLAYBACK" }))
addPlace(P("Music", "SOUND SETTINGS", { "SOUND SETTINGS" }))
addPlace(P("Music", "MINI MUSIC PLAYER", { "MINI MUSIC PLAYER" }))

-- Tab NexXhub
UI.pages.Main = Z.Tab("Main", "home", "Movement, camera, world & avatar")
UI.pages.Survivor = Z.Tab("Survivor", "users", "Parry, aim, skill check & survival")
UI.pages.Killer = Z.Tab("Killer", "skull", "Killer combat & silent aim")
UI.pages.ESP = Z.Tab("ESP", "eye", "Player, object & info overlays")
UI.pages.Music = Z.Tab("Music", "music", "Music library & player")
UI.pages.Settings = Z.Tab("Settings", "settings", "Config, interface & info")

local MergedBodies = {}
local CtlCount = {}

local function ctlBase(parent, name)
    return (parent and parent.NexTab and (parent.NexTab .. "/" .. parent.NexCard .. "/") or "") .. name
end
local function ctlKey(parent, name)
    local base = ctlBase(parent, name)
    local k, n = base, 1
    while UI.controls[k] do n = n + 1; k = base .. "'" .. n end
    return k
end
local function uniqId(prefix, parent, name)
    local base = prefix .. ":" .. (parent and parent.NexTab or "?") .. "/" .. (parent and parent.NexCard or "?") .. "/" .. name
    CtlCount[base] = (CtlCount[base] or 0) + 1
    return CtlCount[base] > 1 and (base .. "#" .. CtlCount[base]) or base
end

local function CreateSection(tab, title, open)
    local p = PLACE[title]
    local tabName = p and p[1] or tab
    local cardName = p and p[2] or title
    if type(tabName) ~= "string" or not UI.pages[tabName] then tabName = "Main" end
    local key = tabName .. "/" .. cardName
    local sec = MergedBodies[key]
    if not sec then
        local page = UI.pages[tabName]
        sec = Z.Section(page, cardName, open)
        sec.Open = (#page.Sections == 1)
        sec.NexTab, sec.NexCard = tabName, cardName
        MergedBodies[key] = sec
    end
    return sec
end

local function safeCall(name, fn, ...)
    if not fn then return end
    local ok, err = pcall(fn, ...)
    if not ok then logQuiet("NexXhub: " .. tostring(name) .. " - " .. tostring(err)) end
end

local function CreateToggle(parent, name, defaultState, callback)
    local id = (string.lower((string.gsub(name, "%s+", "_"))))
    local old = ToggleRegistry[id]
    if old then
        local n = 1
        while ToggleRegistry[id .. "#" .. n] do n = n + 1 end
        ToggleRegistry[id .. "#" .. n] = old
    end
    local uniq = uniqId("t", parent, name)
    local entry = Z.Toggle(parent, name, defaultState, function(v) safeCall(name, callback, v) end, uniq)
    local key = "t:" .. uniq
    UI.controls[ctlKey(parent, name)] = {
        Get = function() return entry.getState() end,
        Set = function(v, fire)
            v = v and true or false
            if fire then entry.setState(v, true) else Z.Set(key, v) end
        end,
        Reset = function() entry.setState(defaultState and true or false, true) end,
    }
    return entry
end

local function CreateSlider(parent, name, minVal, maxVal, defaultVal, suffix, callback, precision)
    local uniq = uniqId("s", parent, name)
    local key = "s:" .. uniq
    Z.Slider(parent, name, minVal, maxVal, defaultVal, suffix, function(v) safeCall(name, callback, v) end, precision, uniq)
    UI.controls[ctlKey(parent, name)] = {
        Get = function() return Z.Get(key) end,
        Set = function(v, fire)
            if type(v) ~= "number" then return end
            Z.Set(key, v)
            if fire then Z.Fire(key, v) end
        end,
        Reset = function() Z.Set(key, defaultVal); Z.Fire(key, defaultVal) end,
    }
end

local function CreateButton(parent, name, callback, silent)
    Z.Button(parent, name, function() if callback then callback() end end, silent ~= false)
end

local function CreateColorPicker(parent, name, defaultColor, callback)
    local key = uniqId("c", parent, name)
    Z.Set(key, defaultColor)
    Z.OnChange(key, function(c) safeCall(name, callback, c) end)
    Z.Raw(parent, { Type = "color", Label = name, Default = defaultColor, Key = key })
    UI.controls[ctlKey(parent, name)] = {
        Get = function()
            local c = Z.Get(key) or defaultColor
            return { math.floor(c.R * 255 + 0.5), math.floor(c.G * 255 + 0.5), math.floor(c.B * 255 + 0.5) }
        end,
        Set = function(v, fire)
            if type(v) ~= "table" or #v < 3 then return end
            local c = Color3.fromRGB(v[1], v[2], v[3])
            Z.Set(key, c)
            if fire then Z.Fire(key, c) end
        end,
        Reset = function() Z.Set(key, defaultColor); Z.Fire(key, defaultColor) end,
    }
end

local function CreateTextBox(parent, name, placeholder, callback)
    local key = uniqId("i", parent, name)
    Z.Input(parent, name, placeholder or name, function(v) safeCall(name, callback, v) end, key)
    UI.controls[ctlKey(parent, name)] = {
        Get = function() return Z.Get(key) or "" end,
        Set = function(v, fire)
            v = tostring(v or "")
            Z.Set(key, v)
            if fire then Z.Fire(key, v) end
        end,
        Reset = function() Z.Set(key, "") end,
    }
end

UI.makeNote = function(parent, text)
    Z.Raw(parent, { Type = "label", Label = tostring(text) })
end

UI.makeDropdown = function(parent, name, options, default, callback, optionImageResolver, enableSearch)
    local key = uniqId("d", parent, name)
    Z.Dropdown(parent, name, options, default, function(v) safeCall(name, callback, v) end, key)
    local ctl
    ctl = {
        Holder = nil,
        Get = function() return Z.Get(key) end,
        Set = function(v, fire)
            Z.Set(key, v)
            if fire then Z.Fire(key, v) end
        end,
        Reset = function() Z.Set(key, default); Z.Fire(key, default) end,
    }
    UI.controls[ctlKey(parent, name)] = ctl
    return ctl
end
UI.makeToggle, UI.makeSlider, UI.makeButton = nil, nil, nil



--====================================================--
-- MUSIC TAB — NexXhub music library + compact player
-- NexXhub song library and player features; uses the native NexXhub interface.
--====================================================--
local MusicSongs = {
    {id = "123887033390123", title = "Kukira Masih Cinta"},
    {id = "86917170271693", title = "Faded x anh dang noi dau"},
    {id = "102964109340239", title = "Berdua Melulu"},
    {id = "139833412213420", title = "Tak Semudah Hompimpa x Kutetap Menanti"},
    {id = "128862178764436", title = "Tergila (Djemuur Remix)"},
    {id = "135709357945929", title = "Bahagia Lagi x Jangan Paksa Rindu"},
    {id = "101985596918228", title = "One"},
    {id = "78520199502339", title = "Two"},
    {id = "78253224480952", title = "Three"},
    {id = "136949217768985", title = "Four"},
    {id = "92143860315842", title = "Five"},
    {id = "96568301359656", title = "Six"},
    {id = "96053601899287", title = "Seven"},
    {id = "116537762304510", title = "Eight"},
    {id = "111775377151665", title = "Nine"},
    {id = "131317416582166", title = "Ten"},
    {id = "107569604895628", title = "Eleven"},
    {id = "80210594606101", title = "Danza Kuduro"},
    {id = "135887188304832", title = "Ada Yang Tumbang Jos Jis"},
    {id = "105372329671874", title = "Million Stars Asoy"},
    {id = "79296696808534", title = "My Lope Lope (Speed Up)"},
    {id = "70578919220987", title = "My Lope Lope (Andri Poter)"},
    {id = "89338419772018", title = "Habibi Ishqi"},
    {id = "93652038633690", title = "Santai Dulu"},
    {id = "124582101215124", title = "DJ Akimilaku Im Back"},
    {id = "121304834713825", title = "Dangdut Week Sebelas"},
    {id = "102944382854479", title = "Lagu Misterius"},
    {id = "126810420971446", title = "Anak Kota"},
    {id = "94299109467073", title = "Cinderella Jedag Jedug"},
    {id = "83463789936127", title = "Lagu Jawa (Kowe Siji)"},
    {id = "771523191444498", title = "Cintaku Ini Istimewa"},
    {id = "86422417888834", title = "Kini Tinggal Kenangan"},
    {id = "70868757792328", title = "Mashup Dora Dora (Funky RMX)"},
    {id = "128071048140468", title = "Always Loving You"},
    {id = "136239433509180", title = "Mysterious Girl (Funky RMX)"},
    {id = "101280279977761", title = "Kini Kita Pe Kisah"},
    {id = "117080961502380", title = "DJ Music Dubstep x Bangun Tidur Selfie"},
    {id = "110337096446518", title = "DJ Onia"},
    {id = "108556908140218", title = "Who Am I"},
    {id = "95163564243987", title = "Never Stop (DJ WHO x Mokyy)"},
    {id = "99445078556609", title = "Hope"},
    {id = "132575056090579", title = "Heroes"},
    {id = "124662835711453", title = "Where Do We Begin x An Angel's Love"},
    {id = "91303938501044", title = "AKIMILAKU PUNYA ISTRI TIGA"},
    {id = "120983443791226", title = "Rasah Bali"},
    {id = "92799532573184", title = "Runkat"},
    {id = "117224072066843", title = "Negoro Angin"},
    {id = "115035906821398", title = "Sinarengan"},
    {id = "120786497356440", title = "Pamit Ning Ati"},
    {id = "79151027570609", title = "Urip Iku Mlaku"},
    {id = "70962526173357", title = "Lintang Nyekseni"},
    {id = "135480789776959", title = "Udang Ning Atiku"},
    {id = "121796353758342", title = "Sepi Tanpo Siramu"},
    {id = "85537520513989", title = "Tresno Kinaryo Kangen"},
    {id = "71152710717244", title = "Tresnoku Selawase"},
    {id = "74761962675895", title = "Saiki"},
    {id = "134246452602760", title = "Tembang Kanggo Siramu"},
    {id = "121335955905892", title = "Ora Butoh Siramu"},
    {id = "110496212005473", title = "Tau Dadi Padhange Dalam"},
    {id = "77330130829762", title = "Nerusake Uripku"},
    {id = "100800381563349", title = "Mboyak"},
    {id = "110965259723757", title = "Kowe Ning Endi"},
    {id = "79929910199476", title = "Los Ora Rewel"},
    {id = "100644156519402", title = "Oalah Wong Kere"},
    {id = "116255319981650", title = "Jamilah Itu Bukan Anunya Aisyah"},
    {id = "138061809475625", title = "Jomblo Happy (Elsy - How Jomblo?)"},
    {id = "86862275991928", title = "Geleng Geleng"},
    {id = "125251080477114", title = "Kondang Nyeni (Pelik Pungki)"},
    {id = "83754315703513", title = "Sedia Aku Sebelum Hujan (Jazz Version)"},
    {id = "124844852560730", title = "Beauty And A Beat (Justin Bieber)"},
    {id = "71081898119547", title = "Alone (Marshmello)"},
    {id = "108835934597498", title = "Jena Jena (Oncom Gondrong)"},
    {id = "121007588302750", title = "CallFCT | ECP 1"},
    {id = "87655416274011", title = "DJ Kumenantimu Saban Waktu"},
    {id = "73831022294492", title = "Valderanaa | Nean Heart"},
    {id = "104997442302161", title = "DJ Ladom Ladom Menan"},
    {id = "111727971797221", title = "Dil ko Kaise Samjhaayein"},
    {id = "99958133967539", title = "Jika Hatimu Terbuka"},
    {id = "71278718327554", title = "Padam (DJemuur)"},
    {id = "83610443399546", title = "An Angel's Love"},
    {id = "78232989299593", title = "Papa Pulang Mama Goyang"},
    {id = "133193396302237", title = "That Should Be Me"},
    {id = "79902843921518", title = "Selamat Tinggal (Virgoun)"},
    {id = "1844008189", title = "DJ Turn The Music Up"},
    {id = "110655017987589", title = "ZKOXGH1"},
    {id = "132871226683154", title = "Salting Mengkane"},
    {id = "95910576883831", title = "Damme | Pray For Kalimantan"},
    {id = "111869264914484", title = "Gerimis Di Pelantaran"},
    {id = "124994794838360", title = "Padamu Sepi"},
    {id = "16662832435", title = "Wahra Paca"},
    {id = "78859797813378", title = "Senggol Dong"},
    {id = "91089804280618", title = "Suka Suka Bahagia"},
    {id = "110919391228823", title = "Low Cortisol"},
    {id = "122827602727670", title = "Setiap Tantangan"},
    {id = "100991657598498", title = "Batte Forte"},
    {id = "129700548831112", title = "Tenxi HTS"},
    {id = "101580869706585", title = "Sedih"},
    {id = "70614011662651", title = "Pura Pura Tak Tahu"},
    {id = "89610760702249", title = "Streo Love"},
    {id = "93596344950405", title = "Kau Di Hatiku"},
    {id = "135357032110162", title = "Armada"},
    {id = "104207837699519", title = "DJ Tabole Bale"},
    {id = "139694597836683", title = "Rahasia Hati"},
    {id = "85936017588280", title = "BBHC Hardcore"},
    {id = "110839312239968", title = "Jealousy Setuyilu"},
    {id = "136842585273816", title = "Nanana Menissu"},
    {id = "126810420971446", title = "Anak Kampung"},
    {id = "118362297271903", title = "Black Hole"},
    {id = "112447571198662", title = "Menungso Oratoto"},
    {id = "121621468837938", title = "Janda Bodong"},
    {id = "132497938577328", title = "Ade Su Nikah"},
    {id = "82268015602309", title = "Thailand Style"},
    {id = "88530410077744", title = "Berdua Lebih Baik"},
    {id = "73567175937757", title = "Bukan Siapa Siapa"},
    {id = "94809972345878", title = "DJ Mix Kane"},
    {id = "122084395776372", title = "Sesi Potret"},
    {id = "70780471034312", title = "My Mine Gueh"},
    {id = "140193000855959", title = "MixTape - Hilang Semua Janji"},
    {id = "75309299876704", title = "Sejak Aku Jatuh Cinta Padamu (Remake)"},
    {id = "75364307169277", title = "Gleer Bervitamin"},
    {id = "112643010224746", title = "Kasih Tau Mama Bkb"},
    {id = "127796757768281", title = "Natraa l AlahsiaSPY 1"},
    {id = "117924825345126", title = "Mas Pelik Suka Tobrut"},
    {id = "94074210849011", title = "As If Its Your Last"},
    {id = "114890750688823", title = "Terdiam Sepi"},
    {id = "79821601944451", title = "Abang Pilih Yang Mana"},
    {id = "77806845871903", title = "Ay"},
    {id = "128259754377999", title = "Ku Tetap Sayang"},
    {id = "79158835442971", title = "Pacar Impian (Hijau Daun)"},
    {id = "98436660793895", title = "Meski Kau Bahagia"},
    {id = "112021392466036", title = "Ilusi Tak Bertepi (Hijau Daun)"},
    {id = "113639353301886", title = "Sesuatu Yang Sempurna"},
    {id = "116986630959929", title = "Sakit Tapi Ku Rindu"},
    {id = "76769189002980", title = "Kau Nyawaku"},
    {id = "127815872735971", title = "Cinta Dalam Ilusi"},
    {id = "102485417887618", title = "D'masiv Cinta Ini Mem..."},
    {id = "81413479475955", title = "Wanna Wait (JJ Hipdut Remix)"},
    {id = "127259463798784", title = "Farhat Liqyak"},
    {id = "98915015116851", title = "Jangan Gila (DJ Kai)"},
    {id = "116222126993808", title = "Stingky - Mungkinkah"},
    {id = "92260587863977", title = "Kocel | NGAPAIN REPOT x Balinese"},
    {id = "72261803135473", title = "AYNA n RIKU | GELENG JAMET ABADI"},
    {id = "76812909425234", title = "Oleng Kiri Kanan Asik"},
    {id = "137224054872014", title = "Rindu Serindu Rindunya (Acoustic)"},
    {id = "88084542595291", title = "Mardua Holong"},
    {id = "118015329089207", title = "Onty Onty"},
    {id = "74420605236066", title = "DJ Titut"},
    {id = "10370648854661", title = "Sunset in September"},
    {id = "8572430013955", title = "Beauty and the Beat"},
    {id = "86316862829978", title = "Dear God"},
    {id = "107082200998987", title = "Kangen Band"},
    {id = "91508586586816", title = "Passacaglia"},
    {id = "105027229772988", title = "Mantan Minta Balik"},
    {id = "131349024936829", title = "Hanya Mimpi"},
    {id = "139413752809835", title = "Di Cari Onty Onty"},
    {id = "120020130234541", title = "Old Fibes"},
    {id = "136298946425465", title = "Kicau Mania"},
    {id = "132933526380611", title = "Rama Kaki Patah"},
    {id = "105763776719810", title = "Potong Bebek Kane"},
    {id = "93838483947219", title = "Gucci x Linting"},
    {id = "131738149206785", title = "Luz Roja"},
    {id = "133907735451392", title = "Om Telolet Om"},
    {id = "73337743865439", title = "Bertemu Sempurna"},
    {id = "88298140757535", title = "Walading"},
    {id = "138706512017388", title = "Lingkar Janji"},
    {id = "81721947434460", title = "Bukan Waktunya"},
    {id = "78052967336602", title = "DJ DMD"},
    {id = "128980917495390", title = "Amnesia"},
    {id = "115168486094850", title = "Mala Mia"},
    {id = "129210850162895", title = "Mainanmu"},
}

local MusicState = {
    Sound = nil,
    SelectedTrack = "Kukira Masih Cinta",
    CurrentTrack = "Kukira Masih Cinta",
    CustomId = "",
    Volume = 2,
    Looped = false,
    AutoNext = true,
    MiniEnabled = false,
    MiniGui = nil,
    MiniFrame = nil,
    MiniTrackLabel = nil,
    MiniTimeLabel = nil,
    MiniProgress = nil,
    MiniPlayButton = nil,
    MiniEqBars = {},
    MiniExpanded = true,
    MiniConnections = {},
    MiniPosition = UDim2.new(0, 12, 0, 12),
    IsPlaying = false,
    IsPaused = false,
}

local MusicByName = {}
local MusicNames = {}
for _, track in ipairs(MusicSongs) do
    MusicByName[track.title] = "rbxassetid://" .. track.id
    table.insert(MusicNames, track.title)
end

-- Replace only this hub's previous Sound instance.
pcall(function()
    local old = SoundService:FindFirstChild("NexXhubMusicPlayerSound")
    if old then old:Stop(); old:Destroy() end
end)
pcall(function()
    local parent = ScreenGui and ScreenGui.Parent
    local oldMini = parent and parent:FindFirstChild("NexXhubMusicMini")
    if oldMini then oldMini:Destroy() end
end)
local musicSound = Instance.new("Sound")
musicSound.Name = "NexXhubMusicPlayerSound"
musicSound.Volume = MusicState.Volume
musicSound.Looped = MusicState.Looped
musicSound.Parent = SoundService
MusicState.Sound = musicSound

local function musicNotify(message)
    if UI and UI.toast then
        pcall(UI.toast, "Music: " .. tostring(message))
    end
end

local function musicUpdateMini()
    local gui = MusicState.MiniGui
    if not gui or not gui.Parent then return end
    if MusicState.MiniTrackLabel then
        MusicState.MiniTrackLabel.Text = MusicState.CurrentTrack or "No track playing"
    end
    if MusicState.MiniPlayButton then
        MusicState.MiniPlayButton.Text = (MusicState.IsPlaying and not MusicState.IsPaused) and "Ⅱ" or "▶"
    end
end

local function musicPlay(soundId, trackName)
    local cleanId = tostring(soundId or ""):gsub("rbxassetid://", ""):gsub("%D", "")
    if cleanId == "" then musicNotify("Sound ID tidak valid"); return false end
    local snd = MusicState.Sound
    if not snd or not snd.Parent then
        snd = Instance.new("Sound")
        snd.Name = "NexXhubMusicPlayerSound"
        snd.Parent = SoundService
        MusicState.Sound = snd
    end
    pcall(function() snd:Stop() end)
    snd.SoundId = "rbxassetid://" .. cleanId
    snd.TimePosition = 0
    snd.Volume = MusicState.Volume
    snd.Looped = MusicState.Looped
    local ok, err = pcall(function() snd:Play() end)
    if not ok then
        MusicState.IsPlaying = false
        MusicState.IsPaused = false
        musicNotify("Play error: " .. tostring(err))
        musicUpdateMini()
        return false
    end
    MusicState.CurrentTrack = trackName or ("Custom: " .. cleanId)
    MusicState.IsPlaying = true
    MusicState.IsPaused = false
    musicUpdateMini()
    return true
end

local function musicRandom(excludeCurrent)
    local choices = {}
    for _, track in ipairs(MusicSongs) do
        if not excludeCurrent or track.title ~= MusicState.CurrentTrack then
            table.insert(choices, track)
        end
    end
    if #choices == 0 then return end
    local pick = choices[math.random(1, #choices)]
    musicPlay(MusicByName[pick.title], pick.title)
end

local function musicPause()
    if MusicState.Sound and MusicState.IsPlaying and not MusicState.IsPaused then
        pcall(function() MusicState.Sound:Pause() end)
        MusicState.IsPaused = true
        musicUpdateMini()
    end
end

local function musicResume()
    if MusicState.Sound and MusicState.IsPaused then
        local ok = pcall(function() MusicState.Sound:Resume() end)
        if ok then MusicState.IsPaused = false; MusicState.IsPlaying = true end
        musicUpdateMini()
    end
end

local function musicStop()
    if MusicState.Sound then pcall(function() MusicState.Sound:Stop(); MusicState.Sound.TimePosition = 0 end) end
    MusicState.IsPlaying = false
    MusicState.IsPaused = false
    musicUpdateMini()
end

musicSound.Ended:Connect(function()
    MusicState.IsPlaying = false
    MusicState.IsPaused = false
    if MusicState.AutoNext and not MusicState.Looped then
        musicRandom(true)
    else
        musicUpdateMini()
    end
end)

local function musicFormatTime(seconds)
    seconds = tonumber(seconds) or 0
    return string.format("%d:%02d", math.floor(seconds / 60), math.floor(seconds % 60))
end

local function musicDisconnectMini()
    for _, connection in ipairs(MusicState.MiniConnections) do
        pcall(function() connection:Disconnect() end)
    end
    table.clear(MusicState.MiniConnections)
end

local function musicBuildMini()
    MusicState.MiniExpanded = true
    if MusicState.MiniGui and MusicState.MiniGui.Parent then
        MusicState.MiniGui.Enabled = true
        musicUpdateMini()
        return
    end
    local parent = ScreenGui and ScreenGui.Parent
    if not parent then parent = LocalPlayer:WaitForChild("PlayerGui") end
    local old = parent:FindFirstChild("NexXhubMusicMini")
    if old then old:Destroy() end

    local gui = Instance.new("ScreenGui")
    gui.Name = "NexXhubMusicMini"
    gui.ResetOnSpawn = false
    gui.IgnoreGuiInset = true
    gui.DisplayOrder = 250
    gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    gui.Parent = parent
    MusicState.MiniGui = gui

    -- Keep the original compact mini-player footprint.
    local frame = Instance.new("Frame")
    frame.Name = "MainFrame"
    frame.Size = UDim2.fromOffset(320, 145)
    frame.Position = UDim2.new(
        MusicState.MiniPosition.X.Scale, MusicState.MiniPosition.X.Offset,
        MusicState.MiniPosition.Y.Scale, MusicState.MiniPosition.Y.Offset - 10
    )
    frame.BackgroundColor3 = Color3.fromRGB(13, 13, 22)
    frame.BackgroundTransparency = 0.30
    frame.BorderSizePixel = 0
    frame.Active = true
    frame.ClipsDescendants = true
    frame.Parent = gui
    MusicState.MiniFrame = frame

    local background = Instance.new("ImageLabel")
    background.Name = "MiniMusicBackground"
    background.Size = UDim2.fromScale(1, 1)
    background.BackgroundTransparency = 1
    background.Image = "rbxassetid://102799496393192"
    background.ScaleType = Enum.ScaleType.Crop
    background.ImageTransparency = 0.44
    background.ZIndex = 0
    background.Parent = frame
    local backgroundSync = _G.NexXhubBackgroundSync
    if type(backgroundSync) == "table" then
        -- Register the live Mini Music banner so every later Apply/Reset updates it.
        backgroundSync.MiniBackground = background
        backgroundSync.MiniOriginal = "rbxassetid://102799496393192"

        -- Also inherit the currently selected background when Mini Music is
        -- created after the user has already applied a gallery image.
        local appliedImage = backgroundSync.AppliedImage
        if type(appliedImage) == "string" and appliedImage ~= "" then
            pcall(function() background.Image = appliedImage end)
        else
            pcall(function() background.Image = backgroundSync.MiniOriginal end)
        end
        pcall(function()
            local visibility = math.clamp(tonumber(backgroundSync.Visibility) or 500, 0, 500)
            background.ImageTransparency = 1 - visibility / 500
        end)
    end
    local bgCorner = Instance.new("UICorner")
    bgCorner.CornerRadius = UDim.new(0, 20)
    bgCorner.Parent = background

    local tint = Instance.new("Frame")
    tint.Size = UDim2.fromScale(1, 1)
    tint.BackgroundColor3 = Color3.fromRGB(8, 12, 28)
    tint.BackgroundTransparency = 0.62
    tint.BorderSizePixel = 0
    tint.ZIndex = 0
    tint.Parent = frame
    local tintCorner = Instance.new("UICorner")
    tintCorner.CornerRadius = UDim.new(0, 20)
    tintCorner.Parent = tint

    -- Mini Music gets its own matching shimmer sweep, above the artwork tint
    -- and below the player controls (which use ZIndex 2 and 3).
    local miniShimmer = Instance.new("Frame")
    miniShimmer.Name = "NexXhubMiniMusicShimmer"
    miniShimmer.Size = UDim2.fromScale(1, 1)
    miniShimmer.Position = UDim2.fromScale(0, 0)
    miniShimmer.BackgroundColor3 = Color3.fromRGB(185, 220, 255)
    miniShimmer.BackgroundTransparency = 0
    miniShimmer.BorderSizePixel = 0
    miniShimmer.Active = false
    miniShimmer.Selectable = false
    miniShimmer.ZIndex = 1
    miniShimmer.Parent = frame
    miniShimmer.ClipsDescendants = true
    local miniShimmerCorner = Instance.new("UICorner")
    miniShimmerCorner.CornerRadius = UDim.new(0, 20)
    miniShimmerCorner.Parent = miniShimmer
    local miniShimmerGradient = Instance.new("UIGradient")
    miniShimmerGradient.Name = "NexXhubMiniMusicShimmerGradient"
    miniShimmerGradient.Rotation = 18
    miniShimmerGradient.Transparency = NumberSequence.new({
        NumberSequenceKeypoint.new(0.00, 1.00),
        NumberSequenceKeypoint.new(0.43, 1.00),
        NumberSequenceKeypoint.new(0.50, 0.78),
        NumberSequenceKeypoint.new(0.57, 1.00),
        NumberSequenceKeypoint.new(1.00, 1.00),
    })
    miniShimmerGradient.Offset = Vector2.new(-1.25, 0)
    miniShimmerGradient.Parent = miniShimmer
    TweenService:Create(miniShimmerGradient,
        TweenInfo.new(3.0, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1, false, 1.0),
        { Offset = Vector2.new(1.25, 0) }
    ):Play()

    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(0, 20)
    corner.Parent = frame
    local stroke = Instance.new("UIStroke")
    stroke.Color = Color3.fromRGB(82, 128, 255)
    stroke.Transparency = 0.14
    stroke.Thickness = 1
    stroke.Parent = frame

    local cover = Instance.new("ImageLabel")
    cover.Name = "AlbumArt"
    cover.Position = UDim2.fromOffset(10, 30)
    cover.Size = UDim2.fromOffset(78, 78)
    cover.BackgroundColor3 = Color3.fromRGB(30, 30, 42)
    cover.Image = "rbxassetid://102799496393192"
    cover.ScaleType = Enum.ScaleType.Crop
    cover.ZIndex = 2
    cover.Parent = frame

    -- Album artwork follows the selected custom background as well.
    -- Keep its own original image so Reset restores the default cover.
    local miniBackgroundSync = _G.NexXhubBackgroundSync
    if type(miniBackgroundSync) == "table" then
        miniBackgroundSync.MiniAlbumArt = cover
        miniBackgroundSync.MiniAlbumArtOriginal = "rbxassetid://102799496393192"
        local selectedBackground = miniBackgroundSync.AppliedImage
        if type(selectedBackground) == "string" and selectedBackground ~= "" then
            pcall(function() cover.Image = selectedBackground end)
        end
    end

    local coverCorner = Instance.new("UICorner")
    coverCorner.CornerRadius = UDim.new(0, 10)
    coverCorner.Parent = cover

    -- Track title centered in the right-hand panel, not clipped against an edge.
    local title = Instance.new("TextLabel")
    title.Name = "TrackTitle"
    title.Position = UDim2.fromOffset(96, 15)
    title.Size = UDim2.new(1, -112, 0, 20)
    title.BackgroundTransparency = 1
    title.Font = Enum.Font.GothamBold
    title.TextSize = 14
    title.TextColor3 = Color3.fromRGB(255, 255, 255)
    title.TextXAlignment = Enum.TextXAlignment.Center
    title.TextYAlignment = Enum.TextYAlignment.Center
    title.TextTruncate = Enum.TextTruncate.AtEnd
    title.Text = "No track playing"
    title.ZIndex = 2
    title.Parent = frame
    MusicState.MiniTrackLabel = title

    local eqFrame = Instance.new("Frame")
    eqFrame.Position = UDim2.fromOffset(96, 47)
    eqFrame.Size = UDim2.new(1, -112, 0, 25)
    eqFrame.BackgroundTransparency = 1
    eqFrame.ZIndex = 2
    eqFrame.Parent = frame
    MusicState.MiniEqBars = {}
    for i = 1, 23 do
        local bar = Instance.new("Frame")
        bar.AnchorPoint = Vector2.new(0, 1)
        bar.Position = UDim2.new(0, (i - 1) * 8.7, 1, 0)
        bar.Size = UDim2.new(0, 3, 0.18, 0)
        bar.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
        bar.BorderSizePixel = 0
        bar.ZIndex = 2
        bar.Parent = eqFrame
        local barCorner = Instance.new("UICorner")
        barCorner.CornerRadius = UDim.new(1, 0)
        barCorner.Parent = bar
        table.insert(MusicState.MiniEqBars, bar)
    end

    -- Restore the music progress bar under the equalizer.
    local progressTrack = Instance.new("Frame")
    progressTrack.Name = "SongProgressTrack"
    progressTrack.Position = UDim2.fromOffset(96, 76)
    progressTrack.Size = UDim2.new(1, -112, 0, 4)
    progressTrack.BackgroundColor3 = Color3.fromRGB(210, 215, 230)
    progressTrack.BackgroundTransparency = 0.15
    progressTrack.BorderSizePixel = 0
    progressTrack.ZIndex = 2
    progressTrack.Parent = frame
    local progressFill = Instance.new("Frame")
    progressFill.Name = "SongProgressFill"
    progressFill.Size = UDim2.new(0, 0, 1, 0)
    progressFill.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
    progressFill.BorderSizePixel = 0
    progressFill.ZIndex = 3
    progressFill.Parent = progressTrack

    local timer = Instance.new("TextLabel")
    timer.Position = UDim2.fromOffset(96, 86)
    timer.Size = UDim2.new(1, -112, 0, 11)
    timer.BackgroundTransparency = 1
    timer.Font = Enum.Font.Gotham
    timer.TextSize = 9
    timer.TextColor3 = Color3.fromRGB(235, 238, 248)
    timer.TextXAlignment = Enum.TextXAlignment.Center
    timer.Text = "0:00 / 0:00"
    timer.ZIndex = 2
    timer.Parent = frame
    MusicState.MiniTimeLabel = timer

    local function miniButton(text, x, width)
        local button = Instance.new("TextButton")
        button.Position = UDim2.fromOffset(x, 98)
        button.Size = UDim2.fromOffset(width, 25)
        button.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
        button.BackgroundTransparency = 1
        button.BorderSizePixel = 0
        button.TextColor3 = Color3.fromRGB(255, 255, 255)
        button.Text = text
        button.TextSize = 19
        button.Font = Enum.Font.GothamBold
        button.AutoButtonColor = false
        button.ZIndex = 3
        button.Parent = frame
        local c = Instance.new("UICorner")
        c.CornerRadius = UDim.new(0, 5)
        c.Parent = button
        return button
    end

    -- Exactly three transport controls: previous, play/pause, next. No random button.
    local prev = miniButton("◀◀", 128, 30)
    local play = miniButton("Ⅱ", 168, 30)
    local nextBtn = miniButton("▶▶", 208, 30)
    MusicState.MiniPlayButton = play
    prev.Activated:Connect(function() musicRandom(true) end)
    play.Activated:Connect(function()
        if MusicState.IsPlaying and not MusicState.IsPaused then
            musicPause()
        elseif MusicState.IsPaused then
            musicResume()
        elseif MusicState.CurrentTrack and MusicByName[MusicState.CurrentTrack] then
            musicPlay(MusicByName[MusicState.CurrentTrack], MusicState.CurrentTrack)
        else
            musicRandom(false)
        end
    end)
    nextBtn.Activated:Connect(function() musicRandom(true) end)

    -- Working volume slider with speaker icon and draggable/touch input.
    local volumeIcon = Instance.new("TextLabel")
    volumeIcon.Position = UDim2.fromOffset(10, 119)
    volumeIcon.Size = UDim2.fromOffset(14, 13)
    volumeIcon.BackgroundTransparency = 1
    volumeIcon.Text = "🔊"
    volumeIcon.TextColor3 = Color3.fromRGB(255, 255, 255)
    volumeIcon.TextSize = 11
    volumeIcon.ZIndex = 3
    volumeIcon.Parent = frame

    local volumeTrack = Instance.new("Frame")
    volumeTrack.Position = UDim2.fromOffset(28, 124)
    volumeTrack.Size = UDim2.fromOffset(76, 4)
    volumeTrack.BackgroundColor3 = Color3.fromRGB(210, 215, 230)
    volumeTrack.BackgroundTransparency = 0.2
    volumeTrack.BorderSizePixel = 0
    volumeTrack.ZIndex = 3
    volumeTrack.Parent = frame
    local volumeFill = Instance.new("Frame")
    volumeFill.Size = UDim2.new(math.clamp(MusicState.Volume / 10, 0, 1), 0, 1, 0)
    volumeFill.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
    volumeFill.BorderSizePixel = 0
    volumeFill.ZIndex = 4
    volumeFill.Parent = volumeTrack
    local volumeKnob = Instance.new("Frame")
    volumeKnob.AnchorPoint = Vector2.new(0.5, 0.5)
    volumeKnob.Position = UDim2.new(math.clamp(MusicState.Volume / 10, 0, 1), 0, 0.5, 0)
    volumeKnob.Size = UDim2.fromOffset(11, 11)
    volumeKnob.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
    volumeKnob.BorderSizePixel = 0
    volumeKnob.ZIndex = 5
    volumeKnob.Parent = volumeTrack
    local knobCorner = Instance.new("UICorner")
    knobCorner.CornerRadius = UDim.new(1, 0)
    knobCorner.Parent = volumeKnob

    local volumeHit = Instance.new("TextButton")
    volumeHit.Position = UDim2.fromOffset(8, 114)
    volumeHit.Size = UDim2.fromOffset(100, 24)
    volumeHit.BackgroundTransparency = 1
    volumeHit.Text = ""
    volumeHit.ZIndex = 6
    volumeHit.Parent = frame
    local changingVolume = false
    local function setVolumeFromX(x)
        local ratio = math.clamp((x - volumeTrack.AbsolutePosition.X) / volumeTrack.AbsoluteSize.X, 0, 1)
        MusicState.Volume = ratio * 10
        if MusicState.Sound then MusicState.Sound.Volume = MusicState.Volume end
        volumeFill.Size = UDim2.new(ratio, 0, 1, 0)
        volumeKnob.Position = UDim2.new(ratio, 0, 0.5, 0)
        volumeIcon.Text = ratio <= 0.01 and "🔇" or (ratio < 0.5 and "🔉" or "🔊")
    end
    volumeHit.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            changingVolume = true
            setVolumeFromX(input.Position.X)
        end
    end)
    table.insert(MusicState.MiniConnections, UserInputService.InputChanged:Connect(function(input)
        if changingVolume and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
            setVolumeFromX(input.Position.X)
        end
    end))
    table.insert(MusicState.MiniConnections, UserInputService.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            changingVolume = false
        end
    end))

    local minimize = Instance.new("TextButton")
    minimize.Position = UDim2.new(1, -30, 0, 5)
    minimize.Size = UDim2.fromOffset(24, 20)
    minimize.BackgroundTransparency = 1
    minimize.Text = "−"
    minimize.TextColor3 = Color3.fromRGB(255, 255, 255)
    minimize.TextSize = 18
    minimize.Font = Enum.Font.GothamBold
    minimize.ZIndex = 7
    minimize.Parent = frame
    minimize.Activated:Connect(function()
        MusicState.MiniExpanded = not MusicState.MiniExpanded
        cover.Visible = MusicState.MiniExpanded
        eqFrame.Visible = MusicState.MiniExpanded
        timer.Visible = MusicState.MiniExpanded
        progressTrack.Visible = MusicState.MiniExpanded
        prev.Visible = MusicState.MiniExpanded
        play.Visible = MusicState.MiniExpanded
        nextBtn.Visible = MusicState.MiniExpanded
        volumeIcon.Visible = MusicState.MiniExpanded
        volumeTrack.Visible = MusicState.MiniExpanded
        volumeHit.Visible = MusicState.MiniExpanded
        title.Position = MusicState.MiniExpanded and UDim2.fromOffset(96, 8) or UDim2.fromOffset(10, 0)
        title.Size = MusicState.MiniExpanded and UDim2.new(1, -108, 0, 22) or UDim2.new(1, -42, 1, 0)
        frame.Size = MusicState.MiniExpanded and UDim2.fromOffset(320, 145) or UDim2.fromOffset(190, 28)
        minimize.Text = MusicState.MiniExpanded and "−" or "+"
    end)

    local dragging, dragStart, startPos = false, nil, nil
    frame.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            if input.Position.X >= frame.AbsolutePosition.X + frame.AbsoluteSize.X - 32
                and input.Position.Y <= frame.AbsolutePosition.Y + 26 then return end
            if volumeHit:IsDescendantOf(frame) and input.Position.X >= volumeHit.AbsolutePosition.X
                and input.Position.X <= volumeHit.AbsolutePosition.X + volumeHit.AbsoluteSize.X
                and input.Position.Y >= volumeHit.AbsolutePosition.Y
                and input.Position.Y <= volumeHit.AbsolutePosition.Y + volumeHit.AbsoluteSize.Y then return end
            dragging = true
            dragStart = input.Position
            startPos = frame.Position
        end
    end)
    table.insert(MusicState.MiniConnections, UserInputService.InputChanged:Connect(function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
            local delta = input.Position - dragStart
            frame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
        end
    end))
    table.insert(MusicState.MiniConnections, UserInputService.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = false
            MusicState.MiniPosition = frame.Position
        end
    end))

    musicUpdateMini()
    task.spawn(function()
        while gui.Parent and MusicState.MiniGui == gui do
            local snd = MusicState.Sound
            if snd and snd.Parent then
                local active = MusicState.IsPlaying and not MusicState.IsPaused and snd.IsPlaying
                for _, eqBar in ipairs(MusicState.MiniEqBars) do
                    if eqBar.Parent then
                        local target = active and (math.random(20, 100) / 100) or 0.1
                        TweenService:Create(eqBar, TweenInfo.new(active and 0.15 or 0.3, Enum.EasingStyle.Sine), {
                            Size = UDim2.new(0, 3, target, 0)
                        }):Play()
                    end
                end
                local length = snd.TimeLength or 0
                local position = snd.TimePosition or 0
                if progressFill and progressFill.Parent then
                    local ratio = length > 0 and math.clamp(position / length, 0, 1) or 0
                    progressFill.Size = UDim2.new(ratio, 0, 1, 0)
                end
                if MusicState.MiniTimeLabel then
                    MusicState.MiniTimeLabel.Text = musicFormatTime(position) .. " / " .. musicFormatTime(length)
                end
            end
            task.wait(0.15)
        end
    end)
end

local function musicSetMiniEnabled(enabled)
    MusicState.MiniEnabled = enabled and true or false
    if MusicState.MiniEnabled then
        musicBuildMini()
    else
        musicStop()
        musicDisconnectMini()
        if MusicState.MiniGui then
            pcall(function() MusicState.MiniGui:Destroy() end)
        end
        local backgroundSync = _G.NexXhubBackgroundSync
        if type(backgroundSync) == "table" and backgroundSync.MiniBackground then
            backgroundSync.MiniBackground = nil
            backgroundSync.MiniOriginal = nil
        end
        MusicState.MiniGui = nil
        MusicState.MiniFrame = nil
        MusicState.MiniTrackLabel = nil
        MusicState.MiniTimeLabel = nil
        MusicState.MiniPlayButton = nil
        MusicState.MiniEqBars = {}
    end
end

local MusicMiniSection = CreateSection("Music", "MINI MUSIC PLAYER", false)
CreateToggle(MusicMiniSection, "SHOW MINI MUSIC GUI", false, musicSetMiniEnabled)

local MusicLibrarySection = CreateSection("Music", "MUSIC LIBRARY", false)
UI.makeNote(MusicLibrarySection, "151 lagu dari library NexXhub. Pilih lagu untuk langsung memutarnya.", 30)
local musicDropdown = UI.makeDropdown(MusicLibrarySection, "PILIH LAGU", MusicNames, MusicState.SelectedTrack, function(choice)
    MusicState.SelectedTrack = choice
    local id = MusicByName[choice]
    if id then musicPlay(id, choice) end
end, nil, true)

local MusicCustomSection = CreateSection("Music", "CUSTOM SOUND ID", false)
UI.makeNote(MusicCustomSection, "Masukkan angka Sound ID Roblox atau format rbxassetid://ID.", 28)
CreateTextBox(MusicCustomSection, "CUSTOM SOUND ID", "Contoh: 1848354536", function(value)
    MusicState.CustomId = value
end)
CreateButton(MusicCustomSection, "PLAY CUSTOM ID", function()
    local id = tostring(MusicState.CustomId or ""):gsub("rbxassetid://", ""):gsub("%D", "")
    if id == "" then musicNotify("Masukkan Sound ID yang valid dulu"); return end
    musicPlay(id, "Custom: " .. id)
end)

local MusicPlaybackSection = CreateSection("Music", "PLAYBACK", false)
CreateButton(MusicPlaybackSection, "PAUSE", musicPause)
CreateButton(MusicPlaybackSection, "RESUME", musicResume)
CreateButton(MusicPlaybackSection, "STOP", musicStop)
CreateButton(MusicPlaybackSection, "NEXT TRACK (RANDOM)", function() musicRandom(true) end)
CreateButton(MusicPlaybackSection, "PREVIOUS / RANDOM TRACK", function() musicRandom(true) end)
CreateButton(MusicPlaybackSection, "REPLAY CURRENT TRACK", function()
    local id = MusicState.CurrentTrack and MusicByName[MusicState.CurrentTrack]
    if id then musicPlay(id, MusicState.CurrentTrack) else musicNotify("Belum ada lagu library yang diputar") end
end)

local MusicSettingsSection = CreateSection("Music", "SOUND SETTINGS", false)
CreateSlider(MusicSettingsSection, "VOLUME", 0, 10, MusicState.Volume, "x", function(value)
    MusicState.Volume = value
    if MusicState.Sound then MusicState.Sound.Volume = value end
end, 1)
CreateToggle(MusicSettingsSection, "LOOP CURRENT TRACK", false, function(value)
    MusicState.Looped = value
    if MusicState.Sound then MusicState.Sound.Looped = value end
end)
CreateToggle(MusicSettingsSection, "AUTO NEXT TRACK", true, function(value)
    MusicState.AutoNext = value
end)

-- Keep the opening track selected for the dropdown and mini player,
-- but do not start playback automatically when the script executes.
-- Playback begins only when the user presses Play or selects a track.
MusicState.SelectedTrack = "Kukira Masih Cinta"
MusicState.CurrentTrack = "Kukira Masih Cinta"
MusicState.IsPlaying = false
MusicState.IsPaused = false
musicUpdateMini()

UI.disableAll = function()
    for _, t in pairs(ToggleRegistry) do
        if t.getState() then t.setState(false, true) end
    end
    for _, conn in pairs(_G.NexxConns) do pcall(function() conn:Disconnect() end) end
    _G.NexxConns = {}
    ShowToast("Reset Complete", "All features disabled")
end

_G.NexxConns = _G.NexxConns or {}
local function disconnect(name)
    if _G.NexxConns[name] then
        pcall(function() _G.NexxConns[name]:Disconnect() end)
        _G.NexxConns[name] = nil
    end
end
local function setConn(name, conn)
    disconnect(name)
    _G.NexxConns[name] = conn
end

local InfoTab, SurvTab, KillerTab, VisualTab, ConfigTab = "Settings", "Survivor", "Killer", "Visuals", "Settings"
-- NexXhub initializes directly; no legacy NexXhub splash screen.
task.wait()

local function NexXhub_Notify(title, content, duration)
    -- Feature activation notifications are disabled.
end

-- NexXhub Fake Perks backend; controls remain inside the NexXhub UI.
        -- Integrated Fake Perks backend (no secondary UI window).
        do
            local Players = game:GetService("Players")
            local localPlayer = Players.LocalPlayer
_G.Ox = _G.Ox or {}
_G.Ox.FakePerks = {
    QuickRecoveryEnabled = false,
    PerfectLandingEnabled = false,
    FlowstateEnabled = false,
    FakeAdrenalineRush = false,
    PerkCooldown = 10,
    boostActive = false,
    perfectLandingBoostActive = false,
    fsOnCooldown = false,
    lastQRTime = 0,
    lastPLTime = 0,
    lastFSTime = 0,
    qrConnection = nil,
    plConnection = nil,
    fsConnection = nil,
    fsAnimConnection = nil,
    adrenalineOn = false,
    adrenalineConns = {},
    lastARTime = 0,
}

local FakePerks = _G.Ox.FakePerks

local function isSurvivor()
    local team = localPlayer.Team
    return team ~= nil and team.Name == "Survivors"
end

local function isPlayingVaultAnimation(character)
    if not character then return false end
    local humanoid = character:FindFirstChildOfClass("Humanoid")
    if not humanoid then return false end
    local animator = humanoid:FindFirstChildOfClass("Animator")
    if not animator then return false end

    for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
        if track.Animation and string.find(tostring(track.Animation.AnimationId), "126081405469607", 1, true) then
            return true
        end
    end
    return false
end

local function startQuickRecoveryBoost(character)
    if not FakePerks.QuickRecoveryEnabled or not isSurvivor() then return end
    if FakePerks.boostActive then return end
    if tick() - FakePerks.lastQRTime < FakePerks.PerkCooldown then return end

    FakePerks.boostActive = true
    FakePerks.lastQRTime = tick()
    local startedAt = tick()

    task.spawn(function()
        while FakePerks.QuickRecoveryEnabled and tick() - startedAt < 3 do
            if character and character.Parent then
                character:SetAttribute("speedboost", 1.4)
            end
            task.wait()
        end
        if character and character.Parent then
            character:SetAttribute("speedboost", 1)
        end
        FakePerks.boostActive = false
    end)
end

local function attachQuickRecovery(character)
    if FakePerks.qrConnection then
        FakePerks.qrConnection:Disconnect()
        FakePerks.qrConnection = nil
    end
    if not character then return end

    FakePerks.qrConnection = character:GetAttributeChangedSignal("isvaulting"):Connect(function()
        if character:GetAttribute("isvaulting") == true then
            task.spawn(function()
                task.wait(0.05)
                local playingVault = isPlayingVaultAnimation(character)
                if not playingVault then
                    task.wait(0.05)
                    playingVault = isPlayingVaultAnimation(character)
                end
                if not playingVault and character:GetAttribute("isvaulting") == true then
                    startQuickRecoveryBoost(character)
                end
            end)
        end
    end)
end

local function toggleQuickRecovery(enabled)
    FakePerks.QuickRecoveryEnabled = enabled
    if enabled and localPlayer.Character then
        attachQuickRecovery(localPlayer.Character)
    elseif not enabled and FakePerks.qrConnection then
        FakePerks.qrConnection:Disconnect()
        FakePerks.qrConnection = nil
    end
    NexXhub_Notify("Fake Quick Recovery", enabled and "AKTIF" or "NONAKTIF", 2)
end

local function startPerfectLandingBoost(character)
    if not FakePerks.PerfectLandingEnabled or not isSurvivor() then return end
    if FakePerks.perfectLandingBoostActive then return end
    if tick() - FakePerks.lastPLTime < FakePerks.PerkCooldown then return end

    FakePerks.perfectLandingBoostActive = true
    FakePerks.lastPLTime = tick()
    local startedAt = tick()
    task.spawn(function()
        while FakePerks.perfectLandingBoostActive and tick() - startedAt < 3 do
            if character and character.Parent then
                character:SetAttribute("speedboost", 1.4)
            end
            task.wait()
        end
        if character and character.Parent then
            character:SetAttribute("speedboost", 1)
        end
        FakePerks.perfectLandingBoostActive = false
    end)
end

local function attachPerfectLanding(character)
    if FakePerks.plConnection then
        FakePerks.plConnection:Disconnect()
        FakePerks.plConnection = nil
    end
    if not character then return end

    FakePerks.plConnection = character:GetAttributeChangedSignal("speedboost"):Connect(function()
        if not isSurvivor() then return end
        if character:GetAttribute("speedboost") == 0.625 then
            startPerfectLandingBoost(character)
        end
    end)
end

local function togglePerfectLanding(enabled)
    FakePerks.PerfectLandingEnabled = enabled
    if enabled then
        if localPlayer.Character then attachPerfectLanding(localPlayer.Character) end
    else
        if FakePerks.plConnection then
            FakePerks.plConnection:Disconnect()
            FakePerks.plConnection = nil
        end
        if FakePerks.perfectLandingBoostActive and localPlayer.Character then
            localPlayer.Character:SetAttribute("speedboost", 1)
            FakePerks.perfectLandingBoostActive = false
        end
    end
    NexXhub_Notify("Fake Perfect Landing", enabled and "AKTIF" or "NONAKTIF", 2)
end

local function attachFlowstate(character)
    if FakePerks.fsConnection then
        FakePerks.fsConnection:Disconnect()
        FakePerks.fsConnection = nil
    end
    if FakePerks.fsAnimConnection then
        FakePerks.fsAnimConnection:Disconnect()
        FakePerks.fsAnimConnection = nil
    end
    if not character then return end

    local humanoid = character:WaitForChild("Humanoid", 3)
    if not humanoid then return end
    local animator = humanoid:WaitForChild("Animator", 3)
    if not animator then return end

    FakePerks.fsAnimConnection = animator.AnimationPlayed:Connect(function(track)
        if not track.Animation or track.Animation.AnimationId ~= "rbxassetid://136962284480779" then return end
        local stoppedConnection
        stoppedConnection = track.Stopped:Connect(function()
            if stoppedConnection then stoppedConnection:Disconnect() end
            FakePerks.lastFSTime = tick()
            FakePerks.fsOnCooldown = true
            if character and character.Parent then
                character:SetAttribute("Flowstate", false)
            end
            task.delay(FakePerks.PerkCooldown, function()
                FakePerks.fsOnCooldown = false
                if FakePerks.FlowstateEnabled and character and character.Parent then
                    character:SetAttribute("Flowstate", true)
                end
            end)
        end)
    end)

    FakePerks.fsConnection = character:GetAttributeChangedSignal("Flowstate"):Connect(function()
        if not FakePerks.FlowstateEnabled or not isSurvivor() then return end
        local value = character:GetAttribute("Flowstate")
        if value == true then
            if FakePerks.fsOnCooldown or tick() - FakePerks.lastFSTime < FakePerks.PerkCooldown then
                character:SetAttribute("Flowstate", false)
            end
        elseif value == false and not FakePerks.fsOnCooldown then
            if FakePerks.PerkCooldown <= tick() - FakePerks.lastFSTime then
                character:SetAttribute("Flowstate", true)
            end
        end
    end)

    task.wait(0.5)
    if FakePerks.FlowstateEnabled and character and character.Parent then
        character:SetAttribute("Flowstate", true)
    end
end

local function toggleFlowstate(enabled)
    FakePerks.FlowstateEnabled = enabled
    if enabled then
        if localPlayer.Character then attachFlowstate(localPlayer.Character) end
    else
        if FakePerks.fsConnection then
            FakePerks.fsConnection:Disconnect()
            FakePerks.fsConnection = nil
        end
        if FakePerks.fsAnimConnection then
            FakePerks.fsAnimConnection:Disconnect()
            FakePerks.fsAnimConnection = nil
        end
        if localPlayer.Character then
            localPlayer.Character:SetAttribute("Flowstate", false)
        end
    end
    NexXhub_Notify("Fake Flowstate", enabled and "AKTIF" or "NONAKTIF", 2)
end

local function clearAdrenalineConnections()
    for _, connection in ipairs(FakePerks.adrenalineConns or {}) do
        pcall(function() connection:Disconnect() end)
    end
    FakePerks.adrenalineConns = {}
end

local function startAdrenalineRush(character)
    if not FakePerks.FakeAdrenalineRush or not isSurvivor() then return end
    if not character or not character.Parent or FakePerks.boostActive then return end
    if tick() - (FakePerks.lastARTime or 0) < FakePerks.PerkCooldown then return end

    FakePerks.boostActive = true
    FakePerks.lastARTime = tick()
    local startedAt = tick()
    task.spawn(function()
        while FakePerks.FakeAdrenalineRush and tick() - startedAt < 5 do
            if character and character.Parent then
                character:SetAttribute("speedboost", 1.4)
            end
            task.wait()
        end
        if character and character.Parent then
            character:SetAttribute("speedboost", 1)
        end
        FakePerks.boostActive = false
    end)
end

local function attachAdrenalineRush(character)
    if not character then return end
    local humanoid = character:FindFirstChildOfClass("Humanoid") or character:WaitForChild("Humanoid", 5)
    if not humanoid then return end
    local previousHealth = humanoid.Health

    table.insert(FakePerks.adrenalineConns, humanoid.HealthChanged:Connect(function(newHealth)
        if not FakePerks.FakeAdrenalineRush then return end
        if newHealth < previousHealth and newHealth <= 50 and newHealth > 0 then
            startAdrenalineRush(character)
        end
        previousHealth = newHealth
    end))
end

local function toggleAdrenalineRush(enabled)
    FakePerks.FakeAdrenalineRush = enabled == true
    FakePerks.adrenalineOn = enabled == true
    clearAdrenalineConnections()

    if not enabled then
        NexXhub_Notify("Fake Perks", "Adrenaline Rush OFF", 2)
        return
    end

    attachAdrenalineRush(localPlayer.Character)
    NexXhub_Notify("Fake Perks", "Adrenaline Rush ON", 3)
end

-- Restore listeners after respawn while each related toggle remains enabled.
local respawnConnection = localPlayer.CharacterAdded:Connect(function(character)
    task.wait(0.5)
    if FakePerks.QuickRecoveryEnabled then attachQuickRecovery(character) end
    if FakePerks.PerfectLandingEnabled then attachPerfectLanding(character) end
    if FakePerks.FlowstateEnabled then attachFlowstate(character) end
    if FakePerks.FakeAdrenalineRush then attachAdrenalineRush(character) end
end)


            _G.NexXhub_FakePerks = {
                SetQuickRecovery = toggleQuickRecovery,
                SetPerfectLanding = togglePerfectLanding,
                SetFlowstate = toggleFlowstate,
                SetAdrenalineRush = toggleAdrenalineRush,
                SetCooldown = function(value) FakePerks.PerkCooldown = math.max(0, tonumber(value) or 10) end,
            }
        end


for k, v in pairs({
    AutoParry = false,
    ShowFloatingButton = false,
}) do NexXhubState[k] = v end


local function NexXhub_IsKiller(plr)
    return plr and plr.Team and plr.Team.Name == "Killer"
end



NexXhubState.LastVault = 0
pcall(function()
    local function watch(char)
        if not char then return end
        char:GetAttributeChangedSignal("__VaultFireCount"):Connect(function() NexXhubState.LastVault = os.clock() end)
    end
    watch(LocalPlayer.Character)
    LocalPlayer.CharacterAdded:Connect(watch)
    local r = ReplicatedStorage:FindFirstChild("Remotes")
    local w = r and r:FindFirstChild("Window")
    local vb = w and w:FindFirstChild("Vaultbindable")
    if vb and vb:IsA("BindableEvent") then vb.Event:Connect(function() NexXhubState.LastVault = os.clock() end) end
end)

-- (override IsLocked dihapus: menimpa cek IsHooked/Carried/Downed asli di atas)


NexXhubState.CreateDropdown = function(parent, name, options, default, callback, optionImageResolver)
    local ctl = UI.makeDropdown(parent, name, options, default, callback, optionImageResolver)
    return {
        Button = ctl.Holder,
        Set = function(v) ctl.Set(v, false) end,
        Get = ctl.Get,
    }
end

-- Pasang aset ikon ke ImageLabel (dipakai billboard). Gunakan fallback jika provider ikon belum termuat.
NexXhubState.ApplyIconAssets = function(img, name, fallbackAsset)
    local info = UI.resolveIcon and UI.resolveIcon(name)
    if info then
        img.Image = info.Url
        img.ImageRectSize = info.ImageRectSize or Vector2.new(0, 0)
        img.ImageRectOffset = info.ImageRectOffset or Vector2.new(0, 0)
        return true
    end
    if fallbackAsset then
        img.Image = fallbackAsset
        img.ImageRectSize = Vector2.new(0, 0)
        img.ImageRectOffset = Vector2.new(0, 0)
        return true
    end
    return false
end

NexXhubState.MakeFloat = function(name, label, pos, onTap, round, customSize, hubStyle)
    local old = ScreenGui:FindFirstChild(name)
    if old then pcall(function() old:Destroy() end) end
    local f = Instance.new("Frame")
    f.Name = name
    f.Parent = ScreenGui
    f.AnchorPoint = Vector2.new(0.5, 0.5)
    f.Position = pos
    f.Size = customSize or (hubStyle and UDim2.fromOffset(148, 36) or (round and UDim2.fromOffset(52, 52) or UDim2.fromOffset(108, 36)))
    f.BackgroundColor3 = hubStyle and Color3.fromRGB(14, 6, 8) or (round and Color3.fromRGB(24, 24, 27) or Color3.fromRGB(20, 20, 23))
    f.BackgroundTransparency = hubStyle and 0 or (round and 0.06 or 0.04)
    f.BorderSizePixel = 0
    f.ZIndex = 150
    f.Active = true
    if hubStyle then f.ClipsDescendants = true end
    corner(f, hubStyle and 999 or (round and 32 or 12))
    local st = Instance.new("UIStroke", f)
    st.Color = hubStyle and Color3.fromRGB(255, 255, 255) or (round and Color3.fromRGB(225, 225, 235) or Color3.fromRGB(105, 105, 115))
    st.Thickness = hubStyle and 1.9 or (round and 1.7 or 1.2)
    st.Transparency = hubStyle and 0 or (round and 0.18 or 0.12)

    -- HUB STYLE (gaya floating Moonwalk HanxHub): pill + artwork NexXhub ASLI (bukan custom background),
    -- tint tipis agar teks terbaca, outline gradient berputar.
    local hubBg, hubTint, hubGrad
    local HUB_ON  = ColorSequence.new({
        ColorSequenceKeypoint.new(0.0, Color3.fromRGB(255, 59, 82)),
        ColorSequenceKeypoint.new(0.45, Color3.fromRGB(255, 130, 120)),
        ColorSequenceKeypoint.new(0.5, Color3.fromRGB(255, 238, 235)),
        ColorSequenceKeypoint.new(0.55, Color3.fromRGB(255, 130, 120)),
        ColorSequenceKeypoint.new(1.0, Color3.fromRGB(255, 59, 82)),
    })
    local HUB_OFF = ColorSequence.new({
        ColorSequenceKeypoint.new(0.0, Color3.fromRGB(74, 30, 36)),
        ColorSequenceKeypoint.new(0.45, Color3.fromRGB(140, 70, 78)),
        ColorSequenceKeypoint.new(0.5, Color3.fromRGB(225, 190, 195)),
        ColorSequenceKeypoint.new(0.55, Color3.fromRGB(140, 70, 78)),
        ColorSequenceKeypoint.new(1.0, Color3.fromRGB(74, 30, 36)),
    })
    if hubStyle then
        local sync = rawget(_G, "NexXhubBackgroundSync")
        hubBg = Instance.new("ImageLabel")
        hubBg.Name = "NexXhubArtwork"
        hubBg.Parent = f
        hubBg.Size = UDim2.fromScale(1, 1)
        hubBg.BackgroundTransparency = 1
        hubBg.ScaleType = Enum.ScaleType.Crop
        hubBg.ZIndex = 151
        hubBg.Image = (sync and sync.BannerOriginal) or ""
        corner(hubBg, 999)
        -- Texture asli hasil resolve Decal bisa belum siap saat tombol dibuat -> tunggu lalu pasang.
        if not (sync and sync.BannerOriginal) then
            task.spawn(function()
                for _ = 1, 40 do
                    local sy = rawget(_G, "NexXhubBackgroundSync")
                    if sy and sy.BannerOriginal then
                        if hubBg.Parent then hubBg.Image = sy.BannerOriginal end
                        return
                    end
                    task.wait(0.25)
                end
            end)
        end
        hubTint = Instance.new("Frame")
        hubTint.Name = "ReadabilityTint"
        hubTint.Parent = f
        hubTint.Size = UDim2.fromScale(1, 1)
        hubTint.BackgroundColor3 = Color3.fromRGB(14, 6, 8)
        hubTint.BackgroundTransparency = 0.45
        hubTint.BorderSizePixel = 0
        hubTint.ZIndex = 152
        corner(hubTint, 999)
        hubGrad = Instance.new("UIGradient")
        hubGrad.Color = HUB_OFF
        hubGrad.Parent = st
    end

    local text = Instance.new("TextLabel")
    text.Parent = f
    text.BackgroundTransparency = 1
    text.Font = Enum.Font.GothamBold
    text.TextColor3 = Color3.fromRGB(255, 255, 255)
    text.TextScaled = true
    text.TextWrapped = false
    text.ZIndex = hubStyle and 153 or 151
    local tc = Instance.new("UITextSizeConstraint", text)
    tc.MaxTextSize = hubStyle and 12 or (round and 18 or 13)
    tc.MinTextSize = 10
    if hubStyle then
        text.Position = UDim2.fromOffset(10, 0)
        text.Size = UDim2.new(1, -20, 1, 0)
        text.TextXAlignment = Enum.TextXAlignment.Center
        text.TextYAlignment = Enum.TextYAlignment.Center
        local ts = Instance.new("UIStroke", text)
        ts.Thickness = 1.5
        ts.Color = Color3.fromRGB(12, 3, 4)
    elseif round then
        text.Position = UDim2.fromOffset(4, 4)
        text.Size = UDim2.new(1, -8, 1, -8)
    else
        text.TextXAlignment = Enum.TextXAlignment.Left
        text.TextYAlignment = Enum.TextYAlignment.Center
    end

    local badge
    if not round and not hubStyle then
        badge = Instance.new("TextLabel")
        badge.Parent = f
        badge.BackgroundTransparency = 1
        badge.Font = Enum.Font.GothamBold
        badge.TextSize = 11
        badge.ZIndex = 151
        badge.AnchorPoint = Vector2.new(1, 0.5)
        badge.Position = UDim2.new(1, -9, 0.5, 0)
        badge.Size = UDim2.fromOffset(40, 20)
        badge.TextXAlignment = Enum.TextXAlignment.Right
    end

    local function titleCase(t)
        return (t:lower():gsub("(%a)([%w]*)", function(a, b) return a:upper() .. b end))
    end
    local function apply(t)
        local base, stt = t:match("^(.-)%s+(ON)$")
        if not base then base, stt = t:match("^(.-)%s+(OFF)$") end
        if hubStyle then
            -- Status ditampilkan dengan spasi sebelum tanda kurung siku: MOONWALK [OFF].
            text.Text = string.upper(base or t) .. (stt and (" [" .. stt .. "]") or "")
            text.TextColor3 = Color3.fromRGB(255, 255, 255)
            if stt then
                local on = stt == "ON"
                hubBg.ImageTransparency = on and 0.02 or 0.14
                hubTint.BackgroundColor3 = on and Color3.fromRGB(120, 16, 28) or Color3.fromRGB(14, 6, 8)
                hubTint.BackgroundTransparency = on and 0.5 or 0.45
                hubGrad.Color = on and HUB_ON or HUB_OFF
            end
        elseif round then
            text.Text = string.upper(base or t)
            if stt then
                local on = stt == "ON"
                st.Transparency = on and 0 or 0.6
                st.Thickness = on and 2.2 or 1.5
                text.TextColor3 = on and Color3.fromRGB(255, 255, 255) or Color3.fromRGB(165, 165, 165)
            end
        else
            text.Text = titleCase(base or t)
            if stt then
                badge.Visible = true
                badge.Text = "[" .. stt .. "]"
                badge.TextColor3 = (stt == "ON") and Color3.fromRGB(245, 245, 245) or Color3.fromRGB(105, 105, 112)
                text.Position = UDim2.fromOffset(11, 0)
                text.Size = UDim2.new(1, -56, 1, 0)
            else
                badge.Visible = false
                text.Position = UDim2.fromOffset(11, 0)
                text.Size = UDim2.new(1, -22, 1, 0)
            end
        end
    end
    apply(label)

    local conns, active, moved, startPos, startMouse = {}, nil, false, nil, nil
    if hubGrad then
        conns[#conns + 1] = RunService.Heartbeat:Connect(function(dt)
            if hubGrad.Parent then hubGrad.Rotation = (hubGrad.Rotation + (dt or 0.016) * 70) % 360 end
        end)
    end
    local function isMouse(i) return i.UserInputType == Enum.UserInputType.MouseButton1 end
    conns[#conns + 1] = f.InputBegan:Connect(function(input)
        if active then return end
        if isMouse(input) or input.UserInputType == Enum.UserInputType.Touch then
            active, moved = input, false
            startPos, startMouse = f.Position, input.Position
        end
    end)
    conns[#conns + 1] = UserInputService.InputChanged:Connect(function(input)
        if not active then return end
        local mine = (input == active) or (isMouse(active) and input.UserInputType == Enum.UserInputType.MouseMovement)
        if not mine then return end
        local d = input.Position - startMouse
        if d.Magnitude > 8 then moved = true end
        if moved then
            f.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
        end
    end)
    conns[#conns + 1] = UserInputService.InputEnded:Connect(function(input)
        if not active then return end
        if input == active or (isMouse(active) and isMouse(input)) then
            active = nil
            if not moved and onTap then pcall(onTap) end
        end
    end)

    return {
        Destroy = function()
            for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
            pcall(function() f:Destroy() end)
        end,
        SetText = function(t) apply(t) end,
    }
end

-- ============================================================
--  AUTO PARRY
-- ============================================================
local ToggleRegistry = ToggleRegistry or {}
local NexXhubState = getgenv().NexXhubState or {}
getgenv().NexXhubState = NexXhubState
NexXhubState.AutoParry = false

-- ============================================================
--  AUTO PARRY (engine Myers Hub; UI = kontrol NexXhub CreateToggle/CreateSlider)
-- ============================================================

-- AUTO PARRY ENGINE: dari Myers Hub (event animasi killer + kompensasi ping + ParryClient dagger).
-- Menu NexXhub tetap lewat tabel AP (SetEnabled, SetRange, dst).
do
    local Players = game:GetService("Players")
    local RunService = game:GetService("RunService")
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local VirtualInputManager = game:GetService("VirtualInputManager")
    local GuiService = game:GetService("GuiService")
    local Workspace = game:GetService("Workspace")
    local LocalPlayer = Players.LocalPlayer

    local CONFIG = {
        Enabled = false,
        AggressiveMode = true,
        AntiFakeParry = true,
        PingComp = true,
        ShowCircle = true,
        Range = 14,
        FaceMinDot = 0.3,
        Cooldown = 0.2,
    }
    local PING_CAP = 0.35
    local PARRY_TOUCH_ID = 8830
    local ANTI_FAKE_BYPASS = { ["the slasher"] = true }

    local function toSet(list)
        local s = {}
        for _, id in ipairs(list) do s[id] = true end
        return s
    end

    local VALID = toSet({
        "127417297154354","83333467665074","135002183282873","121216847022485","105374834496520",
        "111920872708571","129626174716003","113691709436161","81963230963908","84926129581106",
        "101636125032002","125430111937587","100014992013740","88848807662765","123809268724645",
        "74968262036854","113255068724446","93902163029544","75618342544502","104540716539347",
        "79310600168078","117042998468241","133963973694098","106871536134254","138720291317243",
        "71008020992570","72742711718023","72908958549833","73923929500477","75857500533792",
        "76385865186777","76503974441748","77081789642514","78432063483146","78935059863801",
        "79935565590141","79965656177566","80411309607666","82666958311998","83873880822918",
        "84525330720658","85030641905220","89185525343404","92125118598365","92362656727126",
        "92554564590253","96839438835309","99472251587670","102055678391920","104689417033027",
        "109402730355822","112166042383605","112633191985365","112840768179724","115244153053858",
        "117207742458428","118907603246885","119752564209631","121571390309073","122812055447896",
        "123047897844134","123812278891591","124706657239027","124735239320776","125224839697689",
        "126081405469607","126497551689502","126527634689050","126626340093785","126751859125353",
        "128241974219045","129784271201071","130012819736632","130585295123651","130593238885843",
        "132817836308238","133002120549396","133881825716964","134838390519433","135403091566760",
        "135727476735024","136365031119137","137504605181913","137688077908355","137795837089724",
        "137846825408335","138045669415653","117187218825161","105221485497534","86868198964957",
        "134758728973154","132636403911470","125350153877085","2874840706","110850539331763",
        "72042024","139369275981139","117070354890871","73681849513551",
    })

    local SKIP = toSet({
        "127622545856523","102746205979822","76744850905644","98163597193511","129669521834246",
        "135181748009911","92098503722633","75258958842388","108211560927158","101443662521580",
        "99210996402874","93136435416899","84093948968516","77210283630654","110466971021611",
        "86266790353635","121108316060822","110355011987939","109257644640676","111223305405046",
        "104192089592095","109928123357793","117886494230451","71001061734896",
    })

    -- ===== Eksekusi parry (v2: cache client + prefetch + retry window) =====
    local parryClient, parryModule, parryHooked, lastGc = nil, nil, false, 0

    local function clientValid(c)
        return type(c) == "table" and type(c.Parry) == "function" and c.tool ~= nil and c.tool.Parent ~= nil
    end
    local function clientForChar(c, char)
        return clientValid(c) and (c.character == nil or c.character == char)
    end

    local function hookParryModule()
        if parryHooked or type(parryModule) ~= "table" then return end
        parryHooked = true
        pcall(function()
            local origNew = parryModule.new
            if type(origNew) == "function" then
                parryModule.new = function(...)
                    local c = origNew(...)
                    parryClient = c
                    return c
                end
            end
        end)
    end

    -- minGap = jeda minimum antar scan getgc (scan itu berat)
    local function getParryClient(char, minGap)
        if clientForChar(parryClient, char) then return parryClient end
        parryClient = nil
        if not parryModule then
            pcall(function()
                parryModule = require(ReplicatedStorage.Modules.Items.ParryingDagger.ParryClient)
            end)
            hookParryModule()
        end
        if typeof(getgc) == "function" and os.clock() - lastGc > (minGap or 0.6) then
            lastGc = os.clock()
            local ok, gc = pcall(getgc, true)
            if ok and type(gc) == "table" then
                for _, c in ipairs(gc) do
                    if clientForChar(c, char) and ((parryModule and getmetatable(c) == parryModule)
                        or rawget(c, "parryEvent") or rawget(c, "daggerFolder") or rawget(c, "tool")) then
                        parryClient = c
                        return c
                    end
                end
            end
        end
        return nil
    end

    -- return: "fired" | "busy" (sedang parry) | "cooldown" | false
    local function parryViaClient()
        local char = LocalPlayer.Character
        if not char then return false end
        local client = getParryClient(char, 0.6)
        if not client then return false end
        if client.isParryResolving then return "busy" end
        if client.isParryOnCooldown then return "cooldown" end
        local ok, result = pcall(function() return client:Parry() end)
        return (ok and result ~= false) and "fired" or false
    end

    local function tapParryButton()
        local pg = LocalPlayer:FindFirstChild("PlayerGui")
        local sm = pg and pg:FindFirstChild("Survivor-mob")
        local ctrl = sm and sm:FindFirstChild("Controls")
        local gm = ctrl and ctrl:FindFirstChild("Gui-mob")
        if not gm then return false end
        local btn
        if gm:IsA("GuiButton") then
            btn = gm
        else
            for _, d in ipairs(gm:GetDescendants()) do
                if d:IsA("GuiButton") then
                    btn = btn or d
                    if d.Visible then btn = d; break end
                end
            end
            btn = btn or gm
        end
        if btn:IsA("GuiObject") and btn.AbsoluteSize.X > 0 then
            local p, sz = btn.AbsolutePosition, btn.AbsoluteSize
            local sg = btn:FindFirstAncestorOfClass("ScreenGui")
            local inset = (sg and sg.IgnoreGuiInset) and Vector2.zero or GuiService:GetGuiInset()
            local x, y = p.X + sz.X / 2 + inset.X, p.Y + sz.Y / 2 + inset.Y
            local began
            if NexXhubState.BeginSyntheticTouch then
                began = NexXhubState.BeginSyntheticTouch(PARRY_TOUCH_ID, x, y)
            else
                began = pcall(function()
                    VirtualInputManager:SendTouchEvent(PARRY_TOUCH_ID, Enum.UserInputState.Begin.Value, x, y)
                end)
            end
            if began then task.wait(0.025) end
            if NexXhubState.EndSyntheticTouch then
                NexXhubState.EndSyntheticTouch(PARRY_TOUCH_ID, x, y)
            else
                pcall(function()
                    VirtualInputManager:SendTouchEvent(PARRY_TOUCH_ID, Enum.UserInputState.End.Value, x, y)
                end)
            end
            return began
        end
        if firesignal and btn:IsA("GuiButton") then
            return pcall(function()
                firesignal(btn.MouseButton1Down)
                firesignal(btn.MouseButton1Up)
            end)
        end
        return false
    end

    local function performParry()
        local r = parryViaClient()
        if r == "fired" or r == "busy" then return true end
        if r == "cooldown" then return false end   -- jangan tap tombol, coba lagi di frame berikutnya
        return tapParryButton()
    end

    -- ===== Deteksi =====
    local RETRY_WINDOW = 1.2     -- detik: berapa lama sebuah animasi serangan masih dicoba di-parry
    local RANGE_PAD = 1.5        -- studs: toleransi ekstra (lunge / posisi lag)
    local lastParry = 0
    local lastPrefetch = 0
    local handledTracks = setmetatable({}, { __mode = "k" })
    local firstSeen = setmetatable({}, { __mode = "k" })
    local attempting = setmetatable({}, { __mode = "k" })
    local hookedAnimators = setmetatable({}, { __mode = "k" })

    local function getPing()
        if not CONFIG.PingComp then return 0 end
        local ok, p = pcall(function() return LocalPlayer:GetNetworkPing() end)
        if not ok or type(p) ~= "number" then return 0.1 end
        return math.clamp(p, 0, PING_CAP)
    end

    local function flatDot(fromPos, toPos, look)
        local dir = Vector3.new(toPos.X - fromPos.X, 0, toPos.Z - fromPos.Z)
        if dir.Magnitude < 0.01 then return 1 end
        local flat = Vector3.new(look.X, 0, look.Z)
        if flat.Magnitude < 0.01 then return -1 end
        return flat.Unit:Dot(dir.Unit)
    end

    local function isKillerPlayer(p)
        return p.Team ~= nil and p.Team.Name == "Killer"
    end

    local function isBypass(p, kChar)
        for _, n in ipairs({ p.Name, p.DisplayName, kChar.Name }) do
            if type(n) == "string" and ANTI_FAKE_BYPASS[string.lower(n)] then return true end
        end
        return false
    end

    local function shouldParry(p, kChar)
        local char = LocalPlayer.Character
        local root = char and char:FindFirstChild("HumanoidRootPart")
        local kRoot = kChar:FindFirstChild("HumanoidRootPart")
        local hum = kChar:FindFirstChildOfClass("Humanoid")
        if not (root and kRoot and hum and hum.Health > 0) then return false end

        local ping = getPing()
        local speed = math.clamp(kRoot.AssemblyLinearVelocity.Magnitude, 0, 40)
        local effRange = CONFIG.Range + RANGE_PAD + speed * (ping + 0.1)
        if (kRoot.Position - root.Position).Magnitude > effRange then return false end

        if CONFIG.AggressiveMode or isBypass(p, kChar) then return true end

        local weFace = flatDot(root.Position, kRoot.Position, root.CFrame.LookVector) >= CONFIG.FaceMinDot
        local relaxed = CONFIG.FaceMinDot - math.clamp(ping, 0, 0.3)
        local targeted = (not CONFIG.AntiFakeParry)
            or flatDot(kRoot.Position, root.Position, kRoot.CFrame.LookVector) >= relaxed
        return weFace and targeted
    end

    local function tryTrack(p, kChar, track)
        if not CONFIG.Enabled then return end
        if handledTracks[track] or attempting[track] or not track.IsPlaying then return end
        local raw = track.Animation and track.Animation.AnimationId
        local id = type(raw) == "string" and string.match(raw, "%d+")
        if not (id and VALID[id] and not SKIP[id]) then return end
        local now = os.clock()
        local first = firstSeen[track]
        if not first then first = now; firstSeen[track] = now end
        if now - first > RETRY_WINDOW then handledTracks[track] = true; return end
        if now - lastParry < CONFIG.Cooldown then return end
        if not shouldParry(p, kChar) then return end
        attempting[track] = true
        task.spawn(function()
            local done = false
            local okRun, res = pcall(performParry)
            done = okRun and res == true
            task.wait(0.04)
            pcall(function()
                if NexXhubState.ReleaseSyntheticInputs then NexXhubState.ReleaseSyntheticInputs() end
                -- Restore basic character rotation after the parry animation has fired.
                -- Do not touch movement speed or force a Humanoid state transition.
                if not NexXhubState.IsLocked() then
                    local current = LocalPlayer.Character
                    local humanoid = current and current:FindFirstChildOfClass("Humanoid")
                    if humanoid and humanoid.Health > 0 then humanoid.AutoRotate = true end
                end
            end)
            attempting[track] = nil
            if done then
                handledTracks[track] = true
                lastParry = os.clock()
            end
            -- gagal / cooldown: tidak ditandai handled -> dicoba lagi frame berikutnya selama RETRY_WINDOW
        end)
    end

    local function hookKiller(p, kChar)
        local hum = kChar:FindFirstChildOfClass("Humanoid")
        local animator = hum and hum:FindFirstChildOfClass("Animator")
        if not animator or hookedAnimators[animator] then return end
        hookedAnimators[animator] = true
        animator.AnimationPlayed:Connect(function(track)
            tryTrack(p, kChar, track)
        end)
    end

    -- ===== Lingkaran jangkauan =====
    local ring
    local function destroyRing()
        if ring then pcall(function() ring:Destroy() end); ring = nil end
    end
    local function updateRing()
        local char = LocalPlayer.Character
        local root = char and char:FindFirstChild("HumanoidRootPart")
        if not (CONFIG.Enabled and CONFIG.ShowCircle and root) then
            destroyRing()
            return
        end
        if not ring or not ring.Parent then
            ring = Instance.new("Part")
            ring.Name = "NexXhub_ParryRange"
            ring.Shape = Enum.PartType.Cylinder
            ring.Anchored = true
            ring.CanCollide = false
            ring.CanQuery = false
            ring.CanTouch = false
            ring.CastShadow = false
            ring.Material = Enum.Material.Neon
            ring.Color = Color3.fromRGB(90, 170, 255)
            ring.Transparency = 0.75
            ring.Parent = Workspace
        end
        local d = CONFIG.Range * 2
        ring.Size = Vector3.new(0.15, d, d)
        ring.CFrame = CFrame.new(root.Position - Vector3.new(0, 2.9, 0)) * CFrame.Angles(0, 0, math.rad(90))
    end

    -- Hindari engine ganda kalau script dijalankan ulang
    pcall(function()
        local oldAP = getgenv().NexXhub_AutoParry
        if oldAP and oldAP.SetEnabled then oldAP.SetEnabled(false) end
        if getgenv().NexXhub_ParryHB then getgenv().NexXhub_ParryHB:Disconnect() end
    end)

    -- Heartbeat: jaring pengaman + retry untuk animasi yang lolos dari AnimationPlayed.
    -- Daftar killer di-cache (refresh 0.25s) supaya loop per-frame tetap ringan.
    local killers, killersAt = {}, 0
    getgenv().NexXhub_ParryHB = RunService.Heartbeat:Connect(function()
        if not CONFIG.Enabled then
            if ring then destroyRing() end
            return
        end
        updateRing()
        local now = os.clock()
        if now - killersAt > 0.25 then
            killersAt = now
            table.clear(killers)
            for _, p in ipairs(Players:GetPlayers()) do
                if p ~= LocalPlayer and isKillerPlayer(p) then killers[#killers + 1] = p end
            end
        end
        local char = LocalPlayer.Character
        local root = char and char:FindFirstChild("HumanoidRootPart")
        for _, p in ipairs(killers) do
            local kChar = p.Character
            if kChar and kChar.Parent then
                local hum = kChar:FindFirstChildOfClass("Humanoid")
                local animator = hum and hum:FindFirstChildOfClass("Animator")
                if animator then
                    hookKiller(p, kChar)
                    -- Siapkan ParryClient SEBELUM killer menyerang (scan getgc itu berat, jadi dibatasi)
                    local kRoot = kChar:FindFirstChild("HumanoidRootPart")
                    if root and kRoot and not clientForChar(parryClient, char)
                        and now - lastPrefetch > 2.5
                        and (kRoot.Position - root.Position).Magnitude < CONFIG.Range + 45 then
                        lastPrefetch = now
                        task.spawn(getParryClient, char, 2.5)
                    end
                    for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
                        if not handledTracks[track] then
                            tryTrack(p, kChar, track)
                        end
                    end
                end
            end
        end
    end)

    -- ===== Adapter ke menu NexXhub =====
    AP = { Enabled = false }
    getgenv().NexXhub_AutoParry = AP

    function AP.SetEnabled(v)
        v = (v == true)
        CONFIG.Enabled = v
        AP.Enabled = v
        NexXhubState.AutoParry = v
        if not v then destroyRing() end
    end
    function AP.SetRange(v)
        CONFIG.Range = tonumber(v) or CONFIG.Range
    end
    -- 0..10: makin tinggi = makin longgar (sudut hadap lebih lebar). 9 = 0.3 (default Myers).
    function AP.SetFaceSensitivity(v)
        v = math.clamp(tonumber(v) or 9, 0, 10)
        CONFIG.FaceMinDot = 0.8 - v * 0.055
    end
    function AP.SetAggressive(v)
        CONFIG.AggressiveMode = (v == true)
    end
    function AP.SetAntiFake(v)
        CONFIG.AntiFakeParry = (v == true)
    end
    function AP.SetPingComp(v)
        CONFIG.PingComp = (v == true)
    end
    function AP.SetCircle(v)
        CONFIG.ShowCircle = (v == true)
        if not CONFIG.ShowCircle then destroyRing() end
    end
end


local function NexXhub_ReAttachAll() end

local FloatingParryButton

local function NexXhub_ParryLabel() return NexXhubState.AutoParry and "AUTO PARRY ON" or "AUTO PARRY OFF" end

local function NexXhub_SetFloatingButtonVisible(state)
    NexXhubState.ShowFloatingButton = state
    if FloatingParryButton then
        FloatingParryButton.Destroy()
        FloatingParryButton = nil
    end
    if not state then return end
    FloatingParryButton = NexXhubState.MakeFloat("NexxFloatingAutoParry", NexXhub_ParryLabel(), UDim2.new(0.5, 0, 0.82, 0), function()
        local reg = ToggleRegistry["enable_auto_parry"]
        if reg and reg.setState then
            reg.setState(not NexXhubState.AutoParry, true)
        else
            AP.SetEnabled(not AP.Enabled)
        end
        if FloatingParryButton then FloatingParryButton.SetText(NexXhub_ParryLabel()) end
    end, false, nil, true)
end

NexXhubState.RefreshParryButton = function()
    if FloatingParryButton then FloatingParryButton.SetText(NexXhub_ParryLabel()) end
end

local Plrs = game:GetService("Players")
local Rns  = game:GetService("RunService")
local RS2  = game:GetService("ReplicatedStorage")
local WS2  = game:GetService("Workspace")
local VIM2 = game:GetService("VirtualInputManager")
local GS2  = game:GetService("GuiService")
local UIS2 = game:GetService("UserInputService")
local LP2  = Plrs.LocalPlayer
local PGui2 = LP2:WaitForChild("PlayerGui")
local isMob2 = UIS2.TouchEnabled and not UIS2.KeyboardEnabled

local genCache = { t = 0, list = {} }
NexXhubState.NearestGenProgress = function()
    local ch = LocalPlayer.Character
    local root = ch and ch:FindFirstChild("HumanoidRootPart")
    if not root then return 0 end
    local now = os.clock()
    if now - genCache.t > 3 then
        genCache.t = now
        genCache.list = {}
        local map = workspace:FindFirstChild("Map")
        if map then
            for _, o in ipairs(map:GetDescendants()) do
                if o:IsA("Model") and (o:GetAttribute("RepairProgress") ~= nil or o:GetAttribute("ProgressRepair") ~= nil) then
                    genCache.list[#genCache.list + 1] = o
                end
            end
        end
    end
    local best, bd = 0, 15
    for _, g in ipairs(genCache.list) do
        if g.Parent then
            local part = g.PrimaryPart or g:FindFirstChildWhichIsA("BasePart", true)
            if part then
                local d = (part.Position - root.Position).Magnitude
                if d < bd then
                    bd = d
                    best = g:GetAttribute("RepairProgress") or g:GetAttribute("ProgressRepair") or 0
                end
            end
        end
    end
    return best
end

local AutoSkill = {
    Mode = "Normal", Active = false, HideUI = false, Speed = 1,
    SpeedCharacter = nil, SpeedOriginal = nil,
    LastGR = nil, HasClicked = false, LastLR = nil, LastTick = nil, WasActive = false,
    PerfLastGR = nil, PerfHasClicked = false, PerfLastLR = nil, PerfLastTick = nil, PerfWasActive = false,
}

local function AS_PressSkill()
    if isMob2 then
        local btn = PGui2:FindFirstChild("check", true)
        if btn and btn:IsA("GuiObject") and btn.Visible then
            local pos, size = btn.AbsolutePosition, btn.AbsoluteSize
            local ins = GS2:GetGuiInset()
            local x = pos.X + size.X/2 + ins.X
            local y = pos.Y + size.Y/2 + ins.Y
            local began
            if NexXhubState.BeginSyntheticTouch then
                began = NexXhubState.BeginSyntheticTouch(8822, x, y)
            else
                began = pcall(function()
                    VIM2:SendTouchEvent(8822, Enum.UserInputState.Begin.Value, x, y)
                end)
            end
            if began then task.wait(0.025) end
            if NexXhubState.EndSyntheticTouch then
                NexXhubState.EndSyntheticTouch(8822, x, y)
            else
                pcall(function() VIM2:SendTouchEvent(8822, Enum.UserInputState.End.Value, x, y) end)
            end
            pcall(function()
                if NexXhubState.ReleaseSyntheticInputs then NexXhubState.ReleaseSyntheticInputs() end
            end)
            return began
        end
    end
    local began = pcall(function() VIM2:SendKeyEvent(true, Enum.KeyCode.Space, false, game) end)
    if began then task.wait(0.02) end
    pcall(function() VIM2:SendKeyEvent(false, Enum.KeyCode.Space, false, game) end)
    return began
end

local function AS_GetSC()
    for _, gn in ipairs({"SkillCheckPromptGui", "SkillCheckPromptGui-con"}) do
        local root = PGui2:FindFirstChild(gn, true)
        if root then
            local c = root:FindFirstChild("Check", true)
            if c and c.Visible then
                local tp = c:FindFirstChild("TrapPerfect", true)
                local tg = c:FindFirstChild("TrapGoal", true)
                if (tp and tp.Visible) or (tg and tg.Visible) then return nil end
                local l, g = c:FindFirstChild("Line", true), c:FindFirstChild("Goal", true)
                if l and g then return l, g end
            end
        end
    end
end

local function AS_Delta(a, b)
    local d = b - a
    if d > 180 then d = d - 360 end
    if d < -180 then d = d + 360 end
    return d
end

local function AS_Crossed(prev, now, sp, ep)
    local function inside(r)
        if sp > ep then return r >= sp or r <= ep end
        return r >= sp and r <= ep
    end
    if inside(now) then return true end
    if prev == nil then return false end
    local d = AS_Delta(prev, now)
    local steps = math.abs(math.floor(d))
    if steps < 2 then return false end
    local step = d / steps
    for i = 1, steps do
        if inside((prev + step*i) % 360) then return true end
    end
    return false
end

local function AS_Reset()
    AutoSkill.LastGR, AutoSkill.LastLR, AutoSkill.LastTick = nil, nil, nil
    AutoSkill.HasClicked, AutoSkill.WasActive = false, false
    AutoSkill.PerfLastGR, AutoSkill.PerfLastLR, AutoSkill.PerfLastTick = nil, nil, nil
    AutoSkill.PerfHasClicked, AutoSkill.PerfWasActive = false, false
end

local function AS_ApplySpeed(enabled)
    local char = LocalPlayer.Character
    if enabled and char then
        if AutoSkill.SpeedCharacter ~= char then
            -- Restore the previous character before caching a respawned character.
            if AutoSkill.SpeedCharacter and AutoSkill.SpeedOriginal then
                pcall(function()
                    AutoSkill.SpeedCharacter:SetAttribute("skillcheckspeed", AutoSkill.SpeedOriginal.lower)
                    AutoSkill.SpeedCharacter:SetAttribute("SkillCheckSpeed", AutoSkill.SpeedOriginal.upper)
                end)
            end
            AutoSkill.SpeedCharacter = char
            AutoSkill.SpeedOriginal = {
                lower = char:GetAttribute("skillcheckspeed"),
                upper = char:GetAttribute("SkillCheckSpeed"),
            }
        end
        local speed = math.clamp(tonumber(AutoSkill.Speed) or 1, 0.1, 3)
        if char:GetAttribute("skillcheckspeed") ~= speed then
            pcall(function() char:SetAttribute("skillcheckspeed", speed) end)
        end
        if char:GetAttribute("SkillCheckSpeed") ~= speed then
            pcall(function() char:SetAttribute("SkillCheckSpeed", speed) end)
        end
    elseif AutoSkill.SpeedCharacter then
        local oldChar, oldValues = AutoSkill.SpeedCharacter, AutoSkill.SpeedOriginal
        pcall(function()
            oldChar:SetAttribute("skillcheckspeed", oldValues and oldValues.lower)
            oldChar:SetAttribute("SkillCheckSpeed", oldValues and oldValues.upper)
        end)
        AutoSkill.SpeedCharacter, AutoSkill.SpeedOriginal = nil, nil
    end
end

local hideApplied = false
local function AS_HideUI()
    -- Keep the prompt visible to the timing detector while Auto Skill Check is active.
    local hidden = AutoSkill.HideUI and not AutoSkill.Active
    if not hidden and not hideApplied then return end
    for _, gn in ipairs({"SkillCheckPromptGui","SkillCheckPromptGui-con"}) do
        local root = PGui2:FindFirstChild(gn, true)
        if root then
            if root:IsA("ScreenGui") then
                if hidden then root.Enabled = false
                elseif hideApplied then root.Enabled = true end
            elseif hidden then
                for _, o in ipairs(root:GetDescendants()) do
                    if o:IsA("GuiObject") then o.Visible = false end
                end
            end
        end
    end
    hideApplied = hidden
end

setConn("NexXhub_AutoSkill", Rns.RenderStepped:Connect(function()
    AS_ApplySpeed(AutoSkill.Active and AutoSkill.SpeedTouched == true)
    AS_HideUI()
end))

-- Bypass Generator feature removed. Clean up any instance left by an earlier execution.
do
    local W = getgenv()
    if W.NexXhub_GenBypass and W.NexXhub_GenBypass.destroy then
        pcall(W.NexXhub_GenBypass.destroy)
    end
    W.NexXhub_GenBypass = nil
end

-- Legacy NexXhub Gen Boost backend and floating button removed; generator controls use the current NexXhub systems.



-- language: Luau, file: esp_cd_killer_merged.lua
-- Unified Killer CD HUD + control panel.
-- Original cooldown detection logic retained; both panels now share one ScreenGui/Frame.

local Players            = game:GetService("Players")
local RunService         = game:GetService("RunService")
local UserInputService   = game:GetService("UserInputService")
local CollectionService  = game:GetService("CollectionService")
local ReplicatedStorage  = game:GetService("ReplicatedStorage")
local LP                 = Players.LocalPlayer

local State = _G.NexXhub_KillerCDState or {}
_G.NexXhub_KillerCDState = State

State.KillerCD = (function()
	local K = { Enabled = false }

	local MOVES = {
		Slasher = { name = "Slasher", move1 = "rbxassetid://134862031194933", move2 = "rbxassetid://136973921948245", move1Name = "Lake of Mist", move2Name = "Pursuit", move1CD = 30, move2CD = 60, missCD = 1.4 },
		Stalker = { name = "Stalker", move1 = "rbxassetid://85894094209457", move2 = "rbxassetid://110045688062234", move1Name = "Hunt Mode", move2Name = "Evil Surge", move1CD = 30, move2CD = 40, missCD = 1.5 },
		Masked = { name = "Masked", move1 = "rbxassetid://110441838520158", move2 = "rbxassetid://95375588266919", move1Name = "Frenzy Sprint", move2Name = "Mask Swap", move1CD = 30, move2CD = 30, missCD = 1.5 },
		Killer = { name = "Nina", move1 = "rbxassetid://108114231850675", move2 = "rbxassetid://95375588266919", move1Name = "Shadow Step", move2Name = "Agony Lunge", move1CD = 30, move2CD = 30, missCD = 1.5 },
		Hidden = { name = "Hidden", move1 = "rbxassetid://129570234771869", move2 = "rbxassetid://130915693370693", move1Name = "Phantom Dash", move2Name = "Leap Vault", move1CD = 20, move2CD = 20, missCD = 1.5 },
		Abysswalker = { name = "Abysswalker", move1 = "rbxassetid://86213737463907", move2 = "rbxassetid://100395868673407", move1Name = "Abyssal Wave", move2Name = "Shadow Leap", move1CD = 30, move2CD = 6, missCD = 1.5 },
		Veil = { name = "Veil", move1 = "rbxassetid://110881025348309", move2 = "rbxassetid://95375588266919", move1Name = "Spear Throw", move2Name = "Spear Reload", move1CD = 30, move2CD = 3.5, missCD = 1.5 },
		Cure = { name = "The Cure", move1 = "rbxassetid://119792658841268", move2 = "rbxassetid://81019828986691", move1Name = "Elucidation", move2Name = "Gas Cloud", move1CD = 15, move2CD = 15, missCD = 1.5 },
		Butcher = { name = "Butcher", move1 = "rbxassetid://121475438777829", move2 = "rbxassetid://95375588266919", move1Name = "Chain Throw", move2Name = "Bear Trap", move1CD = 15, move2CD = 45, missCD = 1.5 },
	}
	local THEME = {
		Veil = Color3.fromRGB(0,150,255), Abysswalker = Color3.fromRGB(168,85,247), Butcher = Color3.fromRGB(239,68,68),
		Cure = Color3.fromRGB(255,120,140), Masked = Color3.fromRGB(244,63,94), Slasher = Color3.fromRGB(249,115,22),
		Stalker = Color3.fromRGB(148,163,184), Hidden = Color3.fromRGB(99,102,241), Killer = Color3.fromRGB(217,119,6),
	}
	local M1_ICON = "rbxassetid://123571635310131"
	local RED, GREEN, AMBER = Color3.fromRGB(244,63,94), Color3.fromRGB(255,140,155), Color3.fromRGB(251,191,36)

	local H = {
		Gui = nil, Frame = nil, Rows = {}, Conns = {}, UIConns = {}, RemoteConns = {},
		Active = nil, Type = "Unknown", Moves = MOVES.Veil,
		Att = {Until=0,Total=1.5}, S1 = {Until=0,Total=30}, S2 = {Until=0,Total=12},
		Action = {Text="",Until=0,Total=0}, ToastUntil=0, Min=false,
	}

	local function new(cls, props, parent)
		local obj = Instance.new(cls)
		for k,v in pairs(props) do obj[k] = v end
		if parent then obj.Parent = parent end
		return obj
	end
	local function corner(obj, radius)
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0,radius)
		c.Parent = obj
	end
	local function track(conn) table.insert(H.Conns,conn); return conn end
	local function clear(list)
		for _,conn in ipairs(list) do pcall(function() conn:Disconnect() end) end
		table.clear(list)
	end
	local function trig(slot,duration)
		slot.Until = os.clock() + duration
		slot.Total = duration
	end
	local function triggerAttack(d) trig(H.Att,d or 1.5) end
	local function toast(skill,duration)
		if not H.Toast then return end
		local theme = THEME[H.Type] or Color3.fromRGB(168,85,247)
		H.ToastText.Text = ("%s  •  %s  •  CD %.1fs"):format(string.upper(H.Moves.name or H.Type),skill,duration)
		H.ToastStroke.Color = theme
		H.ToastIcon.ImageColor3 = theme
		H.Toast.Visible = true
		H.ToastUntil = os.clock()+2.5
	end
	local function triggerSkill1(d)
		local fresh = H.S1.Until < os.clock()
		trig(H.S1,d or H.Moves.move1CD)
		if fresh then toast(H.Moves.move1Name,H.S1.Total) end
	end
	local function triggerSkill2(d)
		local fresh = H.S2.Until < os.clock()
		trig(H.S2,d or H.Moves.move2CD)
		if fresh then toast(H.Moves.move2Name,H.S2.Total) end
	end
	local function triggerSafe(txt,d,col)
		H.Action.Text, H.Action.Until, H.Action.Total, H.Action.Color = txt,os.clock()+d,d,col or GREEN
	end
	local function guiParent()
		local ok,hui = pcall(function() return gethui and gethui() end)
		if ok and typeof(hui)=="Instance" then return hui end
		local core = game:GetService("CoreGui")
		local okCore = pcall(function() local f=Instance.new("Folder"); f.Parent=core; f:Destroy() end)
		if okCore then return core end
		return LP:WaitForChild("PlayerGui")
	end
	local function makeRow(parent,order,iconImage)
		local row = new("Frame",{Size=UDim2.new(1,0,0,27),BackgroundTransparency=1,LayoutOrder=order},parent)
		local icon = new("ImageLabel",{Position=UDim2.new(0,9,0.5,-9),Size=UDim2.fromOffset(18,18),BackgroundTransparency=1,Image=iconImage or "",ScaleType=Enum.ScaleType.Fit},row)
		corner(icon,4)
		local name = new("TextLabel",{Position=UDim2.new(0,34,0,0),Size=UDim2.new(1,-92,1,0),BackgroundTransparency=1,Text="-",TextColor3=Color3.fromRGB(235,235,245),Font=Enum.Font.GothamBold,TextSize=11,TextXAlignment=Enum.TextXAlignment.Left,TextTruncate=Enum.TextTruncate.AtEnd},row)
		local tm = new("TextLabel",{AnchorPoint=Vector2.new(1,0),Position=UDim2.new(1,-10,0,0),Size=UDim2.fromOffset(55,26),BackgroundTransparency=1,Text="READY",TextColor3=GREEN,Font=Enum.Font.GothamBold,TextSize=10,TextXAlignment=Enum.TextXAlignment.Right},row)
		local bg = new("Frame",{Position=UDim2.new(0,34,1,-2),Size=UDim2.new(1,-46,0,2),BackgroundColor3=Color3.fromRGB(40,40,52),BorderSizePixel=0,Visible=false},row)
		local bar = new("Frame",{Size=UDim2.fromScale(0,1),BackgroundColor3=RED,BorderSizePixel=0},bg)
		return {Row=row,Icon=icon,Name=name,Time=tm,BarBg=bg,Bar=bar}
	end
	local function separator(parent,order)
		new("Frame",{Size=UDim2.new(1,-18,0,1),Position=UDim2.new(0,9,0,0),BackgroundColor3=Color3.new(1,1,1),BackgroundTransparency=0.88,BorderSizePixel=0,LayoutOrder=order or 1},parent)
	end
	local function paintRow(r,remaining,total)
		if remaining>0 then
			r.Time.Text=("%.1fs"):format(remaining); r.Time.TextColor3=RED; r.BarBg.Visible=true
			r.Bar.Size=UDim2.fromScale(math.clamp(remaining/math.max(.01,total),0,1),1); r.Icon.ImageTransparency=.5
		else
			r.Time.Text="READY"; r.Time.TextColor3=GREEN; r.BarBg.Visible=false; r.Icon.ImageTransparency=0
		end
	end

	local function buildUI()
		if H.Gui then return end
		local gui = new("ScreenGui",{Name="NexXhubKillerCD",ResetOnSpawn=false,IgnoreGuiInset=true,DisplayOrder=997,ZIndexBehavior=Enum.ZIndexBehavior.Sibling},guiParent())
		H.Gui=gui
		local frame = new("Frame",{Name="UnifiedPanel",Size=UDim2.fromOffset(155,0),AutomaticSize=Enum.AutomaticSize.Y,Position=UDim2.new(.015,0,.12,0),BackgroundColor3=Color3.fromRGB(22,23,31),BackgroundTransparency=.24,BorderSizePixel=0,Active=true},gui)
		corner(frame,11)
		new("UIStroke",{Color=Color3.fromRGB(120,135,165),Transparency=.55,Thickness=1},frame)
		new("UIListLayout",{SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,2)},frame)
		new("UIPadding",{PaddingTop=UDim.new(0,4),PaddingBottom=UDim.new(0,7)},frame)
		H.Frame=frame

		local head=new("Frame",{Size=UDim2.new(1,0,0,28),BackgroundTransparency=1,LayoutOrder=1},frame)
		new("TextLabel",{Position=UDim2.new(0,11,0,0),Size=UDim2.new(1,-80,1,0),BackgroundTransparency=1,Text="Killer CD",TextColor3=Color3.fromRGB(240,242,250),Font=Enum.Font.GothamBold,TextSize=12,TextXAlignment=Enum.TextXAlignment.Left},head)
		H.Portrait=new("ImageLabel",{AnchorPoint=Vector2.new(1,.5),Position=UDim2.new(1,-9,.5,0),Size=UDim2.fromOffset(21,21),BackgroundColor3=Color3.fromRGB(40,40,52),BorderSizePixel=0,Image="rbxassetid://10709798433",ScaleType=Enum.ScaleType.Crop},head)
		corner(H.Portrait,6)
		H.PortraitStroke=new("UIStroke",{Color=Color3.fromRGB(0,170,255),Transparency=.35,Thickness=1.3},H.Portrait)
		H.MinBtn=new("TextButton",{AnchorPoint=Vector2.new(1,.5),Position=UDim2.new(1,-39,.5,0),Size=UDim2.fromOffset(20,20),BackgroundColor3=Color3.fromRGB(43,46,59),BorderSizePixel=0,Text="−",TextColor3=Color3.new(1,1,1),Font=Enum.Font.GothamBold,TextSize=14,AutoButtonColor=false},head)
		corner(H.MinBtn,6)

		local info=new("Frame",{Size=UDim2.new(1,0,0,22),BackgroundTransparency=1,LayoutOrder=2},frame)
		H.KillerLbl=new("TextLabel",{Position=UDim2.new(0,11,0,0),Size=UDim2.new(1,-75,1,0),BackgroundTransparency=1,Text="Killer: -",TextColor3=Color3.fromRGB(170,174,190),Font=Enum.Font.GothamMedium,TextSize=10,TextXAlignment=Enum.TextXAlignment.Left,TextTruncate=Enum.TextTruncate.AtEnd},info)
		H.DistLbl=new("TextLabel",{AnchorPoint=Vector2.new(1,0),Position=UDim2.new(1,-10,0,0),Size=UDim2.fromOffset(62,25),BackgroundTransparency=1,Text="--m",TextColor3=GREEN,Font=Enum.Font.GothamBold,TextSize=10,TextXAlignment=Enum.TextXAlignment.Right},info)
		separator(frame,3)
		H.Rows.Attack=makeRow(frame,4,M1_ICON); H.Rows.Attack.Name.Text="Attack"
		H.Rows.S1=makeRow(frame,5); H.Rows.S2=makeRow(frame,6)
		separator(frame,7)
		-- Compact Auto ON switch sits directly below the two skill cooldown rows.
		local autoRow=new("Frame",{Size=UDim2.new(1,0,0,27),BackgroundTransparency=1,LayoutOrder=8},frame)
		H.Rows.Safe=makeRow(frame,9,"rbxassetid://10709798433"); H.Rows.Safe.Row.Visible=false
		new("TextLabel",{Position=UDim2.new(0,10,0,0),Size=UDim2.new(1,-62,1,0),BackgroundTransparency=1,Text="Auto ON",TextColor3=Color3.fromRGB(235,235,245),Font=Enum.Font.GothamBold,TextSize=10,TextXAlignment=Enum.TextXAlignment.Left},autoRow)
		H.AutoBtn=new("TextButton",{AnchorPoint=Vector2.new(1,.5),Position=UDim2.new(1,-10,.5,0),Size=UDim2.fromOffset(35,18),BackgroundColor3=GREEN,BorderSizePixel=0,Text="",AutoButtonColor=false},autoRow)
		corner(H.AutoBtn,9)
		H.AutoKnob=new("Frame",{Position=UDim2.fromOffset(19,2),Size=UDim2.fromOffset(14,14),BackgroundColor3=Color3.fromRGB(255,255,255),BorderSizePixel=0},H.AutoBtn)
		corner(H.AutoKnob,7)

		local function paintControls()
			local on=K.Enabled==true
			H.AutoBtn.BackgroundColor3=on and GREEN or Color3.fromRGB(75,78,91)
			H.AutoKnob.Position=on and UDim2.fromOffset(19,2) or UDim2.fromOffset(2,2)
		end
		H.PaintControls=paintControls
		H.AutoBtn.MouseButton1Click:Connect(function() K.SetEnabled(not K.Enabled); paintControls() end)
		H.Min=false
		H.MinBtn.MouseButton1Click:Connect(function()
			H.Min=not H.Min
			H.MinBtn.Text=H.Min and "+" or "−"
			for _,child in ipairs(frame:GetChildren()) do
				if child:IsA("GuiObject") then
					local order=child.LayoutOrder
					if order>=2 and order<=9 then child.Visible=not H.Min end
				end
			end
		end)

		local dragging,dragStart,startPos
		table.insert(H.UIConns,frame.InputBegan:Connect(function(input)
			if input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch then
				dragging,dragStart,startPos=true,input.Position,frame.Position
				input.Changed:Connect(function() if input.UserInputState==Enum.UserInputState.End then dragging=false end end)
			end
		end))
		table.insert(H.UIConns,UserInputService.InputChanged:Connect(function(input)
			if dragging and (input.UserInputType==Enum.UserInputType.MouseMovement or input.UserInputType==Enum.UserInputType.Touch) then
				local delta=input.Position-dragStart
				frame.Position=UDim2.new(startPos.X.Scale,startPos.X.Offset+delta.X,startPos.Y.Scale,startPos.Y.Offset+delta.Y)
			end
		end))
		table.insert(H.UIConns,UserInputService.InputBegan:Connect(function(input,gp)
			if not gp and input.KeyCode==Enum.KeyCode.RightControl then
				K.SetEnabled(not K.Enabled)
				if H.PaintControls then H.PaintControls() end
			end
		end))

		H.Toast=new("Frame",{Name="SkillToast",AnchorPoint=Vector2.new(.5,0),Position=UDim2.new(.5,0,.09,0),Size=UDim2.fromOffset(0,26),AutomaticSize=Enum.AutomaticSize.X,BackgroundColor3=Color3.fromRGB(22,23,31),BackgroundTransparency=.04,BorderSizePixel=0,Visible=false},gui)
		corner(H.Toast,8)
		H.ToastStroke=new("UIStroke",{Color=Color3.fromRGB(0,170,255),Transparency=.2,Thickness=1.2},H.Toast)
		new("UIListLayout",{FillDirection=Enum.FillDirection.Horizontal,VerticalAlignment=Enum.VerticalAlignment.Center,SortOrder=Enum.SortOrder.LayoutOrder,Padding=UDim.new(0,6)},H.Toast)
		new("UIPadding",{PaddingLeft=UDim.new(0,9),PaddingRight=UDim.new(0,10)},H.Toast)
		H.ToastIcon=new("ImageLabel",{Size=UDim2.fromOffset(14,14),BackgroundTransparency=1,Image="rbxassetid://10709798433",LayoutOrder=1},H.Toast)
		H.ToastText=new("TextLabel",{Size=UDim2.fromOffset(0,26),AutomaticSize=Enum.AutomaticSize.X,BackgroundTransparency=1,Text="",TextColor3=Color3.fromRGB(235,235,245),Font=Enum.Font.GothamBold,TextSize=10,LayoutOrder=2},H.Toast)
		paintControls()
	end

	local function isKillerChar(char)
		if not char or not char:IsA("Model") or char==LP.Character or not char:FindFirstChildOfClass("Humanoid") then return false end
		local plr=Players:GetPlayerFromCharacter(char)
		if plr==LP then return false end
		if char:GetAttribute("Role")=="Killer" or char:GetAttribute("IsKiller")==true then return true end
		if plr and plr.Team then
			local team=string.lower(plr.Team.Name)
			if team:find("killer") or team:find("slasher") then return true end
		end
		return false
	end
	local function findKiller()
		for _,tag in ipairs(CollectionService:GetTagged("Killer")) do
			local model=tag:IsA("Model") and tag or tag:FindFirstAncestorOfClass("Model")
			if model and model~=LP.Character and model:FindFirstChild("HumanoidRootPart") then return model end
		end
		for _,plr in ipairs(Players:GetPlayers()) do if plr~=LP and plr.Character and isKillerChar(plr.Character) then return plr.Character end end
		return nil
	end
	local function resolveType(char)
		local name=char:GetAttribute("MorphedKiller") or char:GetAttribute("SelectedKiller")
		local plr=Players:GetPlayerFromCharacter(char)
		if not name and plr then name=plr:GetAttribute("SelectedKiller") or plr:GetAttribute("Killer") end
		if not name and MOVES[char.Name] then name=char.Name end
		if not name then for key in pairs(MOVES) do if string.find(string.lower(char.Name),string.lower(key),1,true) then name=key; break end end end
		if name and not MOVES[name] then name=nil end
		return name or "Veil"
	end
	local function bind(char)
		if not char or char==H.Active then return end
		clear(H.Conns)
		H.Active=char
		local kType=resolveType(char); H.Type=kType; H.Moves=MOVES[kType] or MOVES.Veil
		local moves=H.Moves; local theme=THEME[kType] or Color3.fromRGB(168,85,247)
		local plr=Players:GetPlayerFromCharacter(char)
		H.S1.Total,H.S2.Total,H.Att.Total=moves.move1CD,moves.move2CD,moves.missCD
		H.S1.Until,H.S2.Until,H.Att.Until=0,0,0
		if H.Gui then
			H.KillerLbl.Text="Killer: "..(plr and (plr.DisplayName~="" and plr.DisplayName or plr.Name) or moves.name)
			H.PortraitStroke.Color=theme; H.PortraitStroke.Transparency=0
			if plr and plr.UserId>0 then H.Portrait.Image=("rbxthumb://type=AvatarHeadShot&id=%d&w=150&h=150"):format(plr.UserId) end
			H.Rows.S1.Icon.Image=moves.move1; H.Rows.S2.Icon.Image=moves.move2
			H.Rows.S1.Name.Text=moves.move1Name; H.Rows.S2.Name.Text=moves.move2Name
		end
		local hum=char:FindFirstChildOfClass("Humanoid")
		local animator=hum and hum:FindFirstChildOfClass("Animator")
		local function hookAnim(anim)
			track(anim.AnimationPlayed:Connect(function(trk)
				local id=(trk.Animation and trk.Animation.AnimationId) or ""
				local name=string.lower(trk.Name or "")
				local m1=moves.move1:match("%d+"); local m2=moves.move2:match("%d+")
				if (m1 and id:find(m1,1,true)) or name:find("flask") or name:find("spear") or name:find("chain") or name:find("wave") or name:find("mist") then
					triggerSkill1(moves.move1CD)
				elseif (m2 and id:find(m2,1,true)) or name:find("gas") or name:find("inject") or name:find("trap") or name:find("leap") or name:find("frenzy") or name:find("stalk") or name:find("reload") or name:find("pursuit") or name:find("mask") then
					triggerSkill2(moves.move2CD)
				elseif name:find("attack") or name:find("swing") or name:find("lunge") or name:find("slash") or id:find("113691709436161",1,true) then
					triggerAttack(moves.missCD)
				elseif trk.Priority==Enum.AnimationPriority.Action or trk.Priority==Enum.AnimationPriority.Action2 or trk.Priority==Enum.AnimationPriority.Action3 or trk.Priority==Enum.AnimationPriority.Action4 then
					triggerAttack(moves.missCD)
				end
			end))
		end
		if animator then hookAnim(animator) else track(char.DescendantAdded:Connect(function(d) if d:IsA("Animator") then hookAnim(d) end end)) end
		track(char.AttributeChanged:Connect(function(attr)
			local value=char:GetAttribute(attr)
			if (attr=="isBreakingPallet" or attr=="isBreaking") and value==true then triggerSafe("Breaking Pallet",2.16,GREEN)
			elseif attr=="isBreakingGen" and value==true then triggerSafe("Kicking Generator",1.90,AMBER)
			elseif attr=="isVaulting" and value==true then triggerSafe("Vaulting Window",1.525,Color3.fromRGB(6,182,212))
			elseif (attr=="IsStunned" or attr=="isTrueStunned") and value==true then triggerSafe("Pallet Stunned",3,RED)
			elseif attr=="isAttacking" or attr=="isLunging" then if value==true then triggerAttack(moves.missCD) end
			elseif attr=="ChainMove1CD" then if type(value)=="number" and value>0 then triggerSkill1(math.max(value,15)) end
			elseif attr=="PlacingTrap" and value==true then triggerSkill2(45) end
		end))
		local function hookWeapon(weapon)
			if not weapon then return end
			for _,desc in ipairs(weapon:GetDescendants()) do
				if desc:IsA("Trail") and desc:GetAttribute("SwingTrail") then
					track(desc:GetPropertyChangedSignal("Enabled"):Connect(function() if desc.Enabled then triggerAttack(moves.missCD) end end))
				end
			end
		end
		hookWeapon(char:FindFirstChild("Weapon"))
		track(char.ChildAdded:Connect(function(child) if child.Name=="Weapon" then hookWeapon(child) end end))
		track(workspace.ChildAdded:Connect(function(child)
			local name=string.lower(child.Name)
			if name:find("flask") then triggerSkill1(15) elseif name:find("spear") then triggerSkill1(30) elseif name:find("wave") then triggerSkill1(30) end
		end))
	end
	local function hookRemotes()
		clear(H.RemoteConns)
		local remotes=ReplicatedStorage:FindFirstChild("Remotes"); if not remotes then return end
		local function attach(remote,handler)
			if remote and remote:IsA("RemoteEvent") then table.insert(H.RemoteConns,remote.OnClientEvent:Connect(handler)) end
		end
		local killers=remotes:FindFirstChild("Killers")
		if killers then
			local cure=killers:FindFirstChild("Cure"); attach(cure and cure:FindFirstChild("VisualizeFlask"),function() triggerSkill1(15) end)
			local veil=killers:FindFirstChild("Veil"); attach(veil and veil:FindFirstChild("SpearState"),function(state) if state=="launch" or not state then triggerSkill1(30) end end)
			local butcher=killers:FindFirstChild("Butcher"); attach(butcher and butcher:FindFirstChild("ChainThrow"),function() triggerSkill1(15) end)
			local abyss=killers:FindFirstChild("Abysswalker"); attach(abyss and abyss:FindFirstChild("visualize"),function() triggerSkill1(30) end)
		end
		local attacks=remotes:FindFirstChild("Attacks")
		if attacks then for _,name in ipairs({"BasicAttack","Lunge","LungeDetect","AfterAttack","AttackLock"}) do attach(attacks:FindFirstChild(name),function() triggerAttack(1.5) end) end end
	end
	local accumulator=0
	local function render(dt)
		if not K.Enabled or not H.Gui then return end
		accumulator=accumulator+dt; if accumulator<.05 then return end; accumulator=0
		if not H.Active or not H.Active.Parent then
			H.Active=nil
			local killer=findKiller()
			if killer then bind(killer) else H.KillerLbl.Text="Killer: -"; H.DistLbl.Text="--m" end
		end
		local now=os.clock()
		if H.Toast and H.Toast.Visible and now>H.ToastUntil then H.Toast.Visible=false end
		local root=H.Active and H.Active:FindFirstChild("HumanoidRootPart")
		local mine=LP.Character and LP.Character:FindFirstChild("HumanoidRootPart")
		if root and mine then
			local distance=(root.Position-mine.Position).Magnitude
			H.DistLbl.Text=("%dm"):format(math.floor(distance))
			H.DistLbl.TextColor3=distance<25 and RED or (distance<50 and AMBER or GREEN)
		end
		paintRow(H.Rows.Attack,H.Att.Until-now,H.Att.Total)
		paintRow(H.Rows.S1,H.S1.Until-now,H.S1.Total)
		paintRow(H.Rows.S2,H.S2.Until-now,H.S2.Total)
		local remaining=H.Action.Until-now; local safe=H.Rows.Safe
		if H.Min then safe.Row.Visible=false
		elseif remaining>0 then
			safe.Row.Visible=true; safe.Name.Text=H.Action.Text; safe.Time.Text=("%.1fs"):format(remaining)
			safe.Time.TextColor3=H.Action.Color or GREEN; safe.BarBg.Visible=true
			safe.Bar.BackgroundColor3=H.Action.Color or GREEN
			safe.Bar.Size=UDim2.fromScale(math.clamp(remaining/math.max(.01,H.Action.Total),0,1),1)
		else safe.Row.Visible=false; safe.BarBg.Visible=false end
	end

	local stepConn
	function K.SetEnabled(value,legacyValue)
		local on=(type(value)=="table" and value==K) and legacyValue or value
		K.Enabled=(on==true)
		if K.Enabled then
			buildUI()
			hookRemotes()
			local killer=findKiller(); if killer then bind(killer) end
			if stepConn then stepConn:Disconnect() end
			stepConn=RunService.RenderStepped:Connect(render)
		else
			K.Destroy()
		end
		if H.PaintControls then H.PaintControls() end
	end
	function K.StopMonitoring()
		K.Enabled=false
		if stepConn then stepConn:Disconnect(); stepConn=nil end
		clear(H.Conns)
		clear(H.RemoteConns)
		H.Active=nil
		if H.PaintControls then H.PaintControls() end
		-- Keep the compact HUD alive so the Auto ON switch can turn monitoring back on.
	end
	function K.Destroy()
		K.StopMonitoring()
		clear(H.UIConns)
		if H.Gui then pcall(function() H.Gui:Destroy() end) end
		H.Gui,H.Frame=nil,nil
		table.clear(H.Rows)
	end
	return K
end)()

local K=State.KillerCD
-- HUD is controlled by the NexXhub Survivor toggle.
K.SetEnabled(false)



local KillerCDSection = CreateSection(SurvTab, "KILLER CD HUD", false)
CreateToggle(KillerCDSection, "Show CD Killer [Beta]", false, function(enabled)
    local stateStore = _G.NexXhub_KillerCDState
    local api = stateStore and stateStore.KillerCD
    if api and api.SetEnabled then
        api.SetEnabled(enabled)
    end
end)

local AutoParrySection = CreateSection(SurvTab, "AUTO PARRY", false)
CreateToggle(AutoParrySection, "Enable Auto Parry", false, function(state)
    AP.SetEnabled(state)
    if NexXhubState.RefreshParryButton then NexXhubState.RefreshParryButton() end
    ShowToast("Auto Parry", state and "Enabled" or "Disabled")
end)
CreateToggle(AutoParrySection, "Show Parry Button", false, function(v)
    NexXhub_SetFloatingButtonVisible(v)
end)
CreateSlider(AutoParrySection, "Parry Range", 5, 35, 14, " studs", function(v)
    AP.SetRange(math.floor(v + 0.5))
end)
CreateSlider(AutoParrySection, "Face Sensitivity", 0, 10, 9, "", function(v)
    AP.SetFaceSensitivity(math.floor(v + 0.5))
end)
CreateToggle(AutoParrySection, "Aggressive Mode", true, function(v)
    AP.SetAggressive(v)
end)
CreateToggle(AutoParrySection, "Anti Fake Parry", true, function(v)
    AP.SetAntiFake(v)
end)
CreateToggle(AutoParrySection, "Ping Compensation", true, function(v)
    AP.SetPingComp(v)
end)
CreateToggle(AutoParrySection, "Show Range Circle", true, function(v)
    AP.SetCircle(v)
end)


-- Killer FOV ditempatkan tepat di bawah pengaturan Auto Parry utama.
local KillerFOVSection = AutoParrySection

-- Create these panels here so their order is directly below Auto Parry.
local AutomationSection = CreateSection(SurvTab, "AUTO SKILL CHECK", false)
local TrapSkillSection = CreateSection(SurvTab, "AUTO SKILL CHECK TRAP", false)

local FastBandageSection = CreateSection("Survivor", "FAST BANDAGE", false)
CreateToggle(FastBandageSection, "Fast Bandage", false, function(enabled)
    local api = _G.NexXhub_FastBandage
    if api and api.FB_SetEnabled then
        api.FB_SetEnabled(enabled)
    end
    ShowToast("Fast Bandage", enabled and "Enabled" or "Disabled")
end)
CreateSlider(FastBandageSection, "Bandage Speed", 10, 200, 50, "", function(value)
    local api = _G.NexXhub_FastBandage
    if api and api.FB_SetSpeed then
        api.FB_SetSpeed(value)
    else
        _G.NexXhubBandageSpeed = value
    end
end, 0)



-- =========================================================
-- RIOT SHIELD (ported from VD_hypnosisrework_stage2.lua)
-- Integrated into the Survivor tab; existing NexXhub features
-- and UI sections are left unchanged.
-- =========================================================
local RiotShieldConfig = {
    Enabled = false,
    EnhancedSteering = true,
    RushSpeedMultiplier = 1.35,
}

local RiotShieldSection = CreateSection(SurvTab, "RIOT SHIELD", false)
CreateToggle(RiotShieldSection, "Riot Shield", false, function(state)
    RiotShieldConfig.Enabled = state == true
end)
CreateToggle(RiotShieldSection, "Enhanced Steering", true, function(state)
    RiotShieldConfig.EnhancedSteering = state == true
end)
CreateSlider(RiotShieldSection, "Rush Speed Multiplier", 1.00, 2.50, 1.35, "x", function(value)
    RiotShieldConfig.RushSpeedMultiplier = math.clamp(tonumber(value) or 1.35, 1.00, 2.50)
end, 2)

local function RiotShield_IsKiller()
    local char = LocalPlayer.Character
    local role = tostring(LocalPlayer:GetAttribute("Role") or (char and char:GetAttribute("Role")) or ""):lower()
    if role == "killer" then return true end
    local teamName = LocalPlayer.Team and LocalPlayer.Team.Name:lower() or ""
    return teamName:find("killer", 1, true) ~= nil
end

setConn("NexXhub_RiotShield", RunService.RenderStepped:Connect(function()
    if not RiotShieldConfig.Enabled or RiotShield_IsKiller() then return end

    local char = LocalPlayer.Character or workspace:FindFirstChild(LocalPlayer.Name)
    local hrp = char and (char:FindFirstChild("HumanoidRootPart") or char.PrimaryPart)
    local hum = char and char:FindFirstChildWhichIsA("Humanoid")
    if not char or not hrp or not hum or hum.Health <= 0 then return end

    local rushVel = hrp:FindFirstChild("RushVelocity")
    if not rushVel or not rushVel:IsA("LinearVelocity") then return end

    local enhancedSteer = RiotShieldConfig.EnhancedSteering
    local speedMult = tonumber(RiotShieldConfig.RushSpeedMultiplier) or 1.00
    if not enhancedSteer and speedMult <= 1.001 then return end

    local curCam = workspace.CurrentCamera
    local camCF = curCam and curCam.CFrame
    local camLook = camCF and camCF.LookVector or Vector3.zero
    local flatCamLook = Vector3.new(camLook.X, 0, camLook.Z)
    local moveDir = hum.MoveDirection
    local targetDir

    if moveDir.Magnitude > 0.1 then
        targetDir = Vector3.new(moveDir.X, 0, moveDir.Z).Unit
    elseif flatCamLook.Magnitude > 0.01 then
        targetDir = flatCamLook.Unit
    end

    if not targetDir then return end

    local currentMag = rushVel.VectorVelocity.Magnitude
    local baseSpeed = math.max(currentMag, 10)
    local finalSpeed = baseSpeed * math.clamp(speedMult, 1.00, 1.20)

    if enhancedSteer then
        rushVel.VectorVelocity = targetDir * finalSpeed
        hrp.CFrame = CFrame.lookAt(hrp.Position, hrp.Position + targetDir)
    elseif speedMult > 1.001 and currentMag > 0.5 then
        local currentDir = rushVel.VectorVelocity.Unit
        rushVel.VectorVelocity = currentDir * finalSpeed
    end
end))

-- AUTO SKILL CHECK (generator) — engine dari NUXX Hub (mode Legit / Instant + Legit on KS)
do
    local GuiService = game:GetService("GuiService")
    local VIM = game:GetService("VirtualInputManager")
    local UIS = game:GetService("UserInputService")
    local RS = game:GetService("RunService")
    local SC = { Enabled = false, Mode = "Legit", Busy = false, Connection = nil, AutoLegit = false, Forced = false, HiddenSince = nil, PrevRot = nil, LastPrompt = nil }
    local SC_TouchID = 8822
    local SC_ActionPath = "Survivor-mob.Controls.action.check"
    local SC_CENTER = 113.00
    local SC_CLICK_DELAY = 0
    local SC_HALF = 7
    local SC_RECHECK = 0.2
    local SC_RESET_HIDE = 1.5
    local SC_LEAD = 0
    local SC_ALIGN_WAIT = 0.06

    local function SC_PressSpace()
        local began = pcall(function()
            VIM:SendKeyEvent(true, Enum.KeyCode.Space, false, game)
        end)
        if began then task.wait(0.02) end
        pcall(function() VIM:SendKeyEvent(false, Enum.KeyCode.Space, false, game) end)
        return began
    end
    local function SC_GetActionTarget()
        local pGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
        if not pGui then return nil end
        local current = pGui
        for seg in string.gmatch(SC_ActionPath, "[^%.]+") do
            current = current and current:FindFirstChild(seg)
        end
        if current and current:IsA("GuiObject") and current.Visible then return current end

        -- Mobile UI hierarchy differs between game versions; search visible check buttons.
        local mob = pGui:FindFirstChild("Survivor-mob")
        local controls = mob and mob:FindFirstChild("Controls")
        local action = controls and controls:FindFirstChild("action")
        local candidate = action and action:FindFirstChild("check", true)
        if candidate and candidate:IsA("GuiObject") and candidate.Visible then return candidate end
        candidate = pGui:FindFirstChild("check", true)
        if candidate and candidate:IsA("GuiObject") and candidate.Visible then return candidate end
        return nil
    end
    local function SC_TriggerMobileButton()
        local b = SC_GetActionTarget()
        if not (b and b:IsA("GuiObject") and b.Visible and b.AbsoluteSize.X > 0 and b.AbsoluteSize.Y > 0) then
            return false
        end
        local p, sz = b.AbsolutePosition, b.AbsoluteSize
        local screenGui = b:FindFirstAncestorOfClass("ScreenGui")
        local inset = (screenGui and screenGui.IgnoreGuiInset) and Vector2.zero or GuiService:GetGuiInset()
        local cx, cy = p.X + (sz.X / 2) + inset.X, p.Y + (sz.Y / 2) + inset.Y
        local began
        if NexXhubState.BeginSyntheticTouch then
            began = NexXhubState.BeginSyntheticTouch(SC_TouchID, cx, cy)
        else
            began = pcall(function()
                VIM:SendTouchEvent(SC_TouchID, Enum.UserInputState.Begin.Value, cx, cy)
            end)
        end
        if began then task.wait(0.025) end
        if NexXhubState.EndSyntheticTouch then
            NexXhubState.EndSyntheticTouch(SC_TouchID, cx, cy)
        else
            pcall(function()
                VIM:SendTouchEvent(SC_TouchID, Enum.UserInputState.End.Value, cx, cy)
            end)
        end
        return began
    end
    local function SC_Click()
        local ok = UIS.TouchEnabled and SC_TriggerMobileButton() or SC_PressSpace()
        pcall(function()
            if NexXhubState.ReleaseSyntheticInputs then NexXhubState.ReleaseSyntheticInputs() end
        end)
        return ok
    end
    local function SC_LineShown()
        local pGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
        local prompt = pGui and pGui:FindFirstChild("SkillCheckPromptGui")
        if not prompt or prompt.Enabled == false then return false end
        local check = prompt:FindFirstChild("Check")
        local line = check and check:FindFirstChild("Line")
        return (check and check.Visible and line and line.Visible) and true or false
    end
    local function SC_LineInGoal(line, goal)
        local lr = line.Rotation % 360
        local gr = goal.Rotation % 360
        local sR = (gr + SC_CENTER - SC_HALF) % 360
        local eR = (gr + SC_CENTER + SC_HALF) % 360
        return (sR > eR and (lr >= sR or lr <= eR)) or (lr >= sR and lr <= eR)
    end
    local function SC_SetForced(v)
        if SC.Forced == v then return end
        SC.Forced = v
    end
    -- Intentionally do not alter Line.Rotation: the server validates the real skill-check timing.
    local function SC_Snap() end
    local function SC_Start()
        if SC.Connection then SC.Connection:Disconnect(); SC.Connection = nil end
        if SC.Extra then for _, c in ipairs(SC.Extra) do pcall(function() c:Disconnect() end) end; SC.Extra = nil end
        pcall(function() RS:UnbindFromRenderStep("Nexx_SCSnap") end)
        SC.LastClickAt = 0
        SC.Connection = RS.RenderStepped:Connect(function(dt)
            if not SC.Enabled then return end
            local pGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
            local prompt = pGui and (pGui:FindFirstChild("SkillCheckPromptGui", true)
                or pGui:FindFirstChild("SkillCheckPromptGui-con", true))
            local check = prompt and prompt:FindFirstChild("Check", true)
            if not check or not check.Visible then
                SC.PrevRot = nil
                SC.LastClickAt = 0
                SC.LastPrompt = nil
                if SC.Forced then
                    local now = os.clock()
                    if not SC.HiddenSince then SC.HiddenSince = now
                    elseif now - SC.HiddenSince >= SC_RESET_HIDE then SC_SetForced(false) end
                end
                return
            end
            SC.HiddenSince = nil
            local tp0, tg0 = check:FindFirstChild("TrapPerfect"), check:FindFirstChild("TrapGoal")
            if (tp0 and tp0.Visible) or (tg0 and tg0.Visible) then return end -- skill check trap ditangani card TRAP
            local line = check:FindFirstChild("Line")
            local goal = check:FindFirstChild("Goal")
            if not line or not goal then return end
            local mode = SC.Mode
            if SC.AutoLegit and SC.Forced then mode = "Legit" end
            local lr = line.Rotation % 360
            local gr = goal.Rotation % 360
            local prev = SC.PrevRot
            SC.PrevRot = lr
            if SC.Busy or SC.LastPrompt == check or os.clock() - (SC.LastClickAt or 0) < 0.18 then return end

            local sR = (gr + SC_CENTER - SC_HALF) % 360
            local eR = (gr + SC_CENTER + SC_HALF) % 360
            local inWindow = (sR > eR and (lr >= sR or lr <= eR)) or (lr >= sR and lr <= eR)
            local success = inWindow

            -- Legit may account for a frame-step crossing; Instant waits for the
            -- actual success window instead of spoofing Line.Rotation client-side.
            if mode == "Legit" and not success and prev and dt and dt > 0 then
                local step = ((lr - prev + 180) % 360) - 180
                if math.abs(step) < 120 then
                    local win = (gr + SC_CENTER) % 360
                    local d = ((win - prev + 180) % 360) - 180
                    if step >= 0 then success = d >= 0 and d <= step
                    else success = d <= 0 and d >= step end
                end
            end

            if success then
                SC.Busy = true
                SC.LastPrompt = check
                SC.LastClickAt = os.clock()
                task.spawn(function()
                    local clicked = false
                    local okClick, result = pcall(SC_Click)
                    clicked = okClick and result == true
                    pcall(function()
                        if NexXhubState.ReleaseSyntheticInputs then NexXhubState.ReleaseSyntheticInputs() end
                    end)
                    if not clicked then
                        warn("[NexXhub] Skill check input failed; synthetic input released.")
                    end
                    task.wait(0.08)
                    SC.Busy = false
                end)
            end
        end)
        setConn("Nexx_NuxxSkillCheck", SC.Connection)
    end
    local function SC_Stop()
        if SC.Connection then SC.Connection:Disconnect(); SC.Connection = nil end
        if SC.Extra then for _, c in ipairs(SC.Extra) do pcall(function() c:Disconnect() end) end; SC.Extra = nil end
        pcall(function() RS:UnbindFromRenderStep("Nexx_SCSnap") end)
        SC.Busy = false; SC.Forced = false; SC.HiddenSince = nil; SC.PrevRot = nil; SC.LastPrompt = nil
        pcall(function()
            if NexXhubState.ReleaseSyntheticInputs then NexXhubState.ReleaseSyntheticInputs() end
        end)
    end

    CreateToggle(AutomationSection, "Auto Skill Check", false, function(state)
        AutoSkill.Active = state
        SC.Enabled = state and true or false
        if SC.Enabled then SC_Start() else SC_Stop(); AS_ApplySpeed(false) end
    end)
    NexXhubState.CreateDropdown(AutomationSection, "Skillcheck Method", {"Legit", "Instant"}, "Legit", function(v)
        local m = type(v) == "table" and v[1] or v
        SC.Mode = (m == "Instant") and "Instant" or "Legit"
        if SC.Mode ~= "Instant" then SC.Forced = false end
    end)
    CreateToggle(AutomationSection, "Legit on KS", false, function(v)
        SC.AutoLegit = v and true or false
        if not v then SC.Forced = false end
    end)
end

-- Trap skill checks are handled separately from generator skill checks.
local TrapSkill = { Enabled = false, Mode = "Legit", Busy = false, LastLine = nil, LastPress = 0 }
setConn("Nexx_AutoTrapSkill", RunService.RenderStepped:Connect(function()
    if not TrapSkill.Enabled or TrapSkill.Busy then return end
    for _, guiName in ipairs({"SkillCheckPromptGui", "SkillCheckPromptGui-con"}) do
        local prompt = PGui2:FindFirstChild(guiName, true)
        if prompt and prompt.Enabled ~= false then
            local check = prompt:FindFirstChild("Check", true)
            if check and check.Visible then
                local line = check:FindFirstChild("Line", true)
                local target = check:FindFirstChild("TrapPerfect", true)
                if not (target and target.Visible) then target = check:FindFirstChild("TrapGoal", true) end
                if line and target and target.Visible then
                    local lr, tr = line.Rotation % 360, target.Rotation % 360
                    local shouldPress = false
                    local startAngle, endAngle = (tr + 102) % 360, (tr + 116) % 360
                    if TrapSkill.Mode == "Instant" then
                        -- Instant still waits for the server-valid target window.
                        shouldPress = (startAngle > endAngle and (lr >= startAngle or lr <= endAngle))
                            or (lr >= startAngle and lr <= endAngle)
                    else
                        shouldPress = AS_Crossed(TrapSkill.LastLine, lr, startAngle, endAngle)
                    end
                    TrapSkill.LastLine = lr
                    if shouldPress and os.clock() - TrapSkill.LastPress > 0.25 then
                        TrapSkill.Busy = true
                        TrapSkill.LastPress = os.clock()
                        task.spawn(function()
                            pcall(AS_PressSkill)
                            task.wait(TrapSkill.Mode == "Instant" and 0.35 or 0.08)
                            TrapSkill.Busy = false
                            TrapSkill.LastLine = nil
                        end)
                    end
                    return
                end
            end
        end
    end
    TrapSkill.LastLine = nil
end))
CreateToggle(TrapSkillSection, "Auto Skill Check Trap", false, function(v)
    TrapSkill.Enabled = v
    TrapSkill.LastLine = nil
    TrapSkill.Busy = false
end)
NexXhubState.CreateDropdown(TrapSkillSection, "Trap Skillcheck Method", {"Legit", "Instant"}, TrapSkill.Mode, function(mode)
    TrapSkill.Mode = mode
    TrapSkill.LastLine = nil
end)

CreateSlider(AutomationSection, "Skill Check Speed", 1, 1, 1, "x", function()
    -- Locked to server timing; client-only speed edits can desynchronize checks.
    AutoSkill.Speed = 1
    AutoSkill.SpeedTouched = false
end, 1)


CreateToggle(AutomationSection, "Hide Skill UI", false, function(state)
    AutoSkill.HideUI = state
    AS_HideUI()
end)

-- GOD MODE (dari NUXX Hub)
do
    local GodSection = CreateSection(SurvTab, "GOD MODE", false)
    local GodModeEnabled = false
    local GodModeThread = nil
    local function StopGodMode()
        GodModeEnabled = false
        if GodModeThread then pcall(task.cancel, GodModeThread); GodModeThread = nil end
    end
    local function StartGodMode()
        if GodModeThread then pcall(task.cancel, GodModeThread) end
        GodModeThread = task.spawn(function()
            while GodModeEnabled do
                local char = LocalPlayer.Character
                local hum = char and char:FindFirstChildOfClass("Humanoid")
                if hum then
                    pcall(function()
                        if hum.Health < hum.MaxHealth and hum.Health > 0 then hum.Health = hum.MaxHealth end
                    end)
                end
                task.wait(0.1)
            end
            GodModeThread = nil
        end)
    end
    CreateToggle(GodSection, "God Mode", false, function(state)
        GodModeEnabled = state
        if state then StartGodMode() else StopGodMode() end
    end)
end

-- ANTI FALL DAMAGE / NO FALL DAMAGE (dari NUXX Hub, hook remote Mechanics.Fall)
do
    local genv = getgenv()
    genv.NexxNoFall = genv.NexxNoFall or { On = false }
    local NF = genv.NexxNoFall
    NF.On = false
    if not genv.NexxNoFallHooked then
        genv.NexxNoFallHooked = true
        task.spawn(function()
            pcall(function()
                local mt = getrawmetatable and getrawmetatable(game)
                if not mt then genv.NexxNoFallHooked = false; return end
                local oldNamecall = mt.__namecall
                if setreadonly then setreadonly(mt, false) end
                mt.__namecall = newcclosure(function(self, ...)
                    if not checkcaller() and genv.NexxNoFall and genv.NexxNoFall.On then
                        if getnamecallmethod() == "FireServer" then
                            local ok, name = pcall(function() return self.Name end)
                            if ok and name == "Fall" then
                                local par = self.Parent
                                if par and par.Name == "Mechanics" then
                                    return nil
                                end
                            end
                        end
                    end
                    return oldNamecall(self, ...)
                end)
                if setreadonly then setreadonly(mt, true) end
            end)
        end)
    end
    local FallSection = CreateSection(SurvTab, "ANTI FALL DAMAGE", false)
    CreateToggle(FallSection, "Anti Fall Damage", false, function(v)
        NF.On = v and true or false
    end)
end

-- Manual Generator UI removed as requested.



-- Aim Lock Gun: isolated module with real FOV filtering, capped range and hold-to-aim.
do
    local GunAim = {
        Enabled = false, Holding = false, TargetMode = "Killer",
        Strength = 10, Predict = true, PredictStrength = 0.18,
        FOV = 100, LockDistance = 500, VisibilityCheck = false,
        AimPart = "HumanoidRootPart", Target = nil,
    }

    local GunAimConnection
    local CurrentGunButton
    local FOVGui, FOVCircle, FOVStroke

    local function GA_IsVisible(part)
        local cam = workspace.CurrentCamera
        if not cam or not part or not part.Parent then return true end
        local rp = RaycastParams.new()
        rp.FilterType = Enum.RaycastFilterType.Exclude
        rp.FilterDescendantsInstances = { LocalPlayer.Character }
        local origin = cam.CFrame.Position
        local result = workspace:Raycast(origin, part.Position - origin, rp)
        if not result then return true end
        return result.Instance:IsDescendantOf(part.Parent)
    end

    local function GA_GetButton()
        local current = LocalPlayer:FindFirstChild("PlayerGui")
        for segment in string.gmatch("Survivor-mob.Controls.Gui-mob", "[^%.]+") do
            current = current and current:FindFirstChild(segment)
        end
        return current
    end

    local function GA_IsValidPlayer(player)
        if player == LocalPlayer or not player.Character or not player.Team then return false end
        local teamName = string.lower(player.Team.Name or "")
        return string.find(teamName, "killer", 1, true) ~= nil
    end

    -- Returns the nearest valid target on screen and its screen-space distance.
    -- FOV is applied separately so the circle can show red/ purple accurately.
    local function GA_GetNearestCandidate()
        local cam = workspace.CurrentCamera
        if not cam then return nil, math.huge end
        local center = Vector2.new(cam.ViewportSize.X / 2, cam.ViewportSize.Y / 2)
        local closest, shortest = nil, math.huge
        for _, player in ipairs(Players:GetPlayers()) do
            if GA_IsValidPlayer(player) then
                local character = player.Character
                local part = character:FindFirstChild(GunAim.AimPart)
                local humanoid = character:FindFirstChildOfClass("Humanoid")
                if part and humanoid and humanoid.Health > 0 then
                    local worldDistance = (part.Position - cam.CFrame.Position).Magnitude
                    if worldDistance <= GunAim.LockDistance then
                        local screenPosition, onScreen = cam:WorldToViewportPoint(part.Position)
                        if onScreen then
                            local screenDistance = (Vector2.new(screenPosition.X, screenPosition.Y) - center).Magnitude
                            if screenDistance < shortest then
                                if GunAim.VisibilityCheck and not GA_IsVisible(part) then continue end
                                shortest, closest = screenDistance, part
                            end
                        end
                    end
                end
            end
        end
        return closest, shortest
    end

    local function GA_CreateFOV()
        if FOVGui and FOVGui.Parent then return end
        local playerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
        if not playerGui then return end
        FOVGui = Instance.new("ScreenGui")
        FOVGui.Name = "NexXhub_AimlockGun_FOV"
        FOVGui.ResetOnSpawn = false
        FOVGui.IgnoreGuiInset = true
        FOVGui.DisplayOrder = 999
        FOVGui.Enabled = false
        FOVGui.Parent = playerGui

        FOVCircle = Instance.new("Frame")
        FOVCircle.Name = "FOVCircle"
        FOVCircle.AnchorPoint = Vector2.new(0.5, 0.5)
        FOVCircle.Position = UDim2.fromScale(0.5, 0.5)
        FOVCircle.Size = UDim2.fromOffset(GunAim.FOV * 2, GunAim.FOV * 2)
        FOVCircle.BackgroundTransparency = 1
        FOVCircle.BorderSizePixel = 0
        FOVCircle.Parent = FOVGui
        local corner = Instance.new("UICorner")
        corner.CornerRadius = UDim.new(1, 0)
        corner.Parent = FOVCircle
        FOVStroke = Instance.new("UIStroke")
        FOVStroke.Thickness = 2
        FOVStroke.Transparency = 0
        FOVStroke.Color = Color3.fromRGB(255, 65, 65)
        FOVStroke.Parent = FOVCircle
    end

    local function GA_UpdateFOV(candidateDistance)
        GA_CreateFOV()
        if not FOVGui or not FOVCircle then return end
        local cam = workspace.CurrentCamera
        if not cam then FOVGui.Enabled = false; return end
        FOVCircle.Size = UDim2.fromOffset(GunAim.FOV * 2, GunAim.FOV * 2)
        FOVGui.Enabled = GunAim.Enabled
        if FOVStroke then
            FOVStroke.Color = Color3.fromRGB(255, 65, 65) -- always red
        end
    end

    local function GA_Start()
        if GunAimConnection then return end
        GunAimConnection = RunService.RenderStepped:Connect(function()
            if not GunAim.Enabled then
                GunAim.Target = nil
                if FOVGui then FOVGui.Enabled = false end
                return
            end
            local candidate, screenDistance = GA_GetNearestCandidate()
            GA_UpdateFOV(screenDistance)
            if not GunAim.Holding then
                GunAim.Target = nil
                return
            end
            if not candidate or screenDistance > GunAim.FOV then
                GunAim.Target = nil
                return
            end
            GunAim.Target = candidate
            local aimPosition = candidate.Position
            if GunAim.Predict then
                aimPosition = aimPosition + candidate.AssemblyLinearVelocity * GunAim.PredictStrength
            end
            local cam = workspace.CurrentCamera
            if cam then
                local strength = math.clamp(tonumber(GunAim.Strength) or 10, 1, 20)
                local alpha

                -- 1-10: gradual tracking; 11-15: strong lock; 16-20: near-instant to instant.
                if strength <= 10 then
                    alpha = strength * 0.055
                elseif strength <= 15 then
                    alpha = 0.55 + (strength - 10) * 0.07
                else
                    alpha = 0.90 + (strength - 15) * 0.02
                end

                cam.CFrame = cam.CFrame:Lerp(
                    CFrame.new(cam.CFrame.Position, aimPosition),
                    math.clamp(alpha, 0, 1)
                )
            end
        end)
    end

    UserInputService.InputBegan:Connect(function(input, gameProcessed)
        if gameProcessed then return end
        if input.UserInputType == Enum.UserInputType.MouseButton2 and GunAim.Enabled then
            GunAim.Holding = true
        end
    end)
    UserInputService.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton2 then
            GunAim.Holding = false
            GunAim.Target = nil
        end
    end)

    task.spawn(function()
        while true do
            task.wait(1)
            local button = GA_GetButton()
            if button and button ~= CurrentGunButton then
                CurrentGunButton = button
                button.InputBegan:Connect(function(input)
                    if (input.UserInputType == Enum.UserInputType.Touch
                        or input.UserInputType == Enum.UserInputType.MouseButton2) and GunAim.Enabled then
                        GunAim.Holding = true
                    end
                end)
                button.InputEnded:Connect(function(input)
                    if input.UserInputType == Enum.UserInputType.Touch
                        or input.UserInputType == Enum.UserInputType.MouseButton2 then
                        GunAim.Holding = false
                        GunAim.Target = nil
                    end
                end)
            end
        end
    end)

    NexXhubState.GunAimGun = GunAim
    NexXhubState.GunAimGunStart = GA_Start
end

local ToFSection = CreateSection(SurvTab, "SILENT AIM TOF", false)
CreateToggle(ToFSection, "Enable Silent Aim TOF", false, function(v)
    local api = getgenv().NexXhub_TOF
    if api then api.setEnabled(v) end
end)
CreateToggle(ToFSection, "Smart Predict", true, function(v)
    local api = getgenv().NexXhub_TOF
    if api then api.setSmartPredict(v) end
end)
CreateToggle(ToFSection, "Predict Move", false, function(v)
    local api = getgenv().NexXhub_TOF
    if api then api.setPredict(v) end
end)
CreateToggle(ToFSection, "ZigZag Predict", false, function(v)
    local api = getgenv().NexXhub_TOF
    if api then api.setZigZag(v) end
end)
CreateToggle(ToFSection, "Show Aim Laser", true, function(v)
    local api = getgenv().NexXhub_TOF
    if api then api.setShowLaser(v) end
end)
CreateSlider(ToFSection, "FOV Range", 10, 360, 360, "°", function(v)
    local api = getgenv().NexXhub_TOF
    if api then api.setFOV(v) end
end)
CreateSlider(ToFSection, "Lead Scale", 30, 300, 100, "%", function(v)
    local api = getgenv().NexXhub_TOF
    if api then api.setLeadScale(v) end
end)

-- ============================================================
-- TWIST OF FATE INSTANT CHARGE (ported from VD Hypnosis)
-- ============================================================
xpcall(function()
    local genv = (getgenv and getgenv()) or _G
    local TofIC = genv.NexxToFIC
    if type(TofIC) ~= "table" then
        TofIC = {}
        genv.NexxToFIC = TofIC
    end
    TofIC.Enabled = false
    TofIC.Enforce3 = true
    TofIC.AimSync = true
    TofIC.Unloaded = false

    local tofTuningModule, originalSteps, originalStepFor
    local lastAimHoldSync = 0

    local function ensureTofTuning()
        if tofTuningModule and tofTuningModule.STEPS then return tofTuningModule end
        local ok, tuning = pcall(function()
            local mods = ReplicatedStorage:FindFirstChild("Modules")
            local items = mods and mods:FindFirstChild("Items")
            local tof = items and items:FindFirstChild("TwistOfFate")
            local mod = tof and tof:FindFirstChild("TwistoffateTuning")
            return mod and require(mod) or nil
        end)
        if ok and tuning and tuning.STEPS then tofTuningModule = tuning end
        return tofTuningModule
    end

    local function patchClientUpvalue(targetVal)
        pcall(function()
            if not getgc or not debug or not debug.getupvalues or not debug.setupvalue then return end
            for _, obj in ipairs(getgc()) do
                if type(obj) == "function" and (not islclosure or islclosure(obj)) then
                    local info = debug.getinfo(obj)
                    if info and info.source and info.source:find("TwistoffateClient") then
                        local u = debug.getupvalues(obj)
                        for k, v in pairs(u) do
                            if (targetVal == 0 and v == 0.75) or (targetVal == 0.75 and v == 0) then
                                debug.setupvalue(obj, k, targetVal)
                            end
                        end
                    end
                end
            end
        end)
    end

    local function applyInstantCharge(enable)
        local mod = enable and ensureTofTuning() or tofTuningModule
        if not mod or not mod.STEPS then return end
        if enable then
            if not originalSteps then
                originalSteps = {}
                for i, step in ipairs(mod.STEPS) do
                    originalSteps[i] = { at = step.at, casual = step.casual, ranked = step.ranked, jam = step.jam, empty = step.empty }
                end
            end
            if not originalStepFor then originalStepFor = mod.stepFor end
            for _, step in ipairs(mod.STEPS) do
                step.at = 0
                step.casual = 0
                if step.ranked ~= nil then step.ranked = 0 end
                step.jam = 0
                step.empty = 0
            end
            mod.stepFor = function() return 3 end
            patchClientUpvalue(0)
        else
            if originalSteps then
                for i, step in ipairs(mod.STEPS) do
                    local o = originalSteps[i]
                    if o then
                        step.at = o.at
                        step.casual = o.casual
                        if step.ranked ~= nil then step.ranked = o.ranked end
                        step.jam = o.jam
                        step.empty = o.empty
                    end
                end
            else
                if mod.STEPS[1] then mod.STEPS[1].at = 0.75 mod.STEPS[1].casual = 0.75 mod.STEPS[1].jam = 0.4 mod.STEPS[1].empty = 0.8 end
                if mod.STEPS[2] then mod.STEPS[2].at = 1.8 mod.STEPS[2].casual = 1.8 mod.STEPS[2].jam = 0.2 mod.STEPS[2].empty = 0.65 end
                if mod.STEPS[3] then mod.STEPS[3].at = 3.0 mod.STEPS[3].casual = 3.0 mod.STEPS[3].jam = 0.0 mod.STEPS[3].empty = 0.5 end
            end
            if originalStepFor then
                mod.stepFor = originalStepFor
            else
                mod.stepFor = function(a1)
                    local v1 = 1
                    for i, j in ipairs(mod.STEPS) do
                        if j.at <= a1 then v1 = i end
                    end
                    return v1
                end
            end
            patchClientUpvalue(0.75)
        end
    end

    -- Forces stage 3 on the ToF "Fire" remote. Installed once per executor session;
    -- reads live config from genv.NexxToFIC so re-execution never stacks hooks.
    local function ensureTofNamecallHook()
        if genv.NexxToFICHooked then return end
        if type(hookmetamethod) ~= "function" or type(getnamecallmethod) ~= "function" then return end
        local wrapf = newcclosure or function(f) return f end
        local old
        local okHook = pcall(function()
            old = hookmetamethod(game, "__namecall", wrapf(function(self, ...)
                local method = getnamecallmethod()
                local cfg = genv.NexxToFIC
                if cfg and cfg.Enabled and cfg.Enforce3 and not cfg.Unloaded
                    and (method == "FireServer" or method == "fireServer")
                    and typeof(self) == "Instance" and self.Name == "Fire" then
                    local parent = self.Parent
                    if parent and parent.Name == "Twist of Fate" then
                        local args = { ... }
                        if #args >= 3 then
                            args[3] = 3
                            if setnamecallmethod then setnamecallmethod(method) end
                            return old(self, (table.unpack or unpack)(args))
                        end
                    end
                end
                if setnamecallmethod then setnamecallmethod(method) end
                return old(self, ...)
            end))
        end)
        if okHook and old ~= nil then genv.NexxToFICHooked = true end
    end

    local function tofHeartbeat()
        if not TofIC.Enabled then return end
        if TofIC.Enforce3 and not genv.NexxToFICHooked then ensureTofNamecallHook() end
        if not TofIC.AimSync then return end
        local now = os.clock()
        if now - lastAimHoldSync < 1.5 then return end
        lastAimHoldSync = now
        pcall(function()
            local char = LocalPlayer.Character
            if not char then return end
            local tof = char:FindFirstChild("Twist of Fate")
            if tof and tof:GetAttribute("tofState") == "ready" then
                local remotes = ReplicatedStorage:FindFirstChild("Remotes")
                local items = remotes and remotes:FindFirstChild("Items")
                local tofRemotes = items and items:FindFirstChild("Twist of Fate")
                local aimHold = tofRemotes and tofRemotes:FindFirstChild("AimHold")
                if aimHold and aimHold:IsA("RemoteEvent") then
                    -- Silent Aim TOF tracks AimHold FireServer calls; keep its real state untouched.
                    local ah = genv.NexXhub_TOF and genv.NexXhub_TOF.State and genv.NexXhub_TOF.State.AimHold
                    local prevHeld = ah and ah.held
                    aimHold:FireServer(tof, true)
                    if ah then ah.held = prevHeld end
                end
            end
        end)
    end

    local function setTofInstantCharge(state)
        TofIC.Enabled = state == true
        if TofIC.Enabled then
            ensureTofNamecallHook()
            setConn("Nexx_TofInstantCharge", RunService.Heartbeat:Connect(tofHeartbeat))
        else
            disconnect("Nexx_TofInstantCharge")
        end
        applyInstantCharge(TofIC.Enabled)
    end

    CreateToggle(ToFSection, "Twist of Fate Instant Charge", false, function(v)
        setTofInstantCharge(v)
    end)
    CreateToggle(ToFSection, "Enforce Stage 3", true, function(v)
        TofIC.Enforce3 = v == true
    end)
    CreateToggle(ToFSection, "Auto Aim-Hold Sync", true, function(v)
        TofIC.AimSync = v == true
    end)
end, function(e) logQuiet("[NexXhub] ToF Instant Charge error: " .. tostring(e)) end)



local AimlockGunSection = CreateSection(SurvTab, "AIMBOT SURVIVOR", false)
local AimlockGunConfig = NexXhubState.GunAimGun

CreateToggle(AimlockGunSection, "Enable Aimbot Survivor", false, function(v)
    AimlockGunConfig.Enabled = v
    if v and NexXhubState.GunAimGunStart then
        NexXhubState.GunAimGunStart()
    end
    if not v then
        AimlockGunConfig.Holding = false
        AimlockGunConfig.Target = nil
    end
    ShowToast("Aimbot Survivor", v and "Enabled — hold M2 / mobile attack" or "Disabled")
end)
-- Target mode is fixed to Killer; no target-mode selector is shown.
AimlockGunConfig.TargetMode = "Killer"
CreateSlider(AimlockGunSection, "FOV Radius", 50, 1000, 100, "px", function(v)
    AimlockGunConfig.FOV = v
end, 0)
CreateSlider(AimlockGunSection, "Lock Distance", 25, 1000, 500, " studs", function(v)
    AimlockGunConfig.LockDistance = math.clamp(tonumber(v) or 500, 25, 1000)
end, 0)
CreateSlider(AimlockGunSection, "Aim Smoothness", 1, 20, 10, "x", function(v)
    AimlockGunConfig.Strength = math.clamp(math.floor(tonumber(v) or 10), 1, 20)
end, 0)
CreateSlider(AimlockGunSection, "Prediction Strength", 0, 1, 0.18, "x", function(v)
    AimlockGunConfig.PredictStrength = v
end, 2)
-- Visibility check remains available internally but is hidden and defaults OFF.
AimlockGunConfig.VisibilityCheck = false

do
-- Pistol X Predict source integrated as NexXhub's complete Silent Aim TOF implementation.
local Players          = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local RunService       = game:GetService("RunService")

local LP        = Players.LocalPlayer
local unloaded  = false
local connections = {}
local function track(conn)
    table.insert(connections, conn)
    return conn
end

local function getTOFGunPart(ch)
    local tool = ch and ch:FindFirstChild("Twist of Fate", true)
    if not tool then return nil end
    local rightArm = tool:FindFirstChild("Right Arm", true)
    if rightArm then
        for _, name in ipairs({ "gun", "EmperorGun" }) do
            local gun = rightArm:FindFirstChild(name)
            if gun then
                if gun:IsA("BasePart") then return gun end
                local part = gun:FindFirstChildWhichIsA("BasePart", true)
                if part then return part end
            end
        end
    end
    if tool:IsA("BasePart") then return tool end
    return tool:FindFirstChildWhichIsA("BasePart", true)
end

local function getTOFLaserOrigin(ch)
    local gunPart = getTOFGunPart(ch)
    return gunPart and gunPart.Position or nil
end

local State = {}

-- ============================================================
-- MOTION (legacy predictor, dipakai kalau SmartPredict = false)
-- ============================================================
State.Motion = {}
do
    local M   = State.Motion
    local exp = math.exp
    function M.Regress(list, tn, window, tau)
        if not list then return nil end
        local sw, sdt, sdt2, n = 0, 0, 0, 0
        local sp, sdtp = Vector3.zero, Vector3.zero
        for i = #list, 1, -1 do
            local e = list[i]
            local dt = e.t - tn
            if dt < -window then break end
            local w = exp(dt / tau)
            sw   = sw   + w
            sdt  = sdt  + w * dt
            sdt2 = sdt2 + w * dt * dt
            sp   = sp   + e.p * w
            sdtp = sdtp + e.p * (w * dt)
            n    = n + 1
        end
        if n < 3 then return nil end
        local denom = sw * sdt2 - sdt * sdt
        if denom < 1e-9 then return nil end
        local slope = (sdtp * sw - sp * sdt) / denom
        local c     = (sp - slope * sdt) / sw
        return slope, c, n
    end
    function M.Estimate(list)
        if not list or #list < 4 then return nil end
        local tn = list[#list].t
        local vS = M.Regress(list, tn, 0.14, 0.07)
        local vL = M.Regress(list, tn, 0.40, 0.2)
        if not vS and not vL then return nil end
        if not vS then return vL, Vector3.zero, false end
        if not vL then return vS, Vector3.zero, false end
        local fs, fl = Vector3.new(vS.X, 0, vS.Z), Vector3.new(vL.X, 0, vL.Z)
        local reversal = fl.Magnitude > 2 and fs.Magnitude > 2 and fs:Dot(fl) < 0
        local vel = reversal and vS or (vS * 0.7 + vL * 0.3)
        local acc = (vS - vL) / 0.12
        if acc.Magnitude > 50 then acc = acc.Unit * 50 end
        return vel, acc, reversal
    end
end

-- ============================================================
-- HIGHLIGHT MARK
-- ============================================================
do
    local marks = {}
    local function setNameColor(char, color)
        pcall(function()
            local bb  = char and char:FindFirstChild("PE_Text")
            local box = bb and bb:FindFirstChild("Box")
            local row = box and box:FindFirstChild("NameRow")
            local lbl = row and row:FindFirstChild("NameText")
            if lbl and lbl:IsA("TextLabel") then lbl.TextColor3 = color end
        end)
    end
    local function clear(key)
        local m = marks[key]
        if not m then return end
        marks[key] = nil
        if m.highlight then pcall(function() m.highlight:Destroy() end) end
        if m.char then
            local stillMarked, activeColor = false, nil
            for _, other in pairs(marks) do
                if other.char == m.char then
                    stillMarked = true
                    activeColor = other.color
                    break
                end
            end
            if stillMarked then
                setNameColor(m.char, activeColor or Color3.fromRGB(255, 40, 40))
            else
                setNameColor(m.char, Color3.fromRGB(240, 240, 248))
            end
        end
    end
    State.ClearMark = clear
    State.SetMark = function(key, char, color)
        if not char or not char.Parent then return clear(key) end
        local m = marks[key]
        if m and m.char == char and m.highlight and m.highlight.Parent == char then
            m.highlight.FillColor         = color
            m.highlight.OutlineColor      = Color3.new(1, 1, 1)
            m.highlight.FillTransparency  = 0
            m.highlight.OutlineTransparency = 0
            m.color = color
            setNameColor(char, color)
            return
        end
        clear(key)
        local hl = Instance.new("Highlight")
        hl.Name    = "NexXhub_TargetHighlight_" .. tostring(key)
        hl.Adornee = char
        hl.FillColor    = color
        hl.OutlineColor = Color3.new(1, 1, 1)
        hl.FillTransparency    = 0
        hl.OutlineTransparency = 0
        hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
        hl.Parent    = char
        setNameColor(char, color)
        marks[key] = { char = char, highlight = hl, color = color }
    end
end

-- ============================================================
-- AIM HOLD (FireServer sniffer)
-- ============================================================
State.AimHold = { held = false, ok = false, tried = false }
do
    local AH  = State.AimHold
    local old
    AH.Install = function()
        if AH.tried then return end
        AH.tried = true
        if type(hookmetamethod) ~= "function" or type(getnamecallmethod) ~= "function" then return end
        local wrapf = newcclosure or function(f) return f end
        local ok = pcall(function()
            old = hookmetamethod(game, "__namecall", wrapf(function(self, ...)
                local method = getnamecallmethod()
                if setnamecallmethod then setnamecallmethod(method) end
                if not unloaded and method == "FireServer" and typeof(self) == "Instance"
                   and self.Name == "AimHold" and self.ClassName == "RemoteEvent" then
                    local v = select(2, ...)
                    if type(v) == "boolean" then AH.held = v end
                end
                if setnamecallmethod then setnamecallmethod(method) end
                return old(self, ...)
            end))
        end)
        AH.ok = ok and old ~= nil
    end
end

-- ============================================================
-- TOF SETTINGS
-- ============================================================
State.TOFSilent = {
    Enabled    = false,
    FOV        = 360,
    Predict    = false,
    ZigZag     = false,
    LeadScale  = 100,
    ShowCircle = false,
    ShowLaser  = true,
    -- ===== SMART PREDICT =====
    SmartPredict = true,   -- master: pakai sistem baru (fallback ke lama kalau false)
    UseSnap      = true,   -- pakai snapshot server (NetRemote) untuk velocity akurat
    UseTravel    = true,   -- belajar waktu terbang peluru otomatis
    WallCheck    = true,   -- clamp lead kalau ketemu dinding
    Windup       = 0.05,   -- jeda dasar sebelum learning aktif
    LineSmooth   = 70,     -- 0 = mentah, 100 = halus (garis preview saja)
}

-- ============================================================
-- SMART PREDICTION MODULE
-- ============================================================
State.SmartPredict = (function()
    local T  = State.TOFSilent
    local SP = {}

    -- VD = Value Data: nilai yang dipelajari otomatis dari tembakan asli
    local VD = {
        TOF_HitGainN    = 1,     -- gain lead jarak dekat
        TOF_HitGainM    = 1,     -- gain lead jarak sedang
        TOF_HitGainF    = 1,     -- gain lead jarak jauh
        TOF_TravelK     = 0.5,   -- faktor waktu terbang
        TOF_BulletSpeed = 800,   -- kecepatan peluru (auto-update dari server)
        TOF_DelayAuto   = nil,   -- delay tembak terpelajari (nil = belum)
    }
    SP.VD = VD

    local Track   = setmetatable({}, { __mode = "k" })
    local SnapBuf = {}
    local Shot    = nil
    local LastPred, LastReal = nil, nil
    local RawMode = false
    local LastVel, LastMult, LastBase, LastVB = nil, 1, 0, 800

    function SP.Ping()
        local p = 0.08
        pcall(function() p = math.clamp(LP:GetNetworkPing(), 0, 0.35) end)
        return p
    end

    function SP.Delay()
        if tonumber(VD.TOF_DelayAuto) then
            return math.clamp(VD.TOF_DelayAuto, 0.05, 1.5)
        end
        return (tonumber(T.Windup) or 0.05) + SP.Ping() * 0.8
    end

    local function Band(d) return d < 15 and "N" or (d < 35 and "M" or "F") end
    SP.Band = Band

    function SP.ArcDisp(vel, omega, Tm)
        local N, dt = 6, Tm / 6
        local rot = CFrame.Angles(0, omega * dt, 0)
        local pos, dir = Vector3.zero, vel
        for _ = 1, N do
            pos = pos + dir * dt
            dir = rot:VectorToWorldSpace(dir)
        end
        return pos
    end

    function SP.ConfEff(S)
        if math.abs(S.omega or 0) > 0.35 then return math.max(S.conf, 0.6) end
        return S.conf
    end

    -- ---------- VisualizeBullet hook: belajar delay & gain ----------
    local hooked = setmetatable({}, { __mode = "k" })
    local function HookBullet(r)
        if hooked[r] then return end
        hooked[r] = true
        r.OnClientEvent:Connect(function(origin, endp, spd)
            local sh = Shot
            if not sh or sh.used or typeof(origin) ~= "Vector3" or typeof(endp) ~= "Vector3" then return end
            local dt = os.clock() - sh.t
            if dt < 0.05 or dt > 1.6 then return end
            local ch  = LP.Character
            local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
            if not hrp or (origin - hrp.Position).Magnitude > 15 then return end
            sh.used = true
            if type(spd) == "number" and spd > 5 then VD.TOF_BulletSpeed = spd end
            local cur = tonumber(VD.TOF_DelayAuto)
            VD.TOF_DelayAuto = cur and (cur + (dt - cur) * 0.3) or dt
            if sh.real and sh.aim and sh.tc and sh.vel then
                task.delay(0.1, function()
                    local root = sh.tc:FindFirstChild("HumanoidRootPart") or sh.tc:FindFirstChild("Torso")
                    if not (root and root.Parent) then return end
                    local real, aim = sh.real, sh.aim
                    local L  = Vector3.new(aim.X - real.X, 0, aim.Z - real.Z)
                    local D  = Vector3.new(root.Position.X - real.X, 0, root.Position.Z - real.Z)
                    local vh = Vector3.new(sh.vel.X, 0, sh.vel.Z)
                    if L.Magnitude <= 2 or vh.Magnitude <= 2 or D.Magnitude < 0.5 then return end
                    if D:Dot(vh) <= 0 or D.Unit:Dot(vh.Unit) < 0.6 then return end
                    local vb = sh.vb or 200
                    local travel = (sh.d or 0) / vb
                    if T.UseTravel and travel >= 0.1 then
                        local tTrue = D:Dot(vh) / vh:Dot(vh)
                        local tUsed = tTrue / math.max(sh.mult or 1, 0.2)
                        local kTrue = (tUsed - (sh.base or 0)) / travel
                        local k = tonumber(VD.TOF_TravelK) or 0.5
                        VD.TOF_TravelK = math.clamp(k + (math.clamp(kTrue, 0, 2.5) - k) * 0.25, 0, 2.5)
                    else
                        local ratio = math.clamp(D:Dot(L) / L:Dot(L), 0, 2.5)
                        local key = "TOF_HitGain" .. (sh.band or "M")
                        local g = tonumber(VD[key]) or 1
                        VD[key] = math.clamp(g + (g * ratio - g) * 0.3, 0.3, 2)
                    end
                end)
            end
        end)
    end

    task.spawn(function()
        local rs = game:GetService("ReplicatedStorage")
        local function try(d)
            if d.Name == "VisualizeBullet"
               and (d:IsA("RemoteEvent") or d.ClassName == "UnreliableRemoteEvent") then
                pcall(HookBullet, d)
            end
        end
        for _, d in ipairs(rs:GetDescendants()) do try(d) end
        rs.DescendantAdded:Connect(try)
    end)

    -- ---------- NetRemote snapshot (posisi server ~30Hz) ----------
    task.spawn(function()
        local rs = game:GetService("ReplicatedStorage")
        local r = rs:WaitForChild("Remotes", 15)
        r = r and r:WaitForChild("Mechanics", 15)
        r = r and r:WaitForChild("NetRemote", 15)
        if not r then return end
        r.OnClientEvent:Connect(function(pkt)
            if not (T.SmartPredict and T.UseSnap) then return end
            if type(pkt) ~= "table" or pkt.kind ~= "Snapshot" then return end
            local dd = pkt.data
            if type(dd) ~= "table" or type(dd.players) ~= "table" or type(dd.t) ~= "number" then return end
            local nowc = os.clock()
            for _, pe in pairs(dd.players) do
                if type(pe) == "table" and typeof(pe.pos) == "Vector3" and type(pe.id) == "number" then
                    local e = SnapBuf[pe.id]
                    if not e then e = { s = {} }; SnapBuf[pe.id] = e end
                    local sb = e.s
                    local last = sb[#sb]
                    if not last or dd.t > last.ts then
                        if last and (pe.pos - last.pos).Magnitude / math.max(dd.t - last.ts, 0.001) > 250 then
                            e.s = {}; sb = e.s
                        end
                        sb[#sb + 1] = { ts = dd.t, pos = pe.pos, tl = nowc }
                        while #sb > 24 do table.remove(sb, 1) end
                    end
                end
            end
        end)
    end)

    function SP.GetSnap(char)
        local pl = char and Players:GetPlayerFromCharacter(char)
        local e  = pl and SnapBuf[pl.UserId]
        if not e then return nil end
        local sb, n = e.s, #(e.s)
        if n < 3 then return nil end
        local last = sb[n]
        if os.clock() - last.tl > 0.4 then return nil end
        local function seg(t0, t1)
            local a, b
            for i = 1, n do
                local x   = sb[i]
                local age = last.ts - x.ts
                if age >= t0 and age <= t1 then
                    if not a then a = x end
                    b = x
                end
            end
            if a and b and b.ts - a.ts >= 0.07 then
                local v = (b.pos - a.pos) / (b.ts - a.ts)
                return Vector3.new(v.X, 0, v.Z), v.Y
            end
        end
        local w0, vy = seg(0, 0.15)
        if not w0 then return nil end
        local vNow = seg(0, 0.1)
        local vs = vNow or w0
        if vs.Magnitude < 1 then vs = Vector3.zero end
        local w1, w2 = seg(0.15, 0.3), seg(0.3, 0.45)
        local conf, omega = 1, 0
        local function turn(a, b)
            if not (a and b) or a.Magnitude < 2 or b.Magnitude < 2 then return nil end
            local phi = math.atan2(a.Z, a.X) - math.atan2(b.Z, b.X)
            if phi > math.pi then phi = phi - 2*math.pi elseif phi < -math.pi then phi = phi + 2*math.pi end
            return phi
        end
        local flips = 0
        if w0 and w1 and w0.Magnitude > 2 and w1.Magnitude > 2 and w0.Unit:Dot(w1.Unit) < 0.2 then flips = flips + 1 end
        if w1 and w2 and w1.Magnitude > 2 and w2.Magnitude > 2 and w1.Unit:Dot(w2.Unit) < 0.2 then flips = flips + 1 end
        if flips >= 2 then
            local net = seg(0, 0.45)
            vs = net or Vector3.zero
            if vs.Magnitude < 1.5 then vs = Vector3.zero end
            return { pos = last.pos, tl = last.tl, vel = vs, vy = vy or 0, conf = 0.6, omega = 0 }
        end
        local p1, p2 = turn(w1, w0), turn(w2, w1)
        if p1 and p2 and math.abs(p1) > 0.08 and math.abs(p2) > 0.08 then
            if p1 * p2 > 0 then
                omega = math.clamp((p1 + p2) / 2 / 0.15, -8, 8)
            else
                conf = 0.5
            end
        end
        return { pos = last.pos, tl = last.tl, vel = vs, vy = vy or 0, conf = conf, omega = omega }
    end

    function SP.SampleVel(char)
        local root = char and (char:FindFirstChild("HumanoidRootPart") or char:FindFirstChild("Torso"))
        if not (root and root:IsA("BasePart")) then return end
        local S = Track[char]
        if not S then
            S = { s = {}, pend = {}, mAuto = 1, conf = 1, omega = 0,
                  vShort = Vector3.zero, lead = Vector3.zero, leadT = 0, lastPend = 0 }
            Track[char] = S
        end
        local now, pos = os.clock(), root.Position
        local s = S.s
        local last = s[#s]
        if last then
            if now - last.t < 0.004 then return end
            if (pos - last.pos).Magnitude / (now - last.t) > 200 then
                S.s = {}; S.pend = {}; S.lead = Vector3.zero; s = S.s
            end
        end
        s[#s + 1] = { t = now, pos = pos }
        while #s > 2 and now - s[1].t > 0.45 do table.remove(s, 1) end

        local function seg(t0, t1)
            local a, b
            for i = 1, #s do
                local e = s[i]
                if e.t >= now - t1 and e.t <= now - t0 then
                    if not a then a = e end
                    b = e
                end
            end
            if a and b and b.t - a.t >= 0.04 then
                local v = (b.pos - a.pos) / (b.t - a.t)
                return Vector3.new(v.X, 0, v.Z), v.Y
            end
        end
        local vs, vy = seg(0, 0.15)
        vs = vs or Vector3.zero
        S.vy = vy or 0
        if vs.Magnitude < 1 then vs = Vector3.zero end
        local vl = seg(0.15, 0.4)
        local conf = 1
        if vl and vs.Magnitude > 1 and vl.Magnitude > 1 then
            conf = math.clamp(vs.Unit:Dot(vl.Unit), 0.25, 1)
        end
        S.vShort, S.conf = vs, conf
        if vl and vs.Magnitude > 2 and vl.Magnitude > 2 then
            local phi = math.atan2(vl.Z, vl.X) - math.atan2(vs.Z, vs.X)
            if phi > math.pi then phi = phi - 2*math.pi elseif phi < -math.pi then phi = phi + 2*math.pi end
            S.omega = S.omega * 0.5 + math.clamp(phi / 0.2, -8, 8) * 0.5
        else
            S.omega = S.omega * 0.8
        end

        S.vIn, S.stopping, S.air = nil, false, false
        local hum = char:FindFirstChildOfClass("Humanoid")
        if hum then
            local md  = hum.MoveDirection
            local mdh = Vector3.new(md.X, 0, md.Z)
            if mdh.Magnitude > 0.1 then
                if not S.hadInput then S.inT0 = now; S.holdT0 = now end
                local dirNow = mdh.Unit
                if S.inDir and S.inDir:Dot(dirNow) < 0.9 then S.inT0 = now end
                S.inDir = dirNow
                S.hadInput = true
                local wsNow = hum.WalkSpeed
                if wsNow > 0 and (now - (S.holdT0 or now)) > 0.15 and vs.Magnitude < 0.3 * wsNow then
                    if not S.blocked then S.blocked = true; S.blockDir = dirNow end
                elseif wsNow > 0 and vs.Magnitude >= 0.5 * wsNow then
                    S.blocked = false
                end
                if vs.Magnitude > 2 then S.mdWorks = true end
                if vs.Magnitude > 2 then
                    S.vIn = mdh.Unit * vs.Magnitude
                elseif hum.WalkSpeed > 0 then
                    S.vIn = mdh.Unit * hum.WalkSpeed * 0.6
                end
            else
                S.hadInput = false
                S.blocked, S.inDir = false, nil
                if S.mdWorks then S.stopping = true end
            end
            local okf, fm = pcall(function() return hum.FloorMaterial end)
            S.air = okf and fm == Enum.Material.Air
        end

        -- SMART: bandingkan prediksi vs posisi nyata → belajar multiplier
        local pend = S.pend
        if T.SmartPredict then
            if vs.Magnitude > 2 and conf > 0.7 and now - S.lastPend > 0.06 and #pend < 24 then
                local tau = SP.Delay()
                S.lastPend = now
                pend[#pend + 1] = { due = now + tau, base = pos, vl = vs * tau }
            end
            local i = 1
            while i <= #pend do
                local pd = pend[i]
                if now >= pd.due then
                    local disp = pos - pd.base
                    disp = Vector3.new(disp.X, 0, disp.Z)
                    local den = pd.vl:Dot(pd.vl)
                    if den > 1 then
                        local m = math.clamp(disp:Dot(pd.vl) / den, 0, 2.5)
                        S.mAuto = S.mAuto + (m - S.mAuto) * 0.12
                    end
                    table.remove(pend, i)
                else
                    i = i + 1
                end
            end
        elseif #pend > 0 then
            S.pend = {}
        end
    end

    -- Inti prediksi. Return aimPos (Vector3) atau nil (target diam / dekat).
    function SP.Compute(t, tc, op, d)
        LastReal, LastPred = nil, nil
        if not (T.SmartPredict and tc) then return nil end

        SP.SampleVel(tc)
        local S = Track[tc]
        if not S then return nil end

        local SN   = T.UseSnap and SP.GetSnap(tc) or nil
        local hrpR = tc:FindFirstChild("HumanoidRootPart")
        if SN and (not hrpR or (SN.pos - hrpR.Position).Magnitude > 50) then SN = nil end
        if SN then
            S.vShort, S.vy, S.omega, S.conf = SN.vel, SN.vy, SN.omega, SN.conf
        end

        local vel  = S.vShort or Vector3.zero
        local nowc = os.clock()
        if S.vIn then
            local startingUp = S.inT0 and (nowc - S.inT0) < 0.25
            local exiting = S.blocked and S.blockDir and S.vIn.Magnitude > 0.1
                and S.vIn.Unit:Dot(S.blockDir) < 0.85
            if exiting then
                vel = S.vIn.Unit * math.max(vel.Magnitude, S.vIn.Magnitude * 0.8)
            elseif startingUp or vel.Magnitude >= 0.5 * S.vIn.Magnitude then
                vel = vel:Lerp(S.vIn, startingUp and 0.6 or 0.5)
            end
        elseif S.stopping then
            vel = vel * 0.3
        end

        local vy = S.vy or 0
        if not (vel.Magnitude > 1 or (S.air and math.abs(vy) > 1)) then
            S.lead  = Vector3.zero
            S.leadT = nowc
            return nil
        end

        -- dekat: tidak perlu lead
        if d < 5 then
            S.lead  = Vector3.zero
            S.leadT = nowc
            return nil
        end

        local tp = t.Position
        local mult = math.clamp(
            math.clamp(S.mAuto, 0.2, 1.8) * SP.ConfEff(S)
                * (tonumber(VD["TOF_HitGain" .. SP.Band(d)]) or 1),
            0.3, 1.6
        )

        local base = SP.Delay()
        local vb   = math.max(tonumber(VD.TOF_BulletSpeed) or 800, 50)
        local kT   = T.UseTravel and math.clamp(tonumber(VD.TOF_TravelK) or 0.5, 0, 2.5) or 0
        local om   = S.omega or 0
        local ex, snapOff, realBase = 0, Vector3.zero, tp
        if SN then
            ex = math.clamp(os.clock() - SN.tl, 0, 0.15)
            local off = hrpR and (tp - hrpR.Position) or Vector3.zero
            realBase = SN.pos + off
            snapOff  = realBase - tp
        end

        local function leadFor(dl0)
            local dl = dl0 + ex
            local ld = vel * dl * mult
            if vel.Magnitude > 2 and math.abs(om) > 0.35 then
                local lim = math.rad(100) / math.max(dl, 0.05)
                local omE = math.clamp(om * 0.7, -lim, lim)
                ld = SP.ArcDisp(vel, omE, dl) * mult
            end
            local cap = math.clamp(math.max(d * 0.6, vel.Magnitude * dl * mult * 1.2), 3, 120)
            if ld.Magnitude > cap then ld = ld.Unit * cap end
            return ld
        end

        local delay = base + kT * d / vb
        local lead  = leadFor(delay)
        if kT > 0 then
            for _ = 1, 2 do
                delay = base + kT * (tp + lead - op).Magnitude / vb
                lead  = leadFor(delay)
            end
        end

        -- prediksi vertikal (lompat / jatuh)
        local dy = 0
        if S.air then
            dy = vy * delay - 0.5 * workspace.Gravity * delay * delay
            local okr, hit = pcall(function()
                local rp2 = RaycastParams.new()
                rp2.FilterType = Enum.RaycastFilterType.Exclude
                rp2.FilterDescendantsInstances = { tc, LP.Character }
                return workspace:Raycast(tp, Vector3.new(0, -300, 0), rp2)
            end)
            if okr and hit then dy = math.max(dy, -((tp.Y - hit.Position.Y) - 1)) end
            dy = math.clamp(dy, -40, 25)
        end

        -- clamp di dinding (target tidak bisa menembus)
        if T.WallCheck then
            local lh = Vector3.new(lead.X, 0, lead.Z)
            if lh.Magnitude > 1.5 then
                local okw, wh = pcall(function()
                    local rp3 = RaycastParams.new()
                    rp3.FilterType = Enum.RaycastFilterType.Exclude
                    rp3.RespectCanCollide = true
                    local ex2 = { tc, LP.Character }
                    for _, pl2 in ipairs(Players:GetPlayers()) do
                        if pl2.Character then ex2[#ex2 + 1] = pl2.Character end
                    end
                    rp3.FilterDescendantsInstances = ex2
                    return workspace:Raycast(realBase, lh, rp3)
                end)
                if okw and wh then
                    local wd = math.max((wh.Position - realBase).Magnitude - 1.2, 0)
                    lead = lh.Unit * math.min(wd, lh.Magnitude) + Vector3.new(0, lead.Y, 0)
                end
            end
        end

        lead = lead + snapOff
        lead = Vector3.new(lead.X, dy + snapOff.Y, lead.Z)
        LastReal = realBase
        LastVel, LastMult, LastBase, LastVB = vel, mult, base, vb

        -- smoothing untuk garis preview
        local dt = math.clamp(nowc - S.leadT, 0, 0.2)
        S.leadT = nowc
        local sm   = math.clamp((tonumber(T.LineSmooth) or 70) / 100, 0, 1)
        local rate = 80 * (1 - sm) + 8 * sm
        S.lead = S.lead:Lerp(lead, math.clamp(dt * rate, 0.05, 1))
        local aimPos = tp + (RawMode and lead or S.lead)

        LastPred = {
            tc = tc, real = LastReal or tp, aim = aimPos, band = SP.Band(d),
            vel = LastVel, mult = LastMult, base = LastBase, d = d, vb = LastVB,
        }
        return aimPos
    end

    function SP.RecordShot()
        local lp = LastPred
        if not lp then return end
        Shot = {
            t = os.clock(), tc = lp.tc, real = lp.real, aim = lp.aim, band = lp.band,
            vel = lp.vel, mult = lp.mult, base = lp.base, d = lp.d, vb = lp.vb, used = false,
        }
    end

    function SP.SetRawMode(v) RawMode = v == true end
    SP.Track = Track

    -- sampling kontinu (biar history siap walau belum aiming)
    track(RunService.Heartbeat:Connect(function()
        if unloaded or not T.SmartPredict then return end
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LP and p.Character then SP.SampleVel(p.Character) end
        end
    end))

    return SP
end)()

-- ============================================================
-- SILENT AIM (dengan SmartPredict terintegrasi)
-- ============================================================
State.SilentObj = (function()
    local T   = State.TOFSilent
    local obj = {}
    local effects, original
    local installing = false

    local killerCache, killerCacheAt = nil, 0
    local function killerChar()
        local now = os.clock()
        if killerCache and killerCache.Parent and now - killerCacheAt < 0.5 then return killerCache end
        killerCacheAt = now
        killerCache = nil
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LP and p.Character then
                local team = p.Team and string.lower(p.Team.Name) or ""
                if string.find(team, "killer", 1, true) or p.Character:FindFirstChild("Lookscriptkiller", true) then
                    killerCache = p.Character
                    return killerCache
                end
            end
        end
        return nil
    end

    local function targetPart(ch)
        local pick = T.AimPart
        if pick == "Head" then
            local h = ch:FindFirstChild("Head")
            if h then return h end
        elseif pick == "HumanoidRootPart" then
            local r = ch:FindFirstChild("HumanoidRootPart")
            if r then return r end
        end
        return ch:FindFirstChild("UpperTorso") or ch:FindFirstChild("Torso") or ch:FindFirstChild("HumanoidRootPart")
    end

    local function hasTOF(ch)
        if not ch then return false end
        if ch:FindFirstChild("Twist of Fate") then return true end
        local eq = string.lower(tostring(LP:GetAttribute("EquippedItem") or ""))
        return eq:find("twist", 1, true) ~= nil or eq:find("fate", 1, true) ~= nil
    end

    local function muzzle(ch)
        return getTOFLaserOrigin(ch)
    end

    -- konstanta legacy predictor
    local PROJ_SPEED     = 800
    local INTERP_DELAY   = 0.05
    local HISTORY_KEEP   = 1.4
    local VEL_CAP        = 60
    local Y_VEL_CLAMP    = 14
    local TELEPORT_STEP  = 12
    local history = setmetatable({}, { __mode = "k" })

    local function record(part, now)
        local list = history[part]
        if not list then list = {}; history[part] = list end
        local pos  = part.Position
        local last = list[#list]
        if last and (pos - last.p).Magnitude > TELEPORT_STEP then table.clear(list) end
        list[#list + 1] = { t = now, p = pos }
        while #list > 2 and now - list[1].t > HISTORY_KEEP do table.remove(list, 1) end
    end

    local function limitVel(v)
        v = Vector3.new(v.X, math.clamp(v.Y, -Y_VEL_CLAMP, Y_VEL_CLAMP), v.Z)
        if v.Magnitude > VEL_CAP then v = v.Unit * VEL_CAP end
        return v
    end
    local function flat(v) return Vector3.new(v.X, 0, v.Z) end

    local function latencyLead()
        local ok, ping = pcall(function() return LP:GetNetworkPing() end)
        local rtt = (ok and type(ping) == "number" and ping > 0) and math.clamp(ping, 0.02, 0.4) or 0.08
        return (rtt + INTERP_DELAY) * 0.8
    end

    -- legacy recorder (dipakai kalau SmartPredict = false dan Predict/ZigZag on)
    track(RunService.Heartbeat:Connect(function()
        if unloaded or not (T.Enabled and not T.SmartPredict and (T.Predict or T.ZigZag)) then return end
        local kc = killerChar()
        local part = kc and targetPart(kc)
        if part then record(part, os.clock()) end
    end))

    local function observedVel(part)
        local list = history[part]
        if not list or #list < 3 then return nil end
        if os.clock() - list[#list].t > 0.15 then return nil end
        return State.Motion.Regress(list, list[#list].t, 0.14, 0.07)
    end

    local function getVelocity(part, hrp, hum)
        local base = hrp.AssemblyLinearVelocity
        local obs  = observedVel(part)
        if obs and obs.Magnitude > 3 and obs.Magnitude < 120 then
            local bf = flat(base)
            if bf.Magnitude < 1.5 or flat(obs):Dot(bf) < 0 then base = obs end
        end
        if hum then
            local md = hum.MoveDirection
            if md.Magnitude > 0.05 then
                local intent = md * hum.WalkSpeed
                local bf = flat(base)
                if bf.Magnitude > 0.5 and flat(intent):Dot(bf) < 0 then base = intent end
            end
        end
        return limitVel(base)
    end

    local function zzResiduals(list, tn, centerAt)
        local res = {}
        for i = 1, #list do
            local e = list[i]
            if e.t >= tn - 1.2 then res[#res + 1] = { t = e.t, p = e.p, r = flat(e.p - centerAt(e.t)) } end
        end
        return res
    end

    local function zzCross(res, u)
        local sm = {}
        local n = #res
        for i = 1, n do
            local a1, a2, a3 = res[math.max(i - 1, 1)].r:Dot(u), res[i].r:Dot(u), res[math.min(i + 1, n)].r:Dot(u)
            sm[i] = (a1 + a2 + a3) / 3
        end
        local cross, amps, curMax = {}, {}, 0
        for i = 2, n do
            curMax = math.max(curMax, math.abs(sm[i - 1]))
            if sm[i - 1] * sm[i] < 0 then
                local f = math.abs(sm[i - 1]) / (math.abs(sm[i - 1]) + math.abs(sm[i]))
                cross[#cross + 1] = res[i - 1].t + (res[i].t - res[i - 1].t) * f
                amps[#amps + 1] = curMax
                curMax = 0
            end
        end
        return cross, amps, sm
    end

    local function zzMean(res, t1, t2)
        local sx, sz, st, n = 0, 0, 0, 0
        for i = 1, #res do
            local e = res[i]
            if e.t >= t1 and e.t <= t2 then
                sx, sz, st, n = sx + e.p.X, sz + e.p.Z, st + e.t, n + 1
            end
        end
        if n < 2 then return nil end
        return Vector3.new(sx / n, 0, sz / n), st / n
    end

    local function zigzagPoint(part, from)
        local list = history[part]
        if not list or #list < 12 then return nil end
        local tn = list[#list].t
        if tn - list[1].t < 0.6 then return nil end
        local slope3, center = State.Motion.Regress(list, tn, 1.2, 0.6)
        if not slope3 then return nil end
        local res = zzResiduals(list, tn, function(t) return center + slope3 * (t - tn) end)
        local best, bestMag = nil, 0
        for i = 1, #res do
            local m = res[i].r.Magnitude
            if m > bestMag then best, bestMag = res[i].r, m end
        end
        local t0 = (center - from).Magnitude / PROJ_SPEED + latencyLead()
        if not best or bestMag < 0.5 or #res < 9 then return nil end
        local u = best.Unit
        local cross = zzCross(res, u)
        if #cross < 4 then return nil end
        local idx0, k = 1, #cross - 1
        if k % 2 == 1 then idx0, k = 2, k - 1 end
        if k < 2 then return nil end
        local cm, tm = zzMean(res, cross[idx0], cross[idx0 + k])
        if not cm then return nil end
        local drift = Vector3.zero
        if k >= 4 then
            local m1, t1 = zzMean(res, cross[idx0], cross[idx0 + 2])
            local m2, t2 = zzMean(res, cross[idx0 + k - 2], cross[idx0 + k])
            if m1 and m2 and t2 - t1 > 0.2 then drift = (m2 - m1) / (t2 - t1) end
        end
        if drift.Magnitude > 30 then drift = drift.Unit * 30 end
        local cNow = cm + drift * (tn - tm)
        local res2 = zzResiduals(list, tn, function(t) return cNow + drift * (t - tn) end)
        local cross2, amps2, sm2 = zzCross(res2, u)
        if #cross2 < 3 then return nil end
        local halves, hsum = {}, 0
        for i = 2, #cross2 do
            local h = cross2[i] - cross2[i - 1]
            halves[#halves + 1] = h
            hsum = hsum + h
        end
        local H = hsum / #halves
        local base = Vector3.new(cNow.X, list[#list].p.Y, cNow.Z) + drift * t0
        if H < 0.1 or H > 0.8 then return nil end
        local var = 0
        for _, h in ipairs(halves) do var = var + (h - H) * (h - H) end
        local conf = math.clamp(1 - (math.sqrt(var / #halves) / H) / 0.35, 0, 1)
        if conf <= 0.1 then return nil end
        local ampSum, ampN = 0, 0
        for i = 2, #amps2 do ampSum, ampN = ampSum + amps2[i], ampN + 1 end
        local A = ampN > 0 and ampSum / ampN or bestMag
        local sgn = sm2[#sm2] >= 0 and 1 or -1
        local phase = (tn - cross2[#cross2] + t0) / H
        return base + u * (sgn * A * math.sin(math.pi * phase) * conf)
    end

    local lastMoveAt = setmetatable({}, { __mode = "k" })

    local function aimPoint(part, from)
        local pos = part.Position

        -- ===== SMART PREDICT =====
        if T.SmartPredict then
            local ch = part.Parent
            if ch then
                local d = (pos - from).Magnitude
                local aimPos = State.SmartPredict.Compute(part, ch, from, d)
                if aimPos then return aimPos end
            end
            return pos
        end

        -- ===== Fallback: legacy predictor =====
        if not (T.Predict or T.ZigZag) then return pos end
        do
            local ch0  = part.Parent
            local hrp0 = ch0 and ch0:FindFirstChild("HumanoidRootPart")
            local hum0 = ch0 and ch0:FindFirstChildOfClass("Humanoid")
            local now  = os.clock()
            local moving = false
            if hrp0 then
                local v1 = flat(hrp0.AssemblyLinearVelocity).Magnitude
                local v2 = flat(getVelocity(part, hrp0, hum0)).Magnitude
                moving = v1 > 2.5 or v2 > 2.5
            end
            if moving or not lastMoveAt[part] then lastMoveAt[part] = now end
            if now - lastMoveAt[part] > 0.25 then return pos end
        end
        if T.ZigZag then
            local zp = zigzagPoint(part, from)
            if zp then return zp end
        end
        if not T.Predict then return pos end
        local ch  = part.Parent
        local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
        if not hrp then return pos end
        local hum = ch:FindFirstChildOfClass("Humanoid")
        local vel = getVelocity(part, hrp, hum)
        if vel.Magnitude < 1 then return pos end
        local lat = latencyLead()
        local _, acc = State.Motion.Estimate(history[part])
        acc = acc and flat(acc) * 0.8 or Vector3.zero
        local t = (pos - from).Magnitude / PROJ_SPEED + lat
        local predicted = pos
        for _ = 1, 3 do
            local tc = math.min(t, 0.3)
            local a2 = acc
            if (vel + a2 * tc):Dot(vel) < 0 then a2 = -vel / math.max(tc, 0.05) end
            predicted = pos + vel * t + a2 * (0.5 * tc * tc)
            t = (predicted - from).Magnitude / PROJ_SPEED + lat
        end
        local scale  = math.clamp((tonumber(T.LeadScale) or 100) / 100, 0.3, 3)
        local offset = (predicted - pos) * scale
        if offset.Magnitude > 30 then offset = offset.Unit * 30 end
        return pos + offset
    end

    local function inFov(pos)
        local cam = workspace.CurrentCamera
        if not cam then return false end
        local to = pos - cam.CFrame.Position
        if to.Magnitude < 0.1 then return true end
        local dot = math.clamp(cam.CFrame.LookVector:Dot(to.Unit), -1, 1)
        return math.deg(math.acos(dot)) <= (tonumber(T.FOV) or 120) / 2
    end

    local function compute(character, ignoreFov)
        local kc   = killerChar()
        local part = kc and targetPart(kc)
        if not part then return nil end
        local from = muzzle(character)
        if not from then return nil end
        local pos  = aimPoint(part, from)
        if not ignoreFov and not inFov(pos) then return nil end
        local d = pos - from
        if d.Magnitude < 0.01 then return nil end
        return d.Unit
    end

    local circleGui, circleFrame, laserPart
    local activeTool, toolConns = nil, {}
    local isFiring, releaseUntil  = false, 0
    local lastAimDir, lastAimAt   = nil, 0

    local function clearToolConnections()
        for _, c in ipairs(toolConns) do pcall(function() c:Disconnect() end) end
        table.clear(toolConns)
        activeTool    = nil
        isFiring, releaseUntil = false, 0
    end

    local mouseHeld = false
    track(UserInputService.InputBegan:Connect(function(input, processed)
        if processed then return end
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            mouseHeld = true
        end
    end))
    track(UserInputService.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            mouseHeld    = false
            releaseUntil = tick() + 0.12
        end
    end))

    local BULLET_LASER_MAX = 500

    local function bindActiveTool(ch)
        local tool = ch and ch:FindFirstChild("Twist of Fate")
        if tool == activeTool then return end
        clearToolConnections()
        mouseHeld = false
        if not (tool and tool:IsA("Tool")) then return end
        activeTool = tool
        toolConns[#toolConns + 1] = tool.Activated:Connect(function()
            isFiring = true; releaseUntil = 0
        end)
        toolConns[#toolConns + 1] = tool.Deactivated:Connect(function()
            State.AimHold.held = false
            isFiring = false
            releaseUntil = tick() + 0.12
        end)
        toolConns[#toolConns + 1] = tool.Unequipped:Connect(function()
            State.AimHold.held = false
            isFiring = false
            releaseUntil = 0
        end)
    end

    local function ensureCircle()
        if circleGui and circleGui.Parent then return true end
        local parent
        pcall(function() parent = (gethui and gethui()) or game:GetService("CoreGui") end)
        parent = parent or LP:FindFirstChildOfClass("PlayerGui")
        if not parent then return false end
        local sg = Instance.new("ScreenGui")
        sg.Name = "NexXhub_TOFSilentFOV"; sg.ResetOnSpawn = false
        sg.IgnoreGuiInset = true; sg.DisplayOrder = 20
        local f = Instance.new("Frame")
        f.AnchorPoint = Vector2.new(0.5, 0.5)
        f.Position = UDim2.fromScale(0.5, 0.5)
        f.BackgroundTransparency = 1; f.BorderSizePixel = 0
        f.Parent = sg
        local corner = Instance.new("UICorner"); corner.CornerRadius = UDim.new(1, 0); corner.Parent = f
        local stroke = Instance.new("UIStroke"); stroke.Color = Color3.fromRGB(255, 255, 255)
        stroke.Thickness = 1.5; stroke.Transparency = 0.2; stroke.Parent = f
        local ok = pcall(function() sg.Parent = parent end)
        if not ok then return false end
        circleGui, circleFrame = sg, f
        return true
    end

    local function circleRadius(cam)
        local half  = math.rad(math.clamp((tonumber(T.FOV) or 120) / 2, 1, 85))
        local halfV = math.rad(cam.FieldOfView) / 2
        local r = (cam.ViewportSize.Y / 2) * math.tan(half) / math.tan(halfV)
        local visibleCap = math.min(cam.ViewportSize.X, cam.ViewportSize.Y) * 0.48
        return math.clamp(r, 12, visibleCap)
    end

    local function hideLaser()
        if laserPart then laserPart.Transparency = 1 end
    end

    local function updateLaser(from, to)
        if not (laserPart and laserPart.Parent) then
            local p = Instance.new("Part")
            p.Name = "NexXhub_TOFSilentLaser"
            p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = true, false, false, false, false
            p.Material = Enum.Material.Neon
            p.Color    = Color3.fromRGB(255, 255, 255) -- White aim laser
            p.Transparency = 1
            p.Parent = workspace
            laserPart = p
        end
        local dist = (to - from).Magnitude
        if dist < 0.5 then return hideLaser() end
        local thick = math.clamp(dist * 0.0015, 0.12, 0.3)
        laserPart.Size  = Vector3.new(thick, thick, dist)
        laserPart.CFrame = CFrame.new((from + to) / 2, to)
        laserPart.Transparency = 0
    end

    local aimRay = RaycastParams.new()
    aimRay.FilterType = Enum.RaycastFilterType.Exclude
    aimRay.RespectCanCollide = true

    local function drawAimLaser(ch, from, dir)
        aimRay.FilterDescendantsInstances = { ch }
        local res = workspace:Raycast(from, dir * BULLET_LASER_MAX, aimRay)
        updateLaser(from, res and res.Position or (from + dir * BULLET_LASER_MAX))
    end

    local renderBindName = "NexXhub_TOFSilentLaser_" .. tostring(LP.UserId)
    pcall(function() RunService:UnbindFromRenderStep(renderBindName) end)
    RunService:BindToRenderStep(renderBindName, Enum.RenderPriority.Last.Value, function()
        local active = T.Enabled and not unloaded
        local cam = workspace.CurrentCamera
        if active and T.ShowCircle and cam and ensureCircle() then
            circleGui.Enabled = true
            local r = circleRadius(cam)
            circleFrame.Size = UDim2.fromOffset(r * 2, r * 2)
        elseif circleGui then
            circleGui.Enabled = false
        end

        if not active or not T.ShowLaser then return hideLaser() end
        local ch = LP.Character
        bindActiveTool(ch)
        if not hasTOF(ch) then State.AimHold.held = false; return hideLaser() end
        if State.AimHold.ok and not State.AimHold.held then return hideLaser() end
        local from = muzzle(ch)
        if not from then return hideLaser() end
        local good, dir = pcall(compute, ch, true)
        if not (good and typeof(dir) == "Vector3") then
            dir = nil
            if cam then
                aimRay.FilterDescendantsInstances = { ch }
                local hit = workspace:Raycast(cam.CFrame.Position, cam.CFrame.LookVector * BULLET_LASER_MAX, aimRay)
                local target = hit and hit.Position or (cam.CFrame.Position + cam.CFrame.LookVector * BULLET_LASER_MAX)
                local d = target - from
                dir = d.Magnitude > 0.5 and d.Unit or cam.CFrame.LookVector
            end
        end
        if not dir then return hideLaser() end
        pcall(drawAimLaser, ch, from, dir)
    end)

    local function restore()
        if effects and original then
            pcall(function() effects.aimDirection = original end)
        end
    end

    local function install()
        if original or installing then return end
        installing = true
        task.spawn(function()
            local ok = pcall(function()
                local rs = game:GetService("ReplicatedStorage")
                local m  = rs:WaitForChild("Modules", 10):WaitForChild("Items", 10):WaitForChild("TwistOfFate", 10):WaitForChild("TwistoffateEffects", 10)
                local e  = require(m)
                local orig = e.aimDirection
                if type(orig) ~= "function" then error("no aimDirection") end
                e.aimDirection = function(character, camCF)
                    if unloaded or not T.Enabled then return orig(character, camCF) end
                    -- RawMode ON saat menembak (lead mentah = presisi), OFF saat preview (smooth)
                    if T.SmartPredict then State.SmartPredict.SetRawMode(true) end
                    local good, dir = pcall(compute, character)
                    if T.SmartPredict then State.SmartPredict.SetRawMode(false) end
                    if good and dir then
                        lastAimDir, lastAimAt = dir, tick()
                        if T.SmartPredict then State.SmartPredict.RecordShot() end
                        return dir
                    end
                    local res = orig(character, camCF)
                    if typeof(res) == "Vector3" then lastAimDir, lastAimAt = res, tick() end
                    return res
                end
                effects, original = e, orig
            end)
            installing = false
            if ok and unloaded then restore() end
        end)
    end

    function obj:Refresh()
        if T.Enabled then State.AimHold.Install(); install() end
    end

    function obj:Destroy()
        T.Enabled = false
        pcall(function() RunService:UnbindFromRenderStep(renderBindName) end)
        clearToolConnections()
        mouseHeld = false
        restore()
        if circleGui then pcall(function() circleGui:Destroy() end) end
        if laserPart then pcall(function() laserPart:Destroy() end) end
    end

    return obj
end)()

-- ============================================================
-- EXPORT
-- ============================================================
local function SetTOFSilent(enabled)
    State.TOFSilent.Enabled = enabled == true
    State.SilentObj:Refresh()
end

SetTOFSilent(false)

local TOF_API = {
    State = State,
    setEnabled = SetTOFSilent,
    setPredict = function(value) State.TOFSilent.Predict = value == true end,
    setZigZag = function(value) State.TOFSilent.ZigZag = value == true end,
    setSmartPredict = function(value) State.TOFSilent.SmartPredict = value == true end,
    setUseSnap = function(value) State.TOFSilent.UseSnap = value == true end,
    setUseTravel = function(value) State.TOFSilent.UseTravel = value == true end,
    setWallCheck = function(value) State.TOFSilent.WallCheck = value == true end,
    setShowFOV = function(value) State.TOFSilent.ShowCircle = value == true end,
    setShowLaser = function(value) State.TOFSilent.ShowLaser = value == true end,
    setFOV = function(value)
        State.TOFSilent.FOV = math.clamp(tonumber(value) or 120, 10, 360)
    end,
    setLeadScale = function(value)
        State.TOFSilent.LeadScale = math.clamp(tonumber(value) or 100, 30, 300)
    end,
}

getgenv().NexXhub_TOF = TOF_API
getgenv().NexXhub_SetToFSilentAim = SetTOFSilent
getgenv().NexXhub_ToFPeekTarget = function() return nil end
getgenv().KinonTOFSilent = {
    State = State,
    Set = SetTOFSilent,
}
end

xpcall(function()
    local function setFlowstateAnim(v)
        local c = LocalPlayer.Character
        if c then c:SetAttribute("Flowstate", v and true or false) end
        if v then
            setConn("Nexx_FlowstateAnim", RunService.Heartbeat:Connect(function()
                local ch = LocalPlayer.Character
                if ch and not NexXhub_IsKiller(LocalPlayer) and not NexXhubState.IsLocked() and ch:GetAttribute("Flowstate") ~= true then ch:SetAttribute("Flowstate", true) end
            end))
        else
            disconnect("Nexx_FlowstateAnim")
        end
    end
    local FlowstateSection = CreateSection(SurvTab, "FAKE PERKS", false)
    CreateToggle(FlowstateSection, "Flowstate No CD", false, function(v) setFlowstateAnim(v) end)



end, function(e) logQuiet("[NexXhub] feature block error: " .. tostring(e)) end)

xpcall(function()
    local CollectionService = game:GetService("CollectionService")
    local genv = (getgenv and getgenv()) or _G
    local SV = { AutoGen = false, EscapeDist = 30, UnlimitedVault = false, AutoDodge = false }
    genv.NexxSV = SV

    local function remote(...)
        local node = ReplicatedStorage
        for _, name in ipairs({ ... }) do node = node and node:FindFirstChild(name) end
        return node
    end
    local function myRoot()
        local c = LocalPlayer.Character
        return c and c:FindFirstChild("HumanoidRootPart")
    end

    local genCache, genCacheT = {}, 0
    local function allGens()
        local now = os.clock()
        if now - genCacheT < 3 then return genCache end
        genCacheT = now
        genCache = {}
        local mf = workspace:FindFirstChild("Map")
        if mf then
            for _, obj in ipairs(mf:GetDescendants()) do
                if obj:IsA("Model") and obj.Name == "Generator" then
                    if obj:GetAttribute("RepairProgress") ~= nil or obj:GetAttribute("kickcount") ~= nil
                        or obj:GetAttribute("ProgressRepair") ~= nil then
                        genCache[#genCache + 1] = obj
                    end
                end
            end
        end
        return genCache
    end
    local function genPoints(m)
        local pts = {}
        for _, o in ipairs(m:GetChildren()) do
            if o:IsA("BasePart") and string.find(o.Name, "GeneratorPoint") then pts[#pts + 1] = o end
        end
        return pts
    end
    local function genDone(gen)
        return (gen:GetAttribute("RepairProgress") or gen:GetAttribute("ProgressRepair") or 0) >= 100
    end
    local function killerNear(pos, radius)
        for _, pl in ipairs(Players:GetPlayers()) do
            if pl ~= LocalPlayer and NexXhub_IsKiller(pl) and pl.Character then
                local hrp = pl.Character:FindFirstChild("HumanoidRootPart")
                if hrp and (hrp.Position - pos).Magnitude <= radius then return true end
            end
        end
        return false
    end
    local function nearestKillerDist()
        local me = myRoot()
        if not me then return math.huge end
        local dist = math.huge
        for _, pl in ipairs(Players:GetPlayers()) do
            if pl ~= LocalPlayer and NexXhub_IsKiller(pl) and pl.Character then
                local hrp = pl.Character:FindFirstChild("HumanoidRootPart")
                if hrp then dist = math.min(dist, (hrp.Position - me.Position).Magnitude) end
            end
        end
        return dist
    end
    local function pointInReach()
        local me = myRoot()
        if not me then return nil end
        local best, bd = nil, 5.5
        for _, gen in ipairs(allGens()) do
            for _, pt in ipairs(genPoints(gen)) do
                if pt.Parent then
                    local d = (me.Position - pt.Position).Magnitude
                    if d < bd then bd, best = d, pt end
                end
            end
        end
        return best
    end
    local function safePoint()
        local me = myRoot()
        if not me then return nil end
        local best, bd = nil, math.huge
        for _, gen in ipairs(allGens()) do
            if not genDone(gen) then
                local okP, pivot = pcall(function() return gen:GetPivot().Position end)
                if okP and not killerNear(pivot, SV.EscapeDist) then
                    for _, pt in ipairs(genPoints(gen)) do
                        if pt.Parent then
                            local d = (pt.Position - me.Position).Magnitude
                            if d < bd then bd, best = d, pt end
                        end
                    end
                end
            end
        end
        return best
    end

    local repairTrack
    local function playRepairAnim()
        local c = LocalPlayer.Character
        local hum = c and c:FindFirstChildOfClass("Humanoid")
        local an = hum and hum:FindFirstChildOfClass("Animator")
        if not an or (repairTrack and repairTrack.IsPlaying) then return end
        pcall(function()
            local anim = Instance.new("Animation")
            anim.AnimationId = "rbxassetid://92960319113695"
            repairTrack = an:LoadAnimation(anim)
            repairTrack.Priority = Enum.AnimationPriority.Action
            repairTrack:Play()
        end)
    end
    local function stopRepair(point)
        if repairTrack and repairTrack.IsPlaying then pcall(function() repairTrack:Stop() end) end
        repairTrack = nil
        local ev = remote("Remotes", "Generator", "RepairEvent")
        if point and ev then pcall(function() ev:FireServer(point, false) end) end
    end

    local autoThread, autoPoint, lastFire, lastTp, wasLocked = nil, nil, 0, 0, false
    local function stopAutoGen()
        if autoThread then pcall(task.cancel, autoThread); autoThread = nil end
        if autoPoint then stopRepair(autoPoint) end
        autoPoint = nil
    end
    -- teleport aman: nggak jalan saat hooked/carried/downed, ada cooldown biar nggak loop tp
    local function safeTp(me, pos)
        if NexXhubState.IsLocked() then return false end
        local now = tick()
        if now - lastTp < 1.5 then return false end
        lastTp = now
        pcall(function() me.AssemblyLinearVelocity = Vector3.zero end)
        pcall(function() me.CFrame = CFrame.new(pos + Vector3.new(0, 3, 0)) end)
        return true
    end
    local function startAutoGen()
        stopAutoGen()
        autoThread = task.spawn(function()
            while SV.AutoGen do
                local c = LocalPlayer.Character
                local me = myRoot()
                local hum = c and c:FindFirstChildOfClass("Humanoid")
                if not me or not hum or hum.Health <= 0 then task.wait(0.3); continue end

                -- hooked / carried / downed: lepas generator & biarkan game yang pegang karakter
                if NexXhubState.IsLocked() then
                    if autoPoint then stopRepair(autoPoint); autoPoint = nil end
                    wasLocked = true
                    task.wait(0.3); continue
                end
                if wasLocked then
                    wasLocked = false
                    pcall(NexXhubState.Recover)
                    task.wait(1.2) -- jeda setelah unhook
                    continue
                end

                if nearestKillerDist() <= SV.EscapeDist then
                    if autoPoint then stopRepair(autoPoint); autoPoint = nil end
                    local sp = safePoint()
                    if sp and safeTp(me, sp.Position) then
                        autoPoint = sp
                        task.wait(0.2)
                    end
                    task.wait(0.2)
                    continue
                end

                if autoPoint and autoPoint.Parent and (me.Position - autoPoint.Position).Magnitude <= 14 then
                    local now = tick()
                    if now - lastFire >= 0.5 then
                        local ev = remote("Remotes", "Generator", "RepairEvent")
                        if ev then pcall(function() ev:FireServer(autoPoint, true) end) end
                        playRepairAnim()
                        lastFire = now
                    end
                else
                    if autoPoint then stopRepair(autoPoint) end
                    autoPoint = nil
                    local pt = pointInReach()
                    if pt then
                        autoPoint = pt
                    else
                        local sp = safePoint()
                        if sp and safeTp(me, sp.Position) then
                            autoPoint = sp
                            task.wait(0.2)
                        end
                    end
                end
                task.wait(0.1)
            end
            if autoPoint then stopRepair(autoPoint) end
            autoPoint = nil
        end)
    end
    LocalPlayer.CharacterAdded:Connect(function()
        task.wait(1)
        if SV.AutoGen then startAutoGen() end
    end)

    -- Used by Auto Dodge Spear (FRKT-style): when Auto Gen is running, a spear
    -- alert switches to a different safe generator instead of staying on this one.
    NexXhubState.SpearDodgeRelocate = function()
        if not SV.AutoGen then return false end
        local me = myRoot()
        if not me then return false end
        local currentGen = autoPoint and autoPoint.Parent
        local best, bd = nil, math.huge
        for _, gen in ipairs(allGens()) do
            if gen ~= currentGen and not genDone(gen) then
                local okP, pivot = pcall(function() return gen:GetPivot().Position end)
                if okP and not killerNear(pivot, SV.EscapeDist) then
                    for _, pt in ipairs(genPoints(gen)) do
                        if pt.Parent then
                            local d = (pt.Position - me.Position).Magnitude
                            if d < bd then bd, best = d, pt end
                        end
                    end
                end
            end
        end
        if not best then return false end
        if not safeTp(me, best.Position) then return false end
        if autoPoint then stopRepair(autoPoint) end
        autoPoint = best
        return true
    end

    local function tagRemover(tagName, connName, enabledFn)
        return function(on)
            if on then
                for _, v in ipairs(CollectionService:GetTagged(tagName)) do
                    CollectionService:RemoveTag(v, tagName)
                end
                setConn(connName, CollectionService:GetInstanceAddedSignal(tagName):Connect(function(inst)
                    if enabledFn() then CollectionService:RemoveTag(inst, tagName) end
                end))
            else
                disconnect(connName)
            end
        end
    end
    local setUnlimitedVault = tagRemover("Blocked", "Nexx_UnlimitedVault", function() return SV.UnlimitedVault end)

    local function triggerCrouch()
        task.spawn(function()
            local c = LocalPlayer.Character
            if not c or NexXhubState.IsLocked() then return end
            local hum = c:FindFirstChildOfClass("Humanoid")
            local changeAttr = remote("Remotes", "Mechanics", "ChangeAttribute")
            local function pressCrouchBtn()
                pcall(function()
                    local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
                    local mob = pg and pg:FindFirstChild("Survivor-mob")
                    local ctrl = mob and mob:FindFirstChild("Controls")
                    local btn = ctrl and ctrl:FindFirstChild("crouch")
                    if btn and firesignal then firesignal(btn.MouseButton1Click) end
                end)
            end
            pcall(function() c:SetAttribute("Crouching", true) end)
            if changeAttr then pcall(function() changeAttr:FireServer("Crouchingserver", true) end) end
            local run = remote("Remotes", "Chase", "Runevent")
            if run then pcall(function() run:FireServer(c, false) end) end
            if hum then pcall(function() hum:ChangeState(Enum.HumanoidStateType.Landed) end) end
            pressCrouchBtn()
            local t0 = tick()
            while tick() - t0 < 1.2 and not NexXhubState.IsLocked() do
                if changeAttr then pcall(function() changeAttr:FireServer("Crouchingserver", true) end) end
                task.wait(0.1)
            end
            pcall(function() c:SetAttribute("Crouching", false) end)
            if changeAttr then pcall(function() changeAttr:FireServer("Crouchingserver", false) end) end
            if hum then pcall(function() hum:ChangeState(Enum.HumanoidStateType.Landed) end) end
            pressCrouchBtn()
        end)
    end

    -- NexXhub Auto Crouch Dodge: listens for the trigger animation instead of polling tracks.
    local CROUCH_DODGE_ANIMATION_ID = "100014992013740"
    local watchedCharacters = setmetatable({}, { __mode = "k" })
    local watchedAnimators = setmetatable({}, { __mode = "k" })

    local function attachCrouchDodgeAnimator(killerCharacter, animator)
        if not animator or watchedAnimators[animator] then return end
        watchedAnimators[animator] = true
        animator.AnimationPlayed:Connect(function(track)
            if not NexXhubState.AutoCrouch then return end
            local animation = track and track.Animation
            local animationId = animation and animation.AnimationId or ""
            if animationId:match("%d+") ~= CROUCH_DODGE_ANIMATION_ID then return end
            local myCharacter = LocalPlayer.Character
            if not myCharacter then return end
            local state = myCharacter:GetAttribute("State")
            if myCharacter:GetAttribute("Knocked") == true
                or myCharacter:GetAttribute("IsHooked") == true
                or state == "Downed" or state == "Dead" then return end
            local myRoot = myCharacter:FindFirstChild("HumanoidRootPart")
            local killerRoot = killerCharacter and killerCharacter:FindFirstChild("HumanoidRootPart")
            if myRoot and killerRoot and (myRoot.Position - killerRoot.Position).Magnitude <= 40 then
                triggerCrouch()
            end
        end)
    end

    local function attachCrouchDodgeCharacter(killerCharacter)
        if not killerCharacter or watchedCharacters[killerCharacter] then return end
        watchedCharacters[killerCharacter] = true
        local humanoid = killerCharacter:FindFirstChildOfClass("Humanoid")
            or killerCharacter:WaitForChild("Humanoid", 5)
        if not humanoid then return end
        local animator = humanoid:FindFirstChildOfClass("Animator")
            or humanoid:WaitForChild("Animator", 5)
        if animator then attachCrouchDodgeAnimator(killerCharacter, animator) end
        humanoid.ChildAdded:Connect(function(child)
            if child:IsA("Animator") then attachCrouchDodgeAnimator(killerCharacter, child) end
        end)
    end

    local function watchCrouchDodgePlayer(player)
        if player == LocalPlayer then return end
        local function tryAttach()
            if player.Team and player.Team.Name == "Killer" and player.Character then
                attachCrouchDodgeCharacter(player.Character)
            end
        end
        player.CharacterAdded:Connect(function()
            task.wait(0.2)
            tryAttach()
        end)
        player:GetPropertyChangedSignal("Team"):Connect(tryAttach)
        tryAttach()
    end

    for _, player in ipairs(Players:GetPlayers()) do watchCrouchDodgePlayer(player) end
    setConn("Anon_AutoCrouch_PlayerAdded", Players.PlayerAdded:Connect(watchCrouchDodgePlayer))


    -- Auto Generator UI removed as requested.

    local AntiSlowVaultSection = CreateSection(SurvTab, "ANTI SLOW VAULT", false)
    CreateToggle(AntiSlowVaultSection, "Unlimited Vault", false, function(v)
        SV.UnlimitedVault = v
        setUnlimitedVault(v)
    end)

    local NS = { On = false, Conn = nil, Base = 17, Until = 0 }
    local genvA = (getgenv and getgenv()) or _G
    local AF = genvA.NexxAntiFall or { On = false }
    genvA.NexxAntiFall = AF
    AF.On = false
    local afConn

    local function nsAttach(hum)
        if NS.Conn then NS.Conn:Disconnect(); NS.Conn = nil end
        if not hum then return end
        NS.Conn = RunService.Heartbeat:Connect(function()
            if not NS.On or os.clock() > NS.Until or not hum.Parent then return end
            if NexXhub_IsKiller(LocalPlayer) then return end
            local ch = LocalPlayer.Character
            if ch and (ch:GetAttribute("IsHooked") or ch:GetAttribute("IsCarried") or hum.Health <= 50) then return end
            if hum.WalkSpeed < NS.Base - 0.05 then
                pcall(function() hum.WalkSpeed = NS.Base end)
            end
        end)
    end
    local function setNoSlowdown(on)
        NS.On = on
        local ch = LocalPlayer.Character
        local hum = ch and ch:FindFirstChildOfClass("Humanoid")
        if on then
            nsAttach(hum)
        elseif NS.Conn then
            NS.Conn:Disconnect(); NS.Conn = nil
        end
    end

    local function afAttach(hum)
        if afConn then afConn:Disconnect(); afConn = nil end
        if not hum then return end
        local fallStart
        afConn = hum.StateChanged:Connect(function(_, new)
            if not AF.On then return end
            if new == Enum.HumanoidStateType.Freefall then
                fallStart = os.clock()
            elseif new == Enum.HumanoidStateType.Landed then
                local fell = fallStart and (os.clock() - fallStart) > 0.3
                fallStart = nil
                if not fell or NexXhub_IsKiller(LocalPlayer) then return end

                task.spawn(function()
                    local t0 = os.clock()
                    while AF.On and hum.Parent and os.clock() - t0 < 1.2 do
                        local ch = LocalPlayer.Character
                        if ch and hum.Health > 0 and not (ch:GetAttribute("IsHooked") or ch:GetAttribute("IsCarried"))
                            and hum.WalkSpeed < NS.Base - 0.05 then
                            pcall(function() hum.WalkSpeed = NS.Base end)
                        end
                        RunService.Heartbeat:Wait()
                    end
                end)
            end
        end)
    end
    if hookmetamethod and not genvA.NexxFallHooked then
        genvA.NexxFallHooked = true
        task.spawn(function()
            local okF, fall = pcall(function()
                return ReplicatedStorage:WaitForChild("Remotes", 10):WaitForChild("Mechanics", 10):WaitForChild("Fall", 10)
            end)
            if not okF or not fall then genvA.NexxFallHooked = false; return end
            local old
            old = hookmetamethod(game, "__namecall", function(self, ...)
                local cur = genvA.NexxAntiFall
                if cur and cur.On and getnamecallmethod() == "FireServer" and rawequal(self, fall) then
                    return nil
                end
                return old(self, ...)
            end)
        end)
    end
    setConn("Nexx_SlowCharAdded", LocalPlayer.CharacterAdded:Connect(function(ch)
        local hum = ch:WaitForChild("Humanoid", 5)
        if NS.On then nsAttach(hum) end
        if AF.On then afAttach(hum) end
    end))

    -- Vault controls: Always Fast Vault remains available.
    -- Keep all vault controls in the single ANTI SLOW VAULT groupbox.
    local VaultSection = AntiSlowVaultSection
    local AlwaysFastVaultState = genv.NexxAlwaysFastVaultState or { Enabled = false, V2 = false }
    genv.NexxAlwaysFastVaultState = AlwaysFastVaultState
    AlwaysFastVaultState.Enabled = false
    AlwaysFastVaultState.V2 = false
    -- FIX: satu hook bersama untuk Always Fast Vault & Swift Vault V2 (sebelumnya saling timpa
    -- evaluate, fungsi asli ga pernah balik, dan nilai ke-4+ dari fungsi asli dibuang).
    local function makeVaultWrapper(orig)
        return function(self, ...)
            local st = genv.NexxAlwaysFastVaultState
            if st and (st.Enabled or st.V2) then
                local r = table.pack(pcall(orig, self, ...))
                local tier = st.Enabled and 5 or 3
                if r[1] then
                    return true, "ready", tier, table.unpack(r, 5, r.n)
                end
                return true, "ready", tier
            end
            return orig(self, ...)
        end
    end
    local function InstallAlwaysFastVaultHooks()
        pcall(function()
            local modules = ReplicatedStorage:WaitForChild("Modules", 5)
            local survivors = modules and modules:WaitForChild("Survivors", 5)
            local module = survivors and survivors:WaitForChild("SurvivorVault", 5)
            local mod = module and require(module)
            if mod and type(mod.evaluate) == "function" and not mod._NexxAlwaysFastVaultHooked then
                mod._NexxAlwaysFastVaultOriginal = mod.evaluate
                mod.evaluate = makeVaultWrapper(mod._NexxAlwaysFastVaultOriginal)
                mod._NexxAlwaysFastVaultHooked = true
            end
        end)
        pcall(function()
            local modules = ReplicatedStorage:WaitForChild("Modules", 5)
            local survivors = modules and modules:WaitForChild("Survivors", 5)
            local module = survivors and survivors:WaitForChild("SurvivorAnimationsController", 5)
            local ctl = module and require(module)
            if ctl and type(ctl._validateFastVault) == "function" and not ctl._NexxAlwaysFastVaultHooked then
                ctl._NexxAlwaysFastVaultOriginal = ctl._validateFastVault
                ctl._validateFastVault = makeVaultWrapper(ctl._NexxAlwaysFastVaultOriginal)
                ctl._NexxAlwaysFastVaultHooked = true
            end
        end)
    end
    CreateToggle(VaultSection, "Always Fast Vault", false, function(v)
        AlwaysFastVaultState.Enabled = v and true or false
        if AlwaysFastVaultState.Enabled then
            task.spawn(function()
                for _ = 1, 20 do
                    InstallAlwaysFastVaultHooks()
                    task.wait(0.25)
                end
            end)
        end
    end)


    CreateToggle(AntiSlowVaultSection, "Anti Fall Slow", false, function(v)
        AF.On = v
        local ch = LocalPlayer.Character
        local hum = ch and ch:FindFirstChildOfClass("Humanoid")
        if v then
            afAttach(hum)
        else
            if afConn then afConn:Disconnect(); afConn = nil end
        end
    end)

    -- SWIFT VAULT + SWIFT VAULT V2 + VAULT SPEED (kode dari Nux), paling bawah grup ANTI SLOW VAULT.
    do
        local SW = { Auto = false, Fast = false, Speed = 13 }
        local vaultedWindows = {}
        local lastScan = 0

        local function getBindable()
            local r = ReplicatedStorage:FindFirstChild("Remotes")
            local w = r and r:FindFirstChild("Window")
            return w and w:FindFirstChild("Vaultbindable")
        end

        -- V2: set attribute vaultspeed tiap frame
        setConn("NexXhub_SwiftVaultV2Loop", RunService.Heartbeat:Connect(function()
            if SW.Fast then
                pcall(function()
                    local char = LocalPlayer.Character
                    if char then char:SetAttribute("vaultspeed", (SW.Speed or 13) / 10) end
                end)
            end
        end))

        -- Swift Vault (auto vault): panggil rutinitas vault bawaan game lewat Vaultbindable
        setConn("NexXhub_SwiftVaultLoop", RunService.Heartbeat:Connect(function()
            if not SW.Auto then return end
            if NexXhub_IsKiller(LocalPlayer) then return end
            if tick() - lastScan < 0.1 then return end
            lastScan = tick()
            pcall(function()
                local char = LocalPlayer.Character
                local hrp  = char and char:FindFirstChild("HumanoidRootPart")
                local hum  = char and char:FindFirstChildOfClass("Humanoid")
                if not hrp or not hum or hum.Health <= 0 then return end
                if char:GetAttribute("isvaulting") == true or char:GetAttribute("Knocked") == true then return end
                if CollectionService:HasTag(hrp, "doing action") then return end
                local vel = hrp.AssemblyLinearVelocity * Vector3.new(1, 0, 1)
                if vel.Magnitude < 4 then return end
                local bind = getBindable()
                if not bind then return end
                local best, bestD = nil, 5.5
                for _, vp in ipairs(CollectionService:GetTagged("VaultPoint")) do
                    if vp:IsA("BasePart") and vp.Parent and vp:IsDescendantOf(workspace)
                       and not CollectionService:HasTag(vp.Parent, "Blocked") then
                        local last = vaultedWindows[vp.Parent] or 0
                        if tick() - last > 1.5 then
                            local off = hrp.Position - vp.Position
                            if off:Dot(vp.CFrame.LookVector) <= 1 then
                                local d = off.Magnitude
                                local axis = Vector3.new(vp.CFrame.LookVector.X, 0, vp.CFrame.LookVector.Z)
                                if d < bestD and axis.Magnitude > 0.01 and vel.Unit:Dot(axis.Unit) > 0.5 then
                                    best, bestD = vp, d
                                end
                            end
                        end
                    end
                end
                if best then
                    vaultedWindows[best.Parent] = tick()
                    bind:Fire(best, char:GetAttribute("Sprinting") == true, HttpService:GenerateGUID(false))
                end
            end)
        end))

        -- Force fast vault (V2): pakai hook bersama, cuma flip flag (ga timpa evaluate lagi)
        local function applyForceFast()
            local st = genv.NexxAlwaysFastVaultState
            if st then st.V2 = SW.Fast and true or false end
            if SW.Fast then
                task.spawn(function()
                    for _ = 1, 20 do
                        InstallAlwaysFastVaultHooks()
                        task.wait(0.25)
                    end
                end)
            end
        end

        LocalPlayer.CharacterAdded:Connect(function()
            task.wait(0.5); vaultedWindows = {}
        end)

        CreateToggle(AntiSlowVaultSection, "Swift Vault", false, function(v)
            SW.Auto = v and true or false
            vaultedWindows = {}
        end)
        CreateToggle(AntiSlowVaultSection, "Swift Vault V2", false, function(v)
            SW.Fast = v and true or false
            applyForceFast()
            if not SW.Fast then
                local char = LocalPlayer.Character
                if char then pcall(function() char:SetAttribute("vaultspeed", 1) end) end
            end
        end)
        CreateSlider(AntiSlowVaultSection, "Vault Speed", 10, 20, 13, "", function(v)
            SW.Speed = tonumber(v) or 13
        end, 0)
    end

    local DodgeSection = CreateSection(SurvTab, "AUTO DODGE CROUCH", false)
    CreateToggle(DodgeSection, "Auto Dodge Crouch", false, function(v)
        SV.AutoDodge = v
        NexXhubState.AutoCrouch = v
    end)

    local DodgeSpearSection = CreateSection(SurvTab, "AUTO DODGE SPEAR", false)
    CreateToggle(DodgeSpearSection, "Auto Dodge Spear", false, function(v)
        NexXhubState.AutoDodgeSpear = v == true
    end)

end, function(e) logQuiet("[NexXhub] survivor block error: " .. tostring(e)) end)

xpcall(function()

    -- NexXhub Fake Perks implementation
local FakePerksSection = CreateSection(SurvTab, "FAKE PERKS", false)
CreateToggle(FakePerksSection, "Quick Recovery", false, function(v)
    if _G.NexXhub_FakePerks then _G.NexXhub_FakePerks.SetQuickRecovery(v) end
end)
CreateToggle(FakePerksSection, "Perfect Landing", false, function(v)
    if _G.NexXhub_FakePerks then _G.NexXhub_FakePerks.SetPerfectLanding(v) end
end)
CreateToggle(FakePerksSection, "Flowstate", false, function(v)
    if _G.NexXhub_FakePerks then _G.NexXhub_FakePerks.SetFlowstate(v) end
end)
CreateToggle(FakePerksSection, "Adrenaline Rush", false, function(v)
    if _G.NexXhub_FakePerks then _G.NexXhub_FakePerks.SetAdrenalineRush(v) end
end)
CreateSlider(FakePerksSection, "Perk Cooldown", 0, 180, 10, "s", function(v)
    if _G.NexXhub_FakePerks then _G.NexXhub_FakePerks.SetCooldown(v) end
end)


end, function(e) logQuiet("[NexXhub] fake perks error: " .. tostring(e)) end)

xpcall(function()
    local MoonwalkSection = CreateSection("Main", "MOONWALK", false)

    local MW = { On = false, Spam = 35, Intensity = 30, Float = nil }

    setConn("Nexx_Moonwalk", RunService.RenderStepped:Connect(function()
        if not MW.On then return end
        local c = LocalPlayer.Character
        local hum = c and c:FindFirstChildOfClass("Humanoid")
        local hrp = c and c:FindFirstChild("HumanoidRootPart")
        local cam = workspace.CurrentCamera
        if not hum or not hrp or not cam or hum.Health <= 0 then return end
        local st = c:GetAttribute("State")
        if st == "Downed" or st == "Dead" then return end
        if NexXhubState.IsLocked and NexXhubState.IsLocked() then
            if hum.AutoRotate == false then hum.AutoRotate = true end
            return
        end

        if hum.AutoRotate ~= false then hum.AutoRotate = false end
        local look, right = cam.CFrame.LookVector, cam.CFrame.RightVector
        local unit = Vector3.new(look.X, 0, look.Z)
        if unit.Magnitude > 0.001 then unit = unit.Unit end
        local unit2 = Vector3.new(right.X, 0, right.Z)
        if unit2.Magnitude > 0.001 then unit2 = unit2.Unit end
        local sw = math.sin(tick() * MW.Spam)
        local face = CFrame.Angles(0, math.rad(MW.Intensity * sw), 0) * unit
        hrp.CFrame = CFrame.lookAt(hrp.Position, hrp.Position + face)
        hum:Move(-unit * 1.2 + unit2 * (sw * 1.05), false)
    end))

    local function label() return MW.On and "MOONWALK ON" or "MOONWALK OFF" end
    local function setMoonwalk(v)
        MW.On = v
        if not v then
            local c = LocalPlayer.Character
            local hum = c and c:FindFirstChildOfClass("Humanoid")
            if hum then hum.AutoRotate = true end
        end
        if MW.Float then MW.Float.SetText(label()) end
    end
    local function toggleViaRegistry()
        local reg = ToggleRegistry["moonwalk_v1"] or ToggleRegistry["moonwalk"]
        if reg and reg.setState then reg.setState(not MW.On, true)
        else setMoonwalk(not MW.On) end
        if MW.Float then MW.Float.SetText(label()) end
    end
    local function setFloat(on)
        if MW.Float then MW.Float.Destroy(); MW.Float = nil end
        if on then
            MW.Float = NexXhubState.MakeFloat("NexxMoonwalkButton", label(), UDim2.new(0.85, 0, 0.45, 0), toggleViaRegistry, false, nil, true)
        end
    end

    setConn("Nexx_MoonwalkKey", UserInputService.InputBegan:Connect(function(input, gp)
        if gp then return end
        if input.KeyCode == Enum.KeyCode.B then toggleViaRegistry() end
    end))

    CreateToggle(MoonwalkSection, "Moonwalk", false, setMoonwalk)
    CreateToggle(MoonwalkSection, "Show Floating Button", false, setFloat)
    CreateSlider(MoonwalkSection, "Spam Speed", 1, 50, 35, "", function(v) MW.Spam = tonumber(v) or 35 end)
    CreateSlider(MoonwalkSection, "Intensity", 1, 60, 30, "", function(v) MW.Intensity = tonumber(v) or 30 end)
end, function(e) logQuiet("[NexXhub] moonwalk error: " .. tostring(e)) end)

xpcall(function()
    -- Auto Dodge Spear: detection ported from FRKT Hub (killer throw-animation
    -- pre-detect, spear projectile spawn within 150 studs, heartbeat proximity
    -- within 60 studs, 1s debounce, survivors only, skipped while knocked/hooked).
    -- Action: switch to another safe generator when Auto Gen is running (FRKT
    -- behaviour); otherwise sidestep out of the throw line.
    local DS = { Last = 0, Dodging = false, Tracked = {} }

    local function flagged(char, name)
        if char:GetAttribute(name) == true or LocalPlayer:GetAttribute(name) == true then return true end
        local v = char:FindFirstChild(name)
        return v ~= nil and v:IsA("ValueBase") and v.Value == true
    end
    local function canSurvivorDodge()
        if not NexXhubState.AutoDodgeSpear then return false end
        if not LocalPlayer.Team or NexXhub_IsKiller(LocalPlayer) then return false end
        local char = LocalPlayer.Character
        if not char then return false end
        if flagged(char, "Knocked") or flagged(char, "IsHooked") then return false end
        return true
    end
    local function objPosition(obj)
        local ok, pos = pcall(function()
            if obj:IsA("Model") then return obj:GetPivot().Position end
            return obj.Position
        end)
        if ok then return pos end
        return nil
    end
    local function insidePlayerModel(obj)
        local n = obj
        while n and n ~= workspace do
            if n:IsA("Model") and Players:GetPlayerFromCharacter(n) then return true end
            n = n.Parent
        end
        return false
    end

    local function sidestep(dir, origin, minDot)
        if DS.Dodging or NexXhubState.IsLocked() then return end
        local char = LocalPlayer.Character
        local root = char and char:FindFirstChild("HumanoidRootPart")
        if not root or not dir or not origin or dir.Magnitude < 0.01 then return end
        local toPlayer = root.Position - origin
        if toPlayer.Magnitude < 0.1 then return end
        if dir.Unit:Dot(toPlayer.Unit) <= minDot then return end
        DS.Dodging = true
        local original = root.CFrame
        local side = dir.Unit:Cross(Vector3.yAxis)
        if side.Magnitude < 0.1 then side = root.CFrame.RightVector end
        side = side.Unit
        local sign = (toPlayer:Dot(side) >= 0) and 1 or -1
        local offset = side * (8 * sign)
        root.CFrame = root.CFrame + offset
        task.wait(1)
        -- balik relatif (bukan snap ke posisi lama) dan jangan geser kalau lagi hooked/carried
        if root and root.Parent and not NexXhubState.IsLocked() then root.CFrame = root.CFrame - offset end
        DS.Dodging = false
    end

    -- source: "anim" (dir/origin = killer look/position) or "proj" (obj = spear)
    local function triggerDodge(source, a, b)
        local now = tick()
        if now - DS.Last < 1 then return end
        DS.Last = now
        if NexXhubState.SpearDodgeRelocate then
            local ok, moved = pcall(NexXhubState.SpearDodgeRelocate)
            if ok and moved then return end
        end
        task.spawn(function()
            if source == "anim" then
                sidestep(a, b, 0.3)
            else
                local proj = a
                while proj.Parent and proj.Parent ~= workspace do proj = proj.Parent end
                task.wait(0.05)
                local mainPart = proj:FindFirstChild("Hitbox", true) or proj:FindFirstChild("Spear1", true)
                    or (proj:IsA("Model") and proj.PrimaryPart) or (proj:IsA("BasePart") and proj)
                    or proj:FindFirstChildWhichIsA("BasePart", true)
                if mainPart then
                    sidestep(mainPart.CFrame.UpVector, mainPart.Position, 0.85)
                end
            end
        end)
    end

    -- Projectile spawn (FRKT: DescendantAdded spear/projectile within 150 studs)
    setConn("Nexx_DodgeSpear", workspace.DescendantAdded:Connect(function(obj)
        if not canSurvivorDodge() then return end
        if not (obj:IsA("BasePart") or obj:IsA("Model")) or insidePlayerModel(obj) then return end
        local lname = obj.Name:lower()
        if not (lname:find("spear") or lname:find("projectile")) then return end
        table.insert(DS.Tracked, obj)
        local char = LocalPlayer.Character
        local root = char and char:FindFirstChild("HumanoidRootPart")
        local pos = objPosition(obj)
        if root and pos and (pos - root.Position).Magnitude < 150 then
            triggerDodge("proj", obj)
        end
    end))
    setConn("Nexx_DodgeSpearRemove", workspace.DescendantRemoving:Connect(function(obj)
        local idx = table.find(DS.Tracked, obj)
        if idx then table.remove(DS.Tracked, idx) end
    end))

    -- Heartbeat proximity (FRKT: tracked spear within 60 studs)
    setConn("Nexx_DodgeSpearBeat", RunService.Heartbeat:Connect(function()
        if #DS.Tracked == 0 or not canSurvivorDodge() then return end
        local char = LocalPlayer.Character
        local root = char and char:FindFirstChild("HumanoidRootPart")
        if not root then return end
        for _, obj in ipairs(DS.Tracked) do
            if obj and obj.Parent then
                local pos = objPosition(obj)
                if pos and (pos - root.Position).Magnitude < 60 then
                    triggerDodge("proj", obj)
                    break
                end
            end
        end
    end))

    -- Killer throw-animation pre-detect (FRKT: name throw/spear/launch/cast, or a
    -- non-looped Action animation while the killer faces you from > 18 studs)
    local watched = setmetatable({}, { __mode = "k" })
    local function watchAnimator(animator, player)
        if watched[animator] then return end
        watched[animator] = true
        animator.AnimationPlayed:Connect(function(track)
            if not canSurvivorDodge() then return end
            if not NexXhub_IsKiller(player) then return end
            local kchar = player.Character
            local kroot = kchar and kchar:FindFirstChild("HumanoidRootPart")
            local char = LocalPlayer.Character
            local root = char and char:FindFirstChild("HumanoidRootPart")
            if not kroot or not root then return end
            local dist = (kroot.Position - root.Position).Magnitude
            if dist > 150 then return end
            local aname = ""
            pcall(function() aname = (track.Animation and track.Animation.Name or ""):lower() end)
            local hit = aname:find("throw") or aname:find("spear") or aname:find("launch") or aname:find("cast")
            if not hit then
                local pr = track.Priority
                local looped = false
                pcall(function() looped = track.Looped end)
                if (pr == Enum.AnimationPriority.Action or pr == Enum.AnimationPriority.Action2) and not looped and dist > 18 then
                    local toMe = (root.Position - kroot.Position).Unit
                    if kroot.CFrame.LookVector:Dot(toMe) > 0.3 then hit = true end
                end
            end
            if hit then triggerDodge("anim", kroot.CFrame.LookVector, kroot.Position) end
        end)
    end
    local function watchCharacter(player, char)
        if not char then return end
        for _, d in ipairs(char:GetDescendants()) do
            if d:IsA("Animator") then watchAnimator(d, player) end
        end
        char.DescendantAdded:Connect(function(d)
            if d:IsA("Animator") then watchAnimator(d, player) end
        end)
    end
    local function watchPlayer(player)
        if player == LocalPlayer then return end
        if player.Character then watchCharacter(player, player.Character) end
        player.CharacterAdded:Connect(function(char) watchCharacter(player, char) end)
    end
    for _, pl in ipairs(Players:GetPlayers()) do watchPlayer(pl) end
    setConn("Nexx_DodgeSpearPlayerAdded", Players.PlayerAdded:Connect(watchPlayer))
end, function(e) logQuiet("[NexXhub] dodge spear error: " .. tostring(e)) end)

xpcall(function()
    NexXhubState.FLASH_SilentAim = NexXhubState.FLASH_SilentAim or false
    NexXhubState.FLASH_Laser = NexXhubState.FLASH_Laser ~= false
    NexXhubState.FLASH_TargetPart = NexXhubState.FLASH_TargetPart or "Head"
    NexXhubState.FLASH_Range = NexXhubState.FLASH_Range or 120
    NexXhubState.FLASH_Smooth = NexXhubState.FLASH_Smooth or 0.35

    local FlashState = { Active = false, LaserBeam = nil, FlashlightPart = nil, Hooked = false }
    local function Flash_GetActivateRemote()
        local r = ReplicatedStorage:FindFirstChild("Remotes")
        local i = r and r:FindFirstChild("Items")
        local f = i and i:FindFirstChild("Flashlight")
        local a = f and f:FindFirstChild("Activate")
        if a and a:IsA("RemoteEvent") then return a end
    end
    local function Flash_GetTargetPart(char)
        if not char then return nil end
        local part = char:FindFirstChild(NexXhubState.FLASH_TargetPart or "Head")
        if part and part:IsA("BasePart") then return part end
        return char:FindFirstChild("Head") or char:FindFirstChild("UpperTorso")
            or char:FindFirstChild("Torso") or char:FindFirstChild("HumanoidRootPart")
    end
    local function Flash_GetTarget()
        local myChar = LocalPlayer.Character
        local myRoot = myChar and myChar:FindFirstChild("HumanoidRootPart")
        if not myRoot then return nil end
        local best, bestD = nil, math.huge
        for _, plr in ipairs(Players:GetPlayers()) do
            if plr ~= LocalPlayer and plr.Character and NexXhub_IsKiller(plr) then
                local hum = plr.Character:FindFirstChildOfClass("Humanoid")
                local part = hum and hum.Health > 0 and Flash_GetTargetPart(plr.Character)
                if part then
                    local d = (myRoot.Position - part.Position).Magnitude
                    if d <= (tonumber(NexXhubState.FLASH_Range) or 120) and d < bestD then
                        best, bestD = part, d
                    end
                end
            end
        end
        return best
    end
    local function Flash_ClearLaser()
        if FlashState.LaserBeam then
            pcall(function() FlashState.LaserBeam:Destroy() end)
            FlashState.LaserBeam = nil
        end
    end
    local function Flash_UpdateLaser(origin, target)
        if not FlashState.LaserBeam then
            local beam = Instance.new("Part")
            beam.Name = "NexxSilentFlashlightLaser"
            beam.Anchored = true
            beam.CanCollide = false
            beam.CanTouch = false
            beam.CanQuery = false
            beam.CastShadow = false
            beam.Material = Enum.Material.Neon
            beam.Color = Color3.fromRGB(255, 255, 255)
            beam.Transparency = 0.35
            beam.Parent = workspace
            FlashState.LaserBeam = beam
        end
        local dist = (target - origin).Magnitude
        if dist < 0.1 then return end
        local beam = FlashState.LaserBeam
        beam.Size = Vector3.new(0.16, 0.16, dist)
        beam.CFrame = CFrame.new((origin + target) / 2, target)
        beam.Transparency = 0.35
    end
    local function Flash_GetOrigin(cam)
        local src = FlashState.FlashlightPart
        if typeof(src) == "Instance" then
            if src:IsA("BasePart") then return src.Position end
            local part = src:FindFirstChildWhichIsA("BasePart", true)
            if part then return part.Position end
        end
        local char = LocalPlayer.Character
        local hand = char and (char:FindFirstChild("RightHand") or char:FindFirstChild("Right Arm")
            or char:FindFirstChild("HumanoidRootPart"))
        if hand and hand:IsA("BasePart") then return hand.Position end
        return cam and cam.CFrame.Position
    end
    local function Flash_Step()
        if not (NexXhubState.FLASH_SilentAim and FlashState.Active) then
            if FlashState.LaserBeam then FlashState.LaserBeam.Transparency = 1 end
            return
        end
        local cam = workspace.CurrentCamera
        local target = Flash_GetTarget()
        if not (cam and target) then
            if FlashState.LaserBeam then FlashState.LaserBeam.Transparency = 1 end
            return
        end
        local smooth = math.clamp(tonumber(NexXhubState.FLASH_Smooth) or 0.35, 0.05, 1)
        local origin = Flash_GetOrigin(cam)
        if NexXhubState.FLASH_Laser and origin then
            pcall(Flash_UpdateLaser, origin, target.Position)
        elseif FlashState.LaserBeam then
            FlashState.LaserBeam.Transparency = 1
        end
        pcall(function()
            cam.CFrame = cam.CFrame:Lerp(CFrame.new(cam.CFrame.Position, target.Position), smooth)
        end)
        pcall(function()
            local char = LocalPlayer.Character
            local root = char and char:FindFirstChild("HumanoidRootPart")
            if root then
                root.CFrame = CFrame.new(root.Position, Vector3.new(target.Position.X, root.Position.Y, target.Position.Z))
            end
        end)
    end
    local function Flash_SetActive(active, part)
        FlashState.Active = active and true or false
        FlashState.FlashlightPart = FlashState.Active and part or nil
        if not FlashState.Active and FlashState.LaserBeam then FlashState.LaserBeam.Transparency = 1 end
    end
    local function Flash_InstallHook()
        if FlashState.Hooked or type(hookmetamethod) ~= "function" or type(getnamecallmethod) ~= "function" then return end
        local remote = Flash_GetActivateRemote()
        if not remote then return end
        local oldNamecall
        oldNamecall = hookmetamethod(game, "__namecall", function(self, ...)
            if self == remote and getnamecallmethod() == "FireServer" then
                local args = {...}
                pcall(function() Flash_SetActive(args[2] == true, args[1]) end)
            end
            return oldNamecall(self, ...)
        end)
        FlashState.Hooked = true
    end

    local flashConn
    local function Flash_SetEnabled(v)
        NexXhubState.FLASH_SilentAim = v and true or false
        if v then
            if not flashConn then flashConn = RunService.RenderStepped:Connect(function() pcall(Flash_Step) end) end
            task.spawn(function()
                for _ = 1, 20 do
                    pcall(Flash_InstallHook)
                    if FlashState.Hooked then break end
                    task.wait(0.25)
                end
            end)
        else
            if flashConn then flashConn:Disconnect(); flashConn = nil end
            FlashState.Active = false
            FlashState.FlashlightPart = nil
            Flash_ClearLaser()
        end
    end

    local FlashSection = CreateSection(SurvTab, "SILENT FLASHLIGHT", false)
    CreateToggle(FlashSection, "Enable Silent Flashlight", false, Flash_SetEnabled)
    NexXhubState.CreateDropdown(FlashSection, "Target Part", {"Head", "UpperTorso", "Torso", "HumanoidRootPart"}, NexXhubState.FLASH_TargetPart, function(v)
        NexXhubState.FLASH_TargetPart = type(v) == "table" and v[1] or v or "Head"
    end)
    CreateSlider(FlashSection, "Max Range", 20, 250, NexXhubState.FLASH_Range, " studs", function(v)
        NexXhubState.FLASH_Range = tonumber(v) or 120
    end)
    CreateSlider(FlashSection, "Smoothness", 0.05, 1, NexXhubState.FLASH_Smooth, "", function(v)
        NexXhubState.FLASH_Smooth = tonumber(v) or 0.35
    end)
    CreateToggle(FlashSection, "Show Laser", NexXhubState.FLASH_Laser, function(v)
        NexXhubState.FLASH_Laser = v
        if not v then Flash_ClearLaser() end
    end)
end, function(e) logQuiet("[NexXhub] silent flashlight error: " .. tostring(e)) end)



-- Killer tab intentionally retained as an empty placeholder; all Killer-tab gameplay modules removed.




-- NexXhub ESP UI: player/killer controls first, followed by the ordered object ESP panel.
local VisualESP = CreateSection(VisualTab, "PLAYER ESP", false)

xpcall(function()
local NexXhub_ESP = { Player = false, KillerEnabled = false, PlayerName = false, ShowName = true, ShowDistance = true, ShowHealth = true, Radius = 500,
    KillerColor = Color3.fromRGB(255, 55, 55), SurvivorColor = Color3.fromRGB(0, 255, 0),
    KillerOutline = nil, SurvivorOutline = nil,
    KillerName = false, SurvivorName = false, PlayerShowDistance = true,
    KillerOutlineOn = true, SurvivorOutlineOn = true,
    OutlineOnly = false, OutlineAll = true, SurvivorDistance = 500, FillTransparency = 0.7,
    Status = false, ItemIcon = false, KillerWarn = false, HookCount = false }

local function NexXhub_ClearPlayerESP()
    for _, plr in ipairs(Players:GetPlayers()) do
        local char = plr.Character
        if char then
            for _, objectName in ipairs({"NexXhub_PlayerESP", "NexXhub_PlayerTag", "NexXhub_ItemESP", "PEH", "KEH", "PE_Text", "KE_Text", "KillerWarn"}) do
                local object = char:FindFirstChild(objectName)
                if object then object:Destroy() end
            end
        end
    end
end

local NexXhub_ImageCache = {}
local function NexXhub_GetItemImage(itemName)
    if NexXhub_ImageCache[itemName] ~= nil then return NexXhub_ImageCache[itemName] or nil end
    local result = nil
    local items = ReplicatedStorage:FindFirstChild("Items")
    local item = items and (items:FindFirstChild(itemName) or items:FindFirstChild(itemName, true))
    if item then
        local rawImage
        pcall(function()
            if item:IsA("Decal") or item:IsA("Texture") then
                rawImage = item.Texture
            else
                rawImage = item.Texture or item.Image
                if not rawImage or rawImage == "" then
                    local texture = item:FindFirstChildWhichIsA("Decal", true) or item:FindFirstChildWhichIsA("Texture", true)
                    if texture then rawImage = texture.Texture end
                end
            end
        end)
        if rawImage and rawImage ~= "" then
            local assetId = tostring(rawImage):match("(%d+)")
            result = assetId and string.format("rbxthumb://type=Asset&id=%s&w=420&h=420", assetId) or tostring(rawImage)
        end
    end
    NexXhub_ImageCache[itemName] = result or false
    return result
end

-- NexXhub ESP implementation: modern player labels, survivor status, item icon, killer warning and hook count.
-- NexXhub's existing menu framework and unrelated features remain unchanged.
local function NexXhub_ESPInfoRich(distance, hookCount, isFovTarget, isKiller)
    local parts = {}
    if distance ~= nil then
        local distanceColor = (isKiller or isFovTarget) and "#FF3030" or "#00FF00"
        parts[#parts + 1] = string.format('<font color="%s">[%ds]</font>', distanceColor, distance)
    end
    if hookCount ~= nil and hookCount ~= "" then
        parts[#parts + 1] = string.format('<font color="#FF4444">[%s]</font>', hookCount)
    end
    return table.concat(parts, ' ')
end

local function NexXhub_ESPStatus(character)
    if not character then return nil end
    if character:GetAttribute("IsHooked") == true then return "HOOKED" end
    if character:GetAttribute("Knocked") == true then return "DOWN" end
    local humanoid = character:FindFirstChildOfClass("Humanoid")
    if humanoid and humanoid.Health > 0 and humanoid.Health < humanoid.MaxHealth then return "INJURED" end
    return nil
end

local function NexXhub_ESPCreateModernESP(character, key, data)
    if not character or not character.Parent then return end
    local gui = character:FindFirstChild(key)
    if not gui then
        gui = Instance.new("BillboardGui")
        gui.Name = key
        gui.AlwaysOnTop = true
        gui.Size = UDim2.fromOffset(110, 24)
        gui.StudsOffset = Vector3.new(0, 0.85, 0)
        gui.MaxDistance = 0
        gui.Adornee = character:FindFirstChild("Head")
            or character:FindFirstChild("HumanoidRootPart")
            or character:FindFirstChildWhichIsA("BasePart")
        gui.Parent = character

        local wrapper = Instance.new("Frame")
        wrapper.Name = "Wrapper"
        wrapper.AutomaticSize = Enum.AutomaticSize.XY
        wrapper.Size = UDim2.fromOffset(0, 0)
        wrapper.Position = UDim2.new(0.5, 0, 0.5, -3)
        wrapper.AnchorPoint = Vector2.new(0.5, 1)
        wrapper.BackgroundTransparency = 1
        wrapper.ZIndex = 2
        wrapper.Parent = gui
        local layout = Instance.new("UIListLayout")
        layout.FillDirection = Enum.FillDirection.Vertical
        layout.VerticalAlignment = Enum.VerticalAlignment.Bottom
        layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
        layout.Padding = UDim.new(0, 0)
        layout.Parent = wrapper

        local status = Instance.new("TextLabel")
        status.Name = "StatusText"
        status.AutomaticSize = Enum.AutomaticSize.X
        status.Size = UDim2.fromOffset(0, 8)
        status.BackgroundTransparency = 1
        status.Font = Enum.Font.GothamBold
        status.TextSize = 9
        status.TextColor3 = Color3.fromRGB(255, 255, 255)
        status.TextStrokeTransparency = 0.25
        status.TextXAlignment = Enum.TextXAlignment.Center
        status.LayoutOrder = 1
        status.ZIndex = 3
        status.Parent = wrapper

        local box = Instance.new("Frame")
        box.Name = "Box"
        box.AutomaticSize = Enum.AutomaticSize.X
        box.Size = UDim2.fromOffset(0, 14)
        box.BackgroundColor3 = Color3.fromRGB(15, 15, 15)
        box.BackgroundTransparency = 0.12
        box.BorderSizePixel = 0
        box.LayoutOrder = 2
        box.ZIndex = 2
        box.Parent = wrapper
        Instance.new("UICorner", box).CornerRadius = UDim.new(0, 4)
        local padding = Instance.new("UIPadding")
        padding.PaddingLeft = UDim.new(0, 6)
        padding.PaddingRight = UDim.new(0, 6)
        padding.Parent = box
        local row = Instance.new("UIListLayout")
        row.FillDirection = Enum.FillDirection.Horizontal
        row.VerticalAlignment = Enum.VerticalAlignment.Center
        row.HorizontalAlignment = Enum.HorizontalAlignment.Center
        row.Padding = UDim.new(0, 4)
        row.Parent = box

        local icon = Instance.new("ImageLabel")
        icon.Name = "Icon"
        icon.Size = UDim2.fromOffset(9, 9)
        icon.BackgroundTransparency = 1
        icon.Visible = false
        icon.LayoutOrder = 1
        icon.ZIndex = 3
        icon.Parent = box

        local nameLabel = Instance.new("TextLabel")
        nameLabel.Name = "Name"
        nameLabel.AutomaticSize = Enum.AutomaticSize.X
        nameLabel.Size = UDim2.new(0, 0, 1, 0)
        nameLabel.BackgroundTransparency = 1
        nameLabel.Font = Enum.Font.GothamBold
        nameLabel.TextSize = 9
        nameLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
        nameLabel.TextStrokeTransparency = 0.35
        nameLabel.LayoutOrder = 2
        nameLabel.ZIndex = 3
        nameLabel.Parent = box

        local info = Instance.new("TextLabel")
        info.Name = "Info"
        info.AutomaticSize = Enum.AutomaticSize.X
        info.Size = UDim2.new(0, 0, 1, 0)
        info.BackgroundTransparency = 1
        info.Font = Enum.Font.GothamMedium
        info.TextSize = 9
        info.TextColor3 = Color3.fromRGB(230, 230, 230)
        info.RichText = true
        info.LayoutOrder = 3
        info.ZIndex = 3
        info.Parent = box

    end

    gui.Adornee = character:FindFirstChild("Head")
        or character:FindFirstChild("HumanoidRootPart")
        or character:FindFirstChildWhichIsA("BasePart")
    gui.StudsOffset = Vector3.new(0, 0.85, 0)

    local wrapper = gui:FindFirstChild("Wrapper")
    if wrapper then
        wrapper.Position = UDim2.new(0.5, 0, 0.5, -3)
        wrapper.AnchorPoint = Vector2.new(0.5, 1)
    end
    gui.Size = UDim2.fromOffset(110, 24)
    local box = wrapper and wrapper:FindFirstChild("Box")
    if box then box.Size = UDim2.fromOffset(0, 14) end
    local statusLabel = wrapper and wrapper:FindFirstChild("StatusText")
    local nameLabel = box and box:FindFirstChild("Name")
    local infoLabel = box and box:FindFirstChild("Info")
    local icon = box and box:FindFirstChild("Icon")
    if statusLabel then statusLabel.TextSize = 9; statusLabel.Size = UDim2.fromOffset(0, 8) end
    if nameLabel then nameLabel.TextSize = 9 end
    if infoLabel then infoLabel.TextSize = 9 end
    if icon then icon.Size = UDim2.fromOffset(9, 9) end
    if nameLabel then
        nameLabel.Text = data.name or ""
        nameLabel.Visible = data.name ~= nil and data.name ~= ""
        nameLabel.TextColor3 = data.isFovTarget and Color3.fromRGB(255, 48, 48) or Color3.fromRGB(255, 255, 255)
    end
    if infoLabel then
        infoLabel.Text = data.infoRich or ""
        infoLabel.Visible = data.infoRich ~= nil and data.infoRich ~= ""
    end
    if icon then
        icon.Image = data.icon or ""
        icon.Visible = data.icon ~= nil and data.icon ~= ""
    end
    if statusLabel then
        statusLabel.Text = data.status or ""
        statusLabel.Visible = data.status ~= nil and data.status ~= ""
        if data.status == "HOOKED" then
            statusLabel.TextColor3 = Color3.fromRGB(255, 50, 50)
        elseif data.status == "DOWN" then
            statusLabel.TextColor3 = Color3.fromRGB(255, 150, 50)
        elseif data.status == "INJURED" then
            statusLabel.TextColor3 = Color3.fromRGB(255, 255, 50)
        else
            statusLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
        end
    end
end

local function NexXhub_ESPApplyESP(plr, camPos)
    if not plr or plr == LocalPlayer or not plr.Parent then return end
    local char = plr.Character
    local root = char and (char:FindFirstChild("HumanoidRootPart") or char:FindFirstChild("Torso") or char:FindFirstChild("UpperTorso"))
    if not char or not root then return end
    local killer = NexXhub_IsKiller(plr)
    local enabled = killer and NexXhub_ESP.KillerEnabled or (not killer and (NexXhub_ESP.Player or NexXhub_ESP.HookCount))
    local tagName = killer and "KE_Text" or "PE_Text"
    local highlightName = killer and "KEH" or "PEH"
    local color = killer and NexXhub_ESP.KillerColor or NexXhub_ESP.SurvivorColor
    local distance = (camPos - root.Position).Magnitude
    local maxDistance = NexXhub_ESP.SurvivorDistance
    if not enabled or distance > (tonumber(maxDistance) or 500) then
        for _, name in ipairs({tagName, highlightName}) do
            local old = char:FindFirstChild(name)
            if old then old:Destroy() end
        end
        return
    end

    local highlight = char:FindFirstChild(highlightName)
    if not highlight then
        highlight = Instance.new("Highlight")
        highlight.Name = highlightName
        highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
        highlight.Parent = char
    end
    highlight.Adornee = char
    highlight.FillColor = color
    highlight.OutlineColor = color
    highlight.FillTransparency = NexXhub_ESP.OutlineAll and 1 or (_G.NexXhubESPTransparency or NexXhub_ESP.FillTransparency)
    highlight.OutlineTransparency = 0

    distance = math.floor(distance + 0.5)
    local status = (not killer and NexXhub_ESP.Status) and NexXhub_ESPStatus(char) or nil
    local hookCountValue = (not killer and NexXhub_ESP.HookCount) and (tonumber(plr:GetAttribute("HookCount")) or 0) or nil
    local hookCount = hookCountValue and (hookCountValue == 1 and "I" or hookCountValue == 2 and "II" or hookCountValue >= 3 and "III" or nil) or nil
    local name = (killer and NexXhub_ESP.KillerName or (not killer and NexXhub_ESP.PlayerName)) and plr.Name or nil
    if killer and name then
        local selected = plr:GetAttribute("SelectedKiller")
        if not selected then
            local selectedValue = plr:FindFirstChild("SelectedKiller")
            if selectedValue then pcall(function() selected = selectedValue.Value end) end
        end
        if selected and tostring(selected) ~= "" then name = tostring(selected) end
    end
    local itemIcon
    if not killer and NexXhub_ESP.ItemIcon then
        local item = plr:GetAttribute("EquippedItem")
        if item and item ~= "" then itemIcon = NexXhub_GetItemImage(tostring(item)) end
    end
    local fovTarget = rawget(_G, "NexXhub_SilentVeilFOVTarget") == char
    local info = NexXhub_ESPInfoRich(NexXhub_ESP.PlayerShowDistance and distance or nil, hookCount, fovTarget, killer)
    if name or info ~= "" or itemIcon or status then
        NexXhub_ESPCreateModernESP(char, tagName, {name=name, infoRich=info, status=status, color=color, icon=itemIcon, isFovTarget=fovTarget})
    else
        local old = char:FindFirstChild(tagName)
        if old then old:Destroy() end
    end
end

local function NexXhub_ESPKillerWarn()
    local character = LocalPlayer.Character
    local root = character and character:FindFirstChild("HumanoidRootPart")
    if not root or not NexXhub_ESP.KillerWarn or NexXhub_IsKiller(LocalPlayer) then
        local old = root and root:FindFirstChild("KillerWarn")
        if old then old:Destroy() end
        return
    end
    local nearest = math.huge
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer and NexXhub_IsKiller(plr) and plr.Character then
            local killerRoot = plr.Character:FindFirstChild("HumanoidRootPart")
            if killerRoot then nearest = math.min(nearest, (killerRoot.Position - root.Position).Magnitude) end
        end
    end
    local warn = root:FindFirstChild("KillerWarn")
    if nearest <= 80 then
        if not warn then
            warn = Instance.new("BillboardGui")
            warn.Name = "KillerWarn"
            warn.Size = UDim2.fromOffset(30, 30)
            warn.AlwaysOnTop = true
            warn.StudsOffset = Vector3.new(0, 4, 0)
            warn.Parent = root
            local label = Instance.new("TextLabel")
            label.Name = "WarnText"
            label.Size = UDim2.fromScale(1, 1)
            label.BackgroundTransparency = 1
            label.TextScaled = true
            label.TextStrokeTransparency = 0
            label.Font = Enum.Font.GothamBlack
            label.Parent = warn
        end
        local label = warn:FindFirstChild("WarnText")
        if label then
            label.Text = nearest <= 40 and "!!" or "!"
            label.TextColor3 = nearest <= 40 and Color3.fromRGB(255, 0, 0) or Color3.fromRGB(255, 255, 0)
        end
    elseif warn then warn:Destroy() end
end

local function NexXhub_RefreshPlayerESPConnection()
    if NexXhub_ESP.Player or NexXhub_ESP.KillerEnabled or NexXhub_ESP.KillerWarn or NexXhub_ESP.HookCount then
        if not _G.NexXhub_PlayerESP_Running then
            _G.NexXhub_PlayerESP_Running = true
            local last = 0
            setConn("NexXhub_PlayerESP", RunService.Heartbeat:Connect(function()
                local now = os.clock()
                if now - last < 1.0 then return end
                last = now
                local camera = workspace.CurrentCamera
                if not camera then return end
                local pos = camera.CFrame.Position
                for _, plr in ipairs(Players:GetPlayers()) do pcall(NexXhub_ESPApplyESP, plr, pos) end
                pcall(NexXhub_ESPKillerWarn)
            end))
        end
        -- Color-only FOV pass: update existing labels every rendered frame,
        -- independently of the slower 1-second ESP creation/refresh worker.
        if not _G.NexXhub_PlayerESP_FOVColorRunning then
            _G.NexXhub_PlayerESP_FOVColorRunning = true
            setConn("NexXhub_PlayerESP_FOVColor", RunService.RenderStepped:Connect(function()
                local target = rawget(_G, "NexXhub_SilentVeilFOVTarget")
                for _, plr in ipairs(Players:GetPlayers()) do
                    if plr ~= LocalPlayer then
                        local char = plr.Character
                        if char then
                            local isKillerPlr = NexXhub_IsKiller(plr)
                            local tagName = isKillerPlr and "KE_Text" or "PE_Text"
                            local gui = char:FindFirstChild(tagName)
                            local wrapper = gui and gui:FindFirstChild("Wrapper")
                            local box = wrapper and wrapper:FindFirstChild("Box")
                            local nameLabel = box and box:FindFirstChild("Name")
                            local infoLabel = box and box:FindFirstChild("Info")
                            local inside = target == char
                            if nameLabel then
                                nameLabel.TextColor3 = inside and Color3.fromRGB(255, 48, 48) or Color3.fromRGB(255, 255, 255)
                            end
                            if infoLabel and infoLabel.RichText then
                                local distanceColor = (inside or isKillerPlr) and "#FF3030" or "#00FF00"
                                infoLabel.Text = infoLabel.Text:gsub('(<font color=")[^"]+("%>%[%d+s%]</font>)', '%1' .. distanceColor .. '%2')
                            end
                        end
                    end
                end
            end))
        end
    else
        disconnect("NexXhub_PlayerESP")
        disconnect("NexXhub_PlayerESP_FOVColor")
        _G.NexXhub_PlayerESP_Running = false
        _G.NexXhub_PlayerESP_FOVColorRunning = false
        NexXhub_ClearPlayerESP()
    end
end

CreateToggle(VisualESP, "Player ESP", true, function(state)
    NexXhub_ESP.Player = state
    NexXhub_RefreshPlayerESPConnection()
end)
CreateToggle(VisualESP, "ESP Name", false, function(v) NexXhub_ESP.PlayerName = v; NexXhub_RefreshPlayerESPConnection() end)
CreateToggle(VisualESP, "ESP Distance", false, function(v) NexXhub_ESP.PlayerShowDistance = v; NexXhub_RefreshPlayerESPConnection() end)
CreateToggle(VisualESP, "ESP Status Survivor", false, function(v) NexXhub_ESP.Status = v; NexXhub_RefreshPlayerESPConnection() end)
CreateToggle(VisualESP, "ESP Item Icon", false, function(v) NexXhub_ESP.ItemIcon = v; NexXhub_RefreshPlayerESPConnection() end)
CreateToggle(VisualESP, "ESP Hook Count", false, function(v) NexXhub_ESP.HookCount = v; NexXhub_RefreshPlayerESPConnection() end)
CreateToggle(VisualESP, "ESP Killer Warn", false, function(v)
    NexXhub_ESP.KillerWarn = v
    NexXhub_RefreshPlayerESPConnection()
end)
CreateColorPicker(VisualESP, "Player ESP Color", NexXhub_ESP.SurvivorColor, function(c) NexXhub_ESP.SurvivorColor = c end)
CreateSlider(VisualESP, "ESP Max Distance", 25, 600, 500, " studs", function(v) NexXhub_ESP.SurvivorDistance = tonumber(v) or 500; NexXhub_RefreshPlayerESPConnection() end)
CreateToggle(VisualESP, "Killer ESP", true, function(v)
    NexXhub_ESP.KillerEnabled = v
    NexXhub_RefreshPlayerESPConnection()
end)
CreateToggle(VisualESP, "Killer ESP Name", false, function(v) NexXhub_ESP.KillerName = v end)
CreateColorPicker(VisualESP, "Killer ESP Color", NexXhub_ESP.KillerColor, function(c) NexXhub_ESP.KillerColor = c end)
-- Apply the requested default-on player and killer ESP immediately at execution.
if ToggleRegistry["player_esp"] then ToggleRegistry["player_esp"].setState(true, true) end
if ToggleRegistry["killer_esp"] then ToggleRegistry["killer_esp"].setState(true, true) end
if ToggleRegistry["esp_distance"] then ToggleRegistry["esp_distance"].setState(false, true) end
CreateToggle(VisualESP, "Mode Outline ESP", true, function(v) NexXhub_ESP.OutlineAll = v; NexXhub_RefreshPlayerESPConnection() end)
CreateButton(VisualESP, "Refresh All Player ESP", function()
    NexXhub_ClearPlayerESP()
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LocalPlayer and p.Character then pcall(NexXhub_ESPApplyESP, p, workspace.CurrentCamera.CFrame.Position) end
    end
end)

end, function(e) logQuiet("[NexXhub] ESP block error: " .. tostring(e)) end)

local NexXhubObjectESPSection = CreateSection(VisualTab, "OBJECT ESP", false)
_G.NexXhubESPTransparency = 0.7

-- NexXhub Dynamic Map ESP: Generator and Hook scanner/renderer.
-- Only Generator and Hook are replaced here; Gate and all other NexXhub ESP remain intact.
xpcall(function()
    local GeneratorESP = { Enabled = false }
    local MapObjectESP = {
        Hook = false, Gate = false, ShowProgress = false, Distance = math.huge,
        GeneratorColor = Color3.fromRGB(255, 255, 0),
        HookColor = Color3.fromRGB(255, 105, 180),
        GateColor = Color3.fromRGB(255, 255, 255),
    }

    local generators, hooks, gates = {}, {}, {}
    local objectHighlights = setmetatable({}, { __mode = "k" })
    local generatorLabels = setmetatable({}, { __mode = "k" })
    local scanLast, scanBusy, updateLast = 0, false, 0
    local Bridge
    local SCAN_INTERVAL, UPDATE_INTERVAL = 6, 1.0 -- Lightweight cadence: map scan every 6s; ESP refresh every 1s

    local function valid(obj)
        return obj ~= nil and obj.Parent ~= nil
    end

    local function targetPart(obj)
        if not valid(obj) then return nil end
        if obj:IsA("BasePart") then return obj end
        if obj:IsA("Model") or obj:IsA("Folder") then
            return obj:FindFirstChild("HookPoint", true)
                or (obj:IsA("Model") and obj.PrimaryPart)
                or obj:FindFirstChild("Handle", true)
                or obj:FindFirstChildWhichIsA("BasePart", true)
        end
        return nil
    end

    local function clearHighlight(obj)
        local h = objectHighlights[obj]
        if h then pcall(function() h:Destroy() end) end
        objectHighlights[obj] = nil
        if valid(obj) then
            local old = obj:FindFirstChild("__NexXhubObjectOutline")
            if old then pcall(function() old:Destroy() end) end
        end
    end

    -- NexXhub highlight behavior, adapted to Outline-only and isolated ownership.
    local function applyOutline(obj, color)
        if not valid(obj) then return end
        local adornee = obj:IsA("Model") and obj or targetPart(obj)
        if not adornee then return end
        local h = objectHighlights[obj]
        if not h or not h.Parent then
            h = UI.newBoxHL()
            h.Name = "__NexXhubObjectOutline"
            h.Adornee = adornee
            h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
            h.Parent = obj
            objectHighlights[obj] = h
        end
        h.Enabled = true
        h.FillColor = color
        h.OutlineColor = color
        h.FillTransparency = MapObjectESP.ShowOutline and 1 or (_G.NexXhubESPTransparency or 0.7)
        h.OutlineTransparency = 0
    end

    local function clearGeneratorLabel(obj)
        local gui = generatorLabels[obj]
        if gui then pcall(function() gui:Destroy() end) end
        generatorLabels[obj] = nil
    end

    local function generatorProgress(model)
        -- Prefer authoritative game attributes/values; otherwise count completed
        -- GeneratorPoint parts without inventing a percentage.
        local candidates = {"RepairProgress", "ProgressRepair", "Progress", "Repair"}
        for _, key in ipairs(candidates) do
            local value = model:GetAttribute(key)
            if typeof(value) == "number" then
                return math.clamp(math.floor(value), 0, 100)
            end
        end
        for _, key in ipairs(candidates) do
            local valueObj = model:FindFirstChild(key, true)
            if valueObj and (valueObj:IsA("NumberValue") or valueObj:IsA("IntValue")) then
                return math.clamp(math.floor(valueObj.Value), 0, 100)
            end
        end
        local points, completed = {}, 0
        for _, child in ipairs(model:GetDescendants()) do
            if child:IsA("BasePart") and child.Name:find("GeneratorPoint", 1, true) then
                points[#points + 1] = child
                local done = child:GetAttribute("Completed") == true
                    or child:GetAttribute("Repaired") == true
                local status = child:FindFirstChild("Completed")
                    or child:FindFirstChild("Repaired")
                if status and status:IsA("BoolValue") and status.Value then done = true end
                if done then completed = completed + 1 end
            end
        end
        if #points > 0 then return math.floor((completed / #points) * 100) end
        return 0
    end

    local function updateGeneratorLabel(model, index, progressColor)
        if not valid(model) then return end
        local part = targetPart(model)
        if not part then return end
        local gui = generatorLabels[model]
        if not gui or not gui.Parent then
            gui = Instance.new("BillboardGui")
            gui.Name = "__NexXhubGeneratorProgress"
            gui.Size = UDim2.fromOffset(110, 24)
            gui.StudsOffset = Vector3.new(0, 2.2, 0)
            gui.AlwaysOnTop = true
            gui.Adornee = part
            gui.Parent = model
            local label = Instance.new("TextLabel")
            label.Name = "Progress"
            label.Size = UDim2.fromScale(1, 1)
            label.BackgroundTransparency = 1
            label.TextColor3 = Color3.fromRGB(255, 255, 255)
            label.TextStrokeColor3 = Color3.new(0, 0, 0)
            label.TextStrokeTransparency = 0
            label.Font = Enum.Font.GothamBold
            label.TextSize = 9
            label.TextScaled = false
            label.RichText = true
            label.Parent = gui
            generatorLabels[model] = gui
        end
        gui.Adornee = part
        local label = gui:FindFirstChild("Progress")
        if label then
            local progress = generatorProgress(model)
            local repairing = tonumber(model:GetAttribute("PlayersRepairingCount")) or 0
            local pc = progressColor or MapObjectESP.GeneratorColor
            local hex = string.format("#%02X%02X%02X", math.floor(pc.R * 255 + 0.5), math.floor(pc.G * 255 + 0.5), math.floor(pc.B * 255 + 0.5))
            label.Text = repairing > 0
                and string.format('<font color="#FFFFFF">GEN%d</font> <font color="%s">[%d%%] (%d plyr)</font>', index, hex, progress, repairing)
                or string.format('<font color="#FFFFFF">GEN%d</font> <font color="%s">[%d%%]</font>', index, hex, progress)
        end
    end

    local function removeMissing(oldList, newList, clearLabel)
        local seen = {}
        for _, obj in ipairs(newList) do seen[obj] = true end
        for _, obj in ipairs(oldList) do
            if not seen[obj] then
                clearHighlight(obj)
                if clearLabel then clearGeneratorLabel(obj) end
            end
        end
    end

    local function scanMapObjects()
        if scanBusy then return end
        scanBusy = true
        task.spawn(function()
            local ok, err = pcall(function()
                local map = workspace:FindFirstChild("Map")
                local root = map or workspace
                local descendants = root:GetDescendants()
                local genList, hookList, gateList = {}, {}, {}
                local seenGen, seenHook, seenGate, characters = {}, {}, {}, {}
                for _, player in ipairs(Players:GetPlayers()) do
                    if player.Character then characters[player.Character] = true end
                end

                -- NexXhub object-scanner-style batched scan; refreshes on map changes.
                for i, inst in ipairs(descendants) do
                    if i % 1200 == 0 then task.wait() end
                    local name = inst.Name
                    if name == "Generator" or name == "GeneratorPoint" then
                        -- Match Hook ESP detection: resolve GeneratorPoint parts
                        -- to their owning Generator model, with loose-object fallback.
                        local generatorObject = inst
                        if name == "GeneratorPoint" then
                            local parentModel = inst:FindFirstAncestorWhichIsA("Model")
                            if parentModel and parentModel.Name == "Generator" then
                                generatorObject = parentModel
                            end
                        end

                        local generatorPart = nil
                        if generatorObject:IsA("BasePart") then
                            generatorPart = generatorObject
                        elseif generatorObject:IsA("Model") or generatorObject:IsA("Folder") then
                            generatorPart = generatorObject:FindFirstChild("GeneratorPoint", true)
                                or (generatorObject:IsA("Model") and generatorObject.PrimaryPart)
                                or generatorObject:FindFirstChild("Handle", true)
                                or generatorObject:FindFirstChildWhichIsA("BasePart", true)
                        end

                        if generatorPart and not seenGen[generatorObject] then
                            seenGen[generatorObject] = true
                            genList[#genList + 1] = generatorObject
                        end
                    elseif name == "Hook" or name == "HookPoint" then
                        -- NexXhub hook detection, adapted only to
                        -- NexXhub's existing hook list and outline renderer.
                        local isCharacterPart = false
                        local ancestor = inst
                        while ancestor and ancestor ~= workspace and ancestor ~= map do
                            if characters[ancestor] then
                                isCharacterPart = true
                                break
                            end
                            ancestor = ancestor.Parent
                        end

                        if not isCharacterPart then
                            local hookPart = nil
                            if inst:IsA("BasePart") then
                                hookPart = inst
                            elseif inst:IsA("Model") or inst:IsA("Folder") then
                                hookPart = inst:FindFirstChild("HookPoint")
                                    or (inst:IsA("Model") and inst.PrimaryPart)
                                    or inst:FindFirstChild("Handle")
                                    or inst:FindFirstChildWhichIsA("BasePart")
                            end

                            if hookPart then
                                -- Prefer the full Hook model for a clean outline; fall back to
                                -- the detected Hook/HookPoint part when the map uses loose parts.
                                local hookObject = inst
                                if inst.Name == "HookPoint" then
                                    local parentModel = inst:FindFirstAncestorWhichIsA("Model")
                                    if parentModel and parentModel.Name == "Hook" then hookObject = parentModel end
                                elseif inst:IsA("BasePart") then
                                    local parentModel = inst:FindFirstAncestorWhichIsA("Model")
                                    if parentModel and parentModel.Name == "Hook" then hookObject = parentModel end
                                end
                                if not seenHook[hookObject] then
                                    seenHook[hookObject] = true
                                    hookList[#hookList + 1] = hookObject
                                end
                            end
                        end
                    end
                    if map then
                        local lower = name:lower()
                        if not (lower:find("spot", 1, true) or lower:find("spawn", 1, true)
                            or lower:find("marker", 1, true) or lower:find("point", 1, true)) then
                            local lever = name == "ExitLever" and inst or inst:FindFirstChild("ExitLever", true)
                            if lever and not seenGate[lever] then
                                seenGate[lever] = true
                                gateList[#gateList + 1] = lever
                            end
                        end
                    end
                end

                removeMissing(generators, genList, true)
                removeMissing(hooks, hookList, false)
                removeMissing(gates, gateList, false)
                generators, hooks, gates = genList, hookList, gateList
                if Bridge then
                    Bridge.Generators, Bridge.Hooks, Bridge.Gates = generators, hooks, gates
                end
            end)
            if not ok then logQuiet("[NexXhub] ESP scan: " .. tostring(err)) end
            scanBusy = false
        end)
    end

    local function clearList(list, clearLabel)
        for _, obj in ipairs(list) do
            clearHighlight(obj)
            if clearLabel then clearGeneratorLabel(obj) end
        end
    end

    Bridge = {
        Generator = GeneratorESP, Map = MapObjectESP,
        ClearObject = function(obj) clearHighlight(obj); clearGeneratorLabel(obj) end,
        ClearHookObject = clearHighlight,
        ClearLabel = clearGeneratorLabel,
        Generators = generators, Hooks = hooks, Gates = gates,
    }
    _G.NexXhubObjectESPBridge = Bridge

    setConn("NexXhub_GeneratorESP", RunService.Heartbeat:Connect(function()
        local now = os.clock()
        if now - updateLast < UPDATE_INTERVAL then return end
        updateLast = now

        local genOn, hookOn, gateOn = GeneratorESP.Enabled, MapObjectESP.Hook, MapObjectESP.Gate
        local progOn = MapObjectESP.ShowProgress == true -- progress label works even when ESP Generator is off
        if not (genOn or progOn or hookOn or gateOn) then
            clearList(generators, true)
            clearList(hooks, false)
            clearList(gates, false)
            return
        end

        if now - scanLast >= SCAN_INTERVAL then
            scanLast = now
            scanMapObjects()
        end

        -- NexXhub global ESP pass: every discovered object is rendered,
        -- independent of the local player's position or camera distance.
        local function inRange(obj)
            return valid(obj) and targetPart(obj) ~= nil
        end

        local genIndex = 0
        for _, obj in ipairs(generators) do
            if (genOn or progOn) and valid(obj) and inRange(obj) then
                genIndex = genIndex + 1
                local progress = generatorProgress(obj)
                local genColor = progress >= 100 and Color3.fromRGB(0, 255, 0) or MapObjectESP.GeneratorColor
                if genOn then
                    applyOutline(obj, genColor)
                else
                    clearHighlight(obj)
                end
                if progOn then
                    updateGeneratorLabel(obj, genIndex, genColor)
                    local genGui = generatorLabels[obj]
                    local genText = genGui and genGui:FindFirstChild("Progress")
                    if genText then genText.TextColor3 = genColor end
                else
                    clearGeneratorLabel(obj)
                end
            else
                clearHighlight(obj)
                clearGeneratorLabel(obj)
            end
        end

        for _, obj in ipairs(hooks) do
            if hookOn and valid(obj) and inRange(obj) then
                applyOutline(obj, MapObjectESP.HookColor)
            else
                clearHighlight(obj)
            end
        end

        -- ESP Gate sekarang dirender oleh blok "ESP GATE (Nux)" di bawah; outline gate lama dimatikan.
        for _, obj in ipairs(gates) do clearHighlight(obj) end
    end))

    setConn("NexXhub_ESP_MapAdded", workspace.DescendantAdded:Connect(function(inst)
        local n = inst.Name:lower()
        if n == "generator" or n == "generatorpoint" or n == "hook" or n == "hookpoint" or n == "exitlever" then
            scanLast = 0
        end
    end))
    setConn("NexXhub_ESP_MapRemoved", workspace.DescendantRemoving:Connect(function(inst)
        if objectHighlights[inst] then clearHighlight(inst) end
        if generatorLabels[inst] then clearGeneratorLabel(inst) end
        scanLast = 0
    end))
end, function(e) logQuiet("[NexXhub] object ESP error: " .. tostring(e)) end)

-- ESP GATE (Hypnosis): hanya Highlight pada ExitLever (tanpa nama, tanpa jarak).
-- Dikendalikan toggle "ESP Gate" + "Gate ESP Color" yang sudah ada (Bridge.Map.Gate / GateColor).
xpcall(function()
    local Bridge = _G.NexXhubObjectESPBridge
    if not (Bridge and Bridge.Map) then return end

    local CachedLever = {}   -- [ExitLever] = true
    local MutedGameHl = {}   -- [Highlight bawaan game yang kita matikan] = true

    local function cacheLever(obj)
        if obj.Name == "ExitLever" then CachedLever[obj] = true end
    end
    local GateBoxes = setmetatable({}, { __mode = "k" })
    local function clearLever(lever)
        local box = GateBoxes[lever]
        if box then pcall(function() box:Destroy() end); GateBoxes[lever] = nil end
        local hl = lever:FindFirstChild("GateHL")
        if hl then hl:Destroy() end
    end
    local function muteGameHighlights(container)
        for _, c in ipairs(container:GetChildren()) do
            if c:IsA("Highlight") and c.Name ~= "GateHL" and c.Enabled then
                MutedGameHl[c] = true
                c.Enabled = false
            end
        end
    end
    local function restoreGameHighlights()
        for hl in pairs(MutedGameHl) do
            if hl and hl.Parent then pcall(function() hl.Enabled = true end) end
            MutedGameHl[hl] = nil
        end
    end
    local function ensureHighlight(lever, color)
        local hl = GateBoxes[lever]
        if not hl or not hl.Parent then
            hl = UI.newBoxHL()
            hl.Name = "GateHL"
            hl.FillTransparency = 0.5
            hl.OutlineTransparency = 0
            hl.Adornee = lever
            hl.Parent = lever
            GateBoxes[lever] = hl
        end
        hl.FillColor = color
        hl.OutlineColor = color
        hl.Enabled = true
    end

    for _, obj in ipairs(workspace:GetDescendants()) do cacheLever(obj) end
    setConn("NexXhub_GateESP_Added", workspace.DescendantAdded:Connect(cacheLever))
    setConn("NexXhub_GateESP_Removed", workspace.DescendantRemoving:Connect(function(obj)
        if CachedLever[obj] then
            pcall(clearLever, obj)
            CachedLever[obj] = nil
        end
    end))

    local last, wasOn = 0, false
    setConn("NexXhub_GateESP_Loop", RunService.Heartbeat:Connect(function()
        local now = os.clock()
        if now - last < 0.1 then return end
        last = now
        if Bridge.Map.Gate ~= true then
            if wasOn then
                wasOn = false
                for lever in pairs(CachedLever) do pcall(clearLever, lever) end
                restoreGameHighlights()
            end
            return
        end
        wasOn = true
        local color = Bridge.Map.GateColor or Color3.fromRGB(255, 255, 0)
        for lever in pairs(CachedLever) do
            if lever.Parent then
                pcall(function()
                    muteGameHighlights(lever)
                    local mainPart = lever:FindFirstChild("Main")
                    if mainPart then muteGameHighlights(mainPart) end
                    ensureHighlight(lever, color)
                end)
            else
                CachedLever[lever] = nil
            end
        end
    end))
end, function(e) logQuiet("[NexXhub] gate esp (hypnosis) error: " .. tostring(e)) end)

-- NexXhub Map Object ESP: Pallet, Window and SCP. Generator ESP remains separate.
xpcall(function()
    local OESP = { Pallet = false, Vault = false, Window = false, SCP = false, Distance = math.huge }
    local COLORS = {
        Pallet = Color3.fromRGB(60, 255, 255),
        Window = Color3.fromRGB(60, 255, 255),
        SCP = Color3.fromRGB(255, 0, 255),
    }
    local ESPObjects, CachedSCP, CachedPallet = {}, {}, {}
    local WindowObjects = {}
    local Workspace = workspace

    local function PalletGone(obj)
        if not obj or not obj.Parent then return true end
        if obj:GetAttribute("Destroyed") == true or obj:GetAttribute("Broken") == true then return true end
        return obj:FindFirstChildWhichIsA("BasePart", true) == nil
    end

    local CollectionService = game:GetService("CollectionService")
    local lastPalletScan = 0

    local function IsPalletName(n)
        n = string.lower(n)
        return n == "pallet" or n == "palletwrong"
    end

    -- cari root pallet dari sebuah instance (Model/Folder bernama Pallet/Palletwrong, atau model kecil terdekat)
    local function PalletRoot(inst)
        local p, fallback = inst, nil
        while p and p ~= Workspace do
            if (p:IsA("Model") or p:IsA("Folder")) and IsPalletName(p.Name) then
                local top = p
                local q = p.Parent
                while q and q ~= Workspace do
                    if (q:IsA("Model") or q:IsA("Folder")) and IsPalletName(q.Name) then top = q end
                    q = q.Parent
                end
                return top
            end
            if not fallback and p:IsA("Model") then fallback = p end
            p = p.Parent
        end
        return fallback
    end

    local function ScanPallets()
        local function add(inst)
            local root = PalletRoot(inst)
            if root then CachedPallet[root] = true end
        end
        for _, tag in ipairs({"PalletPointSlide", "PalletPoint"}) do
            for _, inst in ipairs(CollectionService:GetTagged(tag)) do pcall(add, inst) end
        end
        local map = Workspace:FindFirstChild("Map")
        if map then
            for _, inst in ipairs(map:GetDescendants()) do
                local n = inst.Name
                if n == "PalletPointSlide" or n == "PalletPoint" or (IsPalletName(n) and (inst:IsA("Model") or inst:IsA("Folder"))) then
                    pcall(add, inst)
                end
            end
        end
    end

    local function CacheObject(obj)
        if not obj then return end
        local ln = string.lower(obj.Name)
        if string.find(ln, "scp", 1, true) then CachedSCP[obj] = true end
        if IsPalletName(obj.Name) and (obj:IsA("Model") or obj:IsA("Folder")) then
            local root = PalletRoot(obj)
            if root then CachedPallet[root] = true end
        elseif obj.Name == "PalletPointSlide" or obj.Name == "PalletPoint" then
            local root = PalletRoot(obj)
            if root then CachedPallet[root] = true end
        end
    end

    local function RemoveESP(obj)
        if not obj then return end
        if ESPObjects[obj] then pcall(function() ESPObjects[obj]:Destroy() end); ESPObjects[obj] = nil end
    end

    local function CreateESP(obj, color)
        if not obj or not obj.Parent then return end
        if ESPObjects[obj] then
            ESPObjects[obj].FillColor = color
            ESPObjects[obj].OutlineColor = color
            ESPObjects[obj].FillTransparency = _G.NexXhubESPTransparency or 0.7
            return
        end
        local h = UI.newBoxHL()
        h.Name = "__NexXhubObjectESP__"
        h.Adornee = (obj:IsA("Model") or obj:IsA("BasePart")) and obj or obj:FindFirstChildWhichIsA("BasePart", true)
        h.FillColor = color
        h.OutlineColor = color
        h.FillTransparency = _G.NexXhubESPTransparency or 0.7
        h.OutlineTransparency = 0.3
        h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
        h.Parent = obj
        ESPObjects[obj] = h
        obj.AncestryChanged:Connect(function(_, parent) if not parent then RemoveESP(obj) end end)
    end

    local function GetObjectPosition(obj)
        if not obj then return nil end
        if obj:IsA("BasePart") then return obj.Position end
        if obj:IsA("Model") then
            local ok, pivot = pcall(function() return obj:GetPivot().Position end)
            if ok then return pivot end
            local part = obj:FindFirstChildWhichIsA("BasePart", true)
            return part and part.Position or nil
        end
        if obj:IsA("Folder") then
            local part = obj:FindFirstChildWhichIsA("BasePart", true)
            return part and part.Position or nil
        end
        return nil
    end

    local function UpdateSCPEsp(root)
        if not OESP.SCP then return end
        for obj in pairs(CachedSCP) do
            if obj and obj.Parent then
                local pos = GetObjectPosition(obj)
                if pos and (pos - root.Position).Magnitude <= OESP.Distance then
                    CreateESP(obj, COLORS.SCP)
                else
                    RemoveESP(obj)
                end
            end
        end
    end

    local function RemoveWindowESP(model)
        if not model then return end
        local data = WindowObjects[model]
        if data then
            if data.highlight then pcall(function() data.highlight:Destroy() end) end
            if data.box then pcall(function() data.box:Destroy() end) end
            if data.bottomPart and data.bottomPart.Parent then
                pcall(function()
                    local original = data.bottomPart:GetAttribute("ESP_OrigTrans")
                    if original ~= nil then
                        data.bottomPart.Transparency = original
                        data.bottomPart:SetAttribute("ESP_OrigTrans", nil)
                    end
                end)
            end
            WindowObjects[model] = nil
        end
    end

    local function HandleWindowObject(child)
        if not OESP.Vault or not child or child.Name ~= "VaultTrigger" then return end
        local model = child.Parent
        if not model or not model:IsA("Model") or WindowObjects[model] then return end
        local bottomPart = model:FindFirstChild("Bottom")
        if not bottomPart or not bottomPart:IsA("BasePart") then
            local bestSize = 0
            for _, part in ipairs(model:GetChildren()) do
                if part:IsA("BasePart") and part.Name ~= "VaultTrigger" and part.Name ~= "inviswall" and part.Size.Magnitude > bestSize then
                    bestSize = part.Size.Magnitude
                    bottomPart = part
                end
            end
        end
        if not bottomPart then return end
        if bottomPart:GetAttribute("ESP_OrigTrans") == nil then bottomPart:SetAttribute("ESP_OrigTrans", bottomPart.Transparency) end
        if bottomPart.Transparency > 0.5 then bottomPart.Transparency = 0.5 end
        local box = Instance.new("BoxHandleAdornment")
        box.Name = "GlutoWindowBox"
        box.Adornee = bottomPart
        box.Size = bottomPart.Size
        box.Color3 = COLORS.Window
        box.Transparency = 0.3
        box.AlwaysOnTop = true
        box.ZIndex = 5
        box.Parent = bottomPart
        local hl = UI.newBoxHL()
        hl.Name = "GlutoWindowHighlight"
        hl.Adornee = model
        hl.FillColor = COLORS.Window
        hl.FillTransparency = _G.NexXhubESPTransparency or 0.7
        hl.OutlineColor = COLORS.Window
        hl.OutlineTransparency = 0.1
        hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
        hl.Parent = model
        WindowObjects[model] = { highlight = hl, box = box, bottomPart = bottomPart }
    end

    local function ScanAllWindows()
        if not OESP.Vault then return end
        local map = Workspace:FindFirstChild("Map")
        if not map then return end
        for _, obj in ipairs(map:GetDescendants()) do
            if obj.Name == "VaultTrigger" then HandleWindowObject(obj) end
        end
    end

    local objectCacheReady = false
    local function EnsureObjectCache()
        if objectCacheReady then return end
        objectCacheReady = true
        local descendants = Workspace:GetDescendants()
        for i = 1, #descendants do CacheObject(descendants[i]) end
    end
    Workspace.DescendantAdded:Connect(function(obj)
        if objectCacheReady or OESP.Pallet or OESP.SCP then CacheObject(obj) end
        if obj.Name == "VaultTrigger" and OESP.Vault then task.defer(function() HandleWindowObject(obj) end) end
    end)
    Workspace.DescendantRemoving:Connect(function(obj)
        CachedSCP[obj] = nil; CachedPallet[obj] = nil
        RemoveESP(obj)
        if WindowObjects[obj] then RemoveWindowESP(obj) end
    end)

    local elapsed, lastScan = 0, 0
    setConn("NexXhub_ObjectESP", RunService.Heartbeat:Connect(function(dt)
        elapsed = elapsed + dt
        if elapsed < 0.5 then return end -- Lightweight cadence: cached ESP render/update every 1s; object types remain unchanged
        elapsed = 0
        local anyEnabled = OESP.Pallet or OESP.Vault or OESP.SCP
        if not anyEnabled then return end
        EnsureObjectCache()
        if os.clock() - lastScan >= 10 then
            lastScan = os.clock()
            if OESP.Vault then ScanAllWindows() end
        end
        local root = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
        if not root then return end
        if OESP.Pallet and os.clock() - lastPalletScan > 4 then
            lastPalletScan = os.clock()
            pcall(ScanPallets)
        end
        if OESP.Pallet then
            for obj in pairs(CachedPallet) do
                if not obj.Parent then
                    CachedPallet[obj] = nil
                    RemoveESP(obj)
                elseif PalletGone(obj) then
                    RemoveESP(obj)
                else
                    local pos = GetObjectPosition(obj)
                    if pos and (pos - root.Position).Magnitude <= OESP.Distance then
                        CreateESP(obj, COLORS.Pallet)
                    else
                        RemoveESP(obj)
                    end
                end
            end
        end
        if OESP.SCP then UpdateSCPEsp(root) end
    end))

    local ObjectESPSection = NexXhubObjectESPSection
    local Bridge = _G.NexXhubObjectESPBridge
    CreateToggle(ObjectESPSection, "ESP Generator", false, function(v)
        Bridge.Generator.Enabled = v
        if not v then
            -- Only the outline is removed; the progress label is controlled by "Show Progress Gen".
            for _, obj in ipairs(Bridge.Generators or {}) do Bridge.ClearHookObject(obj) end
        end
    end)
    CreateToggle(ObjectESPSection, "Show Progress Gen", false, function(v)
        Bridge.Map.ShowProgress = v
        if not v then
            -- Existing generator labels are refreshed by the renderer on its next heartbeat.
            for _, obj in ipairs(Bridge.Generators or {}) do Bridge.ClearLabel(obj) end
        end
    end)
    CreateToggle(ObjectESPSection, "ESP Pallet", false, function(v)
        OESP.Pallet = v
        if v then EnsureObjectCache(); lastPalletScan = os.clock(); pcall(ScanPallets) else for obj in pairs(CachedPallet) do RemoveESP(obj) end end
    end)
    CreateToggle(ObjectESPSection, "ESP Vault", false, function(v)
        -- This source detects VaultTrigger through the existing window renderer.
        OESP.Vault = v
        if v then EnsureObjectCache(); ScanAllWindows()
        else for model in pairs(WindowObjects) do RemoveWindowESP(model) end end
    end)
    CreateToggle(ObjectESPSection, "ESP Hook", false, function(v)
        Bridge.Map.Hook = v
        if not v then
            for _, obj in ipairs(Bridge.Hooks or {}) do Bridge.ClearHookObject(obj) end
        end
    end)
    CreateToggle(ObjectESPSection, "ESP Gate", false, function(v)
        Bridge.Map.Gate = v
        if not v then
            for _, obj in ipairs(Bridge.Gates or {}) do Bridge.ClearObject(obj) end
        end
    end)
    CreateToggle(ObjectESPSection, "ESP SCP", false, function(v)
        OESP.SCP = v
        if v then EnsureObjectCache() else for obj in pairs(CachedSCP) do RemoveESP(obj) end end
    end)

    -- Bear Trap ESP: independent lightweight scanner, rendered inside the Visual > Object ESP section.
    local BearTrapESP = {
        Enabled = false,
        Color = Color3.fromRGB(180, 120, 255),
        MaxDistance = 500,
        Highlights = setmetatable({}, { __mode = "k" }),
        Generation = 0,
    }

    local function IsBearTrapObject(obj)
        if not obj or not obj.Parent then return false end
        local name = string.lower(obj.Name or "")
        name = name:gsub("[%s_%-]", "")
        return name == "beartrap" or name == "beartrapmodel"
            or name:find("beartrap", 1, true) ~= nil
    end

    local function GetBearTrapAdornee(obj)
        if obj:IsA("BasePart") then return obj end
        if obj:IsA("Model") then
            return obj.PrimaryPart or obj:FindFirstChildWhichIsA("BasePart", true)
        end
        return obj:FindFirstChildWhichIsA("BasePart", true)
    end

    local function ClearBearTrapESP()
        for obj, highlight in pairs(BearTrapESP.Highlights) do
            if highlight then pcall(function() highlight:Destroy() end) end
            if obj then
                local label = obj:FindFirstChild("__NexXhubBearTrapLabel")
                if label then pcall(function() label:Destroy() end) end
            end
            BearTrapESP.Highlights[obj] = nil
        end
    end

    local function ApplyBearTrapESP(obj, root)
        if not IsBearTrapObject(obj) then return end
        local adornee = GetBearTrapAdornee(obj)
        if not adornee or not root then return end
        if (adornee.Position - root.Position).Magnitude > BearTrapESP.MaxDistance then return end
        local h = BearTrapESP.Highlights[obj]
        if not h or not h.Parent then
            h = UI.newBoxHL()
            h.Name = "NexXhub_BearTrap_ESP"
            h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
            h.FillTransparency = _G.NexXhubESPTransparency or 0.7
            h.OutlineTransparency = 0
            h.Parent = obj
            BearTrapESP.Highlights[obj] = h
        end
        h.Adornee = obj
        h.FillColor = BearTrapESP.Color
        h.OutlineColor = BearTrapESP.Color
        h.Enabled = true

        -- Name label removed by request; keep the Bear Trap Highlight ESP only.
        local label = obj:FindFirstChild("__NexXhubBearTrapLabel")
        if label then pcall(function() label:Destroy() end) end
    end

    local function StartBearTrapESP()
        BearTrapESP.Generation += 1
        local generation = BearTrapESP.Generation
        task.spawn(function()
            while BearTrapESP.Enabled and generation == BearTrapESP.Generation do
                local char = LocalPlayer.Character
                local root = char and char:FindFirstChild("HumanoidRootPart")
                if root then
                    for _, obj in ipairs(workspace:GetDescendants()) do
                        if not BearTrapESP.Enabled or generation ~= BearTrapESP.Generation then break end
                        if IsBearTrapObject(obj) then
                            pcall(ApplyBearTrapESP, obj, root)
                        end
                    end
                end
                for obj, h in pairs(BearTrapESP.Highlights) do
                    if not obj or not obj.Parent or not h or not h.Parent then
                        if h then pcall(function() h:Destroy() end) end
                        if obj then
                            local label = obj:FindFirstChild("__NexXhubBearTrapLabel")
                            if label then pcall(function() label:Destroy() end) end
                        end
                        BearTrapESP.Highlights[obj] = nil
                    end
                end
                task.wait(2.5)
            end
        end)
    end

    CreateToggle(ObjectESPSection, "ESP Bear Trap", true, function(v)
        BearTrapESP.Enabled = v == true
        if BearTrapESP.Enabled then
            StartBearTrapESP()
        else
            BearTrapESP.Generation += 1
            ClearBearTrapESP()
        end
    end)
    if ToggleRegistry["esp_bear_trap"] then ToggleRegistry["esp_bear_trap"].setState(true, true) end

    -- All object ESP color controls are placed together after the toggles.
    CreateColorPicker(ObjectESPSection, "Generator ESP Color", Bridge.Map.GeneratorColor, function(c)
        Bridge.Map.GeneratorColor = c
    end)
    CreateColorPicker(ObjectESPSection, "Pallet ESP Color", COLORS.Pallet, function(c) COLORS.Pallet = c end)
    CreateColorPicker(ObjectESPSection, "Vault ESP Color", COLORS.Window, function(c)
        COLORS.Window = c
        for _, data in pairs(WindowObjects) do
            if data.highlight then data.highlight.FillColor = c; data.highlight.OutlineColor = c end
            if data.box then data.box.Color3 = c end
        end
    end)
    CreateColorPicker(ObjectESPSection, "Hook ESP Color", Bridge.Map.HookColor, function(c) Bridge.Map.HookColor = c end)
    CreateColorPicker(ObjectESPSection, "Gate ESP Color", Bridge.Map.GateColor, function(c) Bridge.Map.GateColor = c end)
    CreateColorPicker(ObjectESPSection, "SCP ESP Color", COLORS.SCP, function(c) COLORS.SCP = c end)
    CreateColorPicker(ObjectESPSection, "Bear Trap ESP Color", Color3.fromRGB(180, 120, 255), function(c)
        BearTrapESP.Color = c
        for _, h in pairs(BearTrapESP.Highlights) do
            if h then h.FillColor = c; h.OutlineColor = c end
        end
    end)
    CreateSlider(ObjectESPSection, "Object ESP Radius", 10, 1000, 500, " studs", function(v) OESP.Distance = tonumber(v) or 500; Bridge.Map.Distance = OESP.Distance end)
    CreateSlider(ObjectESPSection, "ESP Transparency", 0, 10, 7, " / 10", function(v)
        _G.NexXhubESPTransparency = math.clamp((tonumber(v) or 7) / 10, 0, 1)
        Bridge.Map.ShowOutline = false
        for _, data in pairs(WindowObjects) do
            if data.highlight then data.highlight.FillTransparency = _G.NexXhubESPTransparency end
        end
        for _, h in pairs(BearTrapESP.Highlights) do
            if h then h.FillTransparency = _G.NexXhubESPTransparency end
        end
        for _, h in pairs(ESPObjects) do
            if h then h.FillTransparency = _G.NexXhubESPTransparency end
        end
        -- Player, generator, hook, and map ESP renderers reuse this shared opacity.
    end)
end, function(e) logQuiet("[NexXhub] object ESP error: " .. tostring(e)) end)


xpcall(function()
    -- NexXhub Killer FOV: Line Always, Sensor Range, Always Length.
    -- Kept isolated from the other NexXhub systems.
    local KillerFOV = {
        LineEnabled = false,
        SensorEnabled = false,
        AlwaysLength = 50,
        LineObjects = setmetatable({}, { __mode = "k" }),
        SensorObjects = setmetatable({}, { __mode = "k" }),
        Connection = nil,
    }

    local LINE_COLOR = Color3.fromRGB(248, 248, 255)
    local ATTACK_COLOR = Color3.fromRGB(199, 21, 133)
    local ATTACK_ANIMATIONS = {
        [75258958842388] = true,
        [96744338559260] = true,
        [137846825408335] = true,
        [139928639611415] = true,
        [92098503722633] = true,
        [84093948968516] = true,
        [138045669415653] = true,
        [137688077908355] = true,
        [117886494230451] = true,
    }

    local function isKillerCharacter(char)
        local plr = char and Players:GetPlayerFromCharacter(char)
        return plr ~= nil and plr ~= LocalPlayer and NexXhub_IsKiller(plr)
    end

    local function getLineColor(char)
        local humanoid = char and char:FindFirstChildOfClass("Humanoid")
        local animator = humanoid and humanoid:FindFirstChildOfClass("Animator")
        if not animator then return LINE_COLOR end

        for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
            if track and track.IsPlaying then
                local animationId
                pcall(function()
                    local raw = track.Animation and track.Animation.AnimationId
                    animationId = tonumber(tostring(raw or ""):match("%d+"))
                end)
                if animationId and ATTACK_ANIMATIONS[animationId] then
                    return ATTACK_COLOR
                end
            end
        end
        return LINE_COLOR
    end

    local function destroyLine(char)
        local data = KillerFOV.LineObjects[char]
        if not data then return end
        for _, object in ipairs({
            data.Beam, data.Endpoint, data.EndpointAttachment, data.StartAttachment
        }) do
            if object then pcall(function() object:Destroy() end) end
        end
        KillerFOV.LineObjects[char] = nil
    end

    local function destroySensor(char)
        local parts = KillerFOV.SensorObjects[char]
        if parts then
            for _, part in ipairs(parts) do
                if part then pcall(function() part:Destroy() end) end
            end
        end
        KillerFOV.SensorObjects[char] = nil
    end

    local function cleanupCharacter(char)
        destroyLine(char)
        destroySensor(char)
    end

    local function createLine(char)
        if not char or not char.Parent then return nil end
        local head = char:FindFirstChild("Head")
        if not head then return nil end

        destroyLine(char)

        local endpoint = Instance.new("Part")
        endpoint.Name = "NexXhub_KillerFOV_Endpoint"
        endpoint.Anchored = true
        endpoint.CanCollide = false
        endpoint.CanTouch = false
        endpoint.CanQuery = false
        endpoint.CastShadow = false
        endpoint.Shape = Enum.PartType.Ball
        endpoint.Material = Enum.Material.Neon
        endpoint.Color = LINE_COLOR
        endpoint.Transparency = 0.04
        endpoint.Size = Vector3.new(0.26, 0.26, 0.26)
        endpoint.CFrame = CFrame.new(head.Position)
        endpoint.Parent = workspace

        local startAttachment = Instance.new("Attachment")
        startAttachment.Name = "NexXhub_KillerFOV_Start"
        startAttachment.Position = Vector3.zero
        startAttachment.Parent = head

        local endpointAttachment = Instance.new("Attachment")
        endpointAttachment.Name = "NexXhub_KillerFOV_End"
        endpointAttachment.Position = Vector3.zero
        endpointAttachment.Parent = endpoint

        local beam = Instance.new("Beam")
        beam.Name = "NexXhub_KillerFOV_LineAlways"
        beam.Attachment0 = startAttachment
        beam.Attachment1 = endpointAttachment
        beam.FaceCamera = true
        beam.LightEmission = 1
        beam.LightInfluence = 0
        beam.Segments = 1
        beam.Width0 = 0.12
        beam.Width1 = 0.12
        beam.Transparency = NumberSequence.new(0.45)
        beam.Color = ColorSequence.new(LINE_COLOR)
        beam.Parent = endpoint

        local rayParams = RaycastParams.new()
        rayParams.FilterType = Enum.RaycastFilterType.Exclude
        rayParams.IgnoreWater = true
        local ignore = { char }
        if LocalPlayer.Character and LocalPlayer.Character ~= char then
            table.insert(ignore, LocalPlayer.Character)
        end
        rayParams.FilterDescendantsInstances = ignore

        local data = {
            Beam = beam,
            Endpoint = endpoint,
            StartAttachment = startAttachment,
            EndpointAttachment = endpointAttachment,
            RayParams = rayParams,
            LocalCharacter = LocalPlayer.Character,
            LastRaycast = 0,
            LastLength = nil,
            CurrentLength = KillerFOV.AlwaysLength,
            TargetLength = KillerFOV.AlwaysLength,
        }
        KillerFOV.LineObjects[char] = data
        return data
    end

    local function updateLine(char, dt)
        if not char or not char.Parent then
            destroyLine(char)
            return
        end

        local head = char:FindFirstChild("Head")
        local root = char:FindFirstChild("HumanoidRootPart")
        if not head or not root then
            destroyLine(char)
            return
        end

        local data = KillerFOV.LineObjects[char]
        if not data or not data.Endpoint or not data.Endpoint.Parent
            or not data.Beam or not data.Beam.Parent
            or not data.StartAttachment or not data.StartAttachment.Parent
            or not data.EndpointAttachment or not data.EndpointAttachment.Parent then
            data = createLine(char)
            if not data then return end
        end

        local look = root.CFrame.LookVector
        if look.Magnitude <= 0.001 then return end
        look = look.Unit

        local localCharacter = LocalPlayer.Character
        if data.LocalCharacter ~= localCharacter then
            data.LocalCharacter = localCharacter
            local ignore = { char }
            if localCharacter and localCharacter ~= char then
                table.insert(ignore, localCharacter)
            end
            data.RayParams.FilterDescendantsInstances = ignore
            data.LastRaycast = 0
        end

        local length = math.clamp(tonumber(KillerFOV.AlwaysLength) or 50, 10, 100)
        local targetLength = length
        local now = tick()
        if data.LastRaycast == 0 or now - data.LastRaycast >= 0.055
            or not data.LastLength or math.abs(data.LastLength - length) >= 0.05 then
            local hit = workspace:Raycast(head.Position, look * length, data.RayParams)
            if hit then
                targetLength = math.clamp(hit.Distance - data.Endpoint.Size.X * 0.5, 0.12, length)
            end
            data.LastRaycast = now
            data.LastLength = length
            data.TargetLength = targetLength
        else
            targetLength = data.TargetLength or length
        end

        local currentLength = tonumber(data.CurrentLength) or length
        if typeof(dt) == "number" and dt > 0 then
            local alpha = 1 - math.exp(-18 * math.clamp(dt, 0, 0.1))
            currentLength = currentLength + (targetLength - currentLength) * alpha
            if math.abs(targetLength - currentLength) < 0.015 then
                currentLength = targetLength
            end
        else
            currentLength = targetLength
        end
        data.CurrentLength = currentLength
        data.TargetLength = targetLength

        local color = getLineColor(char)
        data.Beam.Color = ColorSequence.new(color)
        data.Endpoint.Color = color
        data.Endpoint.CFrame = CFrame.new(head.Position + look * currentLength)
        data.StartAttachment.Position = Vector3.zero
        data.EndpointAttachment.Position = Vector3.zero
        data.Beam.Enabled = true
    end

    local function createSensorPart()
        local part = Instance.new("Part")
        part.Name = "NexXhub_KillerFOV_SensorRange"
        part.Anchored = true
        part.CanCollide = false
        part.CanTouch = false
        part.CanQuery = false
        part.CastShadow = false
        part.Material = Enum.Material.Neon
        part.Color = LINE_COLOR
        part.Transparency = 0.02
        part.Size = Vector3.new(0.0825, 0.0825, 0.1)
        part.Parent = workspace
        return part
    end

    local function drawSensorSegment(part, fromPosition, toPosition)
        local delta = toPosition - fromPosition
        local length = delta.Magnitude
        if length <= 0.001 then
            part.Transparency = 1
            return
        end
        part.Transparency = 0.05
        part.Size = Vector3.new(0.0825, 0.0825, length)
        part.CFrame = CFrame.lookAt((fromPosition + toPosition) * 0.5, toPosition)
    end

    local function updateSensor(char)
        if not KillerFOV.SensorEnabled or not char or not char.Parent then
            destroySensor(char)
            return
        end

        local root = char:FindFirstChild("HumanoidRootPart")
        if not root then return end

        local look = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z)
        if look.Magnitude <= 0.01 then return end
        look = look.Unit
        local right = Vector3.new(-look.Z, 0, look.X)

        local y = root.Position.Y - 3
        local halfWidth, forwardLength, curveDepth = 7.85, 11.5, 3
        local startPoint = Vector3.new(
            root.Position.X + look.X * 0.8, y,
            root.Position.Z + look.Z * 0.8
        )
        local leftEnd = Vector3.new(
            root.Position.X + look.X * forwardLength - right.X * halfWidth, y,
            root.Position.Z + look.Z * forwardLength - right.Z * halfWidth
        )
        local rightEnd = Vector3.new(
            root.Position.X + look.X * forwardLength + right.X * halfWidth, y,
            root.Position.Z + look.Z * forwardLength + right.Z * halfWidth
        )

        local parts = KillerFOV.SensorObjects[char]
        if not parts or #parts ~= 9 then
            destroySensor(char)
            parts = {}
            for i = 1, 9 do parts[i] = createSensorPart() end
            KillerFOV.SensorObjects[char] = parts
        end

        drawSensorSegment(parts[1], startPoint, leftEnd)
        drawSensorSegment(parts[2], startPoint, rightEnd)

        local curvePoints = {}
        for i = 0, 7 do
            local t = i / 7
            local sideOffset = -halfWidth + 2 * halfWidth * t
            local forwardOffset = math.sin(math.pi * t) * curveDepth
            local point = root.Position + look * (forwardLength + forwardOffset) + right * sideOffset
            curvePoints[i + 1] = Vector3.new(point.X, y, point.Z)
        end
        for i = 1, 7 do
            drawSensorSegment(parts[i + 2], curvePoints[i], curvePoints[i + 1])
        end

        for _, part in ipairs(parts) do
            part.Color = LINE_COLOR
            part.Material = Enum.Material.Neon
            part.Transparency = 0.02
        end
    end

    local function refreshKillerObjects()
        for _, plr in ipairs(Players:GetPlayers()) do
            if plr ~= LocalPlayer and plr.Character then
                local char = plr.Character
                if NexXhub_IsKiller(plr) then
                    if KillerFOV.LineEnabled then updateLine(char) end
                    if KillerFOV.SensorEnabled then updateSensor(char) end
                else
                    cleanupCharacter(char)
                end
            end
        end
        for char in pairs(KillerFOV.LineObjects) do
            if not char or not char.Parent or not isKillerCharacter(char) or not KillerFOV.LineEnabled then
                destroyLine(char)
            end
        end
        for char in pairs(KillerFOV.SensorObjects) do
            if not char or not char.Parent or not isKillerCharacter(char) or not KillerFOV.SensorEnabled then
                destroySensor(char)
            end
        end
    end

    local function ensureLoop()
        if KillerFOV.Connection then return end
        KillerFOV.Connection = RunService.RenderStepped:Connect(function(dt)
            if not KillerFOV.LineEnabled and not KillerFOV.SensorEnabled then
                return
            end
            for _, plr in ipairs(Players:GetPlayers()) do
                if plr ~= LocalPlayer and plr.Character then
                    local char = plr.Character
                    if NexXhub_IsKiller(plr) then
                        if KillerFOV.LineEnabled then
                            pcall(updateLine, char, dt)
                        else
                            destroyLine(char)
                        end
                        if KillerFOV.SensorEnabled then
                            pcall(updateSensor, char)
                        else
                            destroySensor(char)
                        end
                    else
                        cleanupCharacter(char)
                    end
                end
            end
            for char in pairs(KillerFOV.LineObjects) do
                if not char or not char.Parent or not isKillerCharacter(char) or not KillerFOV.LineEnabled then
                    destroyLine(char)
                end
            end
            for char in pairs(KillerFOV.SensorObjects) do
                if not char or not char.Parent or not isKillerCharacter(char) or not KillerFOV.SensorEnabled then
                    destroySensor(char)
                end
            end
        end)
    end

    local function stopLoopIfIdle()
        if not KillerFOV.LineEnabled and not KillerFOV.SensorEnabled then
            if KillerFOV.Connection then
                KillerFOV.Connection:Disconnect()
                KillerFOV.Connection = nil
            end
            for char in pairs(KillerFOV.LineObjects) do destroyLine(char) end
            for char in pairs(KillerFOV.SensorObjects) do destroySensor(char) end
        end
    end

    local function setLineAlways(enabled)
        KillerFOV.LineEnabled = enabled == true
        if KillerFOV.LineEnabled then
            ensureLoop()
            refreshKillerObjects()
        else
            for char in pairs(KillerFOV.LineObjects) do destroyLine(char) end
            stopLoopIfIdle()
        end
    end

    local function setSensorRange(enabled)
        KillerFOV.SensorEnabled = enabled == true
        if KillerFOV.SensorEnabled then
            ensureLoop()
            refreshKillerObjects()
        else
            for char in pairs(KillerFOV.SensorObjects) do destroySensor(char) end
            stopLoopIfIdle()
        end
    end

    local function setAlwaysLength(value)
        KillerFOV.AlwaysLength = math.clamp(tonumber(value) or 50, 10, 100)
        for char, data in pairs(KillerFOV.LineObjects) do
            if data then
                data.LastRaycast = 0
                data.LastLength = nil
                data.TargetLength = KillerFOV.AlwaysLength
            end
            if char and char.Parent and KillerFOV.LineEnabled then
                pcall(updateLine, char)
            end
        end
    end

    setConn("Nexx_KillerFOV_PlayerRemoving", Players.PlayerRemoving:Connect(function(plr)
        if plr.Character then cleanupCharacter(plr.Character) end
        disconnect("Nexx_KillerFOV_Char_" .. tostring(plr.UserId))
    end))
    setConn("Nexx_KillerFOV_PlayerAdded", Players.PlayerAdded:Connect(function(plr)
        if plr ~= LocalPlayer then
            setConn("Nexx_KillerFOV_Char_" .. tostring(plr.UserId), plr.CharacterRemoving:Connect(function(char)
                cleanupCharacter(char)
            end))
        end
    end))
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer then
            setConn("Nexx_KillerFOV_Char_" .. tostring(plr.UserId), plr.CharacterRemoving:Connect(function(char)
                cleanupCharacter(char)
            end))
        end
    end

    -- Kontrol Killer FOV mengisi section yang sudah dibuat tepat di bawah Auto Parry.
    CreateToggle(KillerFOVSection, "Killer Tracking", false, setLineAlways)
    CreateToggle(KillerFOVSection, "Threat Detection", false, setSensorRange)
    CreateSlider(KillerFOVSection, "Tracking Distance", 10, 100, 50, " studs", setAlwaysLength)
end, function(e) logQuiet("[NexXhub] Killer FOV error: " .. tostring(e)) end)

xpcall(function()
    -- Remove Tree & Grass: sembunyikan pohon, rumput, semak, dan dedaunan hanya di sisi lokal (bisa dikembalikan).
    local TG = {
        On = false, Saved = {}, Conn = nil, Gen = 0,
        Terrain = workspace:FindFirstChildOfClass("Terrain"), TerrainOrig = nil,
    }
    local PATTERNS = {
        "%f[%a]trees?%f[%A]", "%f[%a]grass", "%f[%a]bush", "%f[%a]shrub", "%f[%a]foliage",
        "%f[%a]leaf", "%f[%a]leaves", "%f[%a]weeds?%f[%A]", "%f[%a]fern", "%f[%a]plants?%f[%A]",
        "%f[%a]trunk", "%f[%a]branch", "%f[%a]stump", "%f[%a]pine", "%f[%a]oak", "%f[%a]birch",
        "%f[%a]spruce", "%f[%a]palm", "%f[%a]bamboo", "%f[%a]hedge", "%f[%a]vines?%f[%A]",
        "%f[%a]flowers?%f[%A]", "%f[%a]reeds?%f[%A]", "%f[%a]cypress", "%f[%a]willow",
        "%f[%a]vegetation", "%f[%a]forest", "%f[%a]twig", "%f[%a]sapling",
    }
    -- Jangan sentuh objek gameplay.
    local EXCLUDE = { "generator", "pallet", "hook", "gate", "window", "vault", "exit", "chest", "locker", "door",
        "rock", "stone", "boulder", "crate", "barrel", "box", "brick", "wall", "fence" }

    local function matches(name, list)
        local n = string.lower(name)
        for _, pat in ipairs(list) do
            if string.find(n, pat) then return true end
        end
        return false
    end

    -- Model dianggap pohon kalau namanya cocok atau ada anak (daun/batang) yang namanya cocok.
    -- Dengan begitu batang yang namanya tidak mengandung kata "tree" ikut hilang bersama daunnya.
    local modelCache = setmetatable({}, { __mode = "k" })
    local function treeModel(m)
        local c = modelCache[m]
        if c == true then return true end
        if c and os.clock() < c then return false end -- hasil "bukan pohon" disimpan 3 detik saja
        local res = false
        if matches(m.Name, PATTERNS) then
            res = true
        else
            local okSize, ext = pcall(function() return m:GetExtentsSize() end)
            if okSize and ext.Magnitude < 150 then
                local kids = m:GetChildren()
                for i = 1, math.min(#kids, 80) do
                    local kid = kids[i]
                    if matches(kid.Name, PATTERNS) or (kid:IsA("BasePart") and kid.Material == Enum.Material.LeafyGrass) then
                        res = true
                        break
                    end
                end
            end
        end
        modelCache[m] = res and true or (os.clock() + 3)
        return res
    end

    -- Cek nama objek dan induknya (maks 6 tingkat) sampai workspace.
    local function isFoliage(inst)
        local hit = false
        local cur, depth = inst, 0
        while cur and cur ~= workspace and depth < 10 do
            if cur:IsA("Model") and cur:FindFirstChildOfClass("Humanoid") then return false end
            if cur:IsA("Model") and treeModel(cur) then hit = true end
            local n = string.lower(cur.Name)
            for _, ex in ipairs(EXCLUDE) do
                if string.find(n, ex, 1, true) then return false end
            end
            if matches(cur.Name, PATTERNS) then hit = true end
            cur = cur.Parent
            depth = depth + 1
        end
        return hit
    end

    local function hide(inst)
        if TG.Saved[inst] then return end
        if inst:IsA("BasePart") and inst.Material == Enum.Material.Grass and not inst:IsA("Terrain") then
            -- Part berbahan rumput: ganti materialnya (bukan disembunyikan) supaya lantai tetap ada.
            TG.Saved[inst] = { kind = "mat", m = inst.Material }
            inst.Material = Enum.Material.Ground
            return
        end
        if inst:IsA("BasePart") then
            if not (isFoliage(inst) or inst.Material == Enum.Material.LeafyGrass) then return end
            TG.Saved[inst] = { kind = "part", t = inst.Transparency, cs = inst.CastShadow }
            inst.Transparency = 1
            inst.CastShadow = false
        elseif inst:IsA("Decal") or inst:IsA("Texture") then
            if not isFoliage(inst) then return end
            TG.Saved[inst] = { kind = "decal", t = inst.Transparency }
            inst.Transparency = 1
        elseif inst:IsA("ParticleEmitter") or inst:IsA("Beam") or inst:IsA("Trail") then
            if not isFoliage(inst) then return end
            TG.Saved[inst] = { kind = "fx", e = inst.Enabled }
            inst.Enabled = false
        end
    end

    local function restoreAll()
        for inst, o in pairs(TG.Saved) do
            pcall(function()
                if o.kind == "part" then
                    inst.Transparency = o.t
                    inst.CastShadow = o.cs
                elseif o.kind == "mat" then
                    inst.Material = o.m
                elseif o.kind == "decal" then
                    inst.Transparency = o.t
                elseif o.kind == "fx" then
                    inst.Enabled = o.e
                end
            end)
        end
        TG.Saved = {}
        if TG.Terrain and TG.TerrainOrig ~= nil then
            local okSet = pcall(function() TG.Terrain.Decoration = TG.TerrainOrig end)
            if not okSet and sethiddenproperty then pcall(sethiddenproperty, TG.Terrain, "Decoration", TG.TerrainOrig) end
        end
        TG.TerrainOrig = nil
    end

    local function setOn(v)
        TG.On = v
        TG.Gen = TG.Gen + 1
        local myGen = TG.Gen
        if v then
            -- Rumput terrain bawaan Roblox
            if TG.Terrain then
                local okGet, cur = pcall(function() return TG.Terrain.Decoration end)
                if not okGet and gethiddenproperty then
                    okGet, cur = pcall(gethiddenproperty, TG.Terrain, "Decoration")
                end
                if TG.TerrainOrig == nil and okGet then TG.TerrainOrig = cur end
                local okSet = pcall(function() TG.Terrain.Decoration = false end)
                if not okSet and sethiddenproperty then pcall(sethiddenproperty, TG.Terrain, "Decoration", false) end
            end
            -- Objek baru yang muncul saat map dimuat
            if not TG.Conn then
                TG.Conn = workspace.DescendantAdded:Connect(function(inst)
                    if TG.On then pcall(hide, inst) end
                end)
            end
            -- Pindai objek yang sudah ada, bertahap supaya tidak lag.
            task.spawn(function()
                local list = workspace:GetDescendants()
                for i, inst in ipairs(list) do
                    if not TG.On or TG.Gen ~= myGen then return end
                    pcall(hide, inst)
                    if i % 150 == 0 then task.wait() end
                end
            end)
        else
            if TG.Conn then TG.Conn:Disconnect(); TG.Conn = nil end
            restoreAll()
        end
    end

    local TreeSection = CreateSection(VisualTab, "TREE & GRASS", false)
    CreateToggle(TreeSection, "Remove Tree & Grass", false, function(v) setOn(v) end)
    -- Alat bantu: arahkan layar ke pohon yang masih ada lalu tekan, info objeknya disalin ke clipboard.
    CreateButton(TreeSection, "Inspect Aimed Object", function()
        local cam = workspace.CurrentCamera
        if not cam then return end
        local params = RaycastParams.new()
        params.FilterType = Enum.RaycastFilterType.Exclude
        params.FilterDescendantsInstances = { LocalPlayer.Character }
        local res = workspace:Raycast(cam.CFrame.Position, cam.CFrame.LookVector * 500, params)
        local inst = res and res.Instance
        if not inst then NexXhub_Notify("Inspect", "Tidak ada objek di tengah layar", 3); return end
        local chain, cur = {}, inst
        for _ = 1, 6 do
            if not cur or cur == workspace then break end
            chain[#chain + 1] = cur.Name .. " (" .. cur.ClassName .. ")"
            cur = cur.Parent
        end
        local info = string.format("%s | Material=%s | Size=%.1f,%.1f,%.1f | Collide=%s | Chain: %s",
            inst.Name, tostring(inst.Material), inst.Size.X, inst.Size.Y, inst.Size.Z, tostring(inst.CanCollide),
            table.concat(chain, " < "))
        if setclipboard then pcall(setclipboard, info) end
        NexXhub_Notify("Inspect", info, 8)
    end, true)
end, function(e) logQuiet("[NexXhub] remove tree error: " .. tostring(e)) end)




-- Dua modul visual trajectory yang diminta telah dihapus.


xpcall(function()
    -- Camera Stretch: layar tampak melebar (efek stretched resolution) dengan menskalakan sumbu Y kamera.
    local ST = { On = false, Amount = 0.67 }
    pcall(function() RunService:UnbindFromRenderStep("Nexx_CameraStretch") end)
    RunService:BindToRenderStep("Nexx_CameraStretch", Enum.RenderPriority.Last.Value + 1, function()
        if not ST.On then return end
        local cam = workspace.CurrentCamera
        if not cam then return end
        cam.CFrame = cam.CFrame * CFrame.new(0, 0, 0, 1, 0, 0, 0, ST.Amount, 0, 0, 0, 1)
    end)
    local StretchSection = CreateSection(VisualTab, "CAMERA STRETCH", false)
    CreateToggle(StretchSection, "Camera Stretch", false, function(v) ST.On = v end)
    CreateSlider(StretchSection, "Stretch", 40, 100, 67, " %", function(v) ST.Amount = (tonumber(v) or 67) / 100 end)
end, function(e) logQuiet("[NexXhub] camera stretch error: " .. tostring(e)) end)

xpcall(function()
    -- Streamer Mode: sembunyikan nama pemain (nama di atas kepala, leaderboard, chat, ESP, dan info akun di hub).
    local StarterGui = game:GetService("StarterGui")
    NexXhubState.Streamer = false
    NexXhubState.PlrName = function(p)
        if NexXhubState.Streamer then return NexXhub_IsKiller(p) and "Killer" or "NEXXHUB" end
        return (p.DisplayName ~= "" and p.DisplayName) or p.Name
    end

    local SM = { Hum = {}, Conns = {}, Core = {}, HudConns = {}, Gen = 0 }
    local LOGO = "rbxasset://textures/ui/GuiImagePlaceholder.png"

    local function escapePat(str) return (string.gsub(str, "[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")) end

    -- Teks yang memuat nama / display name pemain diganti "NEXXHUB"; gambar yang memuat UserId pemain
    -- (foto profil) diganti logo Nexx. Berjalan lewat event sehingga langsung ikut saat game memperbaruinya.
    local function hookInst(inst)
        if UI.gui and inst:IsDescendantOf(UI.gui) then return end
        if inst:IsA("TextLabel") or inst:IsA("TextButton") or inst:IsA("TextBox") then
            local function apply()
                if not NexXhubState.Streamer then return end
                local text = inst.Text
                if text == "" then return end
                local new = text
                for _, pl in ipairs(Players:GetPlayers()) do
                    for _, nm in ipairs({ pl.Name, pl.DisplayName }) do
                        if #nm >= 3 and string.find(new, nm, 1, true) then
                            if inst:GetAttribute("NexxOrigText") == nil then inst:SetAttribute("NexxOrigText", text) end
                            new = string.gsub(new, escapePat(nm), "NEXXHUB")
                        end
                    end
                end
                if new ~= text then inst.Text = new end
            end
            apply()
            SM.HudConns[#SM.HudConns + 1] = inst:GetPropertyChangedSignal("Text"):Connect(apply)
        elseif inst:IsA("ImageLabel") or inst:IsA("ImageButton") then
            local function apply()
                if not NexXhubState.Streamer then return end
                local img = inst.Image
                if img == "" or img == LOGO then return end
                local low = string.lower(img)
                local hit = string.find(low, "headshot", 1, true) or string.find(low, "type=avatar", 1, true)
                if not hit then
                    for _, pl in ipairs(Players:GetPlayers()) do
                        if string.find(img, tostring(pl.UserId), 1, true) then hit = true; break end
                    end
                end
                if hit then
                    if inst:GetAttribute("NexxOrigImage") == nil then
                        inst:SetAttribute("NexxOrigImage", img)
                    end
                    inst.Image = LOGO
                    inst.ImageRectSize = Vector2.new(0, 0)
                    inst.ImageRectOffset = Vector2.new(0, 0)
                end
            end
            apply()
            SM.HudConns[#SM.HudConns + 1] = inst:GetPropertyChangedSignal("Image"):Connect(apply)
        end
    end

    local function startHud(myGen)
        local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
        if not pg then return end
        SM.HudConns[#SM.HudConns + 1] = pg.DescendantAdded:Connect(function(inst)
            task.defer(function() if NexXhubState.Streamer then pcall(hookInst, inst) end end)
        end)
        local list = pg:GetDescendants()
        for i, inst in ipairs(list) do
            if not NexXhubState.Streamer or SM.Gen ~= myGen then return end
            pcall(hookInst, inst)
            if i % 200 == 0 then task.wait() end
        end
    end

    local function stopHud()
        for _, c in ipairs(SM.HudConns) do pcall(function() c:Disconnect() end) end
        SM.HudConns = {}
        local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
        if not pg then return end
        for _, inst in ipairs(pg:GetDescendants()) do
            pcall(function()
                local ot = inst:GetAttribute("NexxOrigText")
                if ot ~= nil then inst.Text = ot; inst:SetAttribute("NexxOrigText", nil) end
                local oi = inst:GetAttribute("NexxOrigImage")
                if oi ~= nil then inst.Image = oi; inst:SetAttribute("NexxOrigImage", nil) end
            end)
        end
    end

    local CORE = { Enum.CoreGuiType.PlayerList, Enum.CoreGuiType.Chat }

    local function hideOverhead(char)
        local hum = char and char:FindFirstChildOfClass("Humanoid")
        if not hum then return end
        if SM.Hum[hum] == nil then SM.Hum[hum] = hum.DisplayDistanceType end
        hum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
    end
    local function hookPlayer(plr)
        if plr.Character then pcall(hideOverhead, plr.Character) end
        SM.Conns[#SM.Conns + 1] = plr.CharacterAdded:Connect(function(c)
            task.wait(0.3)
            if NexXhubState.Streamer then pcall(hideOverhead, c) end
        end)
    end

    local function setOn(v)
        NexXhubState.Streamer = v
        SM.Gen = SM.Gen + 1
        if v then
            task.spawn(startHud, SM.Gen)
            for _, t in ipairs(CORE) do
                local ok, cur = pcall(function() return StarterGui:GetCoreGuiEnabled(t) end)
                if ok and SM.Core[t] == nil then SM.Core[t] = cur end
                pcall(function() StarterGui:SetCoreGuiEnabled(t, false) end)
            end
            for _, plr in ipairs(Players:GetPlayers()) do hookPlayer(plr) end
            SM.Conns[#SM.Conns + 1] = Players.PlayerAdded:Connect(hookPlayer)
        else
            for _, c in ipairs(SM.Conns) do pcall(function() c:Disconnect() end) end
            SM.Conns = {}
            for hum, orig in pairs(SM.Hum) do pcall(function() hum.DisplayDistanceType = orig end) end
            SM.Hum = {}
            for t, orig in pairs(SM.Core) do pcall(function() StarterGui:SetCoreGuiEnabled(t, orig) end) end
            SM.Core = {}
            stopHud()
        end
        if UI.setStreamer then pcall(UI.setStreamer, v) end
    end

    local StreamSection = CreateSection(VisualTab, "STREAMER MODE", false)
    CreateToggle(StreamSection, "Streamer Mode", false, function(v) setOn(v) end)
end, function(e) logQuiet("[NexXhub] streamer mode error: " .. tostring(e)) end)


local VisualLighting = CreateSection(VisualTab, "LIGHTING", false)
-- Remove stale post-processing instances left by older NexXhub RTX/Graphics builds.
for _, oldEffectName in ipairs({
    "NexXhub_RTX_Color", "NexXhub_RTX_Bloom", "NexXhub_RTX_SunRays", "NexXhub_RTX_Atmosphere",
    "NexXhub_GraphicsColor", "NexXhub_GraphicsBloom", "NexXhub_GraphicsSunRays", "NexXhub_GraphicsSoftFocus",
}) do
    local oldEffect = Lighting:FindFirstChild(oldEffectName)
    if oldEffect then pcall(function() oldEffect:Destroy() end) end
end
local NexXhub_Visual = { Fullbright = false, NoFog = false,
    WhiteAmbient = false, AmbientColor = Color3.fromRGB(255, 255, 255), Brightness = 2, Exposure = 0 }
CreateSlider(VisualLighting, "Fullbright Brightness", 0, 10, 2, "", function(value)
    NexXhub_Visual.Brightness = math.clamp(tonumber(value) or 2, 0, 10)
end, 1)
local originalLighting = {
    Brightness = Lighting.Brightness, ClockTime = Lighting.ClockTime,
    FogStart = Lighting.FogStart, FogEnd = Lighting.FogEnd,
    GlobalShadows = Lighting.GlobalShadows,
    OutdoorAmbient = Lighting.OutdoorAmbient, Ambient = Lighting.Ambient,
    ExposureCompensation = Lighting.ExposureCompensation,
    ColorShift_Top = Lighting.ColorShift_Top, ColorShift_Bottom = Lighting.ColorShift_Bottom,
    FogColor = Lighting.FogColor,
    EnvironmentDiffuseScale = Lighting.EnvironmentDiffuseScale,
    EnvironmentSpecularScale = Lighting.EnvironmentSpecularScale,
}

CreateToggle(VisualLighting, "Fullbright", false, function(state) NexXhub_Visual.Fullbright = state end)

-- POTATO MODE: client-side map optimization with reversible property snapshots.
do
    local potatoEnabled = false
    local potatoOriginals = setmetatable({}, { __mode = "k" })
    local potatoConnections = {}
    local potatoGeneration = 0
    local terrainOriginals = nil

    local function potatoSaveAndSet(instance, property, value)
        local saved = potatoOriginals[instance]
        if not saved then
            saved = {}
            potatoOriginals[instance] = saved
        end
        if saved[property] == nil then
            local ok, original = pcall(function() return instance[property] end)
            if not ok then return end
            saved[property] = original
        end
        pcall(function() instance[property] = value end)
    end

    local function potatoIsCharacterPart(instance)
        local ancestor = instance
        while ancestor and ancestor ~= workspace do
            if ancestor:IsA("Model") and ancestor:FindFirstChildOfClass("Humanoid") then
                return true
            end
            ancestor = ancestor.Parent
        end
        return false
    end

    local function potatoApply(instance)
        if not potatoEnabled or not instance then return end
        if potatoIsCharacterPart(instance) then return end

        -- Reduce expensive map materials, reflections, shadows and texture rendering.
        if instance:IsA("BasePart") then
            potatoSaveAndSet(instance, "Material", Enum.Material.Plastic)
            potatoSaveAndSet(instance, "Reflectance", 0)
            potatoSaveAndSet(instance, "CastShadow", false)
            if instance:IsA("MeshPart") then
                potatoSaveAndSet(instance, "TextureID", "")
            end
        elseif instance:IsA("Decal") or instance:IsA("Texture") then
            potatoSaveAndSet(instance, "Transparency", 1)
        elseif instance:IsA("SpecialMesh") then
            potatoSaveAndSet(instance, "TextureId", "")
        elseif instance:IsA("SurfaceAppearance") then
            potatoSaveAndSet(instance, "ColorMap", "")
            potatoSaveAndSet(instance, "MetalnessMap", "")
            potatoSaveAndSet(instance, "NormalMap", "")
            potatoSaveAndSet(instance, "RoughnessMap", "")
        elseif instance:IsA("ParticleEmitter") or instance:IsA("Trail") or instance:IsA("Beam")
            or instance:IsA("Fire") or instance:IsA("Smoke") or instance:IsA("Sparkles")
            or instance:IsA("Highlight") then
            potatoSaveAndSet(instance, "Enabled", false)
        elseif instance:IsA("PointLight") or instance:IsA("SpotLight") or instance:IsA("SurfaceLight") then
            potatoSaveAndSet(instance, "Shadows", false)
        elseif instance:IsA("PostEffect") then
            potatoSaveAndSet(instance, "Enabled", false)
        elseif instance:IsA("Atmosphere") then
            potatoSaveAndSet(instance, "Density", 0)
            potatoSaveAndSet(instance, "Haze", 0)
            potatoSaveAndSet(instance, "Glare", 0)
        elseif instance:IsA("Clouds") then
            potatoSaveAndSet(instance, "Cover", 0)
            potatoSaveAndSet(instance, "Density", 0)
        end
    end

    local function potatoDisconnectListeners()
        for _, connection in ipairs(potatoConnections) do
            pcall(function() connection:Disconnect() end)
        end
        table.clear(potatoConnections)
    end

    local function potatoRestore()
        potatoDisconnectListeners()
        -- Restore even if an instance is temporarily unparented; property writes are protected.
        for instance, properties in pairs(potatoOriginals) do
            for property, original in pairs(properties) do
                pcall(function() instance[property] = original end)
            end
            potatoOriginals[instance] = nil
        end
        if terrainOriginals then
            local terrain = terrainOriginals.Instance
            if terrain then
                pcall(function() terrain.Decoration = terrainOriginals.Decoration end)
                pcall(function() terrain.WaterWaveSize = terrainOriginals.WaterWaveSize end)
                pcall(function() terrain.WaterWaveSpeed = terrainOriginals.WaterWaveSpeed end)
            end
            terrainOriginals = nil
        end
    end

    local function potatoScan(container, generation)
        task.spawn(function()
            local descendants = container:GetDescendants()
            for index, instance in ipairs(descendants) do
                if not potatoEnabled or generation ~= potatoGeneration then return end
                potatoApply(instance)
                -- Spread work over frames to avoid a large one-frame hitch on big maps.
                if index % 220 == 0 then task.wait() end
            end
        end)
    end

    local function setPotatoMode(enabled)
        enabled = enabled == true
        if potatoEnabled == enabled then return end
        potatoEnabled = enabled
        potatoGeneration = potatoGeneration + 1
        local generation = potatoGeneration

        -- Always clear old listeners before starting another pass (including repeated ON).
        potatoDisconnectListeners()
        if not potatoEnabled then
            potatoRestore()
            return
        end

        local terrain = workspace:FindFirstChildOfClass("Terrain")
        if terrain then
            local okDecoration, decoration = pcall(function() return terrain.Decoration end)
            local okWaveSize, waveSize = pcall(function() return terrain.WaterWaveSize end)
            local okWaveSpeed, waveSpeed = pcall(function() return terrain.WaterWaveSpeed end)
            terrainOriginals = {
                Instance = terrain,
                Decoration = okDecoration and decoration or nil,
                WaterWaveSize = okWaveSize and waveSize or nil,
                WaterWaveSpeed = okWaveSpeed and waveSpeed or nil,
            }
            pcall(function() terrain.Decoration = false end)
            pcall(function() terrain.WaterWaveSize = 0 end)
            pcall(function() terrain.WaterWaveSpeed = 0 end)
        end

        -- Watch both world and Lighting so streamed-in/newly-created map content is optimized too.
        table.insert(potatoConnections, workspace.DescendantAdded:Connect(function(instance)
            if potatoEnabled then task.defer(potatoApply, instance) end
        end))
        table.insert(potatoConnections, Lighting.DescendantAdded:Connect(function(instance)
            if potatoEnabled then task.defer(potatoApply, instance) end
        end))

        potatoScan(workspace, generation)
        potatoScan(Lighting, generation)
    end

    CreateToggle(VisualLighting, "Potato Mode", false, setPotatoMode)
end

local cleanSkyPrevious = nil
CreateToggle(VisualLighting, "Clean Sky", false, function(state)
    if state then
        cleanSkyPrevious = {
            Fullbright = NexXhub_Visual.Fullbright,
            NoFog = NexXhub_Visual.NoFog,
        }
        NexXhub_Visual.Fullbright = true
        NexXhub_Visual.NoFog = true
    else
        if cleanSkyPrevious then
            NexXhub_Visual.Fullbright = cleanSkyPrevious.Fullbright
            NexXhub_Visual.NoFog = cleanSkyPrevious.NoFog
            cleanSkyPrevious = nil
        else
            NexXhub_Visual.Fullbright = false
            NexXhub_Visual.NoFog = false
        end
    end
end)
CreateToggle(VisualLighting, "No Fog", false, function(state) NexXhub_Visual.NoFog = state end)

-- ENVIRONMENT + COLOR CORRECTION + ATMOSPHERE (paling bawah grup LIGHTING / Fullbright)
-- Environment: Infinite Zoom & No Depth of Field (Fullbright, No Fog, FOV, Camera Stiffness, Aspect/Stretch sudah ada di hub).
do
    local Env = {
        InfZoom = false, NoDof = false,
    }
    local weak = { __mode = "k" }
    local dofOrig = setmetatable({}, weak)
    local zoomOrig = nil
    local lastDof = false
    local scanAt = 0

    -- Efek milik game (Lighting + Camera); efek buatan hub (nama diawali "Nexx") dilewati.
    local function eachEffect(class, fn)
        for _, v in ipairs(Lighting:GetChildren()) do
            if v:IsA(class) and string.sub(v.Name, 1, 4) ~= "Nexx" then fn(v) end
        end
        local cam = workspace.CurrentCamera
        if cam then
            for _, v in ipairs(cam:GetChildren()) do
                if v:IsA(class) and string.sub(v.Name, 1, 4) ~= "Nexx" then fn(v) end
            end
        end
    end

    local function stepDof(scan)
        if Env.NoDof then
            if scan then
                eachEffect("DepthOfFieldEffect", function(v)
                    if not dofOrig[v] then
                        dofOrig[v] = { Enabled = v.Enabled, FarIntensity = v.FarIntensity, NearIntensity = v.NearIntensity }
                    end
                    if v.Enabled then v.Enabled = false end
                end)
            end
            lastDof = true
        elseif lastDof then
            lastDof = false
            for v, p in pairs(dofOrig) do
                if v.Parent then pcall(function() for k, val in pairs(p) do v[k] = val end end) end
            end
            table.clear(dofOrig)
        end
    end

    local function stepZoom()
        if Env.InfZoom then
            if not zoomOrig then
                zoomOrig = { Max = LocalPlayer.CameraMaxZoomDistance, Min = LocalPlayer.CameraMinZoomDistance }
                if zoomOrig.Max >= 100000 then zoomOrig.Max = 128 end
            end
            if LocalPlayer.CameraMaxZoomDistance < 1000000 then LocalPlayer.CameraMaxZoomDistance = 1000000 end
            if LocalPlayer.CameraMinZoomDistance > 0.5 then LocalPlayer.CameraMinZoomDistance = 0.5 end
        elseif zoomOrig then
            LocalPlayer.CameraMaxZoomDistance = zoomOrig.Max
            LocalPlayer.CameraMinZoomDistance = zoomOrig.Min
            zoomOrig = nil
        end
    end

    setConn("NexXhub_EnvLoop", RunService.Heartbeat:Connect(function()
        local now = os.clock()
        local scan = now - scanAt >= 0.25
        if scan then scanAt = now end
        local ok, err = pcall(function()
            stepDof(scan)
            stepZoom()
        end)
        if not ok then logQuiet("[NexXhub] environment error: " .. tostring(err)) end
    end))

    -- Environment
    CreateToggle(VisualLighting, "Infinite Zoom", false, function(v) Env.InfZoom = v end)
    CreateToggle(VisualLighting, "No Depth of Field", false, function(v) Env.NoDof = v end)

end

-- DESTROY KILLER SKIN (kode dari Nux): hilangkan baju / aksesoris / senjata / efek karakter killer (hanya di layar kamu).
-- Paling bawah grup LIGHTING / Fullbright. Mematikan toggle mengembalikan semuanya.
do
    local env = (getgenv and getgenv()) or _G
    if env.NexxKillerSkinStop then pcall(env.NexxKillerSkinStop) end

    local saved, conns = {}, {}
    local procChars = setmetatable({}, { __mode = "k" })
    local enabled, gen = false, 0

    local function isWeaponModel(ch)
        return ch:IsA("Model") and not ch:FindFirstChildOfClass("Humanoid")
    end

    local function strip(o)
        if saved[o] then return end
        if o:IsA("Accessory") or o:IsA("Tool") or o:IsA("Shirt") or o:IsA("Pants")
           or o:IsA("ShirtGraphic") or o:IsA("CharacterMesh") or o:IsA("SurfaceAppearance") then
            saved[o] = { par = o.Parent }
            o.Parent = nil
        elseif o:IsA("ParticleEmitter") then
            saved[o] = { en = o.Enabled, lt = o.Lifetime }
            o.Enabled = false
            o.Lifetime = NumberRange.new(0)
        elseif o:IsA("Trail") or o:IsA("Beam") or o:IsA("Fire") or o:IsA("Smoke")
           or o:IsA("Sparkles") or o:IsA("PointLight") or o:IsA("SpotLight") or o:IsA("SurfaceLight") then
            saved[o] = { en = o.Enabled }
            o.Enabled = false
        elseif o:IsA("Decal") or o:IsA("Texture") then
            saved[o] = { tr = o.Transparency }
            o.Transparency = 1
        elseif o:IsA("BasePart") then
            local rec = { cs = o.CastShadow }
            o.CastShadow = false
            if o:IsA("MeshPart") then
                rec.rf = o.RenderFidelity
                rec.tid = o.TextureID
                pcall(function() o.RenderFidelity = Enum.RenderFidelity.Performance end)
                pcall(function() o.TextureID = "" end)
            end
            saved[o] = rec
        end
    end

    local function stripChild(char, ch)
        if isWeaponModel(ch) and not saved[ch] then
            saved[ch] = { par = char }
            ch.Parent = nil
        end
    end

    local function processChar(char)
        if not enabled or procChars[char] then return end
        procChars[char] = true
        local my = gen
        task.spawn(function()
            for _, ch in ipairs(char:GetChildren()) do pcall(stripChild, char, ch) end
            local n = 0
            for _, d in ipairs(char:GetDescendants()) do
                if my ~= gen or not enabled then return end
                pcall(strip, d)
                n = n + 1
                if n % 150 == 0 then task.wait() end
            end
        end)
        conns[#conns + 1] = char.DescendantAdded:Connect(function(d)
            if enabled and my == gen then task.defer(function() pcall(strip, d) end) end
        end)
        conns[#conns + 1] = char.ChildAdded:Connect(function(ch)
            if enabled and my == gen then task.defer(function() pcall(stripChild, char, ch) end) end
        end)
    end

    local function restoreAll()
        for o, v in pairs(saved) do
            pcall(function()
                if v.par ~= nil then
                    if v.par.Parent then o.Parent = v.par end
                else
                    if v.en ~= nil then o.Enabled = v.en end
                    if v.lt ~= nil then o.Lifetime = v.lt end
                    if v.tr ~= nil then o.Transparency = v.tr end
                    if v.cs ~= nil then o.CastShadow = v.cs end
                    if v.rf ~= nil then o.RenderFidelity = v.rf end
                    if v.tid ~= nil then o.TextureID = v.tid end
                end
            end)
        end
        saved = {}
    end

    local function stop()
        enabled = false
        gen = gen + 1
        for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
        conns = {}
        restoreAll()
        procChars = setmetatable({}, { __mode = "k" })
    end

    local function start()
        stop()
        enabled = true
        local my = gen
        task.spawn(function()
            while enabled and my == gen do
                for _, p in ipairs(Players:GetPlayers()) do
                    if p ~= LocalPlayer and p.Character and NexXhub_IsKiller(p) then
                        processChar(p.Character)
                    end
                end
                for o, v in pairs(saved) do
                    local gone
                    if v.par ~= nil then gone = not v.par:IsDescendantOf(workspace)
                    else gone = not o:IsDescendantOf(workspace) end
                    if gone then saved[o] = nil end
                end
                task.wait(0.5)
            end
        end)
    end

    env.NexxKillerSkinStop = stop

    CreateToggle(VisualLighting, "Destroy Killer Skin", false, function(v)
        if v then start() else stop() end
    end)
end

-- ============================================================================
-- ANTI LAG COMBO + ALWAYS CLEAR CACHE (kode dari HanxHub, disesuaikan ke NexXhub)
-- Paling bawah grup LIGHTING / Fullbright. Mematikan toggle mengembalikan semuanya.
-- ============================================================================
do
    local G = (getgenv and getgenv()) or _G

    -- Part / efek yang tidak boleh disentuh (karakter pemain, killer, kamera, objek hub sendiri).
    local function NexxPerf_IsProtected(inst)
        if not inst then return true end
        if string.sub(inst.Name, 1, 4) == "Nexx" then return true end
        for _, plr in ipairs(Players:GetPlayers()) do
            local ch = plr.Character
            if ch and (inst == ch or inst:IsDescendantOf(ch)) then return true end
        end
        local killers = workspace:FindFirstChild("Killers")
        if killers and (inst == killers or inst:IsDescendantOf(killers)) then return true end
        local cam = workspace.CurrentCamera
        if cam and (inst == cam or inst:IsDescendantOf(cam)) then return true end
        return false
    end

    -- ------------------------------------------------------------------------
    -- ANTI LAG COMBO (ultra light: tanpa warna, FX, bayangan, lampu & foliage)
    -- ------------------------------------------------------------------------
    G.NexxAntiLagCombo = G.NexxAntiLagCombo or {
        SavedParts = {}, SavedEffects = {}, SavedLighting = nil, Seen = {},
        OrigTerrainDeco = nil, AddedConn = nil, Queue = {}, QueueIdx = 1, On = false,
    }
    local AL = G.NexxAntiLagCombo
    local NEUTRAL_COLOR = Color3.fromRGB(163, 162, 165)
    local FOLIAGE_WORDS = {
        "leaf", "leaves", "foliage", "canopy", "crown", "twig", "twigs", "branch", "branches",
        "limb", "limbs", "bough", "boughs", "sprig", "shoot", "grass", "bush", "bushes",
        "shrub", "weed", "fern", "plant",
    }
    local TRUNK_WORDS = { "trunk", "stem", "bark", "log" }

    local function hasWord(str, list)
        local s = string.lower(tostring(str or ""))
        for i = 1, #list do
            if string.find(s, list[i], 1, true) then return true end
        end
        return false
    end

    local function isFoliage(inst)
        local pName = inst.Parent and inst.Parent.Name or ""
        local gpName = (inst.Parent and inst.Parent.Parent) and inst.Parent.Parent.Name or ""
        if hasWord(inst.Name, TRUNK_WORDS) or hasWord(pName, TRUNK_WORDS) then return false end
        if inst:IsA("BasePart") and (inst.Material == Enum.Material.Grass or inst.Material == Enum.Material.LeafyGrass) then
            return true
        end
        return hasWord(inst.Name, FOLIAGE_WORDS) or hasWord(pName, FOLIAGE_WORDS) or hasWord(gpName, FOLIAGE_WORDS)
    end

    local function alSetLightingFx(off)
        pcall(function()
            if off then
                if not AL.SavedLighting then
                    AL.SavedLighting = {
                        GlobalShadows = Lighting.GlobalShadows,
                        Brightness = Lighting.Brightness,
                        EnvironmentDiffuseScale = Lighting.EnvironmentDiffuseScale,
                        EnvironmentSpecularScale = Lighting.EnvironmentSpecularScale,
                        PostEffects = {},
                    }
                    for _, child in ipairs(Lighting:GetChildren()) do
                        if child:IsA("PostEffect") or child:IsA("Atmosphere") or child:IsA("Clouds") then
                            AL.SavedLighting.PostEffects[child] = child.Enabled
                        end
                    end
                end
                Lighting.GlobalShadows = false
                if not NexXhub_Visual.Fullbright then Lighting.Brightness = 1 end
                Lighting.EnvironmentDiffuseScale = 0
                Lighting.EnvironmentSpecularScale = 0
                for obj in pairs(AL.SavedLighting.PostEffects) do
                    if typeof(obj) == "Instance" and obj.Parent then pcall(function() obj.Enabled = false end) end
                end
            elseif AL.SavedLighting then
                Lighting.GlobalShadows = AL.SavedLighting.GlobalShadows
                if not NexXhub_Visual.Fullbright then Lighting.Brightness = AL.SavedLighting.Brightness end
                Lighting.EnvironmentDiffuseScale = AL.SavedLighting.EnvironmentDiffuseScale
                Lighting.EnvironmentSpecularScale = AL.SavedLighting.EnvironmentSpecularScale
                for obj, wasEnabled in pairs(AL.SavedLighting.PostEffects) do
                    if typeof(obj) == "Instance" and obj.Parent then pcall(function() obj.Enabled = wasEnabled end) end
                end
                AL.SavedLighting = nil
            end
        end)
    end

    local function alApply(obj)
        if not obj or not obj.Parent or AL.Seen[obj] then return end
        AL.Seen[obj] = true
        if NexxPerf_IsProtected(obj) then return end

        if obj:IsA("ParticleEmitter") or obj:IsA("Trail") or obj:IsA("Beam")
           or obj:IsA("Fire") or obj:IsA("Smoke") or obj:IsA("Sparkles") then
            if not AL.SavedEffects[obj] then
                AL.SavedEffects[obj] = { kind = "eff", enabled = obj.Enabled }
                pcall(function()
                    obj.Enabled = false
                    if obj:IsA("ParticleEmitter") then
                        obj.Rate = 0
                    elseif obj:IsA("Fire") or obj:IsA("Smoke") then
                        obj.Size = 0
                        obj.Opacity = 0
                    end
                end)
            end
            return
        end

        if obj:IsA("PointLight") or obj:IsA("SpotLight") or obj:IsA("SurfaceLight") then
            if not AL.SavedEffects[obj] then
                AL.SavedEffects[obj] = { kind = "light", enabled = obj.Enabled, shadows = obj.Shadows }
                pcall(function() obj.Enabled = false; obj.Shadows = false end)
            end
            return
        end

        if obj:IsA("BasePart") then
            if AL.SavedParts[obj] then return end
            AL.SavedParts[obj] = {
                Color = obj.Color,
                Material = obj.Material,
                Transparency = obj.Transparency,
                CanCollide = obj.CanCollide,
                CanQuery = obj.CanQuery,
                CanTouch = obj.CanTouch,
                CastShadow = obj.CastShadow,
            }
            pcall(function()
                obj.CastShadow = false
                if isFoliage(obj) then
                    obj.Transparency = 1
                    obj.CanCollide = false
                    obj.CanQuery = false
                    obj.CanTouch = false
                else
                    obj.Color = NEUTRAL_COLOR
                    obj.Material = Enum.Material.SmoothPlastic
                end
            end)
        end
    end

    local function alSetTerrainDeco(off)
        local terrain = workspace:FindFirstChildOfClass("Terrain")
        if not terrain then return end
        pcall(function()
            if off then
                if AL.OrigTerrainDeco == nil then AL.OrigTerrainDeco = terrain.Decoration end
                terrain.Decoration = false
            elseif AL.OrigTerrainDeco ~= nil then
                terrain.Decoration = AL.OrigTerrainDeco
                AL.OrigTerrainDeco = nil
            end
        end)
    end

    local function alRestore()
        disconnect("NexXhub_AntiLagLoop")
        if AL.AddedConn then
            pcall(function() AL.AddedConn:Disconnect() end)
            AL.AddedConn = nil
        end
        table.clear(AL.Queue)
        AL.QueueIdx = 1
        table.clear(AL.Seen)
        alSetTerrainDeco(false)
        alSetLightingFx(false)
        for part, d in pairs(AL.SavedParts) do
            if typeof(part) == "Instance" and part.Parent then
                pcall(function()
                    part.Color = d.Color
                    part.Material = d.Material
                    part.Transparency = d.Transparency
                    part.CanCollide = d.CanCollide
                    part.CanQuery = d.CanQuery
                    part.CanTouch = d.CanTouch
                    part.CastShadow = d.CastShadow
                end)
            end
            AL.SavedParts[part] = nil
        end
        for eff, d in pairs(AL.SavedEffects) do
            if typeof(eff) == "Instance" and eff.Parent then
                pcall(function()
                    eff.Enabled = d.enabled
                    if d.kind == "light" and d.shadows ~= nil then eff.Shadows = d.shadows end
                end)
            end
            AL.SavedEffects[eff] = nil
        end
    end

    local function alStart()
        AL.On = true
        alSetLightingFx(true)
        alSetTerrainDeco(true)
        AL.Queue = workspace:GetDescendants()
        AL.QueueIdx = 1
        if not AL.AddedConn then
            AL.AddedConn = workspace.DescendantAdded:Connect(function(obj)
                if not AL.On then return end
                task.defer(function()
                    if typeof(obj) == "Instance" and obj.Parent then pcall(alApply, obj) end
                end)
            end)
        end
        setConn("NexXhub_AntiLagLoop", RunService.Heartbeat:Connect(function()
            local q, idx = AL.Queue, AL.QueueIdx
            local total = #q
            if total > 0 and idx <= total then
                local last = math.min(idx + 350 - 1, total)
                for i = idx, last do pcall(alApply, q[i]) end
                AL.QueueIdx = last + 1
                if AL.QueueIdx > total then
                    table.clear(AL.Queue)
                    AL.QueueIdx = 1
                end
            end
        end))
    end

    -- ------------------------------------------------------------------------
    -- ALWAYS CLEAR CACHE (bersihkan cache tiap pergantian match / respawn)
    -- ------------------------------------------------------------------------
    G.NexxCacheCleaner = G.NexxCacheCleaner or { LastCheck = 0, LastSignature = "", LastWipe = 0, CharConn = nil, On = false }
    local Cleaner = G.NexxCacheCleaner

    local function pruneDead(tbl)
        if type(tbl) ~= "table" then return end
        for k, v in pairs(tbl) do
            if typeof(k) == "Instance" and not k.Parent then
                tbl[k] = nil
            elseif typeof(v) == "Instance" and not v.Parent then
                tbl[k] = nil
            end
        end
    end

    local function runCacheWipe()
        local now = os.clock()
        if now - (Cleaner.LastWipe or 0) < 1.5 then return end
        Cleaner.LastWipe = now

        -- Buang referensi instance yang sudah hancur dari store Anti Lag.
        pruneDead(AL.SavedParts); pruneDead(AL.SavedEffects); pruneDead(AL.Seen)

        -- Cache/riwayat milik modul NexXhub (hanya tabel bernama Cache/History, state fitur tidak disentuh).
        for key, val in pairs(G) do
            if type(key) == "string" and string.sub(key, 1, 7) == "NexXhub" and type(val) == "table" then
                if type(val.Cache) == "table" then table.clear(val.Cache) end
                if type(val.History) == "table" then table.clear(val.History) end
            end
        end

        pcall(collectgarbage, "collect")
    end

    local function getMatchSig()
        local alive, killers = 0, ""
        for _, plr in ipairs(Players:GetPlayers()) do
            local role, teamName = "", plr.Team and plr.Team.Name or ""
            pcall(function() role = tostring(plr:GetAttribute("Role") or "") end)
            if string.find(string.lower(role .. " " .. teamName), "killer", 1, true) then
                killers = killers .. tostring(plr.UserId) .. ","
            end
            local ch = plr.Character
            local hum = ch and ch:FindFirstChildOfClass("Humanoid")
            if hum and hum.Health > 0 then alive += 1 end
        end
        return tostring(game.PlaceId) .. "|" .. killers .. "|" .. tostring(alive)
    end

    local function cacheStop()
        Cleaner.On = false
        disconnect("NexXhub_ClearCacheLoop")
        if Cleaner.CharConn then
            pcall(function() Cleaner.CharConn:Disconnect() end)
            Cleaner.CharConn = nil
        end
    end

    local function cacheStart()
        Cleaner.On = true
        Cleaner.LastSignature = getMatchSig()
        runCacheWipe()
        if not Cleaner.CharConn and LocalPlayer then
            Cleaner.CharConn = LocalPlayer.CharacterAdded:Connect(function()
                task.delay(1, function() if Cleaner.On then runCacheWipe() end end)
            end)
        end
        setConn("NexXhub_ClearCacheLoop", RunService.Heartbeat:Connect(function()
            local t = os.clock()
            if t - (Cleaner.LastCheck or 0) < 2 then return end
            Cleaner.LastCheck = t
            local sig = getMatchSig()
            if sig ~= Cleaner.LastSignature then
                Cleaner.LastSignature = sig
                runCacheWipe()
            end
        end))
    end

    -- Bersihkan sisa dari eksekusi sebelumnya (re-execute script).
    pcall(alRestore); pcall(cacheStop)
    AL.On = false

    -- Toggle di paling bawah grup LIGHTING (setelah Destroy Killer Skin).
    CreateToggle(VisualLighting, "Anti Lag Combo", false, function(v)
        if v then alStart() else AL.On = false; alRestore() end
    end)
    CreateToggle(VisualLighting, "Always Clear Cache", false, function(v)
        if v then cacheStart() else cacheStop() end
    end)
end

do
local NexXhub_VisOrig = setmetatable({}, { __mode = "k" })
local NexXhub_VisSig = ""
local function NexXhub_VisSaveEffect(v)
    if NexXhub_VisOrig[v] then return end
    local o = {}
    if v:IsA("Atmosphere") then
        o = { Density = v.Density, Offset = v.Offset, Glare = v.Glare, Haze = v.Haze }
    elseif v:IsA("BlurEffect") then
        o = { Size = v.Size, Enabled = v.Enabled }
    elseif v:IsA("ColorCorrectionEffect") or v:IsA("SunRaysEffect") or v:IsA("BloomEffect") then
        o = { Enabled = v.Enabled }
    elseif v:IsA("Clouds") then
        o = { Cover = v.Cover, Density = v.Density, Color = v.Color }
    end
    NexXhub_VisOrig[v] = o
end
local function NexXhub_VisRestore()
    for k, v in pairs(originalLighting) do pcall(function() Lighting[k] = v end) end
    for obj, o in pairs(NexXhub_VisOrig) do
        if obj.Parent then
            pcall(function() for k, v in pairs(o) do obj[k] = v end end)
        end
    end
end
local visScan = 0

setConn("NexXhub_VisualLoop", RunService.Heartbeat:Connect(function()
    local active = NexXhub_Visual.Fullbright or NexXhub_Visual.NoFog
    local sig = (NexXhub_Visual.Fullbright and "F" or "-") .. (NexXhub_Visual.NoFog and "G" or "-")
    if sig ~= NexXhub_VisSig then
        NexXhub_VisSig = sig
        NexXhub_VisRestore()
    end
    if not active then return end

    if NexXhub_Visual.Fullbright then
        Lighting.Brightness = math.clamp(tonumber(NexXhub_Visual.Brightness) or 2, 0, 10)
        Lighting.ClockTime = 14
        Lighting.OutdoorAmbient = Color3.fromRGB(128, 128, 128)
        Lighting.Ambient = Color3.fromRGB(128, 128, 128)
    end
    if NexXhub_Visual.NoFog or NexXhub_Visual.Fullbright then
        Lighting.FogStart = 0; Lighting.FogEnd = 100000
    end
    -- Pemindaian efek cukup 4x per detik (hemat FPS).
    local nowV = os.clock()
    if nowV - visScan < 0.25 then return end
    visScan = nowV

    for _, v in ipairs(Lighting:GetChildren()) do
        if v:IsA("Atmosphere") or v:IsA("BlurEffect") or v:IsA("ColorCorrectionEffect")
            or v:IsA("SunRaysEffect") or v:IsA("BloomEffect") then
            NexXhub_VisSaveEffect(v)
            if NexXhub_Visual.Fullbright then
                if v:IsA("Atmosphere") then
                    if not NexXhub_Visual.CustomAtmo then
                        v.Density = 0; v.Offset = 0; v.Glare = 0; v.Haze = 0
                    end
                elseif v:IsA("BlurEffect") then v.Size = 0
                elseif v:IsA("ColorCorrectionEffect") or v:IsA("SunRaysEffect") then v.Enabled = false end
            end
            if NexXhub_Visual.NoFog and v:IsA("Atmosphere") and not NexXhub_Visual.CustomAtmo then v.Density = 0 end
        end
    end

    -- Clouds live under Workspace.Terrain, not Lighting.
    local terrain = workspace:FindFirstChildOfClass("Terrain")
    if terrain then
        for _, cloud in ipairs(terrain:GetChildren()) do
            if cloud:IsA("Clouds") then
                NexXhub_VisSaveEffect(cloud)
                if NexXhub_Visual.Fullbright then
                    cloud.Cover = 0
                    cloud.Density = 0
                end
            end
        end
    end
end))
end

-- ULTRA VISUAL BOOST: one lightweight camera-local ColorCorrectionEffect.
xpcall(function()
    local visual_state = {
        Enabled = false,
        Brightness = 0.04,
        Contrast = 0.25,
        Saturation = 0.30,
    }

    local visual_effect

    local function remove_visual_effect()
        if visual_effect then
            visual_effect:Destroy()
            visual_effect = nil
        end
    end

    local function apply_visual_values()
        if not visual_state.Enabled then
            remove_visual_effect()
            return
        end

        local camera = workspace.CurrentCamera
        if not camera then return end

        if not visual_effect or not visual_effect.Parent then
            visual_effect = Instance.new("ColorCorrectionEffect")
            visual_effect.Name = "NexXhub_UltraVisualBoost"
            visual_effect.Parent = camera
        elseif visual_effect.Parent ~= camera then
            visual_effect.Parent = camera
        end

        visual_effect.Brightness = visual_state.Brightness
        visual_effect.Contrast = visual_state.Contrast
        visual_effect.Saturation = visual_state.Saturation
        visual_effect.Enabled = true
    end

    local old_lighting_effect = Lighting:FindFirstChild("NexXhub_UltraVisualBoost")
    if old_lighting_effect then old_lighting_effect:Destroy() end

    local camera = workspace.CurrentCamera
    if camera then
        local old_camera_effect = camera:FindFirstChild("NexXhub_UltraVisualBoost")
        if old_camera_effect then old_camera_effect:Destroy() end
    end

    workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
        if visual_state.Enabled then
            apply_visual_values()
        end
    end)

    local ContrastSection = CreateSection(VisualTab, "CONTRAST", false)

    CreateToggle(ContrastSection, "Enable Contrast", false, function(enabled)
        visual_state.Enabled = enabled
        apply_visual_values()
    end)

    CreateSlider(ContrastSection, "Contrast", 0, 60, 25, "%", function(value)
        visual_state.Contrast = (tonumber(value) or 25) / 100
        apply_visual_values()
    end)

    CreateSlider(ContrastSection, "Saturation", 0, 80, 30, "%", function(value)
        visual_state.Saturation = (tonumber(value) or 30) / 100
        apply_visual_values()
    end)

    CreateSlider(ContrastSection, "Brightness", -20, 20, 4, "%", function(value)
        visual_state.Brightness = (tonumber(value) or 4) / 100
        apply_visual_values()
    end)

    CreateButton(ContrastSection, "Reset Visual Values", function()
        visual_state.Brightness = 0.04
        visual_state.Contrast = 0.25
        visual_state.Saturation = 0.30
        apply_visual_values()
    end, true)
end, function(error_message)
    logQuiet("[NexXhub] contrast error: " .. tostring(error_message))
end)

xpcall(function()
    local function guiParent()
        local parent = CoreGui
        if gethui then
            local ok, hui = pcall(gethui)
            if ok and hui then parent = hui end
        end
        return parent
    end

    for _, name in ipairs({ "NexxMapPredict", "NexxNextKiller", "NexxKillerPerks", "MapPredictUI", "NextKillerIndicator" }) do
        local old = guiParent():FindFirstChild(name)
        if old then pcall(function() old:Destroy() end) end
    end

    local function makePlainText(guiName, posY, initial)
        local gui = Instance.new("ScreenGui")
        gui.Name = guiName
        gui.ResetOnSpawn = false
        gui.IgnoreGuiInset = true
        gui.DisplayOrder = 50
        gui.Parent = guiParent()

        -- One independent compact card per prediction; existing toggles remain separate.
        local card = Instance.new("Frame")
        card.Name = "PredictionCard"
        card.AnchorPoint = Vector2.new(0.5, 0)
        card.Position = UDim2.new(0.5, 0, 0, posY)
        card.Size = UDim2.new(0, 170, 0, 30)
        card.BackgroundColor3 = Color3.fromRGB(12, 9, 18)
        card.BackgroundTransparency = 0.18
        card.BorderSizePixel = 0
        card.Active = false
        card.Parent = gui

        local corner = Instance.new("UICorner")
        corner.CornerRadius = UDim.new(0, 7)
        corner.Parent = card

        local stroke = Instance.new("UIStroke")
        stroke.Color = Color3.fromRGB(151, 75, 220)
        stroke.Thickness = 1
        stroke.Transparency = 0.18
        stroke.Parent = card

        local label = Instance.new("TextLabel")
        label.Name = "PredictionText"
        label.BackgroundTransparency = 1
        label.Position = UDim2.new(0, 6, 0, 0)
        label.Size = UDim2.new(1, -12, 1, 0)
        label.Active = false
        label.Text = initial
        label.TextColor3 = Color3.fromRGB(255, 255, 255)
        label.TextStrokeTransparency = 1
        label.Font = Enum.Font.GothamBold
        label.TextSize = 12
        label.TextScaled = false
        label.TextWrapped = false
        label.TextTruncate = Enum.TextTruncate.AtEnd
        label.TextXAlignment = Enum.TextXAlignment.Center
        label.Parent = card
        return gui, label
    end

    -- Anonimus Next Map Prediction: detect map from Workspace.Map and show draggable status GUI.
    local Workspace = game:GetService("Workspace")
    local MapState = {
        Gui = nil,
        Thread = nil,
        Enabled = false,
        InputConnections = {},
    }

    local function detectAnonimusMapName(map)
        if not map then return nil end
        if map:FindFirstChild("random shakes") or map:FindFirstChild("SCP-173 Room") or map:FindFirstChild("SCP-205 Room") then
            return "Site 68"
        elseif map:FindFirstChild("HooksMeat") then
            return "BLOODBATH! Club"
        elseif map:FindFirstChild("Gate") and map.Gate:FindFirstChild("vfx") then
            return "Firelink Shrine"
        elseif map:FindFirstChild("Bldg_Addon_RooftopUnit_A") or map:FindFirstChild("Rooftop") then
            return "Mercy Hospital Rooftop"
        elseif map:FindFirstChild("White Armored Car") then
            return "Mount Massive Asylum"
        elseif map:FindFirstChild("Dumbster") then
            return "The Bay Harbor"
        elseif map:FindFirstChild("water pump") then
            return "Valdelobos Village"
        elseif map:FindFirstChild("LargeBoulder01") then
            return "Woodview Cabin"
        end
        return nil
    end

    local function clearMapPredict()
        if MapState.Thread then
            pcall(function() task.cancel(MapState.Thread) end)
            MapState.Thread = nil
        end
        for _, connection in ipairs(MapState.InputConnections) do
            pcall(function() connection:Disconnect() end)
        end
        table.clear(MapState.InputConnections)
        if MapState.Gui then
            pcall(function() MapState.Gui:Destroy() end)
            MapState.Gui = nil
        end
    end

    local function stopMapPredict()
        MapState.Enabled = false
        clearMapPredict()
    end

    local function buildAnonimusMapGui()
        if MapState.Gui then pcall(function() MapState.Gui:Destroy() end) end

        local parent = guiParent()
        if not parent then return nil end

        local gui = Instance.new("ScreenGui")
        gui.Name = "NexxMapPredict"
        gui.ResetOnSpawn = false
        gui.IgnoreGuiInset = true
        gui.DisplayOrder = 50
        gui.Parent = parent

        local frame = Instance.new("Frame")
        frame.Name = "MainFrame"
        frame.AnchorPoint = Vector2.new(0.5, 0)
        frame.Size = UDim2.new(0, 170, 0, 42)
        frame.Position = UDim2.new(0.5, -89, 0, 110)
        frame.BackgroundColor3 = Color3.fromRGB(10, 10, 12)
        frame.BackgroundTransparency = 0.2
        frame.BorderSizePixel = 0
        frame.Active = true
        frame.Parent = gui
        Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 6)

        local stroke = Instance.new("UIStroke", frame)
        stroke.Color = Color3.fromRGB(115, 155, 220)
        stroke.Thickness = 1
        stroke.Transparency = 0.35

        local title = Instance.new("TextLabel")
        title.Size = UDim2.new(1, -10, 0, 11)
        title.Position = UDim2.new(0, 5, 0, 3)
        title.BackgroundTransparency = 1
        title.Text = "NEXT MAP"
        title.TextColor3 = Color3.fromRGB(175, 195, 225)
        title.Font = Enum.Font.GothamMedium
        title.TextSize = 9
        title.TextXAlignment = Enum.TextXAlignment.Left
        title.Parent = frame

        local mapName = Instance.new("TextLabel")
        mapName.Name = "MapName"
        mapName.Size = UDim2.new(1, -10, 0, 14)
        mapName.Position = UDim2.new(0, 5, 0, 14)
        mapName.BackgroundTransparency = 1
        mapName.Text = "Scanning..."
        mapName.TextColor3 = Color3.fromRGB(255, 255, 255)
        mapName.Font = Enum.Font.GothamBold
        mapName.TextSize = 11
        mapName.TextXAlignment = Enum.TextXAlignment.Left
        mapName.TextTruncate = Enum.TextTruncate.AtEnd
        mapName.Parent = frame

        local status = Instance.new("TextLabel")
        status.Name = "StatusLabel"
        status.Size = UDim2.new(1, -10, 0, 10)
        status.Position = UDim2.new(0, 5, 0, 29)
        status.BackgroundTransparency = 1
        status.Text = "Waiting"
        status.TextColor3 = Color3.fromRGB(155, 155, 165)
        status.Font = Enum.Font.Gotham
        status.TextSize = 8
        status.TextXAlignment = Enum.TextXAlignment.Left
        status.Parent = frame

        local dragging, dragStart, startPos = false, nil, nil
        table.insert(MapState.InputConnections, frame.InputBegan:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                dragging = true
                dragStart = input.Position
                startPos = frame.Position
            end
        end))
        table.insert(MapState.InputConnections, UserInputService.InputChanged:Connect(function(input)
            if not dragging then return end
            if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
                local delta = input.Position - dragStart
                frame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
            end
        end))
        table.insert(MapState.InputConnections, UserInputService.InputEnded:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                dragging = false
            end
        end))

        MapState.Gui = gui
        return gui
    end

    local function startMapPredict()
        if MapState.Enabled then return end
        MapState.Enabled = true
        local gui = buildAnonimusMapGui()
        if not gui then
            MapState.Enabled = false
            logQuiet("[NexXhub] Gagal membuat GUI Next Map Prediction")
            return
        end

        MapState.Thread = task.spawn(function()
            local lastDetected, lastExisted = nil, false
            while MapState.Enabled and MapState.Gui == gui do
                local map = Workspace:FindFirstChild("Map")
                local mapExists = map ~= nil
                local detected = mapExists and detectAnonimusMapName(map) or nil
                local frame = gui:FindFirstChild("MainFrame")
                local nameLabel = frame and frame:FindFirstChild("MapName")
                local statusLabel = frame and frame:FindFirstChild("StatusLabel")

                if nameLabel and statusLabel then
                    if lastExisted and not mapExists then
                        nameLabel.Text = lastDetected or "Unknown"
                        statusLabel.Text = "Status: Loading next map..."
                        statusLabel.TextColor3 = Color3.fromRGB(255, 200, 50)
                    elseif mapExists then
                        lastDetected = detected or "Unknown"
                        nameLabel.Text = detected or "Unknown"
                        statusLabel.Text = "Status: In-Game"
                        statusLabel.TextColor3 = Color3.fromRGB(255, 120, 130)
                    else
                        nameLabel.Text = "Waiting..."
                        statusLabel.Text = "Status: Lobby"
                        statusLabel.TextColor3 = Color3.fromRGB(150, 150, 160)
                    end
                end

                lastExisted = mapExists
                task.wait(0.5)
            end
        end)
    end

    local function setMapPredictEnabled(value)
        if value then
            startMapPredict()
        else
            stopMapPredict()
        end
    end

    -- VDT Next Killer Display: prefer eligible players, then highest KillerChance.
    local KillerNextState = { Gui = nil, Thread = nil, Enabled = false, InputConnections = {} }

    local function stopNextKiller()
        KillerNextState.Enabled = false
        if KillerNextState.Thread then
            pcall(function() task.cancel(KillerNextState.Thread) end)
            KillerNextState.Thread = nil
        end
        for _, connection in ipairs(KillerNextState.InputConnections) do
            pcall(function() connection:Disconnect() end)
        end
        table.clear(KillerNextState.InputConnections)
        if KillerNextState.Gui then
            pcall(function() KillerNextState.Gui:Destroy() end)
            KillerNextState.Gui = nil
        end
    end

    local function startNextKiller()
        if KillerNextState.Enabled then return end
        KillerNextState.Enabled = true

        local screen = Instance.new("ScreenGui")
        screen.Name = "NexxNextKiller"
        screen.ResetOnSpawn = false
        screen.IgnoreGuiInset = true
        screen.DisplayOrder = 50
        screen.Enabled = false
        screen.Parent = guiParent()
        KillerNextState.Gui = screen

        local card = Instance.new("Frame")
        card.Name = "NextKillerBox"
        card.AnchorPoint = Vector2.new(0.5, 0)
        card.Position = UDim2.new(0.5, 89, 0, 110)
        card.Size = UDim2.new(0, 170, 0, 42)
        card.BackgroundColor3 = Color3.fromRGB(10, 10, 12)
        card.BackgroundTransparency = 0.2
        card.BorderSizePixel = 0
        card.Active = true
        card.Parent = screen
        Instance.new("UICorner", card).CornerRadius = UDim.new(0, 6)

        local stroke = Instance.new("UIStroke")
        stroke.Color = Color3.fromRGB(115, 155, 220)
        stroke.Thickness = 1
        stroke.Transparency = 0.35
        stroke.Parent = card

        local title = Instance.new("TextLabel")
        title.Name = "Title"
        title.BackgroundTransparency = 1
        title.Position = UDim2.new(0, 5, 0, 3)
        title.Size = UDim2.new(1, -10, 0, 11)
        title.Font = Enum.Font.GothamMedium
        title.TextSize = 9
        title.TextColor3 = Color3.fromRGB(175, 195, 225)
        title.TextXAlignment = Enum.TextXAlignment.Left
        title.Text = "NEXT KILLER"
        title.Parent = card

        local label = Instance.new("TextLabel")
        label.Name = "NextKillerDisplay"
        label.BackgroundTransparency = 1
        label.Position = UDim2.new(0, 5, 0, 15)
        label.Size = UDim2.new(1, -10, 0, 23)
        label.Font = Enum.Font.GothamBold
        label.TextSize = 10
        label.TextColor3 = Color3.fromRGB(255, 255, 255)
        label.TextXAlignment = Enum.TextXAlignment.Left
        label.TextYAlignment = Enum.TextYAlignment.Center
        label.TextTruncate = Enum.TextTruncate.AtEnd
        label.RichText = false
        label.Text = "Waiting..."
        label.Parent = card

        local dragging, dragStart, startPos = false, nil, nil
        table.insert(KillerNextState.InputConnections, card.InputBegan:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                dragging = true
                dragStart = input.Position
                startPos = card.Position
            end
        end))
        table.insert(KillerNextState.InputConnections, UserInputService.InputChanged:Connect(function(input)
            if not dragging then return end
            if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
                local delta = input.Position - dragStart
                card.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
            end
        end))
        table.insert(KillerNextState.InputConnections, UserInputService.InputEnded:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                dragging = false
            end
        end))

        KillerNextState.Thread = task.spawn(function()
            while KillerNextState.Enabled and KillerNextState.Gui == screen do
                local isSpectator = LocalPlayer.Team and LocalPlayer.Team.Name == "Spectator"
                screen.Enabled = isSpectator and true or false

                if isSpectator then
                    local bestChance = -1
                    local nextPlayer = nil

                    for _, player in ipairs(Players:GetPlayers()) do
                        local allowKiller = player:GetAttribute("AllowKiller")
                        local killerChance = player:GetAttribute("KillerChance")

                        if allowKiller == true and type(killerChance) == "number"
                            and killerChance > bestChance then
                            bestChance = killerChance
                            nextPlayer = player
                        end
                    end

                    if not nextPlayer then
                        bestChance = -1
                        for _, player in ipairs(Players:GetPlayers()) do
                            local killerChance = player:GetAttribute("KillerChance")
                            if type(killerChance) == "number" and killerChance > bestChance then
                                bestChance = killerChance
                                nextPlayer = player
                            end
                        end
                    end

                    if nextPlayer then
                        local selectedKiller = nextPlayer:FindFirstChild("SelectedKiller")
                        local killerName = selectedKiller and selectedKiller.Value
                            or nextPlayer:GetAttribute("SelectedKiller")
                            or "Unknown"
                        label.Text = string.format(
                            "Killer: %s (%s)",
                            nextPlayer.Name,
                            tostring(killerName)
                        )
                    else
                        label.Text = "Killer: Tidak ada data"
                    end
                end

                task.wait(1)
            end
        end)
    end

    local SpectatorState = { Enabled = false, Gui = nil, Label = nil, Thread = nil }

    local function createSpectatorCounter()
        if SpectatorState.Gui then
            SpectatorState.Gui:Destroy()
            SpectatorState.Gui = nil
        end

        local screen = Instance.new("ScreenGui")
        screen.Name = "SpectatorCounter"
        screen.ResetOnSpawn = false
        screen.Parent = LocalPlayer:WaitForChild("PlayerGui")
        SpectatorState.Gui = screen

        local frame = Instance.new("Frame")
        frame.Name = "MainBox"
        frame.AnchorPoint = Vector2.new(0.5, 0)
        frame.Position = UDim2.new(0.5, 0, 0, 24)
        frame.Size = UDim2.new(0, 68, 0, 22)
        frame.BackgroundColor3 = Color3.fromRGB(20, 20, 25)
        frame.BackgroundTransparency = 0.25
        frame.BorderSizePixel = 0
        frame.Parent = screen
        Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 8)

        local gradient = Instance.new("UIGradient")
        gradient.Transparency = NumberSequence.new({
            NumberSequenceKeypoint.new(0, 1),
            NumberSequenceKeypoint.new(0.3, 0.4),
            NumberSequenceKeypoint.new(1, 1),
        })
        gradient.Parent = frame

        local layout = Instance.new("UIListLayout")
        layout.FillDirection = Enum.FillDirection.Horizontal
        layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
        layout.VerticalAlignment = Enum.VerticalAlignment.Center
        layout.Padding = UDim.new(0, 6)
        layout.Parent = frame

        local icon = Instance.new("ImageLabel")
        icon.Size = UDim2.new(0, 15, 0, 15)
        icon.BackgroundTransparency = 1
        icon.Image = "rbxassetid://13321848320"
        icon.ImageColor3 = Color3.fromRGB(180, 180, 255)
        icon.Parent = frame

        local label = Instance.new("TextLabel")
        label.BackgroundTransparency = 1
        label.Font = Enum.Font.GothamMedium
        label.Text = "0"
        label.TextColor3 = Color3.fromRGB(240, 240, 240)
        label.TextSize = 13
        label.AutomaticSize = Enum.AutomaticSize.X
        label.Parent = frame
        SpectatorState.Label = label
    end

    local function updateSpectatorCount()
        if not SpectatorState.Enabled or not SpectatorState.Label then return end
        local count = 0
        for _, player in ipairs(Players:GetPlayers()) do
            if player.Team and player.Team.Name == "Spectator" then
                count = count + 1
            end
        end
        SpectatorState.Label.Text = tostring(count)
        local frame = SpectatorState.Gui and SpectatorState.Gui:FindFirstChild("MainBox")
        if frame then
            frame.Size = UDim2.new(0, 55 + (count >= 10 and 8 or 0) + (count >= 100 and 8 or 0), 0, 22)
        end
    end

    local function stopSpectatorCounter()
        SpectatorState.Enabled = false
        if SpectatorState.Thread then
            pcall(function() task.cancel(SpectatorState.Thread) end)
            SpectatorState.Thread = nil
        end
        if SpectatorState.Gui then
            SpectatorState.Gui:Destroy()
            SpectatorState.Gui = nil
        end
        SpectatorState.Label = nil
    end

    local function startSpectatorCounter()
        if SpectatorState.Enabled then return end
        SpectatorState.Enabled = true
        createSpectatorCounter()
        updateSpectatorCount()
        SpectatorState.Thread = task.spawn(function()
            while SpectatorState.Enabled do
                updateSpectatorCount()
                task.wait(1.5)
            end
        end)
    end

    local PerkState = { Gui = nil, Thread = nil, Enabled = false, Minimized = false, Conns = {} }

    local PerkNames = {
        KystInLine = "Kyst in Line", ["Kyst in Line"] = "Kyst in Line",
        EchoLocation = "Echo Location", ["Echo Location"] = "Echo Location",
        KingsScourge = "King's Scourge", KingScourge = "King's Scourge", ["King's Scourge"] = "King's Scourge",
    }

    local function formatPerkName(name)
        name = tostring(name or "")
        if PerkNames[name] then return PerkNames[name] end
        local clean = name:gsub("_", " "):gsub("-", " ")
        clean = clean:gsub("(%l)(%u)", "%1 %2")
        clean = clean:gsub("(%a)(%d)", "%1 %2")
        clean = clean:gsub("(%d)(%a)", "%1 %2")
        clean = clean:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
        return clean ~= "" and clean or "Unknown Perk"
    end

    local excludedNames = {
        head = true, torso = true, humanoid = true, humanoidrootpart = true,
        ["left arm"] = true, ["right arm"] = true, ["left leg"] = true, ["right leg"] = true,
    }

    local function parsePerkName(name)
        local perkName, level = tostring(name or ""):match("^(.+)%s+(%d+)$")
        if not perkName then return nil end
        perkName = perkName:gsub("^%s+", ""):gsub("%s+$", "")
        if perkName == "" or excludedNames[perkName:lower()] then return nil end
        return perkName, level
    end

    local function isPerkContainer(inst)
        local n = inst.Name:lower()
        return n == "perks" or n == "killerperks" or n == "equippedperks" or n == "equippedkillerperks"
            or n:find("perkfolder") ~= nil or n:find("perklist") ~= nil
    end

    local function readPerks(plr)
        if not plr then return {} end
        local char = plr.Character or workspace:FindFirstChild(plr.Name) or workspace:FindFirstChild(plr.DisplayName)
        if not char then return {} end
        local result, seen = {}, {}
        local function addPerk(rawName, displayName, level)
            if not rawName then return end
            rawName = tostring(rawName)
            if rawName == "" or rawName == "nil" or rawName:lower():find("template") then return end
            if seen[rawName] then return end
            seen[rawName] = true
            result[#result + 1] = {
                Name = displayName and tostring(displayName) or formatPerkName(rawName),
                Level = level and tostring(level) or nil,
            }
        end
        local function scanAttrs(inst)
            for k, v in pairs(inst:GetAttributes()) do
                local lk = tostring(k):lower()
                if lk:find("perk") then
                    if type(v) == "string" then addPerk(v)
                    elseif v == true then addPerk(k)
                    elseif type(v) == "number" and lk:find("level") then
                        local bn = tostring(k):gsub("[Ll]evel", ""):gsub("[Pp]erk", "")
                        if bn ~= "" then addPerk(bn, nil, v) end
                    end
                end
            end
        end
        local function readValue(inst)
            if inst:IsA("StringValue") then return inst.Value end
            if inst:IsA("IntValue") or inst:IsA("NumberValue") then return inst.Name, inst.Value end
            if inst:IsA("BoolValue") and inst.Value == true then return inst.Name end
            return nil
        end
        scanAttrs(char)
        for _, child in ipairs(char:GetChildren()) do
            local pn, lv = parsePerkName(child.Name)
            if pn then addPerk(child.Name, pn, lv) end
        end
        for _, inst in ipairs(char:GetDescendants()) do
            scanAttrs(inst)
            if isPerkContainer(inst) then
                for _, child in ipairs(inst:GetChildren()) do
                    local value, level = readValue(child)
                    addPerk(value or child.Name, nil, level)
                end
            elseif inst.Name:lower():find("perk") then
                local value, level = readValue(inst)
                addPerk(value or inst.Name, nil, level)
            end
        end
        table.sort(result, function(x, y) return x.Name < y.Name end)
        return result
    end

    local function getKillerPlayer()
        for _, p in ipairs(Players:GetPlayers()) do
            local tn = p.Team and p.Team.Name
            if tn and tn:lower():find("killer") then return p end
        end
        return nil
    end

    local perkCache = { t = 0, v = false, n = "" }
    NexXhubState.KillerHasPerk = function(perkName)
        local now = os.clock()
        if perkCache.n == perkName and now - perkCache.t < 2 then return perkCache.v end
        local has = false
        local killer = getKillerPlayer()
        if killer then
            for _, p in ipairs(readPerks(killer)) do
                if p.Name == perkName then has = true; break end
            end
        end
        perkCache.t, perkCache.v, perkCache.n = now, has, perkName
        return has
    end

    local function stopPerks()
        PerkState.Enabled = false
        if PerkState.Thread then pcall(function() task.cancel(PerkState.Thread) end); PerkState.Thread = nil end
        for _, c in ipairs(PerkState.Conns) do pcall(function() c:Disconnect() end) end
        PerkState.Conns = {}
        if PerkState.Gui then pcall(function() PerkState.Gui:Destroy() end); PerkState.Gui = nil end
    end

    local function startPerks()
        if PerkState.Enabled then return end
        PerkState.Enabled = true

        local PW = 200
        local gui = Instance.new("ScreenGui")
        gui.Name = "NexxKillerPerks"
        gui.ResetOnSpawn = false
        gui.IgnoreGuiInset = true
        gui.DisplayOrder = 50
        gui.Parent = guiParent()
        PerkState.Gui = gui

        local frame = Instance.new("Frame")
        frame.Name = "MainFrame"
        frame.Size = UDim2.new(0, PW, 0, 0)
        frame.AutomaticSize = Enum.AutomaticSize.Y
        frame.Position = UDim2.new(1, -PW - 16, 0, 130)
        frame.BackgroundColor3 = Color3.fromRGB(18, 18, 18)
        frame.BackgroundTransparency = 0.1
        frame.BorderSizePixel = 0
        frame.Parent = gui
        Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 8)
        local stroke = Instance.new("UIStroke", frame)
        stroke.Color = Color3.fromRGB(70, 70, 70)
        stroke.Thickness = 1
        local frameList = Instance.new("UIListLayout", frame)
        frameList.SortOrder = Enum.SortOrder.LayoutOrder

        local header = Instance.new("Frame")
        header.Name = "Header"
        header.Size = UDim2.new(1, 0, 0, 28)
        header.BackgroundTransparency = 1
        header.LayoutOrder = 1
        header.Active = true
        header.Parent = frame

        local killerName = Instance.new("TextLabel")
        killerName.BackgroundTransparency = 1
        killerName.Position = UDim2.fromOffset(10, 0)
        killerName.Size = UDim2.new(1, -56, 1, 0)
        killerName.Font = Enum.Font.GothamMedium
        killerName.Text = "Searching..."
        killerName.TextColor3 = Color3.fromRGB(255, 255, 255)
        killerName.TextSize = 12
        killerName.TextXAlignment = Enum.TextXAlignment.Left
        killerName.TextTruncate = Enum.TextTruncate.AtEnd
        killerName.Parent = header

        local function makeHeaderBtn(xOff, text)
            local b = Instance.new("TextButton")
            b.AnchorPoint = Vector2.new(1, 0.5)
            b.Position = UDim2.new(1, xOff, 0.5, 0)
            b.Size = UDim2.fromOffset(20, 20)
            b.BackgroundTransparency = 1
            b.AutoButtonColor = false
            b.Font = Enum.Font.GothamBold
            b.Text = text
            b.TextColor3 = Color3.fromRGB(170, 170, 176)
            b.TextSize = 14
            b.Parent = header
            return b
        end
        local closeBtn = makeHeaderBtn(-6, "x")
        local minBtn = makeHeaderBtn(-28, "-")

        local divider = Instance.new("Frame")
        divider.Size = UDim2.new(1, -16, 0, 1)
        divider.BackgroundColor3 = Color3.fromRGB(60, 60, 64)
        divider.BorderSizePixel = 0
        divider.LayoutOrder = 2
        divider.Parent = frame

        local body = Instance.new("Frame")
        body.Name = "Body"
        body.Size = UDim2.new(1, 0, 0, 0)
        body.AutomaticSize = Enum.AutomaticSize.Y
        body.BackgroundTransparency = 1
        body.LayoutOrder = 3
        body.Parent = frame
        local bodyPad = Instance.new("UIPadding", body)
        bodyPad.PaddingTop, bodyPad.PaddingBottom = UDim.new(0, 6), UDim.new(0, 6)
        bodyPad.PaddingLeft, bodyPad.PaddingRight = UDim.new(0, 10), UDim.new(0, 10)
        local bodyList = Instance.new("UIListLayout", body)
        bodyList.SortOrder = Enum.SortOrder.LayoutOrder
        bodyList.Padding = UDim.new(0, 2)

        local function applyState()
            body.Visible = not PerkState.Minimized
            divider.Visible = not PerkState.Minimized
            minBtn.Text = PerkState.Minimized and "+" or "-"
        end
        applyState()
        minBtn.MouseButton1Click:Connect(function()
            PerkState.Minimized = not PerkState.Minimized
            applyState()
        end)
        closeBtn.MouseButton1Click:Connect(function()
            local okR, reg = pcall(function() return ToggleRegistry["killer_perks_display"] end)
            if okR and reg and reg.setState then
                reg.setState(false, true)
            else
                stopPerks()
            end
        end)

        local dragging, dragStart, startPos = false, nil, nil
        PerkState.Conns[#PerkState.Conns + 1] = header.InputBegan:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                dragging, dragStart, startPos = true, input.Position, frame.Position
            end
        end)
        PerkState.Conns[#PerkState.Conns + 1] = UserInputService.InputChanged:Connect(function(input)
            if not dragging then return end
            if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
                local d = input.Position - dragStart
                frame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
            end
        end)
        PerkState.Conns[#PerkState.Conns + 1] = UserInputService.InputEnded:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                dragging = false
            end
        end)

        local function addRow(text, level, order, dim)
            local row = Instance.new("Frame")
            row.Size = UDim2.new(1, 0, 0, 22)
            row.BackgroundTransparency = 1
            row.LayoutOrder = order
            row.Parent = body

            if not dim then
                local idx = Instance.new("TextLabel")
                idx.BackgroundTransparency = 1
                idx.Size = UDim2.fromOffset(14, 22)
                idx.Font = Enum.Font.GothamMedium
                idx.Text = tostring(order)
                idx.TextColor3 = Color3.fromRGB(110, 110, 116)
                idx.TextSize = 11
                idx.TextXAlignment = Enum.TextXAlignment.Left
                idx.Parent = row
            end

            local name = Instance.new("TextLabel")
            name.BackgroundTransparency = 1
            name.Position = UDim2.fromOffset(dim and 0 or 18, 0)
            name.Size = UDim2.new(1, (dim and 0 or -18) - (level and 36 or 0), 1, 0)
            name.Font = Enum.Font.GothamMedium
            name.Text = text
            name.TextColor3 = dim and Color3.fromRGB(150, 150, 156) or Color3.fromRGB(255, 255, 255)
            name.TextSize = 12
            name.TextXAlignment = Enum.TextXAlignment.Left
            name.TextTruncate = Enum.TextTruncate.AtEnd
            name.Parent = row

            if level then
                local lv = Instance.new("TextLabel")
                lv.AnchorPoint = Vector2.new(1, 0)
                lv.Position = UDim2.new(1, 0, 0, 0)
                lv.BackgroundTransparency = 1
                lv.Size = UDim2.fromOffset(34, 22)
                lv.Font = Enum.Font.GothamMedium
                lv.Text = "Lv " .. level
                lv.TextColor3 = Color3.fromRGB(150, 150, 156)
                lv.TextSize = 10
                lv.TextXAlignment = Enum.TextXAlignment.Right
                lv.Parent = row
            end
        end

        local lastSig
        local function refresh()
            local killer = getKillerPlayer()
            local perks = readPerks(killer)
            if #perks == 0 then
                for _, p in ipairs(Players:GetPlayers()) do
                    local cand = readPerks(p)
                    if #cand > 0 then killer, perks = p, cand; break end
                end
            end

            killerName.Text = killer and (NexXhubState.PlrName and NexXhubState.PlrName(killer) or (killer.DisplayName ~= "" and killer.DisplayName or killer.Name)) or "No killer found"

            local parts = { killer and (NexXhubState.Streamer and "Killer" or killer.Name) or "-" }
            for _, p in ipairs(perks) do parts[#parts + 1] = p.Name .. (p.Level or "") end
            local sig = table.concat(parts, "|")
            if sig == lastSig then return end
            lastSig = sig

            for _, ch in ipairs(body:GetChildren()) do
                if ch:IsA("Frame") then ch:Destroy() end
            end
            if #perks == 0 then
                addRow(killer and "Waiting for perk data..." or "No killer in match", nil, 1, true)
                return
            end
            for i = 1, math.min(#perks, 6) do
                addRow(perks[i].Name, perks[i].Level, i, false)
            end
        end

        PerkState.Thread = task.spawn(function()
            while PerkState.Enabled do
                pcall(refresh)
                task.wait(1)
            end
        end)
    end

    local VisualInfo = CreateSection(VisualTab, "NEXT MAP", false)
    CreateToggle(VisualInfo, "Next Map Prediction", false, function(v)
        setMapPredictEnabled(v)
    end)
    CreateToggle(VisualInfo, "Enable Spectator Counter", true, function(v)
        if v then startSpectatorCounter() else stopSpectatorCounter() end
    end)
    startSpectatorCounter()
    CreateButton(VisualInfo, "Refresh Count", function()
        if SpectatorState.Enabled then updateSpectatorCount() end
    end)
    VisualInfo = CreateSection(VisualTab, "NEXT KILLER", false)
    CreateToggle(VisualInfo, "Next Killer Display", false, function(v)
        if v then startNextKiller() else stopNextKiller() end
    end)
    VisualInfo = CreateSection(VisualTab, "KILLER PERKS", false)
    CreateToggle(VisualInfo, "Killer Perks Display", false, function(v)
        if v then startPerks() else stopPerks() end
    end)
end, function(e) logQuiet("[NexXhub] feature block error: " .. tostring(e)) end)

xpcall(function()
    local CS = { On = false, Level = 3, Focus = nil }
    pcall(function() RunService:UnbindFromRenderStep("Nexx_CameraStiffness") end)

    local function step(dt)
        if not CS.On then CS.Focus = nil; return end
        local cam = workspace.CurrentCamera
        if not cam then return end
        local char = LocalPlayer.Character
        local hum = char and char:FindFirstChildOfClass("Humanoid")
        local root = char and char:FindFirstChild("HumanoidRootPart")
        if not hum or not root or hum.Health <= 0 then CS.Focus = nil; return end

        local focus = root.Position
        if not CS.Focus or (CS.Focus - focus).Magnitude > 20 then CS.Focus = focus; return end

        local tau = 0.04 + (CS.Level ^ 1.6) * 0.03
        local alpha = 1 - math.exp(-dt / tau)
        local smooth = CS.Focus:Lerp(focus, alpha)
        local lag = focus - smooth
        if lag.Magnitude > 10 then smooth = focus - lag.Unit * 10 end
        CS.Focus = smooth

        local c = cam.CFrame
        local offset = c.Position - focus
        cam.CFrame = CFrame.new(smooth + offset) * (c - c.Position)
    end
    RunService:BindToRenderStep("Nexx_CameraStiffness", Enum.RenderPriority.Last.Value, step)

    local CamStiffSection = CreateSection(VisualTab, "CAMERA STIFFNESS", false)
    CreateToggle(CamStiffSection, "Camera Stiffness", false, function(v)
        CS.On = v
        CS.Focus = nil
    end)
    CreateSlider(CamStiffSection, "Stiffness", 1, 10, 3, "", function(v) CS.Level = tonumber(v) or 3 end)
end, function(e) logQuiet("[NexXhub] camera stiffness error: " .. tostring(e)) end)

xpcall(function()
    local Lighting = game:GetService("Lighting")
    local genv = (getgenv and getgenv()) or _G
    local ORIGINAL = {
        Brightness = Lighting.Brightness, ClockTime = Lighting.ClockTime, FogEnd = Lighting.FogEnd,
        FogStart = Lighting.FogStart, FogColor = Lighting.FogColor, OutdoorAmbient = Lighting.OutdoorAmbient,
        Ambient = Lighting.Ambient, ExposureCompensation = Lighting.ExposureCompensation,
        ColorShift_Top = Lighting.ColorShift_Top, ColorShift_Bottom = Lighting.ColorShift_Bottom,
        EnvironmentDiffuseScale = Lighting.EnvironmentDiffuseScale, EnvironmentSpecularScale = Lighting.EnvironmentSpecularScale,
        GlobalShadows = Lighting.GlobalShadows,
    }
    local SPARK = "rbxasset://textures/particles/sparkles_main.dds"
    local SMOKE = "rbxasset://textures/particles/smoke_main.dds"

    local PRESETS = {
        ["Default"] = {},
        ["Christmas (Snow)"] = {
            Lighting = { FogColor = Color3.fromRGB(150, 180, 220), FogEnd = 200, ClockTime = 8, OutdoorAmbient = Color3.fromRGB(100, 120, 150) },
            Atmosphere = { Density = 0.5, Color = Color3.fromRGB(180, 200, 220), Decay = Color3.fromRGB(150, 180, 220), Haze = 5, Glare = 0 },
            Particle = { Texture = SPARK, Color = ColorSequence.new(Color3.fromRGB(255, 255, 255)), Size = NumberSequence.new(1.5), Rate = 150, Speed = NumberRange.new(15, 25), Lifetime = NumberRange.new(4, 6), EmissionDirection = Enum.NormalId.Bottom, RotSpeed = NumberRange.new(-45, 45) },
        },
        ["Heavy Rain (Storm)"] = {
            Lighting = { FogColor = Color3.fromRGB(50, 50, 60), FogEnd = 150, OutdoorAmbient = Color3.fromRGB(40, 40, 50), Brightness = 0.2, ClockTime = 12 },
            CC = { TintColor = Color3.fromRGB(150, 150, 180), Saturation = -0.5 },
            Particle = { Texture = SPARK, AnchorSize = Vector3.new(260, 1, 260), CameraOffset = Vector3.new(0, 38, -18), Squash = NumberSequence.new(16), Color = ColorSequence.new(Color3.fromRGB(235, 245, 255)), Size = NumberSequence.new(1.25), Rate = 2600, Speed = NumberRange.new(110, 145), Lifetime = NumberRange.new(0.85, 1.25), EmissionDirection = Enum.NormalId.Bottom, Transparency = NumberSequence.new(0), Acceleration = Vector3.new(-18, -75, 0), SpreadAngle = Vector2.new(3, 3), LightEmission = 1 },
        },
        ["Autumn (Musim Gugur)"] = {
            Lighting = { FogColor = Color3.fromRGB(200, 150, 80), FogEnd = 500, OutdoorAmbient = Color3.fromRGB(180, 140, 70), ClockTime = 16.5 },
            CC = { TintColor = Color3.fromRGB(255, 220, 180), Saturation = 0.2 },
            Particle = { Texture = SPARK, AnchorSize = Vector3.new(210, 1, 210), CameraOffset = Vector3.new(0, 28, -16), Squash = NumberSequence.new(3.2), Color = ColorSequence.new({ ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 190, 45)), ColorSequenceKeypoint.new(0.45, Color3.fromRGB(235, 95, 20)), ColorSequenceKeypoint.new(1, Color3.fromRGB(135, 45, 10)) }), Size = NumberSequence.new(2.05), Rate = 360, Speed = NumberRange.new(8, 15), Lifetime = NumberRange.new(6, 10), EmissionDirection = Enum.NormalId.Bottom, Rotation = NumberRange.new(0, 360), RotSpeed = NumberRange.new(-220, 220), Transparency = NumberSequence.new(0), Acceleration = Vector3.new(18, -8, 6), SpreadAngle = Vector2.new(38, 38), LightEmission = 0.6 },
        },
        ["Cherry Blossom (Sakura)"] = {
            Lighting = { FogColor = Color3.fromRGB(255, 200, 220), FogEnd = 600, OutdoorAmbient = Color3.fromRGB(255, 180, 200), ClockTime = 9 },
            CC = { TintColor = Color3.fromRGB(255, 230, 240), Saturation = 0.3 },
            Particle = { Texture = SPARK, AnchorSize = Vector3.new(160, 1, 160), CameraOffset = Vector3.new(0, 25, -18), Squash = NumberSequence.new(1.2), Color = ColorSequence.new({ ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 220, 235)), ColorSequenceKeypoint.new(0.55, Color3.fromRGB(255, 165, 205)), ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 120, 180)) }), Size = NumberSequence.new(1.25), Rate = 190, Speed = NumberRange.new(5, 10), Lifetime = NumberRange.new(7, 10), EmissionDirection = Enum.NormalId.Bottom, Rotation = NumberRange.new(0, 360), RotSpeed = NumberRange.new(-170, 170), Transparency = NumberSequence.new(0), Acceleration = Vector3.new(14, -5, 5), SpreadAngle = Vector2.new(32, 32), LightEmission = 0.55 },
        },
        ["Sunset (Golden Hour)"] = {
            Lighting = { FogColor = Color3.fromRGB(255, 120, 50), FogEnd = 1200, OutdoorAmbient = Color3.fromRGB(200, 100, 50), ClockTime = 17.5, Brightness = 1.5 },
            CC = { TintColor = Color3.fromRGB(255, 200, 150), Saturation = 0.4 },
        },
        ["Blood Moon (Spooky)"] = {
            Lighting = { FogColor = Color3.fromRGB(150, 10, 10), FogEnd = 500, OutdoorAmbient = Color3.fromRGB(80, 0, 0), ClockTime = 0, Brightness = 0.3 },
            CC = { TintColor = Color3.fromRGB(255, 50, 50), Saturation = 0.5 },
            Atmosphere = { Density = 0.35, Color = Color3.fromRGB(125, 125, 125), Decay = Color3.fromRGB(100, 0, 0), Haze = 5, Glare = 0 },
        },
        ["Toxic Wasteland"] = {
            Lighting = { FogColor = Color3.fromRGB(80, 150, 50), FogEnd = 250, OutdoorAmbient = Color3.fromRGB(50, 120, 40), ClockTime = 12, Brightness = 1 },
            CC = { TintColor = Color3.fromRGB(150, 255, 150), Saturation = 0.3 },
            Particle = { Texture = SPARK, Color = ColorSequence.new(Color3.fromRGB(100, 255, 50)), Size = NumberSequence.new(0.8), Rate = 200, Speed = NumberRange.new(50, 60), Lifetime = NumberRange.new(2, 3), EmissionDirection = Enum.NormalId.Bottom, Transparency = NumberSequence.new(0.5) },
        },
        ["Vaporwave (Synthwave)"] = {
            Lighting = { FogColor = Color3.fromRGB(200, 50, 255), FogEnd = 500, OutdoorAmbient = Color3.fromRGB(150, 0, 200), ClockTime = 20, Brightness = 1 },
            CC = { TintColor = Color3.fromRGB(255, 100, 255), Saturation = 0.5 },
        },
        ["Midnight (Pitch Black)"] = {
            Lighting = { FogColor = Color3.fromRGB(0, 0, 0), FogEnd = 100, OutdoorAmbient = Color3.fromRGB(0, 0, 0), Brightness = 0, ClockTime = 0 },
            CC = { TintColor = Color3.fromRGB(50, 50, 50), Saturation = -0.8 },
        },

        ["DBD (Misty Night)"] = {
            Lighting = {
                FogColor = Color3.fromRGB(70, 82, 100), FogStart = 5, FogEnd = 190,
                OutdoorAmbient = Color3.fromRGB(80, 92, 112), Ambient = Color3.fromRGB(62, 72, 90),
                Brightness = 0.95, ClockTime = 3.5, ExposureCompensation = 0.05,
                ColorShift_Top = Color3.fromRGB(70, 95, 140), ColorShift_Bottom = Color3.fromRGB(25, 32, 46),
                EnvironmentDiffuseScale = 0.5, EnvironmentSpecularScale = 0.3, GlobalShadows = true,
            },
            Atmosphere = { Density = 0.66, Offset = 0.2, Color = Color3.fromRGB(100, 114, 135), Decay = Color3.fromRGB(50, 60, 80), Haze = 6.5, Glare = 0 },
            CC = { TintColor = Color3.fromRGB(215, 225, 240), Saturation = -0.2, Brightness = 0.03 },
            Bloom = { Intensity = 0.3, Size = 24, Threshold = 1.1 },
            DOF = { FarIntensity = 0.2, FocusDistance = 55, InFocusRadius = 45, NearIntensity = 0 },
            Particle = { Texture = SMOKE, AnchorSize = Vector3.new(260, 1, 260), CameraOffset = Vector3.new(0, 9, -6), Color = ColorSequence.new(Color3.fromRGB(170, 185, 205)), Size = NumberSequence.new(20), Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.25, 0.74), NumberSequenceKeypoint.new(0.75, 0.78), NumberSequenceKeypoint.new(1, 1) }), Rate = 60, Speed = NumberRange.new(2, 5), Lifetime = NumberRange.new(10, 14), EmissionDirection = Enum.NormalId.Front, Acceleration = Vector3.new(3, 0, 1), SpreadAngle = Vector2.new(180, 180), RotSpeed = NumberRange.new(-8, 8), LightEmission = 0 },
            Extra = {
                { Texture = SPARK, Color = ColorSequence.new(Color3.fromRGB(190, 205, 225)), Size = NumberSequence.new(0.2), Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.2, 0.5), NumberSequenceKeypoint.new(0.8, 0.6), NumberSequenceKeypoint.new(1, 1) }), Rate = 28, Speed = NumberRange.new(1, 3), Lifetime = NumberRange.new(6, 10), EmissionDirection = Enum.NormalId.Front, Acceleration = Vector3.new(1.5, 0.6, 1), SpreadAngle = Vector2.new(180, 180), LightEmission = 0.4 },
            },
        },
    }
    local ORDER = {
        "Default", "Christmas (Snow)", "Heavy Rain (Storm)", "Autumn (Musim Gugur)", "Cherry Blossom (Sakura)",
        "Sunset (Golden Hour)", "Blood Moon (Spooky)", "Toxic Wasteland", "Vaporwave (Synthwave)",
        "Midnight (Pitch Black)", "DBD (Misty Night)",
    }

    local function addEmitter(anchor, name, props)
        local pe = Instance.new("ParticleEmitter")
        pe.Name = name
        pe.Enabled = true
        pe.EmissionDirection = Enum.NormalId.Bottom
        pe.LockedToPart = false
        pe.ZOffset = 2
        pe.LightEmission = 0.25
        pe.SpreadAngle = Vector2.new(10, 10)
        pcall(function() pe.Shape = Enum.ParticleEmitterShape.Box end)
        pcall(function() pe.ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume end)
        for k, v in pairs(props) do
            if k ~= "AnchorSize" and k ~= "CameraOffset" then pcall(function() pe[k] = v end) end
        end
        pe.Parent = anchor
        return pe
    end

    local function clearWeather()
        for _, nm in ipairs({ "NexxWeatherCC", "NexxWeatherAtmosphere", "NexxWeatherBloom", "NexxWeatherDOF" }) do
            local o = Lighting:FindFirstChild(nm)
            if o then o:Destroy() end
        end
        local a = genv.NexxWeatherAnchor
        if a and a.Parent then a:Destroy() end
        genv.NexxWeatherAnchor = nil
    end

    local function applyWeather(themeName)
        clearWeather()
        local theme = PRESETS[themeName] or PRESETS["Default"]
        if theme.Atmosphere then
            local atm = Instance.new("Atmosphere")
            atm.Name = "NexxWeatherAtmosphere"
            for k, v in pairs(theme.Atmosphere) do pcall(function() atm[k] = v end) end
            atm.Parent = Lighting
        end
        if theme.CC then
            local cc = Instance.new("ColorCorrectionEffect")
            cc.Name = "NexxWeatherCC"
            for k, v in pairs(theme.CC) do pcall(function() cc[k] = v end) end
            cc.Parent = Lighting
        end
        if theme.Bloom then
            local bl = Instance.new("BloomEffect")
            bl.Name = "NexxWeatherBloom"
            for k, v in pairs(theme.Bloom) do pcall(function() bl[k] = v end) end
            bl.Parent = Lighting
        end
        if theme.DOF then
            local df = Instance.new("DepthOfFieldEffect")
            df.Name = "NexxWeatherDOF"
            for k, v in pairs(theme.DOF) do pcall(function() df[k] = v end) end
            df.Parent = Lighting
        end
        if theme.Lighting then
            for k, v in pairs(ORIGINAL) do pcall(function() Lighting[k] = v end) end
            for k, v in pairs(theme.Lighting) do pcall(function() Lighting[k] = v end) end
        else
            for k, v in pairs(ORIGINAL) do pcall(function() Lighting[k] = v end) end
        end
        if theme.Particle then
            local P = theme.Particle
            local anchor = Instance.new("Part")
            anchor.Name = "NexxWeatherAnchor"
            anchor.Transparency = 1
            anchor.CanCollide = false
            anchor.CanQuery = false
            anchor.CanTouch = false
            anchor.Anchored = true
            anchor.Size = P.AnchorSize or Vector3.new(120, 1, 120)
            anchor:SetAttribute("OffX", P.CameraOffset and P.CameraOffset.X or 0)
            anchor:SetAttribute("OffY", P.CameraOffset and P.CameraOffset.Y or 30)
            anchor:SetAttribute("OffZ", P.CameraOffset and P.CameraOffset.Z or 0)
            addEmitter(anchor, "NexxWeatherEmitter", P)
            if theme.Extra then
                for i, ex in ipairs(theme.Extra) do addEmitter(anchor, "NexxExtra" .. i, ex) end
            end
            if themeName == "Heavy Rain (Storm)" then
                addEmitter(anchor, "NexxRainNear", { Texture = SPARK, Color = ColorSequence.new(Color3.fromRGB(230, 240, 255)), Transparency = NumberSequence.new(0), Size = NumberSequence.new(1.65), Squash = NumberSequence.new(20), Rate = 1800, Speed = NumberRange.new(70, 95), Lifetime = NumberRange.new(0.75, 1.05), Acceleration = Vector3.new(-24, -90, 0), SpreadAngle = Vector2.new(2, 2), ZOffset = 6, LightEmission = 1 })
                addEmitter(anchor, "NexxRainSheet", { Texture = SMOKE, Color = ColorSequence.new(Color3.fromRGB(170, 195, 225)), Transparency = NumberSequence.new(0.45), Size = NumberSequence.new(3.2), Squash = NumberSequence.new(7), Rate = 650, Speed = NumberRange.new(45, 65), Lifetime = NumberRange.new(1.0, 1.5), Acceleration = Vector3.new(-14, -55, 0), SpreadAngle = Vector2.new(8, 8), ZOffset = 3, LightEmission = 0.35 })
            elseif themeName == "Autumn (Musim Gugur)" then
                addEmitter(anchor, "NexxBigLeaves", { Texture = SPARK, Color = ColorSequence.new({ ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 205, 55)), ColorSequenceKeypoint.new(0.35, Color3.fromRGB(230, 95, 25)), ColorSequenceKeypoint.new(0.7, Color3.fromRGB(165, 65, 20)), ColorSequenceKeypoint.new(1, Color3.fromRGB(110, 40, 8)) }), Transparency = NumberSequence.new(0), Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 2.4), NumberSequenceKeypoint.new(0.5, 3.1), NumberSequenceKeypoint.new(1, 1.8) }), Squash = NumberSequence.new(4.5), Rate = 150, Speed = NumberRange.new(5, 10), Lifetime = NumberRange.new(8, 12), Rotation = NumberRange.new(0, 360), RotSpeed = NumberRange.new(-280, 280), Acceleration = Vector3.new(24, -5, 10), SpreadAngle = Vector2.new(45, 45), ZOffset = 5, LightEmission = 0.65 })
            end
            anchor.Parent = workspace
            genv.NexxWeatherAnchor = anchor
        end
    end

    setConn("Nexx_WeatherAnchor", RunService.RenderStepped:Connect(function()
        local anchor = genv.NexxWeatherAnchor
        local cam = workspace.CurrentCamera
        if not anchor or not anchor.Parent or not cam then return end
        local off = Vector3.new(anchor:GetAttribute("OffX") or 0, anchor:GetAttribute("OffY") or 30, anchor:GetAttribute("OffZ") or 0)
        anchor.CFrame = CFrame.new(cam.CFrame.Position + cam.CFrame.RightVector * off.X + Vector3.new(0, off.Y, 0) + cam.CFrame.LookVector * math.abs(off.Z))
    end))

    local function startNexxSkyChanger()
        -- Sky Changer module integrated and styled for NexXhub.
        local Players = game:GetService("Players")
        local HttpService = game:GetService("HttpService")
        local UserInputService = game:GetService("UserInputService")
        local RunService = game:GetService("RunService")
        local Lighting = game:GetService("Lighting")
        local CoreGui = game:GetService("CoreGui")
        
        local player = Players.LocalPlayer
        local playerGui = player:WaitForChild("PlayerGui")
        
        local GlobalConnections = {}
        
        local C_BG = Color3.fromRGB(14, 8, 9)
        local C_BG_LIGHT = Color3.fromRGB(17, 12, 28)
        local C_BG_ITEM = Color3.fromRGB(20, 16, 32)
        local C_NEON_CYAN = Color3.fromRGB(90, 145, 255)
        local C_TEXT = Color3.fromRGB(240, 240, 240)
        local C_STROKE = Color3.fromRGB(105, 65, 155)
        
        local guiName = "SkyChangerUI"
        if getgenv().RemoveSkyChanger then 
            pcall(getgenv().RemoveSkyChanger) 
        end
        
        -- Menggunakan CoreGui jika tersedia (lebih aman dari respawn/reset), jika tidak fallback ke PlayerGui
        local targetGuiParent = pcall(function() return CoreGui.Name end) and CoreGui or playerGui
        
        local studioGui = Instance.new("ScreenGui")
        studioGui.Name = guiName
        studioGui.ResetOnSpawn = false -- Memastikan GUI tidak hilang saat karakter mati/respawn
        studioGui.Parent = targetGuiParent
        
        local preMinSize = UDim2.new(0, 260, 0, 280) 
        local minSize = UDim2.new(0, 150, 0, 32) 
        
        local mainFrame = Instance.new("Frame", studioGui)
        mainFrame.Size = preMinSize
        mainFrame.AnchorPoint = Vector2.new(0.5, 0) 
        mainFrame.Position = UDim2.new(0.5, 0, 0.2, 0)
        mainFrame.BackgroundColor3 = Color3.new(1, 1, 1) 
        mainFrame.BorderSizePixel = 0
        mainFrame.ClipsDescendants = true
        
        local mainGradient = Instance.new("UIGradient", mainFrame)
        mainGradient.Color = ColorSequence.new{
            ColorSequenceKeypoint.new(0, C_BG),
            ColorSequenceKeypoint.new(1, Color3.fromRGB(25, 25, 30))
        }
        mainGradient.Rotation = 90
        
        local mainCorner = Instance.new("UICorner", mainFrame)
        mainCorner.CornerRadius = UDim.new(0, 8)
        
        local mainStroke = Instance.new("UIStroke", mainFrame)
        mainStroke.Color = C_STROKE
        mainStroke.Thickness = 1.2
        mainStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
        
        local header = Instance.new("Frame", mainFrame)
        header.Size = UDim2.new(1, 0, 0, 32)
        header.BackgroundTransparency = 1 
        header.BorderSizePixel = 0
        
        local title = Instance.new("TextLabel", header)
        title.Size = UDim2.new(1, -30, 1, 0)
        title.Position = UDim2.new(0, 15, 0, 0)
        title.BackgroundTransparency = 1
        title.Text = "NexXhub Sky Changer"
        title.TextColor3 = C_TEXT
        title.Font = Enum.Font.GothamBold
        title.TextSize = 12
        title.TextXAlignment = Enum.TextXAlignment.Center
        
        local minimizeBtn = Instance.new("TextButton", header)
        minimizeBtn.Size = UDim2.new(0, 32, 0, 32)
        minimizeBtn.Position = UDim2.new(1, -32, 0, 0)
        minimizeBtn.BackgroundTransparency = 1
        minimizeBtn.Text = "▬"
        minimizeBtn.TextColor3 = C_TEXT
        minimizeBtn.Font = Enum.Font.GothamBold
        minimizeBtn.TextSize = 14
        
        local searchFrame = Instance.new("Frame", mainFrame)
        local gridArea = Instance.new("ScrollingFrame", mainFrame)
        local loadingLabel = Instance.new("TextLabel", mainFrame)
        local ResizeHandle = Instance.new("TextButton", mainFrame)
        
        local isMinimized = false
        minimizeBtn.MouseButton1Click:Connect(function()
            isMinimized = not isMinimized
            if isMinimized then
                mainFrame.Size = minSize
                mainCorner.CornerRadius = UDim.new(1, 0) 
                searchFrame.Visible = false
                gridArea.Visible = false
                ResizeHandle.Visible = false
            else
                mainFrame.Size = preMinSize
                mainCorner.CornerRadius = UDim.new(0, 8)
                searchFrame.Visible = true
                gridArea.Visible = true
                ResizeHandle.Visible = true
            end
        end)
        
        local dragging, dragInput, dragStart, startPos
        header.InputBegan:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                dragging = true
                dragStart = input.Position
                startPos = mainFrame.Position
            end
        end)
        
        table.insert(GlobalConnections, UserInputService.InputChanged:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
                dragInput = input
            end
        end))
        
        table.insert(GlobalConnections, RunService.RenderStepped:Connect(function()
            if dragging and dragInput then
                local delta = dragInput.Position - dragStart
                mainFrame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
            end
        end))
        
        table.insert(GlobalConnections, UserInputService.InputEnded:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                dragging = false
            end
        end))
        
        ResizeHandle.Size = UDim2.new(0, 16, 0, 16)
        ResizeHandle.Position = UDim2.new(1, -16, 1, -16)
        ResizeHandle.BackgroundTransparency = 1
        ResizeHandle.Text = "↘"
        ResizeHandle.TextColor3 = Color3.fromRGB(120, 120, 120)
        ResizeHandle.Font = Enum.Font.GothamBold
        ResizeHandle.TextSize = 12
        ResizeHandle.ZIndex = 20
        
        local resizing = false
        local resizeStartPos, startSize
        ResizeHandle.InputBegan:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                resizing = true
                resizeStartPos = input.Position
                startSize = mainFrame.AbsoluteSize
            end
        end)
        
        table.insert(GlobalConnections, UserInputService.InputChanged:Connect(function(input)
            if resizing and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
                if not isMinimized then
                    local delta = input.Position - resizeStartPos
                    local newWidth = math.clamp(startSize.X + (delta.X * 2), 220, 450)
                    local newHeight = math.clamp(startSize.Y + delta.Y, 250, 550)
                    
                    mainFrame.Size = UDim2.new(0, newWidth, 0, newHeight)
                    preMinSize = mainFrame.Size 
                end
            end
        end))
        
        table.insert(GlobalConnections, UserInputService.InputEnded:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                resizing = false
            end
        end))
        
        searchFrame.Size = UDim2.new(1, -20, 0, 30)
        searchFrame.Position = UDim2.new(0, 10, 0, 40)
        searchFrame.BackgroundColor3 = C_BG_LIGHT
        Instance.new("UICorner", searchFrame).CornerRadius = UDim.new(0, 6)
        
        local searchStroke = Instance.new("UIStroke", searchFrame)
        searchStroke.Color = Color3.fromRGB(70, 70, 80)
        searchStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
        
        local searchBox = Instance.new("TextBox", searchFrame)
        searchBox.Size = UDim2.new(1, -40, 1, 0)
        searchBox.Position = UDim2.new(0, 10, 0, 0)
        searchBox.BackgroundTransparency = 1
        searchBox.TextColor3 = C_TEXT
        searchBox.PlaceholderText = "Search sky..."
        searchBox.PlaceholderColor3 = Color3.fromRGB(150, 150, 160)
        searchBox.Text = "sky"
        searchBox.TextSize = 11
        searchBox.Font = Enum.Font.GothamMedium
        searchBox.TextXAlignment = Enum.TextXAlignment.Left
        searchBox.ClearTextOnFocus = false
        
        local searchBtn = Instance.new("TextButton", searchFrame)
        searchBtn.Size = UDim2.new(0, 30, 1, 0)
        searchBtn.Position = UDim2.new(1, -30, 0, 0)
        searchBtn.BackgroundTransparency = 1
        searchBtn.Text = "🔍"
        searchBtn.TextColor3 = C_NEON_CYAN
        
        loadingLabel.Size = UDim2.new(1, 0, 0, 20)
        loadingLabel.Position = UDim2.new(0, 0, 0, 75)
        loadingLabel.BackgroundTransparency = 1
        loadingLabel.Text = "Searching..."
        loadingLabel.TextColor3 = C_NEON_CYAN
        loadingLabel.Font = Enum.Font.Gotham
        loadingLabel.TextSize = 10
        loadingLabel.Visible = false
        
        task.spawn(function()
            while studioGui.Parent do
                if loadingLabel.Visible then
                    loadingLabel.TextTransparency = 0.3; task.wait(0.4)
                    loadingLabel.TextTransparency = 0.8; task.wait(0.4)
                else
                    task.wait(0.2)
                end
            end
        end)
        
        gridArea.Size = UDim2.new(1, -16, 1, -85)
        gridArea.Position = UDim2.new(0, 8, 0, 80)
        gridArea.BackgroundTransparency = 1
        gridArea.ScrollBarThickness = 2
        gridArea.ScrollBarImageColor3 = Color3.fromRGB(120, 120, 130)
        gridArea.CanvasSize = UDim2.new(0, 0, 0, 0)
        
        local gridLayout = Instance.new("UIGridLayout", gridArea)
        gridLayout.CellSize = UDim2.new(0, 56, 0, 70)
        gridLayout.CellPadding = UDim2.new(0, 5, 0, 5)
        
        local function getAssetInfo(assetId)
            local success, response = pcall(function()
                if type(request) == "function" then
                    return request({Url = "https://economy.roblox.com/v2/assets/" .. assetId .. "/details", Method = "GET"}).Body
                else
                    return game:HttpGet("https://economy.roblox.com/v2/assets/" .. assetId .. "/details")
                end
            end)
            if success and response then
                local data = HttpService:JSONDecode(response)
                if data and data.Name then
                    return {id = assetId, name = data.Name, icon = assetId}
                end
            end
            return nil
        end
        
        local function shuffleTable(t)
            for i = #t, 2, -1 do
                local j = math.random(i)
                t[i], t[j] = t[j], t[i]
            end
        end
        
        local function fetchModels(keyword)
            local url = "https://apis.roblox.com/toolbox-service/v1/marketplace/10?limit=30&keyword=" .. HttpService:UrlEncode(keyword)
            local success, response = pcall(function()
                if type(request) == "function" then
                    return request({Url = url, Method = "GET"}).Body
                else
                    return game:HttpGet(url)
                end
            end)
            
            if success and response then
                local decoded = HttpService:JSONDecode(response)
                if decoded and decoded.data then
                    local allItems = {}
                    for _, item in ipairs(decoded.data) do
                        if item.id then table.insert(allItems, item) end
                    end
                    
                    shuffleTable(allItems)
                    
                    -- Fetch asset details in parallel (was sequential, which froze the
                    -- game for a moment right after enabling Sky Changer).
                    local res = {}
                    local candidates = math.min(#allItems, 20)
                    local results, pending = {}, candidates
                    for i = 1, candidates do
                        task.spawn(function()
                            local okInfo, info = pcall(getAssetInfo, allItems[i].id)
                            results[i] = okInfo and info or false
                            pending = pending - 1
                        end)
                    end
                    local t0 = os.clock()
                    while pending > 0 and os.clock() - t0 < 8 do task.wait(0.05) end
                    for i = 1, candidates do
                        if #res >= 10 then break end
                        if results[i] then table.insert(res, results[i]) end
                    end
                    return res
                end
            end
            return nil
        end
        
        local function displayGrid(items)
            for _, v in ipairs(gridArea:GetChildren()) do if v:IsA("TextButton") then v:Destroy() end end
            if not items then return end
            
            for _, item in ipairs(items) do
                local btn = Instance.new("TextButton", gridArea)
                btn.BackgroundColor3 = C_BG_ITEM; btn.Text = ""
                Instance.new("UICorner", btn).CornerRadius = UDim.new(0, 5)
                
                local btnStroke = Instance.new("UIStroke", btn)
                btnStroke.Color = Color3.fromRGB(80, 80, 90)
                btnStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
                
                local thumb = Instance.new("ImageLabel", btn)
                thumb.Size = UDim2.new(1, -6, 0, 45); thumb.Position = UDim2.new(0, 3, 0, 3)
                thumb.Image = "rbxthumb://type=Asset&id=" .. item.id .. "&w=150&h=150"
                thumb.BackgroundTransparency = 1
                Instance.new("UICorner", thumb).CornerRadius = UDim.new(0, 4)
        
                local txt = Instance.new("TextLabel", btn)
                txt.Size = UDim2.new(1, -4, 0, 18); txt.Position = UDim2.new(0, 2, 1, -20)
                txt.Text = item.name; txt.TextColor3 = C_TEXT; txt.TextSize = 8
                txt.Font = Enum.Font.GothamMedium
                txt.BackgroundTransparency = 1; txt.TextWrapped = true
        
                btn.MouseButton1Click:Connect(function()
                    pcall(function()
                        local btnTextCache = txt.Text
                        txt.Text = "..."
                        txt.TextColor3 = C_NEON_CYAN
                        
                        task.spawn(function()
                            local success, result = pcall(function()
                                return game:GetObjects("rbxassetid://" .. item.id)
                            end)
                            
                            if success and result and #result > 0 then
                                local downloadedAsset = result[1]
                                
                                -- FUNGSI BARU: Menghapus Sky dari Lighting & workspace.Map
                                local function clearOldSkies()
                                    -- 1. Hapus Sky bawaan yang ada di Lighting
                                    for _, child in pairs(Lighting:GetChildren()) do
                                        if child:IsA("Sky") then child:Destroy() end
                                    end
                                    
                                    -- 2. Hapus semua Sky yang ada di dalam Map (seperti di gambar 14124.jpg)
                                    local mapFolder = workspace:FindFirstChild("Map")
                                    if mapFolder then
                                        for _, desc in pairs(mapFolder:GetDescendants()) do
                                            if desc:IsA("Sky") then
                                                desc:Destroy()
                                            end
                                        end
                                    end
                                end
                                
                                if downloadedAsset:IsA("Sky") then
                                    clearOldSkies()
                                    downloadedAsset.Parent = Lighting
                                else
                                    local skyObject = downloadedAsset:FindFirstChildOfClass("Sky", true)
                                    if skyObject then
                                        clearOldSkies()
                                        skyObject.Parent = Lighting
                                    end
                                end
                            end
                            
                            txt.Text = btnTextCache
                            txt.TextColor3 = C_TEXT
                        end)
                    end)
                end)
            end
            gridArea.CanvasSize = UDim2.new(0, 0, 0, gridLayout.AbsoluteContentSize.Y + 10)
        end
        
        local function doSearch()
            local query = searchBox.Text
            if query == "" then return end
            
            loadingLabel.Visible = true
            gridArea.Visible = false
            
            task.spawn(function()
                local res = fetchModels(query)
                displayGrid(res)
                
                loadingLabel.Visible = false
                gridArea.Visible = true
            end)
        end
        
        searchBtn.MouseButton1Click:Connect(doSearch)
        searchBox.FocusLost:Connect(function(enterPressed)
            if enterPressed then doSearch() end
        end)
        
        -- Start the first search a moment after the UI appears so the toggle click stays smooth.
        task.delay(0.4, function()
            if studioGui.Parent then doSearch() end
        end)
        
        getgenv().RemoveSkyChanger = function()
            for _, connection in pairs(GlobalConnections) do
                if connection.Disconnect then
                    connection:Disconnect()
                end
            end
            GlobalConnections = {}
            
            if studioGui then
                studioGui:Destroy()
            end
            
            getgenv().RemoveSkyChanger = nil
        end
    end

    local selected = "Default"
    local WeatherSection = CreateSection(VisualTab, "WEATHER & SKY", false)
    NexXhubState.CreateDropdown(WeatherSection, "Theme", ORDER, "Default", function(v)
        selected = v
        applyWeather(v)
    end)

    local DbdSection = CreateSection(VisualTab, "DBD SKY", false)
    CreateToggle(DbdSection, "DBD Sky Effect", false, function(v)
        if v then
            applyWeather("DBD (Misty Night)")
        else
            applyWeather(selected == "DBD (Misty Night)" and "Default" or selected)
        end
    end)
    local NexxSkyChangerEnabled = false
    CreateToggle(DbdSection, "Sky Changer", false, function(v)
        NexxSkyChangerEnabled = v == true
        if NexxSkyChangerEnabled then
            local ok, err = pcall(startNexxSkyChanger)
            if not ok then
                NexxSkyChangerEnabled = false
                if getgenv().RemoveSkyChanger then pcall(getgenv().RemoveSkyChanger) end
                logQuiet("[NexXhub] NexXhub Sky Changer error: " .. tostring(err))
            end
        elseif getgenv().RemoveSkyChanger then
            pcall(getgenv().RemoveSkyChanger)
        end
    end)
end, function(e) logQuiet("[NexXhub] weather error: " .. tostring(e)) end)

xpcall(function()
    local emoteGui, emoteTrack, emoteSound
    local emoteInputConn, emoteRemovingConn
    local emoteEnabled = false

    local function stopEmote()
        if emoteTrack then
            pcall(function() emoteTrack:Stop(0.1) end)
            pcall(function() emoteTrack:Destroy() end)
            emoteTrack = nil
        end
        if emoteSound then
            pcall(function() emoteSound:Stop() end)
            pcall(function() emoteSound:Destroy() end)
            emoteSound = nil
        end
    end

    local function buildEmoteWheel()
        if emoteGui and emoteGui.Parent then return end

        local guiName = "NexXhubEmoteWheel"
        local oldGui = CoreGui:FindFirstChild(guiName)
        if oldGui then oldGui:Destroy() end

        emoteGui = Instance.new("ScreenGui")
        emoteGui.Name = guiName
        emoteGui.ResetOnSpawn = false
        emoteGui.IgnoreGuiInset = true
        emoteGui.DisplayOrder = 90
        emoteGui.Parent = CoreGui

        local wheelFrame = Instance.new("Frame")
        wheelFrame.Name = "WheelFrame"
        wheelFrame.Size = UDim2.fromOffset(300, 300)
        wheelFrame.Position = UDim2.fromScale(0.5, 0.5)
        wheelFrame.AnchorPoint = Vector2.new(0.5, 0.5)
        wheelFrame.BackgroundTransparency = 1
        wheelFrame.Visible = false
        wheelFrame.Parent = emoteGui
        Instance.new("UIAspectRatioConstraint", wheelFrame).AspectRatio = 1

        local outerRing = Instance.new("Frame")
        outerRing.Name = "OuterRing"
        outerRing.Size = UDim2.fromScale(1, 1)
        outerRing.BackgroundColor3 = Color3.fromRGB(8, 12, 22)
        outerRing.BackgroundTransparency = 0.12
        outerRing.BorderSizePixel = 0
        outerRing.ZIndex = 1
        outerRing.Parent = wheelFrame
        Instance.new("UICorner", outerRing).CornerRadius = UDim.new(1, 0)

        local wheelArtwork = Instance.new("ImageLabel")
        wheelArtwork.Name = "NexXhubMenuArtwork"
        wheelArtwork.Size = UDim2.fromScale(1, 1)
        wheelArtwork.Position = UDim2.fromScale(0, 0)
        wheelArtwork.BackgroundTransparency = 1
        wheelArtwork.BorderSizePixel = 0
        wheelArtwork.Image = ""
        wheelArtwork.ImageTransparency = 0.18
        wheelArtwork.ImageColor3 = Color3.fromRGB(225, 238, 255)
        wheelArtwork.ScaleType = Enum.ScaleType.Crop
        wheelArtwork.ZIndex = 2
        wheelArtwork.Parent = outerRing
        Instance.new("UICorner", wheelArtwork).CornerRadius = UDim.new(1, 0)

        local wheelShade = Instance.new("Frame")
        wheelShade.Name = "ArtworkReadabilityShade"
        wheelShade.Size = UDim2.fromScale(1, 1)
        wheelShade.BackgroundColor3 = Color3.fromRGB(3, 7, 16)
        wheelShade.BackgroundTransparency = 0.48
        wheelShade.BorderSizePixel = 0
        wheelShade.ZIndex = 2
        wheelShade.Parent = outerRing
        Instance.new("UICorner", wheelShade).CornerRadius = UDim.new(1, 0)

        local outerStroke = Instance.new("UIStroke", outerRing)
        outerStroke.Color = Color3.fromRGB(100, 100, 120)
        outerStroke.Thickness = 1.5
        outerStroke.Transparency = 0.4

        for i = 1, 8 do
            local lineContainer = Instance.new("Frame")
            lineContainer.Size = UDim2.fromScale(1, 1)
            lineContainer.BackgroundTransparency = 1
            lineContainer.Rotation = (i - 1) * 45 + 22.5
            lineContainer.ZIndex = 3
            lineContainer.Parent = wheelFrame
            local line = Instance.new("Frame")
            line.Size = UDim2.new(0, 1.5, 0.29, 0)
            line.Position = UDim2.new(0.5, 0, 0, 0)
            line.AnchorPoint = Vector2.new(0.5, 0)
            line.BackgroundColor3 = Color3.fromRGB(120, 120, 140)
            line.BackgroundTransparency = 0.6
            line.BorderSizePixel = 0
            line.Parent = lineContainer
        end

        local centerHole = Instance.new("Frame")
        centerHole.Name = "CenterHole"
        centerHole.Size = UDim2.fromScale(0.42, 0.42)
        centerHole.Position = UDim2.fromScale(0.5, 0.5)
        centerHole.AnchorPoint = Vector2.new(0.5, 0.5)
        centerHole.BackgroundColor3 = Color3.fromRGB(15, 15, 20)
        centerHole.BackgroundTransparency = 0.15
        centerHole.BorderSizePixel = 0
        centerHole.ZIndex = 4
        centerHole.Parent = wheelFrame
        Instance.new("UICorner", centerHole).CornerRadius = UDim.new(1, 0)
        local centerStroke = Instance.new("UIStroke", centerHole)
        centerStroke.Color = Color3.fromRGB(100, 100, 120)
        centerStroke.Thickness = 1.5
        centerStroke.Transparency = 0.4

        local pageText = Instance.new("TextLabel")
        pageText.Size = UDim2.new(1, 0, 0.3, 0)
        pageText.Position = UDim2.new(0, 0, 0.2, 0)
        pageText.BackgroundTransparency = 1
        pageText.Text = "1 / 1"
        pageText.TextColor3 = Color3.fromRGB(230, 230, 240)
        pageText.Font = Enum.Font.GothamBold
        pageText.TextSize = 12
        pageText.ZIndex = 5
        pageText.Parent = centerHole

        local function makePageButton(name, text, x)
            local btn = Instance.new("TextButton")
            btn.Name = name
            btn.Size = UDim2.fromOffset(26, 22)
            btn.Position = UDim2.new(x, 0, 0.65, 0)
            btn.AnchorPoint = Vector2.new(0.5, 0.5)
            btn.BackgroundColor3 = Color3.fromRGB(35, 35, 45)
            btn.Text = text
            btn.TextColor3 = Color3.fromRGB(255, 255, 255)
            btn.Font = Enum.Font.GothamBold
            btn.TextSize = 12
            btn.ZIndex = 5
            btn.Parent = centerHole
            Instance.new("UICorner", btn).CornerRadius = UDim.new(0, 6)
            return btn
        end
        local prevBtn = makePageButton("PreviousPage", "<", 0.25)
        local nextBtn = makePageButton("NextPage", ">", 0.75)

        local wheelContainer = Instance.new("Frame")
        wheelContainer.Name = "WheelContainer"
        wheelContainer.Size = UDim2.fromScale(1, 1)
        wheelContainer.BackgroundTransparency = 1
        wheelContainer.ZIndex = 4
        wheelContainer.Parent = wheelFrame

        local emoteList, currentPage, currentDisplayedEmotes = {}, 1, {}
        local itemsPerPage = 8

        local function playEmote(animId, soundId)
            stopEmote()
            local char = LocalPlayer.Character
            local hum = char and char:FindFirstChildOfClass("Humanoid")
            if not hum then return end
            local animator = hum:FindFirstChildOfClass("Animator") or hum:WaitForChild("Animator", 2)
            if not animator then return end
            local animDigits = tostring(animId or ""):match("%d+")
            if not animDigits then return end
            local anim = Instance.new("Animation")
            anim.AnimationId = "rbxassetid://" .. animDigits
            local ok, track = pcall(function() return animator:LoadAnimation(anim) end)
            if not ok or not track then anim:Destroy(); return end
            track.Looped = true
            track.Priority = Enum.AnimationPriority.Action
            track:Play()
            emoteTrack = track
            anim:Destroy()

            local soundDigits = tostring(soundId or ""):match("%d+")
            local root = char:FindFirstChild("HumanoidRootPart")
            if soundDigits and root then
                local sound = Instance.new("Sound")
                sound.SoundId = "rbxassetid://" .. soundDigits
                sound.Looped = true
                sound.Parent = root
                sound:Play()
                emoteSound = sound
            end
        end

        local function toggleWheel()
            wheelFrame.Visible = not wheelFrame.Visible
            if wheelFrame.Visible then stopEmote() end
        end

        local function renderPage(page)
            for _, child in ipairs(wheelContainer:GetChildren()) do
                if child.Name == "EmoteSlice" then child:Destroy() end
            end
            table.clear(currentDisplayedEmotes)
            local totalItems = #emoteList
            if totalItems == 0 then
                pageText.Text = "NO EMOTES"
                return
            end
            local totalPages = math.max(1, math.ceil(totalItems / itemsPerPage))
            currentPage = math.clamp(page, 1, totalPages)
            pageText.Text = currentPage .. " / " .. totalPages
            local startIndex = (currentPage - 1) * itemsPerPage + 1
            local endIndex = math.min(currentPage * itemsPerPage, totalItems)
            for i = 1, endIndex - startIndex + 1 do
                local emoteData = emoteList[startIndex + i - 1]
                currentDisplayedEmotes[i] = emoteData
                local angle = math.rad((i * 45) - 135)
                local posX = 0.5 + math.cos(angle) * 0.35
                local posY = 0.5 + math.sin(angle) * 0.35
                local btn = Instance.new("TextButton")
                btn.Name = "EmoteSlice"
                btn.Size = UDim2.fromScale(0.28, 0.28)
                btn.Position = UDim2.fromScale(posX, posY)
                btn.AnchorPoint = Vector2.new(0.5, 0.5)
                btn.BackgroundColor3 = Color3.fromRGB(25, 25, 32)
                btn.BackgroundTransparency = 1
                btn.ZIndex = 5
                btn.Text = tostring(emoteData.name or "Emote") .. "\n" .. tostring(i)
                btn.TextColor3 = Color3.fromRGB(240, 240, 250)
                btn.Font = Enum.Font.GothamMedium
                btn.TextSize = 10
                btn.TextWrapped = true
                btn.AutoButtonColor = false
                btn.Parent = wheelContainer
                btn.Activated:Connect(function()
                    playEmote(emoteData.id, emoteData.song)
                    wheelFrame.Visible = false
                end)
            end
        end

        prevBtn.Activated:Connect(function() renderPage(currentPage - 1) end)
        nextBtn.Activated:Connect(function() renderPage(currentPage + 1) end)

        local numberKeys = {
            [Enum.KeyCode.One] = 1, [Enum.KeyCode.KeypadOne] = 1,
            [Enum.KeyCode.Two] = 2, [Enum.KeyCode.KeypadTwo] = 2,
            [Enum.KeyCode.Three] = 3, [Enum.KeyCode.KeypadThree] = 3,
            [Enum.KeyCode.Four] = 4, [Enum.KeyCode.KeypadFour] = 4,
            [Enum.KeyCode.Five] = 5, [Enum.KeyCode.KeypadFive] = 5,
            [Enum.KeyCode.Six] = 6, [Enum.KeyCode.KeypadSix] = 6,
            [Enum.KeyCode.Seven] = 7, [Enum.KeyCode.KeypadSeven] = 7,
            [Enum.KeyCode.Eight] = 8, [Enum.KeyCode.KeypadEight] = 8,
        }
        emoteInputConn = UserInputService.InputBegan:Connect(function(input, gameProcessed)
            if gameProcessed or not emoteEnabled then return end
            if input.KeyCode == Enum.KeyCode.G then
                toggleWheel()
                return
            end
            if wheelFrame.Visible then
                if input.KeyCode == Enum.KeyCode.M then renderPage(currentPage + 1); return end
                if input.KeyCode == Enum.KeyCode.N then renderPage(currentPage - 1); return end
                local slot = numberKeys[input.KeyCode]
                local selected = slot and currentDisplayedEmotes[slot]
                if selected then
                    playEmote(selected.id, selected.song)
                    wheelFrame.Visible = false
                end
            end
        end)

        local floatingHolder = Instance.new("Frame")
        floatingHolder.Name = "EmoteWheelFloatingButton"
        floatingHolder.AnchorPoint = Vector2.new(1, 0)
        floatingHolder.Position = UDim2.new(0.94, 0, 0.009, 0)
        floatingHolder.Size = UDim2.new(0, 52, 0, 52)
        floatingHolder.BackgroundTransparency = 1
        floatingHolder.Parent = emoteGui
        -- Compact NexXhub-style launcher: text replaces the old emote image.
        -- The holder and button dimensions stay unchanged.
        local floatingButton = Instance.new("TextButton")
        floatingButton.Name = "Emote"
        floatingButton.AnchorPoint = Vector2.new(0.5, 0.5)
        floatingButton.Position = UDim2.fromScale(0.5, 0.5)
        floatingButton.Size = UDim2.fromScale(0.72, 0.72)
        floatingButton.BackgroundColor3 = Color3.fromRGB(8, 12, 22)
        floatingButton.BackgroundTransparency = 0
        floatingButton.Text = ""
        floatingButton.TextColor3 = Color3.fromRGB(255, 255, 255)
        floatingButton.Font = Enum.Font.GothamBold
        floatingButton.TextScaled = true
        floatingButton.TextWrapped = false
        floatingButton.AutoButtonColor = false
        floatingButton.Parent = floatingHolder
        Instance.new("UIAspectRatioConstraint", floatingButton).AspectRatio = 1
        Instance.new("UICorner", floatingButton).CornerRadius = UDim.new(1, 0)

        local wheelButtonArtwork = Instance.new("ImageLabel")
        wheelButtonArtwork.Name = "NexXhubMenuButtonArtwork"
        wheelButtonArtwork.Size = UDim2.fromScale(1, 1)
        wheelButtonArtwork.BackgroundTransparency = 1
        wheelButtonArtwork.Image = ""
        wheelButtonArtwork.ImageTransparency = 0.12
        wheelButtonArtwork.ScaleType = Enum.ScaleType.Crop
        wheelButtonArtwork.ZIndex = floatingButton.ZIndex + 1
        wheelButtonArtwork.Parent = floatingButton
        Instance.new("UICorner", wheelButtonArtwork).CornerRadius = UDim.new(1, 0)

        local wheelButtonShade = Instance.new("Frame")
        wheelButtonShade.Name = "ArtworkShade"
        wheelButtonShade.Size = UDim2.fromScale(1, 1)
        wheelButtonShade.BackgroundColor3 = Color3.fromRGB(3, 7, 16)
        wheelButtonShade.BackgroundTransparency = 1
        wheelButtonShade.BorderSizePixel = 0
        wheelButtonShade.ZIndex = floatingButton.ZIndex + 2
        wheelButtonShade.Parent = floatingButton
        Instance.new("UICorner", wheelButtonShade).CornerRadius = UDim.new(1, 0)

        local wheelButtonText = Instance.new("TextLabel")
        wheelButtonText.Name = "EmoteLabel"
        wheelButtonText.Size = UDim2.fromScale(1, 1)
        wheelButtonText.BackgroundTransparency = 1
        wheelButtonText.Text = "EMOT"
        wheelButtonText.TextColor3 = Color3.fromRGB(255, 255, 255)
        wheelButtonText.Font = Enum.Font.GothamBold
        wheelButtonText.TextScaled = true
        wheelButtonText.ZIndex = floatingButton.ZIndex + 3
        wheelButtonText.Parent = floatingButton
        local wheelButtonTextLimit = Instance.new("UITextSizeConstraint")
        wheelButtonTextLimit.MinTextSize = 9
        wheelButtonTextLimit.MaxTextSize = 14
        wheelButtonTextLimit.Parent = wheelButtonText

        local textLimit = Instance.new("UITextSizeConstraint")
        textLimit.MinTextSize = 9
        textLimit.MaxTextSize = 14
        textLimit.Parent = floatingButton

        -- Purple-to-blue button fill; no image or external background.
        local btnGradient = Instance.new("UIGradient")
        btnGradient.Color = ColorSequence.new({
            ColorSequenceKeypoint.new(0, Color3.fromRGB(145, 35, 255)),
            ColorSequenceKeypoint.new(0.5, Color3.fromRGB(70, 55, 245)),
            ColorSequenceKeypoint.new(1, Color3.fromRGB(25, 145, 255)),
        })
        btnGradient.Rotation = 25
        btnGradient.Parent = floatingButton

        -- White rounded outline with a subtle white/lilac/blue gradient.
        local btnStroke = Instance.new("UIStroke")
        btnStroke.Color = Color3.fromRGB(255, 255, 255)
        btnStroke.Thickness = 1.6
        btnStroke.Transparency = 0
        btnStroke.Parent = floatingButton

        local strokeGradient = Instance.new("UIGradient")
        strokeGradient.Color = ColorSequence.new({
            ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 255, 255)),
            ColorSequenceKeypoint.new(0.5, Color3.fromRGB(235, 232, 255)),
            ColorSequenceKeypoint.new(1, Color3.fromRGB(220, 245, 255)),
        })
        strokeGradient.Rotation = 25
        strokeGradient.Parent = btnStroke

        floatingButton.Activated:Connect(toggleWheel)

        emoteRemovingConn = LocalPlayer.CharacterRemoving:Connect(stopEmote)

        task.spawn(function()
            local ok, result = pcall(function()
                return game:HttpGet("https://pastebin.com/raw/DVUbsm3x")
            end)
            if not ok or not emoteEnabled or not emoteGui or not emoteGui.Parent then return end
            local decodedOk, data = pcall(function() return HttpService:JSONDecode(result) end)
            if not decodedOk or type(data) ~= "table" then
                pageText.Text = "LOAD FAILED"
                return
            end
            for _, item in pairs(data) do
                local validId = item.id and tostring(item.id) ~= "" and tostring(item.id) ~= "0"
                local nameLower = string.lower(tostring(item.name or ""))
                local excluded = string.find(nameLower, "emotold") or string.find(nameLower, "modelold")
                if validId and not excluded then table.insert(emoteList, item) end
            end
            table.sort(emoteList, function(a, b)
                return string.lower(tostring(a.name or "")) < string.lower(tostring(b.name or ""))
            end)
            renderPage(1)
        end)
    end

    local EmoteSection = CreateSection("Main", "EMOTE WHEEL", false)
    CreateToggle(EmoteSection, "Emote Wheel", true, function(enabled)
        emoteEnabled = enabled
        if enabled then
            buildEmoteWheel()
        else
            stopEmote()
            if emoteInputConn then emoteInputConn:Disconnect(); emoteInputConn = nil end
            if emoteRemovingConn then emoteRemovingConn:Disconnect(); emoteRemovingConn = nil end
            if emoteGui then emoteGui:Destroy(); emoteGui = nil end
        end
    end)
    -- Default ON: callback ga otomatis jalan dari defaultState, jadi nyalain manual
    task.defer(function()
        pcall(function()
            local reg = ToggleRegistry and ToggleRegistry["emote_wheel"]
            if reg then reg.setState(true, true) end
        end)
    end)
end, function(e) logQuiet("[NexXhub] emote wheel error: " .. tostring(e)) end)

xpcall(function()
    local SK = { Conns = {} }

    local function clear()
        for _, c in ipairs(SK.Conns) do pcall(function() c:Disconnect() end) end
        SK.Conns = {}
    end

    local function apply(loadMode)
        clear()
        local cam = workspace.CurrentCamera

        pcall(function()
            local remotes = ReplicatedStorage:FindFirstChild("Remotes")
            if not remotes then return end
            local function killConns(ev)
                if ev and ev:IsA("RemoteEvent") and getconnections then
                    for _, c in ipairs(getconnections(ev.OnClientEvent)) do
                        pcall(function() c:Disable() end)
                        pcall(function() c:Disconnect() end)
                    end
                end
            end
            local g = remotes:FindFirstChild("Game")
            if g then
                for _, n in ipairs({ "cutscene", "cutsceneEnd", "cutsceneEnd2", "endscreencutscene", "cutsceneEndwithownchar", "shake" }) do
                    killConns(g:FindFirstChild(n))
                end
            end
            local k = remotes:FindFirstChild("Killers")
            if k then killConns(k:FindFirstChild("Startmori")) end
            if loadMode then killConns(remotes:FindFirstChild("Darkness2")) end
        end)

        local camBusy = false
        local function fixCam()
            if cam and cam.CameraType == Enum.CameraType.Scriptable then
                camBusy = true
                cam.CameraType = Enum.CameraType.Custom
                camBusy = false
            end
        end
        if cam then
            fixCam()
            table.insert(SK.Conns, cam:GetPropertyChangedSignal("CameraType"):Connect(function()
                if not camBusy then fixCam() end
            end))
        end
        table.insert(SK.Conns, workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
            cam = workspace.CurrentCamera
            fixCam()
        end))

        local attrBusy = false
        for _, attr in ipairs({ "isspectating", "killerend" }) do
            table.insert(SK.Conns, LocalPlayer:GetAttributeChangedSignal(attr):Connect(function()
                if attrBusy then return end
                if LocalPlayer:GetAttribute(attr) then
                    attrBusy = true
                    LocalPlayer:SetAttribute(attr, false)
                    attrBusy = false
                end
            end))
        end

        local function stripWorld()
            local map = workspace:FindFirstChild("Map")
            local es = map and map:FindFirstChild("endscreen")
            if es then pcall(function() es.Parent = nil end) end
            local bs = workspace:FindFirstChild("BackgroundSounds")
            if bs then pcall(function() bs:Destroy() end) end
        end
        stripWorld()
        table.insert(SK.Conns, workspace.DescendantAdded:Connect(function(d)
            if d.Name == "endscreen" and d.Parent and d.Parent.Name == "Map" then
                task.wait(0.01)
                pcall(function() d.Parent = nil end)
            elseif d.Name == "BackgroundSounds" then
                pcall(function() d:Destroy() end)
            end
        end))

        local function processGui(g)
            if not g or not g.Parent then return end
            pcall(function()
                if loadMode and g.Name == "Darkness" and g:IsA("ScreenGui") then g.Enabled = false end
                for _, d in ipairs(g:GetDescendants()) do
                    if d:IsA("VideoFrame") then
                        d:Destroy()
                    elseif d:IsA("Frame") and (d.Name == "Frame2" or d.Name == "blackout") then
                        d.BackgroundTransparency = 1
                        if loadMode then
                            d.Visible = false
                            d:GetPropertyChangedSignal("BackgroundTransparency"):Connect(function()
                                if d.BackgroundTransparency < 1 then d.BackgroundTransparency = 1 end
                            end)
                            d:GetPropertyChangedSignal("Visible"):Connect(function()
                                if d.Visible then d.Visible = false end
                            end)
                        end
                    elseif d:IsA("ParticleEmitter") or d:IsA("Beam") or d:IsA("Trail") then
                        d.Enabled = false
                    end
                end
            end)
        end
        local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui") or LocalPlayer:WaitForChild("PlayerGui")
        local function isTarget(n) return n == "Darkness" or n == "EndScreen" or n == "Cutscene" or n == "Results" end
        for _, g in ipairs(pg:GetChildren()) do
            if isTarget(g.Name) then processGui(g) end
        end
        table.insert(SK.Conns, pg.ChildAdded:Connect(function(g)
            if isTarget(g.Name) then
                task.wait(0.05)
                processGui(g)
            end
        end))
    end

    local SkipSection = CreateSection(VisualTab, "SKIP CUTSCENE", false)
    CreateToggle(SkipSection, "Skip End Screen", false, function(v)
        if v then
            local other = ToggleRegistry["skip_loading_&_end_screen"]
            if other and other.getState() then other.setState(false, true) end
            apply(false)
        else
            clear()
        end
    end)
    CreateToggle(SkipSection, "Skip Loading & End Screen", false, function(v)
        if v then
            local other = ToggleRegistry["skip_end_screen"]
            if other and other.getState() then other.setState(false, true) end
            apply(true)
        else
            clear()
        end
    end)
end, function(e) logQuiet("[NexXhub] skip cutscene error: " .. tostring(e)) end)

xpcall(function()
    -- NEXXHUB FAKE AVATAR — includes 15 avatar presets.
    local FakeAvatarSection = CreateSection(VisualTab, "FAKE AVATAR", false)
    local FakeAvatarEnabled = false
    local SelectedFakeAva = LocalPlayer.UserId
    local UsernameInput = ""
    local FakeAvatarPresets = {
        "Self Avatar", "xn1vyu", "nurblomst2013", "kino_yk", "nvratee",
        "Sakaryle", "Grouchy1400", "Kill_xsu", "Jahxure", "IIIlIIllIlIIIlII",
        "LordTherion", "xKami3D", "116vv", "444jamesss", "kiicaine",
        "fluvvvvy", "laikaa116", "d4vourz", "penyihirkoji", "itzSannz",
        "cinhsi", "ausenndipity", "GatoVeZ77", "y0urchocoo", "REZZ_MODEO",
        "Rev_Z6p", "4Dliii", "EDENinabobo", "farrooy", "judann_7",
        "ottawa4321", "kazeewww", "erxzha", "lakotree_Doang", "ybvarrr",
        "ba1mmms", "Anett_oooo",
    }
    local FakeAvatarUserIdCache = { ["Self Avatar"] = LocalPlayer.UserId }
    local function GetFakeAvatarUserId(name)
        if name == "Self Avatar" then return LocalPlayer.UserId end
        local cached = FakeAvatarUserIdCache[name]
        if cached then return cached end
        local userId = Players:GetUserIdFromNameAsync(name)
        FakeAvatarUserIdCache[name] = userId
        return userId
    end

    local function LoadAppearanceIntoChar(appearance, character, head)
        local items = appearance:GetChildren()
        local function applyMesh(obj)
            if obj:IsA("CharacterMesh") or obj:IsA("BodyColors") or obj:IsA("Shirt") or obj:IsA("Pants") then
                local existing = character:FindFirstChild(obj.Name)
                if existing and existing.ClassName == obj.ClassName then existing:Destroy() end
                obj:Clone().Parent = character
            end
        end
        for _, item in pairs(items) do
            if item:IsA("Folder") or item:IsA("Model") then
                for _, subItem in pairs(item:GetChildren()) do applyMesh(subItem) end
            else
                applyMesh(item)
            end
        end
        for _, item in pairs(items) do
            if item:IsA("SpecialMesh") and head then
                local targetMesh = head:FindFirstChildOfClass("SpecialMesh") or Instance.new("SpecialMesh", head)
                targetMesh.MeshType = Enum.MeshType.FileMesh
                targetMesh.MeshId = item.MeshId
                targetMesh.TextureId = item.TextureId
            elseif item:IsA("Decal") and item.Name == "face" and head then
                if head:FindFirstChild("face") then head.face:Destroy() end
                item:Clone().Parent = head
            end
        end
        for _, item in pairs(items) do
            if item:IsA("Accessory") then
                local clone = item:Clone()
                local handle = clone:FindFirstChild("Handle")
                if handle then
                    local att = handle:FindFirstChildOfClass("Attachment")
                    if att then
                        local targetAtt = character:FindFirstChild(att.Name, true)
                        if targetAtt then
                            local weld = Instance.new("Weld")
                            weld.Part0 = handle
                            weld.Part1 = targetAtt.Parent
                            weld.C0 = att.CFrame
                            weld.C1 = targetAtt.CFrame
                            weld.Parent = handle
                        end
                    end
                    handle.CanCollide = false
                    handle.Massless = true
                    clone.Parent = character
                else
                    clone:Destroy()
                end
            end
        end
    end

    local function ApplyFakeAvatar()
        local character = LocalPlayer.Character
        if not character or not SelectedFakeAva then return end
        local humanoid = character:FindFirstChildOfClass("Humanoid")
        if not humanoid then return end
        local requestedUserId = SelectedFakeAva
        task.spawn(function()
            local success, appearance = pcall(function()
                return Players:GetCharacterAppearanceAsync(requestedUserId)
            end)
            if not success or not appearance then
                ShowToast("Fake Avatar", "Gagal load data avatar!")
                return
            end
            if LocalPlayer.Character ~= character then return end
            for _, obj in pairs(character:GetChildren()) do
                if obj:IsA("Accessory") or obj:IsA("Shirt") or obj:IsA("Pants")
                    or obj:IsA("BodyColors") or obj:IsA("CharacterMesh") or obj:IsA("ShirtGraphic") then
                    obj:Destroy()
                end
            end
            local head = character:FindFirstChild("Head")
            if head then
                for _, hObj in pairs(head:GetChildren()) do
                    if hObj:IsA("SpecialMesh") or hObj:IsA("Decal") then hObj:Destroy() end
                end
                local mesh = Instance.new("SpecialMesh", head)
                mesh.MeshType = Enum.MeshType.Head
                mesh.Scale = Vector3.new(1, 1, 1)
            end
            local scaleDefaults = { BodyDepthScale = 1, BodyHeightScale = 1, BodyWidthScale = 1, HeadScale = 1, BodyTypeScale = 0, BodyProportionScale = 0 }
            for scaleName, value in pairs(scaleDefaults) do
                local scale = humanoid:FindFirstChild(scaleName)
                if scale then scale.Value = value end
            end
            task.wait(0.1)
            LoadAppearanceIntoChar(appearance, character, head)
            pcall(function()
                local info = Players:GetCharacterAppearanceInfoAsync(requestedUserId)
                if head and info and info.assets then
                    for _, asset in pairs(info.assets) do
                        if asset.assetType and asset.assetType.name == "Face" then
                            if head:FindFirstChild("face") then head.face:Destroy() end
                            local face = Instance.new("Decal", head)
                            face.Name = "face"
                            face.Texture = "rbxassetid://" .. tostring(asset.id)
                            break
                        end
                    end
                end
            end)
            ShowToast("Fake Avatar", "Preset berhasil diterapkan")
        end)
    end

    local function resolveFakeAvatarName(name)
        if name == "Self Avatar" then
            SelectedFakeAva = LocalPlayer.UserId
            if FakeAvatarEnabled then ApplyFakeAvatar() end
            return
        end
        task.spawn(function()
            local ok, userId = pcall(function() return GetFakeAvatarUserId(name) end)
            if not ok or not userId then
                ShowToast("Fake Avatar", "Username tidak ditemukan: " .. tostring(name))
                return
            end
            SelectedFakeAva = userId
            if FakeAvatarEnabled then ApplyFakeAvatar() end
        end)
    end

    NexXhubState.CreateDropdown(FakeAvatarSection, "Fake Avatar Preset", FakeAvatarPresets, "Self Avatar", function(option)
        local name = type(option) == "table" and option[1] or option
        if name then resolveFakeAvatarName(name) end
    end, function(name)
        return GetFakeAvatarUserId(name)
    end)
    CreateToggle(FakeAvatarSection, "Enable Fake Avatar", false, function(state)
        FakeAvatarEnabled = state
        if state then ApplyFakeAvatar() end
    end)
    CreateTextBox(FakeAvatarSection, "Fake Avatar Via Username", "username (tanpa @)", function(value)
        UsernameInput = tostring(value or ""):gsub("^@", "")
    end)
    CreateButton(FakeAvatarSection, "Apply From Username", function()
        if UsernameInput == "" then
            ShowToast("Fake Avatar", "Masukkan username dulu!")
            return
        end
        task.spawn(function()
            local ok, userId = pcall(function() return GetFakeAvatarUserId(UsernameInput) end)
            if not ok or not userId then
                ShowToast("Fake Avatar", "Username tidak ditemukan: " .. UsernameInput)
                return
            end
            SelectedFakeAva = userId
            FakeAvatarEnabled = true
            ApplyFakeAvatar()
            ShowToast("Fake Avatar", "Applied: @" .. UsernameInput)
        end)
    end, true)
    LocalPlayer.CharacterAdded:Connect(function()
        if FakeAvatarEnabled then task.wait(1); ApplyFakeAvatar() end
    end)



--====================================================--
-- NEXXHUB FAKE AKSESORIS 8BIT SYSTEM (11 ITEMS)
-- NexXhub accessory system; toggle labels only, no descriptions.
--====================================================--
xpcall(function()
    local Aks = {
        List = {
            {"8 Bit Royal Crown", 10159600649},
            {"Verdant Crown", 13241836994},
            {"Extra Domino Top Hat", 17266399676},
            {"Frozen Horns", 74891470},
            {"Poisoned Horns", 1744060292},
            {"Fiery Horns of the Netherworld", 215718515},
            {"Valkyrie Helm", 1365767},
            {"8-Bit HP Bar", 10159610478},
            {"8-Bit Tabby Cat", 10159617728},
            {"8-Bit Roblox Coin", 10159622004},
            {"Spring Fairy", 150381051},
        },
        Active = {},
        Enabled = {},
    }

    local function findAttachment(character, name)
        for _, d in ipairs(character:GetDescendants()) do
            if d:IsA("Attachment") and d.Name == name then
                local part = d.Parent
                if part and part:IsA("BasePart") and part.Parent == character then
                    return d
                end
            end
        end
    end

    local function attachAccessory(character, accessory)
        local head = character:FindFirstChild("Head")
        local handle = accessory:FindFirstChild("Handle") or accessory:FindFirstChild("Handle", true)
        if not handle or not head then return end
        for _, joint in ipairs(handle:GetChildren()) do
            if joint:IsA("Weld") or joint:IsA("WeldConstraint") or joint:IsA("Motor6D") then
                if joint.Part1 and joint.Part1.Parent == character then return end
                joint:Destroy()
            end
        end
        local attachment = handle:FindFirstChildOfClass("Attachment")
        local target = attachment and findAttachment(character, attachment.Name)
        local base = head
        if target then
            base = target.Parent
            handle.CFrame = target.WorldCFrame * attachment.CFrame:Inverse()
        else
            handle.CFrame = head.CFrame * CFrame.new(0, 0.7, 0)
        end
        local weld = Instance.new("Weld")
        weld.Name = "AccessoryWeld_NexXhub"
        weld.Part0 = handle
        weld.Part1 = base
        weld.C0 = CFrame.new()
        weld.C1 = base.CFrame:ToObjectSpace(handle.CFrame)
        weld.Parent = handle
    end

    local function removeAccessory(id)
        local active = Aks.Active[id]
        if active then
            for _, object in ipairs(active) do
                pcall(function() object:Destroy() end)
            end
        end
        Aks.Active[id] = nil
        local character = LocalPlayer.Character
        if character then
            for _, d in ipairs(character:GetDescendants()) do
                if d:GetAttribute("NexXhub_Accessory") == id then
                    pcall(function() d:Destroy() end)
                end
            end
        end
    end

    local function loadAccessory(id)
        local ok, object = pcall(function()
            return game:GetObjects("rbxassetid://" .. tostring(id))[1]
        end)
        if ok then return object end
        return nil
    end

    local function applyAccessory(id)
        removeAccessory(id)
        local character = LocalPlayer.Character
        if not character then return false end
        local humanoid = character:FindFirstChildOfClass("Humanoid")
        if not humanoid then return false end
        local object = loadAccessory(id)
        if not object then return false end
        local accessories = {}
        if object:IsA("Accoutrement") then table.insert(accessories, object) end
        for _, d in ipairs(object:GetDescendants()) do
            if d:IsA("Accoutrement") then table.insert(accessories, d) end
        end
        if #accessories == 0 then
            if not object:FindFirstChild("Handle", true) then
                pcall(function() object:Destroy() end)
                return false
            end
            table.insert(accessories, object)
        end
        local applied = {}
        for _, accessory in ipairs(accessories) do
            local handle = accessory:FindFirstChild("Handle") or accessory:FindFirstChild("Handle", true)
            if handle then
                handle.Anchored = false
                handle.CanCollide = false
                handle.Massless = true
                accessory:SetAttribute("NexXhub_Accessory", id)
                handle:SetAttribute("NexXhub_Accessory", id)
                if accessory:IsA("Accoutrement") then
                    pcall(function() humanoid:AddAccessory(accessory) end)
                else
                    accessory.Parent = character
                end
                table.insert(applied, accessory)
            end
        end
        if #applied == 0 then
            pcall(function() object:Destroy() end)
            return false
        end
        task.wait(0.3)
        for _, accessory in ipairs(applied) do
            if accessory.Parent ~= character then accessory.Parent = character end
            attachAccessory(character, accessory)
        end
        Aks.Active[id] = applied
        return true
    end

    local function setAccessory(id, enabled)
        Aks.Enabled[id] = enabled and true or false
        if enabled then
            return applyAccessory(id)
        end
        removeAccessory(id)
        return true
    end


    local accessorySection = CreateSection(VisualTab, "Fake Aksesoris 8Bit", false)
    for _, item in ipairs(Aks.List) do
        local itemName, itemId = item[1], item[2]
        CreateToggle(accessorySection, itemName, false, function(enabled)
            setAccessory(itemId, enabled)
            ShowToast("Aksesoris", itemName .. (enabled and " ON" or " OFF"))
        end)
    end

    LocalPlayer.CharacterAdded:Connect(function()
        task.wait(1.5)
        for _, item in ipairs(Aks.List) do
            local id = item[2]
            if Aks.Enabled[id] then
                task.spawn(function() applyAccessory(id) end)
                task.wait(0.35)
            end
        end
    end)
end, function(e)
    logQuiet("[NexXhub] Fake Aksesoris 8Bit error: " .. tostring(e))
end)


end, function(e) logQuiet("[NexXhub] avatar copy error: " .. tostring(e)) end)


local VisualCamera = CreateSection(VisualTab, "FIELD OF VIEW", false)


-- Custom FOV and Lock FOV are independent toggles; Lock FOV takes priority.
local cameraFovState = {
    CustomEnabled = false,
    CustomValue = 70,
    LockEnabled = false,
    LockValue = 80,
    OriginalByCamera = setmetatable({}, { __mode = "k" }),
}

CreateToggle(VisualCamera, "Custom FOV", false, function(enabled)
    cameraFovState.CustomEnabled = enabled and true or false
end)
CreateSlider(VisualCamera, "FOV", 40, 120, 70, " deg", function(v)
    cameraFovState.CustomValue = math.clamp(tonumber(v) or 70, 40, 120)
end)

CreateToggle(VisualCamera, "Lock FOV", false, function(enabled)
    cameraFovState.LockEnabled = enabled and true or false
end)
CreateSlider(VisualCamera, "Lock FOV Value", 40, 120, 80, " deg", function(v)
    cameraFovState.LockValue = math.clamp(tonumber(v) or 80, 40, 120)
end)

-- Re-apply camera settings each frame because some games overwrite them.
pcall(function() RunService:UnbindFromRenderStep("Nexx_CameraControls") end)
RunService:BindToRenderStep("Nexx_CameraControls", Enum.RenderPriority.Last.Value + 2, function()
    local cam = workspace.CurrentCamera
    if not cam then return end

    local targetFov
    if cameraFovState.LockEnabled then
        targetFov = cameraFovState.LockValue
    elseif cameraFovState.CustomEnabled then
        targetFov = cameraFovState.CustomValue
    end

    if targetFov then
        if cameraFovState.OriginalByCamera[cam] == nil then
            cameraFovState.OriginalByCamera[cam] = cam.FieldOfView
        end
        if math.abs(cam.FieldOfView - targetFov) > 0.05 then
            cam.FieldOfView = targetFov
        end
    elseif next(cameraFovState.OriginalByCamera) ~= nil then
        for savedCamera, originalFov in pairs(cameraFovState.OriginalByCamera) do
            if savedCamera then
                pcall(function() savedCamera.FieldOfView = originalFov end)
            end
            cameraFovState.OriginalByCamera[savedCamera] = nil
        end
    end
end)

-- Crosshair overlay with compact controls, styled to match NexXhub.
xpcall(function()
    local Crosshair = { Enabled = false, Style = "Dot", Size = 8, Thickness = 2, OffsetX = 0, OffsetY = 0, Color = Color3.fromRGB(255, 255, 255), Gui = nil, Parts = {} }
    local function clearCrosshair()
        if Crosshair.Gui then pcall(function() Crosshair.Gui:Destroy() end) end
        Crosshair.Gui = nil
        Crosshair.Parts = {}
    end
    local function makeCrosshair()
        clearCrosshair()
        if not Crosshair.Enabled then return end
        local gui = Instance.new("ScreenGui")
        gui.Name = "NexxCrosshairUI"
        gui.IgnoreGuiInset = true
        gui.ResetOnSpawn = false
        gui.DisplayOrder = 999
        gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
        gui.Parent = CoreGui
        Crosshair.Gui = gui
        local function frame(size, position)
            local f = Instance.new("Frame")
            f.BorderSizePixel = 0
            f.BackgroundColor3 = Crosshair.Color
            f.AnchorPoint = Vector2.new(0.5, 0.5)
            f.Size = size
            f.Position = position
            f.ZIndex = 999
            f.Parent = gui
            table.insert(Crosshair.Parts, f)
            return f
        end
        local center = UDim2.new(0.5, Crosshair.OffsetX, 0.5, Crosshair.OffsetY)
        if Crosshair.Style == "Plus" then
            frame(UDim2.fromOffset(Crosshair.Size * 2, Crosshair.Thickness), center)
            frame(UDim2.fromOffset(Crosshair.Thickness, Crosshair.Size * 2), center)
        elseif Crosshair.Style == "Circle" then
            local f = frame(UDim2.fromOffset(Crosshair.Size * 2, Crosshair.Size * 2), center)
            f.BackgroundTransparency = 1
            local stroke = Instance.new("UIStroke")
            stroke.Color = Crosshair.Color
            stroke.Thickness = Crosshair.Thickness
            stroke.Parent = f
            local corner = Instance.new("UICorner")
            corner.CornerRadius = UDim.new(1, 0)
            corner.Parent = f
        else
            local f = frame(UDim2.fromOffset(Crosshair.Size, Crosshair.Size), center)
            local corner = Instance.new("UICorner")
            corner.CornerRadius = UDim.new(1, 0)
            corner.Parent = f
        end
    end
    local function refreshCrosshair()
        if not Crosshair.Enabled then clearCrosshair(); return end
        makeCrosshair()
    end
    local CrosshairSection = CreateSection(VisualTab, "CROSSHAIR", false)
    CreateToggle(CrosshairSection, "Enable Crosshair", false, function(v)
        Crosshair.Enabled = v
        refreshCrosshair()
    end)
    NexXhubState.CreateDropdown(CrosshairSection, "Crosshair Style", {"Dot", "Plus", "Circle"}, "Dot", function(v)
        Crosshair.Style = v
        refreshCrosshair()
    end)
    CreateSlider(CrosshairSection, "Crosshair Size", 2, 30, 8, " px", function(v)
        Crosshair.Size = tonumber(v) or 8
        refreshCrosshair()
    end)
    CreateSlider(CrosshairSection, "Crosshair Thickness", 1, 8, 2, " px", function(v)
        Crosshair.Thickness = tonumber(v) or 2
        refreshCrosshair()
    end)
    CreateSlider(CrosshairSection, "Crosshair Offset X", -300, 300, 0, " px", function(v)
        Crosshair.OffsetX = tonumber(v) or 0
        refreshCrosshair()
    end)
    CreateSlider(CrosshairSection, "Crosshair Offset Y", -300, 300, 0, " px", function(v)
        Crosshair.OffsetY = tonumber(v) or 0
        refreshCrosshair()
    end)
    CreateColorPicker(CrosshairSection, "Crosshair Color", Crosshair.Color, function(c)
        Crosshair.Color = c
        refreshCrosshair()
    end)
    setConn("Nexx_CrosshairCleanup", LocalPlayer.CharacterAdded:Connect(function()
        task.delay(0.5, function() if Crosshair.Enabled then refreshCrosshair() end end)
    end))
end, function(e) logQuiet("[NexXhub] crosshair error: " .. tostring(e)) end)


-- ============================================================
-- NEXXHUB KILLER INTEGRATION - STAGE 1: AUTO ATTACK + INFINITE LUNGE
-- Native NexXhub controls for the Killer backend.
-- ============================================================
do
    local KillerCombatState = getgenv().NexXhub_KillerCombat or {}
    getgenv().NexXhub_KillerCombat = KillerCombatState
    KillerCombatState.AutoAttack = KillerCombatState.AutoAttack == true
    KillerCombatState.AttackRange = math.clamp(tonumber(KillerCombatState.AttackRange) or 12, 5, 30)
    KillerCombatState.AttackCooldown = math.clamp(tonumber(KillerCombatState.AttackCooldown) or 0.15, 0.05, 1)
    KillerCombatState.InfiniteLunge = KillerCombatState.InfiniteLunge == true

    local lastAutoAttack = 0
    local lungeOriginal = nil
    local lungeCharacter = nil

    local function isNexXhubKiller()
        return LocalPlayer and LocalPlayer.Team and string.lower(LocalPlayer.Team.Name) == "killer"
    end

    local function restoreLunge()
        if lungeCharacter and lungeCharacter.Parent and lungeOriginal ~= nil then
            pcall(function() lungeCharacter:SetAttribute("lungeboost", lungeOriginal) end)
        end
        lungeOriginal = nil
        lungeCharacter = nil
    end

    local function updateInfiniteLunge()
        local character = LocalPlayer.Character
        if not character then restoreLunge(); return end
        if not isNexXhubKiller() or not KillerCombatState.InfiniteLunge then
            restoreLunge()
            return
        end
        if lungeCharacter ~= character then
            restoreLunge()
            lungeCharacter = character
            lungeOriginal = character:GetAttribute("lungeboost")
            if lungeOriginal == nil then lungeOriginal = 1 end
        end
        if character:GetAttribute("lungeboost") ~= 999999 then
            pcall(function() character:SetAttribute("lungeboost", 999999) end)
        end
    end

    local function runAutoAttack()
        if not KillerCombatState.AutoAttack or not isNexXhubKiller() then return end
        local now = os.clock()
        if now - lastAutoAttack < KillerCombatState.AttackCooldown then return end
        local character = LocalPlayer.Character
        local root = character and character:FindFirstChild("HumanoidRootPart")
        if not root then return end
        local closest, shortest = nil, KillerCombatState.AttackRange
        for _, player in ipairs(Players:GetPlayers()) do
            if player ~= LocalPlayer and player.Team and string.find(string.lower(player.Team.Name), "survivor", 1, true) and player.Character then
                local humanoid = player.Character:FindFirstChildOfClass("Humanoid")
                local targetRoot = player.Character:FindFirstChild("HumanoidRootPart")
                if humanoid and targetRoot and humanoid.Health > 35 then
                    local distance = (targetRoot.Position - root.Position).Magnitude
                    if distance <= shortest then shortest, closest = distance, player end
                end
            end
        end
        if not closest then return end
        local remotes = ReplicatedStorage:FindFirstChild("Remotes")
        local attacks = remotes and remotes:FindFirstChild("Attacks")
        local basicAttack = attacks and attacks:FindFirstChild("BasicAttack")
        if basicAttack and basicAttack:IsA("RemoteEvent") then
            lastAutoAttack = now
            pcall(function() basicAttack:FireServer(false) end)
        end
    end

    local combatSection = CreateSection(KillerTab, "KILLER COMBAT", false)
    local killerAttackSection = CreateSection(KillerTab, "KILLER ATTACK", false)
    CreateToggle(combatSection, "Enable Auto Attack", KillerCombatState.AutoAttack, function(value)
        KillerCombatState.AutoAttack = value == true
        if value then NexXhub_Notify("Auto Attack", "Enabled", 2) end
    end)
    CreateSlider(combatSection, "Attack Range", 5, 30, KillerCombatState.AttackRange, " studs", function(value)
        KillerCombatState.AttackRange = math.clamp(tonumber(value) or 12, 5, 30)
    end, 0)
    CreateSlider(combatSection, "Attack Cooldown", 0.05, 1, KillerCombatState.AttackCooldown, "s", function(value)
        KillerCombatState.AttackCooldown = math.clamp(tonumber(value) or 0.15, 0.05, 1)
    end, 2)
    CreateToggle(killerAttackSection, "Infinite Lunge (Basic Attack)", KillerCombatState.InfiniteLunge, function(value)
        KillerCombatState.InfiniteLunge = value == true
        if not value then restoreLunge() end
    end)


    -- Aim Lock Attack (BARU): tahan M2 / tombol serang -> kunci survivor TERDEKAT (berdasarkan jarak).
    -- Tanpa FOV dan tanpa visibility check: tetap lock walau survivor ketutup tembok.
    local AimLockState = getgenv().NexXhub_AimLockV2 or {}
    getgenv().NexXhub_AimLockV2 = AimLockState
    AimLockState.Enabled = AimLockState.Enabled == true
    AimLockState.Holding = false
    AimLockState.Strength = tonumber(AimLockState.Strength) or 1
    AimLockState.PredictStrength = tonumber(AimLockState.PredictStrength) or 0.12
    AimLockState.AimPart = AimLockState.AimPart or "HumanoidRootPart"
    AimLockState.LockDistance = tonumber(AimLockState.LockDistance) or 25
    AimLockState.RunId = (AimLockState.RunId or 0) + 1
    local aimRunId = AimLockState.RunId

    -- Matikan sisa aimlock versi lama kalau script pernah dijalankan sebelumnya.
    pcall(function()
        local old = getgenv().NexXhub_AimLockAttack
        if old then old.Enabled = false; old.Holding = false end
        local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
        local oldFov = pg and pg:FindFirstChild("NexXhub_AimLock_FOV")
        if oldFov then oldFov:Destroy() end
    end)

    local CurrentAimAttackButton
    local AimAttackPaths = {
        "Slasher-mob.Controls.attack",
        "Masked-mob.Controls.attack",
        "Killer-mob.Controls.attack",
    }

    local function GetAimAttackButton()
        for _, path in ipairs(AimAttackPaths) do
            local current = LocalPlayer:FindFirstChild("PlayerGui")
            for segment in string.gmatch(path, "[^%.]+") do
                current = current and current:FindFirstChild(segment)
            end
            if current and current:IsA("GuiObject") then return current end
        end
        return nil
    end

    -- Survivor terdekat (jarak dari karakter kita) dalam Max Lock Distance. Tidak cek tembok.
    local function GetNearestAimTarget()
        local camera = workspace.CurrentCamera
        if not camera then return nil end
        local myChar = LocalPlayer.Character
        local myRoot = myChar and myChar:FindFirstChild("HumanoidRootPart")
        local origin = myRoot and myRoot.Position or camera.CFrame.Position
        local closest, shortest = nil, AimLockState.LockDistance
        for _, player in ipairs(Players:GetPlayers()) do
            if player ~= LocalPlayer and player.Team
                and string.find(string.lower(player.Team.Name), "survivor", 1, true)
                and player.Character then
                local char = player.Character
                local humanoid = char:FindFirstChildOfClass("Humanoid")
                local root = char:FindFirstChild("HumanoidRootPart")
                local part = char:FindFirstChild(AimLockState.AimPart) or root
                if part and root and humanoid and humanoid.Health > 0 then
                    local distance = (root.Position - origin).Magnitude
                    if distance <= shortest then
                        shortest, closest = distance, part
                    end
                end
            end
        end
        return closest
    end

    setConn("NexXhub_AimLock_Render", RunService.RenderStepped:Connect(function()
        if not AimLockState.Enabled or not AimLockState.Holding then return end
        local ok, err = pcall(function()
            local camera = workspace.CurrentCamera
            if not camera then return end
            local target = GetNearestAimTarget()
            if not target then return end
            local targetPosition = target.Position + target.AssemblyLinearVelocity * AimLockState.PredictStrength
            local desired = CFrame.new(camera.CFrame.Position, targetPosition)
            camera.CFrame = camera.CFrame:Lerp(desired, math.clamp(AimLockState.Strength, 0.1, 1))
        end)
        if not ok then logQuiet("[NexXhub AimLock] " .. tostring(err)) end
    end))

    setConn("NexXhub_AimLock_InputBegan", UserInputService.InputBegan:Connect(function(input, gameProcessed)
        if gameProcessed then return end
        if input.UserInputType == Enum.UserInputType.MouseButton2 and AimLockState.Enabled then
            AimLockState.Holding = true
        end
    end))
    setConn("NexXhub_AimLock_InputEnded", UserInputService.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton2 then
            AimLockState.Holding = false
        end
    end))

    -- Dukungan tombol serang di HP (touch).
    task.spawn(function()
        while AimLockState.RunId == aimRunId do
            task.wait(1)
            local button = GetAimAttackButton()
            if button and button ~= CurrentAimAttackButton then
                CurrentAimAttackButton = button
                setConn("NexXhub_AimLock_TouchBegan", button.InputBegan:Connect(function(input)
                    if input.UserInputType == Enum.UserInputType.Touch and AimLockState.Enabled then
                        AimLockState.Holding = true
                    end
                end))
                setConn("NexXhub_AimLock_TouchEnded", button.InputEnded:Connect(function(input)
                    if input.UserInputType == Enum.UserInputType.Touch then
                        AimLockState.Holding = false
                    end
                end))
            end
        end
    end)

    CreateToggle(killerAttackSection, "Enable Aim Lock", AimLockState.Enabled, function(value)
        AimLockState.Enabled = value == true
        if not value then AimLockState.Holding = false end
        if value then NexXhub_Notify("Aim Lock", "Hold M2 / attack button to lock", 2) end
    end)
    NexXhubState.CreateDropdown(killerAttackSection, "Aim Part", {"Head", "HumanoidRootPart", "UpperTorso", "Torso"}, AimLockState.AimPart, function(value)
        AimLockState.AimPart = type(value) == "table" and value[1] or value or "HumanoidRootPart"
    end)
    CreateSlider(killerAttackSection, "Max Lock Distance", 10, 300, AimLockState.LockDistance, " studs", function(value)
        AimLockState.LockDistance = math.clamp(tonumber(value) or 25, 10, 300)
    end, 0)
    CreateSlider(killerAttackSection, "Aim Smoothness", 0.1, 1, AimLockState.Strength, "", function(value)
        AimLockState.Strength = math.clamp(tonumber(value) or 1, 0.1, 1)
    end, 2)
    CreateSlider(killerAttackSection, "Prediction Strength", 0, 1, AimLockState.PredictStrength, "", function(value)
        AimLockState.PredictStrength = math.clamp(tonumber(value) or 0.12, 0, 1)
    end, 2)

    setConn("NexXhub_KillerCombatStage1", RunService.Heartbeat:Connect(function()
        local ok, err = pcall(function()
            runAutoAttack()
            updateInfiniteLunge()
        end)
        if not ok then logQuiet("[NexXhub Killer Stage 1] " .. tostring(err)) end
    end))
    setConn("NexXhub_KillerCombatCharacter", LocalPlayer.CharacterRemoving:Connect(function(character)
        if lungeCharacter == character then restoreLunge() end
    end))
end

-- ============================================================
-- NEXXHUB KILLER: HITBOX EXPANDER
-- Dipindah dari hanxhub (Hanx:AddFeature "HitboxExpand", tab Killer).
-- Logika sama: HumanoidRootPart survivor dibesarkan jadi kubus sz x sz x sz,
-- transparansi bisa diatur lewat slider (default 0.85), CanCollide false. Saat dimatikan ukuran dikembalikan.
-- ============================================================
do
    local HitboxState = getgenv().NexXhub_HitboxExpander or {}
    getgenv().NexXhub_HitboxExpander = HitboxState
    HitboxState.Enabled = false
    HitboxState.Size = tonumber(HitboxState.Size) or 6
    HitboxState.Transparency = tonumber(HitboxState.Transparency) or 0.85

    local originals = setmetatable({}, { __mode = "k" })

    local function isKillerPlr(plr)
        if NexXhub_IsKiller(plr) then return true end
        local char = plr.Character
        if char and (char:FindFirstChild("Killer") or char:FindFirstChild("Weapon") or char:GetAttribute("Role") == "Killer") then
            return true
        end
        return false
    end

    local function restoreAll()
        for _, plr in ipairs(Players:GetPlayers()) do
            if plr ~= LocalPlayer and plr.Character then
                local hrp = plr.Character:FindFirstChild("HumanoidRootPart")
                if hrp then
                    local o = originals[hrp]
                    hrp.Size = o and o.Size or Vector3.new(2, 2, 1)
                    hrp.Transparency = o and o.Transparency or 1
                    if o then hrp.CanCollide = o.CanCollide end
                end
            end
        end
        originals = setmetatable({}, { __mode = "k" })
    end

    local function step()
        local sz = HitboxState.Size
        for _, plr in ipairs(Players:GetPlayers()) do
            if plr ~= LocalPlayer and not isKillerPlr(plr) and plr.Character then
                local hrp = plr.Character:FindFirstChild("HumanoidRootPart")
                if hrp then
                    if not originals[hrp] then
                        originals[hrp] = { Size = hrp.Size, Transparency = hrp.Transparency, CanCollide = hrp.CanCollide }
                    end
                    hrp.Size = Vector3.new(sz, sz, sz)
                    hrp.Transparency = HitboxState.Transparency
                    hrp.CanCollide = false
                end
            end
        end
    end

    local hitboxSection = CreateSection(KillerTab, "HITBOX EXPANDER", false)
    CreateToggle(hitboxSection, "Hitbox Expander", false, function(value)
        HitboxState.Enabled = value == true
        if HitboxState.Enabled then
            setConn("NexXhub_HitboxExpander", RunService.Heartbeat:Connect(function()
                local ok, err = pcall(step)
                if not ok then logQuiet("[NexXhub Hitbox Expander] " .. tostring(err)) end
            end))
            NexXhub_Notify("Hitbox Expander", "Enabled", 2)
        else
            setConn("NexXhub_HitboxExpander", nil)
            pcall(restoreAll)
        end
    end)
    CreateSlider(hitboxSection, "Hitbox Size", 2, 16, HitboxState.Size, "", function(value)
        HitboxState.Size = math.clamp(tonumber(value) or 6, 2, 16)
    end, 0)
    CreateSlider(hitboxSection, "Hitbox Transparency", 0, 1, HitboxState.Transparency, "", function(value)
        HitboxState.Transparency = math.clamp(tonumber(value) or 0.85, 0, 1)
    end, 2)
end


-- ============================================================
-- NEXXHUB KILLER INTEGRATION - STAGE 2: COUNTER AUTO PARRY
-- Adapted from the integrated animation set and behavior.
-- Uses native NexXhub controls; does not create a second GUI.
-- ============================================================
do
    local CounterState = getgenv().NexXhub_KillerCounter or {}
    getgenv().NexXhub_KillerCounter = CounterState
    CounterState.Enabled = CounterState.Enabled == true

    -- Exact attack animation IDs used by NexXhub Counter Auto Parry.
    local CounterParryAnimIds = {
        "78432063483146", "121216847022485", "74968262036854",
        "132817836308238", "82666958311998", "111920872708571",
        "106871536134254", "109402730355822", "130593238885843",
        "138720291317243", "139369275981139", "133963973694098",
        "78935059863801", "118907603246885", "135002183282873",
        "113255068724446", "129784271201071", "105374834496520",
        "117070354890871", "115244153053858", "110355011987939",
        "117042998468241", "122812055447896",
    }

    local function isCounterKiller()
        local team = LocalPlayer and LocalPlayer.Team
        return team ~= nil and string.find(string.lower(team.Name), "killer", 1, true) ~= nil
    end

    local function hasNearbySurvivor(root)
        for _, player in ipairs(Players:GetPlayers()) do
            if player ~= LocalPlayer and player.Team
                and string.find(string.lower(player.Team.Name), "survivor", 1, true) then
                local character = player.Character
                local targetRoot = character and character:FindFirstChild("HumanoidRootPart")
                if targetRoot and (root.Position - targetRoot.Position).Magnitude <= 15 then
                    return true
                end
            end
        end
        return false
    end

    local function playCounterAnimation()
        local character = LocalPlayer.Character
        if not character then return end
        local humanoid = character:FindFirstChildOfClass("Humanoid")
        local animator = humanoid and humanoid:FindFirstChildOfClass("Animator")
        if not animator then return end

        local id = CounterParryAnimIds[math.random(1, #CounterParryAnimIds)]
        local animation = Instance.new("Animation")
        animation.AnimationId = "rbxassetid://" .. id

        local track
        local ok = pcall(function()
            track = animator:LoadAnimation(animation)
            track:Play(0)
            track:AdjustWeight(0)
            task.wait(0.05)
            track:Stop(0)
        end)
        if track then pcall(function() track:Destroy() end) end
        animation:Destroy()
        if not ok then return end
    end

    local counterSection = CreateSection(KillerTab, "COUNTER AUTO PARRY", false)
    CreateToggle(counterSection, "Counter Auto Parry", CounterState.Enabled, function(value)
        CounterState.Enabled = value == true
        if CounterState.Enabled then
            NexXhub_Notify("Counter Auto Parry", "Enabled", 2)
        end
    end)

    -- One persistent worker prevents duplicate loops if the script is re-executed.
    if not CounterState.WorkerStarted then
        CounterState.WorkerStarted = true
        task.spawn(function()
            while true do
                task.wait(0.5)
                if CounterState.Enabled and isCounterKiller() then
                    local character = LocalPlayer.Character
                    local root = character and character:FindFirstChild("HumanoidRootPart")
                    if root and hasNearbySurvivor(root) then
                        playCounterAnimation()
                    end
                end
            end
        end)
    end
end

-- ============================================================
-- NEXXHUB KILLER INTEGRATION - STAGE 3
-- Ported Killer modules from the integrated source.
-- Stage 1 Auto Attack / Infinite Lunge and Stage 2 Counter Auto Parry
-- remain single-instance and are intentionally not recreated here.
-- ============================================================
do
    local State = getgenv().NexXhub_KillerStage3 or {}
    getgenv().NexXhub_KillerStage3 = State
    State.AntiBlind = State.AntiBlind == true
    State.DestroyPallets = State.DestroyPallets == true
    State.UnlockCarry = State.UnlockCarry == true
    State.AutoStalk = State.AutoStalk == true
    State.AutoHook = State.AutoHook == true
    State.DropAllPallet = State.DropAllPallet == true
    State.BlockAllVault = State.BlockAllVault == true
    State.AutoStalkRange = math.clamp(tonumber(State.AutoStalkRange) or 150, 20, 500)
    State.MaskedPower = State.MaskedPower or "Cobra"

    local function isKiller()
        return NexXhub_IsKiller(LocalPlayer)
    end
    local function notify(title, message)
        pcall(function() NexXhub_Notify(title, message, 2) end)
    end
    local function findRemote(...)
        local node = ReplicatedStorage:FindFirstChild("Remotes")
        for _, name in ipairs({...}) do
            node = node and node:FindFirstChild(name)
        end
        return node
    end

    -- Anti Blind: preserve the existing GotBlinded remote interception behavior.
    local function setupAntiBlind()
        if State.AntiBlindHooked or type(getrawmetatable) ~= "function"
            or type(newcclosure) ~= "function" or type(getnamecallmethod) ~= "function"
            or type(checkcaller) ~= "function" then return end
        local gotBlinded = findRemote("Items", "Flashlight", "GotBlinded")
        if not gotBlinded then return end
        local ok, mt = pcall(getrawmetatable, game)
        if not ok or not mt then return end
        pcall(function()
            if setreadonly then setreadonly(mt, false) end
            local old = mt.__namecall
            mt.__namecall = newcclosure(function(self, ...)
                if State.AntiBlind and not checkcaller() and self == gotBlinded
                    and getnamecallmethod() == "FireServer" and isKiller() then
                    return nil
                end
                return old(self, ...)
            end)
            if setreadonly then setreadonly(mt, true) end
            State.AntiBlindHooked = true
        end)
    end

    -- Destroy Pallet: preserving the existing tagged-point and remote sequence.
    local breakingPallet = false
    local CollectionService = game:GetService("CollectionService")
    local function destroyNearestPallet()
        if not State.DestroyPallets or not isKiller() or breakingPallet then return end
        local char = LocalPlayer.Character
        local root = char and char:FindFirstChild("HumanoidRootPart")
        if not root then return end
        if char:GetAttribute("IsStunned") or char:GetAttribute("isStunned")
            or char:GetAttribute("Immobile") or char:GetAttribute("immobile")
            or char:GetAttribute("IsCarrying") or char:GetAttribute("isCarrying") then return end
        local check = char:FindFirstChild("CheckInterractable")
        if check and (check:GetAttribute("action") or check:GetAttribute("Action")) then return end
        local nearest, nearestDistance
        for _, point in ipairs(CollectionService:GetTagged("PalletPointSlide")) do
            if point:IsA("BasePart") and not CollectionService:HasTag(point, "doing action") then
                local distance = (point.Position - root.Position).Magnitude
                if distance <= 6 and (not nearestDistance or distance < nearestDistance) then
                    nearest, nearestDistance = point, distance
                end
            end
        end
        if not nearest then return end
        breakingPallet = true
        task.spawn(function()
            pcall(function()
                local remotes = ReplicatedStorage:FindFirstChild("Remotes")
                local jason = remotes and remotes:FindFirstChild("Pallet") and remotes.Pallet:FindFirstChild("Jason")
                local destroy = jason and jason:FindFirstChild("Destroy-Global")
                local commit = jason and jason:FindFirstChild("PalletBreakCommit")
                if destroy and destroy:IsA("RemoteEvent") then destroy:FireServer(nearest) end
                if commit and commit:IsA("RemoteEvent") then commit:FireServer(nearest) end
            end)
            task.wait(0.2)
            local started = os.clock()
            while char.Parent and (char:GetAttribute("Immobile") or char:GetAttribute("immobile")) do
                if os.clock() - started > 3 then break end
                task.wait(0.1)
            end
            breakingPallet = false
        end)
    end

    -- Unlock skill while carrying: original IsCarrying attribute override.
    local function setupCarryHook()
        if State.CarryHooked or type(getrawmetatable) ~= "function"
            or type(newcclosure) ~= "function" or type(getnamecallmethod) ~= "function"
            or type(checkcaller) ~= "function" then return end
        local ok, mt = pcall(getrawmetatable, game)
        if not ok or not mt then return end
        pcall(function()
            if setreadonly then setreadonly(mt, false) end
            local old = mt.__namecall
            mt.__namecall = newcclosure(function(self, ...)
                local method = getnamecallmethod()
                local args = {...}
                if State.UnlockCarry and not checkcaller() and method == "GetAttribute"
                    and args[1] == "IsCarrying" then return false end
                return old(self, ...)
            end)
            if setreadonly then setreadonly(mt, true) end
            State.CarryHooked = true
        end)
    end

    -- Masked Power selector and actions use the existing game remote names.
    local maskedPowers = {"Cobra", "Richter", "Brandon", "Rabbit", "Alex", "Tony"}
    local function maskedAction(action)
        local event = findRemote("Killers", "Masked", action)
        if not event then notify("Select Masked Power", action .. " remote not found"); return end
        pcall(function()
            if action == "Activatepower" then event:FireServer(State.MaskedPower)
            else event:FireServer() end
        end)
        notify("Select Masked Power", action == "Activatepower" and ("Activated: " .. State.MaskedPower) or "Deactivated")
    end

    -- Killer ability: Auto Stalk (Myers), matching the original remote contract.
    local stalkConnection
    local function setAutoStalk(enabled)
        State.AutoStalk = enabled == true
        if stalkConnection then stalkConnection:Disconnect(); stalkConnection = nil end
        if not State.AutoStalk then return end
        stalkConnection = RunService.Heartbeat:Connect(function()
            if not State.AutoStalk or not isKiller() then return end
            local myRoot = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
            if not myRoot then return end
            local target, bestDistance
            for _, player in ipairs(Players:GetPlayers()) do
                if player ~= LocalPlayer and player.Team and string.find(string.lower(player.Team.Name), "survivor", 1, true) and player.Character then
                    local hum = player.Character:FindFirstChildOfClass("Humanoid")
                    local root = player.Character:FindFirstChild("HumanoidRootPart")
                    if hum and root and hum.Health > 30 then
                        local distance = (root.Position - myRoot.Position).Magnitude
                        if distance <= State.AutoStalkRange and (not bestDistance or distance < bestDistance) then
                            target, bestDistance = player, distance
                        end
                    end
                end
            end
            if target then
                local event = ReplicatedStorage:FindFirstChild("Remotes", true)
                    and ReplicatedStorage.Remotes:FindFirstChild("Killers", true)
                    and ReplicatedStorage.Remotes.Killers:FindFirstChild("Stalker", true)
                    and ReplicatedStorage.Remotes.Killers.Stalker:FindFirstChild("StartStalking")
                if event then pcall(function() event:FireServer(target) end) end
            end
        end)
    end

    local function dropAllPallets()
        if not State.DropAllPallet or not isKiller() then return end
        local event = findRemote("Pallet", "PalletDropEvent")
        local map = workspace:FindFirstChild("Map")
        if not event or not map then return end
        for _, obj in ipairs(map:GetDescendants()) do
            if obj.Name == "Palletwrong" and (obj:IsA("Model") or obj:IsA("Folder")) then
                local point = obj:FindFirstChild("PalletPointSlide") or obj:FindFirstChild("PalletPoint")
                if point then pcall(function() event:FireServer(point) end) end
            end
        end
    end
    local function blockAllVaults()
        if not State.BlockAllVault or not isKiller() then return end
        local event = findRemote("Window", "VaultEvent")
        local map = workspace:FindFirstChild("Map")
        if not event or not map then return end
        for _, trigger in ipairs(map:GetDescendants()) do
            if trigger.Name == "VaultTrigger" then
                pcall(function() event:FireServer(trigger, true) end)
            end
        end
    end

    -- Auto Hook: retain original target/hook discovery and remote sequence.
    local autoHookBusy = false
    local function doAutoHook()
        if not State.AutoHook or not isKiller() or autoHookBusy then return end
        local myRoot = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
        if not myRoot then return end
        local map = workspace:FindFirstChild("Map")
        if not map then return end
        local hooks = {}
        for _, obj in ipairs(map:GetDescendants()) do
            if obj:IsA("Model") and obj.Name == "Hook" then
                local part = obj:FindFirstChild("HookPoint") or obj:FindFirstChild("HookHitbox") or obj:FindFirstChildWhichIsA("BasePart", true)
                if part then hooks[#hooks + 1] = {model = obj, part = part} end
            end
        end
        if #hooks == 0 then return end
        local targetRoot, targetChar, targetDistance
        for _, player in ipairs(Players:GetPlayers()) do
            if player ~= LocalPlayer and player.Team and string.find(string.lower(player.Team.Name), "survivor", 1, true) and player.Character then
                local char = player.Character
                local root = char:FindFirstChild("HumanoidRootPart")
                local hum = char:FindFirstChildOfClass("Humanoid")
                local pct = hum and hum.MaxHealth > 0 and hum.Health / hum.MaxHealth or 1
                if root and hum and pct > 0 and pct <= 0.25 and char:GetAttribute("IsCarried") ~= true then
                    local onHook = false
                    for _, hook in ipairs(hooks) do
                        if (hook.part.Position - root.Position).Magnitude < 6 then onHook = true; break end
                    end
                    local distance = (root.Position - myRoot.Position).Magnitude
                    if not onHook and (not targetDistance or distance < targetDistance) then
                        targetRoot, targetChar, targetDistance = root, char, distance
                    end
                end
            end
        end
        if not targetRoot then return end
        local nearestHook, hookDistance
        for _, hook in ipairs(hooks) do
            local distance = (hook.part.Position - targetRoot.Position).Magnitude
            if not hookDistance or distance < hookDistance then nearestHook, hookDistance = hook, distance end
        end
        if not nearestHook then return end
        autoHookBusy = true
        task.spawn(function()
            local carry = ReplicatedStorage:FindFirstChild("Remotes") and ReplicatedStorage.Remotes:FindFirstChild("Carry")
            local carryEvent = carry and carry:FindFirstChild("CarrySurvivorEvent")
            local hookEvent = carry and carry:FindFirstChild("HookEvent")
            local hookCommit = carry and carry:FindFirstChild("HookCommit")
            pcall(function() myRoot.CFrame = CFrame.new(targetRoot.Position + Vector3.new(0, 3, 0), targetRoot.Position) end)
            task.wait(0.2)
            pcall(function() if carryEvent then carryEvent:FireServer(targetChar) end end)
            task.wait(0.5)
            local root = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
            if root then
                pcall(function() root.CFrame = CFrame.new(nearestHook.part.Position + Vector3.new(0, 3, 0)) end)
                task.wait(0.3)
                local point = nearestHook.model:FindFirstChild("HookPoint") or nearestHook.model:FindFirstChild("HookHitbox") or nearestHook.part
                pcall(function() if hookEvent then hookEvent:FireServer(point) end; if hookCommit then hookCommit:FireServer(point) end end)
            end
            task.wait(1)
            autoHookBusy = false
        end)
    end

    local antiBlindSection = CreateSection(KillerTab, "ANTI BLIND", false)
    CreateToggle(antiBlindSection, "Anti Blind (Flashlight)", State.AntiBlind, function(value)
        State.AntiBlind = value == true
        if State.AntiBlind then setupAntiBlind(); notify("Anti Blind", "Enabled") end
    end)

    local palletSection = CreateSection(KillerTab, "DESTROY PALLET", false)
    CreateToggle(palletSection, "Auto Destroy Pallet", State.DestroyPallets, function(value)
        State.DestroyPallets = value == true
        if value then notify("Destroy Pallet", "Enabled") end
    end)

    local maskedSection = CreateSection(KillerTab, "SELECT MASKED POWER", false)
    NexXhubState.CreateDropdown(maskedSection, "Masked Power", maskedPowers, State.MaskedPower, function(value)
        State.MaskedPower = type(value) == "table" and value[1] or value
    end)
    CreateButton(maskedSection, "Activate Power", function() maskedAction("Activatepower") end)
    CreateButton(maskedSection, "Deactivate Power", function() maskedAction("Deactivatepower") end)

    local carrySection = CreateSection(KillerTab, "UNLOCK SKILL WHILE CARRYING", false)
    CreateToggle(carrySection, "Unlock Skill While Carrying", State.UnlockCarry, function(value)
        State.UnlockCarry = value == true
        if State.UnlockCarry then setupCarryHook() end
        notify("Unlock Skill While Carrying", State.UnlockCarry and "Enabled" or "Disabled")
    end)

    local abilitySection = CreateSection(KillerTab, "KILLER ABILITIES", false)
    CreateToggle(abilitySection, "Auto Stalk (Myers)", State.AutoStalk, function(value)
        setAutoStalk(value)
        notify("Auto Stalk", value and "Enabled" or "Disabled")
    end)
    CreateSlider(abilitySection, "Auto Stalk Range", 20, 500, State.AutoStalkRange, " studs", function(value)
        State.AutoStalkRange = math.clamp(tonumber(value) or 150, 20, 500)
    end, 0)
    CreateToggle(abilitySection, "Drop All Pallet", State.DropAllPallet, function(value)
        State.DropAllPallet = value == true
    end)
    CreateButton(abilitySection, "Instant Drop All Pallet (1x)", function()
        local previous = State.DropAllPallet
        State.DropAllPallet = true
        dropAllPallets()
        State.DropAllPallet = previous
    end)
    CreateToggle(abilitySection, "Block All Vault", State.BlockAllVault, function(value)
        State.BlockAllVault = value == true
    end)
    CreateButton(abilitySection, "Instant Block All Vault (1x)", function()
        local previous = State.BlockAllVault
        State.BlockAllVault = true
        blockAllVaults()
        State.BlockAllVault = previous
    end)
    CreateButton(abilitySection, "Unblock All Vault (1x)", function()
        local event = findRemote("Window", "VaultCompleteEvent")
        local map = workspace:FindFirstChild("Map")
        if not event or not map then return end
        local count = 0
        for _, trigger in ipairs(map:GetDescendants()) do
            if trigger.Name == "VaultPointInUse" and trigger.Parent then
                pcall(function() event:FireServer(trigger.Parent, false); count += 1 end)
            end
        end
        notify("Block Vault", "Unblocked " .. tostring(count) .. " vaults")
    end)

    local hookSection = CreateSection(KillerTab, "AUTO HOOK", false)
    CreateToggle(hookSection, "Auto Hook", State.AutoHook, function(value)
        State.AutoHook = value == true
        notify("Auto Hook", State.AutoHook and "Enabled" or "Disabled")
    end)

    -- One shared worker for Stage 3 toggles; no extra per-feature infinite loops.
    setConn("NexXhub_KillerStage3Worker", RunService.Heartbeat:Connect(function()
        if not isKiller() then return end
        if State.DestroyPallets then pcall(destroyNearestPallet) end
        if State.DropAllPallet then
            local now = os.clock()
            if not State.LastDrop or now - State.LastDrop >= 2 then
                State.LastDrop = now
                pcall(dropAllPallets)
            end
        end
        if State.BlockAllVault then
            local now = os.clock()
            if not State.LastVault or now - State.LastVault >= 2 then
                State.LastVault = now
                pcall(blockAllVaults)
            end
        end
        if State.AutoHook then
            local now = os.clock()
            if not State.LastHook or now - State.LastHook >= 1 then
                State.LastHook = now
                pcall(doAutoHook)
            end
        end
    end))
end

-- ============================================================
-- NEXXHUB KILLER STAGE 4 - REMAINING NEXXHUB MODULES
-- Stage 1/2/3 systems above remain the only instances of existing features.
-- New modules below are sourced from the supplied source script.
-- ============================================================
local Stage4IntegrationOK, Stage4IntegrationError = xpcall(function()
    local W = getgenv()
    local VD = W.NexXhubKillerState or {}
    W.NexXhubKillerState = VD
    local Workspace = workspace
    local Players = game:GetService("Players")
    local RunService = game:GetService("RunService")
    local UserInputService = game:GetService("UserInputService")
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local LocalPlayer = Players.LocalPlayer
    local function TeamIs(plr, role)
        local name = plr and plr.Team and string.lower(plr.Team.Name or "") or ""
        return string.find(name, string.lower(role), 1, true) ~= nil
    end
    local function GetRole()
        if TeamIs(LocalPlayer, "Killer") then return "Killer" end
        if TeamIs(LocalPlayer, "Survivor") then return "Survivor" end
        return nil
    end
    local function VD_Notify(title, content, duration)
        NexXhub_Notify(title, content, duration or 2)
    end

    -- Integrated Silent Flask and Spear Aimbot backends.
            do
            VD.FLASK_SilentAim    = VD.FLASK_SilentAim    or false
            VD.FLASK_ShowBeam     = VD.FLASK_ShowBeam     ~= false
            VD.FLASK_ShowLanding  = VD.FLASK_ShowLanding  ~= false
            VD.FLASK_Predict      = VD.FLASK_Predict      ~= false
            VD.FLASK_Speed        = VD.FLASK_Speed        or 90
            VD.FLASK_Gravity      = VD.FLASK_Gravity      or 196
            VD.FLASK_LeadMult     = VD.FLASK_LeadMult     or 1.0
            VD.FLASK_Range        = VD.FLASK_Range        or 200
            VD.FLASK_BeamColor    = VD.FLASK_BeamColor    or Color3.fromRGB(255, 255, 255)
            VD.FLASK_AccentColor  = VD.FLASK_AccentColor  or Color3.fromRGB(25, 25, 25)
            local FlaskState = { Target = nil, PredictedPos = nil, BeamPart = nil, AccentPart = nil, LandingRing = nil }
            local function Flask_GetTarget()
                local myChar = LocalPlayer.Character
                local myRoot = myChar and myChar:FindFirstChild("HumanoidRootPart")
                if not myRoot then return nil end
                local maxR = tonumber(VD.FLASK_Range) or 200
                local best, bd = nil, math.huge
                for _, p in ipairs(Players:GetPlayers()) do
                    if p ~= LocalPlayer and TeamIs(p, "Survivor") and p.Character then
                        local hum = p.Character:FindFirstChildOfClass("Humanoid")
                        local root = p.Character:FindFirstChild("HumanoidRootPart")
                        if hum and hum.Health > 0 and root then
                            local d = (root.Position - myRoot.Position).Magnitude
                            if d <= maxR and d < bd then
                                bd = d; best = { Player = p, Root = root, Char = p.Character }
                            end
                        end
                    end
                end
                return best
            end
            local function Flask_GetHandOrigin()
                local c = LocalPlayer.Character
                if not c then return nil end
                return c:FindFirstChild("LeftHand") or c:FindFirstChild("Left Arm")
                    or c:FindFirstChild("RightHand") or c:FindFirstChild("Right Arm")
                    or c:FindFirstChild("HumanoidRootPart")
            end
            local function Flask_PredictLanding(origin, targetRoot)
                local targetPos = targetRoot.Position
                local speed   = tonumber(VD.FLASK_Speed)   or 90
                local gravity = tonumber(VD.FLASK_Gravity) or 196
                local lead    = tonumber(VD.FLASK_LeadMult) or 1.0
                if not VD.FLASK_Predict then return targetPos end
                local tv = targetRoot.AssemblyLinearVelocity or Vector3.zero
                local horizVel = Vector3.new(tv.X, 0, tv.Z)
                local dist = (targetPos - origin).Magnitude
                local time = dist / speed
                local predicted = targetPos
                for _ = 1, 3 do
                    predicted = targetPos + horizVel * time * lead
                    local nd = (predicted - origin).Magnitude
                    time = nd / speed
                end
                local drop = 0.5 * gravity * (time * time)
                return predicted + Vector3.new(0, drop, 0)
            end
            local function Flask_ClearVisuals()
                if FlaskState.BeamPart then pcall(function() FlaskState.BeamPart:Destroy() end); FlaskState.BeamPart = nil end
                if FlaskState.AccentPart then pcall(function() FlaskState.AccentPart:Destroy() end); FlaskState.AccentPart = nil end
                if FlaskState.LandingRing then pcall(function() FlaskState.LandingRing:Destroy() end); FlaskState.LandingRing = nil end
            end
            local function Flask_HideVisuals()
                if FlaskState.BeamPart then FlaskState.BeamPart.Transparency = 1 end
                if FlaskState.AccentPart then FlaskState.AccentPart.Transparency = 1 end
                if FlaskState.LandingRing then FlaskState.LandingRing.Transparency = 1 end
            end
            local function Flask_EnsureBeamParts()
                if not FlaskState.BeamPart or not FlaskState.BeamPart.Parent then
                    local beam = Instance.new("Part")
                    beam.Name = "GlutoFlaskBeam"
                    beam.Anchored = true
                    beam.CanCollide = false
                    beam.CanTouch = false
                    beam.CanQuery = false
                    beam.CastShadow = false
                    beam.Material = Enum.Material.Neon
                    beam.Color = VD.FLASK_BeamColor or Color3.fromRGB(255, 255, 255)
                    beam.Transparency = 0.2
                    beam.Parent = Workspace
                    FlaskState.BeamPart = beam
                end
                if not FlaskState.AccentPart or not FlaskState.AccentPart.Parent then
                    local accent = Instance.new("Part")
                    accent.Name = "GlutoFlaskBeamAccent"
                    accent.Anchored = true
                    accent.CanCollide = false
                    accent.CanTouch = false
                    accent.CanQuery = false
                    accent.CastShadow = false
                    accent.Material = Enum.Material.SmoothPlastic
                    accent.Color = VD.FLASK_AccentColor or Color3.fromRGB(25, 25, 25)
                    accent.Transparency = 0.35
                    accent.Parent = Workspace
                    FlaskState.AccentPart = accent
                end
                if FlaskState.BeamPart then FlaskState.BeamPart.Color = VD.FLASK_BeamColor or Color3.fromRGB(255, 255, 255) end
                if FlaskState.AccentPart then FlaskState.AccentPart.Color = VD.FLASK_AccentColor or Color3.fromRGB(25, 25, 25) end
            end
            local function Flask_UpdateBeam(origin, landing)
                Flask_EnsureBeamParts()
                local dir = landing - origin
                local dist = dir.Magnitude
                if dist < 0.1 then return end
                local mid = (origin + landing) / 2
                local cf = CFrame.lookAt(mid, landing)
                FlaskState.BeamPart.Size = Vector3.new(0.12, 0.12, dist)
                FlaskState.BeamPart.CFrame = cf
                FlaskState.BeamPart.Transparency = 0.2
                FlaskState.AccentPart.Size = Vector3.new(0.22, 0.22, dist)
                FlaskState.AccentPart.CFrame = cf
                FlaskState.AccentPart.Transparency = 0.35
            end
            local function Flask_UpdateLanding(pos)
                if not VD.FLASK_ShowLanding then
                    if FlaskState.LandingRing then FlaskState.LandingRing.Transparency = 1 end
                    return
                end
                if not FlaskState.LandingRing or not FlaskState.LandingRing.Parent then
                    local ring = Instance.new("Part")
                    ring.Name = "GlutoFlaskLanding"
                    ring.Shape = Enum.PartType.Cylinder
                    ring.Anchored = true
                    ring.CanCollide = false
                    ring.CanTouch = false
                    ring.CanQuery = false
                    ring.CastShadow = false
                    ring.Material = Enum.Material.Neon
                    ring.Color = VD.FLASK_BeamColor or Color3.fromRGB(255, 255, 255)
                    ring.Size = Vector3.new(0.2, 5, 5)
                    ring.Parent = Workspace
                    FlaskState.LandingRing = ring
                end
                FlaskState.LandingRing.Color = VD.FLASK_BeamColor or Color3.fromRGB(255, 255, 255)
                FlaskState.LandingRing.CFrame = CFrame.new(pos) * CFrame.Angles(0, 0, math.rad(90))
                FlaskState.LandingRing.Transparency = 0.35
            end
            RunService.RenderStepped:Connect(function()
                if not VD.FLASK_SilentAim then
                    Flask_HideVisuals()
                    FlaskState.Target = nil
                    FlaskState.PredictedPos = nil
                    return
                end
                if GetRole() ~= "Killer" then Flask_HideVisuals(); return end
                local target = Flask_GetTarget()
                if not target or not target.Root then
                    Flask_HideVisuals(); FlaskState.Target = nil; FlaskState.PredictedPos = nil; return
                end
                local hand = Flask_GetHandOrigin()
                if not hand then return end
                local landing = Flask_PredictLanding(hand.Position, target.Root)
                FlaskState.Target = target
                FlaskState.PredictedPos = landing
                if VD.FLASK_ShowBeam then pcall(Flask_UpdateBeam, hand.Position, landing)
                else
                    if FlaskState.BeamPart then FlaskState.BeamPart.Transparency = 1 end
                    if FlaskState.AccentPart then FlaskState.AccentPart.Transparency = 1 end
                end
                pcall(Flask_UpdateLanding, landing)
            end)
            task.spawn(function()
                pcall(function()
                    local oldNC
                    oldNC = hookmetamethod(game, "__namecall", function(self, ...)
                        if getnamecallmethod() == "FireServer"
                           and self.Name == "ThrowFlask"
                           and VD.FLASK_SilentAim
                           and GetRole() == "Killer"
                           and FlaskState.PredictedPos then
                            local args = {...}
                            if typeof(args[2]) == "Vector3" then
                                local origin = args[2]
                                local aimDir = (FlaskState.PredictedPos - origin)
                                if aimDir.Magnitude > 0.1 then
                                    args[1] = aimDir.Unit
                                    return oldNC(self, unpack(args))
                                end
                            elseif typeof(args[1]) == "Vector3" then
                                local hand = Flask_GetHandOrigin()
                                if hand then
                                    local aimDir = (FlaskState.PredictedPos - hand.Position)
                                    if aimDir.Magnitude > 0.1 then
                                        args[1] = aimDir.Unit
                                        return oldNC(self, unpack(args))
                                    end
                                end
                            end
                        end
                        return oldNC(self, ...)
                    end)
                end)
            end)
            W.Flask_SetEnabled = function(v) VD.FLASK_SilentAim = v and true or false; if not v then Flask_ClearVisuals() end end
            W.Flask_SetBeamColor   = function(c) VD.FLASK_BeamColor = c end
            W.Flask_SetAccentColor = function(c) VD.FLASK_AccentColor = c end
            W.Flask_SetSpeed       = function(v) VD.FLASK_Speed = tonumber(v) or 90 end
            W.Flask_SetGravity     = function(v) VD.FLASK_Gravity = tonumber(v) or 196 end
            W.Flask_SetLead        = function(v) VD.FLASK_LeadMult = tonumber(v) or 1.0 end
            W.Flask_SetRange       = function(v) VD.FLASK_Range = tonumber(v) or 200 end
        end

        do
            VD.SPEAR_Aimbot = VD.SPEAR_Aimbot or false
            VD.SPEAR_Gravity = VD.SPEAR_Gravity or 50
            VD.SPEAR_Speed = VD.SPEAR_Speed or 100
            local SpearBtnData = {
                UI = nil, Button = nil, Active = true, DragLocked = false,
                Dragging = false, DragStart = nil, DragStartPos = nil,
                ManualTarget = nil, TargetIndex = 0,
                TargetLabel = nil, LeftArrow = nil, RightArrow = nil,
            }
            local function SpearAimbotCalc(targetPos)
                if not VD.SPEAR_Aimbot or GetRole() ~= "Killer" then return nil end
                local char = LocalPlayer.Character
                if not char then return nil end
                local root = char:FindFirstChild("HumanoidRootPart")
                if not root then return nil end
                local startPos = root.Position + Vector3.new(0, 2, 0)
                local distance = (targetPos - startPos).Magnitude
                local gravity  = VD.SPEAR_Gravity or 50
                local speed    = VD.SPEAR_Speed or 100
                local time     = distance / speed
                local drop     = 0.5 * gravity * time * time
                return targetPos + Vector3.new(0, drop, 0)
            end
            local function Spear_GetTargetList()
                local root = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
                local list = {}
                if not root then return list end
                for _, player in ipairs(Players:GetPlayers()) do
                    if player ~= LocalPlayer and TeamIs(player, "Survivor") and player.Character then
                        local tr = player.Character:FindFirstChild("HumanoidRootPart")
                        local th = player.Character:FindFirstChildOfClass("Humanoid")
                        if tr and th and th.MaxHealth > 0 and (th.Health / th.MaxHealth) > 0.25 then
                            local dist = (tr.Position - root.Position).Magnitude
                            table.insert(list, { Player = player, Dist = dist })
                        end
                    end
                end
                table.sort(list, function(a, b) return a.Dist < b.Dist end)
                local players = {}
                for _, v in ipairs(list) do table.insert(players, v.Player) end
                return players
            end
            local function Spear_UpdateTargetLabel()
                if not (SpearBtnData and SpearBtnData.TargetLabel) then return end
                if SpearBtnData.ManualTarget and SpearBtnData.ManualTarget.Parent then
                    SpearBtnData.TargetLabel.Text = SpearBtnData.ManualTarget.Name
                else
                    SpearBtnData.TargetLabel.Text = "AUTO"
                end
                SpearBtnData.TargetLabel.Visible = true
            end
            local function Spear_CycleTarget(direction)
                local list = Spear_GetTargetList()
                if #list == 0 then
                    SpearBtnData.ManualTarget = nil; SpearBtnData.TargetIndex = 0
                    VD_Notify("Spear Aimbot", "Tidak ada target survivor.", 2)
                    return
                end
                local curIdx = nil
                if SpearBtnData.ManualTarget then
                    for i, p in ipairs(list) do
                        if p == SpearBtnData.ManualTarget then curIdx = i; break end
                    end
                end
                local nextIdx
                if curIdx then
                    nextIdx = curIdx + direction
                    if nextIdx > #list then nextIdx = 1 end
                    if nextIdx < 1 then nextIdx = #list end
                else nextIdx = 1 end
                SpearBtnData.TargetIndex  = nextIdx
                SpearBtnData.ManualTarget = list[nextIdx]
                VD_Notify("Spear Aimbot", "Target: " .. SpearBtnData.ManualTarget.Name, 2)
                Spear_UpdateTargetLabel()
            end
            local function Spear_UpdateAim()
                if not VD.SPEAR_Aimbot then return end
                if SpearBtnData and not SpearBtnData.Active then return end
                if GetRole() ~= "Killer" then return end
                local root = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
                if not root then return end
                local target = nil
                if SpearBtnData.ManualTarget then
                    local p = SpearBtnData.ManualTarget
                    local valid = p.Parent and TeamIs(p, "Survivor") and p.Character
                    if valid then
                        local tr = p.Character:FindFirstChild("HumanoidRootPart")
                        local th = p.Character:FindFirstChildOfClass("Humanoid")
                        valid = tr and th and th.MaxHealth > 0 and (th.Health / th.MaxHealth) > 0.25
                    end
                    if valid then target = p
                    else SpearBtnData.ManualTarget = nil; Spear_UpdateTargetLabel() end
                end
                if not target then
                    local closest, closestDist = nil, math.huge
                    for _, player in ipairs(Players:GetPlayers()) do
                        if player ~= LocalPlayer and TeamIs(player, "Survivor") and player.Character then
                            local tr = player.Character:FindFirstChild("HumanoidRootPart")
                            local th = player.Character:FindFirstChildOfClass("Humanoid")
                            if tr and th and th.MaxHealth > 0 and (th.Health / th.MaxHealth) > 0.25 then
                                local dist = (tr.Position - root.Position).Magnitude
                                if dist < closestDist then closestDist = dist; closest = player end
                            end
                        end
                    end
                    target = closest
                end
                if target and target.Character then
                    local tr = target.Character:FindFirstChild("HumanoidRootPart")
                    if tr then
                        local aimPos = SpearAimbotCalc(tr.Position)
                        if aimPos then
                            local cam = Workspace.CurrentCamera
                            if cam then cam.CFrame = CFrame.new(cam.CFrame.Position, aimPos) end
                        end
                    end
                end
            end
            local function Spear_SetupButton()
                if SpearBtnData.UI then pcall(function() SpearBtnData.UI:Destroy() end) end
                local pg = LocalPlayer:FindFirstChild("PlayerGui")
                if not pg then return end
                SpearBtnData.UI = Instance.new("ScreenGui")
                SpearBtnData.UI.Name = "GlutoSpearAimbotUI"
                SpearBtnData.UI.ResetOnSpawn = false
                SpearBtnData.UI.IgnoreGuiInset = true
                SpearBtnData.UI.Parent = pg
                SpearBtnData.Button = Instance.new("TextButton")
                SpearBtnData.Button.Name = "SpearAimbotButton"
                SpearBtnData.Button.Size = UDim2.new(0, 65, 0, 65)
                SpearBtnData.Button.Position = UDim2.new(0.15, 0, 0.75, 0)
                SpearBtnData.Button.AnchorPoint = Vector2.new(0.5, 0.5)
                SpearBtnData.Button.BackgroundColor3 = Color3.fromRGB(30, 10, 10)
                SpearBtnData.Button.BackgroundTransparency = 0.15
                SpearBtnData.Button.AutoButtonColor = true
                SpearBtnData.Button.Text = "SPEAR\nAIM"
                SpearBtnData.Button.TextColor3 = Color3.fromRGB(255, 100, 100)
                SpearBtnData.Button.TextSize = 11
                SpearBtnData.Button.Font = Enum.Font.GothamBold
                SpearBtnData.Button.Visible = false
                SpearBtnData.Button.ZIndex = 10
                SpearBtnData.Button.Parent = SpearBtnData.UI
                Instance.new("UICorner", SpearBtnData.Button).CornerRadius = UDim.new(1, 0)
                local spearStk = Instance.new("UIStroke", SpearBtnData.Button)
                spearStk.Color = Color3.fromRGB(255, 80, 80)
                spearStk.Thickness = 2
                spearStk.Transparency = 0.2
                local lockBtn = Instance.new("TextButton")
                lockBtn.Name = "LockDrag"
                lockBtn.Size = UDim2.new(0, 22, 0, 22)
                lockBtn.Position = UDim2.new(1, -5, 0, -5)
                lockBtn.AnchorPoint = Vector2.new(1, 0)
                lockBtn.BackgroundColor3 = Color3.fromRGB(60, 60, 60)
                lockBtn.BackgroundTransparency = 0.3
                lockBtn.Text = "L"
                lockBtn.TextSize = 10
                lockBtn.Font = Enum.Font.GothamBold
                lockBtn.TextColor3 = Color3.new(1, 1, 1)
                lockBtn.ZIndex = 11
                lockBtn.Parent = SpearBtnData.Button
                Instance.new("UICorner", lockBtn).CornerRadius = UDim.new(1, 0)
                lockBtn.MouseButton1Click:Connect(function()
                    SpearBtnData.DragLocked = not SpearBtnData.DragLocked
                    lockBtn.Text = SpearBtnData.DragLocked and "X" or "L"
                    lockBtn.BackgroundColor3 = SpearBtnData.DragLocked and Color3.fromRGB(200, 50, 50) or Color3.fromRGB(60, 60, 60)
                end)
                local targetLabel = Instance.new("TextLabel")
                targetLabel.Name = "SpearTargetLabel"
                targetLabel.Size = UDim2.new(0, 90, 0, 18)
                targetLabel.Position = UDim2.new(0.5, 0, 0, -22)
                targetLabel.AnchorPoint = Vector2.new(0.5, 0)
                targetLabel.BackgroundTransparency = 1
                targetLabel.Text = "AUTO"
                targetLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
                targetLabel.TextSize = 12
                targetLabel.Font = Enum.Font.GothamBold
                targetLabel.TextTruncate = Enum.TextTruncate.AtEnd
                targetLabel.ZIndex = 11
                targetLabel.Visible = false
                targetLabel.Parent = SpearBtnData.Button
                SpearBtnData.TargetLabel = targetLabel
                local leftArrow = Instance.new("TextButton")
                leftArrow.Name = "SpearTargetLeft"
                leftArrow.Size = UDim2.new(0, 28, 0, 28)
                leftArrow.Position = UDim2.new(0, -34, 0.5, 0)
                leftArrow.AnchorPoint = Vector2.new(0.5, 0.5)
                leftArrow.BackgroundColor3 = Color3.fromRGB(30, 10, 10)
                leftArrow.BackgroundTransparency = 0.15
                leftArrow.Text = "<"
                leftArrow.TextColor3 = Color3.fromRGB(158, 158, 158)
                leftArrow.TextSize = 16
                leftArrow.Font = Enum.Font.GothamBold
                leftArrow.ZIndex = 10
                leftArrow.Parent = SpearBtnData.Button
                Instance.new("UICorner", leftArrow).CornerRadius = UDim.new(1, 0)
                local leftStk = Instance.new("UIStroke", leftArrow)
                leftStk.Color = Color3.fromRGB(255, 80, 80)
                leftStk.Thickness = 1.5
                leftStk.Transparency = 0.3
                SpearBtnData.LeftArrow = leftArrow
                leftArrow.MouseButton1Click:Connect(function() Spear_CycleTarget(-1) end)
                local rightArrow = Instance.new("TextButton")
                rightArrow.Name = "SpearTargetRight"
                rightArrow.Size = UDim2.new(0, 28, 0, 28)
                rightArrow.Position = UDim2.new(1, 34, 0.5, 0)
                rightArrow.AnchorPoint = Vector2.new(0.5, 0.5)
                rightArrow.BackgroundColor3 = Color3.fromRGB(30, 10, 10)
                rightArrow.BackgroundTransparency = 0.15
                rightArrow.Text = ">"
                rightArrow.TextColor3 = Color3.fromRGB(255, 150, 150)
                rightArrow.TextSize = 16
                rightArrow.Font = Enum.Font.GothamBold
                rightArrow.ZIndex = 10
                rightArrow.Parent = SpearBtnData.Button
                Instance.new("UICorner", rightArrow).CornerRadius = UDim.new(1, 0)
                local rightStk = Instance.new("UIStroke", rightArrow)
                rightStk.Color = Color3.fromRGB(255, 80, 80)
                rightStk.Thickness = 1.5
                rightStk.Transparency = 0.3
                SpearBtnData.RightArrow = rightArrow
                rightArrow.MouseButton1Click:Connect(function() Spear_CycleTarget(1) end)
                SpearBtnData.Button.InputBegan:Connect(function(input)
                    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                        if SpearBtnData.DragLocked then return end
                        SpearBtnData.Dragging = true
                        SpearBtnData.DragStart = input.Position
                        SpearBtnData.DragStartPos = SpearBtnData.Button.Position
                    end
                end)
                UserInputService.InputChanged:Connect(function(input)
                    if SpearBtnData.Dragging and not SpearBtnData.DragLocked and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
                        local delta = input.Position - SpearBtnData.DragStart
                        SpearBtnData.Button.Position = UDim2.new(
                            SpearBtnData.DragStartPos.X.Scale, SpearBtnData.DragStartPos.X.Offset + delta.X,
                            SpearBtnData.DragStartPos.Y.Scale, SpearBtnData.DragStartPos.Y.Offset + delta.Y
                        )
                    end
                end)
                SpearBtnData.Button.InputEnded:Connect(function(input)
                    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                        SpearBtnData.Dragging = false
                    end
                end)
                SpearBtnData.Button.MouseButton1Click:Connect(function()
                    SpearBtnData.Active = not SpearBtnData.Active
                    if SpearBtnData.Active then
                        SpearBtnData.Button.BackgroundColor3 = Color3.fromRGB(40, 10, 14)
                        SpearBtnData.Button.TextColor3 = Color3.fromRGB(255, 80, 100)
                        spearStk.Color = Color3.fromRGB(255, 80, 100)
                        VD_Notify("Spear Aimbot", "Spear Aimbot AKTIF!", 3)
                    else
                        SpearBtnData.Button.BackgroundColor3 = Color3.fromRGB(30, 10, 10)
                        SpearBtnData.Button.TextColor3 = Color3.fromRGB(255, 100, 100)
                        spearStk.Color = Color3.fromRGB(255, 80, 80)
                        VD_Notify("Spear Aimbot", "Spear Aimbot NONAKTIF", 3)
                    end
                end)
            end
            RunService.RenderStepped:Connect(function() pcall(Spear_UpdateAim) end)
            RunService.Heartbeat:Connect(function()
                if SpearBtnData and SpearBtnData.Button then
                    local shouldShow = VD.SPEAR_Aimbot and GetRole() == "Killer"
                    SpearBtnData.Button.Visible = shouldShow
                    if shouldShow then pcall(Spear_UpdateTargetLabel) end
                end
            end)
            LocalPlayer.CharacterAdded:Connect(function()
                task.wait(0.5)
                if VD.SPEAR_Aimbot then pcall(Spear_SetupButton) end
            end)
            W.SpearAimbot_SetEnabled = function(v)
                VD.SPEAR_Aimbot = v and true or false
                if v then SpearBtnData.Active = true; Spear_SetupButton()
                else
                    if SpearBtnData.UI then pcall(function() SpearBtnData.UI:Destroy() end); SpearBtnData.UI = nil end
                    SpearBtnData.Button = nil
                end
            end
            W.SpearAimbot_SetGravity = function(v) VD.SPEAR_Gravity = tonumber(v) or 50 end
            W.SpearAimbot_SetSpeed   = function(v) VD.SPEAR_Speed   = tonumber(v) or 100 end
            W.SpearAimbot_CycleTarget = Spear_CycleTarget
        end

    -- NexXhub Silent Veil: original NexXhub module with a NexXhub state/UI adapter.
    do
        local Players = game:GetService("Players")
        local RunService = game:GetService("RunService")
        local LP = Players.LocalPlayer
        local unloaded = false

        -- Compatibility surface required by the supplied module.
        -- Marker calls are no-ops because the module already owns its target line/ring visuals.
        local State = {
            Motion = {
                Regress = function(samples, now, window, minSpan)
                    if type(samples) ~= "table" or #samples < 2 then return nil end
                    local first = math.max(1, #samples - 12)
                    local sumT, sumX, sumY, sumZ, count = 0, 0, 0, 0, 0
                    for i = first, #samples do
                        local sample = samples[i]
                        if sample and sample.t and sample.p and now - sample.t <= (window or 0.25) then
                            sumT = sumT + sample.t
                            sumX = sumX + sample.p.X
                            sumY = sumY + sample.p.Y
                            sumZ = sumZ + sample.p.Z
                            count = count + 1
                        end
                    end
                    if count < 2 then return nil end
                    local meanT = sumT / count
                    local meanX, meanY, meanZ = sumX / count, sumY / count, sumZ / count
                    local denom, vx, vy, vz = 0, 0, 0, 0
                    for i = first, #samples do
                        local sample = samples[i]
                        if sample and sample.t and sample.p and now - sample.t <= (window or 0.25) then
                            local dt = sample.t - meanT
                            denom = denom + dt * dt
                            vx = vx + dt * (sample.p.X - meanX)
                            vy = vy + dt * (sample.p.Y - meanY)
                            vz = vz + dt * (sample.p.Z - meanZ)
                        end
                    end
                    if denom <= 1e-6 then return nil end
                    return Vector3.new(vx / denom, vy / denom, vz / denom)
                end,
            },
            ClearMark = function() end,
            SetMark = function() end,
        }

        if type(_G.NexXhubSilentSpearStandaloneUnload) == "function" then
            pcall(_G.NexXhubSilentSpearStandaloneUnload)
        end

        local G = (getgenv and getgenv()) or _G
        if G.NexXhubSilentSpearV4 and G.NexXhubSilentSpearV4.Installed then
            G.NexXhubSilentSpearV4.Installed.namecall = nil
        end

State.SpearObj = (function()
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local G = (getgenv and getgenv()) or _G

	for _, key in ipairs({ "KinonSpearState", "KinonSpearState2", "KinonSpearState3" }) do
		if G[key] then G[key].Enabled = false end
	end

	local V = G.NexXhubSilentSpearV4
	if V and V.Destroy then pcall(V.Destroy) end
	V = V or { Installed = {} }
	V.Installed = V.Installed or {}
	G.NexXhubSilentSpearV4 = V

	V.Enabled, V.UseDeep = false, false
	V.FOV, V.MaxRange, V.FovAim = 240, 500, true
	V.SpearSpeed, V.Drop, V.Predict = 180, 0.5, true
	V.Dead = false
	V.CurPart, V.CurPoint, V.CurOrigin = nil, nil, nil
	V.TargetChar = nil

	local wrap = newcclosure or function(f) return f end

	local BAL = {
		SpawnOffset    = 3,
		MinChargeTime  = 0.3,
		FullChargeTime = 1,
		YVelClamp      = 14,
		VelMagCap      = 32,
	}

	local function getGravity()
		local g = math.max(0, tonumber(workspace.Gravity) or 196.2)
		return Vector3.new(0, -g * math.clamp(tonumber(V.Drop) or 0.5, 0, 1), 0)
	end

	local function getPingHalf()
		local ok, ping = pcall(function() return LP:GetNetworkPing() end)
		if ok and type(ping) == "number" and ping > 0 then
			return math.clamp(ping * 0.5, 0, 0.25)
		end
		return 0.035
	end

	local function getLatencyLead()
		local ok, ping = pcall(function() return LP:GetNetworkPing() end)
		local oneWay = (ok and type(ping) == "number" and ping > 0) and math.clamp(ping, 0.01, 0.2) or 0.05
		return math.clamp(oneWay * 1.5 + 0.04, 0.06, 0.32)
	end

	local velCache = setmetatable({}, { __mode = "k" })

	local function getSmoothedVelocity(char, hrp)
		local now = tick()
		local c = velCache[char]
		local raw
		if c and c.lastPos and now - c.time > 0.03 and now - c.time < 0.5 then
			raw = (hrp.Position - c.lastPos) / (now - c.time)
			local live = hrp.AssemblyLinearVelocity or Vector3.zero
			if raw.Magnitude > 60 then raw = live end
			local smoothed = c.velocity:Lerp(raw, 0.5)
			if smoothed.Magnitude > BAL.VelMagCap then
				smoothed = smoothed.Unit * BAL.VelMagCap
			end
			velCache[char] = { velocity = smoothed, time = now, lastPos = hrp.Position }
			return smoothed
		end
		raw = hrp.AssemblyLinearVelocity or Vector3.zero
		if raw.Magnitude > BAL.VelMagCap then raw = raw.Unit * BAL.VelMagCap end
		velCache[char] = { velocity = raw, time = now, lastPos = hrp.Position }
		return raw
	end

	local function clampVelY(v)
		return Vector3.new(v.X, math.clamp(v.Y, -BAL.YVelClamp, BAL.YVelClamp), v.Z)
	end

	local function isKillerTeam(char)
		local plr = Players:GetPlayerFromCharacter(char)
		if plr and plr.Team and plr.Team.Name == "Killer" then return true end
		if char:GetAttribute("Role") == "Killer" then return true end
		if char:GetAttribute("IsKiller") == true then return true end
		return false
	end

	local function candidates()
		local list = {}
		local camera = workspace.CurrentCamera
		if not camera then return list end
		local center = camera.ViewportSize / 2
		local myChar = LP.Character
		local myHRP = myChar and myChar:FindFirstChild("HumanoidRootPart")
		if not myHRP then return list end

		for _, plr in ipairs(Players:GetPlayers()) do
			if plr ~= LP and plr.Character and plr.Character ~= myChar then
				local char = plr.Character
				if not isKillerTeam(char) then
					local hum = char:FindFirstChildOfClass("Humanoid")
					local hrp = char:FindFirstChild("HumanoidRootPart")
					if hum and hum.Health > 0 and hrp
					   and not char:GetAttribute("Immobile")
					   and not char:GetAttribute("IsHooked")
					   and not char:GetAttribute("Knocked") then
						local dist = (hrp.Position - myHRP.Position).Magnitude
						if dist <= V.MaxRange then
							local s, onScreen = camera:WorldToViewportPoint(hrp.Position)
							if onScreen and s.Z > 0 then
								local px = (Vector2.new(s.X, s.Y) - center).Magnitude
								if (not V.FovAim) or px <= V.FOV then
									table.insert(list, {
										char = char, hrp = hrp, hum = hum,
										px = px, dist = dist,
										health = hum.Health,
									})
								end
							end
						end
					end
				end
			end
		end
		return list
	end

	local function pick(list)
		if #list == 0 then return nil end
		table.sort(list, function(a, b) return a.px < b.px end)
		local cur = V.TargetChar
		if cur then
			for _, c in ipairs(list) do
				if c.char == cur then
					if c.px <= list[1].px + 18 then return c end
					break
				end
			end
		end
		return list[1]
	end

	local tracker = { char = nil, samples = {} }

	local function trackTarget(char, hrp)
		local now = os.clock()
		if tracker.char ~= char then tracker.char, tracker.samples = char, {} end
		local smp = tracker.samples
		smp[#smp + 1] = { t = now, p = hrp.Position }
		while #smp > 2 and now - smp[1].t > 0.9 do table.remove(smp, 1) end
	end

	local function windowVelocity(smp, window)
		local last = smp[#smp]
		local first = smp[1]
		for i = #smp, 1, -1 do
			if last.t - smp[i].t >= window then first = smp[i]; break end
		end
		local dt = last.t - first.t
		if dt < 0.03 then return nil end
		return (last.p - first.p) / dt
	end

	local INTERACT_ATTR = { "repair", "generator", "heal", "unhook", "rescu", "gate", "interact", "opening", "working", "search", "chest", "sabotage", "cleanse", "totem", "pickup" }
	local INTERACT_ANIM = { "repair", "generator", "heal", "unhook", "rescue", "gate", "search", "chest", "sabotage", "cleanse", "totem", "pickup" }

	local function isInteracting(char)
		local okA, attrs = pcall(function() return char:GetAttributes() end)
		if okA and type(attrs) == "table" then
			for name, value in pairs(attrs) do
				if value == true then
					local n = string.lower(tostring(name))
					if not (n:find("^can") or n:find("^has") or n:find("^allow")) then
						for _, key in ipairs(INTERACT_ATTR) do
							if n:find(key, 1, true) then return true end
						end
					end
				end
			end
		end
		local hum = char:FindFirstChildOfClass("Humanoid")
		local animator = hum and hum:FindFirstChildOfClass("Animator")
		if animator then
			local okT, tracks = pcall(function() return animator:GetPlayingAnimationTracks() end)
			if okT and tracks then
				for _, tr in ipairs(tracks) do
					local label = ""
					pcall(function()
						label = string.lower(tostring(tr.Name) .. " " .. tostring(tr.Animation and tr.Animation.Name or ""))
					end)
					if label ~= "" then
						for _, key in ipairs(INTERACT_ANIM) do
							if label:find(key, 1, true) then return true end
						end
					end
				end
			end
		end
		return false
	end

	local function stationaryByHistory(char)
		local smp = tracker.samples
		if tracker.char ~= char or #smp < 6 then return false end
		local last = smp[#smp]
		local first
		for i = #smp, 1, -1 do
			if last.t - smp[i].t >= 0.5 then first = smp[i]; break end
		end
		if not first then return false end
		local d = last.p - first.p
		return Vector3.new(d.X, 0, d.Z).Magnitude < 0.9
	end

	-- Movement prediction adapted from the supplied NexXhub Instant script.
	-- Combines short/long position-history windows with live assembly velocity.
	local function estimateVelocity(char, hrp)
		local live = hrp.AssemblyLinearVelocity or Vector3.zero
		local liveFlat = Vector3.new(live.X, 0, live.Z)
		local smp = tracker.samples

		if tracker.char == char and #smp >= 4 then
			local vLong = windowVelocity(smp, 0.30)
			local vShort = windowVelocity(smp, 0.14)
			local vNow = windowVelocity(smp, 0.10) or vShort

			if vLong and vShort and vNow then
				local flatLong = Vector3.new(vLong.X, 0, vLong.Z)
				local flatShort = Vector3.new(vShort.X, 0, vShort.Z)
				local flatNow = Vector3.new(vNow.X, 0, vNow.Z)

				local noInput = false
				local hum = char:FindFirstChildOfClass("Humanoid")
				if hum then
					pcall(function()
						noInput = hum.MoveDirection.Magnitude < 0.05
					end)
				end

				local vel
				if flatNow.Magnitude < 1.2 and liveFlat.Magnitude < 2 then
					vel = Vector3.zero
				elseif noInput and flatShort.Magnitude < 4 and liveFlat.Magnitude < 4 then
					vel = Vector3.zero
				elseif flatShort.Magnitude < flatLong.Magnitude * 0.45
					and liveFlat.Magnitude < flatLong.Magnitude * 0.6 then
					vel = (vNow + live) * 0.5
				else
					local cosA = 1
					if flatLong.Magnitude > 1 and flatShort.Magnitude > 1 then
						cosA = flatLong.Unit:Dot(flatShort.Unit)
					end

					if cosA < 0.5 and liveFlat.Magnitude > 1
						and flatShort.Unit:Dot(liveFlat.Unit) > 0.5 then
						vel = (vNow + live) * 0.5
					else
						vel = vLong * 0.3 + vShort * 0.7
						if liveFlat.Magnitude > 2 then
							vel = vel * 0.6 + live * 0.4
						end
					end
				end

				if vel.Magnitude > BAL.VelMagCap then
					vel = vel.Unit * BAL.VelMagCap
				end
				return vel
			end
		end

		local fallback = live
		if fallback.Magnitude > BAL.VelMagCap then
			fallback = fallback.Unit * BAL.VelMagCap
		end
		return fallback
	end

	local function isAuraMode(char)
		if not char then return false end
		if char:GetAttribute("special") == true or char:GetAttribute("Aura") == true then return true end
		return char:FindFirstChild("Aura") ~= nil
	end

	local function solveThrow(targetChar, origin, chargeTime)
		local hrp = targetChar and targetChar:FindFirstChild("HumanoidRootPart")
		if not hrp then return nil end

		local dist = (hrp.Position - origin).Magnitude
		local farFactor = math.clamp((dist - 45) / 35, 0, 1)
		local baseSpeed = math.clamp(tonumber(V.SpearSpeed) or 180, 60, 180)
		local speed = baseSpeed + (math.min(150, baseSpeed) - baseSpeed) * farFactor
		local launchSpeed = math.clamp((chargeTime or BAL.FullChargeTime) * speed, 1, speed)
		local gVec = getGravity()
		local gMag = math.abs(gVec.Y)
		local latency = getPingHalf() + 0.07 + 0.07 * farFactor
		local aimPoint = hrp.Position + Vector3.new(0, 0.2, 0)

		local vel = Vector3.zero
		if V.Predict ~= false and not (isInteracting(targetChar) or stationaryByHistory(targetChar)) then
			vel = clampVelY(estimateVelocity(targetChar, hrp))
			if vel.Magnitude > BAL.VelMagCap then
				vel = vel.Unit * BAL.VelMagCap
			end
		end
		local predVel = vel * (1.1 + 0.3 * farFactor)

		local rel = aimPoint + predVel * latency - origin
		local t = math.max(0.04, rel.Magnitude / launchSpeed)
		local ballisticOK = true

		for _ = 1, 5 do
			local toTarget = aimPoint + predVel * (t + latency) - origin
			local hMag = Vector3.new(toTarget.X, 0, toTarget.Z).Magnitude
			local yOff = toTarget.Y
			local a = 0.25 * gMag * gMag
			local b = yOff * gMag - launchSpeed * launchSpeed
			local c = hMag * hMag + yOff * yOff
			local disc = b * b - 4 * a * c
			if gMag < 0.001 then
				t = math.max(0.04, toTarget.Magnitude / launchSpeed)
			elseif disc >= 0 then
				local r = (-b - math.sqrt(disc)) / (2 * a)
				if r > 0 then t = math.sqrt(r) else t = math.max(0.04, toTarget.Magnitude / launchSpeed) end
			else
				ballisticOK = false
				t = math.max(0.04, toTarget.Magnitude / launchSpeed)
				break
			end
		end

		local finalAim = aimPoint + predVel * (t + latency)
		local finalRel = finalAim - origin

		if not ballisticOK and gMag > 0.001 then
			local flat = Vector3.new(finalRel.X, 0, finalRel.Z)
			local flatDir = flat.Magnitude > 0.001 and flat.Unit or Vector3.new(0, 0, -1)
			local num = launchSpeed * launchSpeed - 2 * gMag * finalRel.Y
			local angle = num > 0 and math.atan(launchSpeed / math.sqrt(num)) or math.rad(45)
			local dir = (flatDir * math.cos(angle) + Vector3.new(0, math.sin(angle), 0)).Unit
			return dir, dir * launchSpeed, launchSpeed, finalAim
		end

		local dirVec = (finalRel - 0.5 * gVec * t * t) / t
		return dirVec.Unit, dirVec, launchSpeed, finalAim
	end

	local function isSpearActive(char)
		if not char then return false end
		local morph = char:GetAttribute("MorphedKiller")
		if morph == "Veil" or char:GetAttribute("Veil") == true then return true end
		if char:GetAttribute("spearmode") == true then return true end
		if char:GetAttribute("VeilSpearEquipped") == true then return true end
		local spear = char:FindFirstChild("Spear")
		if spear then
			local inner = spear:FindFirstChild("Spear")
			if inner and inner:IsA("BasePart") then return inner.Transparency < 0.5 end
			return true
		end
		return false
	end

	local endAttackCache, endAttackAnims, endAttackSearched = nil, nil, false

	local function ensureChargeFn()
		local char = LP.Character
		local anims = char and char:FindFirstChild("Animations")
		if not anims then return end
		if type(getgc) ~= "function" or type(getupvalues) ~= "function" then return end
		if endAttackAnims ~= anims then
			endAttackAnims, endAttackCache, endAttackSearched = anims, nil, false
		end
		if endAttackCache or endAttackSearched then return end
		endAttackSearched = true
		pcall(function()
			for _, fn in ipairs(getgc()) do
				if type(fn) == "function" and (not islclosure or islclosure(fn)) then
					if debug.info(fn, "n") == "endAttack" and getfenv(fn).script == anims then
						endAttackCache = fn
						break
					end
				end
			end
		end)
	end

	local function getChargeTime()
		if not endAttackCache then return BAL.FullChargeTime end
		local ok, ups = pcall(getupvalues, endAttackCache)
		if ok and ups then
			local isThrown = ups[2] == true
			local startTime = tonumber(ups[9]) or 0
			if isThrown and startTime > 0 then
				return math.max(BAL.MinChargeTime, workspace:GetServerTimeNow() - startTime)
			end
		end
		return BAL.FullChargeTime
	end

	local viewDelayFn = nil
	task.spawn(function()
		for _ = 1, 40 do
			if unloaded or V.Dead or viewDelayFn then return end
			pcall(function()
				local mods = ReplicatedStorage:FindFirstChild("Modules")
				local world = mods and mods:FindFirstChild("World")
				local vis = world and world:FindFirstChild("ProjectileVisualsClient")
				if vis and vis:IsA("ModuleScript") then
					local m = require(vis)
					if m and type(m.viewDelay) == "function" then viewDelayFn = m.viewDelay end
				end
			end)
			task.wait(0.25)
		end
	end)
	task.spawn(function()
		while not unloaded and not V.Dead do
			if V.Enabled then pcall(ensureChargeFn) end
			task.wait(0.5)
		end
	end)

	local TRAIL_LIFETIME = 1.8
	local function showTrail(origin, dir, speed)
		if typeof(origin) ~= "Vector3" or typeof(dir) ~= "Vector3" or dir.Magnitude < 0.01 then return end
		speed = tonumber(speed) or 180
		task.spawn(function()
			local gravity = getGravity()
			local v0 = dir.Unit * speed
			local params = RaycastParams.new()
			params.FilterType = Enum.RaycastFilterType.Exclude
			params.RespectCanCollide = true
			local ignore = {}
			if LP.Character then table.insert(ignore, LP.Character) end
			params.FilterDescendantsInstances = ignore

			local points = { origin }
			local prev = origin
			local steps, dt = 160, 0.0175
			for i = 1, steps do
				local tt = i * dt
				local nxt = origin + v0 * tt + 0.5 * gravity * tt * tt
				local delta = nxt - prev
				local stop = false
				if delta.Magnitude > 0.01 then
					local hit = workspace:Raycast(prev, delta, params)
					if hit then nxt = hit.Position; stop = true end
				end
				table.insert(points, nxt)
				prev = nxt
				if stop then break end
			end
			if #points < 2 then return end

			-- Build one continuous cubic-Bezier Beam per layer. This removes
			-- the visible joints caused by hundreds of tiny Beam instances.
			local folder = Instance.new("Folder")
			folder.Name = "NexXhub_SpearTrail"
			folder.Parent = workspace

			local terrain = workspace.Terrain
			local p0, p3 = points[1], points[#points]
			local totalTime = (#points - 1) * dt
			local quadraticControl = origin + v0 * (totalTime * 0.5)
			local control0 = p0 + (quadraticControl - p0) * (2 / 3)
			local control1 = p3 + (quadraticControl - p3) * (2 / 3)

			local function makeRightFacingFrame(position, direction)
				local right = direction.Magnitude > 0.001 and direction.Unit or Vector3.xAxis
				local referenceUp = math.abs(right:Dot(Vector3.yAxis)) > 0.98 and Vector3.xAxis or Vector3.yAxis
				local back = right:Cross(referenceUp).Unit
				local up = back:Cross(right).Unit
				return CFrame.fromMatrix(position, right, up, back)
			end

			local startAttachment = Instance.new("Attachment")
			startAttachment.Name = "TrailStart"
			startAttachment.Parent = terrain
			startAttachment.WorldCFrame = makeRightFacingFrame(p0, control0 - p0)

			local endAttachment = Instance.new("Attachment")
			endAttachment.Name = "TrailEnd"
			endAttachment.Parent = terrain
			endAttachment.WorldCFrame = makeRightFacingFrame(p3, control1 - p3)

			local cam = workspace.CurrentCamera
			local camPos = cam and cam.CFrame.Position or origin
			local k0 = math.clamp((p0 - camPos).Magnitude / 40, 1, 5)
			local k1 = math.clamp((p3 - camPos).Magnitude / 40, 1, 5)

			local function makeBeam(name, color, width0, width1, transparency, emission)
				local b = Instance.new("Beam")
				b.Name = name
				b.Attachment0, b.Attachment1 = startAttachment, endAttachment
				b.CurveSize0 = (control0 - p0).Magnitude
				b.CurveSize1 = (control1 - p3).Magnitude
				b.Color = ColorSequence.new(color)
				b.LightEmission = emission
				b.LightInfluence = 0
				b.FaceCamera = true
				b.Segments = 64
				b.Width0, b.Width1 = width0, width1
				b.Transparency = NumberSequence.new(transparency)
				b.Parent = folder
				return b
			end

			-- Two soft purple halo layers create a broad light bloom around
			-- the solid core, while the thin dark layer keeps the trail defined.
			local outerGlow = makeBeam(
				"WidePurpleLightBloom",
				Color3.fromRGB(135, 55, 255),
				3.15 * k0, 2.05 * k1, 0.62, 1
			)
			local innerGlow = makeBeam(
				"SoftPurpleInnerGlow",
				Color3.fromRGB(190, 105, 255),
				2.25 * k0, 1.48 * k1, 0.38, 1
			)
			local outline = makeBeam(
				"DarkSmoothOutline",
				Color3.fromRGB(8, 6, 14),
				1.65 * k0, 1.08 * k1, 0.08, 0.7
			)
			local beam = makeBeam(
				"ContinuousPurpleCore",
				Color3.fromRGB(205, 135, 255),
				1.55 * k0, 1.04 * k1, 0.02, 1
			)

			local start = os.clock()
			while folder.Parent and not unloaded do
				local alpha = (os.clock() - start) / TRAIL_LIFETIME
				if alpha >= 1 then break end
				local function fadeFrom(base)
					return NumberSequence.new(math.clamp(base + alpha * (1 - base), 0, 1))
				end
				outerGlow.Transparency = fadeFrom(0.62)
				innerGlow.Transparency = fadeFrom(0.38)
				outline.Transparency = fadeFrom(0.08)
				beam.Transparency = fadeFrom(0.02)
				RunService.Heartbeat:Wait()
			end
			if folder.Parent then folder:Destroy() end
			startAttachment:Destroy()
			endAttachment:Destroy()
		end)
	end

	local function applyPayload(payload, origin, dir, speed)
		payload.Origin = origin
		payload.Direction = dir
		if payload.Velocity ~= nil then payload.Velocity = dir * speed end
		if viewDelayFn then
			pcall(function() payload.ViewDelay = viewDelayFn(origin, dir) end)
		end
	end

	V.NamecallHandler = function(old, self, ...)
		local method = getnamecallmethod()
		if not V.Enabled or (method ~= "FireServer" and method ~= "fireServer") then
			return old(self, ...)
		end
		local isSpear = false
		pcall(function()
			isSpear = typeof(self) == "Instance" and string.lower(self.Name) == "spearthrow"
		end)
		if not isSpear then
			if setnamecallmethod then pcall(setnamecallmethod, method) end
			return old(self, ...)
		end
		if checkcaller and checkcaller() then
			if setnamecallmethod then pcall(setnamecallmethod, method) end
			return old(self, ...)
		end

		local args = table.pack(...)
		local trailOrigin, trailDir, trailSpeed

		pcall(function()
			local char = LP.Character
			if not char or not isSpearActive(char) then return end
			local camera = workspace.CurrentCamera
			if not camera then return end
			local payload = type(args[1]) == "table" and args[1] or nil

			local origin
			if payload and typeof(payload.Origin) == "Vector3" then
				origin = payload.Origin
			elseif typeof(args[1]) == "Vector3" and typeof(args[2]) == "Vector3" then
				origin = args[1]
			elseif typeof(args[1]) == "Vector3" and type(args[2]) == "number" and typeof(args[3]) == "Vector3" then
				origin = args[3]
			else
				origin = camera.CFrame.Position + camera.CFrame.LookVector * BAL.SpawnOffset
			end

			local speedForm = payload == nil and typeof(args[1]) == "Vector3" and type(args[2]) == "number"
			local charge = speedForm and BAL.FullChargeTime or getChargeTime()
			local target = V.TargetChar
			local redirected = false

			if target and target.Parent then
				local dir, _, speed = solveThrow(target, origin, charge)
				if dir then
					trailOrigin, trailDir, trailSpeed = origin, dir, speed
					if payload then
						local ok = pcall(applyPayload, payload, origin, dir, speed)
						if ok then redirected = true
						else
							local clone = table.clone and table.clone(payload) or nil
							if clone and pcall(applyPayload, clone, origin, dir, speed) then
								args[1] = clone
								redirected = true
							end
						end
					elseif typeof(args[1]) == "Vector3" and typeof(args[2]) == "Vector3" then
						args[1], args[2] = origin, dir
						redirected = true
					elseif speedForm then
						args[1], args[2] = dir, speed
						redirected = true
					elseif typeof(args[1]) == "Vector3" then
						args[1] = dir
						redirected = true
					end
				end
			end

			if not redirected then
				trailOrigin, trailDir, trailSpeed = nil, nil, nil
				if payload and typeof(payload.Direction) == "Vector3" then
					trailOrigin = origin
					trailDir = payload.Direction
					trailSpeed = typeof(payload.Velocity) == "Vector3" and payload.Velocity.Magnitude
						or math.clamp(charge * (tonumber(V.SpearSpeed) or 180), 1, 200)
				elseif typeof(args[1]) == "Vector3" and typeof(args[2]) == "Vector3" then
					trailOrigin, trailDir = args[1], args[2]
					trailSpeed = math.clamp(charge * (tonumber(V.SpearSpeed) or 180), 1, 200)
				end
			end
		end)

		if setnamecallmethod then pcall(setnamecallmethod, method) end
		if setnamecallmethod then pcall(setnamecallmethod, method) end
		local ret = old(self, unpack(args, 1, args.n))
		if trailOrigin then task.defer(showTrail, trailOrigin, trailDir, trailSpeed) end
		return ret
	end

	local function guiParent()
		local parent
		pcall(function() parent = (gethui and gethui()) or game:GetService("CoreGui") end)
		return parent or LP:WaitForChild("PlayerGui")
	end

	local sg = Instance.new("ScreenGui")
	sg.Name = "NexXhubSilentSpear"
	sg.ResetOnSpawn = false
	sg.IgnoreGuiInset = true
	sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	sg.Parent = guiParent()

	local targetHighlight

	local function clearTargetIndicator()
		if targetHighlight then targetHighlight:Destroy(); targetHighlight = nil end
	end

	local function showTargetIndicator(char)
		if not char or not char.Parent then
			clearTargetIndicator()
			return
		end

		if not targetHighlight or targetHighlight.Parent ~= char then
			clearTargetIndicator()
			targetHighlight = Instance.new("Highlight")
			targetHighlight.Name = "NexXhub_Veil_FOV_Target"
			targetHighlight.Adornee = char
			targetHighlight.FillColor = Color3.fromRGB(255, 35, 35)
			targetHighlight.OutlineColor = Color3.fromRGB(255, 35, 35)
			targetHighlight.FillTransparency = 0.78
			targetHighlight.OutlineTransparency = 0
			targetHighlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
			targetHighlight.Parent = char
		end
	end

	local function hideVisuals()
		clearTargetIndicator()
		pcall(State.ClearMark, "spear")
	end

	V.DestroyEsp = function()
		V.TargetChar = nil
		rawset(_G, "NexXhub_SilentVeilFOVTarget", nil)
		V.CurPart, V.CurPoint, V.CurOrigin = nil, nil, nil
		hideVisuals()
		tracker.char, tracker.samples = nil, {}
	end

	V.RenderConn = RunService.RenderStepped:Connect(function()
		if unloaded or not V.Enabled then
			rawset(_G, "NexXhub_SilentVeilFOVTarget", nil)
			if V.TargetChar then V.DestroyEsp() end
			return
		end

		local t = pick(candidates())
		local nowC = os.clock()
		if t then
			V.LastT, V.LastSeen = t, nowC
		elseif V.LastT and nowC - (V.LastSeen or 0) < 0.3 then
			local lt = V.LastT
			local lh = lt.hum
			if lt.hrp and lt.hrp.Parent and lh and lh.Parent and lh.Health > 0 then t = lt end
		end
		V.TargetChar = t and t.char or nil
		V.CurPart = t and t.hrp or nil
		rawset(_G, "NexXhub_SilentVeilFOVTarget", (t and t.px <= (tonumber(V.FOV) or 240)) and t.char or nil)

		if not (LP.Team and LP.Team.Name == "Killer") then
			rawset(_G, "NexXhub_SilentVeilFOVTarget", nil)
			hideVisuals()
			return
		end

		if V.TargetChar then
			trackTarget(V.TargetChar, t.hrp)
			-- The red marker is strictly limited to the configured FOV radius,
			-- even when FOV filtering for aim selection is switched off.
			if t.px <= (tonumber(V.FOV) or 240) then
				showTargetIndicator(V.TargetChar)
			else
				clearTargetIndicator()
			end
		else
			hideVisuals()
			tracker.char, tracker.samples = nil, {}
		end
	end)

	V.Destroy = function()
		V.Enabled = false
		V.Dead = true
		if V.RenderConn then pcall(function() V.RenderConn:Disconnect() end); V.RenderConn = nil end
		paintName(lastNamed, false)
		pcall(State.ClearMark, "spear")
		clearTargetIndicator()
		pcall(function() ring:Destroy() end)
		pcall(function() sg:Destroy() end)
		V.TargetChar = nil
		V.CurPart, V.CurPoint, V.CurOrigin = nil, nil, nil
	end

	if not V.Installed.namecall and hookmetamethod and getnamecallmethod then
		pcall(function()
			local old
			old = hookmetamethod(game, "__namecall", wrap(function(self, ...)
				local method = getnamecallmethod()
				if method == "FireServer" or method == "fireServer" then
					local fr = State.FlashRemote
					if fr and self == fr and State.FlashSetActive then
						local fa = { ... }
						pcall(State.FlashSetActive, fa[2] == true, fa[1])
						if setnamecallmethod then pcall(setnamecallmethod, method) end
					end
					if State.AntiBlindOn and not (checkcaller and checkcaller()) and State.IsKillerNow and State.IsKillerNow() then
						local blockBlind = false
						pcall(function()
							local n = string.lower(tostring(self:GetFullName()))
							if n:find("blind", 1, true) then blockBlind = true end
						end)
						if blockBlind then return nil end
						if setnamecallmethod then pcall(setnamecallmethod, method) end
					end
					local ns = State.NoSlow
					if ns and (ns.K or ns.S) and not (checkcaller and checkcaller()) then
						local block = false
						pcall(function()
							if self.Name == "Fall" and self.Parent and self.Parent.Name == "Mechanics" then
								block = true
							end
						end)
						if block then return nil end
						if setnamecallmethod then pcall(setnamecallmethod, method) end
					end
				end
				local handler = V.NamecallHandler
				if handler then return handler(old, self, ...) end
				return old(self, ...)
			end))
			V.Installed.namecall = true
		end)
	end
	V.HookOk = V.Installed.namecall == true

	return V
end)()

        local V = G.NexXhubSilentSpearV4

        -- Additive Silent Veil FOV overlay; target-selection code remains untouched.
        if V then
            V.ShowFOVCircle = V.ShowFOVCircle == true
            local overlayParent
            pcall(function()
                if type(gethui) == "function" then overlayParent = gethui() end
            end)
            overlayParent = overlayParent or LP:WaitForChild("PlayerGui")

            local oldOverlay = overlayParent:FindFirstChild("NexXhub_SilentVeil_FOV")
            if oldOverlay then oldOverlay:Destroy() end

            local overlayGui = Instance.new("ScreenGui")
            overlayGui.Name = "NexXhub_SilentVeil_FOV"
            overlayGui.ResetOnSpawn = false
            overlayGui.IgnoreGuiInset = true
            overlayGui.DisplayOrder = 20
            overlayGui.Parent = overlayParent

            local fovCircle = Instance.new("Frame")
            fovCircle.Name = "FOVCircle"
            fovCircle.AnchorPoint = Vector2.new(0.5, 0.5)
            fovCircle.Position = UDim2.fromScale(0.5, 0.5)
            fovCircle.Size = UDim2.fromOffset((tonumber(V.FOV) or 240) * 2, (tonumber(V.FOV) or 240) * 2)
            fovCircle.BackgroundTransparency = 1
            fovCircle.BorderSizePixel = 0
            fovCircle.Visible = false
            fovCircle.Parent = overlayGui

            local fovCorner = Instance.new("UICorner")
            fovCorner.CornerRadius = UDim.new(1, 0)
            fovCorner.Parent = fovCircle

            local fovStroke = Instance.new("UIStroke")
            fovStroke.Color = Color3.fromRGB(8, 6, 14)
            fovStroke.Thickness = 1.15
            fovStroke.Transparency = 0
            fovStroke.Parent = fovCircle

            local fovInner = Instance.new("Frame")
            fovInner.Name = "PurpleInnerRing"
            fovInner.AnchorPoint = Vector2.new(0.5, 0.5)
            fovInner.Position = UDim2.fromScale(0.5, 0.5)
            fovInner.Size = UDim2.new(1, -4, 1, -4)
            fovInner.BackgroundTransparency = 1
            fovInner.BorderSizePixel = 0
            fovInner.Parent = fovCircle
            Instance.new("UICorner", fovInner).CornerRadius = UDim.new(1, 0)
            local fovInnerStroke = Instance.new("UIStroke")
            fovInnerStroke.Color = Color3.fromRGB(255, 60, 80)
            fovInnerStroke.Thickness = 2.5
            fovInnerStroke.Transparency = 0
            fovInnerStroke.Parent = fovInner

            local fovRender
            fovRender = RunService.RenderStepped:Connect(function()
                if not overlayGui.Parent then
                    if fovRender then fovRender:Disconnect() end
                    return
                end
                local camera = workspace.CurrentCamera
                if camera then
                    local radius = math.clamp(tonumber(V.FOV) or 240, 30, 600)
                    fovCircle.Position = UDim2.fromOffset(
                        camera.ViewportSize.X / 2,
                        camera.ViewportSize.Y / 2
                    )
                    fovCircle.Size = UDim2.fromOffset(radius * 2, radius * 2)
                    fovCircle.Visible = V.ShowFOVCircle == true
                else
                    fovCircle.Visible = false
                end
            end)

            V.SetShowFOVCircle = function(enabled)
                V.ShowFOVCircle = enabled == true
                fovCircle.Visible = V.ShowFOVCircle
            end
            V.DestroyFOVCircle = function()
                if fovRender then fovRender:Disconnect(); fovRender = nil end
                if overlayGui then overlayGui:Destroy() end
            end
        end

        if V then
            local Settings = setmetatable({}, {
                __index = function(_, key)
                    if key == "Enabled" then return V.Enabled end
                    if key == "FOVRadius" then return V.FOV end
                    if key == "ShowFOV" then return V.FovAim end
                    if key == "TargetHighlightEnabled" then return true end
                    if key == "Priority" then return "Nearest" end
                end,
                __newindex = function(_, key, value)
                    if key == "Enabled" then
                        V.Enabled = value == true
                    elseif key == "FOVRadius" then
                        V.FOV = math.clamp(tonumber(value) or 240, 30, 600)
                    elseif key == "ShowFOV" then
                        V.FovAim = value == true
                    end
                end,
            })
            W.NexXhubSilentVeilSettings = Settings
            W.NexXhubSilentSpearSettings = V

            _G.NexXhubSilentSpearStandaloneUnload = function()
                if V then
                    V.Enabled = false
                    if type(V.Destroy) == "function" then pcall(V.Destroy) end
                end
            end
        end
    end

    -- NexXhub Silent Aim Veil V2: supplied spear module (code used as-is) with a NexXhub state/UI adapter.
    -- Isolated from Silent Veil V1: own global key, own hook state, own GUI objects.
    do
        local Players = game:GetService("Players")
        local RunService = game:GetService("RunService")
        local LP = Players.LocalPlayer
        local unloaded = false

        -- Compatibility surface required by the supplied module (marks are no-ops; module owns its visuals).
        local State = {
            Motion = {
                Regress = function(samples, now, window, minSpan)
                    if type(samples) ~= "table" or #samples < 2 then return nil end
                    local first = math.max(1, #samples - 12)
                    local sumT, sumX, sumY, sumZ, count = 0, 0, 0, 0, 0
                    for i = first, #samples do
                        local sample = samples[i]
                        if sample and sample.t and sample.p and now - sample.t <= (window or 0.25) then
                            sumT = sumT + sample.t
                            sumX = sumX + sample.p.X
                            sumY = sumY + sample.p.Y
                            sumZ = sumZ + sample.p.Z
                            count = count + 1
                        end
                    end
                    if count < 2 then return nil end
                    local meanT = sumT / count
                    local meanX, meanY, meanZ = sumX / count, sumY / count, sumZ / count
                    local denom, vx, vy, vz = 0, 0, 0, 0
                    for i = first, #samples do
                        local sample = samples[i]
                        if sample and sample.t and sample.p and now - sample.t <= (window or 0.25) then
                            local dt = sample.t - meanT
                            denom = denom + dt * dt
                            vx = vx + dt * (sample.p.X - meanX)
                            vy = vy + dt * (sample.p.Y - meanY)
                            vz = vz + dt * (sample.p.Z - meanZ)
                        end
                    end
                    if denom <= 1e-6 then return nil end
                    return Vector3.new(vx / denom, vy / denom, vz / denom)
                end,
            },
            ClearMark = function() end,
            SetMark = function() end,
        }

        if type(_G.NexXhubSilentSpearV2Unload) == "function" then
            pcall(_G.NexXhubSilentSpearV2Unload)
        end

State.SpearObj = (function()
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local G = (getgenv and getgenv()) or _G

	for _, key in ipairs({ "KinonSpearState", "KinonSpearState2", "KinonSpearState3" }) do
		if G[key] then G[key].Enabled = false end
	end

	local V = G.NexXhubSilentSpearV2
	if V and V.Destroy then pcall(V.Destroy) end
	V = V or { Installed = {} }
	V.Installed = V.Installed or {}
	G.NexXhubSilentSpearV2 = V

	V.Enabled, V.UseDeep = false, false
	V.FOV, V.MaxRange, V.FovAim = 590, 300, true
	V.SpearSpeed, V.Drop, V.Predict = 180, 0.5, true
	V.Dead = false
	V.CurPart, V.CurPoint, V.CurOrigin = nil, nil, nil
	V.TargetChar = nil

	local wrap = newcclosure or function(f) return f end

	local BAL = {
		SpawnOffset    = 3,
		MinChargeTime  = 0.3,
		FullChargeTime = 1,
		YVelClamp      = 14,
		VelMagCap      = 32,
	}

	local function getGravity()
		local g = math.max(0, tonumber(workspace.Gravity) or 196.2)
		return Vector3.new(0, -g * math.clamp(tonumber(V.Drop) or 0.5, 0, 1), 0)
	end

	local function getPingHalf()
		local ok, ping = pcall(function() return LP:GetNetworkPing() end)
		if ok and type(ping) == "number" and ping > 0 then
			return math.clamp(ping * 0.5, 0, 0.25)
		end
		return 0.035
	end

	local function getLatencyLead()
		local ok, ping = pcall(function() return LP:GetNetworkPing() end)
		local oneWay = (ok and type(ping) == "number" and ping > 0) and math.clamp(ping, 0.01, 0.2) or 0.05
		return math.clamp(oneWay * 1.5 + 0.04, 0.06, 0.32)
	end

	local velCache = setmetatable({}, { __mode = "k" })

	local function getSmoothedVelocity(char, hrp)
		local now = tick()
		local c = velCache[char]
		local raw
		if c and c.lastPos and now - c.time > 0.03 and now - c.time < 0.5 then
			raw = (hrp.Position - c.lastPos) / (now - c.time)
			local live = hrp.AssemblyLinearVelocity or Vector3.zero
			if raw.Magnitude > 60 then raw = live end
			local smoothed = c.velocity:Lerp(raw, 0.5)
			if smoothed.Magnitude > BAL.VelMagCap then
				smoothed = smoothed.Unit * BAL.VelMagCap
			end
			velCache[char] = { velocity = smoothed, time = now, lastPos = hrp.Position }
			return smoothed
		end
		raw = hrp.AssemblyLinearVelocity or Vector3.zero
		if raw.Magnitude > BAL.VelMagCap then raw = raw.Unit * BAL.VelMagCap end
		velCache[char] = { velocity = raw, time = now, lastPos = hrp.Position }
		return raw
	end

	local function clampVelY(v)
		return Vector3.new(v.X, math.clamp(v.Y, -BAL.YVelClamp, BAL.YVelClamp), v.Z)
	end

	local function isKillerTeam(char)
		local plr = Players:GetPlayerFromCharacter(char)
		if plr and plr.Team and plr.Team.Name == "Killer" then return true end
		if char:GetAttribute("Role") == "Killer" then return true end
		if char:GetAttribute("IsKiller") == true then return true end
		return false
	end

	local function candidates()
		local list = {}
		local camera = workspace.CurrentCamera
		if not camera then return list end
		local center = camera.ViewportSize / 2
		local myChar = LP.Character
		local myHRP = myChar and myChar:FindFirstChild("HumanoidRootPart")
		if not myHRP then return list end

		for _, plr in ipairs(Players:GetPlayers()) do
			if plr ~= LP and plr.Character and plr.Character ~= myChar then
				local char = plr.Character
				if not isKillerTeam(char) then
					local hum = char:FindFirstChildOfClass("Humanoid")
					local hrp = char:FindFirstChild("HumanoidRootPart")
					if hum and hum.Health > 0 and hrp
					   and not char:GetAttribute("Immobile")
					   and not char:GetAttribute("IsHooked")
					   and not char:GetAttribute("Knocked") then
						local dist = (hrp.Position - myHRP.Position).Magnitude
						if dist <= V.MaxRange then
							local s, onScreen = camera:WorldToViewportPoint(hrp.Position)
							if onScreen and s.Z > 0 then
								local px = (Vector2.new(s.X, s.Y) - center).Magnitude
								if (not V.FovAim) or px <= V.FOV then
									table.insert(list, {
										char = char, hrp = hrp, hum = hum,
										px = px, dist = dist,
										health = hum.Health,
									})
								end
							end
						end
					end
				end
			end
		end
		return list
	end

	local function pick(list)
		if #list == 0 then return nil end
		table.sort(list, function(a, b) return a.px < b.px end)
		local cur = V.TargetChar
		if cur then
			for _, c in ipairs(list) do
				if c.char == cur then
					if c.px <= list[1].px + 18 then return c end
					break
				end
			end
		end
		return list[1]
	end

	local tracker = { char = nil, samples = {} }

	local function trackTarget(char, hrp)
		local now = os.clock()
		if tracker.char ~= char then tracker.char, tracker.samples = char, {} end
		local smp = tracker.samples
		smp[#smp + 1] = { t = now, p = hrp.Position }
		while #smp > 2 and now - smp[1].t > 0.9 do table.remove(smp, 1) end
	end

	local function windowVelocity(smp, window)
		local last = smp[#smp]
		local first = smp[1]
		for i = #smp, 1, -1 do
			if last.t - smp[i].t >= window then first = smp[i]; break end
		end
		local dt = last.t - first.t
		if dt < 0.03 then return nil end
		return (last.p - first.p) / dt
	end

	local INTERACT_ATTR = { "repair", "generator", "heal", "unhook", "rescu", "gate", "interact", "opening", "working", "search", "chest", "sabotage", "cleanse", "totem", "pickup" }
	local INTERACT_ANIM = { "repair", "generator", "heal", "unhook", "rescue", "gate", "search", "chest", "sabotage", "cleanse", "totem", "pickup" }

	local function isInteracting(char)
		local okA, attrs = pcall(function() return char:GetAttributes() end)
		if okA and type(attrs) == "table" then
			for name, value in pairs(attrs) do
				if value == true then
					local n = string.lower(tostring(name))
					if not (n:find("^can") or n:find("^has") or n:find("^allow")) then
						for _, key in ipairs(INTERACT_ATTR) do
							if n:find(key, 1, true) then return true end
						end
					end
				end
			end
		end
		local hum = char:FindFirstChildOfClass("Humanoid")
		local animator = hum and hum:FindFirstChildOfClass("Animator")
		if animator then
			local okT, tracks = pcall(function() return animator:GetPlayingAnimationTracks() end)
			if okT and tracks then
				for _, tr in ipairs(tracks) do
					local label = ""
					pcall(function()
						label = string.lower(tostring(tr.Name) .. " " .. tostring(tr.Animation and tr.Animation.Name or ""))
					end)
					if label ~= "" then
						for _, key in ipairs(INTERACT_ANIM) do
							if label:find(key, 1, true) then return true end
						end
					end
				end
			end
		end
		return false
	end

	local function stationaryByHistory(char)
		local smp = tracker.samples
		if tracker.char ~= char or #smp < 6 then return false end
		local last = smp[#smp]
		local first
		for i = #smp, 1, -1 do
			if last.t - smp[i].t >= 0.5 then first = smp[i]; break end
		end
		if not first then return false end
		local d = last.p - first.p
		return Vector3.new(d.X, 0, d.Z).Magnitude < 0.9
	end

	local function estimateVelocity(char, hrp)
		if isInteracting(char) or stationaryByHistory(char) then return Vector3.zero end

		local hum = char:FindFirstChildOfClass("Humanoid")
		local live = hrp.AssemblyLinearVelocity or Vector3.zero
		local liveY = math.clamp(live.Y, -BAL.YVelClamp, BAL.YVelClamp)
		local liveFlat = Vector3.new(live.X, 0, live.Z)
		if not hum then
			if liveFlat.Magnitude < 2.5 then return Vector3.new(0, liveY, 0) end
			if liveFlat.Magnitude > BAL.VelMagCap then liveFlat = liveFlat.Unit * BAL.VelMagCap end
			return Vector3.new(liveFlat.X, liveY, liveFlat.Z)
		end

		local move = hum.MoveDirection
		local moveFlat = Vector3.new(move.X, 0, move.Z)
		local desired
		local fitV
		do
			local smpF = tracker.samples
			if tracker.char == char and #smpF >= 5 then
				fitV = State.Motion.Regress(smpF, smpF[#smpF].t, 0.18, 0.08)
			end
		end
		local fitFlat = fitV and Vector3.new(fitV.X, 0, fitV.Z) or nil
		if moveFlat.Magnitude >= 0.05 then
			local walkSpeed = math.max(0, tonumber(hum.WalkSpeed) or 16)
			local speedNow = walkSpeed
			if fitFlat then
				local along = fitFlat:Dot(moveFlat.Unit)
				if along > 1.5 then
					speedNow = math.clamp(along * 1.1, walkSpeed * 0.5, walkSpeed)
				elseif along < -1 then
					speedNow = walkSpeed * 0.8
				elseif fitFlat.Magnitude < 1.5 then
					speedNow = walkSpeed * 0.5
				end
			end
			desired = moveFlat.Unit * speedNow
		else
			if fitFlat and fitFlat.Magnitude < 2.5 then return Vector3.new(0, liveY, 0) end
			if liveFlat.Magnitude < 2.5 then return Vector3.new(0, liveY, 0) end
			local smp = tracker.samples
			local hist = tracker.char == char and #smp >= 4 and windowVelocity(smp, 0.14) or nil
			local histFlat = hist and Vector3.new(hist.X, 0, hist.Z) or nil
			if histFlat and histFlat.Magnitude < 2.5 then return Vector3.new(0, liveY, 0) end
			if histFlat and histFlat.Magnitude > 1
				and histFlat.Unit:Dot(liveFlat.Unit) < 0.45 then
				return Vector3.new(0, liveY, 0)
			end
			desired = histFlat and histFlat.Magnitude > 1 and histFlat or liveFlat
		end

		if desired.Magnitude > BAL.VelMagCap then desired = desired.Unit * BAL.VelMagCap end
		return Vector3.new(desired.X, liveY, desired.Z)
	end

	local function isAuraMode(char)
		if not char then return false end
		if char:GetAttribute("special") == true or char:GetAttribute("Aura") == true then return true end
		return char:FindFirstChild("Aura") ~= nil
	end

	local function solveThrow(targetChar, origin, chargeTime)
		local hrp = targetChar and targetChar:FindFirstChild("HumanoidRootPart")
		if not hrp then return nil end

		local dist = (hrp.Position - origin).Magnitude
		local farFactor = math.clamp((dist - 45) / 35, 0, 1)
		local baseSpeed = math.clamp(tonumber(V.SpearSpeed) or 180, 60, 180)
		local speed = baseSpeed + (math.min(150, baseSpeed) - baseSpeed) * farFactor
		local launchSpeed = math.clamp((chargeTime or BAL.FullChargeTime) * speed, 1, speed)
		local gVec = getGravity()
		local gMag = math.abs(gVec.Y)
		local latency = getPingHalf() + 0.07 + 0.07 * farFactor
		local aimPoint = hrp.Position + Vector3.new(0, 0.2, 0)

		local vel = Vector3.zero
		if V.Predict ~= false and not (isInteracting(targetChar) or stationaryByHistory(targetChar)) then
			local live = hrp.AssemblyLinearVelocity or Vector3.zero
			local smp = tracker.samples
			local obs
			if tracker.char == targetChar and #smp >= 4 then
				obs = State.Motion.Regress(smp, smp[#smp].t, 0.25, 0.1)
			end
			if obs then
				local of = Vector3.new(obs.X, 0, obs.Z)
				local lf = Vector3.new(live.X, 0, live.Z)
				if of.Magnitude < 2.5 then
					vel = Vector3.zero
				elseif lf.Magnitude > 0.5 and of:Dot(lf) / (of.Magnitude * lf.Magnitude) < 0.3 then
					vel = clampVelY(Vector3.new(obs.X, math.clamp(live.Y, -BAL.YVelClamp, BAL.YVelClamp), obs.Z))
				else
					vel = clampVelY(live)
				end
			else
				vel = clampVelY(live)
			end
			if vel.Magnitude > BAL.VelMagCap then vel = vel.Unit * BAL.VelMagCap end
		end
		local predVel = vel * (1.1 + 0.3 * farFactor)

		local rel = aimPoint + predVel * latency - origin
		local t = math.max(0.04, rel.Magnitude / launchSpeed)
		local ballisticOK = true

		for _ = 1, 5 do
			local toTarget = aimPoint + predVel * (t + latency) - origin
			local hMag = Vector3.new(toTarget.X, 0, toTarget.Z).Magnitude
			local yOff = toTarget.Y
			local a = 0.25 * gMag * gMag
			local b = yOff * gMag - launchSpeed * launchSpeed
			local c = hMag * hMag + yOff * yOff
			local disc = b * b - 4 * a * c
			if gMag < 0.001 then
				t = math.max(0.04, toTarget.Magnitude / launchSpeed)
			elseif disc >= 0 then
				local r = (-b - math.sqrt(disc)) / (2 * a)
				if r > 0 then t = math.sqrt(r) else t = math.max(0.04, toTarget.Magnitude / launchSpeed) end
			else
				ballisticOK = false
				t = math.max(0.04, toTarget.Magnitude / launchSpeed)
				break
			end
		end

		local finalAim = aimPoint + predVel * (t + latency)
		local finalRel = finalAim - origin

		if not ballisticOK and gMag > 0.001 then
			local flat = Vector3.new(finalRel.X, 0, finalRel.Z)
			local flatDir = flat.Magnitude > 0.001 and flat.Unit or Vector3.new(0, 0, -1)
			local num = launchSpeed * launchSpeed - 2 * gMag * finalRel.Y
			local angle = num > 0 and math.atan(launchSpeed / math.sqrt(num)) or math.rad(45)
			local dir = (flatDir * math.cos(angle) + Vector3.new(0, math.sin(angle), 0)).Unit
			return dir, dir * launchSpeed, launchSpeed, finalAim
		end

		local dirVec = (finalRel - 0.5 * gVec * t * t) / t
		return dirVec.Unit, dirVec, launchSpeed, finalAim
	end

	local function isSpearActive(char)
		if not char then return false end
		local morph = char:GetAttribute("MorphedKiller")
		if morph == "Veil" or char:GetAttribute("Veil") == true then return true end
		if char:GetAttribute("spearmode") == true then return true end
		if char:GetAttribute("VeilSpearEquipped") == true then return true end
		local spear = char:FindFirstChild("Spear")
		if spear then
			local inner = spear:FindFirstChild("Spear")
			if inner and inner:IsA("BasePart") then return inner.Transparency < 0.5 end
			return true
		end
		return false
	end

	local endAttackCache, endAttackAnims, endAttackSearched = nil, nil, false

	local function ensureChargeFn()
		local char = LP.Character
		local anims = char and char:FindFirstChild("Animations")
		if not anims then return end
		if type(getgc) ~= "function" or type(getupvalues) ~= "function" then return end
		if endAttackAnims ~= anims then
			endAttackAnims, endAttackCache, endAttackSearched = anims, nil, false
		end
		if endAttackCache or endAttackSearched then return end
		endAttackSearched = true
		pcall(function()
			for _, fn in ipairs(getgc()) do
				if type(fn) == "function" and (not islclosure or islclosure(fn)) then
					if debug.info(fn, "n") == "endAttack" and getfenv(fn).script == anims then
						endAttackCache = fn
						break
					end
				end
			end
		end)
	end

	local function getChargeTime()
		if not endAttackCache then return BAL.FullChargeTime end
		local ok, ups = pcall(getupvalues, endAttackCache)
		if ok and ups then
			local isThrown = ups[2] == true
			local startTime = tonumber(ups[9]) or 0
			if isThrown and startTime > 0 then
				return math.max(BAL.MinChargeTime, workspace:GetServerTimeNow() - startTime)
			end
		end
		return BAL.FullChargeTime
	end

	local viewDelayFn = nil
	task.spawn(function()
		for _ = 1, 40 do
			if unloaded or V.Dead or viewDelayFn then return end
			pcall(function()
				local mods = ReplicatedStorage:FindFirstChild("Modules")
				local world = mods and mods:FindFirstChild("World")
				local vis = world and world:FindFirstChild("ProjectileVisualsClient")
				if vis and vis:IsA("ModuleScript") then
					local m = require(vis)
					if m and type(m.viewDelay) == "function" then viewDelayFn = m.viewDelay end
				end
			end)
			task.wait(0.25)
		end
	end)
	task.spawn(function()
		while not unloaded and not V.Dead do
			if V.Enabled then pcall(ensureChargeFn) end
			task.wait(0.5)
		end
	end)

	local TRAIL_LIFETIME = 1.8
	local function showTrail(origin, dir, speed)
		if typeof(origin) ~= "Vector3" or typeof(dir) ~= "Vector3" or dir.Magnitude < 0.01 then return end
		speed = tonumber(speed) or 180
		task.spawn(function()
			local gravity = getGravity()
			local v0 = dir.Unit * speed
			local params = RaycastParams.new()
			params.FilterType = Enum.RaycastFilterType.Exclude
			params.RespectCanCollide = true
			local ignore = {}
			if LP.Character then table.insert(ignore, LP.Character) end
			params.FilterDescendantsInstances = ignore

			local points = { origin }
			local prev = origin
			local steps, dt = 80, 0.035
			for i = 1, steps do
				local tt = i * dt
				local nxt = origin + v0 * tt + 0.5 * gravity * tt * tt
				local delta = nxt - prev
				local stop = false
				if delta.Magnitude > 0.01 then
					local hit = workspace:Raycast(prev, delta, params)
					if hit then nxt = hit.Position; stop = true end
				end
				table.insert(points, nxt)
				prev = nxt
				if stop then break end
			end
			if #points < 2 then return end

			local folder = Instance.new("Folder")
			folder.Name = "KINON_SpearTrail"
			folder.Parent = workspace
			local terrain = workspace.Terrain
			local atts, beams = {}, {}
			for i, pt in ipairs(points) do
				local a = Instance.new("Attachment")
				a.Parent = terrain
				a.WorldPosition = pt
				atts[i] = a
			end
			local cam = workspace.CurrentCamera
			local camPos = cam and cam.CFrame.Position or origin
			local n = #points - 1
			for i = 1, n do
				local beam = Instance.new("Beam")
				beam.Attachment0, beam.Attachment1 = atts[i], atts[i + 1]
				beam.Color = ColorSequence.new(Color3.fromRGB(65, 155, 255))
				beam.LightEmission = 1
				beam.LightInfluence = 0
				beam.FaceCamera = true
				beam.Segments = 1
				local k0 = math.clamp((points[i] - camPos).Magnitude / 40, 1, 5)
				local k1 = math.clamp((points[i + 1] - camPos).Magnitude / 40, 1, 5)
				beam.Width0 = 0.65 * k0 * (1 - 0.5 * (i - 1) / n)
				beam.Width1 = 0.65 * k1 * (1 - 0.5 * i / n)
				beam.Transparency = NumberSequence.new(0.05)
				beam.Parent = folder
				beams[i] = beam
			end

			local start = os.clock()
			while folder.Parent and not unloaded do
				local alpha = (os.clock() - start) / TRAIL_LIFETIME
				if alpha >= 1 then break end
				local seq = NumberSequence.new(0.05 + alpha * 0.95)
				for _, beam in ipairs(beams) do beam.Transparency = seq end
				RunService.Heartbeat:Wait()
			end
			if folder.Parent then folder:Destroy() end
			for _, a in ipairs(atts) do a:Destroy() end
		end)
	end

	local function applyPayload(payload, origin, dir, speed)
		payload.Origin = origin
		payload.Direction = dir
		if payload.Velocity ~= nil then payload.Velocity = dir * speed end
		if viewDelayFn then
			pcall(function() payload.ViewDelay = viewDelayFn(origin, dir) end)
		end
	end

	V.NamecallHandler = function(old, self, ...)
		local method = getnamecallmethod()
		if not V.Enabled or (method ~= "FireServer" and method ~= "fireServer") then
			return old(self, ...)
		end
		local isSpear = false
		pcall(function()
			isSpear = typeof(self) == "Instance" and string.lower(self.Name) == "spearthrow"
		end)
		if not isSpear then
			if setnamecallmethod then pcall(setnamecallmethod, method) end
			return old(self, ...)
		end
		if checkcaller and checkcaller() then
			if setnamecallmethod then pcall(setnamecallmethod, method) end
			return old(self, ...)
		end

		local args = table.pack(...)
		local trailOrigin, trailDir, trailSpeed

		pcall(function()
			local char = LP.Character
			if not char or not isSpearActive(char) then return end
			local camera = workspace.CurrentCamera
			if not camera then return end
			local payload = type(args[1]) == "table" and args[1] or nil

			local origin
			if payload and typeof(payload.Origin) == "Vector3" then
				origin = payload.Origin
			elseif typeof(args[1]) == "Vector3" and typeof(args[2]) == "Vector3" then
				origin = args[1]
			elseif typeof(args[1]) == "Vector3" and type(args[2]) == "number" and typeof(args[3]) == "Vector3" then
				origin = args[3]
			else
				origin = camera.CFrame.Position + camera.CFrame.LookVector * BAL.SpawnOffset
			end

			local speedForm = payload == nil and typeof(args[1]) == "Vector3" and type(args[2]) == "number"
			local charge = speedForm and BAL.FullChargeTime or getChargeTime()
			local target = V.TargetChar
			local redirected = false

			if target and target.Parent then
				local dir, _, speed = solveThrow(target, origin, charge)
				if dir then
					trailOrigin, trailDir, trailSpeed = origin, dir, speed
					if payload then
						local ok = pcall(applyPayload, payload, origin, dir, speed)
						if ok then redirected = true
						else
							local clone = table.clone and table.clone(payload) or nil
							if clone and pcall(applyPayload, clone, origin, dir, speed) then
								args[1] = clone
								redirected = true
							end
						end
					elseif typeof(args[1]) == "Vector3" and typeof(args[2]) == "Vector3" then
						args[1], args[2] = origin, dir
						redirected = true
					elseif speedForm then
						args[1], args[2] = dir, speed
						redirected = true
					elseif typeof(args[1]) == "Vector3" then
						args[1] = dir
						redirected = true
					end
				end
			end

			if not redirected then
				trailOrigin, trailDir, trailSpeed = nil, nil, nil
				if payload and typeof(payload.Direction) == "Vector3" then
					trailOrigin = origin
					trailDir = payload.Direction
					trailSpeed = typeof(payload.Velocity) == "Vector3" and payload.Velocity.Magnitude
						or math.clamp(charge * (tonumber(V.SpearSpeed) or 180), 1, 200)
				elseif typeof(args[1]) == "Vector3" and typeof(args[2]) == "Vector3" then
					trailOrigin, trailDir = args[1], args[2]
					trailSpeed = math.clamp(charge * (tonumber(V.SpearSpeed) or 180), 1, 200)
				end
			end
		end)

		if setnamecallmethod then pcall(setnamecallmethod, method) end
		if setnamecallmethod then pcall(setnamecallmethod, method) end
		local ret = old(self, unpack(args, 1, args.n))
		if trailOrigin then task.defer(showTrail, trailOrigin, trailDir, trailSpeed) end
		return ret
	end

	local function guiParent()
		local parent
		pcall(function() parent = (gethui and gethui()) or game:GetService("CoreGui") end)
		return parent or LP:WaitForChild("PlayerGui")
	end

	local sg = Instance.new("ScreenGui")
	sg.Name = "KinonSilentSpear"
	sg.ResetOnSpawn = false
	sg.IgnoreGuiInset = true
	sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	sg.Parent = guiParent()

	local TARGET_COLOR = Color3.fromRGB(255, 60, 80)

	local line = Instance.new("Frame")
	line.Name = "TargetLine"
	line.AnchorPoint = Vector2.new(0.5, 0.5)
	line.BackgroundColor3 = Color3.fromRGB(65, 155, 255)
	line.BackgroundTransparency = 0.12
	line.BorderSizePixel = 0
	line.Visible = false
	line.Parent = sg

	-- Distance-scaled circular target marker.
	local marker = Instance.new("BillboardGui")
	marker.Name = "KINON_SpearCircleMarker"
	marker.AlwaysOnTop = true
	marker.LightInfluence = 0
	marker.ResetOnSpawn = false
	marker.Size = UDim2.fromOffset(48, 48)
	marker.Enabled = false
	local markerColor = Color3.fromRGB(65, 155, 255)
	local markerCircle = Instance.new("Frame")
	markerCircle.Name = "Circle"
	markerCircle.AnchorPoint = Vector2.new(0.5, 0.5)
	markerCircle.Position = UDim2.fromScale(0.5, 0.5)
	markerCircle.Size = UDim2.fromScale(1, 1)
	markerCircle.BackgroundTransparency = 1
	markerCircle.BorderSizePixel = 0
	markerCircle.Parent = marker
	local markerRound = Instance.new("UICorner")
	markerRound.CornerRadius = UDim.new(1, 0)
	markerRound.Parent = markerCircle
	local markerStroke = Instance.new("UIStroke")
	markerStroke.Color = markerColor
	markerStroke.Thickness = 2
	markerStroke.Transparency = 0.05
	markerStroke.Parent = markerCircle

	-- Compact single-panel target tracker.
	-- Mini target tracker styled after the reference: ping in the outer panel,
	-- with a compact framed target card underneath.
	local trackerPanel = Instance.new("Frame")
	trackerPanel.Name = "VeilV2TargetTracker"
	trackerPanel.AnchorPoint = Vector2.new(0.5, 0)
	trackerPanel.Position = UDim2.new(0.5, 0, 0, 8)
	trackerPanel.Size = UDim2.fromOffset(190, 67)
	trackerPanel.BackgroundColor3 = Color3.fromRGB(8, 12, 20)
	trackerPanel.BackgroundTransparency = 0.38
	trackerPanel.BorderSizePixel = 0
	trackerPanel.Visible = false
	trackerPanel.Parent = sg
	local trackerRound = Instance.new("UICorner")
	trackerRound.CornerRadius = UDim.new(0, 13)
	trackerRound.Parent = trackerPanel
	local trackerStroke = Instance.new("UIStroke")
	trackerStroke.Color = markerColor
	trackerStroke.Transparency = 0.18
	trackerStroke.Thickness = 1
	trackerStroke.Parent = trackerPanel

	local trackerPing = Instance.new("TextLabel")
	trackerPing.Name = "PingValue"
	trackerPing.BackgroundTransparency = 1
	trackerPing.Position = UDim2.fromOffset(6, 1)
	trackerPing.Size = UDim2.fromOffset(58, 12)
	trackerPing.Font = Enum.Font.GothamBold
	trackerPing.Text = "-- ms"
	trackerPing.TextColor3 = Color3.fromRGB(229, 198, 108)
	trackerPing.TextSize = 8
	trackerPing.TextXAlignment = Enum.TextXAlignment.Left
	trackerPing.Parent = trackerPanel

	local targetCard = Instance.new("Frame")
	targetCard.Name = "TargetCard"
	targetCard.Position = UDim2.fromOffset(4, 14)
	targetCard.Size = UDim2.new(1, -8, 1, -18)
	targetCard.BackgroundColor3 = Color3.fromRGB(11, 20, 35)
	targetCard.BackgroundTransparency = 0.32
	targetCard.BorderSizePixel = 0
	targetCard.Parent = trackerPanel
	local targetCardRound = Instance.new("UICorner")
	targetCardRound.CornerRadius = UDim.new(0, 9)
	targetCardRound.Parent = targetCard
	local targetCardStroke = Instance.new("UIStroke")
	targetCardStroke.Color = markerColor
	targetCardStroke.Transparency = 0.2
	targetCardStroke.Thickness = 0.8
	targetCardStroke.Parent = targetCard

	local trackerAvatar = Instance.new("ImageLabel")
	trackerAvatar.Name = "TargetAvatar"
	trackerAvatar.BackgroundColor3 = Color3.fromRGB(28, 38, 54)
	trackerAvatar.BorderSizePixel = 0
	trackerAvatar.Position = UDim2.fromOffset(4, 2)
	trackerAvatar.Size = UDim2.fromOffset(23, 23)
	trackerAvatar.Image = ""
	trackerAvatar.ScaleType = Enum.ScaleType.Crop
	trackerAvatar.Parent = targetCard
	local avatarRound = Instance.new("UICorner")
	avatarRound.CornerRadius = UDim.new(0, 23)
	avatarRound.Parent = trackerAvatar

	local trackerTitle = Instance.new("TextLabel")
	trackerTitle.Name = "TargetName"
	trackerTitle.BackgroundTransparency = 1
	trackerTitle.Position = UDim2.fromOffset(32, 3)
	trackerTitle.Size = UDim2.new(1, -38, 0, 19)
	trackerTitle.Font = Enum.Font.GothamBold
	trackerTitle.Text = "TARGET"
	trackerTitle.TextColor3 = Color3.fromRGB(235, 245, 255)
	trackerTitle.TextSize = 9
	trackerTitle.TextXAlignment = Enum.TextXAlignment.Left
	trackerTitle.TextTruncate = Enum.TextTruncate.AtEnd
	trackerTitle.Parent = targetCard

	local function makeTrackerStatus(name, xScale, widthScale, fillColor, textColor, initialText)
		local cell = Instance.new("Frame")
		cell.Name = name .. "Box"
		cell.Position = UDim2.new(xScale, 0, 0, 27)
		cell.Size = UDim2.new(widthScale, -2, 0, 14)
		cell.BackgroundColor3 = fillColor
		cell.BackgroundTransparency = 0.08
		cell.BorderSizePixel = 0
		cell.Parent = targetCard
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 4)
		corner.Parent = cell
		local label = Instance.new("TextLabel")
		label.Name = name .. "Value"
		label.BackgroundTransparency = 1
		label.Size = UDim2.fromScale(1, 1)
		label.Font = Enum.Font.GothamBold
		label.Text = initialText
		label.TextColor3 = textColor
		label.TextSize = 7
		label.TextXAlignment = Enum.TextXAlignment.Center
		label.TextTruncate = Enum.TextTruncate.AtEnd
		label.Parent = cell
		return label
	end
	local trackerLocked = makeTrackerStatus("Status", 0, 0.34, Color3.fromRGB(43, 20, 24), Color3.fromRGB(255, 125, 140), "LOCKED")
	local trackerDistance = makeTrackerStatus("Distance", 0.34, 0.34, Color3.fromRGB(23, 40, 62), Color3.fromRGB(140, 197, 244), "-- STUDS")
	local trackerHealth = makeTrackerStatus("Health", 0.68, 0.32, Color3.fromRGB(43, 20, 24), Color3.fromRGB(255, 125, 140), "--% HP")

	local lastAvatarUserId = nil
	local function updateTrackerAvatar(targetPlayer)
		local userId = targetPlayer and targetPlayer.UserId or nil
		if userId == lastAvatarUserId then return end
		lastAvatarUserId = userId
		trackerAvatar.Image = ""
		if not userId then return end
		task.spawn(function()
			local ok, image = pcall(function()
				return Players:GetUserThumbnailAsync(userId, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size100x100)
			end)
			if ok and lastAvatarUserId == userId then
				trackerAvatar.Image = image
			end
		end)
	end

	local hiddenTargetTag, hiddenTargetTagWasEnabled = nil, nil

	local lastNamed = nil
	local function paintName(char, on)
		if not char then return end
		pcall(function()
			local bb = char:FindFirstChild("PE_Text")
			local box = bb and bb:FindFirstChild("Box")
			local row = box and box:FindFirstChild("NameRow")
			local lbl = row and row:FindFirstChild("NameText")
			if lbl then
				lbl.TextColor3 = on and TARGET_COLOR or Color3.fromRGB(240, 240, 248)
			end
		end)
	end

	local function restoreTargetTag()
		if hiddenTargetTag and hiddenTargetTag.Parent then
			pcall(function() hiddenTargetTag.Enabled = hiddenTargetTagWasEnabled ~= false end)
		end
		hiddenTargetTag, hiddenTargetTagWasEnabled = nil, nil
	end

	local function hideVisuals()
		pcall(function() line.Visible = false end)
		pcall(function() trackerPanel.Visible = false end)
		lastAvatarUserId = nil
		restoreTargetTag()
		pcall(State.ClearMark, "spear")
		pcall(function() marker.Enabled = false; marker.Adornee = nil; marker.Parent = nil end)
	end

	V.DestroyEsp = function()
		paintName(lastNamed, false)
		lastNamed = nil
		V.TargetChar = nil
		V.CurPart, V.CurPoint, V.CurOrigin = nil, nil, nil
		hideVisuals()
		tracker.char, tracker.samples = nil, {}
	end

	V.RenderConn = RunService.RenderStepped:Connect(function()
		if unloaded or not V.Enabled then
			if V.TargetChar or line.Visible or marker.Enabled then V.DestroyEsp() end
			return
		end

		local t = pick(candidates())
		local nowC = os.clock()
		if t then
			V.LastT, V.LastSeen = t, nowC
		elseif V.LastT and nowC - (V.LastSeen or 0) < 0.3 then
			local lt = V.LastT
			local lh = lt.hum
			if lt.hrp and lt.hrp.Parent and lh and lh.Parent and lh.Health > 0 then t = lt end
		end
		V.TargetChar = t and t.char or nil
		V.CurPart = t and t.hrp or nil
		if not (LP.Team and LP.Team.Name == "Killer") then
			paintName(lastNamed, false)
			lastNamed = nil
			hideVisuals()
			return
		end
		if V.TargetChar ~= lastNamed then
			paintName(lastNamed, false)
			restoreTargetTag()
			paintName(V.TargetChar, true)
			lastNamed = V.TargetChar
		end

		if V.TargetChar then
			local hrp = t.hrp
			trackTarget(V.TargetChar, hrp)
			pcall(State.SetMark, "spear", V.TargetChar, TARGET_COLOR)

			local targetPlayer = Players:GetPlayerFromCharacter(V.TargetChar)
			local targetName = targetPlayer and targetPlayer.DisplayName or V.TargetChar.Name
			local distance = t.dist or ((hrp.Position - (LP.Character and LP.Character:FindFirstChild("HumanoidRootPart") and LP.Character.HumanoidRootPart.Position or hrp.Position)).Magnitude)
			trackerTitle.Text = targetName
			updateTrackerAvatar(targetPlayer)
			local healthPercent = math.floor(math.clamp((t.health / math.max(t.hum.MaxHealth, 1)) * 100, 0, 100))
			local pingMs = 0
			pcall(function()
				local network = game:GetService("Stats"):FindFirstChild("Network")
				local serverStats = network and network:FindFirstChild("ServerStatsItem")
				local dataPing = serverStats and serverStats:FindFirstChild("Data Ping")
				if dataPing then pingMs = tonumber(dataPing:GetValue()) or 0 end
			end)
			if pingMs <= 0 then
				pcall(function() pingMs = (LP:GetNetworkPing() or 0) * 1000 end)
			end
			pingMs = math.clamp(math.floor(pingMs + 0.5), 0, 999)
			trackerPing.Text = tostring(pingMs) .. " ms"
			trackerDistance.Text = string.format("%d STUDS", math.floor(distance + 0.5))
			trackerHealth.Text = string.format("%d%% HP", healthPercent)
			if pingMs <= 60 then
				trackerPing.TextColor3 = Color3.fromRGB(255, 130, 145)
			elseif pingMs <= 200 then
				trackerPing.TextColor3 = Color3.fromRGB(229, 198, 108)
			else
				trackerPing.TextColor3 = Color3.fromRGB(255, 90, 90)
			end
			trackerPanel.Visible = true

			-- Avoid drawing the old overhead ESP tag on top of the new screen tracker.
			local oldTag = V.TargetChar:FindFirstChild("PE_Text")
			if oldTag and oldTag ~= hiddenTargetTag then
				restoreTargetTag()
				hiddenTargetTag, hiddenTargetTagWasEnabled = oldTag, oldTag.Enabled
				oldTag.Enabled = false
			end

			local markerSize = math.clamp(42 + distance * 0.045, 42, 68)
			marker.Size = UDim2.fromOffset(markerSize, markerSize)
			if marker.Adornee ~= hrp or marker.Parent ~= hrp then
				marker.Parent = hrp
				marker.Adornee = hrp
			end
			marker.Enabled = true

			local cam = workspace.CurrentCamera
			local sp, on = cam:WorldToViewportPoint(hrp.Position)
			if on and sp.Z > 0 then
				local vp = cam.ViewportSize
				local from = Vector2.new(vp.X / 2, vp.Y)
				local to = Vector2.new(sp.X, sp.Y)
				local d = to - from
				line.Size = UDim2.fromOffset(d.Magnitude, 1.5)
				line.Position = UDim2.fromOffset((from.X + to.X) / 2, (from.Y + to.Y) / 2)
				line.Rotation = math.deg(math.atan2(d.Y, d.X))
				line.Visible = true
			else
				line.Visible = false
			end
		else
			hideVisuals()
			tracker.char, tracker.samples = nil, {}
		end
	end)

	V.Destroy = function()
		V.Enabled = false
		V.Dead = true
		if V.RenderConn then pcall(function() V.RenderConn:Disconnect() end); V.RenderConn = nil end
		paintName(lastNamed, false)
		restoreTargetTag()
		pcall(State.ClearMark, "spear")
		pcall(function() marker:Destroy() end)
		pcall(function() sg:Destroy() end)
		V.TargetChar = nil
		V.CurPart, V.CurPoint, V.CurOrigin = nil, nil, nil
	end

	if not V.Installed.namecall and hookmetamethod and getnamecallmethod then
		pcall(function()
			local old
			old = hookmetamethod(game, "__namecall", wrap(function(self, ...)
				local method = getnamecallmethod()
				if method == "FireServer" or method == "fireServer" then
					local fr = State.FlashRemote
					if fr and self == fr and State.FlashSetActive then
						local fa = { ... }
						pcall(State.FlashSetActive, fa[2] == true, fa[1])
						if setnamecallmethod then pcall(setnamecallmethod, method) end
					end
					if State.AntiBlindOn and not (checkcaller and checkcaller()) and State.IsKillerNow and State.IsKillerNow() then
						local blockBlind = false
						pcall(function()
							local n = string.lower(tostring(self:GetFullName()))
							if n:find("blind", 1, true) then blockBlind = true end
						end)
						if blockBlind then return nil end
						if setnamecallmethod then pcall(setnamecallmethod, method) end
					end
					local ns = State.NoSlow
					if ns and (ns.K or ns.S) and not (checkcaller and checkcaller()) then
						local block = false
						pcall(function()
							if self.Name == "Fall" and self.Parent and self.Parent.Name == "Mechanics" then
								block = true
							end
						end)
						if block then return nil end
						if setnamecallmethod then pcall(setnamecallmethod, method) end
					end
				end
				local handler = V.NamecallHandler
				if handler then return handler(old, self, ...) end
				return old(self, ...)
			end))
			V.Installed.namecall = true
		end)
	end
	V.HookOk = V.Installed.namecall == true

	return V
end)()

        local G = (getgenv and getgenv()) or _G
        local V = State.SpearObj

        if V then
            W.NexXhubSilentVeilV2Settings = V
            _G.NexXhubSilentSpearV2Unload = function()
                V.Enabled = false
                if type(V.Destroy) == "function" then pcall(V.Destroy) end
            end
        end
    end

    -- NexXhub Dash Lock module loader, invoked only when enabled by the user.
                -- Dash Lock module is also loaded only on demand; failures leave the toggle off.
            local dashLockModule = nil
            local function GetDashLockModule()
                if dashLockModule then return dashLockModule end
                if type(loadstring) ~= "function" then return nil, "loadstring tidak tersedia pada executor ini" end
                local ok, result = pcall(function()
                    local source = game:HttpGet("https://pastefy.app/Pu94U00g/raw")
                    local compile = loadstring(source)
                    assert(type(compile) == "function", "gagal compile Dash Lock")
                    return compile()
                end)
                if not ok or type(result) ~= "table" then
                    return nil, tostring(result or "module Dash Lock tidak valid")
                end
                dashLockModule = result
                return dashLockModule
            end
            local dashLockState = false
            local function SetDashLock(enabled)
                enabled = enabled == true
                if enabled == dashLockState then return end
                if enabled then
                    local module, err = GetDashLockModule()
                    if not module then
                        VD_Notify("Dash Lock", "Gagal memuat: " .. tostring(err), 4)
                        dashLockState = false
                        VD.DashLockEnabled = false
                        return
                    end
                    local ok = pcall(function()
                        assert(type(module.Enable) == "function", "module tidak memiliki Enable()")
                        module.Enable()
                    end)
                    if not ok then
                        VD_Notify("Dash Lock", "Module gagal diaktifkan.", 3)
                        VD.DashLockEnabled = false
                        dashLockState = false
                        return
                    end
                    dashLockState = true
                    VD.DashLockEnabled = true
                    VD_Notify("Dash Lock", "Enabled — klik kanan untuk lock", 3)
                else
                    if dashLockModule then
                        pcall(function() if type(dashLockModule.HideGUI) == "function" then dashLockModule.HideGUI() end end)
                        pcall(function() if type(dashLockModule.Disable) == "function" then dashLockModule.Disable() end end)
                    end
                    dashLockState = false
                    VD.DashLockEnabled = false
                    VD_Notify("Dash Lock", "Disabled", 2)
                end
            end

    -- Auto Kill All: existing target-follow and BasicAttack remote behavior.
    local AutoKillAll = false
    local KillAllTarget = nil
    local function getClosestSurvivor(range, minHealth)
        local root = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
        if not root then return nil end
        local closest, shortest = nil, range or math.huge
        for _, plr in ipairs(Players:GetPlayers()) do
            if plr ~= LocalPlayer and plr.Character and TeamIs(plr, "Survivor") then
                local hum = plr.Character:FindFirstChildOfClass("Humanoid")
                local hrp = plr.Character:FindFirstChild("HumanoidRootPart")
                if hum and hrp and hum.Health > (minHealth or 30) then
                    local d = (hrp.Position - root.Position).Magnitude
                    if d <= shortest then shortest, closest = d, plr end
                end
            end
        end
        return closest
    end
    local function updateAutoKillAll()
        if not AutoKillAll or GetRole() ~= "Killer" then KillAllTarget = nil; return end
        local root = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
        if not root then return end
        local tChar = KillAllTarget and KillAllTarget.Character
        local hum = tChar and tChar:FindFirstChildOfClass("Humanoid")
        if not KillAllTarget or not tChar or not tChar.Parent or not hum or hum.Health <= 35 then
            KillAllTarget = getClosestSurvivor(math.huge, 30)
            tChar = KillAllTarget and KillAllTarget.Character
        end
        if not tChar then return end
        local targetRoot = tChar:FindFirstChild("HumanoidRootPart")
        if targetRoot then
            local targetPos = targetRoot.Position + targetRoot.AssemblyLinearVelocity * 0.15
            local behind = targetRoot.CFrame.LookVector * -3
            root.CFrame = CFrame.new(targetPos + behind, targetPos)
        end
        local remotes = ReplicatedStorage:FindFirstChild("Remotes")
        local attacks = remotes and remotes:FindFirstChild("Attacks")
        local basic = attacks and attacks:FindFirstChild("BasicAttack")
        if basic then pcall(function() basic:FireServer(false) end) end
    end

    local veilSection = CreateSection(KillerTab, "SILENT VEIL SPEAR AIM", false)
    local veilSettings = W.NexXhubSilentVeilSettings
    if veilSettings then
        local kinon = W.NexXhubSilentSpearSettings
        -- Hidden defaults: target highlight/lock stays enabled and target priority stays Nearest.
        veilSettings.Priority = "Nearest"

        CreateToggle(veilSection, "Enable Veil", veilSettings.Enabled, function(v)
            veilSettings.Enabled = v == true
            if v then
                veilSettings.Priority = "Nearest"
            end
        end)
        CreateToggle(veilSection, "FOV Check", veilSettings.ShowFOV, function(v) veilSettings.ShowFOV = v == true end)
        CreateToggle(veilSection, "Show FOV", false, function(v)
            if kinon and type(kinon.SetShowFOVCircle) == "function" then
                kinon.SetShowFOVCircle(v == true)
            end
        end)
        CreateSlider(veilSection, "FOV Size", 30, 600, veilSettings.FOVRadius, " px", function(v) veilSettings.FOVRadius = math.clamp(tonumber(v) or 240, 30, 600) end, 0)
        CreateSlider(veilSection, "Max Range", 50, 1000, kinon.MaxRange, " studs", function(v) kinon.MaxRange = math.clamp(tonumber(v) or 500, 50, 1000) end, 0)
        CreateSlider(veilSection, "Shot Speed", 60, 180, kinon.SpearSpeed, "", function(v) kinon.SpearSpeed = math.clamp(tonumber(v) or 180, 60, 180) end, 0)
        CreateSlider(veilSection, "Shot Drop", 0, 1, kinon.Drop, "", function(v) kinon.Drop = math.clamp(tonumber(v) or 0.5, 0, 1) end, 2)
        CreateToggle(veilSection, "Aim Prediction", kinon.Predict, function(v) kinon.Predict = v == true end)
    end

    -- SILENT AIM VEIL V2 (supplied spear module) sits directly below Silent Veil.
    local veil2Section = CreateSection(KillerTab, "SILENT AIM VEIL V2", false)
    local veil2 = W.NexXhubSilentVeilV2Settings
    if veil2 then
        -- Every control writes straight into the spear module's own settings (V.*); defaults are read from it.
        CreateToggle(veil2Section, "Enable Silent Aim", veil2.Enabled, function(v) veil2.Enabled = v end)
        CreateToggle(veil2Section, "Enable FOV Filter", veil2.FovAim, function(v) veil2.FovAim = v end)
        CreateSlider(veil2Section, "FOV Radius", 30, 600, veil2.FOV, " px", function(v) veil2.FOV = v end, 0)
        CreateSlider(veil2Section, "Maximum Target Distance", 50, 1000, veil2.MaxRange, " studs", function(v) veil2.MaxRange = v end, 0)
        CreateSlider(veil2Section, "Spear Velocity", 60, 180, veil2.SpearSpeed, "", function(v) veil2.SpearSpeed = v end, 0)
        CreateSlider(veil2Section, "Spear Drop Compensation", 0, 1, veil2.Drop, "", function(v) veil2.Drop = v end, 2)
        CreateToggle(veil2Section, "Enable Target Prediction", veil2.Predict, function(v) veil2.Predict = v end)
    end

    -- Silent Aim Butcher integration (core logic preserved; NexXhub toggle replaces standalone UI).
    do
    local Players = game:GetService("Players")
    local RunService = game:GetService("RunService")
    local UserInputService = game:GetService("UserInputService")
    local CollectionService = game:GetService("CollectionService")
    local Teams = game:GetService("Teams")
    local LocalPlayer = Players.LocalPlayer


    local ChainCfg = {
        Enabled = false,
        Debug = true,
        Range = 50,
        Speed = 140,
        PredMultiplier = 1.0,
        Prediction = true,
        Highlight = true,
        AimHeightOffset = 0.5,
        HookOK = false,
    }


    local function chainLog(msg)
        if ChainCfg.Debug then print("[ChainAim] " .. tostring(msg)) end
    end


    -- ========== UTIL ==========
    local velCache = setmetatable({}, {__mode = "k"})
    local function getSmoothVel(hrp)
        if not hrp then return Vector3.zero end
        local raw = hrp.AssemblyLinearVelocity or hrp.Velocity or Vector3.zero
        local flat = Vector3.new(raw.X, 0, raw.Z)
        if flat.Magnitude > 50 then flat = flat.Unit * 50 end
        local cache = velCache[hrp]
        if not cache then
            velCache[hrp] = {v = flat}
            return flat
        end
        local lerped = cache.v:Lerp(flat, 0.5)
        if lerped.Magnitude < 0.5 then lerped = Vector3.zero end
        cache.v = lerped
        return lerped
    end


    local function CanLatch(char)
        if not char or not char.Parent then return false end
        local hum = char:FindFirstChildOfClass("Humanoid")
        if not hum or hum.Health <= 0 then return false end
        if char:GetAttribute("Knocked") then return false end
        if char:GetAttribute("IsHooked") or char:GetAttribute("IsCarried") or char:GetAttribute("IsCarrying") then return false end
        if char:GetAttribute("Trapped") then return false end
        return true
    end


    local function IsSurvivor(plr)
        if plr == LocalPlayer then return false end
        local team = plr.Team
        if team then
            local n = team.Name:lower()
            for _, p in ipairs({"killer","murderer","hunter","assassin","slasher","psycho","enemy"}) do
                if n:find(p, 1, true) then return false end
            end
            return true
        end
        return #Teams:GetTeams() > 0
    end


    -- ========== TARGET ==========
    local function GetChainTarget()
        local myChar = LocalPlayer.Character
        if not myChar then return nil end
        local myRoot = myChar:FindFirstChild("HumanoidRootPart")
        if not myRoot then return nil end


        local bestTarget, bestDist = nil, ChainCfg.Range
        local function check(char)
            if not char or char == myChar then return end
            if not CanLatch(char) then return end
            local root = char:FindFirstChild("HumanoidRootPart")
            if not root then return end
            local d = (root.Position - myRoot.Position).Magnitude
            if d <= ChainCfg.Range and d < bestDist then
                bestDist = d; bestTarget = root
            end
        end
        for _, plr in ipairs(Players:GetPlayers()) do
            if IsSurvivor(plr) then check(plr.Character) end
        end
        for _, bot in ipairs(CollectionService:GetTagged("SurvivorBot")) do
            check(bot)
        end
        return bestTarget
    end


    -- ========== HIGHLIGHT (putih) ==========
    local ChainHighlight = Instance.new("Highlight")
    ChainHighlight.Name = "N3K0P01_ChainAimHighlight"
    ChainHighlight.FillColor = Color3.fromRGB(255, 255, 255)
    ChainHighlight.OutlineColor = Color3.fromRGB(255, 255, 255)
    ChainHighlight.FillTransparency = 0.6
    ChainHighlight.OutlineTransparency = 0
    ChainHighlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
    ChainHighlight.Adornee = nil
    ChainHighlight.Parent = workspace.CurrentCamera


    task.spawn(function()
        while ChainHighlight and ChainHighlight.Parent do
            if ChainCfg.Enabled and ChainCfg.Highlight then
                local t = GetChainTarget()
                ChainHighlight.Adornee = t and t.Parent or nil
            else
                ChainHighlight.Adornee = nil
            end
            RunService.RenderStepped:Wait()
        end
    end)


    -- ========== REDIRECT LOGIC ==========
    local function TryRedirect(args)
        local target = GetChainTarget()
        if not target then return false end
        local char = LocalPlayer.Character
        local head = char and char:FindFirstChild("Head")
        if not head then return false end


        local origin = head.Position
        local aimPoint = target.Position + Vector3.new(0, ChainCfg.AimHeightOffset, 0)


        if ChainCfg.Prediction and ChainCfg.PredMultiplier > 0 then
            local vel = getSmoothVel(target)
            local dist = (aimPoint - origin).Magnitude
            local travelTime = dist / math.max(ChainCfg.Speed, 1)
            travelTime = math.min(travelTime, 0.8)
            local leadVec = vel * travelTime * ChainCfg.PredMultiplier
            aimPoint = aimPoint + leadVec
        end


        local dirVec = aimPoint - origin
        local dist = dirVec.Magnitude
        if dist < 0.001 then return false end
        local dir = dirVec.Unit


        chainLog(string.format("dir set | dist=%.1f | spd=%d", dist, ChainCfg.Speed))


        if typeof(args[1]) == "Vector3" then
            args[1] = dir
            return true
        end
        if type(args[3]) == "table" then
            if typeof(args[3].Origin) == "Vector3" then
                args[3].Origin = origin
            end
            if typeof(args[3].Direction) == "Vector3" then
                args[3].Direction = dir
                return true
            end
        end
        return false
    end


    -- ========== INSTALL HOOK ==========
    local function InstallChainHook()
        if ChainCfg.HookOK then return true end
        if type(hookmetamethod) ~= "function" or type(getnamecallmethod) ~= "function" then
            return false
        end
        local wrap = newcclosure or function(f) return f end
        local oldNamecall
        oldNamecall = hookmetamethod(game, "__namecall", wrap(function(self, ...)
            local method = getnamecallmethod()
            if method == "FireServer"
               and typeof(self) == "Instance"
               and self.ClassName == "RemoteEvent"
               and self.Name == "ChainThrow"
               and ChainCfg.Enabled then
                local args = table.pack(...)
                local ok, changed = pcall(TryRedirect, args)
                if ok and changed then
                    if setnamecallmethod then setnamecallmethod(method) end
                    return oldNamecall(self, table.unpack(args, 1, args.n))
                end
            end
            if setnamecallmethod then setnamecallmethod(method) end
            return oldNamecall(self, ...)
        end))
        ChainCfg.HookOK = true
        return true
    end

        local function setEnabled(state)
            ChainCfg.Enabled = state == true
            if ChainCfg.Enabled and not ChainCfg.HookOK then
                InstallChainHook()
            end
            print("[ChainAim]", ChainCfg.Enabled and "Enabled" or "Disabled")
        end

        local butcherSection = CreateSection(KillerTab, "SILENT AIM BUTCHER", false) -- Separate groupbox directly below Silent Veil.
        CreateToggle(butcherSection, "Enable Silent Aim Butcher", ChainCfg.Enabled, function(v)
            setEnabled(v)
        end)
        CreateToggle(butcherSection, "Prediction", ChainCfg.Prediction, function(v)
            ChainCfg.Prediction = v == true
        end)
        CreateSlider(butcherSection, "Prediction Multiplier", 0, 3, ChainCfg.PredMultiplier, "x", function(v)
            ChainCfg.PredMultiplier = math.clamp(tonumber(v) or 1.0, 0, 3)
        end, 1)
        CreateSlider(butcherSection, "Target Range", 10, 200, ChainCfg.Range, " studs", function(v)
            ChainCfg.Range = math.clamp(tonumber(v) or 50, 10, 200)
        end, 0)
        CreateSlider(butcherSection, "Projectile Speed", 50, 300, ChainCfg.Speed, "", function(v)
            ChainCfg.Speed = math.clamp(tonumber(v) or 140, 50, 300)
        end, 0)
        CreateToggle(butcherSection, "Target Highlight", ChainCfg.Highlight, function(v)
            ChainCfg.Highlight = v == true
            if not ChainCfg.Highlight then ChainHighlight.Adornee = nil end
        end)
        CreateSlider(butcherSection, "Aim Height Offset", -2, 3, ChainCfg.AimHeightOffset, " studs", function(v)
            ChainCfg.AimHeightOffset = math.clamp(tonumber(v) or 0.5, -2, 3)
        end, 1)

        UserInputService.InputBegan:Connect(function(input, processed)
            if processed then return end
            if input.KeyCode == Enum.KeyCode.H then
                setEnabled(not ChainCfg.Enabled)
            end
        end)

        task.spawn(function() pcall(InstallChainHook) end)

        _G.N3K0P01_ChainAim = ChainCfg
        _G.N3K0P01_ChainAim_SetEnabled = setEnabled
        _G.N3K0P01_ChainAim_Destroy = function()
            ChainCfg.Enabled = false
            ChainHighlight.Adornee = nil
            if ChainHighlight then pcall(function() ChainHighlight:Destroy() end) end
            print("[ChainAim] Destroyed")
        end
    end

    local dashSection = CreateSection(KillerTab, "DASH LOCK (HIDDEN)", false)
    CreateToggle(dashSection, "Dash Lock (Hidden)", false, function(v) SetDashLock(v) end)
    UserInputService.InputBegan:Connect(function(input, processed)
        if processed or UserInputService:GetFocusedTextBox() then return end
        if input.KeyCode == Enum.KeyCode.V then SetDashLock(not dashLockState) end
    end)

    local spearSection = CreateSection(KillerTab, "SPEAR AIMBOT", false)
    CreateToggle(spearSection, "Enable Spear Aimbot", false, function(v)
        if W.SpearAimbot_SetEnabled then W.SpearAimbot_SetEnabled(v) end
    end)
    CreateSlider(spearSection, "Spear Gravity", 10, 200, tonumber(VD.SPEAR_Gravity) or 50, "", function(v)
        if W.SpearAimbot_SetGravity then W.SpearAimbot_SetGravity(v) end
    end, 0)
    CreateSlider(spearSection, "Spear Speed", 50, 300, tonumber(VD.SPEAR_Speed) or 100, "", function(v)
        if W.SpearAimbot_SetSpeed then W.SpearAimbot_SetSpeed(v) end
    end, 0)

    local flaskSection = CreateSection(KillerTab, "SILENT FLASK (THE CURE)", false)
    CreateToggle(flaskSection, "Enable Silent Flask", false, function(v)
        if W.Flask_SetEnabled then W.Flask_SetEnabled(v) end
    end)
    CreateToggle(flaskSection, "Show Flask Beam", false, function(v) VD.FLASK_ShowBeam = v == true end)
    CreateToggle(flaskSection, "Show Landing Marker", false, function(v) VD.FLASK_ShowLanding = v == true end)
    CreateToggle(flaskSection, "Enable Flask Prediction", false, function(v) VD.FLASK_Predict = v == true end)
    CreateSlider(flaskSection, "Flask Speed", 30, 200, tonumber(VD.FLASK_Speed) or 90, "", function(v) if W.Flask_SetSpeed then W.Flask_SetSpeed(v) end end, 0)
    CreateSlider(flaskSection, "Flask Gravity", 50, 400, tonumber(VD.FLASK_Gravity) or 196, "", function(v) if W.Flask_SetGravity then W.Flask_SetGravity(v) end end, 0)
    CreateSlider(flaskSection, "Flask Lead Multiplier", 0, 3, tonumber(VD.FLASK_LeadMult) or 1, "", function(v) if W.Flask_SetLead then W.Flask_SetLead(v) end end, 1)
    CreateSlider(flaskSection, "Flask Max Range", 50, 500, tonumber(VD.FLASK_Range) or 200, " studs", function(v) if W.Flask_SetRange then W.Flask_SetRange(v) end end, 0)
    CreateColorPicker(flaskSection, "Flask Beam Color", VD.FLASK_BeamColor or Color3.new(1, 1, 1), function(c) if W.Flask_SetBeamColor then W.Flask_SetBeamColor(c) end end)
    CreateColorPicker(flaskSection, "Flask Accent Color", VD.FLASK_AccentColor or Color3.fromRGB(25, 25, 25), function(c) if W.Flask_SetAccentColor then W.Flask_SetAccentColor(c) end end)

    local autoKillSection = CreateSection(KillerTab, "AUTO KILL ALL", false)
    CreateToggle(autoKillSection, "Auto Kill All", false, function(v)
        AutoKillAll = v == true
        if not AutoKillAll then KillAllTarget = nil end
        VD_Notify("Auto Kill All", v and "Enabled" or "Disabled", 2)
    end)
    CreateButton(autoKillSection, "Instant Auto Kill (1x)", function()
        local old = AutoKillAll
        AutoKillAll = true
        task.spawn(function()
            pcall(updateAutoKillAll)
            task.wait(0.3)
            AutoKillAll = old
        end)
    end)

    -- Veil Target Priority is intentionally hidden; it is fixed to Nearest.


    setConn("NexXhubAimAndKillerWorker", RunService.Heartbeat:Connect(function()
        if AutoKillAll then pcall(updateAutoKillAll) end
    end))
end, function(err)
    return tostring(err)
end)
if not Stage4IntegrationOK then
    pcall(function() warn("[NexXhub Stage 4 integration] " .. tostring(Stage4IntegrationError)) end)
end



-- Auto Run: PC keeps LeftShift held; mobile toggles the in-game sprint button while moving.
do
    local MovementSection = CreateSection("Main", "MOVEMENT", false)
    local AutoRunPCEnabled, AutoRunMobileEnabled = false, false
    local AutoRunPCThread, AutoRunMobileThread
    local AutoRunVIM = game:GetService("VirtualInputManager")
    local AutoRunGuiService = game:GetService("GuiService")

    local function AutoRunPCStart()
        if AutoRunPCThread then return end
        AutoRunPCThread = task.spawn(function()
            while AutoRunPCEnabled do
                pcall(function()
                    AutoRunVIM:SendKeyEvent(true, Enum.KeyCode.LeftShift, false, LocalPlayer:GetMouse())
                end)
                task.wait(0.1)
            end
            pcall(function()
                AutoRunVIM:SendKeyEvent(false, Enum.KeyCode.LeftShift, false, LocalPlayer:GetMouse())
            end)
            AutoRunPCThread = nil
        end)
    end
    local function AutoRunPCStop()
        AutoRunPCEnabled = false
        if AutoRunPCThread then task.cancel(AutoRunPCThread); AutoRunPCThread = nil end
        pcall(function() AutoRunVIM:SendKeyEvent(false, Enum.KeyCode.LeftShift, false, LocalPlayer:GetMouse()) end)
    end
    local function AutoRunMobilePress()
        local pg = LocalPlayer:FindFirstChild("PlayerGui")
        local mob = pg and pg:FindFirstChild("Survivor-mob")
        local controls = mob and mob:FindFirstChild("Controls")
        local sprint = controls and controls:FindFirstChild("sprint")
        if not sprint then return false end
        local btn = sprint:IsA("GuiButton") and sprint or sprint:FindFirstChildWhichIsA("GuiButton", true)
        if not btn then return false end
        pcall(function()
            if type(firesignal) == "function" then
                firesignal(btn.MouseButton1Click)
                firesignal(btn.MouseButton1Down)
                task.wait(0.04)
                firesignal(btn.MouseButton1Up)
            else
                local pos, size = btn.AbsolutePosition, btn.AbsoluteSize
                local inset = AutoRunGuiService:GetGuiInset()
                local id = 9901
                AutoRunVIM:SendTouchEvent(id, 0, pos.X + size.X/2 + inset.X, pos.Y + size.Y/2 + inset.Y)
                task.wait(0.04)
                AutoRunVIM:SendTouchEvent(id, 2, pos.X + size.X/2 + inset.X, pos.Y + size.Y/2 + inset.Y)
            end
        end)
        return true
    end
    local function AutoRunMobileStep()
        local char = LocalPlayer.Character
        local hum = char and char:FindFirstChildOfClass("Humanoid")
        if not hum then return end
        local root = char:FindFirstChild("HumanoidRootPart")
        local moving = hum.MoveDirection.Magnitude > 0.12
        if root then
            local velocity = root.AssemblyLinearVelocity
            moving = moving or Vector3.new(velocity.X, 0, velocity.Z).Magnitude > 1.5
        end
        local crouching = char:GetAttribute("Crouching") == true or char:GetAttribute("Crouchingserver") == true
        local sprinting = char:GetAttribute("Sprinting") == true or char:GetAttribute("IsRunning") == true
        if crouching then
            if sprinting then AutoRunMobilePress() end
        elseif moving and not sprinting then
            AutoRunMobilePress()
        elseif not moving and sprinting then
            AutoRunMobilePress()
        end
    end
    local function AutoRunMobileStart()
        if AutoRunMobileThread then return end
        AutoRunMobileThread = task.spawn(function()
            while AutoRunMobileEnabled do
                pcall(AutoRunMobileStep)
                task.wait(0.12)
            end
            AutoRunMobileThread = nil
        end)
    end

    CreateToggle(MovementSection, "Auto Run [PC]", false, function(v)
        AutoRunPCEnabled = v
        if v then AutoRunPCStart() else AutoRunPCStop() end
    end)
    CreateToggle(MovementSection, "Auto Run [Mobile]", false, function(v)
        AutoRunMobileEnabled = v
        if v then AutoRunMobileStart() end
    end)

    setConn("Nexx_AutoRun_Respawn", LocalPlayer.CharacterAdded:Connect(function()
        task.wait(1)
        if AutoRunPCEnabled then AutoRunPCStart() end
        if AutoRunMobileEnabled then AutoRunMobileThread = nil; AutoRunMobileStart() end
    end))
end


-- NexXhub Fast Bandage backend.
do
    local BANDAGE_URL = "https://raw.githubusercontent.com/pandu-hub1/Autofarm/refs/heads/main/Boostbandage.lua"
    local bandageAPI = nil
    local bandageLoaded = false
    local bandageMobile = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
    local bandageSpeed = tonumber(_G.NexXhubBandageSpeed) or 50

    local function loadNexXhubBandage()
        if bandageLoaded and bandageAPI then
            return true
        end
        local ok, result = pcall(function()
            return loadstring(game:HttpGet(BANDAGE_URL))()
        end)
        if not ok or type(result) ~= "table" then
            logQuiet("[NexXhub] NexXhub Fast Bandage load failed: " .. tostring(result))
            return false
        end
        bandageAPI = result
        bandageLoaded = true
        if bandageAPI.Config then
            bandageAPI.Config.PreClicksCount = bandageSpeed
        end
        return true
    end

    local function setNexXhubBandageSpeed(value)
        bandageSpeed = math.clamp(math.floor(tonumber(value) or 50), 10, 200)
        _G.NexXhubBandageSpeed = bandageSpeed
        if bandageAPI and bandageAPI.Config then
            bandageAPI.Config.PreClicksCount = bandageSpeed
        end
    end

    local function setNexXhubBandageEnabled(enabled)
        if enabled then
            if not bandageLoaded and not loadNexXhubBandage() then
                ShowToast("Fast Bandage", "Gagal memuat NexXhub Bandage.")
                return false
            end
            if not bandageAPI then return false end
            if bandageAPI.Config then
                bandageAPI.Config.PreClicksCount = bandageSpeed
            end
            if bandageMobile then
                if type(bandageAPI.ShowGUI) == "function" then
                    pcall(bandageAPI.ShowGUI)
                end
            elseif type(bandageAPI.Start) == "function" then
                local ok, result = pcall(bandageAPI.Start)
                if not ok or result == false then
                    ShowToast("Fast Bandage", "NexXhub Bandage gagal dimulai.")
                    return false
                end
            end
            return true
        end

        if bandageAPI then
            if bandageMobile and type(bandageAPI.HideGUI) == "function" then
                pcall(bandageAPI.HideGUI)
            end
            if type(bandageAPI.Stop) == "function" then
                pcall(bandageAPI.Stop)
            end
        end
        return true
    end

    _G.NexXhub_FastBandage = {
        FB_SetEnabled = setNexXhubBandageEnabled,
        FB_SetSpeed = setNexXhubBandageSpeed,
        FB_Load = loadNexXhubBandage,
    }

    setNexXhubBandageSpeed(bandageSpeed)
    task.spawn(function()
        task.wait(2)
        loadNexXhubBandage()
    end)
end


-- NEXXHUB: Killer Break Speed, Third Person Camera and Profile Spoofer.
do
    local MainCameraSection = CreateSection("Main", "CAMERA SETTINGS", false)
    local FakeAvatarProfileSection = CreateSection("Main", "FAKE AVATAR", false)
    local KillerCombatSection = CreateSection("Killer", "KILLER COMBAT", false)
    local KillerAttackSection = CreateSection("Killer", "KILLER ATTACK", false)


    -- Profile spoofing: restore original text and attributes when the toggles are disabled.
    local TH_FakeNameEnabled = false
    local TH_FakeProfileEnabled = false
    local TH_FakeDisplayName = "NexXhub"
    local TH_FakeLevel = tonumber(LocalPlayer:GetAttribute("Level")) or 1
    local TH_FakeGears = tonumber(LocalPlayer:GetAttribute("Gears")) or 0
    local TH_FakeScrews = tonumber(LocalPlayer:GetAttribute("Screws")) or 0
    local TH_ProfileOriginal = {
        Level = LocalPlayer:GetAttribute("Level"),
        Gears = LocalPlayer:GetAttribute("Gears"),
        Screws = LocalPlayer:GetAttribute("Screws"),
    }
    local TH_ProfileHasOriginal = {
        Level = TH_ProfileOriginal.Level ~= nil,
        Gears = TH_ProfileOriginal.Gears ~= nil,
        Screws = TH_ProfileOriginal.Screws ~= nil,
    }
    local TH_FakeNameConnections = {}
    local function TH_DisconnectFakeName()
        for _, connection in ipairs(TH_FakeNameConnections) do
            pcall(function() connection:Disconnect() end)
        end
        table.clear(TH_FakeNameConnections)
    end
    local function TH_RestoreFakeNameText(root)
        if not root then return end
        for _, obj in ipairs(root:GetDescendants()) do
            if obj:IsA("TextLabel") or obj:IsA("TextButton") or obj:IsA("TextBox") then
                local original = obj:GetAttribute("NexXhubOriginalText")
                if original ~= nil then
                    pcall(function()
                        obj.Text = tostring(original)
                        obj:SetAttribute("NexXhubOriginalText", nil)
                    end)
                end
            end
        end
    end
    local function TH_ApplyFakeNameToObject(obj)
        if not TH_FakeNameEnabled or not obj then return end
        if obj:IsA("TextLabel") or obj:IsA("TextButton") or obj:IsA("TextBox") then
            local textNow = obj.Text
            if obj:GetAttribute("NexXhubOriginalText") == nil then
                obj:SetAttribute("NexXhubOriginalText", textNow)
            end
            local changed = textNow
            local matched = false
            for _, player in ipairs(Players:GetPlayers()) do
                if player.Name ~= "" and string.find(changed, player.Name, 1, true) then
                    changed = string.gsub(changed, player.Name, TH_FakeDisplayName)
                    matched = true
                end
                if player.DisplayName ~= "" and string.find(changed, player.DisplayName, 1, true) then
                    changed = string.gsub(changed, player.DisplayName, TH_FakeDisplayName)
                    matched = true
                end
            end
            if matched and changed ~= textNow then
                pcall(function() obj.Text = changed end)
            end
            local conn = obj:GetPropertyChangedSignal("Text"):Connect(function()
                if TH_FakeNameEnabled then
                    task.defer(function()
                        if TH_FakeNameEnabled and obj.Parent then
                            local latest = obj.Text
                            local replaced = latest
                            local didMatch = false
                            for _, player in ipairs(Players:GetPlayers()) do
                                if player.Name ~= "" and string.find(replaced, player.Name, 1, true) then
                                    replaced = string.gsub(replaced, player.Name, TH_FakeDisplayName)
                                    didMatch = true
                                end
                                if player.DisplayName ~= "" and string.find(replaced, player.DisplayName, 1, true) then
                                    replaced = string.gsub(replaced, player.DisplayName, TH_FakeDisplayName)
                                    didMatch = true
                                end
                            end
                            if didMatch and replaced ~= latest then pcall(function() obj.Text = replaced end) end
                        end
                    end)
                end
            end)
            table.insert(TH_FakeNameConnections, conn)
        end
    end
    local function TH_SetFakeName(enabled)
        TH_FakeNameEnabled = enabled == true
        TH_DisconnectFakeName()
        local playerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
        if not playerGui then return end
        if TH_FakeNameEnabled then
            for _, obj in ipairs(playerGui:GetDescendants()) do
                TH_ApplyFakeNameToObject(obj)
            end
            table.insert(TH_FakeNameConnections, playerGui.DescendantAdded:Connect(function(obj)
                task.defer(function()
                    if TH_FakeNameEnabled then TH_ApplyFakeNameToObject(obj) end
                end)
            end))
        else
            TH_RestoreFakeNameText(playerGui)
        end
    end
    local function TH_SetFakeProfile(enabled)
        TH_FakeProfileEnabled = enabled == true
        if TH_FakeProfileEnabled then
            pcall(function() LocalPlayer:SetAttribute("Level", TH_FakeLevel) end)
            pcall(function() LocalPlayer:SetAttribute("Gears", TH_FakeGears) end)
            pcall(function() LocalPlayer:SetAttribute("Screws", TH_FakeScrews) end)
        else
            for _, key in ipairs({"Level", "Gears", "Screws"}) do
                pcall(function()
                    if TH_ProfileHasOriginal[key] then
                        LocalPlayer:SetAttribute(key, TH_ProfileOriginal[key])
                    else
                        LocalPlayer:SetAttribute(key, nil)
                    end
                end)
            end
        end
    end
    CreateToggle(FakeAvatarProfileSection, "NexXhub Fake Name", false, TH_SetFakeName)
    CreateToggle(FakeAvatarProfileSection, "NexXhub Fake Profile", false, TH_SetFakeProfile)
    CreateTextBox(FakeAvatarProfileSection, "Profile Display Name", "NexXhub", function(value)
        local cleaned = tostring(value or ""):sub(1, 32)
        if cleaned ~= "" then
            TH_FakeDisplayName = cleaned
            if TH_FakeNameEnabled then TH_SetFakeName(true) end
        end
    end)
    CreateTextBox(FakeAvatarProfileSection, "Profile Level", tostring(TH_FakeLevel), function(value)
        local n = tonumber(value)
        if n then TH_FakeLevel = math.clamp(math.floor(n), 0, 1000000000); if TH_FakeProfileEnabled then TH_SetFakeProfile(true) end end
    end)
    CreateTextBox(FakeAvatarProfileSection, "Profile Gears", tostring(TH_FakeGears), function(value)
        local n = tonumber(value)
        if n then TH_FakeGears = math.clamp(math.floor(n), 0, 1000000000); if TH_FakeProfileEnabled then TH_SetFakeProfile(true) end end
    end)
    CreateTextBox(FakeAvatarProfileSection, "Profile Screws", tostring(TH_FakeScrews), function(value)
        local n = tonumber(value)
        if n then TH_FakeScrews = math.clamp(math.floor(n), 0, 1000000000); if TH_FakeProfileEnabled then TH_SetFakeProfile(true) end end
    end)

    -- Killer-only role check follows the game's Team/Role attributes.
    local function TH_IsLocalKiller()
        local char = LocalPlayer.Character
        local function roleIsKiller(inst)
            if not inst then return false end
            local role = tostring(inst:GetAttribute("Role") or ""):lower()
            return role == "killer" or inst:GetAttribute("IsKiller") == true
        end
        if roleIsKiller(LocalPlayer) or roleIsKiller(char) then return true end
        local teamName = LocalPlayer.Team and tostring(LocalPlayer.Team.Name):lower() or ""
        return teamName:find("killer", 1, true) ~= nil
    end

    local TH_BreakSpeed = 1
    CreateSlider(KillerAttackSection, "Break Speed", 1, 10, 1, "x", function(value)
        TH_BreakSpeed = math.clamp(math.floor(tonumber(value) or 1), 1, 10)
    end, 0)
    local TH_ThirdPersonEnabled = false
    local TH_ThirdPersonMode = "Classic"
    local TH_ThirdPersonConn = nil
    local TH_CameraOriginal = nil
    local function TH_ApplyThirdPerson()
        if not TH_ThirdPersonEnabled or not TH_IsLocalKiller() then return end
        pcall(function()
            LocalPlayer.CameraMode = Enum.CameraMode.Classic
            LocalPlayer.CameraMinZoomDistance = 7
            LocalPlayer.CameraMaxZoomDistance = 40
            LocalPlayer.DevComputerCameraMode = Enum.DevComputerCameraMovementMode[TH_ThirdPersonMode] or Enum.DevComputerCameraMovementMode.Classic
            LocalPlayer.DevTouchCameraMode = Enum.DevTouchCameraMovementMode[TH_ThirdPersonMode] or Enum.DevTouchCameraMovementMode.Classic
        end)
    end
    local function TH_SetThirdPerson(enabled)
        TH_ThirdPersonEnabled = enabled == true
        if TH_ThirdPersonConn then
            TH_ThirdPersonConn:Disconnect()
            TH_ThirdPersonConn = nil
        end
        if TH_ThirdPersonEnabled then
            if not TH_CameraOriginal then
                TH_CameraOriginal = {
                    CameraMode = LocalPlayer.CameraMode,
                    MinZoom = LocalPlayer.CameraMinZoomDistance,
                    MaxZoom = LocalPlayer.CameraMaxZoomDistance,
                    DevComputer = LocalPlayer.DevComputerCameraMode,
                    DevTouch = LocalPlayer.DevTouchCameraMode,
                }
            end
            TH_ApplyThirdPerson()
            TH_ThirdPersonConn = RunService.RenderStepped:Connect(TH_ApplyThirdPerson)
        elseif TH_CameraOriginal then
            local original = TH_CameraOriginal
            TH_CameraOriginal = nil
            pcall(function()
                LocalPlayer.CameraMode = original.CameraMode
                LocalPlayer.CameraMinZoomDistance = original.MinZoom
                LocalPlayer.CameraMaxZoomDistance = original.MaxZoom
                LocalPlayer.DevComputerCameraMode = original.DevComputer
                LocalPlayer.DevTouchCameraMode = original.DevTouch
            end)
        end
    end
    CreateToggle(KillerCombatSection, "3rd Person Camera", false, TH_SetThirdPerson)
    NexXhubState.CreateDropdown(KillerCombatSection, "3rd Person Mode", {"Classic", "Follow"}, TH_ThirdPersonMode, function(value)
        if type(value) == "table" then value = value[1] end
        if value == "Classic" or value == "Follow" then
            TH_ThirdPersonMode = value
            TH_ApplyThirdPerson()
        end
    end)

    local TH_BreakSpeedConn = RunService.Heartbeat:Connect(function()
        if TH_IsLocalKiller() then
            local character = LocalPlayer.Character
            if character and character:GetAttribute("breakspeed") ~= TH_BreakSpeed then
                pcall(function() character:SetAttribute("breakspeed", TH_BreakSpeed) end)
            end
        end
    end)

    -- Keep the camera modes and profile values clean on script teardown/re-execution.
    table.insert(NexXhubState.Connections or {}, TH_BreakSpeedConn)
    LocalPlayer.CharacterAdded:Connect(function()
        task.wait(0.5)
        if TH_FakeProfileEnabled then TH_SetFakeProfile(true) end
        if TH_FakeNameEnabled then TH_SetFakeName(true) end
        if TH_ThirdPersonEnabled then TH_ApplyThirdPerson() end
    end)
end


-- NexXhub UI is finalized without a legacy loading renderer.
task.wait()
xpcall(function()
    -- NEXXHUB STUN INDICATOR (isolated module)
    -- Its controls are merged into the existing ESP > INFORMATION GroupBox.
    do
        local THS = {
            Enabled = false,
            Range = 500,
            SoundEnabled = true,
            SoundVolume = 5,
            SelectedSound = "Default",
            Cache = {},
            Conn = nil,
            Sounds = {
                ["an anime"]="128090092396552",
                ["Default"]="18843924331",
                ["Clash Royale"]="114072050006157",
                ["Blash"]="89068385567682",
                ["antek asing"]="129760109847577",
                ["hidup Jokowi"]="116121992738402",
                ["Kururin Kuru"]="119896940405402",
                ["Spongebob"]="6835794541",
                ["Fahhhh"]="123562480982353",
                ["Aughhh"]="9095205664",
                ["iPhone"]="4203251375",
                ["Siren"]="130677853589923",
            },
        }

        local function THS_IsKiller(player, character)
            if not player or player == LocalPlayer or not character then return false end
            local function hasRole(inst)
                if not inst then return false end
                local role = tostring(inst:GetAttribute("Role") or ""):lower()
                return role == "killer" or inst:GetAttribute("IsKiller") == true
            end
            if hasRole(player) or hasRole(character) then return true end
            if player.Team then
                local teamName = player.Team.Name:lower()
                if teamName:find("killer") or teamName:find("slasher")
                    or teamName:find("hunter") or teamName:find("monster") then
                    return true
                end
            end
            local killersFolder = workspace:FindFirstChild("Killers")
            if killersFolder and character:IsDescendantOf(killersFolder) then return true end
            return false
        end

        local function THS_IsStunned(character)
            if not character then return false end
            for _, attribute in ipairs({"IsStunned", "isStunned", "Stunned", "stunned", "IsStun", "Stun"}) do
                if character:GetAttribute(attribute) == true then return true end
            end
            local check = character:FindFirstChild("CheckInterractable")
            if check and (check:GetAttribute("isStunned") == true or check:GetAttribute("Stunned") == true) then
                return true
            end
            local humanoid = character:FindFirstChildOfClass("Humanoid")
            local stunValue = humanoid and humanoid:FindFirstChild("StunValue")
            return stunValue ~= nil and tonumber(stunValue.Value) ~= nil and stunValue.Value > 0
        end

        local function THS_Remove(character, instant)
            local data = THS.Cache[character]
            if not data then return end
            THS.Cache[character] = nil
            if data.Stop then data.Stop() end
            if data.Gui then
                if instant then
                    pcall(function() data.Gui:Destroy() end)
                else
                    task.delay(0.22, function()
                        pcall(function() if data.Gui then data.Gui:Destroy() end end)
                    end)
                end
            end
        end

        local function THS_PlaySound(character)
            if not THS.SoundEnabled then return end
            local head = character and (character:FindFirstChild("Head") or character:FindFirstChild("HumanoidRootPart"))
            if not head then return end
            pcall(function()
                local sound = Instance.new("Sound")
                sound.Name = "NexXhubStunAlert"
                sound.SoundId = "rbxassetid://" .. tostring(THS.Sounds[THS.SelectedSound] or THS.Sounds.Default)
                sound.Volume = THS.SoundVolume
                sound.RollOffMaxDistance = 500
                sound.RollOffMinDistance = 10
                sound.RollOffMode = Enum.RollOffMode.InverseTapered
                sound.Parent = head
                sound:Play()
                sound.Ended:Connect(function() pcall(function() sound:Destroy() end) end)
                task.delay(6, function() pcall(function() if sound.Parent then sound:Destroy() end end) end)
            end)
        end

        local function THS_CreateIndicator(character)
            if THS.Cache[character] then return end
            local head = character and character:FindFirstChild("Head")
            if not head then return end

            local billboard = Instance.new("BillboardGui")
            billboard.Name = "NexXhubStunIndicator"
            billboard.Size = UDim2.fromOffset(136, 40)
            billboard.StudsOffset = Vector3.new(0, 3, 0)
            billboard.AlwaysOnTop = true
            billboard.LightInfluence = 0
            billboard.MaxDistance = 2000
            billboard.Adornee = head
            billboard.Parent = character

            -- Reuse the exact artwork ID used by NexXhub's floating menu button.
            local background = Instance.new("ImageLabel")
            background.Name = "NexXhubMenuBackground"
            background.Size = UDim2.fromScale(1, 1)
            background.Position = UDim2.fromScale(0, 0)
            background.BackgroundColor3 = Color3.fromRGB(17, 10, 32)
            background.BackgroundTransparency = 0
            background.BorderSizePixel = 0
            background.ClipsDescendants = true
            background.Image = ""
            background.ImageColor3 = Color3.fromRGB(190, 190, 190)
            background.ImageTransparency = 0.12
            background.ScaleType = Enum.ScaleType.Crop
            background.Parent = billboard
            Instance.new("UICorner", background).CornerRadius = UDim.new(0, 9)

            local shade = Instance.new("Frame")
            shade.Name = "ReadabilityOverlay"
            shade.Size = UDim2.fromScale(1, 1)
            shade.BackgroundColor3 = Color3.fromRGB(5, 5, 10)
            shade.BackgroundTransparency = 0.38
            shade.BorderSizePixel = 0
            shade.Parent = background
            Instance.new("UICorner", shade).CornerRadius = UDim.new(0, 9)

            local stroke = Instance.new("UIStroke")
            stroke.Color = Color3.fromRGB(255, 255, 255)
            stroke.Thickness = 1
            stroke.Transparency = 0.28
            stroke.Parent = background

            local title = Instance.new("TextLabel")
            title.Name = "StunText"
            title.BackgroundTransparency = 1
            title.Size = UDim2.fromScale(1, 1)
            title.Position = UDim2.fromScale(0, 0)
            title.Font = Enum.Font.GothamBlack
            title.Text = "STUNNED!"
            title.TextColor3 = Color3.new(1, 1, 1)
            title.TextSize = 15
            title.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
            title.TextStrokeTransparency = 0.55
            title.TextXAlignment = Enum.TextXAlignment.Center
            title.TextYAlignment = Enum.TextYAlignment.Center
            title.Parent = background

            background.Size = UDim2.fromOffset(0, 0)
            TweenService:Create(background, TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
                Size = UDim2.fromScale(1, 1)
            }):Play()

            THS.Cache[character] = {
                Gui = billboard,
                Stop = function() end,
            }
            return THS.Cache[character]
        end

        local function THS_SetEnabled(value)
            THS.Enabled = value == true
            if THS.Conn then
                THS.Conn:Disconnect()
                THS.Conn = nil
            end
            if not THS.Enabled then
                for character in pairs(THS.Cache) do THS_Remove(character, true) end
                return
            end

            THS.Conn = RunService.Heartbeat:Connect(function()
                local myRoot = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
                if not myRoot then return end
                local seen = {}
                for _, player in ipairs(Players:GetPlayers()) do
                    local character = player.Character
                    if character and THS_IsKiller(player, character) then
                        local root = character:FindFirstChild("HumanoidRootPart")
                        if root then
                            local distance = (root.Position - myRoot.Position).Magnitude
                            local stunned = distance <= THS.Range and THS_IsStunned(character)
                            seen[character] = true
                            local existing = THS.Cache[character]
                            if stunned and not existing then
                                local created = THS_CreateIndicator(character)
                                if created then THS_PlaySound(character) end
                            elseif not stunned and existing then
                                THS_Remove(character, false)
                            end
                        end
                    end
                end
                for character in pairs(THS.Cache) do
                    if not seen[character] or not character.Parent then
                        THS_Remove(character, true)
                    end
                end
            end)
        end

        -- Audio-only VDT stun alert. No BillboardGui, text, Highlight, or ESP is created.
        local DBDStunPistol = { Enabled = false, Seen = {}, Conn = nil, LastScan = 0 }
        local function DBDStunPistol_Play(character)
            local root = character and character:FindFirstChild("HumanoidRootPart")
            if not root then return end
            pcall(function()
                local sound = Instance.new("Sound")
                sound.Name = "DBDStunPistolSound"
                sound.Volume = 5
                sound.SoundId = "rbxassetid://140209514807090"
                sound.Parent = root
                sound:Play()
                sound.Ended:Connect(function() pcall(function() sound:Destroy() end) end)
                task.delay(6, function()
                    pcall(function() if sound.Parent then sound:Destroy() end end)
                end)
            end)
        end

        local function DBDStunPistol_SetEnabled(value)
            DBDStunPistol.Enabled = value == true
            if DBDStunPistol.Conn then
                DBDStunPistol.Conn:Disconnect()
                DBDStunPistol.Conn = nil
            end
            table.clear(DBDStunPistol.Seen)
            if not DBDStunPistol.Enabled then return end

            DBDStunPistol.Conn = RunService.Heartbeat:Connect(function()
                if os.clock() - DBDStunPistol.LastScan < 0.12 then return end
                DBDStunPistol.LastScan = os.clock()
                local active = {}
                for _, player in ipairs(Players:GetPlayers()) do
                    local character = player.Character
                    if character and THS_IsKiller(player, character) then
                        local stunned = character:GetAttribute("IsStunned") == true
                        if stunned then
                            active[character] = true
                            if not DBDStunPistol.Seen[character] then
                                DBDStunPistol_Play(character)
                            end
                        end
                    end
                end
                for character in pairs(DBDStunPistol.Seen) do
                    if not active[character] then
                        DBDStunPistol.Seen[character] = nil
                    end
                end
                for character in pairs(active) do
                    DBDStunPistol.Seen[character] = true
                end
            end)
        end

        CreateToggle(ToFSection, "DBD Stun Pistol", false, DBDStunPistol_SetEnabled)

        local stunSection = CreateSection(VisualTab, "STUN INDICATOR")
        CreateToggle(stunSection, "Enable Stun Indicator", false, THS_SetEnabled)
        NexXhubState.CreateDropdown(stunSection, "Stun Sound", {
            "an anime", "Default", "Clash Royale", "Blash", "antek asing", "hidup Jokowi",
            "Kururin Kuru", "Spongebob", "Fahhhh", "Aughhh", "iPhone", "Siren"
        }, "Default", function(value)
            THS.SelectedSound = value
        end)
        CreateToggle(stunSection, "Stun Sound Alert", true, function(value)
            THS.SoundEnabled = value == true
        end)
        CreateButton(stunSection, "Preview Sound", function()
            pcall(function()
                local sound = Instance.new("Sound")
                sound.SoundId = "rbxassetid://" .. tostring(THS.Sounds[THS.SelectedSound] or THS.Sounds.Default)
                sound.Volume = THS.SoundVolume
                sound.Parent = LocalPlayer:FindFirstChildOfClass("PlayerGui") or workspace
                sound:Play()
                sound.Ended:Connect(function() pcall(function() sound:Destroy() end) end)
                task.delay(6, function() pcall(function() if sound.Parent then sound:Destroy() end end) end)
            end)
        end)
    end

end, function(e) logQuiet("[NexXhub] arrange error: " .. tostring(e)) end)


--====================================================--
-- NEXXHUB CONFIG MANAGER (ported from supplied Anonimus.lua)
-- Native NexXhub Settings card; keeps existing feature code untouched.
--====================================================--
do
    local ConfigSection = CreateSection("Settings", "CONFIG MANAGER", false)
    local ConfigDir = "NexXhub/Configs"
    local configName = ""
    local selectedConfig = nil
    local configDropdown = nil
    local autoLoadEnabled = false
    local autoLoadPath = ConfigDir .. "/_autoload.json"
    local autoLoadApplied = false

    local function configNotify(message)
        pcall(function()
            if UI.toast then UI.toast("[CONFIG] " .. tostring(message)) end
        end)
    end

    local function ensureConfigDir()
        if type(isfolder) == "function" and type(makefolder) == "function" then
            pcall(function() if not isfolder("NexXhub") then makefolder("NexXhub") end end)
            pcall(function() if not isfolder(ConfigDir) then makefolder(ConfigDir) end end)
        end
    end

    local function getConfigFiles()
        local names = {}
        ensureConfigDir()
        if type(listfiles) == "function" then
            local ok, files = pcall(listfiles, ConfigDir)
            if ok and type(files) == "table" then
                for _, filePath in ipairs(files) do
                    local name = tostring(filePath):match("([^/\\]+)%.json$")
                    if name and name:sub(1, 1) ~= "_" then
                        table.insert(names, name)
                    end
                end
            end
        end
        table.sort(names)
        return names
    end

    local configNames = { "No saved configs" }
    local function refreshConfigDropdown()
        local names = getConfigFiles()
        if #names == 0 then names = {"No saved configs"} end
        if not table.find(names, selectedConfig) then selectedConfig = nil end
        table.clear(configNames)
        for _, n in ipairs(names) do configNames[#configNames + 1] = n end
        if not configDropdown then
            configDropdown = UI.makeDropdown(ConfigSection, "SAVED CONFIGS", function() return configNames end,
                selectedConfig or names[1], function(value)
                    selectedConfig = value ~= "No saved configs" and value or nil
                end)
        else
            configDropdown.Set(selectedConfig or names[1], false)
        end
        return names
    end

    local function buildConfigSnapshot()
        local snapshot = {
            _version = 1,
            _timestamp = os.time(),
            _name = configName,
            _controls = {},
        }
        local keys = {}
        for key, control in pairs(UI.controls) do
            if type(control) == "table" and type(control.Get) == "function" and type(control.Set) == "function" then
                table.insert(keys, key)
            end
        end
        table.sort(keys)
        for _, key in ipairs(keys) do
            local control = UI.controls[key]
            local ok, value = pcall(control.Get)
            if ok and (type(value) == "boolean" or type(value) == "number"
                or type(value) == "string" or type(value) == "table") then
                local encodedOK = pcall(function() HttpService:JSONEncode(value) end)
                if encodedOK then snapshot._controls[key] = value end
            end
        end
        return snapshot
    end

    local function saveConfig(name)
        name = tostring(name or ""):gsub("[\\/:*?\"<>|]", "_"):gsub("^%s+", ""):gsub("%s+$", "")
        if name == "" then return false, "Isi nama config terlebih dahulu" end
        if type(writefile) ~= "function" then return false, "Executor tidak mendukung writefile" end
        ensureConfigDir()
        local snapshot = buildConfigSnapshot()
        snapshot._name = name
        local okEncode, encoded = pcall(function() return HttpService:JSONEncode(snapshot) end)
        if not okEncode then return false, "Gagal membuat data config" end
        local path = ConfigDir .. "/" .. name .. ".json"
        local okWrite = pcall(writefile, path, encoded)
        if not okWrite then return false, "Gagal menyimpan config" end
        configName, selectedConfig = name, name
        refreshConfigDropdown()
        return true, "Config tersimpan: " .. name
    end

    local function loadConfig(name, quiet)
        name = tostring(name or "")
        if name == "" or name == "No saved configs" then return false, "Pilih config terlebih dahulu" end
        if type(readfile) ~= "function" or type(isfile) ~= "function" then
            return false, "Executor tidak mendukung readfile/isfile"
        end
        local path = ConfigDir .. "/" .. name .. ".json"
        if not isfile(path) then return false, "Config tidak ditemukan: " .. name end
        local okRead, raw = pcall(readfile, path)
        if not okRead or type(raw) ~= "string" then return false, "Gagal membaca config" end
        local okDecode, snapshot = pcall(function() return HttpService:JSONDecode(raw) end)
        if not okDecode or type(snapshot) ~= "table" or type(snapshot._controls) ~= "table" then
            return false, "Format config tidak valid"
        end

        local applied, failed = 0, 0
        for key, value in pairs(snapshot._controls) do
            local control = UI.controls[key]
            if control and type(control.Set) == "function" then
                local okSet = pcall(function() control.Set(value, true) end)
                if okSet then applied = applied + 1 else failed = failed + 1 end
            else
                failed = failed + 1
            end
        end
        configName, selectedConfig = name, name
        if not quiet then
            configNotify("Loaded " .. name .. " • " .. applied .. " setting" .. (failed > 0 and (" • " .. failed .. " gagal") or ""))
        end
        return true, "Config dimuat: " .. name
    end


    CreateTextBox(ConfigSection, "CONFIG NAME", "Masukkan nama config", function(value)
        configName = value
    end)

    CreateButton(ConfigSection, "SAVE CONFIG", function()
        local ok, message = saveConfig(configName)
        configNotify(message)
    end)

    refreshConfigDropdown()

    CreateButton(ConfigSection, "LOAD CONFIG", function()
        local ok, message = loadConfig(selectedConfig or configName, false)
        if not ok then configNotify(message) end
    end)

    CreateButton(ConfigSection, "DELETE CONFIG", function()
        local name = selectedConfig
        if not name then configNotify("Pilih config terlebih dahulu"); return end
        local path = ConfigDir .. "/" .. name .. ".json"
        if type(isfile) == "function" and type(delfile) == "function" and isfile(path) then
            local ok = pcall(delfile, path)
            if ok then
                selectedConfig = nil
                refreshConfigDropdown()
                configNotify("Config dihapus: " .. name)
            else
                configNotify("Gagal menghapus config")
            end
        else
            configNotify("File config tidak ditemukan atau executor tidak mendukung delfile")
        end
    end)

    CreateButton(ConfigSection, "REFRESH CONFIG LIST", function()
        refreshConfigDropdown()
        configNotify("Daftar config diperbarui")
    end)

    CreateToggle(ConfigSection, "AUTO LOAD LAST CONFIG", false, function(enabled)
        autoLoadEnabled = enabled == true
        ensureConfigDir()
        if type(writefile) == "function" then
            local ok, encoded = pcall(function()
                return HttpService:JSONEncode({Enabled = autoLoadEnabled, Name = selectedConfig or configName})
            end)
            if ok then pcall(writefile, autoLoadPath, encoded) end
        end
    end)

    -- Restore the auto-load preference and last selected config after controls exist.
    task.defer(function()
        ensureConfigDir()
        if type(readfile) == "function" and type(isfile) == "function" and isfile(autoLoadPath) then
            local ok, raw = pcall(readfile, autoLoadPath)
            if ok and type(raw) == "string" then
                local decodedOK, data = pcall(function() return HttpService:JSONDecode(raw) end)
                if decodedOK and type(data) == "table" then
                    autoLoadEnabled = data.Enabled == true
                    local rememberedName = tostring(data.Name or "")
                    if autoLoadEnabled and rememberedName ~= "" then
                        task.wait(0.35)
                        local loaded, err = loadConfig(rememberedName, true)
                        if loaded then
                            autoLoadApplied = true
                            configNotify("Auto loaded: " .. rememberedName)
                        else
                            warn("[NexXhub Config] Auto load failed: " .. tostring(err))
                        end
                    end
                end
            end
        end
    end)

    -- AUTO SAVE: simpan semua setting otomatis (tiap 3 detik kalau ada yang berubah)
    -- dan pulihkan saat script dijalankan lagi.
    local autoSavePath = ConfigDir .. "/_autosave.json"
    local autoSavePrefPath = ConfigDir .. "/_autosave_pref.json"
    local autoSaveEnabled = true
    local autoSaveReady = false
    local autoSaveLast = nil
    if type(readfile) == "function" and type(isfile) == "function" and isfile(autoSavePrefPath) then
        local okPref, rawPref = pcall(readfile, autoSavePrefPath)
        if okPref and type(rawPref) == "string" then
            local okDec, pref = pcall(function() return HttpService:JSONDecode(rawPref) end)
            if okDec and type(pref) == "table" and pref.Enabled == false then autoSaveEnabled = false end
        end
    end

    CreateToggle(ConfigSection, "AUTO SAVE", autoSaveEnabled, function(enabled)
        autoSaveEnabled = enabled == true
        autoSaveLast = nil
        ensureConfigDir()
        if type(writefile) == "function" then
            local ok, encoded = pcall(function() return HttpService:JSONEncode({Enabled = autoSaveEnabled}) end)
            if ok then pcall(writefile, autoSavePrefPath, encoded) end
        else
            configNotify("Executor tidak mendukung writefile, auto save tidak jalan")
        end
    end)
    UI.makeNote(ConfigSection, "AUTO SAVE menyimpan semua setting otomatis dan memuatnya lagi saat script dijalankan.", 34)

    local autoSaveKey = ctlBase(ConfigSection, "AUTO SAVE")
    local autoLoadKey = ctlBase(ConfigSection, "AUTO LOAD LAST CONFIG")

    local function restoreAutoSave()
        if type(readfile) ~= "function" or type(isfile) ~= "function" or not isfile(autoSavePath) then return false end
        local okRead, raw = pcall(readfile, autoSavePath)
        if not okRead or type(raw) ~= "string" then return false end
        local okDecode, snapshot = pcall(function() return HttpService:JSONDecode(raw) end)
        if not okDecode or type(snapshot) ~= "table" or type(snapshot._controls) ~= "table" then return false end
        local applied = 0
        for key, value in pairs(snapshot._controls) do
            -- save lama (tema hijau) tidak boleh menimpa warna aksen merah yang baru
            local skipAccent = snapshot._theme ~= "crimson" and key == "Accent Color"
            if key ~= autoSaveKey and key ~= autoLoadKey and not skipAccent then
                local control = UI.controls[key]
                if control and type(control.Set) == "function" then
                    if pcall(function() control.Set(value, true) end) then applied = applied + 1 end
                end
            end
        end
        configNotify("Auto save dimuat • " .. applied .. " setting")
        return true
    end

    task.spawn(function()
        task.wait(1.6) -- tunggu semua kontrol selesai dibuat
        if autoSaveEnabled and not autoLoadApplied then
            pcall(restoreAutoSave)
        end
        task.wait(1.5)
        autoSaveReady = true
        while task.wait(3) do
            if not (ScreenGui and ScreenGui.Parent) then break end
            if autoSaveEnabled and autoSaveReady and type(writefile) == "function" then
                pcall(function()
                    local snapshot = buildConfigSnapshot()
                    snapshot._name = "_autosave"
                    snapshot._theme = "crimson"
                    snapshot._controls[autoSaveKey] = nil
                    snapshot._controls[autoLoadKey] = nil
                    local signature = HttpService:JSONEncode(snapshot._controls)
                    if signature ~= autoSaveLast then
                        ensureConfigDir()
                        writefile(autoSavePath, HttpService:JSONEncode(snapshot))
                        autoSaveLast = signature
                    end
                end)
            end
        end
    end)
end

-- INFO CONFIG
do
    local InfoConfigSection = CreateSection("Settings", "INFO CONFIG", false)
    for _, line in ipairs({
        "CARA PAKAI CONFIG",
        "Save: tulis nama config, klik Save",
        "Load: pilih Saved Configs, klik Load",
        "Load menerapkan kembali setting fitur yang tersimpan",
        "Auto Load: otomatis memuat config terakhir saat execute",
        "Auto Save: menyimpan semua setting otomatis tiap 3 detik",
    }) do
        Z.Raw(InfoConfigSection, { Type = "label", Label = line })
    end
end

-- Show the NexXhub interface even if an optional Killer integration fails.
-- Keep logo resolution isolated so it cannot prevent the menu from opening.
-- Settings: interface + info
do
    local InterfaceSection = CreateSection("Settings", "INTERFACE", false)
    Z.Raw(InterfaceSection, { Type = "slider", Label = "UI Scale", Min = 60, Max = 120, Default = 100, Suffix = "%", Key = "Info / UI Scale" })

    local Stats = game:GetService("Stats")
    local sessionStart = os.clock()
    local fps, frames, last = 0, 0, os.clock()
    table.insert(_G.NexxConns, RunService.RenderStepped:Connect(function()
        frames += 1
        local now = os.clock()
        if now - last >= 0.5 then fps = math.floor(frames / (now - last) + 0.5); frames = 0; last = now end
    end))
    local function hide(v) return StreamerHidden and "Hidden" or v end

    local PlayerSection = CreateSection("Settings", "PLAYER", false)
    Z.Stat(PlayerSection, "Display Name", function() return hide(LocalPlayer.DisplayName) end)
    Z.Stat(PlayerSection, "Username", function() return hide("@" .. LocalPlayer.Name) end)
    Z.Stat(PlayerSection, "User ID", function() return hide(LocalPlayer.UserId) end)
    Z.Stat(PlayerSection, "Account Age", function()
        local d = LocalPlayer.AccountAge
        return string.format("%dy %dm %dd", math.floor(d / 365), math.floor((d % 365) / 30), (d % 365) % 30)
    end)
    Z.Stat(PlayerSection, "Membership", function() return (tostring(LocalPlayer.MembershipType):gsub("Enum.MembershipType.", "")) end)

    local ServerSection = CreateSection("Settings", "SERVER", false)
    local fpsLockEnabled, fpsLockValue = false, 60
    local function applyFPSLock()
        if type(setfpscap) == "function" then
            pcall(setfpscap, fpsLockEnabled and fpsLockValue or 240)
        end
    end
    Z.Toggle(ServerSection, "FPS Lock", false, function(v)
        fpsLockEnabled = v == true
        applyFPSLock()
        if fpsLockEnabled and type(setfpscap) ~= "function" then
            ShowToast("FPS Lock", "Executor tidak mendukung setfpscap")
        end
    end, "settings_fps_lock")
    Z.Slider(ServerSection, "FPS Limit", 30, 240, 60, " FPS", function(v)
        fpsLockValue = math.floor(v + 0.5)
        if fpsLockEnabled then applyFPSLock() end
    end, 0, "settings_fps_limit")
    Z.Stat(ServerSection, "Players", function() return #Players:GetPlayers() end)
    Z.Stat(ServerSection, "Session", function()
        local s = math.floor(os.clock() - sessionStart)
        return string.format("%02d:%02d", math.floor(s / 60), s % 60)
    end)
    Z.Stat(ServerSection, "Ping", function()
        local ok, v = pcall(function() return Stats.Network.ServerStatsItem["Data Ping"]:GetValue() end)
        return ok and (math.floor(v) .. " ms") or "--"
    end)
    Z.Stat(ServerSection, "FPS", function() return fps end)

    -- Floating FPS counter (draggable with mouse or touch).
    local floatingFPSGui, floatingFPSLabel, floatingFPSConnection
    local function setFloatingFPS(enabled)
        if enabled then
            if floatingFPSGui and floatingFPSGui.Parent then return end
            local playerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui") or LocalPlayer:WaitForChild("PlayerGui")
            floatingFPSGui = Instance.new("ScreenGui")
            floatingFPSGui.Name = "NexXhubFloatingFPS"
            floatingFPSGui.ResetOnSpawn = false
            floatingFPSGui.IgnoreGuiInset = true
            floatingFPSGui.DisplayOrder = 10000
            floatingFPSGui.Parent = playerGui

            floatingFPSLabel = Instance.new("TextLabel")
            floatingFPSLabel.Name = "Counter"
            floatingFPSLabel.Size = UDim2.fromOffset(112, 34)
            floatingFPSLabel.Position = UDim2.new(1, -128, 0, 90)
            floatingFPSLabel.BackgroundColor3 = Color3.fromRGB(20, 20, 25)
            floatingFPSLabel.BackgroundTransparency = 0.15
            floatingFPSLabel.BorderSizePixel = 0
            floatingFPSLabel.TextColor3 = Color3.fromRGB(110, 255, 150)
            floatingFPSLabel.TextSize = 15
            floatingFPSLabel.Font = Enum.Font.GothamBold
            floatingFPSLabel.Text = "FPS: " .. tostring(fps)
            floatingFPSLabel.Active = true
            floatingFPSLabel.Parent = floatingFPSGui
            local corner = Instance.new("UICorner")
            corner.CornerRadius = UDim.new(0, 8)
            corner.Parent = floatingFPSLabel
            local stroke = Instance.new("UIStroke")
            stroke.Color = Color3.fromRGB(75, 190, 115)
            stroke.Thickness = 1
            stroke.Transparency = 0.25
            stroke.Parent = floatingFPSLabel

            local dragging, dragInput, dragStart, startPos = false, nil, nil, nil
            floatingFPSLabel.InputBegan:Connect(function(input)
                if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                    dragging = true
                    dragStart = input.Position
                    startPos = floatingFPSLabel.Position
                    input.Changed:Connect(function()
                        if input.UserInputState == Enum.UserInputState.End then dragging = false end
                    end)
                end
            end)
            floatingFPSLabel.InputChanged:Connect(function(input)
                if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
                    dragInput = input
                end
            end)
            local dragConnection = UserInputService.InputChanged:Connect(function(input)
                if dragging and (input == dragInput or input.UserInputType == Enum.UserInputType.MouseMovement) then
                    local delta = input.Position - dragStart
                    floatingFPSLabel.Position = UDim2.new(
                        startPos.X.Scale, startPos.X.Offset + delta.X,
                        startPos.Y.Scale, startPos.Y.Offset + delta.Y
                    )
                end
            end)
            table.insert(_G.NexxConns, dragConnection)

            local elapsed = 0
            floatingFPSConnection = RunService.RenderStepped:Connect(function(dt)
                elapsed += dt
                if elapsed >= 0.25 and floatingFPSLabel and floatingFPSLabel.Parent then
                    elapsed = 0
                    floatingFPSLabel.Text = "FPS: " .. tostring(fps)
                end
            end)
            table.insert(_G.NexxConns, floatingFPSConnection)
        else
            if floatingFPSConnection then floatingFPSConnection:Disconnect(); floatingFPSConnection = nil end
            if floatingFPSGui then floatingFPSGui:Destroy(); floatingFPSGui = nil; floatingFPSLabel = nil end
        end
    end
    Z.Toggle(ServerSection, "Floating FPS Counter", false, function(v)
        setFloatingFPS(v == true)
    end, "settings_floating_fps")

    Z.Stat(ServerSection, "Place ID", function() return game.PlaceId end)
    Z.Stat(ServerSection, "Job ID", function() return string.sub(game.JobId, 1, 8) .. "..." end)

    local AboutSection = CreateSection("Settings", "ABOUT", false)
    Z.Stat(AboutSection, "Name", function() return "NexXhub" end)
    Z.Stat(AboutSection, "UI", function() return "NexXhub UI v12.0" end)
end

Z.Finish()
originalPrint("NexXhub loaded")
