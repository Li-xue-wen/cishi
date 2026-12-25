-- local button_timer_outtime = 10 -- 按键定时器: 10ms
-- local button_shake_time = 1 -- 按键消抖时间: button_shake_time*button_timer_outtime
-- local button_long_time = 3000 -- 按键长按时间: button_shake_time*button_timer_outtime

-- local button_detect_k1 = true
-- local button_state_k1 = false
-- local button_key3_detect = true
-- local button_key3_state = false
-- local button_cont = 0

local BIN_PIN_PWKEY = 26

-- 若固件支持防抖, 启用防抖
if gpio.debounce then
    gpio.debounce(BIN_PIN_PWKEY, 10)
end

local press_count = 0         -- 短按次数
local multi_click_timer = nil -- 多击检测定时器
local click_interval = 2000   -- 多少毫秒内算一次连击（这里是 2 秒）

local powerOffTimer = nil

-- 开机按键防抖
pm.power(pm.PWK_MODE, true)

gpio.setup(BIN_PIN_PWKEY, function()
    local level = gpio.get(BIN_PIN_PWKEY)

    if level == 0 then
 
    else


        -- 统计短按次数
        press_count = press_count + 1

        -- 如果还没启动多击定时器，则启动
        if not multi_click_timer then
            multi_click_timer = sys.timerStart(function()
                if press_count >= 3 then
                    log.info("SOS触发")
                    app.audio_play("SOS报警成功")
                    controlLED({"left", "right"}, 3, 200)

                    protocols.pushAlarmData()
                else
                    log.info("切换LED模式")
                    sys.publish("led_next_mode")
                end
                -- 重置计数
                press_count = 0
                multi_click_timer = nil
            end, click_interval)
        end
    end
end, gpio.PULLUP)

-- GPIO9 录音按键配置
local BTN_PIN_RECORD = 9
local is_recording = false          -- 是否正在录音
local recording_started = false     -- 录音是否已经启动
local record_timer = nil            -- 录音延迟定时器

-- 录音按键防抖
if gpio.debounce then
    gpio.debounce(BTN_PIN_RECORD, 50)  -- 增加防抖时间到50ms
end

-- 录音按键处理
gpio.setup(BTN_PIN_RECORD, function()
    local level = gpio.get(BTN_PIN_RECORD)
    
    if level == 0 then
        -- 按键按下：开始录音
        log.info("录音按键", "按下")
        
        -- 防止重复触发
        if is_recording then
            log.info("录音按键", "已在录音中，忽略")
            return
        end
        
        is_recording = true
        recording_started = false
        
       
        -- 延迟200ms后开始录音
        record_timer = sys.timerStart(function()
            record_timer = nil
            if is_recording then
                -- 使用/ram路径录音（已验证可写）
                log.info("录音", "开始录音，保存到 /ram/record.amr")
                recording_started = true
                exaudio.record_start({
                    format = exaudio.AMR_NB,
                    time = 5,  -- 最大录音5秒
                    path = "/ram/record.amr",
                    cbfnc = function(event)
                        if event == exaudio.RECORD_DONE then
                            log.info("录音", "录音完成，开始播放")
                            -- 重置状态
                            is_recording = false
                            recording_started = false
                            -- 录音完成后自动播放
                            exaudio.play_start({
                                type = 0,
                                content = "/ram/record.amr",
                                cbfnc = function(play_event)
                                    if play_event == exaudio.PLAY_DONE then
                                        log.info("播放", "录音播放完成")
                                        -- 播放完成后上报录音到后台
                                        pushAudioData("/ram/record.amr")
                                    end
                                end
                            })
                        end
                    end
                })
            end
        end, 200)
        
    else
        -- 按键松开：停止录音
        log.info("录音按键", "松开")
        
        -- 取消延迟定时器（如果还没开始录音）
        if record_timer then
            sys.timerStop(record_timer)
            record_timer = nil
            is_recording = false
            log.info("录音", "已取消录音")
            return
        end
        
        -- 停止录音
        if is_recording and recording_started then
            log.info("录音", "停止录音")
            exaudio.record_stop()
            is_recording = false
            recording_started = false
        else
            log.info("录音", "录音未启动或已停止")
        end
    end
end, gpio.PULLUP)

