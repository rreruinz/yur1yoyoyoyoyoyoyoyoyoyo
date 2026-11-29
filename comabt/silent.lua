-- silent.lua  (Combat tab > Silent page)
-- ASCII only, conservative syntax (no += and no continue).
--
-- Changes from last version:
--   - ShowFOV = false at start
--   - Raycast method fixed: casts toward target, confirms first hit IS the target char
--   - Sticky Aim: once locked onto a player, stays on them until they die / leave FOV / leave game

local CONFIG = {
    Enabled         = false,
    Key             = Enum.KeyCode.U,
    Mode            = "Toggle",
    Method          = "Normal",
    HitPart         = "HumanoidRootPart",
    FOVShape        = "Circle",
    ShowFOV         = false,       -- off by default
    FOVColor        = Color3.fromRGB(255, 60, 60),
    FOVThickness    = 1,
    FOVFilled       = false,
    FOVOpacity      = 0.8,
    StickyAim       = false,
    TeamCheck       = true,
    ForceFieldCheck = true,
    HealthCheck     = false,
    MinHealth       = 20,
    KnockedCheck    = false,
    MinDist         = 0,
    MaxDist         = 1000,
    FOVRadius       = 150,
    HeadOffset      = 0,
    PredictionX     = 1,
    PredictionY     = 1,
    Hitchance       = 100,
}

local RANGES = {
    MinDist      = { 0, 5000 },
    MaxDist      = { 0, 5000 },
    MinHealth    = { 0, 100 },
    FOVRadius    = { 10, 800 },
    FOVThickness = { 1, 6 },
    FOVOpacity   = { 0, 1 },
    HeadOffset   = { -20, 20 },
    PredictionX  = { 1, 20 },
    PredictionY  = { 1, 20 },
    Hitchance    = { 1, 100 },
}

local ENUMS = {
    Mode     = { "Hold", "Toggle", "Always" },
    Method   = { "Normal", "Raycast" },
    HitPart  = {
        "HumanoidRootPart",
        "Head",
        "Torso",
        "UpperTorso",
        "RightUpperArm",
        "LeftUpperArm",
        "RightLowerArm",
        "LeftLowerArm",
        "RightHand",
        "LeftHand",
        "RightUpperLeg",
        "LeftUpperLeg",
        "RightLowerLeg",
        "LeftLowerLeg",
        "RightFoot",
        "LeftFoot",
    },
    FOVShape = { "Circle", "Square" },
}

local BOOLS = {
    Enabled         = true,
    ShowFOV         = true,
    StickyAim       = true,
    TeamCheck       = true,
    ForceFieldCheck = true,
    HealthCheck     = true,
    KnockedCheck    = true,
    FOVFilled       = true,
}

local KEY_SHORT = {
    LeftControl  = "LCtrl",  RightControl = "RCtrl",
    LeftShift    = "LShift", RightShift   = "RShift",
    LeftAlt      = "LAlt",   RightAlt     = "RAlt",
    Zero         = "0",      One          = "1",    Two    = "2",
    Three        = "3",      Four         = "4",    Five   = "5",
    Six          = "6",      Seven        = "7",    Eight  = "8",
    Nine         = "9",      Return       = "Enter", Backquote = "`",
}

local PART_FALLBACKS = {
    HumanoidRootPart = { "HumanoidRootPart", "Torso",      "UpperTorso"      },
    Head             = { "Head"                                                },
    Torso            = { "UpperTorso",        "Torso",      "HumanoidRootPart" },
    UpperTorso       = { "UpperTorso",        "Torso",      "HumanoidRootPart" },
    RightUpperArm    = { "RightUpperArm",     "Right Arm",  "HumanoidRootPart" },
    LeftUpperArm     = { "LeftUpperArm",      "Left Arm",   "HumanoidRootPart" },
    RightLowerArm    = { "RightLowerArm",     "Right Arm",  "HumanoidRootPart" },
    LeftLowerArm     = { "LeftLowerArm",      "Left Arm",   "HumanoidRootPart" },
    RightHand        = { "RightHand",         "Right Arm",  "HumanoidRootPart" },
    LeftHand         = { "LeftHand",          "Left Arm",   "HumanoidRootPart" },
    RightUpperLeg    = { "RightUpperLeg",     "Right Leg",  "HumanoidRootPart" },
    LeftUpperLeg     = { "LeftUpperLeg",      "Left Leg",   "HumanoidRootPart" },
    RightLowerLeg    = { "RightLowerLeg",     "Right Leg",  "HumanoidRootPart" },
    LeftLowerLeg     = { "LeftLowerLeg",      "Left Leg",   "HumanoidRootPart" },
    RightFoot        = { "RightFoot",         "Right Leg",  "HumanoidRootPart" },
    LeftFoot         = { "LeftFoot",          "Left Leg",   "HumanoidRootPart" },
}

---------------------------------------------------------------------
-- ENGINE
---------------------------------------------------------------------
local function createSilentAim(userOpts)
    local Players          = game:GetService("Players")
    local RunService       = game:GetService("RunService")
    local UserInputService = game:GetService("UserInputService")

    local LocalPlayer = Players.LocalPlayer
    local Camera      = workspace.CurrentCamera

    local S = {}
    for k, v in pairs(CONFIG) do
        S[k] = v
    end

    local running        = true
    local armed          = false
    local hitOverride    = nil
    local targetOverride = nil
    local stickyPlayer   = nil   -- sticky aim: locked player reference
    local conns          = {}
    local stateCbs       = {}
    local lastNote       = ""

    -- FOV drawings
    local fovCircle = nil
    local fovSquare = nil
    do
        local ok1, c = pcall(function()
            local d           = Drawing.new("Circle")
            d.Visible         = false
            d.Color           = S.FOVColor
            d.Thickness       = S.FOVThickness
            d.Filled          = S.FOVFilled
            d.Transparency    = 1 - S.FOVOpacity
            d.NumSides        = 64
            d.Radius          = S.FOVRadius
            return d
        end)
        if ok1 then
            fovCircle = c
        end
        local ok2, q = pcall(function()
            local d           = Drawing.new("Square")
            d.Visible         = false
            d.Color           = S.FOVColor
            d.Thickness       = S.FOVThickness
            d.Filled          = S.FOVFilled
            d.Transparency    = 1 - S.FOVOpacity
            return d
        end)
        if ok2 then
            fovSquare = q
        end
    end

    local function updateFovDraw(mousePos)
        if fovCircle then
            fovCircle.Visible = false
        end
        if fovSquare then
            fovSquare.Visible = false
        end
        if not S.ShowFOV then
            return
        end
        local r   = S.FOVRadius
        local col = S.FOVColor
        local th  = S.FOVThickness
        local fil = S.FOVFilled
        local tr  = 1 - S.FOVOpacity
        if S.FOVShape == "Circle" and fovCircle then
            fovCircle.Position     = mousePos
            fovCircle.Radius       = r
            fovCircle.Color        = col
            fovCircle.Thickness    = th
            fovCircle.Filled       = fil
            fovCircle.Transparency = tr
            fovCircle.Visible      = true
        elseif S.FOVShape == "Square" and fovSquare then
            fovSquare.Position     = Vector2.new(mousePos.X - r, mousePos.Y - r)
            fovSquare.Size         = Vector2.new(r * 2, r * 2)
            fovSquare.Color        = col
            fovSquare.Thickness    = th
            fovSquare.Filled       = fil
            fovSquare.Transparency = tr
            fovSquare.Visible      = true
        end
    end

    local function notify()
        local key = tostring(S.Enabled) .. tostring(armed)
        if key == lastNote then
            return
        end
        lastNote = key
        for i = 1, #stateCbs do
            pcall(stateCbs[i], S.Enabled, armed)
        end
    end

    local function isKnocked(char)
        local be = char:FindFirstChild("BodyEffects")
        if not be then
            local folder = workspace:FindFirstChild("Players")
            if folder then
                local model = folder:FindFirstChild(char.Name)
                if model then
                    be = model:FindFirstChild("BodyEffects")
                end
            end
        end
        if be then
            local ko = be:FindFirstChild("K.O")
            if ko and ko:IsA("BoolValue") then
                return ko.Value
            end
        end
        return false
    end

    local function isValidTarget(player, char, hum)
        if hum.Health <= 0 then
            return false
        end
        if S.KnockedCheck and isKnocked(char) then
            return false
        end
        if S.TeamCheck and player.Team ~= nil and player.Team == LocalPlayer.Team then
            return false
        end
        if S.ForceFieldCheck and char:FindFirstChildOfClass("ForceField") then
            return false
        end
        if S.HealthCheck then
            local maxHp = hum.MaxHealth
            if maxHp <= 0 then
                maxHp = 100
            end
            if hum.Health / maxHp * 100 < S.MinHealth then
                return false
            end
        end
        return true
    end

    local function inFOV(screenPos, mousePos)
        local dx = screenPos.X - mousePos.X
        local dy = screenPos.Y - mousePos.Y
        if S.FOVShape == "Square" then
            return math.abs(dx) <= S.FOVRadius and math.abs(dy) <= S.FOVRadius
        end
        return math.sqrt(dx * dx + dy * dy) <= S.FOVRadius
    end

    local function getHitPart(char)
        local wantedName = S.HitPart
        local fallbacks  = PART_FALLBACKS[wantedName] or { wantedName, "HumanoidRootPart" }
        for i = 1, #fallbacks do
            local p = char:FindFirstChild(fallbacks[i])
            if p then
                return p
            end
        end
        return nil
    end

    local function applyPrediction(part)
        local base = part.Position + Vector3.new(0, S.HeadOffset, 0)
        local vel  = Vector3.new(0, 0, 0)
        local ok, v = pcall(function()
            return part.AssemblyLinearVelocity
        end)
        if ok and v then
            vel = v
        end
        -- scale: 1 = no prediction, 20 = full lead (~100ms equivalent)
        local px = (S.PredictionX - 1) / 19 * 0.1
        local py = (S.PredictionY - 1) / 19 * 0.1
        return base + Vector3.new(vel.X * px, vel.Y * py, vel.Z * px)
    end

    local function passesHitchance()
        if S.Hitchance >= 100 then
            return true
        end
        return math.random(1, 100) <= S.Hitchance
    end

    -- FIXED raycast: cast from camera toward target, DON'T exclude the target char.
    -- The first thing the ray hits must be a descendant of targetChar to confirm LOS.
    -- Excludes only localplayer's own character so the ray doesn't stop at our body.
    local rayParams = RaycastParams.new()
    rayParams.FilterType  = Enum.RaycastFilterType.Exclude
    rayParams.IgnoreWater = true

    local function rayCastConfirm(targetPart, targetChar)
        local camPos = Camera.CFrame.Position
        local aimPos = applyPrediction(targetPart)
        local dir    = aimPos - camPos
        local dist   = dir.Magnitude
        if dist < 0.1 then
            return true, aimPos
        end

        -- only exclude our own character, NOT the target
        local excl = {}
        local own  = LocalPlayer.Character
        if own then
            excl[1] = own
        end
        rayParams.FilterDescendantsInstances = excl

        local res = workspace:Raycast(camPos, dir.Unit * (dist + 2), rayParams)
        if res == nil then
            -- nothing in the way at all, fine
            return true, aimPos
        end
        -- first thing hit must belong to the target character
        if res.Instance:IsDescendantOf(targetChar) then
            return true, aimPos
        end
        -- something else is in the way
        return false, nil
    end

    -- check if a sticky-locked player is still a valid target
    local function isStickyStillValid(plr)
        if plr == nil then
            return false
        end
        local char = plr.Character
        if not char then
            return false
        end
        local hum  = char:FindFirstChildOfClass("Humanoid")
        local root = char:FindFirstChild("HumanoidRootPart")
        if not hum or not root then
            return false
        end
        if not isValidTarget(plr, char, hum) then
            return false
        end
        -- still needs to be within max distance (no FOV check while sticky)
        local wDist = (root.Position - Camera.CFrame.Position).Magnitude
        if wDist < S.MinDist or wDist > S.MaxDist then
            return false
        end
        return true
    end

    local function getNearestTarget()
        local mousePos = UserInputService:GetMouseLocation()

        -- sticky aim: if we have a locked player and they are still valid, stay on them
        if S.StickyAim and stickyPlayer ~= nil then
            if isStickyStillValid(stickyPlayer) then
                local char = stickyPlayer.Character
                local part = getHitPart(char)
                if part then
                    local aimPos = nil
                    if S.Method == "Raycast" then
                        local ok, pos = rayCastConfirm(part, char)
                        if ok then
                            aimPos = pos
                        end
                    else
                        aimPos = applyPrediction(part)
                    end
                    if aimPos then
                        return stickyPlayer, part, aimPos
                    end
                end
            end
            -- sticky target no longer valid, clear it
            stickyPlayer = nil
        end

        -- normal scan: find nearest player inside FOV
        local bestPlayer = nil
        local bestPart   = nil
        local bestAimPos = nil
        local bestDist   = S.FOVRadius + 1
        local all        = Players:GetPlayers()

        for i = 1, #all do
            local plr = all[i]
            if plr ~= LocalPlayer then
                local char = plr.Character
                if char then
                    local hum  = char:FindFirstChildOfClass("Humanoid")
                    local root = char:FindFirstChild("HumanoidRootPart")
                    if hum and root and isValidTarget(plr, char, hum) then
                        local worldPos        = root.Position + Vector3.new(0, S.HeadOffset, 0)
                        local screenPos, onScreen = Camera:WorldToViewportPoint(worldPos)
                        if onScreen then
                            local sDist = math.sqrt(
                                (screenPos.X - mousePos.X)^2 +
                                (screenPos.Y - mousePos.Y)^2
                            )
                            local wDist = (root.Position - Camera.CFrame.Position).Magnitude
                            if wDist >= S.MinDist and wDist <= S.MaxDist then
                                if inFOV(screenPos, mousePos) and sDist < bestDist then
                                    local part = getHitPart(char)
                                    if part then
                                        local aimPos = nil
                                        if S.Method == "Raycast" then
                                            local ok, pos = rayCastConfirm(part, char)
                                            if ok then
                                                aimPos = pos
                                            end
                                        else
                                            aimPos = applyPrediction(part)
                                        end
                                        if aimPos then
                                            bestDist   = sDist
                                            bestPlayer = plr
                                            bestPart   = part
                                            bestAimPos = aimPos
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end

        -- lock in sticky if enabled and we found someone
        if S.StickyAim and bestPlayer ~= nil then
            stickyPlayer = bestPlayer
        end

        return bestPlayer, bestPart, bestAimPos
    end

    local STEP_NAME = string.format("Y1SilentStep_%d_%d", math.floor(os.clock() * 1000), math.random(1, 1000000))
    pcall(function()
        RunService:UnbindFromRenderStep(STEP_NAME)
    end)

    RunService:BindToRenderStep(STEP_NAME, Enum.RenderPriority.Camera.Value + 1, function()
        local mousePos = UserInputService:GetMouseLocation()

        if not running or not armed then
            hitOverride    = nil
            targetOverride = nil
            updateFovDraw(mousePos)
            return
        end

        updateFovDraw(mousePos)

        if not passesHitchance() then
            hitOverride    = nil
            targetOverride = nil
            return
        end

        local plr, part, aimPos = getNearestTarget()
        if plr and part and aimPos then
            hitOverride    = aimPos
            targetOverride = part
        else
            hitOverride    = nil
            targetOverride = nil
        end
    end)

    -- metatable hook
    local mouse    = LocalPlayer:GetMouse()
    local mouseMT  = getrawmetatable(game)
    local oldIndex = mouseMT.__index

    setreadonly(mouseMT, false)
    mouseMT.__index = newcclosure(function(self, key)
        if running and armed and self == mouse then
            if key == "Hit" and hitOverride and S.Method == "Normal" then
                return CFrame.new(hitOverride)
            end
            if key == "Target" and targetOverride and targetOverride.Parent and S.Method == "Normal" then
                return targetOverride
            end
        end
        return oldIndex(self, key)
    end)
    setreadonly(mouseMT, true)

    local function setArmed(v)
        if not S.Enabled or not running then
            v = false
        end
        armed = v
        if not v then
            hitOverride    = nil
            targetOverride = nil
            stickyPlayer   = nil   -- clear sticky when disarmed
        end
        notify()
    end

    local function refreshArmed()
        if S.Enabled and S.Mode == "Always" then
            setArmed(true)
        else
            setArmed(false)
        end
    end

    local function matches(input, bind)
        if bind.EnumType == Enum.KeyCode then
            return input.KeyCode == bind
        end
        return input.UserInputType == bind
    end

    conns[#conns + 1] = UserInputService.InputBegan:Connect(function(input, processed)
        if not running or not S.Enabled or S.Mode == "Always" then
            return
        end
        if not matches(input, S.Key) then
            return
        end
        local isMouse = S.Key.EnumType ~= Enum.KeyCode
        if processed and not isMouse then
            return
        end
        if S.Mode == "Hold" then
            setArmed(true)
        else
            setArmed(not armed)
        end
    end)

    conns[#conns + 1] = UserInputService.InputEnded:Connect(function(input)
        if running and S.Mode == "Hold" and matches(input, S.Key) then
            setArmed(false)
        end
    end)

    -- clear sticky when a player leaves
    conns[#conns + 1] = Players.PlayerRemoving:Connect(function(plr)
        if stickyPlayer == plr then
            stickyPlayer = nil
        end
    end)

    local api = { Settings = S }

    function api:Set(name, value)
        if type(name) ~= "string" or CONFIG[name] == nil then
            return false
        end
        if name == "Key" then
            if typeof(value) ~= "EnumItem" then
                return false
            end
            if value.EnumType ~= Enum.KeyCode and value.EnumType ~= Enum.UserInputType then
                return false
            end
            S.Key = value
            setArmed(false)
            return true
        end
        if name == "FOVColor" then
            if typeof(value) ~= "Color3" then
                return false
            end
            S.FOVColor = value
            return true
        end
        if ENUMS[name] then
            local list = ENUMS[name]
            for i = 1, #list do
                if list[i] == value then
                    S[name] = value
                    if name == "Mode" then
                        refreshArmed()
                    end
                    return true
                end
            end
            return false
        end
        if BOOLS[name] then
            if type(value) ~= "boolean" then
                return false
            end
            S[name] = value
            if name == "Enabled" then
                refreshArmed()
            end
            if name == "StickyAim" and not value then
                stickyPlayer = nil
            end
            return true
        end
        if RANGES[name] then
            if type(value) ~= "number" then
                return false
            end
            S[name] = math.clamp(value, RANGES[name][1], RANGES[name][2])
            return true
        end
        return false
    end

    function api:Get(name)
        return S[name]
    end

    function api:SetEnabled(on)
        api:Set("Enabled", on and true or false)
    end

    function api:IsEnabled()
        return S.Enabled
    end

    function api:IsArmed()
        return armed
    end

    function api:OnState(fn)
        if type(fn) == "function" then
            stateCbs[#stateCbs + 1] = fn
        end
    end

    function api:GetDebug()
        return {
            armed       = armed,
            hasOverride = hitOverride ~= nil,
            targetName  = targetOverride and targetOverride.Parent and targetOverride.Parent.Name or "none",
            sticky      = stickyPlayer and stickyPlayer.Name or "none",
            method      = S.Method,
        }
    end

    function api:Unload()
        if not running then
            return
        end
        running        = false
        armed          = false
        hitOverride    = nil
        targetOverride = nil
        stickyPlayer   = nil
        S.Enabled      = false

        setreadonly(mouseMT, false)
        mouseMT.__index = oldIndex
        setreadonly(mouseMT, true)

        pcall(function()
            RunService:UnbindFromRenderStep(STEP_NAME)
        end)
        if fovCircle then
            pcall(function()
                fovCircle:Remove()
            end)
            fovCircle = nil
        end
        if fovSquare then
            pcall(function()
                fovSquare:Remove()
            end)
            fovSquare = nil
        end
        for i = 1, #conns do
            pcall(function()
                conns[i]:Disconnect()
            end)
        end
        conns    = {}
        stateCbs = {}
        notify()
    end

    if type(userOpts) == "table" then
        for k, v in pairs(userOpts) do
            api:Set(k, v)
        end
    end
    refreshArmed()

    return api
end

---------------------------------------------------------------------
-- PAGE
---------------------------------------------------------------------
local Silent = {}

local PANELS = {
    { id = "Main",   title = "Silent Aim", tall = true,  icon = "target"  },
    { id = "Checks", title = "Checks",     tall = false, icon = "check"   },
    { id = "Tuning", title = "Tuning",     tall = true,  icon = "diamond" },
}

local function sl(key, name, step, fmt)
    return { key = key, name = name, step = step, fmt = fmt, min = RANGES[key][1], max = RANGES[key][2] }
end

local SECTIONS = {
    -- Main
    { id = "silent",  panel = "Main",   title = "Silent Aim",   search = "Silent Aim",   words = "silent aim aimbot bullet redirect mouse",
        switch = "Enabled", keybind = true, mode = true,
        enums = {
            { key = "Method",   name = "Method"    },
            { key = "HitPart",  name = "Hit Part"  },
            { key = "FOVShape", name = "FOV Shape" },
        } },
    { id = "sticky",  panel = "Main",   title = "Sticky Aim",   search = "Silent Sticky Aim", words = "silent sticky aim lock target stay",
        switch = "StickyAim" },

    -- Checks
    { id = "team",    panel = "Checks", title = "Team Check",       search = "Silent Team Check",       words = "silent team teammates",
        switch = "TeamCheck" },
    { id = "ff",      panel = "Checks", title = "Forcefield Check", search = "Silent Forcefield Check", words = "silent forcefield shield spawn",
        switch = "ForceFieldCheck" },
    { id = "health",  panel = "Checks", title = "Health Check",     search = "Silent Health Check",     words = "silent health low hp",
        switch = "HealthCheck", sliders = { sl("MinHealth", "Min Health", 1, "%d%%") } },
    { id = "knocked", panel = "Checks", title = "Knocked Check",    search = "Silent Knocked Check",    words = "silent knocked ko down zee hood",
        switch = "KnockedCheck" },
    { id = "dist",    panel = "Checks", title = "Distance",         search = "Silent Distance",         words = "silent distance range min max studs",
        sliders = { sl("MinDist", "Min", 5, "%d"), sl("MaxDist", "Max", 5, "%d") } },

    -- Tuning
    { id = "fov",     panel = "Tuning", title = "FOV",              search = "Silent FOV",              words = "silent fov radius field view size",
        sliders = { sl("FOVRadius", "Radius", 5, "%d px") } },
    { id = "showfov", panel = "Tuning", title = "Show FOV",         search = "Silent Show FOV",         words = "silent show fov visual circle square draw",
        switch = "ShowFOV",
        boolrow   = { key = "FOVFilled", name = "Filled" },
        colorpick = { key = "FOVColor",  name = "FOV Color" },
        sliders   = { sl("FOVThickness", "Thickness", 1, "%d"), sl("FOVOpacity", "Opacity", 0.05, "%.2f") } },
    { id = "offset",  panel = "Tuning", title = "Head Offset",      search = "Silent Head Offset",      words = "silent head offset aim position vertical",
        sliders = { sl("HeadOffset", "Offset", 1, "%d") } },
    { id = "pred",    panel = "Tuning", title = "Prediction",       search = "Silent Prediction",       words = "silent prediction lead velocity movement",
        sliders = { sl("PredictionX", "Pred X", 1, "%d"), sl("PredictionY", "Pred Y", 1, "%d") } },
    { id = "hchance", panel = "Tuning", title = "Hitchance",        search = "Silent Hitchance",        words = "silent hitchance chance hit probability",
        sliders = { sl("Hitchance", "Chance", 1, "%d%%") } },
}

function Silent.build(container, T, H, ctx)
    if type(ctx) ~= "table" then
        ctx = {}
    end
    local TweenService     = game:GetService("TweenService")
    local UserInputService = game:GetService("UserInputService")

    local new, corner, stroke, label = H.new, H.corner, H.stroke, H.label
    local FAST   = T.FAST
    local SMOOTH = T.SMOOTH

    local GAP             = 14
    local HEAD            = 38
    local SPACE           = tonumber(ctx.SwitcherSpace) or 31
    local EXTRAS_SPACE    = 14
    local BODY_PAD_X      = 14
    local BODY_PAD_TOP    = 16
    local BODY_PAD_BOTTOM = 18
    local SECTION_GAP     = 18
    local HEADER_H        = 28
    local BOX_PAD         = 10
    local BOX_GAP         = 9
    local ROW_H           = 28
    local SLIDER_H        = 38
    local OPT_H           = 26
    local DD_W            = 116

    local running = true
    local conns   = {}

    local okEnv, env = pcall(getgenv)
    if not okEnv or type(env) ~= "table" then
        env = nil
    end
    if env and env.Y1_SILENTAIM then
        pcall(function()
            env.Y1_SILENTAIM:Unload()
        end)
    end
    local api = createSilentAim(CONFIG)
    if env then
        env.Y1_SILENTAIM = api
    end

    local root = new("Frame", {
        Name                   = "SilentRoot",
        Size                   = UDim2.fromScale(1, 1),
        BackgroundTransparency = 1,
        BorderSizePixel        = 0,
    }, container)

    new("UIListLayout", {
        FillDirection       = Enum.FillDirection.Horizontal,
        HorizontalAlignment = Enum.HorizontalAlignment.Left,
        VerticalAlignment   = Enum.VerticalAlignment.Top,
        SortOrder           = Enum.SortOrder.LayoutOrder,
        Padding             = UDim.new(0, GAP),
    }, root)

    local function headerIcon(parent, kind)
        local holder = new("Frame", {
            Name                   = "Icon",
            Position               = UDim2.fromOffset(14, (HEAD - 16) / 2),
            Size                   = UDim2.fromOffset(16, 16),
            BackgroundTransparency = 1,
            BorderSizePixel        = 0,
            ZIndex                 = 3,
        }, parent)
        local function bit(w, h, x, y, rot)
            local f = new("Frame", {
                AnchorPoint      = Vector2.new(0.5, 0.5),
                Position         = UDim2.new(0.5, x, 0.5, y),
                Size             = UDim2.fromOffset(w, h),
                Rotation         = rot or 0,
                BackgroundColor3 = T.ACCENT,
                BorderSizePixel  = 0,
                ZIndex           = 4,
            }, holder)
            corner(f, 1)
            return f
        end
        if kind == "target" then
            local r = new("Frame", {
                AnchorPoint            = Vector2.new(0.5, 0.5),
                Position               = UDim2.fromScale(0.5, 0.5),
                Size                   = UDim2.fromOffset(14, 14),
                BackgroundTransparency = 1,
                BorderSizePixel        = 0,
                ZIndex                 = 4,
            }, holder)
            corner(r, 100)
            stroke(r, T.ACCENT, 2, 0)
            local d = bit(4, 4, 0, 0)
            corner(d, 100)
        elseif kind == "check" then
            bit(5, 2, -3, 1.5, 45)
            bit(10, 2, 2, 0, -45)
        else
            local d = new("Frame", {
                AnchorPoint            = Vector2.new(0.5, 0.5),
                Position               = UDim2.fromScale(0.5, 0.5),
                Size                   = UDim2.fromOffset(9, 9),
                Rotation               = 45,
                BackgroundTransparency = 1,
                BorderSizePixel        = 0,
                ZIndex                 = 4,
            }, holder)
            corner(d, 2)
            stroke(d, T.ACCENT, 2, 0)
            bit(3, 3, 0, 0)
        end
        return holder
    end

    local bodies = {}
    local count  = #PANELS

    for i = 1, count do
        local def    = PANELS[i]
        local extraH = -EXTRAS_SPACE
        if def.tall then
            extraH = SPACE
        end
        local panel = new("Frame", {
            Name             = def.id .. "Panel",
            LayoutOrder      = i,
            Size             = UDim2.new(1 / count, -(GAP * (count - 1)) / count, 1, extraH),
            BackgroundColor3 = T.SIDEBAR_BG,
            BorderSizePixel  = 0,
            ClipsDescendants = true,
        }, root)
        corner(panel, 6)
        stroke(panel, T.BORDER, 1, 0)
        headerIcon(panel, def.icon)
        label(panel, def.title, UDim2.fromOffset(40, 0), UDim2.new(1, -108, 0, HEAD),
            Enum.Font.GothamBold, 14, T.TEXT_COLOR).ZIndex = 3

        local n = 0
        for k = 1, #SECTIONS do
            if SECTIONS[k].panel == def.id then
                n = n + 1
            end
        end
        local badge = new("Frame", {
            Name             = "Badge",
            AnchorPoint      = Vector2.new(1, 0.5),
            Position         = UDim2.new(1, -12, 0, HEAD / 2),
            Size             = UDim2.fromOffset(26, 20),
            BackgroundColor3 = T.CLUSTER_BG,
            BorderSizePixel  = 0,
            ZIndex           = 3,
        }, panel)
        corner(badge, 4)
        stroke(badge, T.BORDER, 1, 0)
        label(badge, tostring(n), UDim2.fromScale(0, 0), UDim2.fromScale(1, 1),
            Enum.Font.GothamMedium, 12, T.ICON, Enum.TextXAlignment.Center).ZIndex = 4

        new("Frame", {
            Name                   = "HeadLine",
            Position               = UDim2.fromOffset(0, HEAD),
            Size                   = UDim2.new(1, 0, 0, 1),
            BackgroundColor3       = T.ACCENT,
            BackgroundTransparency = 0.35,
            BorderSizePixel        = 0,
            ZIndex                 = 3,
        }, panel)

        local body = new("ScrollingFrame", {
            Name                 = "Body",
            Position             = UDim2.fromOffset(0, HEAD + 1),
            Size                 = UDim2.new(1, 0, 1, -(HEAD + 1)),
            BackgroundTransparency = 1,
            BorderSizePixel      = 0,
            ScrollBarThickness   = 2,
            ScrollBarImageColor3 = T.BORDER,
            CanvasSize           = UDim2.new(0, 0, 0, 0),
            AutomaticCanvasSize  = Enum.AutomaticSize.Y,
            ScrollingDirection   = Enum.ScrollingDirection.Y,
            ElasticBehavior      = Enum.ElasticBehavior.Never,
            ZIndex               = 2,
        }, panel)
        new("UIListLayout", {
            FillDirection       = Enum.FillDirection.Vertical,
            HorizontalAlignment = Enum.HorizontalAlignment.Center,
            SortOrder           = Enum.SortOrder.LayoutOrder,
            Padding             = UDim.new(0, SECTION_GAP),
        }, body)
        new("UIPadding", {
            PaddingLeft   = UDim.new(0, BODY_PAD_X),
            PaddingRight  = UDim.new(0, BODY_PAD_X),
            PaddingTop    = UDim.new(0, BODY_PAD_TOP),
            PaddingBottom = UDim.new(0, BODY_PAD_BOTTOM),
        }, body)
        bodies[def.id] = body
    end

    if ctx.Win then
        ctx.Win.CombatSilent = bodies.Main
    end

    local function keyLabel()
        local k = api:Get("Key")
        if k == nil or k == Enum.KeyCode.Unknown then
            return "None"
        end
        if k.EnumType == Enum.KeyCode then
            return k.Name
        end
        if k == Enum.UserInputType.MouseButton2 then
            return "Mouse 2"
        elseif k == Enum.UserInputType.MouseButton3 then
            return "Mouse 3"
        elseif k == Enum.UserInputType.MouseButton1 then
            return "Mouse 1"
        end
        return k.Name
    end

    local function shortKeyLabel()
        local k = api:Get("Key")
        if k ~= nil and k.EnumType == Enum.KeyCode and KEY_SHORT[k.Name] then
            return KEY_SHORT[k.Name]
        end
        return keyLabel()
    end

    local function syncHint()
        local win = ctx.Win
        if type(win) ~= "table" or type(win.SetHint) ~= "function" then
            return
        end
        if running and api:IsArmed() then
            local key = shortKeyLabel()
            if api:Get("Mode") == "Always" then
                key = "Always"
            end
            win:SetHint("SilentAim", { title = "Silent Aim", key = key, active = true })
        else
            win:SetHint("SilentAim", nil)
        end
    end
    api:OnState(function()
        if running then
            syncHint()
        end
    end)

    local dragSlider = nil
    local listening  = nil

    local function makeSwitch(row, startOn, onChange)
        local on = startOn
        local track = new("TextButton", {
            AutoButtonColor  = false,
            Text             = "",
            AnchorPoint      = Vector2.new(1, 0.5),
            Position         = UDim2.new(1, 0, 0.5, 0),
            Size             = UDim2.fromOffset(38, 20),
            BackgroundColor3 = T.CLUSTER_BG,
            BorderSizePixel  = 0,
        }, row)
        corner(track, 100)
        stroke(track, T.BORDER, 1, 0)
        local knob = new("Frame", {
            AnchorPoint      = Vector2.new(0, 0.5),
            Position         = UDim2.new(0, 3, 0.5, 0),
            Size             = UDim2.fromOffset(14, 14),
            BackgroundColor3 = T.DIM_TEXT,
            BorderSizePixel  = 0,
        }, track)
        corner(knob, 100)
        local function paint(animate)
            local pos      = UDim2.new(0, 3, 0.5, 0)
            local trackCol = T.CLUSTER_BG
            local knobCol  = T.DIM_TEXT
            if on then
                pos      = UDim2.new(0, 21, 0.5, 0)
                trackCol = T.JOIN_BG
                knobCol  = T.BLACK
            end
            if animate then
                TweenService:Create(knob, SMOOTH, { Position = pos }):Play()
            else
                knob.Position = pos
            end
            TweenService:Create(knob, FAST, { BackgroundColor3 = knobCol }):Play()
            TweenService:Create(track, FAST, { BackgroundColor3 = trackCol }):Play()
        end
        paint(false)
        track.Activated:Connect(function()
            on = not on
            paint(true)
            onChange(on)
        end)
    end

    local function makeBoolRow(parent, order, bspec)
        local row = new("Frame", {
            Name                   = bspec.name .. "Row",
            LayoutOrder            = order,
            Size                   = UDim2.new(1, 0, 0, ROW_H),
            BackgroundTransparency = 1,
            BorderSizePixel        = 0,
        }, parent)
        label(row, bspec.name, UDim2.fromOffset(0, 0), UDim2.new(1, -56, 1, 0),
            Enum.Font.GothamMedium, 12, T.ICON)
        makeSwitch(row, api:Get(bspec.key) and true or false, function(on)
            api:Set(bspec.key, on)
        end)
    end

    local function makeColorRow(parent, order, cspec)
        local function clamp01(v)
            return math.clamp(v, 0, 1)
        end
        local row = new("Frame", {
            Name                   = cspec.name .. "ColorRow",
            LayoutOrder            = order,
            Size                   = UDim2.new(1, 0, 0, ROW_H),
            AutomaticSize          = Enum.AutomaticSize.None,
            BackgroundTransparency = 1,
            BorderSizePixel        = 0,
            ClipsDescendants       = true,
        }, parent)
        local headerRow = new("Frame", {
            Name                   = "Header",
            Size                   = UDim2.new(1, 0, 0, ROW_H),
            BackgroundTransparency = 1,
            BorderSizePixel        = 0,
        }, row)
        label(headerRow, cspec.name, UDim2.fromOffset(0, 0), UDim2.new(1, -50, 1, 0),
            Enum.Font.GothamMedium, 12, T.ICON)
        local swatch = new("TextButton", {
            AutoButtonColor  = false,
            Text             = "",
            AnchorPoint      = Vector2.new(1, 0.5),
            Position         = UDim2.new(1, 0, 0.5, 0),
            Size             = UDim2.fromOffset(44, 20),
            BackgroundColor3 = api:Get(cspec.key),
            BorderSizePixel  = 0,
        }, headerRow)
        corner(swatch, 4)
        stroke(swatch, T.BORDER, 1, 0)

        local expanded = false
        local rgbArea  = new("Frame", {
            Name                   = "RGB",
            Position               = UDim2.fromOffset(0, ROW_H + 4),
            Size                   = UDim2.new(1, 0, 0, 3 * SLIDER_H + 8),
            BackgroundTransparency = 1,
            BorderSizePixel        = 0,
            Visible                = false,
        }, row)
        new("UIListLayout", {
            FillDirection       = Enum.FillDirection.Vertical,
            HorizontalAlignment = Enum.HorizontalAlignment.Center,
            SortOrder           = Enum.SortOrder.LayoutOrder,
            Padding             = UDim.new(0, 4),
        }, rgbArea)

        local channels  = { "R", "G", "B" }
        local fills     = {}
        local knobs     = {}
        local valLbls   = {}
        local tracks    = {}
        local activeChannel = nil

        local function getCurrentRGB()
            local c = api:Get(cspec.key)
            return c.R, c.G, c.B
        end

        local function rebuildColor(r, g, b)
            local col = Color3.new(clamp01(r), clamp01(g), clamp01(b))
            api:Set(cspec.key, col)
            swatch.BackgroundColor3 = col
        end

        local function refreshBars()
            local r, g, b = getCurrentRGB()
            local vals    = { r, g, b }
            for i = 1, 3 do
                local fr = vals[i]
                fills[i].Size     = UDim2.new(fr, 0, 1, 0)
                knobs[i].Position = UDim2.new(fr, 0, 0.5, 0)
                valLbls[i].Text   = tostring(math.floor(vals[i] * 255 + 0.5))
            end
        end

        for ci = 1, 3 do
            local chRow = new("Frame", {
                LayoutOrder            = ci,
                Size                   = UDim2.new(1, 0, 0, SLIDER_H),
                BackgroundTransparency = 1,
                BorderSizePixel        = 0,
            }, rgbArea)
            label(chRow, channels[ci], UDim2.fromOffset(0, 0), UDim2.new(0, 14, 0, 18),
                Enum.Font.GothamBold, 12, T.TEXT_COLOR)
            local vl = label(chRow, "255", UDim2.new(0, 14, 0, 0), UDim2.new(1, -14, 0, 18),
                Enum.Font.GothamMedium, 12, T.DIM_TEXT, Enum.TextXAlignment.Right)
            valLbls[ci] = vl
            local track = new("Frame", {
                Position         = UDim2.fromOffset(3, 27),
                Size             = UDim2.new(1, -6, 0, 6),
                BackgroundColor3 = T.BORDER,
                BorderSizePixel  = 0,
            }, chRow)
            corner(track, 3)
            tracks[ci] = track
            local fill = new("Frame", {
                Size             = UDim2.new(1, 0, 1, 0),
                BackgroundColor3 = T.ACCENT,
                BorderSizePixel  = 0,
            }, track)
            corner(fill, 3)
            fills[ci] = fill
            local knob = new("Frame", {
                AnchorPoint      = Vector2.new(0.5, 0.5),
                Position         = UDim2.new(1, 0, 0.5, 0),
                Size             = UDim2.fromOffset(6, 14),
                BackgroundColor3 = T.ICON_HOVER,
                BorderSizePixel  = 0,
                ZIndex           = 2,
            }, track)
            corner(knob, 2)
            knobs[ci] = knob

            local idx     = ci
            local hitArea = new("TextButton", {
                AutoButtonColor    = false,
                Text               = "",
                Position           = UDim2.fromOffset(0, 18),
                Size               = UDim2.new(1, 0, 0, 20),
                BackgroundTransparency = 1,
                BorderSizePixel    = 0,
                ZIndex             = 3,
            }, chRow)
            hitArea.InputBegan:Connect(function(input)
                if input.UserInputType == Enum.UserInputType.MouseButton1
                    or input.UserInputType == Enum.UserInputType.Touch then
                    activeChannel = idx
                    local w = track.AbsoluteSize.X
                    if w > 0 then
                        local fr = math.clamp((input.Position.X - track.AbsolutePosition.X) / w, 0, 1)
                        local r, g, b = getCurrentRGB()
                        local vals    = { r, g, b }
                        vals[idx]     = fr
                        rebuildColor(vals[1], vals[2], vals[3])
                        refreshBars()
                    end
                end
            end)
        end

        conns[#conns + 1] = UserInputService.InputChanged:Connect(function(input)
            if not activeChannel then
                return
            end
            if input.UserInputType == Enum.UserInputType.MouseMovement
                or input.UserInputType == Enum.UserInputType.Touch then
                local idx   = activeChannel
                local track = tracks[idx]
                if track then
                    local w = track.AbsoluteSize.X
                    if w > 0 then
                        local fr = math.clamp((input.Position.X - track.AbsolutePosition.X) / w, 0, 1)
                        local r, g, b = getCurrentRGB()
                        local vals    = { r, g, b }
                        vals[idx]     = fr
                        rebuildColor(vals[1], vals[2], vals[3])
                        refreshBars()
                    end
                end
            end
        end)
        conns[#conns + 1] = UserInputService.InputEnded:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1
                or input.UserInputType == Enum.UserInputType.Touch then
                activeChannel = nil
            end
        end)

        swatch.Activated:Connect(function()
            expanded = not expanded
            if expanded then
                refreshBars()
                rgbArea.Visible = true
                TweenService:Create(row, FAST, {
                    Size = UDim2.new(1, 0, 0, ROW_H + 4 + 3 * SLIDER_H + 8),
                }):Play()
            else
                rgbArea.Visible = false
                TweenService:Create(row, FAST, {
                    Size = UDim2.new(1, 0, 0, ROW_H),
                }):Play()
            end
        end)

        refreshBars()
    end

    local function makeDropdown(parent, order, title, options, getValue, setValue)
        local R     = { open = false }
        local listH = #options * OPT_H + 6
        R.item = new("Frame", {
            Name                   = title .. "Row",
            LayoutOrder            = order,
            Size                   = UDim2.new(1, 0, 0, ROW_H),
            BackgroundTransparency = 1,
            BorderSizePixel        = 0,
            ClipsDescendants       = true,
        }, parent)
        label(R.item, title, UDim2.fromOffset(0, 0), UDim2.new(1, -(DD_W + 8), 0, ROW_H),
            Enum.Font.GothamMedium, 12, T.ICON)
        local btn = new("TextButton", {
            AutoButtonColor  = false,
            Text             = "",
            AnchorPoint      = Vector2.new(1, 0),
            Position         = UDim2.new(1, 0, 0, 0),
            Size             = UDim2.fromOffset(DD_W, ROW_H),
            BackgroundColor3 = T.CLUSTER_BG,
            BorderSizePixel  = 0,
        }, R.item)
        corner(btn, 5)
        stroke(btn, T.BORDER, 1, 0)
        local valLbl = label(btn, "", UDim2.fromOffset(10, 0), UDim2.new(1, -30, 1, 0),
            Enum.Font.GothamMedium, 12, T.ICON_HOVER)
        local arrow = new("Frame", {
            AnchorPoint            = Vector2.new(0.5, 0.5),
            Position               = UDim2.new(1, -15, 0.5, 0),
            Size                   = UDim2.fromOffset(12, 12),
            BackgroundTransparency = 1,
            BorderSizePixel        = 0,
        }, btn)
        local arms = {}
        local function addArm(x, rot)
            local a = new("Frame", {
                AnchorPoint      = Vector2.new(0.5, 0.5),
                Position         = UDim2.new(0.5, x, 0.5, 0),
                Size             = UDim2.fromOffset(7, 2),
                Rotation         = rot,
                BackgroundColor3 = T.DIM_TEXT,
                BorderSizePixel  = 0,
            }, arrow)
            corner(a, 1)
            arms[#arms + 1] = a
        end
        addArm(-2.5, 45)
        addArm(2.5, -45)
        local over = false
        local function paintArrow()
            local c = T.DIM_TEXT
            if over or R.open then
                c = T.ICON_HOVER
            end
            for i = 1, #arms do
                TweenService:Create(arms[i], FAST, { BackgroundColor3 = c }):Play()
            end
            local rot = 0
            if R.open then
                rot = 180
            end
            TweenService:Create(arrow, SMOOTH, { Rotation = rot }):Play()
        end
        btn.MouseEnter:Connect(function()
            over = true
            paintArrow()
            TweenService:Create(btn, FAST, { BackgroundColor3 = T.HOVER_GREY }):Play()
        end)
        btn.MouseLeave:Connect(function()
            over = false
            paintArrow()
            TweenService:Create(btn, FAST, { BackgroundColor3 = T.CLUSTER_BG }):Play()
        end)
        local list = new("Frame", {
            Position         = UDim2.fromOffset(0, ROW_H + 4),
            Size             = UDim2.new(1, 0, 0, listH),
            BackgroundColor3 = T.CLUSTER_BG,
            BorderSizePixel  = 0,
        }, R.item)
        corner(list, 5)
        stroke(list, T.BORDER, 1, 0)
        local optBtns = {}
        local function paintOptions()
            local now = getValue()
            for i = 1, #optBtns do
                if options[i] == now then
                    optBtns[i].BackgroundTransparency = 0
                else
                    optBtns[i].BackgroundTransparency = 1
                end
            end
        end
        function R.refresh()
            valLbl.Text = tostring(getValue())
            paintOptions()
        end
        function R.setOpen(o)
            R.open = o
            local h = ROW_H
            if o then
                h = ROW_H + 4 + listH
            end
            TweenService:Create(R.item, FAST, { Size = UDim2.new(1, 0, 0, h) }):Play()
            paintArrow()
        end
        for i = 1, #options do
            local ob = new("TextButton", {
                AutoButtonColor    = false,
                Text               = "",
                Position           = UDim2.fromOffset(3, 3 + (i - 1) * OPT_H),
                Size               = UDim2.new(1, -6, 0, OPT_H - 2),
                BackgroundColor3   = T.HOVER_GREY,
                BackgroundTransparency = 1,
                BorderSizePixel    = 0,
            }, list)
            corner(ob, 4)
            label(ob, options[i], UDim2.fromOffset(10, 0), UDim2.new(1, -20, 1, 0),
                Enum.Font.GothamMedium, 12, T.TEXT_COLOR)
            optBtns[i] = ob
            ob.MouseEnter:Connect(function()
                ob.BackgroundTransparency = 0
            end)
            ob.MouseLeave:Connect(function()
                if options[i] == getValue() then
                    ob.BackgroundTransparency = 0
                else
                    ob.BackgroundTransparency = 1
                end
            end)
            ob.Activated:Connect(function()
                setValue(options[i])
                R.refresh()
                R.setOpen(false)
            end)
        end
        btn.Activated:Connect(function()
            R.setOpen(not R.open)
        end)
        R.refresh()
        return R
    end

    local function makeSlider(parent, order, spec)
        local SL = {}
        SL.row = new("Frame", {
            Name                   = spec.name .. "Slider",
            LayoutOrder            = order,
            Size                   = UDim2.new(1, 0, 0, SLIDER_H),
            BackgroundTransparency = 1,
            BorderSizePixel        = 0,
        }, parent)
        label(SL.row, spec.name, UDim2.fromOffset(0, 0), UDim2.new(0.6, 0, 0, 18),
            Enum.Font.GothamMedium, 12, T.TEXT_COLOR)
        local valLbl = label(SL.row, "", UDim2.new(0.6, 0, 0, 0), UDim2.new(0.4, 0, 0, 18),
            Enum.Font.GothamMedium, 12, T.DIM_TEXT, Enum.TextXAlignment.Right)
        local track = new("Frame", {
            Position         = UDim2.fromOffset(3, 27),
            Size             = UDim2.new(1, -6, 0, 6),
            BackgroundColor3 = T.BORDER,
            BorderSizePixel  = 0,
        }, SL.row)
        corner(track, 3)
        local fill = new("Frame", {
            Size             = UDim2.new(0, 0, 1, 0),
            BackgroundColor3 = T.ACCENT,
            BorderSizePixel  = 0,
        }, track)
        corner(fill, 3)
        local knob = new("Frame", {
            AnchorPoint      = Vector2.new(0.5, 0.5),
            Position         = UDim2.new(0, 0, 0.5, 0),
            Size             = UDim2.fromOffset(6, 14),
            BackgroundColor3 = T.ICON_HOVER,
            BorderSizePixel  = 0,
            ZIndex           = 2,
        }, track)
        corner(knob, 2)
        local hit = new("TextButton", {
            AutoButtonColor    = false,
            Text               = "",
            Position           = UDim2.fromOffset(0, 18),
            Size               = UDim2.new(1, 0, 0, 20),
            BackgroundTransparency = 1,
            BorderSizePixel    = 0,
            ZIndex             = 3,
        }, SL.row)
        function SL.refresh()
            local v  = api:Get(spec.key)
            local fr = (v - spec.min) / (spec.max - spec.min)
            fill.Size     = UDim2.new(fr, 0, 1, 0)
            knob.Position = UDim2.new(fr, 0, 0.5, 0)
            valLbl.Text   = string.format(spec.fmt, v)
        end
        function SL.setFromX(px)
            local w = track.AbsoluteSize.X
            if w <= 0 then
                return
            end
            local fr = math.clamp((px - track.AbsolutePosition.X) / w, 0, 1)
            local v  = spec.min + math.floor(fr * (spec.max - spec.min) / spec.step + 0.5) * spec.step
            api:Set(spec.key, math.clamp(v, spec.min, spec.max))
            SL.refresh()
        end
        hit.InputBegan:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1
                or input.UserInputType == Enum.UserInputType.Touch then
                dragSlider = SL
                SL.setFromX(input.Position.X)
            end
        end)
        SL.refresh()
        return SL
    end

    conns[#conns + 1] = UserInputService.InputChanged:Connect(function(input)
        if not dragSlider then
            return
        end
        if input.UserInputType == Enum.UserInputType.MouseMovement
            or input.UserInputType == Enum.UserInputType.Touch then
            dragSlider.setFromX(input.Position.X)
        end
    end)
    conns[#conns + 1] = UserInputService.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            dragSlider = nil
        end
    end)

    local sections = {}

    local function buildSection(body, def, order)
        local outer = new("Frame", {
            Name                   = def.id .. "Section",
            LayoutOrder            = order,
            Size                   = UDim2.new(1, 0, 0, 0),
            AutomaticSize          = Enum.AutomaticSize.Y,
            BackgroundTransparency = 1,
            BorderSizePixel        = 0,
        }, body)
        local sec = new("Frame", {
            Name                   = "Content",
            Size                   = UDim2.new(1, 0, 0, 0),
            AutomaticSize          = Enum.AutomaticSize.Y,
            BackgroundTransparency = 1,
            BorderSizePixel        = 0,
        }, outer)
        new("UIListLayout", {
            FillDirection       = Enum.FillDirection.Vertical,
            HorizontalAlignment = Enum.HorizontalAlignment.Center,
            SortOrder           = Enum.SortOrder.LayoutOrder,
            Padding             = UDim.new(0, 12),
        }, sec)

        local n = 0
        local function nextOrder()
            n = n + 1
            return n
        end

        local head = new("Frame", {
            Name                   = "Header",
            LayoutOrder            = nextOrder(),
            Size                   = UDim2.new(1, 0, 0, HEADER_H),
            BackgroundTransparency = 1,
            BorderSizePixel        = 0,
        }, sec)
        label(head, def.title, UDim2.fromOffset(2, 0), UDim2.new(1, -56, 1, 0),
            Enum.Font.GothamBold, 14, T.TEXT_COLOR)
        if def.switch then
            makeSwitch(head, api:Get(def.switch) and true or false, function(on)
                api:Set(def.switch, on)
                syncHint()
            end)
        end

        local hasBox = def.keybind or def.mode or def.enums or def.sliders
            or def.colorpick or def.boolrow
        local box = nil
        if hasBox then
            box = new("Frame", {
                Name                   = "Settings",
                LayoutOrder            = nextOrder(),
                Size                   = UDim2.new(1, 0, 0, 0),
                AutomaticSize          = Enum.AutomaticSize.Y,
                BackgroundColor3       = T.WELL,
                BorderSizePixel        = 0,
            }, sec)
            corner(box, 6)
            stroke(box, T.BORDER, 1, 0)
            new("UIPadding", {
                PaddingLeft   = UDim.new(0, BOX_PAD),
                PaddingRight  = UDim.new(0, BOX_PAD),
                PaddingTop    = UDim.new(0, BOX_PAD),
                PaddingBottom = UDim.new(0, BOX_PAD),
            }, box)
            new("UIListLayout", {
                FillDirection       = Enum.FillDirection.Vertical,
                HorizontalAlignment = Enum.HorizontalAlignment.Center,
                SortOrder           = Enum.SortOrder.LayoutOrder,
                Padding             = UDim.new(0, BOX_GAP),
            }, box)
            local bn = 0
            local function boxOrder()
                bn = bn + 1
                return bn
            end

            if def.keybind then
                local kr = new("Frame", {
                    Name                   = "KeybindRow",
                    LayoutOrder            = boxOrder(),
                    Size                   = UDim2.new(1, 0, 0, ROW_H),
                    BackgroundTransparency = 1,
                    BorderSizePixel        = 0,
                }, box)
                label(kr, "Keybind", UDim2.fromOffset(0, 0), UDim2.new(1, -(DD_W + 8), 1, 0),
                    Enum.Font.GothamMedium, 12, T.ICON)
                local keyBtn = new("TextButton", {
                    AutoButtonColor  = false,
                    AnchorPoint      = Vector2.new(1, 0),
                    Position         = UDim2.new(1, 0, 0, 0),
                    Size             = UDim2.fromOffset(DD_W, ROW_H),
                    BackgroundColor3 = T.CLUSTER_BG,
                    BorderSizePixel  = 0,
                    Font             = Enum.Font.GothamMedium,
                    TextSize         = 12,
                    TextColor3       = T.ICON_HOVER,
                    Text             = keyLabel(),
                    TextTruncate     = Enum.TextTruncate.AtEnd,
                }, kr)
                corner(keyBtn, 5)
                stroke(keyBtn, T.BORDER, 1, 0)
                keyBtn.MouseEnter:Connect(function()
                    TweenService:Create(keyBtn, FAST, { BackgroundColor3 = T.HOVER_GREY }):Play()
                end)
                keyBtn.MouseLeave:Connect(function()
                    TweenService:Create(keyBtn, FAST, { BackgroundColor3 = T.CLUSTER_BG }):Play()
                end)
                keyBtn.Activated:Connect(function()
                    if listening == keyBtn then
                        listening   = nil
                        keyBtn.Text = keyLabel()
                        return
                    end
                    if listening then
                        listening.Text = keyLabel()
                    end
                    listening   = keyBtn
                    keyBtn.Text = "Press a key..."
                end)
            end

            if def.mode then
                makeDropdown(box, boxOrder(), "Mode", ENUMS.Mode,
                    function()
                        return api:Get("Mode")
                    end,
                    function(v)
                        api:Set("Mode", v)
                        syncHint()
                    end)
            end

            if def.enums then
                for i = 1, #def.enums do
                    local e = def.enums[i]
                    makeDropdown(box, boxOrder(), e.name, ENUMS[e.key],
                        function()
                            return api:Get(e.key)
                        end,
                        function(v)
                            api:Set(e.key, v)
                        end)
                end
            end

            if def.boolrow then
                makeBoolRow(box, boxOrder(), def.boolrow)
            end

            if def.colorpick then
                makeColorRow(box, boxOrder(), def.colorpick)
            end

            if def.sliders then
                for i = 1, #def.sliders do
                    makeSlider(box, boxOrder(), def.sliders[i])
                end
            end
        end

        sections[def.id] = { outer = outer, box = box, body = body }

        local win = ctx.Win
        if type(win) == "table" and type(win.AddSearch) == "function" then
            win:AddSearch({
                owner    = "SilentAim",
                title    = def.search,
                tab      = "Combat",
                keywords = def.words or "",
                go       = function()
                    if type(win.CombatShow) == "function" then
                        win.CombatShow("Silent")
                    end
                    local sc = 1
                    if win.Window then
                        local us = win.Window:FindFirstChildOfClass("UIScale")
                        if us and us.Scale > 0 then
                            sc = us.Scale
                        end
                    end
                    local y    = (outer.AbsolutePosition.Y - body.AbsolutePosition.Y) / sc + body.CanvasPosition.Y - 10
                    local maxY = math.max(0, (body.AbsoluteCanvasSize.Y - body.AbsoluteWindowSize.Y) / sc)
                    TweenService:Create(body, SMOOTH, {
                        CanvasPosition = Vector2.new(0, math.clamp(y, 0, maxY)),
                    }):Play()
                    local st = nil
                    if box then
                        st = box:FindFirstChildOfClass("UIStroke")
                    end
                    if st then
                        st.Color     = T.ACCENT
                        st.Thickness = 2
                        TweenService:Create(st, TweenInfo.new(1.4, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
                            { Color = T.BORDER, Thickness = 1 }):Play()
                    else
                        local flash = new("Frame", {
                            Size                   = UDim2.new(1, 0, 0, HEADER_H),
                            BackgroundColor3       = T.ACCENT,
                            BackgroundTransparency = 0.7,
                            BorderSizePixel        = 0,
                            ZIndex                 = 5,
                        }, outer)
                        corner(flash, 6)
                        local tw = TweenService:Create(flash,
                            TweenInfo.new(1.2, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
                            { BackgroundTransparency = 1 })
                        tw:Play()
                        task.delay(1.3, function()
                            flash:Destroy()
                        end)
                    end
                end,
            })
        end
    end

    do
        local orders = {}
        local first  = {}
        for i = 1, #SECTIONS do
            local def   = SECTIONS[i]
            local pbody = bodies[def.panel]
            orders[def.panel] = orders[def.panel] or 0
            if first[def.panel] then
                orders[def.panel] = orders[def.panel] + 1
                new("Frame", {
                    Name                   = "Divider",
                    LayoutOrder            = orders[def.panel],
                    Size                   = UDim2.new(1, 0, 0, 1),
                    BackgroundColor3       = T.ACCENT,
                    BackgroundTransparency = 0.45,
                    BorderSizePixel        = 0,
                }, pbody)
            end
            first[def.panel]  = true
            orders[def.panel] = orders[def.panel] + 1
            buildSection(pbody, def, orders[def.panel])
        end
    end

    conns[#conns + 1] = UserInputService.InputBegan:Connect(function(input)
        if not running or not listening then
            return
        end
        local btn   = listening
        local t     = input.UserInputType
        local value = nil
        if t == Enum.UserInputType.Keyboard then
            if input.KeyCode == Enum.KeyCode.Escape or input.KeyCode == Enum.KeyCode.Backspace then
                value = Enum.KeyCode.Unknown
            elseif input.KeyCode ~= Enum.KeyCode.Unknown then
                value = input.KeyCode
            else
                return
            end
        elseif t == Enum.UserInputType.MouseButton2 or t == Enum.UserInputType.MouseButton3 then
            value = t
        else
            return
        end
        listening   = nil
        api:Set("Key", value)
        btn.Text    = keyLabel()
        syncHint()
    end)

    syncHint()

    local function unload()
        if not running then
            return
        end
        running = false
        pcall(function()
            api:Unload()
        end)
        pcall(function()
            if type(ctx.Win) == "table" and type(ctx.Win.SetHint) == "function" then
                ctx.Win:SetHint("SilentAim", nil)
            end
            if type(ctx.Win) == "table" and type(ctx.Win.RemoveSearch) == "function" then
                ctx.Win:RemoveSearch("SilentAim")
            end
        end)
        for i = 1, #conns do
            pcall(function()
                conns[i]:Disconnect()
            end)
        end
        conns = {}
        if env and env.Y1_SILENTAIM == api then
            env.Y1_SILENTAIM = nil
        end
        if root and root.Parent then
            root:Destroy()
        end
    end

    return { Api = api, Panels = bodies, Unload = unload }
end

return Silent
