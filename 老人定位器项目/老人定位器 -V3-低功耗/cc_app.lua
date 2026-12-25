-- VoLTE 通话模块：手机呼入后自动接听，双方可正常通话
-- 说明：
--   1、复用 main.lua 中已完成的 exaudio.setup（ES8311），不再重复初始化音频
--   2、等待 main.lua 发布 "audio_ready" 后，再等电话栈就绪并 cc.init(0)
--   3、来电（CC_IND = INCOMINGCALL）响铃 5 声后自动接听，对方挂断即结束
--   4、不启用通话录音，保持最小可用

local ANSWER_RING_COUNT = 3  -- 响铃多少声后自动接听

local cc_ready = false       -- 电话栈是否就绪
local in_call = false        -- 是否正在通话（用于日志与状态判断）
local ring_count = 0         -- 当前来电已响铃次数
local busy = false           -- 来电响铃或通话中（供低功耗流程判断能否休眠）

-- 是否来电/通话中：true 时低功耗流程不能休眠
function cc_busy()
    return busy
end

local exaudio = require "exaudio"   -- 复用已初始化的音频实例，不会重复 setup

-- 通话白名单：只有白名单里的号码能呼入（本设备只接听，不主动拨号）
-- 号码由 system_cfg 持久化在 fskv：wl_num_1 / wl_num_2 / wl_num_3，开关 wl_on
local whitelist = {"", "", ""}
local whitelist_on = 1

local function load_whitelist()
    if system_cfg and system_cfg.getWhitelist then
        local t = system_cfg.getWhitelist()
        for i = 1, 3 do
            whitelist[i] = t[i] or ""
        end
    end
    if system_cfg and system_cfg.getWhitelistOn then
        whitelist_on = system_cfg.getWhitelistOn()
    end
    log.info("CALL", "白名单开关", whitelist_on, "号码1/2/3:", whitelist[1], whitelist[2], whitelist[3])
    if whitelist_on == 1 and #whitelist[1] + #whitelist[2] + #whitelist[3] == 0 then
        log.warn("CALL", "白名单未配置号码，当前所有来电都会接听；配置后自动开始过滤")
    end
end

-- 供 AT 指令修改号码后立即刷新，无需重启
function refresh_whitelist()
    load_whitelist()
end

load_whitelist()

-- 是否允许该号码呼入：开关关闭=全部允许；开关开启但没配号码=全部允许；配了号码则严格比对
local function in_whitelist(num)
    if whitelist_on == 0 then
        return true
    end
    local any = false
    for i = 1, 3 do
        if whitelist[i] and #whitelist[i] > 0 then
            any = true
            break
        end
    end
    if not any then
        return true
    end
    for i = 1, 3 do
        if whitelist[i] == num then
            return true
        end
    end
    return false
end

sys.subscribe("CC_IND", function(status)
    log.info("CALL", "CC状态", status)

    if status == "READY" then
        cc_ready = true
        log.info("CALL", "电话栈就绪")

    elseif status == "INCOMINGCALL" then
        local num = cc.lastNum() or ""
        ring_count = ring_count + 1
        log.info("CALL", "来电", num, "响铃", ring_count, "/", ANSWER_RING_COUNT)

        -- 白名单过滤：非白名单号码直接挂断，不触发自动接听
        if not in_whitelist(num) then
            log.warn("CALL", "非白名单号码，拒接:", num)
            pcall(function() cc.hangUp(0) end)
            ring_count = 0
            busy = false
            return
        end

        busy = true
        _G.lp_had_call = true   -- 本轮发生过通话，低功耗流程据此走"重启兜底"

        if ring_count >= ANSWER_RING_COUNT then
            -- 准备接听；若当前正在播报，先停掉，避免和通话音频抢 I2S 通道
            if not exaudio.is_end() then
                exaudio.play_stop({type = 1})
            end
            log.info("CALL", "响铃", ANSWER_RING_COUNT, "声，自动接听")
            ring_count = 0
            cc.accept(0)
        end

    elseif status == "ANSWER_CALL_DONE" then
        log.info("CALL", "接听完成")

    elseif status == "SPEECH_START" then
        in_call = true
        busy = true
        _G.lp_had_call = true   -- 本轮发生过通话，低功耗流程据此走"重启兜底"
        log.info("CALL", "通话已建立，通话质量", cc.quality())

    elseif status == "DISCONNECTED" or status == "HANGUP_CALL_DONE" then
        if in_call then
            log.info("CALL", "通话结束", cc.lastNum())
        end
        in_call = false
        busy = false
        ring_count = 0   -- 重置响铃计数，避免污染下一次来电

    elseif status == "MAKE_CALL_FAILED" then
        log.warn("CALL", "呼叫失败")
        in_call = false
        busy = false
        ring_count = 0
    end
end)

sys.taskInit(function()
    -- 等 main.lua 中 exaudio.setup 完成
    sys.waitUntil("audio_ready")

    -- 固件不支持 cc 库时直接退出，避免死等
    if not cc then
        log.error("CALL", "当前固件不支持 cc 库，需烧录带 VoLTE 的固件")
        return
    end

    -- 等模组电话栈就绪（READY），再初始化通话功能
    while not cc_ready do
        sys.wait(200)
    end

    cc.init(0)
    log.info("CALL", "通话功能初始化完成，来电将自动接听")
end)
