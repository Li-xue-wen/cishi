local led_pin_green = gpio.setup(7,0, gpio.PULLUP)
local led_pin_red = gpio.setup(20,0, gpio.PULLUP)

sys.timerLoopStart(function()
    sys.taskInit(function()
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
        if exgnss.is_fix() then
            log.info("blinkled","GPS已定位，红灯闪两次")
            controlLED({"red"}, 2, 300)
        else
            log.info("blinkled","GPS未定位，红灯闪一次")
            controlLED({"red"}, 1, 500)
        end
    end)
end, 3000)

-- 示例使用:  
--controlLED({"red"}, 3)  -- 红灯闪烁3次  
--controlLED({"green"}, 2, 500)  -- 绿灯闪烁2次，持续500ms  
--controlLED({"red", "green"}, 2, 300)  -- 红灯和绿灯同时闪烁2次，持续300ms  
--controlLED({"red", "green"}, nil, 0, true)  -- 红灯和绿灯长亮  
sys.subscribe("blinkled", function(colors, blinkCount, duration)
    log.info("blinkled",colors, blinkCount, duration)
    controlLED(colors, blinkCount, duration)
end)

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
                    led_pin_red(0)
                else  
                    led_pin_red(1)
                end  
            elseif color == "green" then  
                -- 控制绿灯的实现  
                if state then  
                    led_pin_green(0)
                else  
                    led_pin_green(1)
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

    controlLED({"green"}, 3, 1000)

end)



