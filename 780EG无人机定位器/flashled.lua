

local GPIO_RED_UPPER_RIGHT = 22 -- 右上红灯引脚  
local GPIO_RED_LOWER_LEFT = 24   -- 左下红灯引脚  

local led_pin_green = gpio.setup(26,0, gpio.PULLUP)
local led_pin_red = gpio.setup(27,0, gpio.PULLUP)


local GPIO_RIGHT_FUN = gpio.setup(GPIO_RED_UPPER_RIGHT, 0, gpio.PULLUP)
local GPIO_LEFT_FUN = gpio.setup(GPIO_RED_LOWER_LEFT,0, gpio.PULLUP)

-- 当前档位，默认关闭
local current_mode = 0  

--蜂鸣器开关，默认开启
local current_beep=1

--USB插入状态
local usb_status=0

-- 切换到下一档  
function next_mode()  
    current_mode = current_mode + 1  
    if current_mode > 3 then  
        current_mode = 0 
    end  
    update_lights()  
end  

-- 更新灯光状态  
function update_lights()  
    log.debug("update_lights current_mode ",current_mode)
    -- 先关掉所有灯  
    GPIO_RIGHT_FUN(0)
    GPIO_LEFT_FUN(0)

    if current_mode == 1 then   
        -- 红光和蓝光一起频率闪  
        flashing_red_blue()  
    elseif current_mode == 2 then  
        -- 两组频率闪  
        flashing_groups(false)  
    elseif current_mode == 3 then  
        -- 两组频率爆闪  
        flashing_groups(true)  
    end  
end  

-- 红光和蓝光一起频率闪  
function flashing_red_blue()  
    sys.taskInit(function()  
        while current_mode == 1 do  
            -- 打开红光  
            if current_beep == 1 then
                controlBeep() -- 设置 PWM  
            end
            GPIO_RIGHT_FUN(1)
            GPIO_LEFT_FUN(1)
            sys.wait(250) -- 红光闪烁 0.25 秒  
            
            -- 关闭红光，打开蓝光  
            GPIO_RIGHT_FUN(0)
            GPIO_LEFT_FUN(1)
            sys.wait(250) -- 蓝光闪烁 0.25 秒  
            
            -- 关闭蓝光  
            GPIO_LEFT_FUN(0)
            pwm.close(11) -- 关闭 PWM  
            sys.wait(500) -- 暂停 0.5 秒  
        end  
    end)  
end  

-- 两组LED频率闪  
function flashing_groups(is_burst)  
    sys.taskInit(function()  
        local delay_time = is_burst and 100 or 300 -- 短时间内闪烁更频繁的爆闪  
        while current_mode == 2 or current_mode == 3 do  
            -- 打开红光  
            if current_beep == 1 then
                controlBeep() -- 设置 PWM  
            end
            GPIO_RIGHT_FUN(1)
            sys.wait(delay_time / 2) -- 红光闪烁
            
            -- 关闭红光，打开蓝光  
            GPIO_RIGHT_FUN(0)
            GPIO_LEFT_FUN(1)
            sys.wait(delay_time / 2) -- 蓝光闪烁
            
            -- 关闭蓝光  
            GPIO_LEFT_FUN(0)
            pwm.close(11) -- 关闭 PWM  
            sys.wait(delay_time) -- 暂停  
        end  
    end)  
end

sys.subscribe("led_next_mode", function()
    next_mode()
end)

sys.subscribe("led_mode", function(s,beep)
    current_mode=s
    current_beep=beep
    if current_mode > 3 or current_mode<0 then  
        current_mode = 0  
    end  
    update_lights()
end)

local netCheck=os.time()
sys.timerLoopStart(function()
    sys.taskInit(function()
        if usb_status==1 then   ---USB充电中 长亮
            log.info("blinkled","充电中 红灯长亮，电量"..protocols.getBattery())
            if protocols.getBattery()==100 then
                log.info("blinkled","已充满 绿灯长亮")
                controlLED({"green"}, nil)
            else
                controlLED({"red"}, nil)
            end
            return
        end
        if protocols.getBattery()<25 then
            log.info("blinkled","电量低于25%，红绿闪烁")
            controlLED({"red", "green"}, 2, 200)
            return
        end
        log.info("blinkled,mobile.status()", mobile.status())
        if mobile.status() == 1 then -- 已注册
            log.info("blinkled","网络正常，绿灯闪一次")
            controlLED({"green"}, 1, 300)
        else
            log.info("blinkled","网络异常，绿灯常亮")
            controlLED({"green"}, nil)
        end
        if libgnss.isFix() then
            log.info("blinkled","GPS已定位，红灯闪两次")
            controlLED({"red"}, 2, 300)
        else
            log.info("blinkled","GPS未定位，红灯闪一次")
            controlLED({"red"}, 1, 500)
        end
    end)
end, 3000)

--VBUS 充电检测
gpio.setup(33, function(val)
    usb_status=val
    log.info("USB插入状态",val)
end, gpio.PULLUP)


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
sys.subscribe("blinkled", function(colors, blinkCount, duration)
    log.info("blinkled",colors, blinkCount, duration)
    controlLED(colors, blinkCount, duration)
end)


function controlBeep()
    sys.taskInit(function()
        --测试最佳频率2700
        pwm.open(11, 2700, 50, 0)
    end)
end

-- 示例使用:  
--controlLED({"red"}, 3)  -- 红灯闪烁3次  
--controlLED({"green"}, 2, 500)  -- 绿灯闪烁2次，持续500ms  
--controlLED({"red", "green"}, 2, 300)  -- 红灯和绿灯同时闪烁2次，持续300ms  
--controlLED({"red", "green"}, nil, 0, true)  -- 红灯和绿灯长亮  
function controlLED(colors, blinkCount, duration)
    sys.taskInit(function()
        -- 确保duration是有效的  
        duration = duration or 300  -- 默认闪烁持续时间为300ms  
        -- 设置LED的开关状态  
        local function setLED(color, state)
           -- led_pin_red(0)
           -- led_pin_green(0)
            if color == "red" then    
                -- 控制红灯的实现  
                if state then  
                    led_pin_red(1)
                else  
                    led_pin_red(0)
                end  
            elseif color == "green" then  
                -- 控制绿灯的实现  
                if state then  
                    led_pin_green(1)
                else  
                    led_pin_green(0)
                end  
            end  
        end
        -- 如果设置为长亮，直接开启灯并返回  
        if blinkCount==nil then  
            for _, color in ipairs(colors) do  
                setLED(color, true)  -- 长亮  
            end
            return  
        end  
        -- 闪烁逻辑  
        for i = 1, blinkCount do  
            for _, color in ipairs(colors) do  
                setLED(color,true)   -- 开灯  
            end  
            sys.wait(duration)  -- 保持duration毫秒  
            for _, color in ipairs(colors) do  
                setLED(color, false)  -- 关灯  
            end  
            sys.wait(duration) -- 关闭后间隔duration毫秒  
        end
    end)
end


sys.taskInit(function()
    -- 开始时默认第一档 
    current_mode=0
    next_mode() 
    controlLED({"green"}, 3, 1000)

    --蜂鸣器升压使能
    gpio.setup(1, 1)
end)

