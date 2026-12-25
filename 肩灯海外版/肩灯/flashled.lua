local led_pin_4g = gpio.setup(25, 1, gpio.PULLUP)
local led_pin_gps = gpio.setup(20, 1, gpio.PULLUP)

local mqtt_connected = false
local FLASH_ON_MS = 100
local FLASH_OFF_MS = 100
local NORMAL_PERIOD_MS = 5000
local FAST_PERIOD_MS = 3000
local FAST_FLASH_COUNT = 3

-- true：正在执行关机提示，状态灯与爆闪任务让位，由按键任务独占两个指示灯
local shutting_down = false

sys.subscribe("mqtt_conack", function()
    mqtt_connected = true
    log.info("blinkled", "MQTT已连接")
end)

sys.subscribe("mqtt_disconnect", function()
    mqtt_connected = false
    log.info("blinkled", "MQTT未连接")
end)

-- LED为低电平点亮，每次亮100ms、灭100ms。
local function flash(led, count)
    for _ = 1, count do
        if shutting_down then return end  -- 关机快闪期间立即让出灯的控制权
        led(0)
        sys.wait(FLASH_ON_MS)
        led(1)
        sys.wait(FLASH_OFF_MS)
    end
end

-- 就绪时每5秒短闪1次，未就绪时每3秒快闪3次。
local function ledTask(led, is_ready)
    while true do
        if shutting_down then
            -- 关机快闪期间不再驱动该灯，避免打断快闪节奏
            sys.wait(1000)
        elseif is_ready() then
            flash(led, 1)
            sys.wait(NORMAL_PERIOD_MS - FLASH_ON_MS - FLASH_OFF_MS)
        else
            flash(led, FAST_FLASH_COUNT)
            sys.wait(FAST_PERIOD_MS - FAST_FLASH_COUNT * (FLASH_ON_MS + FLASH_OFF_MS))
        end
    end
end

sys.taskInit(function()
    ledTask(led_pin_4g, function()
        return mqtt_connected
    end)
end)

sys.taskInit(function()
    ledTask(led_pin_gps, function()
        return _G.gps_fixed
    end)
end)

-- ==================== 爆闪灯：红蓝各2路，每路经S8050驱动3颗LED ====================
-- S8050为NPN三极管低边开关，GPIO输出高电平导通点亮；若实测相反，把下面两值互换即可
local ON = 1
local OFF = 0

local STROBE_ON_MS = 100      -- 单次点亮时长
local STROBE_OFF_MS = 100     -- 单次熄灭间隔
local GROUP_PAUSE_MS = 500    -- 分组模式组间停顿

-- 红：GPIO38、GPIO36；蓝：GPIO35、GPIO37
local strobe_red_a = gpio.setup(38, OFF, gpio.PULLUP)
local strobe_red_b = gpio.setup(36, OFF, gpio.PULLUP)
local strobe_blue_a = gpio.setup(35, OFF, gpio.PULLUP)
local strobe_blue_b = gpio.setup(37, OFF, gpio.PULLUP)

-- 同色两路同时动作，一次点亮同色6颗
local function red(v)
    strobe_red_a(v)
    strobe_red_b(v)
end

local function blue(v)
    strobe_blue_a(v)
    strobe_blue_b(v)
end

local function strobeAllOff()
    red(OFF)
    blue(OFF)
end

-- 模式1：全灭（开机默认）
local function modeOff()
    strobeAllOff()
    sys.wait(100)
end

-- 模式2：红蓝交替爆闪
local function modeAlternate()
    red(ON)
    sys.wait(STROBE_ON_MS)
    red(OFF)
    sys.wait(STROBE_OFF_MS)
    blue(ON)
    sys.wait(STROBE_ON_MS)
    blue(OFF)
    sys.wait(STROBE_OFF_MS)
end

-- 模式3：红蓝同时爆闪
local function modeSync()
    red(ON)
    blue(ON)
    sys.wait(STROBE_ON_MS)
    red(OFF)
    blue(OFF)
    sys.wait(STROBE_OFF_MS)
end

-- 模式4：红闪2次、蓝闪2次，组间停顿
local function modeGroup()
    for _ = 1, 2 do
        red(ON)
        sys.wait(STROBE_ON_MS)
        red(OFF)
        sys.wait(STROBE_OFF_MS)
    end
    for _ = 1, 2 do
        blue(ON)
        sys.wait(STROBE_ON_MS)
        blue(OFF)
        sys.wait(STROBE_OFF_MS)
    end
    sys.wait(GROUP_PAUSE_MS)
end

local MODE_LIST = {
    { name = "全灭", fn = modeOff },
    { name = "红蓝交替爆闪", fn = modeAlternate },
    { name = "红蓝同时爆闪", fn = modeSync },
    { name = "红闪2次蓝闪2次", fn = modeGroup },
}

local modeIndex = 1

-- 依次循环切换：全灭 → 交替 → 同闪 → 分组 → 全灭
sys.subscribe("strobe_next", function()
    modeIndex = modeIndex % #MODE_LIST + 1
    log.info("strobe", "爆闪模式", modeIndex, MODE_LIST[modeIndex].name)
end)

sys.taskInit(function()
    while true do
        if shutting_down then
            -- 关机快闪期间熄灭爆闪灯，避免和关机提示抢灯
            strobeAllOff()
            sys.wait(100)
        else
            MODE_LIST[modeIndex].fn()
        end
    end
end)

-- ==================== PWRKEY 按键：长按2秒，两个指示灯快闪三次后关机 ====================
-- 触发逻辑参考 宠物定位器 项目 flashled.lua：
--   按住 ≥ 2 秒（中途不松开）→ 双灯同时快闪 3 次（约 0.5s）→ 关机；中途松开则取消
local PRESS_HOLD_MS = 2000       -- 长按触发阈值（毫秒）
local SHUTDOWN_DELAY_MS = 1000   -- 长按成功后等待关机时间（毫秒）
local KEY_POLL_MS = 50           -- 按键轮询/消抖周期（毫秒）

sys.taskInit(function()
    sys.wait(2000)  -- 等待系统稳定
    if not gpio.PWR_KEY then
        log.warn("KEY", "当前固件未提供gpio.PWR_KEY，跳过长按关机")
        return
    end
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
                    shutting_down = true   -- 状态灯/爆闪任务让位，由这里独占两个指示灯
                    strobeAllOff()

                    -- 两个指示灯同时快闪三次（约 500ms），提示即将关机
                    for i = 1, 3 do
                        led_pin_gps(0)
                        led_pin_4g(0)
                        sys.wait(FLASH_ON_MS)
                        led_pin_gps(1)
                        led_pin_4g(1)
                        if i < 3 then
                            sys.wait(FLASH_OFF_MS)
                        end
                    end
                    led_pin_gps(1)
                    led_pin_4g(1)

                    -- 保持"长按后等待1秒再关机"的节奏，补足剩余时间
                    local blink_ms = 3 * FLASH_ON_MS + 2 * FLASH_OFF_MS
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

-- ==================== GPIO22 按键：切换爆闪模式 ====================
-- 按键一端接GPIO22、另一端接地，内部上拉，按下为低电平
sys.taskInit(function()
    sys.wait(1000)
    local key = gpio.setup(22, nil, gpio.PULLUP)
    local lastLevel = 1
    while true do
        local level = key()
        if lastLevel == 1 and level == 0 then
            sys.publish("strobe_next")
            sys.wait(300)              -- 锁定300ms，消抖并防止连击
            lastLevel = key()
        else
            lastLevel = level
            sys.wait(50)
        end
    end
end)
