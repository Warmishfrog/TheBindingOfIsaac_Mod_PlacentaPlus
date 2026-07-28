if mod then
    -- Clean up existing callbacks so logic doesn't fire twice on reload
    mod:RemoveCallback(ModCallbacks.MC_POST_PLAYER_UPDATE, mod.OnPlayerUpdate)
    mod:RemoveCallback(ModCallbacks.MC_POST_PLAYER_RENDER, mod.OnPostPlayerRender)
    mod:RemoveCallback(ModCallbacks.MC_POST_GAME_STARTED, mod.LoadSettings)
end

local MOD_NAME = "Placenta Plus"
local PlacentaPlus = RegisterMod(MOD_NAME, 1)
local mod = PlacentaPlus
local json = require("json")
local sfx = SFXManager()

mod.Config = {
    HealIntervalSeconds = 60,       -- Time in seconds between heal checks
    SuccessChance = 50,            -- Percentage (1 to 100)
    RequireNoEnemies = false,        -- True = room must have no alive enemies
    RequiresClearRoom = false,       -- True = Room must have no threats and doors open
    RequireStandingStill = false,   -- True = Player needs to be standing still
    FastForwardMultiplierInt = 20,      -- Speed multiplier when safe & stationary (10 = off, 15 = 1.5x speed, 1 = 0.1x speed)
    FastForwardGameTimer = true, -- Default ON to keep timers fair
    ResetOnDamage = false,          -- True = Taking damage resets heal progress
    HealAmount = 1,                 -- Half-hearts to heal

    ShowChargeBar = true,           -- True = show Charge Bar
    PlaySound = true,               -- True = play sound on heal
    OffsetX = 0,
    OffsetY = 0
}

--------------------------------------------------------------------------------------
-- Save & Load Functions
--------------------------------------------------------------------------------------
function mod:SaveSettings()
    mod:SaveData(json.encode(mod.Config))
end

function mod:LoadSettings()
    if mod:HasData() then
        local loaded = json.decode(mod:LoadData())
        for key, value in pairs(loaded) do
            mod.Config[key] = value
        end
        print(MOD_NAME .. " has loaded.")        
    end
end
mod:AddCallback(ModCallbacks.MC_POST_GAME_STARTED, mod.LoadSettings)

------------------------------------------------------------------------------------------
-- Main Logic
------------------------------------------------------------------------------------------
function mod:OnPlayerUpdate(player)

    local pData = player:GetData()
    pData.placentaTimer = pData.placentaTimer or 0

    -- Reset timer and exit if the player has no Placenta OR cannot pick up red hearts
    if player:GetCollectibleNum(CollectibleType.COLLECTIBLE_PLACENTA) == 0 or not player:CanPickRedHearts() then
        pData.placentaTimer = 0
        pData.timerBuffer = 0
        return
    end

    local room = Game():GetRoom()

    local enemyCheck = not mod.Config.RequireNoEnemies or room:GetAliveEnemiesCount() == 0
    local roomClearCheck = not mod.Config.RequiresClearRoom or room:IsClear()
    local movementCheck = not mod.Config.RequireStandingStill or (player.Velocity:LengthSquared() < 0.1)

    -- Reset placentaTimer and exit if conditions aren't met
    if not (enemyCheck and roomClearCheck and movementCheck) then
        pData.placentaTimer = 0
        return
    end

    local increment = 1.0
    local isStationary = player.Velocity:LengthSquared() < 0.1
    local isRoomSafe = room:IsClear() and room:GetAliveEnemiesCount() == 0

    local ffMultiplier = (mod.Config.FastForwardMultiplierInt or 10) / 10
    if isStationary and isRoomSafe then
        increment = increment * ffMultiplier
    end

    -- Fast forward the in-game clock if enabled during resting
    if isStationary and isRoomSafe and mod.Config.FastForwardGameTimer and increment > 1.0 then        
        local extraFrames = increment - 1.0
        pData.timerBuffer = (pData.timerBuffer or 0) + extraFrames

        if pData.timerBuffer >= 1.0 then
            local framesToAdd = math.floor(pData.timerBuffer)
            pData.timerBuffer = pData.timerBuffer - framesToAdd

            local game = Game()
            game.TimeCounter = game.TimeCounter + framesToAdd
        end
    end

    pData.placentaTimer = pData.placentaTimer + increment
    local targetTicks = mod.Config.HealIntervalSeconds * 30

        -- Check if player needs health and timer complete
        if pData.placentaTimer >= targetTicks then        
            if math.random(1, 100) <= mod.Config.SuccessChance then               
                    player:AddHearts(mod.Config.HealAmount)
                    local heartPos = Vector(player.Position.X, player.Position.Y - 38)
					local heartEffect = Isaac.Spawn(EntityType.ENTITY_EFFECT, EffectVariant.HEART, 0, heartPos, Vector(0, 0), player)
					heartEffect.DepthOffset = 100

                    if mod.Config.PlaySound then
                        sfx:Play(SoundEffect.SOUND_VAMP_GULP, 1, 0, false, 1)
                    end         
            end
            -- Reset to start the next cycle
            pData.placentaTimer = 0
    end
end
mod:AddCallback(ModCallbacks.MC_POST_PLAYER_UPDATE, mod.OnPlayerUpdate)

mod:AddCallback(ModCallbacks.MC_ENTITY_TAKE_DMG, function(_, entity)
    local player = entity:ToPlayer()
    if player and mod.Config.ResetOnDamage then
        player:GetData().placentaTimer = 0
    end
end, EntityType.ENTITY_PLAYER)

-----------------------------------------------------------------------------------------
-- Rendering Logic
-----------------------------------------------------------------------------------------
function mod:OnPostPlayerRender(player)    
    local pData = player:GetData()

    if not pData.chargebarSprite then
        pData.chargebarSprite = Sprite()
        pData.chargebarSprite:Load("gfx/placentachargebar.anm2", true)
    end

    local pTimer = pData.placentaTimer or 0
    pData.chargebarState = pData.chargebarState or "IDLE"

    local canCharge = player:CanPickRedHearts() and mod.Config.ShowChargeBar

    local targetTicks = mod.Config.HealIntervalSeconds * 30
    local isFull = pTimer >= targetTicks and targetTicks > 0

    -- CHARGING STATE
    if canCharge and pTimer > 0 and not isFull then
        pData.chargebarState = "CHARGING"
        
        local progressPercent = pTimer / targetTicks
        local frameToSet = math.min(99, math.max(0, math.floor(progressPercent * 100)))
        
        pData.chargebarSprite:SetFrame("Charging", frameToSet)

    -- FULLY CHARGED STATES
    elseif canCharge and isFull then
        if pData.chargebarState ~= "START_CHARGED" and pData.chargebarState ~= "CHARGED" then
            pData.chargebarState = "START_CHARGED"
            pData.chargebarSprite:Play("Startcharged", true)
        end

        if pData.chargebarState == "START_CHARGED" then
            pData.chargebarSprite:Update()
            if pData.chargebarSprite:IsFinished("Startcharged") then
                pData.chargebarState = "CHARGED"
                pData.chargebarSprite:Play("Charged", true)
            end
        elseif pData.chargebarState == "CHARGED" then
            pData.chargebarSprite:Update()
        end

    -- DISAPPEAR / IDLE STATE (Timer reset or conditions broken)
    else
        if pData.chargebarState == "CHARGED" or pData.chargebarState == "START_CHARGED" or pData.chargebarState == "CHARGING" then
            pData.chargebarState = "DISAPPEAR"
            pData.chargebarSprite:Play("Disappear", true)
        end

        if pData.chargebarState == "DISAPPEAR" then
            pData.chargebarSprite:Update()
            if pData.chargebarSprite:IsFinished("Disappear") then
                pData.chargebarState = "IDLE"
            end
        end
    end

    -- If the bar is IDLE, don't draw anything
    if pData.chargebarState == "IDLE" then
        return
    end

    -- Render Position
    local basePos = Isaac.WorldToScreen(player.Position) + Vector(-12, -39)
    local customOffset = Vector(mod.Config.OffsetX, mod.Config.OffsetY)

    pData.chargebarSprite:Render(basePos + customOffset, Vector.Zero, Vector.Zero)
end
mod:AddCallback(ModCallbacks.MC_POST_PLAYER_RENDER, mod.OnPostPlayerRender)

-------------------------------------------------------------------------------------------
-- Mod Config Menu Integration
-------------------------------------------------------------------------------------------
local function SetupMCM()
    if ModConfigMenu == nil then return end

    local category = MOD_NAME
    local subCategory = "Settings"

    ModConfigMenu.RemoveCategory(category)

---------------------------------------------------------------------------
--  HEALING SETTINGS
---------------------------------------------------------------------------
local healingSubCategory = "Healing"
ModConfigMenu.AddTitle(category, healingSubCategory, MOD_NAME .. " Healing")

    local healingOptions = {
        {
            key = "HealIntervalSeconds",
            type = ModConfigMenu.OptionType.NUMBER,
            min = 1, max = 120,
            display = function(v) return "Heal Interval: " .. v .. "s" end,
            info = { "Time spent before a heal attempt occurs." }
        },
        {
            key = "SuccessChance",
            type = ModConfigMenu.OptionType.NUMBER,
            min = 1, max = 100,
            display = function(v) return "Success Rate: " .. v .. "%" end,
            info = { "Percentage chance for the heal to trigger when the timer finishes." }
        },
        {
            key = "HealAmount",
            type = ModConfigMenu.OptionType.NUMBER,
            min = 1, max = 24,
            display = function(v) return "Heal Amount (half hearts): " .. v end,
            info = { "Amount of health (in half hearts) to heal when the timer finishes." }
        },
        {
            key = "FastForwardMultiplierInt",
            type = ModConfigMenu.OptionType.NUMBER,
            min = 10, max = 600, -- 0.1x to 10.0x
            display = function(v) return "Fast Forward Multiplier: " .. string.format("%.1fx", v / 10) end,
            info = { "Heal interval multiplier applied when standing still in a clear room.", "1.0 = off, 2.0x = twice as fast" }
        }
    }

    for _, opt in ipairs(healingOptions) do
        ModConfigMenu.AddSetting(category, healingSubCategory, {
            Type = opt.type,
            Minimum = opt.min,
            Maximum = opt.max,
            CurrentSetting = function() return mod.Config[opt.key] end,
            Display = function() return opt.display(mod.Config[opt.key]) end,
            OnChange = function(val)
                mod.Config[opt.key] = val
                mod:SaveSettings()
            end,
            Info = opt.info
        })
    end

---------------------------------------------------------------------------
-- RULES SETTINGS
---------------------------------------------------------------------------
    local rulesSubCategory = "Rules"
    ModConfigMenu.AddTitle(category, rulesSubCategory, MOD_NAME .. " Rules")

    local rulesOptions = {
        {
            key = "RequireNoEnemies",
            type = ModConfigMenu.OptionType.BOOLEAN,
            display = function(v) return "Require No Enemies: " .. (v and "ON" or "OFF") end,
            info = { "ON: Must be in a room with no active enemies.", "OFF: Can heal mid-combat." }
        },
        {
            key = "RequiresClearRoom",
            type = ModConfigMenu.OptionType.BOOLEAN,
            display = function(v) return "Require Clear Room: " .. (v and "ON" or "OFF") end,
            info = { "ON: Must be in a clear room (doors open).", "OFF: Can heal even with doors closed." }
        },
        {
            key = "RequireStandingStill",
            type = ModConfigMenu.OptionType.BOOLEAN,
            display = function(v) return "Require Standing Still: " .. (v and "ON" or "OFF") end,
            info = { "ON: Must be standing still.", "OFF: Can heal while moving." }
        },        
        {
            key = "ResetOnDamage",
            type = ModConfigMenu.OptionType.BOOLEAN,
            display = function(v) return "Reset On Taking Damage: " .. (v and "ON" or "OFF") end,
            info = { "ON: Resets charge progress back to 0 when hit.", "OFF: Keeps charge progress when hit." }
        },
        {
            key = "FastForwardGameTimer",
            type = ModConfigMenu.OptionType.BOOLEAN,
            display = function(v) return "Speed Up In-Game Timer: " .. (v and "ON" or "OFF") end,
            info = { 
                "ON: In-game clock ticks faster during fast-forward resting.", 
                "Prevents cheesing Boss Rush or Hush time limits." 
            }
        }
    }

    for _, opt in ipairs(rulesOptions) do
        ModConfigMenu.AddSetting(category, rulesSubCategory, {
            Type = opt.type,
            Minimum = opt.min,
            Maximum = opt.max,
            CurrentSetting = function() return mod.Config[opt.key] end,
            Display = function() return opt.display(mod.Config[opt.key]) end,
            OnChange = function(val)
                mod.Config[opt.key] = val
                mod:SaveSettings()
            end,
            Info = opt.info
        })
    end

---------------------------------------------------------------------------
-- DISPLAY / CHARGEBAR SETTINGS
---------------------------------------------------------------------------
    local displaySubCategory = "Display"
    ModConfigMenu.AddTitle(category, displaySubCategory, MOD_NAME .. " UI")

    local displayOptions = {
        {
            key = "ShowChargeBar",
            type = ModConfigMenu.OptionType.BOOLEAN,
            display = function(v) return "Show Charge Bar: " .. (v and "ON" or "OFF") end,
            info = { "ON: Displays the visual charge bar over Isaac's head." }
        },
        {
            key = "OffsetX",
            type = ModConfigMenu.OptionType.NUMBER,
            min = -50, max = 50,
            display = function(v) return "Charge Bar Offset X: " .. v end,
            info = { "Horizontal position adjustment.", "Positive = Right, Negative = Left." }
        },
        {
            key = "OffsetY",
            type = ModConfigMenu.OptionType.NUMBER,
            min = -50, max = 50,
            display = function(v) return "Charge Bar Offset Y: " .. v end,
            info = { "Vertical position adjustment.", "Positive = Down, Negative = Up." }
        },
        {
            key = "PlaySound",
            type = ModConfigMenu.OptionType.BOOLEAN,
            display = function(v) return "Play Sound: " .. (v and "ON" or "OFF") end,
            info = { "ON: Plays the health gulp sound effect", "OFF: No sound will play when the timer triggers" }
        }
    }

    for _, opt in ipairs(displayOptions) do
        ModConfigMenu.AddSetting(category, displaySubCategory, {
            Type = opt.type,
            Minimum = opt.min,
            Maximum = opt.max,
            CurrentSetting = function() return mod.Config[opt.key] end,
            Display = function() return opt.display(mod.Config[opt.key]) end,
            OnChange = function(val)
                mod.Config[opt.key] = val
                mod:SaveSettings()
            end,
            Info = opt.info
        })
    end
end

if ModConfigMenu then
    SetupMCM()
end

mod:AddCallback(ModCallbacks.MC_POST_GAME_STARTED, SetupMCM)