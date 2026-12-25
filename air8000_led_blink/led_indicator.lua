--[[
@module  led_indicator
@summary 运行指示灯
@version 1.0
@date    2026.12.23
@usage
1、使用Air8000核心板板载红色LED（GPIO21）作为运行指示灯
2、低电平点亮、高电平熄灭，1秒翻转一次，表示程序正常运行
]]

local LED_PIN = 21                   -- 板载红色LED引脚（PIN24 GPIO21）
local LED_BLINK_INTERVAL = 1000      -- 翻转周期（毫秒）

-- 初始化为输出并熄灭（高电平）
gpio.setup(LED_PIN, 1, gpio.PULLUP)

sys.taskInit(function()
    log.info("LED", "运行指示灯启动，GPIO" .. LED_PIN)

    while true do
        gpio.set(LED_PIN, 0)              -- 点亮
        sys.wait(LED_BLINK_INTERVAL / 2)
        gpio.set(LED_PIN, 1)              -- 熄灭
        sys.wait(LED_BLINK_INTERVAL / 2)
    end
end)
