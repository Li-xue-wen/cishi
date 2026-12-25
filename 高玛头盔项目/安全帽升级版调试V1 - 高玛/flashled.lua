local led_pin_green = gpio.setup(20, 1, gpio.PULLUP)
local led_pin_red = gpio.setup(7, 1, gpio.PULLUP)

sys.taskInit(function()
    for i = 1, 3 do
        led_pin_green(0)
        sys.wait(100)
        led_pin_green(1)
        sys.wait(100)
    end
end)

local last_battery_warn = 0

-- ============================================================
-- 主循环：电量灯（<20%红绿闪烁+每60s播报） + 网络状态灯（绿灯）
--   用户指定：恢复原逻辑
--     · 电量区间 4V-3V（protocols.lua 已改）
--     · 仅电量 <20% 时播报"电量低，请充电"（不再有0%关机倒计时/特殊文案）
--     · LED 红绿闪烁节奏 & 播报 60s 间隔保持与原 <20% 档完全一致
-- ============================================================
sys.taskInit(function()
    while not protocols do
        sys.wait(100)
    end
    sys.wait(2000)
    local battery = protocols.getBattery()
    -- 启动时首次判断：<20% 立刻播 1 次
    if battery < 20 then
        app.audio_play("电量低，请充电")
    end
    last_battery_warn = os.time()

    while true do
        battery = protocols.getBattery()

        if battery < 20 then
            -- ====== 电量 <20%：红绿闪烁 + 每 60s 播报一次"电量低，请充电" ======
            log.info("blinkled", "电量低于20%，红绿闪烁")
            led_pin_red(0);   led_pin_green(0);   sys.wait(200)
            led_pin_red(1);   led_pin_green(1);   sys.wait(200)
            led_pin_red(0);   led_pin_green(0);   sys.wait(200)
            led_pin_red(1);   led_pin_green(1)
            local now = os.time()
            if now - last_battery_warn >= 60 then
                last_battery_warn = now
                app.audio_play("电量低，请充电")
            end
            sys.wait(2600)
        else
            -- ====== 电量正常：网络状态灯（绿灯）======
            log.info("blinkled,mobile.status()", mobile.status())
            if mobile.status() == 1 then
                log.info("blinkled", "网络正常，绿灯闪一次")
                led_pin_green(0)
                sys.wait(100)
                led_pin_green(1)
                sys.wait(4900)
            else
                log.info("blinkled", "网络异常，绿灯快闪三次")
                for i = 1, 3 do
                    led_pin_green(0)
                    sys.wait(100)
                    led_pin_green(1)
                    sys.wait(100)
                end
                sys.wait(2600)
            end
        end
    end
end)

sys.taskInit(function()
    sys.wait(3000)
    while true do
        if exgnss.is_fix() then
            log.info("blinkled", "GPS已定位，红灯闪一次")
            led_pin_red(0)
            sys.wait(100)
            led_pin_red(1)
            sys.wait(4900)
        else
            log.info("blinkled", "GPS未定位，红灯快闪三次")
            for i = 1, 3 do
                led_pin_red(0)
                sys.wait(100)
                led_pin_red(1)
                sys.wait(100)
            end
            sys.wait(2600)
        end
    end
end)

sys.subscribe("blinkled", function(colors, blinkCount, duration)
    log.info("blinkled", colors, blinkCount, duration)
    local function setLED(color, state)
        if color == "red" then
            led_pin_red(state and 0 or 1)
        elseif color == "green" then
            led_pin_green(state and 0 or 1)
        end
    end
    duration = duration or 300
    if blinkCount == nil then
        for _, color in ipairs(colors) do
            setLED(color, true)
        end
        return
    end
    for i = 1, blinkCount do
        for _, color in ipairs(colors) do
            setLED(color, true)
        end
        sys.wait(duration)
        for _, color in ipairs(colors) do
            setLED(color, false)
        end
        sys.wait(duration)
    end
end)