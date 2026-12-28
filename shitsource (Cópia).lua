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

local function addToggle(section, id, title, key, desc)
    section:AddToggle(id, {
        Title = title,
        Description = desc or "",
        Default = false,
        Callback = function(v) cfg[key] = v end
    })
end

local setIdentity = setthreadidentity or setidentity or set_thread_identity or setthreadcontext
    or (syn and syn.set_thread_identity)
if not setIdentity then
    warn("[Bone Hub] Executor sem setthreadidentity")
end
local function elevate()
    if setIdentity then pcall(setIdentity, 8) end
end

local previous = {}
local trialLog = false
local trialSince, trialBlockedUntil = nil, 0
local function report(p, text)
    if previous[p] ~= text then
        if trialLog then print("[Bone Hub] Trial: " .. tostring(text)) end
        elevate()
        p:SetDesc(text)
        previous[p] = text
    end
end
local function notify(t, c)
    elevate()
    Fluent:Notify({Title = t, Content = tostring(c), Duration = 4})
end

local modules = {}
local modErrors = {}
local function modFail(path, why)
    if modErrors[path] ~= why then
        modErrors[path] = why
        warn("[Bone Hub] Modulo " .. path .. ": " .. why)
    end
end
local function mod(key, path)
    if modules[key] then return modules[key] end
    local obj = RS
    for name in path:gmatch("[^/]+") do
        obj = obj and obj:FindFirstChild(name)
    end
    if not obj or not obj:IsA("ModuleScript") then
        modFail(path, "nao encontrado")
        return nil
    end
    local ok, res = pcall(require, obj)
    elevate()
    if ok then
        modules[key] = res
        return res
    end
    modFail(path, "require falhou: " .. tostring(res))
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
    return ok and type(d) == "table" and d or nil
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
local targetUids = {}
local fighterRank = {}
local currentFuseUid = nil
local fighterIds = {}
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

local function changeJob(nextJob)
    if job == nextJob then return end
    local oldTarget = lastSentTarget
    lastSentTarget = nil
    if oldTarget and oldTarget.Parent then
        local combat = service("CombatService")
        if combat and combat.Network then
            pcall(function()
                if #combat:GetUnitsOn(oldTarget) > 0 then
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
    if h and r then h:MoveTo(r.Position) end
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
    local hpAttr = tonumber(model:GetAttribute("Health") or model:GetAttribute("HP"))
    if hpAttr and hpAttr <= 0 then return false end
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
        if token ~= moveToken or Fluent.Unloaded then return end
        local points = ok and path.Status == Enum.PathStatus.Success and path:GetWaypoints() or nil
        if not points or #points == 0 then
            humanoid:MoveTo(position)
            return
        end
        for _, way in ipairs(points) do
            if token ~= moveToken or Fluent.Unloaded or humanoid.Health <= 0 then return end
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
        if combat and combat.Network and combat.SendTo then
            combat:SendTo(targetMob, true, true)
            sent = true
        end
    end)
    if not sent then
        pcall(function()
            if units and units.Network and units.SendTo then
                units:SendTo(targetMob)
                sent = true
            end
        end)
    end
    pcall(function()
        if units and units.Network and units.Attack then
            units:Attack(targetMob)
            sent = true
        end
    end)
    pcall(function()
        if combat and combat.Network and combat.Attack then
            combat:Attack(targetMob)
            sent = true
        end
    end)
    pcall(function()
        if units and units.Network and units.Fire then
            units:Fire(targetMob)
            sent = true
        end
    end)
    pcall(function()
        local click = mod("click", "Shared/UI/HUD/ClickAttack")
        if click and click.Press then
            click.Press()
            sent = true
        end
    end)
    return sent
end

local function engage(m, h, r, enemy, moveMode, noMove)
    local combat = service("CombatService")
    local units = service("UnitsService")
    if not combat or not combat.Network or not units then
        report(status, "Waiting for combat system")
        return
    end
    if #units:GetWorldUnits() == 0 then
        report(status, "Equip fighters to attack")
        return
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
    if not t or not t.Network then
        report(status, "Waiting for TravelService")
        return false
    end
    if t:GetWorld() == desired then return true end
    if not t:IsUnlocked(desired) then
        report(status, "World locked: " .. desired)
        return false
    end
    if ready("travel", 2) then
        local response = t:Travel(desired)
        if response and response.Message then report(status, response.Message) end
    end
    return false
end

local function currentWorld()
    local t = service("TravelService")
    if t and t.GetWorld then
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
    local af = RS:FindFirstChild("AnimeFight")
    local ev = af and (af:FindFirstChild("Trial") or af:FindFirstChild("TrialEvent"))
    if ev and ev:GetAttribute("Status") == "Partida" then return true end
    local t = service("TrialService")
    if t and t.IsInRun then
        local ok, res = pcall(function() return t:IsInRun() end)
        if ok and res == true then return true end
    end
    return false
end

local function isInsideRaid()
    if player:GetAttribute("Invasao") == true then return true end
    local r = service("RaidsService")
    if r and r.IsInRaid then
        local ok, res = pcall(function() return r:IsInRaid() end)
        if ok and res == true then return true end
    end
    return false
end

local function trialStateText()
    local inside = isInsideTrial()
    local t = service("TrialService")
    if t then
        local phase = t.GetPhase and t:GetPhase() or nil
        local room = t.GetRoom and tostring(t:GetRoom()) or nil
        local secs = t.GetSecondsLeft and tonumber(t:GetSecondsLeft()) or nil
        if phase and phase ~= "" and phase ~= "-" and phase ~= "None" and phase ~= "Idle" then
            if phase == "Rest" or phase == "Waiting" or phase == "Countdown" then
                if secs and secs > 0 then
                    return "Opens in " .. countdown(secs) .. " | Room " .. (room or "0")
                end
                return "Waiting | Room " .. (room or "0")
            elseif phase == "Run" or phase == "Active" or phase == "Fighting" then
                local timeText = (secs and secs > 0) and (" | " .. countdown(secs)) or ""
                return "Active" .. timeText .. " | Room " .. (room or "0")
            elseif secs and secs > 0 then
                return tostring(phase) .. " | " .. countdown(secs) .. " | Room " .. (room or "0")
            end
        end
    end
    local af = RS:FindFirstChild("AnimeFight")
    local ev = af and (af:FindFirstChild("Trial") or af:FindFirstChild("TrialEvent") or af:FindFirstChild("EventTrial"))
    if not ev then
        ev = workspace:FindFirstChild("Trial") or workspace:FindFirstChild("Portao")
    end
    if ev then
        local st = ev:GetAttribute("Status") or ev:GetAttribute("State") or ev:GetAttribute("Fase")
        local agora = workspace:GetServerTimeNow()
        local abre = tonumber(ev:GetAttribute("Abre") or ev:GetAttribute("NextOpen") or ev:GetAttribute("OpenTime") or ev:GetAttribute("Timer"))
        local onda = tonumber(ev:GetAttribute("Onda") or ev:GetAttribute("Wave"))
        local room = ev:GetAttribute("Room") or ev:GetAttribute("Sala") or 0
        if inside then
            return "Active" .. (onda and (" | Wave " .. tostring(onda)) or "") .. " | Room " .. tostring(room)
        end
        if type(st) == "string" then
            local sl = st:lower()
            if sl == "aberta" or sl == "open" or sl == "aberto" then
                return "Open | Room " .. tostring(room)
            end
            if sl == "partida" or sl == "running" or sl == "active" then
                return "Active" .. (onda and (" | Wave " .. tostring(onda)) or "") .. " | Room " .. tostring(room)
            end
            if sl == "vitoria" or sl == "victory" or sl == "complete" then
                return "Complete | Room " .. tostring(room)
            end
            if sl == "fechada" or sl == "closed" then
                if abre and abre > agora then
                    return "Opens in " .. countdown(abre - agora) .. " | Room " .. tostring(room)
                end
                return "Closed | Room " .. tostring(room)
            end
        end
        if abre and abre > agora then
            return "Opens in " .. countdown(abre - agora) .. " | Room " .. tostring(room)
        end
        if onda then
            return "Wave " .. tostring(onda) .. " | Room " .. tostring(room)
        end
    end
    return "Waiting for Trial"
end

local function questStep(c, h, r)
    local q = service("QuestsService")
    local state = shared("QuestState")
    local travel = service("TravelService")
    local d = readData()
    if not q or not q.Network or not state or not travel or not d then
        report(status, "Waiting for quests to load")
        return
    end
    local world = cfg.smart and travel:GetWorld() or questWorld
    if not moveWorld(world) then return end
    local line = state.GetLineForWorld(world)
    if not line then
        report(questStatus, "Quest not found")
        return
    end
    local stage = state.GetStage(d, line)
    local entry = state.GetCurrentQuest(d, line)
    report(questStatus, world .. " | " .. (entry and entry.DisplayName or "Completed") .. " | " .. tostring(stage))
    if stage == "InProgress" and entry then
        local active = state.GetActive(d, line)
        local need = {}
        for enemy, amount in pairs(entry.Targets) do
            if state.GetKills(active, enemy, amount) < amount then need[enemy] = true end
        end
        if not next(need) then
            report(status, "Waiting for quest update")
            return
        end
        if not target or not alive(target) or not need[target.Name] then
            target = nearEnemy(r, need, nil, nil, false)
        end
        if target then
            engage(c, h, r, target, movement)
        else
            report(status, "Waiting for quest mob")
        end
    elseif stage == "Available" or stage == "ReadyToTurnIn" or stage == "ReadyToCollect" then
        local giver
        for _, g in ipairs(CS:GetTagged("QuestGiver")) do
            if g:IsA("Model") and g:GetAttribute("QuestLine") == line and g.PrimaryPart then
                giver = g
                break
            end
        end
        if not giver then
            report(status, "Quest NPC not loaded")
            return
        end
        if not goTo(c, h, r, giver.PrimaryPart.Position, movement, 20) then
            report(status, "Moving to quest NPC")
            return
        end
        if os.clock() < (cooldown.afterTeleport or 0) or not ready("quest", 3) then return end
        local result
        if stage == "Available" then
            result = q:Start(line)
        elseif stage == "ReadyToTurnIn" then
            result = q:TurnIn(line, false)
        else
            result = q:Collect(line)
        end
        if result and result.Message then report(status, result.Message) end
    elseif stage == "Done" then
        report(status, "Quests completed for this world")
    end
end

local worlds = {"DBZ", "Naruto", "OnePiece", "MHA"}
local questNames = {"DBZ", "Naruto", "OnePiece", "MHA"}

local mobDropdown = farm:AddDropdown("Mobs", {
    Title = "Select Mobs",
    Values = {"Load mobs"},
    Default = {},
    Multi = true,
    AllowNull = true,
    Callback = function(v)
        pickedMobs = type(v) == "table" and v or {}
        target = nil
    end
})

local function currentWorldMobs()
    local world = currentWorld()
    local names, seen = {}, {}
    for _, m in ipairs(collectEnemies(false)) do
        if not seen[m.Name] then
            seen[m.Name] = true
            table.insert(names, m.Name)
        end
    end
    if #names == 0 then
        local defs = info("Enemies")
        if defs then
            for id, data in pairs(defs) do
                local w = type(data) == "table" and (data.World or data.WorldId or data.Area) or nil
                if not w or w == world then
                    if not seen[id] then
                        seen[id] = true
                        table.insert(names, id)
                    end
                end
            end
        end
    end
    table.sort(names)
    if #names == 0 then names = {"No mobs loaded"} end
    return names
end

local function refreshMobs()
    local names = currentWorldMobs()
    elevate()
    mobDropdown:SetValues(names)
    local valid = {}
    for _, n in ipairs(names) do valid[n] = true end
    local cleaned = {}
    for name, on in pairs(pickedMobs) do
        if on and valid[name] then cleaned[name] = true end
    end
    pickedMobs = cleaned
    mobDropdown:SetValue(pickedMobs)
end

farm:AddButton({Title = "Refresh Mobs", Callback = refreshMobs})
farm:AddDropdown("World", {
    Title = "Select World",
    Values = worlds,
    Default = 1,
    Multi = false,
    Callback = function(v)
        farmWorld = v
        target = nil
        pickedMobs = {}
        mobDropdown:SetValue({})
        refreshMobs()
    end
})
farm:AddDropdown("Movement", {
    Title = "Select Movement Mode",
    Values = {"Teleport", "Walking"},
    Default = 1,
    Multi = false,
    Callback = function(v)
        movement = v
        target = nil
        moveToken = moveToken + 1
        lastWalkPoint = nil
    end
})
farm:AddSlider("Distance", {
    Title = "Farm Distance",
    Min = 4,
    Max = 45,
    Default = 12,
    Rounding = 0,
    Callback = function(v) distance = v end
})
addToggle(farm, "FarmEnabled", "Auto Farm", "farm")

quest:AddDropdown("QuestSelect", {
    Title = "Select Quest",
    Values = questNames,
    Default = 1,
    Multi = false,
    Callback = function(v)
        questWorld = v
        target = nil
    end
})
addToggle(quest, "QuestEnabled", "Auto Quest", "quest")
addToggle(quest, "SmartQuest", "Smart Auto Quest", "smart", "Quest from current world")
addToggle(farm, "Nearest", "Auto Attack Nearest", "nearest")
addToggle(farm, "Click", "Auto Click", "click")

local feature = tabs.Main:AddSection("Misc")
addToggle(feature, "Achievement", "Auto Claim Achievements", "ach")
addToggle(raid, "RaidTicket", "Auto Claim Ticket Raid", "ticket")
addToggle(feature, "Wheel", "Auto Spin Wheel", "wheel")
addToggle(feature, "EquipBest", "Auto Equip Best", "equip")
addToggle(feature, "Unlock", "Auto Unlock Next World", "unlock", "May spend Yen to purchase a world")
addToggle(feature, "AutoMagnet", "Auto Magnet (Infinite)", "magnet")

feature:AddButton({Title = "Diagnostico (ver F9)", Callback = function()
    local bad = {}
    local function check(label, value)
        print("[Bone Hub] " .. label .. ": " .. (value and "OK" or "FALHOU"))
        if not value then table.insert(bad, label) end
    end
    for _, n in ipairs({"CombatService", "UnitsService", "TravelService", "QuestsService", "SummonService", "RaidsService", "TrialService"}) do
        check(n, service(n))
    end
    check("DataService", readData())
    check("UnitStats", shared("UnitStats"))
    check("Units", info("Units"))
    notify("Diagnostico", #bad == 0 and "Tudo carregou" or ("Falhou: " .. table.concat(bad, ", ")))
end})

feature:AddButton({Title = "Redeem All Codes", Callback = function()
    task.spawn(function()
        local s = service("CodesService")
        if not s or not s.Network then
            notify("Codes", "Waiting for CodesService")
            return
        end
        local codes = s:GetUpdateCodes()
        if type(codes) ~= "table" then
            notify("Codes", "Code list unavailable")
            return
        end
        for _, row in ipairs(codes) do
            if type(row) == "table" and type(row.Code) == "string" and row.State == "Available" then
                s:Redeem(row.Code)
                task.wait(1)
            end
        end
    end)
end})

local starChoice = "Mundo atual"
star:AddDropdown("StarChoice", {
    Title = "Selecionar Estrela",
    Values = {"Mundo atual", "DBZ", "Naruto", "OnePiece", "MHA"},
    Default = 1,
    Multi = false,
    Callback = function(v) starChoice = v end
})
addToggle(star, "RemoteFarm", "Atacar de longe + Star", "combo", "Usa os mobs da aba Main; teleporta so para coletar")
addToggle(star, "AutoStar", "Auto Star", "summon", "Uses Yen; travels to the star automatically")

local fDropdown = inventory:AddDropdown("Fighters", {
    Title = "Bonecos que recebem o Fuse",
    Values = {"Refresh fighters"},
    Default = {},
    Multi = true,
    AllowNull = true,
    Callback = function(v)
        local picked = {}
        for label, on in pairs(type(v) == "table" and v or {}) do
            if on and fighterIds[label] then picked[fighterIds[label]] = true end
        end
        targetUids = picked
    end
})
local rarities = {"Common", "Rare", "Epic", "Legendary", "Mythical", "Secret", "Special", "Raid"}
inventory:AddDropdown("NormalRarity", {
    Title = "Select Normal Rarities (Material)",
    Values = rarities,
    Default = {},
    Multi = true,
    AllowNull = true,
    Callback = function(v) normalRarity = type(v) == "table" and v or {} end
})
inventory:AddDropdown("ShinyRarity", {
    Title = "Select Shiny Rarities (Material)",
    Values = rarities,
    Default = {},
    Multi = true,
    AllowNull = true,
    Callback = function(v) shinyRarity = type(v) == "table" and v or {} end
})
local function refreshFighters()
    local d = readData()
    if not d or type(d.Units) ~= "table" then
        notify("Fighters", "Dados do jogo nao carregaram")
        return
    end
    local equipped = {}
    for _, uid in pairs(d.EquippedUnits or {}) do equipped[uid] = true end
    local rows = {}
    for uid, u in pairs(d.Units) do
        if type(u) == "table" and type(u.Name) == "string" then
            local text = u.Name
            if u.Level then text = text .. " Lv." .. tostring(u.Level) end
            if u.Shiny then text = text .. " Shiny" end
            if equipped[uid] then text = text .. " [equipado]" end
            table.insert(rows, {uid = uid, text = text, first = equipped[uid] and 0 or 1})
        end
    end
    table.sort(rows, function(x, y)
        if x.first ~= y.first then return x.first < y.first end
        if x.text ~= y.text then return x.text < y.text end
        return tostring(x.uid) < tostring(y.uid)
    end)
    local names, chosen = {}, {}
    fighterIds = {}
    fighterRank = {}
    for i, row in ipairs(rows) do
        local label = i .. ". " .. row.text
        fighterIds[label] = row.uid
        names[i] = label
        fighterRank[row.uid] = i
        if targetUids[row.uid] then chosen[label] = true end
    end
    elevate()
    fDropdown:SetValues(names)
    fDropdown:SetValue(chosen)
    notify("Fighters", #names .. " bonecos na lista")
end
inventory:AddButton({Title = "Refresh Fighters", Callback = refreshFighters})
task.delay(3, function()
    local ok, err = pcall(refreshFighters)
    if not ok then warn("[Bone Hub] Fighters:", err) end
end)
addToggle(inventory, "AutoFuse", "Auto Fuse", "fuse", "Consumes selected materials")
addToggle(inventory, "AutoSell", "Auto Sell when ALL Max Lvl", "sell", "Sells only selected materials; check rarities")

addToggle(trial, "JoinTrial", "Auto Join", "trialJoin", "When open, tries to reach entrance and join")
addToggle(trial, "TrialFarm", "Auto Farm", "trialFarm")
trial:AddDropdown("TrialMovement", {
    Title = "Select Movement Mode",
    Values = {"Teleport", "Walking"},
    Default = 1,
    Multi = false,
    Callback = function(v)
        trialMovement = v
        moveToken = moveToken + 1
        lastWalkPoint = nil
    end
})
trial:AddDropdown("TrialTarget", {
    Title = "Select Target Mode",
    Values = {"Nearest", "Highest Health", "Selected Mobs"},
    Default = 1,
    Multi = false,
    Callback = function(v)
        trialTarget = v
        target = nil
    end
})
addToggle(trial, "TrialClose", "Auto Close Result", "trialClose")
addToggle(trial, "TrialLeave", "Auto Leave at Wave", "trialLeave", "Leaves the Trial when current wave reaches the selected number")
trial:AddSlider("TrialLeaveWave", {
    Title = "Leave Wave",
    Min = 1,
    Max = 50,
    Default = 25,
    Rounding = 0,
    Callback = function(v) trialLeaveWave = math.floor(v) end
})

addToggle(raid, "RaidJoin", "Auto Join Raid", "raidJoin", "Consumes a raid ticket; enters during last 20s")
addToggle(raid, "RaidFarm", "Auto Farm Raid", "raidFarm")
local raidMovement = "Teleport"
raid:AddDropdown("RaidMovement", {
    Title = "Movement Mode",
    Values = {"Teleport", "Walking"},
    Default = 1,
    Multi = false,
    Callback = function(v)
        raidMovement = v
        target = nil
        moveToken = moveToken + 1
        lastWalkPoint = nil
    end
})

local prioritySection = tabs.Priority:AddSection("Activity Priority")
tabs.Priority:AddParagraph({
    Title = "How it works",
    Content = "1 = highest priority. Ties follow Raid > Trial > Quest > Farm > Star. Ongoing activities resume after interruptions."
})
for _, name in ipairs(order) do
    local activity = name
    prioritySection:AddSlider("Priority" .. activity, {
        Title = activity .. " Priority",
        Description = "1 = highest priority",
        Min = 1,
        Max = 5,
        Default = priorities[activity],
        Rounding = 0,
        Callback = function(v) priorities[activity] = v end
    })
end

local webhookSection = tabs.Webhook:AddSection("Discord Webhook")
local hookUrl = ""
local hookEnabled = false
local hookMinutes = 10
webhookSection:AddInput("WebhookURL", {
    Title = "Webhook URL",
    Default = "",
    Finished = true,
    Callback = function(v) hookUrl = tostring(v or "") end
})
webhookSection:AddSlider("WebhookMinutes", {
    Title = "Report interval (minutes)",
    Min = 1,
    Max = 60,
    Default = 10,
    Rounding = 0,
    Callback = function(v) hookMinutes = v end
})
webhookSection:AddToggle("WebhookEnabled", {
    Title = "Auto Report",
    Default = false,
    Callback = function(v) hookEnabled = v end
})

local function sendWebhook()
    if not hookUrl:match("^https://discord%.com/api/webhooks/%d+/[%w_%-]+$") then
        return false, "Invalid URL"
    end
    local send = request or http_request or (syn and syn.request)
    if type(send) ~= "function" then
        return false, "Executor does not support HTTP"
    end
    local t = service("TravelService")
    local body = HttpService:JSONEncode({
        content = "Bone Hub | " .. gameName .. " | World: " .. tostring(t and t:GetWorld() or "-") .. " | Activity: " .. tostring(job or "Idle"),
        allowed_mentions = {parse = {}}
    })
    local ok, result = pcall(send, {
        Url = hookUrl,
        Method = "POST",
        Headers = {["Content-Type"] = "application/json"},
        Body = body
    })
    if not ok then return false, "Failed to send" end
    local code = type(result) == "table" and (result.StatusCode or result.Status) or nil
    if type(code) == "number" and (code < 200 or code >= 300) then
        return false, "HTTP " .. tostring(code)
    end
    return true
end

webhookSection:AddButton({Title = "Test Webhook", Callback = function()
    task.spawn(function()
        local ok, msg = sendWebhook()
        notify("Webhook", ok and "Sent" or msg)
    end)
end})

local function magnetTeleportCoins()
    local char = player.Character
    local head = char and char:FindFirstChild("Head")
    if not head then return end
    local globalCoins = workspace:FindFirstChild("GlobalCoins")
    if globalCoins then
        for _, folder in ipairs(globalCoins:GetChildren()) do
            if folder:IsA("Folder") or folder:IsA("Model") then
                for _, coin in ipairs(folder:GetChildren()) do
                    if coin:IsA("BasePart") then
                        coin.CFrame = head.CFrame * CFrame.new(0, 5, 0)
                    end
                end
            end
        end
    end
    local function isCoinName(n)
        n = n:lower()
        return n:find("yen", 1, true) or n:find("coin", 1, true) or n:find("money", 1, true)
            or n:find("drop", 1, true) or n:find("loot", 1, true) or n:find("cash", 1, true)
            or n:find("gold", 1, true) or n:find("gem", 1, true) or n:find("reward", 1, true)
            or n:find("moeda", 1, true) or n:find("dinheiro", 1, true)
    end
    local effects = workspace:FindFirstChild("Effects")
    if effects then
        for _, obj in ipairs(effects:GetChildren()) do
            if obj:IsA("BasePart") then
                if isCoinName(obj.Name) then obj.CFrame = head.CFrame * CFrame.new(0, 5, 0) end
            elseif obj:IsA("Folder") or obj:IsA("Model") then
                for _, sub in ipairs(obj:GetDescendants()) do
                    if sub:IsA("BasePart") and isCoinName(sub.Name) then
                        sub.CFrame = head.CFrame * CFrame.new(0, 5, 0)
                    end
                end
            end
        end
    end
    for _, obj in ipairs(workspace:GetChildren()) do
        if obj:IsA("BasePart") and isCoinName(obj.Name) then
            obj.CFrame = head.CFrame * CFrame.new(0, 5, 0)
        end
    end
end

task.spawn(function()
    while not Fluent.Unloaded do
        if cfg.magnet then
            local ok, err = pcall(magnetTeleportCoins)
            if not ok then warn("[Bone Hub] Magnet:", err) end
        end
        task.wait(0.05)
    end
end)

local starByWorld = {DBZ = "GokuEgg", Naruto = "NarutoEgg", OnePiece = "OnePieceEgg", MHA = "MHAEgg"}
local starRemote
local function getStarRemote()
    if starRemote and starRemote.Parent then return starRemote end
    local ok, idx = pcall(function()
        return game:GetService("ReplicatedStorage").Packages._Index["colderthiago13_networker@0.3.4"].networker._remotes.SummonService.RemoteFunction
    end)
    if ok and idx then
        starRemote = idx
        return starRemote
    end
    local found
    pcall(function()
        for _, d in ipairs(game:GetService("ReplicatedStorage"):GetDescendants()) do
            if d.Name == "RemoteFunction" and d.Parent and d.Parent.Name == "SummonService" then
                found = d
                break
            end
        end
    end)
    starRemote = found
    return starRemote
end

local function buildOpenBuffer(name)
    local len = #name
    local bytes = {1, 0, 4, 79, 112, 101, 110, 1, 10, len}
    for i = 1, len do bytes[#bytes + 1] = string.byte(name, i) end
    local b = buffer.create(#bytes)
    for i = 1, #bytes do buffer.writeu8(b, i - 1, bytes[i]) end
    return b
end

local function findStarStation(r, starName)
    local station
    local tags = {"SummonStar", "Star", "StarStation", "Summon", "StarPedestal"}
    for _, tag in ipairs(tags) do
        for _, m in ipairs(CS:GetTagged(tag)) do
            if m:IsA("Model") and m.Parent and m.Name == starName then
                station = m
                break
            end
        end
        if station then break end
    end
    if not station then
        local needle = starName:lower()
        for _, tag in ipairs(tags) do
            for _, m in ipairs(CS:GetTagged(tag)) do
                if m:IsA("Model") and m.Parent and m.Name:lower():find(needle, 1, true) then
                    station = m
                    break
                end
            end
            if station then break end
        end
    end
    if not station then
        for _, m in ipairs(workspace:GetDescendants()) do
            if m:IsA("Model") and m.Name == starName then
                station = m
                break
            end
        end
    end
    return station
end

local function starStep(c, h, r)
    local remote = getStarRemote()
    if not remote then
        report(status, "Waiting for SummonService remote")
        return
    end
    local world = currentWorld()
    if starChoice ~= "Mundo atual" then
        world = starChoice
        if not moveWorld(world) then return end
    end
    local starName = starByWorld[world]
    if not starName then
        report(status, "No star mapped for " .. tostring(world))
        return
    end
    local station = findStarStation(r, starName)
    if station then
        local p = mobPosition(station) or station:GetPivot().Position
        if p then
            local d = (r.Position - p).Magnitude
            if d > 15 then
                if ready("starMove", 0.25) then
                    c:PivotTo(CFrame.new(p + Vector3.new(0, 8, 0)))
                    cooldown.afterTeleport = os.clock() + 0.25
                end
                report(status, "Teleporting to " .. station.Name .. " | " .. math.floor(d) .. " studs")
                return
            end
        end
    end
    if os.clock() < (cooldown.afterTeleport or 0) then return end
    local s = service("SummonService")
    if s and s.GetFreeSlots then
        local ok, slots = pcall(function() return s:GetFreeSlots() end)
        if ok and type(slots) == "number" and slots <= 0 then
            cfg.summon = false
            elevate()
            Fluent.Options.AutoStar:SetValue(false)
            report(status, "Inventory full")
            return
        end
    end
    if ready("summon", 2) then
        local buf = buildOpenBuffer(starName)
        local ok, res = pcall(function() return remote:InvokeServer(buf, nil) end)
        if ok then
            report(status, "Open sent: " .. starName .. " (" .. world .. ")")
        else
            report(status, "Remote failed: " .. tostring(res))
            cooldown.summon = os.clock() + 5
        end
    end
end

local comboTarget, comboPos
local collectUntil = 0
local comboBusyAt = 0
local comboSkip = setmetatable({}, {__mode = "k"})
local function comboStep(c, h, r)
    if starChoice ~= "Mundo atual" and starChoice ~= farmWorld then
        report(status, "Estrela e mobs precisam ser do mesmo mundo")
        return
    end
    if os.clock() < collectUntil then return end
    local finished = comboTarget and not alive(comboTarget)
    if comboTarget and not finished then
        local combat = service("CombatService")
        if combat and combat.GetUnitsOn then
            local ok, count = pcall(function() return #combat:GetUnitsOn(comboTarget) end)
            if ok and count > 0 then
                comboBusyAt = os.clock()
            elseif ok and os.clock() - comboBusyAt > 4 then
                finished = true
                comboSkip[comboTarget] = os.clock() + 5
                pcall(function() combat:WithdrawFrom(comboTarget) end)
            end
        end
    end
    if finished then
        print("[Bone Hub] Combo: alvo encerrado " .. comboTarget.Name)
        comboTarget = nil
        if comboPos then
            c:PivotTo(CFrame.new(comboPos + Vector3.new(0, 3, 0)))
            collectUntil = os.clock() + 1.5
            report(status, "Coletando gold")
            return
        end
    end
    if not comboTarget then
        local filter = not cfg.nearest and pickedMobs or nil
        if filter and not next(filter) then
            report(status, "Select mobs first")
        else
            local best
            for _, m in ipairs(collectEnemies(false)) do
                local pos = mobPosition(m)
                if pos and (not filter or selected(filter, m.Name)) and (comboSkip[m] or 0) <= os.clock() then
                    local dist = (pos - r.Position).Magnitude
                    if not best or dist < best then best, comboTarget = dist, m end
                end
            end
            comboBusyAt = os.clock()
            if not comboTarget then report(status, "Esperando mob renascer") end
        end
    end
    if comboTarget then
        comboPos = mobPosition(comboTarget)
        local combat = service("CombatService")
        local units = service("UnitsService")
        if combat and units and ready("comboSend", 0.5) then
            if forceAttack(comboTarget, combat, units, r) then
                lastSentTarget = comboTarget
            end
        end
    end
    starStep(c, h, r)
end

local returnStack = {}
local restoring = nil
local function snapshot(previousJob, r)
    local travel = service("TravelService")
    return {
        activity = previousJob,
        world = travel and travel:GetWorld(),
        cf = r.CFrame,
        character = player.Character
    }
end

local function raidWindowOpen(raids)
    if not raids or not raids.Network then return false end
    if raids:GetPhase() ~= "Open" then return false end
    local seconds = tonumber(raids:GetSecondsLeft())
    if not seconds or seconds < 0 then return false end
    if not (raids:HasPaid() or raids:HasTicket()) then return false end
    return seconds <= 20
end

local function isEligible(name, t, raids)
    if name == "Raid" then
        if not cfg.raidJoin and not cfg.raidFarm then return false end
        if isInsideRaid() then return true end
        return raidWindowOpen(raids)
    elseif name == "Trial" then
        if not cfg.trialJoin and not cfg.trialFarm then
            trialSeeking = false
            return false
        end
        if isInsideTrial() then
            trialSince = nil
            return true
        end
        if os.clock() < trialBlockedUntil then return false end
        return t and (trialSeeking or t:IsAtEntrance() or t:IsAtDoor() or t:IsDoorOpen("Lesser")) or false
    elseif name == "Quest" then
        return cfg.quest or cfg.smart
    elseif name == "Farm" then
        return cfg.farm or cfg.nearest or cfg.combo
    elseif name == "Star" then
        return cfg.summon
    end
    return false
end

local function decideJob(t, raids)
    if isInsideTrial() then
        if cfg.trialFarm or cfg.nearest then return "Trial" end
        return nil
    end
    if isInsideRaid() then
        if cfg.raidFarm or cfg.nearest then return "Raid" end
        return nil
    end
    local tInRun = false
    if t and t.IsInRun then
        pcall(function() tInRun = t:IsInRun() end)
    end
    if tInRun then
        trialSeeking = false
        return cfg.trialFarm and "Trial" or nil
    end
    if raids and raids.IsInRaid then
        local inRaid = false
        pcall(function() inRaid = raids:IsInRaid() end)
        if inRaid then return cfg.raidFarm and "Raid" or nil end
    end
    local best
    for _, name in ipairs(order) do
        if isEligible(name, t, raids) and (not best or priorities[name] < priorities[best]) then
            best = name
        end
    end
    return best
end

local function switchActivity(nextJob, r)
    if job == nextJob then return end
    local previous = job
    local resumeIndex
    for i = #returnStack, 1, -1 do
        if returnStack[i].activity == nextJob then
            resumeIndex = i
            break
        end
    end
    if resumeIndex then
        restoring = returnStack[resumeIndex]
        for i = #returnStack, resumeIndex, -1 do returnStack[i] = nil end
    elseif nextJob and nextJob ~= "Farm" then
        returnStack[#returnStack + 1] = snapshot(previous, r)
        restoring = nil
    else
        returnStack = {}
        restoring = nil
    end
    changeJob(nextJob)
end

local function restorePosition(c, h, r)
    local saved = restoring
    if not saved then return true end
    if saved.activity == "Farm" or saved.activity == nil then
        restoring = nil
        return true
    end
    local travel = service("TravelService")
    if saved.world and travel and travel:GetWorld() ~= saved.world then
        if not moveWorld(saved.world) then
            report(status, "Returning to previous world: " .. tostring(saved.world))
            return false
        end
    end
    if not travel and saved.world then
        report(status, "Waiting for previous world")
        return false
    end
    c:PivotTo(saved.cf)
    cooldown.afterTeleport = os.clock() + 0.2
    restoring = nil
    report(status, "Previous position restored")
    return false
end

local function nearestFarmStep(c, h, r)
    local filter = not cfg.nearest and pickedMobs or nil
    if filter and not next(filter) then
        report(status, "Select mobs first")
        return
    end
    local combat = service("CombatService")
    local units = service("UnitsService")
    local enemies = collectEnemies(isInsideTrial())
    if #enemies == 0 then
        report(status, "No enemies nearby")
        return
    end
    local now = os.clock()
    local needRetarget = false
    if not target or not alive(target) or not target:IsDescendantOf(workspace) or isPlayerModel(target) then
        needRetarget = true
    elseif filter and not selected(filter, target.Name) then
        needRetarget = true
    else
        local worldUnits = 0
        pcall(function() worldUnits = #units:GetWorldUnits() end)
        local unitsOn = 0
        if combat and combat.GetUnitsOn then
            pcall(function() unitsOn = #combat:GetUnitsOn(target) end)
        end
        local stale = now - (lastSendAt or 0) > 0.5
        if lastSentTarget ~= target then
            needRetarget = true
        elseif unitsOn == 0 then
            needRetarget = true
        elseif worldUnits > 0 and unitsOn < worldUnits then
            needRetarget = true
        elseif stale then
            needRetarget = true
        end
    end
    if needRetarget then
        local newTarget = nearEnemy(r, filter, nil, nil, isInsideTrial())
        if newTarget then
            if newTarget ~= target then
                target = newTarget
                lastSentTarget = nil
                cooldown.send = 0
            end
        elseif not target then
            report(status, "Waiting for nearby enemy")
            return
        end
    end
    if not target then return end
    local p = mobPosition(target)
    if not p then
        target = nil
        return
    end
    local d = (r.Position - p).Magnitude
    report(status, "Attacking " .. target.Name .. " | " .. math.floor(d) .. " studs")
    if ready("send", 0.1) then
        local ok = forceAttack(target, combat, units, r)
        if ok then
            lastSentTarget = target
            lastSendAt = os.clock()
        end
    end
end

local function confirmYes()
    local gui = player:FindFirstChild("PlayerGui")
    if not gui then return false end
    local function textOf(obj)
        if not obj then return "" end
        local t = obj:IsA("TextLabel") and obj.Text or obj:IsA("TextButton") and obj.Text or ""
        return tostring(t):lower()
    end
    local foundConfirm = false
    for _, obj in ipairs(gui:GetDescendants()) do
        if obj:IsA("TextLabel") and obj.Visible then
            local t = textOf(obj)
            if t:find("confirma", 1, true) or t:find("prova de tempo", 1, true) or t:find("deseja participar", 1, true) or t:find("tem certeza", 1, true) or t:find("certeza", 1, true) then
                foundConfirm = true
                break
            end
        end
    end
    if not foundConfirm then return false end
    for _, obj in ipairs(gui:GetDescendants()) do
        if obj:IsA("TextButton") and obj.Visible and obj.Active then
            local t = textOf(obj)
            if t:find("sim", 1, true) or t:find("confirmar", 1, true) or t:find("aceitar", 1, true) or t:find("ok", 1, true) then
                local bg = obj.BackgroundColor3
                if bg.G > bg.R then
                    if ready("confirmClick", 0.8) then
                        pcall(function() obj:Activate() end)
                        pcall(function()
                            local pos = obj.AbsolutePosition + obj.AbsoluteSize / 2
                            local VIM = game:GetService("VirtualInputManager")
                            VIM:SendMouseButtonEvent(pos.X, pos.Y, 0, true, gui, 0)
                            task.wait(0.05)
                            VIM:SendMouseButtonEvent(pos.X, pos.Y, 0, false, gui, 0)
                        end)
                    end
                    return true
                end
            end
        end
    end
    for _, obj in ipairs(gui:GetDescendants()) do
        if obj:IsA("TextButton") and obj.Visible and obj.Active then
            local t = textOf(obj)
            if t:find("sim", 1, true) or t:find("confirmar", 1, true) or t:find("aceitar", 1, true) then
                if ready("confirmClick", 0.8) then
                    pcall(function() obj:Activate() end)
                    pcall(function()
                        local pos = obj.AbsolutePosition + obj.AbsoluteSize / 2
                        local VIM = game:GetService("VirtualInputManager")
                        VIM:SendMouseButtonEvent(pos.X, pos.Y, 0, true, gui, 0)
                        task.wait(0.05)
                        VIM:SendMouseButtonEvent(pos.X, pos.Y, 0, false, gui, 0)
                    end)
                end
                return true
            end
        end
    end
    return false
end

local function findPromptOrPad()
    local best, dist
    local _, _, r = parts()
    if not r then return nil end
    local roots = {workspace:FindFirstChild("Portao"), workspace:FindFirstChild("Trial"), getTrialRoot()}
    for _, root in ipairs(roots) do
        if root then
            for _, obj in ipairs(root:GetDescendants()) do
                if obj:IsA("ProximityPrompt") and obj.Enabled then
                    local parent = obj.Parent
                    local p = parent and (parent:IsA("BasePart") and parent.Position or mobPosition(parent))
                    if p then
                        local d = (p - r.Position).Magnitude
                        if not best or d < dist then best, dist = obj, d end
                    end
                elseif obj:IsA("BasePart") and (obj.Name:lower():find("pad", 1, true) or obj.Name:lower():find("portal", 1, true) or obj.Name:lower():find("porta", 1, true) or obj.Name:lower():find("entrada", 1, true) or obj.Name:lower():find("trial", 1, true)) then
                    local d = (obj.Position - r.Position).Magnitude
                    if not best or d < dist then best, dist = obj, d end
                end
            end
        end
    end
    return best
end

local function doTrialJoinFlow(c, h, r)
    if confirmYes() then
        report(status, "Confirming Trial entry (Yes)")
        return true
    end
    if isInsideTrial() then return false end
    local travel = service("TravelService")
    local canTravel = false
    if travel and travel.IsUnlocked then
        local ok, res = pcall(function() return travel:IsUnlocked("Trial") end)
        canTravel = ok and res == true
    end
    if canTravel and currentWorld() ~= "Trial" then
        if not moveWorld("Trial") then
            report(status, "Traveling to Trial world")
            return true
        end
        return true
    end
    local t = service("TrialService")
    if t and t.Network then
        if t.IsAtDoor and t:IsAtDoor() then
            if ready("trialDoor", 1.5) then pcall(function() t:Join() end) end
            report(status, "Clicking Join on Trial")
            return true
        elseif t.IsAtEntrance and t:IsAtEntrance() then
            if ready("trialEntrance", 1.5) then
                local ok, res = pcall(function() t:EnterHub() end)
                if ok and res and res.Ok then trialSeeking = true end
            end
            report(status, "Entering Trial hub")
            return true
        end
    end
    local targetObj = findPromptOrPad()
    if targetObj then
        local pos = targetObj:IsA("ProximityPrompt") and (targetObj.Parent:IsA("BasePart") and targetObj.Parent.Position or mobPosition(targetObj.Parent)) or targetObj.Position
        if pos then
            local d = (r.Position - pos).Magnitude
            if d > 5 then
                if ready("trialPadMove", 0.5) then
                    c:PivotTo(CFrame.new(pos + Vector3.new(0, 3, 0)))
                    cooldown.afterTeleport = os.clock() + 0.3
                end
                report(status, "Teleporting to Trial pad/portal")
                return true
            end
            if targetObj:IsA("ProximityPrompt") then
                if ready("trialPadPrompt", 1) then
                    targetObj:InputHoldBegin()
                    task.delay(targetObj.HoldDuration + 0.05, function()
                        if targetObj.Parent then pcall(function() targetObj:InputHoldEnd() end) end
                    end)
                end
                report(status, "Triggering Trial portal prompt")
                return true
            end
        end
    end
    report(status, "Waiting for Trial entry button")
    return true
end

local function findAltarInRest(restObj)
    if not restObj then return nil end
    local altar = restObj:FindFirstChild("AltarBase", true)
    if altar then
        local prompt = altar:FindFirstChildWhichIsA("ProximityPrompt", true)
        return altar, prompt
    end
    for _, d in ipairs(restObj:GetDescendants()) do
        if d:IsA("BasePart") and d.Name:lower():find("altar", 1, true) then
            return d, d:FindFirstChildWhichIsA("ProximityPrompt", true)
        end
    end
    return nil
end

local function doTrialRest(c, h, r)
    local inRest, restObj = isTrialRestPhase()
    if not inRest or not restObj then return false end
    local altar, prompt = findAltarInRest(restObj)
    if not altar then
        report(status, "Rest: waiting for AltarBase")
        return true
    end
    local altarPos = altar:IsA("BasePart") and altar.Position or (altar:IsA("Model") and mobPosition(altar))
    if not altarPos then
        report(status, "Rest: AltarBase has no position")
        return true
    end
    local promptPos = prompt and (prompt.Parent:IsA("BasePart") and prompt.Parent.Position or mobPosition(prompt.Parent)) or altarPos
    local d = (r.Position - promptPos).Magnitude
    if d > 6 then
        if ready("restMove", 0.4) then
            c:PivotTo(CFrame.new(promptPos + Vector3.new(0, 3, 0)))
            cooldown.afterTeleport = os.clock() + 0.3
        end
        report(status, "Rest: teleporting to AltarBase")
        return true
    end
    if os.clock() < (cooldown.afterTeleport or 0) then return true end
    if prompt and prompt.Enabled then
        if ready("restPrompt", 1.5) then
            pcall(function()
                prompt:InputHoldBegin()
                task.delay(prompt.HoldDuration + 0.05, function()
                    if prompt.Parent then pcall(function() prompt:InputHoldEnd() end) end
                end)
            end)
        end
        report(status, "Rest: triggering AltarBase prompt")
        return true
    end
    if ready("restTouch", 1) then
        pcall(function()
            if type(firetouchinterest) == "function" and altar:IsA("BasePart") then
                firetouchinterest(r, altar, 0)
                firetouchinterest(r, altar, 1)
            end
        end)
    end
    report(status, "Rest: AltarBase has no prompt")
    return true
end

local function findLeaveButton()
    local gui = player:FindFirstChild("PlayerGui")
    if not gui then return nil end
    local names = {"leave", "sair", "exit", "quit", "abandon"}
    for _, obj in ipairs(gui:GetDescendants()) do
        if obj:IsA("TextButton") and obj.Visible and obj.Active then
            local t = tostring(obj.Text):lower()
            for _, k in ipairs(names) do
                if t:find(k, 1, true) then return obj end
            end
        end
    end
    for _, obj in ipairs(gui:GetDescendants()) do
        if obj:IsA("TextButton") and obj.Visible and obj.Active then
            local n = obj.Name:lower()
            for _, k in ipairs(names) do
                if n:find(k, 1, true) then return obj end
            end
        end
    end
    return nil
end

local function pressButton(btn)
    if not btn then return false end
    local ok = pcall(function() btn:Activate() end)
    if ok then return true end
    pcall(function()
        local gui = btn:FindFirstAncestorOfClass("ScreenGui")
        if gui then
            local pos = btn.AbsolutePosition + btn.AbsoluteSize / 2
            local VIM = game:GetService("VirtualInputManager")
            VIM:SendMouseButtonEvent(pos.X, pos.Y, 0, true, gui, 0)
            task.wait(0.05)
            VIM:SendMouseButtonEvent(pos.X, pos.Y, 0, false, gui, 0)
        end
    end)
    return true
end

local function doTrialLeave(c, h, r)
    if not cfg.trialLeave then return false end
    if not isInsideTrial() then return false end
    local wave = currentTrialWave()
    if not wave then return false end
    if wave < trialLeaveWave then return false end
    if confirmYes() then
        report(status, "Confirming Trial leave (Yes)")
        return true
    end
    local btn = findLeaveButton()
    if btn then
        if ready("trialLeaveBtn", 1.5) then
            pressButton(btn)
            report(status, "Leaving Trial at wave " .. wave)
        end
        return true
    end
    local t = service("TrialService")
    if t then
        for _, fn in ipairs({"Leave", "Exit", "Quit", "Abandon", "LeaveTrial"}) do
            if type(t[fn]) == "function" then
                if ready("trialLeaveRemote", 2) then
                    pcall(function() t[fn](t) end)
                end
                report(status, "Leaving Trial via " .. fn)
                return true
            end
        end
    end
    report(status, "Waiting for Trial leave button")
    return true
end

local function trialFarmStep(c, h, r)
    if doTrialLeave(c, h, r) then return end
    if confirmYes() then
        report(status, "Confirming Trial popup")
        return
    end
    if doTrialRest(c, h, r) then return end
    local combat = service("CombatService")
    local units = service("UnitsService")
    if not combat or not combat.Network or not units then
        report(status, "Waiting for Trial combat")
        return
    end
    local filter = trialTarget == "Selected Mobs" and pickedMobs or nil
    if filter and not next(filter) then
        report(status, "Select Trial mobs first")
        return
    end
    local enemies = collectEnemies(true)
    if #enemies == 0 then
        report(status, "Waiting for Trial mob")
        return
    end
    local now = os.clock()
    local needRetarget = false
    if not target or not alive(target) or not target:IsDescendantOf(workspace) or isPlayerModel(target) then
        needRetarget = true
    elseif filter and not selected(filter, target.Name) then
        needRetarget = true
    else
        local worldUnits = 0
        pcall(function() worldUnits = #units:GetWorldUnits() end)
        local unitsOn = 0
        if combat.GetUnitsOn then
            pcall(function() unitsOn = #combat:GetUnitsOn(target) end)
        end
        local stale = now - (lastSendAt or 0) > 0.5
        if lastSentTarget ~= target then
            needRetarget = true
        elseif unitsOn == 0 then
            needRetarget = true
        elseif worldUnits > 0 and unitsOn < worldUnits then
            needRetarget = true
        elseif stale then
            needRetarget = true
        end
    end
    if needRetarget then
        local mode = trialTarget == "Highest Health" and "Highest Health" or nil
        local newTarget = nearEnemy(r, filter, mode, math.huge, true)
        if newTarget then
            if newTarget ~= target then
                target = newTarget
                lastSentTarget = nil
                cooldown.send = 0
            end
        elseif not target then
            report(status, "Waiting for Trial mob")
            return
        end
    end
    if not target then return end
    local p = mobPosition(target)
    if not p then
        target = nil
        return
    end
    local d = (r.Position - p).Magnitude
    if d > math.max(6, distance) then
        if trialMovement == "Teleport" then
            if ready("trialMove", 0.2) then
                local direction = r.Position - p
                if direction.Magnitude < 0.1 then
                    direction = Vector3.new(0, 0, 1)
                else
                    direction = direction.Unit
                end
                c:PivotTo(CFrame.lookAt(p + direction * 6 + Vector3.new(0, 3, 0), p))
                cooldown.afterTeleport = os.clock() + 0.2
            end
        else
            walkTo(h, p)
        end
        report(status, "Trial: moving to " .. target.Name .. " | " .. math.floor(d) .. " studs")
        return
    end
    if os.clock() < (cooldown.afterTeleport or 0) then return end
    report(status, "Trial: attacking " .. target.Name .. " | " .. math.floor(d) .. " studs")
    if ready("send", 0.1) then
        local ok = forceAttack(target, combat, units, r)
        if ok then
            lastSentTarget = target
            lastSendAt = os.clock()
        end
    end
end

local function doRaidFlow(c, h, r, raidService)
    if confirmYes() then
        report(status, "Confirming Raid popup (Yes)")
        return true
    end
    if isInsideRaid() then return false end
    if not raidService then
        report(status, "Waiting for RaidsService")
        return true
    end
    if raidService:GetPhase() ~= "Open" then
        report(status, "Waiting for Raid to open")
        return true
    end
    local seconds = tonumber(raidService:GetSecondsLeft())
    if not seconds or seconds < 0 or seconds > 20 then
        local s = seconds and math.max(0, math.floor(seconds)) or 0
        report(status, "Waiting for Raid (" .. s .. "s left, entering at 20s)")
        return true
    end
    if raidService:IsAtBeacon() then
        report(status, "Entering Raid")
        if os.clock() >= (cooldown.afterTeleport or 0) and ready("raidJoin", 1.5) then
            local result = raidService:Enter()
            if result and result.Message then report(status, result.Message) end
        end
        return true
    end
    local world = raidService:GetBeaconWorldId()
    if not world then
        report(status, "Waiting for Raid data")
        return true
    end
    if not moveWorld(world) then return true end
    local beacon
    for _, x in ipairs(CS:GetTagged("RaidBeacon")) do
        if x:IsA("Model") and x:GetAttribute("Active") == true and x.PrimaryPart then
            local raidId = x:FindFirstChild("TargetRaid")
            if not raidId or raidId.Value == raidService:GetRaidId() then
                beacon = x
                break
            end
        end
    end
    if not beacon then
        report(status, "Raid beacon not loaded")
        return true
    end
    if raidMovement == "Teleport" then
        if ready("raidBeacon", 1) then
            c:PivotTo(CFrame.new(beacon.PrimaryPart.Position))
            cooldown.afterTeleport = os.clock() + 0.3
        end
    else
        walkTo(h, beacon.PrimaryPart.Position)
    end
    report(status, "Moving to Raid beacon")
    return true
end

local function mainStep()
    local c, h, r = parts()
    if not r then
        report(status, "Waiting for character")
        return
    end
    local t = service("TrialService")
    local raidService = service("RaidsService")

    if confirmYes() then
        report(status, "Confirmation popup accepted")
    end

    if isInsideTrial() and not (cfg.trialFarm or cfg.nearest) then
        switchActivity("Trial", r)
        report(status, "Farm paused during Trial")
        return
    end
    if isInsideRaid() and not (cfg.raidFarm or cfg.nearest) then
        switchActivity("Raid", r)
        report(status, "Farm paused during Raid")
        return
    end

    local nextJob = decideJob(t, raidService)
    trialLog = nextJob == "Trial"
    if nextJob == "Trial" and not isInsideTrial() then
        trialSince = trialSince or os.clock()
        if os.clock() - trialSince > 90 then
            trialSeeking = false
            trialSince = nil
            trialBlockedUntil = os.clock() + 600
            notify("Trial", "Nao consegui entrar; voltando ao farm")
            return
        end
    else
        trialSince = nil
    end
    switchActivity(nextJob, r)
    if not restorePosition(c, h, r) then return end

    if nextJob == "Raid" then
        if isInsideRaid() then
            if cfg.nearest then
                nearestFarmStep(c, h, r)
            elseif cfg.raidFarm then
                local combat = service("CombatService")
                local units = service("UnitsService")
                if not target or not alive(target) or isPlayerModel(target) then
                    local raidInfo = raidService and raidService.GetRaid and raidService:GetRaid() or nil
                    local targets = {}
                    if raidService and raidService.IsShielded and raidService:IsShielded() and raidInfo then
                        for _, phase in ipairs(raidInfo.Phases or {}) do
                            for _, enemy in ipairs(phase.Enemies or {}) do
                                if enemy.Id then targets[enemy.Id] = true end
                            end
                        end
                    else
                        local bossId = raidService and raidService.GetBossId and raidService:GetBossId() or (raidInfo and raidInfo.Boss)
                        if bossId then targets[bossId] = true end
                    end
                    target = nearEnemy(r, next(targets) and targets or nil, nil, 500, false)
                end
                if target then
                    engage(c, h, r, target, raidMovement)
                else
                    report(status, "Waiting for Raid boss")
                end
            else
                nearestFarmStep(c, h, r)
            end
            return
        end
        if doRaidFlow(c, h, r, raidService) then return end
    elseif nextJob == "Trial" then
        if not isInsideTrial() then
            if doTrialJoinFlow(c, h, r) then return end
            return
        end
        if cfg.trialFarm then
            trialFarmStep(c, h, r)
        elseif cfg.nearest then
            nearestFarmStep(c, h, r)
        end
    elseif nextJob == "Quest" then
        questStep(c, h, r)
    elseif nextJob == "Farm" then
        if not moveWorld(farmWorld) then return end
        if cfg.combo then
            comboStep(c, h, r)
        elseif cfg.nearest then
            nearestFarmStep(c, h, r)
        else
            local filter = pickedMobs
            if filter and not next(filter) then
                report(status, "Select mobs first")
                return
            end
            if not target or not alive(target) or isPlayerModel(target) or (filter and not selected(filter, target.Name)) then
                target = nearEnemy(r, filter, nil, nil, false)
            end
            if target then
                engage(c, h, r, target, movement, false)
            else
                report(status, "Waiting for selected mob")
            end
        end
    elseif nextJob == "Star" then
        starStep(c, h, r)
    else
        report(status, "Off")
    end
end

local function inventoryStep()
    local data = readData()
    local unitDefs = info("Units")
    local stats = shared("UnitStats")
    local units = service("UnitsService")
    if not data or type(data.Units) ~= "table" or type(data.EquippedUnits) ~= "table" or not unitDefs or not stats or not units or not units.Network then
        notify("Fuse/Sell", "Dados do jogo nao carregaram (veja F9)")
        return
    end
    local equipped = {}
    for _, uid in pairs(data.EquippedUnits) do
        if type(uid) == "string" then equipped[uid] = true end
    end
    local targets, materials, total = {}, {}, 0
    for uid, record in pairs(data.Units) do
        if type(uid) == "string" and type(record) == "table" and unitDefs[record.Name] then
            total = total + 1
            if targetUids[uid] then
                table.insert(targets, {uid = uid, record = record})
            elseif record.Locked ~= true and not equipped[uid] then
                local rarity = unitDefs[record.Name].Rarity
                local filter = record.Shiny and shinyRarity or normalRarity
                if rarity and selected(filter, rarity) then table.insert(materials, uid) end
            end
        end
    end
    if #targets == 0 then
        notify("Fuse/Sell", "Escolha os bonecos que recebem o fuse (Refresh Fighters)")
        return
    end
    if #materials == 0 or total <= 1 then
        notify("Fuse/Sell", "Sem material: marque raridades; equipados e travados nao contam")
        return
    end
    table.sort(targets, function(a, b)
        return (fighterRank[a.uid] or math.huge) < (fighterRank[b.uid] or math.huge)
    end)
    local target, allMax = nil, true
    for _, x in ipairs(targets) do
        if not stats.IsMaxLevel(x.record) then
            target = target or x.uid
            allMax = false
        end
    end
    for _, x in ipairs(targets) do
        if x.uid == currentFuseUid and not stats.IsMaxLevel(x.record) then target = x.uid end
    end
    if target and target ~= currentFuseUid then
        currentFuseUid = target
        notify("Auto Fuse", "Upando o boneco " .. tostring(fighterRank[target] or "?") .. " da lista")
    end
    local batch = {}
    for i = 1, math.min(#materials, 20, total - 1) do batch[i] = materials[i] end
    if #batch == 0 then return end
    if cfg.fuse and target then
        local result = units:Fuse(batch, target)
        if type(result) ~= "table" or result.Refusal then
            cfg.fuse = false
            elevate()
            Fluent.Options.AutoFuse:SetValue(false)
            notify("Auto Fuse", type(result) == "table" and result.Refusal or "Error")
        end
    elseif cfg.sell and allMax then
        local result = units:MassSell(batch)
        if type(result) ~= "table" or result.Refusal then
            cfg.sell = false
            elevate()
            Fluent.Options.AutoSell:SetValue(false)
            notify("Auto Sell", type(result) == "table" and result.Refusal or "Error")
        end
    end
end

local function autoAchievements()
    local d = readData()
    local progress = shared("AchievementProgress")
    local panel = mod("statsPanel", "Shared/UI/Stats/Panel")
    if not d or not progress or not panel or not panel.Network then return end
    for _, entry in ipairs(progress.List) do
        if progress.CanClaim(entry, d) and ready("achievement:" .. entry.Id, 30) then
            panel.Network:fetch("Claim", entry.Id)
            break
        end
    end
end

local function nextWorld()
    local travel = service("TravelService")
    if not travel or not travel.Network or not readData() then return end
    local current = travel:GetWorld()
    for i = 1, #worlds - 1 do
        if current == worlds[i] then
            local nextId = worlds[i + 1]
            if not travel:IsUnlocked(nextId) then
                local r = travel:PurchaseWorld(nextId)
                if r and r.Message then notify("World", r.Message) end
            end
            return
        end
    end
end

local function statusStep()
    report(trialStatus, trialStateText())
    local r = service("RaidsService")
    if r then
        local hp, maxHp = r:GetBossHealth()
        local phase = r:GetPhase()
        local secs = tonumber(r:GetSecondsLeft()) or 0
        local note = ""
        if phase == "Open" then
            if secs > 20 then
                note = " | Entering in " .. countdown(secs - 20)
            else
                note = " | Entry window OPEN"
            end
        end
        report(raidStatus, "Phase: " .. tostring(phase) .. " | Boss: " .. tostring(r:GetBossId() or "-") .. " | HP: " .. tostring(hp) .. "/" .. tostring(maxHp) .. " | Time: " .. math.floor(secs) .. "s" .. note)
    end
end

task.spawn(function()
    while not Fluent.Unloaded do
        local ok, err = pcall(mainStep)
        if not ok then
            report(status, "Farm error; check console")
            warn("[Bone Hub] Farm:", err)
        end
        task.wait(0.1)
    end
    moveToken = moveToken + 1
end)

task.spawn(function()
    while not Fluent.Unloaded do
        local ok, err = pcall(function()
            if cfg.click or cfg.nearest or cfg.trialFarm or cfg.raidFarm then
                local click = mod("click", "Shared/UI/HUD/ClickAttack")
                if click and click.Press then click.Press() end
            end
        end)
        if not ok and ready("errClick", 15) then warn("[Bone Hub] Click:", err) end
        task.wait(0.1)
    end
end)

task.spawn(function()
    while not Fluent.Unloaded do
        local ok, err = pcall(function()
            statusStep()
            if hookEnabled and ready("webhook", hookMinutes * 60) then
                task.spawn(function()
                    local ok, msg = sendWebhook()
                    if not ok then warn("[Bone Hub] Webhook:", msg) end
                end)
            end
            if cfg.ach and ready("ach", 2) then autoAchievements() end
            if cfg.ticket and ready("ticket", 30) then
                local r = service("RaidsService")
                if r and r.Network and r:GetSecondsToClaim() <= 0 then r:ClaimDailyTicket() end
            end
            if cfg.equip and ready("equip", 60) then
                local u = service("UnitsService")
                if u and u.Network then u:EquipBest() end
            end
            if cfg.unlock and ready("unlock", 30) then nextWorld() end
            if cfg.trialClose then
                local gui = player:FindFirstChild("PlayerGui")
                local gameGui = gui and gui:FindFirstChild("Game")
                local folder = gameGui and gameGui:FindFirstChild("Trial")
                local result = folder and folder:FindFirstChild("Results")
                if result and result.Visible then
                    local results = mod("trialResults", "Shared/UI/Trial/Results")
                    if results then results:Hide() end
                end
            end
            if cfg.wheel and ready("wheel", 15) then
                local w = mod("dailyWheel", "Shared/UI/DailySpin/Wheel")
                if w and w.Network and w:CanSpin() then w:_spin() end
            end
        end)
        if not ok then warn("[Bone Hub] Features:", err) end
        task.wait(1)
    end
end)

task.spawn(function()
    while not Fluent.Unloaded do
        if (cfg.fuse or cfg.sell) and ready("inventory", 8) then
            local ok, err = pcall(inventoryStep)
            if not ok then warn("[Bone Hub] Inventory:", err) end
        end
        task.wait(1)
    end
end)

task.spawn(function()
    local ok, err = pcall(function()
        local Save = assert(loadstring(game:HttpGet("https://raw.githubusercontent.com/dawid-scripts/Fluent/master/Addons/SaveManager.lua")))()
        local Interface = assert(loadstring(game:HttpGet("https://raw.githubusercontent.com/dawid-scripts/Fluent/master/Addons/InterfaceManager.lua")))()
        Save:SetLibrary(Fluent)
        Interface:SetLibrary(Fluent)
        Save:IgnoreThemeSettings()
        Save:SetIgnoreIndexes({
            "FarmEnabled", "QuestEnabled", "SmartQuest", "Nearest", "Click",
            "Achievement", "RaidTicket", "Wheel", "EquipBest", "Unlock",
            "AutoStar", "AutoFuse", "AutoSell", "JoinTrial", "TrialFarm",
            "TrialClose", "RaidJoin", "RaidFarm", "WebhookEnabled", "WebhookURL", "AutoMagnet",
            "TrialLeave", "RemoteFarm"
        })
        Interface:SetFolder("BoneHub")
        Save:SetFolder("BoneHub/Decompileeed")
        Interface:BuildInterfaceSection(tabs.Settings)
        Save:BuildConfigSection(tabs.Settings)
        Save:LoadAutoloadConfig()
    end)
    if not ok then warn("[Bone Hub] Settings:", err) end
end)

refreshMobs()
win:SelectTab(1)
