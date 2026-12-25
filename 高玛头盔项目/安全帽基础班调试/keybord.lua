-- PWR_KEY 开关机键配置
local pwr_debounce_timer = nil
local pwr_long_press_timer = nil
local pwr_long_press_ms = 3000

local function pwrkey_callback(level)
    -- 消抖 100ms（沿抖过滤）
    if pwr_debounce_timer then return end
    pwr_debounce_timer = sys.timerStart(function() pwr_debounce_timer = nil end, 100)

    if level == 0 then
        log.info("PWR_KEY", "按下")

        -- 【修复1】启动新长按timer前先停掉旧的，防止短按抖动多次启动→句柄覆盖→松开关不掉
        if pwr_long_press_timer then
            sys.timerStop(pwr_long_press_timer)
            pwr_long_press_timer = nil
        end

        pwr_long_press_timer = sys.timerStart(function()
            pwr_long_press_timer = nil

            -- 【修复2】3秒到期时只做这一次确认：按键仍按着 → 锁定关机，之后播报期间松开也不中止
            --   用户要求：播报前确定关机 → 播报后自动关机 → 播报期间按键不做任何处理
            if gpio and gpio.get and gpio.get(gpio.PWR_KEY) ~= 0 then
                log.info("PWR_KEY", "3秒到期，但按键已松开，取消关机")
                return
            end

            log.info("PWR_KEY", "长按触发，播报关机提示（已锁定关机）")
            sys.taskInit(function()
                app.audio_play("关机")
                sys.wait(1000)
                -- 播报期间松开不处理（按用户要求），播报完直接关机
                log.info("PWR_KEY", "语音播报完成，执行关机")
                pm.shutdown()
            end)
        end, pwr_long_press_ms)

    else
        log.info("PWR_KEY", "松开")
        -- 只有长按判断timer还没到期时松开才取消；已经开始播报的不管（已锁定关机）
        if pwr_long_press_timer then
            sys.timerStop(pwr_long_press_timer)
            pwr_long_press_timer = nil
        end
    end
end

sys.taskInit(function()
    sys.wait(2000)
    gpio.setup(gpio.PWR_KEY, pwrkey_callback, gpio.PULLUP, gpio.BOTH)
    log.info("PWR_KEY", "PWRKEY 中断已启用（BOTH 边沿，上拉模式）")
end)

pm.power(pm.PWK_MODE, true)

-- GPIO26 SOS 键配置（长按3秒触发报警）
local BIN_PIN_SOS = 26
local sos_timer = nil
local sos_triggered = false

if gpio.debounce then
    gpio.debounce(BIN_PIN_SOS, 50)
end

gpio.setup(BIN_PIN_SOS, function()
    local level = gpio.get(BIN_PIN_SOS)

    if level == 0 then
        sos_triggered = false
        sos_timer = sys.timerStart(function()
            sos_timer = nil
            sos_triggered = true
            log.info("SOS触发")
            app.audio_play("您的SOS求助已发送")
            protocols.pushAlarmData()
        end, 3000)
    else
        if sos_timer then
            sys.timerStop(sos_timer)
            sos_timer = nil
        end
        sos_triggered = false
    end
end, gpio.PULLUP)

-- GPIO16 头灯控制按键配置（按一次亮，再按一次灭）
-- 头灯控制引脚 GPIO15
local BTN_PIN_HEADLIGHT = 16
local HEADLIGHT_PIN = 15
local is_headlight_on = false
local headlight_debounce_timer = nil

local headlight_pin = gpio.setup(HEADLIGHT_PIN, 0, gpio.PULLUP)

if gpio.debounce then
    gpio.debounce(BTN_PIN_HEADLIGHT, 50)
end

gpio.setup(BTN_PIN_HEADLIGHT, function()
    local level = gpio.get(BTN_PIN_HEADLIGHT)
    
    if level == 0 then
        if headlight_debounce_timer then return end
        headlight_debounce_timer = sys.timerStart(function() headlight_debounce_timer = nil end, 100)
        
        is_headlight_on = not is_headlight_on
        if is_headlight_on then
            log.info("头灯", "打开")
            headlight_pin(1)
        else
            log.info("头灯", "关闭")
            headlight_pin(0)
        end
    end
end, gpio.PULLUP)

-- GPIO6 穿戴传感器检测（传感器输出0V/2.9V，上拉模式）
-- 低电平=未佩戴，高电平=已佩戴
-- 检测到低电平后5秒再确认，仍为低电平才判定为未佩戴
local GPIO6_PIN = 6
local gpio6_debounce_timer = nil
local gpio6_check_timer = nil
local is_wearing = true

-- 统一的「设置佩戴状态」辅助函数：改 local is_wearing 的同时，同步写心跳用的全局共享表
--   已佩戴(true)  → helmet_status.wear = 1
--   未佩戴(false) → helmet_status.wear = 0
local function set_wearing(v)
    is_wearing = v
    _G.helmet_status = _G.helmet_status or { motion = 1, wear = 1 }
    _G.helmet_status.wear = is_wearing and 1 or 0
end
set_wearing(true)  -- 初始状态同步写全局（默认：已佩戴）

gpio.setup(GPIO6_PIN, function(level)
    if gpio6_debounce_timer then return end
    gpio6_debounce_timer = sys.timerStart(function() gpio6_debounce_timer = nil end, 50)
    
    if level == 0 then
        log.info("传感器", "检测到低电平，启动1秒确认")
        if gpio6_check_timer then
            sys.timerStop(gpio6_check_timer)
        end
        gpio6_check_timer = sys.timerStart(function()
            gpio6_check_timer = nil
            local current_level = gpio.get(GPIO6_PIN)
            if current_level == 0 then
                set_wearing(false)
                log.info("传感器", "佩戴状态: 未佩戴")
            else
                set_wearing(true)
                log.info("传感器", "佩戴状态: 已佩戴")
            end
        end, 1000)
    else
        if gpio6_check_timer then
            sys.timerStop(gpio6_check_timer)
            gpio6_check_timer = nil
        end
        set_wearing(true)
        log.info("传感器", "佩戴状态: 已佩戴")
    end
end, gpio.PULLUP, gpio.BOTH)