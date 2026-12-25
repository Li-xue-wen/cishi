local exgnss = require("exgnss")

-- 指示灯低电平点亮：GPIO20 为 GPS 状态灯，GPIO27 为 4G 状态灯
local led_gps = gpio.setup(20, 1, gpio.PULLUP)
local led_4g = gpio.setup(27, 1, gpio.PULLUP)

-- GPIO22 由 low_power.lua 接管：震动检测 + 休眠唤醒，本文件不再配置

-- 爆闪/蜂鸣器状态（由 MQTT 下发 AT+STROBE 指令控制）
local strobe_on = false   -- true：GPIO20、GPIO27 爆闪
local buzzer_on = false   -- true：PWM1 蜂鸣器 500ms 响 / 500ms 灭
local shutting_down = false -- true：正在执行关机提示，状态灯任务让位，避免打断快闪

local LED_ON = 0
local LED_OFF = 1
local BLINK_TIME = 100
local FAST_BLINK_INTERVAL = 100

local function flashLed(led, count)
    for i = 1, count do
        if shutting_down then return end  -- 关机快闪期间立即让出灯的控制权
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
        if _G.PSM_SLEEP then
            -- 休眠流程中不再驱动状态灯，避免断电瞬间停在点亮状态
            led_4g(LED_OFF)
            sys.wait(1000)
        elseif shutting_down then
            -- 关机快闪期间不再驱动该灯，避免打断快闪节奏
            sys.wait(1000)
        elseif strobe_on then
            sys.wait(100)
        elseif mobile.status() == 1 then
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
        if _G.PSM_SLEEP then
            -- 休眠流程中不再驱动状态灯，避免断电瞬间停在点亮状态
            led_gps(LED_OFF)
            sys.wait(1000)
        elseif shutting_down then
            -- 关机快闪期间不再驱动该灯，避免打断快闪节奏
            sys.wait(1000)
        elseif strobe_on then
            sys.wait(100)
        elseif exgnss.is_fix() then
            flashLed(led_gps, 1)
            sys.wait(5000 - BLINK_TIME)
        else
            flashLed(led_gps, 3)
            sys.wait(3000 - 3 * BLINK_TIME - 2 * FAST_BLINK_INTERVAL)
        end
    end
end)

-- ==================== PWRKEY 按键：长按2秒，两个指示灯快闪三次后关机 ====================
-- 引脚与触发逻辑参考 老人定位器项目 flashled.lua：
--   按住 ≥ 2 秒（中途不松开）→ 双灯同时快闪 3 次（约 0.5s）→ 关机；中途松开则取消
local PRESS_HOLD_MS = 2000       -- 长按触发阈值（毫秒）
local SHUTDOWN_DELAY_MS = 1000   -- 长按成功后等待关机时间（毫秒）
local KEY_POLL_MS = 50           -- 按键轮询/消抖周期（毫秒）

sys.taskInit(function()
    sys.wait(2000)  -- 等待系统稳定
    local key = gpio.setup(gpio.PWR_KEY, nil, gpio.PULLUP)

    while true do
        if key() == 0 then
            -- 疑似按下，开始累计按住时长
            local hold_ms = 0
            while key() == 0 do
                sys.wait(KEY_POLL_MS)
                hold_ms = hold_ms + KEY_POLL_MS
                if hold_ms >= PRESS_HOLD_MS then
                    log.info("KEY", "长按", hold_ms, "ms → 两个指示灯快闪3次后关机")
                    shutting_down = true  -- 状态灯/爆闪任务让位，由这里独占两个灯

                    -- 两个指示灯同时快闪三次（约 500ms），提示即将关机
                    for i = 1, 3 do
                        led_gps(LED_ON)
                        led_4g(LED_ON)
                        sys.wait(BLINK_TIME)
                        led_gps(LED_OFF)
                        led_4g(LED_OFF)
                        if i < 3 then
                            sys.wait(FAST_BLINK_INTERVAL)
                        end
                    end
                    led_gps(LED_OFF)
                    led_4g(LED_OFF)

                    -- 保持"长按后等待1秒再关机"的节奏，补足剩余时间
                    local blink_ms = 3 * BLINK_TIME + 2 * FAST_BLINK_INTERVAL
                    if SHUTDOWN_DELAY_MS > blink_ms then
                        sys.wait(SHUTDOWN_DELAY_MS - blink_ms)
                    end

                    log.info("KEY", "触发关机")
                    pm.shutdown()
                    return
                end
            end
            -- 中途松开，取消本次关机
            log.info("KEY", "松开，取消关机", hold_ms, "ms")
        end
        sys.wait(KEY_POLL_MS)
    end
end)

-- ==================== 爆闪 / 蜂鸣器 ====================
-- 爆闪：GPIO20、GPIO27 两灯同时 100ms 亮 / 100ms 灭
sys.taskInit(function()
    while true do
        if _G.PSM_SLEEP then
            led_gps(LED_OFF)
            led_4g(LED_OFF)
            sys.wait(1000)
        elseif shutting_down then
            -- 关机快闪期间由按键任务独占两个灯
            sys.wait(1000)
        elseif strobe_on then
            led_gps(LED_ON)
            led_4g(LED_ON)
            sys.wait(100)
            led_gps(LED_OFF)
            led_4g(LED_OFF)
            sys.wait(100)
        else
            sys.wait(100)
        end
    end
end)

-- 蜂鸣器：PWM1 无源蜂鸣器，2.7kHz、50% 占空比，500ms 响 / 500ms 灭
-- 注意：pwm.stop() 会释放通道配置，之后 pwm.start() 会失败，不能用于循环启停
-- 这里让 PWM 常开，用占空比 50/0 控制响与灭
local BUZZER_PWM = 1
pwm.setup(BUZZER_PWM, 2700, 0)
pwm.start(BUZZER_PWM)
sys.taskInit(function()
    while true do
        if _G.PSM_SLEEP then
            -- 休眠流程中不再操作 PWM（此时通道已被 low_power 关闭）
            sys.wait(1000)
        elseif buzzer_on then
            pwm.setDuty(BUZZER_PWM, 50)
            sys.wait(500)
            pwm.setDuty(BUZZER_PWM, 0)
            sys.wait(500)
        else
            sys.wait(100)
        end
    end
end)

-- MQTT 下发 AT+STROBE=<爆闪>,<蜂鸣># 后由 mqttfun 发布本消息
sys.subscribe("strobe_set", function(strobe, buzzer)
    strobe_on = strobe and true or false
    buzzer_on = buzzer and true or false
    if not strobe_on then
        -- 关闭爆闪，熄灭两灯后恢复各自状态指示
        led_gps(LED_OFF)
        led_4g(LED_OFF)
    end
    if not buzzer_on and not _G.PSM_SLEEP then
        pwm.setDuty(BUZZER_PWM, 0)
    end
    log.info("STROBE", "爆闪", strobe_on, "蜂鸣器", buzzer_on)
end)
