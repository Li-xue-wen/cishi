PROJECT = "KEY_PRINT_ONLY"
VERSION = "1.0.7"

_G.sys = require("sys")

log.info("main", PROJECT, VERSION)

if wdt then
    wdt.init(20000)
    sys.timerLoopStart(wdt.feed, 3000)
end

local press_count = 0
local debounce_timer = nil      -- 消抖定时器
local long_press_timer = nil    -- 长按定时器
local long_press_ms = 3000      -- 长按阈值（3秒）
local is_long_press = false     -- 是否已触发长按

-- 按键中断回调（BOTH 边沿触发）
local function pwrkey_callback(level)
    -- 消抖：50ms 内只处理第一次电平变化
    if debounce_timer then return end
    debounce_timer = sys.timerStart(function() debounce_timer = nil end, 50)

    if level == 0 then   -- 按下（下降沿）
        log.info("KEY", "按下")
        -- 启动长按定时器
        long_press_timer = sys.timerStart(function()
            is_long_press = true
            log.info("KEY", "长按触发，即将关机")
            -- 可在此处添加关机前提示（如 LED 快闪）
            pm.shutdown()
        end, long_press_ms)
    else                 -- 松开（上升沿）
        log.info("KEY", "松开")
        -- 取消长按定时器
        if long_press_timer then
            sys.timerStop(long_press_timer)
            long_press_timer = nil
        end
        -- 如果没有触发长按，视为短按
        if not is_long_press then
            press_count = press_count + 1
            log.info("KEY", string.format("短按，次数：%d", press_count))
        end
        is_long_press = false
    end
end

-- 延迟配置 PWRKEY（等待系统稳定）
sys.taskInit(function()
    sys.wait(2000)
    gpio.setup(gpio.PWR_KEY, pwrkey_callback, gpio.PULLDOWN, gpio.BOTH)
    log.info("KEY", "PWRKEY 中断已启用（BOTH 边沿，下拉模式）")
end)

sys.run()