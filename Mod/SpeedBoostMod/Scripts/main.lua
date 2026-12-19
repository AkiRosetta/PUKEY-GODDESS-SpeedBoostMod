local MOD_DIR = debug.getinfo(1, "S").source:match("^@(.+[\\/])Scripts[\\/]") or ""
local CONFIG_PATH = MOD_DIR .. "config.ini"
local LOG_PATH = MOD_DIR .. "speed_trace.log"
local DSP_DLL_PATH = MOD_DIR .. "SpeedPitchDSP.dll"
local DSP_FLAG_PATH = MOD_DIR .. "dsp_ready.flag"

local MIN_SPEED = 1.5
local MAX_SPEED = 4.0
local STEP_SPEED = 0.5
local DEFAULT_SPEED = 2.0

local Config = {
    Enabled = true,
    Multiplier = DEFAULT_SPEED,
    KeepPitch = true,
    RouteAudio = true,
    DebugLog = false,
}

local State = {
    initialized = false,
    hooks_installed = false,
    in_main_game = false,
    current_state_name = "",
    current_phase = -1,
    card_anim_boost = false,
    card_anim_expire_clock = 0,
    defeat_slowdown = false,
    coin_temp_1x = false,
    setting_menu_open = false,
    game_menu_open = false,
    applied_speed = 1.0,
    dsp_loaded = false,
    dsp_active = false,
    last_log_key = "",
    audio_mix_obj = nil,
    audio_mix_pushed = false,
    fx_submix = nil,
    fx_eq_preset = nil,
    fx_submix_setup = false,
    fx_warned = false,
    fx_seq = 0,
    last_world_key = "",
    ui_seq = 0,
    ui_injected_menus = {},
    ui_refs = nil,
    coin_hud = nil,
    pending_ui_inject = false,
    last_poll_clock = 0,
    was_setting_menu_open = false,
}

local FAST_STATES = {
    GA_MainGameState_SelectGlassPlayer = true,
    GA_MainGameState_SelectGlassBartender = true,
    GA_MainGameState_SelectedGlassBoth = true,
    GA_MainGameState_Cheer = true,
    GA_MainGameState_1stCheers = true,
    GA_MainGameState_ReduceAlcohol = true,
}

local NORMAL_STATES = {
    GA_MainGameState_Start = true,
    GA_MainGameState_DrawCard = true,
    GA_MainGameState_PlayDrinkToBoard = true,
    GA_MainGameState_ShuffleDrinksOnBoard = true,
    GA_MainGameState_SelectTrickCard = true,
    GA_MainGameState_ChoiseSkillItem = true,
    GA_MainGameState_SuggestChangeRules = true,
    GA_MainGameState_CustomDeck = true,
    GA_MainGameState_CoinFlip = true,
    GA_MainGameState_BustPlayer = true,
    GA_MainGameState_BustBartender = true,
    GA_MainGameState_BustBoth = true,
    GA_MainGameState_GameOver = true,
    GA_MainGameState_Ending = true,
    GA_MainGameState_Ending_01 = true,
    GA_MainGameState_Ending_02 = true,
}

local EXCLUDED_MEDIA_PLAYERS = {
    MP_Boot_Fam = true,
    MP_Logo = true,
}

local EXCLUDED_UI_WIDGETS = {
    WB_Setting = true,
    WB_GameMenu = true,
    WB_AutoSaveToast = true,
    WB_Title = true,
    WB_Credits = true,
    WB_DifficultySelect = true,
    WB_LanguageSelect = true,
    WB_Boot = true,
}

local function log_msg(msg)
    if not Config.DebugLog then return end
    local line = string.format("[%s] %s", os.date("%H:%M:%S"), tostring(msg))
    print("[SpeedBoostMod] " .. tostring(msg) .. "\n")
    local f = io.open(LOG_PATH, "a")
    if f then
        f:write(line .. "\n")
        f:flush()
        f:close()
    end
end

local function is_valid(obj)
    if obj == nil then return false end
    local ok, v = pcall(function()
        if obj.IsValid then return obj:IsValid() end
        return true
    end)
    return ok and v == true
end

local function get_full_name(obj)
    if not is_valid(obj) then return "" end
    local ok, s = pcall(function() return obj:GetFullName() end)
    if ok and type(s) == "string" then return s end
    return ""
end

local function get_class_short_name(obj)
    if not is_valid(obj) then return "" end
    local ok, s = pcall(function()
        local cls = obj:GetClass()
        if cls and cls:IsValid() then
            return cls:GetFName():ToString()
        end
        return ""
    end)
    if ok and type(s) == "string" then return s end
    return ""
end

local function snap_speed(val)
    local n = tonumber(val) or DEFAULT_SPEED
    if n ~= n then n = DEFAULT_SPEED end
    if n < MIN_SPEED then n = MIN_SPEED end
    if n > MAX_SPEED then n = MAX_SPEED end
    local snapped = math.floor((n - MIN_SPEED) / STEP_SPEED + 0.5) * STEP_SPEED + MIN_SPEED
    if snapped < MIN_SPEED then snapped = MIN_SPEED end
    if snapped > MAX_SPEED then snapped = MAX_SPEED end
    return snapped
end

local function load_config()
    local f = io.open(CONFIG_PATH, "r")
    if not f then
        log_msg("config.ini not found, using defaults")
        return
    end
    for line in f:lines() do
        local k, v = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
        if k and v then
            local vl = v:lower()
            if k == "Enabled" then
                Config.Enabled = (vl == "true" or vl == "1" or vl == "yes")
            elseif k == "Multiplier" then
                Config.Multiplier = snap_speed(v)
            elseif k == "KeepPitch" then
                Config.KeepPitch = (vl == "true" or vl == "1" or vl == "yes")
            elseif k == "RouteAudio" then
                Config.RouteAudio = (vl == "true" or vl == "1" or vl == "yes")
            elseif k == "DebugLog" then
                Config.DebugLog = (vl == "true" or vl == "1" or vl == "yes")
            end
        end
    end
    f:close()
    log_msg(string.format("Config loaded: Enabled=%s, Multiplier=%.1fx, KeepPitch=%s",
        tostring(Config.Enabled), Config.Multiplier, tostring(Config.KeepPitch)))
end

local function save_config()
    local f = io.open(CONFIG_PATH, "w")
    if not f then
        log_msg("Failed to save config.ini")
        return
    end
    f:write("[SpeedBoost]\n")
    f:write("Enabled=" .. (Config.Enabled and "true" or "false") .. "\n")
    f:write(string.format("Multiplier=%.1f\n", Config.Multiplier))
    f:write("KeepPitch=" .. (Config.KeepPitch and "true" or "false") .. "\n")
    f:write("RouteAudio=" .. (Config.RouteAudio and "true" or "false") .. "\n")
    f:write("DebugLog=" .. (Config.DebugLog and "true" or "false") .. "\n")
    f:close()
end

-- Optional native C++ pitch-preserving DSP bridge (zero Lua ABI coupling)
local DSP = {
    init = nil,
    capture_next = nil,
    set_fns = {},
}

local function load_dsp_sym(sym)
    local ok, fn = pcall(package.loadlib, DSP_DLL_PATH, sym)
    if ok and type(fn) == "function" then
        return fn
    end
    return nil
end

local function get_dsp_status()
    local f = io.open(DSP_FLAG_PATH, "r")
    if not f then return false, 1.0 end
    local content = f:read("*a") or ""
    f:close()
    local ch = content:sub(1, 1)
    if ch == "2" then return true, 4.0 end
    if ch == "1" then return true, 2.0 end
    return false, 1.0
end

local function is_dsp_ready()
    local ready = get_dsp_status()
    return ready
end

local function dsp_set_speed(speed)
    if not State.dsp_loaded then return end
    local key = string.format("%.1f", speed)
    if speed <= 1.01 then key = "1.0" end
    local fn = DSP.set_fns[key]
    if fn then
        pcall(fn)
    end
end

local function try_load_dsp()
    local f = io.open(DSP_DLL_PATH, "rb")
    if not f then
        log_msg("SpeedPitchDSP.dll not present yet; UE SE/Voice will remain 1.0x pitch-safe until DSP is installed")
        return
    end
    f:close()
    DSP.init = load_dsp_sym("dsp_init")
    DSP.capture_next = load_dsp_sym("dsp_capture_next")
    DSP.set_fns["1.0"] = load_dsp_sym("dsp_set_10")
    DSP.set_fns["1.5"] = load_dsp_sym("dsp_set_15")
    DSP.set_fns["2.0"] = load_dsp_sym("dsp_set_20")
    DSP.set_fns["2.5"] = load_dsp_sym("dsp_set_25")
    DSP.set_fns["3.0"] = load_dsp_sym("dsp_set_30")
    DSP.set_fns["3.5"] = load_dsp_sym("dsp_set_35")
    DSP.set_fns["4.0"] = load_dsp_sym("dsp_set_40")
    if DSP.init and DSP.capture_next and DSP.set_fns["1.0"] and DSP.set_fns["2.0"] then
        local ok = pcall(DSP.init)
        if ok then
            State.dsp_loaded = true
            log_msg("SpeedPitchDSP.dll loaded & dsp_init invoked OK")
            return
        end
    end
    log_msg("Failed to initialize SpeedPitchDSP.dll exports")
end

local function get_gameplay_statics()
    local gs = nil
    pcall(function() gs = StaticFindObject("/Script/Engine.Default__GameplayStatics") end)
    if is_valid(gs) then return gs end
    return nil
end

local function get_world_context()
    local ok, mgs = pcall(FindFirstOf, "BCS_MainGameSubsystem")
    if ok and is_valid(mgs) then
        return mgs
    end
    local ok2, pc = pcall(FindFirstOf, "BCS_PlayerController")
    if ok2 and is_valid(pc) then
        return pc
    end
    local ok3, gi = pcall(FindFirstOf, "GameInstance")
    if ok3 and is_valid(gi) then
        return gi
    end
    return nil
end

local function write_dsp_flag(val)
    local f = io.open(DSP_FLAG_PATH, "w")
    if f then
        f:write(val)
        f:close()
    end
end

local function get_current_world_key()
    local ok, ws = pcall(FindFirstOf, "WorldSettings")
    if ok and is_valid(ws) then
        local ok_a, addr = pcall(function() return ws:GetAddress() end)
        if ok_a and addr then return tostring(addr) end
        return get_full_name(ws)
    end
    return ""
end

local function setup_fx_submix()
    if State.fx_submix_setup or not State.dsp_loaded or not Config.RouteAudio then return end
    local ctx = get_world_context()
    if not ctx then return end

    local master = StaticFindObject("/Engine/EngineSounds/Submixes/MasterSubmixDefault.MasterSubmixDefault")
    local master_eq = StaticFindObject("/Engine/EngineSounds/Submixes/MasterEQSubmixDefault.MasterEQSubmixDefault")
    local sc_se = StaticFindObject("/Game/Bacchus/Audio/SC_SE.SC_SE")
    local sc_voice = StaticFindObject("/Game/Bacchus/Audio/SC_Voice.SC_Voice")

    if not (is_valid(master) and is_valid(master_eq) and is_valid(sc_se) and is_valid(sc_voice)) then
        if not State.fx_warned then
            State.fx_warned = true
            log_msg(string.format("setup_fx_submix waiting: master=%s master_eq=%s sc_se=%s sc_voice=%s",
                tostring(is_valid(master)), tostring(is_valid(master_eq)),
                tostring(is_valid(sc_se)), tostring(is_valid(sc_voice))))
        end
        return
    end

    -- Verify MasterEQSubmixDefault is an actual native child already wired in AudioMixer's live graph.
    -- SpeedPitchDSP.dll hooks the persistent native MasterEQEffectPreset directly (no AddSubmixEffect),
    -- so pitch preservation survives every OpenLevel / map transition with zero dropped blocks.
    local child_names = {}
    local eq_is_connected = false
    pcall(function()
        local children = master.ChildSubmixes
        if children then
            for i = 1, #children do
                local ch = children[i]
                if is_valid(ch) then
                    local nm = get_full_name(ch)
                    table.insert(child_names, nm)
                    if nm:find("MasterEQSubmixDefault", 1, true) then
                        eq_is_connected = true
                    end
                end
            end
        end
    end)
    log_msg("MasterSubmixDefault native children: " .. table.concat(child_names, " | "))

    if not eq_is_connected then
        log_msg("ABORT audio routing: MasterEQSubmixDefault not found in MasterSubmixDefault.ChildSubmixes (keeping native audio!)")
        State.fx_submix_setup = true
        return
    end

    -- Route ONLY SE and Voice through MasterEQSubmixDefault (SC_BGM remains untouched on MasterSubmixDefault!)
    local ok_se, err_se = pcall(function() sc_se.Properties.DefaultSubmix = master_eq end)
    local ok_vo, err_vo = pcall(function() sc_voice.Properties.DefaultSubmix = master_eq end)
    State.last_world_key = get_current_world_key()
    log_msg(string.format("Native MasterEQSubmixDefault wired (direct persistent EQ mode, world=%s): se=%s(%s) voice=%s(%s) dsp_ready=%s",
        State.last_world_key,
        tostring(ok_se), tostring(err_se),
        tostring(ok_vo), tostring(err_vo),
        tostring(is_dsp_ready())))

    State.fx_submix = master_eq
    State.fx_submix_setup = true
end

local function on_world_changed(reason)
    log_msg("World changed (" .. tostring(reason) .. ") -> resetting SoundMix & verifying MasterEQ routing")
    dsp_set_speed(1.0)
    State.last_world_key = get_current_world_key()
    State.fx_submix_setup = false
    State.fx_warned = false
    State.fx_submix = nil
    State.fx_eq_preset = nil
    State.audio_mix_obj = nil
    State.audio_mix_pushed = false
    State.dsp_active = false
    State.applied_speed = 1.0
    State.in_main_game = false
    State.current_state_name = ""
    State.current_phase = -1
    State.setting_menu_open = false
    State.game_menu_open = false
    State.last_log_key = ""
    State.defeat_slowdown = false
    State.card_anim_boost = false
    State.coin_temp_1x = false
    State.ui_injected_menus = {}
    State.ui_refs = nil
    State.was_setting_menu_open = false
    State.pending_ui_inject = false
    if State.coin_hud and is_valid(State.coin_hud.root) then
        pcall(function() State.coin_hud.root:RemoveFromParent() end)
    end
    State.coin_hud = nil
    ExecuteInGameThreadWithDelay(250, function()
        if State.initialized then
            setup_fx_submix()
        end
    end)
end

local function ensure_max_time_dilation(needed)
    local ok, ws = pcall(FindFirstOf, "WorldSettings")
    if ok and is_valid(ws) then
        pcall(function()
            local mx = ws.MaxGlobalTimeDilation
            if type(mx) == "number" and mx < needed then
                ws.MaxGlobalTimeDilation = math.max(needed, 8.0)
                log_msg("Raised WorldSettings.MaxGlobalTimeDilation to " .. tostring(ws.MaxGlobalTimeDilation))
            end
        end)
    end
end

local function apply_world_time_dilation(speed)
    local gs = get_gameplay_statics()
    local ctx = get_world_context()
    if not gs or not ctx then return end
    if speed > 1.0 then
        ensure_max_time_dilation(speed)
    end
    local ok, err = pcall(function()
        gs:SetGlobalTimeDilation(ctx, speed)
    end)
    if not ok then
        log_msg("SetGlobalTimeDilation failed: " .. tostring(err))
    end
end

local function should_boost_media_player(mp)
    if not is_valid(mp) then return false end
    local full = get_full_name(mp)
    if full == "" then return false end
    if full:find("Default__LevelSequenceMediaController") then return false end
    for excl in pairs(EXCLUDED_MEDIA_PLAYERS) do
        if full:find(excl, 1, true) then return false end
    end
    return true
end

local function apply_media_player_rate(mp, speed)
    if not should_boost_media_player(mp) then return end
    pcall(function()
        if speed > 1.0 then
            -- Only touch actively playing players and only when rate actually differs.
            -- Spamming ElectraPlayer:SetRate() every poll tick stalls/freezes Femme's portrait video.
            local playing = false
            pcall(function() playing = mp:IsPlaying() == true end)
            if not playing then return end
            local cur = 1.0
            pcall(function() cur = mp:GetRate() end)
            if cur and math.abs(cur - speed) <= 0.01 then return end
            -- Prefer Unthinned (false) over Thinned (true) for smooth frame decoding.
            local ok_s, sup = pcall(function() return mp:SupportsRate(speed, false) end)
            if ok_s and sup then
                mp:SetRate(speed)
            else
                local ok_s2, sup2 = pcall(function() return mp:SupportsRate(speed, true) end)
                if ok_s2 and sup2 then
                    mp:SetRate(speed)
                end
            end
        else
            local playing = false
            pcall(function() playing = mp:IsPlaying() == true end)
            if not playing then return end
            local cur = 1.0
            pcall(function() cur = mp:GetRate() end)
            if cur and math.abs(cur - 1.0) > 0.01 then
                mp:SetRate(1.0)
            end
        end
    end)
end

local function apply_all_media_players(speed)
    local ok, mps = pcall(FindAllOf, "MediaPlayer")
    if not ok or not mps then return end
    for _, mp in ipairs(mps) do
        apply_media_player_rate(mp, speed)
    end
end

local function apply_audio_speed(speed)
    local gs = get_gameplay_statics()
    local ctx = get_world_context()
    if not gs or not ctx then return end

    if speed <= 1.0 then
        dsp_set_speed(1.0)
        if State.audio_mix_pushed and is_valid(State.audio_mix_obj) then
            local sc_se = StaticFindObject("/Game/Bacchus/Audio/SC_SE.SC_SE")
            local sc_voice = StaticFindObject("/Game/Bacchus/Audio/SC_Voice.SC_Voice")
            if is_valid(sc_se) then
                pcall(function() gs:ClearSoundMixClassOverride(ctx, State.audio_mix_obj, sc_se, 0.0) end)
            end
            if is_valid(sc_voice) then
                pcall(function() gs:ClearSoundMixClassOverride(ctx, State.audio_mix_obj, sc_voice, 0.0) end)
            end
            pcall(function() gs:PopSoundMixModifier(ctx, State.audio_mix_obj) end)
        end
        State.audio_mix_pushed = false
        State.dsp_active = false
        return
    end

    -- Never apply raw chipmunk pitch-shift when KeepPitch is requested without the DSP active.
    local dsp_ready, dsp_max_pitch = false, 1.0
    if Config.RouteAudio then
        dsp_ready, dsp_max_pitch = get_dsp_status()
    end
    if Config.KeepPitch and not dsp_ready then
        State.dsp_active = false
        return
    end

    if not is_valid(State.audio_mix_obj) then
        local sm_cls = StaticFindObject("/Script/Engine.SoundMix")
        if is_valid(sm_cls) then
            local ok, mix = pcall(StaticConstructObject, sm_cls, ctx, FName("SpeedBoost_SoundMix"))
            if ok and is_valid(mix) then
                State.audio_mix_obj = mix
                State.audio_mix_pushed = false
            end
        end
    end

    -- Align SoundMix pitch and DSP down-shift to the live ClampPitch ceiling:
    -- flag "2" = FAudioDevice::ClampPitch lifted to 4.0x; flag "1" = fallback 2.0x UE5 default.
    local max_audio_pitch = dsp_ready and dsp_max_pitch or 2.0
    local audio_speed = math.min(speed, max_audio_pitch)

    local sc_se = StaticFindObject("/Game/Bacchus/Audio/SC_SE.SC_SE")
    local sc_voice = StaticFindObject("/Game/Bacchus/Audio/SC_Voice.SC_Voice")
    if is_valid(State.audio_mix_obj) then
        if is_valid(sc_se) then
            pcall(function()
                gs:SetSoundMixClassOverride(ctx, State.audio_mix_obj, sc_se, 1.0, audio_speed, 0.0, true)
            end)
        end
        if is_valid(sc_voice) then
            pcall(function()
                gs:SetSoundMixClassOverride(ctx, State.audio_mix_obj, sc_voice, 1.0, audio_speed, 0.0, true)
            end)
        end
        if not State.audio_mix_pushed then
            pcall(function() gs:PushSoundMixModifier(ctx, State.audio_mix_obj) end)
            State.audio_mix_pushed = true
        end
    end

    if dsp_ready then
        dsp_set_speed(audio_speed)
        State.dsp_active = true
    end
end

local function is_excluded_widget(widget)
    if not is_valid(widget) then return true end
    local cls_name = get_class_short_name(widget)
    if cls_name == "" then return false end
    for prefix in pairs(EXCLUDED_UI_WIDGETS) do
        if cls_name:find(prefix, 1, true) then
            return true
        end
    end
    return false
end

local function compute_target_speed()
    if not Config.Enabled then return 1.0, "disabled" end
    if State.setting_menu_open then return 1.0, "setting_open" end
    if State.game_menu_open then return 1.0, "game_menu_open" end
    if not State.in_main_game then return 1.0, "not_in_main_game" end
    if State.defeat_slowdown then return 1.0, "defeat_slowdown" end
    if State.coin_temp_1x then return 1.0, "coin_1x" end

    if FAST_STATES[State.current_state_name] then
        return Config.Multiplier, "state:" .. State.current_state_name
    end
    if State.card_anim_boost and os.clock() < State.card_anim_expire_clock then
        return Config.Multiplier, "card_use_anim"
    else
        State.card_anim_boost = false
    end
    return 1.0, "normal:" .. (State.current_state_name ~= "" and State.current_state_name or "idle")
end

local function apply_target_speed(force)
    local target, reason = compute_target_speed()
    local changed = force or math.abs(target - State.applied_speed) > 0.01
    if changed then
        State.applied_speed = target
        apply_world_time_dilation(target)
        apply_all_media_players(target)
        apply_audio_speed(target)
        local key = string.format("%.1f|%s", target, reason)
        if key ~= State.last_log_key then
            State.last_log_key = key
            log_msg(string.format("Speed -> %.1fx (%s) phase=%s", target, reason, tostring(State.current_phase)))
        end
    elseif target > 1.0 then
        -- Keep newly opened media players aligned with active boost speed.
        apply_all_media_players(target)
    end
end

local function is_drinker_status_busted(status)
    if not is_valid(status) then return false end
    local busted = false
    pcall(function() busted = status.bBusted == true end)
    if busted then return true end
    local cur, mx, sealed = 0, 0, false
    pcall(function()
        cur = tonumber(status.AlcoholCurrent) or 0
        mx = tonumber(status.AlcoholMax) or 0
        sealed = status.bFamDefeatSealedOnCheer == true
    end)
    if mx > 0 and cur >= mx and not sealed then
        return true
    end
    return false
end

local function is_either_drinker_busted(mgs)
    if not is_valid(mgs) then
        local ok, m = pcall(FindFirstOf, "BCS_MainGameSubsystem")
        if ok and is_valid(m) then mgs = m else return false end
    end
    local busted = false
    pcall(function()
        if is_valid(mgs.Player) and is_drinker_status_busted(mgs.Player.DrinkerStatus) then busted = true end
        if is_valid(mgs.Bartender) and is_drinker_status_busted(mgs.Bartender.DrinkerStatus) then busted = true end
    end)
    return busted
end

local function trigger_defeat_slowdown(reason, status)
    if not State.defeat_slowdown then
        local who = get_full_name(status)
        log_msg(string.format("Defeat slowdown triggered (%s) drinker=%s", reason, who))
    end
    State.defeat_slowdown = true
    State.card_anim_boost = false
    apply_target_speed(true)
end

local function check_incoming_alcohol_fatal(status, next_val, source)
    if not is_valid(status) then return end
    pcall(function()
        local cur = tonumber(status.AlcoholCurrent) or 0
        local mx = tonumber(status.AlcoholMax) or 0
        local sealed = status.bFamDefeatSealedOnCheer == true
        if mx > 0 and next_val >= mx and not sealed then
            trigger_defeat_slowdown(string.format("%s cur=%d->%d max=%d", source, cur, next_val, mx), status)
        end
    end)
end

local function on_state_name_seen(raw_name, source)
    if type(raw_name) ~= "string" or raw_name == "" then return end
    local clean = raw_name:gsub("_C$", "")
    if clean:find("GA_MainGameState_") then
        local short = clean:match("(GA_MainGameState_[%w_]+)") or clean
        if short ~= State.current_state_name then
            State.current_state_name = short
            if NORMAL_STATES[short] and short ~= "GA_MainGameState_SelectTrickCard" then
                State.card_anim_boost = false
            end
            if short == "GA_MainGameState_SelectTrickCard" or short == "GA_MainGameState_DrawCard" then
                if State.defeat_slowdown and not is_either_drinker_busted(nil) then
                    log_msg("Defeat slowdown cleared on new round state: " .. short)
                    State.defeat_slowdown = false
                end
            elseif short:find("Bust") then
                State.defeat_slowdown = true
            end
            if FAST_STATES[short] then
                State.card_anim_boost = false
            end
            log_msg(string.format("StateEnter [%s]: %s (phase=%s)", source, short, tostring(State.current_phase)))
            apply_target_speed(false)
        end
    end
end

-- ============================================================
-- Native WB_Setting UI Injection (Toggle + 1.5x..4.0x Slider)
-- ============================================================

local function make_linear_color(r, g, b, a)
    return { R = r, G = g, B = b, A = a }
end

local function make_slate_color(r, g, b, a)
    return {
        SpecifiedColor = make_linear_color(r, g, b, a),
        ColorUseRule = 0,
    }
end

local function get_menu_key(menu)
    local ok, addr = pcall(function() return menu:GetAddress() end)
    if ok and addr then return tostring(addr) end
    return get_full_name(menu)
end

local function detect_ui_lang(sample_label)
    if type(sample_label) ~= "string" or sample_label == "" then return "zh" end
    -- Katakana/Hiragana UTF-8 lead bytes (E3 81..83) -> Japanese
    if sample_label:find("\227[\129-\131]") then return "ja" end
    -- ASCII Latin letters (e.g. "Master Volume") -> English
    if sample_label:find("[A-Za-z]") then return "en" end
    return "zh"
end

local function get_ui_labels(lang)
    if lang == "en" then
        return {
            toggle_label = "Animation Speed",
            state_on = "ON",
            state_off = "OFF",
            slider_label = "Speed Rate",
        }
    elseif lang == "ja" then
        return {
            toggle_label = "アニメーション倍速",
            state_on = "オン",
            state_off = "オフ",
            slider_label = "倍速倍率",
        }
    end
    return {
        toggle_label = "动画加速",
        state_on = "开启",
        state_off = "关闭",
        slider_label = "加速倍速",
    }
end

local function find_widget_by_name(root, target_name, depth)
    if not is_valid(root) or (depth or 0) > 10 then return nil end
    local ok_n, nm = pcall(function() return root:GetFName():ToString() end)
    if ok_n and nm == target_name then return root end
    local cnt = 0
    pcall(function() cnt = root:GetChildrenCount() end)
    for idx = 0, cnt - 1 do
        local ch = nil
        pcall(function() ch = root:GetChildAt(idx) end)
        local found = find_widget_by_name(ch, target_name, (depth or 0) + 1)
        if found then return found end
    end
    return nil
end

local function find_active_setting_menu()
    local ok, list = pcall(FindAllOf, "BCS_SettingMenuWidget")
    if not ok or not list or #list == 0 then return nil end
    -- Prefer the visible active widget (last constructed if multiple exist)
    for i = #list, 1, -1 do
        local sm = list[i]
        if is_valid(sm) then
            local vis = false
            pcall(function() vis = sm:GetIsVisible() == true end)
            if vis then return sm end
        end
    end
    for i = #list, 1, -1 do
        if is_valid(list[i]) then return list[i] end
    end
    return nil
end

local function speed_to_norm(speed)
    local s = snap_speed(speed)
    return (s - MIN_SPEED) / (MAX_SPEED - MIN_SPEED)
end

local function norm_to_speed(norm)
    local n = tonumber(norm) or 0.0
    if n ~= n then n = 0.0 end
    if n < 0.0 then n = 0.0 end
    if n > 1.0 then n = 1.0 end
    return snap_speed(MIN_SPEED + n * (MAX_SPEED - MIN_SPEED))
end

local refresh_injected_ui

local function format_coin_speed()
    if State.coin_temp_1x then return "1x" end
    local v = snap_speed(Config.Multiplier)
    if math.abs(v - math.floor(v)) < 0.01 then
        return string.format("%dx", math.floor(v))
    end
    return string.format("%.1fx", v)
end

local function refresh_coin_hud()
    local hud = State.coin_hud
    if not hud or not is_valid(hud.root) then return end
    local show = Config.Enabled and State.in_main_game and (not State.setting_menu_open) and (not State.game_menu_open)
    if hud.force_show then show = true end

    if hud.last_vis ~= show then
        hud.last_vis = show
        -- CRITICAL: 4=SelfHitTestInvisible (NOT 0=Visible!) so the full-screen overlay lets mouse hover/clicks pass through to the game.
        pcall(function() hud.root:SetVisibility(show and 4 or 1) end)
        if not show then
            hud.was_pressed = false
            hud.was_hovered = false
            hud.last_style = ""
            if is_valid(hud.size_box) then
                pcall(function() hud.size_box:SetRenderScale({ X = 1.0, Y = 1.0 }) end)
            end
        end
    end
    if not show then return end

    local label = format_coin_speed()
    if hud.last_text ~= label and is_valid(hud.txt) then
        hud.last_text = label
        pcall(function() hud.txt:SetText(FText(label)) end)
        local base_s = hud.base_font_scale or 0.55
        local len_s = (#label >= 4) and 0.78 or ((#label == 3) and 0.90 or 1.0)
        pcall(function() hud.txt:SetRenderScale({ X = base_s * len_s, Y = base_s * len_s }) end)
    end

    local is_1x = State.coin_temp_1x
    local hovered = hud.was_hovered == true
    local style_key = (hovered and "H" or (is_1x and "1" or "A"))
    if hud.last_style ~= style_key then
        hud.last_style = style_key
        local rim = hovered and { 0.95, 0.10, 0.35, 1.0 }
            or (is_1x and { 0.58, 0.58, 0.62, 0.85 } or { 0.00, 0.90, 0.45, 1.0 })
        local emb = is_1x and { 0.25, 0.23, 0.25, 0.72 } or { 0.42, 0.34, 0.36, 0.88 }
        local tcol = is_1x and { 0.76, 0.76, 0.80, 0.95 } or { 0.99, 0.97, 0.92, 1.0 }
        local inner_rim = hovered and { 0.95, 0.35, 0.52, 0.85 }
            or (is_1x and { 0.48, 0.48, 0.52, 0.55 } or { 0.82, 0.68, 0.38, 0.80 })
        pcall(function()
            hud.outer_ring.Brush.OutlineSettings.Color = make_slate_color(rim[1], rim[2], rim[3], rim[4])
        end)
        pcall(function()
            hud.inner_ring.Brush.OutlineSettings.Color = make_slate_color(inner_rim[1], inner_rim[2], inner_rim[3], inner_rim[4])
        end)
        if is_valid(hud.emblem) then
            pcall(function() hud.emblem:SetColorAndOpacity(make_linear_color(emb[1], emb[2], emb[3], emb[4])) end)
        end
        if is_valid(hud.txt) then
            pcall(function() hud.txt:SetColorAndOpacity(make_slate_color(tcol[1], tcol[2], tcol[3], tcol[4])) end)
        end
    end
end

local function find_coin_font()
    -- Never cache FSlateFontInfo struct views across ticks/worlds: UE4SS wraps UStructs as
    -- raw pointers into the owning UWidget, which dangle once WB_Setting is destroyed/GC'd.
    local fallback_f, fallback_sz = nil, 24.0
    local ok, list = pcall(FindAllOf, "TextBlock")
    if ok and list then
        for _, tb in ipairs(list) do
            if is_valid(tb) then
                local nm = ""; pcall(function() nm = tb:GetFullName() end)
                if nm ~= "" and not nm:find("Default__") and not nm:find("SB_Coin") and not nm:find("TRASH") then
                    local f, sz = nil, 0
                    pcall(function()
                        f = tb.Font
                        if f and type(f.Size) == "number" then sz = f.Size end
                    end)
                    if f and sz >= 14 and sz <= 36 then
                        return f, math.min(1.0, 23.0 / sz), true
                    elseif f and sz > 6 and not fallback_f then
                        fallback_f, fallback_sz = f, sz
                    end
                end
            end
        end
    end
    if fallback_f then
        return fallback_f, math.min(1.0, 23.0 / fallback_sz), false
    end
    return nil, 0.70, false
end

local function ensure_coin_hud(force_show)
    if State.coin_hud and is_valid(State.coin_hud.root) then
        if force_show ~= nil then State.coin_hud.force_show = force_show end
        refresh_coin_hud()
        return
    end

    local ok_gi, gi = pcall(FindFirstOf, "GameInstance")
    local pc_ok, pc = pcall(FindFirstOf, "BCS_PlayerController")
    local outer = (ok_gi and is_valid(gi)) and gi or ((pc_ok and is_valid(pc)) and pc or nil)
    if not outer then return end

    local uw_cls = StaticFindObject("/Script/UMG.UserWidget")
    local wt_cls = StaticFindObject("/Script/UMG.WidgetTree")
    local cp_cls = StaticFindObject("/Script/UMG.CanvasPanel")
    local sb_cls = StaticFindObject("/Script/UMG.SizeBox")
    local ov_cls = StaticFindObject("/Script/UMG.Overlay")
    local im_cls = StaticFindObject("/Script/UMG.Image")
    local bt_cls = StaticFindObject("/Script/UMG.Button")
    local tb_cls = StaticFindObject("/Script/UMG.TextBlock")
    if not (is_valid(uw_cls) and is_valid(wt_cls) and is_valid(cp_cls) and is_valid(sb_cls) and is_valid(ov_cls) and is_valid(im_cls) and is_valid(bt_cls) and is_valid(tb_cls)) then
        return
    end

    local ok_u, uw = pcall(StaticConstructObject, uw_cls, outer, FName("SB_CoinHud"))
    local ok_wt, wt = pcall(StaticConstructObject, wt_cls, uw, FName("WidgetTree"))
    if not (ok_u and is_valid(uw) and ok_wt and is_valid(wt)) then return end
    pcall(function() uw.WidgetTree = wt end)

    local cp = StaticConstructObject(cp_cls, wt, FName("SB_CoinCanvas"))
    local size_box = StaticConstructObject(sb_cls, wt, FName("SB_CoinBox"))
    local ov = StaticConstructObject(ov_cls, wt, FName("SB_CoinOv"))
    local outer_ring = StaticConstructObject(im_cls, wt, FName("SB_CoinOuter"))
    local emblem = StaticConstructObject(im_cls, wt, FName("SB_CoinEmblem"))
    local inner_ring = StaticConstructObject(im_cls, wt, FName("SB_CoinInner"))
    local txt = StaticConstructObject(tb_cls, wt, FName("SB_CoinTxt"))
    local btn = StaticConstructObject(bt_cls, wt, FName("SB_CoinBtn"))
    if not (cp and size_box and ov and outer_ring and emblem and inner_ring and txt and btn) then return end

    pcall(function() wt.RootWidget = cp end)
    pcall(function() uw.bIsFocusable = false end)
    pcall(function() cp:SetVisibility(4) end) -- SelfHitTestInvisible
    pcall(function() size_box:SetVisibility(4) end) -- SelfHitTestInvisible
    pcall(function() ov:SetVisibility(4) end) -- SelfHitTestInvisible
    pcall(function()
        size_box:SetWidthOverride(76.0)
        size_box:SetHeightOverride(76.0)
        size_box:SetRenderTransformPivot({ X = 0.5, Y = 0.5 })
    end)

    -- Outer crisp circular coin ring (emerald-teal boosted, crimson hover, silver-gray 1x)
    pcall(function()
        outer_ring:SetVisibility(3) -- HitTestInvisible
        outer_ring.Brush.DrawAs = 4
        outer_ring.Brush.TintColor = make_slate_color(0.05, 0.04, 0.05, 0.94)
        outer_ring.Brush.OutlineSettings.Width = 2.6
        outer_ring.Brush.OutlineSettings.RoundingType = 0
        outer_ring.Brush.OutlineSettings.CornerRadii = { X = 38.0, Y = 38.0, Z = 38.0, W = 38.0 }
        outer_ring.Brush.OutlineSettings.Color = make_slate_color(0.00, 0.90, 0.45, 1.0)
    end)
    local s1 = ov:AddChildToOverlay(outer_ring)
    if is_valid(s1) then s1:SetHorizontalAlignment(0); s1:SetVerticalAlignment(0) end

    -- Subtle native devil-coin artwork peeking behind text for authentic game aesthetic
    local coin_tex = nil
    pcall(function()
        local r = LoadAsset("/Game/Bacchus/Art/UI/Daialogue/Bacchus_GUI_06_HandUI_OK-Cancel-01_normal_psd/Bacchus_GUI_06_HandUI_OK-Cancel-01_normal_Hand_money_coin.Bacchus_GUI_06_HandUI_OK-Cancel-01_normal_Hand_money_coin")
        if is_valid(r) then coin_tex = r end
    end)
    if coin_tex then
        pcall(function()
            emblem:SetVisibility(3) -- HitTestInvisible
            emblem:SetBrushFromTexture(coin_tex, false)
            emblem:SetColorAndOpacity(make_linear_color(0.42, 0.34, 0.36, 0.88))
        end)
        local se = ov:AddChildToOverlay(emblem)
        if is_valid(se) then
            se:SetHorizontalAlignment(0); se:SetVerticalAlignment(0)
            se:SetPadding({ Left = 4.0, Top = 4.0, Right = 4.0, Bottom = 4.0 })
        end
    end

    -- Inner antique-gold coin ring
    pcall(function()
        inner_ring:SetVisibility(3) -- HitTestInvisible
        inner_ring.Brush.DrawAs = 4
        inner_ring.Brush.TintColor = make_slate_color(0.03, 0.02, 0.03, 0.45)
        inner_ring.Brush.OutlineSettings.Width = 1.2
        inner_ring.Brush.OutlineSettings.RoundingType = 0
        inner_ring.Brush.OutlineSettings.CornerRadii = { X = 32.0, Y = 32.0, Z = 32.0, W = 32.0 }
        inner_ring.Brush.OutlineSettings.Color = make_slate_color(0.82, 0.68, 0.38, 0.80)
    end)
    local s2 = ov:AddChildToOverlay(inner_ring)
    if is_valid(s2) then
        s2:SetHorizontalAlignment(0); s2:SetVerticalAlignment(0)
        s2:SetPadding({ Left = 6.0, Top = 6.0, Right = 6.0, Bottom = 6.0 })
    end

    -- Centered crisp multiplier text with dark shadow (value-copied synchronously from a live TextBlock)
    local font, base_scale, is_pref_font = find_coin_font()
    pcall(function() txt:SetVisibility(3) end) -- HitTestInvisible
    pcall(function() if font then txt:SetFont(font) end end)
    pcall(function() txt:SetRenderTransformPivot({ X = 0.5, Y = 0.5 }) end)
    pcall(function() txt:SetRenderTranslation({ X = 0.0, Y = -4.5 }) end)
    pcall(function() txt:SetJustification(1) end)
    pcall(function() txt:SetShadowOffset({ X = 1.0, Y = 1.0 }) end)
    pcall(function() txt:SetShadowColorAndOpacity(make_linear_color(0.0, 0.0, 0.0, 0.95)) end)
    pcall(function() txt:SetColorAndOpacity(make_slate_color(0.99, 0.97, 0.92, 1.0)) end)
    local s3 = ov:AddChildToOverlay(txt)
    if is_valid(s3) then s3:SetHorizontalAlignment(2); s3:SetVerticalAlignment(2) end

    -- Invisible full-circle click target (the ONLY hit-testable element in SB_CoinHud)
    pcall(function()
        btn:SetVisibility(0) -- Visible
        btn.IsFocusable = false
        btn:SetBackgroundColor(make_linear_color(0.0, 0.0, 0.0, 0.0))
        btn.WidgetStyle.Normal.DrawAs = 0
        btn.WidgetStyle.Hovered.DrawAs = 0
        btn.WidgetStyle.Pressed.DrawAs = 0
        btn.WidgetStyle.Disabled.DrawAs = 0
    end)
    local s4 = ov:AddChildToOverlay(btn)
    if is_valid(s4) then s4:SetHorizontalAlignment(0); s4:SetVerticalAlignment(0) end

    size_box:SetContent(ov)
    local cs = cp:AddChildToCanvas(size_box)
    if is_valid(cs) then
        pcall(function()
            cs:SetAnchors({ Minimum = { X = 1.0, Y = 0.0 }, Maximum = { X = 1.0, Y = 0.0 } })
            cs:SetAlignment({ X = 1.0, Y = 0.0 })
            cs:SetOffsets({ Left = -28.0, Top = 22.0, Right = 76.0, Bottom = 76.0 })
            cs:SetAutoSize(true)
        end)
    end

    -- Add to viewport AFTER WidgetTree is fully populated so UE5 builds the Slate tree cleanly.
    pcall(function() uw:AddToViewport(15) end)
    pcall(function() uw:SetVisibility(4) end) -- SelfHitTestInvisible before first refresh

    State.coin_hud = {
        root = uw,
        canvas = cp,
        size_box = size_box,
        overlay = ov,
        outer_ring = outer_ring,
        inner_ring = inner_ring,
        emblem = coin_tex and emblem or nil,
        txt = txt,
        btn = btn,
        base_font_scale = base_scale,
        used_native_font = (is_pref_font == true),
        was_pressed = false,
        was_hovered = false,
        last_text = "",
        last_vis = nil,
        last_style = "",
        force_show = force_show == true,
    }
    refresh_coin_hud()
    log_msg("Quick-speed coin HUD created in top-right (76x76, Z=15)")
end

local function cycle_coin_speed()
    if State.coin_temp_1x then
        State.coin_temp_1x = false
        Config.Multiplier = 1.5
        save_config()
    elseif Config.Multiplier >= MAX_SPEED - 0.01 then
        State.coin_temp_1x = true
    else
        Config.Multiplier = snap_speed(Config.Multiplier + STEP_SPEED)
        save_config()
    end
    if State.ui_refs then
        State.ui_refs.last_slider_norm = speed_to_norm(Config.Multiplier)
    end
    refresh_injected_ui()
    refresh_coin_hud()
    apply_target_speed(true)
    log_msg("Coin HUD cycle -> " .. format_coin_speed())
end

local function poll_coin_hud()
    local hud = State.coin_hud
    if not hud or not is_valid(hud.root) then return end
    if not hud.last_vis then return end
    pcall(function()
        if is_valid(hud.btn) then
            local hovered = hud.btn:IsHovered() == true
            if hovered ~= hud.was_hovered then
                hud.was_hovered = hovered
                refresh_coin_hud()
            end
            local pressed = hud.btn:IsPressed() == true
            if pressed and not hud.was_pressed then
                hud.was_pressed = true
                if is_valid(hud.size_box) then
                    hud.size_box:SetRenderScale({ X = 0.92, Y = 0.92 })
                end
            elseif (not pressed) and hud.was_pressed then
                hud.was_pressed = false
                if is_valid(hud.size_box) then
                    hud.size_box:SetRenderScale({ X = 1.0, Y = 1.0 })
                end
                if hovered then
                    cycle_coin_speed()
                end
            end
        end
    end)
end

refresh_injected_ui = function()
    local refs = State.ui_refs
    if not refs then return end
    if not is_valid(refs.container) then
        State.ui_refs = nil
        return
    end

    local labels = get_ui_labels(refs.lang)
    pcall(function()
        if is_valid(refs.toggle_text) then
            refs.toggle_text:SetText(FText(Config.Enabled and labels.state_on or labels.state_off))
            refs.toggle_text:SetColorAndOpacity(Config.Enabled
                and make_slate_color(0.00, 0.90, 0.45, 1.0)
                or make_slate_color(0.76, 0.76, 0.80, 1.0))
        end
        if is_valid(refs.toggle_accent) then
            refs.toggle_accent:SetBrushColor(Config.Enabled
                and make_linear_color(0.00, 0.90, 0.45, 1.0)
                or make_linear_color(0.42, 0.42, 0.46, 0.55))
        end
        if is_valid(refs.slider_outer) then
            refs.slider_outer:SetRenderOpacity(Config.Enabled and 1.0 or 0.35)
        end
        if is_valid(refs.btn_minus) then
            refs.btn_minus:SetIsEnabled(Config.Enabled)
        end
        if is_valid(refs.btn_plus) then
            refs.btn_plus:SetIsEnabled(Config.Enabled)
        end
        if is_valid(refs.slider) then
            local hnd_col = Config.Enabled
                and make_linear_color(0.00, 0.90, 0.45, 1.0)
                or make_linear_color(0.48, 0.48, 0.52, 0.85)
            local bar_col = Config.Enabled
                and make_linear_color(0.45, 0.45, 0.45, 1.0)
                or make_linear_color(0.32, 0.32, 0.36, 0.65)
            pcall(function() refs.slider.SliderHandleColor = hnd_col end)
            pcall(function() refs.slider.SliderBarColor = bar_col end)
            refs.slider:SetIsEnabled(Config.Enabled)
            refs.slider:SetLocked(not Config.Enabled)
            refs.slider:SetSliderBarColor(bar_col)
            refs.slider:SetSliderHandleColor(hnd_col)
            local want_norm = State.coin_temp_1x and 0.0 or speed_to_norm(Config.Multiplier)
            refs.last_slider_norm = want_norm
            local cur = refs.slider:GetValue()
            if math.abs(cur - want_norm) > 0.01 then
                refs.slider:SetValue(want_norm)
            end
        end
        if is_valid(refs.value_text) then
            local show_spd = State.coin_temp_1x and "1.0x" or string.format("%.1fx", Config.Multiplier)
            refs.value_text:SetText(FText(show_spd))
        end
    end)
    refresh_coin_hud()
end

local function find_reference_font_from_menu(menu)
    local font = nil
    if is_valid(menu) then
        pcall(function()
            if is_valid(menu.DescriptionText) then
                font = menu.DescriptionText.Font
            end
        end)
    end
    return font
end

local function create_widget(cls_path, outer, name)
    local cls = StaticFindObject(cls_path)
    if not is_valid(cls) then
        log_msg("UI class missing: " .. cls_path)
        return nil
    end
    local ok, w = pcall(StaticConstructObject, cls, outer, FName(name))
    if ok and is_valid(w) then return w end
    log_msg("StaticConstructObject failed for " .. cls_path .. ": " .. tostring(w))
    return nil
end

local function configure_text_block(tb, text_str, ref_font, color)
    if not is_valid(tb) then return end
    pcall(function()
        if ref_font then
            -- Always pass native FSlateFontInfo untouched to prevent UE4SS struct unpacking AVs.
            tb:SetFont(ref_font)
        end
    end)
    pcall(function()
        tb:SetText(FText(text_str))
    end)
    pcall(function()
        if color then
            tb:SetColorAndOpacity(make_slate_color(color[1], color[2], color[3], color[4]))
        else
            tb:SetColorAndOpacity(make_slate_color(0.95, 0.94, 0.92, 1.0))
        end
    end)
end

local function make_native_styled_row(outer, sfx, tag, row_w, row_h, nav_brush, pad_lr)
    local sb = create_widget("/Script/UMG.SizeBox", outer, "SB_RowSize_" .. tag .. sfx)
    local ov = create_widget("/Script/UMG.Overlay", outer, "SB_RowOv_" .. tag .. sfx)
    local row = create_widget("/Script/UMG.HorizontalBox", outer, "SB_Row_" .. tag .. sfx)
    if not (sb and ov and row) then return nil, nil end
    pcall(function()
        sb:SetWidthOverride(row_w)
        sb:SetHeightOverride(row_h)
        if nav_brush then
            local bg_img = create_widget("/Script/UMG.Image", outer, "SB_RowBG_" .. tag .. sfx)
            if is_valid(bg_img) then
                bg_img:SetBrush(nav_brush)
                -- DrawAs=4 (RoundedBox) ensures UE5 renders the native OutlineSettings (1px gray rounded border)
                -- alongside zabuton_Normal texture instead of ignoring outline under DrawAs=3 (Image).
                pcall(function() bg_img.Brush.DrawAs = 4 end)
                pcall(function()
                    bg_img.Brush.OutlineSettings.Width = 1.0
                    bg_img.Brush.OutlineSettings.RoundingType = 0
                    bg_img.Brush.OutlineSettings.CornerRadii = { X = 3.0, Y = 3.0, Z = 3.0, W = 3.0 }
                    bg_img.Brush.OutlineSettings.Color = make_slate_color(0.35, 0.35, 0.35, 1.0)
                end)
                bg_img:SetColorAndOpacity(make_linear_color(1.0, 1.0, 1.0, 1.0))
                local bs = ov:AddChildToOverlay(bg_img)
                if is_valid(bs) then
                    bs:SetHorizontalAlignment(0) -- Fill
                    bs:SetVerticalAlignment(0)   -- Fill
                end
            end
        else
            local bd = create_widget("/Script/UMG.Border", outer, "SB_RowBD_" .. tag .. sfx)
            if is_valid(bd) then
                bd:SetBrushColor(make_linear_color(0.02, 0.02, 0.03, 0.94))
                local bs = ov:AddChildToOverlay(bd)
                if is_valid(bs) then
                    bs:SetHorizontalAlignment(0)
                    bs:SetVerticalAlignment(0)
                end
            end
        end
        local rs = ov:AddChildToOverlay(row)
        if is_valid(rs) then
            rs:SetHorizontalAlignment(0) -- Fill
            rs:SetVerticalAlignment(0)   -- Fill
            rs:SetPadding({ Left = pad_lr, Top = 0.0, Right = pad_lr, Bottom = 0.0 })
        end
        sb:SetContent(ov)
    end)
    return sb, row
end

local function extract_native_volume_style(vol_row)
    local info = {
        row_w = 620.0,
        row_h = 58.0,
        nav_brush = nil,
        label_text = "",
        label_font = nil,
        value_font = nil,
        arrow_font = nil,
        left_arrow_txt = "◀",
        right_arrow_txt = "▶",
        slider_style = nil,
        slider_bar_color = nil,
        slider_handle_color = nil,
        left_btn_style = nil,
        right_btn_style = nil,
    }
    if not is_valid(vol_row) then return info end
    pcall(function()
        local vr = vol_row.WidgetTree and vol_row.WidgetTree.RootWidget or nil
        if not is_valid(vr) then return end
        pcall(function()
            if vr.WidthOverride and vr.WidthOverride > 100 then info.row_w = vr.WidthOverride end
            if vr.HeightOverride and vr.HeightOverride > 20 then info.row_h = vr.HeightOverride end
        end)
        local nav = find_widget_by_name(vr, "NavButton")
        if is_valid(nav) then
            pcall(function() info.nav_brush = nav.WidgetStyle.Normal end)
        end
        local lbl = find_widget_by_name(vr, "Label")
        if is_valid(lbl) then
            pcall(function() info.label_font = lbl.Font end)
            pcall(function()
                local s = lbl:GetText():ToString()
                if type(s) == "string" then info.label_text = s end
            end)
        end
        local nt = find_widget_by_name(vr, "NavText")
        if is_valid(nt) then
            pcall(function() info.value_font = nt.Font end)
        end
        local sl = find_widget_by_name(vr, "Slider")
        if is_valid(sl) then
            pcall(function() info.slider_style = sl.WidgetStyle end)
            pcall(function() info.slider_bar_color = sl.SliderBarColor end)
            pcall(function() info.slider_handle_color = sl.SliderHandleColor end)
        end
        local lbtn = find_widget_by_name(vr, "LeftArrowButton")
        if is_valid(lbtn) then
            pcall(function() info.left_btn_style = lbtn.WidgetStyle end)
        end
        local rbtn = find_widget_by_name(vr, "RightArrowButton")
        if is_valid(rbtn) then
            pcall(function() info.right_btn_style = rbtn.WidgetStyle end)
        end
        local lt = find_widget_by_name(vr, "LeftArrowText")
        if is_valid(lt) then
            pcall(function() info.arrow_font = lt.Font end)
            pcall(function()
                local s = lt:GetText():ToString()
                if s and #s > 0 then info.left_arrow_txt = s end
            end)
        end
        local rt = find_widget_by_name(vr, "RightArrowText")
        if is_valid(rt) then
            pcall(function()
                local s = rt:GetText():ToString()
                if s and #s > 0 then info.right_arrow_txt = s end
            end)
        end
    end)
    return info
end

local function inject_into_setting_menu(menu)
    if not is_valid(menu) then return end

    local key = get_menu_key(menu)
    local existing = State.ui_injected_menus[key]
    if existing and is_valid(existing.container) then
        State.ui_refs = existing
        refresh_injected_ui()
        return
    end

    local wt = nil
    local root = nil
    pcall(function()
        wt = menu.WidgetTree
        if is_valid(wt) then root = wt.RootWidget end
    end)
    if not is_valid(root) then
        log_msg("WB_Setting injection skipped: RootWidget invalid")
        return
    end

    local col_sound_left = find_widget_by_name(root, "ColSoundLeft")
    if not is_valid(col_sound_left) then
        log_msg("WB_Setting injection skipped: ColSoundLeft not found")
        return
    end

    local cur_cnt = 0
    pcall(function() cur_cnt = col_sound_left:GetChildrenCount() end)
    if cur_cnt >= 3 then
        return
    end

    -- Exact native spacing & styles from Row_VolumeMaster / Row_VolumeBGM (zero hand-built structs!)
    local ref_vol_row = find_widget_by_name(root, "Row_VolumeMaster")
    local style_info = extract_native_volume_style(ref_vol_row)
    local pad_top, pad_bottom = 8.0, 30.0
    pcall(function()
        if is_valid(ref_vol_row) and is_valid(ref_vol_row.Slot) then
            local p = ref_vol_row.Slot.Padding
            if p then
                pad_top = p.Top or 8.0
                pad_bottom = p.Bottom or 30.0
            end
        end
    end)

    local outer = is_valid(wt) and wt or root
    local fallback_font = find_reference_font_from_menu(menu)
    local lbl_font = style_info.label_font or fallback_font
    local val_font = style_info.value_font or fallback_font
    local arr_font = style_info.arrow_font or fallback_font
    -- Synchronously value-copy the native setting font into an existing coin HUD without caching the raw FSlateFontInfo pointer.
    if val_font and State.coin_hud and (not State.coin_hud.used_native_font) and is_valid(State.coin_hud.txt) then
        local sz = 24.0
        pcall(function() if type(val_font.Size) == "number" and val_font.Size > 6 then sz = val_font.Size end end)
        pcall(function() State.coin_hud.txt:SetFont(val_font) end)
        State.coin_hud.base_font_scale = math.min(1.0, 23.0 / sz)
        State.coin_hud.used_native_font = true
        State.coin_hud.last_text = ""
    end
    local ui_lang = detect_ui_lang(style_info.label_text)
    local labels = get_ui_labels(ui_lang)

    log_msg(string.format("Injecting exact native rows into ColSoundLeft key=%s size=%.0fx%.0f nav=%s sl=%s lbtn=%s",
        key, style_info.row_w, style_info.row_h,
        tostring(style_info.nav_brush ~= nil),
        tostring(style_info.slider_style ~= nil),
        tostring(style_info.left_btn_style ~= nil)))

    State.ui_seq = State.ui_seq + 1
    local sfx = "_" .. tostring(State.ui_seq)

    local container = create_widget("/Script/UMG.VerticalBox", outer, "SB_Container" .. sfx)
    local toggle_outer, toggle_row = make_native_styled_row(outer, sfx, "Toggle", style_info.row_w, style_info.row_h, style_info.nav_brush, 18.0)
    local toggle_label = create_widget("/Script/UMG.TextBlock", outer, "SB_ToggleLabel" .. sfx)
    local toggle_btn = create_widget("/Script/UMG.Button", outer, "SB_ToggleBtn" .. sfx)
    local toggle_text = create_widget("/Script/UMG.TextBlock", outer, "SB_ToggleText" .. sfx)
    local toggle_accent = create_widget("/Script/UMG.Border", outer, "SB_ToggleAccent" .. sfx)
    local toggle_inner_hbox = create_widget("/Script/UMG.HorizontalBox", outer, "SB_ToggleInHBox" .. sfx)

    local slider_outer, slider_row = make_native_styled_row(outer, sfx, "Slider", style_info.row_w, style_info.row_h, style_info.nav_brush, 18.0)
    local slider_label = create_widget("/Script/UMG.TextBlock", outer, "SB_SliderLabel" .. sfx)
    local value_text = create_widget("/Script/UMG.TextBlock", outer, "SB_ValueText" .. sfx)
    local btn_minus = create_widget("/Script/UMG.Button", outer, "SB_BtnMinus" .. sfx)
    local btn_plus = create_widget("/Script/UMG.Button", outer, "SB_BtnPlus" .. sfx)
    local slider = create_widget("/Script/UMG.Slider", outer, "SB_Slider" .. sfx)

    if not (container and toggle_outer and toggle_row and toggle_label and toggle_btn and toggle_text and toggle_accent and toggle_inner_hbox and slider_outer and slider_row and slider_label and value_text and btn_minus and slider and btn_plus) then
        log_msg("WB_Setting injection aborted: widget creation failed")
        return
    end

    configure_text_block(toggle_label, labels.toggle_label, lbl_font, { 0.96, 0.95, 0.93, 1.0 })
    configure_text_block(toggle_text, Config.Enabled and labels.state_on or labels.state_off, val_font,
        Config.Enabled and { 0.00, 0.90, 0.45, 1.0 } or { 0.76, 0.76, 0.80, 1.0 })
    configure_text_block(slider_label, labels.slider_label, lbl_font, { 0.96, 0.95, 0.93, 1.0 })
    configure_text_block(value_text, string.format("%.1fx", Config.Multiplier), val_font, { 0.98, 0.98, 0.98, 1.0 })
    pcall(function() value_text:SetJustification(1) end) -- Center/match native NavText

    -- Use native 0.0..1.0 normalized range (6 discrete steps: 0.0->1.5x, 0.2->2.0x, ..., 1.0->4.0x).
    -- Mutate WidgetStyle leaf properties individually (never call SetWidgetStyle with UE4SS struct table).
    pcall(function() slider.WidgetStyle.BarThickness = 8.0 end)
    pcall(function()
        slider.WidgetStyle.NormalThumbImage.DrawAs = 4
        slider.WidgetStyle.NormalThumbImage.ImageSize = { X = 18.0, Y = 26.0 }
        slider.WidgetStyle.NormalThumbImage.OutlineSettings.RoundingType = 0
        slider.WidgetStyle.NormalThumbImage.OutlineSettings.CornerRadii = { X = 2.0, Y = 2.0, Z = 2.0, W = 2.0 }
        slider.WidgetStyle.NormalThumbImage.TintColor = make_slate_color(1.0, 1.0, 1.0, 1.0)
    end)
    pcall(function()
        slider.WidgetStyle.HoveredThumbImage.DrawAs = 4
        slider.WidgetStyle.HoveredThumbImage.ImageSize = { X = 18.0, Y = 26.0 }
        slider.WidgetStyle.HoveredThumbImage.OutlineSettings.RoundingType = 0
        slider.WidgetStyle.HoveredThumbImage.OutlineSettings.CornerRadii = { X = 2.0, Y = 2.0, Z = 2.0, W = 2.0 }
        slider.WidgetStyle.HoveredThumbImage.TintColor = make_slate_color(1.0, 1.0, 1.0, 1.0)
    end)
    pcall(function()
        slider.WidgetStyle.DisabledThumbImage.DrawAs = 4
        slider.WidgetStyle.DisabledThumbImage.ImageSize = { X = 18.0, Y = 26.0 }
        slider.WidgetStyle.DisabledThumbImage.OutlineSettings.RoundingType = 0
        slider.WidgetStyle.DisabledThumbImage.OutlineSettings.CornerRadii = { X = 2.0, Y = 2.0, Z = 2.0, W = 2.0 }
    end)
    pcall(function()
        slider.WidgetStyle.NormalBarImage.TintColor = make_slate_color(1.0, 1.0, 1.0, 1.0)
        slider.WidgetStyle.HoveredBarImage.TintColor = make_slate_color(1.0, 1.0, 1.0, 1.0)
    end)
    pcall(function()
        local hnd = Config.Enabled and make_linear_color(0.00, 0.90, 0.45, 1.0) or make_linear_color(0.48, 0.48, 0.52, 0.85)
        local bar = Config.Enabled and make_linear_color(0.45, 0.45, 0.45, 1.0) or make_linear_color(0.32, 0.32, 0.36, 0.65)
        slider:SetSliderBarColor(bar)
        slider:SetSliderHandleColor(hnd)
    end)
    pcall(function() slider:SetRenderScale({ X = 1.0, Y = 1.0 }) end)
    pcall(function() slider:SetMinValue(0.0) end)
    pcall(function() slider:SetMaxValue(1.0) end)
    pcall(function() slider:SetStepSize(0.2) end)
    pcall(function() slider.MouseUsesStep = true end)
    pcall(function() slider:SetValue(speed_to_norm(Config.Multiplier)) end)

    -- Exact native borderless triangle buttons (◀ / ▶)
    local function setup_arrow_btn(btn, src_style, txt_char, tag)
        if src_style then
            pcall(function() btn:SetStyle(src_style) end)
        else
            pcall(function() btn:SetBackgroundColor(make_linear_color(0.0, 0.0, 0.0, 0.0)) end)
        end
        local t = create_widget("/Script/UMG.TextBlock", outer, "SB_Txt_" .. tag .. sfx)
        if is_valid(t) then
            configure_text_block(t, txt_char, arr_font, { 0.96, 0.95, 0.93, 1.0 })
            pcall(function() btn:AddChild(t) end)
        end
    end
    setup_arrow_btn(btn_minus, style_info.left_btn_style, style_info.left_arrow_txt, "Minus")
    setup_arrow_btn(btn_plus, style_info.right_btn_style, style_info.right_arrow_txt, "Plus")

    -- Clean borderless native-feeling toggle button (no boxy bright rectangle!)
    pcall(function()
        if style_info.left_btn_style then
            toggle_btn:SetStyle(style_info.left_btn_style)
        else
            toggle_btn:SetBackgroundColor(make_linear_color(0.0, 0.0, 0.0, 0.0))
        end
        local dot_box = create_widget("/Script/UMG.SizeBox", outer, "SB_DotBox" .. sfx)
        if is_valid(dot_box) then
            dot_box:SetWidthOverride(10.0)
            dot_box:SetHeightOverride(18.0)
            toggle_accent:SetBrushColor(Config.Enabled
                and make_linear_color(0.00, 0.90, 0.45, 1.0)
                or make_linear_color(0.42, 0.42, 0.46, 0.55))
            dot_box:SetContent(toggle_accent)
            local ds = toggle_inner_hbox:AddChildToHorizontalBox(dot_box)
            if is_valid(ds) then
                ds:SetVerticalAlignment(2)
                ds:SetPadding({ Left = 0.0, Top = 0.0, Right = 12.0, Bottom = 0.0 })
            end
        end
        local ts = toggle_inner_hbox:AddChildToHorizontalBox(toggle_text)
        if is_valid(ts) then
            ts:SetVerticalAlignment(2)
        end
        toggle_btn:AddChild(toggle_inner_hbox)
    end)

    pcall(function()
        -- Match native Row_VolumeMaster exact Fill weights: Label=0.36 | Value=0.14 | Arrow=Auto | Slider=0.50 | Arrow=Auto
        local tl_slot = toggle_row:AddChildToHorizontalBox(toggle_label)
        if is_valid(tl_slot) then
            tl_slot:SetSize({ Value = 0.36, SizeRule = 1 })
            tl_slot:SetVerticalAlignment(2)
        end
        local tg_slot = toggle_row:AddChildToHorizontalBox(toggle_btn)
        if is_valid(tg_slot) then
            tg_slot:SetSize({ Value = 0.64, SizeRule = 1 })
            tg_slot:SetHorizontalAlignment(2) -- Center in right column (matches OptionRow!)
            tg_slot:SetVerticalAlignment(2)
        end

        local sl_slot = slider_row:AddChildToHorizontalBox(slider_label)
        if is_valid(sl_slot) then
            sl_slot:SetSize({ Value = 0.36, SizeRule = 1 })
            sl_slot:SetVerticalAlignment(2)
        end
        local vt_slot = slider_row:AddChildToHorizontalBox(value_text)
        if is_valid(vt_slot) then
            vt_slot:SetSize({ Value = 0.14, SizeRule = 1 })
            vt_slot:SetHorizontalAlignment(3) -- Right align to match native "100" column
            vt_slot:SetVerticalAlignment(2)
            vt_slot:SetPadding({ Left = 0.0, Top = 0.0, Right = 8.0, Bottom = 0.0 })
        end
        local m_slot = slider_row:AddChildToHorizontalBox(btn_minus)
        if is_valid(m_slot) then
            m_slot:SetVerticalAlignment(2)
        end
        local s_slot = slider_row:AddChildToHorizontalBox(slider)
        if is_valid(s_slot) then
            s_slot:SetSize({ Value = 0.50, SizeRule = 1 })
            s_slot:SetVerticalAlignment(2)
            s_slot:SetPadding({ Left = 6.0, Top = 0.0, Right = 6.0, Bottom = 0.0 })
        end
        local p_slot = slider_row:AddChildToHorizontalBox(btn_plus)
        if is_valid(p_slot) then
            p_slot:SetVerticalAlignment(2)
        end

        local r1 = container:AddChildToVerticalBox(toggle_outer)
        if is_valid(r1) then
            r1:SetPadding({ Left = 0.0, Top = pad_top, Right = 0.0, Bottom = pad_bottom })
        end
        local r2 = container:AddChildToVerticalBox(slider_outer)
        if is_valid(r2) then
            r2:SetPadding({ Left = 0.0, Top = pad_top, Right = 0.0, Bottom = 0.0 })
        end

        col_sound_left:AddChildToVerticalBox(container)
    end)

    local refs = {
        key = key,
        lang = ui_lang,
        menu = menu,
        container = container,
        toggle_accent = toggle_accent,
        toggle_btn = toggle_btn,
        toggle_text = toggle_text,
        slider_outer = slider_outer,
        btn_minus = btn_minus,
        btn_plus = btn_plus,
        slider = slider,
        value_text = value_text,
        was_toggle_pressed = false,
        was_minus_pressed = false,
        was_plus_pressed = false,
        last_slider_norm = speed_to_norm(Config.Multiplier),
    }
    State.ui_injected_menus[key] = refs
    State.ui_refs = refs
    refresh_injected_ui()
    log_msg(string.format("WB_Setting ColSoundLeft native injection completed (key=%s, children=%d->%d)",
        key, cur_cnt, cur_cnt + 1))
end

local function step_multiplier(refs, delta)
    if State.coin_temp_1x and delta < 0 then
        return
    end
    local next_val = State.coin_temp_1x and MIN_SPEED or snap_speed(Config.Multiplier + delta)
    local changed = State.coin_temp_1x or (math.abs(next_val - Config.Multiplier) > 0.01)
    if changed then
        State.coin_temp_1x = false
        Config.Multiplier = next_val
        save_config()
        refs.last_slider_norm = speed_to_norm(next_val)
        refresh_injected_ui()
        apply_target_speed(true)
        log_msg(string.format("UI Step -> Multiplier=%.1fx", Config.Multiplier))
    end
end

local function reset_ui_press_states(refs)
    if not refs then return end
    refs.was_toggle_pressed = false
    refs.was_minus_pressed = false
    refs.was_plus_pressed = false
end

local function poll_injected_ui()
    local refs = State.ui_refs
    if not refs or not is_valid(refs.container) then
        State.ui_refs = nil
        return
    end

    pcall(function()
        -- Only poll inputs while the Sound tab (index 1) is visible.
        if is_valid(refs.menu) then
            local tab = refs.menu:GetCurrentTab()
            if tab ~= 1 then
                reset_ui_press_states(refs)
                return
            end
        end

        -- Toggle button edge click (require hover on release to prevent drag-off misfires)
        if is_valid(refs.toggle_btn) then
            local pressed = refs.toggle_btn:IsPressed() == true
            local hovered = refs.toggle_btn:IsHovered() == true
            if pressed and not refs.was_toggle_pressed then
                refs.was_toggle_pressed = true
            elseif (not pressed) and refs.was_toggle_pressed then
                refs.was_toggle_pressed = false
                if hovered then
                    Config.Enabled = not Config.Enabled
                    State.coin_temp_1x = false
                    save_config()
                    refresh_injected_ui()
                    apply_target_speed(true)
                    log_msg("UI Toggle -> Enabled=" .. tostring(Config.Enabled))
                end
            end
        end

        -- Minus / Plus arrow buttons and slider tracking when enabled
        if Config.Enabled then
            if is_valid(refs.btn_minus) then
                local mp = refs.btn_minus:IsPressed() == true
                local mh = refs.btn_minus:IsHovered() == true
                if mp and not refs.was_minus_pressed then
                    refs.was_minus_pressed = true
                elseif (not mp) and refs.was_minus_pressed then
                    refs.was_minus_pressed = false
                    if mh then step_multiplier(refs, -STEP_SPEED) end
                end
            end
            if is_valid(refs.btn_plus) then
                local pp = refs.btn_plus:IsPressed() == true
                local ph = refs.btn_plus:IsHovered() == true
                if pp and not refs.was_plus_pressed then
                    refs.was_plus_pressed = true
                elseif (not pp) and refs.was_plus_pressed then
                    refs.was_plus_pressed = false
                    if ph then step_multiplier(refs, STEP_SPEED) end
                end
            end
            if is_valid(refs.slider) then
                local raw_norm = refs.slider:GetValue()
                if math.abs(raw_norm - refs.last_slider_norm) > 0.01 then
                    local snapped_spd = norm_to_speed(raw_norm)
                    local snapped_norm = speed_to_norm(snapped_spd)
                    refs.last_slider_norm = snapped_norm
                    if math.abs(raw_norm - snapped_norm) > 0.01 then
                        refs.slider:SetValue(snapped_norm)
                    end
                    if State.coin_temp_1x or math.abs(snapped_spd - Config.Multiplier) > 0.01 then
                        State.coin_temp_1x = false
                        Config.Multiplier = snapped_spd
                        save_config()
                        if is_valid(refs.value_text) then
                            refs.value_text:SetText(FText(string.format("%.1fx", Config.Multiplier)))
                        end
                        refresh_coin_hud()
                        apply_target_speed(true)
                        log_msg(string.format("UI Slider -> Multiplier=%.1fx", Config.Multiplier))
                    end
                end
            end
        else
            refs.was_minus_pressed = false
            refs.was_plus_pressed = false
        end
    end)
end

-- ============================================================
-- Hooks
-- ============================================================

local function safe_hook(func_path, callback)
    local ok, err = pcall(RegisterHook, func_path, callback)
    if ok then
        log_msg("Hook OK: " .. func_path)
    else
        log_msg("Hook SKIP: " .. func_path .. " (" .. tostring(err) .. ")")
    end
end

local function install_hooks()
    if State.hooks_installed then return end
    State.hooks_installed = true

    safe_hook("/Script/Bacchus.BCS_MainGameStateAbility:TransitionToNextState", function(self_ctx)
        pcall(function()
            local ability = self_ctx:get()
            local nm = get_class_short_name(ability)
            log_msg("TransitionToNextState from " .. nm)
            if nm:find("SelectTrickCard") then
                State.card_anim_boost = true
                State.card_anim_expire_clock = os.clock() + 30.0
                apply_target_speed(false)
            end
        end)
    end)

    safe_hook("/Script/GameplayAbilities.GameplayAbility:K2_ActivateAbility", function(self_ctx)
        pcall(function()
            local ability = self_ctx:get()
            on_state_name_seen(get_class_short_name(ability), "K2_ActivateAbility")
        end)
    end)

    safe_hook("/Script/Bacchus.BCS_MainGameStateAbility:ShowHandCards", function(self_ctx)
        pcall(function()
            local nm = get_class_short_name(self_ctx:get())
            on_state_name_seen(nm, "ShowHandCards")
        end)
    end)

    safe_hook("/Script/Bacchus.BCS_MainGameStateAbility:HideHandCards", function(self_ctx)
        pcall(function()
            local nm = get_class_short_name(self_ctx:get())
            log_msg("HideHandCards from " .. nm)
            on_state_name_seen(nm, "HideHandCards")
        end)
    end)

    safe_hook("/Script/Bacchus.BCS_AbilityTask_PlayCardUseAnim:PlayCardUseAnim", function()
        State.card_anim_boost = true
        State.card_anim_expire_clock = os.clock() + 5.0
        log_msg("PlayCardUseAnim triggered -> pre-boosting trick settlement")
        apply_target_speed(false)
    end)

    safe_hook("/Script/Bacchus.BCS_MediaPlayerHandler:Play", function(self_ctx)
        pcall(function()
            local h = self_ctx:get()
            if is_valid(h) and is_valid(h.Player) then
                apply_media_player_rate(h.Player, State.applied_speed)
            end
        end)
    end)

    safe_hook("/Script/Bacchus.BCS_MediaPlayerHandler:OnMediaPlayerOpenFinished", function(self_ctx)
        pcall(function()
            local h = self_ctx:get()
            if is_valid(h) and is_valid(h.Player) then
                apply_media_player_rate(h.Player, State.applied_speed)
            end
        end)
    end)

    safe_hook("/Script/Bacchus.BCS_AbilityTask_OpenAndPlayMovie:OnMediaOpened", function()
        if State.applied_speed > 1.0 then
            apply_all_media_players(State.applied_speed)
        end
    end)

    safe_hook("/Script/Bacchus.BCS_AbilityTask_PlayFamAnimation:OnMediaOpened", function()
        if State.applied_speed > 1.0 then
            apply_all_media_players(State.applied_speed)
        end
    end)

    safe_hook("/Script/UMG.UserWidget:PlayAnimation", function(self_ctx, InAnimation, StartAtTime, NumLoopsToPlay, PlayMode, PlaybackSpeed)
        pcall(function()
            if State.applied_speed > 1.0 and not is_excluded_widget(self_ctx:get()) then
                local spd = PlaybackSpeed:get()
                if type(spd) == "number" then
                    PlaybackSpeed:set(spd * State.applied_speed)
                end
            end
        end)
    end)

    safe_hook("/Script/UMG.UserWidget:PlayAnimationForward", function(self_ctx, InAnimation, PlaybackSpeed)
        pcall(function()
            if State.applied_speed > 1.0 and not is_excluded_widget(self_ctx:get()) then
                local spd = PlaybackSpeed:get()
                if type(spd) == "number" then
                    PlaybackSpeed:set(spd * State.applied_speed)
                end
            end
        end)
    end)

    safe_hook("/Script/UMG.UserWidget:PlayAnimationReverse", function(self_ctx, InAnimation, PlaybackSpeed)
        pcall(function()
            if State.applied_speed > 1.0 and not is_excluded_widget(self_ctx:get()) then
                local spd = PlaybackSpeed:get()
                if type(spd) == "number" then
                    PlaybackSpeed:set(spd * State.applied_speed)
                end
            end
        end)
    end)

    safe_hook("/Script/Bacchus.BCS_SettingMenuWidget:HandleTabClicked", function()
        -- Never capture widget userdata across async timers; handle cleanly on the next GameThread tick.
        State.pending_ui_inject = true
    end)

    -- Drop to 1.0x synchronously BEFORE the ESC / Settings menu opens ONLY when currently boosted
    -- (avoids interfering with menu voice scripts like CS_Title_Settings when already at 1.0x;
    -- also removed RunGameMenuScript / RunSettingMenuScript hooks so their return objects stay untouched).
    safe_hook("/Script/Bacchus.BCS_UserSettingsSubsystem:OpenGameMenu", function()
        if State.applied_speed > 1.0 and not State.game_menu_open then
            State.game_menu_open = true
            apply_target_speed(true)
        end
    end)

    safe_hook("/Script/Bacchus.BCS_UserSettingsSubsystem:OpenSettingMenu", function()
        if State.applied_speed > 1.0 and not State.setting_menu_open then
            State.setting_menu_open = true
            apply_target_speed(true)
        end
    end)

    -- Defeat slowdown hooks: drop back to 1.0x BEFORE the fatal alcohol-increase SFX plays.
    safe_hook("/Script/Bacchus.BCS_DrinkerStatusComponent:AddCurrentAlcohol", function(self_ctx, Value)
        pcall(function()
            local status = self_ctx:get()
            local delta = tonumber(Value:get()) or 0
            if delta > 0 then
                local cur = tonumber(status.AlcoholCurrent) or 0
                check_incoming_alcohol_fatal(status, cur + delta, string.format("AddCurrentAlcohol(%+d)", delta))
            end
        end)
    end)

    safe_hook("/Script/Bacchus.BCS_DrinkerStatusComponent:SetCurrentAlcohol", function(self_ctx, Value, bShowChange)
        pcall(function()
            local status = self_ctx:get()
            local val = tonumber(Value:get()) or 0
            local cur = tonumber(status.AlcoholCurrent) or 0
            local show = false
            pcall(function() show = bShowChange:get() == true end)
            if show and val > cur then
                check_incoming_alcohol_fatal(status, val, string.format("SetCurrentAlcohol(%d)", val))
            end
        end)
    end)

    safe_hook("/Script/Bacchus.BCS_DrinkerStatusComponent:Bust", function(self_ctx)
        pcall(function()
            trigger_defeat_slowdown("Bust()", self_ctx:get())
        end)
    end)
end

-- ============================================================
-- Polling Loop (GameState + Setting UI + Menu Safety)
-- ============================================================

local function poll_tick()
    if not State.initialized then return end
    local cur_world = get_current_world_key()
    if cur_world ~= "" and State.last_world_key ~= "" and cur_world ~= State.last_world_key then
        State.last_world_key = cur_world
        on_world_changed("world_settings_changed")
    end
    if not State.fx_submix_setup then
        setup_fx_submix()
    end

    local ok_uss, uss = pcall(FindFirstOf, "BCS_UserSettingsSubsystem")
    if ok_uss and is_valid(uss) then
        pcall(function() State.setting_menu_open = uss:IsSettingMenuOpen() == true end)
        pcall(function() State.game_menu_open = uss:IsGameMenuOpen() == true end)
    else
        State.setting_menu_open = false
        State.game_menu_open = false
    end

    if State.setting_menu_open then
        State.was_setting_menu_open = true
        State.pending_ui_inject = false
        local sm = find_active_setting_menu()
        if is_valid(sm) then
            local key = get_menu_key(sm)
            if not (State.ui_injected_menus[key] and is_valid(State.ui_injected_menus[key].container)) then
                inject_into_setting_menu(sm)
            else
                State.ui_refs = State.ui_injected_menus[key]
                poll_injected_ui()
            end
        end
    elseif State.was_setting_menu_open then
        -- Prune destroyed WB_Setting entries while keeping live reused instances bound so controls work on reopen.
        State.was_setting_menu_open = false
        State.pending_ui_inject = false
        reset_ui_press_states(State.ui_refs)
        State.ui_refs = nil
        for k, entry in pairs(State.ui_injected_menus) do
            if not (entry and is_valid(entry.container)) then
                State.ui_injected_menus[k] = nil
            else
                reset_ui_press_states(entry)
            end
        end
    end

    local ok_mgs, mgs = pcall(FindFirstOf, "BCS_MainGameSubsystem")
    if ok_mgs and is_valid(mgs) then
        local dir = nil
        pcall(function() dir = mgs.MainGameDirector end)
        State.in_main_game = is_valid(dir)
        local ph = -1
        pcall(function() ph = mgs.CurrentPhase end)
        if type(ph) == "number" and ph ~= State.current_phase then
            State.current_phase = ph
            if State.defeat_slowdown and not is_either_drinker_busted(mgs) then
                State.defeat_slowdown = false
            end
            log_msg("CurrentPhase changed -> " .. tostring(ph))
        end
        if (not State.defeat_slowdown) and is_either_drinker_busted(mgs) then
            trigger_defeat_slowdown("poll_busted_check", mgs)
        end
    else
        State.in_main_game = false
        State.current_state_name = ""
        State.current_phase = -1
        State.defeat_slowdown = false
    end

    if State.in_main_game and Config.Enabled then
        ensure_coin_hud(nil)
    else
        refresh_coin_hud()
    end

    apply_target_speed(false)
end

-- ============================================================
-- Init
-- ============================================================

load_config()
if Config.DebugLog then
    local f_init = io.open(LOG_PATH, "w")
    if f_init then f_init:write("=== SpeedBoostMod Trace ===\n"); f_init:close() end
end
try_load_dsp()

-- Re-attach SpeedBoost_FxEQ on every map load (UE5 OpenLevel clears dynamic AddSubmixEffect chains!).
pcall(RegisterLoadMapPostHook, function()
    if State.initialized then
        on_world_changed("LoadMapPostHook")
    end
end)

-- Run initialization and polling strictly on the GameThread (no LoopAsync OS threads or
-- high-frequency ExecuteInGameThread closures racing with UE4SS v4.0.0 FCallbackGarbageCollector).
ExecuteInGameThreadWithDelay(3000, function()
    install_hooks()
    setup_fx_submix()
    State.initialized = true
    State.last_poll_clock = os.clock()
    log_msg("SpeedBoostMod initialized (GameThread loop, F8 = emergency toggle)")
end)

LoopInGameThreadWithDelay(40, function()
    if State.initialized then
        local now = os.clock()
        if State.pending_ui_inject or (now - State.last_poll_clock) >= 0.12 then
            State.last_poll_clock = now
            poll_tick()
        elseif State.setting_menu_open and State.ui_refs then
            poll_injected_ui()
        else
            poll_coin_hud()
        end
    end
    return false
end)

-- Emergency hotkey toggle (stays synced with UI & config.ini)
RegisterKeyBind(Key.F8, function()
    ExecuteInGameThread(function()
        if not State.initialized then return end
        Config.Enabled = not Config.Enabled
        State.coin_temp_1x = false
        save_config()
        refresh_injected_ui()
        refresh_coin_hud()
        apply_target_speed(true)
        log_msg("Hotkey F8 -> Enabled=" .. tostring(Config.Enabled) .. string.format(" (%.1fx)", Config.Multiplier))
    end)
end)
