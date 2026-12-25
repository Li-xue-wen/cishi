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
        log.info("按键按下", "GPIO46 = 0", "按键被按下")
        -- 长按关机功能已注释掉
        --[[
        powerOffTimer = sys.timerStart(function()
            gpio.set(17, 1)
            app.audio_play("设备即将关机")
            log.info("3秒后执行关机")
            sys.publish("blinkled", {"right"}, 6, 500)
            sys.timerStart(pm.shutdown, 3000)
        end, 5000)
        --]]
    else
        log.info("按键松开", "GPIO46 = 1", "按键已松开")
        -- 松开按键，取消长按关机计时（已注释）
        --[[
        if powerOffTimer then
            sys.timerStop(powerOffTimer)
            powerOffTimer = nil
        end
        --]]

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

-- gpio.setup(BIN_PIN_PWKEY, function()
--     log.info("pwrkey PULLDOWN", gpio.get(35))
-- end, gpio.PULLDOWN)

-- local pressTime = 0
-- local keyGapTime = 10
-- local recordProgram = nil
-- gpio.setup(BTN_PIN_KEY1, function(val)
--     if val == 0 then
--         log.debug("key press start_record", val)
--         -- recordProgram = sys.timerStart(function()

--         -- end, 300)
--         sys.publish("start_record")
--         keyGapTime=10
--         pressTime = os.time()
--     else
--         log.debug("key press stop_record", val)
--         -- if recordProgram ~= nil then
--         --     sys.timerStop(recordProgram)
--         -- end
--         sys.publish("stop_record")
--         keyGapTime = os.time() - pressTime
--     end
--     if keyGapTime < 1 then
--         log.info("pwrkey PULLUP", gpio.get(BIN_PIN_PWKEY))
--         sys.publish("led_next_mode") -- 发出按键切换LED消息
--     end
-- end, gpio.PULLUP)

-- -- 长按2秒后关机
-- gpio.debounce(35, 2000, 1)
-- gpio.setup(35, function()
--     log.info("执行关机")
--     pm.shutdown()
-- end, gpio.PULLUP)

-- button3 = gpio.setup(BTN_PIN_KEY3, function()
--     log.debug("key3 press down")
--     sys.publish("start_record")
-- end, gpio.PULLUP, gpio.FALLING)

-- button_timer = sys.timerLoopStart(function()
--     if button_state_k1 then
--         if button3() == 0 then
--             button_cont = button_cont + 1
--             if button_cont > button_long_time then
--                 print("long pass")
--             end
--         else
--             if button_cont < button_shake_time then
--             else
--                 if button_cont < button_long_time then
--                     print("pass")
--                 else
--                     print("long pass")
--                 end
--             end
--             button_key3_state = false
--             button_key3_detect = true
--         end
--     end
-- end,button_timer_outtime)
