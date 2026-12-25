local exgnss = require("exgnss")

-- 指示灯低电平点亮：GPIO22 为 4G 状态灯，GPIO27 为 GPS 状态灯
local led_gps = gpio.setup(22, 1, gpio.PULLUP)
local led_4g = gpio.setup(27, 1, gpio.PULLUP)

local LED_ON = 0
local LED_OFF = 1
local BLINK_TIME = 100
local FAST_BLINK_INTERVAL = 100

local function flashLed(led, count)
    for i = 1, count do
        led(LED_ON)
        sys.wait(BLINK_TIME)
        led(LED_OFF)
        if i < count then
            sys.wait(FAST_BLINK_INTERVAL)
        end
    end
end

-- 4G 已注册时每 5 秒闪一次，其余状态保持熄灭
sys.taskInit(function()
    while true do
        if mobile.status() == 1 then
            flashLed(led_4g, 1)
            sys.wait(5000 - BLINK_TIME)
        else
            led_4g(LED_OFF)
            sys.wait(200)
        end
    end
end)

-- GPS 未定位时每 3 秒快闪三次，已定位时每 5 秒闪一次
sys.taskInit(function()
    while true do
        if exgnss.is_fix() then
            flashLed(led_gps, 1)
            sys.wait(5000 - BLINK_TIME)
        else
            flashLed(led_gps, 3)
            sys.wait(3000 - 3 * BLINK_TIME - 2 * FAST_BLINK_INTERVAL)
        end
    end
end)
