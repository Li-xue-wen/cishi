--[[
@module hardware
@summary 硬件抽象层模块
@version 2.4
@date 2026.05.09
@description
硬件相关的初始化和控制逻辑，与业务逻辑解耦。
支持：
- LED控制（开关、状态切换）
- 按键检测（中断方式）
注意：此模块依赖 gpio、pwm 等底层硬件API
]]

-- 引入配置模块
local config = require("config")

local _M = {}

-- LED状态变量（模块内部使用）
local led_state = false

--[[
功能：初始化LED和按键硬件
调用时机：系统启动早期，在其他任务之前调用
工作流程：
  1. 初始化LED为GPIO输出模式，默认关闭
  2. 配置按键GPIO，启用防抖
  3. 设置按键上升沿中断回调
说明：使用独立任务避免阻塞其他初始化流程
]]
function _M.init()
    local led_cfg = config.get_led_config()
    local key_cfg = config.get_key_config()

    -- 启动硬件初始化任务
    sys.taskInit(function()
        sys.wait(100)

        -- 初始化LED为GPIO输出模式，默认关闭（低电平）
        gpio.setup(led_cfg.pin, 0)
        log.info("Hardware", "LED初始化完成，引脚", led_cfg.pin)

        -- 配置按键防抖（消抖时间10ms，避免机械抖动误触发）
        if gpio.debounce then
            gpio.debounce(key_cfg.pin, 10)
        end

        -- 设置按键中断回调（上升沿触发，即按键按下）
        -- 使用下拉电阻：按键未按下时为低电平，按下时为高电平
        gpio.setup(key_cfg.pin, function()
            local level = gpio.get(key_cfg.pin)
            if level == 1 then  -- 确认按键确实按下（高电平）
                _M.toggle_led()  -- 切换LED状态
            end
        end, gpio.PULLDOWN)  -- 启用下拉电阻（按键未按下时保持低电平）

        log.info("Hardware", "按键初始化完成，引脚", key_cfg.pin)
    end)
end

--[[
功能：打开LED
说明：设置LED引脚为高电平（LED亮）
]]
function _M.led_on()
    local led_cfg = config.get_led_config()
    led_state = true
    gpio.setup(led_cfg.pin, 1)
    log.info("Hardware", "LED亮")
end

--[[
功能：关闭LED
说明：设置LED引脚为低电平（LED灭）
]]
function _M.led_off()
    local led_cfg = config.get_led_config()
    led_state = false
    gpio.setup(led_cfg.pin, 0)
    log.info("Hardware", "LED灭")
end

--[[
功能：切换LED状态
说明：如果当前是亮的就关闭，如果是灭的就打开
]]
function _M.toggle_led()
    if led_state then
        _M.led_off()
    else
        _M.led_on()
    end
end

--[[
功能：获取LED当前状态
返回值：true表示亮，false表示灭
]]
function _M.get_led_state()
    return led_state
end

--[[
功能：设置LED闪烁模式（用于告警等场景）
参数：
  count: 闪烁次数
  interval_ms: 每次闪烁的间隔（毫秒）
说明：这是一个同步阻塞函数，会暂停执行直到闪烁完成
]]
function _M.led_blink(count, interval_ms)
    interval_ms = interval_ms or 500
    for i = 1, count do
        _M.led_on()
        sys.wait(interval_ms / 2)
        _M.led_off()
        sys.wait(interval_ms / 2)
    end
end

--[[
功能：注册按键按下回调函数
参数：
  callback: 回调函数，按键按下时被调用
说明：用于外部模块注册自定义的按键处理逻辑
]]
local key_callback = nil
function _M.on_key_pressed(callback)
    key_callback = callback
end

--[[
功能：执行按键回调（由中断触发）
说明：模块内部使用，外部不应直接调用
]]
function _M.do_key_callback()
    if key_callback then
        key_callback()
    end
end

return _M
