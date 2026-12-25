-- LED 指示灯模块（红 GPIO20 + 绿 GPIO7 + 黄 GPIO16 三灯同步闪烁）
--   状态1: 4G正常 → 三灯同步快闪1次/10秒
--   状态2: 无4G   → 三灯常亮
--   状态3: SOS报警 → 三灯持续快闪
--   开机 / 关机前 → 三灯同步快闪3次

local led_pin_green = gpio.setup(7, 0, gpio.PULLUP)
local led_pin_red = gpio.setup(20, 0, gpio.PULLUP)
local led_pin_yellow = gpio.setup(16, 0, gpio.PULLUP)

-- SOS 报警激活标志（全局共享，keybord.lua 设置/清除）
_G.sos_alarm_active = false

-- LED 被外部占用标志（快闪提示期间，主循环让出控制权）
local led_busy = false

-- 统一设置三灯开关（0=亮，1=灭，低电平点亮）
local function leds_on()
    led_pin_green(0)
    led_pin_red(0)
    led_pin_yellow(0)
end
local function leds_off()
    led_pin_green(1)
    led_pin_red(1)
    led_pin_yellow(1)
end

-- 立即点亮三灯：供 keybord 在触发瞬间直接调用，不依赖任务调度
--   app.audio_play 内部的 exaudio.setup 会同步阻塞VM(含500ms dac_delay)，
--   若不先点亮，LED 视觉响应会被推迟数百毫秒
function _G.led_instant_on()
    leds_on()
end

-- 分段等待：最多等 total_ms，期间每 100ms 检查一次 SOS 标志
--   避免主循环在长等待(如"灭5秒")期间无法及时响应 SOS，触发后最多 100ms 内进入快闪
local function wait_or_sos(total_ms)
    local elapsed = 0
    while elapsed < total_ms do
        if _G.sos_alarm_active then return true end
        sys.wait(100)
        elapsed = elapsed + 100
    end
    return _G.sos_alarm_active
end

-- 三灯同步快闪 n 次（interval = 每次亮/灭时长，毫秒）
--   必须在协程(task)中调用；全局导出，keybord.lua 关机前调用
function _G.led_blink(n, interval)
    local t = interval or 200
    led_busy = true
    for _ = 1, n do
        leds_on()
        sys.wait(t)
        leds_off()
        sys.wait(t)
    end
    led_busy = false
end

-- 主循环任务
sys.taskInit(function()
    -- 开机快闪3次
    _G.led_blink(3, 150)

    sys.wait(3000)  -- 开机等3秒让网络注册
    while true do
        if led_busy then
            -- 外部快闪占用中，让出控制权
            sys.wait(100)
        elseif _G.sos_alarm_active then
            -- SOS报警：三灯持续快闪（200ms亮 / 200ms灭）
            leds_on()
            sys.wait(200)
            leds_off()
            sys.wait(200)
        elseif mobile.status() == 1 then
            -- 4G正常：快闪1次，然后灭10秒（期间可被SOS立即打断）
            leds_on()
            wait_or_sos(100)
            leds_off()
            wait_or_sos(9900)
        else
            -- 无4G：三灯常亮（期间可被SOS立即打断）
            leds_on()
            wait_or_sos(1000)
        end
    end
end)
