local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local CS = game:GetService("CollectionService")
local PathfindingService = game:GetService("PathfindingService")
local player = Players.LocalPlayer
local HttpService = game:GetService("HttpService")
local MarketplaceService = game:GetService("MarketplaceService")
local gameName = game.Name

pcall(function()
    local details = MarketplaceService:GetProductInfo(game.PlaceId)
    if details and type(details.Name) == "string" and details.Name ~= "" then
        gameName = details.Name
    end
end)

local Fluent = assert(loadstring(game:HttpGet("https://github.com/dawid-scripts/Fluent/releases/latest/download/main.lua")))()
local win = Fluent:CreateWindow({
    Title = "Bone Hub - " .. gameName,
    SubTitle = "",
    TabWidth = 145,
    Size = UDim2.fromOffset(640, 480),
    Acrylic = false,
    Theme = "Amethyst",
    MinimizeKey = Enum.KeyCode.RightShift
})

local tabs = {
    Main = win:AddTab({Title = "Main", Icon = "home"}),
    Star = win:AddTab({Title = "Star", Icon = "star"}),
    Modes = win:AddTab({Title = "Modes", Icon = "swords"}),
    Priority = win:AddTab({Title = "Priority", Icon = "list-ordered"}),
    Webhook = win:AddTab({Title = "Webhook", Icon = "send"}),
    Settings = win:AddTab({Title = "Settings", Icon = "settings"})
}

local farm = tabs.Main:AddSection("Auto Farm")
local quest = tabs.Main:AddSection("Quest")
local star = tabs.Star:AddSection("Stars")
local inventory = tabs.Star:AddSection("Fighters")
local raid = tabs.Modes:AddSection("Raid")
local trial = tabs.Modes:AddSection("Trial")

local status = tabs.Main:AddParagraph({Title = "Status", Content = "Waiting for game..."})
local questStatus = tabs.Main:AddParagraph({Title = "Quest Status", Content = "Off"})
local trialStatus = tabs.Modes:AddParagraph({Title = "Trial Status", Content = "Waiting..."})
local raidStatus = tabs.Modes:AddParagraph({Title = "Raid Status", Content = "Waiting..."})

local cfg = {
    farm = false, quest = false, smart = false, nearest = false, click = false,
    ach = false, ticket = false, wheel = false, equip = false, unlock = false,
    trialJoin = false, trialFarm = false, trialClose = false, trialLeave = false,
    raidJoin = false, raidFarm = false,
    summon = false, fuse = false, sell = false, magnet = false
}

local trialLeaveWave = 25

local env = (type(getgenv) == "function" and getgenv()) or _G
env.BoneHub = {Config = cfg, Game = gameName}

local function isUnloaded()
    return Fluent == nil or Fluent.Unloaded == true
end

local _warned = {}
local function warnOnce(tag, err)
    local key = tostring(tag) .. ":" .. tostring(err)
    if not _warned[key] then
        _warned[key] = true
        warn(("[Bone Hub] %s: %s"):format(tostring(tag), tostring(err)))
    end
end

local function addToggle(section, id, title, key, desc)
    section:AddToggle(id, {
        Title = title,
        Description = desc or "",
        Default = false,
        Callback = function(v) cfg[key] = v end
    })
end

local previous = {}
local function report(p, text)
    if previous[p] ~= text then
        previous[p] = text
        pcall(function() p:SetDesc(text) end)
    end
end
local function notify(t, c)
    pcall(function()
        Fluent:Notify({Title = t, Content = tostring(c), Duration = 4})
    end)
end

local modules = {}
local function mod(key, path)
    if modules[key] then return modules[key] end
    local obj = RS
    for name in path:gmatch("[^/]+") do
        obj = obj and obj:FindFirstChild(name)
    end
    if not obj or not obj:IsA("ModuleScript") then return nil end
    local ok, res = pcall(require, obj)
    if ok then
        modules[key] = res
        return res
    end
    warnOnce("mod:" .. key, res)
    return nil
end

local function service(n) return mod("s:" .. n, "Shared/Services/" .. n) end
local function shared(n) return mod("m:" .. n, "Shared/Modules/" .. n) end
local function info(n) return mod("i:" .. n, "Shared/Information/" .. n) end

local function dataClient()
    local p = mod("data", "Packages/DataService")
    return p and p.client
end

local function readData()
    local c = dataClient()
    if not c or not c._data then return nil end
    local ok, d = pcall(c.get, c)
    if ok and type(d) == "table" then return d end
    if not ok then warnOnce("readData", d) end
    return nil
end

local function parts()
    local c = player.Character
    local h = c and c:FindFirstChildOfClass("Humanoid")
    local r = c and c:FindFirstChild("HumanoidRootPart")
    if c and h and h.Health > 0 and r then return c, h, r end
end

local cooldown = {}
local function ready(name, delay)
    local now = os.clock()
    if (cooldown[name] or 0) > now then return false end
    cooldown[name] = now + delay
    return true
end

local function selected(t, key)
    if type(t) ~= "table" then return false end
    if t[key] == true then return true end
    for _, v in pairs(t) do
        if v == key then return true end
    end
    return false
end

local movement = "Teleport"
local trialMovement = "Teleport"
local distance = 12
local farmWorld = "DBZ"
local questWorld = "DBZ"
local pickedMobs = {}
local selectedFighters = {}
local normalRarity = {}
local shinyRarity = {}
local trialTarget = "Nearest"

local order = {"Raid", "Trial", "Quest", "Farm", "Star"}
local priorities = {Raid = 1, Trial = 2, Quest = 3, Farm = 4, Star = 5}

local target = nil
local lastSentTarget = nil
local lastSendAt = 0
local moveToken = 0
local job = nil
local trialSeeking = false
local lastWalkPoint = nil
local lastWalkAt = 0

local function safeWorldUnits(units)
    if not units or type(units.GetWorldUnits) ~= "function" then return 0 end
    local ok, res = pcall(function() return units:GetWorldUnits() end)
    if ok and type(res) == "table" then return #res end
    return 0
end

local function safeUnitsOn(combat, mob)
    if not combat or type(combat.GetUnitsOn) ~= "function" or not mob then return 0 end
    local ok, res = pcall(function() return combat:GetUnitsOn(mob) end)
    if ok and type(res) == "table" then return #res end
    return 0
end

local function changeJob(nextJob)
    if job == nextJob then return end
    local oldTarget = lastSentTarget
    lastSentTarget = nil
    if oldTarget and oldTarget.Parent then
        local combat = service("CombatService")
        if combat and combat.Network then
            pcall(function()
                if safeUnitsOn(combat, oldTarget) > 0 and type(combat.WithdrawFrom) == "function" then
                    combat:WithdrawFrom(oldTarget)
                end
            end)
        end
    end
    job = nextJob
    target = nil
    moveToken = moveToken + 1
    lastWalkPoint = nil
    local _, h, r = parts()
    if h and r then pcall(function() h:MoveTo(r.Position) end) end
end

local function mobPosition(model)
    if not model or not model.Parent then return nil end
    if model:IsA("Model") then
        local root = model.PrimaryPart or model:FindFirstChild("HumanoidRootPart") or model:FindFirstChildWhichIsA("BasePart")
        return root and root:IsA("BasePart") and root.Position or nil
    elseif model:IsA("BasePart") then
        return model.Position
    end
    return nil
end

local function alive(model)
    if not mobPosition(model) then return false end
    local h = model:FindFirstChild("Health")
    if h and (h:IsA("NumberValue") or h:IsA("IntValue")) and h.Value <= 0 then return false end
    local humanoid = model:FindFirstChildOfClass("Humanoid")
    return not humanoid or humanoid.Health > 0
end

local function getTrialRoot()
    local worlds = workspace:FindFirstChild("Wolrds") or workspace:FindFirstChild("Worlds")
    if not worlds then return nil end
    return worlds:FindFirstChild("Trial")
end

local function getCurrentRun()
    local tr = getTrialRoot()
    if not tr then return nil end
    local runs = tr:FindFirstChild("Runs")
    if not runs then return nil end
    for _, run in ipairs(runs:GetChildren()) do
        if run:IsA("Model") or run:IsA("Folder") then
            for _, child in ipairs(run:GetChildren()) do
                if child.Name:match("^Rest%d+$") or child.Name:match("^Wave%d+$") or child.Name:match("^Run%d+$") then
                    return run
                end
            end
            if run.Name:match("^Lesser_%d+$") or run.Name:match("^Run_%d+$") then
                return run
            end
        end
    end
    for _, run in ipairs(runs:GetChildren()) do
        if run:IsA("Model") or run:IsA("Folder") then
            return run
        end
    end
    return nil
end

local function isTrialRestPhase()
    local run = getCurrentRun()
    if not run then return false, nil end
    for _, child in ipairs(run:GetChildren()) do
        if child.Name:match("^Rest%d+$") then
            return true, child
        end
    end
    return false, run
end

local function currentTrialWave()
    local t = service("TrialService")
    if t then
        for _, fn in ipairs({"GetWave", "GetOnda", "GetCurrentWave"}) do
            if type(t[fn]) == "function" then
                local ok, res = pcall(function() return t[fn](t) end)
                if ok and tonumber(res) then return tonumber(res) end
            end
        end
    end
    local af = RS:FindFirstChild("AnimeFight")
    local ev = af and (af:FindFirstChild("Trial") or af:FindFirstChild("TrialEvent") or af:FindFirstChild("EventTrial"))
    if ev then
        local onda = tonumber(ev:GetAttribute("Onda") or ev:GetAttribute("Wave") or ev:GetAttribute("WaveNumber"))
        if onda then return onda end
    end
    local run = getCurrentRun()
    if run then
        for _, child in ipairs(run:GetChildren()) do
            local n = child.Name:match("^Rest(%d+)$")
            if n then return tonumber(n) end
            local w = child.Name:match("^Wave(%d+)$")
            if w then return tonumber(w) end
        end
    end
    local tr = getTrialRoot()
    if tr then
        local onda = tonumber(tr:GetAttribute("Onda") or tr:GetAttribute("Wave"))
        if onda then return onda end
    end
    return nil
end

local function isTrialModel(m)
    if not m then return false end
    local p = m.Parent
    while p and p ~= workspace do
        if p.Name:lower() == "trial" then return true end
        if p.Parent and p.Parent.Name:lower() == "runs" then return true end
        p = p.Parent
    end
    return false
end

local function isPlayerModel(m)
    if not m then return false end
    if m == player.Character then return true end
    if Players:GetPlayerFromCharacter(m) then return true end
    return false
end

local function isEnemyModel(m)
    if not m or not m:IsA("Model") or not m.Parent then return false end
    if isPlayerModel(m) then return false end
    if not alive(m) then return false end
    if not mobPosition(m) then return false end
    local hp = m:FindFirstChild("Health")
    local hpAttr = m:GetAttribute("Health") or m:GetAttribute("HP")
    local tagged = CS:HasTag(m, "Attackable")
    local enemyAttr = m:GetAttribute("Enemy") == true or m:GetAttribute("IsEnemy") == true or m:GetAttribute("Mob") == true
    if hp or hpAttr or tagged or enemyAttr then return true end
    return false
end

local function collectEnemies(onlyTrial)
    local list, seen = {}, {}
    local function add(m)
        if not m or seen[m] then return end
        if not isEnemyModel(m) then return end
        if onlyTrial and not isTrialModel(m) and not CS:HasTag(m, "Attackable") then return end
        seen[m] = true
        table.insert(list, m)
    end
    for _, m in ipairs(CS:GetTagged("Attackable")) do add(m) end
    local roots = {}
    if onlyTrial then
        local tr = getTrialRoot()
        if tr then table.insert(roots, tr) end
    else
        local worlds = workspace:FindFirstChild("Wolrds") or workspace:FindFirstChild("Worlds")
        if worlds then table.insert(roots, worlds) end
        for _, name in ipairs({"Enemies", "Mobs", "NPCs", "Monsters"}) do
            local f = workspace:FindFirstChild(name)
            if f then table.insert(roots, f) end
        end
    end
    for _, root in ipairs(roots) do
        for _, m in ipairs(root:GetDescendants()) do
            if m:IsA("Model") then add(m) end
        end
    end
    if not onlyTrial or #list == 0 then
        for _, m in ipairs(workspace:GetChildren()) do
            if m:IsA("Model") then add(m) end
        end
    end
    return list
end

local function nearEnemy(root, filter, mode, maxDistance, onlyTrial)
    local best, score
    for _, m in ipairs(collectEnemies(onlyTrial)) do
        if not filter or selected(filter, m.Name) then
            local pos = mobPosition(m)
            if pos then
                local d = (pos - root.Position).Magnitude
                local value = d
                if maxDistance and d > maxDistance then value = math.huge end
                if mode == "Highest Health" and value ~= math.huge then
                    local hp = m:FindFirstChild("Health")
                    value = -(hp and hp.Value or 0)
                end
                if value ~= math.huge and (not score or value < score) then
                    best, score = m, value
                end
            end
        end
    end
    return best
end

local function walkTo(h, position)
    if lastWalkPoint and (lastWalkPoint - position).Magnitude < 8 and os.clock() - lastWalkAt < 5 then return end
    lastWalkPoint = position
    lastWalkAt = os.clock()
    moveToken = moveToken + 1
    local token = moveToken
    task.spawn(function()
        local _, humanoid, root = parts()
        if not root or humanoid ~= h then return end
        local path = PathfindingService:CreatePath({AgentCanJump = true})
        local ok = pcall(path.ComputeAsync, path, root.Position, position)
        if token ~= moveToken or isUnloaded() then return end
        local points = ok and path.Status == Enum.PathStatus.Success and path:GetWaypoints() or nil
        if not points or #points == 0 then
            humanoid:MoveTo(position)
            return
        end
        for _, way in ipairs(points) do
            if token ~= moveToken or isUnloaded() or humanoid.Health <= 0 then return end
            if way.Action == Enum.PathWaypointAction.Jump then humanoid.Jump = true end
            humanoid:MoveTo(way.Position)
            local untilTime = os.clock() + 3
            while token == moveToken and os.clock() < untilTime and humanoid.Parent do
                local _, _, current = parts()
                if not current or (current.Position - way.Position).Magnitude < 4 then break end
                task.wait(0.15)
            end
        end
    end)
end

local function forceAttack(targetMob, combat, units, r)
    if not targetMob then return false end
    local sent = false
    pcall(function()
        if combat and combat.Network and type(combat.SendTo) == "function" then
            combat:SendTo(targetMob, true, true)
            sent = true
        end
    end)
    if not sent then
        pcall(function()
            if units and units.Network and type(units.SendTo) == "function" then
                units:SendTo(targetMob)
                sent = true
            end
        end)
    end
    pcall(function()
        if units and units.Network and type(units.Attack) == "function" then
            units:Attack(targetMob)
            sent = true
        end
    end)
    pcall(function()
        if combat and combat.Network and type(combat.Attack) == "function" then
            combat:Attack(targetMob)
            sent = true
        end
    end)
    pcall(function()
        if units and units.Network and type(units.Fire) == "function" then
            units:Fire(targetMob)
            sent = true
        end
    end)
    pcall(function()
        local click = mod("click", "Shared/UI/HUD/ClickAttack")
        if click and type(click.Press) == "function" then
            click.Press()
            sent = true
        end
    end)
    return sent
end

local function engage(m, h, r, enemy, moveMode, noMove)
    local combat = service("CombatService")
    local units = service("UnitsService")
    if not combat or not units then
        report(status, "Waiting for combat system")
        return
    end
    local worldUnits = safeWorldUnits(units)
    if worldUnits == 0 and type(units.GetWorldUnits) == "function" then
        report(status, "Equip fighters to attack (or checking units)")
    end
    local p = mobPosition(enemy)
    if not p then
        target = nil
        return
    end
    local d = (r.Position - p).Magnitude
    if d > distance and not noMove then
        if moveMode == "Teleport" then
            if ready("move", 0.2) then
                local direction = r.Position - p
                if direction.Magnitude < 0.1 then
                    direction = Vector3.new(0, 0, 1)
                else
                    direction = direction.Unit
                end
                m:PivotTo(CFrame.lookAt(p + direction * math.max(3, distance - 2) + Vector3.new(0, 3, 0), p))
                cooldown["afterTeleport"] = os.clock() + 0.2
            end
        else
            walkTo(h, p)
        end
        report(status, "Moving to " .. enemy.Name .. " | " .. math.floor(d) .. " studs")
        return
    end
    if os.clock() < (cooldown.afterTeleport or 0) then return end
    if target ~= enemy then
        target = enemy
        cooldown.send = 0
    end
    report(status, "Attacking " .. enemy.Name .. (noMove and " (no teleport)" or ""))
    if ready("send", 0.1) then
        local ok = forceAttack(enemy, combat, units, r)
        if ok then
            lastSentTarget = enemy
            lastSendAt = os.clock()
        end
    end
end

local function goTo(m, h, r, point, mode, range)
    local d = (r.Position - point).Magnitude
    if d <= range then return true end
    if mode == "Teleport" then
        if ready("move", 0.2) then
            m:PivotTo(CFrame.new(point + Vector3.new(0, math.min(2, range * 0.4), 0)))
            cooldown.afterTeleport = os.clock() + 0.2
        end
    else
        walkTo(h, point)
    end
    return false
end

local function moveWorld(desired)
    local t = service("TravelService")
    if not t or type(t.GetWorld) ~= "function" then
        report(status, "Waiting for TravelService")
        return true
    end
    local okW, cur = pcall(function() return t:GetWorld() end)
    if not okW or cur == desired then return true end
    if type(t.IsUnlocked) == "function" then
        local okU, unlocked = pcall(function() return t:IsUnlocked(desired) end)
        if okU and not unlocked then
            report(status, "World locked: " .. desired)
            return false
        end
    end
    if ready("travel", 2) and type(t.Travel) == "function" then
        local okT, response = pcall(function() return t:Travel(desired) end)
        if okT and type(response) == "table" and response.Message then
            report(status, response.Message)
        end
    end
    return false
end

local function currentWorld()
    local t = service("TravelService")
    if t and type(t.GetWorld) == "function" then
        local ok, w = pcall(function() return t:GetWorld() end)
        if ok and type(w) == "string" and w ~= "" then return w end
    end
    return farmWorld
end

local function countdown(seconds)
    seconds = math.max(0, math.ceil(seconds))
    return ("%02dm %02ds"):format(math.floor(seconds / 60), seconds % 60)
end

local function isInsideTrial()
    if player:GetAttribute("Trial") == true then return true end
    local tr = getTrialRoot()
    if tr and tr:FindFirstChild("Runs") and #tr.Runs:GetChildren() > 0 then
        if currentWorld() == "Trial" then return true end
    end
    local af =
