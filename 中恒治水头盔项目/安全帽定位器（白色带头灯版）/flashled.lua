-- 定义灯引脚  
local LED_HEAD = gpio.setup(24,gpio.OUTPUT) 
local left_led = gpio.setup(20,gpio.OUTPUT)
local right_led = gpio.setup(25,gpio.OUTPUT) 


-- 当前档位，默认关闭
local current_mode = 0  

--USB插入状态
-- local usb_status=0

-- 切换到下一档  
function next_mode()  
    current_mode = current_mode + 1  
    if current_mode > 2 then  
        current_mode = 0  
    end  
    update_lights()  
    log.info("current_mode:",current_mode)
end  

-- 更新灯光状态  
function update_lights()  
    log.debug("update_lights current_mode ",current_mode)
    -- 先关掉所有灯  
    LED_HEAD(0)
    left_led(0)
    right_led(0)
    
    if current_mode == 0 then
        pwm.open(1, 1000, 0, 0, 1000)
        pwm.close(1) -- 头灯关闭
    elseif current_mode == 1 then 
        pwm.open(1, 1000, 400, 0, 1000) -- 头灯中等亮度
    elseif current_mode == 2 then  
        pwm.open(1, 1000, 900, 0, 1000) -- 头灯很高亮度  
    end  
end

sys.subscribe("led_next_mode", function()
    next_mode()
end)

sys.subscribe("led_mode", function(s)
    current_mode=s
    if current_mode > 2 or current_mode<0 then  
        current_mode = 0  
    end  
    update_lights()
end)

local netCheck=os.time()
sys.timerLoopStart(function()
    sys.taskInit(function()
        if audiofun.audio_work_flg then
            log.info("blinkled","通话中 右长亮")
            controlLED({"right"}, nil)
            return
        end
        if protocols.getBattery()<25 then
            log.info("blinkled","电量低于25%，左右闪烁")
            controlLED({"left", "right"}, 2, 300)
            return
        end
        log.info("blinkled,mobile.status()", mobile.status())
        if mobile.status() == 1 then -- 已注册，右灯单闪
            controlLED({"right"}, 1, 100)
        else
            controlLED({"right"}, nil)
        end
        if libgnss.isFix() then -- 搜到星，左灯双闪，否则单闪
            controlLED({"left"}, 2, 300)
        else
            controlLED({"left"}, 1, 100)
        end
    end)
end, 3000)

--VBUS 充电检测
-- gpio.setup(33, function(val)
--     usb_status=val
--     log.info("USB插入状态",val)
-- end, gpio.PULLUP)


-- -- 函数：控制 LED 状态闪烁  
-- function blink_led(times, interval)  
--     sys.taskInit(function()
--         for i = 1, times do  
--             led_pin(1)  -- 打开LED  
--             sys.wait(interval)              -- 延时  
--             led_pin(0)   -- 关闭LED  
--             sys.wait(interval)              -- 延时  
--         end  
--     end)
-- end

-- 示例使用:  
--controlLED({"red"}, 3)  -- 红灯闪烁3次  
--controlLED({"green"}, 2, 500)  -- 绿灯闪烁2次，持续500ms  
--controlLED({"red", "green"}, 2, 300)  -- 红灯和绿灯同时闪烁2次，持续300ms  
--controlLED({"red", "green"}, nil, 0, true)  -- 红灯和绿灯长亮  
sys.subscribe("blinkled", function(position, blinkCount, duration)
    log.info("blinkled",position, blinkCount, duration)
    controlLED(position, blinkCount, duration)
end)

-- 示例使用:  
--controlLED({"red"}, 3)  -- 红灯闪烁3次  
--controlLED({"green"}, 2, 500)  -- 绿灯闪烁2次，持续500ms  
--controlLED({"red", "green"}, 2, 300)  -- 红灯和绿灯同时闪烁2次，持续300ms  
--controlLED({"red", "green"}, nil, 0, true)  -- 红灯和绿灯长亮  
function controlLED(position, blinkCount, duration)
    sys.taskInit(function()
        log.info("controlLED","LED状态",table.concat(position, ","), blinkCount, duration)
        -- 确保duration是有效的  
        duration = duration or 300  -- 默认闪烁持续时间为300ms  
        -- 设置LED的开关状态  
        local function setLED(position, state)
            -- led_pin_red(0)
            -- led_pin_green(0)
            if position == "left" then    
                -- 控制红灯的实现  
                if state then  
                    left_led(1)
                else  
                    left_led(0)
                end  
            elseif position == "right" then  
                -- 控制绿灯的实现  
                if state then  
                    right_led(1)
                else  
                    right_led(0)
                end  
            end  
        end
        -- 如果设置为长亮，直接开启灯并返回  
        if blinkCount==nil then  
            for _, position in ipairs(position) do  
                setLED(position, true)  -- 长亮  
            end
            return  
        end  
        -- 闪烁逻辑  
        for i = 1, blinkCount do  
            for _, position in ipairs(position) do  
                setLED(position,true)   -- 开灯  
            end  
            sys.wait(duration)  -- 保持duration毫秒  
            for _, position in ipairs(position) do  
                setLED(position, false)  -- 关灯  
            end  
            sys.wait(duration) -- 关闭后间隔duration毫秒  
        end
    end)
end

sys.taskInit(function()
    -- 开始时默认头灯关闭
    current_mode=0
    -- next_mode() 
    controlLED({"right"}, 3, 1000)
end)

