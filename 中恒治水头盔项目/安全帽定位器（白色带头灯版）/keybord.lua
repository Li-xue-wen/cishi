PROJECT = "KEY_PRINT_ONLY"
VERSION = "1.0.0"

_G.sys = require("sys")

log.info("main", PROJECT, VERSION)

-- 看门狗（可选）
if wdt then
    wdt.init(20000)
    sys.timerLoopStart(wdt.feed, 3000)
end

-- 按键配置
local KEY_PIN = 35
local long_press_time = 3000   -- 长按阈值 3 秒
local press_timer = nil
local is_long_press = false
local short_press_count = 0    -- 短按计数器

-- 若固件支持防抖，启用防抖
if gpio.debounce then
    gpio.debounce(KEY_PIN, 10)
end

-- 按键中断回调
gpio.setup(KEY_PIN, function()
    local level = gpio.get(KEY_PIN)
    if level == 0 then   -- 按下
        press_timer = sys.timerStart(function()
            is_long_press = true
            log.info("KEY", "长按，执行关机")
            sys.timerStart(pm.shutdown, 500)
        end, long_press_time)
    else   -- 松开
        if press_timer then
            sys.timerStop(press_timer)
            press_timer = nil
        end
        if not is_long_press then
            short_press_count = short_press_count + 1
            log.info("KEY", string.format("短按，次数：%d", short_press_count))
        end
        is_long_press = false
    end
end, gpio.PULLUP)

sys.run()