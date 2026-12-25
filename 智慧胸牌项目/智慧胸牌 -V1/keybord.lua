-- 按键逻辑：
--   GPIO162 录音按键（单击开始/停止，最长10秒；有播报时优先打断播报）
--   GPIO164 SOS按键（长按3秒触发报警）
--   GPIO20  时间播报按键（单击播报当前北京时间）
--   GPIO17  拨号按键（双击拨号）
--   PWRKEY  长按3秒播报后关机

local PWRKEY_PIN = gpio.PWR_KEY
local LONGPRESS_MS = 3000

-- ============ SOS按键: GPIO164, 长按3秒触发 ============
-- WGPIO 中断不触发，但 PULLUP 能正确读到电平，用轮询
local SOS_PIN = 164
local sosPressed = false
local sosTimer = nil
gpio.setup(SOS_PIN, function() end, gpio.PULLUP)

sys.taskInit(function()
    sys.wait(1000)
    log.info("SOS", "GPIO164 初始电平:", gpio.get(SOS_PIN), "开始检测")
    while true do
        local level = gpio.get(SOS_PIN)
        if level == 0 and not sosPressed then
            sosPressed = true
            log.info("SOS", "按下检测到")
            sosTimer = sys.timerStart(function()
                log.info("SOS触发")
                local net_ok = mobile and mobile.status and mobile.status() == 1
                if not net_ok then
                    log.warn("SOS", "无网络，跳过上报")
                    app.audio_play("网络未连接，请稍后重试")
                    return
                end
                app.audio_play("SOS报警成功")
                protocols.pushSOSData()
            end, LONGPRESS_MS)
        elseif level == 1 and sosPressed then
            sosPressed = false
            if sosTimer then
                sys.timerStop(sosTimer)
                sosTimer = nil
            end
        end
        sys.wait(50)
    end
end)

-- ============ 关机按键: PWRKEY, 中断检测, 长按3秒播报后关机 ============
pm.power(pm.PWK_MODE, true)

local pwrTimer = nil
if gpio.debounce then
    gpio.debounce(PWRKEY_PIN, 10)
end

gpio.setup(PWRKEY_PIN, function()
    local level = gpio.get(PWRKEY_PIN)
    if level == 0 then
        pwrTimer = sys.timerStart(function()
            log.info("关机触发")
            app.audio_play("设备即将关机")
            sys.timerStart(pm.shutdown, 3000)
        end, LONGPRESS_MS)
    else
        if pwrTimer then
            sys.timerStop(pwrTimer)
            pwrTimer = nil
        end
    end
end, gpio.PULLUP)

-- ============ GPIO17 双击拨号 ============
local CALL_PIN      = 17
local DOUBLE_TAP_MS = 1500
local call_last_level = 1
local call_dbl_timer = nil

if gpio.debounce then
    gpio.debounce(CALL_PIN, 50)
end

gpio.setup(CALL_PIN, function()
    local level = gpio.get(CALL_PIN)
    if call_last_level == 1 and level == 0 then
        log.info("拨号键", "按下边沿")
        if call_dbl_timer then
            sys.timerStop(call_dbl_timer)
            call_dbl_timer = nil
            log.info("拨号键", "双击，触发拨号")
            sys.taskInit(function()
                local cc_app = require "cc_app"
                if cc_app and cc_app.dial_to then
                    app.audio_play("正在拨号")
                    cc_app.dial_to()
                else
                    log.warn("拨号键", "cc_app 不可用（固件可能不带 VoLTE）")
                end
            end)
        else
            call_dbl_timer = sys.timerStart(function()
                call_dbl_timer = nil
                log.info("拨号键", "双击窗口超时，忽略本次单击")
            end, DOUBLE_TAP_MS)
        end
    end
    call_last_level = level
end, gpio.PULLUP, gpio.BOTH)

-- ============ GPIO162 录音按键 ============
-- 单击→开始录音，再单击→停止录音并立即分段上传，最长 10 秒自动结束
-- 播报中按下优先打断播报，不触发录音
-- 注：GPIO162 属 WGPIO 类，中断不触发，同 GPIO164 用轮询
local REC_PIN     = 162
local REC_MAX_SEC = 10
local REC_PATH    = "/ram/record.amr"
local is_recording = false
local last_rec_level = 1
local rec_debounce = false

gpio.setup(REC_PIN, function() end, gpio.PULLUP)

sys.taskInit(function()
    sys.wait(1000)
    log.info("录音键", "GPIO162 初始电平:", gpio.get(REC_PIN), "开始检测")
    while true do
        local level = gpio.get(REC_PIN)
        -- 电平变化就打一条，方便看按下/松开轨迹
        if level ~= last_rec_level then
            log.info("录音键", "电平", last_rec_level, "→", level, level == 0 and "(按下)" or "(松开)")
        end
        -- 边沿检测 + 50ms 消抖：只有「上次是高、这次是低」才算一次有效按下
        if last_rec_level == 1 and level == 0 and not rec_debounce then
            rec_debounce = true
            sys.timerStart(function() rec_debounce = false end, 50)
            log.info("录音按键", "检测到按下边沿")
            if not exaudio.is_end() then
                log.info("录音按键", "打断播报")
                exaudio.play_stop()
            elseif not is_recording then
                log.info("录音按键", "开始录音（最长", REC_MAX_SEC, "秒）")
                local ok = exaudio.record_start({
                    format = exaudio.AMR_NB,
                    time   = REC_MAX_SEC,
                    path   = REC_PATH,
                    cbfnc  = function(event)
                        if event == exaudio.RECORD_DONE then
                            log.info("录音", "录音完成，直接分段上传")
                            is_recording = false
                            local mqttfun = require "mqttfun"
                            if mqttfun and mqttfun.pushAudioData then
                                mqttfun.pushAudioData(REC_PATH)
                            end
                        end
                    end
                })
                if ok then
                    is_recording = true
                else
                    log.error("录音", "record_start 失败")
                end
            else
                log.info("录音按键", "停止录音")
                is_recording = false
                exaudio.record_stop()
            end
        end
        last_rec_level = level
        sys.wait(30)
    end
end)

-- ============ GPIO20 时间播报按键 ============
-- 单击 → 播报"现在是北京时间x点xx"，时间未同步会先 NTP 对时
-- 与 GPIO162/164 同样用轮询边沿检测
local TIME_PIN = 20
local time_last_level = 1
local time_debounce = false

gpio.setup(TIME_PIN, function() end, gpio.PULLUP)

sys.taskInit(function()
    sys.wait(1000)
    log.info("时间键", "GPIO20 初始电平:", gpio.get(TIME_PIN), "开始检测")
    while true do
        local level = gpio.get(TIME_PIN)
        if level ~= time_last_level then
            log.info("时间键", "电平", time_last_level, "→", level, level == 0 and "(按下)" or "(松开)")
        end
        -- 边沿检测 + 50ms 消抖，只有 1→0 才算一次有效按下
        if time_last_level == 1 and level == 0 and not time_debounce then
            time_debounce = true
            sys.timerStart(function() time_debounce = false end, 50)
            log.info("时间键", "单击，播报当前时间")
            sys.taskInit(function()
                if app and app.audio_play_time then
                    app.audio_play_time()
                else
                    log.warn("时间键", "app.audio_play_time 不可用")
                end
            end)
        end
        time_last_level = level
        sys.wait(30)
    end
end)
