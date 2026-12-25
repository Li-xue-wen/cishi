-- LED 指示灯模块（红 GPIO16，蓝 GPIO20 和 GPIO7，低电平点亮）
-- 网络异常：红灯每500ms闪烁，GPIO20蓝灯常亮
-- 网络正常：红灯熄灭，GPIO7蓝灯每3秒短闪100ms表示设备运行正常
-- 上电后：GPIO20蓝灯常亮，GPIO7用于运行指示和SOS快闪
-- SOS报警：三个灯持续快闪（200ms亮 / 200ms灭）

local led_pin_red = gpio.setup(16, 0, gpio.PULLUP)
local led_pin_blue_power = gpio.setup(20, 0, gpio.PULLUP)
local led_pin_blue = gpio.setup(7, 0, gpio.PULLUP)

-- SOS 报警激活标志（全局共享，keybord.lua 设置/清除）
_G.sos_alarm_active = false

local function leds_on()
    led_pin_red(0)
    led_pin_blue_power(0)
    led_pin_blue(0)
end

local function leds_off()
    led_pin_red(1)
    led_pin_blue_power(1)
    led_pin_blue(1)
end

-- 非SOS状态的基础灯态：GPIO20常亮，GPIO7和红灯熄灭
local function restore_normal_leds()
    led_pin_blue_power(0)
    led_pin_blue(1)
    led_pin_red(1)
end

-- 上电立即设置基础灯态
restore_normal_leds()

-- 立即点亮三灯：供 keybord 在SOS触发瞬间直接调用
function _G.led_instant_on()
    leds_on()
end

-- 分段等待期间检测SOS，保证报警可以打断当前灯态
local function wait_or_sos(total_ms)
    local elapsed = 0
    while elapsed < total_ms do
        if _G.sos_alarm_active then return true end
        sys.wait(100)
        elapsed = elapsed + 100
    end
    return _G.sos_alarm_active
end

sys.taskInit(function()
    while true do
        if _G.sos_alarm_active then
            -- SOS报警逻辑保持不变：三灯持续快闪
            leds_on()
            sys.wait(200)
            leds_off()
            sys.wait(200)
        elseif mobile.status() == 1 then
            -- 网络正常：红灯保持熄灭，GPIO7每3秒短闪一次
            restore_normal_leds()
            led_pin_blue(0)
            wait_or_sos(100)
            led_pin_blue(1)
            wait_or_sos(2900)
        else
            -- 网络异常：红灯每500ms翻转一次
            restore_normal_leds()
            led_pin_red(0)
            wait_or_sos(500)
            led_pin_red(1)
            wait_or_sos(500)
        end
    end
end)
