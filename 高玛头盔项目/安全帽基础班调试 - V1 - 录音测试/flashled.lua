local led_pin_green = gpio.setup(7, 1, gpio.PULLUP)
local led_pin_red = gpio.setup(20, 1, gpio.PULLUP)

sys.taskInit(function()
    for i = 1, 3 do
        led_pin_green(0)
        sys.wait(100)
        led_pin_green(1)
        sys.wait(100)
    end
end)

local last_battery_warn = 0

sys.taskInit(function()
    while not protocols do
        sys.wait(100)
    end
    sys.wait(2000)
    local battery = protocols.getBattery()
    if battery < 20 then
        app.audio_play("电量低，请充电")
    end
    last_battery_warn = os.time()
    while true do
        battery = protocols.getBattery()
        if battery < 20 then
            log.info("blinkled", "电量低于20%，红绿闪烁")
            led_pin_red(0)
            led_pin_green(0)
            sys.wait(200)
            led_pin_red(1)
            led_pin_green(1)
            sys.wait(200)
            led_pin_red(0)
            led_pin_green(0)
            sys.wait(200)
            led_pin_red(1)
            led_pin_green(1)
            local now = os.time()
            if now - last_battery_warn >= 60 then
                last_battery_warn = now
                app.audio_play("电量低，请充电")
            end
            sys.wait(2600)
            goto continue
        end
        ::continue::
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