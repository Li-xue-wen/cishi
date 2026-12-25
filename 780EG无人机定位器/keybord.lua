local button_timer_outtime = 10 -- 按键定时器: 10ms
local button_shake_time = 1 -- 按键消抖时间: button_shake_time*button_timer_outtime
local button_long_time = 3000 -- 按键长按时间: button_shake_time*button_timer_outtime

local button_detect_k1 = true
local button_state_k1 = false
local button_key3_detect = true
local button_key3_state = false
local button_cont = 0

local BTN_PIN_KEY1 = 21
local BIN_PIN_PWKEY=35


local led_flg = 0
-- 若固件支持防抖, 启用防抖
if gpio.debounce then
    gpio.debounce(BTN_PIN_KEY1, 5)
    gpio.debounce(BIN_PIN_PWKEY, 5)
end
local ptt_flg=0 --0非对讲模式，1对讲模式
local button_k1_press_count=0
local button_k1_lasttime=0

local powerOffTimer=nil

--开机按键防抖
pm.power(pm.PWK_MODE, true)

gpio.setup(BIN_PIN_PWKEY, function() 
    log.info("pwrkey PULLUP", gpio.get(BIN_PIN_PWKEY))
    if gpio.get(BIN_PIN_PWKEY)==1 then
        sys.publish("led_next_mode")    --发出按键切换LED消息
    end

    if gpio.get(BIN_PIN_PWKEY)==0 then
        powerOffTimer=sys.timerStart(function()
            gpio.set(17, 1)
            log.info("3秒后执行关机")
            sys.publish("blinkled",{"red"}, 3, 1000)
            sys.timerStart(pm.shutdown,3000)
        end, 5000)
    elseif powerOffTimer~=nil then
        sys.timerStop(powerOffTimer)
    end
end, gpio.PULLUP)

-- gpio.setup(BIN_PIN_PWKEY, function() 
--     log.info("pwrkey PULLDOWN", gpio.get(35))
-- end, gpio.PULLDOWN)



gpio.setup(BTN_PIN_KEY1, function(val)
    if os.time()-button_k1_lasttime<=2 then
        button_k1_press_count=button_k1_press_count+1
    else
        button_k1_press_count=0
        button_k1_lasttime=os.time()
    end
    if button_k1_press_count>4 then
        protocols.pushAlarmData()   --发出SOS信号
        button_k1_press_count=0
        button_k1_lasttime=os.time()
        return
    end

    if val==0 then
        log.debug("key press start_record",val)
        sys.publish("start_record")
    else
        log.debug("key press stop_record",val)
        sys.publish("stop_record")
    end

end, gpio.PULLUP)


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
